import SwiftUI

struct RootView: View {
    @EnvironmentObject private var timerStore: FocusTimerStore
    @EnvironmentObject private var authStore: VaultAuthStore
    @EnvironmentObject private var vaultStore: VaultStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var showVault = false
    @State private var launchMode: VaultLaunchMode?
    @State private var startupError: String?
    @State private var vaultError: String?

    var body: some View {
        Group {
            if let mode = launchMode {
                if mode == .existing {
                    publicTabs
                } else {
                    VaultSetupView(mode: mode) {
                        authStore.lock()
                        vaultStore.lock()
                        UserDefaults.standard.set(true, forKey: "vault-entry-practice-needed")
                        launchMode = .existing
                    }
                    .privacySensitive()
                }
            } else if let startupError {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(Sky.blue)
                    Text("暂时无法确认本机数据").font(.title2.bold())
                    Text(startupError).font(.body).foregroundStyle(.secondary)
                    Button("重新检查", action: checkInstallation).buttonStyle(SkyAction())
                }
                .multilineTextAlignment(.center).padding(24)
                .accessibilityIdentifier("vault-startup-unavailable")
            } else {
                ProgressView()
            }
        }
        .background(PrivacyScreen().frame(width: 0, height: 0))
        .onAppear { if launchMode == nil { checkInstallation() } }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                if launchMode == nil { checkInstallation() }
                timerStore.refresh()
                Task { await timerStore.refreshNotificationStatus() }
            } else if newPhase == .background {
                UserDefaults.standard.set(false, forKey: "vault-entry-practice-needed")
                lockVault()
            }
        }
    }

    private func checkInstallation() {
        do {
            launchMode = try authStore.launchMode()
            startupError = nil
        } catch {
            startupError = error.localizedDescription
        }
    }

    private var publicTabs: some View {
        TabView {
            FocusView {
                openUnlockedVault()
            }
            .tabItem { Label("计时", systemImage: "timer") }

            StopwatchView()
            .tabItem { Label("秒表", systemImage: "stopwatch") }

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
        .fullScreenCover(isPresented: $showVault, onDismiss: lockVault) {
            VaultView(onLock: lockVault)
                .privacySensitive()
        }
        .alert("无法打开私人空间", isPresented: Binding(
            get: { vaultError != nil },
            set: { if !$0 { vaultError = nil } }
        )) {
            Button("好", role: .cancel) { vaultError = nil }
        } message: {
            Text(vaultError ?? "未知错误")
        }
    }

    private func openUnlockedVault() {
        guard authStore.isUnlocked else { return }
        do {
            try vaultStore.unlock(using: authStore.vaultKey())
            #if DEBUG
            try UITestFixtures.seedMedia(in: vaultStore)
            #endif
            showVault = true
        } catch {
            authStore.lock()
            vaultStore.lock()
            vaultError = error.localizedDescription
        }
    }

    private func lockVault() {
        showVault = false
        authStore.lock()
        vaultStore.lock()
    }
}

