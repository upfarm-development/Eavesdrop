import SwiftUI

/// The chapter list, sitting to the left of the artwork in the player's pager.
struct ChaptersPage: View {
    var chapters: [Chapter]
    var side: CGFloat
    var ink: Color

    @Environment(PlayerEngine.self) private var player

    /// Square, unlike the artwork and notes cards at 22.
    private static let radius: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(chapters) { chapter in
                        row(chapter)
                            .id(chapter.id)
                    }
                }
                // No inset: rows sit flush against the top and bottom of the card.
            }
            .frame(width: side, height: side)
            .background(ink.opacity(0.08), in: .rect(cornerRadius: Self.radius))
            .clipShape(.rect(cornerRadius: Self.radius))
            .overlay {
                RoundedRectangle(cornerRadius: Self.radius)
                    .strokeBorder(ink.opacity(0.12), lineWidth: 0.5)
            }
            .frame(maxWidth: .infinity)
            .onChange(of: player.currentChapter?.id) { _, id in
                guard let id else { return }
                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func row(_ chapter: Chapter) -> some View {
        let isCurrent = player.currentChapter?.id == chapter.id
        let progress = chapter.progress(at: player.displayTime)

        return Button {
            player.seek(to: chapter.start)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(chapter.title)
                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                    .foregroundStyle(isCurrent ? ink : ink.opacity(0.75))
                    // One row a chapter, always.
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                // Counting down only on the chapter in play; the rest state
                // their length, which is what you'd want when choosing one.
                Text(isCurrent
                     ? "-\(Episode.clockFormatter(chapter.remaining(at: player.displayTime)))"
                     : Episode.clockFormatter(chapter.duration))
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isCurrent ? Color.appAccent : ink.opacity(0.5))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        // The row itself is the progress bar: the chapter in play fills its own cell left to right
        // rather than carrying a separate track underneath, which keeps the list to one row of
        // information per chapter.
        .background(alignment: .leading) {
            if isCurrent {
                Rectangle()
                    .fill(Color.appAccent.opacity(0.28))
                    .scaleEffect(x: progress, anchor: .leading)
                    // Matches the tick rate of the time display, so the fill
                    // creeps rather than stepping once a second.
                    .animation(.linear(duration: 0.5), value: progress)
            }
        }
        // The unplayed remainder is the same accent as the fill, just fainter, rather than a
        // neutral grey.
        .background(isCurrent ? Color.appAccent.opacity(0.10) : Color.clear)
    }
}
