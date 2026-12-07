import SwiftUI
import UIKit

enum TintName: String, Codable, CaseIterable, Identifiable, Sendable {
    case indigo, pink, teal, orange, purple, mint, blue, red, yellow, graphite

    var id: String { rawValue }

    var color: Color {
        switch self {
        case .indigo: .indigo
        case .pink: .pink
        case .teal: .teal
        case .orange: .orange
        case .purple: .purple
        case .mint: .mint
        case .blue: .blue
        case .red: .red
        case .yellow: .yellow
        case .graphite: .secondary
        }
    }

    var label: String { rawValue.capitalized }
}

enum Metrics {
    static let cardRadius: CGFloat = 22
    static let artworkRadius: CGFloat = 16
    static let tileRadius: CGFloat = 26
    static let gutter: CGFloat = 16

    // MARK: Soft Tint
    //
    // A second, separate set of radii rather than repurposed originals: the
    // screens in the Soft Tint pass share these, but every screen still on the
    // old system (Settings, Episode Detail, everything under "restyled surfaces
    // only") keeps reading `cardRadius`/`artworkRadius`/`tileRadius` above
    // unchanged. Giving the new pass its own names means finishing it screen by
    // screen never silently reflows one nobody has touched yet.

    /// The ground every Soft Tint screen sits on, #F3F5FA — a very light, slightly blue-cool
    /// off-white.
    static let softTintBase = Color(hex: 0xF3F5FA)

    /// The blue every light surface is shaded and tinted with, #1E2D5A.
    static let softTintSurfaceInk = Color(hex: 0x1E2D5A)

    /// A title, and the line under it. Near-black and a true mid grey rather
    /// than `.primary` and `.secondary`.
    static let softTintTitle = Color(hex: 0x14141A)
    static let softTintMeta = Color(hex: 0x6F6F74)

    /// A row's title and its meta line, per scheme.
    static func rowTitle(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .primary : softTintTitle
    }

    static func rowMeta(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .secondary : softTintMeta
    }

    /// The glyph on a circular control, and the fill behind it.
    static let softTintControlGlyph = Color(hex: 0x1B1B20)
    static let softTintControlFill = softTintSurfaceInk.opacity(0.07)
    /// The ink every Soft Tint screen's text and glyphs are drawn in, #14213a.
    static let softTintInk = Color(red: 0.078, green: 0.129, blue: 0.227)

    /// The ink as something to *write* with.
    static let adaptiveInk = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? .white
            : UIColor(red: 0.078, green: 0.129, blue: 0.227, alpha: 1)
    })

    /// A filled control — a play disc, a solid pill — and the glyph on it.
    static func filledControl(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : softTintInk
    }

    static func filledControlGlyph(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? softTintInk : .white
    }
    static let softTintCardRadius: CGFloat = 22
    static let softTintTileRadius: CGFloat = 18
    static let softTintRowArtworkRadius: CGFloat = 12
    /// The page inset the episode-list screens are laid out on. Wider than
    /// `gutter` because the cards carry their own padding inside it, and a card
    /// pushed to a 16pt margin reads as edge-to-edge rather than as an object.
    static let softTintGutter: CGFloat = 20
    /// Episode cards. Squarer than a section card, because a column of them
    /// stacked 8pt apart turns a larger radius into scalloping.
    static let episodeCardRadius: CGFloat = 20
    static let episodeCardGap: CGFloat = 8

    /// The accent for links and active state, as literals in both appearances: #2f7fd1 light,
    /// #67a3e1 dark — the same pair `AccentColor.colorset` carries, written out rather than asked
    /// for.
    static let softTintAccent = Color(red: 0.184, green: 0.498, blue: 0.820)
    static let softTintAccentDark = Color(red: 0.404, green: 0.639, blue: 0.882)

    /// The blue-black the mockups cast their deep shadows in, #0f2d52. Never
    /// plain black: black over a warm off-white reads as a grey smudge.
    static let softTintShadow = Color(red: 0.059, green: 0.176, blue: 0.322)
}

/// A cover's hue, lifted into the band the fixed washes occupy.
enum SoftTintWash {
    static func pale(_ colour: Color) -> Color {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard UIColor(colour).getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return Color(hex: 0xeee7db)
        }
        return Color(hue: hue, saturation: min(saturation, 0.14), brightness: 0.93)
    }
}

// MARK: - Symbols for folders and playlists

// MARK: - Reusable chrome

/// The Soft Tint card surface: a translucent white fill, a hairline white inner stroke, and a soft,
/// low, blurred shadow — never a hard border or a left-edge accent bar, which the redesign
/// explicitly rules out.
private struct SoftTintCardBackground: ViewModifier {
    var opacity: Double
    var radius: CGFloat
    /// Overrides the radius heuristic below for a card that is genuinely
    /// raised at a small radius — an opened episode card, which is 20 and
    /// wants the deep shadow rather than the chrome one.
    var elevated: Bool

    /// A card's shadow under a 40pt round button is far too much: the mockups give their chrome a
    /// 1–3pt lift and save the deep one for real cards.
    private var isChrome: Bool { !elevated && radius <= 20 }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.appSettings) private var settings
    private var isDark: Bool { colorScheme == .dark }

    /// Pure white on the cool ground, whatever the card is carrying.
    private var fill: Color {
        if isDark { return .white.opacity(0.07 + opacity * 0.11) }
        return .white
    }

    /// No edge on a light card at all.
    private var stroke: Color {
        if isDark { return .white.opacity(0.14) }
        return .clear
    }

    private var shadowOpacity: Double {
        if isDark { return isChrome ? 0.25 : 0.4 }
        return isChrome ? 0.08 : 0.2
    }

    /// Two layers rather than one, and blue rather than black.
    @ViewBuilder
    private func lightShadow(_ shape: RoundedRectangle) -> some View {
        ZStack {
            if !isChrome {
                shape
                    .fill(fill)
                    .shadow(color: Metrics.softTintSurfaceInk.opacity(0.08), radius: 9, y: 8)
            }
            shape
                .fill(fill)
                .shadow(color: Metrics.softTintSurfaceInk.opacity(0.06), radius: 1, y: 1)
        }
    }

    func body(content: Content) -> some View {
        content
            .background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                if isDark {
                    shape
                        .fill(fill)
                        .overlay {
                            RoundedRectangle(cornerRadius: radius, style: .continuous)
                                .strokeBorder(stroke, lineWidth: 0.5)
                        }
                        .shadow(
                            color: Metrics.softTintInk.opacity(shadowOpacity),
                            radius: isChrome ? 3 : 16,
                            y: isChrome ? 1 : 8
                        )
                } else {
                    lightShadow(shape)
                }
            }
    }
}

extension View {
    /// `opacity` is the card's own prominence, 0.6–0.92 per the brief — a
    /// resting card in a list reads lower than one carrying the day's lead
    /// story or a screen's only piece of content.
    func softTintCard(
        opacity: Double = 0.8,
        radius: CGFloat = Metrics.softTintCardRadius,
        elevated: Bool = false
    ) -> some View {
        modifier(SoftTintCardBackground(opacity: opacity, radius: radius, elevated: elevated))
    }
}

/// Solid ink with a white glyph (primary) or ink at 7% (secondary) — the two
/// button weights the redesign specifies, as one style each rather than
/// per-screen `.background` calls that would drift apart over ten screens.
struct SoftTintPillButtonStyle: ButtonStyle {
    /// Read here rather than left to the caller: a solid ink capsule with a white glyph reads as
    /// the most tappable thing on the screen, and `.disabled()` alone does not dim a custom style
    /// at all — so "Play all" on an empty playlist looked exactly…
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    var prominent: Bool
    /// The header pills — "Play all" beside a sort pill, the podcast page's three — share a column
    /// with the artwork and have far less width than a shelf button does.
    var compact: Bool = false
    /// The expanded episode card's shelf: four pills on one line inside a card,
    /// at a fixed 42pt so they read as one row of controls rather than as
    /// buttons of whatever height their labels happened to need.
    var shelf: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(shelf
                  ? .system(size: 14, weight: .semibold)
                  : (compact ? .system(size: 13, weight: .semibold) : .subheadline.weight(.semibold)))
            // Belt and braces with the sizes above: a label in here is a word or
            // two and should never wrap, whatever it is given.
            .lineLimit(1)
            .foregroundStyle(labelColour)
            .padding(.horizontal, shelf ? 12 : (compact ? 14 : 16))
            .frame(height: shelf ? 42 : nil)
            .padding(.vertical, shelf ? 0 : (compact ? 8 : 10))
            .background { Capsule().fill(fillColour(pressed: configuration.isPressed)) }
            .opacity(configuration.isPressed && !shelf ? 0.7 : (isEnabled ? 1 : 0.4))
            // The shelf's glyph pills are quiet — a 7% tint on a card — and fading a tint that
            // faint to 70% changes nothing anyone can see, so a tap on one gave no sign it had
            // landed.
            .scaleEffect(shelf && configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    /// Inverted in dark, as the dark artboards invert their own filled circle:
    /// ink on near-black is a button you cannot see, and ink lettering on it is
    /// a label you cannot read.
    private var isDark: Bool { colorScheme == .dark }

    private func fillColour(pressed: Bool) -> Color {
        if prominent { return isDark ? .white : Metrics.softTintInk }
        if shelf && pressed { return isDark ? .white.opacity(0.32) : Metrics.softTintInk.opacity(0.22) }
        return isDark ? .white.opacity(0.14) : Metrics.softTintInk.opacity(0.07)
    }

    private var labelColour: Color {
        if prominent { return isDark ? Metrics.softTintInk : .white }
        return Metrics.adaptiveInk
    }
}

extension ButtonStyle where Self == SoftTintPillButtonStyle {
    static var softTintPrimary: SoftTintPillButtonStyle { .init(prominent: true) }
    static var softTintSecondary: SoftTintPillButtonStyle { .init(prominent: false) }
    /// For pills sharing a row beside artwork — see `compact` above.
    static var softTintPrimaryCompact: SoftTintPillButtonStyle { .init(prominent: true, compact: true) }
    static var softTintSecondaryCompact: SoftTintPillButtonStyle { .init(prominent: false, compact: true) }
    /// For the expanded episode card's shelf — see `shelf` above.
    static var softTintShelf: SoftTintPillButtonStyle { .init(prominent: true, shelf: true) }
    static var softTintShelfSecondary: SoftTintPillButtonStyle { .init(prominent: false, shelf: true) }
}

/// The big title at the top of a tab, and whatever control sits opposite it.
struct PageHeader<Trailing: View>: View {
    var title: String
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(size: 34, weight: .heavy))
                .tracking(-0.68)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            Spacer(minLength: 12)

            trailing
        }
        // Tall enough for the tallest of the four trailing controls, so a
        // screen whose control is shorter does not ride higher than its
        // neighbours.
        .frame(minHeight: 44)
        .padding(.top, 8)
    }
}

/// A skip-interval glyph drawn as a circular arrow with the seconds inside it.
struct SkipGlyph: View {
    var symbol: String
    var seconds: Int
    var glyphSize: CGFloat
    var numberSize: CGFloat

    private static let numberedIntervals: Set<Int> = [5, 10, 15, 30, 45, 60, 75, 90]

    var body: some View {
        let numbered = Self.numberedIntervals.contains(seconds)
        ZStack {
            Image(systemName: numbered ? "\(symbol).\(seconds)" : symbol)
                .font(.system(size: glyphSize, weight: .medium))
            if !numbered {
                Text("\(seconds)")
                    .font(.system(size: numberSize, weight: .heavy))
                    // Nudged down to sit in the arc's optical centre.
                    .offset(y: numberSize * 0.1)
            }
        }
    }
}

/// A compact glass capsule used for counts, badges and inline metadata.
struct GlassPill<Content: View>: View {
    var tint: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(tint.map { .regular.tint($0.opacity(0.5)) } ?? .regular, in: .capsule)
    }
}

/// Section header with an optional trailing control.
struct SectionHeader<Trailing: View>: View {
    var title: String
    var subtitle: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.bold))
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension SectionHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

/// Empty-state placeholder that keeps the glass language rather than a plain label.
struct EmptyStateView: View {
    var symbol: String
    var title: String
    var message: String
    var actionTitle: String?
    /// Declared before the secondary pair so a bare trailing closure forward-matches
    /// the primary action. With it last, callers were binding through deprecated
    /// backward matching, which would eventually attach them to `secondaryAction`.
    var action: (() -> Void)?
    var secondaryActionTitle: String?
    var secondaryAction: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
                .frame(width: 76, height: 76)
                .glassEffect(.regular, in: .circle)
                // Decoration.
                .accessibilityHidden(true)

            VStack(spacing: 6) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    // Full-strength ink, with the hierarchy carried by weight and size instead of
                    // colour.
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 10) {
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.glassProminent)
                        .foregroundStyle(Color.onAppAccent)
                }

                if let secondaryActionTitle, let secondaryAction {
                    Button(secondaryActionTitle, action: secondaryAction)
                        .buttonStyle(.glass)
                }
            }
        }
        .frame(maxWidth: 340)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

// MARK: - Layout helpers

extension View {
    /// Keeps content clear of the tab bar and its mini-player accessory.
    func playerSafeBottomPadding() -> some View {
        safeAreaPadding(.bottom, 8)
    }
}

/// Strips the HTML that most feeds put in `<description>` / `<content:encoded>`.
enum HTMLText {
    static func plain(_ html: String) -> String {
        var text = html
        // Turn structural tags into line breaks before stripping the rest.
        for tag in ["</p>", "<br>", "<br/>", "<br />", "</li>", "</div>"] {
            text = text.replacingOccurrences(of: tag, with: "\n", options: .caseInsensitive)
        }
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        text = decodingEntities(text)
        // Collapse the blank runs left behind by stripped markup.
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Expands character entities in one left-to-right pass.
    private static func decodingEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }

        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex

        while let ampersand = text[index...].firstIndex(of: "&") {
            result += text[index..<ampersand]

            // Entities are short. Scanning further for a semicolon would let a
            // stray ampersand swallow a sentence looking for one.
            let limit = text.index(ampersand, offsetBy: 12, limitedBy: text.endIndex) ?? text.endIndex
            guard let semicolon = text[ampersand..<limit].firstIndex(of: ";") else {
                result.append("&")
                index = text.index(after: ampersand)
                continue
            }

            let body = text[text.index(after: ampersand)..<semicolon]
            if let character = character(for: body) {
                result.append(character)
            } else {
                // Not an entity we know. Better shown as the author wrote it
                // than silently dropped.
                result += text[ampersand...semicolon]
            }
            index = text.index(after: semicolon)
        }

        result += text[index...]
        return result
    }

    private static func character(for body: Substring) -> Character? {
        guard body.hasPrefix("#") else { return namedEntities[String(body)] }

        let digits = body.dropFirst()
        let value = digits.hasPrefix("x") || digits.hasPrefix("X")
            ? UInt32(digits.dropFirst(), radix: 16)
            : UInt32(digits)
        guard let value, let scalar = Unicode.Scalar(value) else { return nil }
        return Character(scalar)
    }

    /// The Latin-1 block plus the punctuation feeds actually use. Named entities
    /// are case-sensitive — `&Aring;` and `&aring;` are different letters.
    private static let namedEntities: [String: Character] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ",

        "aelig": "æ", "AElig": "Æ", "oslash": "ø", "Oslash": "Ø", "aring": "å", "Aring": "Å",
        "agrave": "à", "Agrave": "À", "aacute": "á", "Aacute": "Á", "acirc": "â", "Acirc": "Â",
        "atilde": "ã", "Atilde": "Ã", "auml": "ä", "Auml": "Ä",
        "egrave": "è", "Egrave": "È", "eacute": "é", "Eacute": "É", "ecirc": "ê", "Ecirc": "Ê",
        "euml": "ë", "Euml": "Ë",
        "igrave": "ì", "Igrave": "Ì", "iacute": "í", "Iacute": "Í", "icirc": "î", "Icirc": "Î",
        "iuml": "ï", "Iuml": "Ï",
        "ograve": "ò", "Ograve": "Ò", "oacute": "ó", "Oacute": "Ó", "ocirc": "ô", "Ocirc": "Ô",
        "otilde": "õ", "Otilde": "Õ", "ouml": "ö", "Ouml": "Ö",
        "ugrave": "ù", "Ugrave": "Ù", "uacute": "ú", "Uacute": "Ú", "ucirc": "û", "Ucirc": "Û",
        "uuml": "ü", "Uuml": "Ü",
        "ntilde": "ñ", "Ntilde": "Ñ", "ccedil": "ç", "Ccedil": "Ç", "szlig": "ß",
        "yacute": "ý", "Yacute": "Ý", "yuml": "ÿ", "eth": "ð", "ETH": "Ð", "thorn": "þ", "THORN": "Þ",

        "hellip": "…", "mdash": "—", "ndash": "–", "minus": "−",
        "lsquo": "‘", "rsquo": "’", "sbquo": "‚", "ldquo": "“", "rdquo": "”", "bdquo": "„",
        "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›",
        "bull": "•", "middot": "·", "dagger": "†", "Dagger": "‡", "prime": "′", "Prime": "″",
        "permil": "‰", "sect": "§", "para": "¶", "shy": "\u{00AD}",

        "copy": "©", "reg": "®", "trade": "™", "deg": "°", "micro": "µ",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "curren": "¤",
        "plusmn": "±", "times": "×", "divide": "÷", "frac12": "½", "frac14": "¼", "frac34": "¾",
        "sup1": "¹", "sup2": "²", "sup3": "³", "ordf": "ª", "ordm": "º",
        "iexcl": "¡", "iquest": "¿", "not": "¬",
        "larr": "←", "uarr": "↑", "rarr": "→", "darr": "↓", "harr": "↔"
    ]
}


/// The device's own light/dark setting, read past anything the app has imposed.
enum SystemAppearance {
    static var current: ColorScheme {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }
}


// MARK: - Haptics

/// The one switch behind every tap and tick the app makes.
enum Haptics {
    static let key = "hapticsEnabled"
}

private struct HapticFeedbackModifier<T: Equatable>: ViewModifier {
    var feedback: SensoryFeedback
    var trigger: T

    @AppStorage(Haptics.key) private var enabled = false

    func body(content: Content) -> some View {
        content.sensoryFeedback(trigger: trigger) { _, _ in
            enabled ? feedback : nil
        }
    }
}

extension View {
    /// `sensoryFeedback`, played only while Haptic Feedback is switched on in
    /// Additional Settings.
    func haptic<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View {
        modifier(HapticFeedbackModifier(feedback: feedback, trigger: trigger))
    }
}
