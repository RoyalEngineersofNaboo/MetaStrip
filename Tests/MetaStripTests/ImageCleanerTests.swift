import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import MetaStrip

final class ImageCleanerTests: XCTestCase {
    func testFolderScanIncludesSupportedFilesAndSkipsEverythingElse() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = directory.appendingPathComponent("Nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        FileManager.default.createFile(atPath: directory.appendingPathComponent("one.JPG").path, contents: Data())
        FileManager.default.createFile(atPath: directory.appendingPathComponent("two.png").path, contents: Data())
        FileManager.default.createFile(atPath: directory.appendingPathComponent("notes.txt").path, contents: Data())
        FileManager.default.createFile(atPath: nested.appendingPathComponent("nested.jpg").path, contents: Data())

        let results = try ImageCleaner.images(in: directory).map(\.lastPathComponent)
        XCTAssertEqual(results, ["one.JPG", "two.png"])
    }

    func testCleanerRefusesToOverwriteItsSource() throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        FileManager.default.createFile(atPath: image.path, contents: Data())
        defer { try? FileManager.default.removeItem(at: image) }

        XCTAssertThrowsError(try ImageCleaner.clean(source: image, destination: image)) { error in
            guard case CleanError.wouldOverwriteOriginal = error else {
                return XCTFail("Expected overwrite protection, got \(error)")
            }
        }
    }

    func testUniqueDestinationDoesNotOverwriteExistingFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let source = directory.appendingPathComponent("photo.jpg")
        let first = directory.appendingPathComponent("photo_clean.jpg")
        FileManager.default.createFile(atPath: first.path, contents: Data())

        XCTAssertEqual(ImageCleaner.uniqueDestination(for: source, in: directory).lastPathComponent, "photo_clean_2.jpg")
    }

    func testCleaningRemovesGPSMetadata() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("source.jpg")
        let cleanURL = directory.appendingPathComponent("clean.jpg")
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(sourceURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let properties: [CFString: Any] = [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.7749,
                kCGImagePropertyGPSLongitude: -122.4194
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        try ImageCleaner.clean(source: sourceURL, destination: cleanURL)
        let cleaned = CGImageSourceCreateWithURL(cleanURL as CFURL, nil)!
        let cleanedProperties = CGImageSourceCopyPropertiesAtIndex(cleaned, 0, nil) as? [CFString: Any]
        XCTAssertNil(cleanedProperties?[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(cleanedProperties?[kCGImagePropertyOrientation] as? Int, 6)
    }

    func testInspectionAndVerificationReportRemovedMetadataAndRetainedStructure() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("source.jpg")
        let cleanURL = directory.appendingPathComponent("clean.jpg")
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil,
            width: 8,
            height: 6,
            bitsPerComponent: 8,
            bytesPerRow: 32,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(
            sourceURL as CFURL,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        )!
        let properties: [CFString: Any] = [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 37.7749,
                kCGImagePropertyGPSLongitude: -122.4194
            ],
            kCGImagePropertyTIFFDictionary: [
                kCGImagePropertyTIFFMake: "Example Camera",
                kCGImagePropertyTIFFDateTime: "2026:09:04 10:30:00"
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let preview = try ImageCleaner.inspect(sourceURL)
        XCTAssertTrue(preview.entries.contains { $0.category == .location })
        XCTAssertTrue(preview.entries.contains { $0.category == .camera })
        XCTAssertTrue(preview.entries.contains { $0.category == .dateTime })
        XCTAssertTrue(preview.structuralProperties.contains { $0.name.localizedCaseInsensitiveContains("PixelWidth") })

        let attribution = PostCleanMetadata(author: "Sample Author", copyright: "© 2026 Sample Author")
        try ImageCleaner.clean(source: sourceURL, destination: cleanURL, adding: attribution)
        let verification = try ImageCleaner.verify(
            source: preview,
            cleanedURL: cleanURL,
            postCleanMetadata: attribution
        )

        XCTAssertTrue(verification.removed.contains { $0.category == .location })
        XCTAssertTrue(verification.added.contains { $0.value == "Sample Author" })
        XCTAssertTrue(verification.added.contains { $0.value == "© 2026 Sample Author" })
        XCTAssertTrue(verification.remaining.isEmpty)
        XCTAssertTrue(verification.missingRequestedValues.isEmpty)
        XCTAssertTrue(verification.isSuccessful)
        XCTAssertTrue(verification.structuralChecks.allSatisfy {
            if case .retained = $0.status { true } else { false }
        })
    }
}
