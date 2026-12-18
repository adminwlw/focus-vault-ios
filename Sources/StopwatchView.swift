import SwiftUI

struct StopwatchState: Codable {
    var accumulated: TimeInterval = 0
    var startedAt: Date?
    var laps: [TimeInterval] = []

    func elapsed(at date: Date) -> TimeInterval {
        accumulated + (startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }
}

@MainActor
final class StopwatchStore: ObservableObject {
    @Published private(set) var state: StopwatchState
    private let defaults: UserDefaults
    private let now: () -> Date
    private let key = "stopwatch-state-v1"

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        state = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(StopwatchState.self, from: $0) } ?? StopwatchState()
    }

    func start() {
        guard state.startedAt == nil else { return }
        state.startedAt = now()
        save()
    }

    func pause() {
        guard state.startedAt != nil else { return }
        state.accumulated = state.elapsed(at: now())
        state.startedAt = nil
        save()
    }

    func lap() {
        guard state.startedAt != nil else { return }
        state.laps.append(state.elapsed(at: now()))
        save()
    }

    func reset() {
        guard state.startedAt == nil else { return }
        state = StopwatchState()
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(state), forKey: key)
    }
}

struct StopwatchView: View {
    @StateObject private var store = StopwatchStore()
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            let compact = vertical == .compact
            let layout = compact ? AnyLayout(HStackLayout(spacing: 24)) : AnyLayout(VStackLayout(spacing: 22))
            layout {
                stopwatchFace(compact: compact)
                if !store.state.laps.isEmpty {
                    lapList
                } else if !compact {
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, compact ? 8 : 18)
            .frame(maxWidth: compact ? 900 : 560)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Sky.wash.ignoresSafeArea())
            .navigationTitle(L("秒表"))
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func stopwatchFace(compact: Bool) -> some View {
        VStack(spacing: compact ? 14 : 28) {
            TimelineView(.animation(minimumInterval: 0.05, paused: store.state.startedAt == nil)) { context in
                let elapsed = store.state.elapsed(at: context.date)
                VStack(spacing: compact ? 8 : 22) {
                    Text(formatted(elapsed))
                        .font(.system(size: compact ? 50 : 74, weight: .thin, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                        .padding(.top, compact ? 0 : 32)
                        .accessibilityIdentifier("stopwatch-time")
                    Canvas { context, size in
                        let tick = Int(elapsed.truncatingRemainder(dividingBy: 60))
                        for n in 0...60 {
                            let x = CGFloat(n) * size.width / 60
                            var p = Path()
                            p.move(to: CGPoint(x: x, y: 40))
                            p.addLine(to: CGPoint(x: x, y: n == tick ? 0 : (n % 5 == 0 ? 18 : 29)))
                            context.stroke(p, with: .color(n <= tick ? Sky.blue : Color.secondary.opacity(0.4)), lineWidth: n == tick ? 3 : 1.3)
                        }
                    }.frame(height: 42).padding(.bottom, compact ? 0 : 16)
                }
            }
            let layout = typeSize.isAccessibilitySize && !compact
                ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
            layout {
                Button(store.state.startedAt == nil ? L("复位") : L("计次")) {
                    if store.state.startedAt == nil {
                        store.reset()
                        TimerHaptics.play(.stop)
                    } else {
                        store.lap()
                        TimerHaptics.play(.lap)
                    }
                }
                .buttonStyle(SkyAction(primary: false))
                .disabled(store.state.startedAt == nil && store.state.accumulated == 0)
                .accessibilityIdentifier("stopwatch-lap-reset")
                Button(store.state.startedAt == nil ? L("开始") : L("暂停")) {
                    if store.state.startedAt == nil {
                        store.start()
                        TimerHaptics.play(.start)
                    } else {
                        store.pause()
                        TimerHaptics.play(.pause)
                    }
                }
                .buttonStyle(SkyAction())
                .accessibilityIdentifier("stopwatch-start-pause")
            }
            .controlSize(.large)
        }
        .frame(maxWidth: compact ? 400 : .infinity)
        .layoutPriority(1)
    }

    private var lapList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(store.state.laps.indices.reversed(), id: \.self) { index in
                    HStack {
                        Text(L("第 %@ 次", String(describing: index + 1)))
                        Spacer()
                        Text(formatted(store.state.laps[index] - (index > 0 ? store.state.laps[index - 1] : 0)))
                            .monospacedDigit()
                    }
                    .padding(.vertical, 14)
                    Divider()
                }
            }
        }
        .accessibilityIdentifier("stopwatch-laps")
    }

    private func formatted(_ seconds: TimeInterval) -> String {
        let hundredths = Int(max(0, seconds) * 100)
        return String(format: "%02d:%02d.%02d", hundredths / 6000, (hundredths / 100) % 60, hundredths % 100)
    }
}
