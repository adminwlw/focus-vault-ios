import AlarmKit
import UIKit
import Combine
import UserNotifications

@MainActor
final class FocusTimerStore: ObservableObject {
    static let shared = FocusTimerStore()
    private let alerts: TimerAlerts?
    private let stateKey = "focus-timer-state-v1"
    private let remindersKey = "focus-reminders-v2"
    private let nowProvider: () -> Date
    private var ticker: Timer?
    private var wasInBackground = false

    @Published private(set) var state = FocusTimerState()
    @Published private(set) var now: Date
    @Published private(set) var notificationsDenied = false
    @Published var alarmFallback = false
    @Published var options: TimerAlertOptions {
        didSet {
            guard oldValue != options else { return }
            UserDefaults.standard.set(try? JSONEncoder().encode(options), forKey: remindersKey)
            if !options.enabled {
                alerts?.cancel()
            } else if state.phase == .running {
                scheduleReminder()
            }
            Task { await refreshNotificationStatus() }
        }
    }
    var remindersEnabled: Bool {
        get { options.enabled }
        set { options.enabled = newValue }
    }

    init(nowProvider: @escaping () -> Date = Date.init, deliverAlerts: Bool = true) {
        self.nowProvider = nowProvider
        now = nowProvider()
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: remindersKey).flatMap {
            try? JSONDecoder().decode(TimerAlertOptions.self, from: $0)
        }
        options = saved ?? TimerAlertOptions(enabled: defaults.object(forKey: "focus-reminders-v1") as? Bool ?? true)
        alerts = deliverAlerts ? TimerAlerts() : nil
        load()
        refresh(allowAlert: false)
        updateTicker()
        if deliverAlerts {
            // A running timer from the previous version may still have the old one-shot request.
            if state.phase == .running && saved == nil && !defaults.bool(forKey: "timer-alerts-migrated") {
                scheduleReminder(requestPermission: false)
            }
            defaults.set(true, forKey: "timer-alerts-migrated")
            Task { await refreshNotificationStatus() }
        }
    }

    var remainingSeconds: Int {
        switch state.phase {
        case .running:
            guard let endDate = state.endDate else { return 0 }
            return max(0, Int(ceil(endDate.timeIntervalSince(now))))
        case .paused, .idle:
            return max(0, state.remainingWhenPaused)
        case .finished:
            return 0
        }
    }

    var progress: Double {
        guard state.plannedSeconds > 0 else { return 0 }
        return 1 - Double(remainingSeconds) / Double(state.plannedSeconds)
    }

    func configure(taskName: String, seconds: Int) {
        guard state.phase == .idle || state.phase == .finished else { return }
        state.taskName = taskName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "计时"
            : taskName.trimmingCharacters(in: .whitespacesAndNewlines)
        state.plannedSeconds = seconds
        state.remainingWhenPaused = seconds
        state.phase = .idle
        save()
    }

    func start() {
        guard state.phase == .idle || state.phase == .finished else { return }
        let timestamp = nowProvider()
        now = timestamp
        let id = UUID()
        state.startedAt = timestamp
        state.sessionID = id
        state.remainingWhenPaused = state.plannedSeconds
        state.endDate = timestamp.addingTimeInterval(TimeInterval(state.plannedSeconds))
        state.phase = .running
        save()
        scheduleReminder()
        updateTicker()
    }

    func pause() {
        guard state.phase == .running else { return }
        now = nowProvider()
        state.remainingWhenPaused = remainingSeconds
        state.endDate = nil
        state.phase = .paused
        alerts?.cancel()
        save()
        updateTicker()
    }

    func resume() {
        guard state.phase == .paused else { return }
        let timestamp = nowProvider()
        now = timestamp
        state.endDate = timestamp.addingTimeInterval(TimeInterval(state.remainingWhenPaused))
        state.phase = .running
        save()
        scheduleReminder()
        updateTicker()
    }

    func endEarly() {
        guard state.phase == .running || state.phase == .paused else { return }
        now = nowProvider()
        reset()
    }

    func reset() {
        alerts?.cancel()
        now = nowProvider()
        state.phase = .idle
        state.endDate = nil
        state.sessionID = nil
        state.remainingWhenPaused = state.plannedSeconds
        state.startedAt = nil
        save()
        updateTicker()
    }

    func refresh(allowAlert: Bool = true) {
        now = nowProvider()
        if state.phase == .running, remainingSeconds == 0 {
            state.phase = .finished
            state.endDate = nil
            state.remainingWhenPaused = 0
            state.sessionID = nil
            save()
            updateTicker()
            if allowAlert && !wasInBackground && options.enabled && alerts != nil && UIApplication.shared.applicationState == .active {
                alerts?.show(options: options)
            }
        }
    }

    private func updateTicker() {
        ticker?.invalidate()
        ticker = nil
        guard state.phase == .running else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        ticker = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func load() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: stateKey),
           let decoded = try? JSONDecoder().decode(FocusTimerState.self, from: data) {
            state = decoded
        }
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(state), forKey: stateKey)
    }

    func deliveryUnavailable() {
        notificationsDenied = true
    }

    func refreshNotificationStatus() async {
        if #available(iOS 26.0, *), options.useSystemAlarm {
            let status = AlarmManager.shared.authorizationState
            if status == .authorized && !alarmFallback {
                notificationsDenied = false
                return
            }
            if status == .denied { alarmFallback = true }
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notificationsDenied = settings.authorizationStatus == .denied
            || (options.sound && settings.authorizationStatus == .authorized && settings.soundSetting == .disabled)
    }

    private func scheduleReminder(requestPermission: Bool = true) {
        guard let alerts, let endDate = state.endDate else { return }
        alarmFallback = false
        alerts.arm(at: endDate, options: options, requestPermission: requestPermission)
    }

    func enteredBackground() {
        wasInBackground = true
        alerts?.background(options: options)
    }

    func becameActive() {
        // Returning after a system dismissal must not replay the same alert.
        refresh(allowAlert: false)
        wasInBackground = false
    }

    func receivedInForeground(_ identifier: String) {
        guard alerts?.matches(identifier) == true, options.enabled else { return }
        refresh(allowAlert: false)
        if state.phase == .finished { alerts?.show(options: options) }
    }

    func handleReminder(_ identifier: String, snooze: Bool) async {
        guard alerts?.matches(identifier) == true else { return }
        if snooze {
            snoozeAlert()
            await alerts?.waitForScheduling()
        } else {
            stopAlert()
        }
    }

    func stopAlert() {
        reset()
    }

    func snoozeAlert() {
        reset()
        configure(taskName: state.taskName, seconds: 5 * 60)
        start()
    }
}
