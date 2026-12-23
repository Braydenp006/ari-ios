import CoreLocation

/// Where the phone is, asked for once each time Ari needs it. Never followed, and never while the app is closed.
@MainActor
final class Whereabouts: NSObject, CLLocationManagerDelegate {
    static let shared = Whereabouts()

    struct Unknown: Error { let why: String }

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []

    override private init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
    }

    /// Such as "43.6453, -79.3806, Front St W, Toronto, within 20 metres".
    func now() async throws -> String {
        let place = try await withCheckedThrowingContinuation { (wait: CheckedContinuation<CLLocation, Error>) in
            waiting.append(wait)
            guard waiting.count == 1 else { return }   // the first one's answer is for all of them
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { ask() }
        }
        let name = try? await CLGeocoder().reverseGeocodeLocation(place).first
        let parts = [name?.thoroughfare, name?.locality, name?.administrativeArea].compactMap { $0 }
        let spot = String(format: "%.4f, %.4f", place.coordinate.latitude, place.coordinate.longitude)
        return ([spot] + parts + ["within \(Int(max(place.horizontalAccuracy, 1))) metres"]).joined(separator: ", ")
    }

    private func ask() {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .notDetermined: break   // the question is on the screen
        default: finish(.failure(Unknown(why: "Location is off for Ari in the phone's Settings.")))
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        let all = waiting
        waiting = []
        for wait in all { wait.resume(with: result) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_: CLLocationManager) {
        Task { @MainActor in if !waiting.isEmpty { ask() } }
    }

    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations places: [CLLocation]) {
        guard let place = places.last else { return }
        Task { @MainActor in finish(.success(place)) }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError _: Error) {
        Task { @MainActor in finish(.failure(Unknown(why: "The phone couldn't find its location. It may be locked."))) }
    }
}
