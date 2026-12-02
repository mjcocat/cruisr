import SwiftUI

@main
struct NaveeAppApp: App {
    @StateObject private var vm = ScooterViewModel()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(vm)
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }
}

/// Routes between the connect screen and the connected home screen.
struct RootView: View {
    @EnvironmentObject var vm: ScooterViewModel
    var body: some View {
        NavigationStack {
            if vm.isReady {
                HomeView()
            } else {
                ConnectView()
            }
        }
    }
}
