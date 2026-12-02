import SwiftUI

struct RootView: View {
    var body: some View {
        NavigationStack {
            OverviewView()
                .navigationTitle("Equil 泵")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
