import CoreLocation
import SwiftUI
import UIKit

/// Uses the map's existing location manager state. Opening this screen never
/// requests location or changes how the map refreshes.
struct StandClearSettingsView: View {
    let locationAuthorization: CLAuthorizationStatus

    private var location: SettingsLocationAccess {
        SettingsLocationAccess(authorization: locationAuthorization)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Location Access", value: location.title)
                    .accessibilityIdentifier("settingsLocationAccess")
                if location.canOpenAppSettings,
                   let url = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: url) {
                        Label("Open iOS Settings", systemImage: "gear")
                    }
                    .accessibilityIdentifier("settingsOpenSystemSettings")
                }
            } header: {
                Text("Nearby Arrivals")
            } footer: {
                Text(location.explanation)
            }

            Section {
                LabeledContent("Basemap", value: "Apple Maps")
                LabeledContent("Train Markers", value: "Estimated positions")
            } header: {
                Text("Map")
            } footer: {
                Text("Train markers are estimated using transit data, not GPS from the train.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("standClearSettings")
    }
}

enum SettingsLocationAccess: Equatable {
    case available, off, notRequested, restricted, unknown

    init(authorization: CLAuthorizationStatus) {
        switch authorization {
        case .authorizedAlways, .authorizedWhenInUse: self = .available
        case .denied: self = .off
        case .notDetermined: self = .notRequested
        case .restricted: self = .restricted
        @unknown default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .available: "Allowed"
        case .off: "Off"
        case .notRequested: "Not decided"
        case .restricted: "Restricted"
        case .unknown: "Unavailable"
        }
    }

    var canOpenAppSettings: Bool {
        self == .available || self == .off
    }

    var explanation: String {
        switch self {
        case .available:
            "Stand Clear uses your location while the app is open to find the closest stations and show arrivals on the map."
        case .off:
            "Allow location in iOS Settings to see nearby arrivals on the map. You can still search for stations without sharing your location."
        case .notRequested:
            "On the map, tap “Use my location” to see nearby arrivals. You can also search for a station without sharing your location."
        case .restricted:
            "Location access is restricted on this device. You can still search for stations."
        case .unknown:
            "Location access is unavailable. You can still search for stations."
        }
    }
}
