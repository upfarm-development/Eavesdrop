import Foundation
import UIKit

/// Two-tier artwork cache: an in-memory NSCache for scrolling, and a disk copy so
/// covers survive relaunches without re-downloading.
actor ArtworkCache {
    static let shared = ArtworkCache()

    /// NSCache is documented as thread-safe, so it lives outside the actor's isolation and can be
    /// probed synchronously while a cell is being laid out — no async hop, no fade.
    private nonisolated(unsafe) let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 400
        // Sized against a whole library, not a screenful, because the grid is scrolled back and
        // forth over the same tiles.
        cache.totalCostLimit = 96 << 20
        return cache
    }()

    /// Full-size player art lives apart from the thumbnails.
    private nonisolated(unsafe) let largeMemory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 4
        cache.totalCostLimit = 24 << 20
        return cache
    }()

    private nonisolated func cache(for maxPixelSize: CGFloat) -> NSCache<NSString, UIImage> {
        maxPixelSize > Self.thumbnailPixels ? largeMemory : memory
    }

    /// Pixel size to decode grid tiles at. A 3-across tile on the widest iPhone is
    /// ~130pt, so 400px covers @3x with room to spare — versus the 600–3000px
    /// originals many feeds publish.
    static let thumbnailPixels: CGFloat = 400

    /// Row thumbnails, which are the ones that appear in their hundreds.
    static let rowPixels: CGFloat = 200
    /// The full-screen player is the one place that needs real resolution.
    static let fullPixels: CGFloat = 1200

#if DEBUG || PERF_LOGGING
    /// Splits the two very different reasons a cover isn't in memory: read back
    /// from disk, which is a cold launch working as designed, or fetched again over
    /// the network, which means the disk copy is missing or its key changed.
    @MainActor
    enum Stats {
        enum Source { case disk, network }

        static var disk = 0
        static var network = 0

        static func note(_ source: Source) {
            switch source {
            case .disk: disk += 1
            case .network: network += 1
            }
            if (disk + network) % 25 == 0 {
                Diagnostics.log("artwork sources disk=\(disk) network=\(network)")
            }
        }
    }
#endif

    /// How many shows' covers the memory budget can hold at both sizes.
    static var warmableCoverCount: Int {
        let perShow = (thumbnailPixels * thumbnailPixels + rowPixels * rowPixels) * 4
        return max(1, Int(Double(96 << 20) * 0.85 / Double(perShow)))
    }

    /// Puts a cover on disk without touching the memory cache.
    func prefetchToDisk(for rawURL: URL, maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels) async {
        let url = Self.secure(rawURL)
        let fileURL = directory.appendingPathComponent(Self.key(for: url, maxPixelSize: maxPixelSize))
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }

        var request = URLRequest(url: url)
        request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let image = Self.downsample(data, to: maxPixelSize),
              let reduced = image.jpegData(compressionQuality: 0.85)
        else { return }

        try? reduced.write(to: fileURL, options: .atomic)
#if DEBUG || PERF_LOGGING
        await Stats.note(.network)
#endif
    }

    /// A hit here means the image can be shown immediately during scrolling.
    nonisolated func cachedImage(for url: URL, maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels) -> UIImage? {
        cache(for: maxPixelSize)
            .object(forKey: Self.key(for: Self.secure(url), maxPixelSize: maxPixelSize) as NSString)
    }

    /// Plenty of feeds still advertise artwork over plain http, which App Transport
    /// Security refuses outright — the single biggest cause of missing covers.
    nonisolated static func secure(_ url: URL) -> URL { url.secured }

    /// Static so the trim can find it without touching the actor.
    nonisolated static let directoryURL: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Artwork", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// The file a cover occupies on disk, whether or not it is there yet.
    nonisolated static func diskURL(for rawURL: URL, maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels) -> URL {
        directoryURL.appendingPathComponent(key(for: secure(rawURL), maxPixelSize: maxPixelSize))
    }

    private let directory: URL = ArtworkCache.directoryURL

    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    func image(for rawURL: URL, maxPixelSize: CGFloat = ArtworkCache.thumbnailPixels) async -> UIImage? {
        let url = Self.secure(rawURL)
        let key = Self.key(for: url, maxPixelSize: maxPixelSize)

        if let cached = memory.object(forKey: key as NSString) {
            return cached
        }

        if let existing = inFlight[url] {
            return await existing.value
        }

        let task = Task<UIImage?, Never> { [directory] in
            // Disk holds the *downsampled* image, not the original.
            let fileURL = directory.appendingPathComponent(Self.key(for: url, maxPixelSize: maxPixelSize))

            if let data = try? Data(contentsOf: fileURL),
               let image = Self.decodeStored(data) {
#if DEBUG || PERF_LOGGING
                await Stats.note(.disk)
#endif
                return image
            }

            var request = URLRequest(url: url)
            request.setValue("Eavesdrop/1.0", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let image = Self.downsample(data, to: maxPixelSize) else { return nil }

#if DEBUG || PERF_LOGGING
            await Stats.note(.network)
#endif
            // Store the reduced version; the original is not kept.
            if let reduced = image.jpegData(compressionQuality: 0.85) {
                try? reduced.write(to: fileURL, options: .atomic)
            }
            return image
        }

        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil

        if let image {
            cache(for: maxPixelSize).setObject(image, forKey: key as NSString, cost: image.estimatedCost)
        }
        return image
    }

    /// Ceiling for the artwork on disk.
    static let diskBudget: Int64 = 200 << 20

    /// Trims the oldest artwork until the cache is under budget.
    @concurrent
    nonisolated static func trimDisk(to budget: Int64 = ArtworkCache.diskBudget) async {
        let directory = Self.directoryURL
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey]
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys
        ) else { return }

        var files: [(url: URL, size: Int64, accessed: Date)] = []
        var total: Int64 = 0
        for url in contents {
            guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            let size = Int64(values.fileSize ?? 0)
            files.append((url, size, values.contentAccessDate ?? .distantPast))
            total += size
        }

        guard total > budget else { return }

        var removed = 0
        for file in files.sorted(by: { $0.accessed < $1.accessed }) {
            guard total > budget else { break }
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
            removed += 1
        }

#if DEBUG || PERF_LOGGING
        let freed = removed
        await MainActor.run {
            Diagnostics.log("artwork cache trimmed \(freed) files, now \(total >> 20)MB")
        }
#endif
    }

    /// Gives the decoded images back, and keeps the files.
    nonisolated func releaseMemory() {
        memory.removeAllObjects()
        largeMemory.removeAllObjects()
    }

    func clear() {
        memory.removeAllObjects()
        if let contents = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for url in contents { try? FileManager.default.removeItem(at: url) }
        }
    }

    func diskUsage() -> Int64 {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return contents.reduce(0) { total, url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            return total + Int64(values?.fileSize ?? 0)
        }
    }

    /// Decodes straight to the size actually needed.
    nonisolated static func downsample(_ data: Data, to maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }

        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ] as CFDictionary

        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: thumbnail)
    }

    /// Stored files are already the right size, so this only has to force the
    /// decode off the main thread rather than resize anything.
    nonisolated static func decodeStored(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
              ) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: image)
    }

    private static func hash(_ value: String) -> String {
        var hash = 5381
        for byte in value.utf8 {
            hash = (hash &<< 5) &+ hash &+ Int(byte)
        }
        return String(format: "%016llx", UInt64(bitPattern: Int64(hash)))
    }

    /// Memory key — size-specific, since the same cover is cached at two sizes.
    private static func key(for url: URL, maxPixelSize: CGFloat) -> String {
        "\(hash(url.absoluteString))-\(Int(maxPixelSize)).img"
    }
}

private extension UIImage {
    var estimatedCost: Int {
        Int(size.width * size.height * scale * scale * 4)
    }
}
