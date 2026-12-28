import Foundation
import SwiftUI

struct StationAlertSnapshot: Decodable {
    let generatedAt: Double // Response creation, epoch milliseconds.
    let available: Bool?
    let feedTimestamp: Double? // Upstream publication, epoch seconds.
    let alerts: [StationAlert]

    enum Evidence: Equatable {
        case current, lastReported(Date), unknown, unavailable
    }

    func evidence(at now: Date) -> Evidence {
        if available == false {
            return .unavailable
        }
        guard let date = reportDate(at: now) else { return .unknown }
        return now.timeIntervalSince(date) <= 300 ? .current : .lastReported(date)
    }

    func reportDate(at now: Date) -> Date? {
        let generated = generatedAt / 1000
        let time = now.timeIntervalSince1970
        guard available == true, let source = feedTimestamp,
              source.isFinite, source > 0, generated.isFinite, generated > 0,
              max(source, generated) <= time + 30, source <= generated + 30
        else { return nil }
        return Date(timeIntervalSince1970: min(source, generated))
    }
}

struct StationAlert: Decodable, Identifiable {
    let id, header, description, effect, severity: String
    let routeIds, stopIds: [String]
    let selectors: [Selector]?
    let startTime, endTime: Double? // Reported display-window bounds, epoch seconds.

    init(id: String, header: String, description: String, effect: String, severity: String,
         routeIds: [String], stopIds: [String], selectors: [Selector]?, startTime: Double? = nil, endTime: Double? = nil)
    {
        self.id = id
        self.header = header
        self.description = description
        self.effect = effect
        self.severity = severity
        self.routeIds = routeIds
        self.stopIds = stopIds
        self.selectors = selectors
        self.startTime = startTime
        self.endTime = endTime
    }

    func reportedWindow(at now: Date, evidence: StationAlertSnapshot.Evidence?) -> ReportedAlertWindow? {
        let time = now.timeIntervalSince1970
        guard evidence == .current, time.isFinite, time >= 0 else { return nil }
        let start = startTime.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let end = endTime.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        if let start, let end, start >= end {
            return nil
        }
        let horizon = 14.0 * 86400
        if let start, start > time {
            return start - time <= horizon ? .starts(Date(timeIntervalSince1970: start)) : nil
        }
        guard let end, end > time, end - time <= horizon else { return nil }
        let date = Date(timeIntervalSince1970: end)
        return end - time <= 3600 ? .endsSoon(date, minutes: Int(ceil((end - time) / 60))) : .until(date)
    }

    struct Selector: Decodable {
        let routeId, stopId: String?
    }

    /// Only known feed aliases share advisory scope. Unknown route IDs retain
    /// their identity rather than inheriting a route from their spelling.
    private static func routeFamily(_ id: String) -> String {
        switch id {
        case "6X": "6"
        case "7X": "7"
        case "FX": "F"
        default: id
        }
    }

    /// A line includes its reported express service and variants beyond the
    /// representative static stopping pattern. An explicit different route
    /// never matches merely because it shares a station with this line.
    func applies(to line: SubwayLine) -> Bool {
        let routeID = Self.routeFamily(line.routeId)
        let stopIDs = Set(line.stops.map(\.id))
        func matchesRoute(_ id: String) -> Bool {
            Self.routeFamily(id) == routeID
        }
        guard let selectors, !selectors.isEmpty else {
            return routeIds.contains(where: matchesRoute) || stopIds.contains(where: stopIDs.contains)
        }
        return selectors.contains { selector in
            if let route = selector.routeId {
                return matchesRoute(route)
            }
            return selector.stopId.map(stopIDs.contains) ?? false
        }
    }

    func applies(to station: Station) -> Bool {
        // Static stations list base routes; an express advisory belongs to the
        // same service family, while any explicit stop scope still must match.
        let routes = Set(station.routes.map(Self.routeFamily))
        func matchesRoute(_ id: String) -> Bool {
            routes.contains(Self.routeFamily(id))
        }
        guard let selectors, !selectors.isEmpty else {
            return stopIds.contains(where: station.stopIDs.contains) || routeIds.contains(where: matchesRoute)
        }
        // A GTFS selector's fields must match together. Any selector may qualify.
        return selectors.contains { selector in
            switch (selector.routeId, selector.stopId) {
            case let (route?, stop?): matchesRoute(route) && station.stopIDs.contains(stop)
            case let (route?, nil): matchesRoute(route)
            case let (nil, stop?): station.stopIDs.contains(stop)
            case (nil, nil): false
            }
        }
    }
}

extension StationAlert {
    private enum CodingKeys: String, CodingKey {
        case id, header, description, effect, severity, routeIds, stopIds, selectors, startTime, endTime
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: values.decode(String.self, forKey: .id), header: values.decode(String.self, forKey: .header),
                      description: values.decode(String.self, forKey: .description), effect: values.decode(String.self, forKey: .effect),
                      severity: values.decode(String.self, forKey: .severity), routeIds: values.decode([String].self, forKey: .routeIds),
                      stopIds: values.decode([String].self, forKey: .stopIds), selectors: values.decodeIfPresent([Selector].self, forKey: .selectors),
                      // Optional presentation metadata must not discard the advisory body.
                      startTime: try? values.decode(Double.self, forKey: .startTime), endTime: try? values.decode(Double.self, forKey: .endTime))
    }
}

enum AlertReportTime {
    static let newYork = TimeZone(identifier: "America/New_York")!

    static func text(_ date: Date, compactRelativeTo now: Date? = nil, locale: Locale = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = newYork
        let sameDay = now.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = newYork
        formatter.setLocalizedDateFormatFromTemplate(sameDay ? "jmz" : "yMMMdjmz")
        return formatter.string(from: date)
    }

    static func spoken(_ date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = newYork
        formatter.dateStyle = .full
        formatter.timeStyle = .long
        return "\(formatter.string(from: date)), New York time"
    }
}

enum ReportedAlertWindow: Equatable {
    case starts(Date), endsSoon(Date, minutes: Int), until(Date)

    func text(relativeTo now: Date, locale: Locale = .current) -> String {
        switch self {
        case let .starts(date): "Reported window starts \(point(date, relativeTo: now, locale: locale)) (New York time)"
        case let .endsSoon(_, minutes): "Reported window ends in \(minutes.formatted(.number.locale(locale))) min"
        case let .until(date): "Reported window until \(point(date, relativeTo: now, locale: locale)) (New York time)"
        }
    }

    func accessibilityText(locale: Locale = .current) -> String {
        let date: Date
        let prefix: String
        switch self {
        case let .starts(value): (date, prefix) = (value, "Reported alert display window starts")
        case let .endsSoon(value, minutes):
            (date, prefix) = (value, "Reported alert display window ends in \(minutes.formatted(.number.locale(locale))) minutes, at")
        case let .until(value): (date, prefix) = (value, "Reported alert display window ends")
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = AlertReportTime.newYork
        formatter.dateStyle = .full
        formatter.timeStyle = .long
        return "\(prefix) \(formatter.string(from: date)). New York time. Not a guaranteed service restoration time."
    }

    private func point(_ date: Date, relativeTo now: Date, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = AlertReportTime.newYork
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = AlertReportTime.newYork
        formatter.setLocalizedDateFormatFromTemplate(days <= 0 ? "jmz" : days <= 6 ? "Ejmz" : "MMMdjmz")
        return formatter.string(from: date)
    }
}

private struct AlertWindowLabel: View {
    let alert: StationAlert
    let now: Date
    let evidence: StationAlertSnapshot.Evidence?

    var body: some View {
        if let window = alert.reportedWindow(at: now, evidence: evidence) {
            Label(window.text(relativeTo: now), systemImage: "clock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(window.accessibilityText())
                .accessibilityIdentifier("alertWindow-\(alert.id)")
        }
    }
}

struct StationAlertsLoad {
    private let scope: String?
    private(set) var snapshot: StationAlertSnapshot?
    private var failed = false
    private(set) var isRequestInFlight = false

    init(scope: String? = nil) {
        self.scope = scope
    }

    func scoped(to id: String) -> Self {
        scope == id ? self : Self(scope: id)
    }

    mutating func beginRequest() {
        isRequestInFlight = true
    }

    mutating func receive(_ report: StationAlertSnapshot) {
        isRequestInFlight = false
        snapshot = report
        failed = false
    }

    mutating func fail() {
        isRequestInFlight = false
        failed = true
    }

    func evidence(at now: Date) -> StationAlertSnapshot.Evidence? {
        failed ? .unavailable : snapshot?.evidence(at: now)
    }

    func lastReportAfterFailure(at now: Date) -> Date? {
        guard failed, let date = snapshot?.reportDate(at: now), date <= now else { return nil }
        return date
    }
}

struct ServiceAlertSummary: Equatable {
    let countText: String
    let statusText: String?
    let systemImage: String?

    init(alerts: [StationAlert]) {
        countText = "\(alerts.count) \(alerts.count == 1 ? "advisory" : "advisories")"
        let severe = alerts.filter { $0.severity == "severe" }.count
        let warning = alerts.filter { $0.severity == "warning" }.count
        if severe > 0 {
            statusText = "\(severe) severe"
            systemImage = "exclamationmark.triangle.fill"
        } else if warning > 0 {
            statusText = "\(warning) \(warning == 1 ? "warning" : "warnings")"
            systemImage = "exclamationmark.triangle"
        } else if !alerts.isEmpty {
            statusText = "Information"
            systemImage = "info.circle"
        } else {
            statusText = nil
            systemImage = nil
        }
    }
}

struct StationAlertSection: View {
    let station: Station
    let load: StationAlertsLoad
    let now: Date
    let retry: () -> Void
    var body: some View {
        ServiceAlertSection(load: load, now: now, retry: retry, includes: { $0.applies(to: station) },
                            emptyMessage: "No service alerts reported for this station.", summaryIdentifier: "stationAlertsSummary", compact: true)
    }
}

struct LineAlertSection: View {
    let line: SubwayLine
    let load: StationAlertsLoad
    let now: Date
    let retry: () -> Void

    var body: some View {
        ServiceAlertSection(load: load, now: now, retry: retry, includes: { $0.applies(to: line) },
                            emptyMessage: "No service alerts reported for this line.", summaryIdentifier: "lineAlertsSummary")
    }
}

private struct ServiceAlertSection: View {
    let load: StationAlertsLoad
    let now: Date
    let retry: () -> Void
    let includes: (StationAlert) -> Bool
    let emptyMessage: String
    let summaryIdentifier: String
    var compact = false
    var systemwide = false
    @State private var expanded = false

    var body: some View {
        let matches = prioritizedAlerts(load.snapshot?.alerts.filter(includes) ?? [])
        let evidence = load.evidence(at: now)
        Section {
            switch evidence {
            case nil: ProgressView("Checking service alerts…")
            case .unavailable: unavailable(lastReported: load.lastReportAfterFailure(at: now))
            case .current:
                if matches.isEmpty, !compact {
                    Text(emptyMessage)
                        .accessibilityIdentifier(systemwide ? "systemAlertsEmpty" : "scopedAlertsEmpty")
                }
            case let .lastReported(date):
                if compact {
                    compactStatus("Alert status unconfirmed", symbol: "clock", lastReported: date)
                } else {
                    Label("Last reported \(AlertReportTime.text(date)). Current alert status is unconfirmed.", systemImage: "clock")
                        .accessibilityLabel("Last reported \(AlertReportTime.spoken(date)). Current alert status is unconfirmed.")
                    lineRetryButton
                }
            case .unknown:
                if compact {
                    compactStatus("Alert status unconfirmed", symbol: "questionmark.circle")
                } else {
                    Label("Current alert status is unconfirmed.", systemImage: "questionmark.circle")
                    lineRetryButton
                }
            }
            if load.snapshot?.available != false, !matches.isEmpty {
                if systemwide {
                    ForEach(matches) { alert in
                        DisclosureGroup {
                            if !alert.description.isEmpty, alert.description != alert.header {
                                AdvisoryText(source: alert.description)
                            } else {
                                Text("No additional details reported.").foregroundStyle(.secondary)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(alert.severity == "severe" ? "Severe" : alert.severity == "warning" ? "Warning" : "Information",
                                      systemImage: alert.severity == "info" ? "info.circle" : "exclamationmark.triangle")
                                    .font(.subheadline)
                                let routes = Array(Set(alert.routeIds + (alert.selectors ?? []).compactMap(\.routeId))).sorted()
                                if !routes.isEmpty {
                                    RouteBadgeGroup(routes: routes)
                                }
                                AdvisoryText(source: alert.header.isEmpty ? alert.effect.replacingOccurrences(of: "_", with: " ").capitalized : alert.header,
                                             style: .headline)
                                AlertWindowLabel(alert: alert, now: now, evidence: evidence)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("serviceAlert-\(alert.id)")
                    }
                } else {
                    DisclosureGroup(isExpanded: $expanded) {
                        ForEach(matches) { alert in
                            if compact, matches.count > 1 {
                                DisclosureGroup {
                                    if !alert.description.isEmpty, alert.description != alert.header {
                                        AdvisoryText(source: alert.description)
                                    } else {
                                        Text("No additional details reported.").foregroundStyle(.secondary)
                                    }
                                    AlertWindowLabel(alert: alert, now: now, evidence: evidence)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(alert.severity == "severe" ? "Severe" : alert.severity == "warning" ? "Warning" : "Information")
                                            .font(.caption.weight(.semibold))
                                        AdvisoryText(source: alert.header.isEmpty ? alert.effect.replacingOccurrences(of: "_", with: " ").capitalized : alert.header)
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                                }
                                .accessibilityIdentifier("stationAdvisory-\(alert.id)")
                            } else {
                                VStack(alignment: .leading, spacing: 4) {
                                    Label(alert.severity == "severe" ? "Severe" : alert.severity == "warning" ? "Warning" : "Information",
                                          systemImage: alert.severity == "info" ? "info.circle" : "exclamationmark.triangle")
                                        .font(.subheadline)
                                    AdvisoryText(source: alert.header.isEmpty ? alert.effect.replacingOccurrences(of: "_", with: " ").capitalized : alert.header,
                                                 style: .headline)
                                    AlertWindowLabel(alert: alert, now: now, evidence: evidence)
                                    if !alert.description.isEmpty, alert.description != alert.header {
                                        AdvisoryText(source: alert.description)
                                    }
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                    } label: {
                        ServiceAlertSummaryLabel(summary: ServiceAlertSummary(alerts: matches))
                            .frame(minHeight: compact ? 44 : nil)
                    }
                    .accessibilityIdentifier(summaryIdentifier)
                }
            }
        } header: {
            if !compact, !systemwide {
                Text("Service alerts")
            }
        } footer: {
            if systemwide || expanded, matches.contains(where: { $0.reportedWindow(at: now, evidence: evidence) != nil }) {
                Text("Reported alert display windows do not guarantee when service will resume.")
            }
        }
        .listRowBackground(Color.clear)
    }

    private func compactStatus(_ title: String, symbol: String, lastReported: Date? = nil) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                statusLabel(title, symbol: symbol, lastReported: lastReported)
                Spacer(minLength: 0)
                retryButton
            }
            VStack(alignment: .leading, spacing: 4) {
                statusLabel(title, symbol: symbol, lastReported: lastReported)
                retryButton
            }
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
    }

    private func statusLabel(_ title: String, symbol: String, lastReported: Date?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: symbol)
                .font(.subheadline)
            if let lastReported {
                Text("Last report \(AlertReportTime.text(lastReported, compactRelativeTo: now))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Last reported \(AlertReportTime.spoken(lastReported))")
                    .accessibilityIdentifier("stationAlertLastReport")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var lineRetryButton: some View {
        Button(load.isRequestInFlight ? "Checking service alerts…" : "Retry alerts", action: retry)
            .disabled(load.isRequestInFlight)
            .accessibilityIdentifier(systemwide ? "systemAlertsRetry" : "lineAlertsRetry")
    }

    private var retryButton: some View {
        Button(action: retry) {
            Group {
                if load.isRequestInFlight {
                    ProgressView()
                } else {
                    Text("Retry")
                }
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(load.isRequestInFlight)
        .accessibilityLabel(load.isRequestInFlight ? "Checking service alerts" : "Retry service alerts")
        .accessibilityIdentifier("stationAlertsRetry")
    }

    @ViewBuilder private func unavailable(lastReported: Date?) -> some View {
        if compact {
            compactStatus("Service alerts unavailable", symbol: "wifi.exclamationmark", lastReported: lastReported)
        } else {
            statusLabel("Service alerts unavailable", symbol: "wifi.exclamationmark", lastReported: lastReported)
            lineRetryButton
        }
    }
}

func prioritizedAlerts(_ alerts: [StationAlert]) -> [StationAlert] {
    alerts.enumerated().sorted { lhs, rhs in
        let left = alertPriority(lhs.element.severity)
        let right = alertPriority(rhs.element.severity)
        return left == right ? lhs.offset < rhs.offset : left < right
    }.map(\.element)
}

private func alertPriority(_ severity: String) -> Int {
    switch severity {
    case "severe": 0
    case "warning": 1
    default: 2
    }
}

private struct ServiceAlertSummaryLabel: View {
    let summary: ServiceAlertSummary

    var body: some View {
        if let status = summary.statusText, let symbol = summary.systemImage {
            ViewThatFits(in: .horizontal) {
                Label("\(summary.countText) · \(status)", systemImage: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.countText)
                    Label(status, systemImage: symbol)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(summary.countText)
        }
    }
}

/// One active visit, using the existing advisory transport and evidence rules.
/// MapShell keeps the report when the same visit moves between sheet and pane.
struct SystemAlertsView: View {
    let store: TransitStore
    @Binding var load: StationAlertsLoad
    @Environment(\.scenePhase) private var scenePhase
    @State private var visible = false
    @State private var revision = 0
    #if DEBUG && targetEnvironment(simulator)
        @State private var alertRetryID: UUID?
    #endif

    private struct Request: Equatable {
        let active: Bool
        let revision: Int
        #if DEBUG && targetEnvironment(simulator)
            let alertRetryID: UUID?
        #endif
    }

    private var request: Request {
        #if DEBUG && targetEnvironment(simulator)
            Request(active: visible && scenePhase == .active, revision: revision, alertRetryID: alertRetryID)
        #else
            Request(active: visible && scenePhase == .active, revision: revision)
        #endif
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            List {
                ServiceAlertSection(load: load, now: context.date, retry: {
                    #if DEBUG && targetEnvironment(simulator)
                        alertRetryID = UUID()
                        NativeAlertRetryFixture.log("inline Retry", retryID: alertRetryID)
                    #endif
                    revision += 1
                }, includes: { _ in true },
                emptyMessage: "No service alerts reported.", summaryIdentifier: "systemAlertsSummary", systemwide: true)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Service alerts")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("systemAlertsList")
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Refresh service alerts", systemImage: "arrow.clockwise") {
                    #if DEBUG && targetEnvironment(simulator)
                        alertRetryID = UUID()
                        NativeAlertRetryFixture.log("toolbar refresh", retryID: alertRetryID)
                    #endif
                    revision += 1
                }
                .disabled(load.isRequestInFlight)
                .accessibilityIdentifier("systemAlertsRefresh")
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .task(id: request) { [request] in
            guard request.active else { return }
            while !Task.isCancelled {
                load.beginRequest()
                do {
                    #if DEBUG && targetEnvironment(simulator)
                        NativeAlertRetryFixture.log("request", retryID: request.alertRetryID)
                        let snapshot = try await store.stationAlerts(uiTestRetryID: request.alertRetryID)
                    #else
                        let snapshot = try await store.stationAlerts()
                    #endif
                    guard !Task.isCancelled, self.request == request else { return }
                    load.receive(snapshot)
                    #if DEBUG && targetEnvironment(simulator)
                        NativeAlertRetryFixture.log("applied snapshot", retryID: request.alertRetryID)
                    #endif
                } catch {
                    guard !Task.isCancelled, self.request == request else { return }
                    load.fail()
                    #if DEBUG && targetEnvironment(simulator)
                        NativeAlertRetryFixture.log("applied failure", retryID: request.alertRetryID)
                    #endif
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }
}
