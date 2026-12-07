import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// RETIRED — do not run this to add or update a colourway.

// Alternate app icons: the same ear, different ground.

let side = 1024

struct Stop {
    var location: CGFloat
    var rgb: (CGFloat, CGFloat, CGFloat)
}

struct Colourway {
    /// Also the asset name: `AppIcon-<key>`.
    var key: String
    var stops: [Stop]
    /// The ear. Gold on almost everything — it is the app's mark, not a colour
    /// chosen per background — except where a gold ear on a gold ground would
    /// disappear.
    var ink: (CGFloat, CGFloat, CGFloat) = (0.87, 0.65, 0.29)
    /// The mark on the dark appearance, when it cannot be the same one.
    var darkInk: (CGFloat, CGFloat, CGFloat)?
}

func hex(_ value: UInt32) -> (CGFloat, CGFloat, CGFloat) {
    (
        CGFloat((value >> 16) & 0xff) / 255,
        CGFloat((value >> 8) & 0xff) / 255,
        CGFloat(value & 0xff) / 255
    )
}

let white: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
/// For pale grounds, where the gold has nothing to hold against. The app's own
/// indigo rather than a plain black: the mark stays in the palette, and the
/// light colourways read as the icon inverted rather than as a different icon.
let indigo: (CGFloat, CGFloat, CGFloat) = (0.16, 0.13, 0.36)
let gold: (CGFloat, CGFloat, CGFloat) = (0.87, 0.65, 0.29)

let colourways: [Colourway] = [
    Colourway(key: "Fern", stops: [
        Stop(location: 0, rgb: hex(0x2f6b45)),
        Stop(location: 1, rgb: hex(0x0d2a1a))
    ]),
    Colourway(key: "Ember", stops: [
        Stop(location: 0, rgb: hex(0x8a3520)),
        Stop(location: 1, rgb: hex(0x2e0f08))
    ]),
    Colourway(key: "Shallows", stops: [
        Stop(location: 0, rgb: hex(0x3d8fbf)),
        Stop(location: 1, rgb: hex(0x144663))
    ]),
    Colourway(key: "Graphite", stops: [
        Stop(location: 0, rgb: hex(0x55565c)),
        Stop(location: 1, rgb: hex(0x1a1b1f))
    ]),
    Colourway(key: "Orchid", stops: [
        Stop(location: 0, rgb: hex(0x7b2f6b)),
        Stop(location: 1, rgb: hex(0x2b0f2c))
    ]),
    Colourway(key: "Lagoon", stops: [
        Stop(location: 0, rgb: hex(0x1f6a68)),
        Stop(location: 1, rgb: hex(0x082e2f))
    ]),
    Colourway(key: "Rust", stops: [
        Stop(location: 0, rgb: hex(0x77321f)),
        Stop(location: 1, rgb: hex(0x2a1009))
    ]),
    Colourway(key: "Onyx", stops: [
        Stop(location: 0, rgb: hex(0x323236)),
        Stop(location: 1, rgb: hex(0x050506))
    ]),
    Colourway(key: "Sunrise", stops: [
        Stop(location: 0, rgb: hex(0xa8425f)),
        Stop(location: 0.55, rgb: hex(0x7a2f52)),
        Stop(location: 1, rgb: hex(0x2f1230))
    ]),
    Colourway(key: "Midnight", stops: [
        Stop(location: 0, rgb: hex(0x1b2a4a)),
        Stop(location: 1, rgb: hex(0x05070f))
    ]),
    // The pale ones. Gold on a light ground is barely there, so these carry the
    // indigo instead — the same two colours as the original, the other way up.
    Colourway(key: "Chalk", stops: [
        Stop(location: 0, rgb: hex(0xf4f4f6)),
        Stop(location: 1, rgb: hex(0xcfd0d6))
    ], ink: indigo, darkInk: gold),
    Colourway(key: "Linen", stops: [
        Stop(location: 0, rgb: hex(0xf7efe2)),
        Stop(location: 1, rgb: hex(0xdcc9ab))
    ], ink: indigo, darkInk: gold),
    Colourway(key: "Mist", stops: [
        Stop(location: 0, rgb: hex(0xe4eef6)),
        Stop(location: 1, rgb: hex(0xafc6da))
    ], ink: indigo, darkInk: gold),
    Colourway(key: "Sage", stops: [
        Stop(location: 0, rgb: hex(0xe6eee2)),
        Stop(location: 1, rgb: hex(0xb4c9ab))
    ], ink: indigo, darkInk: gold),
    Colourway(key: "Blush", stops: [
        Stop(location: 0, rgb: hex(0xf9e9ea)),
        Stop(location: 1, rgb: hex(0xdfb6bd))
    ], ink: indigo, darkInk: gold),

    // The one that cannot take the gold: every hue is in the ground already, so
    // the mark has to be the one colour none of them is.
    Colourway(key: "Prism", stops: [
        Stop(location: 0, rgb: hex(0x7b2ff7)),
        Stop(location: 0.25, rgb: hex(0x2f6bf7)),
        Stop(location: 0.5, rgb: hex(0x1fb87a)),
        Stop(location: 0.75, rgb: hex(0xf7a52f)),
        Stop(location: 1, rgb: hex(0xf7402f))
    ], ink: white)
]

// MARK: - The mask

func loadMask(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fatalError("could not read \(path)") }
    return image
}

// MARK: - Drawing

/// The ear in one colour, on transparency.
func colouredMark(_ mask: CGImage, ink: (CGFloat, CGFloat, CGFloat)) -> CGImage {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    var source = [UInt8](repeating: 0, count: side * side * 4)
    guard let reader = CGContext(
        data: &source,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { fatalError("mask context") }
    reader.draw(mask, in: CGRect(x: 0, y: 0, width: side, height: side))

    var out = [UInt8](repeating: 0, count: side * side * 4)
    let red = UInt8(clamping: Int(ink.0 * 255))
    let green = UInt8(clamping: Int(ink.1 * 255))
    let blue = UInt8(clamping: Int(ink.2 * 255))

    for pixel in stride(from: 0, to: source.count, by: 4) {
        // Rec. 709, on a greyscale image where all three agree anyway.
        let coverage = Double(source[pixel]) * 0.2126
            + Double(source[pixel + 1]) * 0.7152
            + Double(source[pixel + 2]) * 0.0722
        let alpha = coverage / 255
        // Premultiplied, which is what the context expects.
        out[pixel] = UInt8(Double(red) * alpha)
        out[pixel + 1] = UInt8(Double(green) * alpha)
        out[pixel + 2] = UInt8(Double(blue) * alpha)
        out[pixel + 3] = UInt8(coverage)
    }

    guard let ctx = CGContext(
        data: &out,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let image = ctx.makeImage() else { fatalError("mark image") }
    return image
}

func render(_ way: Colourway, mark: CGImage, darken: CGFloat, to path: String) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // App Store validation rejects a 1024 icon carrying an alpha channel.
    guard let ctx = CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { fatalError("context") }

    let colors = way.stops.map {
        CGColor(
            red: $0.rgb.0 * darken,
            green: $0.rgb.1 * darken,
            blue: $0.rgb.2 * darken,
            alpha: 1
        )
    } as CFArray
    let gradient = CGGradient(
        colorsSpace: space,
        colors: colors,
        locations: way.stops.map(\.location)
    )!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: CGFloat(side)),
        end: CGPoint(x: CGFloat(side), y: 0),
        options: []
    )

    // The mark at full strength on the dark variant too: the ground goes darker,
    // the ear does not, or it fades into it.
    ctx.draw(mark, in: CGRect(x: 0, y: 0, width: side, height: side))

    guard let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
          )
    else { fatalError("write \(path)") }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

// MARK: - Previews

/// A small copy of the icon as an ordinary image set.
let previewSide = 256

func writePreview(_ image: CGImage, key: String, catalogue: String) {
    let dir = "\(catalogue)/IconPreview-\(key).imageset"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let ctx = CGContext(
        data: nil,
        width: previewSide,
        height: previewSide,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { fatalError("preview context") }
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: previewSide, height: previewSide))

    guard let scaled = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: "\(dir)/IconPreview-\(key).png") as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
          )
    else { fatalError("preview write") }
    CGImageDestinationAddImage(dest, scaled, nil)
    CGImageDestinationFinalize(dest)

    let json = """
    {
      "images" : [
        {
          "filename" : "IconPreview-\(key).png",
          "idiom" : "universal",
          "scale" : "1x"
        },
        { "idiom" : "universal", "scale" : "2x" },
        { "idiom" : "universal", "scale" : "3x" }
      ],
      "info" : { "author" : "xcode", "version" : 1 }
    }
    """
    try? json.write(toFile: "\(dir)/Contents.json", atomically: true, encoding: .utf8)
}

func load(_ path: String) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { fatalError("could not read \(path)") }
    return image
}

// MARK: - Asset catalogue

func contentsJSON(_ key: String) -> String {
    """
    {
      "images" : [
        {
          "filename" : "AppIcon-\(key).png",
          "idiom" : "universal",
          "platform" : "ios",
          "size" : "1024x1024"
        },
        {
          "appearances" : [
            {
              "appearance" : "luminosity",
              "value" : "dark"
            }
          ],
          "filename" : "AppIcon-\(key)-Dark.png",
          "idiom" : "universal",
          "platform" : "ios",
          "size" : "1024x1024"
        },
        {
          "appearances" : [
            {
              "appearance" : "luminosity",
              "value" : "tinted"
            }
          ],
          "filename" : "AppIcon-\(key)-Tinted.png",
          "idiom" : "universal",
          "platform" : "ios",
          "size" : "1024x1024"
        }
      ],
      "info" : {
        "author" : "xcode",
        "version" : 1
      }
    }
    """
}

let catalogue = CommandLine.arguments[1]
let maskPath = "\(catalogue)/AppIcon.appiconset/AppIcon-Tinted.png"
let mask = loadMask(maskPath)
let tintedSource = URL(fileURLWithPath: maskPath)

for way in colourways {
    let dir = "\(catalogue)/AppIcon-\(way.key).appiconset"
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)

    let mark = colouredMark(mask, ink: way.ink)
    render(way, mark: mark, darken: 1, to: "\(dir)/AppIcon-\(way.key).png")
    // Dark: the same colourway taken well below the home screen's wallpaper,
    // which is what the dark appearance is for. A pale ground darkens further
    // than the others, or it is still the brightest thing on the screen.
    let isPale = way.darkInk != nil
    let darkMark = way.darkInk.map { colouredMark(mask, ink: $0) } ?? mark
    render(way, mark: darkMark, darken: isPale ? 0.22 : 0.52, to: "\(dir)/AppIcon-\(way.key)-Dark.png")

    // Tinted is the mark alone; iOS supplies the colour. Identical for every
    // colourway, because a colourway is the ground and the ground is not drawn.
    let tinted = URL(fileURLWithPath: "\(dir)/AppIcon-\(way.key)-Tinted.png")
    try? FileManager.default.removeItem(at: tinted)
    try? FileManager.default.copyItem(at: tintedSource, to: tinted)

    try? contentsJSON(way.key).write(
        toFile: "\(dir)/Contents.json",
        atomically: true,
        encoding: .utf8
    )

    writePreview(load("\(dir)/AppIcon-\(way.key).png"), key: way.key, catalogue: catalogue)
    print("wrote AppIcon-\(way.key)")
}

// The shipping icon has no colourway entry — it was drawn before this existed —
// so its preview comes straight off the asset it already has.
writePreview(
    load("\(catalogue)/AppIcon.appiconset/AppIcon.png"),
    key: "Indigo",
    catalogue: catalogue
)
print("wrote IconPreview-Indigo")
