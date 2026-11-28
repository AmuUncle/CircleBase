import SwiftUI

struct CruiseView: View {
    @ObservedObject private var ble = BleLink.shared
    @ObservedObject private var loc = LocationService.shared
    @EnvironmentObject var cruise: CruiseController

    var body: some View {
        VStack(spacing: 16) {
            // Header: connection + location status
            HStack {
                Label(ble.status, systemImage: ble.isReady ? "bluetooth" : "bluetooth.slash")
                    .font(.subheadline)
                    .foregroundColor(ble.isReady ? .green : .secondary)
                Spacer()
                Label(loc.valid ? "定位中" : "等待定位", systemImage: "location.fill")
                    .font(.subheadline)
                    .foregroundColor(loc.valid ? .green : .orange)
            }
            .padding(.horizontal)

            if ble.isReady {
                cruiseCard
            } else {
                ConnectView()
            }
            Spacer()
        }
        .navigationTitle("巡航")
    }

    private var cruiseCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(loc.speedKmh))")
                    .font(.system(size: 52, weight: .semibold, design: .monospaced))
                Text("km/h").font(.subheadline).foregroundColor(.secondary)
                Spacer()
                VStack(alignment: .trailing) {
                    Text("朝向 \(Int(loc.course))° \(loc.compassText)")
                    Text(loc.valid ? "GPS 已获取" : "等待定位")
                        .font(.caption).foregroundColor(.secondary)
                }
                .font(.subheadline)
            }

            Divider()

            HStack {
                Label(cruise.roadInfo.road.isEmpty ? "前方道路未知" : cruise.roadInfo.road,
                      systemImage: "road.lanes")
                Spacer()
                if cruise.roadInfo.speedLimit > 0 {
                    Text("限速 \(cruise.roadInfo.speedLimit)")
                        .font(.caption).foregroundColor(.red)
                }
            }
            .font(.subheadline)

            HStack {
                Label(trafficText(cruise.roadInfo.traffic), systemImage: "car.fill")
                Spacer()
                if cruise.roadInfo.cameraDist > 0 {
                    Label("电子眼 \(cruise.roadInfo.cameraDist)m", systemImage: "camera.fill")
                        .foregroundColor(.orange)
                }
            }
            .font(.subheadline)

            Divider()
            Text("地图风格：\(Config.styleNames[cruise.style])")
                .font(.caption).foregroundColor(.secondary)
        }
        .padding()
        .background(Color(.secondarySystemBackground))
        .cornerRadius(16)
        .padding(.horizontal)
    }

    private func trafficText(_ level: Int) -> String {
        level == 2 ? "拥堵" : (level == 1 ? "缓行" : "畅通")
    }
}
