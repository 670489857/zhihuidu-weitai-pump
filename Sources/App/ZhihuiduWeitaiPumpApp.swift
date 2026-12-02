import SwiftUI

@main
struct ZhihuiduWeitaiPumpApp: App {
    @StateObject private var ble = EquilBLEManager()
    @StateObject private var bolus = BolusStore.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(ble)
                .environmentObject(bolus)
                .tint(AppTheme.accent)
        }
    }
}
