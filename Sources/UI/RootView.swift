import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            OverviewView()
                .navigationTitle("EQUIL 科研泵")
                .navigationBarTitleDisplayMode(.inline)
        }
        .tint(AppTheme.accent)
    }
}
