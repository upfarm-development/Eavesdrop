import SwiftUI

/// The episode's words, following the audio.
struct TranscriptSheet: View {
    var episode: Episode

    @Environment(PlayerEngine.self) private var player
    @Environment(\.dismiss) private var dismiss

    @State private var cues: [TranscriptCue] = []
    @State private var isLoading = true
    @State private var search = ""
    /// Whether the list moves itself as playback goes. Turned off the moment the
    /// reader scrolls: a view that keeps yanking back to the current line is
    /// unusable for reading ahead, which is half of what a transcript is for.
    @State private var follows = true
    @State private var current: Int?

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if cues.isEmpty {
                    EmptyStateView(
                        symbol: "text.quote",
                        title: "No transcript",
                        message: "This episode's feed doesn't carry one. Publishers add transcripts themselves, and most don't yet."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    lines
                }
            }
            .navigationTitle("Transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if !cues.isEmpty, isTimed {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            follows.toggle()
                            if follows { current = player.displayTime.isFinite ? currentIndex : nil }
                        } label: {
                            Image(systemName: follows
                                  ? "text.line.first.and.arrowtriangle.forward"
                                  : "arrow.down.circle")
                        }
                        .accessibilityLabel(follows ? "Following playback" : "Resume following")
                    }
                }
            }
            .searchable(text: $search, prompt: "Find in transcript")
        }
        .presentationDetents([.large])
        .task(id: episode.id) { await load() }
    }

    private var lines: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(visible) { cue in
                        row(cue)
                            .id(cue.id)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, 14)
            }
            // Scrolling by hand is a decision to read somewhere else, and the
            // list moving underneath afterwards would undo it every few seconds.
            .simultaneousGesture(
                DragGesture(minimumDistance: 12).onChanged { _ in follows = false }
            )
            .onChange(of: currentIndex) {
                guard follows, search.isEmpty, let index = currentIndex else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
    }

    private func row(_ cue: TranscriptCue) -> some View {
        let isCurrent = isTimed && cue.id == currentIndex

        return Button {
            guard isTimed else { return }
            player.seek(to: cue.start)
            follows = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                if let speaker = cue.speaker {
                    Text(speaker)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.appAccent)
                }

                Text(cue.text)
                    .font(.body)
                    // The current line is the only one at full strength. A
                    // highlight behind it fought the glass; weight and colour
                    // carry it without adding a shape to the page.
                    .foregroundStyle(isCurrent ? .primary : .secondary)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: isCurrent)
    }

    // MARK: - Data

    /// An untimed transcript is one long cue. It cannot follow the audio, and the
    /// controls that imply it can are hidden rather than left doing nothing.
    private var isTimed: Bool {
        cues.count > 1
    }

    private var visible: [TranscriptCue] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return cues }
        return cues.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    /// Which line is being spoken. A search through the cues rather than a
    /// binary one: a transcript is a few thousand lines at the outside, and this
    /// runs when the time changes rather than per frame.
    private var currentIndex: Int? {
        let time = player.displayTime
        guard isTimed else { return nil }
        return cues.first { $0.contains(time) }?.id
            ?? cues.last { $0.start <= time }?.id
    }

    private func load() async {
        isLoading = true
        cues = await TranscriptService.cues(for: episode)
        isLoading = false
    }
}
