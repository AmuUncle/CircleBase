import Foundation
import CoreLocation

/// WGS-84 (iPhone GPS) -> GCJ-02 (AMap) conversion.
/// The firmware receives GCJ-02 coordinates so the car marker matches the map.
enum Geo {
    private static let a = 6378245.0
    private static let ee = 0.00669342162296594323
    private static let pi = Double.pi

    private static func outOfChina(_ lat: Double, _ lon: Double) -> Bool {
        return lon < 72.004 || lon > 137.8347 || lat < 0.8293 || lat > 55.8271
    }
    private static func transformLat(_ x: Double, _ y: Double) -> Double {
        var ret = -100.0 + 2.0*x + 3.0*y + 0.2*y*y + 0.1*x*y + 0.2*sqrt(abs(x))
        ret += (20.0*sin(6.0*x*pi) + 20.0*sin(2.0*x*pi)) * 2.0 / 3.0
        ret += (20.0*sin(y*pi) + 40.0*sin(y/3.0*pi)) * 2.0 / 3.0
        ret += (160.0*sin(y/12.0*pi) + 320*sin(y*pi/30.0)) * 2.0 / 3.0
        return ret
    }
    private static func transformLon(_ x: Double, _ y: Double) -> Double {
        var ret = 300.0 + x + 2.0*y + 0.1*x*x + 0.1*x*y + 0.1*sqrt(abs(x))
        ret += (20.0*sin(6.0*x*pi) + 20.0*sin(2.0*x*pi)) * 2.0 / 3.0
        ret += (20.0*sin(x*pi) + 40.0*sin(x/3.0*pi)) * 2.0 / 3.0
        ret += (150.0*sin(x/12.0*pi) + 300.0*sin(x/30.0*pi)) * 2.0 / 3.0
        return ret
    }

    static func wgsToGcj(lat: Double, lon: Double) -> (lat: Double, lon: Double) {
        if outOfChina(lat, lon) { return (lat, lon) }
        var dLat = transformLat(lon - 105.0, lat - 35.0)
        var dLon = transformLon(lon - 105.0, lat - 35.0)
        let radLat = lat / 180.0 * pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * pi)
        dLon = (dLon * 180.0) / (a / sqrtMagic * cos(radLat) * pi)
        return (lat + dLat, lon + dLon)
    }

    /// 8 compass directions from a course in degrees.
    static func compass(_ deg: Float) -> String {
        let names = ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
        let i = Int(((deg.truncatingRemainder(dividingBy: 360) + 360)
                     .truncatingRemainder(dividingBy: 360) + 22.5) / 45) % 8
        return names[i]
    }
}
