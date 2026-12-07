import SwiftUI

/// The nine tunable settings rendered inline. Used by a single podcast's settings
/// screen; the global screen instead links each setting to `SettingDetailView`.
struct PreferenceSections: View {
    var editor: SettingsEditor

    var body: some View {
        Section {
            SettingRow(key: .localSort, editor: editor)
            SettingRow(key: .feedSort, editor: editor)
        } header: {
            Text("Sorting")
        } footer: {
            Text("The first order applies to your downloads and added episodes; the second to the full feed listing.")
        }

        Section {
            SettingRow(key: .followNewEpisodes, editor: editor)
            SettingRow(key: .notifyNewEpisodes, editor: editor)
            SettingRow(key: .autoDownload, editor: editor)
        } header: {
            Text("New Episodes")
        } footer: {
            Text(editor.effective.autoDownload.detail)
        }

        Section {
            SettingRow(key: .autoDelete, editor: editor)
            SettingRow(key: .episodesToKeep, editor: editor)
        } header: {
            Text("Storage")
        } footer: {
            Text("Episodes are removed from disk only — playback position and played state are kept.")
        }

        Section {
            // One row, not two stacked ones. Intro and outro are a single decision
            // and each was taking a full row of its own to set a number that moves
            // in five-second steps.
            TrimRow(
                intro: editor.skipIntro,
                outro: editor.skipOutro,
                introIsCustom: editor.isPodcastScope && editor.isOverridden(.skipIntro),
                outroIsCustom: editor.isPodcastScope && editor.isOverridden(.skipOutro)
            )
            SettingRow(key: .trimSilence, editor: editor)
        } header: {
            Text("Trim")
        } footer: {
            Text("Intro and outro are adjusted in \(Tuning.skipStep) second steps: playback starts after the intro and finishes before the outro. Trim silence shortens the pauses inside an episode without touching anything that is said — it needs the episode downloaded.")
        }

        Section {
            SettingRow(key: .voiceEnhancement, editor: editor)
            SettingRow(key: .voiceLevelling, editor: editor)
        } header: {
            Text("Voice")
        } footer: {
            // Both, because they are two halves of the same complaint and read as alternatives when
            // only one is described.
            VStack(alignment: .leading, spacing: 8) {
                Text(SettingKey.voiceEnhancement.footnote)
                Text(SettingKey.voiceLevelling.footnote)
            }
        }

        Section {
            SettingRow(key: .playbackSpeed, editor: editor)
        } header: {
            Text("Speed")
        } footer: {
            Text("Fine tune in 0.05× steps with the − and + buttons.")
        }
    }
}

// MARK: - Row

/// One setting, laid out according to `key.layout`.
struct SettingRow: View {
    var key: SettingKey
    var editor: SettingsEditor
    /// Sheet-local wording, where a screen asks the question rather than names
    /// the setting. Defaulted, so every existing call site is untouched.
    var title: String? = nil
    /// Whether to draw the leading symbol. Settings is a list of settings and
    /// the glyphs help scan it; a sheet asking five questions in a row is not.
    var showsIcon: Bool = true

    var body: some View {
        switch key.layout {
        case .toggle:
            // The switch owns its label so the whole row is a tap target.
            Toggle(isOn: toggleBinding) {
                SettingLabel(key: key, editor: editor, title: title, showsIcon: showsIcon)
            }

        case .inline:
            HStack(spacing: 12) {
                SettingLabel(key: key, editor: editor, title: title, showsIcon: showsIcon)
                Spacer(minLength: 8)
                SettingControl(key: key, editor: editor)
            }

        case .stacked:
            VStack(alignment: .leading, spacing: 10) {
                SettingLabel(key: key, editor: editor, title: title, showsIcon: showsIcon)
                SettingControl(key: key, editor: editor)
            }
            .padding(.vertical, 4)
        }
    }

    // One mapping, on the editor. This was the second copy of it, and the
    // existence of two is how the other one came to be wrong.
    private var toggleBinding: Binding<Bool> { editor.toggle(for: key) }
}

/// The row's icon and title. In podcast scope a customised row gets a small dot,
/// so it's clear at a glance what "Follow Global Defaults" would reset.
struct SettingLabel: View {
    var key: SettingKey
    var editor: SettingsEditor
    var title: String? = nil
    var showsIcon: Bool = true

    private var isCustom: Bool {
        editor.isPodcastScope && editor.isOverridden(key)
    }

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(title ?? key.title)
                if isCustom {
                    Circle()
                        .fill(Color.appAccent)
                        .frame(width: 6, height: 6)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("Customised for this podcast")
                }
            }
        } icon: {
            if showsIcon {
                Image(systemName: key.symbol)
                    .foregroundStyle(Color.appAccent)
            }
        }
        .animation(.snappy(duration: 0.2), value: isCustom)
    }
}

// MARK: - Controls

/// Full-size control for one setting.
struct SettingControl: View {
    var key: SettingKey
    var editor: SettingsEditor

    var body: some View {
        switch key {
        case .localSort:
            Picker("", selection: editor.localSort) {
                ForEach(LocalEpisodeSort.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .feedSort:
            Picker("", selection: editor.feedSort) {
                ForEach(EpisodeSort.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .voiceEnhancement:
            Picker("", selection: editor.voiceEnhancement) {
                ForEach(AudioLevel.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        case .voiceLevelling:
            Picker("", selection: editor.voiceLevelling) {
                ForEach(AudioLevel.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        case .notifyNewEpisodes, .followNewEpisodes, .trimSilence:
            Toggle("", isOn: editor.toggle(for: key))
                .labelsHidden()

        case .autoDownload:
            Picker("", selection: editor.autoDownload) {
                ForEach(AutoDownloadPolicy.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)

        case .autoDelete:
            Picker("", selection: editor.autoDelete) {
                ForEach(AutoDeletePolicy.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .skipIntro:
            SkipControl(value: editor.skipIntro)

        case .skipOutro:
            SkipControl(value: editor.skipOutro)

        case .episodesToKeep:
            CountControl(value: editor.episodesToKeep)

        case .playbackSpeed:
            SpeedControl(value: editor.playbackSpeed)
        }
    }
}

/// Narrow trailing control for the per-podcast rows in `SettingDetailView`, where
/// many podcasts share one screen and each row has to stay on one line.
struct CompactSettingControl: View {
    var key: SettingKey
    var editor: SettingsEditor

    var body: some View {
        switch key {
        // Following used to fall through to an EmptyView here, because the only row that asked for
        // it drew a full-width Toggle of its own instead.
        case .voiceEnhancement:
            Picker("", selection: editor.voiceEnhancement) {
                ForEach(AudioLevel.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        case .voiceLevelling:
            Picker("", selection: editor.voiceLevelling) {
                ForEach(AudioLevel.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        case .notifyNewEpisodes, .followNewEpisodes, .trimSilence:
            Toggle("", isOn: editor.toggle(for: key))
                .labelsHidden()

        case .localSort:
            Picker("", selection: editor.localSort) {
                ForEach(LocalEpisodeSort.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .feedSort:
            Picker("", selection: editor.feedSort) {
                ForEach(EpisodeSort.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .autoDownload:
            // Segmented is too wide for a list row; a menu shows the same choices.
            Picker("", selection: editor.autoDownload) {
                ForEach(AutoDownloadPolicy.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            // Two options, and the global row above already draws them this way.
            .pickerStyle(.segmented)

        case .autoDelete:
            Picker("", selection: editor.autoDelete) {
                ForEach(AutoDeletePolicy.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case .skipIntro:
            steppedValue(
                text: Tuning.formatSkip(editor.effective.skipIntro),
                stepper: Stepper("", value: editor.skipIntro, in: Tuning.skipRange, step: Tuning.skipStep)
            )

        case .skipOutro:
            steppedValue(
                text: Tuning.formatSkip(editor.effective.skipOutro),
                stepper: Stepper("", value: editor.skipOutro, in: Tuning.skipRange, step: Tuning.skipStep)
            )

        case .episodesToKeep:
            steppedValue(
                text: editor.effective.episodesToKeep == 0 ? "All" : "\(editor.effective.episodesToKeep)",
                stepper: Stepper("", value: editor.episodesToKeep, in: Tuning.keepRange)
            )

        case .playbackSpeed:
            steppedValue(
                text: Tuning.formatSpeed(editor.effective.playbackSpeed),
                stepper: Stepper("", value: editor.playbackSpeed, in: Tuning.speedRange, step: Tuning.speedStep)
            )

        }
    }

    private func steppedValue(text: String, stepper: some View) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            stepper
                .labelsHidden()
        }
    }
}

// MARK: - Specialised controls

/// A single trim value in 5 second steps.
struct SkipControl: View {
    @Binding var value: Int

    var body: some View {
        HStack {
            Text(Tuning.formatSkip(value))
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Spacer()
            Stepper("", value: $value, in: Tuning.skipRange, step: Tuning.skipStep)
                .labelsHidden()
        }
    }
}

/// "How many episodes to keep before deleting old ones."
struct CountControl: View {
    @Binding var value: Int

    private let presets = [0, 3, 5, 10, 25]

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(Tuning.formatKeep(value))
                    .font(.title3.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                Stepper("", value: $value, in: Tuning.keepRange)
                    .labelsHidden()
            }

            HStack(spacing: 8) {
                ForEach(presets, id: \.self) { preset in
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { value = preset }
                    } label: {
                        Text(preset == 0 ? "All" : "\(preset)")
                            .font(.caption.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                value == preset ? AnyShapeStyle(Color.appAccent.opacity(0.2)) : AnyShapeStyle(.quaternary),
                                in: .capsule
                            )
                            .foregroundStyle(value == preset ? Color.appAccent : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Playback speed in 0.05× steps.
struct SpeedControl: View {
    @Binding var value: Double
    /// Just the steppers and the number.
    var isCompact: Bool = false

    private let presets = Tuning.speedPresets

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                nudgeButton(symbol: "minus", delta: -Tuning.speedStep)

                Text(Tuning.formatSpeed(value))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)

                nudgeButton(symbol: "plus", delta: Tuning.speedStep)
            }

            if !isCompact {
                Slider(
                    // Clamped on read as well as write: a speed saved under an
                    // older, wider range would otherwise sit outside the bounds.
                    value: Binding(
                        get: { Tuning.clampSpeed(value) },
                        set: { value = Tuning.clampSpeed($0) }
                    ),
                    in: Tuning.speedRange,
                    step: Tuning.speedStep
                )

                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { preset in
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { value = preset }
                        } label: {
                            Text(preset == 1.0 ? "1×" : "\(preset.formatted(.number.precision(.fractionLength(0...2))))×")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 7)
                                .background(
                                    abs(value - preset) < 0.005
                                        ? AnyShapeStyle(Color.appAccent.opacity(0.2))
                                        : AnyShapeStyle(.quaternary),
                                    in: .capsule
                                )
                                .foregroundStyle(abs(value - preset) < 0.005 ? Color.appAccent : Color.primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func nudgeButton(symbol: String, delta: Double) -> some View {
        Button {
            value = Tuning.clampSpeed(value + delta)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.bold))
                .frame(width: 38, height: 38)
                .contentShape(.circle)
        }
        .buttonStyle(.glass)
        .buttonRepeatBehavior(.enabled)
    }
}


// MARK: - Trim

/// Intro and outro on one row.
struct TrimRow: View {
    @Binding var intro: Int
    @Binding var outro: Int
    /// Marks a value pinned to one podcast, matching the dot `SettingLabel` uses.
    var introIsCustom: Bool = false
    var outroIsCustom: Bool = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                TrimStepper(title: "Intro", value: $intro, isCustom: introIsCustom)
                TrimStepper(title: "Outro", value: $outro, isCustom: outroIsCustom)
            }

            VStack(alignment: .leading, spacing: 14) {
                TrimStepper(title: "Intro", value: $intro, isCustom: introIsCustom)
                TrimStepper(title: "Outro", value: $outro, isCustom: outroIsCustom)
            }
        }
    }
}

/// One half of the trim row: a name, the value, and the stepper that moves it.
struct TrimStepper: View {
    var title: String
    @Binding var value: Int
    var isCustom: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                if isCustom {
                    Circle()
                        .fill(Color.appAccent)
                        .frame(width: 6, height: 6)
                        .accessibilityLabel("Customised for this podcast")
                }
            }

            HStack(spacing: 6) {
                Text(Tuning.formatSkip(value))
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(value == 0 ? .secondary : .primary)
                    // A minute reads as "1m 10s", which is wide enough to wrap inside a cell this
                    // narrow.
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 0)

                Stepper("", value: $value, in: Tuning.skipRange, step: Tuning.skipStep)
                    .labelsHidden()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) trim, \(Tuning.formatSkip(value))")
    }
}
