import CoreLocation
@testable import StandClear
import XCTest

final class NearbyGlanceProjectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let coordinate = CLLocationCoordinate2D(latitude: 40.75, longitude: -73.99)

    func testGlanceCountdownKeepsVisibleAndSpokenDeparturesInSync() throws {
        let service = NearbyArrivalGroup(first: arrival("next", seconds: 60),
                                         later: [arrival("following", seconds: 630)])
        let initial = try XCTUnwrap(GlanceCountdown(service: service, now: now))
        XCTAssertEqual(initial.compact, "1m, 11m")
        XCTAssertEqual(initial.spoken, "1 minute, then in 11 minutes")
        let imminent = try XCTUnwrap(GlanceCountdown(service: service, now: now.addingTimeInterval(31)))
        XCTAssertEqual(imminent.compact, "<1m, 10m")
        XCTAssertEqual(imminent.spoken, "less than a minute, then in 10 minutes")
        XCTAssertNil(GlanceCountdown(service: service, now: now.addingTimeInterval(61)))
        let single = try XCTUnwrap(GlanceCountdown(service: NearbyArrivalGroup(first: service.first), now: now))
        XCTAssertEqual(single.compact, "1m")
        XCTAssertEqual(single.spoken, "1 minute")
    }

    func testFollowingTrainRequiresSameReportedServiceAndDistinctTrip() throws {
        func train(_ id: String, _ seconds: Double, _ destination: String?, route: String = "6") -> Arrival {
            Arrival(routeId: route, stopId: "one", direction: "N", eta: now.timeIntervalSince1970 + seconds,
                    tripId: id, destStopId: destination)
        }
        let first = train("first", 150, "end")
        let second = train("second", 630, "end")
        let rows = project([station("one")], arrivals: [second, first, first, train("third", 900, "end")])
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.northService?.arrivals.map(\.tripId), ["first", "second"])
        XCTAssertNil(row.southService)
        for (leading, trailing) in [("", "middle"), ("first", "  "), ("first", " first ")] {
            let service = try XCTUnwrap(project([station("one")], arrivals: [
                train(leading, 150, "end"), train(trailing, 300, "end"), second,
            ]).first?.northService)
            XCTAssertEqual(service.first.tripId, leading)
            XCTAssertTrue(service.later.isEmpty, "An ambiguous trip must not imply another train")
        }
        let interrupted = try XCTUnwrap(project([station("one")], arrivals: [
            first, train("branch", 300, "other"), second,
        ]).first?.northService)
        XCTAssertTrue(interrupted.later.isEmpty, "Do not skip a different branch to find a matching later train")
        for other in [train("branch", 300, "other"), train("unknown", 300, nil),
                      train("express", 300, "end", route: "6X"), train("late", 2701, "end")] {
            let group = try XCTUnwrap(project([station("one")], arrivals: [first, other]).first?.northService)
            XCTAssertTrue(group.later.isEmpty)
        }
    }

    func testTripIDTieBreakDoesNotEstablishALaterDeparture() throws {
        func train(_ id: String, _ seconds: Double) -> Arrival {
            Arrival(routeId: "6", stopId: "one", direction: "N", eta: now.timeIntervalSince1970 + seconds,
                    tripId: id, destStopId: "end")
        }
        let first = train("a", 150)
        let tied = train("b", 150)
        for arrivals in [[first, tied], [tied, first, train("c", 300)]] {
            let service = try XCTUnwrap(project([station("one")], arrivals: arrivals).first?.northService)
            let countdown = try XCTUnwrap(GlanceCountdown(service: service, now: now))
            XCTAssertEqual(countdown.compact, "3m")
            XCTAssertEqual(countdown.spoken, "3 minutes")
        }
        // Distinct timestamps can legitimately round to the same minute.
        let updated = try XCTUnwrap(project([station("one")], arrivals: [train("b", 170), first]).first?.northService)
        XCTAssertEqual(updated.arrivals.map(\.tripId), ["a", "b"])
    }

    func testTiedSecondDepartureCannotChooseABranchByTripID() throws {
        func train(_ id: String, _ seconds: Double, _ destination: String) -> Arrival {
            Arrival(routeId: "6", stopId: "one", direction: "N", eta: now.timeIntervalSince1970 + seconds,
                    tripId: id, destStopId: destination)
        }
        let first = train("first", 90, "end")
        let second = train("b", 300, "end")
        for other in [train("a", 300, "branch"), train("c", 300, "branch")] {
            let row = try XCTUnwrap(project([station("one")], arrivals: [other, second, first]).first)
            XCTAssertEqual(row.northService?.arrivals.map(\.tripId), ["first"])
        }
        let later = train("a", 301, "branch")
        let row = try XCTUnwrap(project([station("one")], arrivals: [later, second, first]).first)
        XCTAssertEqual(row.northService?.arrivals.map(\.tripId), ["first", "b"])
    }

    func testFollowingTrainBecomesNextOnRefreshAndBothTimesExpireTogether() throws {
        let trains = [60, 300, 600].map { seconds in
            Arrival(routeId: "6", stopId: "one", direction: "N", eta: now.timeIntervalSince1970 + Double(seconds),
                    tripId: "trip-\(seconds)", destStopId: "end")
        }
        let refreshed = now.addingTimeInterval(180)
        let feed = Snapshot(generatedAt: refreshed.timeIntervalSince1970 * 1000, trains: [], arrivals: trains)
        func row(at time: Date) throws -> NearbyGlanceRow {
            try XCTUnwrap(NearbyGlanceProjection.rows(stations: [station("one")], lines: [line("6")],
                                                      snapshot: feed, coordinate: coordinate, now: time).first)
        }
        let initial = try XCTUnwrap(project([station("one")], arrivals: trains).first)
        XCTAssertEqual(initial.northService?.arrivals.map(\.tripId), ["trip-60", "trip-300"])
        let updated = try row(at: refreshed)
        XCTAssertEqual(updated.id, initial.id)
        XCTAssertEqual(updated.northService?.arrivals.map(\.tripId), ["trip-300", "trip-600"])
        let stale = try row(at: refreshed.addingTimeInterval(60))
        XCTAssertEqual(stale.id, initial.id)
        XCTAssertNil(stale.northService)
    }

    func testRefreshDropsDivertedTrainAndWithholdsBothTimesDuringFeedFailure() throws {
        func row(destination: String, unavailable: Bool = false) throws -> NearbyGlanceRow {
            let arrivals = [
                Arrival(routeId: "A", stopId: "A38S", direction: "S", eta: now.timeIntervalSince1970 + 120,
                        tripId: "first", destStopId: "H11"),
                Arrival(routeId: "A", stopId: "A38S", direction: "S", eta: now.timeIntervalSince1970 + 300,
                        tripId: "second", destStopId: destination),
            ]
            return try XCTUnwrap(NearbyGlanceProjection.rows(
                stations: [station("A38S", routes: ["A"])], lines: [line("A")], snapshot: snapshot(arrivals),
                coordinate: coordinate, now: now, feedUnavailable: unavailable
            ).first)
        }
        let original = try row(destination: "H11")
        let diverted = try row(destination: "A65")
        let offline = try row(destination: "H11", unavailable: true)
        XCTAssertEqual(original.id, diverted.id)
        XCTAssertEqual(original.id, offline.id)
        XCTAssertEqual(original.southService?.arrivals.map(\.tripId), ["first", "second"])
        XCTAssertEqual(diverted.southService?.arrivals.map(\.tripId), ["first"])
        XCTAssertNil(offline.southService)
    }

    func testFollowingTrainsStayWithTheirOwnDirectionAndPlatform() throws {
        let stop = station("one")
        let complex = Station(id: stop.id, stop: stop.stop, stopIDs: ["one", "two"], routes: stop.routes)
        func train(_ id: String, _ seconds: Double, _ direction: String, _ platform: String) -> Arrival {
            Arrival(routeId: "6", stopId: platform, direction: direction, eta: now.timeIntervalSince1970 + seconds,
                    tripId: id, destStopId: "end")
        }
        let row = try XCTUnwrap(project([complex], arrivals: [
            train("s1", 90, "S", "one"), train("n1", 120, "N", "one"),
            train("s2", 180, "S", "one"), train("n2", 240, "N", "two"),
        ]).first)
        XCTAssertEqual(row.southService?.arrivals.map(\.tripId), ["s1", "s2"])
        XCTAssertEqual(row.northService?.arrivals.map(\.tripId), ["n1"])
    }

    func testUnknownExpressSuffixCannotBorrowBaseServicePrediction() throws {
        let predictions = [arrival("unsupported", route: "AX", seconds: 30), arrival("valid", route: "A", seconds: 90)]
        let row = try XCTUnwrap(project([station("one", routes: ["A"])], lines: [line("A")], arrivals: predictions).first)
        XCTAssertEqual(row.north?.tripId, "valid")
        let exact = try XCTUnwrap(project([station("one", routes: ["AX"])], lines: [line("AX")], arrivals: predictions).first)
        XCTAssertEqual(exact.north?.tripId, "unsupported", "An exact unknown identity remains available without an invented alias")
    }

    func testGroupsSameColorServicesWithinStationWithoutMergingUnrelatedSameNames() {
        let stations = [station("one", routes: ["1", "2", "R"]), station("two", routes: ["1"], offset: 0.001)]
        let rows = project(stations, lines: [line("1", "#ee352e"), line("2", "EE352E"), line("R", "FCCC0A")])
        XCTAssertEqual(rows.map(\.station.id), ["one", "one", "two"])
        XCTAssertEqual(rows[0].routes, ["1", "2"])
        XCTAssertEqual(rows[0].color, "EE352E")
        XCTAssertEqual(Set(rows.map(\.id)).count, 3)
    }

    func testChoosesNextValidPredictionInEachDirectionAndMatchesExpressRoute() throws {
        let arrivals = [arrival("later", seconds: 180), arrival("express", route: "6X", seconds: 60),
                        arrival("south", direction: "S", seconds: 120),
                        arrival("unknown", direction: "?", seconds: 1),
                        arrival("expired", seconds: -1), arrival("too-late", direction: "S", seconds: 2701)]
        let row = try XCTUnwrap(project([station("one")], arrivals: arrivals).first)
        XCTAssertEqual(row.north?.tripId, "express")
        let service = try TransitRouteIdentity(XCTUnwrap(row.north?.routeId))
        XCTAssertEqual(service.baseID, "6")
        XCTAssertEqual(service.bullet, "6")
        XCTAssertEqual(service.spokenName, "6 Express")
        XCTAssertTrue(service.isExpress)
        XCTAssertFalse(TransitRouteIdentity("6").isExpress)
        XCTAssertEqual(TransitRouteIdentity("X").baseID, "X")
        XCTAssertEqual(TransitRouteIdentity("GS").spokenName, "42 Street Shuttle")
        XCTAssertEqual(row.south?.tripId, "south")
        let boundary = try XCTUnwrap(project([station("one")], arrivals: [arrival("limit", seconds: 2700)]).first)
        XCTAssertEqual(boundary.north?.tripId, "limit")
    }

    func testStaleFailedAndMissingSnapshotsKeepStationIdentityButNeverPredictions() {
        let stations = [station("one")]
        let fresh = snapshot([arrival("next")])
        let stale = Snapshot(generatedAt: (now.timeIntervalSince1970 - 60) * 1000, trains: [], arrivals: fresh.arrivals)
        for data in [nil, stale, fresh] as [Snapshot?] {
            let rows = NearbyGlanceProjection.rows(stations: stations, lines: [line("6")], snapshot: data,
                                                   coordinate: coordinate, now: now, feedUnavailable: data?.generatedAt == fresh.generatedAt)
            XCTAssertEqual(rows.map(\.station.id), ["one"])
            XCTAssertNil(rows.first?.north)
            XCTAssertNil(rows.first?.south)
        }
    }

    func testFollowingVehicleAgesOutWhileFirstPredictionAndFeedRemainFresh() throws {
        let timestamp = now.timeIntervalSince1970
        let vehicle = Train(id: "second", routeId: "6", direction: "N", progress: 0,
                            prevStopId: "previous", nextStopId: "one", status: "IN_TRANSIT_TO",
                            lastReportedAt: timestamp - 90)
        let feed = Snapshot(generatedAt: timestamp * 1000, trains: [vehicle], arrivals: [
            Arrival(routeId: "6", stopId: "one", direction: "N", eta: timestamp + 120,
                    tripId: "first", destStopId: "end"),
            Arrival(routeId: "6", stopId: "one", direction: "N", eta: timestamp + 300,
                    tripId: "second", destStopId: "end"),
        ])
        func countdown(at time: Date) throws -> GlanceCountdown {
            let rows = NearbyGlanceProjection.rows(stations: [station("one")], lines: [line("6")],
                                                   snapshot: feed, coordinate: coordinate, now: time)
            let service = try XCTUnwrap(rows.first?.northService)
            return try XCTUnwrap(GlanceCountdown(service: service, now: time))
        }
        let boundary = try countdown(at: now)
        XCTAssertEqual(boundary.compact, "2m, 5m")
        XCTAssertEqual(boundary.spoken, "2 minutes, then in 5 minutes")
        let nextTick = try countdown(at: now.addingTimeInterval(1))
        XCTAssertEqual(nextTick.compact, "2m")
        XCTAssertEqual(nextTick.spoken, "2 minutes")
    }

    func testStaleVehicleDoesNotWinAndStoppedVehicleDoesNotInventNow() throws {
        let trains = [Train(id: "old", routeId: "6", direction: "N", progress: 0, prevStopId: "one", nextStopId: "one",
                            status: "STOPPED_AT", lastReportedAt: now.timeIntervalSince1970 - 91),
                      Train(id: "parked", routeId: "6", direction: "S", progress: 0, prevStopId: "one", nextStopId: "one",
                            status: "STOPPED_AT", lastReportedAt: now.timeIntervalSince1970)]
        let data = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000, trains: trains,
                            arrivals: [arrival("old", seconds: 1), arrival("trip-only", seconds: 120)])
        let row = try XCTUnwrap(NearbyGlanceProjection.rows(stations: [station("one")], lines: [line("6")],
                                                            snapshot: data, coordinate: coordinate, now: now).first)
        XCTAssertEqual(row.north?.tripId, "trip-only")
        XCTAssertNil(row.south)
    }

    func testClosestComplexKeepsFourthColorEvenWhenPredictionsDisappear() {
        let routes = ["GS", "7", "1", "2", "3", "N", "Q", "R", "W"]
        let colors = ["7C858C", "9A38A1", "D82233", "D82233", "D82233", "F6BC26", "F6BC26", "F6BC26", "F6BC26"]
        let lines = zip(routes, colors).map { line($0.0, $0.1) }
        let stations = [station("other", routes: ["7"], offset: 0.001), station("one", routes: routes)]
        let rows = project(stations, lines: lines, arrivals: [arrival("next", route: "N")])
        XCTAssertEqual(rows.map(\.routes), [["GS"], ["7"], ["1", "2", "3"], ["N", "Q", "R", "W"]])
        XCTAssertEqual(rows.last?.north?.tripId, "next")
        XCTAssertEqual(project(stations, lines: lines).map(\.id), rows.map(\.id))
        let closer = station("nearer", routes: ["7"])
        let farther = station("one", routes: routes, offset: 0.001)
        XCTAssertEqual(project([farther, closer], lines: lines).map(\.station.id), ["nearer", "one", "one"])
    }

    func testDistanceRadiusLimitAndInvalidLocation() {
        let stations = [station("far", offset: 0.02), station("third", offset: 0.003),
                        station("second", offset: 0.002), station("fourth", offset: 0.004), station("one")]
        XCTAssertEqual(project(stations).map(\.station.id), ["one", "second", "third"])
        for origin in [nil, CLLocationCoordinate2D(latitude: .nan, longitude: 0),
                       CLLocationCoordinate2D(latitude: 91, longitude: 0)] as [CLLocationCoordinate2D?]
        {
            XCTAssertTrue(NearbyGlanceProjection.rows(stations: stations, lines: [line("6")], snapshot: nil,
                                                      coordinate: origin, now: now).isEmpty)
        }
        XCTAssertTrue(project([station("far", offset: 0.02)]).isEmpty)
    }

    func testMissingPredictionsDoNotHideCloserGroupsOrReorderAfterRefresh() {
        let stations = [station("one", routes: ["R", "6", "1"])]
        let lines = [line("R", "FCCC0A"), line("6", "00933C"), line("1", "EE352E")]
        let empty = project(stations, lines: lines)
        let updated = project(stations, lines: lines, arrivals: [arrival("red-first", route: "1", seconds: 1)])
        XCTAssertEqual(empty.map(\.id), updated.map(\.id))
        XCTAssertEqual(empty.count, 3)
        XCTAssertNil(updated.first?.north)
        XCTAssertEqual(updated[1].north?.tripId, "red-first")
    }

    private func station(_ id: String, routes: [String] = ["6"], offset: Double = 0) -> Station {
        Station(id: id, stop: Stop(id: id, name: "Same name", lat: coordinate.latitude + offset,
                                   lng: coordinate.longitude, shapeIdx: 0), stopIDs: [id], routes: routes)
    }

    private func line(_ route: String, _ color: String = "00933C") -> SubwayLine {
        SubwayLine(id: route, routeId: route, color: color, stops: [], shape: [])
    }

    private func arrival(_ id: String, route: String = "6", direction: String = "N", seconds: Double = 60) -> Arrival {
        Arrival(routeId: route, stopId: "one", direction: direction, eta: now.timeIntervalSince1970 + seconds,
                tripId: id, destStopId: nil)
    }

    private func snapshot(_ arrivals: [Arrival]) -> Snapshot {
        Snapshot(generatedAt: now.timeIntervalSince1970 * 1000, trains: [], arrivals: arrivals)
    }

    private func project(_ stations: [Station], lines: [SubwayLine]? = nil, arrivals: [Arrival] = []) -> [NearbyGlanceRow] {
        NearbyGlanceProjection.rows(stations: stations, lines: lines ?? [line("6")], snapshot: snapshot(arrivals),
                                    coordinate: coordinate, now: now)
    }
}
