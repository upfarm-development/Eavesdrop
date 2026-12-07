import Testing

@testable import Eavesdrop

/// Whether an icon name iOS no longer recognises resolves to the primary icon rather than crashing
/// or ticking nothing.
struct AppIconPickerTests {
    @Test("a name from the old icon set falls back to the primary")
    func unrecognisedNameFallsBackToPrimary() {
        // Twelve icons in two families were replaced by three sizes of one mark,
        // so every name anybody had set before is now one of these.
        let choice = AppIconGroup.resolve(named: "AppIcon-Seam-Ember")
        #expect(choice.assetName == nil, "an unrecognised name should resolve like no name at all")
        #expect(choice.title == "100%")
    }

    @Test("no name at all resolves to the primary")
    func noNameResolvesToPrimary() {
        let choice = AppIconGroup.resolve(named: nil)
        #expect(choice.assetName == nil)
        #expect(choice.title == "100%")
    }

    @Test("a name the app still carries resolves to that exact choice")
    func recognisedNameResolvesToItself() {
        let choice = AppIconGroup.resolve(named: "AppIcon-105")
        #expect(choice.assetName == "AppIcon-105")
        #expect(choice.title == "105%")
    }

    @Test("every known name resolves to itself, not to the primary")
    func everyKnownNameRoundTrips() {
        for name in AppIconGroup.knownNames {
            let choice = AppIconGroup.resolve(named: name)
            #expect(choice.assetName == name, "\(name) resolved to \(choice.assetName ?? "nil") instead of itself")
        }
    }
}
