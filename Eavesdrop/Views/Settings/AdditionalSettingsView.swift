import SwiftUI

/// Smaller behavioural switches that don't belong to the nine per-podcast settings.
struct AdditionalSettingsView: View {
    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(SyncCoordinator.self) private var sync

    var body: some View {
        Group {
            if let settings {
                form(settings: settings)
            } else {
                ProgressView()
            }
        }
        .trueBlackSurface()
        .navigationTitle("Additional Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func form(settings: AppSettings) -> some View {
        Form {
            Section {
                Toggle(isOn: binding(\.smartResumeEnabled, on: settings)) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Smart Resume")
                            Text("Rewind 5 seconds when you press play again.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .foregroundStyle(Color.appAccent)
                    }
                }

                Toggle(isOn: binding(\.openPlayerOnPlay, on: settings)) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open Player on Play")
                            Text("Show the full player when you start an episode.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .foregroundStyle(Color.appAccent)
                    }
                }
            } header: {
                Text("Playback")
            } footer: {
                Text("A pause shorter than 3 seconds doesn't rewind, so tapping pause and play straight away won't walk the episode backwards.")
            }

            Section {
                Toggle(isOn: $hapticsOn) {
                    Label("Haptic Feedback", systemImage: "iphone.radiowaves.left.and.right")
                }
            } header: {
                Text("Feel")
            } footer: {
                Text("A light tap when you use the buttons on an episode card, and a tick as you slide across the tab bar. Off by default, and set separately on each device.")
            }

            Section {
                Toggle(isOn: binding(\.promptOnSubscribe, on: settings)) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Ask When Adding a Podcast")
                            Text("Choose following, downloads and retention as you add it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "questionmark.bubble")
                            .foregroundStyle(Color.appAccent)
                    }
                }
            } header: {
                Text("Adding Podcasts")
            } footer: {
                Text("With this off, a new podcast quietly follows the global defaults. Importing an OPML file never asks, either way.")
            }

            Section {
                LabeledContent {
                    Text(sync.statusTitle)
                        .foregroundStyle(sync.mode == .cloudKit ? Color.appAccent : .secondary)
                } label: {
                    Label("iCloud Sync", systemImage: sync.mode == .cloudKit ? "icloud.fill" : "icloud.slash")
                }

                if sync.duplicatesResolved > 0 {
                    LabeledContent("Duplicates merged", value: "\(sync.duplicatesResolved)")
                }
            } header: {
                Text("Sync")
            } footer: {
                Text(sync.statusDetail)
            }

            // Here because a missing notification has two explanations that look identical from
            // outside: nothing new was found, or iOS never woke the app to look.
            Section {
                LabeledContent {
                    Text(lastWakeDescription)
                        .foregroundStyle(.secondary)
                } label: {
                    Label("Last Checked", systemImage: "clock.arrow.circlepath")
                }

                LabeledContent {
                    Text(hasPendingWake == nil ? "…" : (hasPendingWake! ? "Queued" : "Not queued"))
                        .foregroundStyle(hasPendingWake == false ? Color.orange : Color.secondary)
                } label: {
                    Label("Next Check", systemImage: "arrow.clockwise")
                }

                // Only when there is something to say.
                if hasPendingWake == false {
                    if let gate = BackgroundActivity.gates().problem {
                        Text(gate)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    } else if let attempt = BackgroundActivity.lastAttempt {
                        Text(attempt.failure ?? "iOS accepted a request \(attempt.at.formatted(.relative(presentation: .named))) and is not holding it any more. Nothing here is switched off, so this is iOS deciding — a new one is queued whenever the app is opened.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                if let delivery {
                    LabeledContent {
                        Text(delivery.problem == nil ? "Will show" : "Blocked")
                            .foregroundStyle(delivery.problem == nil ? Color.secondary : Color.orange)
                    } label: {
                        Label("Alerts", systemImage: delivery.problem == nil ? "bell" : "bell.slash")
                    }

                    if let problem = delivery.problem {
                        Text(problem)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                ForEach(recentWakes.reversed()) { entry in
                    LabeledContent {
                        Text(entry.alerts == 0
                             ? (entry.finished ? "Nothing new" : "Cut short")
                             : "^[\(entry.alerts) alert](inflect: true)")
                            .foregroundStyle(.secondary)
                    } label: {
                        HStack(spacing: 6) {
                            Text(entry.at.formatted(date: .abbreviated, time: .shortened))
                                .font(.callout)
                            // Only a push is marked.
                            if entry.kind == .push {
                                Text("Push")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color.appAccent)
                            }
                        }
                    }
                }
            } header: {
                Text("Background Refresh")
            } footer: {
                Text("New episode alerts are posted when the app is woken to check, which now happens two ways: iOS schedules a check on its own, and a silent nudge asks for one shortly after shows publish. Wakes above are marked Push when it was the nudge. Both need Background App Refresh on for Eavesdrop in iOS Settings, and both stop if you swipe the app out of the app switcher, until you open it again. iOS also limits how often any app can be woken this way, so not every nudge arrives — which is normal rather than a fault. On rare installs iOS never takes up the scheduled check at all for reasons this screen can't see or name; Diagnostic Logging below records every attempt if that's what you're chasing.")
            }

            Section {
                Toggle(isOn: $diagnosticsOn) {
                    Label("Diagnostic Logging", systemImage: "stethoscope")
                }
                .onChange(of: diagnosticsOn) { _, on in
                    Diagnostics.isEnabled = on
                    logSize = Diagnostics.sizeOnDisk
                }

                if diagnosticsOn || logSize > 0 {
                    ShareLink(item: Diagnostics.location) {
                        Label("Share Log", systemImage: "square.and.arrow.up")
                    }
                    .disabled(logSize == 0)

                    Button(role: .destructive) {
                        Diagnostics.erase()
                        logSize = Diagnostics.sizeOnDisk
                    } label: {
                        Label("Erase Log", systemImage: "trash")
                    }
                    .disabled(logSize == 0)
                }
            } header: {
                Text("Diagnostics")
            } footer: {
                Text(diagnosticsFooter)
            }
        }
        .task {
            hasPendingWake = await BackgroundActivity.hasPendingWake()
            recentWakes = BackgroundActivity.entries
            delivery = await BackgroundActivity.delivery()
            logSize = Diagnostics.sizeOnDisk

        }
    }

    @AppStorage(Haptics.key) private var hapticsOn = false

    /// Nil until the scheduler answers, which is asynchronous.
    @State private var hasPendingWake: Bool?
    @State private var diagnosticsOn = Diagnostics.isEnabled
    @State private var logSize = Diagnostics.sizeOnDisk
    @State private var recentWakes: [BackgroundActivity.Entry] = []
    /// What iOS says it will do with an alert, which the app cannot infer from
    /// posting one — posting succeeds whether or not anything is shown.
    @State private var delivery: BackgroundActivity.Delivery?

    /// Read once when the screen opens rather than on every redraw: it is a file
    /// system call, and this row is not interesting enough to make one per frame.
    private var diagnosticsFooter: String {
        let base = "Records what the app is doing to a file on this iPhone — launch timings, "
            + "background refresh, and where time goes. Off by default and off after every "
            + "update. Nothing leaves the phone unless you share it."
        guard logSize > 0 else { return base }
        return base + " The log is currently \(ByteCountFormatStyle().format(Int64(logSize)))."
    }

    private var lastWakeDescription: String {
        guard let last = BackgroundActivity.lastRun else { return "Not since installing" }
        return last.at.formatted(.relative(presentation: .named))
    }

    private func binding(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>, on settings: AppSettings) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: {
                settings[keyPath: keyPath] = $0
                library.save()
            }
        )
    }
}
