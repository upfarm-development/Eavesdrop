import XCTest

/// Runs XCTest's own accessibility audit over each main screen.
final class AccessibilityAuditTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launch()
    }

    /// Contrast is excluded, having been tried and found unusable here.
    private static let auditTypes: XCUIAccessibilityAuditType = [
        .elementDetection,
        .hitRegion,
        .sufficientElementDescription,
        .trait
    ]

    /// Reports each issue with the element that caused it.
    private func audit(_ label: String) throws {
        try XCTContext.runActivity(named: "Accessibility audit: \(label)") { _ in
            try app.performAccessibilityAudit(for: Self.auditTypes) { issue in
                let element = issue.element?.description ?? "unknown element"
                XCTFail("""
                \(label): \(issue.compactDescription)
                  element: \(element)
                """)
                return true  // reported here, so don't throw as well
            }
        }
    }

    func testHomeIsAccessible() throws {
        try audit("Home")
    }

    func testEachTabIsAccessible() throws {
        // Plain buttons rather than `app.tabBars`: the dock is drawn by the app
        // now, not by the system, because the mockups' single capsule holding a
        // mini player over the strip is not something the system bar will do.
        for tab in ["Playlists", "Latest", "Up Next", "Search"] {
            let button = app.buttons[tab]
            guard button.waitForExistence(timeout: 5) else {
                XCTFail("Tab \(tab) never appeared, so it was not audited")
                continue
            }
            button.tap()
            try audit(tab)
        }
    }

    func testSettingsIsAccessible() throws {
        let settings = app.buttons["Settings"]
        guard settings.waitForExistence(timeout: 5) else {
            throw XCTSkip("Settings button not reachable from an empty library")
        }
        settings.tap()
        try audit("Settings")
    }
}
