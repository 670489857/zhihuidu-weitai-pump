import SwiftUI

@main
struct ZhihuiduWeitaiPumpApp: App {
    @StateObject private var state = AppState()
    @StateObject private var ble = EquilBLEManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(ble)
                .preferredColorScheme(.dark)
                .tint(AppTheme.accent)
        }
    }
}
