import Foundation

/// A podcast as described by Apple's directory, before it becomes a subscription.
struct DirectoryPodcast: Identifiable, Hashable, Sendable {
    var id: Int
    var title: String
    var author: String
    var feedURL: String
    var artworkURL: String?
    var genres: [String]
    var episodeCount: Int
    var releaseDate: Date?

    var artworkImageURL: URL? { artworkURL.flatMap(URL.init(string:)) }
}

/// A slice of the charts. `all` is the whole storefront; the rest map to Apple's
/// podcast genre identifiers, which are stable and public.
enum DirectoryCategory: Int, CaseIterable, Identifiable, Hashable, Sendable {
    /// Zero rather than a real genre: the unfiltered chart comes from a different
    /// endpoint entirely, so it has no identifier of its own.
    case all = 0
    case trueCrime = 1488
    case news = 1489
    case comedy = 1303
    case sports = 1545
    case societyAndCulture = 1324
    case history = 1487
    case science = 1533
    case technology = 1318
    case business = 1321
    case healthAndFitness = 1512
    case arts = 1301
    case education = 1304
    case tvAndFilm = 1309
    case music = 1310
    case fiction = 1483
    case kidsAndFamily = 1305
    case leisure = 1502
    case religion = 1314
    case government = 1511

    var id: Int { rawValue }

    var genreID: Int? { self == .all ? nil : rawValue }

    /// The ones worth showing before anyone asks for the rest — the big
    /// general-interest genres, sized to fill two rows of chips with room for the
    /// control that reveals the remainder.
    static let popular: [DirectoryCategory] = [
        .all, .trueCrime, .news, .comedy, .sports, .societyAndCulture, .history
    ]

    var label: String {
        switch self {
        case .all: "All"
        case .trueCrime: "True Crime"
        case .news: "News"
        case .comedy: "Comedy"
        case .sports: "Sports"
        case .societyAndCulture: "Society"
        case .history: "History"
        case .science: "Science"
        case .technology: "Technology"
        case .business: "Business"
        case .healthAndFitness: "Health"
        case .arts: "Arts"
        case .education: "Education"
        case .tvAndFilm: "TV & Film"
        case .music: "Music"
        case .fiction: "Fiction"
        case .kidsAndFamily: "Kids & Family"
        case .leisure: "Leisure"
        case .religion: "Religion"
        case .government: "Government"
        }
    }
}

/// A storefront you can browse the charts of.
struct DirectoryRegion: Identifiable, Hashable, Sendable {
    var code: String
    var id: String { code }

    /// Named in the reader's own language — "Deutschland" to a German phone,
    /// "Germany" to an English one.
    var name: String {
        Locale.current.localizedString(forRegionCode: code) ?? code.uppercased()
    }

    static let offered: [String] = [
        "us", "gb", "ca", "au", "ie", "nz",
        "no", "se", "dk", "fi", "is",
        "de", "fr", "es", "it", "nl", "be", "at", "ch", "pt", "pl",
        "br", "mx", "ar", "in", "jp", "kr", "cn", "za"
    ]

    /// Sorted by name, so the order follows the language the list is read in.
    static func all(including device: String) -> [DirectoryRegion] {
        var codes = Set(offered)
        codes.insert(device)
        return codes.map(DirectoryRegion.init(code:))
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Search and charts, backed by the public iTunes Search API (no key required).
enum PodcastDirectory {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 64 << 20)
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()

    /// Where the device thinks it is. The fallback matters: a phone with no region
    /// set at all would otherwise build URLs with an empty path component.
    static var deviceStorefront: String {
        Locale.current.region?.identifier.lowercased() ?? "us"
    }

    private static let storefrontKey = "discover.storefront"

    /// A storefront chosen by hand, or nil to follow the device.
    static var storefrontOverride: String? {
        get { UserDefaults.standard.string(forKey: storefrontKey) }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: storefrontKey)
            } else {
                UserDefaults.standard.removeObject(forKey: storefrontKey)
            }
        }
    }

    static var storefront: String { storefrontOverride ?? deviceStorefront }

    // MARK: Search

    static func search(term: String, limit: Int = 40) async throws -> [DirectoryPodcast] {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var components = URLComponents(string: "https://itunes.apple.com/search")!
        components.queryItems = [
            URLQueryItem(name: "media", value: "podcast"),
            URLQueryItem(name: "entity", value: "podcast"),
            URLQueryItem(name: "term", value: trimmed),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "country", value: storefront)
        ]
        guard let url = components.url else { throw FeedError.badURL }

        let (data, _) = try await session.data(from: url)
        let payload = try JSONDecoder().decode(SearchResponse.self, from: data)
        return payload.results.compactMap(DirectoryPodcast.init(result:))
    }

    // MARK: Charts

    /// Fifty. Both chart endpoints serve it, and `lookup` resolves all fifty
    /// identifiers in the single round trip it already made for thirty — checked
    /// against both endpoints and the lookup call rather than assumed.
    static func topCharts(limit: Int = 50, category: DirectoryCategory = .all) async throws -> [DirectoryPodcast] {
        let ids = try await chartIDs(limit: limit, category: category)
        guard !ids.isEmpty else { return [] }

        // The charts endpoint omits feed URLs, so resolve them in one lookup call.
        let resolved = try await lookup(ids: ids)
        // Same reason as the tally in `LibraryMetrics`: this is keyed on values
        // that arrive from outside, and a chart that listed a show twice would
        // otherwise take the app down rather than rank it twice.
        let order = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return resolved.sorted { (order[String($0.id)] ?? 0) < (order[String($1.id)] ?? 0) }
    }

    /// Chart positions come back as bare identifiers either way; only the endpoint differs.
    private static func chartIDs(limit: Int, category: DirectoryCategory) async throws -> [String] {
        guard let genre = category.genreID else {
            let url = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(storefront)/podcasts/top/\(limit)/podcasts.json")!
            let (data, _) = try await session.data(from: url)
            return try JSONDecoder().decode(ChartResponse.self, from: data).feed.results.map(\.id)
        }

        let url = URL(string: "https://itunes.apple.com/\(storefront)/rss/toppodcasts/limit=\(limit)/genre=\(genre)/json")!
        let (data, _) = try await session.data(from: url)
        return try JSONDecoder().decode(GenreChartResponse.self, from: data).feed.entry?.map(\.id.attributes.identifier) ?? []
    }

    static func lookup(ids: [String]) async throws -> [DirectoryPodcast] {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")!
        components.queryItems = [
            URLQueryItem(name: "id", value: ids.joined(separator: ",")),
            URLQueryItem(name: "entity", value: "podcast")
        ]
        guard let url = components.url else { throw FeedError.badURL }

        let (data, _) = try await session.data(from: url)
        let payload = try JSONDecoder().decode(SearchResponse.self, from: data)
        return payload.results.compactMap(DirectoryPodcast.init(result:))
    }
}

// MARK: - Wire format

private struct SearchResponse: Decodable {
    var results: [SearchResult]
}

private struct SearchResult: Decodable {
    var collectionId: Int?
    var collectionName: String?
    var artistName: String?
    var feedUrl: String?
    var artworkUrl600: String?
    var artworkUrl100: String?
    var genres: [String]?
    var trackCount: Int?
    var releaseDate: String?
}

private struct ChartResponse: Decodable {
    struct Feed: Decodable {
        struct Entry: Decodable { var id: String }
        var results: [Entry]
    }
    var feed: Feed
}

/// The older RSS generator's shape, which buries the identifier a few levels down
/// and uses namespaced keys.
private struct GenreChartResponse: Decodable {
    struct Feed: Decodable {
        struct Entry: Decodable {
            struct Identifier: Decodable {
                struct Attributes: Decodable {
                    var identifier: String

                    enum CodingKeys: String, CodingKey { case identifier = "im:id" }
                }

                var attributes: Attributes
            }

            var id: Identifier
        }

        /// Absent when a genre has no chart in this storefront at all.
        var entry: [Entry]?
    }

    var feed: Feed
}

private extension DirectoryPodcast {
    init?(result: SearchResult) {
        // Without a feed URL there is nothing to subscribe to.
        guard let id = result.collectionId,
              let feed = result.feedUrl, !feed.isEmpty else { return nil }

        self.id = id
        self.title = result.collectionName ?? "Untitled"
        self.author = result.artistName ?? ""
        self.feedURL = feed
        self.artworkURL = result.artworkUrl600 ?? result.artworkUrl100?.replacingOccurrences(of: "100x100bb", with: "600x600bb")
        self.genres = (result.genres ?? []).filter { $0 != "Podcasts" }
        self.episodeCount = result.trackCount ?? 0
        self.releaseDate = result.releaseDate.flatMap(DateParsing.feedDate)
    }
}
