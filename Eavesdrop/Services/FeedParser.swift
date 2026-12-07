import CryptoKit
import Foundation

struct ParsedEpisode: Sendable {
    var guid: String
    var title: String
    var summary: String
    var audioURL: String
    var artworkURL: String?
    var publishedAt: Date
    var duration: Double
    var seasonNumber: Int?
    /// Podcasting 2.0 `<podcast:chapters>` — a URL to a separate JSON document.
    var chaptersURL: String?
    /// Podcasting 2.0 `<podcast:transcript>` — a URL to a separate document, and
    /// the type that says how to read it.
    var transcriptURL: String?
    var transcriptType: String?
    var episodeNumber: Int?
    var isExplicit: Bool
    var byteLength: Int64
}

struct ParsedFeed: Sendable {
    var title: String
    var author: String
    var summary: String
    var artworkURL: String?
    var websiteURL: String?
    var language: String?
    var categories: [String]
    /// `<itunes:type>` — "serial" when the show is meant to be heard in order, which is the closest
    /// thing a feed says about whether a season tells one story or twelve separate ones.
    var isSerial: Bool
    var episodes: [ParsedEpisode]
    /// What to remember about this download of the feed once its episodes have been merged — not
    /// before.
    var pendingValidators: FeedCache.Validators? = nil
}

enum FeedError: LocalizedError {
    case badURL
    case network(String)
    case notAFeed

    var errorDescription: String? {
        switch self {
        case .badURL: "That doesn't look like a valid feed address."
        case .network(let detail): detail
        case .notAFeed: "No podcast episodes were found at that address."
        }
    }
}

/// Fetches and parses RSS podcast feeds, including the iTunes and Podcasting 2.0 namespaces that
/// carry artwork, duration and season/episode numbers.
enum FeedCache {
    private static let key = "feedValidators"
    private static let generationKey = "feedParserGeneration"

    /// Bump when the parser learns to read something new.
    static let generation = 2

    struct Validators: Codable {
        var etag: String?
        var lastModified: String?
        var bodyHash: String?
        /// How many times running this feed has answered a conditional request with the whole body,
        /// unchanged.
        var unchangedStreak: Int?
    }

    /// After this many wasted bodies in a row, a feed is asked less often.
    private static let backoffAfter = 3

    /// How stale a feed may get before a sweep asks again.
    static func refreshWindow(base: TimeInterval, ignoringValidators: Bool) -> TimeInterval {
        ignoringValidators ? max(base, 60 * 60) : base
    }

    /// The feeds currently in backoff, read once rather than per podcast.
    static func feedsIgnoringValidators() -> Set<String> {
        Set(all.filter { ($0.value.unchangedStreak ?? 0) >= backoffAfter }.keys)
    }

    private static var all: [String: Validators] {
        get {
            guard UserDefaults.standard.integer(forKey: generationKey) == generation,
                  let data = UserDefaults.standard.data(forKey: key),
                  let decoded = try? JSONDecoder().decode([String: Validators].self, from: data)
            else { return [:] }
            return decoded
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func validators(for feed: String) -> Validators? { all[feed] }

    // MARK: - When this device last asked

    private static let checkedKey = "feedLastChecked"

    /// When *this device* last fetched the feed and merged what came back.
    static func lastChecked(_ feed: String) -> Date? {
        let all = UserDefaults.standard.dictionary(forKey: checkedKey) as? [String: TimeInterval]
        return all?[feed].map { Date(timeIntervalSince1970: $0) }
    }

    static func markChecked(_ feed: String, at date: Date = .now) {
        var all = (UserDefaults.standard.dictionary(forKey: checkedKey) as? [String: TimeInterval]) ?? [:]
        all[feed] = date.timeIntervalSince1970
        UserDefaults.standard.set(all, forKey: checkedKey)
    }

    static func store(_ validators: Validators, for feed: String) {
        var current = all
        current[feed] = validators
        all = current
        UserDefaults.standard.set(generation, forKey: generationKey)
    }

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum FeedService {
    /// Fetches a feed only if it has actually changed, returning nil when it hasn't.
    @concurrent static func loadIfChanged(feedURL: String) async throws -> ParsedFeed? {
        guard let url = URL(string: feedURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw FeedError.badURL
        }

        let known = FeedCache.validators(for: feedURL)

        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        // Our own validators do the revalidating; URLCache would hand back a body
        // on 304 and we'd parse it all over again.
        request.cachePolicy = .reloadIgnoringLocalCacheData
        if let etag = known?.etag {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        if let modified = known?.lastModified {
            request.setValue(modified, forHTTPHeaderField: "If-Modified-Since")
        }

        let data: Data
        let http: HTTPURLResponse?
        do {
            let (payload, response) = try await URLSession.shared.data(for: request)
            http = response as? HTTPURLResponse
            if let http {
                if http.statusCode == 304 {
#if DEBUG || PERF_LOGGING
                    FeedFetchTally.noteNotModified()
#endif
                    // Honoured after all, so it is not in backoff any more.
                    if let known, (known.unchangedStreak ?? 0) > 0 {
                        var cleared = known
                        cleared.unchangedStreak = 0
                        FeedCache.store(cleared, for: feedURL)
                    }
                    return nil
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw FeedError.network("The feed returned status \(http.statusCode).")
                }
            }
            data = payload
        } catch let error as FeedError {
            throw error
        } catch {
            throw FeedError.network(error.localizedDescription)
        }

        let bodyHash = FeedCache.hash(data)
        let unchanged = known?.bodyHash == bodyHash

        let validators = FeedCache.Validators(
            etag: http?.value(forHTTPHeaderField: "ETag") ?? known?.etag,
            lastModified: http?.value(forHTTPHeaderField: "Last-Modified") ?? known?.lastModified,
            bodyHash: bodyHash,
            // A body we already had means the validators we sent were ignored.
            unchangedStreak: unchanged ? (known?.unchangedStreak ?? 0) + 1 : 0
        )

        // Byte-identical to last time: parsing and merging would be pure work.
        if unchanged {
            FeedCache.store(validators, for: feedURL)
#if DEBUG || PERF_LOGGING
            FeedFetchTally.noteSameBody(feedURL: feedURL, bytes: data.count)
#endif
            return nil
        }
#if DEBUG || PERF_LOGGING
        FeedFetchTally.noteChanged(bytes: data.count)
#endif
        // Handed back rather than stored: see `ParsedFeed.pendingValidators`.
        var parsed = try parse(data: data)
        parsed.pendingValidators = validators
        return parsed
    }

    @concurrent static func load(feedURL: String) async throws -> ParsedFeed {
        guard let url = URL(string: feedURL.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw FeedError.badURL
        }

        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30
        request.cachePolicy = .reloadRevalidatingCacheData

        let data: Data
        do {
            let (payload, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw FeedError.network("The feed returned status \(http.statusCode).")
            }
            data = payload
        } catch let error as FeedError {
            throw error
        } catch {
            throw FeedError.network(error.localizedDescription)
        }

        return try parse(data: data)
    }

    static func parse(data: Data) throws -> ParsedFeed {
        let delegate = FeedParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()

        guard !delegate.feedTitle.isEmpty || !delegate.episodes.isEmpty else {
            throw FeedError.notAFeed
        }

        return ParsedFeed(
            title: delegate.feedTitle.isEmpty ? "Untitled Podcast" : delegate.feedTitle,
            author: delegate.feedAuthor,
            summary: HTMLText.plain(delegate.feedSummary),
            artworkURL: delegate.feedArtwork,
            websiteURL: delegate.feedLink,
            language: delegate.feedLanguage.isEmpty ? nil : delegate.feedLanguage,
            categories: delegate.categories,
            isSerial: delegate.feedType.caseInsensitiveCompare("serial") == .orderedSame,
            episodes: delegate.episodes
        )
    }
}

// MARK: - Parser

private final class FeedParserDelegate: NSObject, XMLParserDelegate {
    // Channel-level
    var feedTitle = ""
    var feedAuthor = ""
    var feedSummary = ""
    var feedArtwork: String?
    var feedLink = ""
    var feedLanguage = ""
    var feedType = ""
    var categories: [String] = []

    var episodes: [ParsedEpisode] = []

    // Parse state
    private var insideItem = false
    private var insideChannelImage = false
    private var elementStack: [String] = []
    private var buffer = ""

    private var itemTitle = ""
    private var itemGUID = ""
    private var itemDescription = ""
    private var itemContentEncoded = ""
    private var itemSummary = ""
    private var itemSubtitle = ""
    private var itemAudioURL = ""
    private var itemArtwork: String?
    private var itemPubDate = ""
    private var itemDuration = ""
    private var itemSeason: Int?
    private var itemChaptersURL: String?
    private var itemTranscriptURL: String?
    private var itemTranscriptType: String?
    private var itemEpisode: Int?
    private var itemExplicit = false
    private var itemByteLength: Int64 = 0

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()
        elementStack.append(name)
        buffer = ""

        switch name {
        case "item", "entry":
            insideItem = true
            resetItem()

        case "image":
            if !insideItem { insideChannelImage = true }
            // Atom/iTunes style: <itunes:image href="...">
            if let href = attributeDict["href"], !href.isEmpty {
                if insideItem { itemArtwork = href } else { feedArtwork = href }
            }

        case "itunes:image":
            if let href = attributeDict["href"], !href.isEmpty {
                if insideItem { itemArtwork = href } else { feedArtwork = href }
            }

        case "enclosure", "media:content":
            let type = attributeDict["type"] ?? ""
            let url = attributeDict["url"] ?? ""
            // Feeds sometimes attach images as extra enclosures — keep only audio.
            let looksAudio = type.hasPrefix("audio") || type.isEmpty || type.contains("mpeg")
            if insideItem, looksAudio, !url.isEmpty, itemAudioURL.isEmpty {
                itemAudioURL = url
                itemByteLength = Int64(attributeDict["length"] ?? "") ?? 0
            }

        case "podcast:chapters":
            // Chapters live in a separate JSON document, not in the feed itself.
            if insideItem, let url = attributeDict["url"], !url.isEmpty {
                itemChaptersURL = url
            }

        case "podcast:transcript":
            // An episode may carry several: the same words as JSON, VTT, SRT and HTML, sometimes in
            // several languages.
            if insideItem, let url = attributeDict["url"], !url.isEmpty {
                let type = attributeDict["type"] ?? ""
                // Captions are a subtitle track, written for reading along at
                // speed rather than for reading. Taken only if nothing else offers.
                let isCaptions = attributeDict["rel"] == "captions"
                let rank = TranscriptFormat.rank(forType: type, isCaptions: isCaptions)
                let currentRank = TranscriptFormat.rank(
                    forType: itemTranscriptType ?? "",
                    isCaptions: false
                )
                if itemTranscriptURL == nil || rank > currentRank {
                    itemTranscriptURL = url
                    itemTranscriptType = type
                }
            }

        case "itunes:category", "category":
            if !insideItem, let text = attributeDict["text"], !text.isEmpty, !categories.contains(text) {
                categories.append(text)
            }

        case "link":
            // Atom puts the URL in an attribute rather than the element body.
            if !insideItem, let href = attributeDict["href"], feedLink.isEmpty,
               (attributeDict["rel"] ?? "alternate") == "alternate" {
                feedLink = href
            }

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        buffer += string
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        // CDATA arrives as raw bytes in the document's own encoding, unlike `foundCharacters`,
        // which the parser has already decoded.
        if let string = String(data: CDATABlock, encoding: .utf8)
            ?? String(data: CDATABlock, encoding: .isoLatin1) {
            buffer += string
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let name = elementName.lowercased()
        let value = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        defer {
            if !elementStack.isEmpty { elementStack.removeLast() }
            buffer = ""
        }

        if insideItem {
            switch name {
            case "title": itemTitle = HTMLText.plain(value)
            case "guid", "id": itemGUID = value
            case "description": itemDescription = value
            case "content:encoded": itemContentEncoded = value
            case "itunes:summary": itemSummary = value
            case "itunes:subtitle": itemSubtitle = value
            case "pubdate", "published", "updated": itemPubDate = value
            case "itunes:duration": itemDuration = value
            case "itunes:season": itemSeason = Int(value)
            case "itunes:episode": itemEpisode = Int(value)
            case "itunes:explicit": itemExplicit = (value.lowercased() == "yes" || value.lowercased() == "true")
            case "url":
                if itemArtwork == nil, elementStack.dropLast().last == "image" { itemArtwork = value }
            case "item", "entry":
                finishItem()
                insideItem = false
            default:
                break
            }
            return
        }

        switch name {
        case "title":
            // Only the channel's own title, not a title nested in <image> or <atom:link>.
            if feedTitle.isEmpty, elementStack.dropLast().last != "image" {
                feedTitle = HTMLText.plain(value)
            }
        case "itunes:author", "managingeditor", "author":
            if feedAuthor.isEmpty { feedAuthor = HTMLText.plain(value) }
        case "description", "itunes:summary", "subtitle":
            if feedSummary.isEmpty { feedSummary = value }
        case "language":
            if feedLanguage.isEmpty { feedLanguage = value }
        case "itunes:type":
            // Channel level only, and read here with the other text elements.
            if feedType.isEmpty { feedType = value }
        case "link":
            if feedLink.isEmpty, !value.isEmpty { feedLink = value }
        case "url":
            if insideChannelImage, feedArtwork == nil { feedArtwork = value }
        case "image":
            insideChannelImage = false
        default:
            break
        }
    }

    private func resetItem() {
        itemTitle = ""
        itemGUID = ""
        itemDescription = ""
        itemContentEncoded = ""
        itemSummary = ""
        itemSubtitle = ""
        itemAudioURL = ""
        itemArtwork = nil
        itemPubDate = ""
        itemDuration = ""
        itemSeason = nil
        itemChaptersURL = nil
        itemTranscriptURL = nil
        itemTranscriptType = nil
        itemEpisode = nil
        itemExplicit = false
        itemByteLength = 0
    }

    private func finishItem() {
        guard !itemAudioURL.isEmpty else { return }

        // Prefer the richest description the feed offers.
        let rawSummary = [itemContentEncoded, itemDescription, itemSummary, itemSubtitle]
            .first { !$0.isEmpty } ?? ""

        let guid = itemGUID.isEmpty ? itemAudioURL : itemGUID
        let published = DateParsing.feedDate(itemPubDate) ?? .distantPast

        episodes.append(
            ParsedEpisode(
                guid: guid,
                title: itemTitle.isEmpty ? "Untitled Episode" : itemTitle,
                summary: HTMLText.plain(rawSummary),
                audioURL: itemAudioURL,
                artworkURL: itemArtwork,
                publishedAt: published,
                duration: DateParsing.duration(itemDuration),
                seasonNumber: itemSeason,
                chaptersURL: itemChaptersURL,
                transcriptURL: itemTranscriptURL,
                transcriptType: itemTranscriptType,
                episodeNumber: itemEpisode,
                isExplicit: itemExplicit,
                byteLength: itemByteLength
            )
        )
    }
}

// MARK: - Date and duration parsing

enum DateParsing {
    private static let formatters: [DateFormatter] = {
        let patterns = [
            "EEE, d MMM yyyy HH:mm:ss Z",
            "EEE, d MMM yyyy HH:mm:ss zzz",
            "EEE, d MMM yyyy HH:mm Z",
            "d MMM yyyy HH:mm:ss Z",
            "yyyy-MM-dd'T'HH:mm:ssZZZZZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd"
        ]
        return patterns.map { pattern in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = pattern
            return formatter
        }
    }()

    static func feedDate(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        for formatter in formatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    /// Handles the three shapes feeds use: seconds, `mm:ss`, and `hh:mm:ss`.
    static func duration(_ string: String) -> Double {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }

        if !trimmed.contains(":") {
            return Double(trimmed) ?? 0
        }

        let parts = trimmed.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        case 2: return parts[0] * 60 + parts[1]
        case 1: return parts[0]
        default: return 0
        }
    }
}
