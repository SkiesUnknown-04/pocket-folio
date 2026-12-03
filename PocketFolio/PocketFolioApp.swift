import SwiftUI
import SwiftData
import LocalAuthentication

@main
struct PocketFolioApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(Color.pfAccent)
        }
        .modelContainer(PocketStore.container)
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Prefs.faceIDKey) private var faceIDLock = false
    @State private var unlocked = false
    @State private var tab = 0

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack { MonthScreen() }
                    .tabItem { Label("Month", systemImage: "calendar") }
                    .tag(0)
                NavigationStack { HistoryScreen() }
                    .tabItem { Label("History", systemImage: "chart.bar") }
                    .tag(1)
                NavigationStack { PlanScreen() }
                    .tabItem { Label("Plan", systemImage: "slider.horizontal.3") }
                    .tag(2)
                NavigationStack { SettingsScreen() }
                    .tabItem { Label("Settings", systemImage: "gearshape") }
                    .tag(3)
            }

            if faceIDLock && !unlocked {
                LockScreen(unlock: authenticate)
            } else if scenePhase != .active {
                PrivacyCover()
            }
        }
        .onAppear {
            Budget.seedIfNeeded(context)
            Budget.convertOldKinds(context)
            Budget.ensureCurrentMonth(context)
            // Payday and "still want it?" reminders need permission once.
            if UserDefaults.standard.bool(forKey: Prefs.bankAlertsKey) {
                RenewalReminders.requestPermission { _ in }
            }
            if faceIDLock { authenticate() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                unlocked = false
            } else if phase == .active {
                Budget.ensureCurrentMonth(context)
                if faceIDLock && !unlocked { authenticate() }
            }
        }
        .onChange(of: faceIDLock) { _, isOn in
            // Turning the lock on from Settings shouldn't lock you out straight away.
            if isOn { unlocked = true }
        }
    }

    private func authenticate() {
        let auth = LAContext()
        var error: NSError?
        guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            unlocked = true
            return
        }
        auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock Pocket Folio") { success, _ in
            DispatchQueue.main.async {
                if success { unlocked = true }
            }
        }
    }
}

struct LockScreen: View {
    let unlock: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 40))
                .foregroundStyle(Color.pfAccent)
            Text("Pocket Folio is locked")
                .font(.title3.weight(.semibold))
            Button(action: unlock) {
                Text("Unlock").frame(minWidth: 160, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

/// Hides the budget in the app switcher.
struct PrivacyCover: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield")
                .font(.system(size: 40))
                .foregroundStyle(Color.pfAccent)
            Text("Pocket Folio").font(.title3.weight(.semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}
