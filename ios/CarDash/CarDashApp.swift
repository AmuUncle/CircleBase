import SwiftUI

@main
struct CarDashApp: App {
    @StateObject private var cruise = CruiseController.shared
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(cruise)
                .onAppear { cruise.start() }
        }
    }
}
