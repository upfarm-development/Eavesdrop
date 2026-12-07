import XCTest

/// Holds the simulator on its side long enough to be driven from outside, then
/// turns it back. Not an assertion of anything: the session's screenshot flow
/// does the looking, and rotation is the one thing it cannot do for itself.
final class RotateThroughPlayer: XCTestCase {
    func testRotate() throws {
        // Skipped unless asked for by name.
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["ROTATE_SIM"] == "1",
            "Set ROTATE_SIM=1 to drive the simulator's orientation."
        )
        XCUIDevice.shared.orientation = .landscapeLeft
        XCUIApplication().launch()
        sleep(20)
        XCUIDevice.shared.orientation = .portrait
        sleep(30)
    }
}
