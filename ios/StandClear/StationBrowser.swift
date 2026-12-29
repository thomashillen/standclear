import CoreLocation
import SwiftUI
import UIKit

/// Favorites store station identities in save order. Current station data supplies
/// the names, route badges and arrivals each time Nearby displays them.
@MainActor @Observable
final class FavoriteStations {
    static let storageKey = "favoriteStationIDs"
    private let defaults: UserDefaults
    private(set) var ids: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var seen = Set<String>()
        ids = (defaults.stringArray(forKey: Self.storageKey) ?? []).filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0).inserted
        }
    }

    func contains(_ stationID: String) -> Bool {
        ids.contains(stationID)
    }

    func toggle(_ stationID: String) {
        guard !stationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if let index = ids.firstIndex(of: stationID) {
            ids.remove(at: index)
        } else {
            ids.append(stationID)
        }
        defaults.set(ids, forKey: Self.storageKey)
    }

    func resolved(in stations: [Station], excluding nearbyIDs: Set<String> = []) -> [Station] {
        guard !ids.isEmpty else { return [] }
        let current = Dictionary(stations.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { nearbyIDs.contains($0) ? nil : current[$0] }
    }
}

enum StationBrowserDestination: Hashable {
    case station(String)
}

struct StationBrowser: View {
    let store: TransitStore
    let location: LocationStore
    let search: Bool
    let placeSearchMemory: PlaceSearchMemory
    let savedPlaces: SavedPlaces
    let recentStations: RecentStations
    let recentPlaces: RecentPlaces
    let favoriteStations: FavoriteStations
    let openPlace: (PlaceResult) -> Void
    @Binding var query: String
    var searchFocus: FocusState<Bool>.Binding
    @Binding var directionsSelection: DirectionsSelection
    let onDirectionsHere: (Station) -> Void
    let onSelectTrip: (NativeTripPlan?) -> Void
    let onShowTripMap: (NativeTripPlan) -> Void
    let initialTrip: NativeTripPlan?
    let restoreDirections: Bool
    let onDirectionsVisibilityChanged: (Bool) -> Void
    let onItineraryVisibilityChanged: (Bool) -> Void
    let select: (Station) -> Void
    @Binding var path: [StationBrowserDestination]
    let dismissPanel: (() -> Void)?

    var body: some View {
        Group {
            if search {
                PlaceSearchView(store: store, favoriteStations: favoriteStations, recentStations: recentStations, recentPlaces: recentPlaces,
                                savedPlaces: savedPlaces, placeSearchMemory: placeSearchMemory, openPlace: openPlace, openStation: openSearchStation,
                                query: $query, clearFocus: { searchFocus.wrappedValue = false }, stationRow: searchStationRow)
                    .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Address, place or station")
                    .searchFocused(searchFocus)

            } else {
                nearby
            }
        }
        .onChange(of: path) { previous, current in
            // A path push is explicit navigation. Reconstructing the same path
            // during a layout change must neither refocus nor clear its route.
            if current.count > previous.count, case let .station(id) = current.last,
               let station = store.stations.first(where: { $0.id == id })
            {
                select(station)
            }
        }
        .navigationDestination(for: StationBrowserDestination.self) { destination in
            Group {
                switch destination {
                case let .station(id):
                    if let station = store.stations.first(where: { $0.id == id }) {
                        stationDetails(station)
                    } else {
                        ContentUnavailableView("Station unavailable", systemImage: "tram",
                                               description: Text("This station is no longer in the subway data."))
                    }
                }
            }
            .modifier(ExpandedTransitToolbarModifier())
            .toolbar {
                if let dismissPanel {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", action: dismissPanel)
                    }
                }
            }
        }
        .navigationTitle(search ? "Search" : "Nearby arrivals")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var nearby: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            // Feed updates also redraw between scheduled ticks. Use the time
            // of this render for freshness and countdown rounding.
            let now = Date.now
            let results = location.availableCoordinate.map { Transit.nearby(store.stations, coordinate: $0) } ?? []
            let favorites = favoriteStations.resolved(in: store.stations, excluding: Set(results.map(\.id)))
            List {
                Group {
                    if store.loading {
                        ProgressView("Loading stations…")
                    }
                    if let error = store.error {
                        Section {
                            Label("Subway data unavailable", systemImage: "wifi.exclamationmark")
                            Text(error).foregroundStyle(.secondary)
                            Button("Retry stations") { Task { await store.loadLines() } }
                        }
                    }
                    if location.availableCoordinate == nil {
                        locationState
                    } else if results.isEmpty, !store.loading, store.error == nil {
                        Section {
                            Label("You’re outside NYC", systemImage: "location.slash")
                            Text("No NYC subway stations are within 80 km. Use Search to explore stations.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !results.isEmpty || !favorites.isEmpty {
                        if store.feedError || store.snapshot?.isFresh(at: now) != true {
                            Section {
                                ArrivalFeedState(store: store, now: now)
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        }
                        if !favorites.isEmpty {
                            Section("Favorites") {
                                ForEach(favorites) { station in
                                    nearbyStationRow(station, savedOnly: true)
                                    arrivalRows(for: station, now: now)
                                }
                            }
                            .listRowBackground(Color.clear)
                        }
                        ForEach(results) { nearby in
                            Section {
                                nearbyStationRow(nearby.station, savedOnly: false, meters: nearby.meters)
                                arrivalRows(for: nearby.station, now: now)
                            }
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        }
                        if !results.isEmpty {
                            Section {} footer: {
                                Text("Distances are approximate, in a straight line.")
                            }
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
            }
            .accessibilityIdentifier("stationList")
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(.compact)
        }
    }

    @ViewBuilder private func arrivalRows(for station: Station, now: Date) -> some View {
        if !store.feedError, store.snapshot?.isFresh(at: now) == true {
            let arrivals = Transit.arrivals(for: station, snapshot: store.snapshot, now: now)
            if arrivals.isEmpty {
                Text("No upcoming predictions. This does not mean there is no service.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(NearbyArrivalGroup.groups(arrivals)) { group in
                    ArrivalRow(arrival: group.first, store: store, now: now,
                               additionalArrivals: group.later, compactNearby: true)
                        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                        .listRowSeparator(.hidden)
                }
            }
        }
    }

    private var locationState: some View {
        Section {
            switch location.status {
            case .notDetermined:
                Button("Use my location", action: location.useMyLocation)
            case .restricted:
                Label("Location access is restricted", systemImage: "location.slash")
                Text("Search for a station instead.").foregroundStyle(.secondary)
            case .denied:
                Label("Location access is off", systemImage: "location.slash")
                Text("Search stations or allow location in Settings.").foregroundStyle(.secondary)
                Link("Open Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
            default:
                if let message = location.message {
                    Label("Location unavailable", systemImage: "location.slash")
                    Text(message).foregroundStyle(.secondary)
                    Button("Retry location") { location.start() }
                } else {
                    ProgressView("Waiting for your location…")
                }
            }
        }
    }

    private func stationDetails(_ station: Station) -> some View {
        StationArrivals(station: station, store: store, location: location, favoriteStations: favoriteStations, savedPlaces: savedPlaces, directionsSelection: $directionsSelection,
                        onDirectionsHere: onDirectionsHere, onSelectTrip: onSelectTrip, onShowTripMap: onShowTripMap, initialTrip: initialTrip, restoreDirections: restoreDirections,
                        onDirectionsVisibilityChanged: onDirectionsVisibilityChanged, onItineraryVisibilityChanged: onItineraryVisibilityChanged)
    }

    private func openSearchStation(_ station: Station) {
        recentStations.record(station.id)
        searchFocus.wrappedValue = false
        path.append(.station(station.id))
    }

    private func searchStationRow(_ station: Station, section: SearchStationSection) -> some View {
        let isFavorite = favoriteStations.contains(station.id)
        let favoriteAction = isFavorite ? "Remove from favorites" : "Add to favorites"
        return Button {
            openSearchStation(station)
        } label: {
            stationLabel(station, starred: isFavorite)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Show station arrivals and focus the map")
        .accessibilityIdentifier("\(section.rawValue)-\(station.id)")
        .contextMenu {
            Button(favoriteAction, systemImage: isFavorite ? "star.slash" : "star") {
                favoriteStations.toggle(station.id)
            }
            .accessibilityIdentifier("searchFavoriteToggle-\(station.id)")
        }
        .accessibilityAction(named: Text(favoriteAction)) {
            favoriteStations.toggle(station.id)
        }
    }

    private func nearbyStationRow(_ station: Station, savedOnly: Bool, meters: Double? = nil) -> some View {
        Button { path.append(.station(station.id)) } label: {
            stationLabel(station, starred: favoriteStations.contains(station.id), meters: meters)
                .font(.headline)
                .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .accessibilityHint("Show station arrivals and focus the map")
        .listRowSeparator(.hidden, edges: .bottom)
        .accessibilityIdentifier(savedOnly ? "favoriteStation-\(station.id)" : "station-\(station.id)")
    }

    @ViewBuilder private func stationName(_ station: Station, starred: Bool) -> some View {
        if starred {
            Label(station.stop.name, systemImage: "star.fill")
                .accessibilityLabel("\(station.stop.name), Favorite")
        } else {
            Text(station.stop.name)
        }
    }

    private func stationLabel(_ station: Station, starred: Bool = false, meters: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    stationName(station, starred: starred)
                    if let meters {
                        stationDistance(meters)
                    }
                    Spacer(minLength: 8)
                    routeBadges(station)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        stationName(station, starred: starred)
                        Spacer(minLength: 8)
                        routeBadges(station)
                    }
                    if let meters {
                        stationDistance(meters)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    stationName(station, starred: starred)
                    if let meters {
                        stationDistance(meters)
                    }
                    ViewThatFits(in: .horizontal) {
                        routeBadges(station)
                        Text(station.routes.map(RouteBadge.displayID).joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            if let note = station.scheduleNote(at: .now) {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func stationDistance(_ meters: Double) -> some View {
        let distance = Measurement(value: max(100, meters), unit: UnitLength.meters)
            .formatted(.measurement(width: .abbreviated, usage: .road, numberFormatStyle: .number.precision(.significantDigits(1 ... 2))))
        return Text(meters < 100 ? "Within ≈\(distance)" : "≈\(distance)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(meters < 100 ? "Within about \(distance) in a straight line" : "About \(distance) away in a straight line")
    }

    private func routeBadges(_ station: Station) -> some View {
        HStack(spacing: 4) {
            ForEach(station.routes, id: \.self) { route in
                RouteBadge(routeID: route, color: store.lines.first { $0.routeId == route }?.color ?? "808080")
            }
        }
        .fixedSize()
    }
}

struct StationArrivals: View {
    let station: Station
    let store: TransitStore
    let location: LocationStore
    let favoriteStations: FavoriteStations
    let savedPlaces: SavedPlaces
    @Binding var directionsSelection: DirectionsSelection
    let onDirectionsHere: (Station) -> Void
    let onSelectTrip: (NativeTripPlan?) -> Void
    let onShowTripMap: (NativeTripPlan) -> Void
    let initialTrip: NativeTripPlan?
    let restoreDirections: Bool
    let onDirectionsVisibilityChanged: (Bool) -> Void
    let onItineraryVisibilityChanged: (Bool) -> Void
    @State private var showingDirections = false
    @State private var restoredRouteNavigation = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var alerts = StationAlertsLoad()
    @State private var alertsRetry = 0
    #if DEBUG && targetEnvironment(simulator)
        @State private var alertRetryID: UUID?
    #endif

    private struct AlertsRequest: Equatable {
        let stationID: String
        let active: Bool
        let revision: Int
        #if DEBUG && targetEnvironment(simulator)
            let alertRetryID: UUID?
        #endif
    }

    private var alertsRequest: AlertsRequest {
        #if DEBUG && targetEnvironment(simulator)
            AlertsRequest(stationID: station.id, active: visible && scenePhase == .active && !showingDirections, revision: alertsRetry, alertRetryID: alertRetryID)
        #else
            AlertsRequest(stationID: station.id, active: visible && scenePhase == .active && !showingDirections, revision: alertsRetry)
        #endif
    }

    private func stationAdvisories(_ now: Date) -> some View {
        StationAlertSection(station: station, load: alerts.scoped(to: station.id), now: now) {
            #if DEBUG && targetEnvironment(simulator)
                alertRetryID = UUID()
            #endif
            alertsRetry += 1
        }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            let now = Date.now
            let fresh = !store.feedError && store.snapshot?.isFresh(at: now) == true
            let groups = fresh ? StationArrivalGroup.groups(Transit.arrivals(for: station, snapshot: store.snapshot, now: now)) : []
            let caveat = (station.scheduleNote(at: now).map { $0 + ". " } ?? "")
                + (station.catalogOnly && station.id == "A65"
                    ? "Mapped subway routing unavailable for this station. Directions may show direct scheduled A examples only. "
                    : station.catalogOnly ? "Subway routing unavailable for this station. " : "Routing covers representative trips only. ")
                + "MTA predictions may change. Missing predictions do not mean no service. Partial upstream outages may omit routes."
            List {
                // Keep disclosure identity stable as predictions expire or recover.
                stationAdvisories(now)
                if !groups.isEmpty {
                    StationArrivalCover(groups: groups, store: store, now: now)
                        .id(station.id)
                }
                if !fresh || groups.isEmpty {
                    Section {
                        if !fresh {
                            ArrivalFeedState(store: store, now: now)
                        } else {
                            Label("No upcoming predictions", systemImage: "tram")
                            Text("The feed currently has no upcoming arrivals for this station.")
                                .foregroundStyle(.secondary)
                        }
                    } footer: {
                        Text(caveat)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                }
                if !groups.isEmpty {
                    Text(caveat)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                }
            }
            .accessibilityIdentifier("stationArrivalsList")
            .accessibilityValue(station.id)
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(.compact)
        }
        .onAppear {
            visible = true
            if !restoredRouteNavigation {
                restoredRouteNavigation = true
                showingDirections = restoreDirections
            }
        }
        .onDisappear { visible = false }
        .onChange(of: showingDirections) { _, shown in onDirectionsVisibilityChanged(shown) }
        .task(id: alertsRequest) { [alertsRequest] in
            guard alertsRequest.active else { return }
            alerts = alerts.scoped(to: alertsRequest.stationID)
            while !Task.isCancelled {
                alerts.beginRequest()
                do {
                    #if DEBUG && targetEnvironment(simulator)
                        let snapshot = try await store.stationAlerts(uiTestRetryID: alertsRequest.alertRetryID)
                    #else
                        let snapshot = try await store.stationAlerts()
                    #endif
                    guard !Task.isCancelled, self.alertsRequest == alertsRequest else { return }
                    alerts.receive(snapshot)
                } catch {
                    guard !Task.isCancelled, self.alertsRequest == alertsRequest else { return }
                    alerts.fail()
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    // Prefill only on this explicit action, never when navigation
                    // reappears after a rider edits an endpoint or goes back.
                    onDirectionsHere(station)
                    showingDirections = true
                } label: {
                    Label("Directions here", systemImage: "arrow.triangle.turn.up.right.diamond")
                }
                .labelStyle(.iconOnly)
                .accessibilityHint("Plan a subway trip to this station. Choose or edit your starting station.")
                .accessibilityIdentifier("directionsHere")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Save station", systemImage: "ellipsis") {
                    let saved = favoriteStations.contains(station.id)
                    Button(saved ? "Remove from favorites" : "Add to favorites", systemImage: saved ? "star.fill" : "star") {
                        favoriteStations.toggle(station.id)
                    }
                    .accessibilityIdentifier("favoriteStationToggle")
                    Divider()
                    ForEach(SavedPlaces.Anchor.allCases, id: \.self) { anchor in
                        if savedPlaces.destinations[anchor.rawValue] == .station(station.id) {
                            Button("Remove \(anchor.rawValue)", role: .destructive) { savedPlaces.set(nil, for: anchor) }
                        } else {
                            Button("Set as \(anchor.rawValue)", systemImage: anchor.symbol) {
                                savedPlaces.setStation(station.id, for: anchor)
                                if !favoriteStations.contains(station.id) {
                                    favoriteStations.toggle(station.id)
                                }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("stationAnchorMenu")
            }
        }
        .navigationTitle(station.stop.name)
        .navigationBarTitleDisplayMode(.inline)
        .containerBackground(.clear, for: .navigation)
        .navigationDestination(isPresented: $showingDirections) {
            DirectionsView(store: store, location: location, favorites: favoriteStations, selection: $directionsSelection,
                           onSelect: onSelectTrip, onShowMap: onShowTripMap, initialPlan: initialTrip, onItineraryVisibilityChanged: onItineraryVisibilityChanged)
                .modifier(ExpandedTransitToolbarModifier())
        }
    }
}

private struct StationArrivalCover: View {
    let groups: [StationArrivalGroup]
    let store: TransitStore
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Section {
            VStack(spacing: 8) {
                let primary = groups.filter { $0.direction != .unknown }
                let stacked = VStack(spacing: 8) {
                    ForEach(primary) { group in card(group) }
                }
                if typeSize >= .xxLarge {
                    stacked
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(primary) { group in
                                card(group).frame(minWidth: 320)
                            }
                        }
                        stacked
                    }
                }
                ForEach(groups.filter { $0.direction == .unknown }) { group in card(group) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("stationArrivalCover")
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    @State private var expanded: Set<ArrivalDirection> = []
    @State private var details: Set<String> = []

    private func card(_ group: StationArrivalGroup) -> some View {
        let heading = group.platformHeading(in: store.lines)
        let open = expanded.contains(group.direction)
        let visible = group.visible(expanded: open)
        let counts = Dictionary(grouping: visible.compactMap { $0.countdown(at: now) }, by: { $0 }).mapValues { $0.count }
        return VStack(alignment: .leading, spacing: 2) {
            Text(heading)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("stationArrivalCover-\(group.direction.rawValue)")
            if visible.isEmpty {
                Text("No upcoming predictions reported.")
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(visible.enumerated()), id: \.element.id) { index, arrival in
                let previous = index > 0 ? visible[index - 1] : nil
                let repeated = previous.map { NearbyArrivalGroup.groups([$0, arrival]).count == 1 } ?? false
                let tied = arrival.countdown(at: now).map { counts[$0, default: 0] > 1 } ?? false
                departure(arrival, heading: heading, repeated: repeated, tied: tied)
            }
            if group.overflowCount > 0 {
                let title = open ? "Show less" : "Show all (\(group.overflowCount) more)"
                Button {
                    expanded.formSymmetricDifference([group.direction])
                } label: {
                    Text(title).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("\(title), \(heading)")
                .accessibilityIdentifier("stationArrivalToggle-\(group.direction.rawValue)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stationArrivalHeader-\(group.direction.rawValue)")
    }

    private func departure(_ arrival: Arrival, heading: String, repeated: Bool, tied: Bool) -> some View {
        let service = TransitRouteIdentity(arrival.routeId)
        let name = arrival.destinationName(in: store.lines)
        let destination = name.map { "To \($0)" } ?? "Destination unavailable"
        let minutes = arrival.countdown(at: now) ?? "Prediction elapsed"
        let clock = Date(timeIntervalSince1970: arrival.eta).formatted(date: .omitted, time: .standard)
        let open = details.contains(arrival.id)
        let prediction = arrival.countdown(at: now).map { "Predicted in \($0)" } ?? "Prediction elapsed"
        let context = arrival.contextualPlatformTitle
        let wording: String
        if ArrivalDirection(arrival.direction) == .unknown || (context == nil && (name == nil || heading == arrival.directionLabel)) {
            wording = "\(arrival.directionLabel), \(destination)"
        } else if let context, arrival.routeId == "4" || name == nil {
            wording = "\(context), \(destination)"
        } else {
            wording = destination
        }
        let label = "\(service.spokenName), \(wording), \(prediction), \(clock)"
        let sharedDestination = name.map { heading == "Toward \($0)" } ?? false
        return VStack(alignment: .trailing, spacing: 0) {
            Button {
                details.formSymmetricDifference([arrival.id])
            } label: {
                let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    if repeated {
                        Text("Following")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: 6) {
                            RouteBadge(routeID: arrival.routeId,
                                       color: store.lines.first { $0.routeId == service.baseID }?.color ?? "808080")
                            if !sharedDestination {
                                Text(service.isExpress ? "\(destination) · Express" : destination)
                                    .fixedSize(horizontal: false, vertical: true)
                            } else if service.isExpress {
                                Text("Express")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 6) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(minutes).monospacedDigit().font(.headline)
                            if tied && !open {
                                Text(clock).monospacedDigit().font(.caption)
                            }
                        }
                        Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 88, alignment: .trailing)
                    .layoutPriority(1)
                }
                .frame(maxWidth: .infinity, minHeight: 45, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(open ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("arrivalRow-\(arrival.id)")
            if open {
                Text("Predicted arrival: \(clock)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("stationArrivalClock-\(arrival.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("stationCoverArrival-\(arrival.id)")
    }
}

private struct ArrivalFeedState: View {
    let store: TransitStore
    let now: Date

    var body: some View {
        if store.snapshot == nil, !store.feedError {
            ProgressView("Connecting to live arrivals…")
        } else {
            Label(store.feedLabel(at: now), systemImage: store.feedError ? "wifi.exclamationmark" : "clock")
            if store.feedError || store.snapshot?.isFresh(at: now) != true {
                Text("Current predictions are unavailable. Try again shortly.")
                    .foregroundStyle(.secondary)
                if store.canRequestArrivalRetry(at: now) {
                    Button { Task { await store.retryArrivals() } } label: {
                        Text("Retry arrivals")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("stationRetryArrivals")
                } else if store.isRefreshingArrivals {
                    ProgressView("Updating arrivals")
                }
            }
        }
    }
}

private struct ArrivalRow: View {
    let arrival: Arrival
    let store: TransitStore
    let now: Date
    var additionalArrivals: [Arrival] = []
    var showsDirection = true
    var compactNearby = false

    private var arrivals: [Arrival] {
        [arrival] + additionalArrivals
    }

    var body: some View {
        DisclosureGroup {
            ForEach(arrivals) { prediction in
                Text("Predicted arrival: \(Date(timeIntervalSince1970: prediction.eta).formatted(date: .omitted, time: .shortened))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("arrivalClockTime")
            }
        } label: {
            Group {
                if compactNearby {
                    nearbySummary
                } else {
                    standardSummary
                }
            }
            .foregroundStyle(.primary)
            .frame(minHeight: 44, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("arrivalRow-\(arrival.id)")
    }

    private var standardSummary: some View {
        VStack(alignment: .leading, spacing: 2) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    routeAndDirection
                    Spacer(minLength: 8)
                    countdown
                }
                VStack(alignment: .leading, spacing: 4) {
                    routeAndDirection
                    countdown
                }
            }
            if showsDirection, let destination = arrival.destinationName(in: store.lines) {
                Text("To \(destination)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var nearbySummary: some View {
        let destination = arrival.destinationName(in: store.lines)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    routeAndDirection
                    if let destination {
                        nearbyDestination("· To \(destination)", spoken: destination)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                countdown.fixedSize(horizontal: true, vertical: false)
            }
            HStack(spacing: 8) {
                nearbyServiceDetails(destination)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                countdown.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 4) {
                nearbyServiceDetails(destination)
                countdown
            }
        }
        .font(.subheadline)
    }

    private func nearbyServiceDetails(_ destination: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            routeAndDirection
            if let destination {
                nearbyDestination("To \(destination)", spoken: destination)
            }
        }
    }

    private func nearbyDestination(_ visualTitle: String, spoken destination: String) -> some View {
        Text(visualTitle)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("To \(destination)")
    }

    private var routeAndDirection: some View {
        let service = TransitRouteIdentity(arrival.routeId)
        return HStack(spacing: 8) {
            RouteBadge(routeID: arrival.routeId,
                       color: store.lines.first { $0.routeId == service.baseID }?.color ?? "808080")
            if showsDirection {
                Text(service.isExpress ? "\(arrival.directionLabel) · Express" : arrival.directionLabel)
                    .accessibilityLabel(arrival.directionLabel)
            } else {
                let destination = arrival.destinationName(in: store.lines).map { "To \($0)" } ?? "Destination unavailable"
                Text(service.isExpress ? "\(destination) · Express" : destination)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("\(arrival.directionLabel), \(destination)")
            }
        }
    }

    private var countdown: some View {
        let times = arrivals.map { $0.countdown(at: now) ?? "Prediction elapsed" }
        let label = times.allSatisfy { $0.hasSuffix(" min") }
            ? times.map { String($0.dropLast(4)) }.joined(separator: ", ") + " min"
            : times.joined(separator: ", ")
        return Text(label)
            .font(.headline)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(arrivals.map { $0.countdown(at: now).map { "Predicted in \($0)" } ?? "Prediction elapsed" }.joined(separator: ", "))
    }
}

enum LineDestination: Hashable {
    case route(String)
    case station(String)
}

/// Browse the static route pattern and reported line advisories; arrivals remain in station details.
struct LineBrowser<StationDetail: View>: View {
    let store: TransitStore
    @Binding var path: [LineDestination]
    let stationDetail: (Station) -> StationDetail
    let select: (Station) -> Void
    let dismissPanel: (() -> Void)?

    var body: some View {
        List {
            if store.loading {
                ProgressView("Loading lines…")
            } else if store.error != nil {
                ContentUnavailableView("Lines unavailable", systemImage: "wifi.exclamationmark",
                                       description: Text("Subway data couldn’t load."))
                Button("Retry lines") { Task { await store.loadLines() } }
            } else if store.lines.isEmpty {
                ContentUnavailableView("No lines available", systemImage: "tram")
            }
            ForEach(store.lines) { line in
                NavigationLink(value: LineDestination.route(line.routeId)) {
                    LineBrowserRow(line: line)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(TransitRouteIdentity(line.routeId).lineTitle)
                    .accessibilityValue(line.routeId == "A" && ALineGuide.bundled != nil ? "Inwood, Lefferts Boulevard or Far Rockaway" : [line.stops.first?.name, line.stops.last?.name].compactMap(\.self).joined(separator: " to "))
                    .accessibilityHint("Browse stations on this route")
                }
                .accessibilityIdentifier("line-\(line.routeId)")
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("Lines")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("lineList")
        .onChange(of: path) { previous, current in
            if current.count > previous.count, case let .station(id) = current.last,
               let station = store.stations.first(where: { $0.id == id })
            {
                select(station)
            }
        }
        .navigationDestination(for: LineDestination.self) { destination in
            Group {
                switch destination {
                case let .route(id):
                    stops(for: id)
                case let .station(id):
                    if let station = store.stations.first(where: { $0.id == id }) {
                        stationDetail(station)
                    } else {
                        ContentUnavailableView("Station unavailable", systemImage: "tram")
                    }
                }
            }
            .modifier(ExpandedTransitToolbarModifier())
            .toolbar {
                if let dismissPanel {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", action: dismissPanel) }
                }
            }
        }
    }

    @ViewBuilder private func stops(for routeID: String) -> some View {
        if let line = store.lines.first(where: { $0.routeId == routeID }) {
            LineStations(line: line, store: store)
        } else {
            ContentUnavailableView("Line unavailable", systemImage: "tram",
                                   description: Text("This line is no longer in the subway data."))
        }
    }
}

private struct LineBrowserRow: View {
    let line: SubwayLine

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                badge
                labels
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    badge
                    title
                }
                endpoints
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private var badge: some View {
        RouteBadge(routeID: line.routeId, color: line.color)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            title
            endpoints
        }
    }

    private var title: some View {
        Text(TransitRouteIdentity(line.routeId).lineTitle)
            .font(.headline)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var endpoints: some View {
        if let first = line.stops.first, let last = line.stops.last {
            Text(line.routeId == "A" && ALineGuide.bundled != nil ? "Inwood · Lefferts Blvd or Far Rockaway" : "\(first.name) – \(last.name)")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct ALineGuide: Decodable, Sendable {
    struct Example: Decodable, Identifiable, Sendable {
        let id: String
        let kind: String
        let stops: [String]
    }

    let version: Int
    let date: String
    let names: [String: String]
    let examples: [Example]

    @MainActor static let bundled: ALineGuide? = {
        guard let asset = NSDataAsset(name: "AScheduledStops"),
              let guide = try? JSONDecoder().decode(ALineGuide.self, from: asset.data),
              guide.version == 1, guide.date == "20261226" else { return nil }
        return guide
    }()
}

private struct ALineExamples: View {
    let guide: ALineGuide
    let stations: [Station]

    var body: some View {
        Section {
            ForEach(guide.examples) { example in
                DisclosureGroup {
                    ForEach(example.stops, id: \.self) { id in
                        if let station = stations.first(where: { $0.stopIDs.contains(id) }) {
                            NavigationLink(value: LineDestination.station(station.id)) {
                                Text(guide.names[id] ?? station.stop.name)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                        } else {
                            Text(guide.names[id] ?? id)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("aGuideStop-\(example.id)-\(id)")
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(guide.names[example.stops.last ?? ""] ?? "").font(.headline)
                        Text("\(example.kind) from \(guide.names[example.stops.first ?? ""] ?? "") · \(example.stops.count) stops")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        } header: {
            Text("A branches · Dec 26, 2026 schedule · Not live")
        } footer: {
            Text("MTA schedule examples for Saturday, Dec 26, 2026. Other patterns run. Check live service before boarding. Stops without links have no station page here.")
        }
    }
}

private struct LineStations: View {
    let line: SubwayLine
    let store: TransitStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var alerts = StationAlertsLoad()
    @State private var alertsRetry = 0
    #if DEBUG && targetEnvironment(simulator)
        @State private var alertRetryID: UUID?
    #endif

    private struct Request: Equatable {
        let routeID: String
        let active: Bool
        let revision: Int
        #if DEBUG && targetEnvironment(simulator)
            let alertRetryID: UUID?
        #endif
    }

    private var request: Request {
        #if DEBUG && targetEnvironment(simulator)
            Request(routeID: line.routeId, active: visible && scenePhase == .active, revision: alertsRetry, alertRetryID: alertRetryID)
        #else
            Request(routeID: line.routeId, active: visible && scenePhase == .active, revision: alertsRetry)
        #endif
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            List {
                LineAlertSection(line: line, load: alerts.scoped(to: line.routeId), now: context.date) {
                    #if DEBUG && targetEnvironment(simulator)
                        alertRetryID = UUID()
                    #endif
                    alertsRetry += 1
                }
                if line.routeId == "A", let guide = ALineGuide.bundled {
                    ALineExamples(guide: guide, stations: store.stations)
                }
                Section {
                    ForEach(line.stops) { stop in
                        if let station = store.stations.first(where: { $0.stopIDs.contains(stop.id) }) {
                            NavigationLink(value: LineDestination.station(station.id)) {
                                Text(stop.name)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityIdentifier("lineStation-\(stop.id)")
                        } else {
                            Text(stop.name).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(line.routeId == "A" && ALineGuide.bundled != nil ? "Map stop list" : "Regular station pattern")
                } footer: {
                    Text("Service may change. Open a station for reported arrivals.")
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .navigationTitle(TransitRouteIdentity(line.routeId).lineTitle)
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("lineStationList")
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: request) { [request] in
            guard request.active else { return }
            alerts = alerts.scoped(to: request.routeID)
            while !Task.isCancelled {
                alerts.beginRequest()
                do {
                    #if DEBUG && targetEnvironment(simulator)
                        let snapshot = try await store.stationAlerts(uiTestRetryID: request.alertRetryID)
                    #else
                        let snapshot = try await store.stationAlerts()
                    #endif
                    guard !Task.isCancelled, self.request == request else { return }
                    alerts.receive(snapshot)
                } catch {
                    guard !Task.isCancelled, self.request == request else { return }
                    alerts.fail()
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}
