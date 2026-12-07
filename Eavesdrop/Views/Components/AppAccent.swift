import SwiftUI
import UIKit

extension Color {
    /// The app's accent: the blue in the asset catalogue, in both appearances.
    static var appAccent: Color { .accentColor }

    /// What to draw on top of the accent: white, on the play button and every other filled accent
    /// control.
    static var onAppAccent: Color { .white }

    /// Where black stops being the more readable label than white, by relative luminance (WCAG).
    static func isLight(red: Double, green: Double, blue: Double) -> Bool {
        func channel(_ v: Double) -> Double {
            v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(red) + 0.7152 * channel(green) + 0.0722 * channel(blue) > 0.1791
    }

    /// A packed 24-bit RGB value as a colour. The app icon grounds are stored
    /// this way, since an app icon asset cannot be read back at runtime.
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255
        )
    }
}
