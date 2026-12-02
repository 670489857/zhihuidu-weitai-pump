import SwiftUI

struct RootView: View {
    var body: some View {
        TabView {
            NavigationStack {
                OverviewView()
                    .navigationTitle("Equil 泵")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem {
                Label("概览", systemImage: "gauge")
            }

            NavigationStack {
                BolusView()
            }
            .tabItem {
                Label("大剂量", systemImage: "drop.fill")
            }

            NavigationStack {
                HistoryView()
            }
            .tabItem {
                Label("记录", systemImage: "clock.arrow.circlepath")
            }

            NavigationStack {
                SettingsView()
            }
            .tabItem {
                Label("设置", systemImage: "gearshape.fill")
            }
        }
        .tint(AppTheme.accent)
    }
}
