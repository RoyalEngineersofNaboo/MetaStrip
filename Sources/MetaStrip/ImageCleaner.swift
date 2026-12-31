import Foundation
import ImageIO
import UniformTypeIdentifiers

enum CleanError: LocalizedError {
    case unsupportedFile
    case wouldOverwriteOriginal
    case cannotRead
    case cannotCreateDestination
    case cannotWrite

    var errorDescription: String? {
        switch self {
        case .unsupportedFile: "Unsupported image format"
        case .wouldOverwriteOriginal: "Refusing to overwrite the original image"
        case .cannotRead: "The image could not be read"
        case .cannotCreateDestination: "The clean image could not be created"
        case .cannotWrite: "The clean image could not be saved"
        }
    }
}

struct ImageCleaner {
    static let supportedTypes: [UTType] = [.jpeg, .png, .heic, .tiff, .gif, .webP]
    private static let supportedExtensions: Set<String> = [
        "jpg", "jpeg", "jpe", "png", "heic", "heif", "tif", "tiff", "gif", "webp"
    ]

    static func isSupported(_ url: URL) -> Bool {
        if supportedExtensions.contains(url.pathExtension.lowercased()) { return true }
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return supportedTypes.contains { type.conforms(to: $0) }
    }

    /// Builds a privacy-focused inventory of metadata that cleaning will remove,
    /// while tracking image properties that must survive the rewrite.
    static func inspect(_ url: URL) throws -> MetadataReport {
        guard isSupported(url) else { throw CleanError.unsupportedFile }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw CleanError.cannotRead
        }

        var entries: [MetadataEntry] = []
        var structural: [StructuralProperty] = []

        if let properties = CGImageSourceCopyProperties(source, nil) {
            collect(properties as NSDictionary, namespace: "Container", frame: nil, entries: &entries, structural: &structural)
        }

        for index in 0..<CGImageSourceGetCount(source) {
            if let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) {
                collect(properties as NSDictionary, namespace: "Image", frame: index, entries: &entries, structural: &structural)
            }
            collectMetadataTags(from: source, at: index, entries: &entries)
        }

        entries = unique(entries).sorted(by: entrySort)
        structural = Array(Dictionary(grouping: structural, by: \.comparisonKey).compactMap { $0.value.first })
            .sorted { ($0.frame ?? -1, $0.name) < ($1.frame ?? -1, $1.name) }
        return MetadataReport(entries: entries, structuralProperties: structural)
    }

    static func verify(
        source: MetadataReport,
        cleanedURL: URL,
        postCleanMetadata: PostCleanMetadata = .empty
    ) throws -> MetadataVerification {
        let output = try inspect(cleanedURL)
        let outputByKey = Dictionary(grouping: output.entries, by: \.comparisonKey)
        let sourceKeys = Set(source.entries.map(\.comparisonKey))
        let requestedValues = postCleanMetadata.requestedValues
        let added = output.entries.filter { entry in
            entry.category == .authorship && requestedValues.contains { entry.value.contains($0) }
        }
        let addedKeys = Set(added.map(\.comparisonKey))
        let remaining = source.entries.filter {
            outputByKey[$0.comparisonKey] != nil && !addedKeys.contains($0.comparisonKey)
        }
        let remainingKeys = Set(remaining.map(\.comparisonKey))
        let removed = source.entries.filter { !remainingKeys.contains($0.comparisonKey) }
        let unexpected = output.entries.filter {
            !sourceKeys.contains($0.comparisonKey) && !addedKeys.contains($0.comparisonKey)
        }
        let missingRequestedValues = requestedValues.filter { requested in
            !added.contains { $0.value.contains(requested) }
        }.sorted()

        let outputStructure = Dictionary(uniqueKeysWithValues: output.structuralProperties.map { ($0.comparisonKey, $0) })
        let checks = source.structuralProperties.map { property -> StructuralCheck in
            guard let result = outputStructure[property.comparisonKey] else {
                return StructuralCheck(property: property, status: .missing)
            }
            return StructuralCheck(
                property: property,
                status: result.value == property.value ? .retained : .changed(output: result.value)
            )
        }
        return MetadataVerification(
            removed: removed,
            remaining: remaining,
            added: added,
            unexpected: unexpected,
            missingRequestedValues: missingRequestedValues,
            structuralChecks: checks
        )
    }

    /// Returns supported, non-hidden image files directly inside a folder.
    /// Child directories are intentionally not traversed.
    static func images(in directory: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isHiddenKey]
        return try FileManager.default
            .contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
            .filter { url in
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true,
                      values.isHidden != true else { return false }
                return isSupported(url)
            }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Rewrites the image container with an empty metadata dictionary. ImageIO
    /// uses a lossless copy where supported and a decoded-frame fallback for
    /// other formats. Originals are never used as destination files.
    static func clean(
        source sourceURL: URL,
        destination destinationURL: URL,
        adding postCleanMetadata: PostCleanMetadata = .empty
    ) throws {
        guard isSupported(sourceURL) else { throw CleanError.unsupportedFile }
        guard sourceURL.standardizedFileURL != destinationURL.standardizedFileURL else {
            throw CleanError.wouldOverwriteOriginal
        }
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
              let type = CGImageSourceGetType(source) else {
            throw CleanError.cannotRead
        }

        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0,
              let destination = CGImageDestinationCreateWithURL(
                destinationURL as CFURL,
                type,
                frameCount,
                nil
              ) else {
            throw CleanError.cannotCreateDestination
        }

        // ImageIO can rewrite supported containers losslessly while replacing
        // their metadata packet. This avoids a second lossy JPEG compression.
        let options: [CFString: Any] = [
            kCGImageDestinationMetadata: outputMetadata(postCleanMetadata, source: source),
            kCGImageDestinationMergeMetadata: false,
            kCGImageMetadataShouldExcludeXMP: true,
            kCGImageMetadataShouldExcludeGPS: true
        ]
        var copyError: Unmanaged<CFError>?
        if CGImageDestinationCopyImageSource(destination, source, options as CFDictionary, &copyError) {
            return
        }

        // Some animated/less common containers cannot be copied losslessly.
        // Re-encode their decoded frames with only animation timing retained.
        try? FileManager.default.removeItem(at: destinationURL)
        guard let fallback = CGImageDestinationCreateWithURL(
            destinationURL as CFURL,
            type,
            frameCount,
            nil
        ) else { throw CleanError.cannotCreateDestination }

        let containerTiming = animationContainerProperties(from: source)
        if !containerTiming.isEmpty {
            CGImageDestinationSetProperties(fallback, containerTiming as CFDictionary)
        }

        for index in 0..<frameCount {
            guard let image = CGImageSourceCreateImageAtIndex(source, index, nil) else {
                throw CleanError.cannotRead
            }
            var properties = animationTiming(from: source, at: index)
            if let orientation = orientation(from: source, at: index) {
                properties[kCGImagePropertyOrientation] = orientation
            }
            let tiff = tiffProperties(postCleanMetadata)
            if !tiff.isEmpty { properties[kCGImagePropertyTIFFDictionary] = tiff }
            CGImageDestinationAddImage(fallback, image, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(fallback) else {
            try? FileManager.default.removeItem(at: destinationURL)
            throw CleanError.cannotWrite
        }
    }

    static func uniqueDestination(for source: URL, in directory: URL) -> URL {
        let base = source.deletingPathExtension().lastPathComponent + "_clean"
        let ext = source.pathExtension
        var candidate = directory.appendingPathComponent(base).appendingPathExtension(ext)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(base)_\(number)")
                .appendingPathExtension(ext)
            number += 1
        }
        return candidate
    }

    private static func animationTiming(from source: CGImageSource, at index: Int) -> [CFString: Any] {
        guard CGImageSourceGetCount(source) > 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        else { return [:] }

        var result: [CFString: Any] = [:]
        if let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any] {
            var safeGIF: [CFString: Any] = [:]
            safeGIF[kCGImagePropertyGIFDelayTime] = gif[kCGImagePropertyGIFDelayTime]
            safeGIF[kCGImagePropertyGIFUnclampedDelayTime] = gif[kCGImagePropertyGIFUnclampedDelayTime]
            result[kCGImagePropertyGIFDictionary] = safeGIF.compactMapValues { $0 }
        }
        if let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any] {
            var safePNG: [CFString: Any] = [:]
            safePNG[kCGImagePropertyAPNGDelayTime] = png[kCGImagePropertyAPNGDelayTime]
            safePNG[kCGImagePropertyAPNGUnclampedDelayTime] = png[kCGImagePropertyAPNGUnclampedDelayTime]
            result[kCGImagePropertyPNGDictionary] = safePNG.compactMapValues { $0 }
        }
        return result
    }

    private static func animationContainerProperties(from source: CGImageSource) -> [CFString: Any] {
        guard let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else { return [:] }
        var result: [CFString: Any] = [:]
        if let gif = properties[kCGImagePropertyGIFDictionary] as? [CFString: Any],
           let loopCount = gif[kCGImagePropertyGIFLoopCount] {
            result[kCGImagePropertyGIFDictionary] = [kCGImagePropertyGIFLoopCount: loopCount]
        }
        if let png = properties[kCGImagePropertyPNGDictionary] as? [CFString: Any],
           let loopCount = png[kCGImagePropertyAPNGLoopCount] {
            result[kCGImagePropertyPNGDictionary] = [kCGImagePropertyAPNGLoopCount: loopCount]
        }
        return result
    }

    private static func outputMetadata(
        _ values: PostCleanMetadata,
        source: CGImageSource
    ) -> CGMutableImageMetadata {
        let metadata = CGImageMetadataCreateMutable()
        if let orientation = orientation(from: source, at: 0) {
            CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Orientation" as CFString, orientation as CFTypeRef)
        }
        if !values.normalizedAuthor.isEmpty {
            CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Artist" as CFString, values.normalizedAuthor as CFString)
            CGImageMetadataSetValueWithPath(metadata, nil, "dc:creator[0]" as CFString, values.normalizedAuthor as CFString)
        }
        if !values.normalizedCopyright.isEmpty {
            CGImageMetadataSetValueWithPath(metadata, nil, "tiff:Copyright" as CFString, values.normalizedCopyright as CFString)
            CGImageMetadataSetValueWithPath(metadata, nil, "dc:rights[en]" as CFString, values.normalizedCopyright as CFString)
        }
        return metadata
    }

    private static func orientation(from source: CGImageSource, at index: Int) -> Any? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] else {
            return nil
        }
        return properties[kCGImagePropertyOrientation]
    }

    private static func tiffProperties(_ values: PostCleanMetadata) -> [CFString: Any] {
        var result: [CFString: Any] = [:]
        if !values.normalizedAuthor.isEmpty { result[kCGImagePropertyTIFFArtist] = values.normalizedAuthor }
        if !values.normalizedCopyright.isEmpty { result[kCGImagePropertyTIFFCopyright] = values.normalizedCopyright }
        return result
    }

    private static func collect(
        _ dictionary: NSDictionary,
        namespace: String,
        frame: Int?,
        entries: inout [MetadataEntry],
        structural: inout [StructuralProperty]
    ) {
        for (rawKey, value) in dictionary {
            let key = String(describing: rawKey)
            if shouldIgnore(key) { continue }
            let nextNamespace = namespace == "Image" || namespace == "Container"
                ? cleanedNamespace(key, fallback: namespace)
                : namespace

            if let nested = value as? NSDictionary {
                collect(nested, namespace: nextNamespace, frame: frame, entries: &entries, structural: &structural)
            } else if let items = value as? NSArray, items.contains(where: { $0 is NSDictionary }) {
                for item in items {
                    if let nested = item as? NSDictionary {
                        collect(nested, namespace: nextNamespace, frame: frame, entries: &entries, structural: &structural)
                    }
                }
            } else if isStructural(key) {
                structural.append(StructuralProperty(name: displayName(key), value: displayValue(value), frame: frame))
            } else {
                entries.append(MetadataEntry(
                    category: category(for: key, namespace: nextNamespace),
                    namespace: nextNamespace,
                    name: displayName(key),
                    value: displayValue(value),
                    frame: frame
                ))
            }
        }
    }

    private static func collectMetadataTags(
        from source: CGImageSource,
        at index: Int,
        entries: inout [MetadataEntry]
    ) {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, index, nil),
              let tags = CGImageMetadataCopyTags(metadata) as? [CGImageMetadataTag]
        else { return }

        for tag in tags {
            let name = (CGImageMetadataTagCopyName(tag) as String?) ?? "Unnamed field"
            let prefix = (CGImageMetadataTagCopyPrefix(tag) as String?) ?? "XMP"
            let normalizedPrefix = prefix.lowercased()
            if shouldIgnore(name) || isStructural(name) || normalizedPrefix.contains("exif") || normalizedPrefix == "tiff" {
                continue
            }
            let namespace = (CGImageMetadataTagCopyNamespace(tag) as String?) ?? prefix
            guard let value = CGImageMetadataTagCopyValue(tag) else { continue }
            entries.append(MetadataEntry(
                category: category(for: name, namespace: prefix),
                namespace: namespace == prefix ? prefix.uppercased() : "\(prefix.uppercased()) · \(namespace)",
                name: displayName(name),
                value: displayValue(value),
                frame: index
            ))
        }
    }

    private static func unique(_ entries: [MetadataEntry]) -> [MetadataEntry] {
        var seen = Set<String>()
        return entries.filter { seen.insert($0.id).inserted }
    }

    private static func entrySort(_ lhs: MetadataEntry, _ rhs: MetadataEntry) -> Bool {
        let leftCategory = MetadataCategory.allCases.firstIndex(of: lhs.category) ?? 0
        let rightCategory = MetadataCategory.allCases.firstIndex(of: rhs.category) ?? 0
        return (leftCategory, lhs.frame ?? -1, lhs.namespace, lhs.name) <
            (rightCategory, rhs.frame ?? -1, rhs.namespace, rhs.name)
    }

    private static func cleanedNamespace(_ key: String, fallback: String) -> String {
        let stripped = key.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
        let known = ["GPS", "Exif", "ExifAux", "TIFF", "IPTC", "XMP", "JFIF", "PNG", "GIF", "WebP", "HEICS", "DNG", "8BIM"]
        return known.first { stripped.localizedCaseInsensitiveContains($0) } ?? fallback
    }

    private static func isStructural(_ key: String) -> Bool {
        let normalized = key.lowercased().filter(\.isLetter)
        return [
            "pixelwidth", "pixelheight", "depth", "colormodel", "hasalpha",
            "canvaspixelwidth", "canvaspixelheight", "hasglobalcolormap",
            "orientation", "profilename", "isfloat", "isindexed",
            "jfifversion", "densityunit", "xdensity", "ydensity",
            "chromaticities", "gamma", "interlacetype", "srgbintent",
            "delaytime", "unclampeddelaytime", "loopcount",
            "gifdelaytime", "gifunclampeddelaytime", "gifloopcount",
            "apngdelaytime", "apngunclampeddelaytime", "apngloopcount"
        ].contains(normalized)
    }

    private static func shouldIgnore(_ key: String) -> Bool {
        let normalized = key.lowercased().filter(\.isLetter)
        return [
            "filesize", "primaryimage", "imagescount", "hasiim",
            "pixelxdimension", "pixelydimension"
        ].contains(normalized)
    }

    private static func category(for key: String, namespace: String) -> MetadataCategory {
        let text = "\(namespace) \(key)".lowercased()
        if containsAny(text, ["gps", "location", "latitude", "longitude", "altitude", "destination", "sublocation", "city", "country"]) {
            return .location
        }
        if containsAny(text, ["make", "model", "lens", "camera", "exposure", "aperture", "fnumber", "iso", "focal", "flash", "whitebalance", "metering", "shutter"]) {
            return .camera
        }
        if containsAny(text, ["date", "time", "created", "modified", "timestamp"]) {
            return .dateTime
        }
        if containsAny(text, ["author", "artist", "byline", "copyright", "rights", "owner", "creator", "credit", "comment", "caption", "description", "keyword", "headline", "title"]) {
            return .authorship
        }
        if containsAny(text, ["software", "history", "tool", "documentid", "instanceid", "originaldocumentid", "edit", "workflow", "derivedfrom", "photoshop"]) {
            return .editing
        }
        return .technical
    }

    private static func containsAny(_ value: String, _ needles: [String]) -> Bool {
        needles.contains { value.contains($0) }
    }

    private static func displayName(_ key: String) -> String {
        key.trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
            .replacingOccurrences(of: "_", with: " ")
    }

    private static func displayValue(_ value: Any) -> String {
        if let date = value as? Date { return date.formatted(date: .abbreviated, time: .standard) }
        if let data = value as? Data { return "Binary data (\(data.count) bytes)" }
        let cfValue = value as CFTypeRef
        if CFGetTypeID(cfValue) == CGImageMetadataTagGetTypeID() {
            let tag = unsafeBitCast(cfValue, to: CGImageMetadataTag.self)
            if let nestedValue = CGImageMetadataTagCopyValue(tag) {
                return displayValue(nestedValue)
            }
        }
        if let array = value as? NSArray { return array.map(displayValue).joined(separator: ", ") }
        return String(describing: value)
    }
}
