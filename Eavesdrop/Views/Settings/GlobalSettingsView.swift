import SwiftData
import SwiftUI

struct GlobalSettingsView: View {
    /// Read from the bundle rather than typed in. It was hardcoded to "1.0",
    /// which had been wrong since the move to semantic versioning and could never
    /// have told you which build was installed.
    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(version) (\(build))"
    }

    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(AutomationEngine.self) private var automation

    @Environment(\.modelContext) private var context
    @Query private var podcasts: [Podcast]

    /// Counted rather than summed across relationships, which no longer exist.
    private var episodeCount: Int {
        (try? context.fetchCount(FetchDescriptor<Episode>())) ?? 0
    }

    @Environment(\.colorScheme) private var inheritedScheme

    @State private var downloadBytes: Int64 = 0
    @State private var artworkBytes: Int64 = 0

    var body: some View {
        NavigationStack {
            Group {
                if let settings {
                    form(settings: settings)
                } else {
                    ProgressView()
                }
            }
            .trueBlackSurface()
            .navigationTitle("Settings")
            .task { await measureStorage() }
        }
        // A sheet is its own presentation context, so the root's `.preferredColorScheme` doesn't
        // reach it — and the theme picker lives *inside* here.
        .preferredColorScheme(resolvedScheme)
    }

    private var resolvedScheme: ColorScheme {
        // `inheritedScheme` is deliberately read and discarded: it is this sheet's own imposed
        // scheme, so it is no use as an answer, but reading it makes the body re-run when the
        // device's appearance changes underneath a System setting.
        _ = inheritedScheme

        switch settings?.appearance ?? .system {
        case .system: return SystemAppearance.current
        case .light: return .light
        case .dark: return .dark
        }
    }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        Form {
            Section {
                NavigationLink {
                    PodcastDefaultsView()
                } label: {
                    Label("Podcast Defaults", systemImage: "square.stack.3d.down.right")
                }
            } footer: {
                Text("Sorting, new episodes, downloads, trim, speed and the player — set once for every podcast, and changed on any one of them from its own page.")
            }

            Section {
                NavigationLink {
                    AppearanceSettingsView()
                } label: {
                    Label("Appearance", systemImage: "paintbrush")
                }

                NavigationLink {
                    AdditionalSettingsView()
                } label: {
                    Label("Additional Settings", systemImage: "slider.horizontal.below.square.filled.and.square")
                }

                NavigationLink {
                    OPMLTransferView()
                } label: {
                    Label("Import & Export", systemImage: "arrow.up.arrow.down.square")
                }
            }

            Section {
                Toggle("Download over cellular", isOn: Binding(
                    get: { settings.allowCellularDownloads },
                    set: { settings.allowCellularDownloads = $0; library.save() }
                ))

                Toggle("Refresh feeds when opened", isOn: Binding(
                    get: { settings.refreshOnLaunch },
                    set: {
                        settings.refreshOnLaunch = $0
                        library.save()
#if DEBUG || PERF_LOGGING
                        // The only writer of this value. Recorded so a log that
                        // shows an unexpected refresh can say whether the switch
                        // was moved or whether something else is reading it wrong.
                        Diagnostics.log("refresh on open set to \($0)")
#endif
                    }
                ))
            } header: {
                Text("Network")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Off, feeds are refreshed on a schedule in the background instead, and by pulling down on a list.")
                    Text(automation.isOnExpensiveNetwork
                         ? "Currently on a cellular or metered connection."
                         : "Currently on Wi‑Fi.")
                }
            }

            Section {
                NavigationLink {
                    StorageView()
                } label: {
                    LabeledContent {
                        Text(FileStore.formatted(bytes: downloadBytes))
                    } label: {
                        Label("Storage", systemImage: "internaldrive")
                    }
                }
            } footer: {
                Text(automation.retentionSummary(for: nil))
            }

            Section {
                LabeledContent("Podcasts", value: "\(podcasts.count)")
                LabeledContent("Episodes", value: "\(episodeCount)")
                LabeledContent("Version", value: Self.versionText)
            } header: {
                Text("About")
            } footer: {
                Text("Search results and metadata come from Apple's public podcast directory. Episodes are fetched directly from each publisher's feed.")
            }
        }
    }

    private func measureStorage() async {
        downloadBytes = FileStore.totalBytesOnDisk()
        artworkBytes = await ArtworkCache.shared.diskUsage()
    }
}

/// The defaults every podcast follows until it says otherwise.
struct PodcastDefaultsView: View {
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library

    @Query private var podcasts: [Podcast]

    @State private var showingResetConfirm = false

    var body: some View {
        Group {
            if let settings {
                form(settings: settings)
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Podcast Defaults")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        Form {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("These are the defaults")
                            .font(.subheadline.weight(.semibold))
                        Text("Open any setting to see and change what every podcast is doing with it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "square.stack.3d.down.right.fill")
                        .foregroundStyle(Color.appAccent)
                }
                .padding(.vertical, 2)

                if overriddenPodcasts.count > 0 {
                    NavigationLink {
                        OverridesListView(podcasts: overriddenPodcasts)
                    } label: {
                        Label("\(overriddenPodcasts.count) podcast\(overriddenPodcasts.count == 1 ? "" : "s") with custom settings", systemImage: "slider.horizontal.3")
                    }
                }
            }

            Section("Sorting") {
                settingLink(.localSort, settings: settings)
                settingLink(.feedSort, settings: settings)
            }

            Section {
                settingLink(.followNewEpisodes, settings: settings)
                // Was reachable only inside an individual podcast's settings, so
                // the default every show inherits could not be changed and each
                // one had to be switched on by hand.
                settingLink(.notifyNewEpisodes, settings: settings)
                settingLink(.autoDownload, settings: settings)

                Toggle(isOn: Binding(
                    get: { settings.filtersAnnouncements },
                    set: { settings.filtersAnnouncements = $0; library.save() }
                )) {
                    Label("Skip Trailers & Promos", systemImage: "megaphone")
                }
            } header: {
                Text("New Episodes")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Alerts are posted by the app itself, when it checks and finds something new — nothing about which shows you follow ever leaves this iPhone. It is nudged to check shortly after shows publish, so alerts usually arrive within the half hour.")
                    Text("Skipping trailers and promos keeps episodes whose titles announce something — trailer, teaser, promo, introducing — out of the queue and the downloads. They still appear in the feed and still play if you choose them.")
                }
            }

            Section("Storage") {
                settingLink(.autoDelete, settings: settings)
                settingLink(.episodesToKeep, settings: settings)
            }

            Section("Trim") {
                // Intro and outro are one decision in practice, so they share a page.
                settingLink(
                    [.skipIntro, .skipOutro],
                    title: "Skip intro & outro",
                    symbol: "scissors",
                    footnote: "Adjusted in \(Tuning.skipStep) second steps. Playback starts after the intro and finishes before the outro.",
                    settings: settings
                )
                // Missing until now, which left it settable only from the player's audio sheet and
                // from a single podcast's settings — and the sheet writes an override on whatever
                // show is playing.
                settingLink(.trimSilence, settings: settings)
            }

            Section("Speed") {
                settingLink(.playbackSpeed, settings: settings)
            }

            Section("Player") {
                Picker("Skip forward", selection: Binding(
                    get: { settings.skipForwardInterval },
                    set: { settings.skipForwardInterval = $0; library.save() }
                )) {
                    ForEach([10, 15, 30, 45, 60], id: \.self) { Text("\($0)s").tag($0) }
                }

                Picker("Skip back", selection: Binding(
                    get: { settings.skipBackInterval },
                    set: { settings.skipBackInterval = $0; library.save() }
                )) {
                    ForEach([5, 10, 15, 30, 45], id: \.self) { Text("\($0)s").tag($0) }
                }

                Toggle("Play next automatically", isOn: Binding(
                    get: { settings.continuousPlayback },
                    set: { settings.continuousPlayback = $0; library.save() }
                ))
            }

            Section {
                Button("Reset All Podcast Overrides", systemImage: "arrow.counterclockwise", role: .destructive) {
                    showingResetConfirm = true
                }
                .disabled(overriddenPodcasts.isEmpty)
            } footer: {
                Text("Every podcast goes back to following the defaults above.")
            }

        }
        .trueBlackSurface()
        .confirmationDialog(
            "Reset overrides on \(overriddenPodcasts.count) podcast\(overriddenPodcasts.count == 1 ? "" : "s")?",
            isPresented: $showingResetConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset All", role: .destructive) {
                for podcast in overriddenPodcasts {
                    for key in SettingKey.allCases { podcast.clearOverride(key) }
                }
                library.save()
                // The show playing now may have just lost its overrides.
                PlayerEngine.shared.refreshEffectiveSettings()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// A settings row that opens the whole-library view for one setting.
    private func settingLink(_ key: SettingKey, settings: AppSettings) -> some View {
        settingLink([key], title: key.title, symbol: key.symbol, footnote: key.footnote, settings: settings)
    }

    /// The same row for a group of related settings shown on a single page.
    private func settingLink(
        _ keys: [SettingKey],
        title: String,
        symbol: String,
        footnote: String,
        settings: AppSettings
    ) -> some View {
        NavigationLink {
            SettingDetailView(keys: keys, title: title, footnote: footnote)
        } label: {
            HStack(spacing: 12) {
                Label(title, systemImage: symbol)

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 1) {
                    Text(valueSummary(for: keys, settings: settings))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    let count = customCount(for: keys)
                    if count > 0 {
                        Text("\(count) custom")
                            .font(.caption2)
                            .foregroundStyle(Color.appAccent)
                    }
                }
            }
        }
    }

    /// "Off" when a group's values agree, "5s · 30s" when they differ.
    private func valueSummary(for keys: [SettingKey], settings: AppSettings) -> String {
        let values = keys.map { settings.defaults.displayValue(for: $0) }
        if let first = values.first, values.allSatisfy({ $0 == first }) {
            return first
        }
        return values.joined(separator: " · ")
    }

    private func customCount(for keys: [SettingKey]) -> Int {
        podcasts.count { podcast in keys.contains(where: podcast.hasOverride) }
    }

    private var overriddenPodcasts: [Podcast] {
        podcasts.filter { $0.overrideCount > 0 }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

}

/// Quick way to see and clear the podcasts that deviate from the defaults.
struct OverridesListView: View {
    var podcasts: [Podcast]

    @Environment(LibraryStore.self) private var library

    var body: some View {
        List {
            ForEach(podcasts) { podcast in
                NavigationLink {
                    PodcastSettingsView(podcast: podcast)
                } label: {
                    HStack(spacing: 12) {
                        ArtworkView(url: podcast.artworkImageURL, cornerRadius: 8)
                            .frame(width: 42, height: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(podcast.title).lineLimit(1)
                            Text(customSummary(podcast))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .swipeActions {
                    Button("Reset", systemImage: "arrow.counterclockwise", role: .destructive) {
                        for key in SettingKey.allCases { podcast.clearOverride(key) }
                        library.save()
                    }
                }
            }
        }
        .navigationTitle("Custom Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func customSummary(_ podcast: Podcast) -> String {
        SettingKey.allCases
            .filter(podcast.hasOverride)
            .map(\.title)
            .joined(separator: ", ")
    }
}
