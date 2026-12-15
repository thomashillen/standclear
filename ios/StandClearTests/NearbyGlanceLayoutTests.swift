@testable import StandClear
import XCTest

final class NearbyGlanceLayoutTests: XCTestCase {
    func testRecoveryActionsKeepMinimumTouchHeight() {
        XCTAssertEqual(NearbyGlanceLayout.minimumActionHeight, 44)
    }
}
