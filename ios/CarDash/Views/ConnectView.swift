import SwiftUI

/// AirPods-style connection card, redesigned (not copied from the reference app).
struct ConnectView: View {
    @ObservedObject private var ble = BleLink.shared

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(Color.blue.opacity(0.35), lineWidth: 3)
                    .frame(width: 180, height: 180)
                Circle().stroke(Color.blue.opacity(0.6), lineWidth: 2)
                    .frame(width: 130, height: 130)
                Circle().fill(Color.blue)
                    .frame(width: 22, height: 22)
            }
            .padding(.top, 8)

            Text(ble.status)
                .font(.headline)

            // Diagnostic: total peripherals seen in the current scan. If this
            // climbs but the list stays empty, the name filter is the issue;
            // if it stays 0, CoreBluetooth itself isn't discovering anything.
            if ble.seenCount > 0 && ble.discovered.isEmpty {
                Text("已扫到 \(ble.seenCount) 个设备，但都不是圆屏")
                    .font(.caption).foregroundColor(.orange)
            }

            if ble.discovered.isEmpty {
                Button("扫描圆屏") { ble.startScan() }
                    .buttonStyle(.borderedProminent)
            } else {
                VStack(spacing: 8) {
                    ForEach(ble.discovered, id: \.identifier) { p in
                        Button(p.name ?? Config.deviceName) {
                            ble.connect(p)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            Text("打开圆屏后会自动广播 · 需在系统弹窗输入屏幕上的 6 位配对码")
                .font(.caption).foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .padding()
    }
}
