import SwiftUI

/// Covers the app while a first import builds the library.
struct ImportProgressCover: View {
    @Environment(OPMLImportCoordinator.self) private var importer

    @State private var showingFailures = false

    /// Trailing slot every tally row reserves, chevron or not.
    private static let disclosureWidth: CGFloat = 14

    var body: some View {
        ZStack {
            AmbientBackground(tint: .indigo)

            if importer.isImporting {
                working
            } else {
                finished
            }
        }
        .interactiveDismissDisabled()
        .animation(.snappy, value: importer.phase)
        .animation(.snappy, value: importer.isImporting)
    }

    // MARK: - Finished

    private var finished: some View {
        let summary = importer.summary
        let stopped = summary?.wasCancelled ?? false

        return VStack(spacing: 26) {
            Spacer()

            Image(systemName: stopped ? "stop.circle" : "checkmark.circle.fill")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(stopped ? Color.secondary : Color.appAccent)
                .frame(width: 92, height: 92)
                .glassEffect(.regular, in: .circle)

            VStack(spacing: 8) {
                Text(stopped ? "Import stopped" : "Your library is ready")
                    .font(.title2.weight(.semibold))

                Text(stopped
                     ? "Everything added before you stopped is kept. Run the import again to pick up the rest."
                     : "Episodes are in and covers are optimised, so everything should feel quick from here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            // The same three steps, so the screen ends showing what it did rather
            // than replacing it with an unrelated summary.
            stepList

            if let summary {
                VStack(spacing: 10) {
                    Divider().frame(maxWidth: 340)

                    tally("Added", summary.added.count)
                    if !summary.alreadyFollowed.isEmpty {
                        tally("Already followed", summary.alreadyFollowed.count)
                    }
                    if !summary.failed.isEmpty {
                        failureDisclosure(summary.failed)
                    }
                }
                .frame(maxWidth: 340)
            }

            Spacer()

            Button {
                importer.acknowledge()
            } label: {
                Text("Continue")
                    .fontWeight(.semibold)
                    .frame(maxWidth: 260)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAppAccent)
            .controlSize(.large)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 40)
    }

    /// The failure count doubles as the way in to the detail.
    @ViewBuilder
    private func failureDisclosure(_ failures: [OPMLImportCoordinator.Failure]) -> some View {
        Button {
            withAnimation(.snappy) { showingFailures.toggle() }
        } label: {
            HStack {
                Text("Couldn't be added")
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(failures.count)")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .foregroundStyle(.orange)
                // Same width as the empty slot every other row reserves, so the
                // numbers stay in one column instead of this one being nudged
                // left by the chevron.
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(showingFailures ? 90 : 0))
                    .frame(width: Self.disclosureWidth, alignment: .trailing)
            }
            .font(.subheadline)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)

        if showingFailures {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(failures) { failure in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(failure.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(2)
                            Text(failure.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(14)
            }
            // Capped rather than free-running: a badly broken file shouldn't push
            // Continue off the bottom of the screen.
            .frame(maxHeight: 190)
            .background(.orange.opacity(0.10), in: .rect(cornerRadius: 14))
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func tally(_ label: String, _ count: Int, isWarning: Bool = false) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(count)")
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(isWarning ? .orange : .primary)
            // Matches the disclosure row's chevron so both numbers right-align.
            Color.clear.frame(width: Self.disclosureWidth, height: 1)
        }
        .font(.subheadline)
    }

    // MARK: - Working

    private var working: some View {
        VStack(spacing: 26) {
                Spacer()

                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color.appAccent)
                    .frame(width: 92, height: 92)
                    .glassEffect(.regular, in: .circle)
                    .contentTransition(.symbolEffect(.replace))

                VStack(spacing: 8) {
                    Text(importer.phase.title)
                        .font(.title2.weight(.semibold))
                        .contentTransition(.opacity)

                    Text(importer.phase.detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }

                VStack(spacing: 10) {
                    ProgressView(value: importer.progressFraction)
                        .tint(Color.appAccent)

                    HStack {
                        Text("\(importer.completed) of \(importer.total)")
                            .monospacedDigit()
                        Spacer()
                        Text("\(Int(importer.progressFraction * 100))%")
                            .monospacedDigit()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    // Reserved height, so a long show title arriving doesn't shove
                    // the bar up and down for the whole import.
                    Text(importer.currentTitle ?? " ")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: 340)

                stepList

                if !importer.failures.isEmpty {
                    Label(
                        "\(importer.failures.count) feed\(importer.failures.count == 1 ? "" : "s") couldn't be added — details at the end",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: 340, alignment: .leading)
                }

                Spacer()

                Button("Stop", role: .destructive) { importer.cancel() }
                    .buttonStyle(.glass)
                    .padding(.bottom, 8)

                Text("You can stop and pick up where this left off — nothing added so far is lost.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 40)
    }

    private var symbol: String {
        switch importer.phase {
        case .subscribing: "square.and.arrow.down"
        case .refreshing: "antenna.radiowaves.left.and.right"
        case .artwork: "photo.stack"
        }
    }

    /// Three steps shown at once so the length of the whole job is obvious from the
    /// start, rather than a bar that reaches 100% twice and keeps going.
    private var stepList: some View {
        VStack(alignment: .leading, spacing: 12) {
            step(.subscribing, "Add subscriptions")
            step(.refreshing, "Fetch episodes")
            step(.artwork, "Prepare artwork")
        }
        .frame(maxWidth: 340, alignment: .leading)
    }

    private func step(_ phase: OPMLImportCoordinator.Phase, _ label: String) -> some View {
        // Once the run is over every step is behind us, including the one the
        // phase marker is still sitting on.
        let state = importer.isImporting ? order(phase) - order(importer.phase) : -1

        return HStack(spacing: 12) {
            Group {
                if state < 0 {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.appAccent)
                } else if state == 0 {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "circle")
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 20)

            Text(label)
                .font(.subheadline)
                .foregroundStyle(state <= 0 ? .primary : .secondary)

            Spacer()
        }
    }

    private func order(_ phase: OPMLImportCoordinator.Phase) -> Int {
        switch phase {
        case .subscribing: 0
        case .refreshing: 1
        case .artwork: 2
        }
    }
}
