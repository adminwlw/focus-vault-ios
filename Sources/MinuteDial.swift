import SwiftUI

enum MinuteDial {
    // One full turn is one day. Keep dragging across twelve o'clock from
    // wrapping a nearly complete day to one minute (or the reverse).
    static func minutes(at point: CGPoint, diameter: CGFloat, previous: Int?) -> Int? {
        let dx = point.x - diameter / 2
        let dy = point.y - diameter / 2
        guard diameter > 0, hypot(dx, dy) > diameter * 0.18 else { return nil }
        let angle = atan2(dx, -dy)
        let fraction = (angle < 0 ? angle + 2 * .pi : angle) / (2 * .pi)
        let limit = FocusTimerState.maximumMinutes
        let value = max(1, min(limit, Int((fraction * CGFloat(limit)).rounded())))
        if let previous {
            if previous > 3 * limit / 4 && value < limit / 4 { return limit }
            if previous < limit / 4 && value > 3 * limit / 4 { return 1 }
        }
        return value
    }
}

struct MinuteDialTrack: View {
    let diameter: CGFloat
    let minutes: Int
    let update: (Int) -> Void
    @GestureState private var previous: Int? = nil

    var body: some View {
        Color.clear
            .frame(width: diameter, height: diameter)
            .contentShape(Band(), eoFill: true)
            .gesture(DragGesture(minimumDistance: 2)
                .updating($previous) { drag, last, _ in
                    last = MinuteDial.minutes(at: drag.location, diameter: diameter, previous: last) ?? last
                }
                .onChanged { drag in
                    if let value = MinuteDial.minutes(at: drag.location, diameter: diameter, previous: previous) {
                        update(value)
                    }
                })
            .accessibilityElement()
            .accessibilityLabel("调节计时分钟数")
            .accessibilityValue("\(minutes) 分钟")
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
