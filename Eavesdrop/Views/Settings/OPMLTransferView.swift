import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Declared in Info.plist; without it the save sheet appends ".xml".
    static var opml: UTType { UTType(importedAs: "org.opml.opml") }

    /// Accept OPML plus the types other apps mislabel their exports as.
    static let opmlImportTypes: [UTType] = [.opml, .xml, .plainText, .data]
}

/// Wraps the generated XML so the system's save sheet can write the OPML file.
struct OPMLDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.opml, .xml, .plainText] }
    static var writableContentTypes: [UTType] { [.opml] }

    var text: String

    init(text: String) {
        self.text = text
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents,
              let string = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        text = string
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

/// Export subscriptions to OPML, or import someone else's.
struct OPMLTransferView: View {
    @Environment(LibraryStore.self) private var library
    @Query private var podcasts: [Podcast]
    @Query private var folders: [Folder]

    @Environment(OPMLImportCoordinator.self) private var importer

    @State private var isExporting = false
    @State private var isPickingFile = false
    @State private var document: OPMLDocument?
    @State private var exportError: String?
    @AppStorage("opml.recreateFolders") private var recreateFolders = true

    var body: some View {
        Form {
            Section {
                Toggle("Recreate folders", isOn: $recreateFolders)

                Button {
                    isPickingFile = true
                } label: {
                    Label("Import OPML…", systemImage: "square.and.arrow.down")
                }
                .disabled(importer.isImporting)
            } header: {
                Text("Import")
            } footer: {
                Text("Feeds already in your library are skipped, so importing the same file twice is harmless. A container outline like Overcast's and Pocket Casts' “feeds” wrapper is ignored rather than becoming a folder.")
            }

            if importer.isImporting {
                progressSection
            }

            if let message = importer.errorText {
                Section {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }

            if let summary = importer.summary, !importer.isImporting {
                resultSection(summary)
            }

            Section {
                Button {
                    document = OPMLDocument(text: OPMLService.export(podcasts: podcasts, folders: folders))
                    isExporting = true
                } label: {
                    Label("Export OPML", systemImage: "square.and.arrow.up")
                }
                .disabled(podcasts.isEmpty)
            } header: {
                Text("Export")
            } footer: {
                Text(podcasts.isEmpty
                     ? "Follow a podcast first and it will be included in the export."
                     : "Saves \(podcasts.count) subscription\(podcasts.count == 1 ? "" : "s") as a standard .opml file that any podcast app can read. Folders become nested outlines.")
            }

            if let exportError {
                Section {
                    Label(exportError, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
        .trueBlackSurface()
        .navigationTitle("Subscriptions")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: .opml,
            defaultFilename: "Eavesdrop Subscriptions"
        ) { result in
            if case .failure(let error) = result {
                exportError = error.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $isPickingFile,
            allowedContentTypes: importTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    importer.start(url: url, library: library, recreateFolders: recreateFolders)
                }
            case .failure(let error):
                exportError = error.localizedDescription
            }
        }
    }

    /// Live progress. Survives leaving and re-entering this screen.
    private var progressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: importer.progressFraction)
                    .tint(Color.appAccent)

                HStack {
                    Text("\(importer.completed) of \(importer.total)")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    Text("\(Int(importer.progressFraction * 100))%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if let title = importer.currentTitle {
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 4)

            Button("Stop Importing", systemImage: "stop.circle", role: .destructive) {
                importer.cancel()
            }
        } header: {
            Text("Importing")
        } footer: {
            Text("You can leave this screen — the import keeps running and progress will still be here when you come back.")
        }
    }

    @ViewBuilder
    private func resultSection(_ summary: OPMLImportCoordinator.Summary) -> some View {
        Section {
            LabeledContent("Added", value: "\(summary.added.count)")
            LabeledContent("Already followed", value: "\(summary.alreadyFollowed.count)")
            LabeledContent("Failed", value: "\(summary.failed.count)")

            Button("Dismiss") { importer.dismissSummary() }
        } header: {
            Text(summary.wasCancelled ? "Import Stopped" : "Last Import")
        } footer: {
            Text("Finished \(summary.finishedAt.formatted(.relative(presentation: .named))) in \(Episode.durationFormatter(summary.duration)).")
        }

        if !summary.failed.isEmpty {
            Section("Couldn't Add") {
                ForEach(summary.failed) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(item.reason)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            }
        }
    }

    private var importTypes: [UTType] { UTType.opmlImportTypes }

}
