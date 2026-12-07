import Foundation

/// One subscription found in an OPML file.
struct OPMLEntry: Sendable, Identifiable {
    var id: String { feedURL }
    var title: String
    var feedURL: String
    /// The enclosing outline, when the file groups feeds into folders.
    var folderName: String?
}

enum OPMLError: LocalizedError {
    case notOPML
    case noFeeds

    var errorDescription: String? {
        switch self {
        case .notOPML: "That file doesn't look like an OPML subscription list."
        case .noFeeds: "No podcast feeds were found in that file."
        }
    }
}

/// Reads and writes the OPML subscription lists every podcast app exchanges.
enum OPMLService {

    // MARK: - Export

    /// Folders become nested outlines; everything else sits at the top level.
    static func export(podcasts: [Podcast], folders: [Folder]) -> String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <opml version="2.0">
          <head>
            <title>Eavesdrop Subscriptions</title>
            <dateCreated>\(rfc822.string(from: .now))</dateCreated>
          </head>
          <body>

        """

        let sortedFolders = folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for folder in sortedFolders where !folder.podcasts.isEmpty {
            xml += "    <outline text=\"\(escape(folder.name))\" title=\"\(escape(folder.name))\">\n"
            for podcast in folder.podcasts.sorted(by: byTitle) {
                xml += "      " + outline(for: podcast) + "\n"
            }
            xml += "    </outline>\n"
        }

        let loose = podcasts.filter { $0.folder == nil }.sorted(by: byTitle)
        for podcast in loose {
            xml += "    " + outline(for: podcast) + "\n"
        }

        xml += """
          </body>
        </opml>

        """
        return xml
    }

    private static func outline(for podcast: Podcast) -> String {
        var attributes = [
            "type=\"rss\"",
            "text=\"\(escape(podcast.title))\"",
            "title=\"\(escape(podcast.title))\"",
            "xmlUrl=\"\(escape(podcast.feedURL))\""
        ]
        if let website = podcast.websiteURL, !website.isEmpty {
            attributes.append("htmlUrl=\"\(escape(website))\"")
        }
        return "<outline " + attributes.joined(separator: " ") + "/>"
    }

    private static func byTitle(_ lhs: Podcast, _ rhs: Podcast) -> Bool {
        lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }

    private static let rfc822: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, d MMM yyyy HH:mm:ss Z"
        return formatter
    }()

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    // MARK: - Import

    static func parse(data: Data) throws -> [OPMLEntry] {
        let delegate = OPMLParserDelegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.shouldProcessNamespaces = false
        parser.parse()

        guard delegate.sawOPML else { throw OPMLError.notOPML }
        guard !delegate.raw.isEmpty else { throw OPMLError.noFeeds }

        var raw = delegate.raw

        // Overcast (and others) wrap the whole export in one container outline —
        // <outline text="feeds"> — which carries no grouping meaning. A sole
        // top-level group holding every feed is that wrapper, not a folder.
        if delegate.topLevelFeedCount == 0, delegate.topLevelGroupCount == 1 {
            for index in raw.indices where !raw[index].groupChain.isEmpty {
                raw[index].groupChain.removeFirst()
            }
        }

        // The same feed can appear in several outlines; keep the first.
        var seen = Set<String>()
        return raw
            .filter { seen.insert(LibraryStore.normalize($0.feedURL)).inserted }
            .map {
                OPMLEntry(
                    title: $0.title,
                    feedURL: $0.feedURL,
                    // Deepest enclosing folder wins, so real nesting survives.
                    folderName: $0.groupChain.last
                )
            }
    }
}

// MARK: - Parser

/// A feed plus every enclosing outline, before wrapper outlines are resolved away.
private struct RawEntry {
    var title: String
    var feedURL: String
    var groupChain: [String]
}

private final class OPMLParserDelegate: NSObject, XMLParserDelegate {
    var raw: [RawEntry] = []
    var sawOPML = false

    /// How the file is shaped at the top level, used to spot a lone wrapper.
    var topLevelFeedCount = 0
    var topLevelGroupCount = 0

    /// Names of the outlines we're nested inside; nil marks a feed outline, which
    /// contributes no folder level but still has to be popped on close.
    private var stack: [String?] = []

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let name = elementName.lowercased()

        if name == "opml" {
            sawOPML = true
            return
        }
        guard name == "outline" else { return }

        // Attribute names vary in case between exporters.
        let lookup = Dictionary(
            attributeDict.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { first, _ in first }
        )

        let feed = lookup["xmlurl"] ?? ""
        let title = lookup["title"] ?? lookup["text"] ?? ""

        if stack.isEmpty {
            if feed.isEmpty { topLevelGroupCount += 1 } else { topLevelFeedCount += 1 }
        }

        if feed.isEmpty {
            // A grouping outline — its text names a folder.
            stack.append(title.isEmpty ? nil : title)
        } else {
            raw.append(
                RawEntry(
                    title: title.isEmpty ? feed : title,
                    feedURL: feed,
                    groupChain: stack.compactMap { $0 }
                )
            )
            stack.append(nil)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        if elementName.lowercased() == "outline", !stack.isEmpty {
            stack.removeLast()
        }
    }
}
