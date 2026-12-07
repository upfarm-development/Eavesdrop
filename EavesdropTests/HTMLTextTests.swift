import Testing
@testable import Eavesdrop

/// The character-entity decoder.
struct HTMLTextTests {
    struct Case: Sendable, CustomStringConvertible {
        let input: String
        let expected: String
        let note: String

        var description: String { note }
    }

    static let cases: [Case] = [
        .init(input: "f&aring;r du alle", expected: "får du alle", note: "Nordic aring"),
        .init(input: "h&oslash;r gratis", expected: "hør gratis", note: "Nordic oslash"),
        .init(input: "&aelig;&oslash;&aring; &AElig;&Oslash;&Aring;", expected: "æøå ÆØÅ", note: "all six Nordic letters, both cases"),
        .init(input: "Bl&aring;b&aelig;rsyltet&oslash;y", expected: "Blåbærsyltetøy", note: "entities mid-word"),
        .init(input: "&#248;l og &#229;l", expected: "øl og ål", note: "decimal numeric"),
        .init(input: "&#xF8;l og &#Xe5;l", expected: "øl og ål", note: "hex numeric, either case of x"),
        .init(input: "caf&eacute; na&iuml;ve stra&szlig;e", expected: "café naïve straße", note: "other European letters"),
        .init(input: "Ben &amp; Jerry", expected: "Ben & Jerry", note: "ampersand entity"),

        // The one a dictionary of replacements gets wrong, and got wrong at
        // random: expanding &amp; before the rest turns this into "å".
        .init(input: "&amp;aring;", expected: "&aring;", note: "double-encoded entity stays literal"),
        .init(input: "&amp;amp;", expected: "&amp;", note: "double-encoded ampersand"),

        .init(input: "Q&A and 100&nbsp;% &", expected: "Q&A and 100 % &", note: "bare ampersands survive"),
        .init(input: "a & b & c", expected: "a & b & c", note: "several bare ampersands"),
        .init(input: "&", expected: "&", note: "lone trailing ampersand"),
        .init(input: "&notreal; &unknown;", expected: "&notreal; &unknown;", note: "unknown entities kept verbatim"),
        .init(input: "&averyveryverylongthing; x", expected: "&averyveryverylongthing; x", note: "over-long run not swallowed"),
        .init(input: "&#999999999;", expected: "&#999999999;", note: "out-of-range scalar kept, no crash"),
        .init(input: "<p>One</p><p>Two &mdash; three</p>", expected: "One\nTwo — three", note: "tags stripped, entity decoded"),
    ]

    @Test("decodes entities", arguments: cases)
    func decodes(_ testCase: Case) {
        #expect(HTMLText.plain(testCase.input) == testCase.expected)
    }

    /// Decoding text that holds no entities must be a no-op, because `EntityRepair`
    /// runs the decoder over stored text that is usually already correct.
    @Test("already-decoded text survives another pass", arguments: cases.filter { !$0.expected.contains("&") })
    func stableOnceDecoded(_ testCase: Case) {
        let once = HTMLText.plain(testCase.input)
        #expect(HTMLText.plain(once) == once)
    }

    /// Documents a real limit rather than asserting one away.
    @Test("double-encoded text peels one layer per pass")
    func doubleEncodingPeelsOneLayer() {
        let once = HTMLText.plain("&amp;aring;")
        #expect(once == "&aring;")
        #expect(HTMLText.plain(once) == "å")
    }

    @Test("text with no ampersand is returned unchanged")
    func leavesPlainTextAlone() {
        let plain = "Nothing to decode here, just a sentence."
        #expect(HTMLText.plain(plain) == plain)
    }
}
