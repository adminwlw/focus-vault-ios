import SwiftUI

struct RootView: View {
    @EnvironmentObject private var timerStore: FocusTimerStore
    @EnvironmentObject private var authStore: VaultAuthStore
    @EnvironmentObject private var vaultStore: VaultStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var showVault = false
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
        .allowsHitTesting(launchMode == .existing)
        .accessibilityHidden(launchMode != .existing)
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
        .fullScreenCover(isPresented: $showVault) {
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
        .onChange(of: authStore.isUnlocked) { unlocked in
            if unlocked { openUnlockedVault() }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active {
                authStore.recordActivation()
                if launchMode == nil { checkInstallation() }
                openUnlockedVault()
                timerStore.becameActive()
                Task { await timerStore.refreshNotificationStatus() }
            } else if newPhase == .background {
                timerStore.enteredBackground()
                lockForBackground()
            }
        }
    }

    private var vaultContent: some View {
        let visible = vaultStore.isLoaded && authStore.isUnlocked
        // Never tear down the presenter underneath a dismissing management or preview sheet.
        return ZStack {
            Sky.paper.ignoresSafeArea()
            VaultView(onLock: lockVault)
                .opacity(visible ? 1 : 0)
                .allowsHitTesting(visible)
                .accessibilityHidden(!visible)
            if !visible && authStore.isUnlocked { ProgressView() }
        }
        .onAppear { if visible { authStore.recordAppearance() } }
        .onChange(of: visible) { loaded in
            if loaded { authStore.recordAppearance() }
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
        // Start loading once credentials match, even while Face ID is dismissing.
        // Only the active scene may present the cover.
        if scenePhase == .active && !showVault {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { showVault = true }
        }
        guard opening == nil, !vaultStore.isLoaded else { return }
        opening = Task { @MainActor in
            do {
                try Task.checkCancellation()
                try await vaultStore.open(using: authStore.vaultKey())
                try Task.checkCancellation()
                authStore.recordReady()
                if authStore.usedBiometrics && !showVault {
                    await vaultStore.prepareFirstThumbnails()
                }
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
        guard opening != nil || showVault || authStore.isUnlocked || vaultStore.isLoaded || authStore.biometricBusy else { return }
        opening?.cancel()
        opening = nil
        showVault = false
        authStore.lock()
        vaultStore.lock()
    }
}

