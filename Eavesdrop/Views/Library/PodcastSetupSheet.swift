import SwiftData
import SwiftUI

/// Offered right after a podcast is added, so the decisions that matter most — whether it feeds
/// your queue, whether it downloads, and how much it keeps — are made once, at the moment you have
/// context, rather than hunted down later.
struct PodcastSetupSheet: View {
    var podcast: Podcast

    @Environment(\.appSettings) private var settings
    @Environment(LibraryStore.self) private var library
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @Query(sort: [SortDescriptor(\Folder.name, comparator: .localizedStandard)])
    private var folders: [Folder]

    /// Seeded with a close estimate so the sheet opens at roughly the right size and settles onto
    /// the measured height rather than growing into it.
    @State private var contentHeight: CGFloat = 640

    /// The decisions worth asking about on arrival.
    private let keys: [SettingKey] = [
        .followNewEpisodes, .notifyNewEpisodes, .autoDownload, .autoDelete, .episodesToKeep
    ]

    private var sheetBackground: Color {
        if settings?.plainBackgrounds ?? false { return AmbientBackground.plainColour }
        return colorScheme == .dark ? .black : Metrics.softTintBase
    }

    var body: some View {
        Group {
            if let settings {
                content(settings: settings)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // Routed through the same switch the rest of the app uses, so Plain
        // Backgrounds still means something here — hardcoding the warm base
        // made this the one surface that ignored it.
        .background(sheetBackground.ignoresSafeArea())
        // The scroll view already reserves the home-indicator inset inside the
        // measured content, so the detent is exactly the content height.
        .presentationDetents([.height(contentHeight)])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder
    private func content(settings: AppSettings) -> some View {
        let editor = SettingsEditor(global: settings, podcast: podcast, save: { library.saveSettings() })
        let rules = podcast.settings(global: settings)

        // The scroll view is only insurance for the largest text sizes; at normal
        // sizes the detent matches the content exactly and nothing moves.
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                topBar
                header
                if let suggestion { folderRow(suggestion) }
                card(editor: editor)

                Text(summary(rules))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 18)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Cancel opposite Done, where a sheet's two answers belong.
    private var topBar: some View {
        HStack {
            // Still undoes the follow — see the note above — just no longer
            // coloured as though it destroys something, matching the mockup's
            // own quieter treatment of a routine "back out of this" action.
            Button("Cancel") {
                library.cancelSetup(for: podcast)
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button("Done") { dismiss() }
                .buttonStyle(.softTintPrimary)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ArtworkView(url: podcast.artworkImageURL, cornerRadius: 16)
                .frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

            VStack(alignment: .leading, spacing: 3) {
                Text(podcast.title)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.22)
                    .lineLimit(2)
                Text("Now following · \(podcast.displayAuthor)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.appAccent)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)
        }
    }

    // MARK: - Where it belongs

    /// The folder this show's own category points at.
    private var suggestion: (name: String, existing: Folder?)? {
        guard let category = podcast.categories.first?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !category.isEmpty else { return nil }
        // Filed somewhere else already — by hand, or by a smart pass. That is a
        // decision, and this has nothing to add to it.
        if let current = podcast.folder, current.name != category { return nil }
        return (category, folders.first { $0.name == category })
    }

    /// Whether the show is already sitting in the folder being suggested, which is the state one
    /// tap of this row produces.
    private var isFiled: Bool {
        guard let suggestion, let current = podcast.folder else { return false }
        return current.name == suggestion.name
    }

    private func folderRow(_ suggestion: (name: String, existing: Folder?)) -> some View {
        Button {
            file(into: suggestion)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: suggestion.existing == nil ? "folder.badge.plus" : "folder")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.appAccent)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Add to \(suggestion.name)")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                    // Says which of the two it is, because creating a folder and
                    // filing into one you already keep are different decisions.
                    Text(detail(for: suggestion))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                // A tickbox, on the side every other tickbox is on.
                ZStack {
                    Circle()
                        .fill(isFiled ? Color.appAccent : Color.clear)
                        .overlay {
                            if !isFiled {
                                Circle().strokeBorder(.secondary.opacity(0.4), lineWidth: 1.5)
                            }
                        }
                    if isFiled {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 26, height: 26)
                .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .softTintCard(opacity: 1, radius: 22)
        .animation(.snappy(duration: 0.2), value: isFiled)
    }

    private func detail(for suggestion: (name: String, existing: Folder?)) -> String {
        guard let existing = suggestion.existing else {
            return "Creates a folder for this category"
        }
        let count = existing.podcastCount
        return "\(count) podcast\(count == 1 ? "" : "s") already there"
    }

    private func file(into suggestion: (name: String, existing: Folder?)) {
        guard !isFiled else {
            podcast.folder = nil
            library.save()
            LibraryMetrics.shared.invalidate()
            return
        }

        let folder: Folder
        if let existing = suggestion.existing {
            folder = existing
        } else {
            folder = Folder(name: suggestion.name, sortIndex: (folders.map(\.sortIndex).max() ?? -1) + 1)
            context.insert(folder)
        }
        podcast.folder = folder
        library.save()
        LibraryMetrics.shared.invalidate()
    }
    /// An inset-grouped card, hand-built because a `Form` can't be measured for
    /// the detent and would add its own scrolling.
    private func card(editor: SettingsEditor) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                SettingRow(key: key, editor: editor, title: label(for: key), showsIcon: false)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                if index < keys.count - 1 {
                    // Inset equally at both ends. Indented 50 on the left and
                    // bled to the card's edge on the right, it read as a line
                    // pointing somewhere rather than as a separator.
                    Divider().padding(.horizontal, 16)
                }
            }
        }
        .softTintCard(opacity: 1, radius: 22)
    }

    /// The sheet asks each setting as a question, in the mockup's own words;
    /// Settings names the same setting, for a reader who came looking for it.
    /// Two readings of one setting, so neither screen has to compromise.
    private func label(for key: SettingKey) -> String {
        switch key {
        case .followNewEpisodes: "Add new episodes to Latest"
        case .notifyNewEpisodes: "Notify me"
        case .autoDownload: "New episodes"
        case .autoDelete: "Delete downloads"
        case .episodesToKeep: "Keep"
        default: key.title
        }
    }

    /// Spells out the combined effect, since download and keep-count interact.
    private func summary(_ rules: ResolvedSettings) -> String {
        var parts: [String] = []

        parts.append(rules.followNewEpisodes
                     ? "New episodes show up in Latest."
                     : "New episodes stay in the feed.")

        switch rules.autoDownload {
        case .stream:
            parts.append("They stream rather than download.")
        case .download:
            parts.append(rules.episodesToKeep > 0
                         ? "The \(rules.episodesToKeep) newest are downloaded and kept."
                         : "Every new episode is downloaded.")
        }

        if rules.autoDelete != .never {
            parts.append("Downloads are removed \(rules.autoDelete.label.lowercased()).")
        }

        if rules.notifyNewEpisodes {
            parts.append("You'll be told when it publishes.")
        }

        return parts.joined(separator: " ")
    }
}
