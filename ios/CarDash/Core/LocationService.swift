import Foundation
import CoreLocation

/// Background location: GPS only. Heading comes from `CLLocation.course`
/// (direction of travel), NOT the compass — when the bike is stopped we keep the
/// last valid course so the map doesn't spin on the spot.
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    @Published var lat: Double = 0
    @Published var lon: Double = 0       // GCJ-02, ready for AMap / firmware
    @Published var speedKmh: Float = 0
    @Published var course: Float = 0
    @Published var compassText = "北"
    @Published var valid = false
    @Published var authorizationText = "未授权定位"

    private let manager = CLLocationManager()
    private var lastValidCourse: Float = 0
    private var lastSend: Date = .distantPast

    /// Closure invoked at most ~2 Hz with a fresh location snapshot.
    var onFix: ((Double, Double, Float, Float, Bool) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 3
        manager.activityType = .otherNavigation
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
    }

    func requestAuthorization() {
        manager.requestAlwaysAuthorization()
    }

    func start() { manager.startUpdatingLocation() }
    func stop()  { manager.stopUpdatingLocation() }

    // MARK: - CLLocationManagerDelegate
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedAlways: authorizationText = "始终允许（支持锁屏巡航）"
        case .authorizedWhenInUse: authorizationText = "仅使用期间（锁屏会暂停）"
        case .denied, .restricted: authorizationText = "定位被拒绝"
        default: authorizationText = "等待授权"
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        // Reject old or inaccurate fixes.
        guard l.horizontalAccuracy >= 0 && l.horizontalAccuracy < 100,
              l.timestamp.timeIntervalSinceNow > -5 else { return }

        let gcj = Geo.wgsToGcj(lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        lat = gcj.lat
        lon = gcj.lon
        valid = true

        let kmh = Float(max(0, l.speed) * 3.6)
        speedKmh = kmh

        // Only trust course while actually moving. IDF firmware applies the same
        // rule (speed > 0.3 m/s) and interpolates across 0/360 wrap.
        if l.course >= 0 && l.speed > 0.3 {
            lastValidCourse = Float(l.course)
        }
        course = lastValidCourse
        compassText = Geo.compass(course)

        let now = Date()
        if now.timeIntervalSince(lastSend) >= 0.5 {
            lastSend = now
            onFix?(gcj.lat, gcj.lon, kmh, course, true)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        authorizationText = "定位失败: \(error.localizedDescription)"
    }
}
