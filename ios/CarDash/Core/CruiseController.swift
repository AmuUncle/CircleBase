import Foundation
import SwiftUI

/// Orchestrates location -> protocol -> BLE. Owns the periodic phone clock sync,
/// cruise states, road/traffic lookups and map push.
final class CruiseController: ObservableObject {
    static let shared = CruiseController()

    @Published var roadInfo = AmapService.RoadInfo()
    @Published var style: Int {
        didSet {
            UserDefaults.standard.set(style, forKey: Config.kStyle)
            BleLink.shared.send("M,\(style)", tag: "M,")
            MapFeeder.shared.setStyle(style)
            MapFeeder.shared.reset()
        }
    }
    @Published var roadInfoEnabled: Bool {
        didSet { UserDefaults.standard.set(roadInfoEnabled, forKey: Config.kRoadInfo) }
    }

    private var lastClock: Date = .distantPast
    private var lastRoadSend: Date = .distantPast
    private var lastTrafficSend: Date = .distantPast
    private var lastLimitSend: Date = .distantPast
    private var lastCameraSend: Date = .distantPast

    init() {
        style = UserDefaults.standard.object(forKey: Config.kStyle) as? Int ?? 3
        roadInfoEnabled = UserDefaults.standard.object(forKey: Config.kRoadInfo) as? Bool ?? true

        LocationService.shared.onFix = { [weak self] lat, lon, speed, course, valid in
            self?.onFix(lat: lat, lon: lon, speed: speed, course: course, valid: valid)
        }
    }

    func start() {
        LocationService.shared.requestAuthorization()
        LocationService.shared.start()
    }

    private func onFix(lat: Double, lon: Double, speed: Float, course: Float, valid: Bool) {
        let ble = BleLink.shared
        guard ble.isReady else { return }

        // GPS valid flag + position. Coordinates are already GCJ-02.
        ble.send("F,\(valid ? 1 : 0)", tag: "F,")
        ble.send(String(format: "P,%.6f,%.6f", lat, lon), tag: "P,")

        // Speed + heading. The board ignores heading when GPS speed was ~0.
        ble.send(String(format: "V,%.0f", speed), tag: "V,")
        if speed > 0.3 {
            ble.send(String(format: "H,%.0f", course), tag: "H,")
        }

        // Trail -> vector map frame.
        MapFeeder.shared.addPoint(lat: lat, lon: lon)
        MapFeeder.shared.push(carLat: lat, carLon: lon, heading: course)

        // Clock sync every 10 minutes (and once on connect via resendAll state).
        let now = Date()
        if now.timeIntervalSince(lastClock) > 600 {
            lastClock = now
            let epoch = Int64(now.timeIntervalSince1970)
            let tz = Int32(TimeZone.current.secondsFromGMT() / 60)
            ble.send("T,\(epoch),\(tz)", tag: "T,")
        }

        guard roadInfoEnabled else { return }
        AmapService.shared.fetchRoad(lat: lat, lon: lon) { [weak self] info in
            guard let self = self else { return }
            self.roadInfo = info
            if !info.road.isEmpty, now.timeIntervalSince(self.lastRoadSend) > 3 {
                self.lastRoadSend = now
                ble.send("D,\(info.road)", tag: "D,")
            }
        }
        AmapService.shared.fetchTraffic(lat: lat, lon: lon) { [weak self] level in
            guard let self = self else { return }
            if now.timeIntervalSince(self.lastTrafficSend) > 10 {
                self.lastTrafficSend = now
                ble.send("J,\(level)", tag: "J,")
            }
        }
    }

    /// Called when BLE becomes ready: push style + all cached states.
    func onLinkReady() {
        BleLink.shared.send("M,\(style)", tag: "M,")
        BleLink.shared.resendAll()
    }
}
