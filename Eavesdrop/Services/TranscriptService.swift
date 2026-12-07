import Foundation

/// One line of a transcript, with the time it is spoken.
struct TranscriptCue: Identifiable, Sendable, Equatable {
    /// Assigned in reading order once the cues are sorted, so a list can key on
    /// it and a lookup can index straight into the array.
    var id: Int
    var start: Double
    /// Filled from the next cue's start when the document doesn't say, so a cue
    /// always knows when it stops being the current one.
    var end: Double
    var text: String
    /// Named only when the publisher names them, which is roughly half of the
    /// JSON transcripts and almost none of the VTT ones.
    var speaker: String?

    func contains(_ time: Double) -> Bool {
        time >= start && time < end
    }
}

/// Which transcript to take when a publisher offers several.
enum TranscriptFormat: Sendable {
    case json
    case vtt
    case srt
    case plain

    static func rank(forType type: String, isCaptions: Bool) -> Int {
        guard let format = format(forType: type) else { return 0 }
        let base: Int
        switch format {
        // JSON is the only one that carries speakers as data rather than as
        // punctuation somebody has to guess at.
        case .json: base = 40
        case .vtt: base = 30
        case .srt: base = 20
        case .plain: base = 10
        }
        // A captions track is written to be read at speed — clipped lines, no
        // speakers. Worth having, but not over the same words written out.
        return isCaptions ? base - 5 : base
    }

    static func format(forType type: String) -> TranscriptFormat? {
        let type = type.lowercased()
        if type.contains("json") { return .json }
        if type.contains("vtt") { return .vtt }
        if type.contains("srt") || type.contains("subrip") { return .srt }
        if type.contains("html") || type.contains("plain") || type.contains("text") { return .plain }
        return nil
    }
}

/// Fetches an episode's transcript and turns it into timed lines.
enum TranscriptService {
    /// Keyed by episode. Empty results are cached too — most episodes carry no
    /// transcript, and without this every play would ask again to learn that.
    @MainActor private static var cache: [String: [TranscriptCue]] = [:]

    @MainActor
    static func hasTranscript(_ episode: Episode) -> Bool {
        guard let url = episode.transcriptURL, !url.isEmpty else { return false }
        return TranscriptFormat.format(forType: episode.transcriptType ?? "") != nil
    }

    @MainActor
    static func cues(for episode: Episode) async -> [TranscriptCue] {
        if let cached = cache[episode.id] { return cached }

        // Read off the model before suspending: it is main-actor bound and what
        // follows deliberately is not.
        let key = episode.id
        let duration = episode.duration
        guard let raw = episode.transcriptURL,
              let url = URL(string: raw)?.secured,
              let format = TranscriptFormat.format(forType: episode.transcriptType ?? "")
        else {
            cache[key] = []
            return []
        }

        let parsed = await fetch(url, format: format, fallbackEnd: duration)
        cache[key] = parsed
        return parsed
    }

    @MainActor
    static func forget(_ episode: Episode) {
        cache[episode.id] = nil
    }

    private static func fetch(
        _ url: URL,
        format: TranscriptFormat,
        fallbackEnd: Double
    ) async -> [TranscriptCue] {
        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 25

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else { return [] }

        switch format {
        case .json:
            return parseJSON(data, fallbackEnd: fallbackEnd)
        case .vtt, .srt:
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return parseCueList(text, fallbackEnd: fallbackEnd)
        case .plain:
            guard let text = String(data: data, encoding: .utf8) else { return [] }
            return parsePlain(text)
        }
    }

    // MARK: - Podcasting 2.0 JSON
    //
    // The parsers below are not private: each is fed by a network read that a
    // test cannot make, and they are where every format quirk lives.

    private struct Document: Decodable {
        var segments: [Segment]?
    }

    private struct Segment: Decodable {
        var speaker: String?
        var startTime: Double?
        var endTime: Double?
        var body: String?
    }

    /// Segments are words or short phrases, not lines.
    static func parseJSON(_ data: Data, fallbackEnd: Double) -> [TranscriptCue] {
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
              let segments = document.segments
        else { return [] }

        var lines: [TranscriptCue] = []
        var text = ""
        var speaker: String?
        var start: Double?
        var end: Double = 0

        func flush() {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let began = start else { return }
            lines.append(
                TranscriptCue(
                    id: lines.count,
                    start: began,
                    end: max(end, began),
                    text: trimmed,
                    speaker: speaker
                )
            )
            text = ""
            start = nil
        }

        for segment in segments {
            guard let body = segment.body?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !body.isEmpty else { continue }

            if let named = segment.speaker, named != speaker, start != nil {
                flush()
                speaker = named
            } else if speaker == nil {
                speaker = segment.speaker
            }

            if start == nil { start = segment.startTime ?? end }
            text += text.isEmpty ? body : " \(body)"
            end = segment.endTime ?? segment.startTime ?? end

            let endsSentence = body.hasSuffix(".") || body.hasSuffix("?") || body.hasSuffix("!")
            if endsSentence && text.count > 80 || text.count > 220 {
                flush()
            }
        }
        flush()

        return close(lines, fallbackEnd: fallbackEnd)
    }

    // MARK: - WebVTT and SubRip

    /// One parser for both. They differ in a header, a decimal separator and an
    /// optional cue identifier, none of which changes how a cue is read.
    static func parseCueList(_ text: String, fallbackEnd: Double) -> [TranscriptCue] {
        var cues: [TranscriptCue] = []
        // Blank lines separate cues in both formats. Windows line endings are
        // common enough in published SRT to be worth normalising rather than
        // discovering later as cues that never match.
        let normalised = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        for block in normalised.components(separatedBy: "\n\n") {
            let lines = block
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }

            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = seconds(timing[0]),
                  let end = seconds(timing[1])
            else { continue }

            var body = lines.dropFirst(timingIndex + 1).joined(separator: " ")
            // VTT allows inline markup; the tags are noise in a reading view.
            body = body.replacingOccurrences(
                of: "<[^>]+>",
                with: "",
                options: .regularExpression
            )

            // "Name: words", the convention both formats use for a speaker.
            var speaker: String?
            if let colon = body.firstIndex(of: ":") {
                let candidate = String(body[body.startIndex..<colon])
                    .trimmingCharacters(in: .whitespaces)
                let words = candidate.split(separator: " ").count
                if !candidate.isEmpty, candidate.count <= 32, words <= 3 {
                    speaker = candidate
                    body = String(body[body.index(after: colon)...])
                }
            }

            let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            cues.append(
                TranscriptCue(
                    id: cues.count,
                    start: start,
                    end: end,
                    text: trimmed,
                    speaker: speaker
                )
            )
        }

        return close(cues, fallbackEnd: fallbackEnd)
    }

    /// `HH:MM:SS.mmm`, `MM:SS.mmm`, and the SubRip comma in place of the point.
    static func seconds(_ raw: String) -> Double? {
        let cleaned = raw
            .trimmingCharacters(in: .whitespaces)
            // A VTT timing line can carry positioning after the timestamp.
            .components(separatedBy: " ")
            .first?
            .replacingOccurrences(of: ",", with: ".")
        guard let cleaned, !cleaned.isEmpty else { return nil }

        let parts = cleaned.components(separatedBy: ":")
        guard (1...3).contains(parts.count) else { return nil }

        var total: Double = 0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    // MARK: - Untimed text

    /// HTML or plain text: no timings, so the whole thing is one cue.
    static func parsePlain(_ text: String) -> [TranscriptCue] {
        let plain = HTMLText.plain(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !plain.isEmpty else { return [] }
        return [TranscriptCue(id: 0, start: 0, end: .greatestFiniteMagnitude, text: plain, speaker: nil)]
    }

    // MARK: - Shared

    /// Gives every cue an end, so "which line is playing" is a lookup rather than
    /// a search through what comes after it.
    private static func close(_ cues: [TranscriptCue], fallbackEnd: Double) -> [TranscriptCue] {
        guard !cues.isEmpty else { return [] }
        let ordered = cues.sorted { $0.start < $1.start }
        return ordered.enumerated().map { index, cue in
            var cue = cue
            cue.id = index
            let next = index + 1 < ordered.count ? ordered[index + 1].start : nil
            if cue.end <= cue.start {
                cue.end = next ?? max(fallbackEnd, cue.start)
            }
            return cue
        }
    }
}
