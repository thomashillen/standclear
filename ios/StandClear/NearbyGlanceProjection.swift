import CoreLocation
import Foundation

struct GlanceCountdown {
    let compact: String
    let spoken: String

    init?(service: NearbyArrivalGroup, now: Date) {
        guard let first = service.first.countdown(at: now) else { return nil }
        let following = service.later.first?.countdown(at: now)
        compact = [first, following].compactMap { $0?.replacingOccurrences(of: " min", with: "m") }
            .joined(separator: ", ")
        spoken = Self.spokenCountdown(first) + (following.map { ", then in \(Self.spokenCountdown($0))" } ?? "")
    }

    private static func spokenCountdown(_ countdown: String) -> String {
        switch countdown {
        case "<1 min": "less than a minute"
        case "1 min": "1 minute"
        default: countdown.replacingOccurrences(of: " min", with: " minutes")
        }
    }
}

struct NearbyGlanceRow: Identifiable {
    let station: Station
    let color: String
    let routes: [String]
    let meters: Double
    let northService: NearbyArrivalGroup?
    let southService: NearbyArrivalGroup?
    var north: Arrival? { northService?.first }
    var south: Arrival? { southService?.first }

    var id: String {
        "\(station.id):\(color)"
    }
}

enum NearbyGlanceProjection {
    /// Like the web glance, each row is one station's same-color services.
    /// Empty groups remain visible: missing predictions do not mean no service.
    /// Stable geometry/identity ordering prevents rows jumping as ETAs refresh.
    static func rows(stations: [Station], lines: [SubwayLine], snapshot: Snapshot?,
                     coordinate: CLLocationCoordinate2D?, now: Date,
                     feedUnavailable: Bool = false) -> [NearbyGlanceRow]
    {
        guard let coordinate, valid(coordinate) else { return [] }
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let nearest = stations.compactMap { station -> (station: Station, meters: Double)? in
            guard valid(station.stop.coordinate) else { return nil }
            let meters = origin.distance(from: CLLocation(latitude: station.stop.lat, longitude: station.stop.lng))
            guard meters <= 900 else { return nil }
            return (station, meters)
        }.sorted {
            $0.meters == $1.meters ? $0.station.id < $1.station.id : $0.meters < $1.meters
        }.prefix(8)
        var colors: [String: String] = [:]
        for line in lines {
            colors[line.routeId] = line.color.trimmingCharacters(in: CharacterSet(charactersIn: "#")).uppercased()
        }
        var result: [NearbyGlanceRow] = []
        for (station, meters) in nearest {
            let byColor = Dictionary(grouping: Set(station.routes)) { colors[$0] ?? "808080" }
            // Never cut off the closest station midway through its services.
            // Keep the normal three-group budget for farther stations.
            let limit = result.isEmpty ? max(3, byColor.count) : 3
            let arrivals = feedUnavailable ? [] : Transit.arrivals(for: station, snapshot: snapshot, now: now).filter {
                $0.eta <= now.timeIntervalSince1970 + 45 * 60
            }
            for color in byColor.keys.sorted() {
                let routes = (byColor[color] ?? []).sorted()
                let matching = arrivals.filter { routes.contains(TransitRouteIdentity($0.routeId).baseID) }
                // Keep the earliest train in each direction. Only pair the
                // next departure if its platform, route and destination agree.
                func service(_ direction: String) -> NearbyArrivalGroup? {
                    let departures = Array(matching.lazy.filter { $0.direction == direction }.prefix(3))
                    // A tie for second leaves the next branch ambiguous regardless of trip ID order.
                    let tiedSecond = departures.count == 3 && departures[1].eta == departures[2].eta
                    let pair = departures.prefix(tiedSecond ? 1 : 2)
                    guard var service = NearbyArrivalGroup.groups(Array(pair)).first else { return nil }
                    if let following = service.later.first {
                        // Trip IDs break ETA ties for sorting only. A following train
                        // needs both a distinct trip and a strictly later prediction.
                        let firstID = service.first.tripId.trimmingCharacters(in: .whitespacesAndNewlines)
                        let nextID = following.tripId.trimmingCharacters(in: .whitespacesAndNewlines)
                        if following.eta <= service.first.eta || firstID.isEmpty || nextID.isEmpty || firstID == nextID {
                            service.later.removeAll()
                        }
                    }
                    return service
                }
                result.append(NearbyGlanceRow(station: station, color: color, routes: routes, meters: meters,
                                              northService: service("N"), southService: service("S")))
                if result.count == limit {
                    return result
                }
            }
        }
        return result
    }

    private static func valid(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude.isFinite && coordinate.longitude.isFinite && CLLocationCoordinate2DIsValid(coordinate)
    }
}
