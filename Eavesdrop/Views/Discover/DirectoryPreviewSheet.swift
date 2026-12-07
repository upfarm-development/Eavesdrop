import SwiftData
import SwiftUI

/// Peek at a show's recent episodes before committing to it.
struct DirectoryPreviewSheet: View {
    var item: DirectoryPodcast

    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library
    @Query private var subscribed: [Podcast]

    @State private var feed: ParsedFeed?
    @State private var isLoading = true
    @State private var errorText: String?
    @State private var isFollowing = false

    private var isSubscribed: Bool {
        let target = LibraryStore.normalize(item.feedURL)
        return subscribed.contains { LibraryStore.normalize($0.feedURL) == target }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.orange)
                    }

                    if let summary = feed?.summary, !summary.isEmpty {
                        Text(summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if isLoading {
                        HStack {
                            Spacer()
                            ProgressView("Loading feed…")
                                .padding(.vertical, 30)
                            Spacer()
                        }
                    } else if let feed, !feed.episodes.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Recent Episodes")
                                .font(.headline)

                            ForEach(Array(feed.episodes.sorted { $0.publishedAt > $1.publishedAt }.prefix(12).enumerated()), id: \.offset) { _, episode in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(episode.publishedAt.formatted(.dateTime.month(.abbreviated).day().year()))
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Text(episode.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(2)
                                    if episode.duration > 0 {
                                        Text(Episode.durationFormatter(episode.duration))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 7)

                                Divider().opacity(0.3)
                            }
                        }
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, 24)
            }
            .background { AmbientBackground(tint: .purple) }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                ArtworkView(url: item.artworkImageURL, cornerRadius: 16)
                    .frame(width: 110, height: 110)
                    .shadow(color: .black.opacity(0.2), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(3)
                    Text(item.author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let genre = item.genres.first {
                        GlassPill { Text(genre) }
                    }
                    Spacer(minLength: 0)
                }
            }

            Button {
                Task { await follow() }
            } label: {
                Group {
                    if isFollowing {
                        ProgressView()
                    } else {
                        Label(
                            isSubscribed ? "Following" : "Follow",
                            systemImage: isSubscribed ? "checkmark" : "plus"
                        )
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAppAccent)
            .disabled(isSubscribed || isFollowing)
        }
        .padding(.top, 6)
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            feed = try await FeedService.load(feedURL: item.feedURL)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func follow() async {
        guard !isSubscribed else { return }
        isFollowing = true
        defer { isFollowing = false }
        do {
            let podcast = try await library.subscribe(to: item)
            dismiss()
            library.requestSetup(for: podcast)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
