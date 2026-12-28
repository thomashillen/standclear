import CoreLocation
import SwiftUI

/// Recent station identities are local to this installation. Resolve names and
/// routes from the current dataset, including when it arrives after startup.
@MainActor @Observable
final class RecentStations {
    static let storageKey = "recentStationIDs"
    private let defaults: UserDefaults
    private(set) var ids: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var seen = Set<String>()
        ids = Array((defaults.stringArray(forKey: Self.storageKey) ?? []).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted
        }.prefix(10))
    }

    func record(_ stationID: String) {
        guard !stationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, ids.first != stationID else { return }
        ids = [stationID] + ids.filter { $0 != stationID }.prefix(9)
        defaults.set(ids, forKey: Self.storageKey)
    }

    func resolved(in stations: [Station]) -> [Station] {
        ids.compactMap { id in stations.first { $0.id == id } }
    }

    func clear() {
        ids = []
        defaults.removeObject(forKey: Self.storageKey)
    }
}

/// Home and Work stay on this device as addresses or stable station identities.
@MainActor @Observable
final class SavedPlaces {
    enum Anchor: String, CaseIterable {
        case home = "Home"
        case work = "Work"
        var symbol: String {
            self == .home ? "house" : "briefcase"
        }
    }

    enum Destination: Codable, Equatable {
        case place(PlaceResult)
        case station(String)

        var isValid: Bool {
            switch self {
            case let .place(place):
                !place.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                    CLLocationCoordinate2DIsValid(place.coordinate)
            case let .station(id):
                !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }

        func matches(_ other: Destination) -> Bool {
            switch (self, other) {
            case let (.place(a), .place(b)):
                a.name == b.name && a.latitude == b.latitude && a.longitude == b.longitude
            case let (.station(a), .station(b)):
                a == b
            default:
                false
            }
        }
    }

    static let storageKey = "savedPlaces"
    private let defaults: UserDefaults?
    private(set) var destinations: [String: Destination]
    var places: [String: PlaceResult] {
        destinations.compactMapValues {
            if case let .place(place) = $0 {
                return place
            }
            return nil
        }
    }

    init(defaults: UserDefaults = .standard) {
        #if DEBUG && targetEnvironment(simulator)
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--ui-test-fixture"), arguments.contains("--ui-test-saved-pair") {
                self.defaults = nil
                destinations = [
                    "Home": .place(PlaceResult(id: "fixture-library", name: "New York Public Library Main Branch",
                                               subtitle: "Manhattan", latitude: 40.7532, longitude: -73.9822)),
                    "Work": .station("419"),
                ]
                return
            }
        #endif
        self.defaults = defaults
        let data = defaults.data(forKey: Self.storageKey)
        let decoder = JSONDecoder()
        // Upgrade address-only storage without dropping previously saved places.
        let stored = data.flatMap { try? decoder.decode([String: Destination].self, from: $0) }
            ?? data.flatMap { try? decoder.decode([String: PlaceResult].self, from: $0) }?.mapValues(Destination.place)
            ?? [:]
        destinations = stored.filter { Anchor(rawValue: $0.key) != nil && $0.value.isValid }
    }

    func set(_ place: PlaceResult?, for anchor: Anchor) {
        setDestination(place.map(Destination.place), for: anchor)
    }

    func setStation(_ stationID: String, for anchor: Anchor) {
        setDestination(.station(stationID), for: anchor)
    }

    private func setDestination(_ destination: Destination?, for anchor: Anchor) {
        if let destination {
            guard destination.isValid else { return }
            destinations = destinations.filter { !$0.value.matches(destination) }
        }
        destinations[anchor.rawValue] = destination
        if let data = try? JSONEncoder().encode(destinations) {
            defaults?.set(data, forKey: Self.storageKey)
        }
    }
}

/// Destination history is bounded and local. Repeat picks move to the front.
@MainActor @Observable
final class RecentPlaces {
    static let storageKey = "recentPlaces"
    private let defaults: UserDefaults
    private(set) var places: [PlaceResult]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode([PlaceResult].self, from: $0) } ?? []
        var accepted: [PlaceResult] = []
        for place in stored where SavedPlaces.Destination.place(place).isValid {
            if !accepted.contains(where: { Self.matches($0, place) }) {
                accepted.append(place)
            }
            if accepted.count == 10 {
                break
            }
        }
        places = accepted
    }

    func record(_ place: PlaceResult) {
        guard SavedPlaces.Destination.place(place).isValid else { return }
        places = [place] + places.filter { !Self.matches($0, place) }.prefix(9)
        persist()
    }

    func remove(_ place: PlaceResult) {
        places.removeAll { Self.matches($0, place) }
        persist()
    }

    func clear() {
        places = []
        defaults.removeObject(forKey: Self.storageKey)
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(places) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    private static func matches(_ a: PlaceResult, _ b: PlaceResult) -> Bool {
        (!a.id.isEmpty && a.id == b.id) ||
            (a.name == b.name && abs(a.latitude - b.latitude) < 0.00001 && abs(a.longitude - b.longitude) < 0.00001)
    }
}

/// Retain the last completed place lookup in this map window so returning
/// from directions can restore the same list without another MapKit request.
@MainActor @Observable
final class PlaceSearchMemory {
    private var query: String?
    private var places: [PlaceSuggestion] = []

    func results(for text: String) -> [PlaceSuggestion]? {
        query == text ? places : nil
    }

    func remember(_ results: [PlaceSuggestion], for text: String) {
        query = text
        places = results
    }
}

enum SearchStationSection: String {
    case favorite = "searchFavoriteStation"
    case recent = "recentStation"
    case result = "station"
}

/// A single results list. Station filtering is local and independent of MapKit.
struct PlaceSearchView<StationRow: View>: View {
    let store: TransitStore
    let favoriteStations: FavoriteStations
    let recentStations: RecentStations
    let recentPlaces: RecentPlaces
    let savedPlaces: SavedPlaces
    let placeSearchMemory: PlaceSearchMemory
    let openPlace: (PlaceResult) -> Void
    let openStation: (Station) -> Void
    @Binding var query: String
    let clearFocus: () -> Void
    let stationRow: (Station, SearchStationSection) -> StationRow

    @Environment(\.scenePhase) private var scenePhase
    private let service = PlaceService()
    @State private var revision = 0
    @State private var state: SearchState = .loading
    @State private var completedQuery: String?

    private enum SearchState { case loading, failed }
    private struct Request: Equatable { let text: String; let active: Bool; let revision: Int }
    private var request: Request {
        Request(text: query.trimmingCharacters(in: .whitespacesAndNewlines), active: scenePhase == .active, revision: revision)
    }

    var body: some View {
        let text = request.text
        let stations = Transit.searchStations(store.stations, query: text)
        let favorites = text.isEmpty ? favoriteStations.resolved(in: store.stations) : []
        let recent = text.isEmpty ? recentStations.resolved(in: store.stations) : []
        List {
            if text.isEmpty, !savedPlaces.destinations.isEmpty {
                Section("Home and Work") {
                    savedRows
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            if !favorites.isEmpty {
                Section("Favorite stations") {
                    ForEach(favorites.prefix(3)) { stationRow($0, .favorite) }
                    if favorites.count > 3 {
                        DisclosureGroup("More favorite stations") {
                            ForEach(favorites.dropFirst(3)) { stationRow($0, .favorite) }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            if text.isEmpty, !recentPlaces.places.isEmpty {
                Section {
                    ForEach(recentPlaces.places.prefix(3)) { recentPlaceRow($0) }
                    if recentPlaces.places.count > 3 {
                        DisclosureGroup("More recent places") {
                            ForEach(recentPlaces.places.dropFirst(3)) { recentPlaceRow($0) }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent places")
                        Spacer()
                        Button("Clear", action: recentPlaces.clear)
                            .accessibilityLabel("Clear recent places")
                            .accessibilityIdentifier("clearRecentPlaces")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            if !recent.isEmpty {
                Section {
                    ForEach(recent.prefix(3)) { stationRow($0, .recent) }
                    if recent.count > 3 {
                        DisclosureGroup("More recent stations") {
                            ForEach(recent.dropFirst(3)) { stationRow($0, .recent) }
                        }
                    }
                } header: {
                    HStack {
                        Text("Recent stations")
                        Spacer()
                        Button("Clear", action: recentStations.clear)
                            .accessibilityLabel("Clear recent stations")
                            .accessibilityIdentifier("clearRecentStations")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            if text.count >= 2 {
                Section("Trips to addresses and places") {
                    places(for: text)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            Section("Station arrivals") {
                if store.loading {
                    ProgressView("Loading stations…")
                }
                if store.error != nil {
                    Label("Station search unavailable", systemImage: "wifi.exclamationmark")
                    Button("Retry stations") { Task { await store.loadLines() } }
                } else if stations.isEmpty, !store.loading {
                    Text("No matching stations").foregroundStyle(.secondary)
                }
                ForEach(stations) { station in stationRow(station, .result) }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        }
        .accessibilityIdentifier("stationList")
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(.compact)
        .task(id: request) { [request] in
            guard request.active, placeSearchMemory.results(for: request.text) == nil else { return }
            completedQuery = nil
            state = .loading
            guard request.text.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                let items = try await service.suggestions(request.text)
                try Task.checkCancellation()
                guard self.request == request else { return }
                placeSearchMemory.remember(items, for: request.text)
            } catch {
                guard !Task.isCancelled, self.request == request else { return }
                state = .failed
            }
            completedQuery = request.text
        }
    }

    private var savedRows: some View {
        ForEach(SavedPlaces.Anchor.allCases, id: \.self) { anchor in
            if let destination = savedPlaces.destinations[anchor.rawValue] {
                HStack {
                    Button {
                        clearFocus()
                        switch destination {
                        case let .place(place): openPlace(place)
                        case let .station(id):
                            if let station = store.stations.first(where: { $0.id == id }) {
                                openStation(station)
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: anchor.symbol)
                                .accessibilityHidden(true)
                            savedDestinationLabel(anchor: anchor, destination: destination)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("savedPlace-\(anchor.rawValue)")
                    .disabled(!canOpen(destination))
                    Menu {
                        Button("Remove \(anchor.rawValue)", role: .destructive) {
                            savedPlaces.set(nil, for: anchor)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(minWidth: 45, minHeight: 45)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Manage \(anchor.rawValue)")
                }
            }
        }
    }

    private func savedName(_ destination: SavedPlaces.Destination) -> String {
        switch destination {
        case let .place(place): place.name
        case let .station(id):
            store.stations.first(where: { $0.id == id })?.stop.name ?? (store.loading ? "Loading station…" : "Station unavailable")
        }
    }

    @ViewBuilder private func savedDestinationLabel(anchor: SavedPlaces.Anchor,
                                                     destination: SavedPlaces.Destination) -> some View
    {
        VStack(alignment: .leading, spacing: 4) {
            switch destination {
            case .place: Text("\(anchor.rawValue) · Plan trip")
            case .station: Text("\(anchor.rawValue) · Arrivals")
            }
            Text(savedName(destination)).font(.subheadline).foregroundStyle(.secondary)
            if case let .station(id) = destination,
               let station = store.stations.first(where: { $0.id == id })
            {
                RouteBadgeGroup(routes: station.routes)
                if let note = station.scheduleNote(at: .now) {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func canOpen(_ destination: SavedPlaces.Destination) -> Bool {
        if case let .station(id) = destination {
            return store.stations.contains { $0.id == id }
        }
        return true
    }

    @ViewBuilder private func places(for text: String) -> some View {
        if let items = placeSearchMemory.results(for: text) {
            if items.isEmpty {
                Text("No matching addresses or places").foregroundStyle(.secondary)
            }
            ForEach(items.prefix(3)) { placeRow($0) }
            if items.count > 3 {
                DisclosureGroup("More places") {
                    ForEach(items.dropFirst(3)) { placeRow($0) }
                }
                .id(text)
            }
        } else if completedQuery == text, case .failed = state {
            Button("Place search unavailable. Retry", systemImage: "arrow.clockwise") { revision += 1 }
        } else {
            ProgressView("Searching places…")
        }
    }

    private func placeRow(_ item: PlaceSuggestion) -> some View {
        let key = request
        return PlaceSuggestionRow(item: item, identifier: "placeResult-\(item.id)", choose: { place in
            guard request == key, key.active else { return }
            clearFocus()
            openPlace(place)
        }, save: { place, anchor in
            guard request == key, key.active else { return }
            savedPlaces.set(place, for: anchor)
            clearFocus()
            query = ""
        })
        .id(key.text + "|" + item.id)
    }

    private func recentPlaceRow(_ place: PlaceResult) -> some View {
        HStack {
            Button {
                clearFocus()
                openPlace(place)
            } label: { resultLabel(place) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recentPlace-\(place.id)")
            Menu {
                Button("Remove from recent places", role: .destructive) { recentPlaces.remove(place) }
            } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("Manage recent \(place.name)")
        }
    }

    private func resultLabel(_ item: PlaceResult) -> some View {
        VStack(alignment: .leading) {
            Text(item.name)
            if !item.subtitle.isEmpty {
                Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// Resolution happens only after an explicit open/save action. The task belongs
/// to this query's row so changing queries or leaving cancels late navigation.
struct PlaceSuggestionRow: View {
    let item: PlaceSuggestion
    let identifier: String
    let choose: (PlaceResult) -> Void
    var save: ((PlaceResult, SavedPlaces.Anchor) -> Void)?
    @Environment(\.scenePhase) private var scenePhase
    @State private var action: Action?
    @State private var failedAction: Action?
    @State private var error: String?

    private struct Action: Equatable {
        let id = UUID()
        let anchor: SavedPlaces.Anchor?
    }

    var body: some View {
        HStack {
            Button { action = Action(anchor: failedAction?.anchor) } label: {
                VStack(alignment: .leading) {
                    Text(item.name)
                    if !item.subtitle.isEmpty {
                        Text(item.subtitle).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                    if action != nil {
                        ProgressView("Finding place…")
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .disabled(action != nil)
            if save != nil {
                Menu {
                    ForEach(SavedPlaces.Anchor.allCases, id: \.self) { anchor in
                        Button("Set as \(anchor.rawValue)", systemImage: anchor.symbol) { action = Action(anchor: anchor) }
                    }
                } label: { Image(systemName: "ellipsis").frame(minWidth: 44, minHeight: 44) }
                    .accessibilityLabel("Save \(item.name)")
                    .disabled(action != nil)
            }
        }
        .onDisappear { action = nil }
        .onChange(of: scenePhase) {
            _, phase in if phase != .active {
                action = nil
            }
        }
        .task(id: action) {
            guard let pending = action else { return }
            error = nil
            do {
                let place = try await item.resolve()
                guard !Task.isCancelled, action == pending, scenePhase == .active else { return }
                action = nil
                failedAction = nil
                if let anchor = pending.anchor {
                    save?(place, anchor)
                } else {
                    choose(place)
                }
            } catch {
                guard !Task.isCancelled, action == pending, scenePhase == .active else { return }
                action = nil
                failedAction = pending
                if case PlaceServiceError.outsideCoverage = error {
                    self.error = "Outside NYC coverage. Choose another place."
                } else {
                    self.error = pending.anchor.map { "Couldn’t save \($0.rawValue). Tap to retry." }
                        ?? "Place unavailable. Tap to retry."
                }
            }
        }
    }
}
