import Foundation

/// Searching the library by name.
enum LibrarySearch {
    /// Subscribed shows whose title or author contains what was typed.
    static func matches(_ query: String, in podcasts: [Podcast]) -> [Podcast] {
        let needle = searchKey(query)
        guard !needle.isEmpty else { return [] }

        return podcasts
            .filter { searchKey($0.title).contains(needle) || searchKey($0.author).contains(needle) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// A name reduced to what somebody is likely to actually type.
    private static func searchKey(_ text: String) -> String {
        let transliterated = text.reduce(into: "") { result, character in
            switch character {
            case "ø", "Ø": result += "o"
            case "æ", "Æ": result += "ae"
            case "ð", "Ð": result += "d"
            case "þ", "Þ": result += "th"
            default: result.append(character)
            }
        }

        return transliterated
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
