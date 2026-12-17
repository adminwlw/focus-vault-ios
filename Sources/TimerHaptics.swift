import UIKit

// Only user actions call this. Restoring a timer, a clock tick and an alarm
// callback must never replay the feedback for a button press.
@MainActor
enum TimerHaptics {
    static let preferenceKey = "timer-interaction-haptics"
    enum Action { case start, pause, lap, stop, select }

    private static let start = UIImpactFeedbackGenerator(style: .medium)
    private static let pause = UIImpactFeedbackGenerator(style: .soft)
    private static let lap = UIImpactFeedbackGenerator(style: .light)
    private static let stop = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static var ticks = MinuteDial.TickFeedback()

    static func play(_ action: Action) {
        guard UserDefaults.standard.object(forKey: preferenceKey) as? Bool ?? true,
              UIApplication.shared.applicationState == .active else { return }

        switch action {
        case .start: start.impactOccurred()
        case .pause: pause.impactOccurred()
        case .lap: lap.impactOccurred()
        case .stop: stop.impactOccurred()
        case .select: selection.selectionChanged()
        }
    }

    static func dialMoved(from old: Int, to new: Int) {
        if ticks.consume(from: old, to: new, at: ProcessInfo.processInfo.systemUptime) {
            play(.select)
        }
    }
}
