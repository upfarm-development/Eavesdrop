import SwiftData
import SwiftUI

/// Picks exactly which shows Latest lists.
struct LatestFeedChooser: View {
    @Binding var selection: Set<String>

    @Environment(\.dismiss) private var dismiss

    @Query(sort: [SortDescriptor(\Podcast.title, comparator: .localizedStandard)])
    private var podcasts: [Podcast]

    @State private var query = ""

    private var visible: [Podcast] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return podcasts }
        return podcasts.filter {
            $0.title.localizedCaseInsensitiveContains(trimmed)
                || $0.author.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(visible) { podcast in
                    Button {
                        toggle(podcast.feedURL)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 6)
                                .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(podcast.title)
                                    .lineLimit(1)
                                if !podcast.author.isEmpty {
                                    Text(podcast.author)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }

                            Spacer(minLength: 8)

                            Image(systemName: selection.contains(podcast.feedURL)
                                  ? "checkmark.circle.fill"
                                  : "circle")
                                .foregroundStyle(selection.contains(podcast.feedURL) ? Color.appAccent : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchable(text: $query, prompt: "Podcasts")
            .navigationTitle("Choose Podcasts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Clearing the set is how the filter is turned off, so it is
                    // offered here rather than only in the menu it came from.
                    Button("Clear") { selection = [] }
                        .disabled(selection.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func toggle(_ feedURL: String) {
        if selection.contains(feedURL) {
            selection.remove(feedURL)
        } else {
            selection.insert(feedURL)
        }
    }
}
