import SwiftUI

@main
struct NaveeAppApp: App {
    @StateObject private var vm = ScooterViewModel()
    @StateObject private var nav = NavigationSession()
    @StateObject private var recorder = RideRecorder()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
                .onAppear { nav.attach(vm); recorder.attach(vm) }
                .tint(Theme.accent)
                .preferredColorScheme(.dark)
        }
    }
}

/// Routes between the connect screen and the connected home screen.
struct RootView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var recorder: RideRecorder
    var body: some View {
        NavigationStack {
            if vm.isReady {
                HomeView()
            } else {
                ConnectView()
            }
        }
        // Turn-by-turn lives here, above the connect/home switch, so losing Bluetooth mid-ride doesn't end it.
        .fullScreenCover(isPresented: Binding(get: { nav.isNavigating }, set: { if !$0 { nav.end() } })) {
            ActiveNavView()
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
        }
    }
}
