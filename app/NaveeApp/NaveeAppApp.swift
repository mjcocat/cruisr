import SwiftUI
import NaveeCore

@main
struct NaveeAppApp: App {
    @StateObject private var vm = ScooterViewModel.shared
    @StateObject private var nav = NavigationSession()
    @StateObject private var recorder = RideRecorder.shared
    @StateObject private var lock = AppLock()
    @StateObject private var charges = ChargeRecorder.shared
    @StateObject private var live = LiveActivityController()
    @StateObject private var watch = WatchBridge()
    @StateObject private var maintenance = MaintenanceStore()
    @StateObject private var cloud = CloudSync.shared
    @StateObject private var presence = PresenceService.shared
    @Environment(\.scenePhase) private var scenePhase
    init() {
        // Before any scene: Siri, Shortcuts and Control Center can launch Cruisr in the background.
        ScooterIntentRunner.register()
        // Cruisr Intelligence's sentences are built in NaveeCore from templates; translate them from our catalog.
        IntelligenceText.localize = { Bundle.main.localizedString(forKey: $0, value: $0, table: nil) }
        RideRecorder.shared.attach(ScooterViewModel.shared)
        // Also before any scene: a Bluetooth relaunch (state restoration) has no window, so charge recording and
        // the scooter link must be live from here, not from the view's onAppear.
        ChargeRecorder.shared.attach(ScooterViewModel.shared)
        ScooterViewModel.shared.resumeHeldLink()
        // Crash and freeze reports iOS kept from earlier runs (You → Crash reports).
        DiagnosticsStore.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .termsGate()          // first launch: accept the terms (Disclaimer.swift)
                .appLockOverlay()
                .environmentObject(lock)
                .onChange(of: scenePhase) { _, phase in
                    lock.scenePhaseChanged(phase)
                    if phase == .active { cloud.refresh(); vm.reloadKeyIfMissing(); vm.waitForMyScooter() }
                }
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
                .environmentObject(charges)
                .environmentObject(live)
                .environmentObject(maintenance)
                .environmentObject(cloud)
                .environmentObject(presence)
                .onAppear {
                    nav.attach(vm); recorder.attach(vm); charges.attach(vm); maintenance.attach(vm)
                    WidgetSnapshotWriter.shared.attach(vm)
                    cloud.attach(rides: recorder.store, charges: charges, maintenance: maintenance, vm: vm)
                    live.attach(vm: vm, recorder: recorder, nav: nav, charges: charges)
                    watch.attach(vm: vm, recorder: recorder, nav: nav, charges: charges)
                    presence.attach(vm)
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
    @StateObject private var router = TabRouter()
    @State private var showSplash = true
    var body: some View {
        ZStack {
            MainTabView()
                .environmentObject(router)
            // Carries on from the launch screen for a moment, then fades in place (no zoom or slide, so the
            // picture and logo never move).
            if showSplash {
                SplashView()
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
                    .zIndex(1)
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            withAnimation(.easeInOut(duration: 0.6)) { showSplash = false }
        }
        .rideLockPrompt()
        .sharedScooterPrompt()
        // Turn-by-turn lives here, above the connect/home switch, so losing Bluetooth mid-ride doesn't end it.
        .fullScreenCover(isPresented: Binding(get: { nav.isNavigating }, set: { if !$0 { nav.end() } })) {
            ActiveNavView()
                .appLockOverlay()
                .environmentObject(lock)
                .environmentObject(vm)
                .environmentObject(nav)
                .environmentObject(recorder)
                .environmentObject(recorder.store)
                .rideLockPrompt()
        }
    }
}

/// "Scooter locked — end ride?" for a ride you started by hand (one that started by itself just ends).
private struct RideLockPrompt: ViewModifier {
    @EnvironmentObject var recorder: RideRecorder
    func body(content: Content) -> some View {
        content.alert("Scooter locked", isPresented: Binding(get: { recorder.lockPrompt },
                                                            set: { if !$0 { recorder.keepRecordingAfterLock() } })) {
            Button("End ride") { recorder.finish() }
            Button("Keep recording", role: .cancel) { recorder.keepRecordingAfterLock() }
        } message: {
            Text("Your ride is still recording. If you don't answer, it ends by itself after 10 minutes locked.")
        }
    }
}

private struct AppLockOverlay: ViewModifier {
    @EnvironmentObject var lock: AppLock
    func body(content: Content) -> some View {
        content.overlay {
            if lock.locked { LockScreen() }
        }
    }
}

extension View {
    func rideLockPrompt() -> some View { modifier(RideLockPrompt()) }

    /// Cover this view with the lock screen while Cruisr is locked.
    func appLockOverlay() -> some View { modifier(AppLockOverlay()) }
}

/// The launch picture (forest path + Cruisr logo), drawn exactly as iOS draws the launch screen: centred on the
/// whole screen at its own size (440 × 956 pt), so the hand-off from the launch screen is seamless on every iPhone.
///
/// The picture is an overlay on a full-screen background rather than a ZStack child, so its 440 × 956 size never
/// feeds into layout: the splash is always exactly screen-sized, the picture is centred on the full screen (not the
/// safe area, which is taller at the top than the bottom), and the tab view underneath doesn't re-lay out and jump
/// when the splash goes away.
struct SplashView: View {
    var body: some View {
        Color(red: 0.05, green: 0.08, blue: 0.06)
            .overlay {
                Image("LaunchImage")
                    .resizable()
                    .frame(width: 440, height: 956)
            }
            .clipped()
            .ignoresSafeArea()
        .accessibilityElement()
        .accessibilityLabel("Cruisr")
    }
}
