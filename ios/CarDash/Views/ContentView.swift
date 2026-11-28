import SwiftUI

struct ContentView: View {
    @EnvironmentObject var cruise: CruiseController
    @ObservedObject private var ble = BleLink.shared
    @ObservedObject private var loc = LocationService.shared
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { CruiseView() }
                .tabItem { Label("巡航", systemImage: "map") }
                .tag(0)
            NavigationStack { SettingsView() }
                .tabItem { Label("设置", systemImage: "gearshape") }
                .tag(1)
        }
        .sheet(isPresented: $ble.pairingRequested) {
            PairSheet()
        }
        .onChange(of: ble.isReady) { ready in
            if ready { cruise.onLinkReady() }
        }
    }
}

/// Shown when the board displays a 6-digit pairing code.
struct PairSheet: View {
    @ObservedObject private var ble = BleLink.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 20) {
            Text("圆屏配对").font(.title2.weight(.semibold))
            Text("在下方输入圆屏上显示的 6 位配对码")
                .font(.subheadline).foregroundColor(.secondary)
            TextField("6 位数字", text: $ble.pairingCodeInput)
                .keyboardType(.numberPad)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .multilineTextAlignment(.center)
                .font(.title2.monospacedDigit())
            Button("确认配对") {
                ble.submitPairingCode()
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .disabled(ble.pairingCodeInput.count != 6)
        }
        .padding(32)
    }
}
