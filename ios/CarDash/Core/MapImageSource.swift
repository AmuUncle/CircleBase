import Foundation
import UIKit

/// Fetches a north-up AMap image around the car and exposes raw RGBA pixels.
///
/// CarDash uses the AMap **static-map Web Service** (`v3/staticmap`) rather than
/// the iOS map SDK. Reasons: no binary SDK to vendor, the same Web-service key
/// the app already asks for works, and a plain bitmap is exactly what the raster
/// encoder needs. Trade-off: the static map keeps POI labels, so the material
/// classifier treats label pixels as "block" (harmless). AMap SDK screenshots
/// can hide labels; `MapImageSource` is a protocol so that path can be added
/// later without touching the encoder.
protocol MapImageSource {
    /// Returns an RGBA8 buffer of size `side*side*4`, or nil on failure.
    func fetch(lat: Double, lon: Double, zoom: Int, side: Int,
               satellite: Bool, traffic: Bool,
               completion: @escaping (Data?, Int) -> Void)
}

final class AMapStaticSource: MapImageSource {
    static let shared = AMapStaticSource()

    private var key: String {
        UserDefaults.standard.string(forKey: Config.kAmapKey) ?? ""
    }
    private let session = URLSession.shared
    private var lastError = ""

    func fetch(lat: Double, lon: Double, zoom: Int, side: Int,
               satellite: Bool, traffic: Bool,
               completion: @escaping (Data?, Int) -> Void) {
        guard !key.isEmpty else { completion(nil, 0); return }
        let z = min(17, max(1, zoom))
        let s = min(1024, max(100, side))
        var url = "https://restapi.amap.com/v3/staticmap?location=\(lon),\(lat)&zoom=\(z)&size=\(s)*\(s)&scale=1&key=\(key)"
        if satellite { url += "&maptype=satellite" }
        if traffic   { url += "&traffic=1" }
        guard let u = URL(string: url) else { completion(nil, 0); return }
        session.dataTask(with: URLRequest(url: u)) { data, response, error in
            guard let data = data, error == nil,
                  let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let img = UIImage(data: data), let cg = img.cgImage else {
                DispatchQueue.main.async { completion(nil, 0) }
                return
            }
            // Decode to a fixed RGBA8 buffer of exactly s*s pixels.
            let w = cg.width, h = cg.height
            let bytesPerRow = s * 4
            var rgba = [UInt8](repeating: 0, count: bytesPerRow * s)
            rgba.withUnsafeMutableBytes { raw in
                guard let base = raw.baseAddress else { return }
                let cs = CGColorSpaceCreateDeviceRGB()
                if let ctx = CGContext(data: base, width: s, height: s,
                                       bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                       space: cs,
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                    ctx.interpolationQuality = .high
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: s, height: s))
                }
            }
            _ = w; _ = h
            DispatchQueue.main.async { completion(Data(rgba), s) }
        }.resume()
    }
}

/// Converts the API response (RGBA bytes) into a planar 0xRRGGBB pixel array,
/// matching the encoder's expectation. North is row 0.
func decodeRGB(_ data: Data, side: Int) -> [UInt32] {
    let bytes = [UInt8](data)
    var out = [UInt32](repeating: 0, count: side * side)
    var p = 0
    for i in 0..<(side * side) {
        let r = UInt32(bytes[p]); let g = UInt32(bytes[p + 1]); let b = UInt32(bytes[p + 2])
        p += 4
        out[i] = (r << 16) | (g << 8) | b
    }
    return out
}
