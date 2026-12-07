import CoreImage
import SwiftUI
import UIKit

/// The one colour a cover fades into.
@MainActor
@Observable
final class ArtworkColour {
    static let shared = ArtworkColour()

    private var cache: [String: Color] = [:]
    private var inFlight: Set<String> = []

    /// Shared, and reached from the averaging pass, which runs off the main actor.
    nonisolated private static let store = CIContext(options: [.workingColorSpace: NSNull()])

    private init() {}

    /// The colour for a cover, if it is known.
    func colour(for url: URL?) -> Color? {
        guard let url else { return nil }
        return cache[url.absoluteString]
    }

    /// Works out a cover's colour if it is not already known.
    func prepare(_ url: URL?) async {
        guard let url else { return }
        let key = url.absoluteString
        guard cache[key] == nil, !inFlight.contains(key) else { return }

        inFlight.insert(key)
        await resolve(url, key: key)
    }

    private func resolve(_ url: URL, key: String) async {
        // The thumbnail, not the full-size cover: this is an average, and an average of a 200-point
        // image is the same colour as an average of a 1400-point one for a great deal less work —
        // most of which has already been done, because the grid has…
        let image = await ArtworkCache.shared.image(for: url, maxPixelSize: ArtworkCache.thumbnailPixels)
        let resolved = image.flatMap { Self.average(of: $0) }

        inFlight.remove(key)
        guard let resolved else { return }
        cache[key] = resolved
    }

    /// Averages the whole image to a single pixel, then pulls it towards something a background can
    /// be.
    nonisolated static func average(of image: UIImage) -> Color? {
        guard let input = CIImage(image: image) else { return nil }

        let filter = CIFilter(name: "CIAreaAverage", parameters: [
            kCIInputImageKey: input,
            kCIInputExtentKey: CIVector(cgRect: input.extent)
        ])
        guard let output = filter?.outputImage else { return nil }

        var pixel = [UInt8](repeating: 0, count: 4)
        store.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let colour = UIColor(
            red: CGFloat(pixel[0]) / 255,
            green: CGFloat(pixel[1]) / 255,
            blue: CGFloat(pixel[2]) / 255,
            alpha: 1
        )

        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard colour.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return nil
        }

        // Deep in both appearances, because the card's text is white in both.
        return Color(
            hue: hue,
            saturation: min(saturation * 1.4, 0.66),
            brightness: min(max(brightness * 0.5, 0.17), 0.34),
            opacity: 1
        )
    }
}
