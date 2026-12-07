import SwiftData
import SwiftUI

struct FolderDetailView: View {
    var folder: Folder
    /// Shuts the iPad's side panel, when this page *is* the panel's root.
    var onClosePanel: (() -> Void)? = nil

    @Environment(\.appSettings) private var settings
    @Environment(\.panelOpenPodcast) private var panelOpen
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library

    @State private var showingEditor = false

    private var layout: LibraryLayout { settings?.libraryLayout ?? .grid }

    /// The same rule the library uses: the window says how big a tile should be, this pane's share
    /// says how many fit.
    private var columnCount: Int {
        guard windowSize.width > 700 else {
            return min(max(settings?.gridColumnCount ?? 3, 3), 4)
        }
        let full = padDensity.columns(landscape: windowSize.width > windowSize.height)
        let fraction = windowSize.width > 0 ? paneWidth / windowSize.width : 1
        return max(2, Int((CGFloat(full) * fraction).rounded()))
    }

    @Environment(\.windowSize) private var windowSize
    @State private var paneWidth: CGFloat = 390
    @AppStorage("padDensity") private var padDensityRaw = PadDensity.standard.rawValue
    private var padDensity: PadDensity { PadDensity(rawValue: padDensityRaw) ?? .standard }

    private var gridSpacing: CGFloat {
        if !layout.showsLabels { return columnCount >= 4 ? 5 : 6 }
        return columnCount >= 4 ? 11 : 16
    }

    private var rowSpacing: CGFloat {
        layout.showsLabels ? gridSpacing + 4 : gridSpacing
    }

    private var gridColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: gridSpacing, alignment: .top), count: columnCount)
    }

    /// A link that pushes wherever this view actually is.
    @ViewBuilder
    private func panelAwareLink<Label: View>(
        _ podcast: Podcast,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if let panelOpen {
            // Opens beside this list rather than over it, so the press is seen.
            Button { panelOpen(podcast) } label: { label() }
                .buttonStyle(.pressable)
        } else {
            NavigationLink(value: podcast) { label() }
                .buttonStyle(.plain)
        }
    }

    private var members: [Podcast] {
        folder.podcasts.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                topBar
                header

                if members.isEmpty {
                    EmptyStateView(
                        symbol: "folder",
                        title: "Empty folder",
                        message: "Add podcasts to “\(folder.name)” from the library, or edit the folder to pick them here.",
                        actionTitle: "Edit Folder",
                        action: { showingEditor = true }
                    )
                    .frame(maxWidth: .infinity)
                } else if layout.isGrid {
                    LazyVGrid(columns: gridColumns, spacing: rowSpacing) {
                        ForEach(members) { podcast in
                            panelAwareLink(podcast) {
                                PodcastGridTile(
                                    podcast: podcast,
                                    showsUnplayedBadge: settings?.showUnplayedBadge ?? true,
                                    columnCount: columnCount,
                                    showsLabels: layout.showsLabels
                                )
                            }
                            .contextMenu { menu(for: podcast) }
                        }
                    }
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(members) { podcast in
                            panelAwareLink(podcast) {
                                PodcastListRow(
                                    podcast: podcast,
                                    showsUnplayedBadge: settings?.showUnplayedBadge ?? true
                                )
                                    .padding(.vertical, 8)
                            }
                            .contextMenu { menu(for: podcast) }
                            if podcast.id != members.last?.id {
                                Divider().opacity(0.4)
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .softTintCard()
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
        }
        .background { AmbientBackground(artwork: (settings?.artworkTintedPages ?? true) ? folder.coverArtworkURLs.first : nil) }
        // Same as the podcast page: a pushed page has to report its own
        // scroll or the dock never folds over it.
        .reportsScrollToDock()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showingEditor) {
            FolderEditorSheet(folder: folder, preselected: []) { _ in }
        }
    }

    /// Out of here, by whichever route this page was reached.
    private func leave() {
        if let onClosePanel {
            onClosePanel()
        } else {
            dismiss()
        }
    }

    /// Back chevron and "···", drawn in the content rather than in a system
    /// bar with nothing else in it — the folder's own name sits in the header
    /// right below, so the bar never needed a title of its own either.
    private var topBar: some View {
        HStack {
            Button {
                leave()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Metrics.adaptiveInk)
                    .frame(width: 40, height: 40)
                    .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("Back")

            Spacer()

            Menu {
                Button("Edit Folder", systemImage: "pencil") { showingEditor = true }
                Button("Refresh All", systemImage: "arrow.clockwise") {
                    Task {
                        for podcast in members { await library.refresh(podcast) }
                    }
                }
                Divider()
                Button("Delete Folder", systemImage: "trash", role: .destructive) {
                    library.deleteFolder(folder)
                    leave()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Metrics.adaptiveInk)
                    .frame(width: 40, height: 40)
                    .softTintCard(opacity: 0.55, radius: 20)
            }
            .accessibilityLabel("More")
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            StackedArtworkView(
                urls: folder.coverArtworkURLs,
                cornerRadius: Metrics.softTintTileRadius,
                placeholderSymbol: folder.symbol,
                tint: folder.tint.color
            )
            .frame(width: 84, height: 84)

            VStack(alignment: .leading, spacing: 5) {
                Text(folder.name)
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.22)
                Text("\(folder.podcastCount) podcast\(folder.podcastCount == 1 ? "" : "s")")
                    .font(.system(size: 14))
                    .foregroundStyle(.secondary)
                if LibraryMetrics.shared.unplayedCount(for: folder) > 0 {
                    GlassPill(tint: folder.tint.color) {
                        Text("\(LibraryMetrics.shared.unplayedCount(for: folder)) unplayed")
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private func menu(for podcast: Podcast) -> some View {
        Button(podcast.isPinned ? "Unpin" : "Pin to Top", systemImage: podcast.isPinned ? "pin.slash" : "pin.fill") {
            library.togglePin(podcast)
        }
        Button("Remove from Folder", systemImage: "folder.badge.minus") {
            library.move(podcast, to: nil)
        }
        Divider()
        Button("Unfollow", systemImage: "trash", role: .destructive) {
            library.unsubscribe(podcast)
        }
    }
}
