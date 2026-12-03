import SwiftUI

@main
struct NaveeAppApp: App {
    @StateObject private var vm = ScooterViewModel()
    @StateObject private var nav = NavigationSession()
    @StateObject private var recorder = RideRecorder()
    @StateObject private var lock = AppLock()
    @StateObject private var charges = ChargeRecorder()
    @StateObject private var live = LiveActivityController()
    @StateObject private var watch = WatchBridge()
    @Environment(\.scenePhase) private var scenePhase
    var body: some Scene {
        WindowGroup {
            RootView()
                .appLockOverlay()
                .environmentObject(lock)
                .onChange(of: scenePhase) { _, phase in lock.scenePhaseChanged(phase) }
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
                .environmentObject(charges)
                .environmentObject(live)
                .onAppear {
                    nav.attach(vm); recorder.attach(vm); charges.attach(vm)
                    live.attach(vm: vm, recorder: recorder, nav: nav, charges: charges)
                    watch.attach(vm: vm, recorder: recorder, nav: nav, charges: charges)
                }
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
    @EnvironmentObject var lock: AppLock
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
                .appLockOverlay()
                .environmentObject(lock)
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
        }
    }
}

private struct AppLockOverlay: ViewModifier {
    @EnvironmentObject var lock: AppLock
    func body(content: Content) -> some View {
        content.overlay {
            if lock.locked { LockScreen() } else if lock.obscured { PrivacyCover() }
        }
    }
}

extension View {
    /// Cover this view with the lock screen (or a privacy cover in the app switcher) while Cruisr is locked.
    func appLockOverlay() -> some View { modifier(AppLockOverlay()) }
}
