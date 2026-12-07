import Foundation

/// Chapters embedded in an episode's audio file, as ID3 `CHAP` frames.
enum ID3Chapters {
    /// Beyond this a "tag" is a malformed size field rather than metadata, and
    /// chasing it would mean a large download for nothing.
    private static let maxTagBytes = 4 * 1024 * 1024

    /// Size of the first read. Chosen so a typical tag — text frames plus one
    /// embedded cover — arrives whole in a single request, leaving a second read
    /// only for unusually fat ones.
    private static let probeBytes = 128 * 1024

    /// `@concurrent` so the ranged read and the byte-walking both stay off the main actor; only the
    /// caller's cache write needs to be back on it.
    @concurrent static func chapters(at url: URL, fallbackEnd: Double) async -> [Chapter] {
        guard let tag = await readTag(at: url) else { return [] }
        return parse(tag, fallbackEnd: fallbackEnd)
    }

    // MARK: - Reading the tag

    private struct Tag {
        var version: UInt8
        var flags: UInt8
        var body: [UInt8]
    }

    private static func readTag(at url: URL) async -> Tag? {
        guard var bytes = await read(url, from: 0, count: probeBytes), bytes.count >= 10 else { return nil }

        // "ID3"
        guard bytes[0] == 0x49, bytes[1] == 0x44, bytes[2] == 0x33 else { return nil }

        // v2.2 exists but predates CHAP entirely, so there's nothing to find in it.
        let version = bytes[3]
        guard version == 3 || version == 4 else { return nil }

        let size = synchsafe(bytes[6], bytes[7], bytes[8], bytes[9])
        guard size > 0, size <= maxTagBytes else { return nil }

        let total = 10 + size
        if bytes.count < total {
            guard let rest = await read(url, from: bytes.count, count: total - bytes.count) else { return nil }
            bytes.append(contentsOf: rest)
        }
        guard bytes.count >= total else { return nil }

        return Tag(version: version, flags: bytes[5], body: Array(bytes[10..<total]))
    }

    private static func read(_ url: URL, from offset: Int, count: Int) async -> [UInt8]? {
        guard count > 0 else { return nil }
        if url.isFileURL { return readLocal(url, from: offset, count: count) }

        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("bytes=\(offset)-\(offset + count - 1)", forHTTPHeaderField: "Range")
        request.timeoutInterval = 20

        guard let (stream, response) = try? await URLSession.shared.bytes(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode)
        else { return nil }

        // Streamed rather than fetched whole on purpose: a server that ignores Range answers 200
        // with the entire episode, and pulling forty megabytes into memory to find a
        // ninety-kilobyte tag would defeat the point.
        let wanted = http.statusCode == 206 ? count : offset + count
        var buffer = [UInt8]()
        buffer.reserveCapacity(min(wanted, probeBytes))
        do {
            for try await byte in stream {
                buffer.append(byte)
                if buffer.count >= wanted { break }
            }
        } catch {
            return nil
        }

        if http.statusCode == 206 { return buffer }
        guard buffer.count > offset else { return nil }
        return Array(buffer[offset...])
    }

    private static func readLocal(_ url: URL, from offset: Int, count: Int) -> [UInt8]? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: count)
        else { return nil }
        return Array(data)
    }

    // MARK: - Parsing

    private static func parse(_ tag: Tag, fallbackEnd: Double) -> [Chapter] {
        var bytes = tag.body

        // v2.3 declares unsynchronisation once for the whole tag. v2.4 moved it to
        // a per-frame flag, which no chapter writer in practice sets.
        if tag.version == 3, tag.flags & 0x80 != 0 {
            bytes = resynchronise(bytes)
        }

        var cursor = 0
        if tag.flags & 0x40 != 0 {
            guard let skip = extendedHeaderSize(bytes, version: tag.version), skip <= bytes.count else { return [] }
            cursor = skip
        }

        var marks: [(start: Double, end: Double?, title: String?)] = []
        while let frame = nextFrame(bytes, at: &cursor, version: tag.version) {
            guard frame.id == "CHAP", let mark = parseCHAP(Array(frame.body), version: tag.version) else { continue }
            marks.append(mark)
        }

        // Ordered by time rather than by the CTOC frame's child list: CTOC exists to
        // express nesting we don't render, and a plain sort gives the same order for
        // the flat lists every real encoder writes.
        let sorted = marks.sorted { $0.start < $1.start }

        return sorted.enumerated().map { index, mark in
            let next = index + 1 < sorted.count ? sorted[index + 1].start : nil
            return Chapter(
                id: index,
                title: mark.title ?? "Chapter \(index + 1)",
                start: mark.start,
                end: mark.end ?? next ?? max(fallbackEnd, mark.start),
                imageURL: nil,
                link: nil
            )
        }
    }

    private struct Frame {
        var id: String
        var body: ArraySlice<UInt8>
    }

    private static func nextFrame(_ bytes: [UInt8], at cursor: inout Int, version: UInt8) -> Frame? {
        guard cursor >= 0, cursor + 10 <= bytes.count else { return nil }
        // The tag is zero-padded after the last frame, so a null ID means the end.
        guard bytes[cursor] != 0 else { return nil }

        guard let id = String(bytes: bytes[cursor..<cursor + 4], encoding: .isoLatin1) else { return nil }

        // The one incompatibility that matters between the two versions: v2.4
        // made frame sizes synchsafe, v2.3 left them plain big-endian. Reading a
        // v2.3 size as synchsafe silently truncates every frame over 127 bytes.
        let size = version == 4
            ? synchsafe(bytes[cursor + 4], bytes[cursor + 5], bytes[cursor + 6], bytes[cursor + 7])
            : Int(be32(bytes, cursor + 4))

        let start = cursor + 10
        guard size > 0, size <= bytes.count - start else { return nil }
        cursor = start + size
        return Frame(id: id, body: bytes[start..<start + size])
    }

    /// element ID, four timestamps, then a nested frame list.
    private static func parseCHAP(_ body: [UInt8], version: UInt8) -> (start: Double, end: Double?, title: String?)? {
        guard let terminator = body.firstIndex(of: 0) else { return nil }
        var cursor = terminator + 1
        guard cursor + 16 <= body.count else { return nil }

        let startMs = be32(body, cursor)
        let endMs = be32(body, cursor + 4)
        // Start and end byte offsets follow; they're an alternative to the
        // timestamps that nothing writes meaningfully, so they're skipped.
        cursor += 16

        var title: String?
        while let sub = nextFrame(body, at: &cursor, version: version) {
            // Only the title is read. CHAP may also nest a per-chapter APIC image
            // and a WXXX link, but the chapter list renders neither, and WXXX in
            // particular needs encoding-aware terminator hunting to parse safely.
            if sub.id == "TIT2" {
                title = text(Array(sub.body))
                break
            }
        }

        // `.max` is the spec's "not set", and a zero end is what writers who expect
        // the next chapter's start to close the gap tend to emit.
        let end: Double? = (endMs != .max && endMs > startMs) ? Double(endMs) / 1000 : nil
        return (Double(startMs) / 1000, end, title)
    }

    private static func text(_ body: [UInt8]) -> String? {
        guard let encoding = body.first else { return nil }
        let payload = Array(body.dropFirst())

        let decoded: String?
        switch encoding {
        case 0: decoded = String(bytes: payload, encoding: .isoLatin1)
        case 1: decoded = String(bytes: payload, encoding: .utf16)          // BOM-led
        case 2: decoded = String(bytes: payload, encoding: .utf16BigEndian)
        case 3: decoded = String(bytes: payload, encoding: .utf8)
        default: return nil
        }

        let trimmed = decoded?
            .split(separator: "\0", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    // MARK: - Bytes

    /// Undoes the 0xFF 0x00 padding that stops tag bytes looking like an MPEG
    /// frame sync to a decoder that doesn't know about ID3.
    private static func resynchronise(_ bytes: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            out.append(bytes[index])
            if bytes[index] == 0xFF, index + 1 < bytes.count, bytes[index + 1] == 0x00 {
                index += 2
            } else {
                index += 1
            }
        }
        return out
    }

    private static func extendedHeaderSize(_ bytes: [UInt8], version: UInt8) -> Int? {
        guard bytes.count >= 4 else { return nil }
        // v2.4's size counts itself; v2.3's doesn't.
        return version == 4
            ? synchsafe(bytes[0], bytes[1], bytes[2], bytes[3])
            : 4 + Int(be32(bytes, 0))
    }

    /// Seven bits per byte, so no byte can be 0xFF and be mistaken for a frame sync.
    private static func synchsafe(_ a: UInt8, _ b: UInt8, _ c: UInt8, _ d: UInt8) -> Int {
        (Int(a & 0x7F) << 21) | (Int(b & 0x7F) << 14) | (Int(c & 0x7F) << 7) | Int(d & 0x7F)
    }

    /// Callers must have bounds-checked `index + 4`.
    private static func be32(_ bytes: [UInt8], _ index: Int) -> UInt32 {
        (UInt32(bytes[index]) << 24)
            | (UInt32(bytes[index + 1]) << 16)
            | (UInt32(bytes[index + 2]) << 8)
            | UInt32(bytes[index + 3])
    }
}
