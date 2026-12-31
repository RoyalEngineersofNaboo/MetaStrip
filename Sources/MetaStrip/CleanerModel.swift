import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

@MainActor
final class CleanerModel: ObservableObject {
    struct Item: Identifiable {
        enum State { case ready, cleaning, done(URL, MetadataVerification), failed(String) }
        enum InspectionState { case loading, loaded(MetadataReport), failed(String) }

        let id = UUID()
        let url: URL
        var state: State = .ready
        var inspection: InspectionState = .loading
    }

    @Published var items: [Item] = []
    @Published var outputDirectory: URL?
    @Published var sourceDirectory: URL?
    @Published var skippedFileCount = 0
    @Published var folderError: String?
    @Published var isWorking = false
    @Published var postCleanAuthor = ""
    @Published var postCleanCopyright = ""

    var readyCount: Int { items.filter { if case .ready = $0.state { true } else { false } }.count }

    func add(_ urls: [URL]) {
        let existing = Set(items.map { $0.url.standardizedFileURL })
        let additions = urls
            .filter(ImageCleaner.isSupported)
            .filter { !existing.contains($0.standardizedFileURL) }
            .map { Item(url: $0) }
        items.append(contentsOf: additions)
        inspect(additions.map(\.id))
    }

    func addDirectory(_ directory: URL) {
        do {
            let allEntries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
            let images = try ImageCleaner.images(in: directory)
            sourceDirectory = directory
            outputDirectory = directory.appendingPathComponent("MetaStrip Output", isDirectory: true)
            skippedFileCount = max(0, allEntries.count - images.count)
            folderError = nil
            items = images.map { Item(url: $0) }
            inspect(items.map(\.id))
        } catch {
            items = []
            skippedFileCount = 0
            folderError = error.localizedDescription
        }
    }

    func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ImageCleaner.supportedTypes
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    func chooseSourceDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Folder"
        panel.message = "Choose one folder. Supported images directly inside it will be added."
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        addDirectory(directory)
    }

    func acceptInput(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            addDirectory(url)
        } else {
            add([url])
        }
    }

    func loadCommandLineInput() {
        let candidates = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        guard let path = candidates.first else { return }
        acceptInput(URL(fileURLWithPath: path))
    }

    func chooseOutputDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        guard panel.runModal() == .OK else { return }
        outputDirectory = panel.url
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
    }

    func cleanAll() {
        guard !isWorking, readyCount > 0 else { return }
        isWorking = true
        let pendingIDs = items.filter { isReady($0.state) }.map(\.id)
        let postCleanMetadata = PostCleanMetadata(
            author: postCleanAuthor,
            copyright: postCleanCopyright
        )
        Task {
            for id in pendingIDs {
                guard let index = items.firstIndex(where: { $0.id == id }) else { continue }
                items[index].state = .cleaning
                let source = items[index].url
                let folder = outputDirectory ?? source.deletingLastPathComponent()
                let destination = ImageCleaner.uniqueDestination(for: source, in: folder)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let result = try await Task.detached {
                        let preview = try ImageCleaner.inspect(source)
                        try ImageCleaner.clean(
                            source: source,
                            destination: destination,
                            adding: postCleanMetadata
                        )
                        let verification = try ImageCleaner.verify(
                            source: preview,
                            cleanedURL: destination,
                            postCleanMetadata: postCleanMetadata
                        )
                        return (preview, verification)
                    }.value
                    guard let currentIndex = items.firstIndex(where: { $0.id == id }) else { continue }
                    items[currentIndex].inspection = .loaded(result.0)
                    items[currentIndex].state = .done(destination, result.1)
                } catch {
                    guard let currentIndex = items.firstIndex(where: { $0.id == id }) else { continue }
                    items[currentIndex].state = .failed(error.localizedDescription)
                }
            }
            isWorking = false
        }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func isReady(_ state: Item.State) -> Bool {
        if case .ready = state { return true }
        return false
    }

    private func inspect(_ ids: [UUID]) {
        for id in ids {
            guard let url = items.first(where: { $0.id == id })?.url else { continue }
            Task {
                do {
                    let report = try await Task.detached { try ImageCleaner.inspect(url) }.value
                    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
                    items[index].inspection = .loaded(report)
                } catch {
                    guard let index = items.firstIndex(where: { $0.id == id }) else { return }
                    items[index].inspection = .failed(error.localizedDescription)
                }
            }
        }
    }
}
