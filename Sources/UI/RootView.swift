import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            OverviewView()
                .navigationTitle("微泰科研泵")
                .navigationBarTitleDisplayMode(.inline)
        }
        .tint(AppTheme.accent)
    }
}
