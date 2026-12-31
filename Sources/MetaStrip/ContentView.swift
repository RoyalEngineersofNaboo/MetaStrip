import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = CleanerModel()
    @State private var isDropTargeted = false
    @State private var didLoadCommandLineInput = false
    @State private var expandedPreviews: Set<UUID> = []
    @State private var expandedVerifications: Set<UUID> = []

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(nsColor: .windowBackgroundColor), Color.accentColor.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            VStack(spacing: 22) {
                header
                dropZone
                if model.items.isEmpty { helpPanel }
                else {
                    fileList
                    postCleanPanel
                }
                Spacer(minLength: 0)
                footer
                licenseNotice
            }
            .padding(28)
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted, perform: handleDrop)
        .onAppear {
            guard !didLoadCommandLineInput else { return }
            didLoadCommandLineInput = true
            model.loadCommandLineInput()
        }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 5) {
                Text("MetaStrip")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
            Text("Clean every supported image in a folder without touching the originals.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "shield.lefthalf.filled")
                .font(.system(size: 32))
                .foregroundStyle(.tint)
        }
    }

    private var dropZone: some View {
        VStack(spacing: 13) {
            Image(systemName: isDropTargeted ? "arrow.down.circle.fill" : "photo.on.rectangle.angled")
                .font(.system(size: 42))
                .foregroundStyle(.tint)
                .symbolEffect(.bounce, value: isDropTargeted)
            Text(isDropTargeted ? "Drop to add" : "Drop a folder or images here")
                .font(.title3.weight(.semibold))
            Text("JPEG, PNG, HEIC, TIFF, GIF, and WebP")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack {
                Button("Choose Folder…") { model.chooseSourceDirectory() }
                    .buttonStyle(.borderedProminent)
                Button("Choose Images…") { model.chooseImages() }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(isDropTargeted ? Color.accentColor : .secondary.opacity(0.28), style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1, dash: [7]))
        }
    }

    private var helpPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("How to use MetaStrip", systemImage: "questionmark.circle.fill")
                .font(.headline)
            helpRow(number: "1", text: "Drop one folder above or click Choose Folder.")
            helpRow(number: "2", text: "MetaStrip adds supported images directly inside it and skips everything else.")
            helpRow(number: "3", text: "Expand a pre-clean preview to review metadata and retained image structure.")
            helpRow(number: "4", text: "Optionally enter bulk Author and Copyright values, then click Remove Metadata.")
            helpRow(number: "5", text: "Expand the post-clean log to verify removals, additions, and structural properties.")
            Text("Your original files are never renamed, moved, or modified. Nested folders are not scanned.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            if let error = model.folderError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if model.sourceDirectory != nil, model.skippedFileCount > 0 {
                Label("No supported images found; \(model.skippedFileCount) item(s) skipped.", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.background.opacity(0.62), in: RoundedRectangle(cornerRadius: 14))
    }

    private func helpRow(number: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number)
                .font(.caption.bold())
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.14), in: Circle())
            Text(text).font(.subheadline)
        }
    }

    private var fileList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(model.items) { item in
                    fileRow(item)
                }
            }
        }
        .frame(maxHeight: 390)
    }

    private func fileRow(_ item: CleanerModel.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .scaledToFit()
                            .frame(width: 34, height: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.url.lastPathComponent).lineLimit(1)
                            stateLabel(item.state)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if case let .done(url, _) = item.state {
                            Button("Show") { model.reveal(url) }
                                .buttonStyle(.borderless)
                        } else if case .cleaning = item.state {
                            ProgressView().controlSize(.small)
                        } else {
                            Button { model.remove(item.id) } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
            }
            inspectionView(item)
            if case let .done(_, verification) = item.state {
                verificationView(verification, itemID: item.id)
            }
        }
        .padding(11)
        .background(.background.opacity(0.72), in: RoundedRectangle(cornerRadius: 11))
    }

    @ViewBuilder
    private func inspectionView(_ item: CleanerModel.Item) -> some View {
        switch item.inspection {
        case .loading:
            Label("Inspecting metadata…", systemImage: "doc.text.magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
        case let .failed(message):
            Label("Preview unavailable: \(message)", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        case let .loaded(report):
            DisclosureGroup(isExpanded: expansionBinding(for: item.id, in: $expandedPreviews)) {
                metadataReportView(report)
                    .padding(.top, 7)
            } label: {
                Label(
                    report.entries.isEmpty
                        ? "No removable metadata found"
                        : "Pre-clean preview · \(report.entries.count) field(s) to remove",
                    systemImage: "eye"
                )
                .font(.caption.weight(.medium))
            }
        }
    }

    private var postCleanPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Add after cleaning (optional)", systemImage: "person.text.rectangle")
                .font(.headline)
            Text("These values are applied to every cleaned copy and identified as intentionally added in verification.")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                TextField("Author", text: $model.postCleanAuthor)
                TextField("Copyright", text: $model.postCleanCopyright)
            }
            .textFieldStyle(.roundedBorder)
            .disabled(model.isWorking)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            Button {
                model.chooseOutputDirectory()
            } label: {
                Label(model.outputDirectory?.lastPathComponent ?? "Next to originals", systemImage: "folder")
                    .lineLimit(1)
            }
            .help("Choose where clean copies are saved")

            Spacer()

            Text(statusText)
                .font(.subheadline)
                .foregroundStyle(.secondary)

            Button(model.isWorking ? "Cleaning…" : "Remove Metadata") {
                model.cleanAll()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.readyCount == 0 || model.isWorking)
        }
    }

    private var licenseNotice: some View {
        HStack(spacing: 4) {
            Text("© 2026 Michael Erwin · Licensed under")
            Link(
                "CC BY-SA 4.0",
                destination: URL(string: "https://creativecommons.org/licenses/by-sa/4.0/")!
            )
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var statusText: String {
        if model.items.isEmpty, model.sourceDirectory != nil {
            return "No supported images found"
        }
        if model.items.isEmpty { return "Originals are never modified" }
        if model.skippedFileCount > 0 {
            return "\(model.readyCount) ready · \(model.skippedFileCount) skipped"
        }
        return "\(model.readyCount) ready"
    }

    @ViewBuilder
    private func stateLabel(_ state: CleanerModel.Item.State) -> some View {
        switch state {
        case .ready: Text("Ready")
        case .cleaning: Text("Removing metadata…")
        case let .done(url, verification):
            Label(
                verification.isSuccessful
                    ? "Cleaned and verified · \(url.lastPathComponent)"
                    : "Cleaned with verification warnings · \(url.lastPathComponent)",
                systemImage: verification.isSuccessful ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
            )
            .foregroundStyle(verification.isSuccessful ? .green : .orange)
        case let .failed(message): Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }
    }

    @ViewBuilder
    private func metadataReportView(_ report: MetadataReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(MetadataCategory.allCases) { category in
                let entries = report.entries(in: category)
                if !entries.isEmpty {
                    metadataGroup(category.rawValue, entries: entries)
                }
            }

            if !report.structuralProperties.isEmpty {
                Divider()
                Label("Retained image structure", systemImage: "lock.shield")
                    .font(.caption.weight(.semibold))
                ForEach(report.structuralProperties) { property in
                    HStack(alignment: .firstTextBaseline) {
                        Text(property.name)
                        Spacer()
                        Text(property.value)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .font(.caption2)
                }
            }
        }
    }

    private func metadataGroup(_ title: String, entries: [MetadataEntry]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption.weight(.semibold))
            ForEach(entries) { entry in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.name)
                        Spacer()
                        Text(entry.value)
                            .lineLimit(2)
                            .multilineTextAlignment(.trailing)
                            .textSelection(.enabled)
                    }
                    Text(entry.locationLabel)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .font(.caption2)
            }
        }
    }

    private func verificationView(_ verification: MetadataVerification, itemID: UUID) -> some View {
        DisclosureGroup(isExpanded: expansionBinding(for: itemID, in: $expandedVerifications)) {
            VStack(alignment: .leading, spacing: 10) {
                if !verification.removed.isEmpty {
                    verificationSection("Removed", icon: "checkmark.circle", color: .green, entries: verification.removed)
                }
                if !verification.added.isEmpty {
                    verificationSection("Intentionally added", icon: "plus.circle", color: .blue, entries: verification.added)
                }
                if !verification.remaining.isEmpty {
                    verificationSection("Still present", icon: "exclamationmark.triangle", color: .orange, entries: verification.remaining)
                }
                if !verification.unexpected.isEmpty {
                    verificationSection("Unexpected output metadata", icon: "questionmark.circle", color: .orange, entries: verification.unexpected)
                }
                ForEach(verification.missingRequestedValues, id: \.self) { value in
                    Label("Requested value was not written: \(value)", systemImage: "xmark.circle")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
                structuralVerification(verification.structuralChecks)
            }
            .padding(.top, 7)
        } label: {
            Label(
                verification.isSuccessful ? "Post-clean verification passed" : "Post-clean verification needs review",
                systemImage: verification.isSuccessful ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(verification.isSuccessful ? .green : .orange)
        }
    }

    private func verificationSection(
        _ title: String,
        icon: String,
        color: Color,
        entries: [MetadataEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("\(title) · \(entries.count)", systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
            ForEach(MetadataCategory.allCases) { category in
                let matches = entries.filter { $0.category == category }
                if !matches.isEmpty { metadataGroup(category.rawValue, entries: matches) }
            }
        }
    }

    private func structuralVerification(_ checks: [StructuralCheck]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Structural properties", systemImage: "photo.badge.checkmark")
                .font(.caption.weight(.semibold))
            ForEach(checks) { check in
                HStack {
                    switch check.status {
                    case .retained:
                        Label(check.property.name, systemImage: "checkmark")
                            .foregroundStyle(.green)
                    case let .changed(output):
                        Label("\(check.property.name): \(check.property.value) → \(output)", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    case .missing:
                        Label("\(check.property.name) missing", systemImage: "xmark")
                            .foregroundStyle(.red)
                    }
                    Spacer()
                    Text(check.property.locationLabel).foregroundStyle(.tertiary)
                }
                .font(.caption2)
            }
        }
    }

    private func expansionBinding(for id: UUID, in set: Binding<Set<UUID>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(id) },
            set: { isExpanded in
                if isExpanded { set.wrappedValue.insert(id) }
                else { set.wrappedValue.remove(id) }
            }
        )
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let fileProviders = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        for provider in fileProviders {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { data, _ in
                let url: URL?
                if let data = data as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = data as? URL
                }
                if let url { Task { @MainActor in model.acceptInput(url) } }
            }
        }
        return !fileProviders.isEmpty
    }
}
