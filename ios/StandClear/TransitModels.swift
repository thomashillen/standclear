import CoreLocation
import Foundation

struct Stop: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let lat: Double
    let lng: Double
    let shapeIdx: Int
    var coordinate: CLLocationCoordinate2D {
        .init(latitude: lat, longitude: lng)
    }
}

struct SubwayLine: Decodable, Identifiable {
    let id: String
    let routeId: String
    let color: String
    let stops: [Stop]
    let shape: [[Double]]
    /// Verified platform suffix for travel in the static stop array order.
    var directionTowardEnd: String? = nil
    // Lookup only. Never splice branch stops into ordered track geometry.
    var scheduledNames: [String: String] = [:]
    private enum CodingKeys: CodingKey { case id, routeId, color, stops, shape, directionTowardEnd }
    var coordinates: [CLLocationCoordinate2D] {
        shape.compactMap { $0.count == 2 ? .init(latitude: $0[1], longitude: $0[0]) : nil }
    }
}

struct ScheduleWindow {
    let start, end: String

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }

    private static func valid(_ value: String) -> Bool {
        guard value.utf8.count == 8, value.utf8.allSatisfy({ (48...57).contains($0) }),
              let number = Int(value), number / 10000 > 0 else { return false }
        return DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100)
            .isValidDate(in: calendar)
    }

    init?(start: String, end: String) {
        guard Self.valid(start), Self.valid(end), start <= end else { return nil }
        self.start = start
        self.end = end
    }

    func warning(at date: Date) -> String? {
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: date)
        let today = String(format: "%04d%02d%02d", parts.year!, parts.month!, parts.day!)
        func display(_ key: String) -> String {
            "\(key.prefix(4))-\(key.dropFirst(4).prefix(2))-\(key.suffix(2))"
        }
        if today < start { return "Schedule starts \(display(start))" }
        if today > end { return "Schedule expired \(display(end))" }
        return nil
    }
}

struct StationCatalog: Decodable {
    struct Parent: Decodable {
        let id, name: String
        let lat, lng: Double
        // Monday through Sunday, low bit first. Zero denotes exception-only service.
        let routeDays: [String: Int]
    }

    let version: Int
    let feedVersion, start, end: String
    let stations: [Parent]

    func valid(for lines: [String: SubwayLine]) -> Bool {
        let ids = Set(stations.map(\.id))
        let routes = Set(lines.values.map(\.routeId))
        return version == 1 && !feedVersion.isEmpty && ScheduleWindow(start: start, end: end) != nil &&
            !stations.isEmpty && ids.count == stations.count &&
            lines.values.allSatisfy { line in line.stops.allSatisfy { ids.contains($0.id) } } &&
            stations.allSatisfy { parent in
                !parent.id.isEmpty && !parent.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    (40...41).contains(parent.lat) && (-75 ... -73).contains(parent.lng) &&
                    !parent.routeDays.isEmpty && parent.routeDays.allSatisfy {
                        routes.contains($0.key) && (0...127).contains($0.value)
                    }
            }
    }
}

struct StaticData: Decodable {
    let lines: [String: SubwayLine]
    let stationCatalog: StationCatalog?

    private enum CodingKeys: CodingKey { case lines, stationCatalog }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var geometry = try container.decode([String: SubwayLine].self, forKey: .lines)
        if let catalog = try? container.decode(StationCatalog.self, forKey: .stationCatalog),
           catalog.valid(for: geometry) {
            stationCatalog = catalog
            let names = Dictionary(uniqueKeysWithValues: catalog.stations.map { ($0.id, $0.name) })
            for key in Array(geometry.keys) { geometry[key]?.scheduledNames = names }
        } else {
            stationCatalog = nil
        }
        lines = geometry
    }
}

struct Train: Decodable, Identifiable {
    let id: String
    let routeId: String
    let direction: String
    let progress: Double
    let prevStopId: String
    let nextStopId: String
    let status: String
    let lastReportedAt: Double?
}

/// Route suffixes describe the reported service, not its track or stopping pattern.
struct TransitRouteIdentity {
    let baseID: String
    let isExpress: Bool

    init(_ id: String) {
        isExpress = ["6X", "7X", "FX"].contains(id)
        baseID = isExpress ? String(id.dropLast()) : id
    }

    var bullet: String {
        ["GS", "FS", "H"].contains(baseID) ? "S" : baseID
    }

    /// Several distinct services share the S bullet in the Lines browser.
    var lineTitle: String {
        if bullet == "S" || baseID == "SI" { return spokenName }
        return "\(spokenName) line"
    }

    var spokenName: String {
        switch baseID {
        case "GS": "42 Street Shuttle"
        case "FS": "Franklin Avenue Shuttle"
        case "H": "Rockaway Park Shuttle"
        case "SI": "Staten Island Railway"
        case "S": "Shuttle"
        default: isExpress ? "\(baseID) Express" : baseID
        }
    }
}

enum ArrivalDirection: String, CaseIterable {
    case north = "N", south = "S", unknown

    init(_ reported: String) {
        self = Self(rawValue: reported) ?? .unknown
    }

    var title: String {
        switch self {
        case .north: "Northbound"
        case .south: "Southbound"
        case .unknown: "Direction unavailable"
        }
    }
}

/// Optional platform wording only. Keep the reported destination and service
/// on each row. These MTA 20261028 patterns cannot confirm live stopping order.
extension Arrival {
    var contextualPlatformTitle: String? {
        switch (routeId, direction, destStopId) {
        case ("L", "N", "L01") where stopId != "L01" && Self.lStops.contains(stopId):
            return "Toward 8 Av"
        case ("L", "S", "L29") where stopId != "L29" && Self.lStops.contains(stopId):
            return "Toward Canarsie"
        case ("4", "N", "401"):
            if Self.brooklynFour.contains(stopId) { return "Manhattan-bound" }
            if Self.manhattanFour.contains(stopId) { return "Bronx-bound" }
            return nil
        default:
            return nil
        }
    }

    // L..N21R / L..S21R and the two relevant segments of 4..N13R.
    private static let lStops: Set<String> = [
        "L01", "L02", "L03", "L05", "L06", "L08", "L10", "L11", "L12", "L13", "L14", "L15",
        "L16", "L17", "L19", "L20", "L21", "L22", "L24", "L25", "L26", "L27", "L28", "L29"
    ]
    private static let brooklynFour: Set<String> = [
        "257", "256", "255", "254", "253", "252", "251", "250", "249", "248", "239", "238",
        "237", "236", "235", "234", "423"
    ]
    private static let manhattanFour: Set<String> = [
        "420", "419", "418", "640", "639", "638", "637", "636", "635", "634", "633", "632",
        "631", "630", "629", "628", "627", "626", "625", "624", "623", "622", "621"
    ]
}

struct StationArrivalGroup: Identifiable {
    let direction: ArrivalDirection
    let arrivals: [Arrival]
    var id: ArrivalDirection {
        direction
    }

    /// Use the entire group, including predictions hidden by the compact preview.
    var contextualPlatformTitle: String? {
        guard let first = arrivals.first, let title = first.contextualPlatformTitle,
              arrivals.allSatisfy({ $0.stopId == first.stopId && $0.direction == direction.rawValue &&
                      $0.contextualPlatformTitle == title }) else { return nil }
        return title
    }

    func platformHeading(in lines: [SubwayLine]) -> String {
        guard direction != .unknown else { return direction.title }
        if let title = contextualPlatformTitle { return title }
        guard let first = arrivals.first else { return direction.title }
        guard let id = first.destStopId, id != first.stopId,
              let name = first.destinationName(in: lines),
              arrivals.allSatisfy({ $0.routeId == first.routeId && $0.stopId == first.stopId &&
                      $0.destStopId == id && $0.direction == direction.rawValue }) else { return direction.title }
        return "Toward \(name)"
    }

    private static let previewCount = 4
    var overflowCount: Int {
        max(0, arrivals.count - Self.previewCount)
    }

    func visible(expanded: Bool) -> ArraySlice<Arrival> {
        arrivals.prefix(expanded ? arrivals.count : Self.previewCount)
    }

    /// Group after station/freshness filtering so each direction keeps the
    /// existing ETA order and has access to every qualifying prediction.
    static func groups(_ arrivals: [Arrival]) -> [Self] {
        guard !arrivals.isEmpty else { return [] }
        let byDirection = Dictionary(grouping: arrivals) { ArrivalDirection($0.direction) }
        return ArrivalDirection.allCases.compactMap { direction in
            let members = byDirection[direction] ?? []
            guard direction != .unknown || !members.isEmpty else { return nil }
            return Self(direction: direction, arrivals: members)
        }
    }
}

/// A compact preview of the same first three eligible station predictions.
/// Only explicitly identical reported services share a row; missing destinations
/// or directions never establish that two trains are going to the same place.
struct NearbyArrivalGroup: Identifiable {
    let first: Arrival
    var later: [Arrival] = []
    var id: String {
        first.id
    }

    var arrivals: [Arrival] {
        [first] + later
    }

    static func groups(_ arrivals: [Arrival]) -> [Self] {
        var groups: [Self] = []
        for arrival in arrivals.prefix(3) {
            let destinationKnown = arrival.destStopId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            if destinationKnown, ArrivalDirection(arrival.direction) != .unknown,
               let index = groups.firstIndex(where: {
                   $0.first.routeId == arrival.routeId && $0.first.stopId == arrival.stopId &&
                       $0.first.direction == arrival.direction && $0.first.destStopId == arrival.destStopId
               })
            {
                groups[index].later.append(arrival)
            } else {
                groups.append(Self(first: arrival))
            }
        }
        return groups
    }
}

struct Arrival: Decodable, Identifiable {
    let routeId: String
    let stopId: String
    let direction: String
    let eta: Double // Epoch seconds, unlike generatedAt.
    let tripId: String
    let destStopId: String?
    var id: String {
        "\(tripId):\(stopId):\(direction)"
    }

    var directionLabel: String {
        ArrivalDirection(direction).title
    }

    func destinationName(in lines: [SubwayLine]) -> String? {
        guard let destStopId else { return nil }
        // Resolve the reported destination itself, not the complex's canonical
        // name or a static terminus that could mislabel short-turn service.
        let routeStop = lines.first { $0.routeId == routeId }?.stops.first { $0.id == destStopId }
        let stop = routeStop ?? lines.lazy.flatMap(\.stops).first { $0.id == destStopId }
        guard let name = (stop?.name ?? lines.first?.scheduledNames[destStopId])?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        return name
    }

    func countdown(at now: Date) -> String? {
        let remaining = eta - now.timeIntervalSince1970
        guard remaining.isFinite, remaining >= 0 else { return nil }
        if remaining < 60 {
            return "<1 min"
        }
        let minutes = ceil(remaining / 60)
        guard minutes < Double(Int.max) else { return nil }
        return "\(Int(minutes)) min"
    }
}

struct Snapshot: Decodable {
    let generatedAt: Double // API epoch milliseconds.
    let trains: [Train]
    let arrivals: [Arrival]
    func hasValidTimestamp(at date: Date) -> Bool {
        generatedAt.isFinite && generatedAt > 0 &&
            generatedAt / 1000 <= date.timeIntervalSince1970 + 5
    }

    func isFresh(at date: Date) -> Bool {
        hasValidTimestamp(at: date) && date.timeIntervalSince1970 - generatedAt / 1000 < 60
    }

    var uniqueTrains: [Train] {
        // Match the web's trip-only, last-wins dedup, preserving terminus queues.
        var byID: [String: Train] = [:]
        for train in trains {
            byID[train.id] = train
        }
        return byID.values.sorted { $0.id < $1.id }
    }
}

struct Station: Identifiable {
    let id: String
    let stop: Stop
    let stopIDs: Set<String>
    let routes: [String]
    var catalogOnly = false
    var scheduledDays: [String: Int] = [:]

    var scheduleWindow: ScheduleWindow?

    func scheduleNote(at date: Date) -> String? {
        if let warning = scheduleWindow?.warning(at: date) { return warning }
        let limited = routes.compactMap { route -> String? in
            guard let days = scheduledDays[route], days != 127 else { return nil }
            let pattern = switch days {
            case 31: "weekdays"
            case 96: "weekends"
            case 0: "special dates"
            default: "select days"
            }
            return "\(TransitRouteIdentity(route).bullet) \(pattern)"
        }
        return limited.isEmpty ? nil : "Scheduled: " + limited.joined(separator: ", ")
    }
}

enum Transit {
    /// Generated from lib/stopsIndex.ts's explicit allowlist, never name/proximity merging.
    static let complexes: [[String]] = [["635", "L03", "R20"], ["132", "D19", "L02"], ["A31", "L01"], ["127", "725", "R16", "902"], ["631", "723", "901"], ["D17", "R17"], ["125", "A24"], ["629", "R11"], ["630", "F11"], ["A32", "D20"], ["637", "D21"], ["235", "D24", "R31"], ["A51", "J27", "L22"], ["719", "G22", "F09"], ["232", "423"], ["A41", "R29"], ["229", "418", "A38", "M22"], ["F15", "M18"]]

    static func stations(_ lines: [SubwayLine], catalog: StationCatalog? = nil) -> [Station] {
        var stops: [String: Stop] = [:]
        var routes: [String: Set<String>] = [:]
        for line in lines.sorted(by: { $0.routeId < $1.routeId }) {
            for stop in line.stops {
                stops[stop.id] = stop
                routes[stop.id, default: []].insert(line.routeId)
            }
        }
        let window = catalog.flatMap { ScheduleWindow(start: $0.start, end: $0.end) }
        let represented = Set(stops.keys)
        var schedules: [String: [String: Int]] = [:]
        for parent in catalog?.stations ?? [] {
            stops[parent.id] = Stop(id: parent.id, name: parent.name, lat: parent.lat, lng: parent.lng,
                                    shapeIdx: stops[parent.id]?.shapeIdx ?? -1)
            routes[parent.id] = Set(parent.routeDays.keys)
            schedules[parent.id] = parent.routeDays
        }
        var consumed = Set<String>()
        var result: [Station] = []
        for id in stops.keys.sorted() where !consumed.contains(id) {
            let ids = Set(complexes.first(where: { $0.contains(id) }) ?? [id])
            let present = ids.intersection(stops.keys)
            let ordered = (complexes.first(where: { $0.contains(id) }) ?? [id]).filter { present.contains($0) }
            guard let canonical = ordered.first, let first = stops[canonical] else { continue }
            let members = ordered.compactMap { stops[$0] }
            let stop = Stop(id: canonical, name: first.name,
                            lat: members.map(\.lat).reduce(0, +) / Double(members.count),
                            lng: members.map(\.lng).reduce(0, +) / Double(members.count), shapeIdx: first.shapeIdx)
            consumed.formUnion(present)
            var days: [String: Int] = [:]
            for member in ordered {
                for (route, mask) in schedules[member] ?? [:] { days[route, default: 0] |= mask }
            }
            result.append(Station(id: canonical, stop: stop, stopIDs: present,
                                  routes: Set(present.flatMap { routes[$0] ?? [] }).sorted(),
                                  catalogOnly: present.isDisjoint(with: represented), scheduledDays: days, scheduleWindow: window))
        }
        return result.sorted { $0.stop.name < $1.stop.name }
    }

    /// Match the rider's terms anywhere in the name, as in the web station index.
    static func searchStations(_ stations: [Station], query: String) -> [Station] {
        func normalize(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: .current)
                .lowercased()
                .replacing(/\bsq\b/, with: "square")
        }

        let terms = normalize(query).split(whereSeparator: \.isWhitespace)
        guard let first = terms.first else { return stations }
        let phrase = terms.joined(separator: " ")
        let matches = stations.compactMap { station -> (station: Station, score: Int)? in
            let name = normalize(station.stop.name)
            guard let firstMatch = name.range(of: first),
                  terms.dropFirst().allSatisfy({ name.contains($0) })
            else { return nil }
            let score = name.hasPrefix(phrase) ? -1 : name.distance(from: name.startIndex, to: firstMatch.lowerBound)
            return (station, score)
        }
        return matches.sorted { $0.score < $1.score }.map(\.station)
    }

    struct NearbyStation: Identifiable {
        let station: Station
        let meters: Double
        var id: String {
            station.id
        }
    }

    static func nearby(_ stations: [Station], coordinate: CLLocationCoordinate2D) -> [NearbyStation] {
        guard CLLocationCoordinate2DIsValid(coordinate) else { return [] }
        let origin = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let ranked = stations.compactMap { station -> NearbyStation? in
            guard CLLocationCoordinate2DIsValid(station.stop.coordinate) else { return nil }
            let meters = origin.distance(from: CLLocation(latitude: station.stop.lat, longitude: station.stop.lng))
            return NearbyStation(station: station, meters: meters)
        }.sorted { $0.meters == $1.meters ? $0.id < $1.id : $0.meters < $1.meters }
        guard let first = ranked.first, first.meters <= 80000 else { return [] }
        return Array(ranked.prefix(5))
    }

    static func arrivals(for station: Station, snapshot: Snapshot?, now: Date) -> [Arrival] {
        guard let snapshot, snapshot.isFresh(at: now) else { return [] }
        let trains = Dictionary(uniqueKeysWithValues: snapshot.uniqueTrains.map { ($0.id, $0) })
        var unique: [String: Arrival] = [:]
        for arrival in snapshot.arrivals {
            unique[arrival.id] = arrival
        }
        return unique.values.filter { arrival in
            guard station.stopIDs.contains(arrival.stopId), arrival.eta.isFinite,
                  arrival.eta >= now.timeIntervalSince1970 else { return false }
            // Trip updates need not have a paired vehicle position. When one
            // exists, invalid/future reports cannot qualify as fresh evidence.
            guard let train = trains[arrival.tripId] else { return true }
            let timestamp = train.lastReportedAt ?? snapshot.generatedAt / 1000
            return timestamp.isFinite && timestamp > 0 && timestamp <= now.timeIntervalSince1970 + 5 &&
                now.timeIntervalSince1970 - timestamp <= 90
        }.sorted { $0.eta == $1.eta ? $0.id < $1.id : $0.eta < $1.eta }
    }

    static func coordinate(_ train: Train, line: SubwayLine) -> CLLocationCoordinate2D? {
        guard let next = line.stops.first(where: { $0.id == train.nextStopId }) else { return nil }
        guard train.status != "STOPPED_AT",
              let previous = line.stops.first(where: { $0.id == train.prevStopId }),
              previous.id != next.id, !line.coordinates.isEmpty else { return next.coordinate }
        let start = max(0, min(previous.shapeIdx, line.coordinates.count - 1))
        let end = max(0, min(next.shapeIdx, line.coordinates.count - 1))
        let fraction = train.progress.isFinite ? min(1, max(0, train.progress)) : 0
        let index = Double(start) + Double(end - start) * fraction
        let lower = Int(index.rounded(.down)), upper = Int(index.rounded(.up))
        let a = line.coordinates[lower], b = line.coordinates[upper]
        return .init(latitude: a.latitude + (b.latitude - a.latitude) * (index - Double(lower)),
                     longitude: a.longitude + (b.longitude - a.longitude) * (index - Double(lower)))
    }
}
