import SwiftData
import SwiftUI

/// Creates a folder or edits an existing one, including which podcasts belong to it.
struct FolderEditorSheet: View {
    var folder: Folder?
    var preselected: [Podcast]
    var onSave: (Folder) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Query(sort: \Podcast.title) private var podcasts: [Podcast]

    @State private var name = ""
    @State private var symbol = "folder.fill"
    @FocusState private var nameFocused: Bool
    @State private var tint: TintName = .indigo
    @State private var members: Set<String> = []
    @State private var podcastSearch = ""
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: symbol)
                            .font(.title2)
                            .foregroundStyle(.white)
                            .frame(width: 52, height: 52)
                            .background(Color.appAccent.gradient, in: .rect(cornerRadius: 14))

                        TextField("Folder name", text: $name)
                            .font(.title3.weight(.semibold))
                            .textInputAutocapitalization(.words)
                            .focused($nameFocused)
                            // Fills the row, so the field's own tap target is the
                            // whole width rather than the width of the text in it.
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 4)
                    // And the rest of the row hands the tap on.
                    .contentShape(.rect)
                    .onTapGesture { nameFocused = true }
                }

                Section {
                    // Same field, in the same place, as the playlist editor's. A
                    // hundred shows is a long way to scroll to find one, and this
                    // sheet had the same list with no way to narrow it.
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                        TextField("Search podcasts", text: $podcastSearch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !podcastSearch.isEmpty {
                            Button {
                                podcastSearch = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .font(.subheadline)

                    ForEach(filteredPodcasts) { podcast in
                        Button {
                            toggle(podcast)
                        } label: {
                            HStack(spacing: 12) {
                                ArtworkView(url: podcast.artworkImageURL, cornerRadius: 8)
                                    .frame(width: 40, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(podcast.title)
                                        .lineLimit(1)
                                    if let existing = podcast.folder, existing != folder {
                                        Text("In \(existing.name)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Image(systemName: members.contains(podcast.feedURL) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(members.contains(podcast.feedURL) ? Color.appAccent : .secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if filteredPodcasts.isEmpty, !podcastSearch.isEmpty {
                        Text("No podcast matches “\(podcastSearch)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Podcasts (\(members.count) selected)")
                } footer: {
                    Text("A podcast lives in one folder at a time. Moving it here removes it from its current folder.")
                }
            }
            .navigationTitle(folder == nil ? "New Folder" : "Edit Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task { load() }
        }
    }

    /// Podcasts already in this folder stay visible while searching, so ticking
    /// one off doesn't make it vanish from under your finger.
    private var filteredPodcasts: [Podcast] {
        let query = podcastSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return podcasts }
        let matched = Set(LibrarySearch.matches(query, in: podcasts).map(\.feedURL))
        // Filtered rather than taking the matches directly, to keep the list in the
        // title order the query already put it in.
        return podcasts.filter { matched.contains($0.feedURL) || members.contains($0.feedURL) }
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true

        if let folder {
            name = folder.name
            symbol = folder.symbol
            tint = folder.tint
            members = Set(folder.podcasts.map(\.feedURL))
        } else {
            members = Set(preselected.map(\.feedURL))
            if name.isEmpty, let first = preselected.first, preselected.count == 1 {
                name = first.title
            }
        }
    }

    private func toggle(_ podcast: Podcast) {
        if members.contains(podcast.feedURL) {
            members.remove(podcast.feedURL)
        } else {
            members.insert(podcast.feedURL)
        }
    }

    private func save() {
        let chosen = podcasts.filter { members.contains($0.feedURL) }
        let trimmed = name.trimmingCharacters(in: .whitespaces)

        if let folder {
            folder.name = trimmed
            folder.symbol = symbol
            folder.tintName = tint.rawValue
            // Detach anything that was unticked, then attach the current set.
            for podcast in folder.podcasts where !members.contains(podcast.feedURL) {
                podcast.folder = nil
            }
            for podcast in chosen { podcast.folder = folder }
            library.save()
            onSave(folder)
        } else if let created = library.createFolder(name: trimmed, symbol: symbol, tint: tint, podcasts: chosen) {
            onSave(created)
        }
        dismiss()
    }
}

/// Follow a podcast by pasting its feed address.
struct AddByURLSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library

    @State private var urlText = ""
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var addedTitle: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/feed.xml", text: $urlText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { Task { await add() } }
                } header: {
                    Text("Feed address")
                } footer: {
                    Text("Paste an RSS or Atom podcast feed. `feed://` and `itpc://` links work too.")
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.callout)
                    }
                }

                if let addedTitle {
                    Section {
                        Label("Now following \(addedTitle)", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.callout)
                    }
                }
            }
            .navigationTitle("Add Podcast")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isWorking {
                        ProgressView()
                    } else {
                        Button("Add") { Task { await add() } }
                            .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func add() async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        addedTitle = nil
        defer { isWorking = false }

        do {
            let podcast = try await library.subscribe(feedURL: urlText)
            addedTitle = podcast.title
            try? await Task.sleep(for: .milliseconds(700))
            dismiss()
            library.requestSetup(for: podcast)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

// MARK: - Shared pickers

/// Two rows of icons and a More button, rather than the whole catalogue inline.
