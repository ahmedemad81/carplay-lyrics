import CoreLocation
import UIKit

/// Keeps the process running in the background with a location session, the way navigation
/// apps do. iOS ignores Live Activity updates from an app that runs only because it plays
/// audio. The silent audio of `BackgroundKeepAlive` runs beside it for the widgets, and alone
/// when location is not allowed.
///
/// Only the session matters: positions are dropped on arrival, never read, stored or sent.
///
/// Adapted from DriveVerse's BackgroundKeeper (https://github.com/praveetgupta/driveverse),
/// Copyright (c) 2026 Praveet Gupta, MIT License. See NOTICE.
@MainActor
final class LocationKeepAlive: NSObject {
    private(set) var isRunning = false

    /// The permission changed: the owner decides again how to stay awake.
    var onPermissionChange: (() -> Void)?
    /// One line per state change, for the on-device diagnostics log.
    var onEvent: ((String) -> Void)?

    private lazy var manager: CLLocationManager = {
        let manager = CLLocationManager()
        // Since iOS 16.4 an app that asks for kilometer accuracy or sets a distance filter can
        // be suspended anyway. These are the cheapest settings Apple names as safe
        // (https://developer.apple.com/forums/thread/726945).
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.showsBackgroundLocationIndicator = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.activityType = .automotiveNavigation
        manager.delegate = self
        return manager
    }()

    private var isAllowed: Bool { [.authorizedWhenInUse, .authorizedAlways].contains(manager.authorizationStatus) }
    var isDenied: Bool { [.denied, .restricted].contains(manager.authorizationStatus) }

    /// "While Using" is enough, but such a session must begin while the app is on screen.
    func start() {
        guard !isRunning, UIApplication.shared.applicationState != .background else { return }
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.allowsBackgroundLocationUpdates = true
            manager.startUpdatingLocation()
            isRunning = true
            onEvent?("LOCATION started")
        default:
            break
        }
    }

    func stop() {
        guard isRunning else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        isRunning = false
        onEvent?("LOCATION stopped")
    }

    private func permissionChanged() {
        // Not only on a refusal: "Ask Next Time" takes the permission back as well.
        if !isAllowed { stop() }
        onPermissionChange?()
    }
}

// The manager is created on the main thread, so it calls back there.
extension LocationKeepAlive: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated { permissionChanged() }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {}

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Often just "no position yet"; the session goes on.
        let code = (error as NSError).code
        MainActor.assumeIsolated { onEvent?("LOCATION error code=\(code)") }
    }
}
