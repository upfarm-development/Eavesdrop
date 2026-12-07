import SwiftUI

/// Everything about how the app looks, gathered in one place rather than scattered
/// through the behavioural settings.
struct AppearanceSettingsView: View {
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library

    @AppStorage("padDensity") private var padDensityRaw = PadDensity.standard.rawValue
    @State private var showingReorder = false

    /// Written through the store rather than the view, so the change is saved and
    /// Home animates to it exactly as it did from the card.
    private func layoutBindingFor(_ settings: AppSettings) -> Binding<LibraryLayout> {
        Binding(
            get: { settings.libraryLayout },
            set: { newValue in
                withAnimation(.snappy) { settings.libraryLayout = newValue }
                library.save()
            }
        )
    }

    private func densityBindingFor(_ settings: AppSettings) -> Binding<Int> {
        Binding(
            get: { min(max(settings.gridColumnCount, 3), 4) },
            set: { newValue in
                withAnimation(.snappy) { settings.gridColumnCount = newValue }
                library.save()
            }
        )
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
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        Form {
            Section {
                // Segmented rather than a menu: three options, all of them one word, and the one in
                // force is the thing worth seeing without opening anything.
                Picker(selection: binding(\.appearance, on: settings)) {
                    ForEach(AppTheme.allCases) { theme in
                        Text(theme.label).tag(theme)
                    }
                } label: {
                    Text("Theme")
                }
                .pickerStyle(.segmented)
            } header: {
                Text("Theme")
            } footer: {
                Text("System follows your iPhone's light or dark setting, including any schedule you've set for it.")
            }

            Section {
                Toggle(isOn: binding(\.accentPlayerControls, on: settings)) {
                    Label("Accent the Controls", systemImage: "playpause.circle")
                }
            } header: {
                Text("Now Playing")
            } footer: {
                Text("Accenting the controls colours the play button and the skips.")
            }

            Section {
                NavigationLink {
                    AppIconPicker()
                } label: {
                    Label("App Icon", systemImage: "app.badge")
                }
            } header: {
                Text("Colour")
            }

            Section {
                Toggle(isOn: binding(\.plainBackgrounds, on: settings)) {
                    Label("Plain Backgrounds", systemImage: "square.slash")
                }

                Toggle(isOn: binding(\.trueBlackDark, on: settings)) {
                    Label("True Black", systemImage: "circle.righthalf.filled")
                }
                // Nothing to set when the app is never dark. Hidden rather than
                // disabled: a switch that cannot do anything invites a tap to
                // find out why.
                .disabled(settings.appearance == .light)
            } header: {
                Text("Background")
            } footer: {
                Text(backgroundFooter(settings))
            }

            // Everything Home's layout card used to hold.
            Section {
                // Words, not the symbols this offered as a menu.
                Picker(selection: layoutBindingFor(settings)) {
                    ForEach(LibraryLayout.allCases) { option in
                        Text(option.label).tag(option)
                    }
                } label: {
                    Text("View")
                }
                .pickerStyle(.segmented)

                if settings.libraryLayout.isGrid {
                    // The iPad sets its own count outright. Scaling the phone's 3
                    // or 4 by the window's width gave six or eight tiles under a
                    // control that said three.
                    if UIDevice.current.userInterfaceIdiom == .pad {
                        Picker(selection: $padDensityRaw) {
                            ForEach(PadDensity.allCases) { option in
                                Text(option.label).tag(option.rawValue)
                            }
                        } label: {
                            Text("Density")
                        }
                        .pickerStyle(.segmented)
                    } else {
                        Picker(selection: densityBindingFor(settings)) {
                            ForEach(3...4, id: \.self) { count in
                                Text("\(count) per row").tag(count)
                            }
                        } label: {
                            Text("Density")
                        }
                        .pickerStyle(.segmented)
                    }
                }

                Button {
                    showingReorder = true
                } label: {
                    Label("Reorder Sections", systemImage: "arrow.up.arrow.down")
                }
            } header: {
                Text("Home")
            } footer: {
                if UIDevice.current.userInterfaceIdiom == .pad {
                    Text("Each density uses one more column in landscape than in portrait, so the artwork stays the same size when the iPad turns.")
                }
            }

            Section {
                LayoutOptionToggles(settings: settings)
            } header: {
                Text("Layout")
            } footer: {
                Text("Season tabs only appear on podcasts whose feed actually carries season numbers.")
            }
        }
        .sheet(isPresented: $showingReorder) {
            ReorderHomeSheet()
        }
    }

    private func backgroundFooter(_ settings: AppSettings) -> String {
        var parts = [
            settings.plainBackgrounds
                ? "Backgrounds are a flat colour throughout the app."
                : "A faint colour sits behind the glass on every screen. Turn this on for plain white or dark instead."
        ]
        if settings.appearance == .light {
            parts.append("True Black needs a dark theme.")
        } else {
            parts.append(settings.trueBlackDark
                         ? "Dark screens are pure black, which an OLED display leaves unlit."
                         : "True Black makes dark screens pure black rather than near-black.")
        }
        return parts.joined(separator: " ")
    }

    private func binding<Value>(
        _ keyPath: ReferenceWritableKeyPath<AppSettings, Value>,
        on settings: AppSettings
    ) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: {
                settings[keyPath: keyPath] = $0
                library.save()
            }
        )
    }

}
