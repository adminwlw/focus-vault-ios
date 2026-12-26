import SwiftUI

enum MinuteDial {
    static let minutesPerTurn = 24 * 60
    static let tickCount = 120

    struct TickFeedback {
        private var lastPulse: TimeInterval?

        // Crossing several marks in one frame still produces a single pulse.
        mutating func consume(from old: Int, to new: Int, at time: TimeInterval) -> Bool {
            guard old != new else { return false }
            let stride = MinuteDial.minutesPerTurn / MinuteDial.tickCount
            let offset = new < old ? 1 : 0
            let crossed = (old - offset) / stride != (new - offset) / stride
            guard crossed || new == 1 || new == FocusTimerState.maximumMinutes else { return false }
            if let lastPulse, time - lastPulse < 0.08 { return false }
            lastPulse = time
            return true
        }
    }

    // Accumulate short signed arcs without rounding each touch sample.
    struct Rotation {
        private var position: CGFloat
        private var previousAngle: CGFloat?

        init(minutes: Int, start: CGPoint, diameter: CGFloat) {
            position = CGFloat(minutes)
            previousAngle = Self.angle(at: start, diameter: diameter)
        }

        private static func angle(at point: CGPoint, diameter: CGFloat) -> CGFloat? {
            let dx = point.x - diameter / 2
            let dy = point.y - diameter / 2
            guard diameter > 0, hypot(dx, dy) > diameter * 0.18 else { return nil }
            return atan2(dx, -dy)
        }

        var minutes: Int { Int(position.rounded()) }

        mutating func move(to point: CGPoint, diameter: CGFloat) {
            let angle = Self.angle(at: point, diameter: diameter)
            defer { self.previousAngle = angle }
            guard let angle, let previousAngle else { return }
            var delta = angle - previousAngle
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            let change = delta * CGFloat(minutesPerTurn) / (2 * .pi)
            // Discard overshoot so reversing at a limit responds immediately.
            position = min(CGFloat(FocusTimerState.maximumMinutes), max(1, position + change))
        }
    }
}

struct MinuteDialTrack: View {
    let diameter: CGFloat
    let minutes: Int
    let update: (Int) -> Void
    @GestureState private var dragging = false
    @State private var rotation: MinuteDial.Rotation?

    private func move(_ drag: DragGesture.Value) {
        var current = rotation ?? MinuteDial.Rotation(minutes: minutes, start: drag.startLocation, diameter: diameter)
        let old = current.minutes
        current.move(to: drag.location, diameter: diameter)
        rotation = current
        guard current.minutes != old else { return }
        TimerHaptics.dialMoved(from: old, to: current.minutes)
        update(current.minutes)
    }

    var body: some View {
        Color.clear
            .frame(width: diameter, height: diameter)
            .contentShape(Band(), eoFill: true)
            .gesture(DragGesture(minimumDistance: 2)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged(move)
                .onEnded { drag in
                    move(drag)
                    rotation = nil
                })
            .onChange(of: dragging) { active in
                if !active { rotation = nil }
            }
            .accessibilityElement()
            .accessibilityLabel(L("调节计时分钟数"))
            .accessibilityValue(L("%@ 分钟", String(describing: minutes)))
            .accessibilityIdentifier("timer-minute-dial")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: update(min(FocusTimerState.maximumMinutes, minutes + 1))
                case .decrement: update(max(1, minutes - 1))
                @unknown default: break
                }
            }
    }

    private struct Band: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.addEllipse(in: rect)
            path.addEllipse(in: rect.insetBy(dx: 44, dy: 44))
            return path
        }
    }
}
