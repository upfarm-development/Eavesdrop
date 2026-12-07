import SwiftUI

/// Show notes and chapters in one sheet, reached from the "Notes" (or "Chapters & Notes") link in
/// the player's bottom row.
struct NotesSheet: View {
    var episode: Episode

    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    private var hasChapters: Bool { !player.chapters.isEmpty }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if hasChapters {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(player.chapters) { chapter in
                                    chapterRow(chapter)
                                        .id(chapter.id)
                                }
                            }
                            .softTintCard(radius: 16)
                        }

                        notes
                    }
                    .padding(Metrics.gutter)
                }
                .onChange(of: player.currentChapter?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    guard let id = player.currentChapter?.id else { return }
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            .navigationTitle(hasChapters ? "Chapters & Notes" : "Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(episode.title)
                .font(.headline)

            HStack(spacing: 10) {
                Label(episode.publishedAt.formatted(.dateTime.day().month(.abbreviated).year()), systemImage: "calendar")
                Label(episode.durationText, systemImage: "clock")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Divider()

            if episode.summary.isEmpty {
                Text("This episode has no show notes.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Text(episode.summary)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
            }
        }
    }

    /// Ported from `ChaptersPage`'s own row: the chapter in play fills its own
    /// cell as a progress bar, rather than carrying a separate one underneath.
    private func chapterRow(_ chapter: Chapter) -> some View {
        let isCurrent = player.currentChapter?.id == chapter.id
        let progress = chapter.progress(at: player.displayTime)

        return Button {
            player.seek(to: chapter.start)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(chapter.title)
                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                Text(isCurrent
                     ? "-\(Episode.clockFormatter(chapter.remaining(at: player.displayTime)))"
                     : Episode.clockFormatter(chapter.duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isCurrent ? Color.appAccent : .secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(alignment: .leading) {
            if isCurrent {
                Rectangle()
                    .fill(Color.appAccent.opacity(0.28))
                    .scaleEffect(x: progress, anchor: .leading)
                    .animation(.linear(duration: 0.5), value: progress)
            }
        }
        .background(isCurrent ? Color.appAccent.opacity(0.10) : Color.clear)
    }
}
