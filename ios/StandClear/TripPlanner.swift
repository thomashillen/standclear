import CoreLocation
import Foundation

struct NativeTripLeg: Identifiable {
    let routeId: String
    let direction: String
    let boardStopId: String
    let alightStopId: String
    let boardComplexId: String
    let alightComplexId: String
    let stopCount: Int
    var siblingRouteIDs: [String] = []
    var boardingStopIDsByRoute: [String: String] = [:]
    var alightingStopIDsByRoute: [String: String] = [:]

    func rideInstruction(to stop: String) -> String {
        "Ride to \(stop) · \(stopCount) \(stopCount == 1 ? "stop" : "stops")"
    }

    var routeIDs: [String] {
        [routeId] + siblingRouteIDs
    }

    var id: String {
        "\(routeId):\(direction):\(boardStopId)>\(alightStopId)"
    }
}

/// The alighting and boarding platforms used by adjacent rail legs.
struct NativeTripTransfer {
    let incoming: Stop
    let outgoing: Stop
    let routeIDs: [String]

    func instruction(to departing: NativeTripLeg) -> String {
        let services = departing.routeIDs.map { TransitRouteIdentity($0).bullet }.joined(separator: "/")
        let station = isLexington59 ? "Lexington Av/59 St" : outgoing.name
        return "Change to \(services) at \(station)"
    }

    var isLexington59: Bool {
        Set([incoming.id, outgoing.id]) == Set(["629", "R11"])
    }
}

struct NativeTripPlan: Identifiable {
    var legs: [NativeTripLeg]
    let totalStops: Int
    let transferComplexId: String?
    var id: String {
        legs.map(\.id).joined(separator: "|")
    }

    func routeChoiceTitle(in lines: [SubwayLine]) -> String {
        guard legs.count != 1 else { return "Direct" }
        guard let departing = legs.last, let transfer = transfer(in: lines) else { return "1 transfer" }
        return transfer.instruction(to: departing)
    }

    func transfer(in lines: [SubwayLine]) -> NativeTripTransfer? {
        guard legs.count == 2, let transferComplexId else { return nil }
        let arriving = legs[0], departing = legs[1]
        guard arriving.routeId != departing.routeId, arriving.alightComplexId == transferComplexId,
              departing.boardComplexId == transferComplexId else { return nil }

        // Shared platforms can transfer directly. Distinct platforms must
        // belong to the same curated station complex as the selected plan.
        let members = Transit.complexes.first { $0.contains(transferComplexId) } ?? [transferComplexId]
        guard members.contains(arriving.alightStopId), members.contains(departing.boardStopId),
              let incoming = lines.first(where: { $0.routeId == arriving.routeId })?.stops.first(where: { $0.id == arriving.alightStopId }),
              let outgoing = lines.first(where: { $0.routeId == departing.routeId })?.stops.first(where: { $0.id == departing.boardStopId }),
              CLLocationCoordinate2DIsValid(incoming.coordinate), CLLocationCoordinate2DIsValid(outgoing.coordinate) else { return nil }
        var seen = Set<String>()
        let routes = (arriving.routeIDs + departing.routeIDs).filter { seen.insert($0).inserted }
        return NativeTripTransfer(incoming: incoming, outgoing: outgoing, routeIDs: routes)
    }
}

/// The web client's direct/one-transfer graph (lib/commuteRouting.ts).
/// Plans describe static service patterns, not guaranteed live connections.
enum TripPlanner {
    private struct Node {
        let complexID: String
        let index: Int
        let stopID: String
    }

    static func plans(lines: [SubwayLine], stations: [Station], from: Station, to: Station) -> [NativeTripPlan] {
        Network(lines: lines, stations: stations).plans(from: from, to: to)
    }

    /// A place search evaluates several boarding/alighting pairs against one
    /// immutable static graph. Index platforms and transfer complexes once.
    struct Network {
        private let orderedLines: [SubwayLine]
        private var complexByStop: [String: String] = [:]
        private var nodes: [String: [Node]] = [:]
        private var firstNodesByComplex: [String: [String: Node]] = [:]

        init(lines: [SubwayLine], stations: [Station]) {
            orderedLines = lines.sorted { $0.routeId == $1.routeId ? $0.id < $1.id : $0.routeId < $1.routeId }
            for station in stations {
                for stopID in station.stopIDs {
                    complexByStop[stopID] = station.id
                }
            }
            for line in orderedLines where line.stops.count >= 2 {
                let routeNodes = line.stops.enumerated().compactMap { index, stop in
                    complexByStop[stop.id].map { Node(complexID: $0, index: index, stopID: stop.id) }
                }
                nodes[line.routeId] = routeNodes
                firstNodesByComplex[line.routeId] = Dictionary(routeNodes.map { ($0.complexID, $0) }, uniquingKeysWith: { first, _ in first })
            }
        }

        // MTA 20261028 fall pick. Verify both directions with scripts/verify_lefferts.py.
        // Separate from mapped plans: no shape, transfer edges or travel time for this pilot.
        private static let leffertsPatterns = [
            ("A..S57R", "Ozone Park-Lefferts Blvd", "A02 A03 A05 A06 A07 A09 A12 A15 A24 A27 A28 A31 A32 A34 A36 A38 A40 A41 A42 A46 A48 A51 A55 A57 A59 A60 A61 A63 A64 A65"),
            ("A..N54R", "Inwood-207 St", "A65 A64 A63 A61 A60 A59 A57 A55 A51 A48 A46 A42 A41 A40 A38 A36 A34 A32 A31 A28 A27 A24 A15 A12 A09 A07 A06 A05 A03 A02"),
        ]

        struct ScheduledRide {
            let pattern: String
            let headsign: String
            let stops: [String]
            let leg: NativeTripLeg
        }

        static func scheduledRide(from: Station, to: Station, stations: [Station], at date: Date) -> ScheduledRide? {
            guard from.id != to.id, from.id == "A65" || to.id == "A65" else { return nil }
            for (pattern, headsign, sequence) in leffertsPatterns {
                let ids = sequence.split(separator: " ").map(String.init)
                guard let start = ids.firstIndex(where: from.stopIDs.contains),
                      let end = ids.firstIndex(where: to.stopIDs.contains), start < end else { continue }
                let segment = Array(ids[start...end])
                // Never compact a missing call or join two branches at Rockaway Blvd.
                guard segment.allSatisfy({ id in
                    stations.contains { station in
                        guard station.stopIDs.contains(id), station.scheduledDays["A"] == 127,
                              let window = station.scheduleWindow, window.start == "20261101",
                              window.end == "20270515" else { return false }
                        return window.warning(at: date) == nil
                    }
                }) else { continue }
                let leg = NativeTripLeg(routeId: "A", direction: pattern == "A..S57R" ? "S" : "N",
                                        boardStopId: ids[start], alightStopId: ids[end],
                                        boardComplexId: from.id, alightComplexId: to.id, stopCount: end - start)
                return ScheduledRide(pattern: pattern, headsign: headsign, stops: segment, leg: leg)
            }
            return nil
        }

        func plans(from: Station, to: Station) -> [NativeTripPlan] {
            let origins = Set(from.stopIDs.compactMap { complexByStop[$0] })
            let destinations = Set(to.stopIDs.compactMap { complexByStop[$0] })
            guard !origins.isEmpty, !destinations.isEmpty, origins.isDisjoint(with: destinations) else { return [] }
            let alightLines: [(SubwayLine, Node)] = orderedLines.compactMap { line in
                guard let alight = nodes[line.routeId]?.first(where: { destinations.contains($0.complexID) }) else { return nil }
                return (line, alight)
            }
            var results: [NativeTripPlan] = []
            for line in orderedLines {
                guard let routeNodes = nodes[line.routeId],
                      let board = routeNodes.first(where: { origins.contains($0.complexID) }),
                      let alight = routeNodes.first(where: { destinations.contains($0.complexID) }),
                      let direct = TripPlanner.leg(line: line, board: board, alight: alight) else { continue }
                results.append(NativeTripPlan(legs: [direct], totalStops: direct.stopCount, transferComplexId: nil))
            }
            for firstLine in orderedLines {
                guard let firstNodes = nodes[firstLine.routeId],
                      let board = firstNodes.first(where: { origins.contains($0.complexID) }) else { continue }
                for transfer in firstNodes where !origins.contains(transfer.complexID) && !destinations.contains(transfer.complexID) {
                    guard let firstLeg = TripPlanner.leg(line: firstLine, board: board, alight: transfer) else { continue }
                    for (secondLine, alight) in alightLines where secondLine.routeId != firstLine.routeId {
                        guard let secondBoard = firstNodesByComplex[secondLine.routeId]?[transfer.complexID],
                              let secondLeg = TripPlanner.leg(line: secondLine, board: secondBoard, alight: alight) else { continue }
                        results.append(NativeTripPlan(legs: [firstLeg, secondLeg], totalStops: firstLeg.stopCount + secondLeg.stopCount,
                                                      transferComplexId: transfer.complexID))
                    }
                }
            }
            results.sort {
                if $0.legs.count != $1.legs.count {
                    return $0.legs.count < $1.legs.count
                }
                if $0.totalStops != $1.totalStops {
                    return $0.totalStops < $1.totalStops
                }
                return $0.id < $1.id
            }
            return TripPlanner.deduplicate(results)
        }
    }

    static func geometry(for leg: NativeTripLeg, lines: [SubwayLine]) -> [CLLocationCoordinate2D] {
        guard let line = lines.first(where: { $0.routeId == leg.routeId }),
              let board = line.stops.first(where: { $0.id == leg.boardStopId }),
              let alight = line.stops.first(where: { $0.id == leg.alightStopId }),
              board.shapeIdx != alight.shapeIdx,
              line.shape.indices.contains(board.shapeIdx), line.shape.indices.contains(alight.shapeIdx) else { return [] }
        let points = line.shape[min(board.shapeIdx, alight.shapeIdx) ... max(board.shapeIdx, alight.shapeIdx)]
        // Do not compact invalid shape points and silently connect across a gap.
        guard points.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isFinite) &&
                CLLocationCoordinate2DIsValid(.init(latitude: $0[1], longitude: $0[0])) }) else { return [] }
        let coordinates = points.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }
        return board.shapeIdx < alight.shapeIdx ? coordinates : Array(coordinates.reversed())
    }

    /// The first boarding-platform prediction whose trip also has a later
    /// prediction at the planned alighting platform. This avoids presenting a
    /// same-route branch or reroute as though it serves the static itinerary.
    static func nextDeparture(for leg: NativeTripLeg, stations: [Station], snapshot: Snapshot?, now: Date,
                              feedUnavailable: Bool) -> Arrival?
    {
        departures(for: leg, stations: stations, snapshot: snapshot, now: now, feedUnavailable: feedUnavailable).first
    }

    static func departures(for leg: NativeTripLeg, stations: [Station], snapshot: Snapshot?, now: Date,
                           feedUnavailable: Bool) -> [Arrival]
    {
        boardingOptions(for: leg, stations: stations, snapshot: snapshot, now: now, feedUnavailable: feedUnavailable).departures
    }

    struct BoardingOptions {
        let departures: [Arrival]
        let platformOnly: Bool

        // Only the first confirmed boarding owns the displayed countdown.
        func trainDestination(in lines: [SubwayLine]) -> String? {
            departures.first?.destinationName(in: lines)
        }

        func guidance(for stop: String) -> String? {
            guard platformOnly else { return nil }
            return "Platform arrivals reported. Check that the train stops at \(stop) before boarding."
        }
    }

    static func boardingOptions(for leg: NativeTripLeg, stations: [Station], snapshot: Snapshot?, now: Date,
                                feedUnavailable: Bool) -> BoardingOptions
    {
        guard !feedUnavailable,
              let boardingStation = stations.first(where: { $0.id == leg.boardComplexId }),
              let alightingStation = stations.first(where: { $0.id == leg.alightComplexId })
        else { return BoardingOptions(departures: [], platformOnly: false) }
        let platform = Transit.arrivals(for: boardingStation, snapshot: snapshot, now: now).filter {
            $0.stopId == (leg.boardingStopIDsByRoute[$0.routeId] ?? leg.boardStopId) &&
                leg.routeIDs.contains($0.routeId) && $0.direction == leg.direction
        }
        let alightingArrivals = Transit.arrivals(for: alightingStation, snapshot: snapshot, now: now)
        let confirmed = platform.filter { boarding in
            guard !boarding.tripId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            let alightingStopID = leg.alightingStopIDsByRoute[boarding.routeId] ?? leg.alightStopId
            return alightingArrivals.contains {
                $0.tripId == boarding.tripId && $0.routeId == boarding.routeId &&
                    $0.stopId == alightingStopID && $0.direction == boarding.direction && $0.eta > boarding.eta
            }
        }
        return BoardingOptions(departures: confirmed, platformOnly: confirmed.isEmpty && !platform.isEmpty)
    }

    /// Only compare a known pedestrian route. A missing later prediction is
    /// distinct from a first train that is already later than the walk.
    struct EarlyDeparture {
        let nextAfterWalk: Arrival?

        init?(departures: [Arrival], walkSeconds: Double?, now: Date) {
            guard let first = departures.first, let walkSeconds, walkSeconds.isFinite, walkSeconds > 0 else { return nil }
            // Shared assumption with the web station index's catchVerdict.
            let estimatedEntry = now.timeIntervalSince1970 + walkSeconds + 20
            guard estimatedEntry.isFinite, first.eta < estimatedEntry else { return nil }
            nextAfterWalk = departures.dropFirst().first { $0.eta >= estimatedEntry }
        }
    }

    private static func leg(line: SubwayLine, board: Node, alight: Node) -> NativeTripLeg? {
        guard board.index != alight.index, let first = line.stops.first, let last = line.stops.last,
              first.lat.isFinite, last.lat.isFinite else { return nil }
        let towardEnd = alight.index > board.index
        let forward: String
        if let explicit = line.directionTowardEnd, explicit == "N" || explicit == "S" {
            forward = explicit
        } else {
            // Exact MTA platform endpoints support older cached assets that lack
            // metadata. G05S → E01S/M23S is southbound despite terminal latitude.
            let south = line.routeId == "E" ? "E01" : (["J", "Z"].contains(line.routeId) ? "M23" : nil)
            if let south, first.id == "G05", last.id == south {
                forward = "S"
            } else if let south, first.id == south, last.id == "G05" {
                forward = "N"
            } else {
                forward = first.lat > last.lat ? "S" : "N"
            }
        }
        let direction = towardEnd ? forward : (forward == "N" ? "S" : "N")
        return NativeTripLeg(routeId: line.routeId, direction: direction,
                             boardStopId: board.stopID, alightStopId: alight.stopID,
                             boardComplexId: board.complexID, alightComplexId: alight.complexID,
                             stopCount: abs(alight.index - board.index),
                             boardingStopIDsByRoute: [line.routeId: board.stopID],
                             alightingStopIDsByRoute: [line.routeId: alight.stopID])
    }

    private static func deduplicate(_ plans: [NativeTripPlan]) -> [NativeTripPlan] {
        var exactKeys = Set<String>()
        var pathIndices: [String: Int] = [:]
        var result: [NativeTripPlan] = []
        for plan in plans {
            let exact = plan.legs.map { "\($0.routeId)-\($0.direction)" }.joined(separator: "|") + ":" + (plan.transferComplexId ?? "")
            guard exactKeys.insert(exact).inserted else { continue }
            // Stop count keeps express/local alternatives distinct, as on web.
            let path = plan.legs.map { "\($0.boardComplexId)>\($0.alightComplexId)-\($0.direction)-\($0.stopCount)" }.joined(separator: "|")
            if let index = pathIndices[path] {
                for legIndex in plan.legs.indices {
                    let route = plan.legs[legIndex].routeId
                    if !result[index].legs[legIndex].routeIDs.contains(route) {
                        result[index].legs[legIndex].siblingRouteIDs.append(route)
                        result[index].legs[legIndex].boardingStopIDsByRoute[route] = plan.legs[legIndex].boardStopId
                        result[index].legs[legIndex].alightingStopIDsByRoute[route] = plan.legs[legIndex].alightStopId
                    }
                }
            } else {
                pathIndices[path] = result.count
                result.append(plan)
            }
        }
        let directRoutes = Set(result.filter { $0.legs.count == 1 }.flatMap { $0.legs[0].routeIDs })
        return Array(result.filter { plan in
            plan.legs.count == 1 || !plan.legs.contains { directRoutes.contains($0.routeId) }
        }.prefix(4))
    }
}
