import CoreLocation
@testable import StandClear
import XCTest

final class LaunchLocationPolicyTests: XCTestCase {
    func testLaunchResumesExistingLocationGrants() {
        XCTAssertTrue(LaunchLocationPolicy.resumesLocation(for: .authorizedWhenInUse))
        XCTAssertTrue(LaunchLocationPolicy.resumesLocation(for: .authorizedAlways))
    }

    func testLaunchDoesNotRequestUndecidedOrUnavailableLocation() {
        XCTAssertFalse(LaunchLocationPolicy.resumesLocation(for: .notDetermined))
        XCTAssertFalse(LaunchLocationPolicy.resumesLocation(for: .denied))
        XCTAssertFalse(LaunchLocationPolicy.resumesLocation(for: .restricted))
    }
}
