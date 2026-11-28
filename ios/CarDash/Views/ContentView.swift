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
        // Pairing uses the iOS system dialog (the round screen shows the 6-digit
        // code, DISPLAY_ONLY — identical to MotoNav). No in-app sheet.
        .onChange(of: ble.isReady) { ready in
            if ready { cruise.onLinkReady() }
        }
        .onChange(of: ble.verified) { v in
            if v { cruise.onLinkReady() }
        }
    }
}
