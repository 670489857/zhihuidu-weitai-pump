import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            OverviewView()
                .tabItem { Label("概览", systemImage: "house.fill") }

            BasalView()
                .tabItem { Label("基础率", systemImage: "chart.bar.fill") }

            BolusView()
                .tabItem { Label("大剂量", systemImage: "drop.fill") }

            HistoryView()
                .tabItem { Label("记录", systemImage: "clock.fill") }

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
        }
        .background(AppTheme.background)
    }
}
