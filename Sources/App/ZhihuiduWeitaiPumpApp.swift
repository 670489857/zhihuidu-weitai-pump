import SwiftUI

@main
struct ZhihuiduWeitaiPumpApp: App {
    @StateObject private var ble = EquilBLEManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ble)
                .tint(AppTheme.accent)
        }
    }
}
