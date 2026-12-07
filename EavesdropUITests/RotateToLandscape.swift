import XCTest

/// Not a test of anything: rotates the simulator to landscape and leaves it there, because nothing
/// outside the process can.
final class RotateToLandscape: XCTestCase {
    func testRotate() throws {
        // Skipped unless asked for by name.
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["ROTATE_SIM"] == "1",
            "Set ROTATE_SIM=1 to drive the simulator's orientation."
        )
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        app.launch()
        sleep(2)
    }
}
