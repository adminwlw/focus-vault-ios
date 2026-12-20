import SwiftUI

struct RootView: View {
    @EnvironmentObject private var timerStore: FocusTimerStore
    @EnvironmentObject private var authStore: VaultAuthStore
    @EnvironmentObject private var vaultStore: VaultStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var showVault = false
    @State private var inlineVault = false
    @State private var opening: Task<Void, Never>?
    @State private var launchMode: VaultLaunchMode?
    @State private var setupMode: VaultLaunchMode?
    @State private var startupError: String?
    @State private var vaultError: String?

    var body: some View {
        TabView {
            FocusView {
                openUnlockedVault()
            }
            .tabItem { Label(L("计时"), systemImage: "timer") }

            StopwatchView()
            .tabItem { Label(L("秒表"), systemImage: "stopwatch") }

            SettingsView()
                .tabItem { Label(L("设置"), systemImage: "gearshape") }
        }
        .allowsHitTesting(launchMode == .existing && !inlineVault)
        .accessibilityHidden(launchMode != .existing || inlineVault)
        .overlay {
            if let startupError {
                VStack(spacing: 20) {
                    Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(Sky.blue)
                    Text(L("暂时无法确认本机数据")).font(.title2.bold())
                    Text(startupError).font(.body).foregroundStyle(.secondary)
                    Button(L("重新检查"), action: checkInstallation).buttonStyle(SkyAction())
                }
                .multilineTextAlignment(.center).padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Sky.paper.ignoresSafeArea())
                .accessibilityIdentifier("vault-startup-unavailable")
            }
        }
        .sheet(item: $setupMode) { mode in
            VaultSetupView(mode: mode) {
                authStore.lock()
                vaultStore.lock()
                UserDefaults.standard.set(true, forKey: "vault-entry-practice-needed")
                launchMode = .existing
                setupMode = nil
            }
            .interactiveDismissDisabled(true)
        }
        .overlay {
            // Face ID may still be dismissing its system UI. No second UIKit presentation.
            if inlineVault {
                vaultContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Sky.paper.ignoresSafeArea())
                    .transition(.identity)
            }
        }
        .fullScreenCover(isPresented: $showVault, onDismiss: lockVault) {
            vaultContent
        }
        .alert(L("无法打开私人空间"), isPresented: Binding(
            get: { vaultError != nil },
            set: { if !$0 { vaultError = nil } }
        )) {
            Button(L("好"), role: .cancel) { vaultError = nil }
        } message: {
            Text(vaultError ?? L("未知错误"))
        }
        .background(PrivacyScreen().frame(width: 0, height: 0))
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            // Also invalidate a pending Face ID request before a cover exists.
            lockForBackground()
        }
        .onAppear {
            if launchMode == nil { checkInstallation() }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                authStore.recordActivation()
                if launchMode == nil { checkInstallation() }
                timerStore.becameActive()
                Task { await timerStore.refreshNotificationStatus() }
            } else if newPhase == .background {
                timerStore.enteredBackground()
                lockForBackground()
            }
        }
    }

    private var vaultContent: some View {
        Group {
            if vaultStore.isLoaded && authStore.isUnlocked {
                VaultView(onLock: lockVault)
                    .onAppear { authStore.recordAppearance() }
            } else {
                ZStack {
                    Sky.paper.ignoresSafeArea()
                    ProgressView()
                }
            }
        }
        .privacySensitive()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            lockForBackground()
        }
    }

    private func lockForBackground() {
        UserDefaults.standard.set(false, forKey: "vault-entry-practice-needed")
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { lockVault() }
    }

    private func checkInstallation() {
        do {
            let mode = try authStore.launchMode()
            startupError = nil
            launchMode = mode
            if mode != .existing { setupMode = mode }
        } catch {
            startupError = error.localizedDescription
        }
    }

    private func openUnlockedVault() {
        guard launchMode == .existing, authStore.isUnlocked, scenePhase != .background else { return }
        guard !showVault, !inlineVault else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            #if DEBUG && targetEnvironment(simulator)
            let inline = authStore.usedBiometrics || ProcessInfo.processInfo.arguments.contains("-ui-inline-vault")
            #else
            let inline = authStore.usedBiometrics
            #endif
            if inline { inlineVault = true }
            else { showVault = true }
        }
        opening = Task { @MainActor in
            do {
                try Task.checkCancellation()
                try await vaultStore.open(using: authStore.vaultKey())
                authStore.recordReady()
                #if DEBUG
                try UITestFixtures.seedMedia(in: vaultStore)
                #endif
            } catch {
                guard !Task.isCancelled else { return }
                lockVault()
                vaultError = error.localizedDescription
            }
        }
    }

    private func lockVault() {
        // Scene, application and dismissal callbacks can all describe one exit.
        guard showVault || inlineVault || authStore.isUnlocked || vaultStore.isLoaded || authStore.biometricBusy else { return }
        opening?.cancel()
        opening = nil
        showVault = false
        inlineVault = false
        authStore.lock()
        vaultStore.lock()
    }
}

