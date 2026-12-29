import CoreLocation
import notify
import XCTest

final class StandClearUITests: XCTestCase {
    private let unifiedSearchPrompt = "Address, place or station"

    @MainActor
    func testLocationGlanceDeniedRecoveryAtDefaultText() {
        checkLocationGlanceDeniedRecovery(accessibilityText: false)
    }

    @MainActor
    func testLocationGlanceDeniedRecoveryAtLargestText() {
        checkLocationGlanceDeniedRecovery(accessibilityText: true)
    }

    @MainActor
    private func checkLocationGlanceDeniedRecovery(accessibilityText: Bool) {
        let app = launchForMoreMenu(accessibilityText: accessibilityText)
        defer {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
        }
        let status = accessibilityText ? app.buttons["glanceLocationOptions"] : app.staticTexts["Location access is off"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Location access is off")
        let text = accessibilityText ? "accessibilityXXXL" : "default"
        captureLocationGlance(in: app, context: "Denied \(text) portrait")
        assertLocationGlanceVisible(in: app, accessibilityText: accessibilityText)

        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = NSPredicate { _, _ in MainActor.assumeIsolated {
            let frame = app.windows.firstMatch.frame
            return frame.width > frame.height && status.exists
        } }
        expectation(for: landscape, evaluatedWith: app)
        waitForExpectations(timeout: 20)
        captureLocationGlance(in: app, context: "Denied \(text) short landscape")
        assertLocationGlanceVisible(in: app, accessibilityText: accessibilityText)

        let recovery = accessibilityText ? app.buttons["glanceLocationOptions"] : app.buttons["nearbyButton"]
        XCTAssertTrue(recovery.isHittable)
        if accessibilityText {
            recovery.tap()
        } else {
            XCTAssertGreaterThanOrEqual(recovery.frame.width, 44)
            XCTAssertGreaterThanOrEqual(recovery.frame.height, 44)
            recovery.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        guard app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5) else {
            captureLocationGlance(in: app, context: "Denied \(text) after recovery tap")
            XCTFail("One tap must open Nearby arrivals")
            return
        }
        let nearbyList = app.collectionViews["stationList"]
        XCTAssertTrue(nearbyList.staticTexts["Location access is off"].firstMatch.waitForExistence(timeout: 5))
        let settings = nearbyList.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Open Settings")).firstMatch
        XCTAssertTrue(settings.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(settings.frame), "Settings recovery must be exposed in Nearby")
        captureLocationGlance(in: app, context: "Denied \(text) Nearby recovery")
        if accessibilityText {
            let done = app.buttons["Done"]
            XCTAssertTrue(done.isHittable)
            done.tap()
            XCTAssertTrue(app.navigationBars["StandClear"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["glanceLocationOptions"].isHittable)
        }
    }

    @MainActor
    private func locationHelpObservation(in app: XCUIApplication) -> String {
        // Report only known fixture states, never arbitrary on-screen text.
        let list = app.collectionViews["stationList"]
        let stale = list.staticTexts["Your location is out of date. Try again or search for a station."].firstMatch.exists
        let retry = list.buttons["Retry location"].firstMatch.exists
        let waiting = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Waiting for your location…")).firstMatch.exists
        return "stale=\(stale) retry=\(retry) waiting=\(waiting) list=\(list.exists)"
    }

    @MainActor
    func testLocationGlanceFailureOpensDetailsAndRetryRestoresArrivalsAtLargestText() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = nil
        app.launchArguments = ["--ui-test-fixture", "--ui-test-first-fix-unavailable", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        guard let lifecycle = lifecycleProbe(for: app) else { return }
        defer {
            app.terminate()
            XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
            lifecycle.close()
        }
        app.launch()
        grantFreshMapLocation(in: app)
        let pending = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Finding nearby stations…")).firstMatch
        if pending.exists {
            captureLocationGlance(in: app, context: "Finding location accessibilityXXXL portrait")
            XCTAssertFalse(app.buttons["glanceLocationOptions"].exists, "Locating must remain distinct from a failed location")
            XCUIDevice.shared.orientation = .landscapeLeft
            let landscape = NSPredicate { _, _ in MainActor.assumeIsolated {
                let frame = app.windows.firstMatch.frame
                return frame.width > frame.height
            } }
            expectation(for: landscape, evaluatedWith: app)
            waitForExpectations(timeout: 20)
            if pending.exists {
                let start = ProcessInfo.processInfo.systemUptime
                let frame = pending.frame
                let viewport = app.scrollViews.firstMatch.frame
                let map = nativeMap(in: app).frame
                let observation = "start=\(start), end=\(ProcessInfo.processInfo.systemUptime), pending=\(frame), viewport=\(viewport), map=\(map)"
                let record = XCTAttachment(string: observation)
                record.name = "Actual pending short landscape viewport observation"
                record.lifetime = .keepAlways
                add(record)
                print("Actual pending short landscape: \(observation)")
                captureLocationGlance(in: app, context: "Finding location accessibilityXXXL short landscape")
                XCTAssertTrue(viewport.contains(frame), "The complete locating indicator and status must fit inside the visible glance")
                XCTAssertTrue(map.contains(frame), "Locating status must remain in the exposed map")
            } else {
                let gap = XCTAttachment(string: "The real location request ended before short landscape could be measured; no stable loading state was manufactured.")
                gap.name = "Pending short landscape observation gap"
                gap.lifetime = .keepAlways
                add(gap)
            }
            XCUIDevice.shared.orientation = .portrait
            let portrait = NSPredicate { _, _ in MainActor.assumeIsolated {
                let frame = app.windows.firstMatch.frame
                return frame.height > frame.width
            } }
            expectation(for: portrait, evaluatedWith: app)
            waitForExpectations(timeout: 20)
        }
        let help = app.buttons["glanceLocationOptions"]
        let failed = NSPredicate(format: "exists == true AND label == %@", "Location unavailable")
        let failure = XCTNSPredicateExpectation(predicate: failed, object: help)
        let outcome = XCTWaiter.wait(for: [failure], timeout: 30)
        guard outcome == .completed else {
            let fixed = app.descendants(matching: .any)["userLocationDot"].exists
            let choice = app.buttons["glanceUseLocation"].exists
            let denied = help.exists && help.label == "Location access is off"
            XCTFail("Expected Location unavailable. outcome=\(outcome) fix=\(fixed) pending=\(pending.exists) consent=\(choice) denied=\(denied)")
            captureLocationGlance(in: app, context: "Unexpected location state before Retry")
            return
        }
        captureLocationGlance(in: app, context: "Failed location accessibilityXXXL portrait")
        assertLocationGlanceVisible(in: app, accessibilityText: true)
        XCUIDevice.shared.orientation = .landscapeLeft
        let landscape = NSPredicate { _, _ in MainActor.assumeIsolated {
            let frame = app.windows.firstMatch.frame
            return frame.width > frame.height && help.exists && help.label == "Location unavailable"
        } }
        expectation(for: landscape, evaluatedWith: app)
        waitForExpectations(timeout: 20)
        captureLocationGlance(in: app, context: "Failed location accessibilityXXXL short landscape")
        assertLocationGlanceVisible(in: app, accessibilityText: true)
        let reason = "Your location is unavailable. Try again or search for a station."
        XCTAssertEqual(help.value as? String, reason, "VoiceOver must announce the complete failure before opening help")
        help.tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        let message = app.collectionViews["stationList"].staticTexts[reason].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "Landscape \(locationHelpObservation(in: app)). Passive help must preserve the complete failure until the rider chooses Retry")
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Waiting for your location…")).firstMatch.exists)
        XCUIDevice.shared.orientation = .portrait
        let portrait = NSPredicate { _, _ in MainActor.assumeIsolated {
            let frame = app.windows.firstMatch.frame
            return frame.height > frame.width && message.exists
        } }
        expectation(for: portrait, evaluatedWith: app)
        waitForExpectations(timeout: 20)
        let retry = app.buttons["Retry location"]
        revealPlaceElement(retry, in: app.collectionViews["stationList"])
        XCTAssertTrue(message.exists, "Portrait \(locationHelpObservation(in: app)). Opening and rotating help must not restart location or replace the error")
        XCTAssertTrue(retry.isHittable)
        captureLocationGlance(in: app, context: "Failed location preserved in Nearby before explicit Retry")
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        retry.tap()
        XCTAssertTrue(app.collectionViews["stationList"].buttons["station-127"].waitForExistence(timeout: 30))
        XCTAssertFalse(message.exists)
        app.buttons["Done"].tap()
        let glance = app.buttons["glance-127:D82233"]
        XCTAssertTrue(glance.waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["userLocationDot"].exists)
        XCTAssertFalse(help.exists)
        assertTimesSquarePredictions(glance.label)
        XCTAssertGreaterThanOrEqual(glance.frame.height, 44)
        captureLocationGlance(in: app, context: "Fresh fix restores accessibilityXXXL arrivals glance")
        enterBackground(in: app, probe: lifecycle)
    }

    @MainActor
    private func assertLocationGlanceVisible(in app: XCUIApplication, accessibilityText: Bool,
                                             file: StaticString = #filePath, line: UInt = #line)
    {
        let viewport = app.scrollViews.firstMatch
        XCTAssertTrue(viewport.exists, file: file, line: line)
        let bounds = viewport.frame
        let mapBounds = nativeMap(in: app).frame
        let status = accessibilityText ? app.buttons["glanceLocationOptions"] : app.staticTexts["Location access is off"].firstMatch
        let recovery = accessibilityText ? status : app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Open Settings")).firstMatch
        for element in [status, recovery] {
            XCTAssertTrue(element.exists, file: file, line: line)
            let frame = element.frame
            XCTAssertGreaterThan(frame.width, 0, file: file, line: line)
            XCTAssertGreaterThan(frame.height, 0, file: file, line: line)
            XCTAssertTrue(bounds.contains(frame), "The complete location status and recovery action must fit in the visible glance: \(frame) within \(bounds)", file: file, line: line)
            XCTAssertTrue(mapBounds.contains(frame), "Location recovery must stay inside the exposed map", file: file, line: line)
            XCTAssertTrue(element.isHittable, file: file, line: line)
        }
        XCTAssertGreaterThanOrEqual(recovery.frame.width, 44, file: file, line: line)
        XCTAssertGreaterThanOrEqual(recovery.frame.height, 44, file: file, line: line)
    }

    @MainActor
    private func assertTimesSquarePredictions(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        // The fixture predicts +150s and +630s northbound, +300s southbound.
        // Both northbound times roll over together at 30s. The feed expires at 60s.
        let pair = #"Northbound, route 1, predicted in (?:3 minutes, then in 11 minutes|2 minutes, then in 10 minutes)"#
        XCTAssertNotNil(label.range(of: pair, options: .regularExpression), label, file: file, line: line)
        XCTAssertTrue(label.contains("Southbound, route 1, predicted in 5 minutes"), label, file: file, line: line)
        XCTAssertEqual(label.components(separatedBy: "then in").count, 2, label, file: file, line: line)
    }

    @MainActor
    private func captureLocationGlance(in app: XCUIApplication, context: String) {
        var observations: [String] = []
        func observe(_ name: String, _ element: XCUIElement) {
            let start = ProcessInfo.processInfo.systemUptime
            guard element.exists, let snapshot = try? element.snapshot() else {
                observations.append("\(name): start=\(start), end=\(ProcessInfo.processInfo.systemUptime), no matching snapshot")
                return
            }
            let hittable = element.isHittable
            observations.append("\(name): start=\(start), end=\(ProcessInfo.processInfo.systemUptime), exists=true, frame=\(snapshot.frame), hittable=\(hittable), type=\(snapshot.elementType.rawValue), label=\(snapshot.label)")
        }
        observe("window", app.windows.firstMatch)
        observe("map", nativeMap(in: app))
        observe("map header", app.navigationBars["StandClear"])
        observe("location status", app.staticTexts["Location access is off"].firstMatch)
        observe("location help", app.buttons["glanceLocationOptions"])
        observe("location failure", app.staticTexts["Location unavailable"].firstMatch)
        // Location can age out while the diagnostic attachment is being collected.
        let failureMessages = ["Your location is unavailable. Try again or search for a station.",
                               "Your location is out of date. Try again or search for a station."]
        observe("location failure message", app.staticTexts.matching(NSPredicate(format: "label IN %@", failureMessages)).firstMatch)
        observe("location Retry", app.buttons["Retry location"])
        observe("location pending", app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Finding nearby stations…")).firstMatch)
        // SwiftUI Link reports different modern/legacy automation types on iOS 26.
        observe("Open Settings recovery", app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Open Settings")).firstMatch)
        observe("Nearby control", app.buttons["nearbyButton"])
        let nearbyList = app.collectionViews["stationList"]
        observe("Nearby location status", nearbyList.staticTexts["Location access is off"].firstMatch)
        observe("Nearby Settings recovery", nearbyList.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Open Settings")).firstMatch)
        let map = nativeMap(in: app)
        for route in ["1", "4"] {
            observe("Route \(route) train", map.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Route \(route) train. Estimated position.")).firstMatch)
        }
        for (index, scroll) in app.scrollViews.allElementsBoundByIndex.enumerated() {
            observe("scroll view \(index)", scroll)
        }
        let record = observations.joined(separator: "\n")
        print("Location glance geometry \(context):\n\(record)")
        let geometry = XCTAttachment(string: record)
        geometry.name = context + " public AX geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
        let hierarchy = XCTAttachment(string: app.debugDescription)
        hierarchy.name = context + " public AX hierarchy"
        hierarchy.lifetime = .keepAlways
        add(hierarchy)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = context
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// A per-launch observation channel; the runner never writes a lifecycle state.
    @MainActor
    private final class LifecycleProbe {
        let session: UUID
        private let token: Int32
        private var closed = false

        init?() {
            let session = UUID()
            var registered: Int32 = -1
            let name = "app.standclear.native.ui-test.lifecycle." + session.uuidString
            let status = notify_register_check(name, &registered)
            guard status == UInt32(NOTIFY_STATUS_OK) else {
                XCTFail("Lifecycle observation registration failed: \(status)")
                return nil
            }
            self.session = session
            token = registered
        }

        func read() -> (status: UInt32, sequence: UInt64, phase: UInt64) {
            var state: UInt64 = 0
            let status = notify_get_state(token, &state)
            return (status, state >> 8, state & 255)
        }

        func close() {
            guard !closed else { return }
            closed = true
            XCTAssertEqual(notify_cancel(token), UInt32(NOTIFY_STATUS_OK), "Lifecycle observation must release its token")
        }
    }

    @MainActor
    private func lifecycleProbe(for app: XCUIApplication) -> LifecycleProbe? {
        guard let probe = LifecycleProbe() else { return nil }
        app.launchArguments += ["--ui-test-lifecycle"]
        app.launchEnvironment["STANDCLEAR_UI_LIFECYCLE_SESSION"] = probe.session.uuidString
        return probe
    }

    @MainActor
    private func enterBackground(in app: XCUIApplication, probe: LifecycleProbe,
                                 file: StaticString = #filePath, line: UInt = #line)
    {
        let active = probe.read()
        XCTAssertEqual(active.status, UInt32(NOTIFY_STATUS_OK), file: file, line: line)
        XCTAssertEqual(active.phase, 1, "The app must report its actual active scene before Home", file: file, line: line)
        XCTAssertGreaterThan(active.sequence, 0, file: file, line: line)
        guard active.status == UInt32(NOTIFY_STATUS_OK), active.phase == 1, active.sequence > 0 else { return }
        // The retained SpringBoard trees identify this visible Home region and
        // the app icon separately from the test runner and zero-size placeholders.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let home = springboard.otherElements.matching(identifier: "Home screen icons").element
            .icons.matching(identifier: "StandClear").element
        var observations = ["target=Home screen icons/StandClear; exists is not separately queried; positive native isHittable is required"]
        func describe(_ value: Any?) -> String {
            value.map { String(describing: $0) } ?? "<not queried>"
        }
        XCUIDevice.shared.press(.home)
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        var backgrounded = false
        while !backgrounded {
            let start = ProcessInfo.processInfo.systemUptime
            guard start < deadline else { break }
            let scene = probe.read()
            let sceneEnd = ProcessInfo.processInfo.systemUptime
            let freshBackground = scene.status == UInt32(NOTIFY_STATUS_OK) && scene.phase == 3 && scene.sequence > active.sequence
            var hitStart: TimeInterval?
            var hitEnd: TimeInterval?
            var hittable: Bool?
            var frameStart: TimeInterval?
            var frameEnd: TimeInterval?
            var frame: CGRect?
            var finalSceneStart: TimeInterval?
            var finalSceneEnd: TimeInterval?
            var finalScene: (status: UInt32, sequence: UInt64, phase: UInt64)?
            if freshBackground, sceneEnd < deadline {
                hitStart = ProcessInfo.processInfo.systemUptime
                hittable = home.isHittable
                hitEnd = ProcessInfo.processInfo.systemUptime
                if hittable == true, ProcessInfo.processInfo.systemUptime < deadline {
                    frameStart = ProcessInfo.processInfo.systemUptime
                    frame = home.frame
                    frameEnd = ProcessInfo.processInfo.systemUptime
                    if ProcessInfo.processInfo.systemUptime < deadline {
                        finalSceneStart = ProcessInfo.processInfo.systemUptime
                        finalScene = probe.read()
                        finalSceneEnd = ProcessInfo.processInfo.systemUptime
                    }
                }
            }
            let visibleFrame = frame.map {
                !$0.isNull && !$0.isInfinite &&
                    $0.origin.x.isFinite && $0.origin.y.isFinite &&
                    $0.width.isFinite && $0.height.isFinite &&
                    $0.minX.isFinite && $0.minY.isFinite && $0.maxX.isFinite && $0.maxY.isFinite &&
                    $0.width > 0 && $0.height > 0
            } ?? false
            let stillBackgrounded = finalScene.map {
                $0.status == UInt32(NOTIFY_STATUS_OK) && $0.phase == 3 && $0.sequence > active.sequence
            } ?? false
            let end = ProcessInfo.processInfo.systemUptime
            backgrounded = freshBackground && hittable == true && visibleFrame && stillBackgrounded && end <= deadline
            observations.append("deadline=\(deadline), start=\(start), sceneEnd=\(sceneEnd), hitStart=\(describe(hitStart)), hitEnd=\(describe(hitEnd)), frameStart=\(describe(frameStart)), frameEnd=\(describe(frameEnd)), finalSceneStart=\(describe(finalSceneStart)), finalSceneEnd=\(describe(finalSceneEnd)), end=\(end), status=\(scene.status), sequence=\(scene.sequence), phase=\(scene.phase), homeHittable=\(describe(hittable)), homeFrame=\(describe(frame)), finalStatus=\(describe(finalScene?.status)), finalSequence=\(describe(finalScene?.sequence)), finalPhase=\(describe(finalScene?.phase)), completed=\(backgrounded)")
            guard !backgrounded, end < deadline else { break }
            // Pump public run-loop work between cheap real scene reads. A run
            // mode can return early, so sleep only its remaining bounded slice.
            let nextSample = min(deadline, ProcessInfo.processInfo.systemUptime + 0.025)
            let runLoopInterval = nextSample - ProcessInfo.processInfo.systemUptime
            if runLoopInterval > 0 {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: runLoopInterval))
                let remaining = nextSample - ProcessInfo.processInfo.systemUptime
                if remaining > 0 {
                    Thread.sleep(forTimeInterval: remaining)
                }
            }
        }
        XCTAssertTrue(backgrounded, "A fresh real scene-background transition after cleanup and hittable Home must occur within five seconds", file: file, line: line)
        // XCTest's tracked application enum is diagnostic, never an alternative
        // pass condition. It can disagree with visible Home (tracked in #340).
        observations.append("post-verdict trackedAppState=\(app.state.rawValue), time=\(ProcessInfo.processInfo.systemUptime)")
        let record = observations.joined(separator: "\n")
        print("Lifecycle background observation: \(record)")
        let attachment = XCTAttachment(string: record)
        attachment.name = "Real scene background and SpringBoard observations"
        attachment.lifetime = .keepAlways
        add(attachment)
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "Home immediately after lifecycle verdict"
        screen.lifetime = .keepAlways
        add(screen)
        if !backgrounded {
            let hierarchy = XCTAttachment(string: springboard.debugDescription)
            hierarchy.name = "SpringBoard after failed lifecycle verdict"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
    }

    @MainActor
    func testStationObservationReconciliationOnNativeMap() {
        checkStationObservationReconciliation(expanded: false, largeText: false)
        checkStationObservationReconciliation(expanded: false, largeText: false, closeZoom: false, captureContext: "Ordinary portrait")
    }

    @MainActor
    func testStationObservationReconciliationExpanded() {
        checkStationObservationReconciliation(expanded: true, largeText: false)
        checkStationObservationReconciliation(expanded: true, largeText: true, captureContext: "Largest text landscape")
    }

    @MainActor
    func testStationObservationReconciliationAtLargestText() {
        checkStationObservationReconciliation(expanded: false, largeText: true)
        checkFrozenStationObservationReconciliation()
    }

    @MainActor
    private func checkStationObservationReconciliation(expanded: Bool, largeText: Bool, closeZoom: Bool = true, captureContext: String = "") {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-station-motion", "--ui-test-motion-clock"]
        if !expanded, !largeText, closeZoom {
            app.launchArguments += ["--ui-test-motion-close-zoom", "--ui-test-motion-heading"]
        }
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 15))
        denyFreshMapLocation(in: app)
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            if largeText {
                waitForAccessibilityLandscapeMotionLayout(in: app)
            } else {
                waitForLayout(in: app, expanded: true)
            }
        }
        let train = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Route 1 train. Estimated position.")).firstMatch
        XCTAssertTrue(train.waitForExistence(timeout: 10))
        if largeText {
            let glance = app.scrollViews.firstMatch
            XCTAssertTrue(glance.exists)
            let trainFrame = train.frame
            let glanceFrame = glance.frame
            captureLocationGlance(in: app, context: captureContext.isEmpty ? "Largest text station-motion train without map panning" : "\(captureContext) station-motion train without map panning")
            XCTAssertFalse(trainFrame.intersects(glanceFrame), "The location glance must leave the fixture train visible without moving the map")
        }
        if !closeZoom {
            captureLocationGlance(in: app, context: "Ordinary portrait station-motion train without map panning")
            XCTAssertFalse(train.frame.intersects(app.scrollViews.firstMatch.frame))
        }
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            attachment.name = captureContext.isEmpty ? name : "\(captureContext): \(name)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        capture("Station observation before update")
        let advance = app.buttons["advanceMotionFixture"]
        let ready = NSPredicate(format: "value == %@ AND enabled == true", "0")
        expectation(for: ready, evaluatedWith: advance)
        waitForExpectations(timeout: 8)
        func step(to stage: Int) {
            advance.tap()
            let held = NSPredicate(format: "value == %@", String(stage))
            expectation(for: held, evaluatedWith: advance)
            waitForExpectations(timeout: 8)
        }
        step(to: 1) // New generation anchors entry; station remains unchanged.
        step(to: 2) // Adjacent station report starts the production transition.
        let uncertain = NSPredicate(format: "value CONTAINS %@", "Current position is uncertain")
        expectation(for: uncertain, evaluatedWith: train)
        waitForExpectations(timeout: 25)
        XCTAssertEqual(train.value as? String, !expanded && !largeText && closeZoom ? "Current position is uncertain"
            : "Travel direction is unavailable. Current position is uncertain")
        step(to: 3)
        let start = train.frame
        capture("Estimated position caption at reconciliation start")
        step(to: 4)
        // Sample stage 4 immediately. A single accessibility query can
        // consume the remaining budget after XCTest's initial polling delay.
        let deadline = ProcessInfo.processInfo.systemUptime + 8
        var samples: [String] = []
        let moved = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let requested = ProcessInfo.processInfo.systemUptime
                guard requested < deadline else { return false }
                // Reuse the map snapshot path so a live firstMatch lookup
                // cannot spend the entire observation window resolving a frame.
                guard let snapshot = self.geometrySnapshot(in: app, observations: &samples) else { return false }
                let matches = snapshot.descendants.filter { $0.label == "Route 1 train. Estimated position." }
                guard matches.count == 1, let frame = matches.first?.frame,
                      frame.midX.isFinite, frame.midY.isFinite, frame.width.isFinite, frame.height.isFinite,
                      frame.width > 0, frame.height > 0 else {
                    samples.append("Stage 4 Route 1 frames=\(matches.map(\.frame))")
                    return false
                }
                let completed = ProcessInfo.processInfo.systemUptime
                let delta = hypot(frame.midX - start.midX, frame.midY - start.midY)
                samples.append("query=\(completed - requested)s delta=\(delta)pt remaining=\(deadline - completed)s")
                return completed <= deadline && delta > 0.5
            }
        }
        let observed = waitForMapObservation(moved, in: app, deadline: deadline)
        XCTAssertTrue(observed, "Station reconciliation stage 4 expanded=\(expanded) largeText=\(largeText): \(samples)")
        let middle = train.frame
        capture("Estimated position caption during route reconciliation")
        XCTAssertGreaterThan(hypot(middle.midX - start.midX, middle.midY - start.midY), 0.5)
        step(to: 5)
        let settled = NSPredicate(format: "NOT (value CONTAINS %@)", "Current position is uncertain")
        expectation(for: settled, evaluatedWith: train)
        waitForExpectations(timeout: 8)
        capture("Observed station reconciliation settled")
        XCTAssertTrue((train.value as? String ?? "").contains("Travel direction is unavailable"))
    }

    @MainActor
    private func waitForAccessibilityLandscapeMotionLayout(in app: XCUIApplication) {
        // Accessibility sizes retain the compact toolbar in a landscape window.
        let ready = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let window = app.windows.firstMatch
                let matches = ["searchButton", "nearbyButton", "moreButton"].map { app.buttons.matching(identifier: $0) }
                guard window.exists, matches.allSatisfy({ $0.count == 1 }) else { return false }
                let controls = matches.map { $0.element(boundBy: 0) }
                guard controls.allSatisfy(\.exists) else { return false }
                let bounds = window.frame
                let frames = controls.map(\.frame)
                guard !bounds.isNull, !bounds.isInfinite, bounds.width > bounds.height, bounds.height > 0,
                      frames.allSatisfy({ !$0.isNull && !$0.isInfinite && $0.width > 0 && $0.height > 0 && bounds.contains($0) }),
                      frames[0].midX < bounds.midX,
                      frames[1].midX > bounds.midX,
                      frames[2].midX > frames[1].midX
                else { return false }
                return controls.allSatisfy(\.isHittable)
            }
        }
        expectation(for: ready, evaluatedWith: app)
        waitForExpectations(timeout: 20)
    }

    @MainActor
    private func checkFrozenStationObservationReconciliation() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-station-motion", "--ui-test-motion-clock", "--ui-test-motion-vehicle-stale"]
        defer {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
        }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 15))
        activatePermissionPrompt(in: app)
        let train = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Route 1 train. Estimated position.")).firstMatch
        XCTAssertTrue(train.waitForExistence(timeout: 10))
        let advance = app.buttons["advanceMotionFixture"]
        expectation(for: NSPredicate(format: "value == %@ AND enabled == true", "0"), evaluatedWith: advance)
        waitForExpectations(timeout: 8)
        func step(to stage: Int) {
            advance.tap()
            expectation(for: NSPredicate(format: "value == %@", String(stage)), evaluatedWith: advance)
            waitForExpectations(timeout: 8)
        }
        captureLocationGlance(in: app, context: "Vehicle-freeze fixture before correction")
        step(to: 1)
        step(to: 2)
        expectation(for: NSPredicate(format: "value CONTAINS %@", "Current position is uncertain"), evaluatedWith: train)
        waitForExpectations(timeout: 25)
        step(to: 3) // Vehicle age89, one second into the correction.
        let start = train.frame
        captureLocationGlance(in: app, context: "Vehicle-freeze fixture before the90-second cap")
        step(to: 4) // Vehicle age90.5, normal movement cap selects logical18.
        let frozenValue = "Travel direction is unavailable. Current position is uncertain. Position report is over 90 seconds old"
        expectation(for: NSPredicate(format: "value == %@", frozenValue), evaluatedWith: train)
        waitForExpectations(timeout: 8)
        let frozen = train.frame
        XCTAssertGreaterThan(hypot(frozen.midX - start.midX, frozen.midY - start.midY), 0.5)
        captureLocationGlance(in: app, context: "Vehicle-freeze fixture at the90-second cap")
        step(to: 5) // Vehicle age92, still the same capped coordinate.
        expectation(for: NSPredicate(format: "value == %@", frozenValue), evaluatedWith: train)
        waitForExpectations(timeout: 8)
        let later = train.frame
        XCTAssertLessThanOrEqual(hypot(later.midX - frozen.midX, later.midY - frozen.midY), 0.5)
        captureLocationGlance(in: app, context: "Vehicle-freeze fixture stays frozen and uncertain")
        step(to: 6) // Snapshot age64: the existing60-second deadline removes it.
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: train)
        waitForExpectations(timeout: 8)
        XCTAssertTrue(nativeMap(in: app).exists, "An absent map must not supply an expired-marker pass")
        captureLocationGlance(in: app, context: "Vehicle-freeze fixture expires normally")
    }

    @MainActor
    func testDoneClearsActivePlaceRouteInOneTap() {
        let app = launchForMoreMenu(arguments: ["--ui-test-route-geometry"])
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Madison\n")
        let result = app.buttons["placeResult-fixture-550-madison"]
        XCTAssertTrue(result.waitForExistence(timeout: 10)); result.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10)); origin.tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("Wall\n")
        let station = app.buttons["stationChoice-419"]
        revealPlaceElement(station, in: app.collectionViews.firstMatch); station.tap()
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value ENDSWITH %@",
                                     "550 Madison Avenue", "Wall St", "[trip lines]"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let done = app.buttons["Done"]
        XCTAssertTrue(done.isHittable)
        done.tap()

        XCTAssertTrue(waitForCompactMoreAfterDone(in: app))
        expectation(for: NSPredicate(format: "exists == true AND value == %@", "[no trip lines]"), evaluatedWith: map)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(origin.exists)
        for id in ["collapseRoutePanel", "restoreRoutePanel", "clearMapRoute"] {
            XCTAssertFalse(app.buttons[id].exists, id)
        }
        for id in ["searchButton", "nearbyButton", "moreButton"] {
            XCTAssertTrue(app.buttons[id].isHittable, id)
        }
    }

    @MainActor
    func testPlaceRouteCanCollapseRestoreAndClear() {
        checkPlaceRouteCollapse(accessibilityText: false)
    }

    @MainActor
    func testPlaceRouteCollapseAtLargestText() {
        checkPlaceRouteCollapse(accessibilityText: true)
    }

    @MainActor
    private func dragRouteSheet(in app: XCUIApplication, to heightFraction: CGFloat) {
        let grabber = app.buttons["Sheet Grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        // A swipe confined to the tiny grabber is too short to resize a sheet.
        let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: heightFraction))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    @MainActor
    private func checkPlaceRouteCollapse(accessibilityText: Bool) {
        let app = launchForMoreMenu(accessibilityText: accessibilityText)
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Madison\n")
        let result = app.buttons["placeResult-fixture-550-madison"]
        XCTAssertTrue(result.waitForExistence(timeout: 10)); result.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10)); origin.tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("Wall\n")
        let station = app.buttons["stationChoice-419"]
        revealPlaceElement(station, in: app.collectionViews.firstMatch); station.tap()
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "550 Madison Avenue", "Wall St"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let route = map.value as? String
        let restore = app.buttons["restoreRoutePanel"]
        let clear = app.buttons["clearMapRoute"]
        if accessibilityText {
            app.buttons["collapseRoutePanel"].tap()
        } else {
            let grabber = app.buttons["Sheet Grabber"]
            XCTAssertTrue(grabber.waitForExistence(timeout: 5))
            // Endpoint search can leave the sheet at its large detent.
            // Exercise the actual medium-to-small gesture from a known state.
            if grabber.value as? String == "Full screen" {
                grabber.swipeDown()
            }
            print("Route gesture starting detent: \(grabber.value ?? "unknown")")
            let beforeDrag = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            beforeDrag.name = "Route sheet immediately before collapse gesture"
            beforeDrag.lifetime = .keepAlways; add(beforeDrag)
            dragRouteSheet(in: app, to: 0.94)
        }
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "Dragging down collapses instead of canceling the trip")
        XCTAssertEqual(map.value as? String, route)
        XCTAssertFalse(origin.isHittable, "Collapsed steps must not accept interaction")
        let grabber = app.buttons["Sheet Grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        for identifier in ["searchButton", "nearbyButton", "moreButton"] {
            let control = app.buttons[identifier]
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            XCTAssertTrue(control.isHittable, identifier)
            XCTAssertLessThan(control.frame.maxY, grabber.frame.minY, identifier)
        }
        XCTAssertFalse(restore.frame.intersects(clear.frame))
        XCTAssertGreaterThanOrEqual(clear.frame.width, 44)
        XCTAssertGreaterThanOrEqual(restore.frame.height, 44)
        XCTAssertGreaterThanOrEqual(clear.frame.height, 44)
        XCTAssertTrue(clear.isHittable)
        let collapsed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        collapsed.name = accessibilityText ? "Collapsed place route at largest text" : "Place route retained after dragging down"
        collapsed.lifetime = .keepAlways; add(collapsed)
        if accessibilityText {
            restore.tap()
        } else {
            dragRouteSheet(in: app, to: 0.4)
        }
        XCTAssertTrue(origin.waitForExistence(timeout: 5))
        XCTAssertTrue(origin.label.contains("Wall St"))
        XCTAssertTrue(app.buttons["placeDestinationPicker"].label.contains("550 Madison Avenue"))
        XCTAssertEqual(map.value as? String, route)
        app.buttons["collapseRoutePanel"].tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 5))
        app.buttons["collapseRoutePanel"].tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        if !accessibilityText {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true, readyControl: "placeOriginPicker")
            XCTAssertTrue(origin.label.contains("Wall St"))
            XCTAssertEqual(map.value as? String, route)
            let expandedRoute = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            expandedRoute.name = "Retained route in expanded inspector"
            expandedRoute.lifetime = .keepAlways
            add(expandedRoute)
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(restore.waitForExistence(timeout: 10))
            XCTAssertEqual(map.value as? String, route)
            XCUIDevice.shared.press(.home)
            app.activate()
            XCTAssertTrue(restore.waitForExistence(timeout: 10))
            // The restore control returns before foreground routing finishes.
            guard let expectedRoute = route else { return XCTFail("Missing original route") }
            expectation(for: NSPredicate(format: "value == %@", expectedRoute), evaluatedWith: map)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(map.value as? String, route)
        }
        // Exercise the transparent part of the plain X label.
        clear.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        XCTAssertFalse(clear.exists)
        XCTAssertFalse((map.value as? String ?? "").contains("550 Madison Avenue"))
        let canceled = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        canceled.name = accessibilityText ? "Cleared collapsed route at largest text" : "Collapsed route canceled independently"
        canceled.lifetime = .keepAlways; add(canceled)
    }

    @MainActor
    func testStationRouteCanRestoreStepsAfterShowingMap() {
        checkStationRoutePresentation(fromSearch: false)
    }

    @MainActor
    func testStationRouteBackDoesNotReplayAfterLayoutChanges() {
        checkStationRoutePresentation(fromSearch: true)
    }

    @MainActor
    func testLineRouteBackThenNewStationClearsOldTrip() {
        checkStationRoutePresentation(fromSearch: false, fromLines: true)
    }

    @MainActor
    private func checkStationRoutePresentation(fromSearch: Bool, fromLines: Bool = false) {
        let app = launchForMoreMenu(arguments: ["--ui-test-noguchi"])
        defer { XCUIDevice.shared.orientation = .portrait }
        let fromBrowser = fromSearch || fromLines
        if fromLines {
            app.buttons["moreButton"].tap(); app.buttons["linesButton"].tap()
            let line = app.buttons["line-N"]
            XCTAssertTrue(line.waitForExistence(timeout: 10)); line.tap()
            let broadway = app.buttons["lineStation-R05"]
            revealPlaceElement(broadway, in: app.collectionViews["lineStationList"]); broadway.tap()
            XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
            app.buttons["directionsHere"].tap()
        } else if fromSearch {
            app.buttons["searchButton"].tap()
            let field = app.searchFields[unifiedSearchPrompt]
            guard focusSearchField(field, in: app) else { return }
            field.typeText("Broadway\n")
            selectSearchResult("R05", query: "Broadway", in: app)
            app.buttons["directionsHere"].tap()
        } else {
            app.buttons["moreButton"].tap(); moreAction(.directions, in: app)?.tap()
        }
        let endpoints = fromBrowser ? [("originPicker", "Wall", "419")] : [("originPicker", "Wall", "419"), ("destinationPicker", "Broadway", "R05")]
        for (picker, query, id) in endpoints {
            let button = app.buttons[picker]
            XCTAssertTrue(button.waitForExistence(timeout: 10)); button.tap()
            let field = app.searchFields["Search subway stations"]
            guard focusSearchField(field, in: app) else { return }
            field.typeText(query + "\n"); selectStationResult(id, query: query, in: app)
        }
        let plan = app.buttons["tripPlan-4:N:419>629|N:N:R11>R05"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10)); plan.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        app.buttons["showStationRouteOnMap"].tap()
        let restore = app.buttons["restoreRoutePanel"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        let map = nativeMap(in: app)
        let interchange = "Change to N/W at Lexington Av/59 St"
        XCTAssertTrue((map.value as? String ?? "").contains(interchange))
        let collapsed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        collapsed.name = "Collapsed station itinerary retains named transfer"
        collapsed.lifetime = .keepAlways; add(collapsed)
        restore.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        XCTAssertTrue((map.value as? String ?? "").contains(interchange))
        app.navigationBars["Trip details"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "originPicker")
        XCTAssertFalse(app.navigationBars["Trip details"].isHittable, "Back to route choices must not replay steps on widening")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 10))
        if fromBrowser {
            app.navigationBars["Directions"].buttons.firstMatch.tap()
            XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true, readyControl: "directionsHere")
            XCTAssertFalse(app.buttons["originPicker"].isHittable, "Back to station details must not reopen Directions")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 10))
            app.navigationBars["Broadway"].buttons.firstMatch.tap()
            if fromLines {
                let next = app.buttons["lineStation-R09"]
                revealPlaceElement(next, in: app.collectionViews["lineStationList"]); next.tap()
                XCTAssertTrue(app.navigationBars["Queensboro Plaza"].waitForExistence(timeout: 5))
            } else {
                let field = app.searchFields[unifiedSearchPrompt]
                guard focusSearchField(field, in: app) else { return }
                let clear = field.buttons["Clear text"]
                if clear.exists {
                    clear.tap()
                }
                field.typeText("Wall\n")
                selectSearchResult("419", query: "Wall", in: app)
                XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
            }
            expectation(for: NSPredicate(format: "NOT value CONTAINS %@", interchange), evaluatedWith: map)
            waitForExpectations(timeout: 10)
            let stationCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            stationCapture.name = fromLines ? "New Lines station with native Done control" : "New Search station with native Done control"
            stationCapture.lifetime = .keepAlways; add(stationCapture)
            // Done can clear a selected route. Dismiss interactively instead,
            // exposing the map without invoking that potentially mutating action.
            let grabber = app.buttons["Sheet Grabber"]
            XCTAssertTrue(grabber.waitForExistence(timeout: 5))
            let start = grabber.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
            guard grabber.waitForNonExistence(timeout: 5) else {
                XCTFail("Native station sheet must dismiss before checking the exposed map")
                return
            }
            expectation(for: NSPredicate(format: "NOT value CONTAINS %@", interchange), evaluatedWith: map)
            waitForExpectations(timeout: 10)
            assertStationEndpointsCleared(["Board at Wall St", interchange, "Arrive at Broadway"], in: app)
            let focused = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            focused.name = fromLines ? "Explicit new Lines station clears trip and focuses Queensboro Plaza" : "Explicit new Search station clears trip and focuses Wall St"
            focused.lifetime = .keepAlways; add(focused)
            return
        }
        revealPlaceElement(plan, in: app.collectionViews["directionsList"])
        plan.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        app.buttons["showStationRouteOnMap"].tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "showStationRouteOnMap")
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        XCTAssertTrue((map.value as? String ?? "").contains(interchange))
        app.buttons["clearMapRoute"].tap()
        XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
        XCTAssertFalse((map.value as? String ?? "").contains(interchange))
        app.buttons["moreButton"].tap(); moreAction(.directions, in: app)?.tap()
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["originPicker"].label.contains("Wall St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Broadway"))
    }

    @MainActor
    func testAdvisoryRouteBulletsPreserveDisclosureAndText() {
        checkAdvisoryRouteBullets(accessibilityText: false)
    }

    @MainActor
    func testAdvisoryRouteBulletsAtLargestText() {
        checkAdvisoryRouteBullets(accessibilityText: true)
    }

    @MainActor
    private func checkAdvisoryRouteBullets(accessibilityText: Bool) {
        let app = launchForMoreMenu(accessibilityText: accessibilityText, arguments: ["--ui-test-route-bullets"])
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        let list = app.collectionViews["systemAlertsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let advisory = list.buttons["serviceAlert-fixture-wall"]
        revealPlaceElement(advisory, in: list)
        XCTAssertTrue(advisory.label.contains("Fixture advisory for Route 2 Route 3, Route F, and Route Franklin Avenue Shuttle"))
        XCTAssertTrue(advisory.label.contains("UNKNOWN-LONG-ROUTE"))
        XCTAssertTrue(advisory.label.contains("42 Street Shuttle"))
        let collapsed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        collapsed.name = accessibilityText ? "Route bullets at largest text" : "Route bullets and literal unknown route"
        collapsed.lifetime = .keepAlways
        add(collapsed)
        advisory.tap()
        let body = list.staticTexts.matching(NSPredicate(format: "label == %@", "Take Route 1 or Route 6 Express. Route Franklin Avenue Shuttle, Route 42 Street Shuttle, and Route Rockaway Park Shuttle retain their names. Keep [AX] and [planned] literal.")).firstMatch
        revealPlaceElement(body, in: list)
        XCTAssertTrue(body.waitForExistence(timeout: 5))
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = accessibilityText ? "Inline advisory bullets at largest text" : "Inline advisory bullets in native text"
        expanded.lifetime = .keepAlways
        add(expanded)
        if accessibilityText {
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -150)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            let tail = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            tail.name = "Literal advisory text after inline bullets at largest text"
            tail.lifetime = .keepAlways
            add(tail)
        }
        if !accessibilityText {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
            // The native disclosure begins closed in its new sidebar presentation.
            revealPlaceElement(advisory, in: list, downward: false)
            advisory.tap()
            revealPlaceElement(body, in: list)
            XCTAssertTrue(body.waitForExistence(timeout: 5))
            let wide = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            wide.name = "Expanded native advisory bullets"
            wide.lifetime = .keepAlways
            add(wide)
        }
        // Native disclosure headers may exceed the viewport at large text sizes.
        // Activate the visible portion below the pinned navigation bar rather
        // than asking XCTest for an offscreen header's center activation point.
        var activatedHeader = false
        for _ in 0 ..< 18 {
            let bounds = list.frame
            let top = max(bounds.minY, app.navigationBars["Service alerts"].frame.maxY)
            let content = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bounds.maxY - top))
            let header = advisory.frame
            let visibleHeader = header.intersection(content)
            if !visibleHeader.isNull, visibleHeader.width >= 44, visibleHeader.height >= 44 {
                let window = app.windows.firstMatch
                window.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: visibleHeader.midX - window.frame.minX, dy: visibleHeader.midY - window.frame.minY)).tap()
                activatedHeader = true
                break
            }
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: header.maxY <= top ? 150 : -150)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(activatedHeader, "The disclosure header must be visible before it can be closed")
        XCTAssertTrue(body.waitForNonExistence(timeout: 5), "Native disclosure must still collapse the advisory")
        let closed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        closed.name = accessibilityText ? "Closed advisory at largest text" : "Closed advisory in expanded controls"
        closed.lifetime = .keepAlways
        add(closed)
    }

    @MainActor
    private func arrivalFeedUpdate(in app: XCUIApplication) -> String {
        app.buttons["moreButton"].tap()
        moreAction(.arrivalStatus, in: app)?.tap()
        let alert = app.alerts["Arrival status"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        let text = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Feed updated")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5))
        let report = text.label
        alert.buttons["OK"].tap()
        return report
    }

    @MainActor
    private func observeThreeMinuteArrival(_ row: XCUIElement, renewLocation: Bool = false) {
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        let start = Date()
        var samples: [String] = []
        var observations: [String] = []
        var lastLocationUpdate = start
        let observed = NSPredicate { _, _ in MainActor.assumeIsolated {
            if renewLocation, Date().timeIntervalSince(lastLocationUpdate) >= 10 {
                XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7076, longitude: -74.0113))
                lastLocationUpdate = Date()
            }
            // Resolve presence and label together across feed and location refreshes (#341).
            let requested = Date()
            do {
                let snapshot = try row.snapshot()
                samples.append(snapshot.label)
                observations.append("\(requested.timeIntervalSince(start))s to \(Date().timeIntervalSince(start))s "
                    + "\(snapshot.identifier) \(snapshot.frame) label=\(snapshot.label.debugDescription)")
            } catch {
                samples.append("Arrival row missing")
                observations.append("\(requested.timeIntervalSince(start))s to \(Date().timeIntervalSince(start))s snapshot failed: \(error)")
            }
            return Date().timeIntervalSince(start) >= 26
        } }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: observed, object: row)], timeout: 35), .completed)
        let record = XCTAttachment(string: observations.joined(separator: "\n"))
        record.name = "Wall St northbound 4 countdown samples over fixture refreshes"
        record.lifetime = .keepAlways
        add(record)
        XCTAssertGreaterThan(samples.count, 3)
        XCTAssertTrue(samples.allSatisfy { $0.contains("3 min") && !$0.contains("4 min") },
                      "Each fresh fixture prediction is exactly three minutes away: \(samples)")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Wall St prediction after repeated feed refreshes"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testStationCountdownUsesTimeOfRefreshedPrediction() {
        let app = launchForMoreMenu()
        let initial = arrivalFeedUpdate(in: app)
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        let row = app.collectionViews["stationArrivalsList"].buttons["arrivalRow-ui-fixture-4-n:419:N"]
        observeThreeMinuteArrival(row)
        app.buttons["Done"].tap()
        XCTAssertNotEqual(arrivalFeedUpdate(in: app), initial, "The observation must span actual feed refreshes")
    }

    @MainActor
    func testNearbyAndGlanceCountdownUseTimeOfRefreshedPrediction() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7076, longitude: -74.0113))
        defer {
            XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        grantFreshMapLocation(in: app)
        let initial = arrivalFeedUpdate(in: app)
        // Permission/status interactions can outlast the initial simulated fix.
        // Seed a fresh measurement and use the normal one-shot request before
        // starting the unchanged countdown window, then restore the map glance.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7076, longitude: -74.0113))
        app.buttons["nearbyButton"].tap()
        app.buttons["Done"].tap()
        let glance = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "glance-419:")).firstMatch
        observeThreeMinuteArrival(glance, renewLocation: true)
        XCTAssertNotEqual(arrivalFeedUpdate(in: app), initial)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7076, longitude: -74.0113))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        app.buttons["nearbyButton"].tap()
        let beforeNearby = arrivalFeedUpdate(in: app)
        // Refresh the same input/request precondition after the status alert;
        // keep Nearby visible throughout the actual observation window.
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7076, longitude: -74.0113))
        app.buttons["nearbyButton"].tap()
        let row = app.collectionViews["stationList"].buttons["arrivalRow-ui-fixture-4-n:419:N"]
        observeThreeMinuteArrival(row, renewLocation: true)
        XCTAssertNotEqual(arrivalFeedUpdate(in: app), beforeNearby)
    }

    @MainActor
    func testTemporalTrainMovesRelativeToReferenceAndResumesAfterBackground() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-temporal-motion"]
        guard let lifecycle = lifecycleProbe(for: app) else { return }
        defer { lifecycle.close() }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        let map = nativeMap(in: app)
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        map.pinch(withScale: 2, velocity: 1)

        func observeMovement(_ visit: String) {
            var observations = ["phase=\(visit)"]
            var baseline: (train: CGRect, reference: CGRect)?
            let readyDeadline = ProcessInfo.processInfo.systemUptime + 10
            let markersReady = NSPredicate { _, _ in MainActor.assumeIsolated {
                guard ProcessInfo.processInfo.systemUptime <= readyDeadline,
                      let frames = self.temporalTrainFrames(in: app, phase: visit, observations: &observations)
                else { return false }
                baseline = frames
                return ProcessInfo.processInfo.systemUptime <= readyDeadline
            } }
            let foundMarkers = waitForMapObservation(markersReady, in: app, deadline: readyDeadline)
            XCTAssertTrue(foundMarkers, "Both unique temporal train markers must be available — \(visit)")
            guard let baseline else {
                recordGeometryObservations(observations, context: "Temporal train movement — \(visit)")
                recordGeometryFailure(in: app, context: "Temporal train movement — \(visit)")
                return
            }
            let start = baseline.train
            let fixed = baseline.reference
            XCTAssertGreaterThan(start.width, 0)
            XCTAssertGreaterThan(fixed.width, 0)
            let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            before.name = "Temporal train before movement — \(visit)"
            before.lifetime = .keepAlways
            add(before)
            let deadline = ProcessInfo.processInfo.systemUptime + 16
            let moves = NSPredicate { _, _ in MainActor.assumeIsolated {
                guard ProcessInfo.processInfo.systemUptime <= deadline,
                      let frames = self.temporalTrainFrames(in: app, phase: visit, observations: &observations)
                else { return false }
                let trainDelta = hypot(frames.train.midX - start.midX, frames.train.midY - start.midY)
                let referenceDelta = hypot(frames.reference.midX - fixed.midX, frames.reference.midY - fixed.midY)
                let end = ProcessInfo.processInfo.systemUptime
                observations.append("phase=\(visit), trainDelta=\(trainDelta), referenceDelta=\(referenceDelta), end=\(end), deadline=\(deadline)")
                return end <= deadline && trainDelta > 1 && referenceDelta < 0.5
            } }
            let moved = waitForMapObservation(moves, in: app, deadline: deadline)
            XCTAssertTrue(moved, "Route 1 must move relative to the stationary Route 4 reference — \(visit)")
            recordGeometryObservations(observations, context: "Temporal train movement — \(visit)")
            if !moved {
                recordGeometryFailure(in: app, context: "Temporal train movement — \(visit)")
            }
            let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            after.name = "Temporal train advanced against fixed reference — \(visit)"
            after.lifetime = .keepAlways
            add(after)
        }

        observeMovement("initial foreground")
        enterBackground(in: app, probe: lifecycle)
        app.activate()
        observeMovement("foreground reentry")
    }

    @MainActor
    func testTemporalStaleEvidenceRemovesTrainDespiteRepeatedRequests() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-temporal-motion", "--ui-test-temporal-motion-stale"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        let map = nativeMap(in: app)
        XCTAssertTrue(map.waitForExistence(timeout: 10))
        let train = map.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Route 1 train. Estimated position.")).firstMatch
        let reference = map.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Route 4 train. Estimated position.")).firstMatch
        XCTAssertTrue(train.waitForExistence(timeout: 10))
        XCTAssertTrue(reference.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: train)
        waitForExpectations(timeout: 65)
        XCTAssertTrue(map.exists)
        XCTAssertFalse(reference.exists)
        let expired = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expired.name = "Expired temporal source removes train markers despite repeated requests"
        expired.lifetime = .keepAlways
        add(expired)
    }

    @MainActor
    func testFreshMapOffersLocationAcrossOrientationsAtLargestText() {
        checkFreshMapLocationChoice(accessibilityText: true)
    }

    @MainActor
    func testFreshMapOffersLocationInCompactAndExpandedLayouts() {
        checkFreshMapLocationChoice(accessibilityText: false)
    }

    @MainActor
    private func checkFreshMapLocationChoice(accessibilityText: Bool) {
        let app = XCUIApplication()
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        defer {
            app.terminate()
            XCUIDevice.shared.orientation = .portrait
        }
        app.launchArguments = ["--ui-test-fixture"]
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        let consent = app.buttons["glanceUseLocation"]
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for landscape in [false, true] {
            if landscape { XCUIDevice.shared.orientation = .landscapeLeft }
            if accessibilityText {
                // MapShell keeps the compact toolbar at accessibility sizes in both orientations.
                let oriented = NSPredicate { _, _ in MainActor.assumeIsolated {
                    let frame = app.windows.firstMatch.frame
                    return !frame.isEmpty && (frame.width > frame.height) == landscape && consent.isHittable
                } }
                expectation(for: oriented, evaluatedWith: app)
                waitForExpectations(timeout: 20)
            } else {
                waitForLayout(in: app, expanded: landscape, readyControl: "moreButton")
            }
            XCTAssertTrue(consent.waitForExistence(timeout: 10))
            XCTAssertFalse(system.alerts.firstMatch.exists)
            XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
            XCTAssertTrue(nativeMap(in: app).exists)
            XCTAssertTrue(app.buttons["searchButton"].isHittable)
            XCTAssertTrue(consent.isHittable)
            let visible = consent.frame.intersection(app.windows.firstMatch.frame)
            XCTAssertGreaterThanOrEqual(visible.width, 44)
            XCTAssertGreaterThanOrEqual(visible.height, 44)
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            let orientation = landscape ? "landscape" : "portrait"
            capture.name = "Location choice " + orientation + (accessibilityText ? " largest text" : " default text")
            capture.lifetime = .keepAlways
            add(capture)

            if !landscape && !accessibilityText {
                app.buttons["moreButton"].tap()
                app.buttons["settingsButton"].tap()
                XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 10))
                let guidance = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "On the map, tap “Use my location”")).firstMatch
                XCTAssertTrue(guidance.waitForExistence(timeout: 5))
                XCTAssertFalse(app.descendants(matching: .any)["settingsOpenSystemSettings"].exists)
                XCTAssertFalse(system.alerts.firstMatch.exists)
                let settingsCapture = XCTAttachment(screenshot: app.screenshot())
                settingsCapture.name = "Settings before location consent"
                settingsCapture.lifetime = .keepAlways
                add(settingsCapture)
                app.buttons["Done"].tap()
                XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 5))
                XCTAssertTrue(consent.waitForExistence(timeout: 10))
            }

            if !landscape {
                // A rider may look up a station without making a location decision.
                app.buttons["searchButton"].tap()
                XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
                let field = app.searchFields[unifiedSearchPrompt]
                guard focusSearchField(field, in: app) else { return }
                field.typeText("Wall\n")
                XCTAssertTrue(app.buttons["station-419"].waitForExistence(timeout: 10))
                XCTAssertFalse(system.alerts.firstMatch.exists)
                // Active native search replaces the sheet toolbar with Close.
                let closeSearch = app.navigationBars["Search"].buttons["Close"]
                if closeSearch.exists {
                    closeSearch.tap()
                }
                let done = app.buttons["Done"]
                XCTAssertTrue(done.waitForExistence(timeout: 5))
                done.tap()
                XCTAssertTrue(app.navigationBars["Search"].waitForNonExistence(timeout: 5))
                XCTAssertTrue(consent.waitForExistence(timeout: 10))
                XCTAssertFalse(system.alerts.firstMatch.exists)
            }
        }
        consent.tap()
        let deny = system.alerts.buttons["Don’t Allow"]
        XCTAssertTrue(deny.waitForExistence(timeout: 10))
        XCTAssertTrue(deny.wait(for: \.isHittable, toEqual: true, timeout: 10))
        deny.tap()
        XCTAssertTrue(deny.waitForNonExistence(timeout: 10))
        let denied = accessibilityText ? app.buttons["glanceLocationOptions"] : app.staticTexts["Location access is off"].firstMatch
        XCTAssertTrue(denied.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists, "Denial must leave the map open")
        XCTAssertFalse(consent.exists)
        let search = app.buttons["searchButton"]
        XCTAssertTrue(search.isHittable)
        search.tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields[unifiedSearchPrompt].waitForExistence(timeout: 5))
        XCTAssertFalse(system.alerts.firstMatch.exists)

        // Keep the real denial across a cold launch without resetting authorization.
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(denied.waitForExistence(timeout: 10))
        XCTAssertFalse(system.alerts.firstMatch.exists)
        XCTAssertFalse(consent.exists)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertTrue(nativeMap(in: app).exists)
        XCTAssertTrue(search.isHittable)
    }

    @MainActor
    private func launchStaleTimesSquareGlance() -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        app.launchArguments = ["--ui-test-fixture", "--ui-test-stale-arrivals"]
        app.launch()
        grantFreshMapLocation(in: app)
        let station = app.buttons["glance-127:D82233"]
        XCTAssertTrue(station.waitForExistence(timeout: 30))
        return app
    }

    @MainActor
    func testStaleGlanceOpensStationAndRecoversWithoutChangingStation() {
        defer { XCUIDevice.shared.location = nil }
        let app = launchStaleTimesSquareGlance()
        XCTAssertTrue(app.buttons["glanceRetryArrivals"].waitForExistence(timeout: 10))
        app.buttons["glance-127:D82233"].tap()
        let list = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertEqual(list.value as? String, "127")
        let retry = list.buttons["stationRetryArrivals"]
        let arrival = list.buttons["arrivalRow-ui-fixture-1-n:127:N"].firstMatch
        let south = list.buttons["arrivalRow-ui-fixture-1-s:127:S"].firstMatch
        for _ in 0..<4 {
            if retry.exists && retry.isHittable { break }
            list.swipeUp()
        }
        XCTAssertFalse(arrival.exists)
        XCTAssertFalse(south.exists)
        XCTAssertTrue(retry.isHittable)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "Times Square station before arrival retry"
        before.lifetime = .keepAlways
        add(before)
        retry.tap()
        XCTAssertTrue(retry.waitForNonExistence(timeout: 10))
        // Retry disappears while the request is in flight. A downward swipe
        // during that interval can dismiss the compact station sheet.
        guard arrival.waitForExistence(timeout: 15), south.waitForExistence(timeout: 5) else {
            return XCTFail("Retry must restore both Times Square directions")
        }
        for prediction in [arrival, south] {
            XCTAssertTrue(prediction.isHittable)
            XCTAssertTrue(list.frame.contains(prediction.frame))
            XCTAssertTrue(prediction.label.contains("Predicted in"), prediction.label)
        }
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(list.value as? String, "127")
        let after = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        after.name = "Times Square station after arrival retry"
        after.lifetime = .keepAlways
        add(after)
    }

    @MainActor
    func testStaleGlanceKeepsStationAndRetryWithoutSpeakingExpiredTimes() {
        defer { XCUIDevice.shared.location = nil }
        let app = launchStaleTimesSquareGlance()
        let station = app.buttons["glance-127:D82233"]
        let retry = app.buttons["glanceRetryArrivals"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.isHittable)
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        XCTAssertTrue(app.staticTexts["Arrival predictions are stale"].exists)
        let label = station.label
        XCTAssertTrue(label.contains("Times Sq-42 St"), label)
        for direction in ["Northbound", "Southbound"] {
            XCTAssertTrue(label.contains("\(direction), route 1, prediction unavailable"), label)
        }
        XCTAssertFalse(label.contains("predicted in"), label)
        XCTAssertFalse(label.contains("then in"), label)
        XCTAssertTrue(nativeMap(in: app).exists)
        captureLocationGlance(in: app, context: "Stale arrivals with station identity and Retry")
        retry.tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "then in"), evaluatedWith: station)
        waitForExpectations(timeout: 15)
        assertTimesSquarePredictions(station.label)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(app.staticTexts["Arrival predictions are stale"].exists)
        XCTAssertTrue(nativeMap(in: app).exists)
        captureLocationGlance(in: app, context: "Fresh Times Square arrivals after explicit Retry")
    }

    @MainActor
    func testMoreRefreshRestoresStaleTimesSquareGlance() {
        defer { XCUIDevice.shared.location = nil }
        let app = launchStaleTimesSquareGlance()
        let station = app.buttons["glance-127:D82233"]
        let retry = app.buttons["glanceRetryArrivals"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(station.label.contains("predicted in"))
        app.buttons["moreButton"].tap()
        moreAction(.arrivalStatus, in: app)?.tap()
        let status = app.alerts["Arrival status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let guidance = status.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@",
            "Arrival predictions are stale", "Refresh arrivals"
        )).firstMatch
        XCTAssertTrue(guidance.exists)
        XCTAssertFalse(status.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "45 minutes")).firstMatch.exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Times Square stale report in More arrival status"
        capture.lifetime = .keepAlways
        add(capture)
        status.buttons["OK"].tap()
        app.buttons["moreButton"].tap()
        let refresh = app.buttons["Refresh arrivals"]
        guard refresh.waitForExistence(timeout: 5), refresh.isHittable else {
            return XCTFail("More must offer Refresh arrivals while the feed is stale")
        }
        refresh.tap()
        expectation(for: NSPredicate(format: "label CONTAINS %@", "then in"), evaluatedWith: station)
        waitForExpectations(timeout: 15)
        assertTimesSquarePredictions(station.label)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(app.staticTexts["Arrival predictions are stale"].exists)
        XCTAssertTrue(nativeMap(in: app).exists)

        // Reopen the status alert so its snapshot reflects the recovered feed.
        let recovered = arrivalFeedUpdate(in: app)
        XCTAssertTrue(recovered.contains("Arrival feed connected"), recovered)
        XCTAssertTrue(recovered.contains("45 minutes"), recovered)
        XCTAssertFalse(recovered.contains("Refresh arrivals"), recovered)
    }

    @MainActor
    func testFourthTimesSquareGroupOpensStationAtLargestText() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture", "--ui-test-times-square-complex",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        grantFreshMapLocation(in: app)
        let shuttle = app.buttons["glance-127:7C858C"]
        XCTAssertTrue(shuttle.waitForExistence(timeout: 30))
        let shuttleLabel = shuttle.label
        for direction in ["Northbound", "Southbound"] {
            XCTAssertTrue(shuttleLabel.contains("\(direction), route 42 Street Shuttle, prediction unavailable"), shuttleLabel)
        }
        let broadway = app.buttons["glance-127:F6BC26"]
        guard broadway.waitForExistence(timeout: 30) else {
            return XCTFail("The fourth Times Square group must remain in the map glance")
        }
        let panel = app.scrollViews.containing(.button, identifier: "glance-127:F6BC26").firstMatch
        XCTAssertTrue(panel.exists)
        for _ in 0..<6 {
            if broadway.isHittable && broadway.frame.midY <= panel.frame.maxY { break }
            panel.swipeUp()
        }
        XCTAssertTrue(broadway.isHittable)
        XCTAssertGreaterThanOrEqual(broadway.frame.height, 44)
        let broadwayLabel = broadway.label
        XCTAssertTrue(broadwayLabel.contains("Northbound, routes N, Q, R, W, prediction unavailable"), broadwayLabel)
        XCTAssertTrue(broadwayLabel.contains("Southbound, route N, predicted in 7 minutes"), broadwayLabel)
        XCTAssertTrue(nativeMap(in: app).exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Times Square fourth group at accessibility XXXL"
        capture.lifetime = .keepAlways
        add(capture)
        broadway.tap()
        XCTAssertTrue(app.navigationBars["Times Sq-42 St"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["directionsHere"].exists)
    }

    @MainActor
    func testNearbyGlanceKeepsMapVisibleForGrantedLocation() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 15))
        let consent = app.buttons["glanceUseLocation"]
        XCTAssertTrue(consent.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertTrue(nativeMap(in: app).exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        XCTAssertTrue(consent.isHittable)
        XCTAssertGreaterThanOrEqual(consent.frame.height, 44)
        XCTAssertEqual(consent.label, "Use my location")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        waitForLayout(in: app, expanded: true)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        grantFreshMapLocation(in: app)
        let compactArrival = app.buttons["glance-127:D82233"]
        XCTAssertTrue(compactArrival.waitForExistence(timeout: 30))
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists, "Granting access must keep the expanded map open")
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false)
        XCTAssertTrue(compactArrival.waitForExistence(timeout: 10))
        XCTAssertTrue(compactArrival.label.localizedCaseInsensitiveContains("Northbound"))
        XCTAssertTrue(compactArrival.label.localizedCaseInsensitiveContains("Southbound"))
        XCTAssertGreaterThanOrEqual(compactArrival.frame.height, 44, "Compacting the directions must preserve the station tap target")
        XCTAssertGreaterThanOrEqual(compactArrival.frame.width, 44)
        XCTAssertLessThan(compactArrival.frame.width, 190, "The healthy launch card should use the compact column at default text size")
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists, "The glance panel should keep the map visible at startup")
        XCTAssertTrue(app.descendants(matching: .any)["userLocationDot"].exists)
        let mapCapture = XCTAttachment(screenshot: app.screenshot())
        mapCapture.name = "Location dot and compact nearby glance"
        mapCapture.lifetime = .keepAlways
        add(mapCapture)
        XCTAssertFalse(consent.exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(compactArrival.waitForExistence(timeout: 30), "An existing grant must load arrivals without interaction")
        let restoredLabel = compactArrival.label
        assertTimesSquarePredictions(restoredLabel)
        XCTAssertTrue(restoredLabel.localizedCaseInsensitiveContains("Northbound"))
        XCTAssertTrue(restoredLabel.localizedCaseInsensitiveContains("Southbound"))
        XCTAssertTrue(compactArrival.isHittable)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        XCTAssertFalse(consent.exists)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        // Follow the same station and route group across rotation, even if
        // the order of the glance buttons changes in the wider layout.
        let restoredArrival = app.buttons[compactArrival.identifier]
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        XCTAssertTrue(restoredArrival.waitForExistence(timeout: 10))
        XCTAssertTrue(restoredArrival.isHittable)
        assertTimesSquarePredictions(restoredArrival.label)
        let wideGlance = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        wideGlance.name = "Expanded map with following train after relaunch"
        wideGlance.lifetime = .keepAlways
        add(wideGlance)
        XCTAssertTrue(restoredArrival.label.localizedCaseInsensitiveContains("Northbound"))
        XCTAssertTrue(restoredArrival.label.localizedCaseInsensitiveContains("Southbound"))
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertFalse(consent.exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false)
        XCTAssertTrue(restoredArrival.waitForExistence(timeout: 10))
        XCTAssertTrue(restoredArrival.isHittable)
        // Select a different station from the closest (Times Square) to prove
        // the compact sheet is driven by the specific glance row tapped.
        let penn = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "glance-128:")).firstMatch
        XCTAssertTrue(penn.waitForExistence(timeout: 10))
        penn.tap()
        XCTAssertTrue(app.navigationBars["34 St-Penn Station"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["directionsHere"].exists)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        let direct = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        direct.name = "Compact glance opens the selected Penn Station directly"
        direct.lifetime = .keepAlways
        add(direct)
        app.buttons["Done"].tap()
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        let station = app.buttons["station-127"]
        XCTAssertTrue(station.waitForExistence(timeout: 10), "Times Square should be nearby the simulated location")
        XCTAssertTrue(station.label.localizedCaseInsensitiveContains("straight line"), "A nearby station announces the approximate distance with its name")
        XCTAssertFalse(app.staticTexts["Arrival feed connected"].exists, "Healthy status must not displace nearby predictions")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Automatic nearby arrivals with granted location"
        capture.lifetime = .keepAlways
        add(capture)
        // A second tap can hit a station as the sheet moves. Expand with
        // one continuous drag and verify that Nearby still owns the list.
        let grabber = app.buttons["Sheet Grabber"]
        XCTAssertTrue(grabber.waitForExistence(timeout: 5))
        let initialDetent = grabber.value as? String
        if initialDetent == "Half screen" {
            dragRouteSheet(in: app, to: 0.12)
        }
        // Nearby has only medium and large. Hosted UIKit announces large as Expanded.
        // Sample immediately. A predicate wait can spend the first second scheduling
        // its initial query. Count only a completed observation inside the same budget.
        let detentDeadline = ProcessInfo.processInfo.systemUptime + 5
        var observedDetent: String?
        var expandedInTime = false
        while ProcessInfo.processInfo.systemUptime < detentDeadline {
            observedDetent = grabber.value as? String
            let remaining = detentDeadline - ProcessInfo.processInfo.systemUptime
            guard remaining >= 0 else { break }
            if observedDetent == "Expanded" || observedDetent == "Full screen" {
                expandedInTime = true
                break
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: min(0.1, remaining)))
        }
        XCTAssertTrue(expandedInTime,
                      "Nearby detent before=\(initialDetent ?? "unknown") after=\(observedDetent ?? "unknown")")
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].exists, "Expanding Nearby must not open a station")
        XCTAssertFalse(app.collectionViews["stationArrivalsList"].exists)
        // Scope live-row queries to the list; resolving labels across the map
        // also traverses hundreds of independently updating train annotations.
        let arrivalsList = app.collectionViews["stationList"]
        XCTAssertTrue(arrivalsList.waitForExistence(timeout: 5))
        let candidate = arrivalsList.buttons["arrivalRow-ui-fixture-1-n:127:N"]
        XCTAssertTrue(candidate.waitForExistence(timeout: 10), "Fixture arrivals must be available for disclosure coverage")
        let grouped = arrivalsList.buttons["arrivalRow-ui-fixture-1-n:127:N"]
        XCTAssertTrue(grouped.waitForExistence(timeout: 10))
        XCTAssertTrue(grouped.label.contains("Northbound"))
        XCTAssertTrue(grouped.label.contains("50 St"))
        let groupedOverview = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        groupedOverview.name = "Compact Nearby station groups before expanding arrival times"
        groupedOverview.lifetime = .keepAlways
        add(groupedOverview)
        XCTAssertTrue(grouped.label.contains("Predicted in 3 min"))
        XCTAssertTrue(grouped.label.contains("Predicted in 11 min"))
        XCTAssertFalse(arrivalsList.buttons["arrivalRow-ui-fixture-1-n-later:127:N"].exists,
                       "The later train shares its service row instead of repeating direction and destination")
        let arrivalID = candidate.identifier
        let arrival = arrivalsList.buttons[arrivalID]
        let usable = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                guard arrival.exists else { return false }
                let frame = arrival.frame
                return frame.width > 0 && frame.height > 0 && app.frame.contains(frame) && arrival.isHittable
            }
        }
        expectation(for: usable, evaluatedWith: arrival)
        waitForExpectations(timeout: 20)
        XCTAssertGreaterThanOrEqual(arrival.frame.height, 44)
        arrival.tap()
        XCTAssertTrue(arrivalsList.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", arrivalID, "Predicted arrival:")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(arrivalsList.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", arrivalID, "Predicted arrival:")).count, 2)
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Compact Nearby groups matching predictions with both clock times"
        compact.lifetime = .keepAlways
        add(compact)
        app.buttons["Done"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.buttons["arrivalRow-ui-fixture-1-n:127:N"].waitForExistence(timeout: 10))
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Expanded Nearby compact service rows"
        expanded.lifetime = .keepAlways
        add(expanded)
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "Done")
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].exists, "Explicit Nearby browsing survives narrowing")
        app.buttons["Done"].tap()
        let neighborhood = XCTAttachment(screenshot: app.screenshot())
        neighborhood.name = "Near Me recentered neighborhood"
        neighborhood.lifetime = .keepAlways
        add(neighborhood)
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists, "Nearby must not interrupt manual search")
    }

    @MainActor
    func testNearbyGroupedPredictionsAtAccessibilityTextSize() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.buttons["nearbyButton"].waitForExistence(timeout: 15))
        grantFreshMapLocation(in: app)
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 10))
        // Accessibility text sizes already use the large detent.
        let list = app.collectionViews["stationList"]
        let station = list.buttons["station-127"]
        XCTAssertTrue(station.waitForExistence(timeout: 10))
        XCTAssertTrue(station.label.localizedCaseInsensitiveContains("straight line"))
        let row = list.buttons["arrivalRow-ui-fixture-1-n:127:N"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(row.label.contains("Northbound"))
        XCTAssertTrue(row.label.contains("50 St"))
        XCTAssertTrue(row.label.contains("Predicted in 3 min"))
        XCTAssertTrue(row.label.contains("Predicted in 11 min"))
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        row.tap()
        let clocks = list.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", row.identifier, "Predicted arrival:"))
        XCTAssertTrue(clocks.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(clocks.count, 2)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Nearby grouped predictions at largest accessibility text size"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testSystemAlertsFromMoreRetainBothServicesThroughFailedRetry() {
        let app = launchForMoreMenu(arguments: ["--ui-test-alert-recovery"])
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        let list = app.collectionViews["systemAlertsList"]
        let wall = list.buttons["serviceAlert-fixture-wall"]
        let express = list.buttons["serviceAlert-fixture-express"]
        let retry = list.buttons["systemAlertsRetry"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertTrue(retry.waitForExistence(timeout: 10))

        let delayedReport = list.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label CONTAINS %@",
            "Last reported ", "Current alert status is unconfirmed."
        )).firstMatch
        XCTAssertTrue(delayedReport.waitForExistence(timeout: 10))
        let initialDelayedReport = delayedReport.exists ? delayedReport.label : "<missing>"
        XCTAssertTrue(initialDelayedReport.contains("New York time"), "VoiceOver must identify the report time zone")
        let delayedInitialCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        delayedInitialCapture.name = "Unconfirmed advisory report before automatic refresh"
        delayedInitialCapture.lifetime = .keepAlways
        add(delayedInitialCapture)

        // Keep the real 60-second app refresh interval. This wait queries only
        // the test process clock, leaving the target active without AX polling.
        let delayedClockStart = ProcessInfo.processInfo.systemUptime
        let delayedWallStart = Date()
        let delayedHold = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            ProcessInfo.processInfo.systemUptime - delayedClockStart >= 65
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [delayedHold], timeout: 75), .completed)
        XCTAssertTrue(delayedReport.exists, "Automatic refresh must retain an unconfirmed report until explicit Retry")
        let polledDelayedReport = delayedReport.exists ? delayedReport.label : "<missing>"
        XCTAssertTrue(polledDelayedReport.contains("New York time"), "VoiceOver must identify the report time zone")
        XCTAssertNotEqual(initialDelayedReport, polledDelayedReport, "A new automatic report must advance the displayed last-report date")
        XCTAssertTrue(retry.exists, "Automatic refresh must not consume the fixture's explicit Retry failure")
        XCTAssertFalse(list.staticTexts["Service alerts unavailable"].exists)
        print("SC_ALERT_DELAYED wallStart=\(delayedWallStart.timeIntervalSince1970), wallEnd=\(Date().timeIntervalSince1970), uptimeElapsed=\(ProcessInfo.processInfo.systemUptime - delayedClockStart), initial=\(initialDelayedReport), polled=\(polledDelayedReport)")
        let delayedPolledCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        delayedPolledCapture.name = "Unconfirmed advisory report after real automatic refresh"
        delayedPolledCapture.lifetime = .keepAlways
        add(delayedPolledCapture)
        revealPlaceElement(wall, in: list)
        XCTAssertTrue(wall.label.contains("Wall St"))
        revealPlaceElement(express, in: list)
        XCTAssertTrue(express.label.contains("Pelham Bay Park"))
        express.tap()
        let description = list.staticTexts["Allow extra travel time for express service."]
        // The expanded description can be below the last visible list row.
        revealPlaceElement(description, in: list)
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        revealPlaceElement(express, in: list, downward: false)
        express.tap()
        revealPlaceElement(retry, in: list, downward: false)
        retry.tap()
        let unavailable = list.staticTexts["Service alerts unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10))
        let delayedFailedCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        delayedFailedCapture.name = "Failed first Retry after automatic refresh"
        delayedFailedCapture.lifetime = .keepAlways
        add(delayedFailedCapture)
        revealPlaceElement(wall, in: list)
        XCTAssertTrue(wall.label.contains("Wall St"))
        revealPlaceElement(express, in: list)
        XCTAssertTrue(express.label.contains("Pelham Bay Park"))
        revealPlaceElement(retry, in: list, downward: false)
        retry.tap()
        XCTAssertTrue(unavailable.waitForNonExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(list.descendants(matching: .any)["systemAlertsEmpty"].exists)
        let delayedRecoveredCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        delayedRecoveredCapture.name = "Recovered second Retry after automatic refresh"
        delayedRecoveredCapture.lifetime = .keepAlways
        add(delayedRecoveredCapture)

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        XCTAssertTrue(list.waitForExistence(timeout: 5), "The alert list should follow the active pane")
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        XCTAssertTrue(wall.exists, "Reopening the selected pane must preserve its report")
        revealPlaceElement(express, in: list)
        express.tap()
        revealPlaceElement(description, in: list)
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Expanded system service alert details"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testSystemAlertsDistinguishFreshAndStaleEmptyAtLargestText() {
        let app = launchForMoreMenu(accessibilityText: true, arguments: ["--ui-test-empty-alerts", "--ui-test-stale-alerts"])
        let list = app.collectionViews["systemAlertsList"]
        let empty = list.descendants(matching: .any)["systemAlertsEmpty"].firstMatch
        let retry = list.buttons["systemAlertsRetry"]
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(empty.exists, "An old empty report cannot establish that there are no advisories")

        app.terminate()
        app.launchArguments.removeAll { $0 == "--ui-test-stale-alerts" }
        app.launch()
        let more = app.buttons["moreButton"]
        XCTAssertTrue(more.waitForExistence(timeout: 15))
        more.tap()
        moreAction(.alerts, in: app)?.tap()
        XCTAssertTrue(empty.waitForExistence(timeout: 10))
        XCTAssertFalse(retry.exists)
        XCTAssertTrue(app.buttons["systemAlertsRefresh"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Current empty system advisory report at largest accessibility text"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    private func waitForExpandedAlertToolbar(in app: XCUIApplication) {
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        var observation = "no sample"
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            // Avoid materializing the entire map hierarchy. Bracket the
            // control sample with window geometry to reject a layout change.
            let start = ProcessInfo.processInfo.systemUptime
            let window = app.windows.firstMatch
            let controls = app.buttons.matching(identifier: "searchButton")
            let bounds = window.frame
            let count = controls.count
            observation = "search count=\(count), query seconds=\(ProcessInfo.processInfo.systemUptime - start)"
            guard count == 1, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            let control = controls.element(boundBy: 0)
            let frame = control.frame
            observation += ", window=\(bounds), search=\(frame)"
            guard !bounds.isNull, !bounds.isInfinite, !frame.isNull, !frame.isInfinite,
                  bounds.width > bounds.height, bounds.height > 0,
                  frame.width > 0, frame.height > 0, bounds.contains(frame),
                  frame.midX > bounds.midX, ProcessInfo.processInfo.systemUptime < deadline else { return false }
            let hittable = control.isHittable
            guard ProcessInfo.processInfo.systemUptime < deadline else { return false }
            let stable = window.frame == bounds && controls.count == 1
            observation += ", hittable=\(hittable), stable=\(stable), total seconds=\(ProcessInfo.processInfo.systemUptime - start)"
            return stable && hittable && ProcessInfo.processInfo.systemUptime <= deadline
        } }
        XCTAssertTrue(waitForMapObservation(ready, in: app, deadline: deadline),
                      "Expanded alert toolbar failed to settle: \(observation)")
    }

    @MainActor
    func testAdvisoryWindowRequiresCurrentReportAcrossLayouts() {
        let app = launchForMoreMenu(arguments: ["--ui-test-alert-recovery"])
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        let list = app.collectionViews["systemAlertsList"]
        let wall = list.buttons["serviceAlert-fixture-wall"]
        // A native disclosure may combine its caption into the button's accessible label.
        let window = list.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR (identifier == %@ AND label CONTAINS %@)",
            "alertWindow-fixture-wall", "serviceAlert-fixture-wall", "Reported alert display window"
        )).firstMatch
        let retry = list.buttons["systemAlertsRetry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        revealPlaceElement(wall, in: list)
        XCTAssertTrue(wall.label.contains("Wall St"))
        XCTAssertFalse(window.exists, "A retained stale advisory cannot establish a current reported window")
        revealPlaceElement(retry, in: list, downward: false)
        retry.tap()
        let unavailable = list.staticTexts["Service alerts unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10))
        revealPlaceElement(wall, in: list)
        XCTAssertTrue(wall.label.contains("Wall St"), "Failed refresh must retain the reported advisory")
        XCTAssertFalse(window.exists, "Failed refresh must not revive a previously reported window")
        revealPlaceElement(retry, in: list, downward: false)
        retry.tap()
        XCTAssertTrue(unavailable.waitForNonExistence(timeout: 10))
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        revealPlaceElement(window, in: list)
        XCTAssertTrue(window.label.contains("Reported"))
        XCTAssertTrue(window.label.contains("New York"), "VoiceOver must identify the time zone of the reported end")
        XCTAssertTrue(window.label.contains("Not a guaranteed service restoration time"))
        XCTAssertFalse(list.descendants(matching: .any)["alertWindow-fixture-express"].exists,
                       "An advisory without a reported end must not acquire a countdown")
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Current reported advisory window in compact layout"
        compact.lifetime = .keepAlways
        add(compact)

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForExpandedAlertToolbar(in: app)
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        revealPlaceElement(window, in: list)
        XCTAssertTrue(window.label.contains("New York"))
        XCTAssertFalse(retry.exists)
        revealPlaceElement(wall, in: list)
        wall.tap()
        let description = list.staticTexts["Allow extra travel time at Wall St."]
        XCTAssertTrue(description.waitForExistence(timeout: 5), "Timing must preserve access to actual advisory details")
        revealPlaceElement(description, in: list)
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Expanded reported advisory window and details"
        expanded.lifetime = .keepAlways
        add(expanded)
    }

    @MainActor
    func testAdvisoryWindowAndDetailsAtLargestAccessibilityText() {
        let app = launchForMoreMenu(accessibilityText: true, arguments: ["--ui-test-alert-window-absolute"])
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.alerts, in: app)?.tap()
        let list = app.collectionViews["systemAlertsList"]
        // A native disclosure may combine its caption into the button's accessible label.
        let window = list.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR (identifier == %@ AND label CONTAINS %@)",
            "alertWindow-fixture-wall", "serviceAlert-fixture-wall", "Reported alert display window"
        )).firstMatch
        XCTAssertTrue(window.waitForExistence(timeout: 10))
        let caption = list.staticTexts["alertWindow-fixture-wall"].firstMatch
        revealPlaceElement(caption.exists ? caption : window, in: list)
        XCTAssertTrue(window.label.contains("Reported"))
        XCTAssertTrue(window.label.contains("New York"))
        XCTAssertTrue(window.label.contains("Not a guaranteed service restoration time"))
        XCTAssertGreaterThan(window.frame.height, 0)
        XCTAssertTrue(list.frame.intersects(window.frame), "Reported timing must remain readable in the native scrolling list")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Reported advisory window at largest accessibility text"
        capture.lifetime = .keepAlways
        add(capture)
        let wall = list.buttons["serviceAlert-fixture-wall"]
        XCTAssertTrue(wall.isEnabled)
        if caption.exists {
            caption.tap()
        } else {
            wall.tap()
        }
        let description = list.staticTexts["Allow extra travel time at Wall St."]
        XCTAssertTrue(description.waitForExistence(timeout: 5))
        revealPlaceElement(description, in: list)
        XCTAssertTrue(description.exists, "The native disclosure must retain full advisory details at largest text")
        let details = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        details.name = "Largest text advisory details after expanding its timing caption"
        details.lifetime = .keepAlways
        add(details)
    }

    @MainActor
    func testDirectLeffertsDirectionsShowsScheduleOnly() {
        let app = launchForMoreMenu(arguments: ["--ui-test-scheduled-catalog"])
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        for (picker, query, id) in [("originPicker", "Rockaway Blvd", "A61"), ("destinationPicker", "Lefferts", "A65")] {
            XCTAssertTrue(app.buttons[picker].waitForExistence(timeout: 10))
            app.buttons[picker].tap()
            let field = app.searchFields["Search subway stations"]
            guard focusSearchField(field, in: app) else { return }
            field.typeText(query)
            selectStationResult(id, query: query, in: app)
        }
        let list = app.collectionViews["directionsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists, grabber.value as? String == "Half screen" { grabber.doubleTap() }
        for text in ["From Rockaway Blvd toward Ozone Park-Lefferts Blvd",
                     "Ride to Ozone Park-Lefferts Blvd · 3 stops",
                     "Far Rockaway trains do not serve Lefferts Blvd on this schedule.",
                     "Scheduled stops only. No live departure, travel time or map preview. Check service before boarding."] {
            XCTAssertTrue(list.staticTexts[text].waitForExistence(timeout: 5), text)
        }
        XCTAssertFalse(list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'tripPlan-'")).firstMatch.exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Scheduled A from Rockaway Blvd to Lefferts"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testScheduledLeffertsSearchOpensWithoutInventingPredictions() {
        let app = launchForMoreMenu(arguments: ["--ui-test-scheduled-catalog"])
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Lefferts\n")
        XCTAssertTrue(app.buttons["station-A65"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["station-A65"].label.contains("Ozone Park-Lefferts Blvd"))
        selectSearchResult("A65", query: "Lefferts", in: app)
        let list = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        XCTAssertEqual(list.value as? String, "A65")
        XCTAssertTrue(list.staticTexts["No upcoming predictions"].waitForExistence(timeout: 10))
        XCTAssertFalse(list.descendants(matching: .any)["stationArrivalCover"].exists)
        let limitation = NSPredicate(format: "label CONTAINS %@", "Mapped subway routing unavailable for this station. Directions may show direct scheduled A examples only.")
        XCTAssertTrue(list.descendants(matching: .any).matching(limitation).firstMatch.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Lefferts station without live predictions"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testStationAdvisoryStaysOpenWhenArrivalsRecoverToOverflow() {
        let app = launchForMoreMenu(arguments: ["--ui-test-stale-arrivals", "--ui-test-advisory-overflow"])
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        let list = app.collectionViews["stationArrivalsList"]
        let retry = list.buttons["stationRetryArrivals"]
        let summary = list.buttons["stationAlertsSummary"]
        let detail = list.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Allow extra travel time at Wall St.")
        ).firstMatch
        let overflow = list.buttons["stationArrivalToggle-N"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("1 severe"))
        XCTAssertFalse(overflow.exists)
        summary.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(retry.isHittable)
        retry.tap()
        XCTAssertTrue(overflow.waitForExistence(timeout: 10))
        XCTAssertTrue(overflow.label.contains("1 more"))
        XCTAssertFalse(retry.exists)
        XCTAssertEqual(list.value as? String, "419")
        XCTAssertTrue(detail.exists, "Refreshing predictions must leave the advisory open")
        summary.tap()
        XCTAssertTrue(detail.waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testStationAdvisorySurvivesFailedRetryAndRecovers() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-alert-recovery"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        let list = app.collectionViews["stationArrivalsList"]
        let retry = list.buttons["stationAlertsRetry"]
        let summary = list.buttons["stationAlertsSummary"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.label.contains("1 severe"))
        retry.tap()
        let unavailable = list.staticTexts["Service alerts unavailable"]
        XCTAssertTrue(unavailable.waitForExistence(timeout: 10))
        XCTAssertTrue(summary.exists, "A failed advisory request must retain the last reported severe advisory")
        XCTAssertTrue(list.staticTexts["stationAlertLastReport"].exists, "Retained advisories must keep their last-report time")
        if summary.exists {
            summary.tap()
            let body = list.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Allow extra travel time at Wall St.")).firstMatch
            XCTAssertTrue(body.waitForExistence(timeout: 5))
            summary.tap()
        }
        let failure = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        failure.name = "Last reported station advisory after a failed retry"
        failure.lifetime = .keepAlways
        add(failure)
        XCTAssertTrue(list.buttons["arrivalRow-ui-fixture-4-n:419:N"].exists)
        retry.tap()
        XCTAssertTrue(unavailable.waitForNonExistence(timeout: 10), "Recovery requires a successful replacement response")
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertFalse(unavailable.exists)
        XCTAssertFalse(list.staticTexts["Alert status unconfirmed"].exists)
        XCTAssertFalse(retry.exists, "A successful current report should replace the failed-request state")
        XCTAssertFalse(list.staticTexts["stationAlertLastReport"].exists)
        summary.tap()
        let currentAdvisory = list.staticTexts["alertWindow-fixture-wall"].firstMatch
        XCTAssertTrue(currentAdvisory.waitForExistence(timeout: 5))
        XCTAssertTrue(currentAdvisory.label.contains("Reported alert display window"))
    }

    @MainActor
    func testStationDensityPreservesStaleAlertsAndArrivalDetails() {
        checkCompactStationDetails(accessibilityText: false)
    }

    @MainActor
    func testStationWithoutAdvisoriesStaysQuietOnlyWhenCurrent() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        for stale in [false, true] {
            app.terminate()
            app.launchArguments = ["--ui-test-fixture", "-mapProvider", "Apple Maps"]
            if stale {
                app.launchArguments.append("--ui-test-stale-alerts")
            }
            app.launch()
            activatePermissionPrompt(in: app)
            app.buttons["searchButton"].tap()
            let search = app.searchFields[unifiedSearchPrompt]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            search.typeText("Times Sq\n")
            selectSearchResult("127", query: "Times Sq", in: app)
            let list = app.collectionViews["stationArrivalsList"]
            XCTAssertTrue(list.buttons["arrivalRow-ui-fixture-1-n:127:N"].waitForExistence(timeout: 10))
            XCTAssertFalse(list.staticTexts["Arrival feed connected"].exists)
            XCTAssertFalse(list.staticTexts["No service alerts reported for this station."].exists)
            if stale {
                XCTAssertTrue(list.buttons["stationAlertsRetry"].waitForExistence(timeout: 10))
                XCTAssertTrue(list.staticTexts["Alert status unconfirmed"].exists, "Empty stale evidence must remain visibly unconfirmed")
                XCTAssertTrue(list.staticTexts["stationAlertLastReport"].exists)
            } else {
                XCTAssertFalse(list.buttons["stationAlertsRetry"].exists)
            }
        }
    }

    @MainActor
    func testStationPlatformContextFromSearch() {
        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--ui-test-fixture", "--ui-test-platforms", "-mapProvider", "Apple Maps"]
        for (query, id, heading) in [("3 Av", "L05", "Toward 8 Av"), ("Atlantic", "235", "Manhattan-bound"),
                                     ("Grand Central", "631", "Bronx-bound"), ("Wall", "419", "Northbound")] {
            app.launch()
            let button = app.buttons["searchButton"]
            XCTAssertTrue(button.waitForExistence(timeout: 20))
            button.tap()
            let search = app.searchFields[unifiedSearchPrompt]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            guard focusSearchField(search, in: app) else { return }
            search.typeText(query + "\n")
            selectSearchResult(id, query: query, in: app)
            let list = app.collectionViews["stationArrivalsList"]
            let north = list.descendants(matching: .any)["stationArrivalCover-N"]
            XCTAssertTrue(north.waitForExistence(timeout: 10))
            XCTAssertEqual(list.value as? String, id)
            XCTAssertEqual(north.label, heading)
            if id == "L05" {
                let south = list.descendants(matching: .any)["stationArrivalCover-S"]
                XCTAssertTrue(south.waitForExistence(timeout: 5))
                XCTAssertEqual(south.label, "Toward Canarsie")
                XCTAssertTrue(list.buttons["arrivalRow-west:L05:N"].label.contains("To 8 Av"))
                XCTAssertTrue(list.buttons["arrivalRow-east:L05:S"].label.contains("Canarsie-Rockaway Pkwy"))
            } else {
                let row = list.buttons["arrivalRow-woodlawn-\(id):\(id):N"]
                XCTAssertTrue(row.waitForExistence(timeout: 5))
                XCTAssertTrue(row.label.contains(id == "235" ? "Manhattan-bound" : "Bronx-bound"))
                XCTAssertTrue(row.label.contains("To Woodlawn"))
                if id == "631" {
                    let empty = list.descendants(matching: .any)["stationArrivalCover-S"]
                    XCTAssertTrue(empty.waitForExistence(timeout: 5))
                    XCTAssertEqual(empty.label, "Southbound")
                }
                if id == "419" {
                    let short = list.buttons["arrivalRow-ui-fixture-4-n:419:N"]
                    XCTAssertTrue(short.label.contains("To 59 St"))
                    XCTAssertTrue(short.label.contains("Northbound"))
                    let south = list.descendants(matching: .any)["stationArrivalCover-S"]
                    XCTAssertTrue(south.waitForExistence(timeout: 5))
                    XCTAssertEqual(south.label, "Southbound")
                    let unresolved = list.buttons["arrivalRow-unresolved:419:S"]
                    XCTAssertTrue(unresolved.waitForExistence(timeout: 5))
                    XCTAssertTrue(unresolved.label.contains("Southbound, Destination unavailable"))
                    XCTAssertGreaterThanOrEqual(unresolved.frame.height, 44)
                }
            }
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = "Station platform \(id)"
            capture.lifetime = .keepAlways
            add(capture)
            app.terminate()
        }
    }

    @MainActor
    func testStationDensityAtLargestAccessibilityText() {
        checkCompactStationDetails(accessibilityText: true)
    }

    @MainActor
    func testStationDensityInExpandedControlRegion() {
        checkCompactStationDetails(accessibilityText: false, expanded: true)
    }

    @MainActor
    func testStationArrivalCoverPreservesDuplicateNameIdentityAcrossLayouts() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launchArguments = ["--ui-test-fixture", "--ui-test-duplicate-station-names", "-mapProvider", "Apple Maps"]
        app.launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 20))
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Wall\n")
        XCTAssertTrue(app.buttons["station-230"].waitForExistence(timeout: 5), "The fixture must expose a separate same-name station")
        selectSearchResult("419", query: "Wall", in: app)

        let list = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(list.value as? String, "419")
        let north = list.descendants(matching: .any)["stationArrivalCover-N"]
        let south = list.descendants(matching: .any)["stationArrivalCover-S"]
        XCTAssertTrue(north.waitForExistence(timeout: 5))
        XCTAssertTrue(south.waitForExistence(timeout: 5))
        XCTAssertTrue(list.descendants(matching: .any)["stationCoverArrival-cover-4-n-1:419:N"].exists)
        XCTAssertEqual(list.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "stationCoverArrival-cover-4-n-")).count, 3)
        XCTAssertEqual(list.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "stationCoverArrival-cover-4-s-")).count, 3)
        XCTAssertEqual(north.label, "Toward 59 St")
        XCTAssertEqual(south.label, "Toward Bowling Green")
        XCTAssertTrue(list.frame.contains(north.frame))
        XCTAssertTrue(list.frame.contains(south.frame))
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Compact station arrival cover with both directions"
        compact.lifetime = .keepAlways
        add(compact)

        let first = list.buttons["arrivalRow-cover-4-n-1:419:N"]
        let second = list.buttons["arrivalRow-cover-4-n-2:419:N"]
        let firstClock = list.staticTexts["stationArrivalClock-cover-4-n-1:419:N"]
        let secondClock = list.staticTexts["stationArrivalClock-cover-4-n-2:419:N"]
        for train in [first, second] {
            XCTAssertEqual(list.buttons.matching(identifier: train.identifier).count, 1)
            XCTAssertGreaterThanOrEqual(train.frame.width, 44)
            XCTAssertGreaterThanOrEqual(train.frame.height, 44)
            XCTAssertTrue(train.isHittable)
            train.tap()
        }
        XCTAssertTrue(firstClock.waitForExistence(timeout: 5))
        XCTAssertTrue(secondClock.waitForExistence(timeout: 5))
        XCTAssertNotEqual(firstClock.label, secondClock.label)
        first.tap()
        XCTAssertTrue(firstClock.waitForNonExistence(timeout: 5))
        XCTAssertTrue(secondClock.exists)
        second.tap()
        XCTAssertTrue(secondClock.waitForNonExistence(timeout: 5))

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "directionsHere")
        XCTAssertEqual(list.value as? String, "419", "Layout adaptation must preserve station identity, not just its display name")
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        XCTAssertTrue(list.descendants(matching: .any)["stationCoverArrival-cover-4-n-1:419:N"].exists)
        XCTAssertFalse(list.descendants(matching: .any)["stationCoverArrival-ui-fixture-1-n:230:N"].exists)
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Expanded station arrival cover preserves selected Wall St identity"
        expanded.lifetime = .keepAlways
        add(expanded)
    }

    @MainActor
    private func checkCompactStationDetails(accessibilityText: Bool, expanded: Bool = false) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-stale-alerts", "-mapProvider", "Apple Maps"]
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
        }
        defer {
            if expanded {
                XCUIDevice.shared.orientation = .portrait
            }
        }
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        // SwiftUI can reclassify this List in the accessibility hierarchy at
        // largest text. Its identifier is stable even when its element type is not.
        let list = app.descendants(matching: .any)["stationArrivalsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let windowFrame = app.windows.firstMatch.frame
        let gestureFrame = expanded
            ? CGRect(x: windowFrame.midX, y: windowFrame.minY, width: windowFrame.width / 2, height: windowFrame.height)
            : windowFrame
        let appOrigin = app.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
        // XCTest may report a hittable sliver while the tap center is under the pinned bar.
        let stationBar = app.navigationBars["Wall St"]
        let advisoryTop = stationBar.exists ? max(gestureFrame.minY, stationBar.frame.maxY) : gestureFrame.minY
        func dragList(from start: CGFloat, to end: CGFloat) {
            appOrigin.withOffset(CGVector(dx: gestureFrame.midX, dy: gestureFrame.minY + gestureFrame.height * start))
                .press(forDuration: 0.05, thenDragTo: appOrigin.withOffset(CGVector(
                    dx: gestureFrame.midX,
                    dy: gestureFrame.minY + gestureFrame.height * end
                )), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        func isVisible(_ element: XCUIElement) -> Bool {
            guard element.exists else { return false }
            // During a lazy List update the row may straddle the pane edge.
            // Check a single frame before asking XCTest for an activation point.
            let frame = element.frame
            guard !frame.isEmpty, !frame.isInfinite, gestureFrame.intersects(frame) else { return false }
            if element.identifier == "stationAlertsSummary",
               frame.midY <= advisoryTop || !gestureFrame.contains(CGPoint(x: frame.midX, y: frame.midY)) { return false }
            return element.isHittable
        }
        func attachStationState(_ name: String) {
            let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            screenshot.name = name
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let hierarchy = XCTAttachment(string: String(app.debugDescription.prefix(40_000)))
            hierarchy.name = "\(name) accessibility hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
        }
        func elementState(_ element: XCUIElement) -> String {
            guard element.exists else { return "exists=false" }
            return "exists=true, identifier=\(element.identifier), hittable=\(element.isHittable), frame=\(element.frame)"
        }
        func scrollToward(_ element: XCUIElement) {
            if element.exists, element.frame.midY <= (element.identifier == "stationAlertsSummary" ? advisoryTop : gestureFrame.minY) {
                if element.frame.maxY > gestureFrame.minY {
                    // A partially clipped row can have its center outside the
                    // hittable pane. Move it down by a small, bounded amount;
                    // a full swipe can carry this first row past the viewport.
                    dragList(from: 0.20, to: 0.30)
                } else {
                    dragList(from: 0.25, to: 0.75)
                }
            } else {
                dragList(from: 0.75, to: 0.25)
            }
        }
        func reveal(_ element: XCUIElement, firstArrival: Bool = false) {
            for _ in 0 ..< 12 {
                if isVisible(element), !firstArrival || element.frame.midY > advisoryTop {
                    return
                }
                if firstArrival {
                    // The first train follows the summary. Use short drags and
                    // reverse if its center slips under the pinned bar.
                    if element.exists, element.frame.midY <= advisoryTop {
                        dragList(from: 0.30, to: 0.65)
                    } else {
                        dragList(from: 0.65, to: 0.30)
                    }
                } else {
                    scrollToward(element)
                }
            }
            attachStationState("Station reveal failure")
            XCTFail("Could not reveal element; \(elementState(element)), gestureFrame=\(gestureFrame)")
        }
        func revealAfterRetry(_ element: XCUIElement) {
            // Retry is inside the alert-status row and the advisory summary is
            // the next row. Keep that established position instead of first
            // throwing the lazy List back to its top, where full-height swipes
            // can pass the short summary between accessibility snapshots.
            for _ in 0 ..< 12 {
                _ = element.waitForExistence(timeout: 1)
                if isVisible(element) {
                    return
                }
                if element.exists, element.frame.midY <= (element.identifier == "stationAlertsSummary" ? advisoryTop : gestureFrame.minY) {
                    dragList(from: 0.35, to: 0.55)
                } else {
                    dragList(from: 0.65, to: 0.45)
                }
            }
            attachStationState("Station post-Retry reveal failure")
            XCTFail("Could not reveal the advisory immediately after Retry; \(elementState(element)), gestureFrame=\(gestureFrame)")
        }
        let stationTitle = app.navigationBars["Wall St"].staticTexts["Wall St"]
        XCTAssertTrue(stationTitle.waitForExistence(timeout: 5), "Station identity must remain visible alongside native toolbar actions")
        XCTAssertGreaterThan(stationTitle.frame.width, 0)
        let retry = list.buttons["stationAlertsRetry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertTrue(list.staticTexts["Alert status unconfirmed"].exists)
        let report = list.staticTexts["stationAlertLastReport"]
        XCTAssertTrue(report.exists)
        XCTAssertTrue(report.label.contains("New York time"), "Station report times must identify their zone at every layout and text size")
        XCTAssertFalse(list.staticTexts["Arrival feed connected"].exists)
        XCTAssertFalse(list.staticTexts["Service alerts"].exists, "A separate heading must not displace arrivals")
        let cover = list.otherElements.matching(identifier: "stationArrivalCover").firstMatch
        XCTAssertTrue(cover.waitForExistence(timeout: 5), "Both arrival directions should lead the station cover")
        let arrival = app.buttons["arrivalRow-ui-fixture-4-n:419:N"]
        if !accessibilityText {
            let north = list.descendants(matching: .any)["stationArrivalCover-N"]
            let firstPrediction = list.buttons["arrivalRow-ui-fixture-4-n:419:N"]
            XCTAssertTrue(north.waitForExistence(timeout: 5))
            XCTAssertTrue(firstPrediction.waitForExistence(timeout: 5))
            XCTAssertEqual(north.label, "Toward 59 St")
            XCTAssertTrue(gestureFrame.contains(north.frame) && north.isHittable, "The northbound scan heading should be visible without scrolling at standard text size")
            XCTAssertTrue(gestureFrame.contains(firstPrediction.frame) && firstPrediction.isHittable, "The first prediction should be visible in the station cover without scrolling")
            if expanded {
                XCTAssertGreaterThan(north.frame.midX, windowFrame.midX, "Station details should occupy the expanded right-side control region")
                XCTAssertLessThanOrEqual(north.frame.width, windowFrame.width / 2)
            }
        }
        XCTAssertGreaterThanOrEqual(retry.frame.height, 44)
        retry.tap()
        XCTAssertTrue(stationTitle.exists, "Retry must keep the selected Station Details view open")
        attachStationState("Station immediately after Retry")
        let summary = app.buttons["stationAlertsSummary"]
        revealAfterRetry(summary)
        attachStationState("Station after bounded alert-summary reveal")
        XCTAssertTrue(summary.label.contains("1 severe"), "Stale evidence must retain the last reported advisory and its severity")
        let first = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        first.name = expanded ? "Expanded station alerts and first arrival" : accessibilityText ? "Station status at largest accessibility text" : "Compact station alerts and first arrival"
        first.lifetime = .keepAlways
        add(first)

        reveal(summary)
        summary.tap()
        // Restrict the lookup to the station disclosure, excluding live map annotations.
        let advisory = list.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Allow extra travel time at Wall St.")).firstMatch
        XCTAssertTrue(advisory.waitForExistence(timeout: 5),
                      "Advisory missing after tap. Summary: \(elementState(summary)), list: \(elementState(list))")
        summary.tap()
        reveal(arrival, firstArrival: true)
        XCTAssertTrue(arrival.label.contains("To 59 St"), "Direction remains available to VoiceOver even when its section supplies the visual label")
        XCTAssertTrue(arrival.label.contains("59 St"))
        XCTAssertTrue(arrival.label.contains("Predicted in"))
        XCTAssertGreaterThanOrEqual(arrival.frame.height, 44)
        arrival.tap()
        let clock = list.staticTexts["stationArrivalClock-ui-fixture-4-n:419:N"]
        reveal(clock)
        XCTAssertTrue(clock.waitForExistence(timeout: 5))
        XCTAssertTrue(clock.label.hasPrefix("Predicted arrival:"))
        let detail = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        detail.name = expanded ? "Expanded station arrival clock disclosure" : accessibilityText ? "Station arrival at largest accessibility text" : "Station arrival clock disclosure"
        detail.lifetime = .keepAlways
        add(detail)
    }

    @MainActor
    func testBusyStationArrivalGroupsExpandIndependently() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-grouped-arrivals"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Grand Central\n")
        selectSearchResult("631", query: "Grand Central", in: app)
        XCTAssertTrue(app.navigationBars["Grand Central-42 St"].waitForExistence(timeout: 5))
        let title = app.navigationBars["Grand Central-42 St"].staticTexts["Grand Central-42 St"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "A long station title must retain visible space in the compact toolbar")
        XCTAssertGreaterThan(title.frame.width, 0)
        let titleCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        titleCapture.name = "Compact station title and native toolbar"
        titleCapture.lifetime = .keepAlways
        add(titleCapture)
        let list = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        let north = list.buttons["stationArrivalToggle-N"]
        let south = list.buttons["stationArrivalToggle-S"]
        let fifthNorth = list.buttons["arrivalRow-busy-n-5:631:N"]
        let fifthSouth = list.buttons["arrivalRow-busy-s-5:631:S"]
        let unknown = list.buttons["arrivalRow-busy-unknown:631:?"]
        func reveal(_ row: XCUIElement, towardBottom: Bool) {
            for _ in 0 ..< 8 {
                let viewport = list.frame.intersection(app.windows.firstMatch.frame)
                let interior = viewport.insetBy(dx: 0, dy: 44)
                var scrollTowardBottom = towardBottom
                if row.exists {
                    // A collapsed List can expose a row's AX frame under the
                    // sheet edge before it has any valid activation point.
                    // Move it into the viewport interior before asking for
                    // hittability, which raises an XCTest error at that edge.
                    let frame = row.frame
                    if !frame.isNull, !frame.isInfinite, frame.width > 0, frame.height > 0 {
                        if interior.contains(frame), row.isHittable {
                            return
                        }
                        scrollTowardBottom = frame.midY > interior.midY
                    }
                }
                let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollTowardBottom ? 0.8 : 0.35))
                let end = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: scrollTowardBottom ? 0.35 : 0.8))
                start.press(forDuration: 0.1, thenDragTo: end)
            }
            let failure = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            failure.name = "Busy station row outside usable viewport"
            failure.lifetime = .keepAlways
            add(failure)
            XCTFail("Could not reveal \(row.identifier); row \(row.exists ? row.frame.debugDescription : "missing"), list \(list.frame)")
        }
        reveal(north, towardBottom: true)
        XCTAssertTrue(north.label.contains("18 more"))
        XCTAssertFalse(fifthNorth.exists)
        north.tap()
        XCTAssertTrue(fifthNorth.waitForExistence(timeout: 5))
        reveal(south, towardBottom: true)
        XCTAssertTrue(south.label.contains("2 more"), "Expanding north must leave south collapsed")
        XCTAssertFalse(fifthSouth.exists)
        south.tap()
        XCTAssertTrue(fifthSouth.waitForExistence(timeout: 5))
        reveal(unknown, towardBottom: true)
        XCTAssertTrue(unknown.label.localizedCaseInsensitiveContains("direction unavailable"))
        reveal(north, towardBottom: false)
        XCTAssertTrue(north.label.contains("Show less"))
        north.tap()
        reveal(south, towardBottom: true)
        XCTAssertTrue(south.label.contains("Show less"), "Collapsing north must leave south expanded")
        south.tap()
        reveal(unknown, towardBottom: true)
        XCTAssertFalse(fifthSouth.exists)
        XCTAssertTrue(south.label.contains("2 more"), "Southbound should return to its four-row preview")
        XCTAssertTrue(unknown.label.localizedCaseInsensitiveContains("direction unavailable"))
        unknown.tap()
        let clock = list.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "stationArrivalClock-busy-unknown:631:?", "Predicted arrival:")).firstMatch
        XCTAssertTrue(clock.waitForExistence(timeout: 5), "The unknown-direction prediction must remain usable after both groups collapse")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Unknown direction prediction remains usable after group collapse"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testExpressArrivalIdentifiesServiceAtParkchester() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.833226, longitude: -73.860816))
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture", "--ui-test-express-arrivals"]
        app.launch()
        grantFreshMapLocation(in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        waitForLayout(in: app, expanded: true)
        let glance = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@ AND label CONTAINS %@", "glance-608:", "express", "6")).firstMatch
        XCTAssertTrue(glance.waitForExistence(timeout: 15), "The Parkchester glance should identify the explicit 6X service")
        let map = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        map.name = "Parkchester glance with express and regular 6 predictions"
        map.lifetime = .keepAlways
        add(map)
        glance.tap()
        let title = app.navigationBars["Parkchester"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(title.frame.midX, app.windows.firstMatch.frame.midX)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertFalse(app.buttons["Done"].exists, "The expanded map uses its trailing control region")
        XCTAssertTrue(app.buttons["directionsHere"].exists)
        let express = app.buttons["arrivalRow-ui-fixture-6x-n:608:N"]
        let regular = app.buttons["arrivalRow-ui-fixture-6-s:608:S"]
        // The short landscape control region scrolls independently of the map.
        let list = app.collectionViews.firstMatch
        for _ in 0 ..< 12 where !regular.exists || !list.frame.contains(regular.frame) {
            list.swipeUp()
        }
        XCTAssertTrue(express.waitForExistence(timeout: 10))
        XCTAssertTrue(express.label.contains("6"))
        XCTAssertTrue(express.label.localizedCaseInsensitiveContains("Express"))
        XCTAssertTrue(regular.waitForExistence(timeout: 5))
        XCTAssertFalse(regular.label.localizedCaseInsensitiveContains("Express"))
        let detail = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        detail.name = "Expanded glance opens Parkchester station details with express and regular 6 arrivals"
        detail.lifetime = .keepAlways
        add(detail)
    }

    @MainActor
    func testSearchFavoriteActionsPreserveNavigationAndHomeAcrossLayouts() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        let search = app.buttons["searchButton"]
        search.tap()
        let home = app.buttons["savedPlace-Home"]
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // Leave an unrelated preexisting Home untouched.
        let previousHome = home.exists ? home.label : nil
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Wall\n")
        let wall = app.buttons["station-419"]
        let toggle = app.buttons["searchFavoriteToggle-419"]
        let detail = app.navigationBars["Wall St"]
        func openFavoriteMenu() -> Bool {
            guard waitForSearchResult("419", query: "Wall", in: app) else { return false }
            let frame = wall.frame
            wall.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
            guard toggle.waitForExistence(timeout: 5) else {
                recordPlaceSelectionFailure(context: "Compact Wall St context menu missing", target: wall)
                XCTFail("Favorite action absent after centered long press. Row=\(frame) detail=\(detail.exists)")
                return false
            }
            return true
        }
        guard openFavoriteMenu() else { return }
        if toggle.label == "Remove from favorites" {
            toggle.tap()
            XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
            guard openFavoriteMenu() else { return }
        }
        XCTAssertEqual(toggle.label, "Add to favorites")
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Add a station favorite from compact Search"
        compact.lifetime = .keepAlways
        add(compact)
        toggle.tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        XCTAssertTrue(wall.label.contains("Favorite"))
        XCTAssertEqual(field.value as? String, "Wall")
        XCTAssertFalse(detail.exists)
        selectSearchResult("419", query: "Wall", in: app)
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let anchors = app.buttons["stationAnchorMenu"]

        app.terminate()
        app.launch()
        let nearby = app.buttons["nearbyButton"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 15))
        nearby.tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        app.buttons["Sheet Grabber"].doubleTap()
        let list = app.collectionViews["stationList"]
        XCTAssertTrue(list.buttons["favoriteStation-419"].waitForExistence(timeout: 10))
        XCTAssertTrue(list.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", [
            "Location access is off", "Location unavailable", "Waiting for your location…",
        ])).firstMatch.exists)
        // Prove Search alone persisted the favorite before assigning Home,
        // which would otherwise independently favorite the same station.
        list.buttons["favoriteStation-419"].tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        anchors.tap()
        let wallWasHome = app.buttons["Remove Home"].exists
        if previousHome == nil, !wallWasHome {
            app.buttons["Set as Home"].tap()
        }
        detail.staticTexts["Wall St"].tap()
        app.buttons["Done"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        search.tap()
        let recent = app.buttons["recentStation-419"]
        revealPlaceElement(recent, in: list, navigationBar: app.navigationBars["Search"])
        let emptyQuery = field.value as? String
        XCTAssertTrue(recent.label.contains("Favorite"))
        // Press the visible center checked by revealPlaceElement. Capture
        // geometry before the gesture in case it navigates away from Search.
        let recentFrame = recent.frame
        let searchFrame = app.navigationBars["Search"].frame
        recent.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 1)
        guard toggle.waitForExistence(timeout: 5) else {
            recordPlaceSelectionFailure(context: "Expanded recent station context menu missing", target: recent)
            XCTFail("Favorite action absent after long press. Row=\(recentFrame) Search=\(searchFrame)")
            return
        }
        XCTAssertEqual(toggle.label, "Remove from favorites")
        toggle.tap()
        XCTAssertTrue(toggle.waitForNonExistence(timeout: 5))
        XCTAssertTrue(recent.exists)
        XCTAssertFalse(recent.label.contains("Favorite"))
        XCTAssertTrue(field.exists)
        XCTAssertEqual(field.value as? String, emptyQuery)
        XCTAssertFalse(detail.exists)
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Recent station stays in expanded Search after removing favorite"
        expanded.lifetime = .keepAlways
        add(expanded)

        // Reopen at the native list top rather than using the route-preview
        // scrolling helper in Search's short landscape region.
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        if previousHome == nil || wallWasHome {
            XCTAssertTrue(home.label.contains("Wall St"))
            home.tap()
            XCTAssertTrue(detail.waitForExistence(timeout: 5))
            anchors.tap()
            XCTAssertEqual(app.buttons["favoriteStationToggle"].label, "Add to favorites")
            if previousHome == nil {
                app.buttons["Remove Home"].tap()
            }
        } else {
            XCTAssertEqual(home.label, previousHome)
        }
    }

    @MainActor
    func testSavedHomeAndWorkUseSeparateSearchRows() {
        let arguments = ["--ui-test-saved-pair", "-UIUserInterfaceStyle", "Dark",
                         "-favoriteStationIDs", "(\"419\")"]
        let app = launchForMoreMenu(arguments: arguments)
        app.buttons["searchButton"].tap()
        let list = app.collectionViews["stationList"]
        let home = list.buttons["savedPlace-Home"]
        let work = list.buttons["savedPlace-Work"]
        let favorite = list.buttons["searchFavoriteStation-419"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        let pane = list.frame.intersection(app.windows.firstMatch.frame)
        for (button, anchor, destination) in [(home, "Home", "New York Public Library Main Branch"),
                                               (work, "Work", "Wall St")] {
            let menu = list.buttons["Manage " + anchor]
            XCTAssertTrue(button.label.contains(anchor))
            XCTAssertTrue(button.label.contains(destination))
            for target in [button, menu] {
                XCTAssertTrue(target.isHittable)
                XCTAssertTrue(pane.contains(target.frame))
                XCTAssertGreaterThanOrEqual(target.frame.width, 44)
                XCTAssertGreaterThanOrEqual(target.frame.height, 44)
                XCTAssertLessThan(target.frame.height, pane.height / 3)
            }
            XCTAssertLessThanOrEqual(button.frame.maxX, menu.frame.minX)
        }
        XCTAssertTrue(work.label.contains("Routes: 4"))
        let homeHeight = home.frame.height
        XCTAssertLessThanOrEqual(home.frame.maxY, work.frame.minY)
        XCTAssertLessThanOrEqual(work.frame.maxY, favorite.frame.minY)
        XCTAssertTrue(favorite.isHittable)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Search with Home, Work and favorite station"
        capture.lifetime = .keepAlways
        add(capture)

        list.buttons["Manage Home"].tap()
        XCTAssertTrue(app.buttons["Remove Home"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Remove Work"].exists)
        app.buttons["Remove Home"].tap()
        XCTAssertTrue(home.waitForNonExistence(timeout: 5))
        XCTAssertTrue(work.isHittable)
        work.tap()
        let arrivals = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(arrivals.waitForExistence(timeout: 10))
        XCTAssertEqual(arrivals.value as? String, "419")

        app.terminate()
        let large = launchForMoreMenu(accessibilityText: true, arguments: arguments)
        large.buttons["searchButton"].tap()
        let largeHome = large.buttons["savedPlace-Home"]
        XCTAssertTrue(largeHome.waitForExistence(timeout: 10))
        XCTAssertTrue(largeHome.label.contains("New York Public Library Main Branch"))
        XCTAssertTrue(largeHome.isHittable)
        XCTAssertGreaterThan(largeHome.frame.height, homeHeight)
        let largeCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        largeCapture.name = "Saved destinations at largest accessibility text"
        largeCapture.lifetime = .keepAlways
        add(largeCapture)
        largeHome.tap()
        XCTAssertTrue(large.buttons["placeOriginPicker"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testFavoriteStationPersistsAndOpensFromNearbyWithoutLocation() {
        let app = launchForMoreMenu(arguments: ["--ui-test-duplicate-station-names"])
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Wall\n")
        XCTAssertTrue(app.buttons["station-230"].waitForExistence(timeout: 5),
                      "Both Wall St stations must be available before saving the 4 station")
        selectSearchResult("419", query: "Wall", in: app)
        let detail = app.navigationBars["Wall St"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let anchors = app.buttons["stationAnchorMenu"]
        anchors.tap()
        let toggle = app.buttons["favoriteStationToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        // Restore a known starting state if a previous simulator run stopped
        // before cleanup. Preserve any other station the rider saved.
        if toggle.label == "Remove from favorites" {
            toggle.tap()
            anchors.tap()
        }
        XCTAssertEqual(toggle.label, "Add to favorites")
        if app.buttons["Remove Home"].exists {
            app.buttons["Remove Home"].tap()
            anchors.tap()
        }
        app.buttons["Set as Home"].tap()
        anchors.tap()
        XCTAssertEqual(toggle.label, "Remove from favorites", "Assigning a station anchor also favorites it")
        detail.staticTexts["Wall St"].tap()

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 15))
        app.buttons["searchButton"].tap()
        let shortcut = app.buttons["savedPlace-Home"]
        XCTAssertTrue(shortcut.waitForExistence(timeout: 10))
        XCTAssertTrue(shortcut.label.contains("Wall St"))
        XCTAssertTrue(shortcut.label.contains("Routes: 4"), "Home must identify Wall St 419 after relaunch")
        XCTAssertFalse(shortcut.label.contains("Routes: 1"), "Wall St 230 is a different station")
        let shortcutCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shortcutCapture.name = "Home station shortcut after relaunch without location"
        shortcutCapture.lifetime = .keepAlways
        add(shortcutCapture)
        shortcut.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        let arrivals = app.collectionViews["stationArrivalsList"]
        XCTAssertTrue(arrivals.waitForExistence(timeout: 5))
        XCTAssertEqual(arrivals.value as? String, "419", "Home must open the saved 4 station after relaunch")
        XCTAssertTrue(app.buttons["directionsHere"].exists)
        anchors.tap()
        app.buttons["Remove Home"].tap()
        anchors.tap()
        XCTAssertEqual(toggle.label, "Remove from favorites", "Removing an anchor preserves the station favorite")
        detail.staticTexts["Wall St"].tap()
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(shortcut.waitForNonExistence(timeout: 5))

        // Empty Search must retain the starred station independently of Home and history.
        let searchList = app.collectionViews["stationList"]
        let savedStation = searchList.buttons["searchFavoriteStation-419"]
        let recentStation = searchList.buttons["recentStation-419"]
        let clearStations = app.buttons["clearRecentStations"]
        XCTAssertTrue(recentStation.waitForExistence(timeout: 10))
        XCTAssertTrue(clearStations.waitForExistence(timeout: 5))
        clearStations.tap()
        XCTAssertTrue(recentStation.waitForNonExistence(timeout: 5))
        XCTAssertTrue(clearStations.waitForNonExistence(timeout: 5))
        if !savedStation.exists {
            searchList.buttons["More favorite stations"].tap()
        }
        XCTAssertTrue(savedStation.waitForExistence(timeout: 5))
        XCTAssertTrue(savedStation.label.contains("Wall St"))
        let searchCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        searchCapture.name = "Favorite Wall St in Search after clearing recent stations"
        searchCapture.lifetime = .keepAlways
        add(searchCapture)
        savedStation.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(arrivals.waitForExistence(timeout: 5))
        XCTAssertEqual(arrivals.value as? String, "419", "Search must open the saved 4 station, not Wall St 230")
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        let nearby = app.buttons["nearbyButton"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 15))
        nearby.tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        app.buttons["Sheet Grabber"].doubleTap()
        let list = app.collectionViews["stationList"]
        let favorite = list.buttons["favoriteStation-419"]
        XCTAssertTrue(favorite.waitForExistence(timeout: 10))
        XCTAssertTrue(favorite.label.contains("Wall St"))
        let missingFix = list.descendants(matching: .any).matching(NSPredicate(format: "label IN %@", [
            "Location access is off", "Location unavailable", "Waiting for your location…",
        ])).firstMatch
        XCTAssertTrue(missingFix.waitForExistence(timeout: 5), "A saved station must open even without a usable location fix")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Saved Wall St in Nearby after relaunch without location"
        capture.lifetime = .keepAlways
        add(capture)
        favorite.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(arrivals.waitForExistence(timeout: 5))
        XCTAssertEqual(arrivals.value as? String, "419", "Nearby must open the same station after removing Home")
        anchors.tap()
        XCTAssertEqual(toggle.label, "Remove from favorites")
        toggle.tap()
        anchors.tap()
        XCTAssertEqual(toggle.label, "Add to favorites")
        detail.staticTexts["Wall St"].tap()
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        XCTAssertTrue(favorite.waitForNonExistence(timeout: 5))
        XCTAssertTrue(missingFix.exists)
    }

    @MainActor
    func testScheduledABranchesDistinguishStopsAndOpenFarRockaway() {
        let app = launchForMoreMenu(arguments: ["--ui-test-a-branches"])
        let more = app.buttons["moreButton"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        let lines = app.buttons["linesButton"]
        if lines.waitForExistence(timeout: 2) {
            lines.tap()
        } else {
            let named = app.buttons.matching(NSPredicate(format: "label == %@", "Lines"))
            XCTAssertEqual(named.count, 1)
            named.element.tap()
        }
        let route = app.buttons["line-A"]
        XCTAssertTrue(route.waitForExistence(timeout: 10))
        XCTAssertEqual(route.value as? String, "Inwood, Lefferts Boulevard or Far Rockaway")
        route.tap()

        let list = app.collectionViews["lineStationList"]
        let header = list.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", "A branches · Dec 26, 2026 schedule · Not live")
        ).firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 10))

        func daytime(_ origin: String, _ destination: String, _ count: Int) -> XCUIElement {
            list.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@",
                                              destination, "Daytime from \(origin) · \(count) stops")).element
        }
        let inwood = "Inwood-207 St"
        let lefferts = "Ozone Park-Lefferts Blvd"
        let far = "Far Rockaway-Mott Av"
        XCTAssertTrue(daytime(inwood, lefferts, 30).waitForExistence(timeout: 5))
        XCTAssertTrue(daytime(inwood, far, 36).waitForExistence(timeout: 5))
        let leffertsBranch = daytime(lefferts, inwood, 30)
        revealPlaceElement(leffertsBranch, in: list)
        leffertsBranch.tap()
        // Other disclosure headings also contain the terminal name while collapsed.
        let terminal = list.staticTexts["aGuideStop-BFA26GEN-A047-Saturday-00_072250_A..N54R-A65"]
        XCTAssertTrue(terminal.waitForExistence(timeout: 5))
        XCTAssertEqual(terminal.label, lefferts)
        XCTAssertFalse(list.buttons.matching(NSPredicate(format: "label == %@", lefferts)).firstMatch.exists)
        leffertsBranch.tap()
        XCTAssertTrue(terminal.waitForNonExistence(timeout: 5))

        let rockaway = daytime(far, inwood, 37)
        revealPlaceElement(rockaway, in: list)
        rockaway.tap()
        let station = list.buttons.matching(NSPredicate(format: "label == %@", far)).element
        revealPlaceElement(station, in: list)
        station.tap()
        XCTAssertTrue(app.navigationBars[far].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testLineBrowserOpensStationArrivalsAndDirections() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 20))
        app.buttons["moreButton"].tap()
        app.buttons["linesButton"].tap()
        let line = app.buttons["line-4"]
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        line.tap()
        let stops = app.collectionViews["lineStationList"]
        let alerts = stops.buttons["lineAlertsSummary"]
        XCTAssertTrue(alerts.waitForExistence(timeout: 10))
        XCTAssertTrue(alerts.label.contains("1 advisory"))
        XCTAssertTrue(alerts.label.contains("1 severe"))
        XCTAssertGreaterThanOrEqual(alerts.frame.height, 44)
        alerts.tap()
        let warning = stops.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Downtown 4 trains are delayed at Wall St")).firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(warning.label.contains("Reported alert display window"), "Line advisories must share the reported timing context")
        let alertCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        alertCapture.name = "4 line advisory before choosing a station"
        alertCapture.lifetime = .keepAlways
        add(alertCapture)
        alerts.tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "lineAlertsSummary")
        XCTAssertTrue(app.navigationBars["4 line"].exists)
        XCTAssertTrue(app.buttons["lineAlertsSummary"].label.contains("1 severe"))
        let wideAlerts = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        wideAlerts.name = "Expanded line advisory summary"
        wideAlerts.lifetime = .keepAlways
        add(wideAlerts)
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "lineAlertsSummary")
        let wall = stops.buttons["lineStation-419"]
        revealPlaceElement(wall, in: stops)
        XCTAssertTrue(wall.label.contains("Wall St"))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "4 line station browser"
        capture.lifetime = .keepAlways
        add(capture)
        wall.tap()
        let details = app.navigationBars["Wall St"]
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "directionsHere")
        XCTAssertTrue(details.waitForExistence(timeout: 5), "Keep the selected station across layout changes")
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "directionsHere")
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
        app.buttons["directionsHere"].tap()
        XCTAssertTrue(app.buttons["destinationPicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Wall St"))
        app.navigationBars["Directions"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(details.waitForExistence(timeout: 5))
        details.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(wall.waitForExistence(timeout: 5))
    }

    @MainActor
    func testLineBrowserRowsRemainReadableAtLargestTextAcrossLayouts() {
        checkLineBrowserRows(accessibilityText: true)
    }

    @MainActor
    func testLineBrowserRowsMoveFromSheetToExpandedPanel() {
        checkLineBrowserRows(accessibilityText: false)
    }

    @MainActor
    private func checkLineBrowserRows(accessibilityText: Bool) {
        let app = launchForMoreMenu(accessibilityText: accessibilityText)
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        guard let lines = moreAction(.lines, in: app) else { return }
        lines.tap()

        let list = app.collectionViews["lineList"]
        let line = app.buttons["line-4"]
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        // At the largest size the preceding 1 line can fill the visible sheet.
        revealPlaceElement(line, in: list, navigationBar: app.navigationBars["Lines"])
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertEqual(line.label, "4 line")
        XCTAssertGreaterThanOrEqual(line.frame.height, 44)
        XCTAssertTrue(line.isHittable)
        let compactEndpoints = line.value as? String
        XCTAssertEqual(compactEndpoints, "59 St to Wall St",
                       "The 4 line must announce both fixture endpoints in order")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(line.frame),
                      "The adaptive line row must stay within the compact cover")
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = accessibilityText ? "Compact Lines rows at accessibility XXXL" : "Compact Lines rows at default text"
        compact.lifetime = .keepAlways
        add(compact)

        XCUIDevice.shared.orientation = .landscapeLeft
        // Accessibility sizes keep the sheet even in landscape. Only the
        // default-size panel has its own trailing map toolbar.
        waitForLayout(in: app, expanded: true, readyControl: accessibilityText ? "Done" : "moreButton")
        XCTAssertEqual(app.buttons["Done"].exists, accessibilityText)
        if !accessibilityText {
            XCTAssertGreaterThan(list.frame.midX, app.windows.firstMatch.frame.midX)
        }
        XCTAssertTrue(app.navigationBars["Lines"].exists)
        revealPlaceElement(line, in: list, navigationBar: app.navigationBars["Lines"])
        XCTAssertGreaterThanOrEqual(line.frame.height, 44)
        XCTAssertTrue(line.isHittable)
        XCTAssertTrue(list.frame.intersects(line.frame))
        let viewport = list.frame
        let row = line.frame
        XCTAssertGreaterThanOrEqual(row.minX, viewport.minX)
        XCTAssertLessThanOrEqual(row.maxX, viewport.maxX)
        XCTAssertEqual(line.label, "4 line")
        XCTAssertEqual(line.value as? String, compactEndpoints, "Rotation must preserve both line endpoints")
        let landscape = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        landscape.name = accessibilityText ? "Landscape Lines sheet at accessibility XXXL" : "Expanded Lines panel at default text"
        landscape.lifetime = .keepAlways
        add(landscape)

        line.tap()
        XCTAssertTrue(app.navigationBars["4 line"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.collectionViews["lineStationList"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testStationShowsExpressOnlyServiceAdvisory() {
        let app = XCUIApplication()
        defer { XCUIDevice.shared.orientation = .portrait }
        for expanded in [false, true] {
            app.terminate()
            XCUIDevice.shared.orientation = expanded ? .landscapeLeft : .portrait
            app.launchArguments = ["--ui-test-fixture", "--ui-test-express-arrivals"]
            app.launch()
            waitForLayout(in: app, expanded: expanded)
            app.buttons["searchButton"].tap()
            let search = app.searchFields[unifiedSearchPrompt]
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            guard focusSearchField(search, in: app) else { return }
            search.typeText("Pelham Bay Park\n")
            selectSearchResult("601", query: "Pelham Bay Park", in: app)
            let alerts = app.buttons["stationAlertsSummary"]
            XCTAssertTrue(alerts.waitForExistence(timeout: 10), "A 6X-only advisory must appear at a station indexed under the base 6 route")
            XCTAssertTrue(alerts.label.contains("1 advisory"))
            XCTAssertGreaterThanOrEqual(alerts.frame.height, 44)
            alerts.tap()
            let warning = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "6 express trains are delayed at Pelham Bay Park")).firstMatch
            XCTAssertTrue(warning.waitForExistence(timeout: 5))
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = expanded ? "Expanded station express advisory" : "Compact station express advisory"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }

    @MainActor
    func testRecentStationPersistsAcrossRelaunchAndCanBeCleared() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        let searchButton = app.buttons["searchButton"]
        searchButton.tap()
        let field = app.searchFields[unifiedSearchPrompt]
        let recent = app.buttons["recentStation-127"]
        let clearHistory = app.buttons["clearRecentStations"]
        let stations = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "station-")).firstMatch
        XCTAssertTrue(stations.waitForExistence(timeout: 10))
        if clearHistory.exists {
            clearHistory.tap()
            XCTAssertTrue(clearHistory.waitForNonExistence(timeout: 5))
        }
        XCTAssertFalse(recent.exists)
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Times Square\n")
        let match = app.buttons["station-127"]
        XCTAssertTrue(match.waitForExistence(timeout: 10))
        XCTAssertTrue(match.label.contains("Times Sq-42 St"))
        let matches = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        matches.name = "Times Square search finds the Times Sq-42 St station"
        matches.lifetime = .keepAlways
        add(matches)
        selectSearchResult("127", query: "Times Square", in: app)
        let detail = app.navigationBars["Times Sq-42 St"]
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Times Square")
        XCTAssertFalse(recent.exists, "Recent stations appear only for an empty query")
        field.tap()
        let clearQuery = field.buttons["Clear text"]
        XCTAssertTrue(clearQuery.waitForExistence(timeout: 5))
        clearQuery.tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 10))

        app.terminate()
        app.launch()
        XCTAssertTrue(searchButton.waitForExistence(timeout: 15))
        searchButton.tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 10))
        XCTAssertTrue(recent.label.contains("Times Sq-42 St"))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Recent station in empty Search after relaunch"
        capture.lifetime = .keepAlways
        add(capture)
        recent.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        detail.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(clearHistory.waitForExistence(timeout: 5))
        clearHistory.tap()
        XCTAssertTrue(recent.waitForNonExistence(timeout: 5))
        XCTAssertFalse(clearHistory.exists)
        XCTAssertTrue(stations.exists, "Clearing recent stations must preserve station browsing")
    }

    @MainActor
    private func focusSearchField(_ field: XCUIElement, in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) -> Bool
    {
        // Hittability requires the field to exist. Avoid a separate remote existence
        // query consuming the readiness budget before XCTest measures hittability.
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: field)
        guard XCTWaiter.wait(for: [ready], timeout: 10) == .completed else {
            XCTFail("Search field did not become interactive", file: file, line: line)
            return false
        }
        // Activate the visible text area only once the native search field
        // is interactive, then require its keyboard before injecting text.
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        guard app.keyboards.firstMatch.waitForExistence(timeout: 10) else {
            XCTFail("Search did not present its keyboard: \(field.debugDescription)", file: file, line: line)
            return false
        }
        return true
    }

    @MainActor
    func testIdenticalPlaceOriginClearsRouteAndRecoversAcrossLayouts() {
        checkIdenticalPlaceOrigin(largeType: false)
    }

    @MainActor
    func testIdenticalPlaceOriginAtLargestType() {
        checkIdenticalPlaceOrigin(largeType: true)
    }

    @MainActor
    private func checkIdenticalPlaceOrigin(largeType: Bool) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-noguchi"]
        if largeType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Noguchi\n")
        let museum = app.buttons["placeResult-fixture-noguchi"]
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        museum.tap()

        func chooseOrigin(_ query: String, resultID: String) -> Bool {
            let origin = app.buttons["placeOriginPicker"]
            XCTAssertTrue(origin.waitForExistence(timeout: 10))
            revealPlaceElement(origin, in: app.collectionViews["placePreviewList"], downward: false)
            origin.tap()
            let search = app.searchFields[unifiedSearchPrompt]
            guard focusSearchField(search, in: app) else { return false }
            search.typeText(query + "\n")
            let result = app.buttons[resultID]
            // At accessibility sizes the address section can put the station
            // outside the List's realized rows. Scroll to its exact identity.
            revealPlaceElement(result, in: app.collectionViews.firstMatch)
            guard result.waitForExistence(timeout: 10) else { XCTFail("Origin result unavailable: \(resultID)"); return false }
            result.tap()
            return true
        }

        guard chooseOrigin("Wall", resultID: "stationChoice-419") else { return }
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@", "N/W"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        guard chooseOrigin("Noguchi", resultID: "placeOriginResult-fixture-noguchi") else { return }
        let title = app.staticTexts["Same place"]
        let found = title.waitForExistence(timeout: 10)
        XCTAssertTrue(found, "Identical endpoints must show the native same-endpoint state")
        guard found else { return }
        let recovery = app.staticTexts["Choose a different starting point to plan a trip."]
        revealPlaceElement(recovery, in: app.collectionViews["placePreviewList"])
        let before = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        before.name = "Identical place endpoints — largest text \(largeType)"
        before.lifetime = .keepAlways
        add(before)
        XCTAssertTrue(app.descendants(matching: .any)["samePlaceRoute"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["No starting station nearby"].exists)
        XCTAssertFalse(app.staticTexts["No walk required"].exists)
        expectation(for: NSPredicate(format: "value == %@", "The Noguchi Museum"), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "placeRouteOption-")).firstMatch.exists)

        if !largeType {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true, readyControl: "placeOriginPicker")
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            XCTAssertEqual(map.value as? String, "The Noguchi Museum")
            revealPlaceElement(recovery, in: app.collectionViews["placePreviewList"])
            let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            expanded.name = "Same-endpoint state in expanded native controls"
            expanded.lifetime = .keepAlways
            add(expanded)
            XCUIDevice.shared.orientation = .portrait
            waitForLayout(in: app, expanded: false, readyControl: "Done")
        }
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists, grabber.value as? String == "Half screen" {
            grabber.doubleTap()
        }
        let origin = app.buttons["placeOriginPicker"]
        revealPlaceElement(origin, in: app.collectionViews["placePreviewList"], downward: false)
        origin.tap()
        let from = app.navigationBars["From"]
        XCTAssertTrue(from.waitForExistence(timeout: 10))
        from.buttons.firstMatch.tap()
        XCTAssertTrue(title.waitForExistence(timeout: 10), "Cancelling origin editing must preserve the same-endpoint state")
        XCTAssertTrue(origin.label.contains("The Noguchi Museum"))
        guard chooseOrigin("Wall", resultID: "stationChoice-419") else { return }
        expectation(for: NSPredicate(format: "value CONTAINS %@", "N/W"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        XCTAssertTrue(origin.label.contains("Wall St"))
        XCTAssertFalse(app.descendants(matching: .any)["samePlaceRoute"].firstMatch.exists)
    }

    @MainActor
    func testPlaceSearchPreviewsSubwayAndWalkingFromManualStation() {
        checkPlaceSearchPreview(expanded: false)
    }

    @MainActor
    func testExpandedPlaceSearchPreview() {
        checkPlaceSearchPreview(expanded: true)
    }

    @MainActor
    private func checkPlaceSearchPreview(expanded: Bool) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = expanded ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        denyFreshMapLocation(in: app)
        let nearby = app.buttons["nearbyButton"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 20))
        nearby.tap()
        if expanded {
            XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["userLocationDot"].exists)
        } else {
            XCTAssertTrue(app.staticTexts["Location access is off"].firstMatch.waitForExistence(timeout: 10))
            app.buttons["Done"].tap()
        }
        waitForLayout(in: app, expanded: expanded)
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 10))
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(app.searchFields.count, 1)
        guard focusSearchField(field, in: app) else { return }
        field.typeText("550 Madison\n")
        let result = app.buttons["placeResult-fixture-550-madison"]
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        app.buttons["Save 550 Madison Avenue"].tap()
        app.buttons["Set as Home"].tap()
        let saved = app.buttons["savedPlace-Home"]
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        XCTAssertTrue(saved.label.contains("550 Madison"))
        let shortcutCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shortcutCapture.name = expanded ? "Expanded saved Home shortcut" : "Compact saved Home shortcut"
        shortcutCapture.lifetime = .keepAlways
        add(shortcutCapture)
        saved.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("Current Location"))
        let endpointsCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        endpointsCapture.name = expanded ? "Expanded route preview initial endpoints" : "Compact route preview initial endpoints"
        endpointsCapture.lifetime = .keepAlways
        add(endpointsCapture)
        origin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        let originCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        originCapture.name = expanded ? "Expanded From picker before search" : "Compact From picker before search"
        originCapture.lifetime = .keepAlways
        add(originCapture)
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("Wall\n")
        let chosen = app.buttons["stationChoice-419"]
        revealPlaceElement(chosen, in: app.collectionViews.firstMatch)
        recordPlaceTap(chosen, in: app.collectionViews.firstMatch, context: "Place origin station choice")
        chosen.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let originReturned = origin.waitForExistence(timeout: 10)
        XCTAssertTrue(originReturned)
        if !originReturned {
            recordPlaceSelectionFailure(context: "Origin did not return after the original ten-second wait", target: origin)
        }
        XCTAssertTrue(origin.label.contains("Wall St"))
        let list = app.collectionViews["placePreviewList"]
        if !expanded, (app.buttons["Sheet Grabber"].value as? String) == "Half screen" {
            app.buttons["Sheet Grabber"].doubleTap()
        }
        let optionsCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        optionsCapture.name = expanded ? "Expanded route options from Wall St" : "Compact route options from Wall St"
        optionsCapture.lifetime = .keepAlways
        add(optionsCapture)
        let leg = list.descendants(matching: .any)["placeTripLeg-4:N:419>629"].firstMatch
        revealPlaceElement(leg, in: list)
        XCTAssertTrue(leg.exists)
        let total = list.descendants(matching: .any)["placeWalkingTotal"].firstMatch
        revealPlaceElement(total, in: list)
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertTrue(list.descendants(matching: .any)["placeDestinationWalk"].firstMatch.label.contains("550 Madison"))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = expanded ? "Expanded place preview" : "Compact place preview"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["placeBackToSearch"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        app.buttons["Manage Home"].tap()
        app.buttons["Remove Home"].tap()
        XCTAssertTrue(saved.waitForNonExistence(timeout: 5))
        let recent = app.buttons["recentPlace-fixture-550-madison"]
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        let recentCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        recentCapture.name = expanded ? "Expanded recent destination" : "Compact recent destination"
        recentCapture.lifetime = .keepAlways
        add(recentCapture)
        recent.tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("Current Location"), "Reopening a recent destination starts a new editable trip")
        app.buttons["placeBackToSearch"].tap()
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        app.buttons["clearRecentPlaces"].tap()
        XCTAssertTrue(recent.waitForNonExistence(timeout: 5))
        XCTAssertTrue(field.exists)
    }

    @MainActor
    func testPlaceDestinationEditingPreservesManualOrigin() {
        checkPlaceDestinationEditing(expanded: false, largeType: false)
    }

    @MainActor
    func testPlaceDestinationEditingExpanded() {
        checkPlaceDestinationEditing(expanded: true, largeType: false)
    }

    @MainActor
    func testPlaceDestinationEditingAtLargestType() {
        checkPlaceDestinationEditing(expanded: false, largeType: true)
    }

    @MainActor
    private func checkPlaceDestinationEditing(expanded: Bool, largeType: Bool) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-noguchi"]
        if largeType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        guard let lifecycle = lifecycleProbe(for: app) else { return }
        defer { lifecycle.close() }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            guard alert.buttons["Don’t Allow"].exists else { return false }
            alert.buttons["Don’t Allow"].tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
        }
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Noguchi\n")
        let museum = app.buttons["placeResult-fixture-noguchi"]
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        museum.tap()
        let list = app.collectionViews["placePreviewList"]
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        revealPlaceElement(origin, in: list, downward: false)
        origin.tap()
        let fromSearch = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(fromSearch, in: app) else { return }
        fromSearch.typeText("55 Wall Street\n")
        let from = app.buttons["placeOriginResult-fixture-55-wall-street"]
        XCTAssertTrue(from.waitForExistence(timeout: 10))
        from.tap()
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "Noguchi", "Wall St"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let previousRoute = map.value as? String
        let destination = app.buttons["placeDestinationPicker"]

        func openDestination() -> Bool {
            revealPlaceElement(destination, in: list, downward: false)
            destination.tap()
            return app.navigationBars["To"].waitForExistence(timeout: 10)
        }
        func chooseDestination(_ query: String, id: String) -> Bool {
            guard openDestination() else { XCTFail("Destination picker did not open"); return false }
            let field = app.searchFields["Address or place"]
            guard focusSearchField(field, in: app) else { return false }
            field.typeText(query + "\n")
            let result = app.buttons["placeDestinationResult-" + id]
            guard result.waitForExistence(timeout: 10) else { XCTFail("Destination result missing"); return false }
            revealPlaceElement(result, in: app.collectionViews.firstMatch)
            result.tap()
            return destination.waitForExistence(timeout: 10)
        }

        // Dismissing an in-progress destination search keeps the current trip.
        XCTAssertTrue(openDestination())
        let toSearch = app.searchFields["Address or place"]
        guard focusSearchField(toSearch, in: app) else { return }
        toSearch.typeText("Madison\n")
        XCTAssertTrue(app.buttons["placeDestinationResult-fixture-550-madison"].waitForExistence(timeout: 10))
        let pickerCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        pickerCapture.name = "Native destination search — expanded \(expanded), largest text \(largeType)"
        pickerCapture.lifetime = .keepAlways
        add(pickerCapture)
        // Active native search exposes its own Close button before navigation
        // Back. End search, then explicitly leave the endpoint picker.
        let closeSearch = app.navigationBars["To"].buttons["Close"]
        if closeSearch.exists {
            closeSearch.tap()
        }
        let back = app.navigationBars["To"].buttons["BackButton"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        XCTAssertEqual(map.value as? String, previousRoute)

        guard chooseDestination("Madison", id: "fixture-550-madison") else { return }
        XCTAssertTrue(destination.label.contains("550 Madison Avenue"))
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND NOT value CONTAINS %@", "550 Madison Avenue", "Wall St", "Noguchi"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let updatedRoute = map.value as? String
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Edited native destination — expanded \(expanded), largest text \(largeType)"
        capture.lifetime = .keepAlways
        add(capture)
        // Choosing the existing destination is also a no-op for route selection.
        guard chooseDestination("Madison", id: "fixture-550-madison") else { return }
        XCTAssertEqual(map.value as? String, updatedRoute)
        enterBackground(in: app, probe: lifecycle)
        app.activate()
        XCTAssertTrue(destination.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        XCTAssertTrue(destination.label.contains("550 Madison Avenue"))
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "550 Madison Avenue", "Wall St"), evaluatedWith: map)
        waitForExpectations(timeout: 15)

        // A replacement equal to From removes the old route and can recover.
        guard chooseDestination("55 Wall Street", id: "fixture-55-wall-street") else { return }
        XCTAssertTrue(app.staticTexts["Same place"].waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        expectation(for: NSPredicate(format: "value == %@", "55 Wall Street"), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        guard chooseDestination("Madison", id: "fixture-550-madison") else { return }
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "550 Madison Avenue", "Wall St"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        app.buttons["placeBackToSearch"].tap()
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        XCTAssertEqual(search.value as? String, "Noguchi", "Endpoint editing keeps the original Search visit")
    }

    @MainActor
    func testMuseumTransferShowsBothServicesAndInterchangeOnMainMap() {
        checkMuseumTransfer(expanded: true, largestText: false)
    }

    @MainActor
    func testMuseumTransferRetainsBoardingChoiceAtLargestText() {
        checkMuseumTransfer(expanded: false, largestText: true)
    }

    @MainActor
    private func checkMuseumTransfer(expanded: Bool, largestText: Bool) {
        let app = launchForMoreMenu(accessibilityText: largestText, arguments: ["--ui-test-noguchi"])
        defer { XCUIDevice.shared.orientation = .portrait }
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
        }
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Noguchi\n")
        let museum = app.buttons["placeResult-fixture-noguchi"]
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        museum.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 5))
        origin.tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("55 Wall Street\n")
        let address = app.buttons["placeOriginResult-fixture-55-wall-street"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 5))
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        let list = app.collectionViews["placePreviewList"]
        let inbound = "4:N:419>629"
        let outbound = "N:N:R11>R05"
        let choice = list.buttons["placeRouteOption-419>R05:\(inbound)|\(outbound)"]
        revealPlaceElement(choice, in: list)
        XCTAssertTrue(choice.label.contains("4 → N/W"), "Route bullets must retain the ordered transfer services")
        let routeOptions = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        routeOptions.name = "Ordered native route bullets for the Lexington Av transfer"
        routeOptions.lifetime = .keepAlways
        add(routeOptions)
        choice.tap()
        let map = nativeMap(in: app)
        let interchange = "Change to N/W at Lexington Av/59 St"
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@ AND value CONTAINS %@", interchange, "Wall St", "Broadway"), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        let access = list.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Walk to Wall St", "4 min")
        ).firstMatch
        revealPlaceElement(access, in: list)
        XCTAssertTrue(access.exists, "The 210-second fixture walk connects 55 Wall Street to Wall St")
        let ride4 = list.descendants(matching: .any)["placeTripLeg-\(inbound)"].firstMatch
        revealPlaceElement(ride4, in: list)
        XCTAssertTrue(ride4.label.contains("Wall St") && ride4.label.contains("Lexington Av/59 St"))
        let firstPrediction = list.descendants(matching: .any)["placeDeparture-\(inbound)"].firstMatch
        revealPlaceElement(firstPrediction, in: list)
        XCTAssertTrue(firstPrediction.label.contains("Next 4 boarding prediction: 3 min."))
        XCTAssertTrue(firstPrediction.label.contains("After the estimated walk and entry: 4 in 9 min from now."))
        let predictionCapture = XCTAttachment(screenshot: app.screenshot())
        predictionCapture.name = "Wall St platform prediction and later train after the walk"
        predictionCapture.lifetime = .keepAlways
        add(predictionCapture)
        let change = list.descendants(matching: .any)["placeTransferStep"].firstMatch
        revealPlaceElement(change, in: list)
        XCTAssertTrue(change.label.contains(interchange))
        XCTAssertTrue(change.label.localizedCaseInsensitiveContains("in-station signs"))
        XCTAssertFalse(list.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Walk to Lexington Av/59 St")).firstMatch.exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Wall St to Noguchi Museum with Lexington Av transfer on the main map"
        capture.lifetime = .keepAlways
        add(capture)
        let rideNW = list.descendants(matching: .any)["placeTripLeg-\(outbound)"].firstMatch
        revealPlaceElement(rideNW, in: list)
        XCTAssertTrue(rideNW.label.contains("Lexington Av/59 St") && rideNW.label.contains("Ride to Broadway"))
        XCTAssertFalse(rideNW.label.contains("Northbound"))
        let transferPrediction = list.descendants(matching: .any)["placeDeparture-\(outbound)"].firstMatch
        revealPlaceElement(transferPrediction, in: list)
        XCTAssertEqual(transferPrediction.label, "Next N departure at the transfer platform: 17 min from now. Train destination: 30 Av")
        let selectedRoute = map.value as? String
        XCTAssertTrue(selectedRoute?.contains("Noguchi") == true)
        if expanded {
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(app.buttons["collapseRoutePanel"].waitForExistence(timeout: 10))
        }
        let hide = app.buttons["collapseRoutePanel"]
        let restore = app.buttons["restoreRoutePanel"]
        let clear = app.buttons["clearMapRoute"]
        hide.tap()
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertTrue(restore.label.contains("Noguchi"))
        XCTAssertEqual(clear.label, "Clear route")
        XCTAssertLessThanOrEqual(restore.frame.maxX, clear.frame.minX)
        XCTAssertEqual(map.value as? String, selectedRoute)
        let collapsed = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        collapsed.name = largestText ? "Noguchi collapsed at largest text" : "Noguchi collapsed after narrowing"
        collapsed.lifetime = .keepAlways
        add(collapsed)
        restore.tap()
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        XCTAssertEqual(map.value as? String, selectedRoute)
        // The retained list can reopen below the choices at the transfer.
        // Start from the origin so a lazy, offscreen choice has a known direction.
        revealPlaceElement(origin, in: list, downward: false, returningToOrigin: largestText)
        XCTAssertTrue(origin.label.contains("55 Wall Street"))
        revealPlaceElement(choice, in: list)
        XCTAssertEqual(choice.value as? String, "Selected")
        if largestText {
            hide.tap()
            XCTAssertTrue(restore.waitForExistence(timeout: 5))
            clear.tap()
            XCTAssertTrue(restore.waitForNonExistence(timeout: 5))
            XCTAssertFalse((map.value as? String ?? "").contains("Noguchi"))
            return
        }
        revealPlaceElement(origin, in: list, downward: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "placeOriginPicker")
        XCTAssertEqual(map.value as? String, selectedRoute)
        app.buttons["placeBackToSearch"].tap()
        XCTAssertTrue(museum.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Noguchi")
    }

    @MainActor
    func testStationRouteChoicesNameInterchanges() {
        checkStationRouteInterchanges(expanded: false, largeType: false)
    }

    @MainActor
    func testStationRouteChoicesNameInterchangesAtLargestType() {
        checkStationRouteInterchanges(expanded: false, largeType: true)
    }

    @MainActor
    func testStationRouteChoicesNameInterchangesExpanded() {
        checkStationRouteInterchanges(expanded: true, largeType: false)
    }

    @MainActor
    private func checkStationRouteInterchanges(expanded: Bool, largeType: Bool) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-route-interchanges"]
        if largeType {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true, readyControl: "originPicker")
        }
        let origin = app.buttons["originPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        origin.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Wall\n")
        selectStationResult("419", query: "Wall", in: app)
        // The two pushed pickers share a search prompt. Let the origin picker
        // leave the hierarchy before focusing the destination's field.
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
        app.buttons["destinationPicker"].tap()
        XCTAssertTrue(app.navigationBars["To station"].waitForExistence(timeout: 10))
        let destinationField = app.searchFields["Search subway stations"]
        XCTAssertTrue(destinationField.waitForExistence(timeout: 10))
        guard focusSearchField(destinationField, in: app) else { return }
        destinationField.typeText("Astoria\n")
        selectStationResult("R03", query: "Astoria", in: app)
        let list = app.collectionViews["directionsList"]
        let union = app.buttons["tripPlan-4:N:419>635|N:N:R20>R03"]
        let lexington = app.buttons["tripPlan-4:N:419>629|N:N:R11>R03"]
        revealPlaceElement(union, in: list)
        XCTAssertTrue(union.label.contains("Change to N/W at 14 St-Union Sq"))
        let unionCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        unionCapture.name = "Union Square route choice — expanded \(expanded), largest type \(largeType)"
        unionCapture.lifetime = .keepAlways
        add(unionCapture)
        revealPlaceElement(lexington, in: list, navigationBar: app.navigationBars["Directions"],
                           avoidSheetToolbar: true)
        let instruction = "Change to N/W at Lexington Av/59 St"
        XCTAssertTrue(lexington.label.contains(instruction))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Lexington route choice — expanded \(expanded), largest type \(largeType)"
        capture.lifetime = .keepAlways
        add(capture)
        lexington.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 10))
        let transfer = app.descendants(matching: .any)["stationTripTransfer"].firstMatch
        revealPlaceElement(transfer, in: app.collectionViews.firstMatch)
        XCTAssertTrue(transfer.label.contains(instruction))
        let showMap = app.buttons["showStationRouteOnMap"]
        XCTAssertTrue(showMap.waitForExistence(timeout: 5))
        XCTAssertTrue(showMap.isHittable, "The native map toolbar action must remain reachable while the itinerary is scrolled")
        XCTAssertEqual(showMap.label, "Show route on map")
        let mapAction = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        mapAction.name = "Native map action while scrolled — expanded \(expanded), largest type \(largeType)"
        mapAction.lifetime = .keepAlways
        add(mapAction)
        showMap.tap()
        assertStationMapSummary(instruction, in: app)
        let endpoints = ["Board at Wall St", "Arrive at Astoria Blvd"]
        assertStationEndpoints(endpoints, in: app, expanded: expanded)
        app.buttons["clearMapRoute"].tap()
        assertStationEndpointsCleared(endpoints + [instruction], in: app)
    }

    @MainActor
    func testManualStationItineraryFitsExposedCompactMap() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-noguchi"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Noguchi\n")
        let museum = app.buttons["placeResult-fixture-noguchi"]
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        museum.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        origin.tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(picker.waitForExistence(timeout: 10))
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("Wall\n")
        let station = app.buttons["stationChoice-419"]
        revealPlaceElement(station, in: app.collectionViews.firstMatch)
        station.tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("Wall St"))
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "Noguchi", "Wall St"), evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let header = app.navigationBars["StandClear"]
        let sheetHeader = app.navigationBars["Route preview"]
        XCTAssertTrue(header.exists)
        XCTAssertTrue(sheetHeader.exists)
        XCTAssertGreaterThan(header.frame.height, 0)
        XCTAssertGreaterThan(sheetHeader.frame.height, 0)
        let labels = ["The Noguchi Museum", "Wall St", "Change to N/W at Lexington Av/59 St"]
        var framingObservations: [String] = []
        let framingDeadline = ProcessInfo.processInfo.systemUptime + 8
        let fitted = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let snapshot = self.geometrySnapshot(in: app, observations: &framingObservations) else { return false }
            let headers = snapshot.elements.filter { $0.elementType == .navigationBar && ($0.identifier == "StandClear" || $0.label == "StandClear") }
            let sheets = snapshot.elements.filter { $0.elementType == .navigationBar && ($0.identifier == "Route preview" || $0.label == "Route preview") }
            framingObservations.append("headers=\(headers.map(\.frame)), sheets=\(sheets.map(\.frame))")
            guard headers.count == 1, sheets.count == 1, let headerFrame = headers.first?.frame, let sheetFrame = sheets.first?.frame,
                  headerFrame.height > 0, sheetFrame.height > 0 else { return false }
            let mapFrame = snapshot.map.frame
            var fits = true
            for label in labels {
                let pins = snapshot.descendants.filter { $0.label == label }
                framingObservations.append("\(label): frames=\(pins.map(\.frame))")
                if pins.isEmpty {
                    fits = false
                }
                for pin in pins {
                    let frame = pin.frame
                    if !(frame.width > 0 && frame.height > 0 &&
                        frame.minY > headerFrame.maxY && frame.maxY < sheetFrame.minY &&
                        frame.minX >= mapFrame.minX && frame.maxX <= mapFrame.maxX)
                    {
                        fits = false
                    }
                }
            }
            let end = ProcessInfo.processInfo.systemUptime
            framingObservations.append("fit verdict=\(fits), end=\(end), deadline=\(framingDeadline)")
            return fits && end <= framingDeadline
        } }
        // Allow native sheet dismissal and camera framing to settle. The old
        // top-safe-area override leaves these pins behind the header indefinitely.
        let fit = XCTNSPredicateExpectation(predicate: fitted, object: map)
        let result = XCTWaiter.wait(for: [fit], timeout: 8)
        XCTAssertEqual(result, .completed, "Boarding, transfer, and destination pins must fit between the header and route sheet")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Manual Wall St origin initial compact itinerary framing"
        capture.lifetime = .keepAlways
        add(capture)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "Compact itinerary accessibility geometry"
        tree.lifetime = .keepAlways
        add(tree)
        let observations = XCTAttachment(string: framingObservations.joined(separator: "\n"))
        observations.name = "Compact itinerary in-wait framing observations"
        observations.lifetime = .keepAlways
        add(observations)
        XCTAssertFalse(map.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Board at Wall St")).firstMatch.exists,
                       "Place journeys must retain their existing platform marker rather than duplicate station-only endpoints")
    }

    @MainActor
    func testNoguchiMuseumOptionsOnCompactMap() {
        checkMuseumRouteOptions(expanded: false)
    }

    @MainActor
    func testNoguchiMuseumOptionsOnExpandedMap() {
        checkMuseumRouteOptions(expanded: true)
    }

    @MainActor
    private func checkMuseumRouteOptions(expanded: Bool) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        func provideFix() {
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        }
        provideFix()
        defer {
            XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        app.launchArguments = ["--ui-test-fixture", "--ui-test-noguchi"]
        app.launch()
        grantFreshMapLocation(in: app)
        let dot = app.descendants(matching: .any)["userLocationDot"].firstMatch
        XCTAssertTrue(dot.waitForExistence(timeout: 30))
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
        }
        let search = app.buttons["searchButton"]
        if expanded {
            // Exercise the visible button center in the settled landscape window.
            let window = app.windows.firstMatch
            let bounds = window.frame
            let frame = search.frame
            guard search.isHittable, bounds.contains(frame), frame.midX > bounds.midX,
                  frame.width >= 44, frame.height >= 44 else {
                return XCTFail("Expanded Search unavailable: \(frame) in \(bounds)")
            }
            XCTContext.runActivity(named: "Tap expanded Search center: \(frame) in \(bounds)") { _ in
                window.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX - bounds.minX, dy: frame.midY - bounds.minY)).tap()
            }
        } else {
            search.tap()
        }
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Noguchi\n")
        let museum = app.buttons["placeResult-fixture-noguchi"]
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        provideFix()
        museum.tap()
        let list = app.collectionViews["placePreviewList"]
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("Current Location"))
        let map = nativeMap(in: app)
        let mapped = NSPredicate(format: "value CONTAINS %@ AND value CONTAINS %@", "Noguchi", "N/W")
        expectation(for: mapped, evaluatedWith: map)
        waitForExpectations(timeout: 15)
        let firstSummary = map.value as? String
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = expanded ? "Expanded Noguchi Museum route on main map" : "Compact Noguchi Museum route on interactive main map"
        capture.lifetime = .keepAlways
        add(capture)
        if expanded {
            XCTAssertGreaterThan(list.frame.midX, app.windows.firstMatch.frame.midX)
        } else {
            let window = app.windows.firstMatch
            XCTAssertGreaterThan(list.frame.minY, window.frame.height * 0.3, "The compact route card must expose the main map")
            // The destination pin belongs to the selected itinerary and stays
            // present independently of Core Location updates.
            let pin = map.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "The Noguchi Museum")).firstMatch
            XCTAssertTrue(pin.waitForExistence(timeout: 5))
            let priorX = pin.frame.midX
            let start = window.coordinate(withNormalizedOffset: CGVector(dx: 0.30, dy: 0.34))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: window.frame.width * 0.23, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            let moved = NSPredicate { _, _ in MainActor.assumeIsolated { pin.exists && pin.frame.midX - priorX > 8 } }
            expectation(for: moved, evaluatedWith: pin)
            waitForExpectations(timeout: 8)
            XCTAssertTrue(list.exists)
            XCTAssertEqual(map.value as? String, firstSummary)
            XCTAssertTrue(list.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND value == %@", "placeRouteOption-", "Selected")).firstMatch.exists)
        }
        // Use an independently identified alighting platform. Other rows can
        // be reordered as their walking durations finish loading.
        provideFix()
        let target = firstSummary?.hasSuffix(", 36 Av") == true ? "R05" : "R06"
        let legID = "N:N:R16>\(target)"
        let alternative = list.buttons["placeRouteOption-127>\(target):\(legID)"]
        revealPlaceElement(alternative, in: list)
        recordPlaceTap(alternative, in: list, context: "Museum alternative route choice")
        alternative.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        expectation(for: NSPredicate(format: "value == %@", "Selected"), evaluatedWith: alternative)
        let failuresBeforeSelectionWait = testRun?.failureCount ?? 0
        waitForExpectations(timeout: 8)
        if (testRun?.failureCount ?? 0) > failuresBeforeSelectionWait {
            recordPlaceSelectionFailure(context: "Original eight-second selection wait recorded a failure", target: alternative)
        }
        let changed = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let summary = map.value as? String else { return false }
            return summary.contains("Noguchi") && summary.contains("N/W") && summary != firstSummary
        } }
        expectation(for: changed, evaluatedWith: map)
        waitForExpectations(timeout: 10)
        let alighting = (map.value as? String)?.components(separatedBy: ", ").last ?? ""
        XCTAssertTrue(["Broadway", "36 Av", "30 Av", "39 Av-Dutch Kills", "Queensboro Plaza"].contains(alighting))
        if !expanded, (app.buttons["Sheet Grabber"].value as? String) == "Half screen" {
            app.buttons["Sheet Grabber"].doubleTap()
        }
        let leg = list.descendants(matching: .any)["placeTripLeg-\(legID)"].firstMatch
        revealPlaceElement(leg, in: list)
        XCTAssertTrue(leg.label.contains(alighting), "The card and main map must identify the same alighting station")
        let boarding = list.descendants(matching: .any)["placeDeparture-\(legID)"].firstMatch
        revealPlaceElement(boarding, in: list)
        XCTAssertTrue(boarding.label.contains("Next N boarding prediction"), "Use a matching northbound platform and route")
        let walk = list.descendants(matching: .any)["placeDestinationWalk"].firstMatch
        revealPlaceElement(walk, in: list)
        XCTAssertTrue(walk.label.contains("Noguchi"))
        let total = list.descendants(matching: .any)["placeTripTimeEstimate"].firstMatch
        revealPlaceElement(total, in: list)
        let selection = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        selection.name = expanded ? "Expanded museum alternate itinerary" : "Compact museum alternate itinerary"
        selection.lifetime = .keepAlways
        add(selection)
        if !expanded {
            provideFix()
            revealPlaceElement(origin, in: list, downward: false)
            origin.tap()
            let picker = app.searchFields[unifiedSearchPrompt]
            XCTAssertTrue(picker.waitForExistence(timeout: 5))
            guard focusSearchField(picker, in: app) else { return }
            picker.typeText("49 St\n")
            let manual = app.buttons["stationChoice-R15"]
            revealPlaceElement(manual, in: app.collectionViews.firstMatch)
            manual.tap()
            XCTAssertTrue(origin.waitForExistence(timeout: 5))
            XCTAssertTrue(origin.label.contains("49 St"))
            expectation(for: NSPredicate(format: "value CONTAINS %@", "49 St"), evaluatedWith: map)
            waitForExpectations(timeout: 10)
            origin.tap()
            let useLocation = app.buttons["placeOriginCurrentLocation"]
            XCTAssertTrue(useLocation.waitForExistence(timeout: 5))
            provideFix()
            useLocation.tap()
            XCTAssertTrue(origin.waitForExistence(timeout: 5))
            XCTAssertTrue(origin.label.contains("Current Location"))
        }
        app.buttons["placeBackToSearch"].tap()
        XCTAssertTrue(museum.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "Noguchi")
    }

    @MainActor
    func testTottenvillePlaceSearchAndWalkingPreview() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-staten-island"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["searchButton"].tap()
        let search = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Tottenville destination\n")
        let place = app.buttons["placeResult-fixture-tottenville"]
        XCTAssertTrue(place.waitForExistence(timeout: 10), "A destination near the existing SI terminus must not be filtered out")
        place.tap()
        let origin = app.buttons["placeOriginPicker"]
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        origin.tap()
        let picker = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        guard focusSearchField(picker, in: app) else { return }
        picker.typeText("Tottenville\n")
        let station = app.buttons["stationChoice-S09"]
        revealPlaceElement(station, in: app.collectionViews.firstMatch)
        station.tap()
        XCTAssertTrue(origin.waitForExistence(timeout: 10))
        XCTAssertTrue(origin.label.contains("Tottenville"))
        let list = app.collectionViews["placePreviewList"]
        if app.buttons["Sheet Grabber"].value as? String == "Half screen" {
            app.buttons["Sheet Grabber"].doubleTap()
        }
        let walk = list.descendants(matching: .any)["placeDestinationWalk"].firstMatch
        revealPlaceElement(walk, in: list)
        XCTAssertTrue(walk.label.contains("Tottenville destination"))
        let total = list.descendants(matching: .any)["placeWalkingTotal"].firstMatch
        revealPlaceElement(total, in: list)
        XCTAssertTrue(total.label.contains("3 min"), "The confirmed fixture walk should supply its duration")
        XCTAssertFalse(app.staticTexts["No usable walking connection"].exists)
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Tottenville walking preview in compact presentation"
        compact.lifetime = .keepAlways
        add(compact)
        revealPlaceElement(origin, in: list, downward: false)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "placeOriginPicker")
        revealPlaceElement(total, in: list)
        XCTAssertTrue(total.label.contains("3 min"))
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Tottenville walking preview in expanded presentation"
        expanded.lifetime = .keepAlways
        add(expanded)
    }

    @MainActor
    private func placeToolbarFrames(in app: XCUIApplication, intersecting bounds: CGRect? = nil, below top: CGFloat? = nil) -> [CGRect]? {
        let start = ProcessInfo.processInfo.systemUptime
        var observations: [String] = []
        defer {
            observations.append("start=\(start), end=\(ProcessInfo.processInfo.systemUptime)")
            recordGeometryObservations(observations, context: "Native place toolbar coverage")
        }
        let identifiers = ["searchButton", "nearbyButton", "moreButton"]
        // Preserve live hit testing; snapshot presence alone is insufficient.
        let visible = identifiers.filter { app.buttons[$0].exists && app.buttons[$0].isHittable }
        observations.append("Live-visible controls: \(visible)")
        guard !visible.isEmpty else { return [] }
        do {
            let root = try app.snapshot()
            guard root.elementType == .application else { return nil }
            let elements = snapshotElements(root)
            func valid(_ frame: CGRect) -> Bool {
                !frame.isNull && !frame.isInfinite && frame.width > 0 && frame.height > 0
            }
            let windows = elements.filter { $0.elementType == .window && valid($0.frame) }.map(\.frame)
            var paths: [String: [[any XCUIElementSnapshot]]] = [:]
            func visit(_ element: any XCUIElementSnapshot, ancestors: [any XCUIElementSnapshot]) {
                if element.elementType == .button, visible.contains(element.identifier) {
                    paths[element.identifier, default: []].append(ancestors + [element])
                }
                for child in element.children {
                    visit(child, ancestors: ancestors + [element])
                }
            }
            visit(root, ancestors: [])
            var frames: [CGRect] = []
            for identifier in visible {
                guard let matches = paths[identifier], matches.count == 1,
                      let control = matches[0].last, valid(control.frame),
                      let windowHeight = windows.filter({ $0.contains(control.frame) }).map(\.height).min() else { return nil }
                let backings = matches[0].filter {
                    ($0.elementType == .other || $0.elementType == .toolbar) && valid($0.frame)
                        && $0.frame.contains(control.frame) && $0.frame.height < windowHeight
                        && ($0.frame.width > control.frame.width || $0.frame.height > control.frame.height)
                        && !self.snapshotElements($0).contains { $0.elementType == .collectionView }
                }
                observations.append("\(identifier): control=\(control.frame), backing ancestors=\(backings.map(\.frame))")
                guard !backings.isEmpty else { return nil }
                frames.append(control.frame)
                for backing in backings {
                    let frame = backing.frame
                    // Retain the existing content/nav/full-height exclusions.
                    if let bounds, let top,
                       !frame.intersects(bounds) || frame.minY <= top || frame.height >= bounds.height
                    {
                        continue
                    }
                    frames.append(frame)
                }
            }
            return frames
        } catch {
            observations.append("Snapshot unavailable: \(error)")
            return nil
        }
    }

    @MainActor
    private func recordPlaceTap(_ target: XCUIElement, in list: XCUIElement, context: String) {
        let app = XCUIApplication()
        var frames = ["UTC: \(Date().ISO8601Format())", "Target: \(target.frame)", "List: \(list.frame)"]
        for identifier in ["searchButton", "nearbyButton", "moreButton"] {
            let control = app.buttons[identifier]
            frames.append("\(identifier): \(control.exists ? String(describing: control.frame) : "absent")")
        }
        frames.append("Native toolbar containers: \(String(describing: placeToolbarFrames(in: app)))")
        let keyboard = app.keyboards.firstMatch
        frames.append("Keyboard: \(keyboard.exists ? String(describing: keyboard.frame) : "absent")")
        let geometry = XCTAttachment(string: frames.joined(separator: "\n"))
        geometry.name = context + " — pre-tap geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = context + " — exposed target before one tap"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    private func recordPlaceSelectionFailure(context: String, target: XCUIElement) {
        let app = XCUIApplication()
        // These post-failure observations are independent of the original
        // failed wait. Later recovery never changes that verdict.
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = context
        capture.lifetime = .keepAlways
        add(capture)
        let exists = target.exists
        var observations = ["UTC: \(Date().ISO8601Format())", context,
                            "Target exists after failure: \(exists)"]
        if exists {
            observations.append("Target value after failure: \(String(describing: target.value))")
        }
        observations.append("Root list after failure: \(app.collectionViews["placePreviewList"].exists)")
        observations.append("Navigation titles after failure: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier))")
        observations.append("Query after failure: \(String(describing: app.searchFields.firstMatch.exists ? app.searchFields.firstMatch.value : nil))")
        let detail = XCTAttachment(string: observations.joined(separator: "\n"))
        detail.name = context + " — independent post-failure observations"
        detail.lifetime = .keepAlways
        add(detail)
    }

    @MainActor
    private func revealPlaceElement(_ element: XCUIElement, in list: XCUIElement, downward: Bool = true,
                                    returningToOrigin: Bool = false, navigationBar: XCUIElement? = nil,
                                    avoidSheetToolbar: Bool = false, transferRetry: Bool = false,
                                    file: StaticString = #filePath, line: UInt = #line)
    {
        let app = XCUIApplication()
        // Trip details has a pinned navigation bar too. A row underneath it
        // needs a drag toward the top, even if it is inside the list frame.
        let tripDetails = app.navigationBars["Trip details"]
        let nav = navigationBar ?? (tripDetails.exists ? tripDetails
            : app.navigationBars["From"].exists ? app.navigationBars["From"] : app.navigationBars["Route preview"])
        var towardBottom = downward
        for _ in 0 ..< 18 {
            let bounds = list.frame
            let top = nav.exists ? max(bounds.minY, nav.frame.maxY) : bounds.minY
            var bottom = bounds.maxY
            guard let toolbarFrames = placeToolbarFrames(in: app, intersecting: bounds, below: top) else {
                XCTFail("Native toolbar coverage is unavailable", file: file, line: line)
                recordPlaceSelectionFailure(context: "Place row toolbar coverage unavailable", target: element)
                return
            }
            for frame in toolbarFrames where frame.intersects(bounds) && frame.minY > top && frame.height < bounds.height {
                bottom = min(bottom, frame.minY)
            }
            // Directions can have a bottom toolbar even when the map
            // controls are hidden. A tall row can be hittable above it
            // while XCTest's default center tap lands on the toolbar.
            if avoidSheetToolbar {
                for toolbar in app.toolbars.allElementsBoundByIndex {
                    let frame = toolbar.frame
                    if frame.intersects(bounds), frame.minY > top, frame.width > bounds.width / 2 {
                        bottom = min(bottom, frame.minY)
                    }
                }
            }
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists {
                let keyboardFrame = keyboard.frame
                if keyboardFrame.intersects(bounds) {
                    bottom = min(bottom, keyboardFrame.minY)
                }
            }
            if transferRetry {
                // Allow one stationary re-read before scrolling an unframed row.
                var sample = try? element.snapshot()
                if sample?.frame.isEmpty != false || sample?.frame.midX.isFinite != true {
                    sample = try? element.snapshot()
                }
                if let sample, sample.elementType == .button, sample.isEnabled,
                   sample.label == "Retry arrivals", !sample.frame.isEmpty, !sample.frame.isInfinite,
                   sample.frame.midX.isFinite, sample.frame.midY.isFinite {
                    let frame = sample.frame
                    if bounds.contains(frame), frame.minY >= top, frame.maxY <= bottom,
                       app.windows.firstMatch.frame.contains(frame) {
                        guard frame.width >= 44, frame.height >= 44 else {
                            return XCTFail("Undersized transfer Retry \(frame)", file: file, line: line)
                        }
                        guard let current = try? element.snapshot(), current.frame == frame,
                              current.identifier == sample.identifier, current.isEnabled else { continue }
                        if element.isHittable { return }
                        continue
                    }
                    towardBottom = frame.maxY > bottom
                }
            } else if element.exists {
                let frame = element.frame
                if !frame.isNull, !frame.isInfinite, frame.width > 0, frame.height > 0 {
                    if frame.midY > top, frame.midY < bottom, bounds.contains(CGPoint(x: frame.midX, y: frame.midY)),
                       app.windows.firstMatch.frame.contains(CGPoint(x: frame.midX, y: frame.midY)),
                       // Read-only rows do not need activation points. XCTest
                       // can expose their text even when there is no tap target.
                       element.elementType != .button || element.isHittable
                    {
                        return
                    }
                    towardBottom = frame.midY >= top
                }
            }
            // End the drag at rest. A default flick can leap over the entire
            // route list in the short landscape control region.
            let exposedHeight = bottom - top
            guard exposedHeight > 0 else {
                XCTFail("No list content is exposed between native controls", file: file, line: line)
                return
            }
            // At largest text, alternate routes can each occupy nearly a screen.
            // Only take longer strides toward the first row, which cannot scroll past the top.
            let longDrag = returningToOrigin && !towardBottom
            let startY = top + exposedHeight * (longDrag ? 0.25 : (towardBottom ? 0.78 : 0.48))
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
                .withOffset(CGVector(dx: 0, dy: startY - bounds.minY))
            let distance = longDrag ? exposedHeight * 0.55 : min(exposedHeight * 0.3, 150)
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 0, dy: towardBottom ? -distance : distance)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTFail("Could not reveal \(element) in the current route panel", file: file, line: line)
    }

    @MainActor
    func testMapKitLaunchIgnoresLegacyProviderAndKeepsNativeControls() {
        let app = XCUIApplication()
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        // Launch arguments override the same defaults key used by earlier builds.
        // Neither a fresh launch nor an old Mapbox preference may gate the map.
        for legacyPreference in [false, true] {
            app.terminate()
            app.launchArguments = ["--ui-test-fixture"] + (legacyPreference ? ["-mapProvider", "Mapbox"] : [])
            app.launch()
            XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 15))
            activatePermissionPrompt(in: app)
            XCTAssertTrue(app.descendants(matching: .any)["appleTransitMap"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.descendants(matching: .any)["mapboxConfigurationUnavailable"].exists)
            XCTAssertTrue(app.buttons["searchButton"].exists)
            XCTAssertTrue(app.buttons["nearbyButton"].exists)
            app.buttons["moreButton"].tap()
            XCTAssertFalse(app.descendants(matching: .any)["mapProviderPicker"].exists)
            XCTAssertFalse(app.buttons["Mapbox"].exists)
            XCTAssertNotNil(moreAction(.lines, in: app))
            XCTAssertNotNil(moreAction(.directions, in: app))
            moreAction(.arrivalStatus, in: app)?.tap()
            XCTAssertTrue(app.alerts["Arrival status"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Status when opened:")).firstMatch.exists)
            app.alerts.buttons["OK"].tap()
            let capture = XCTAttachment(screenshot: app.screenshot())
            capture.name = legacyPreference ? "MapKit ignores legacy Mapbox preference" : "MapKit native map and controls"
            capture.lifetime = .keepAlways
            add(capture)
        }
    }

    @MainActor
    func testSearchAndNearbyPresentOneNativeSheet() {
        let app = XCUIApplication()
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--ui-test-fixture"]
        app.launch()
        let search = app.buttons["searchButton"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        denyFreshMapLocation(in: app)
        search.tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.searchFields.firstMatch.exists)
        let searchScreenshot = XCTAttachment(screenshot: app.screenshot())
        searchScreenshot.name = "Native search presentation"
        searchScreenshot.lifetime = .keepAlways
        add(searchScreenshot)
        app.buttons["Done"].tap()
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Search"].exists)
        let nearbyDenied = app.collectionViews["stationList"].staticTexts["Location access is off"]
        XCTAssertTrue(nearbyDenied.waitForExistence(timeout: 5))
        let nearby = XCTAttachment(screenshot: app.screenshot())
        nearby.name = "Native nearby denied-permission state"
        nearby.lifetime = .keepAlways
        add(nearby)
        app.buttons["Done"].tap()
        XCTAssertTrue(search.exists)
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(nearbyDenied.waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        waitForLayout(in: app, expanded: true)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists, "Dismissed Nearby must stay closed on rotation")
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Done"].exists, "Wide controls should occupy the right region, not a sheet")
        XCTAssertGreaterThan(app.buttons["searchButton"].frame.midX, app.frame.midX)
        XCTAssertGreaterThan(app.buttons["nearbyButton"].frame.midX, app.frame.midX)
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Expanded native control region"
        expanded.lifetime = .keepAlways
        add(expanded)
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "Done")
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("Times")
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        let sheetDismissed = NSPredicate(format: "exists == false")
        expectation(for: sheetDismissed, evaluatedWith: app.buttons["Done"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue((app.searchFields.firstMatch.value as? String)?.contains("Times") == true)
        XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertGreaterThan(app.buttons["searchButton"].frame.midX, app.frame.midX)
        // Exercise departure from expanded Search with its keyboard active too.
        app.searchFields.firstMatch.tap()
        app.searchFields.firstMatch.typeText(" Sq")
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "Done")
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists, "Search keyboard must leave with its presentation")
        XCTAssertTrue((app.searchFields.firstMatch.value as? String)?.contains("Times Sq") == true)
        app.buttons["Done"].tap()
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        expectation(for: sheetDismissed, evaluatedWith: app.buttons["Done"])
        waitForExpectations(timeout: 5)
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].exists)
        XCTAssertFalse(app.navigationBars["Search"].exists)
    }

    @MainActor
    func testExpandedInspectorToolbarSurvivesStationNavigationAndAdaptation() {
        let app = launchForMoreMenu()
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))

        XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        XCTAssertFalse(app.buttons["Done"].exists, "The expanded inspector must not become a modal sheet")
        let bounds = app.windows.firstMatch.frame
        for identifier in ["searchButton", "nearbyButton", "moreButton"] {
            let controls = app.buttons.matching(identifier: identifier)
            XCTAssertEqual(controls.count, 1, "Adaptation must expose only one \(identifier)")
            let control = controls.firstMatch
            XCTAssertTrue(control.isHittable, "Inspector controls must remain usable after pushing station details")
            XCTAssertGreaterThan(control.frame.midX, bounds.midX, "Inspector controls belong in the trailing region")
            XCTAssertTrue(bounds.contains(control.frame), "Native toolbar controls must stay inside the window")
        }
        let expanded = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        expanded.name = "Native inspector toolbar with pushed station details"
        expanded.lifetime = .keepAlways
        add(expanded)

        app.buttons["moreButton"].tap()
        let arrivalStatus = app.buttons["arrivalStatusButton"]
        XCTAssertTrue(arrivalStatus.waitForExistence(timeout: 5))
        arrivalStatus.tap()
        let status = app.alerts["Arrival status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        status.buttons["OK"].tap()
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5), "Search must restore its pushed station visit")

        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "directionsHere")
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        XCTAssertTrue(app.buttons["Done"].isHittable, "The same visit must use a native sheet when narrow")
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Native compact sheet preserving the inspector station visit"
        compact.lifetime = .keepAlways
        add(compact)

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "moreButton")
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        XCTAssertTrue(app.buttons["searchButton"].isHittable)
        XCTAssertTrue(app.buttons["nearbyButton"].isHittable)
    }

    @MainActor
    func testStationBrowsersPreserveIndependentPathsAcrossLayouts() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        defer {
            XCUIDevice.shared.location = nil
            XCUIDevice.shared.orientation = .portrait
        }
        app.launchArguments = ["--ui-test-fixture", "-mapProvider", "Apple Maps"]
        app.launch()
        grantFreshMapLocation(in: app)
        app.buttons["searchButton"].tap()
        let field = app.searchFields[unifiedSearchPrompt]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        guard focusSearchField(field, in: app) else { return }
        field.typeText("Wall\n")
        selectSearchResult("419", query: "Wall", in: app)
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["stationAlertsSummary"].waitForExistence(timeout: 10))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "directionsHere")
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        // SwiftUI owns the native toolbar button's metrics. Verify activation
        // instead of applying the former custom list-row height requirement.
        XCTAssertTrue(app.buttons["directionsHere"].isHittable)
        let wide = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        wide.name = "Search station survives expansion"
        wide.lifetime = .keepAlways
        add(wide)
        app.buttons["directionsHere"].tap()
        let destination = app.buttons["destinationPicker"]
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertTrue(destination.label.contains("Wall St"))
        app.navigationBars["Directions"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        // Nearby owns a separate stack: it must not inherit Search's Wall St.
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        let times = app.buttons["station-127"]
        XCTAssertTrue(times.waitForExistence(timeout: 15))
        times.tap()
        XCTAssertTrue(app.navigationBars["Times Sq-42 St"].waitForExistence(timeout: 5))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        app.buttons["nearbyButton"].tap()
        XCTAssertTrue(app.navigationBars["Times Sq-42 St"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "directionsHere")
        XCTAssertTrue(app.navigationBars["Times Sq-42 St"].exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "directionsHere")
        XCTAssertTrue(app.navigationBars["Times Sq-42 St"].exists)
        app.navigationBars["Times Sq-42 St"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "directionsHere")
        XCTAssertTrue(app.navigationBars["Wall St"].exists)
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Search station survives return to compact"
        compact.lifetime = .keepAlways
        add(compact)
        app.navigationBars["Wall St"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Wall")
        selectSearchResult("419", query: "Wall", in: app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Done"].waitForNonExistence(timeout: 5))
        waitForLayout(in: app, expanded: false)
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5), "Explicit dismissal resets the station path")
        XCTAssertEqual(field.value as? String, "Wall")
        selectSearchResult("419", query: "Wall", in: app)
        // Drag dismissal has the same reset semantics as Done.
        app.buttons["Sheet Grabber"].swipeDown()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
        app.buttons["searchButton"].tap()
        XCTAssertTrue(app.navigationBars["Search"].waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Wall")
    }

    @MainActor
    func testStationSearchDirectionsHerePreservesBackAndQuery() {
        checkStationSearchDirectionsHere(expanded: false)
    }

    @MainActor
    func testExpandedStationSearchDirectionsHere() {
        checkStationSearchDirectionsHere(expanded: true)
    }

    @MainActor
    func testDirectionsHereSuggestsEditableNearbyOrigin() {
        checkStationSearchDirectionsHere(expanded: false, locationGranted: true)
    }

    @MainActor
    private func checkStationSearchDirectionsHere(expanded: Bool, locationGranted: Bool = false) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        if locationGranted {
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        }
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture"]
        let lifecycle = locationGranted ? lifecycleProbe(for: app) : nil
        if locationGranted, lifecycle == nil {
            return
        }
        defer { lifecycle?.close() }
        app.launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 15))
        if locationGranted {
            grantFreshMapLocation(in: app)
            XCTAssertTrue(app.descendants(matching: .any)["userLocationDot"].waitForExistence(timeout: 30),
                          "Location must be available before testing the one-time origin suggestion")
        } else {
            denyFreshMapLocation(in: app)
        }
        if expanded {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
        }
        defer { XCUIDevice.shared.orientation = .portrait }
        let searchButton = app.buttons["searchButton"]
        searchButton.tap()
        let search = app.searchFields[unifiedSearchPrompt]
        guard search.waitForExistence(timeout: 5) else {
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Station search missing after toolbar tap"
            capture.lifetime = .keepAlways
            add(capture)
            let inspector = app.navigationBars["Search"].exists
            let nearby = app.navigationBars["Nearby arrivals"].exists
            XCTFail("Missing station search field after tap. expanded=\(expanded) search=\(inspector) nearby=\(nearby) fields=\(app.searchFields.count)")
            return
        }
        guard focusSearchField(search, in: app) else { return }
        search.typeText("Wall\n")
        if !expanded, !locationGranted {
            // The same submitted query offers both a place and a station.
            let list = app.collectionViews["stationList"]
            XCTAssertTrue(list.buttons["placeResult-fixture-55-wall-street"].waitForExistence(timeout: 10))
            XCTAssertTrue(list.buttons["station-419"].exists)
            XCTAssertEqual(search.value as? String, "Wall")
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Unified search for Wall"
            capture.lifetime = .keepAlways
            add(capture)
        }
        selectSearchResult("419", query: "Wall", in: app)
        XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        if !expanded, !locationGranted {
            let summary = app.buttons["stationAlertsSummary"]
            XCTAssertTrue(summary.waitForExistence(timeout: 10))
            XCTAssertTrue(summary.label.contains("1 severe"))
            let alert = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Allow extra travel time at Wall St.")).firstMatch
            XCTAssertFalse(alert.exists, "Severe advisories should identify urgency without displacing arrivals")
            summary.tap()
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Station-scoped service advisory"
            capture.lifetime = .keepAlways
            add(capture)
            summary.tap()
        }
        if locationGranted {
            // Search may outlast the real 30-second fix lifetime on a hosted
            // simulator. Deliver a fresh measurement on foreground entry.
            guard let lifecycle else { XCTFail("Lifecycle observation is required"); return }
            enterBackground(in: app, probe: lifecycle)
            XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
            XCTAssertTrue(app.navigationBars["Wall St"].waitForExistence(timeout: 5))
        }
        XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
        app.buttons["directionsHere"].tap()
        XCTAssertTrue(app.buttons["destinationPicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Wall St"))
        if locationGranted {
            XCTAssertTrue(app.buttons["originPicker"].label.contains("Times Sq"))
            XCTAssertTrue(app.staticTexts["originSuggestion"].exists)
        } else {
            XCTAssertTrue(app.buttons["originPicker"].label.contains("Choose station"))
        }
        app.buttons["originPicker"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let origins = app.searchFields.firstMatch
        XCTAssertTrue(origins.waitForExistence(timeout: 5))
        origins.tap()
        if locationGranted {
            origins.typeText("Times Square\n")
            selectStationResult("127", query: "Times Square", in: app)
            let origin = app.buttons["originPicker"]
            XCTAssertTrue(origin.waitForExistence(timeout: 5))
            XCTAssertTrue(origin.label.contains("Times Sq-42 St"))
            XCTAssertFalse(app.staticTexts["originSuggestion"].exists, "Selecting the matching station makes From a manual choice")
            origin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(origins.waitForExistence(timeout: 5))
            origins.tap()
        }
        origins.typeText("59\n")
        selectStationResult("629", query: "59", in: app)
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["originSuggestion"].exists, "A manual origin replaces the location suggestion")
        app.navigationBars["Directions"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["directionsHere"].waitForExistence(timeout: 5))
        app.navigationBars["Wall St"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue((app.searchFields.firstMatch.value as? String)?.contains("Wall") == true)
        selectSearchResult("419", query: "Wall", in: app)
        app.buttons["directionsHere"].tap()
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["originPicker"].label.contains("59 St"))
        let plan = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlan-4:S:629>419")).firstMatch
        let routeList = app.collectionViews["directionsList"]
        var exposureObservations: [String] = []
        func exposedPlanRegion() -> CGRect {
            let bounds = routeList.frame.intersection(app.windows.firstMatch.frame)
            let header = app.navigationBars["Directions"].frame
            guard !bounds.isNull, !bounds.isInfinite, bounds.width > 0, bounds.height > 0,
                  !header.isNull, !header.isInfinite, header.width > 0, header.height > 0 else { return .zero }
            let top = max(bounds.minY, header.maxY)
            var bottom = bounds.maxY
            // iOS can expose separate glass backing containers for each
            // control. Inspect each button's ancestry, not only a shared parent.
            let identifiers: Set = ["searchButton", "nearbyButton", "moreButton"]
            var toolbarPaths: [String: [[any XCUIElementSnapshot]]] = [:]
            func visit(_ element: any XCUIElementSnapshot, ancestors: [any XCUIElementSnapshot]) {
                if element.elementType == .button, identifiers.contains(element.identifier) {
                    toolbarPaths[element.identifier, default: []].append(ancestors + [element])
                }
                for child in element.children {
                    visit(child, ancestors: ancestors + [element])
                }
            }
            do {
                let snapshot = try app.snapshot()
                guard snapshot.elementType == .application else { return .zero }
                visit(snapshot, ancestors: [])
            } catch {
                return .zero
            }
            for identifier in identifiers {
                guard let paths = toolbarPaths[identifier] else {
                    // Narrow sheets can hide the map controls; an expanded
                    // inspector must expose every expected toolbar control.
                    if expanded {
                        return .zero
                    }
                    continue
                }
                guard paths.count == 1, let control = paths[0].last else { return .zero }
                let backings = paths[0].filter {
                    ($0.elementType == .other || $0.elementType == .toolbar)
                        && !$0.frame.isNull && !$0.frame.isInfinite
                        && $0.frame.width > 0 && $0.frame.height > 0
                        && $0.frame.intersects(bounds) && $0.frame.minY > top && $0.frame.height < bounds.height
                        && $0.frame.contains(control.frame)
                        && ($0.frame.width > control.frame.width || $0.frame.height > control.frame.height)
                }
                guard let backingTop = backings.map(\.frame.minY).min() else { return .zero }
                exposureObservations.append("\(identifier): control=\(control.frame), backing ancestors=\(backings.map(\.frame))")
                bottom = min(bottom, backingTop)
            }
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists {
                let frame = keyboard.frame
                if frame.intersects(bounds) {
                    bottom = min(bottom, frame.minY)
                }
            }
            let region = CGRect(x: bounds.minX, y: top, width: bounds.width, height: max(0, bottom - top))
            exposureObservations.append("Exposed region: \(region), UTC: \(Date().ISO8601Format())")
            return region
        }
        func planHasExposedCenter(in region: CGRect) -> Bool {
            guard plan.exists, plan.isHittable else { return false }
            let frame = plan.frame
            return !frame.isNull && !frame.isInfinite && frame.width > 0 && frame.height > 0
                && region.contains(CGPoint(x: frame.midX, y: frame.midY))
                && frame.midY > region.minY && frame.midY < region.maxY
        }
        // Existence alone includes rows clipped by the short native inspector.
        // Expose the actual activation point with the original three-drag limit.
        for _ in 0 ..< 3 {
            let region = exposedPlanRegion()
            if planHasExposedCenter(in: region) {
                break
            }
            guard region.width > 0, region.height > 0 else {
                XCTFail("No Directions content is exposed between native controls")
                return
            }
            let start = routeList.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: region.midX - routeList.frame.minX,
                                     dy: region.minY + region.height * 0.78 - routeList.frame.minY))
            start.press(forDuration: 0.08,
                        thenDragTo: start.withOffset(CGVector(dx: 0, dy: -min(region.height * 0.3, 150))),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        let finalRegion = exposedPlanRegion()
        let exposure = XCTAttachment(string: exposureObservations.joined(separator: "\n"))
        exposure.name = "Station-entry route native backing observations"
        exposure.lifetime = .keepAlways
        add(exposure)
        guard planHasExposedCenter(in: finalRegion) else {
            XCTFail("The route's activation point must be clear of native controls")
            recordPlaceSelectionFailure(context: "Station-entry route was not exposed", target: plan)
            return
        }
        recordPlaceTap(plan, in: routeList, context: "Station-entry route")
        plan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Station search to directions with preserved origin"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["showStationRouteOnMap"].tap()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 5))
        if expanded {
            XCTAssertTrue(app.navigationBars["Trip details"].exists)
        } else {
            XCTAssertTrue(app.buttons["restoreRoutePanel"].waitForExistence(timeout: 5))
        }
        let mapCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        mapCapture.name = expanded ? "Station-entry route in expanded region" : "Station-entry route after sheet dismissal"
        mapCapture.lifetime = .keepAlways
        add(mapCapture)
        let clearRoute = app.buttons["clearMapRoute"]
        XCTAssertTrue(clearRoute.waitForExistence(timeout: 5))
        XCTAssertTrue(clearRoute.isHittable)
        clearRoute.tap()
        XCTAssertTrue(clearRoute.waitForNonExistence(timeout: 5), "One map action clears the selected route")
        if expanded {
            app.navigationBars["Trip details"].buttons.element(boundBy: 0).tap()
        } else {
            guard waitForCompactMoreAfterDone(in: app) else {
                return XCTFail("Compact toolbar did not return after clearing the route")
            }
            app.buttons["moreButton"].tap()
            moreAction(.directions, in: app)?.tap()
        }
        XCTAssertTrue(app.navigationBars["Directions"].waitForExistence(timeout: 5))
        // Returning from details preserves scroll position. Start below the
        // native navigation bar: a default swipe can start on that bar in a
        // short expanded window and never reach the scrollable content.
        let directionsList = app.collectionViews["directionsList"]
        for _ in 0 ..< 3 where !app.buttons["originPicker"].exists {
            directionsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: directionsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["originPicker"].label.contains("59 St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Wall St"))
    }

    @MainActor
    func testClearedStationRouteStaysClearedAcrossLayoutsAndCanBeReselected() {
        let app = launchForMoreMenu(arguments: ["--ui-test-noguchi"])
        defer { XCUIDevice.shared.orientation = .portrait }
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true)
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        for (picker, query, id) in [("originPicker", "Wall", "419"), ("destinationPicker", "Broadway", "R05")] {
            let button = app.buttons[picker]
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            button.tap()
            let field = app.searchFields["Search subway stations"]
            guard focusSearchField(field, in: app) else { return }
            field.typeText(query + "\n")
            selectStationResult(id, query: query, in: app)
        }
        let plan = app.buttons["tripPlan-4:N:419>629|N:N:R11>R05"]
        func selectPlan() {
            let list = app.collectionViews["directionsList"]
            func hasUnobscuredCenter() -> Bool {
                guard plan.exists, plan.isHittable else { return false }
                let frame = plan.frame
                let center = CGPoint(x: frame.midX, y: frame.midY)
                let toolbarTop = ["searchButton", "nearbyButton", "moreButton"]
                    .map { app.buttons[$0] }.filter(\.exists).map(\.frame.minY).min() ?? list.frame.maxY
                return list.frame.contains(center) && app.windows.firstMatch.frame.contains(center) && center.y < toolbarTop
            }
            // A native floating toolbar can cover the center of a partially
            // hittable row. Scroll the actual tap point clear before activating.
            for _ in 0 ..< 4 where !hasUnobscuredCenter() {
                list.swipeUp()
            }
            XCTAssertTrue(plan.waitForExistence(timeout: 10))
            XCTAssertTrue(plan.isHittable)
            XCTAssertTrue(hasUnobscuredCenter(), "The route's activation point must be above the native toolbar")
            let beforeTap = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            beforeTap.name = "Route choice scrolled above native inspector toolbar"
            beforeTap.lifetime = .keepAlways
            add(beforeTap)
            plan.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        selectPlan()
        let map = nativeMap(in: app)
        let interchange = "Change to N/W at Lexington Av/59 St"
        let labels = ["Board at Wall St", interchange, "Arrive at Broadway"]
        expectation(for: NSPredicate(format: "value CONTAINS %@", interchange), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        assertStationEndpoints([labels[0], labels[2]], in: app, expanded: true)
        XCTAssertTrue(app.navigationBars["Trip details"].exists)
        app.buttons["clearMapRoute"].tap()
        assertStationEndpointsCleared(labels, in: app)
        func staysCleared(_ reason: String) -> Bool {
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", interchange), object: map)
            restored.isInverted = true
            let result = XCTWaiter.wait(for: [restored], timeout: 10)
            XCTAssertEqual(result, .completed, reason)
            return result == .completed
        }
        guard staysCleared("Feed refreshes must not restore a cleared route") else { return }
        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "originPicker")
        XCTAssertTrue(app.buttons["originPicker"].label.contains("Wall St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Broadway"))
        let compact = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        compact.name = "Cleared station route after narrowing"
        compact.lifetime = .keepAlways
        add(compact)
        // Without a selected route, Directions intentionally uses a modal large
        // sheet. Expose the real map before asserting its accessible contents.
        app.buttons["Done"].tap()
        assertStationEndpointsCleared(labels, in: app)
        guard staysCleared("Narrowing must not restore the cleared itinerary") else { return }
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        XCTAssertTrue(app.buttons["originPicker"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["originPicker"].label.contains("Wall St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Broadway"))
        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "originPicker")
        guard staysCleared("Expanding must not restore the cleared itinerary") else { return }
        assertStationEndpointsCleared(labels, in: app)
        XCTAssertTrue(app.buttons["originPicker"].label.contains("Wall St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Broadway"))
        selectPlan()
        expectation(for: NSPredicate(format: "value CONTAINS %@", interchange), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        assertStationEndpoints([labels[0], labels[2]], in: app, expanded: true)
        XCTAssertTrue(app.buttons["clearMapRoute"].exists, "Explicitly selecting the same itinerary must highlight it again")
    }

    @MainActor
    private func openBroadwayTransfer(stale: Bool) -> (XCUIApplication, XCUIElement, XCUIElement, String) {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-noguchi"]
        if stale { app.launchArguments.append("--ui-test-stale-arrivals") }
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        for (picker, query, stationID) in [("originPicker", "Wall", "419"), ("destinationPicker", "Broadway", "R05")] {
            let button = app.buttons[picker]
            expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: button)
            waitForExpectations(timeout: 10)
            button.tap()
            let field = app.searchFields["Search subway stations"]
            XCTAssertTrue(field.waitForExistence(timeout: 5))
            field.tap()
            field.typeText(query)
            selectStationResult(stationID, query: query, in: app)
        }

        let plan = app.buttons["tripPlan-4:N:419>629|N:N:R11>R05"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists, grabber.value as? String == "Half screen" {
            grabber.doubleTap()
        }
        let transfer = app.descendants(matching: .any)["stationTripTransfer"].firstMatch
        let list = app.collectionViews.firstMatch
        let interchange = "Change to N/W at Lexington Av/59 St"
        revealPlaceElement(transfer, in: list)
        XCTAssertTrue(transfer.label.contains(interchange))
        let prediction = app.descendants(matching: .any)["legPrediction-N:N:R11>R05"].firstMatch
        return (app, list, prediction, interchange)
    }

    @MainActor
    func testRetryArrivalsRestoresSelectedBroadwayTransfer() {
        let (app, list, prediction, _) = openBroadwayTransfer(stale: true)
        func capture(_ name: String) {
            let attachment = XCTAttachment(screenshot: app.screenshot())
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        // Both legs can offer Retry. Exercise the transfer leg specifically.
        // Resolve the unique leg ID directly. Traversing the prediction subtree
        // can outlive the AX element between resolution and the hit-point query.
        let retryID = "legRetryArrivals-N:N:R11>R05"
        let retry = app.buttons.matching(identifier: retryID).element
        revealPlaceElement(retry, in: list, avoidSheetToolbar: true, transferRetry: true)
        XCTAssertTrue(prediction.staticTexts["Current predictions unavailable."].exists)
        XCTAssertFalse(prediction.staticTexts["N · 17 min"].exists)

        let bounds = list.frame
        let navigation = app.navigationBars["Trip details"]
        let top = navigation.exists ? max(bounds.minY, navigation.frame.maxY) : bounds.minY
        guard let controls = placeToolbarFrames(in: app, intersecting: bounds, below: top) else {
            return XCTFail("Transfer toolbar coverage unavailable")
        }
        var bottom = bounds.maxY
        for frame in controls where frame.intersects(bounds) && frame.minY > top && frame.height < bounds.height {
            bottom = min(bottom, frame.minY)
        }
        for toolbar in app.toolbars.allElementsBoundByIndex {
            let frame = toolbar.frame
            if frame.intersects(bounds), frame.minY > top, frame.width > bounds.width / 2 {
                bottom = min(bottom, frame.minY)
            }
        }
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists {
            let frame = keyboard.frame
            if frame.intersects(bounds) { bottom = min(bottom, frame.minY) }
        }
        let window = app.windows.firstMatch.frame
        guard retry.exists else { return XCTFail("Transfer Retry disappeared after reveal") }
        capture("Broadway transfer awaiting arrival retry")
        guard let sample = try? retry.snapshot() else { return XCTFail("Transfer Retry snapshot unavailable") }
        XCTAssertEqual(sample.identifier, retryID)
        XCTAssertTrue(sample.isEnabled)
        XCTAssertEqual(sample.label, "Retry arrivals")
        let frame = sample.frame
        guard !frame.isEmpty, !frame.isInfinite, frame.minX.isFinite, frame.maxX.isFinite,
              frame.minY.isFinite, frame.maxY.isFinite else {
            return XCTFail("Invalid transfer Retry frame \(frame)")
        }
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertTrue(window.contains(frame) && bounds.contains(frame) && frame.minY >= top && frame.maxY <= bottom,
                      "Transfer Retry \(frame) outside window \(window), list \(bounds), visible y \(top)...\(bottom)")
        guard retry.isHittable else { return XCTFail("Transfer Retry is not hittable") }
        retry.tap()
        let nextN = prediction.staticTexts["N · 17 min"]
        XCTAssertTrue(nextN.waitForExistence(timeout: 15))
        revealPlaceElement(nextN, in: list)
        XCTAssertTrue(prediction.staticTexts["Train destination: 30 Av"].exists)
        XCTAssertFalse(retry.exists)
        XCTAssertFalse(prediction.staticTexts["Current predictions unavailable."].exists)
        capture("Broadway transfer after arrival retry")
    }

    @MainActor
    func testStationTripShowsTransferPredictionAndClearsMap() {
        let (app, list, prediction, interchange) = openBroadwayTransfer(stale: false)
        let nextN = prediction.staticTexts["N · 17 min"]
        revealPlaceElement(nextN, in: list)
        XCTAssertTrue(prediction.staticTexts["Train destination: 30 Av"].exists)
        let showMap = app.buttons["showStationRouteOnMap"]
        XCTAssertTrue(showMap.waitForExistence(timeout: 5))
        XCTAssertTrue(showMap.isHittable, "The native map toolbar action must remain reachable beside the transfer prediction")
        showMap.tap()
        let map = nativeMap(in: app)
        expectation(for: NSPredicate(format: "value CONTAINS %@", interchange), evaluatedWith: map)
        waitForExpectations(timeout: 10)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "Station trip from Wall St to Broadway with Lexington Av transfer"
        capture.lifetime = .keepAlways
        add(capture)
        app.buttons["clearMapRoute"].tap()
        expectation(for: NSPredicate(format: "exists == true AND NOT (value CONTAINS %@)", interchange), evaluatedWith: map)
        waitForExpectations(timeout: 5)
        XCTAssertFalse(app.buttons["clearMapRoute"].exists)
    }

    @MainActor
    func testExpandedMoreMenuActionsSurviveLayoutChanges() {
        let app = launchForMoreMenu()
        defer { XCUIDevice.shared.orientation = .portrait }
        for cycle in 0 ..< 2 {
            XCUIDevice.shared.orientation = .landscapeLeft
            waitForLayout(in: app, expanded: true)
            // Inspect all three actions together before resolving a single More.
            // A stale compact toolbar can otherwise make XCTest abort on isEnabled.
            guard let root = try? app.snapshot() else {
                XCTFail("Missing expanded application snapshot on visit \(cycle + 1)")
                return
            }
            XCTAssertFalse(app.navigationBars["Nearby arrivals"].exists,
                           "Returning to landscape after Done must not restore the dismissed Nearby column")
            let actions = ["searchButton", "nearbyButton", "moreButton"]
            let buttons = snapshotElements(root).filter { $0.elementType == .button }
            let controls = buttons.filter { actions.contains($0.identifier) }
            guard actions.allSatisfy({ id in controls.filter { $0.identifier == id }.count == 1 }) else {
                let frames = controls.map { "\($0.identifier) \($0.frame)" }
                let bars = snapshotElements(root).filter { $0.elementType == .toolbar }.map { $0.frame }
                XCTFail("Expanded visit \(cycle + 1), app \(root.frame), bars \(bars), actions \(frames)")
                return
            }
            for control in controls {
                let visible = control.frame.intersection(root.frame)
                XCTAssertGreaterThanOrEqual(visible.width, 44, control.identifier)
                XCTAssertGreaterThanOrEqual(visible.height, 44, control.identifier)
            }
            let more = app.buttons["moreButton"]
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Expanded native controls, visit \(cycle + 1)"
            capture.lifetime = .keepAlways
            add(capture)
            guard more.isEnabled else {
                XCTFail("Expanded More is disabled after layout settles; its native menu must remain enabled")
                return
            }
            XCTAssertTrue(more.isHittable)
            more.tap()
            let directions = moreAction(.directions, in: app)
            let menuCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            menuCapture.name = "Expanded open More menu, visit \(cycle + 1)"
            menuCapture.lifetime = .keepAlways
            add(menuCapture)
            directions?.tap()
            XCTAssertTrue(app.navigationBars["Directions"].waitForExistence(timeout: 5))
            more.tap()
            XCTAssertTrue(app.buttons["linesButton"].waitForExistence(timeout: 5))
            app.buttons["linesButton"].tap()
            XCTAssertTrue(app.navigationBars["Lines"].waitForExistence(timeout: 5))
            more.tap()
            XCTAssertTrue(app.buttons["arrivalStatusButton"].waitForExistence(timeout: 5))
            app.buttons["arrivalStatusButton"].tap()
            let status = app.alerts["Arrival status"]
            XCTAssertTrue(status.waitForExistence(timeout: 5))
            XCTAssertTrue(status.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Status when opened:")).firstMatch.exists)
            status.buttons["OK"].tap()
            app.buttons["searchButton"].tap()
            XCTAssertTrue(app.searchFields[unifiedSearchPrompt].waitForExistence(timeout: 5))
            app.buttons["nearbyButton"].tap()
            XCTAssertTrue(app.navigationBars["Nearby arrivals"].waitForExistence(timeout: 5))
            if cycle == 0 {
                XCUIDevice.shared.orientation = .portrait
                waitForLayout(in: app, expanded: false, readyControl: "Done")
                app.buttons["Done"].tap()
                guard waitForCompactMoreAfterDone(in: app) else {
                    XCTFail("Done must leave an unobstructed compact More control within five seconds")
                    return
                }
                let compactMore = app.buttons["moreButton"]
                XCTAssertTrue(compactMore.isEnabled)
                compactMore.tap()
                XCTAssertTrue(app.buttons["arrivalStatusButton"].waitForExistence(timeout: 5))
                let compactMenu = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                compactMenu.name = "Compact open More menu after narrowing"
                compactMenu.lifetime = .keepAlways
                add(compactMenu)
                app.buttons["arrivalStatusButton"].tap()
                XCTAssertTrue(status.waitForExistence(timeout: 5))
                status.buttons["OK"].tap()
                guard status.waitForNonExistence(timeout: 5) else {
                    XCTFail("Arrival status must dismiss before returning to landscape")
                    return
                }
            }
        }
    }

    @MainActor
    private func waitForCompactMoreAfterDone(in app: XCUIApplication) -> Bool {
        let start = ProcessInfo.processInfo.systemUptime
        let deadline = start + 5
        var observations: [String] = []
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            do {
                let root = try app.snapshot()
                let elements = self.snapshotElements(root)
                let controls = elements.filter { $0.elementType == .button && $0.identifier == "moreButton" }
                let sheetControls = elements.filter {
                    $0.elementType == .button && ($0.label == "Done" || $0.identifier == "Done" || $0.label == "Sheet Grabber")
                }
                guard root.elementType == .application,
                      let window = root.children.first(where: { $0.elementType == .window }),
                      controls.count == 1
                else {
                    observations.append("Missing/ambiguous window or More: count=\(controls.count)")
                    return false
                }
                let bounds = window.frame
                let frame = controls[0].frame
                let finite = [bounds.minX, bounds.minY, bounds.width, bounds.height,
                              frame.minX, frame.minY, frame.width, frame.height].allSatisfy(\.isFinite)
                let geometry = finite && bounds.width > 0 && bounds.height > bounds.width
                    && frame.width > 0 && frame.height > 0 && bounds.contains(frame)
                let more = app.buttons["moreButton"]
                let exposed = geometry && sheetControls.isEmpty && more.exists && more.isEnabled && more.isHittable
                let end = ProcessInfo.processInfo.systemUptime
                observations.append("start=\(start), end=\(end), window=\(bounds), More=\(frame), sheetControls=\(sheetControls.map(\.label)), exposed=\(exposed)")
                return exposed && end <= deadline
            } catch {
                observations.append("Snapshot unavailable: \(error)")
                return false
            }
        } }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: app)], timeout: 5)
        recordGeometryObservations(observations, context: "Compact More after Done")
        return result == .completed
    }

    @MainActor
    func testMoreMenuAtLargestAccessibilityTextUsesCompactPresentation() {
        let app = launchForMoreMenu(accessibilityText: true)
        let more = app.buttons["moreButton"]
        for (action, title) in [("directionsButton", "Directions"), ("linesButton", "Lines")] {
            XCTAssertTrue(more.waitForExistence(timeout: 5))
            XCTAssertTrue(more.isEnabled)
            more.tap()
            let button: XCUIElement?
            if action == "directionsButton" {
                button = moreAction(.directions, in: app)
            } else {
                button = app.buttons[action]
                XCTAssertTrue(app.buttons[action].waitForExistence(timeout: 5))
            }
            let menuCapture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            menuCapture.name = "Largest text open More menu before \(title)"
            menuCapture.lifetime = .keepAlways
            add(menuCapture)
            button?.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Done"].exists, "Accessibility text should retain the native compact sheet")
            app.buttons["Done"].tap()
        }
        more.tap()
        app.buttons["arrivalStatusButton"].tap()
        let status = app.alerts["Arrival status"]
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Native More status at largest accessibility text"
        capture.lifetime = .keepAlways
        add(capture)
        status.buttons["OK"].tap()
    }

    @MainActor
    func testSettingsFromMoreStaysVisibleAcrossLayouts() {
        let app = launchForMoreMenu()
        defer { XCUIDevice.shared.orientation = .portrait }
        app.buttons["moreButton"].tap()
        moreAction(.settings, in: app)?.tap()
        let settings = app.navigationBars["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Location Access"].exists)
        XCTAssertTrue(app.buttons["Done"].isHittable)

        XCUIDevice.shared.orientation = .landscapeLeft
        waitForLayout(in: app, expanded: true, readyControl: "moreButton")
        XCTAssertEqual(app.navigationBars.matching(identifier: "Settings").count, 1)
        XCTAssertFalse(app.buttons["Done"].exists)

        XCUIDevice.shared.orientation = .portrait
        waitForLayout(in: app, expanded: false, readyControl: "Done")
        XCTAssertTrue(settings.exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 5))
    }

    private enum MoreAction: String {
        case directions = "directionsButton"
        case alerts = "serviceAlertsButton"
        case lines = "linesButton"
        case arrivalStatus = "arrivalStatusButton"
        case settings = "settingsButton"

        var label: String {
            switch self {
            case .directions: String(localized: "Directions")
            case .alerts: String(localized: "Service alerts")
            case .lines: String(localized: "Lines")
            case .arrivalStatus: String(localized: "Arrival status")
            case .settings: String(localized: "Settings")
            }
        }
    }

    // Call only after opening More. Some native menu presentations omit SwiftUI identifiers.
    @MainActor
    private func moreAction(_ action: MoreAction, in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) -> XCUIElement? {
        var result: XCUIElement?
        var observation = "no sample"
        let start = ProcessInfo.processInfo.systemUptime
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            do {
                // Resolve uniqueness and visibility from the same menu presentation.
                // Serial count, element snapshot and app frame queries can span a transition.
                let root = try app.snapshot()
                let buttons = self.snapshotElements(root).filter { $0.elementType == .button }
                let identified = buttons.filter { $0.identifier == action.rawValue }
                let byID = !identified.isEmpty
                let matches = byID ? identified : buttons.filter { $0.label == action.label }
                observation = "idCount=\(identified.count) matches=\(matches.count)"
                guard matches.count == 1, let sample = matches.first else { return false }
                let frame = sample.frame
                let intersects = frame.intersects(root.frame)
                observation += " enabled=\(sample.isEnabled) frame=\(frame) intersects=\(intersects)"
                guard sample.isEnabled, !frame.isEmpty, !frame.isInfinite, intersects else { return false }
                let predicate = byID ? NSPredicate(format: "identifier == %@", action.rawValue)
                                     : NSPredicate(format: "label == %@", action.label)
                let button = app.buttons.matching(predicate).element
                let hittable = button.isHittable
                observation += " hittable=\(hittable)"
                guard hittable, ProcessInfo.processInfo.systemUptime - start <= 5 else { return false }
                result = button
                return true
            } catch {
                let failure = error as NSError
                observation = "snapshotError=\(failure.domain)/\(failure.code)"
                return false
            }
        } }
        let wait = XCTNSPredicateExpectation(predicate: ready, object: app)
        let outcome = XCTWaiter.wait(for: [wait], timeout: 5)
        guard outcome == .completed, let result else {
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            XCTFail("Expected one visible, enabled, hittable More action: \(action.rawValue) "
                    + "wait=\(outcome) elapsed=\(elapsed)s last=\(observation)", file: file, line: line)
            return nil
        }
        return result
    }

    @MainActor
    private func launchForMoreMenu(accessibilityText: Bool = false, arguments: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture"] + arguments
        if accessibilityText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        denyFreshMapLocation(in: app)
        return app
    }

    @MainActor
    func testDirectionsFavoritesAndExplicitNearbyOrigin() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(latitude: 40.7553, longitude: -73.987))
        defer { XCUIDevice.shared.location = nil }
        app.launchArguments = ["--ui-test-fixture", "-favoriteStationIDs", "(\"629\",\"419\")"]
        app.launch()
        grantFreshMapLocation(in: app)
        XCTAssertTrue(app.descendants(matching: .any)["userLocationDot"].waitForExistence(timeout: 30))
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        let from = app.buttons["originPicker"]
        let to = app.buttons["destinationPicker"]
        let nearby = app.buttons["chooseNearbyOrigin"]
        XCTAssertTrue(to.waitForExistence(timeout: 10))
        to.tap()
        let wall = app.buttons["stationChoice-419"]
        XCTAssertTrue(wall.waitForExistence(timeout: 5))
        XCTAssertFalse(nearby.exists)
        wall.tap()
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        from.tap()
        let manual = app.buttons["stationChoice-629"]
        XCTAssertTrue(manual.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "stationChoice-629").count, 1)
        manual.tap()
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        XCTAssertTrue(from.label.contains("59 St"))
        from.tap()
        XCTAssertTrue(nearby.waitForExistence(timeout: 5))
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "From station with My Location and favorites"
        capture.lifetime = .keepAlways
        add(capture)
        nearby.tap()
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        XCTAssertTrue(from.label.contains("Times Sq"))
        XCTAssertTrue(app.staticTexts["originSuggestion"].exists)
        XCTAssertTrue(to.label.contains("Wall St"))
    }

    @MainActor
    func testDeniedNearbyOriginKeepsManualChoice() {
        let app = launchForMoreMenu(arguments: ["-favoriteStationIDs", "(\"419\")"])
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        let from = app.buttons["originPicker"]
        XCTAssertTrue(from.waitForExistence(timeout: 10))
        from.tap()
        let wall = app.buttons["stationChoice-419"]
        XCTAssertTrue(wall.waitForExistence(timeout: 5))
        wall.tap()
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        from.tap()
        let nearby = app.buttons["chooseNearbyOrigin"]
        XCTAssertTrue(nearby.waitForExistence(timeout: 5))
        nearby.tap()
        XCTAssertTrue(nearby.label.contains("Location access is off"))
        XCTAssertTrue(app.searchFields["Search subway stations"].exists)
        app.navigationBars["From station"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(from.waitForExistence(timeout: 5))
        XCTAssertTrue(from.label.contains("Wall St"))
    }

    @MainActor
    func testLTripShowsRideToEighthAvenueWithoutCompassLabel() {
        let app = launchForMoreMenu(arguments: ["--ui-test-l-ride"])
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        for (picker, query, id) in [("originPicker", "3 Av", "L05"), ("destinationPicker", "8 Av", "L01")] {
            XCTAssertTrue(app.buttons[picker].waitForExistence(timeout: 10))
            app.buttons[picker].tap()
            let field = app.searchFields["Search subway stations"]
            guard focusSearchField(field, in: app) else { return }
            field.typeText(query)
            selectStationResult(id, query: query, in: app)
        }
        let plan = app.buttons["tripPlan-L:N:L05>L01"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists, grabber.value as? String == "Half screen" { grabber.doubleTap() }
        let list = app.collectionViews.firstMatch
        let ride = list.descendants(matching: .any)["stationTripLeg-L:N:L05>L01"].firstMatch
        revealPlaceElement(ride, in: list)
        XCTAssertEqual(ride.label, "L. Ride to 8 Av · 3 stops")
        XCTAssertFalse(list.staticTexts["Northbound"].exists)
        let destination = list.staticTexts["Train destination: 8 Av"]
        revealPlaceElement(destination, in: list)
        XCTAssertTrue(destination.exists)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "L ride to 8 Av with confirmed train destination"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testJamaicaBoundEUsesNorthboundPlatformPrediction() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture", "--ui-test-operational-direction"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            guard deny.exists else { return false }
            deny.tap()
            return true
        }
        app.launch()
        activatePermissionPrompt(in: app)
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        for (picker, query, stationID) in [("originPicker", "Lexington", "F11"), ("destinationPicker", "Jamaica Center", "G05")] {
            XCTAssertTrue(app.buttons[picker].waitForExistence(timeout: 10))
            app.buttons[picker].tap()
            let field = app.searchFields["Search subway stations"]
            guard focusSearchField(field, in: app) else { return }
            field.typeText(query)
            selectStationResult(stationID, query: query, in: app)
        }
        let plan = app.buttons["tripPlan-E:N:F11>G05"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10))
        plan.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        let grabber = app.buttons["Sheet Grabber"]
        if grabber.exists, grabber.value as? String == "Half screen" {
            grabber.doubleTap()
        }
        let prediction = app.descendants(matching: .any)["legPrediction-E:N:F11>G05"].firstMatch
        let next = prediction.staticTexts["E · 8 min"]
        revealPlaceElement(next, in: app.collectionViews.firstMatch)
        let ride = app.descendants(matching: .any)["stationTripLeg-E:N:F11>G05"].firstMatch
        XCTAssertTrue(ride.label.contains("Ride to Jamaica Center-Parsons/Archer"))
        XCTAssertFalse(ride.label.contains("Northbound"))
        XCTAssertTrue(next.exists)
        XCTAssertTrue(prediction.staticTexts["Train destination: Jamaica Center-Parsons/Archer"].exists)
        XCTAssertFalse(prediction.staticTexts["E · 2 min"].exists)
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Jamaica-bound E uses the northbound platform prediction"
        capture.lifetime = .keepAlways
        add(capture)
    }

    @MainActor
    func testStationDirectionsAndSwap() {
        let app = XCUIApplication()
        app.terminate()
        XCUIDevice.shared.orientation = .portrait
        app.resetAuthorizationStatus(for: .location)
        app.launchArguments = ["--ui-test-fixture"]
        addUIInterruptionMonitor(withDescription: "Location permission") { alert in
            let deny = alert.buttons["Don’t Allow"]
            if deny.exists {
                deny.tap(); return true
            }
            return false
        }
        app.launch()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 15))
        // Trigger permission handling on the inert title, not the map center,
        // which can contain the large-text Open Settings link.
        activatePermissionPrompt(in: app)
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        XCTAssertTrue(app.navigationBars["Directions"].waitForExistence(timeout: 5))
        let origin = app.buttons["originPicker"]
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: origin)
        waitForExpectations(timeout: 30)
        origin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let originSearch = app.searchFields.firstMatch
        XCTAssertTrue(originSearch.waitForExistence(timeout: 5))
        originSearch.tap()
        originSearch.typeText("Wall")
        selectStationResult("419", query: "Wall", in: app)
        app.buttons["destinationPicker"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let destinationSearch = app.searchFields.firstMatch
        XCTAssertTrue(destinationSearch.waitForExistence(timeout: 5))
        destinationSearch.tap()
        destinationSearch.typeText("59")
        selectStationResult("629", query: "59", in: app)
        let northbound = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlan-4:N:419>629")).firstMatch
        XCTAssertTrue(northbound.waitForExistence(timeout: 10))
        northbound.tap()
        XCTAssertTrue(app.navigationBars["Trip details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["5 stops · Direct"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Native station itinerary and highlighted route"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["showStationRouteOnMap"].tap()
        XCTAssertTrue(app.buttons["moreButton"].waitForExistence(timeout: 5))
        let restore = app.buttons["restoreRoutePanel"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        XCTAssertTrue(restore.isHittable)
        XCTAssertFalse(app.navigationBars["Trip details"].isHittable)
        XCTAssertFalse(app.buttons["showStationRouteOnMap"].isHittable)
        let routeMap = XCTAttachment(screenshot: app.screenshot())
        routeMap.name = "Selected itinerary on Apple Maps"
        routeMap.lifetime = .keepAlways
        add(routeMap)
        let endpoints = ["Board at Wall St", "Arrive at 59 St"]
        assertStationEndpoints(endpoints, in: app)
        app.buttons["clearMapRoute"].tap()
        assertStationEndpointsCleared(endpoints, in: app)
        app.buttons["moreButton"].tap()
        moreAction(.directions, in: app)?.tap()
        XCTAssertTrue(app.buttons["swapStations"].waitForExistence(timeout: 5))
        app.buttons["swapStations"].tap()
        let southbound = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tripPlan-4:S:629>419")).firstMatch
        XCTAssertTrue(southbound.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["originPicker"].label.contains("59 St"))
        XCTAssertTrue(app.buttons["destinationPicker"].label.contains("Wall St"))
    }

    @MainActor
    private func nativeMap(in app: XCUIApplication) -> XCUIElement {
        // The retained iOS 26/27 hierarchies expose MapKit's identified map as
        // Other. Avoid a whole-tree query over every accessibility role.
        app.otherElements.matching(identifier: "appleTransitMap").firstMatch
    }

    @MainActor
    private func geometryRead<Value>(_ name: String, observations: inout [String], _ read: () -> Value) -> Value {
        let start = ProcessInfo.processInfo.systemUptime
        observations.append("\(name): start=\(start)")
        let value = read()
        let end = ProcessInfo.processInfo.systemUptime
        observations.append("\(name): start=\(start), end=\(end), elapsed=\(end - start), value=\(value)")
        return value
    }

    @MainActor
    private func recordGeometryObservations(_ observations: [String], context: String) {
        let attachment = XCTAttachment(string: observations.joined(separator: "\n"))
        attachment.name = context + " — in-wait query observations"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func recordGeometryFailure(in app: XCUIApplication, context: String) {
        // Called only after recording the original wait's failed verdict.
        // These independent late observations cannot turn it into a pass.
        let state = XCTAttachment(string: "UTC: \(Date().ISO8601Format())\nApplication state: \(app.state.rawValue)\n\(app.debugDescription)")
        state.name = context + " — independent post-failure hierarchy"
        state.lifetime = .keepAlways
        add(state)
    }

    @MainActor
    private func snapshotElements(_ root: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] {
        var elements: [any XCUIElementSnapshot] = []
        var pending = [root]
        while let element = pending.popLast() {
            elements.append(element)
            pending.append(contentsOf: element.children.reversed())
        }
        return elements
    }

    @MainActor
    private func geometrySnapshot(in app: XCUIApplication, observations: inout [String])
        -> (elements: [any XCUIElementSnapshot], map: any XCUIElementSnapshot, descendants: [any XCUIElementSnapshot])?
    {
        let start = ProcessInfo.processInfo.systemUptime
        observations.append("app.snapshot: start=\(start)")
        do {
            // One fresh public XCTest snapshot per poll. Reading the returned
            // attributes makes no additional remote accessibility queries.
            let root = try app.snapshot()
            let elements = snapshotElements(root)
            let maps = elements.filter { $0.elementType == .other && $0.identifier == "appleTransitMap" }
            guard root.elementType == .application, maps.count == 1, let map = maps.first else {
                observations.append("app.snapshot: invalid root or ambiguous/missing map; maps=\(maps.count)")
                return nil
            }
            let frame = map.frame
            let descendants = map.children.flatMap(snapshotElements)
            // Missing native map coverage must not become a zero-marker pass.
            guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
                  frame.width > 0, frame.height > 0, descendants.contains(where: { $0.elementType == .map })
            else {
                observations.append("app.snapshot: invalid map bounds or missing native Map subtree")
                return nil
            }
            observations.append("app.snapshot: start=\(start), end=\(ProcessInfo.processInfo.systemUptime), elements=\(elements.count), map.frame=\(frame), map.descendants=\(descendants.count)")
            return (elements, map, descendants)
        } catch {
            observations.append("app.snapshot: error=\(error), end=\(ProcessInfo.processInfo.systemUptime)")
            return nil
        }
    }

    @MainActor
    private func temporalTrainFrames(in app: XCUIApplication, phase: String, observations: inout [String])
        -> (train: CGRect, reference: CGRect)?
    {
        let queryStart = ProcessInfo.processInfo.systemUptime
        let snapshot = geometrySnapshot(in: app, observations: &observations)
        let trainLabel = "Route 1 train. Estimated position."
        let referenceLabel = "Route 4 train. Estimated position."
        let trains = snapshot?.descendants.filter { $0.label == trainLabel } ?? []
        let references = snapshot?.descendants.filter { $0.label == referenceLabel } ?? []
        let queryEnd = ProcessInfo.processInfo.systemUptime
        observations.append("phase=\(phase), pairedSnapshotStart=\(queryStart), pairedSnapshotEnd=\(queryEnd), duration=\(queryEnd - queryStart), route1Matches=\(trains.count), route4Matches=\(references.count)")
        guard trains.count == 1, references.count == 1,
              let train = trains.first?.frame, let reference = references.first?.frame,
              train.minX.isFinite, train.minY.isFinite, train.width.isFinite, train.height.isFinite,
              train.width > 0, train.height > 0,
              reference.minX.isFinite, reference.minY.isFinite,
              reference.width.isFinite, reference.height.isFinite,
              reference.width > 0, reference.height > 0
        else {
            observations.append("phase=\(phase), route1Frames=\(trains.map(\.frame)), route4Frames=\(references.map(\.frame))")
            return nil
        }
        return (train, reference)
    }

    @MainActor
    private func waitForMapObservation(_ predicate: NSPredicate, in app: XCUIApplication, deadline: TimeInterval) -> Bool {
        // Observe immediately rather than spending the predicate waiter's first
        // polling interval before an expensive accessibility snapshot. Every
        // predicate rejects late completion, including this initial read.
        if predicate.evaluate(with: app) {
            return true
        }
        let remaining = deadline - ProcessInfo.processInfo.systemUptime
        guard remaining > 0 else { return false }
        let ready = XCTNSPredicateExpectation(predicate: predicate, object: app)
        return XCTWaiter.wait(for: [ready], timeout: remaining) == .completed
    }

    @MainActor
    private func assertStationMapSummary(_ instruction: String, in app: XCUIApplication,
                                         file: StaticString = #filePath, line: UInt = #line)
    {
        var observations: [String] = []
        let start = ProcessInfo.processInfo.systemUptime
        let deadline = start + 10
        observations.append("summary start=\(start), deadline=\(deadline), expected=\(instruction)")
        let matches = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let snapshot = self.geometrySnapshot(in: app, observations: &observations) else { return false }
            let value = snapshot.map.value as? String
            let matches = value?.contains(instruction) == true
            let end = ProcessInfo.processInfo.systemUptime
            observations.append("summary identity=\(snapshot.map.elementType.rawValue):\(snapshot.map.identifier), value=\(String(describing: value)), matches=\(matches), end=\(end), deadline=\(deadline)")
            return matches && end <= deadline
        } }
        let ready = waitForMapObservation(matches, in: app, deadline: deadline)
        XCTAssertTrue(ready, "The map summary must name the selected interchange", file: file, line: line)
        recordGeometryObservations(observations, context: "Station itinerary map summary")
        if !ready {
            recordGeometryFailure(in: app, context: "Station itinerary map summary")
        }
    }

    @MainActor
    private func assertStationEndpoints(_ labels: [String], in app: XCUIApplication, expanded: Bool = false,
                                        file: StaticString = #filePath, line: UInt = #line)
    {
        var observations: [String] = []
        let start = ProcessInfo.processInfo.systemUptime
        let deadline = start + 10
        observations.append("fit start=\(start), deadline=\(deadline)")
        let fitted = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let snapshot = self.geometrySnapshot(in: app, observations: &observations) else { return false }
            let mapFrame = snapshot.map.frame
            let headers = snapshot.elements.filter { $0.elementType == .navigationBar && ($0.identifier == "StandClear" || $0.label == "StandClear") }
            let panels = expanded ? snapshot.elements.filter { $0.elementType == .navigationBar && ($0.identifier == "Trip details" || $0.label == "Trip details") } : []
            guard headers.count <= 1, panels.count <= 1 else { return false }
            let top = headers.first.map { max(mapFrame.minY, $0.frame.maxY) } ?? mapFrame.minY
            let right = panels.first.map { min(mapFrame.maxX, $0.frame.minX) } ?? mapFrame.maxX
            let fits = labels.allSatisfy { label in
                let markers = snapshot.descendants.filter { $0.label == label }
                observations.append("\(label): frames=\(markers.map(\.frame)), top=\(top), right=\(right)")
                observations.append("\(label): identities=\(markers.map { "\($0.elementType.rawValue):\($0.identifier)" })")
                guard !markers.isEmpty else { return false }
                // At large text sizes MapKit's point-feature hit target may
                // share the annotation label with a different valid frame.
                // Every matching pose must satisfy the original fit bounds.
                return markers.allSatisfy { marker in
                    let frame = marker.frame
                    return frame.width > 0 && frame.height > 0 && frame.minY > top && frame.maxY < mapFrame.maxY &&
                        frame.minX >= mapFrame.minX && frame.maxX <= right
                }
            }
            let end = ProcessInfo.processInfo.systemUptime
            observations.append("fit verdict=\(fits), end=\(end), deadline=\(deadline)")
            return fits && end <= deadline
        } }
        let ready = waitForMapObservation(fitted, in: app, deadline: deadline)
        XCTAssertTrue(ready, "Named boarding and arrival markers must fit in the exposed map", file: file, line: line)
        recordGeometryObservations(observations, context: "Station itinerary endpoints — expanded \(expanded)")
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = "Station itinerary endpoints — expanded \(expanded)"
        capture.lifetime = .keepAlways
        add(capture)
        if !ready {
            recordGeometryFailure(in: app, context: "Station itinerary endpoints — expanded \(expanded)")
        }
    }

    @MainActor
    private func assertStationEndpointsCleared(_ labels: [String], in app: XCUIApplication,
                                               file: StaticString = #filePath, line: UInt = #line)
    {
        let map = nativeMap(in: app)
        var observations: [String] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        let cleared = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let snapshot = self.geometrySnapshot(in: app, observations: &observations) else { return false }
            let buttons = snapshot.elements.filter { $0.elementType == .button && $0.identifier == "clearMapRoute" }.count
            // Retain all accessibility roles, including native annotation aliases.
            let markers = snapshot.descendants.filter { labels.contains($0.label) }.count
            let end = ProcessInfo.processInfo.systemUptime
            observations.append("clear buttons=\(buttons), remaining markers=\(markers), end=\(end), deadline=\(deadline)")
            return buttons == 0 && markers == 0 && end <= deadline
        } }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: cleared, object: map)], timeout: 5)
        XCTAssertEqual(result, .completed,
                       "Clear route must remove the boarding, arrival, and transfer markers", file: file, line: line)
        recordGeometryObservations(observations, context: "Cleared station itinerary")
        if result != .completed {
            recordGeometryFailure(in: app, context: "Cleared station itinerary")
        }
    }

    @MainActor
    private func selectStationResult(_ stationID: String, query: String, in app: XCUIApplication) {
        // Text injection can return before SwiftUI exposes the filtered list.
        // Observe exact identities in one fresh snapshot, without retrying input.
        let identifier = "stationChoice-\(stationID)"
        let result = app.buttons[identifier]
        let prompt = "Search subway stations"
        var observations: [String] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let ready = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let start = ProcessInfo.processInfo.systemUptime
                do {
                    let root = try app.snapshot()
                    guard root.elementType == .application else { return false }
                    let elements = self.snapshotElements(root)
                    let fields = elements.filter { $0.elementType == .searchField && ($0.identifier == prompt || $0.label == prompt || $0.placeholderValue == prompt) }
                    let rows = elements.filter { $0.elementType == .button && $0.identifier == identifier }
                    let value = fields.first?.value as? String
                    let eligible = fields.count == 1 && value == query && rows.count == 1
                    let end = ProcessInfo.processInfo.systemUptime
                    observations.append("start=\(start), end=\(end), deadline=\(deadline), fields=\(fields.count), values=\(fields.map { String(describing: $0.value) }), fieldFrames=\(fields.map(\.frame)), rows=\(rows.count), frames=\(rows.map(\.frame)), eligible=\(eligible)")
                    return eligible && end <= deadline
                } catch {
                    observations.append("snapshot error=\(error), start=\(start), end=\(ProcessInfo.processInfo.systemUptime)")
                    return false
                }
            }
        }
        let readiness = XCTNSPredicateExpectation(predicate: ready, object: app)
        let verdict = XCTWaiter.wait(for: [readiness], timeout: 10)
        recordGeometryObservations(observations, context: "Station picker \(stationID) query \(query)")
        guard verdict == .completed else {
            let sample = observations.last ?? "No snapshot completed"
            XCTFail("Station picker \(stationID) readiness \(verdict), last observation: \(sample)")
            recordGeometryFailure(in: app, context: "Station picker readiness")
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Station picker after failed readiness verdict"
            capture.lifetime = .keepAlways
            add(capture)
            return
        }
        if query == "Wall" {
            XCTAssertFalse(app.buttons["placeResult-fixture-55-wall-street"].exists,
                           "The transit endpoint picker should offer stations only")
        }
        result.tap()
    }

    @MainActor
    private func waitForSearchResult(_ stationID: String, query: String, in app: XCUIApplication) -> Bool {
        let identifier = "station-\(stationID)"
        let result = app.buttons[identifier]
        let prompt = unifiedSearchPrompt
        var observations: [String] = []
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let ready = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let start = ProcessInfo.processInfo.systemUptime
                do {
                    let root = try app.snapshot()
                    guard root.elementType == .application else { return false }
                    let elements = self.snapshotElements(root)
                    let fields = elements.filter { $0.elementType == .searchField && ($0.identifier == prompt || $0.label == prompt || $0.placeholderValue == prompt) }
                    let rows = elements.filter { $0.elementType == .button && $0.identifier == identifier }
                    let value = fields.first?.value as? String
                    let eligible = fields.count == 1 && value == query && rows.count == 1
                    // Snapshot attributes do not establish hit testing. Preserve
                    // the real native check before the original center-row tap.
                    let hittable = eligible && result.isHittable
                    let end = ProcessInfo.processInfo.systemUptime
                    observations.append("start=\(start), end=\(end), deadline=\(deadline), fields=\(fields.count), value=\(String(describing: value)), rows=\(rows.count), frames=\(rows.map(\.frame)), queriedHittability=\(eligible), hittable=\(hittable)")
                    return eligible && hittable && end <= deadline
                } catch {
                    observations.append("snapshot error=\(error), start=\(start), end=\(ProcessInfo.processInfo.systemUptime)")
                    return false
                }
            }
        }
        let readiness = XCTNSPredicateExpectation(predicate: ready, object: result)
        let verdict = XCTWaiter.wait(for: [readiness], timeout: 10)
        recordGeometryObservations(observations, context: "Station result \(stationID) query \(query)")
        if verdict != .completed {
            // Include evidence in the Actions assertion summary even when the
            // full simulator artifact is unavailable.
            let sample = observations.last ?? "No sample completed"
            XCTFail("Station \(stationID) readiness \(verdict), samples=\(observations.count), last=\(sample)")
            recordGeometryFailure(in: app, context: "Station search readiness")
            let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            capture.name = "Station search after failed readiness verdict"
            capture.lifetime = .keepAlways
            add(capture)
            return false
        }
        return true
    }

    @MainActor
    private func selectSearchResult(_ stationID: String, query: String, in app: XCUIApplication) {
        guard waitForSearchResult(stationID, query: query, in: app) else { return }
        let result = app.buttons["station-\(stationID)"]
        // Regression: the blank center between station text and route badges
        // must navigate just like either visible part of the native row label.
        result.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    @MainActor
    private func tapFreshConsent(_ consent: XCUIElement, in app: XCUIApplication) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 20
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard consent.exists, let sample = try? consent.snapshot(),
                  sample.identifier == "glanceUseLocation", sample.isEnabled,
                  !sample.frame.isEmpty, !sample.frame.isInfinite,
                  app.frame.contains(CGPoint(x: sample.frame.midX, y: sample.frame.midY)),
                  consent.isHittable else { return false }
            return ProcessInfo.processInfo.systemUptime <= deadline
        } }
        let wait = XCTNSPredicateExpectation(predicate: ready, object: consent)
        guard XCTWaiter.wait(for: [wait], timeout: 20) == .completed else {
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let evidence = XCTAttachment(string: "App: \(app.debugDescription)\nSpringBoard alerts: \(system.alerts.debugDescription)")
            evidence.name = "Consent readiness and possible obstructions"
            add(evidence)
            add(XCTAttachment(screenshot: XCUIScreen.main.screenshot()))
            XCTFail("Use my location did not become visible, enabled and hittable within 20 seconds")
            return false
        }
        consent.tap()
        return true
    }

    @MainActor
    private func grantFreshMapLocation(in app: XCUIApplication) {
        registerLocationPromptCleanup()
        let consent = app.buttons["glanceUseLocation"]
        guard tapFreshConsent(consent, in: app) else { return }
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow While Using App"]
        // SpringBoard can publish the button before it has an activation point.
        // Keep existence and hit testing within the original ten-second window.
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard allow.exists, let sample = try? allow.snapshot(), sample.isEnabled,
                  !sample.frame.isEmpty, !sample.frame.isInfinite,
                  sample.frame.midX.isFinite, sample.frame.midY.isFinite,
                  allow.isHittable else { return false }
            return ProcessInfo.processInfo.systemUptime <= deadline
        } }
        let wait = XCTNSPredicateExpectation(predicate: ready, object: allow)
        guard XCTWaiter.wait(for: [wait], timeout: 10) == .completed else {
            return XCTFail("Allow While Using App was not enabled and hittable within 10 seconds")
        }
        allow.tap()
        XCTAssertTrue(consent.waitForNonExistence(timeout: 10), "Consent action must yield to location discovery")
    }

    @MainActor
    private func registerLocationPromptCleanup() {
        // A failed SpringBoard query can leave the prompt over the next
        // test's fresh launch. Only clean up this app's location prompt.
        addTeardownBlock {
            await MainActor.run {
                let alerts = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts
                let prompt = NSPredicate(format: "label CONTAINS %@ AND label CONTAINS[c] %@", "StandClear", "location")
                let location = alerts.matching(prompt).firstMatch
                if location.exists, location.buttons["Don’t Allow"].exists {
                    location.buttons["Don’t Allow"].tap()
                }
            }
        }
    }

    @MainActor
    private func denyFreshMapLocation(in app: XCUIApplication) {
        registerLocationPromptCleanup()
        let consent = app.buttons["glanceUseLocation"]
        guard tapFreshConsent(consent, in: app) else { return }
        let deny = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Don’t Allow"]
        guard deny.waitForExistence(timeout: 10) else {
            return XCTFail("Expected the system location prompt after tapping Use my location")
        }
        // SpringBoard can expose a button before it has an activation point.
        // Check the snapshot bounds before asking XCTest for a hit test.
        let ready = NSPredicate { _, _ in MainActor.assumeIsolated {
            guard let frame = try? deny.snapshot().frame, !frame.isEmpty, !frame.isInfinite,
                  frame.midX.isFinite, frame.midY.isFinite else { return false }
            return deny.isHittable
        } }
        expectation(for: ready, evaluatedWith: deny)
        waitForExpectations(timeout: 10)
        deny.tap()
        XCTAssertTrue(deny.waitForNonExistence(timeout: 10))
        guard consent.waitForNonExistence(timeout: 10) else {
            XCTFail("Wait for denial before navigating or rotating")
            captureLocationGlance(in: app, context: "Consent still visible after denial, system denial button present = \(deny.exists)")
            return
        }
    }

    @MainActor
    private func activatePermissionPrompt(in app: XCUIApplication) {
        let search = app.buttons["searchButton"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        // Some fixtures relaunch with an existing grant or denial.
        let consent = app.buttons["glanceUseLocation"]
        if consent.exists {
            consent.tap()
            // The expanded map hides the navigation title. Trigger the monitor
            // on an inert corner of the map, away from the leading glance.
            let title = app.navigationBars["StandClear"].staticTexts["StandClear"]
            if title.exists {
                title.tap()
            } else {
                nativeMap(in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.15)).tap()
            }
        }
    }

    @MainActor
    private func waitForLayout(in app: XCUIApplication, expanded: Bool, readyControl: String = "searchButton") {
        // Rotation can return before the simulator window and accessibility frames
        // settle. Check geometry before asking XCTest to calculate a hit point.
        let ready = NSPredicate { _, _ in
            MainActor.assumeIsolated {
                let window = app.windows.firstMatch
                // SwiftUI can expose both presentations during adaptation.
                // Wait for a single control before requesting its frame.
                let controls = app.buttons.matching(identifier: readyControl)
                guard window.exists, controls.count == 1 else { return false }
                let control = controls.element(boundBy: 0)
                guard control.exists else { return false }
                let bounds = window.frame
                let frame = control.frame
                guard !bounds.isNull, !bounds.isInfinite, !frame.isNull, !frame.isInfinite,
                      bounds.width > 0, bounds.height > 0,
                      (bounds.width > bounds.height) == expanded,
                      frame.width > 0, frame.height > 0,
                      bounds.contains(frame),
                      !expanded || frame.midX > bounds.midX
                else { return false }
                return control.isHittable
            }
        }
        print("Waiting for \(readyControl), expanded=\(expanded)")
        expectation(for: ready, evaluatedWith: app)
        waitForExpectations(timeout: 20)
    }
}
