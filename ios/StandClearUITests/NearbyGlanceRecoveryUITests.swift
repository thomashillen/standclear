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
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let allow = alert.buttons["Allow While Using App"]
            guard allow.exists else { return false }
            allow.tap()
            return true
        }

        app.launch()
        app.tap()

        let browse = app.buttons["glanceBrowseStations"]
        XCTAssertTrue(browse.waitForExistence(timeout: 30))
        XCTAssertGreaterThanOrEqual(browse.frame.height, 44)
        XCTAssertTrue(browse.isHittable)

        browse.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.9)).tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
    }
}
