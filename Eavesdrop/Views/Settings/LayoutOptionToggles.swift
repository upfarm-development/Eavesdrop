import SwiftUI
import UIKit

/// The layout switches.
struct LayoutOptionToggles: View {
    var settings: AppSettings

    @Environment(LibraryStore.self) private var library
    @AppStorage("wideHomeArrangement")
    private var wideArrangementRaw = LibraryView.WideArrangement.pinsBesideFolders.rawValue

    var body: some View {
        Group {
            // Phone only, because the thing it sets is: it drives the tab bar's minimize behaviour,
            // and a wide window draws a bottom bar of its own that has no such behaviour.
            if UIDevice.current.userInterfaceIdiom != .pad {
                Toggle(isOn: binding(\.pinPlayerBar)) {
                    row("Keep Bars Pinned",
                        "Stop the tab bar and mini player shrinking as you scroll.",
                        "dock.rectangle")
                }
            }

            Toggle(isOn: binding(\.showContinueListening)) {
                row("Continue Listening", "A row at the top of Home for picking up where you left off.", "play.circle.fill")
            }

            // The idiom, not the size class: this card is a sheet, and a sheet on iPad reports
            // compact width — so the size class hid the picker on exactly the device it exists for.
            if UIDevice.current.userInterfaceIdiom == .pad {
                // Three options, so segmented like the rest — but this is the one picker whose menu
                // rows carried a line of explanation each, and a segment can only hold the name.
                Picker(selection: $wideArrangementRaw) {
                    ForEach(LibraryView.WideArrangement.allCases) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                } label: {
                    Text("Arrangement")
                }
                .pickerStyle(.segmented)

                if let arrangement = LibraryView.WideArrangement(rawValue: wideArrangementRaw) {
                    Text(arrangement.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Toggle(isOn: binding(\.artworkTintedPages)) {
                // Named for what it colours, not for what it colours *with*.
                row("Folder & Playlist Tint",
                    "Colour these pages using the covers inside them.",
                    "paintpalette")
            }

            Toggle(isOn: binding(\.showUnplayedBadge)) {
                row("Unplayed Badge", "Show the unplayed count on podcast artwork.", "app.badge")
            }

            Toggle(isOn: binding(\.showFolderNamesInArtwork)) {
                row("Folder Names", "Show folder names in the artwork-only layout.", "folder")
            }

            Toggle(isOn: binding(\.showSeasonTabs)) {
                row("Season Tabs", "Add a season filter to shows that publish seasons.", "square.stack")
            }
        }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(Color.appAccent)
        }
    }

    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<AppSettings, Value>) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: {
                settings[keyPath: keyPath] = $0
                library.save()
            }
        )
    }
}

/// How Home is arranged, as a card rather than a menu.
