import SwiftUI

@main
struct ZhihuiduWeitaiPumpApp: App {
    @StateObject private var ble = EquilBLEManager()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ble)
                .preferredColorScheme(.dark)
                .tint(AppTheme.accent)
        }
    }
}
