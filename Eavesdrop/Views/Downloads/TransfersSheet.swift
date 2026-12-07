import SwiftData
import SwiftUI

/// Downloads in flight, and every decision worth making about them.
struct TransfersSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                TransfersPanel(showsEmptyState: true)
                    .padding(.horizontal, Metrics.gutter)
                    .padding(.top, 8)
            }
            .navigationTitle("Downloading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Where one transfer stands, which is what decides its order in the list, its wording and the one
/// button it gets.
enum TransferPhase: Int, Comparable, Sendable {
    case downloading, starting, waitingTurn, parked, stopped, paused, failed

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    static func phase(
        status: DownloadStatus,
        isActive: Bool,
        isWaiting: Bool,
        isParked: Bool,
        hasProgress: Bool
    ) -> TransferPhase {
        if status == .failed { return .failed }
        if status == .paused { return .paused }
        if isParked { return .parked }
        if isWaiting { return .waitingTurn }
        if isActive { return hasProgress ? .downloading : .starting }
        return .stopped
    }

    /// Whether Pause means anything here: there is something to put down.
    var canPause: Bool {
        switch self {
        case .downloading, .starting, .waitingTurn, .parked, .stopped: true
        case .paused, .failed: false
        }
    }

    /// "2 downloading · 3 waiting · 1 failed", in the order of the list.
    static func summary(_ phases: [TransferPhase]) -> String {
        func count(_ matches: (TransferPhase) -> Bool) -> Int { phases.filter(matches).count }
        let parts: [(Int, String)] = [
            (count { $0 == .downloading || $0 == .starting }, "downloading"),
            (count { $0 == .waitingTurn || $0 == .stopped }, "waiting"),
            (count { $0 == .parked }, "waiting for Wi-Fi"),
            (count { $0 == .paused }, "paused"),
            (count { $0 == .failed }, "failed"),
        ]
        return parts.filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: " · ")
    }
}

/// The transfer list itself, so the sheet and the Storage screen show one thing
/// rather than two that drift apart.
struct TransfersPanel: View {
    var showsEmptyState = false

    @Environment(\.appSettings) private var settings
    @Environment(DownloadManager.self) private var downloads
    @Environment(AutomationEngine.self) private var automation

    @Query(filter: #Predicate<Episode> {
        $0.downloadStatusRaw == "queued"
            || $0.downloadStatusRaw == "downloading"
            || $0.downloadStatusRaw == "failed"
            || $0.downloadStatusRaw == "paused"
    })
    private var transferring: [Episode]

    @State private var confirmingCancelAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !waitingForWiFi.isEmpty {
                // First, not last. This is the reason the screen gets opened at
                // all: downloads are Wi-Fi only, the phone is on cellular, and
                // nothing is happening until somebody says otherwise.
                VStack(alignment: .leading, spacing: 10) {
                    Label("^[\(waitingForWiFi.count) episode](inflect: true) waiting for Wi-Fi",
                          systemImage: "wifi.exclamationmark")
                        .font(.subheadline.weight(.medium))

                    Text("Downloads are set to Wi-Fi only, and this iPhone is on a cellular or metered connection. Use Download on any row to take just that one.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if waitingForWiFi.count > 1 {
                        // Only worth offering when it differs from the per-row
                        // button, which is the one wanted more often: cellular
                        // is being rationed, or it would not be set to Wi-Fi only.
                        Button("Download All Over Cellular") {
                            for episode in waitingForWiFi { downloads.allowOverCellular(episode) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.glass)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(.thinMaterial, in: .rect(cornerRadius: 16))
            }

            if transferring.isEmpty {
                if showsEmptyState {
                    EmptyStateView(
                        symbol: "arrow.down.circle",
                        title: "Nothing downloading",
                        message: "Transfers appear here while they run, along with anything waiting for Wi-Fi."
                    )
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
                }
            } else {
                controls

                let rows = ordered
                LazyVStack(spacing: 0) {
                    ForEach(rows) { episode in
                        TransferRow(episode: episode, phase: phase(of: episode))
                        if episode.id != rows.last?.id {
                            Divider().opacity(0.35)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .background(.thinMaterial, in: .rect(cornerRadius: 16))
            }
        }
        .confirmationDialog(
            "Cancel every download?",
            isPresented: $confirmingCancelAll,
            titleVisibility: .visible
        ) {
            Button("Cancel \(transferring.count) Downloads", role: .destructive) {
                for episode in transferring { downloads.cancel(episode) }
            }
        } message: {
            Text("Nothing already downloaded is touched. What is in progress is thrown away.")
        }
    }

    // MARK: Controls

    /// What is going on in one line, and the few things that apply to all of it.
    private var controls: some View {
        let phases = transferring.map(phase(of:))
        let failed = transferring.filter { $0.downloadStatus == .failed }
        let paused = transferring.filter { $0.downloadStatus == .paused }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(TransferPhase.summary(phases))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                Spacer(minLength: 8)

                Menu {
                    if !failed.isEmpty {
                        Button("Clear Failed", systemImage: "xmark.bin") {
                            for episode in failed { downloads.cancel(episode) }
                        }
                    }
                    Button("Cancel All", systemImage: "xmark.circle", role: .destructive) {
                        confirmingCancelAll = true
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.title3)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("More")
            }

            HStack(spacing: 8) {
                if phases.contains(where: \.canPause) {
                    Button("Pause All", systemImage: "pause.fill") {
                        downloads.pauseAll(transferring)
                    }
                }
                if !paused.isEmpty {
                    Button("Resume All", systemImage: "play.fill") {
                        downloads.resumeAll(transferring)
                    }
                }
                if !failed.isEmpty {
                    Button("Retry Failed", systemImage: "arrow.clockwise") {
                        downloads.retryAllFailed(transferring)
                    }
                }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.glass)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.thinMaterial, in: .rect(cornerRadius: 16))
    }

    // MARK: Ordering

    /// Running first, then what is next in line, then what is stopped — so the
    /// top of the list is always what is happening and the bottom is what needs
    /// a decision.
    private var ordered: [Episode] {
        transferring.sorted { a, b in
            let pa = phase(of: a), pb = phase(of: b)
            if pa != pb { return pa < pb }
            if pa == .waitingTurn {
                return (downloads.queuePosition(of: a) ?? .max) < (downloads.queuePosition(of: b) ?? .max)
            }
            return a.title < b.title
        }
    }

    private func phase(of episode: Episode) -> TransferPhase {
        .phase(
            status: episode.downloadStatus,
            isActive: downloads.isActive(episode),
            isWaiting: downloads.isWaiting(episode),
            isParked: isParked(episode),
            hasProgress: downloads.progressBox(for: episode).map { !$0.value.isIndeterminate } ?? false
        )
    }

    /// Transfers parked because downloads are Wi-Fi only and we're on cellular.
    private var waitingForWiFi: [Episode] {
        guard isOnCellularWithWiFiOnlyDownloads else { return [] }
        return transferring.filter { $0.downloadStatus == .queued }
    }

    private func isParked(_ episode: Episode) -> Bool {
        isOnCellularWithWiFiOnlyDownloads && episode.downloadStatus == .queued
    }

    private var isOnCellularWithWiFiOnlyDownloads: Bool {
        automation.isOnExpensiveNetwork && !(settings?.allowCellularDownloads ?? false)
    }
}

private struct TransferRow: View {
    var episode: Episode
    var phase: TransferPhase

    @Environment(DownloadManager.self) private var downloads

    var body: some View {
        // Swipe to drop it, rather than a close button on every row: the button
        // beside the title does the useful thing, and the destructive one stays
        // where it cannot be hit by accident. Long-press has the rest.
        SwipeToRemove(
            title: "Remove",
            symbol: "xmark.circle",
            // Cancelling a transfer takes nothing out of the library, so it
            // follows the queue screens rather than the delete ones.
            tint: .appAccent,
            action: { downloads.cancel(episode) }
        ) {
            HStack(spacing: 12) {
                ArtworkView(episode: episode, cornerRadius: 8, maxPixelSize: ArtworkCache.rowPixels)
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.subheadline)
                        .lineLimit(1)

                    detail
                }

                Spacer(minLength: 0)

                controlButton
            }
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .contextMenu {
            if phase == .waitingTurn {
                Button("Move to Top", systemImage: "arrow.up.to.line") { downloads.moveToFront(episode) }
            }
            if phase.canPause {
                Button("Pause", systemImage: "pause.fill") { downloads.pause(episode) }
            }
            Button("Cancel Download", systemImage: "xmark.circle", role: .destructive) {
                downloads.cancel(episode)
            }
        }
    }

    // MARK: Status

    @ViewBuilder
    private var detail: some View {
        switch phase {
        case .downloading:
            if let box = downloads.progressBox(for: episode) {
                ProgressView(value: box.value.fractionCompleted)
                    .tint(.appAccent)
                Text(bytes(box.value))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        case .paused:
            if let held = downloads.heldProgress[episode.id], !held.isIndeterminate {
                ProgressView(value: held.fractionCompleted)
                    .tint(.secondary)
                Text("Paused · \(percent(held))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                caption("Paused")
            }
        case .failed:
            caption(downloads.failureReasons[episode.id] ?? "Failed", tint: .orange, lines: 2)
        case .parked:
            caption("Waiting for Wi-Fi")
        case .waitingTurn:
            if let position = downloads.queuePosition(of: episode) {
                caption("Waiting its turn · \(position) in line")
            } else {
                caption("Waiting its turn")
            }
        case .starting:
            caption("Starting…")
        case .stopped:
            caption("Stopped")
        }
    }

    private func caption(_ text: String, tint: Color = .secondary, lines: Int = 1) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(tint)
            .lineLimit(lines)
    }

    private func bytes(_ progress: DownloadProgress) -> String {
        let done = ByteCountFormatter.string(fromByteCount: progress.bytesWritten, countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: progress.bytesExpected, countStyle: .file)
        return "\(done) of \(total) · \(percent(progress))"
    }

    private func percent(_ progress: DownloadProgress) -> String {
        "\(Int((progress.fractionCompleted * 100).rounded()))%"
    }

    // MARK: Control

    /// One button, whatever state this is in, and it always does the obvious
    /// thing for that state: put a running one down, take a stopped one up.
    private var controlButton: some View {
        let control = self.control
        return Button {
            control.perform()
        } label: {
            Image(systemName: control.symbol)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 36, height: 36)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(control.title)
    }

    private var control: (title: String, symbol: String, perform: () -> Void) {
        switch phase {
        case .downloading, .starting:
            ("Pause", "pause.fill", { downloads.pause(episode) })
        case .waitingTurn, .stopped:
            ("Download Now", "arrow.down", { downloads.startNow(episode) })
        case .parked:
            ("Download Over Cellular", "arrow.down", { downloads.allowOverCellular(episode) })
        case .paused:
            ("Resume", "play.fill", { downloads.resume(episode) })
        case .failed:
            ("Retry", "arrow.clockwise", { downloads.retry(episode) })
        }
    }
}
