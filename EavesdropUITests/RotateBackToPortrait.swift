import XCTest

/// The other half of `RotateToLandscape`, and just as much not a test: puts the simulator back
/// upright.
final class RotateBackToPortrait: XCTestCase {
    func testRotate() throws {
        // Skipped unless asked for by name.
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["ROTATE_SIM"] == "1",
            "Set ROTATE_SIM=1 to drive the simulator's orientation."
        )
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
    }
}
