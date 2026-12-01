import Foundation

/// PLAN-007 地图精细度策略（单一来源）。
/// 所有联动参数从 mpp（米/像素）推导：half / 固件 cruScMin / REFRESH / AHEAD / radius 下限。
/// 固件侧（RasterDecoderHalo.h）用同一套公式从地图包头自适应——App 换档无需任何协议改动。
/// 公式：half = 600 × mpp（1200px × mpp ÷ 2）；cruScMin = clamp(292 ÷ (half − 200), 0.38, 0.85)；
///       REFRESH = half − 537（half − radius(scale 0.6) − 50，与旧版 650/1200 同构）；
///       AHEAD = min(450, max(0, half − radiusMax − 180))。
enum MapDetailPolicy {
    static let presets: [(name: String, mpp: Double)] = [("清晰", 1.0), ("均衡", 1.17), ("视野", 1.33)]
    static let defaultMpp = 1.17
    static let mppRange: ClosedRange<Double> = 1.0...2.0

    static var mpp: Double {
        let v = UserDefaults.standard.double(forKey: "map_mpp")
        return v == 0 ? defaultMpp : min(mppRange.upperBound, max(mppRange.lowerBound, v))
    }
    static var mm: Int { Int((mpp * 1000).rounded()) }                 // 包头 mmPerPx 字段
    static var half: Double { 600.0 * mpp }
    static var cruScMin: Double {
        let h = half - 200.0
        guard h > 1 else { return 0.85 }
        return min(0.85, max(0.38, 292.0 / h))
    }
    static var refresh: Double { half - 537.0 }
    static var ahead: Double { min(450.0, max(0.0, half - 292.0 / 0.38 - 180.0)) }
    /// slider 当前值最近的三档序号（UI 用）
    static func presetIndex(for mpp: Double) -> Int {
        var best = 0, bestD = Double.greatestFiniteMagnitude
        for (i, p) in presets.enumerated() where abs(p.mpp - mpp) < bestD { best = i; bestD = abs(p.mpp - mpp) }
        return best
    }
}

/// Apply the requested AMap-building default once when upgrading, then preserve choices.
enum MapDefaults {
    /// Source IDs from every previous version resolve to the sole provider.
    static func source(_ defaults: UserDefaults = .standard) -> Int {
        defaults.set(3, forKey: "map_src")
        defaults.removeObject(forKey: "key_tdt")
        return 3
    }
    static let migrationKey = "amap_building_defaults_v013"
    static func buildings(_ defaults: UserDefaults = .standard) -> Bool {
        if !defaults.bool(forKey: migrationKey) {
            if let old = defaults.object(forKey: "map_src") { defaults.set(old, forKey: "map_src_before_building_default") }
            defaults.set(3, forKey: "map_src")
            defaults.set(true, forKey: "map_buildings")
            defaults.set(true, forKey: migrationKey)
        }
        return defaults.object(forKey: "map_buildings") as? Bool ?? true
    }
}
