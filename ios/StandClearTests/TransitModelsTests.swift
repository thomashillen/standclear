import CoreLocation
@testable import StandClear
import XCTest

final class TransitModelsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @MainActor
    func testScheduledBranchDiscoveryAndLiveEvidence() throws {
        let patterns = ["A": ["A61", "H01"], "J": ["J14", "J15"], "2": ["257", "256"],
                        "5": ["257", "256"], "R": ["G08", "G09"]]
        let stops: [(String, String, Double, Double)] = [
            ("A61", "Rockaway Blvd", 40.680429, -73.843853), ("H01", "Aqueduct Racetrack", 40.672097, -73.835919),
            ("J14", "104 St", 40.695178, -73.84433), ("J15", "Woodhaven Blvd", 40.693879, -73.851576),
            ("257", "New Lots Av", 40.666235, -73.884079), ("256", "Van Siclen Av", 40.665449, -73.889395),
            ("G08", "Forest Hills-71 Av", 40.721691, -73.844521), ("G09", "67 Av", 40.726523, -73.852719),
            ("A63", "104 St", 40.681711, -73.837683), ("A65", "Ozone Park-Lefferts Blvd", 40.685951, -73.825798),
            ("247", "Flatbush Av-Brooklyn College", 40.632836, -73.947642), ("R45", "Bay Ridge-95 St", 40.616622, -74.030876),
        ]
        var parents: [[String: Any]] = []
        for (id, name, lat, lng) in stops {
            var days: [String: Int] = [:]
            for (route, ids) in patterns where ids.contains(id) { days[route] = 127 }
            if id == "A63" || id == "A65" { days = ["A": 127] }
            if id == "247" { days = ["2": 127, "5": 31] }
            if id == "R45" { days = ["R": 127] }
            parents.append(["id": id, "name": name, "lat": lat, "lng": lng, "routeDays": days])
        }
        var geometry: [String: Any] = [:]
        for (route, ids) in patterns {
            let ordered = try ids.enumerated().map { index, id in
                var stop = try XCTUnwrap(parents.first { ($0["id"] as? String) == id })
                stop["shapeIdx"] = index
                return stop
            }
            geometry[route] = ["id": route, "routeId": route, "color": "000000", "shape": [], "stops": ordered] as [String: Any]
        }
        let payload: [String: Any] = ["lines": geometry, "stationCatalog": [
            "version": 1, "feedVersion": "fixture", "start": "20261101", "end": "20270515", "stations": parents,
        ] as [String: Any]]
        let decoded = try JSONDecoder().decode(StaticData.self, from: JSONSerialization.data(withJSONObject: payload))
        let lines = Array(decoded.lines.values)
        let stations = Transit.stations(lines, catalog: try XCTUnwrap(decoded.stationCatalog))
        let branch = try XCTUnwrap(Transit.searchStations(stations, query: "Lefferts").first)
        XCTAssertEqual(branch.id, "A65")
        XCTAssertEqual(Transit.searchStations(stations, query: "Ozone Park").first?.id, branch.id)
        XCTAssertEqual(Set(Transit.searchStations(stations, query: "104 St").map(\.id)), ["J14", "A63"])
        let flatbush = try XCTUnwrap(Transit.searchStations(stations, query: "Flatbush").first)
        XCTAssertEqual(flatbush.scheduleNote(at: now), "Scheduled: 5 weekdays")
        XCTAssertEqual(flatbush.scheduleNote(at: .distantPast), "Schedule starts 2026-11-01")
        XCTAssertEqual(flatbush.scheduleNote(at: .distantFuture), "Schedule expired 2027-05-15")
        let domain = "StandClear.Catalog.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        FavoriteStations(defaults: defaults).toggle("R45")
        let saved = try XCTUnwrap(FavoriteStations(defaults: defaults).resolved(in: stations).first)
        XCTAssertEqual(saved.stop.name, "Bay Ridge-95 St")
        XCTAssertEqual(saved.stopIDs, ["R45"])
        var selection = DirectionsSelection()
        selection.setDestination(saved.id)
        XCTAssertEqual(selection.destination(in: stations)?.id, "R45")
        let closest = try XCTUnwrap(stations.first { $0.id == "A63" })
        selection.suggestOrigin(stations: stations, coordinate: closest.stop.coordinate)
        XCTAssertEqual(selection.originID, "A61")
        selection.originID = branch.id
        selection.suggestOrigin(stations: stations, coordinate: closest.stop.coordinate)
        XCTAssertEqual(selection.originID, "A65")
        let end = try XCTUnwrap(stations.first { $0.id == "H01" })
        XCTAssertTrue(TripPlanner.plans(lines: lines, stations: stations, from: branch, to: end).isEmpty)
        let prediction = Arrival(routeId: "A", stopId: "A65", direction: "N", eta: now.timeIntervalSince1970 + 150,
                                 tripId: "branch", destStopId: nil)
        let live = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000, trains: [], arrivals: [prediction])
        XCTAssertTrue(Transit.arrivals(for: branch, snapshot: nil, now: now).isEmpty)
        XCTAssertEqual(Transit.arrivals(for: branch, snapshot: live, now: now).map(\.id), [prediction.id])
        XCTAssertTrue(Transit.arrivals(for: branch, snapshot: live, now: now.addingTimeInterval(61)).isEmpty)
    }

    func testOptionalCatalogFallbackAndExactDestination() throws {
        let parent = #"{"id":"A65","name":"Ozone Park-Lefferts Blvd","lat":40.685951,"lng":-73.825798,"routeDays":{"A":127}}"#
        func decode(_ extra: String) throws -> StaticData {
            let json = #"{"lines":{"A":{"id":"A","routeId":"A","color":"000000","shape":[],"stops":[{"id":"A61","name":"Rockaway Blvd","lat":40.68,"lng":-73.84,"shapeIdx":0}]}}"# + extra + "}"
            return try JSONDecoder().decode(StaticData.self, from: Data(json.utf8))
        }
        let catalog = #","stationCatalog":{"version":1,"feedVersion":"fixture","start":"20261101","end":"20270515","stations":[{"id":"A61","name":"Rockaway Blvd","lat":40.68,"lng":-73.84,"routeDays":{"A":127}},"# + parent + "]}"
        let arrival = Arrival(routeId: "A", stopId: "A61", direction: "S", eta: 0, tripId: "fixture", destStopId: "A65")
        let loaded = try decode(catalog)
        XCTAssertEqual(arrival.destinationName(in: Array(loaded.lines.values)), "Ozone Park-Lefferts Blvd")
        XCTAssertEqual(loaded.lines["A"]?.stops.map(\.id), ["A61"])
        for invalid in ["20260229", "20261301", "20270516", "２０２６１１０１", "2026111"] {
            XCTAssertNil(try decode(catalog.replacingOccurrences(of: "20261101", with: invalid)).stationCatalog)
        }
        let leapDay = try XCTUnwrap(ScheduleWindow(start: "20280229", end: "20280229"))
        let formatter = ISO8601DateFormatter()
        XCTAssertNil(leapDay.warning(at: try XCTUnwrap(formatter.date(from: "2028-03-01T04:59:59Z"))))
        XCTAssertEqual(leapDay.warning(at: try XCTUnwrap(formatter.date(from: "2028-03-01T05:00:00Z"))),
                       "Schedule expired 2028-02-29")
        for extra in ["", #","stationCatalog":false"#, catalog.replacingOccurrences(of: "40.685951", with: "91"),
                      catalog.replacingOccurrences(of: "A65", with: "A61"), catalog.replacingOccurrences(of: "version\":1", with: "version\":2")] {
            let data = try decode(extra)
            XCTAssertNil(data.stationCatalog)
            XCTAssertEqual(Transit.stations(Array(data.lines.values), catalog: data.stationCatalog).map(\.id), ["A61"])
            XCTAssertNil(arrival.destinationName(in: Array(data.lines.values)))
        }
    }

    func testAdvisoryRouteTokensPreserveSourceAndRecognizeOnlyExactFlatKnownIDs() {
        let source = "[2][3] trains; Downtown [1] skips.\n[FS] and [6X] resume; [AX] [planned] [1,2] [ f ] [6x]."
        let content = AdvisoryTextContent(source)
        XCTAssertEqual(content.segments.map(\.source).joined(), source)
        let routes = content.segments.compactMap { segment -> String? in
            if case let .route(id) = segment {
                return id
            }; return nil
        }
        XCTAssertEqual(routes, ["2", "3", "1", "FS", "6X"])
        XCTAssertEqual(content.spokenText,
                       "Route 2 Route 3 trains; Downtown Route 1 skips.\nRoute Franklin Avenue Shuttle and Route 6 Express resume; [AX] [planned] [1,2] [ f ] [6x].")
    }

    func testAdvisoryNestedMalformedAndUnknownBracketsRemainLiteral() {
        for source in ["[[1]]", "[foo[1]bar]", "[foo[1]", "[1", "1]", "[]", "[AX]", "  [planned]\n", ""] {
            let content = AdvisoryTextContent(source)
            XCTAssertEqual(content.segments.map(\.source).joined(), source)
            XCTAssertEqual(content.spokenText, source)
            XCTAssertFalse(content.segments.contains {
                if case .route = $0 {
                    true
                } else {
                    false
                }
            })
        }
        let mixed = AdvisoryTextContent("[[1]] then [F]; [foo[1]bar] then [GS]")
        XCTAssertEqual(mixed.segments.map(\.source).joined(), "[[1]] then [F]; [foo[1]bar] then [GS]")
        XCTAssertEqual(mixed.spokenText, "[[1]] then Route F; [foo[1]bar] then Route 42 Street Shuttle")
    }

    func testAdvisoryImageFailureRestoresExactOriginalTokenWithoutLosingWords() {
        let source = "[2][3] trains\nvia [FS], not [AX]."
        let content = AdvisoryTextContent(source)
        let failed: [String] = content.segments.map { segment in
            segment.rendered(literal: { $0 }, route: { _ in nil })
        }
        XCTAssertEqual(failed.joined(), source)
        let partial: [String] = content.segments.map { segment in
            segment.rendered(literal: { $0 }, route: { $0 == "2" ? "<2 bullet>" : nil })
        }
        XCTAssertEqual(partial.joined(), "<2 bullet>[3] trains\nvia [FS], not [AX].")
    }

    func testLineTitlesDistinguishSharedShuttleBullets() {
        let shuttles = ["GS", "FS", "H"].map { TransitRouteIdentity($0) }
        XCTAssertEqual(shuttles.map(\.bullet), ["S", "S", "S"])
        XCTAssertEqual(shuttles.map(\.lineTitle), ["42 Street Shuttle", "Franklin Avenue Shuttle", "Rockaway Park Shuttle"])
        XCTAssertEqual(TransitRouteIdentity("SI").lineTitle, "Staten Island Railway")
        XCTAssertEqual(TransitRouteIdentity("4").lineTitle, "4 line")
        XCTAssertEqual(TransitRouteIdentity("6X").lineTitle, "6 Express line")
    }

    func testSharedRouteIdentityPreservesKnownIDsAndDoesNotInventExpressServices() {
        for (reported, base) in [("6X", "6"), ("7X", "7"), ("FX", "F")] {
            let identity = TransitRouteIdentity(reported)
            XCTAssertTrue(identity.isExpress)
            XCTAssertEqual(identity.baseID, base)
            XCTAssertEqual(identity.spokenName, "\(base) Express")
        }
        for unknown in ["AX", "4X", "GSX", "BUSX", "6x", ""] {
            let identity = TransitRouteIdentity(unknown)
            XCTAssertFalse(identity.isExpress)
            XCTAssertEqual(identity.baseID, unknown)
            XCTAssertEqual(identity.bullet, unknown)
            XCTAssertEqual(identity.spokenName, unknown)
        }
        for (route, name) in ["GS": "42 Street Shuttle", "FS": "Franklin Avenue Shuttle", "H": "Rockaway Park Shuttle",
                              "S": "Shuttle", "SI": "Staten Island Railway"]
        {
            let identity = TransitRouteIdentity(route)
            XCTAssertEqual(identity.baseID, route, "Shuttle identities must not merge for routing")
            XCTAssertEqual(identity.spokenName, name)
            XCTAssertEqual(TransitBulletStyle(routeID: route).spokenName, identity.spokenName)
        }
    }

    func testCanonicalBulletFamiliesAndForegrounds() {
        let families = [
            "D82233": ["1", "2", "3"], "009952": ["4", "5", "6", "6X"],
            "9A38A1": ["7", "7X"], "0062CF": ["A", "C", "E"],
            "EB6800": ["B", "D", "F", "FX", "M"], "799534": ["G"],
            "8E5C33": ["J", "Z"], "7C858C": ["L", "S", "GS", "FS", "H"],
            "F6BC26": ["N", "Q", "R", "W"], "08179C": ["SI"],
        ]
        for (hex, routes) in families {
            for route in routes {
                let style = TransitBulletStyle(routeID: route)
                XCTAssertEqual(style.colorHex, hex, route)
                XCTAssertEqual(style.usesBlackLetter, hex == "F6BC26", route)
            }
        }
    }

    func testBulletExpressIdentityDoesNotGuessUnknownSuffixes() {
        for route in ["6X", "7X", "FX"] {
            let style = TransitBulletStyle(routeID: route)
            XCTAssertTrue(style.isExpress)
            XCTAssertEqual(style.bullet, String(route.dropLast()))
            XCTAssertTrue(style.spokenName.hasSuffix(" Express"))
        }
        for route in ["AX", "BUSX", "unknown", "", "6x"] {
            let style = TransitBulletStyle(routeID: route)
            XCTAssertNil(style.colorHex)
            XCTAssertFalse(style.isExpress)
            XCTAssertEqual(style.bullet, route)
            XCTAssertEqual(style.spokenName, route)
        }
    }

    func testShuttleBulletsRetainDistinctAccessibleIdentities() {
        let names = ["GS": "42 Street Shuttle", "FS": "Franklin Avenue Shuttle", "H": "Rockaway Park Shuttle"]
        for (route, name) in names {
            let style = TransitBulletStyle(routeID: route)
            XCTAssertEqual(style.bullet, "S")
            XCTAssertEqual(style.spokenName, name)
        }
        XCTAssertEqual(TransitBulletStyle(routeID: "SI").spokenName, "Staten Island Railway")
    }

    func testStationNameSearchRanksPrefixesAndMatchesReorderedAbbreviations() {
        let names = ["14 St-Union Sq", "Times Sq-42 St", "Union Square", "Squire Road", "Cortelyou Rd"]
        let stations = names.map { name in
            Station(id: name, stop: Stop(id: name, name: name, lat: 0, lng: 0, shapeIdx: 0), stopIDs: [name], routes: [])
        }
        func results(_ query: String) -> [String] {
            Transit.searchStations(stations, query: query).map(\.id)
        }
        XCTAssertEqual(results("  UNION   sq "), ["Union Square", "14 St-Union Sq"])
        XCTAssertEqual(results("42 Square times"), ["Times Sq-42 St"])
        XCTAssertEqual(results("square"), ["Times Sq-42 St", "Union Square", "14 St-Union Sq"])
        XCTAssertEqual(results("times union"), [])
        XCTAssertEqual(results("  "), names)
    }

    func testNearbyPreviewCombinesOnlyMatchingServicesWithinFirstThreePredictions() {
        func prediction(_ id: String, route: String = "1", direction: String = "N", destination: String? = "101") -> Arrival {
            Arrival(routeId: route, stopId: "127", direction: direction, eta: now.timeIntervalSince1970 + 120, tripId: id, destStopId: destination)
        }
        let first = prediction("first"), south = prediction("south", direction: "S"), later = prediction("later")
        let groups = NearbyArrivalGroup.groups([first, south, later, prediction("beyond-preview")])
        XCTAssertEqual(groups.map(\.id), [first.id, south.id])
        XCTAssertEqual(groups[0].arrivals.map(\.tripId), ["first", "later"])
        XCTAssertEqual(groups[1].arrivals.map(\.tripId), ["south"])
        XCTAssertTrue(NearbyArrivalGroup.groups([]).isEmpty)
        for distinct in [prediction("express", route: "1X"), prediction("short-turn", destination: "126"),
                         prediction("missing", destination: nil), prediction("empty", destination: ""),
                         prediction("unknown-direction", direction: "?")]
        {
            XCTAssertEqual(NearbyArrivalGroup.groups([first, distinct]).count, 2)
        }
        XCTAssertEqual(NearbyArrivalGroup.groups([prediction("a", destination: nil), prediction("b", destination: nil)]).count, 2)
        XCTAssertEqual(NearbyArrivalGroup.groups([prediction("a", direction: "?"), prediction("b", direction: "?")]).count, 2)
    }

    func testStationArrivalGroupsPreserveLaterDirectionsAndIndependentPreviews() throws {
        let station = Station(id: "631", stop: stop("631"), stopIDs: ["631"], routes: ["4"])
        func prediction(_ trip: String, _ direction: String, _ seconds: Int) -> Arrival {
            Arrival(routeId: "4", stopId: "631", direction: direction, eta: now.timeIntervalSince1970 + Double(seconds), tripId: trip, destStopId: nil)
        }
        let north = (1 ... 22).map { prediction("n\($0)", "N", $0 * 30) }
        let south = (1 ... 6).map { prediction("s\($0)", "S", 720 + $0 * 30) }
        let unknown = prediction("unknown", "?", 960)
        let feed = snapshot(arrivals: Array((north + south + [unknown]).reversed()))
        let groups = StationArrivalGroup.groups(Transit.arrivals(for: station, snapshot: feed, now: now))
        XCTAssertEqual(groups.map(\.direction), [.north, .south, .unknown])
        let n = try XCTUnwrap(groups.first { $0.direction == .north })
        let s = try XCTUnwrap(groups.first { $0.direction == .south })
        XCTAssertEqual(n.visible(expanded: false).map(\.id), north.prefix(4).map(\.id))
        XCTAssertEqual(s.visible(expanded: false).map(\.id), south.prefix(4).map(\.id))
        XCTAssertEqual(n.visible(expanded: true).map(\.id), north.map(\.id))
        XCTAssertEqual(s.visible(expanded: true).map(\.id), south.map(\.id))
        XCTAssertEqual(groups.map(\.overflowCount), [18, 2, 0])
        XCTAssertEqual(groups.last?.arrivals.map(\.id), [unknown.id])
        XCTAssertTrue(StationArrivalGroup.groups([]).isEmpty)
        let oneDirection = StationArrivalGroup.groups([north[0]])
        XCTAssertEqual(oneDirection.map(\.direction), [.north, .south])
        XCTAssertTrue(try XCTUnwrap(oneDirection.last).arrivals.isEmpty)
    }

    func testSnapshotUsesMillisecondsAndExpiresAtSixtySeconds() {
        XCTAssertTrue(snapshot(age: 59.999).isFresh(at: now))
        XCTAssertFalse(snapshot(age: 60).isFresh(at: now))
        XCTAssertFalse(snapshot(age: 120).isFresh(at: now))
        let secondsInsteadOfMilliseconds = Snapshot(generatedAt: now.timeIntervalSince1970, trains: [], arrivals: [])
        XCTAssertFalse(secondsInsteadOfMilliseconds.isFresh(at: now))
    }

    func testInvalidAndFutureSnapshotTimestampsAreNotFresh() {
        for timestamp in [Double.nan, .infinity, -.infinity, 0, -1] {
            XCTAssertFalse(Snapshot(generatedAt: timestamp, trains: [], arrivals: []).isFresh(at: now))
        }
        XCTAssertTrue(snapshot(age: -5).isFresh(at: now))
        XCTAssertFalse(snapshot(age: -5.001).isFresh(at: now))
    }

    func testTripOnlyLastWinsDedupPreservesTerminusQueue() {
        let earlier = train(id: "trip-a", progress: 0.1)
        let later = train(id: "trip-a", progress: 0.8)
        let otherTripAtSamePlatform = train(id: "trip-b", progress: 0.8)
        let data = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000,
                            trains: [earlier, otherTripAtSamePlatform, later], arrivals: [])
        XCTAssertEqual(data.uniqueTrains.map(\.id), ["trip-a", "trip-b"])
        XCTAssertEqual(data.uniqueTrains.first?.progress, 0.8)
        XCTAssertEqual(data.uniqueTrains.last?.nextStopId, data.uniqueTrains.first?.nextStopId)
    }

    func testExplicitComplexMergesPlatformsAndUnionsRoutes() throws {
        let unionSquare = Transit.stations([
            line(route: "6", stops: [stop("635", name: "14 St-Union Sq")]),
            line(route: "4", stops: [stop("635", name: "14 St-Union Sq")]),
            line(route: "L", stops: [stop("L03", name: "14 St-Union Sq")]),
            line(route: "N", stops: [stop("R20", name: "14 St-Union Sq")]),
        ])
        XCTAssertEqual(unionSquare.count, 1)
        let station = try XCTUnwrap(unionSquare.first)
        XCTAssertEqual(station.stopIDs, ["635", "L03", "R20"])
        XCTAssertEqual(station.routes, ["4", "6", "L", "N"])
        XCTAssertEqual(station.id, "635")
    }

    func testComplexCanonicalIDFollowsAllowlistOrderAndPositionUsesPlatformCentroid() throws {
        // Court Square's first allowlisted ID is 719, while F09 sorts first alphabetically.
        // Different platform positions ensure this catches using a single platform as center.
        let lines = [
            line(route: "E", stops: [stop("F09", name: "Court Sq-23 St", latitude: 40.74, longitude: -73.94)]),
            line(route: "7", stops: [stop("719", name: "Court Sq", latitude: 40.75, longitude: -73.95)]),
            line(route: "G", stops: [stop("G22", name: "Court Sq", latitude: 40.76, longitude: -73.96)]),
        ]
        let stations = Transit.stations(lines)
        XCTAssertEqual(stations.count, 1)
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(station.id, "719")
        XCTAssertEqual(station.stop.name, "Court Sq")
        XCTAssertEqual(station.stop.lat, 40.75, accuracy: 0.000_001)
        XCTAssertEqual(station.stop.lng, -73.95, accuracy: 0.000_001)
        XCTAssertEqual(station.stopIDs, ["719", "G22", "F09"])
    }

    func testSameNameNearbyRectorStationsRemainSeparate() {
        let stations = Transit.stations([
            line(route: "1", stops: [stop("139", name: "Rector St")]),
            line(route: "R", stops: [stop("R26", name: "Rector St")]),
        ])
        XCTAssertEqual(stations.count, 2)
        XCTAssertEqual(Set(stations.map(\.id)), ["139", "R26"])
        XCTAssertTrue(stations.allSatisfy { $0.stopIDs.count == 1 })
    }

    func testIncompleteComplexOnlyIncludesPresentPlatforms() throws {
        let stations = Transit.stations([line(route: "L", stops: [stop("L03")])])
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(station.stopIDs, ["L03"])
        XCTAssertEqual(station.routes, ["L"])
    }

    func testNearbyRanksStationsByDistanceAndLimitsToFive() {
        let origin = CLLocationCoordinate2D(latitude: 40.75, longitude: -73.99)
        let stations = (1 ... 7).reversed().map { offset in
            Station(id: "station-\(offset)",
                    stop: stop("station-\(offset)", latitude: 40.75 + Double(offset) * 0.001, longitude: -73.99),
                    stopIDs: ["station-\(offset)"], routes: ["1"])
        }
        let nearby = Transit.nearby(stations, coordinate: origin)
        XCTAssertEqual(nearby.first?.meters ?? 0, 111, accuracy: 1)
        XCTAssertEqual(nearby.map(\.id),
                       ["station-1", "station-2", "station-3", "station-4", "station-5"])
    }

    func testNearbyDoesNotPresentNYCStationsAsNearbyFarFromTheServiceArea() {
        let stations = [Station(id: "635", stop: stop("635"), stopIDs: ["635"], routes: ["6"])]
        let boston = CLLocationCoordinate2D(latitude: 42.36, longitude: -71.06)
        XCTAssertTrue(Transit.nearby(stations, coordinate: boston).isEmpty)
        XCTAssertTrue(Transit.nearby([], coordinate: boston).isEmpty)
    }

    func testArrivalFilteringUsesEpochSecondsAndAllComplexPlatforms() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635", "L03"], routes: ["6", "L"])
        let data = snapshot(arrivals: [
            arrival("later", stopID: "635", secondsFromNow: 90),
            arrival("expired", stopID: "635", secondsFromNow: -0.001),
            arrival("other-station", stopID: "R26", secondsFromNow: 10),
            arrival("now", stopID: "L03", secondsFromNow: 0),
            arrival("invalid", stopID: "635", secondsFromNow: .nan),
        ])
        let result = Transit.arrivals(for: station, snapshot: data, now: now)
        XCTAssertEqual(result.map(\.tripId), ["now", "later"])
        XCTAssertEqual(result.first?.eta, now.timeIntervalSince1970)
    }

    func testDuplicateArrivalIDsUseLastPredictionWithoutCollapsingOtherTripsOrPlatforms() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635", "L03"], routes: ["6", "L"])
        let data = snapshot(arrivals: [
            arrival("trip-a", stopID: "635", secondsFromNow: 30),
            arrival("trip-b", stopID: "635", secondsFromNow: 45),
            arrival("trip-a", stopID: "L03", secondsFromNow: 50),
            arrival("trip-a", stopID: "635", secondsFromNow: 60),
        ])
        let results = Transit.arrivals(for: station, snapshot: data, now: now)
        XCTAssertEqual(results.count, 3)
        XCTAssertEqual(Set(results.map(\.id)), ["trip-a:635:N", "trip-a:L03:N", "trip-b:635:N"])
        XCTAssertEqual(results.first(where: { $0.id == "trip-a:635:N" })?.eta,
                       now.timeIntervalSince1970 + 60)
    }

    func testStaleOrMissingSnapshotDoesNotOfferArrivals() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635"], routes: ["6"])
        let upcoming = arrival("upcoming", stopID: "635", secondsFromNow: 60)
        XCTAssertTrue(Transit.arrivals(for: station, snapshot: nil, now: now).isEmpty)
        XCTAssertTrue(Transit.arrivals(for: station, snapshot: snapshot(age: 60, arrivals: [upcoming]), now: now).isEmpty)
    }

    func testArrivalsExcludeStaleMatchingVehicleReportsButKeepTripOnlyPredictions() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635"], routes: ["6"])
        let predictions = ["fresh", "stale", "no-vehicle", "missing-timestamp"].map {
            arrival($0, stopID: "635", secondsFromNow: 60)
        }
        let vehicles = [
            train(id: "fresh", reportedAt: now.timeIntervalSince1970 - 90),
            train(id: "stale", reportedAt: now.timeIntervalSince1970 - 90.001),
            train(id: "missing-timestamp"),
        ]
        let data = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000,
                            trains: vehicles, arrivals: predictions)
        XCTAssertEqual(Set(Transit.arrivals(for: station, snapshot: data, now: now).map(\.tripId)),
                       ["fresh", "no-vehicle", "missing-timestamp"])
    }

    func testArrivalsRejectInvalidAndFutureVehicleReportsWithFiveSecondClockTolerance() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635"], routes: ["6"])
        let prediction = arrival("trip", stopID: "635", secondsFromNow: 60)
        for timestamp in [Double.nan, .infinity, -.infinity, 0, -1, now.timeIntervalSince1970 + 5.001] {
            let data = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000,
                                trains: [train(reportedAt: timestamp)], arrivals: [prediction])
            XCTAssertTrue(Transit.arrivals(for: station, snapshot: data, now: now).isEmpty)
        }
        let tolerated = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000,
                                 trains: [train(reportedAt: now.timeIntervalSince1970 + 5)], arrivals: [prediction])
        XCTAssertEqual(Transit.arrivals(for: station, snapshot: tolerated, now: now).map(\.tripId), ["trip"])
    }

    func testLatestVehicleReportControlsArrivalFreshnessWithoutMergingDirections() {
        let station = Station(id: "635", stop: stop("635"), stopIDs: ["635"], routes: ["6"])
        let north = arrival("trip", stopID: "635", secondsFromNow: 60)
        let south = arrival("trip", stopID: "635", secondsFromNow: 90, direction: "S")
        let staleLast = Snapshot(generatedAt: now.timeIntervalSince1970 * 1000,
                                 trains: [train(reportedAt: now.timeIntervalSince1970),
                                          train(reportedAt: now.timeIntervalSince1970 - 91)], arrivals: [north, south])
        XCTAssertTrue(Transit.arrivals(for: station, snapshot: staleLast, now: now).isEmpty)
        let freshLast = Snapshot(generatedAt: staleLast.generatedAt, trains: Array(staleLast.trains.reversed()), arrivals: [north, south])
        XCTAssertEqual(Transit.arrivals(for: station, snapshot: freshLast, now: now).map(\.id),
                       ["trip:635:N", "trip:635:S"])
    }

    func testCountdownRoundsUpMinutesAndNeverCallsAnEstimateNow() {
        for (seconds, expected) in [(0.0, "<1 min"), (59.999, "<1 min"), (60, "1 min"), (60.001, "2 min"), (120, "2 min")] {
            XCTAssertEqual(arrival("trip", stopID: "635", secondsFromNow: seconds).countdown(at: now), expected)
        }
        for seconds in [-0.001, Double.nan, .infinity, -.infinity, .greatestFiniteMagnitude] {
            XCTAssertNil(arrival("trip", stopID: "635", secondsFromNow: seconds).countdown(at: now))
        }
    }

    func testArrivalDestinationUsesExactReportedStopInsteadOfComplexNameOrStaticTerminus() {
        let lines = [
            line(route: "7", stops: [stop("719", name: "Court Sq")]),
            line(route: "E", stops: [stop("F09", name: "Court Sq-23 St"), stop("end", name: "Full route terminus")]),
        ]
        let shortTurn = arrival("trip", stopID: "635", secondsFromNow: 60, destination: "F09")
        XCTAssertEqual(shortTurn.destinationName(in: lines), "Court Sq-23 St")
        XCTAssertNil(arrival("trip", stopID: "635", secondsFromNow: 60).destinationName(in: lines))
        XCTAssertNil(arrival("trip", stopID: "635", secondsFromNow: 60, destination: "unknown").destinationName(in: lines))
    }

    func testContextualPlatformTitlesRequireMatchingReportedService() {
        func sample(_ route: String, _ stop: String, _ direction: String, _ destination: String?) -> Arrival {
            Arrival(routeId: route, stopId: stop, direction: direction, eta: 100, tripId: "fixture",
                    destStopId: destination)
        }
        let west = sample("L", "L03", "N", "L01")
        XCTAssertEqual(west.contextualPlatformTitle, "Toward 8 Av")
        XCTAssertEqual(sample("L", "L03", "S", "L29").contextualPlatformTitle, "Toward Canarsie")
        XCTAssertEqual(sample("4", "235", "N", "401").contextualPlatformTitle, "Manhattan-bound")
        XCTAssertEqual(sample("4", "631", "N", "401").contextualPlatformTitle, "Bronx-bound")
        let uncertain = sample("L", "L03", "N", nil)
        for arrival in [uncertain, sample("L", "L03", "?", "L01"), sample("L", "L03", "S", "L01"),
                        sample("L", "L01", "N", "L01"), sample("L", "631", "N", "L01"),
                        sample("L", "L03", "S", "L17"), sample("4", "414", "N", "401"),
                        sample("4", "235", "N", "420"), sample("4", "631", "S", "401")] {
            XCTAssertNil(arrival.contextualPlatformTitle)
        }
        let group = StationArrivalGroup(direction: .north, arrivals: [west])
        XCTAssertEqual(group.contextualPlatformTitle, west.contextualPlatformTitle)
        XCTAssertEqual(group.platformHeading(in: []), "Toward 8 Av")
        let short = sample("4", "419", "N", "629")
        let lines = [line(route: "4", stops: [stop("629", name: "59 St")])]
        XCTAssertEqual(StationArrivalGroup(direction: .north, arrivals: [short]).platformHeading(in: lines), "Toward 59 St")
        let mixed = StationArrivalGroup(direction: .north, arrivals: [short, sample("4", "419", "N", "401")])
        XCTAssertEqual(mixed.platformHeading(in: lines), "Northbound")
        for direction in ArrivalDirection.allCases {
            let empty = StationArrivalGroup(direction: direction, arrivals: [])
            XCTAssertEqual(empty.platformHeading(in: lines), direction.title)
            for destination in [nil, "missing"] as [String?] {
                let unresolved = sample("4", "419", direction.rawValue, destination)
                let group = StationArrivalGroup(direction: direction, arrivals: [unresolved])
                XCTAssertEqual(group.platformHeading(in: lines), direction.title)
            }
        }
        XCTAssertEqual(group.id, .north)
        XCTAssertEqual(west.directionLabel, "Northbound")
        let preview = Array(repeating: west, count: 4)
        XCTAssertNil(StationArrivalGroup(direction: .north, arrivals: preview + [uncertain]).contextualPlatformTitle)
        XCTAssertNil(StationArrivalGroup(direction: .south, arrivals: []).contextualPlatformTitle)
        for pair in [[sample("A", "A61", "S", "A65"), sample("A", "A61", "S", "H11")],
                     [sample("7", "701", "S", "726"), sample("7X", "701", "S", "726")]] {
            XCTAssertNil(StationArrivalGroup(direction: .south, arrivals: pair).contextualPlatformTitle)
            XCTAssertTrue(pair.allSatisfy { $0.contextualPlatformTitle == nil })
        }
    }

    func testUnknownDirectionIsNotInventedAsSouthbound() {
        XCTAssertEqual(arrival("trip", stopID: "635", secondsFromNow: 60).directionLabel, "Northbound")
        XCTAssertEqual(arrival("trip", stopID: "635", secondsFromNow: 60, direction: "S").directionLabel, "Southbound")
        XCTAssertEqual(arrival("trip", stopID: "635", secondsFromNow: 60, direction: "?").directionLabel, "Direction unavailable")
    }

    func testCoordinateFollowsForwardAndReverseShape() throws {
        let route = geometryLine()
        let forward = try XCTUnwrap(Transit.coordinate(train(progress: 0.25), line: route))
        XCTAssertEqual(forward.latitude, 15, accuracy: 0.000_001)
        XCTAssertEqual(forward.longitude, 105, accuracy: 0.000_001)
        let reverse = train(progress: 0.25, previous: "end", next: "start")
        let coordinate = try XCTUnwrap(Transit.coordinate(reverse, line: route))
        XCTAssertEqual(coordinate.latitude, 25, accuracy: 0.000_001)
        XCTAssertEqual(coordinate.longitude, 115, accuracy: 0.000_001)
    }

    func testProgressAndShapeIndicesAreClamped() throws {
        let route = geometryLine()
        for (progress, expectedLatitude) in [(-3.0, 10.0), (4.0, 30.0), (Double.nan, 10.0)] {
            let coordinate = try XCTUnwrap(Transit.coordinate(train(progress: progress), line: route))
            XCTAssertEqual(coordinate.latitude, expectedLatitude, accuracy: 0.000_001)
        }
        let invalidIndices = line(stops: [stop("start", index: -20), stop("end", index: 100)], shape: route.shape)
        let coordinate = try XCTUnwrap(Transit.coordinate(train(progress: 0.5), line: invalidIndices))
        XCTAssertEqual(coordinate.latitude, 20, accuracy: 0.000_001)
    }

    func testStoppedOrUnknownPreviousTrainUsesKnownNextStop() throws {
        let route = geometryLine()
        for train in [train(progress: 0.1, status: "STOPPED_AT"), train(progress: 0.1, previous: "missing")] {
            let coordinate = try XCTUnwrap(Transit.coordinate(train, line: route))
            XCTAssertEqual(coordinate.latitude, 30)
            XCTAssertEqual(coordinate.longitude, 120)
        }
        XCTAssertNil(Transit.coordinate(train(next: "unknown"), line: route))
    }

    private func snapshot(age: Double = 0, arrivals: [Arrival] = []) -> Snapshot {
        Snapshot(generatedAt: (now.timeIntervalSince1970 - age) * 1000, trains: [], arrivals: arrivals)
    }

    private func arrival(_ trip: String, stopID: String, secondsFromNow: Double,
                         direction: String = "N", destination: String? = nil) -> Arrival
    {
        Arrival(routeId: "6", stopId: stopID, direction: direction, eta: now.timeIntervalSince1970 + secondsFromNow,
                tripId: trip, destStopId: destination)
    }

    private func train(id: String = "trip", progress: Double = 0, previous: String = "start",
                       next: String = "end", status: String = "IN_TRANSIT_TO", reportedAt: Double? = nil) -> Train
    {
        Train(id: id, routeId: "1", direction: "N", progress: progress, prevStopId: previous,
              nextStopId: next, status: status, lastReportedAt: reportedAt)
    }

    private func stop(_ id: String, name: String = "Station", index: Int = 0,
                      latitude: Double = 40.7, longitude: Double = -74) -> Stop
    {
        Stop(id: id, name: name, lat: latitude, lng: longitude, shapeIdx: index)
    }

    private func line(route: String = "1", stops: [Stop], shape: [[Double]] = []) -> SubwayLine {
        SubwayLine(id: route, routeId: route, color: "EE352E", stops: stops, shape: shape)
    }

    private func geometryLine() -> SubwayLine {
        line(stops: [stop("start", index: 0, latitude: 10, longitude: 100),
                     stop("end", index: 2, latitude: 30, longitude: 120)],
             shape: [[100, 10], [110, 20], [120, 30]])
    }
}

@MainActor
final class RecentStationsTests: XCTestCase {
    func testBoundedUniqueHistoryResolvesCurrentStationsAndClearsPersistence() throws {
        let domain = "StandClear.RecentStationsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let history = RecentStations(defaults: defaults)
        for index in 1 ... 12 {
            history.record(String(index))
        }
        history.record("5")
        history.record("5")
        let expected = ["5", "12", "11", "10", "9", "8", "7", "6", "4", "3"]
        XCTAssertEqual(history.ids, expected)
        let restored = RecentStations(defaults: defaults)
        XCTAssertEqual(restored.ids, expected)
        XCTAssertTrue(restored.resolved(in: []).isEmpty)
        let current: [Station] = ["12", "5", "other"].map { id in
            let stop = Stop(id: id, name: "Updated \(id)", lat: 40.75, lng: -74, shapeIdx: 0)
            return Station(id: id, stop: stop, stopIDs: [id], routes: ["4"])
        }
        XCTAssertEqual(restored.resolved(in: current).map(\.stop.name), ["Updated 5", "Updated 12"])
        XCTAssertEqual(restored.ids, expected, "Delayed or unavailable stations must not erase stored selections")
        restored.clear()
        XCTAssertTrue(RecentStations(defaults: defaults).ids.isEmpty)
    }
}

@MainActor
final class FavoriteStationsTests: XCTestCase {
    func testFavoritesResolveCanonicalIDsInSaveOrderAndExcludeNearbyDuplicates() throws {
        let domain = "StandClear.FavoriteStationsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let favorites = FavoriteStations(defaults: defaults)
        func station(_ id: String, _ name: String, _ stopIDs: Set<String>) -> Station {
            Station(id: id, stop: Stop(id: id, name: name, lat: 40.75, lng: -74, shapeIdx: 0), stopIDs: stopIDs, routes: ["4"])
        }
        let complex = station("127", "Times Sq-42 St", ["127", "725", "R16", "902"])
        let wall = station("419", "Wall St", ["419"])
        let otherWall = station("230", "Wall St", ["230"])
        favorites.toggle(complex.id)
        favorites.toggle(wall.id)
        let restored = FavoriteStations(defaults: defaults)
        XCTAssertEqual(restored.ids, ["127", "419"])
        XCTAssertFalse(restored.contains("725"), "Store the complex identity once, not each platform separately")
        XCTAssertFalse(restored.contains(otherWall.id), "A different station with the same name must remain independent")
        XCTAssertTrue(restored.resolved(in: []).isEmpty)
        let stations = [otherWall, wall, complex]
        XCTAssertEqual(restored.resolved(in: stations).map(\.id), ["127", "419"])
        XCTAssertEqual(restored.resolved(in: stations, excluding: [complex.id]).map(\.id), ["419"])
        XCTAssertTrue(restored.contains(complex.id), "Showing a station in Nearby must not remove the favorite")
        restored.toggle(wall.id)
        XCTAssertEqual(FavoriteStations(defaults: defaults).ids, ["127"])
    }
}

@MainActor
final class SavedPlacesTests: XCTestCase {
    func testPersistsReplacesMovesAndRemovesAddresses() throws {
        let domain = "StandClear.SavedPlacesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let home = PlaceResult(id: "home", name: "Home address", subtitle: "NYC", latitude: 40.75, longitude: -74)
        let work = PlaceResult(id: "work", name: "Work address", subtitle: "NYC", latitude: 40.76, longitude: -74)
        let saved = SavedPlaces(defaults: defaults)
        saved.set(home, for: .home)
        saved.set(work, for: .work)
        let restored = SavedPlaces(defaults: defaults)
        XCTAssertEqual(restored.places["Home"], home)
        XCTAssertEqual(restored.places["Work"], work)
        let refreshedHome = PlaceResult(id: "new-search-id", name: home.name, subtitle: home.subtitle,
                                        latitude: home.latitude, longitude: home.longitude)
        restored.set(refreshedHome, for: .work)
        XCTAssertNil(restored.places["Home"], "One address occupies only one anchor, even after a new lookup")
        XCTAssertEqual(SavedPlaces(defaults: defaults).places["Work"], refreshedHome)
        restored.set(work, for: .work)
        XCTAssertEqual(SavedPlaces(defaults: defaults).places["Work"], work)
        restored.set(nil, for: .work)
        XCTAssertTrue(SavedPlaces(defaults: defaults).places.isEmpty)
    }

    func testAddressUpgradeAndStationReplacementPreserveBothAnchorKinds() throws {
        let domain = "StandClear.StationAnchorTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let address = PlaceResult(id: "old", name: "Existing address", subtitle: "", latitude: 40.75, longitude: -74)
        try defaults.set(JSONEncoder().encode(["Home": address]), forKey: SavedPlaces.storageKey)
        let saved = SavedPlaces(defaults: defaults)
        XCTAssertEqual(saved.places["Home"], address)
        saved.setStation("419", for: .work)
        let restored = SavedPlaces(defaults: defaults)
        XCTAssertEqual(restored.places["Home"], address)
        XCTAssertEqual(restored.destinations["Work"], .station("419"))
        restored.setStation("419", for: .home)
        XCTAssertNil(restored.destinations["Work"])
        XCTAssertNil(restored.places["Home"])
        XCTAssertEqual(SavedPlaces(defaults: defaults).destinations["Home"], .station("419"))
        restored.setStation(" ", for: .home)
        XCTAssertEqual(restored.destinations["Home"], .station("419"))
        restored.set(address, for: .home)
        XCTAssertEqual(SavedPlaces(defaults: defaults).places["Home"], address)
        restored.set(nil, for: .home)
        XCTAssertTrue(SavedPlaces(defaults: defaults).destinations.isEmpty)
    }

    func testInvalidSavedCoordinatesAndNamesAreDiscarded() throws {
        let domain = "StandClear.SavedPlacesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let invalid = PlaceResult(id: "bad", name: "Invalid", subtitle: "", latitude: 999, longitude: 0)
        try defaults.set(JSONEncoder().encode(["Home": invalid]), forKey: SavedPlaces.storageKey)
        let saved = SavedPlaces(defaults: defaults)
        XCTAssertTrue(saved.places.isEmpty)
        saved.set(invalid, for: .home)
        saved.set(PlaceResult(id: "empty", name: " ", subtitle: "", latitude: 40, longitude: -74), for: .work)
        XCTAssertTrue(saved.places.isEmpty)
    }
}

@MainActor
final class RecentPlacesTests: XCTestCase {
    func testBoundsReordersRestoresAndRemovesHistory() throws {
        let domain = "StandClear.RecentPlacesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let history = RecentPlaces(defaults: defaults)
        let places = (0 ..< 12).map {
            PlaceResult(id: String($0), name: "Place \($0)", subtitle: "", latitude: 40.75, longitude: -74)
        }
        for place in places {
            history.record(place)
        }
        XCTAssertEqual(history.places.map(\.id), (2 ..< 12).reversed().map(String.init))
        let refreshed = PlaceResult(id: "new-id", name: places[5].name, subtitle: "Updated address", latitude: 40.750001, longitude: -74)
        history.record(refreshed)
        XCTAssertEqual(history.places.first, refreshed)
        XCTAssertEqual(history.places.count, 10)
        XCTAssertFalse(history.places.contains { $0.id == "5" })
        let restored = RecentPlaces(defaults: defaults)
        XCTAssertEqual(restored.places, history.places)
        restored.remove(refreshed)
        XCTAssertEqual(RecentPlaces(defaults: defaults).places.count, 9)
        restored.clear()
        XCTAssertTrue(RecentPlaces(defaults: defaults).places.isEmpty)
    }

    func testIgnoresInvalidRecordsAndCorruptStorage() throws {
        let domain = "StandClear.RecentPlacesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let valid = PlaceResult(id: "one", name: "Place", subtitle: "", latitude: 40.75, longitude: -74)
        let invalid = PlaceResult(id: "bad", name: "Bad", subtitle: "", latitude: 999, longitude: 0)
        try defaults.set(JSONEncoder().encode([invalid, valid, valid]), forKey: RecentPlaces.storageKey)
        let history = RecentPlaces(defaults: defaults)
        XCTAssertEqual(history.places, [valid])
        history.record(invalid)
        XCTAssertEqual(history.places, [valid])
        defaults.set(Data("invalid json".utf8), forKey: RecentPlaces.storageKey)
        XCTAssertTrue(RecentPlaces(defaults: defaults).places.isEmpty)
    }
}
