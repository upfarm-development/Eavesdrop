import SwiftData
import SwiftUI

/// Per-podcast settings. Identical controls to the global screen, plus a
/// Global/Custom badge on every row.
struct PodcastSettingsView: View {
    var podcast: Podcast

    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(AutomationEngine.self) private var automation

    var body: some View {
        Group {
            if let settings {
                form(settings: settings)
            } else {
                ProgressView()
            }
        }
        .trueBlackSurface()
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        let editor = SettingsEditor(global: settings, podcast: podcast, save: { library.saveSettings() })

        Form {
            Section {
                HStack(spacing: 14) {
                    ArtworkView(url: podcast.artworkImageURL, cornerRadius: 12)
                        .frame(width: 62, height: 62)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(podcast.title)
                            .font(.headline)
                            .lineLimit(2)
                        Text(podcast.overrideCount == 0
                             ? "Following all global defaults"
                             : "\(podcast.overrideCount) custom setting\(podcast.overrideCount == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(podcast.overrideCount == 0 ? .secondary : Color.appAccent)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 4)
            } footer: {
                Text("Every setting starts out following your global defaults. Change one here and this podcast keeps that value from then on, even when the global default moves.")
            }

            PreferenceSections(editor: editor)

            Section {
                LabeledContent("Effect", value: automation.retentionSummary(for: podcast))
                let downloaded = LibraryMetrics.shared.downloadedCount(for: podcast)
                LabeledContent("Downloaded", value: "\(downloaded) episode\(downloaded == 1 ? "" : "s")")
            } header: {
                Text("Right Now")
            }

            Section {
                Button("Follow Global Defaults", systemImage: "arrow.counterclockwise", role: .destructive) {
                    withAnimation(.snappy) { editor.resetAllOverrides() }
                }
                .disabled(podcast.overrideCount == 0)
            } footer: {
                Text("Clears every custom value on this podcast.")
            }

            Section("Feed") {
                LabeledContent("Address") {
                    Text(podcast.feedURL)
                        .font(.caption)
                        .lineLimit(3)
                        .multilineTextAlignment(.trailing)
                        .textSelection(.enabled)
                }
                if let refreshed = podcast.lastRefreshed {
                    LabeledContent("Last refreshed", value: refreshed.formatted(.relative(presentation: .named)))
                }
                if !podcast.categories.isEmpty {
                    LabeledContent("Categories", value: podcast.categories.prefix(3).joined(separator: ", "))
                }
            }
        }
    }

}
