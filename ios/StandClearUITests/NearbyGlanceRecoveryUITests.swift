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
        consent.tap()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow While Using App"]
        XCTAssertTrue(allow.waitForExistence(timeout: 10))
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
