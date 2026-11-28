import Foundation
import CoreLocation

/// Drives the map data channel. Styles split into four pipelines:
///   - dragon radar (11): no grid, just the GPS trail as vector polylines
///   - minimal (5): AMap bitmap -> road mask (kind 1)
///   - original / satellite (0,10): AMap bitmap -> indexed 16-colour (kind 2)
///   - everything else (1,2,3,4,6,7,8,9): AMap bitmap -> material grid (kind 0)
/// Grid frames are fetched on movement, encoded in the background and pushed
/// line-by-line through BLE; position/heading keep flowing at GPS rate.
final class MapFeeder {
    static let shared = MapFeeder()

    // GPS trail (vector channel, used by dragon-radar and as fallback).
    private var trail: [(lat: Double, lon: Double)] = []
    private let maxTrail = 24
    private var vectorSeq: UInt32 = 0
    private var lastVectorPush: Date = .distantPast

    // Raster channel state.
    private var style: Int = 0
    private var frameId: UInt32 = 0
    private var fetching = false
    private var lastFetchPos = CLLocationCoordinate2D(latitude: 0, longitude: 0)
    private var lastFetchAt: Date = .distantPast
    private let fetchMeters: Double = 220   // re-fetch when car moves this far
    private let gridSide = 160              // grid edge (<= 256 board limit)
    private let zoom = 16

    private let source = AMapStaticSource.shared

    func setStyle(_ s: Int) {
        if style != s { frameId = 0 }
        style = s
        vectorSeq = 0
        lastFetchAt = .distantPast          // force a fresh grid for the new style
    }

    // MARK: - vector trail (dragon-radar + fallback)

    func addPoint(lat: Double, lon: Double) {
        if let last = trail.last {
            let dx = (lon - last.lon) * 85000
            let dy = (lat - last.lat) * 111000
            if dx * dx + dy * dy < 4 { return }
        }
        trail.append((lat, lon))
        if trail.count > maxTrail { trail.removeFirst(trail.count - maxTrail) }
    }

    private func pushVector(carLat: Double, carLon: Double, heading: Float) {
        let now = Date()
        guard now.timeIntervalSince(lastVectorPush) >= 1.0 else { return }
        lastVectorPush = now
        guard trail.count >= 2 else { return }
        let h = -heading * Float.pi / 180
        let cosH = cos(h), sinH = sin(h)
        var pts: [String] = []
        for p in trail {
            let dx = (p.lon - carLon) * 85000.0
            let dy = (p.lat - carLat) * 111000.0
            let rx = dx * Double(cosH) - dy * Double(sinH)
            let ry = dx * Double(sinH) + dy * Double(cosH)
            pts.append("\(Int(rx * 10)):\(Int(ry * 10))")
        }
        let spec = "1|" + pts.joined(separator: ",")
        vectorSeq += 1
        BleLink.shared.sendRaw("B,\(vectorSeq)/1,\(spec)")
    }

    // MARK: - raster grid (all styles except dragon)

    private func shouldFetch(lat: Double, lon: Double) -> Bool {
        let dx = (lon - lastFetchPos.longitude) * 85000
        let dy = (lat - lastFetchPos.latitude) * 111000
        return dx * dx + dy * dy > fetchMeters * fetchMeters
    }

    /// Called every GPS fix. Decides whether to (re)fetch a grid; the fetch and
    /// encode happen off the main thread so BLE/GPS stay responsive.
    func push(carLat: Double, carLon: Double, heading: Float, force: Bool = false) {
        if style == 11 || !AmapService.shared.hasKey {
            pushVector(carLat: carLat, carLon: carLon, heading: heading)
            return
        }
        let now = Date()
        guard !fetching,
              force || (now.timeIntervalSince(lastFetchAt) > 3 && shouldFetch(lat: carLat, lon: carLon)) else {
            return
        }
        fetching = true
        lastFetchAt = now
        lastFetchPos = CLLocationCoordinate2D(latitude: carLat, longitude: carLon)

        let currentStyle = style
        let satellite = (currentStyle == 10)
        let wantTraffic = (currentStyle == 8)  // radar/route context
        source.fetch(lat: carLat, lon: carLon, zoom: zoom, side: gridSide,
                     satellite: satellite, traffic: wantTraffic) { [weak self] data, side in
            guard let self = self else { return }
            defer { self.fetching = false }
            guard let data = data, side == self.gridSide else { return }
            let px = decodeRGB(data, side: side)
            self.frameId &+= 1
            let mm = RasterEncoder.mmpp(lat: carLat, zoom: self.zoom)
            let lines: [String]
            switch currentStyle {
            case 5:
                let mask = RasterEncoder.roadMask(px, side: side)
                lines = RasterEncoder.lines(frame: self.frameId, kind: 1,
                                            indices: mask, side: side, mmpp: mm, paletteHex: nil)
            case 0, 10:
                let q = RasterEncoder.quantize16(px)
                lines = RasterEncoder.lines(frame: self.frameId, kind: 2,
                                            indices: q.indices, side: side, mmpp: mm,
                                            paletteHex: q.paletteHex)
            default:
                let mat = RasterEncoder.classify(px, side: side)
                lines = RasterEncoder.lines(frame: self.frameId, kind: 0,
                                            indices: mat, side: side, mmpp: mm, paletteHex: nil)
            }
            // Style may have changed during the async fetch — drop stale frame.
            guard currentStyle == self.style else { return }
            BleLink.shared.sendRaw(lines)
        }
    }

    func reset() {
        trail.removeAll()
        vectorSeq = 0
        frameId = 0
        lastFetchAt = .distantPast
        fetching = false
    }
}
