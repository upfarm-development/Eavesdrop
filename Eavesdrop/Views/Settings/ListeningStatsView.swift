import SwiftData
import SwiftUI

/// Where the listening went.
struct ListeningStatsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.appSettings) private var appSettings
    @Environment(\.dismiss) private var dismiss

    /// Read once when the screen opens, into plain values.
    @State private var summary = ListeningStats.Summary()
    @State private var isLoaded = false
    @State private var scale: ListeningStats.Scale = .days

    var body: some View {
        NavigationStack {
            Group {
                if !isLoaded {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if summary.entries.isEmpty {
                    EmptyStateView(
                        symbol: "chart.bar.xaxis",
                        title: "Nothing finished yet",
                        message: "Episodes appear here once you have played them to the end."
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    list
                }
            }
            .background { AmbientBackground().ignoresSafeArea() }
            .navigationTitle("Listening")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task {
            guard !isLoaded else { return }
            summary = ListeningStats.summary(in: context)
            isLoaded = true
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                headline
                tiles
            trimmed
                chart
                history
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, 12)
        }
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(ListeningStats.formatted(summary.total))
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .contentTransition(.numericText())

            Text("^[\(summary.episodeCount) episode](inflect: true) from ^[\(summary.showCount) show](inflect: true)")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if let comparison = ListeningStats.comparison(for: summary.total) {
                Text(comparison)
                    .font(.footnote)
                    .foregroundStyle(Color.appAccent)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            tile("This week", ListeningStats.formatted(summary.thisWeek))
            tile("This month", ListeningStats.formatted(summary.thisMonth))
            // Pluralised by hand: the inflection form is resolved by `Text` from
            // a literal, and this is a `String` passed to a helper, so it would
            // arrive on screen as its own markup — which it did.
            tile("Streak", summary.streak == 0
                 ? "—"
                 : "\(summary.streak) day\(summary.streak == 1 ? "" : "s")")
        }
    }

    /// What trimming has been worth, all told.
    @ViewBuilder
    private var trimmed: some View {
        let saved = appSettings?.secondsTrimmed ?? 0
        if saved >= 60 {
            HStack(spacing: 10) {
                tile("Saved by trimming", Tuning.formatSaved(saved))
            }
        }
    }

    private func tile(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .glassEffect(.regular, in: .rect(cornerRadius: Metrics.cardRadius))
    }

    /// The chart, at whichever scale it is on.
    private var chart: some View {
        let buckets = ListeningStats.buckets(scale, from: summary)
        let peak = max(buckets.map(\.seconds).max() ?? 0, 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(scale.title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "arrow.trianglehead.clockwise")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .bottom, spacing: 4) {
                ForEach(buckets) { bucket in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(bucket.seconds > 0 ? Color.appAccent : Color.secondary.opacity(0.18))
                            .frame(height: max(4, 70 * bucket.seconds / peak))

                        Text(bucket.label)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 92, alignment: .bottom)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: Metrics.cardRadius))
        .contentShape(.rect)
        .onTapGesture {
            withAnimation(.snappy(duration: 0.3)) { scale = scale.next }
        }
        .accessibilityLabel("\(scale.title). Tap to change the scale.")
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("History")
                .font(.subheadline.weight(.semibold))

            LazyVStack(spacing: 0) {
                ForEach(Array(summary.entries.prefix(200))) { entry in
                    row(entry)
                    if entry.id != summary.entries.prefix(200).last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
            .padding(.horizontal, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: Metrics.cardRadius))

            if summary.entries.count > 200 {
                // A cap rather than a page: two hundred rows is already more than
                // anybody scrolls, and the alternative is holding thousands of
                // views for a screen nobody reads to the end of.
                Text("Showing the most recent 200 of \(summary.entries.count).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ entry: ListeningStats.Entry) -> some View {
        HStack(spacing: 12) {
            ArtworkView(url: entry.artworkURL, cornerRadius: 6, maxPixelSize: ArtworkCache.rowPixels)
                .frame(width: 38, height: 38)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .font(.subheadline)
                    .lineLimit(1)

                Text(entry.podcastTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(entry.playedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                Text(entry.playedAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 9)
    }
}
