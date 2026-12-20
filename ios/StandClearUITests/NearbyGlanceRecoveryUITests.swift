import CoreLocation
import XCTest

final class NearbyGlanceRecoveryUITests: XCTestCase {
    @MainActor
    func testBrowseStationsRespondsAtExpandedTargetEdge() {
        let app = XCUIApplication()
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 48.8566, longitude: 2.3522))
        defer {
            app.terminate()
            XCUIDevice.shared.location = nil
        }
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let consent = app.buttons["glanceUseLocation"]
        XCTAssertTrue(consent.waitForExistence(timeout: 20))
        guard consent.wait(for: \.isHittable, toEqual: true, timeout: 10) else {
            return XCTFail("The fresh map must expose an interactive location choice")
        }
        // Activate consent like the granted-location journey. The edge
        // under test belongs to Browse Stations after the Paris fix.
        consent.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow While Using App"]
        guard allow.waitForExistence(timeout: 10) else {
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Map after missing location consent prompt"
            capture.lifetime = .keepAlways
            add(capture)
            return XCTFail("Expected system consent after the map tap. Choice still visible: \(consent.exists)")
        }
        allow.tap()
        XCTAssertTrue(consent.waitForNonExistence(timeout: 10), "Consent action must yield to location discovery")

        let browse = app.buttons["glanceBrowseStations"]
        XCTAssertTrue(browse.waitForExistence(timeout: 30))
        XCTAssertGreaterThanOrEqual(browse.frame.height, 44)
        XCTAssertTrue(browse.isHittable)

        browse.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
    }
}
