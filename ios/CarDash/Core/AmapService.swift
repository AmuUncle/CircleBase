import Foundation

/// AMap REST data for cruise mode (no route, no navigation).
/// The key is entered by the user in Settings and stored in UserDefaults.
/// Provides: current road name (regeo), traffic status (rectangle), and speed
/// limits / cameras via the optional AMap navigation bridge if linked.
final class AmapService: ObservableObject {
    static let shared = AmapService()

    struct RoadInfo {
        var road: String = ""
        var city: String = ""
        var traffic: Int = 0          // 0 free, 1 slow, 2 jam
        var speedLimit: UInt16 = 0
        var cameraDist: UInt16 = 0
    }

    @Published var lastError: String = ""
    private var key: String { UserDefaults.standard.string(forKey: Config.kAmapKey) ?? "" }
    private var lastRoad: Date = .distantPast
    private var lastTraffic: Date = .distantPast
    private var session = URLSession.shared

    var hasKey: Bool { !key.isEmpty }

    /// Fetch current road name + city (regeo API), throttled to every 5 s.
    func fetchRoad(lat: Double, lon: Double, completion: @escaping (RoadInfo) -> Void) {
        guard hasKey else { completion(RoadInfo()); return }
        let now = Date()
        guard now.timeIntervalSince(lastRoad) >= 5 else { return }
        lastRoad = now

        let url = "https://restapi.amap.com/v3/geocode/regeo?key=\(key)&location=\(lon),\(lat)&poitype=&radius=100&extensions=base&batch=false&roadlevel=0"
        get(url) { [weak self] obj in
            var info = RoadInfo()
            guard let obj = obj,
                  let regeo = obj["regeocode"] as? [String: Any],
                  let addr = regeo["addressComponent"] as? [String: Any] else {
                completion(info); return
            }
            if let roads = addr["road"] as? [String], let first = roads.first {
                info.road = first
            } else if let road = addr["road"] as? String {
                info.road = road
            }
            info.city = (addr["city"] as? String) ?? (addr["province"] as? String) ?? ""
            if info.road.isEmpty { self?.lastError = "未识别到道路名" }
            completion(info)
        }
    }

    /// Fetch traffic status in a small rectangle around the car (traffic API).
    /// AMap returns congestion info per road; we take the worst level nearby.
    func fetchTraffic(lat: Double, lon: Double, completion: @escaping (Int) -> Void) {
        guard hasKey else { completion(0); return }
        let now = Date()
        guard now.timeIntervalSince(lastTraffic) >= 10 else { return }
        lastTraffic = now

        let d = 0.01
        let rect = "\(lon - d),\(lat - d)|\(lon + d),\(lat + d)"
        let url = "https://restapi.amap.com/v3/traffic/status/rectangle?key=\(key)&rectangle=\(rect)&level=1&extensions=all"
        get(url) { obj in
            guard let obj = obj, let list = obj["trafficinfo"] as? [String: Any],
                  let roads = list["roads"] as? [[String: Any]] else { completion(0); return }
            var worst = 0
            for r in roads {
                let status = (r["status"] as? String) ?? ""
                let lv = status == "拥堵" ? 2 : (status == "缓行" ? 1 : 0)
                worst = max(worst, lv)
            }
            completion(worst)
        }
    }

    /// Optional navigation SDK bridge: if the AMap navigation framework is linked,
    /// smart cruise callbacks provide speed-limit and electronic-eye distance.
    /// The firmware receives them via `E,<dist>,<type>` and `L,<limit>`.
    func fetchCruiseFacilities(lat: Double, lon: Double,
                               completion: @escaping (UInt16, UInt16) -> Void) {
        // REST has no public camera endpoint. When the navigation SDK is linked,
        // AMapNaviDriveManager.updateTrafficFacilities supplies limitSpeed and distance.
        // Until then, return zeros and the firmware simply hides the sign.
        completion(0, 0)
    }

    private func get(_ url: String, completion: @escaping ([String: Any]?) -> Void) {
        guard let u = URL(string: url) else { completion(nil); return }
        session.dataTask(with: URLRequest(url: u)) { data, response, error in
            guard let data = data, error == nil,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let status = (obj["status"] as? String) ?? ""
            DispatchQueue.main.async {
                if status != "1" { self.lastError = (obj["info"] as? String) ?? "API 错误" }
                completion(obj)
            }
        }.resume()
    }
}
