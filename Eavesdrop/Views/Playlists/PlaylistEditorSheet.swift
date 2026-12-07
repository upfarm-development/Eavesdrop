import SwiftData
import SwiftUI

struct PlaylistEditorSheet: View {
    var playlist: Playlist?

    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Environment(\.modelContext) private var context
    @Query(sort: \Podcast.title) private var podcasts: [Podcast]
    @Query(sort: [SortDescriptor(\Folder.name, comparator: .localizedStandard)])
    private var folders: [Folder]

    @State private var name = ""
    @State private var symbol = "list.star"
    @FocusState private var nameFocused: Bool
    @State private var tint: TintName = .pink
    @State private var includesAll = false
    @State private var members: Set<String> = []
    @State private var podcastSearch = ""
    @State private var onlyUnplayed = true
    @State private var onlyDownloaded = false
    @State private var onlyInProgress = false
    @State private var limit = 0
    @State private var sort: EpisodeSort = .newestFirst
    @State private var didLoad = false
    /// How many episodes match, derived on change rather than on every render.
    @State private var previewCount = 0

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

                        TextField("Playlist name", text: $name)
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

                // Ahead of Sources, because picking podcasts one by one leaves a
                // list as long as the library between here and the bottom of the
                // form, and anything below it is never seen.
                Section {
                    Toggle("Unplayed only", isOn: $onlyUnplayed)
                    Toggle("Downloaded only", isOn: $onlyDownloaded)
                    Toggle("Started but not finished", isOn: $onlyInProgress)
                } header: {
                    Text("Filters")
                }

                Section {
                    Picker("Order", selection: $sort) {
                        ForEach(EpisodeSort.allCases) { option in
                            Text(option.label).tag(option)
                        }
                    }

                    Stepper(
                        limit == 0 ? "No limit" : "Up to \(limit) episodes",
                        value: $limit,
                        in: 0...200,
                        step: 5
                    )
                } header: {
                    Text("Order & Length")
                } footer: {
                    Text(previewSummary)
                }

                Section {
                    Toggle("Every podcast in my library", isOn: $includesAll.animation(.snappy))
                } header: {
                    Text("Sources")
                } footer: {
                    Text(includesAll
                         ? "New podcasts you follow join this playlist automatically."
                         : "Pick exactly which podcasts feed this playlist.")
                }

                if !includesAll {
                    podcastPicker
                }

                if playlist != nil {
                    Section {
                        Button("Delete Playlist", systemImage: "trash", role: .destructive) {
                            if let playlist { library.deletePlaylist(playlist) }
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(playlist == nil ? "New Playlist" : "Edit Playlist")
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
            .task(id: previewKey) { recountMatches() }
        }
    }

    private var podcastPicker: some View {
        Section {
            if podcasts.isEmpty {
                Text("Follow a podcast first and it will show up here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    Button("Select All") { members = Set(podcasts.map(\.feedURL)) }
                    Spacer()
                    Button("Clear") { members.removeAll() }
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(Color.appAccent)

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

                // Folder shortcuts only make sense when browsing the whole list.
                ForEach(podcastSearch.isEmpty ? folders : []) { folder in
                    if !folder.podcasts.isEmpty {
                        Button {
                            toggleFolder(folder)
                        } label: {
                            HStack(spacing: 10) {
                                // The covers of what is inside, at the size the podcast rows below
                                // use.
                                StackedArtworkView(
                                    urls: folder.coverArtworkURLs,
                                    cornerRadius: 8,
                                    placeholderSymbol: "folder.fill",
                                    tint: .appAccent
                                )
                                .frame(width: 40, height: 40)

                                Text("All of \(folder.name)")
                                Spacer()
                                Text("\(folder.podcasts.count)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                // The row ticked its podcasts and then said nothing, so a tap that
                                // worked was indistinguishable from one that did not — you had to
                                // scroll the list below to find out.
                                Image(systemName: folderState(folder).symbol)
                                    .foregroundStyle(
                                        folderState(folder) == .none ? Color.secondary : Color.appAccent
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                ForEach(filteredPodcasts) { podcast in
                    Button {
                        toggle(podcast)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 8)
                                .frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(podcast.title).lineLimit(1)
                                Text("\(LibraryMetrics.shared.unplayedCount(for: podcast)) unplayed")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: members.contains(podcast.feedURL) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(members.contains(podcast.feedURL) ? Color.appAccent : .secondary)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            if filteredPodcasts.isEmpty, !podcastSearch.isEmpty {
                Text("No podcast matches “\(podcastSearch)”.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Podcasts (\(members.count) selected)")
        }
    }

    /// Selected podcasts stay visible while searching, so ticking something off
    /// doesn't make it vanish from under your finger.
    private var filteredPodcasts: [Podcast] {
        let query = podcastSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return podcasts }
        // `LibrarySearch` rather than `localizedCaseInsensitiveContains`, so this
        // field folds ø and æ the way Discover's does. Two search fields over the
        // same library disagreeing about what matches is its own small bug.
        let matched = Set(LibrarySearch.matches(query, in: podcasts).map(\.feedURL))
        return podcasts.filter { matched.contains($0.feedURL) || members.contains($0.feedURL) }
    }

    private var previewSummary: String {
        "Matches \(previewCount) episode\(previewCount == 1 ? "" : "s") right now."
    }

    /// Everything the count depends on. Deliberately not the playlist's name or
    /// icon: typing a name cannot change how many episodes match, and it was the
    /// most expensive keystroke in the app.
    private var previewKey: String {
        [
            String(includesAll),
            members.sorted().joined(separator: ","),
            String(onlyUnplayed),
            String(onlyDownloaded),
            String(onlyInProgress),
            String(limit)
        ].joined(separator: "|")
    }

    /// Counts the matches in SQLite instead of in Swift.
    private func recountMatches() {
        let sources = includesAll ? podcasts : podcasts.filter { members.contains($0.feedURL) }
        let downloaded = DownloadStatus.downloaded.rawValue
        let requireUnplayed = onlyUnplayed
        let requireDownloaded = onlyDownloaded
        let requireStarted = onlyInProgress

        var total = 0
        for podcast in sources {
            let bounds = Episode.identityRange(feedURL: podcast.feedURL)
            let lower = bounds.lower
            let upper = bounds.upper
            let descriptor = FetchDescriptor<Episode>(
                predicate: #Predicate<Episode> { episode in
                    episode.id >= lower && episode.id < upper
                        && (!requireUnplayed || !episode.isPlayed)
                        && (!requireDownloaded || episode.downloadStatusRaw == downloaded)
                        && (!requireStarted || episode.playbackPosition > 5)
                }
            )
            total += (try? context.fetchCount(descriptor)) ?? 0

            // A capped playlist stops counting once it has enough to fill itself.
            if limit > 0, total >= limit { break }
        }

        previewCount = limit > 0 ? min(total, limit) : total
    }

    private func toggle(_ podcast: Podcast) {
        if members.contains(podcast.feedURL) {
            members.remove(podcast.feedURL)
        } else {
            members.insert(podcast.feedURL)
        }
    }

    /// Whether a folder's podcasts are all, partly, or not in the playlist.
    private enum FolderState {
        case none, some, all

        var symbol: String {
            switch self {
            case .none: "circle"
            case .some: "circle.righthalf.filled"
            case .all: "checkmark.circle.fill"
            }
        }
    }

    private func folderState(_ folder: Folder) -> FolderState {
        let feeds = Set(folder.podcasts.map(\.feedURL))
        guard !feeds.isEmpty else { return .none }
        if feeds.isSubset(of: members) { return .all }
        return feeds.isDisjoint(with: members) ? .none : .some
    }

    private func toggleFolder(_ folder: Folder) {
        let feeds = Set(folder.podcasts.map(\.feedURL))
        if feeds.isSubset(of: members) {
            members.subtract(feeds)
        } else {
            members.formUnion(feeds)
        }
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        guard let playlist else { return }

        name = playlist.name
        symbol = playlist.symbol
        tint = playlist.tint
        includesAll = playlist.includesAllPodcasts
        members = Set(playlist.podcasts.map(\.feedURL))
        onlyUnplayed = playlist.onlyUnplayed
        onlyDownloaded = playlist.onlyDownloaded
        onlyInProgress = playlist.onlyInProgress
        limit = playlist.episodeLimit
        sort = playlist.sort
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let chosen = podcasts.filter { members.contains($0.feedURL) }

        let target: Playlist?
        if let playlist {
            target = playlist
        } else {
            target = library.createPlaylist(name: trimmed, symbol: symbol, tint: tint)
        }
        guard let target else { return }

        target.name = trimmed
        target.symbol = symbol
        target.tintName = tint.rawValue
        target.includesAllPodcasts = includesAll
        target.podcasts = includesAll ? [] : chosen
        target.onlyUnplayed = onlyUnplayed
        target.onlyDownloaded = onlyDownloaded
        target.onlyInProgress = onlyInProgress
        target.episodeLimit = limit
        target.sort = sort

        library.save()
        dismiss()
    }
}
