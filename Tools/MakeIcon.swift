import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let side = 1024

struct Stop {
    var location: CGFloat
    var rgb: (CGFloat, CGFloat, CGFloat)
}

/// Draws the Eavesdrop mark: a microphone in its cradle, broadcasting.
func drawGlyph(_ ctx: CGContext, alpha: CGFloat) {
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))
    ctx.setLineCap(.round)

    // Broadcast arcs flanking the head. Chunky on purpose: thin strokes vanish
    // once the icon is scaled down to home-screen size.
    let headCenter = CGPoint(x: 512, y: 360)
    for (index, radius) in [232.0, 320.0].enumerated() {
        let fade = index == 0 ? 0.85 : 0.45
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha * CGFloat(fade)))
        ctx.setLineWidth(index == 0 ? 34 : 30)

        let spread = CGFloat.pi / 5.5
        for side in [0.0, CGFloat.pi] {
            ctx.addArc(
                center: headCenter,
                radius: CGFloat(radius),
                startAngle: side - spread,
                endAngle: side + spread,
                clockwise: false
            )
            ctx.strokePath()
        }
    }

    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: alpha))

    // Mic body
    let body = CGRect(x: 421, y: 196, width: 182, height: 356)
    ctx.addPath(CGPath(roundedRect: body, cornerWidth: 91, cornerHeight: 91, transform: nil))
    ctx.fillPath()

    // Cradle: an open U beneath the body.
    ctx.setLineWidth(44)
    ctx.addArc(
        center: CGPoint(x: 512, y: 476),
        radius: 148,
        startAngle: 0,
        endAngle: .pi,
        clockwise: false
    )
    ctx.strokePath()

    // Stem
    let stem = CGRect(x: 490, y: 622, width: 44, height: 128)
    ctx.addPath(CGPath(roundedRect: stem, cornerWidth: 22, cornerHeight: 22, transform: nil))
    ctx.fillPath()

    // Base
    let base = CGRect(x: 404, y: 736, width: 216, height: 48)
    ctx.addPath(CGPath(roundedRect: base, cornerWidth: 24, cornerHeight: 24, transform: nil))
    ctx.fillPath()

    ctx.restoreGState()
}

func makeIcon(stops: [Stop]?, glyphAlpha: CGFloat, highlight: Bool, to path: String) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // App Store validation rejects a 1024 icon carrying an alpha channel, so the
    // opaque variants are flattened. Only the tinted one keeps transparency.
    let alphaInfo: CGImageAlphaInfo = stops == nil ? .premultipliedLast : .noneSkipLast
    guard let ctx = CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: alphaInfo.rawValue
    ) else {
        fatalError("context")
    }

    // Flip so we can think in top-left coordinates.
    ctx.translateBy(x: 0, y: CGFloat(side))
    ctx.scaleBy(x: 1, y: -1)

    if let stops {
        let colors = stops.map {
            CGColor(red: $0.rgb.0, green: $0.rgb.1, blue: $0.rgb.2, alpha: 1)
        } as CFArray
        let locations = stops.map(\.location)
        let gradient = CGGradient(colorsSpace: space, colors: colors, locations: locations)!
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: CGFloat(side), y: CGFloat(side)),
            options: []
        )

        if highlight {
            // Soft top-left sheen, echoing the app's glass surfaces.
            let sheen = CGGradient(
                colorsSpace: space,
                colors: [
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0.30),
                    CGColor(red: 1, green: 1, blue: 1, alpha: 0)
                ] as CFArray,
                locations: [0, 1]
            )!
            ctx.drawRadialGradient(
                sheen,
                startCenter: CGPoint(x: 300, y: 250),
                startRadius: 0,
                endCenter: CGPoint(x: 300, y: 250),
                endRadius: 760,
                options: []
            )
        }
    }

    drawGlyph(ctx, alpha: glyphAlpha)

    guard let image = ctx.makeImage() else { fatalError("image") }
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("dest")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
    print("wrote \(path)")
}

let out = CommandLine.arguments[1]

// Light: the app's accent blue lifted into violet.
makeIcon(
    stops: [
        Stop(location: 0, rgb: (0.42, 0.36, 0.95)),
        Stop(location: 0.55, rgb: (0.36, 0.54, 0.96)),
        Stop(location: 1, rgb: (0.30, 0.68, 0.98))
    ],
    glyphAlpha: 1,
    highlight: true,
    to: "\(out)/AppIcon.png"
)

// Dark: same hue family, dropped well below the home screen's wallpaper.
makeIcon(
    stops: [
        Stop(location: 0, rgb: (0.09, 0.08, 0.24)),
        Stop(location: 0.55, rgb: (0.08, 0.13, 0.30)),
        Stop(location: 1, rgb: (0.06, 0.18, 0.33))
    ],
    // Full opacity: overlapping fills below 1.0 composite into visible seams.
    glyphAlpha: 1,
    highlight: false,
    to: "\(out)/AppIcon-Dark.png"
)

// Tinted: grayscale on transparency; iOS supplies the colour.
makeIcon(stops: nil, glyphAlpha: 1, highlight: false, to: "\(out)/AppIcon-Tinted.png")
