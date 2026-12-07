import Foundation
import Observation
import SwiftUI

/// Owns an OPML import for its whole lifetime.
@MainActor
@Observable
final class OPMLImportCoordinator {
    static let shared = OPMLImportCoordinator()

    struct Failure: Identifiable {
        var id = UUID()
        var title: String
        var reason: String
    }

    struct Summary {
        var added: [String] = []
        var alreadyFollowed: [String] = []
        var failed: [Failure] = []
        var wasCancelled = false
        var finishedAt = Date()
        var duration: TimeInterval = 0
    }

    /// The three stretches of work a first import actually does. They used to be
    /// one visible step and two invisible ones, which is why the app looked frozen
    /// after the import "finished".
    enum Phase: Equatable {
        case subscribing
        case refreshing
        case artwork

        var title: String {
            switch self {
            case .subscribing: "Adding your podcasts"
            case .refreshing: "Fetching episodes"
            case .artwork: "Preparing artwork"
            }
        }

        var detail: String {
            switch self {
            case .subscribing: "Reading your subscription list."
            case .refreshing: "Downloading each show's episode list. This is the slow part."
            case .artwork: "Optimising covers now so the library scrolls smoothly later."
            }
        }
    }

    /// Feeds per store transaction. Saving after every feed means a full write —
    /// and a CloudKit export when sync is on — for each one.
    private static let saveBatchSize = 10

    private(set) var isImporting = false
    private(set) var completed = 0
    private(set) var total = 0
    private(set) var currentTitle: String?
    private(set) var summary: Summary?
    private(set) var errorText: String?
    private(set) var phase: Phase = .subscribing

    /// Drives the progress screen, and is deliberately one stored property rather than something
    /// derived from `isImporting`.
    private(set) var isShowingProgress = false

    /// Accumulated as the run goes rather than only at the end, so a feed that
    /// fails is visible while the import is still working through the rest.
    private(set) var failures: [Failure] = []

    /// Feed errors carry wording aimed at a developer. This is what the import
    /// summary shows next to a show's name, so it has to say what went wrong in
    /// terms of the feed rather than the transport.
    private static func readableReason(_ error: Error) -> String {
        if let feedError = error as? FeedError {
            switch feedError {
            case .badURL: return "That address isn't a valid feed URL."
            case .notAFeed: return "The address didn't return a podcast feed."
            case .network(let detail): return detail
            }
        }
        return error.localizedDescription
    }

    func acknowledge() {
        isShowingProgress = false
    }

    @ObservationIgnored private var task: Task<Void, Never>?

    private init() {}

    var progressFraction: Double {
        total > 0 ? Double(completed) / Double(total) : 0
    }

    func dismissSummary() {
        summary = nil
        errorText = nil
    }

    func cancel() {
        task?.cancel()
    }

    /// Fetches each new feed and decodes its cover while the progress screen is still up, so the
    /// first hard work is finished before anyone touches the library.
    private func warmUp(_ podcasts: [Podcast], library: LibraryStore) async {
        guard !podcasts.isEmpty else { return }

        phase = .refreshing
        total = podcasts.count
        completed = 0

        for podcast in podcasts {
            if Task.isCancelled { return }
            currentTitle = podcast.title
            await library.refresh(podcast)
            completed += 1
            await Task.yield()
        }

        library.flush()

        phase = .artwork
        total = podcasts.count
        completed = 0

        for podcast in podcasts {
            if Task.isCancelled { return }
            currentTitle = podcast.title
            if let url = podcast.artworkImageURL {
                _ = await ArtworkCache.shared.image(for: url)
            }
            completed += 1
            await Task.yield()
        }

        currentTitle = nil
    }

    func start(url: URL, library: LibraryStore, recreateFolders: Bool) {
        guard !isImporting else { return }

        errorText = nil
        summary = nil

        // Files from the picker live outside the sandbox; read before going async.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            errorText = "Couldn't read that file: \(error.localizedDescription)"
            return
        }

        let entries: [OPMLEntry]
        do {
            entries = try OPMLService.parse(data: data)
        } catch {
            errorText = error.localizedDescription
            return
        }

        isImporting = true
        isShowingProgress = true
        failures = []
        phase = .subscribing
        total = entries.count
        completed = 0

        task = Task { @MainActor [weak self] in
            var result = Summary()
            var added: [Podcast] = []
            let startedAt = Date()

            library.beginBatch()
            // Runs even on cancellation, and flushes whatever the batch holds.
            defer { library.endBatch() }

            for entry in entries {
                guard let self else { return }
                if Task.isCancelled {
                    result.wasCancelled = true
                    break
                }

                self.currentTitle = entry.title

                if library.isSubscribed(feedURL: entry.feedURL) {
                    result.alreadyFollowed.append(entry.title)
                } else {
                    do {
                        let podcast = try await library.subscribe(feedURL: entry.feedURL)
                        result.added.append(podcast.title)
                        added.append(podcast)

                        if recreateFolders, let name = entry.folderName {
                            let folder = library.folder(named: name)
                                ?? library.createFolder(name: name, symbol: "folder.fill", tint: .indigo)
                            if let folder { library.move(podcast, to: folder) }
                        }
                    } catch {
                        self.failures.append(
                            Failure(title: entry.title, reason: Self.readableReason(error))
                        )
                    }
                }

                self.completed += 1

                // Commit periodically so a crash or a Stop doesn't discard the run,
                // without paying a store write per feed.
                if self.completed % Self.saveBatchSize == 0 {
                    library.flush()
                }

                // Inserting a feed's episodes happens on the main context, so hand
                // the run loop a turn between feeds — otherwise a 99-feed import
                // locks the UI solid for its whole duration.
                await Task.yield()
            }

            guard let self else { return }

            // Subscribing only records the feeds.
            if !result.wasCancelled {
                library.flush()
                await self.warmUp(added, library: library)
            }

            result.failed = self.failures
            result.finishedAt = .now
            result.duration = Date().timeIntervalSince(startedAt)
            self.summary = result
            self.isImporting = false
            self.currentTitle = nil
            self.task = nil
        }
    }
}
