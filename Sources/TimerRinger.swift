import AVFoundation
import AudioToolbox
import SwiftUI
import UIKit

@MainActor
final class TimerRinger: NSObject {
    private var player: AVAudioPlayer?
    private var pulse: Task<Void, Never>?
    private var window: UIWindow?
    private weak var previousWindow: UIWindow?
    private var previousIdleSetting = false
    private var usesAudio = false
    private var interrupted = false
    var isRinging: Bool { window != nil }

    func start(options: TimerAlertOptions) {
        guard !isRinging, let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
        else { return }

        // A separate app window keeps Stop reachable even over a preview, picker or sheet.
        previousWindow = scene.windows.first { $0.isKeyWindow }
        let panel = UIWindow(windowScene: scene)
        panel.windowLevel = .normal + 1
        panel.rootViewController = UIHostingController(rootView: TimerFinishedView())
        window = panel
        previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        panel.makeKeyAndVisible()
        usesAudio = options.sound
        if usesAudio {
            NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)),
                                                   name: AVAudioSession.interruptionNotification, object: nil)
            play()
        }

        pulse = Task { [weak self] in
            let deadline = Date().addingTimeInterval(24)
            while !Task.isCancelled {
                if !options.continuous && Date() >= deadline {
                    FocusTimerStore.shared.stopAlert()
                    return
                }
                if options.vibration && UIApplication.shared.applicationState == .active {
                    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                }
                if let self, self.usesAudio && !self.interrupted && self.player?.isPlaying != true {
                    self.play()
                }
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
            }
        }
    }

    private func play() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.duckOthers])
            try session.setActive(true)
            if player == nil, let url = Bundle.main.url(forResource: "TimerAlert", withExtension: "wav") {
                player = try AVAudioPlayer(contentsOf: url)
                player?.numberOfLoops = -1
            }
            if player?.play() == true { return }
        } catch { player = nil }
        // Retry on the next pulse if another audio session temporarily owns the output.
    }

    @objc private func audioInterrupted(_ notification: Notification) {
        guard let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isRinging else { return }
            self.interrupted = type == AVAudioSession.InterruptionType.began.rawValue
            if !self.interrupted { self.play() }
        }
    }

    func stop() {
        guard let window else { return }
        pulse?.cancel()
        pulse = nil
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        player?.stop()
        player = nil
        if usesAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        interrupted = false
        usesAudio = false
        UIApplication.shared.isIdleTimerDisabled = previousIdleSetting
        window.isHidden = true
        self.window = nil
        previousWindow?.makeKey()
        previousWindow = nil
    }
}

private struct TimerFinishedView: View {
    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 6)
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 42)).foregroundStyle(Sky.blue)
                .frame(width: 88, height: 88)
                .background(Sky.blue.opacity(0.1), in: Circle())
                .accessibilityHidden(true)
            Text("00:00")
                .font(.system(size: 78, weight: .thin, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.45)
            Text(L("计时结束")).font(.title2.weight(.semibold))
            Spacer(minLength: 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button { FocusTimerStore.shared.stopAlert() } label: {
                    Label(L("停止"), systemImage: "stop.fill")
                }
                .buttonStyle(SkyAction())
                .accessibilityIdentifier("timer-alert-stop")
                Button(L("5 分钟后提醒")) { FocusTimerStore.shared.snoozeAlert() }
                    .buttonStyle(SkyAction(primary: false))
                    .accessibilityIdentifier("timer-alert-snooze")
            }
            .frame(maxWidth: 460).padding(.bottom, 16)
        }
        .padding(.horizontal, 24)
        .background(Sky.wash.ignoresSafeArea())
        .background(Sky.paper.ignoresSafeArea())
    }
}
