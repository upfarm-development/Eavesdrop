import Foundation

/// One chapter of an episode, with the end time already resolved.
struct Chapter: Identifiable, Sendable, Equatable {
    let id: Int
    var title: String
    var start: Double
    /// Filled in from the next chapter's start, or the episode's duration for the
    /// last one — the spec doesn't require publishers to state it.
    var end: Double
    var imageURL: URL?
    var link: URL?

    var duration: Double { max(end - start, 0) }

    func contains(_ time: Double) -> Bool {
        time >= start && time < end
    }

    /// How far through this chapter playback is, 0...1.
    func progress(at time: Double) -> Double {
        guard duration > 0 else { return time >= end ? 1 : 0 }
        return min(max((time - start) / duration, 0), 1)
    }

    func remaining(at time: Double) -> Double {
        max(end - time, 0)
    }
}

/// Finds an episode's chapters, wherever the publisher put them.
enum ChapterService {
    private struct Document: Decodable {
        var chapters: [Entry]?
    }

    private struct Entry: Decodable {
        var startTime: Double?
        var endTime: Double?
        var title: String?
        var img: String?
        var url: String?
        /// Publishers use this to mark filler the player should hide.
        var toc: Bool?
    }

    /// Keyed by episode rather than by source URL, because an episode now has two
    /// possible sources and a miss on one shouldn't re-run the other.
    @MainActor private static var cache: [String: [Chapter]] = [:]

    @MainActor
    static func chapters(for episode: Episode) async -> [Chapter] {
        if let cached = cache[episode.id] { return cached }

        // Read off the model before suspending: it's main-actor bound, and what
        // follows deliberately isn't.
        let key = episode.id
        let duration = episode.duration
        let document = episode.chaptersURL.flatMap { $0.isEmpty ? nil : URL(string: $0)?.secured }
        let audio = episode.playbackURL

        var parsed: [Chapter] = []
        if let document {
            parsed = await fetch(document, fallbackEnd: duration)
        }
        if parsed.isEmpty, let audio {
            parsed = await ID3Chapters.chapters(at: audio, fallbackEnd: duration)
        }

        // Empty results are cached too. Most episodes have no chapters at all, and
        // without this every play would re-read a tag to learn that again.
        cache[key] = parsed
        return parsed
    }

    /// Dropped when an episode finishes downloading, so the next play reads the
    /// local file instead of holding onto a miss from a failed network read.
    @MainActor
    static func forget(_ episode: Episode) {
        cache[episode.id] = nil
    }

    private static func fetch(_ url: URL, fallbackEnd: Double) async -> [Chapter] {
        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let document = try? JSONDecoder().decode(Document.self, from: data),
              let entries = document.chapters
        else { return [] }

        // `toc: false` marks a chapter the publisher doesn't want listed.
        let usable = entries
            .filter { $0.toc != false }
            .compactMap { entry -> (Double, Entry)? in
                guard let start = entry.startTime else { return nil }
                return (start, entry)
            }
            .sorted { $0.0 < $1.0 }

        return usable.enumerated().map { index, pair in
            let (start, entry) = pair
            let next = index + 1 < usable.count ? usable[index + 1].0 : nil
            let end = entry.endTime ?? next ?? max(fallbackEnd, start)
            return Chapter(
                id: index,
                title: entry.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? entry.title!
                    : "Chapter \(index + 1)",
                start: start,
                end: end,
                imageURL: entry.img.flatMap(URL.init(string:))?.secured,
                link: entry.url.flatMap(URL.init(string:))
            )
        }
    }
}
