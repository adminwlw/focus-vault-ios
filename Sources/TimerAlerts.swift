import AlarmKit
import AppIntents
import SwiftUI
import UserNotifications

struct TimerAlertOptions: Equatable, Codable {
    var enabled = true
    var sound = true
    var vibration = true
    var continuous = true

    var useSystemAlarm: Bool { enabled && sound && continuous }
}

// Each arm gets a new identifier, including after pause/resume. A late permission
// response, notification action or App Intent must never affect a newer timer.
@MainActor
final class TimerAlerts {
    private let key = "timer-alert-ticket-v1"
    private let center = UNUserNotificationCenter.current()
    private let foreground = TimerRinger()
    private var pending: Task<Void, Never>?
    private var id: UUID? {
        didSet { UserDefaults.standard.set(id?.uuidString, forKey: key) }
    }

    init() {
        id = UserDefaults.standard.string(forKey: key).flatMap(UUID.init(uuidString:))
        center.delegate = TimerNotificationDelegate.shared
        let stop = UNNotificationAction(identifier: "stop", title: L("停止"))
        let later = UNNotificationAction(identifier: "snooze", title: L("5 分钟后提醒"))
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "timer-complete", actions: [stop, later],
                                   intentIdentifiers: [], options: [])
        ])
    }

    func matches(_ identifier: String) -> Bool { id?.uuidString == identifier }

    func cancel() {
        pending?.cancel()
        pending = nil
        foreground.stop()
        let old = id
        id = nil
        if let old { remove(old) }
        // Clean up requests made before version 0.4.3.
        center.removePendingNotificationRequests(withIdentifiers: ["focus-timer"])
        center.removeDeliveredNotifications(withIdentifiers: ["focus-timer"])
    }

    private func remove(_ ticket: UUID) {
        if #available(iOS 26.0, *), AlarmManager.shared.authorizationState == .authorized {
            try? AlarmManager.shared.cancel(id: ticket)
        }
        center.removePendingNotificationRequests(withIdentifiers: [ticket.uuidString])
        center.removeDeliveredNotifications(withIdentifiers: [ticket.uuidString])
    }

    func arm(at deadline: Date, options: TimerAlertOptions, requestPermission: Bool = true) {
        cancel()
        guard options.enabled else { return }
        let ticket = UUID()
        id = ticket
        pending = Task { [weak self] in
            guard let self else { return }
            let background = UIApplication.shared.beginBackgroundTask(withName: "Schedule timer reminder") { [weak self] in
                Task { @MainActor in
                    if self?.id == ticket { self?.pending?.cancel() }
                }
            }
            defer {
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
            await self.schedule(ticket, at: deadline, options: options, requestPermission: requestPermission)
        }
    }

    private func schedule(_ ticket: UUID, at deadline: Date, options: TimerAlertOptions,
                          requestPermission: Bool) async {
        guard id == ticket, !Task.isCancelled else { return }
        if #available(iOS 26.0, *), options.useSystemAlarm {
            let manager = AlarmManager.shared
            if manager.authorizationState == .notDetermined && requestPermission {
                _ = try? await manager.requestAuthorization()
            }
            guard id == ticket, !Task.isCancelled else { return }
            if manager.authorizationState == .authorized {
                do {
                    // Reserve the first instant for the foreground player. If iOS suspended
                    // the app, the fixed system alarm remains armed independently.
                    let fire = max(deadline.addingTimeInterval(1.5), Date().addingTimeInterval(1))
                    try await SystemTimerAlarm.schedule(ticket, at: fire)
                    if id != ticket || Task.isCancelled { remove(ticket) }
                    else { await FocusTimerStore.shared.refreshNotificationStatus() }
                    return
                } catch {
                    guard id == ticket, !Task.isCancelled else { return }
                    FocusTimerStore.shared.alarmFallback = true
                }
            }
        }

        if #available(iOS 26.0, *), options.useSystemAlarm {
            FocusTimerStore.shared.alarmFallback = true
        }
        let status = await center.notificationSettings()
        guard id == ticket, !Task.isCancelled else { return }
        if status.authorizationStatus == .notDetermined && requestPermission {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let settings = await center.notificationSettings()
        guard id == ticket, !Task.isCancelled else { return }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            FocusTimerStore.shared.deliveryUnavailable()
            return
        }
        let content = UNMutableNotificationContent()
        content.title = L("计时结束")
        content.categoryIdentifier = "timer-complete"
        if options.sound { content.sound = UNNotificationSound(named: .init(rawValue: "TimerAlert.wav")) }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow),
                                                        repeats: false)
        do {
            try await center.add(UNNotificationRequest(identifier: ticket.uuidString, content: content, trigger: trigger))
            if id != ticket || Task.isCancelled { remove(ticket) }
            else { await FocusTimerStore.shared.refreshNotificationStatus() }
        } catch {
            if id == ticket { FocusTimerStore.shared.deliveryUnavailable() }
        }
    }

    func show(options: TimerAlertOptions) {
        guard options.enabled, !foreground.isRinging else { return }
        guard UIApplication.shared.connectedScenes.contains(where: { $0.activationState == .foregroundActive }) else { return }
        cancel()
        foreground.start(options: options)
    }

    func background(options: TimerAlertOptions) {
        guard foreground.isRinging else { return }
        // Hand an already sounding timer to the OS instead of keeping the process alive.
        arm(at: Date(), options: options, requestPermission: false)
    }

    func waitForScheduling() async { await pending?.value }
}

@available(iOS 26.0, *)
private struct TimerAlarmMetadata: AlarmMetadata {}

@available(iOS 26.0, *)
private enum SystemTimerAlarm {
    static func schedule(_ id: UUID, at date: Date) async throws {
        let later = AlarmButton(text: "5 分钟后提醒", textColor: .white, systemImageName: "clock.arrow.circlepath")
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: "计时结束", secondaryButton: later, secondaryButtonBehavior: .custom)
        } else {
            alert = AlarmPresentation.Alert(
                title: "计时结束",
                stopButton: AlarmButton(text: "停止", textColor: .white, systemImageName: "stop.fill"),
                secondaryButton: later, secondaryButtonBehavior: .custom)
        }
        let attributes = AlarmAttributes<TimerAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert), metadata: TimerAlarmMetadata(), tintColor: .blue)
        let configuration = AlarmManager.AlarmConfiguration<TimerAlarmMetadata>.alarm(
            schedule: .fixed(date), attributes: attributes,
            stopIntent: TimerAlarmAction(id: id, snooze: false),
            secondaryIntent: TimerAlarmAction(id: id, snooze: true))
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
}

@available(iOS 26.0, *)
struct TimerAlarmAction: LiveActivityIntent {
    static var title: LocalizedStringResource = "处理计时提醒"
    static var isDiscoverable: Bool { false }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "计时标识") var identifier: String
    @Parameter(title: "稍后提醒") var snooze: Bool

    init() {}

    init(id: UUID, snooze: Bool) {
        identifier = id.uuidString
        self.snooze = snooze
    }

    func perform() async throws -> some IntentResult {
        if snooze, let id = UUID(uuidString: identifier) {
            try? AlarmManager.shared.stop(id: id)
        }
        await FocusTimerStore.shared.handleReminder(identifier, snooze: snooze)
        return .result()
    }
}

private final class TimerNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = TimerNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let identifier = response.notification.request.identifier
        await FocusTimerStore.shared.handleReminder(identifier, snooze: response.actionIdentifier == "snooze")
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await FocusTimerStore.shared.receivedInForeground(notification.request.identifier)
        return []
    }
}
