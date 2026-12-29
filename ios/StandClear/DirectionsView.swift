import CoreLocation
import SwiftUI

struct DirectionsView: View {
    @Environment(\.expandedTransitPanel) private var expandedPanel
    let store: TransitStore
    let location: LocationStore
    let favorites: FavoriteStations
    @Binding var selection: DirectionsSelection
    let onSelect: (NativeTripPlan?) -> Void
    let onShowMap: (NativeTripPlan) -> Void
    let onItineraryVisibilityChanged: (Bool) -> Void
    @State private var presentedPlan: NativeTripPlan?

    init(store: TransitStore, location: LocationStore, favorites: FavoriteStations, selection: Binding<DirectionsSelection>, onSelect: @escaping (NativeTripPlan?) -> Void,
         onShowMap: @escaping (NativeTripPlan) -> Void, initialPlan: NativeTripPlan? = nil,
         onItineraryVisibilityChanged: @escaping (Bool) -> Void = { _ in })
    {
        self.store = store
        self.location = location
        self.favorites = favorites
        _selection = selection
        self.onSelect = onSelect
        self.onShowMap = onShowMap
        self.onItineraryVisibilityChanged = onItineraryVisibilityChanged
        _presentedPlan = State(initialValue: initialPlan)
    }

    private var scheduleDate: Date {
        #if DEBUG && targetEnvironment(simulator)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--ui-test-fixture"), arguments.contains("--ui-test-scheduled-catalog") {
            return Date(timeIntervalSince1970: 1_800_000_000)
        }
        #endif
        return .now
    }

    private var showingItinerary: Binding<Bool> {
        Binding(get: { presentedPlan != nil }, set: { shown in
            if !shown {
                presentedPlan = nil
            }
        })
    }

    var body: some View {
        List {
            Section {
                NavigationLink {
                    DirectionStationPicker(stations: store.stations, title: "From station", favorites: favorites, useLocation: {
                        guard let fix = location.availableCoordinate else {
                            switch location.status {
                            case .denied, .restricted, .notDetermined:
                                return "Location access is off. Choose a station below."
                            default:
                                return "No recent location. Choose a station or try again."
                            }
                        }
                        guard selection.replaceOriginFromLocation(stations: store.stations, coordinate: fix) else {
                            return "No supported station within 900 m. Choose a station below."
                        }
                        return nil
                    }) { station in
                        selection.originID = station.id
                    }
                    .modifier(ExpandedTransitToolbarModifier())
                } label: {
                    LabeledContent("From") {
                        DirectionStationValue(station: selection.origin(in: store.stations))
                    }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("originPicker")
                .disabled(store.stations.isEmpty)
                if selection.originWasSuggested {
                    Text("Suggested nearby station from your location. Walking to the station is not included.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("originSuggestion")
                }
                NavigationLink {
                    DirectionStationPicker(stations: store.stations, title: "To station", favorites: favorites, useLocation: nil) { station in
                        selection.destinationID = station.id
                    }
                    .modifier(ExpandedTransitToolbarModifier())
                } label: {
                    LabeledContent("To") {
                        DirectionStationValue(station: selection.destination(in: store.stations))
                    }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("destinationPicker")
                .disabled(store.stations.isEmpty)
                Button("Swap stations", systemImage: "arrow.up.arrow.down") { selection.swap() }
                    .disabled(selection.originID == nil && selection.destinationID == nil)
                    .accessibilityIdentifier("swapStations")
            }
            .listRowBackground(expandedPanel ? Color.clear : nil)
            if store.loading {
                ProgressView("Loading stations…")
                    .listRowBackground(expandedPanel ? Color.clear : nil)
            } else if let error = store.error {
                Section {
                    Label("Subway data unavailable", systemImage: "wifi.exclamationmark")
                    Text(error).foregroundStyle(.secondary)
                    Button("Retry stations") { Task { await store.loadLines() } }
                }
                .listRowBackground(expandedPanel ? Color.clear : nil)
            } else if let origin = selection.origin(in: store.stations),
                      let destination = selection.destination(in: store.stations)
            {
                if origin.id == destination.id {
                    ContentUnavailableView("Same station", systemImage: "mappin.and.ellipse",
                                           description: Text("Choose a different destination to plan a subway trip."))
                        .listRowBackground(expandedPanel ? Color.clear : nil)
                } else if let ride = TripPlanner.Network.scheduledRide(from: origin, to: destination,
                                                                       stations: store.stations, at: scheduleDate) {
                    Section("Scheduled A route example") {
                        TripRouteLabels(routes: ride.leg.routeIDs)
                        Text("From \(origin.stop.name) toward \(ride.headsign)")
                        Text(ride.leg.rideInstruction(to: destination.stop.name)).font(.headline)
                        if ride.leg.direction == "S" {
                            Text("Far Rockaway trains do not serve Lefferts Blvd on this schedule.")
                        }
                        Text("Scheduled stops only. No live departure, travel time or map preview. Check service before boarding.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .listRowBackground(expandedPanel ? Color.clear : nil)
                } else if origin.catalogOnly || destination.catalogOnly {
                    ContentUnavailableView("Subway routing unavailable", systemImage: "tram",
                                           description: Text(origin.id == "A65" || destination.id == "A65"
                                               ? "No direct example is available for these stations in the current schedule. Transfers and maps are not covered for this branch."
                                               : "The route map does not cover this branch. Check station arrivals for predictions."))
                        .listRowBackground(expandedPanel ? Color.clear : nil)
                } else {
                    let plans = TripPlanner.plans(lines: store.lines, stations: store.stations, from: origin, to: destination)
                    if plans.isEmpty {
                        ContentUnavailableView("No route found", systemImage: "tram",
                                               description: Text("No direct or one-transfer route connects these stations in the available data. This does not mean there is no service."))
                            .listRowBackground(expandedPanel ? Color.clear : nil)
                    } else {
                        Section {
                            ForEach(plans) { plan in
                                Button {
                                    onSelect(plan)
                                    presentedPlan = plan
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(plan.routeChoiceTitle(in: store.lines))
                                            .font(.headline)
                                        ForEach(plan.legs) { leg in
                                            TripRouteLabels(routes: leg.routeIDs)
                                        }
                                        Text("\(plan.totalStops) stops")
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .accessibilityHint("Show boarding and transfer instructions and highlight the route on the map")
                                .accessibilityIdentifier("tripPlan-\(plan.id)")
                            }
                        } header: {
                            Text("Subway routes")
                        } footer: {
                            Text("Based on the regular route network. Service changes may affect these routes. Walking, station access, and total journey time are not included.")
                        }
                        .listRowBackground(expandedPanel ? Color.clear : nil)
                    }
                }
            } else {
                ContentUnavailableView("Choose two stations", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("Plan a direct subway trip or a route with one transfer."))
                    .listRowBackground(expandedPanel ? Color.clear : nil)
            }
        }
        .navigationDestination(isPresented: showingItinerary) {
            if let presentedPlan {
                TripItineraryView(plan: presentedPlan, store: store, onShowMap: onShowMap)
                    .modifier(ExpandedTransitToolbarModifier())
            }
        }
        .accessibilityIdentifier("directionsList")
        .navigationTitle("Directions")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .containerBackground(.clear, for: .navigation)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button("Clear directions", systemImage: "xmark.circle") { selection.clear() }
                    .disabled(selection.originID == nil && selection.destinationID == nil)
                    .accessibilityIdentifier("clearDirections")
            }
        }
        .onChange(of: selection) { _, _ in onSelect(nil) }
        .onChange(of: presentedPlan != nil) { _, shown in onItineraryVisibilityChanged(shown) }
    }
}

struct DirectionStationSummary: Equatable {
    let name: String
    let routes: [String]

    var routeNames: [String] {
        routes.map { TransitRouteIdentity($0).spokenName }
    }

    var accessibilityText: String {
        guard !routes.isEmpty else { return name }
        return "\(name), Routes: \(routeNames.joined(separator: ", "))"
    }

    init(station: Station) {
        name = station.stop.name
        routes = station.routes
    }
}

private struct DirectionStationValue: View {
    let station: Station?

    var body: some View {
        if let station {
            let summary = DirectionStationSummary(station: station)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Text(summary.name)
                    HStack(spacing: 4) {
                        ForEach(summary.routes, id: \.self) { route in
                            RouteBadge(routeID: route)
                        }
                    }
                }
                VStack(alignment: .trailing, spacing: 4) {
                    Text(summary.name)
                    if !summary.routes.isEmpty {
                        Text("Routes: \(summary.routeNames.joined(separator: " · "))")
                            .font(.subheadline)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(summary.accessibilityText))
        } else {
            Text("Choose station")
        }
    }
}

struct DirectionStationPicker: View {
    @Environment(\.expandedTransitPanel) private var expandedPanel
    let stations: [Station]
    let title: String
    let favorites: FavoriteStations
    let useLocation: (() -> String?)?
    @State private var locationIssue: String?
    let choose: (Station) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private func rows(_ choices: [Station]) -> some View {
        ForEach(choices) { station in
            Button {
                choose(station)
                dismiss()
            } label: {
                VStack(alignment: .leading) {
                    Text(station.stop.name)
                    RouteBadgeGroup(routes: station.routes)
                    if let note = station.scheduleNote(at: .now) {
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityIdentifier("stationChoice-\(station.id)")
        }
        .listRowBackground(expandedPanel ? Color.clear : nil)
    }

    var body: some View {
        let browsing = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let saved = browsing ? favorites.resolved(in: stations) : []
        let savedIDs = Set(saved.map(\.id))
        let matches = Transit.searchStations(stations, query: query).filter { !savedIDs.contains($0.id) }
        List {
            if browsing, let useLocation {
                Button {
                    locationIssue = useLocation()
                    if locationIssue == nil { dismiss() }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("My Location", systemImage: "location")
                        Text(locationIssue ?? "Choose the nearest supported station within 900 m.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("chooseNearbyOrigin")
                .listRowBackground(expandedPanel ? Color.clear : nil)
            }
            if !saved.isEmpty {
                Section("Favorites") { rows(saved) }
            }
            if !matches.isEmpty {
                if saved.isEmpty {
                    rows(matches)
                } else {
                    Section("Other stations") { rows(matches) }
                }
            } else if saved.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(expandedPanel ? Color.clear : nil)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search subway stations")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .containerBackground(.clear, for: .navigation)
    }
}

private struct TripItineraryView: View {
    @Environment(\.expandedTransitPanel) private var expandedPanel
    let plan: NativeTripPlan
    let store: TransitStore
    let onShowMap: (NativeTripPlan) -> Void

    var body: some View {
        List {
            Section {
                Text("\(plan.totalStops) stops · \(plan.legs.count == 1 ? "Direct" : "1 transfer")")
            } footer: {
                Text("Regular route network only. Check service changes before travel; walking and station access are not included.")
            }
            .listRowBackground(expandedPanel ? Color.clear : nil)
            ForEach(Array(plan.legs.enumerated()), id: \.element.id) { index, leg in
                Section(index == 0 ? "Board" : "Transfer") {
                    if index == 1, let transfer = plan.transfer(in: store.lines) {
                        TripTransferStep(transfer: transfer, arriving: plan.legs[0], departing: leg)
                            .accessibilityIdentifier("stationTripTransfer")
                    } else {
                        Text(stopName(leg.boardStopId)).font(.headline)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        RideInstruction(leg: leg, alighting: stopName(leg.alightStopId))
                            .accessibilityIdentifier("stationTripLeg-\(leg.id)")
                        DeparturePredictionView(leg: leg, stop: stopName(leg.alightStopId), store: store, isTransfer: index > 0)
                            .accessibilityIdentifier("legPrediction-\(leg.id)")
                    }
                    .accessibilityElement(children: .contain)
                }
                .listRowBackground(expandedPanel ? Color.clear : nil)
            }
            if let last = plan.legs.last {
                Section("Arrive") {
                    Label(stopName(last.alightStopId), systemImage: "mappin.and.ellipse")
                }
                .listRowBackground(expandedPanel ? Color.clear : nil)
            }
        }
        .navigationTitle("Trip details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Show route on map", systemImage: "map") { onShowMap(plan) }
                    .accessibilityIdentifier("showStationRouteOnMap")
            }
        }
        .scrollContentBackground(.hidden)
        .containerBackground(.clear, for: .navigation)
    }

    private func stopName(_ id: String) -> String {
        store.lines.lazy.flatMap(\.stops).first { $0.id == id }?.name ?? "Station \(id)"
    }
}

struct TripTransferStep: View {
    let transfer: NativeTripTransfer
    let arriving: NativeTripLeg
    let departing: NativeTripLeg

    var body: some View {
        let incoming = arriving.routeIDs.map(RouteBadge.displayID).joined(separator: "/")
        let outgoing = departing.routeIDs.map(RouteBadge.displayID).joined(separator: "/")
        VStack(alignment: .leading, spacing: 4) {
            Label(transfer.instruction(to: departing), systemImage: "arrow.left.arrow.right").font(.headline)
            if transfer.isLexington59 {
                Text("Follow the in-station signs from the \(incoming) platform to the \(outgoing) platform.")
            } else {
                Text("Leave the \(incoming) at \(transfer.incoming.name).")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Platform N/S is operational data. Give riders the stop where they leave the train.
struct RideInstruction: View {
    let leg: NativeTripLeg
    let alighting: String
    var boarding: String? = nil

    var body: some View {
        let instruction = leg.rideInstruction(to: alighting)
        let routes = leg.routeIDs.map { TransitRouteIdentity($0).spokenName }.joined(separator: "/")
        VStack(alignment: .leading, spacing: 4) {
            if let boarding { Text("Board at \(boarding)").font(.subheadline) }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    ForEach(leg.routeIDs, id: \.self) { route in RouteBadge(routeID: route) }
                    Text(instruction).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    RouteBadgeGroup(routes: leg.routeIDs)
                    Text(instruction).fixedSize(horizontal: false, vertical: true)
                }
            }
            .font(.headline)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([routes, boarding.map { "Board at \($0)" }, instruction].compactMap { $0 }.joined(separator: ". "))
    }
}

private struct DeparturePredictionView: View {
    let leg: NativeTripLeg
    let stop: String
    let store: TransitStore
    let isTransfer: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            let now = Date.now
            VStack(alignment: .leading) {
                Text(isTransfer ? "Next departure at the transfer platform" : "Next boarding prediction").font(.subheadline)
                let options = TripPlanner.boardingOptions(for: leg, stations: store.stations, snapshot: store.snapshot,
                                                          now: now, feedUnavailable: store.feedError)
                if let arrival = options.departures.first {
                    Text("\(TransitRouteIdentity(arrival.routeId).spokenName) · \(arrival.countdown(at: now) ?? "Prediction elapsed")")
                        .font(.headline).monospacedDigit()
                    if let destination = options.trainDestination(in: store.lines) {
                        Text("Train destination: \(destination)")
                            .font(.subheadline)
                    }
                    Text(isTransfer ? "This is the prediction at the platform now. You may arrive after this train departs." : "This does not guarantee you can catch the train or make a connection.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if store.snapshot == nil, !store.feedError {
                    ProgressView("Connecting to arrivals…")
                } else {
                    Text(store.feedError || store.snapshot?.isFresh(at: now) != true
                        ? "Current predictions unavailable."
                        : options.guidance(for: stop) ?? "No upcoming boarding prediction. This does not mean there is no service.")
                        .foregroundStyle(.secondary)
                    if store.isRefreshingArrivals {
                        ProgressView("Updating arrivals")
                            .frame(minHeight: 44)
                    } else {
                        // Riders can also refresh a current feed with no confirmed departure.
                        Button { Task { await store.retryArrivals() } } label: {
                            Text("Retry arrivals")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("legRetryArrivals-\(leg.id)")
                    }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}

private struct TripRouteLabels: View {
    let routes: [String]

    var body: some View {
        RouteBadgeGroup(routes: routes)
    }
}
