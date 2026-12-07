import SwiftUI

/// Where the play button is on screen, held outside SwiftUI's state.
@MainActor
private final class PlayButtonAnchor {
    var frame: CGRect = .zero
}

/// Lives in the tab bar's bottom accessory, with the same controls whether the
/// tab bar is at full size or minimised.
struct MiniPlayerView: View {
    var onExpand: () -> Void
    /// Raised when the play button is held: stop everything and clear the queue, asked about first.
    var onRequestStop: (CGRect) -> Void = { _ in }
    /// The row's own padding inside whatever is hosting it. The dock draws the
    /// artboards' `4px 6px 10px 4px`; the wide window's bar, which supplies its
    /// own margins, keeps the looser pair this row was built with.
    var rowInsets = EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 6)

    @Environment(PlayerEngine.self) private var player
    @Environment(\.appSettings) private var settings
    @Environment(\.colorScheme) private var colorScheme

    @State private var didLongPress = false
    @State private var anchor = PlayButtonAnchor()

    var body: some View {
        Group {
            if let episode = player.currentEpisode {
                // The same controls whether or not the tab bar is minimised —
                // folding Search into the bar freed the width that used to force
                // a cut-down inline variant.
                expanded(episode)
            } else {
                idle
            }
        }
        // Pinned to the colour scheme rather than left adaptive.
        .foregroundStyle(.primary)
        .contentShape(.rect)
        .onTapGesture {
            if player.hasEpisode { onExpand() }
        }
    }

    // MARK: Variants

    private func expanded(_ episode: Episode) -> some View {
        // Spacing set per gap rather than once for the row.
        HStack(spacing: 0) {
            ArtworkView(episode: episode, cornerRadius: 10)
                .frame(width: 40, height: 40)
                .padding(.trailing, 12)

            VStack(alignment: .leading, spacing: 2) {
                Text(episode.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Group {
                    if player.isBuffering {
                        Text("Buffering…")
                    } else {
                        // The time alone, as the mockup's dock has it.
                        Text(player.timeLeftText)
                            .monospacedDigit()
                            // The name leaves the dock, but this was the only
                            // place VoiceOver heard it. It stays audible.
                            .accessibilityLabel("\(player.timeLeftText), \(episode.podcastTitle)")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            // Takes the room the spacer used to hold, so the title gets it
            // instead of the gap.
            .frame(maxWidth: .infinity, alignment: .leading)
            // Eight, not the twenty-eight this used to be.
            .padding(.trailing, 8)

            // Kept as a tight cluster: the controls already carry generous tap
            // targets inside their own frames, so spacing between them only ate
            // into the title.
            HStack(spacing: 0) {
                Button {
                    player.skipBackward()
                } label: {
                    SkipGlyph(symbol: "gobackward", seconds: settings?.skipBackInterval ?? 15, glyphSize: 16, numberSize: 7)
                        .frame(width: 32, height: 32)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip back")

                playButton()

                Button {
                    player.skipForward()
                } label: {
                    SkipGlyph(symbol: "goforward", seconds: settings?.skipForwardInterval ?? 30, glyphSize: 16, numberSize: 7)
                        .frame(width: 32, height: 32)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Skip forward")
            }
        }
        .padding(rowInsets)
    }

    private var idle: some View {
        HStack(spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
            Text("Nothing playing")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
    }

    private func playButton() -> some View {
        Button {
            // The button's action still fires on release after a long press.
            guard !didLongPress else {
                didLongPress = false
                return
            }
            player.togglePlayPause()
        } label: {
            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Metrics.filledControlGlyph(colorScheme))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .background {
                    Circle().fill(Metrics.filledControl(colorScheme))
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        // Tracked rather than measured when asked, because there is no asking a
        // view where it is after the fact. Written to a reference so a scrolling
        // tab bar doesn't rebuild this view on every frame of its own movement.
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            anchor.frame = frame
        }
        // Matches the full player: hold to clear everything out.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                guard player.hasEpisode else { return }
                didLongPress = true
                // Asked from the root, hanging off this button.
                onRequestStop(anchor.frame)
            }
        )
        .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
        .accessibilityHint("Touch and hold to stop and clear the queue")
    }
}
