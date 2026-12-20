import SwiftUI

enum NearbyGlanceLayout {
    static let minimumActionHeight: CGFloat = 44

    static func spokenCountdown(_ countdown: String) -> String {
        switch countdown {
        case "<1 min": "less than a minute"
        case "1 min": "1 minute"
        default: countdown.replacingOccurrences(of: " min", with: " minutes")
        }
    }
}

/// A single native glass surface for the web's station/service glance grouping.
struct NearbyGlancePanel: View {
    let store: TransitStore
    let location: LocationStore
    let maximumWidth: CGFloat
    let maximumHeight: CGFloat
    let openStation: (String) -> Void
    let openNearby: () -> Void
    let openLocationHelp: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .caption) private var regularArrivalWidth: CGFloat = 176
    @State private var contentHeight: CGFloat = 1
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            // Read the clock where feed-driven changes invalidate the content,
            // rather than inheriting the parent's previous scheduled tick.
            let now = Date.now
            let rows = NearbyGlanceProjection.rows(stations: store.stations, lines: store.lines,
                                                   snapshot: store.snapshot, coordinate: location.availableCoordinate,
                                                   now: now, feedUnavailable: store.feedError)
            // Give healthy station rows a stable, tighter column. Don't make the
            // glass resize on each countdown tick or squeeze recovery controls.
            let showCompactRows = !typeSize.isAccessibilitySize && !store.loading && store.error == nil
                && !rows.isEmpty && !store.feedError && store.snapshot?.isFresh(at: now) == true
            ScrollView {
                content(at: now, rows: rows).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: showCompactRows ? min(regularArrivalWidth, maximumWidth) : maximumWidth,
                   height: min(contentHeight, maximumHeight), alignment: .top)
            .modifier(GlanceSurface(opaque: reduceTransparency))
        }
    }

    private func content(at now: Date, rows: [NearbyGlanceRow]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if location.availableCoordinate == nil {
                locationState
            } else if store.loading {
                ProgressView("Loading nearby stations…")
            } else if let error = store.error {
                Text(error).font(.caption)
                Button { Task { await store.loadLines() } } label: {
                    Text("Retry stations").glanceActionLabel()
                }
                .accessibilityIdentifier("glanceRetryStations")
            } else if rows.isEmpty {
                Text("No subway stations within 900 m.").font(.subheadline)
                Button(action: openNearby) {
                    Text("Browse stations").glanceActionLabel()
                }
                .accessibilityIdentifier("glanceBrowseStations")
            } else {
                if store.feedError || store.snapshot?.isFresh(at: now) != true {
                    Text(store.feedLabel(at: now)).font(.caption)
                    if store.canRetryArrivals(at: now) {
                        Button { Task { await store.refresh() } } label: {
                            Text("Retry arrivals").glanceActionLabel()
                        }
                        .accessibilityIdentifier("glanceRetryArrivals")
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Updating arrivals")
                            .frame(minHeight: NearbyGlanceLayout.minimumActionHeight)
                    }
                }
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider()
                    }
                    Button { openStation(row.station.id) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.station.stop.name)
                                .font(.caption.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            ViewThatFits(in: .horizontal) {
                                // Keep the two directions together; the enclosing button still fills the row.
                                HStack(spacing: 12) {
                                    prediction(row.northService, routes: row.routes, color: row.color, direction: "Northbound", symbol: "arrow.up", now: now)
                                    prediction(row.southService, routes: row.routes, color: row.color, direction: "Southbound", symbol: "arrow.down", now: now)
                                }
                                VStack(alignment: .leading, spacing: 4) {
                                    prediction(row.northService, routes: row.routes, color: row.color, direction: "Northbound", symbol: "arrow.up", now: now)
                                    prediction(row.southService, routes: row.routes, color: row.color, direction: "Southbound", symbol: "arrow.down", now: now)
                                }
                            }
                            .font(.caption)
                            .monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Show arrivals and service alerts for this station")
                    .accessibilityIdentifier("glance-\(row.id)")
                }
            }
        }
        .padding(8)
    }

    @ViewBuilder private var locationState: some View {
        if location.status == .notDetermined {
            Button(action: location.useMyLocation) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use my location").font(.subheadline.weight(.semibold))
                    Text("See nearby train arrivals").font(.caption).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Use my location")
            .accessibilityHint("Show nearby train arrivals on the map")
            .accessibilityIdentifier("glanceUseLocation")
        } else if location.status == .restricted {
            Text("Location access is restricted. Search for a station instead.")
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        } else if location.status == .denied {
            if typeSize.isAccessibilitySize {
                locationHelp("Location access is off", hint: "Show location help and Open Settings in Nearby arrivals")
            } else {
                Label("Location access is off", systemImage: "location.slash")
                    .font(.subheadline)
                Link(destination: URL(string: UIApplication.openSettingsURLString)!) {
                    Text("Open Settings").glanceActionLabel()
                }
                .accessibilityIdentifier("glanceOpenSettings")
            }
        } else if let message = location.message {
            if typeSize.isAccessibilitySize {
                locationHelp("Location unavailable", hint: "Show location details and Retry location in Nearby arrivals")
                    .accessibilityValue(message)
            } else {
                Text(message).font(.caption)
                Button(action: location.start) {
                    Text("Retry location").glanceActionLabel()
                }
                .accessibilityIdentifier("glanceRetryLocation")
            }
        } else if typeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                // Size only the native indicator; the complete status keeps Dynamic Type.
                ProgressView()
                    .controlSize(.small)
                Text("Finding nearby stations…")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Finding nearby stations…")
        } else {
            ProgressView("Finding nearby stations…")
        }
    }

    private func locationHelp(_ title: String, hint: String) -> some View {
        Button(action: openLocationHelp) {
            HStack(spacing: 8) {
                Text(title)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .accessibilityHidden(true)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityHint(hint)
        .accessibilityIdentifier("glanceLocationOptions")
    }

    private func prediction(_ service: NearbyArrivalGroup?, routes: [String], color: String, direction: String, symbol: String, now: Date) -> some View {
        let arrival = service?.first
        let following = service?.later.first?.countdown(at: now)
        let first = arrival?.countdown(at: now)
        let times = [first, following].compactMap { $0 }
        let spokenFirst = first.map(NearbyGlanceLayout.spokenCountdown) ?? "unavailable"
        let spokenFollowUp = following.map { ", then in \(NearbyGlanceLayout.spokenCountdown($0))" } ?? ""
        return HStack(spacing: 3) {
            if let arrival {
                RouteBadge(routeID: arrival.routeId, color: color)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) {
                        ForEach(routes, id: \.self) { route in
                            RouteBadge(routeID: route, color: color)
                        }
                    }
                    Text(routes.map(RouteBadge.displayID).joined(separator: " · "))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Image(systemName: symbol)
            Text(times.isEmpty ? "—" : times.map { $0.replacingOccurrences(of: " min", with: "m") }.joined(separator: ", "))
                .fixedSize(horizontal: false, vertical: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(.primary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(arrival.map {
            "\(direction), route \(TransitRouteIdentity($0.routeId).spokenName), predicted in \(spokenFirst)\(spokenFollowUp)"
        } ?? "\(direction), routes \(routes.map(RouteBadge.displayID).joined(separator: ", ")), prediction unavailable")
    }
}

private extension View {
    func glanceActionLabel() -> some View {
        frame(maxWidth: .infinity, minHeight: NearbyGlanceLayout.minimumActionHeight, alignment: .leading)
            .contentShape(Rectangle())
    }
}

private struct GlanceSurface: ViewModifier {
    let opaque: Bool
    func body(content: Content) -> some View {
        if opaque {
            content.background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
        } else {
            content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
        }
    }
}
