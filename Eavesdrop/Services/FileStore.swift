import Foundation

/// Where downloaded audio lives on disk, and how much of it there is.
enum FileStore {
    static let downloadsDirectory: URL = {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Episodes", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var excluded = URLResourceValues()
            excluded.isExcludedFromBackup = true
            var mutable = dir
            try? mutable.setResourceValues(excluded)
        }
        return dir
    }()

    /// A stable, filesystem-safe name for an episode's audio.
    static func fileName(for episodeID: String, sourceURL: URL) -> String {
        let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension
        let digest = String(format: "%016llx", UInt64(bitPattern: Int64(episodeID.stableHash)))
        return "\(digest).\(ext)"
    }

    static func remove(fileNamed name: String) {
        let url = downloadsDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        // The silence map describes this file and is worthless without it.
        SilenceMapStore.remove(for: url)
    }

    static func size(ofFileNamed name: String) -> Int64 {
        let url = downloadsDirectory.appendingPathComponent(name)
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    static func totalBytesOnDisk() -> Int64 {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: downloadsDirectory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return contents.reduce(0) { total, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return total + Int64(values?.fileSize ?? 0)
        }
    }

    /// Space the system would free up for something important, which is the number people mean by
    /// "free".
    static func availableBytes() -> Int64 {
        let values = try? downloadsDirectory.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func formatted(bytes: Int64) -> String {
        guard bytes > 0 else { return "Zero KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

private extension String {
    /// Swift's `hashValue` is seeded per-launch, so filenames need their own hash.
    var stableHash: Int {
        var hash = 5381
        for byte in utf8 {
            hash = (hash &<< 5) &+ hash &+ Int(byte)
        }
        return hash
    }
}
