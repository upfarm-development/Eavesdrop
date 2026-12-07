import SwiftData
import SwiftUI

/// Saved timestamps for the episode currently playing.
struct BookmarksSheet: View {
    @Environment(PlayerEngine.self) private var player
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss

    /// Observed, not fetched: saving one has to make it appear straight away, and
    /// a fetch result is not watched. Filtered in memory because a library holds
    /// tens of these, not thousands.
    @Query(sort: \Bookmark.position) private var allBookmarks: [Bookmark]

    private func bookmarks(of episode: Episode) -> [Bookmark] {
        allBookmarks.filter { $0.episodeID == episode.id }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let episode = player.currentEpisode {
                    content(episode)
                } else {
                    EmptyStateView(
                        symbol: "bookmark",
                        title: "Nothing playing",
                        message: "Bookmarks are saved against the episode you're listening to."
                    )
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ episode: Episode) -> some View {
        List {
            Section {
                Button {
                    library.addBookmark(to: episode, at: player.displayTime)
                } label: {
                    Label(
                        "Save this moment · \(Episode.clockFormatter(player.displayTime))",
                        systemImage: "bookmark.fill"
                    )
                    .fontWeight(.semibold)
                }
            } footer: {
                Text("Saved against “\(episode.title)”.")
            }

            let bookmarks = bookmarks(of: episode)
            if !bookmarks.isEmpty {
                Section("Saved") {
                    ForEach(bookmarks) { bookmark in
                        Button {
                            player.seek(to: bookmark.position)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Text(bookmark.positionText)
                                    .font(.body.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.appAccent)
                                Text(bookmark.createdAt.formatted(.dateTime.day().month(.abbreviated)))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Image(systemName: "arrow.turn.down.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                library.removeBookmark(bookmark)
                            }
                        }
                    }
                }
            }
        }
    }
}
