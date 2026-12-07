import SwiftData
import SwiftUI

/// One setting — or a closely related pair, like intro and outro trim — across the
/// whole library: the global default on top, then every podcast alphabetically with
/// its own value, readable at a glance and editable in place.
struct SettingDetailView: View {
    var keys: [SettingKey]
    var title: String
    var footnote: String

    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Query private var podcasts: [Podcast]

    @State private var searchText = ""
    @State private var customisedOnly = false

    init(key: SettingKey) {
        self.keys = [key]
        self.title = key.title
        self.footnote = key.footnote
    }

    init(keys: [SettingKey], title: String, footnote: String) {
        self.keys = keys
        self.title = title
        self.footnote = footnote
    }

    var body: some View {
        Group {
            if let settings {
                form(settings: settings)
            } else {
                ProgressView()
            }
        }
        .trueBlackSurface()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var isTrimPair: Bool { keys == [.skipIntro, .skipOutro] }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        let globalEditor = SettingsEditor(global: settings, podcast: nil, save: { library.saveSettings() })

        // Derived once, not seven times.
        let visible = visiblePodcasts
        let custom = visible.filter(isCustom)
        let standard = visible.filter { !isCustom($0) }

        Form {
            Section {
                // The trim pair shares one row rather than stacking two, the same
                // as it does on a podcast's own screen and in the player.
                if isTrimPair {
                    TrimRow(intro: globalEditor.skipIntro, outro: globalEditor.skipOutro)
                } else {
                    ForEach(keys) { key in
                        SettingRow(key: key, editor: globalEditor)
                    }
                }
            } header: {
                Text("Global default")
            } footer: {
                Text(footnote)
            }

            if podcasts.isEmpty {
                Section {
                    Text("Follow a podcast and it will appear here.")
                        .foregroundStyle(.secondary)
                }
            } else if visible.isEmpty {
                Section {
                    Text(customisedOnly
                         ? "No podcast overrides this setting."
                         : "No podcast matches “\(searchText)”.")
                        .foregroundStyle(.secondary)
                }
            } else {
                // Split rather than merely counted: the podcasts that disagree with
                // the default are the ones worth scanning, so they come first
                // instead of being scattered through an alphabetical list.
                if !custom.isEmpty {
                    Section {
                        ForEach(custom) { podcast in
                            PodcastSettingRow(
                                podcast: podcast,
                                keys: keys,
                                settings: settings,
                                save: { library.saveSettings() }
                            )
                        }
                    } header: {
                        HStack {
                            Text("Custom setting")
                            Spacer()
                            Text("\(custom.count)")
                                .foregroundStyle(Color.appAccent)
                        }
                    } footer: {
                        Text("Changing a podcast pins it to that value. Swipe a row to hand it back to the global default.")
                    }
                }

                if !standard.isEmpty {
                    Section {
                        ForEach(standard) { podcast in
                            PodcastSettingRow(
                                podcast: podcast,
                                keys: keys,
                                settings: settings,
                                save: { library.saveSettings() }
                            )
                        }
                    } header: {
                        HStack {
                            Text("Global setting")
                            Spacer()
                            Text("\(standard.count)")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "Find podcast")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle("Customised only", isOn: $customisedOnly)

                    Divider()

                    Button("Reset All to Global", systemImage: "arrow.counterclockwise", role: .destructive) {
                        resetAll()
                    }
                    .disabled(customCount == 0)
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
    }

    // MARK: - Data

    private var sortedPodcasts: [Podcast] {
        podcasts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private var visiblePodcasts: [Podcast] {
        var result = sortedPodcasts
        if customisedOnly {
            result = result.filter(isCustom)
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.author.localizedCaseInsensitiveContains(query)
            }
        }
        return result
    }

    private func isCustom(_ podcast: Podcast) -> Bool {
        keys.contains(where: podcast.hasOverride)
    }

    private var customCount: Int {
        podcasts.count(where: isCustom)
    }

    // MARK: - Bulk actions

    /// Clears every override so all podcasts track the global default again.
    private func resetAll() {
        withAnimation(.snappy) {
            for podcast in podcasts {
                for key in keys { podcast.clearOverride(key) }
            }
        }
        library.saveSettings()
    }

}

// MARK: - Per-podcast row

struct PodcastSettingRow: View {
    var podcast: Podcast
    var keys: [SettingKey]
    var settings: AppSettings
    var save: () -> Void

    private var editor: SettingsEditor {
        SettingsEditor(global: settings, podcast: podcast, save: save)
    }

    private var isCustom: Bool {
        keys.contains(where: podcast.hasOverride)
    }

    var body: some View {
        Group {
            if let single = keys.first, keys.count == 1 {
                if single.layout == .toggle {
                    // The setting this screen is for.
                    Toggle(isOn: editor.toggle(for: single)) { label }
                } else {
                    HStack(spacing: 10) {
                        label
                        Spacer(minLength: 8)
                        CompactSettingControl(key: single, editor: editor)
                    }
                }
            } else {
                // Several settings share the row, so each gets its own line.
                VStack(alignment: .leading, spacing: 8) {
                    label
                    ForEach(keys) { key in
                        HStack(spacing: 10) {
                            Text(key.shortTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 4)
                            CompactSettingControl(key: key, editor: editor)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .swipeActions(edge: .trailing) {
            if isCustom {
                Button("Follow Global", systemImage: "arrow.counterclockwise") {
                    withAnimation(.snappy) {
                        for key in keys { podcast.clearOverride(key) }
                    }
                    save()
                }
                .tint(.blue)
            }
        }
    }

    private var label: some View {
        HStack(spacing: 10) {
            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 6)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(podcast.title)
                    .font(.subheadline)
                    .lineLimit(1)

                Text(isCustom ? "Custom" : "Following global")
                    .font(.caption2)
                    .foregroundStyle(isCustom ? Color.appAccent : .secondary)
            }
        }
    }
}
