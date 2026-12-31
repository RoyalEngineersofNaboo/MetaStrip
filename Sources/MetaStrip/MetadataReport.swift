import Foundation

enum MetadataCategory: String, CaseIterable, Identifiable, Sendable {
    case location = "GPS Coordinates & Location"
    case camera = "Camera, Lens & Settings"
    case dateTime = "Creation Date & Time"
    case authorship = "Author, Copyright, Comments & Keywords"
    case editing = "Editing Software & Workflow History"
    case technical = "EXIF, TIFF, IPTC & XMP Fields"

    var id: String { rawValue }
}

struct MetadataEntry: Identifiable, Hashable, Sendable {
    let category: MetadataCategory
    let namespace: String
    let name: String
    let value: String
    let frame: Int?

    var id: String { comparisonKey + "\u{1f}" + value }

    var comparisonKey: String {
        "\(frame.map(String.init) ?? "container")\u{1f}\(namespace)\u{1f}\(name)"
    }

    var locationLabel: String {
        frame.map { "Frame \($0 + 1) · \(namespace)" } ?? namespace
    }
}

struct StructuralProperty: Identifiable, Hashable, Sendable {
    let name: String
    let value: String
    let frame: Int?

    var id: String { comparisonKey }

    var comparisonKey: String {
        "\(frame.map(String.init) ?? "container")\u{1f}\(name)"
    }

    var locationLabel: String {
        frame.map { "Frame \($0 + 1)" } ?? "Container"
    }
}

struct MetadataReport: Sendable {
    let entries: [MetadataEntry]
    let structuralProperties: [StructuralProperty]

    func entries(in category: MetadataCategory) -> [MetadataEntry] {
        entries.filter { $0.category == category }
    }
}

struct PostCleanMetadata: Equatable, Sendable {
    var author = ""
    var copyright = ""

    static let empty = PostCleanMetadata()

    var normalizedAuthor: String { author.trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedCopyright: String { copyright.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { normalizedAuthor.isEmpty && normalizedCopyright.isEmpty }
    var requestedValues: Set<String> { Set([normalizedAuthor, normalizedCopyright].filter { !$0.isEmpty }) }
}

struct StructuralCheck: Identifiable, Sendable {
    enum Status: Sendable {
        case retained
        case changed(output: String)
        case missing
    }

    let property: StructuralProperty
    let status: Status
    var id: String { property.id }
}

struct MetadataVerification: Sendable {
    let removed: [MetadataEntry]
    let remaining: [MetadataEntry]
    let added: [MetadataEntry]
    let unexpected: [MetadataEntry]
    let missingRequestedValues: [String]
    let structuralChecks: [StructuralCheck]

    var isSuccessful: Bool {
        remaining.isEmpty && unexpected.isEmpty && missingRequestedValues.isEmpty && structuralChecks.allSatisfy {
            if case .retained = $0.status { true } else { false }
        }
    }
}
