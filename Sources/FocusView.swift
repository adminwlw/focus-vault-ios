import SwiftUI

struct FocusView: View {
    @EnvironmentObject private var store: FocusTimerStore
    @EnvironmentObject private var authStore: VaultAuthStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vertical
    @State private var showReminders = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var taskName = L("计时")
    @State private var durationInput = String(FocusTimerState.defaultMinutes)
    @State private var confirmedMinutes = FocusTimerState.defaultMinutes
    @AppStorage("vault-entry-practice-needed") private var entryPractice = false
    @State private var practiceError = false
    @State private var dialDraft = false
    @FocusState private var focusedField: Field?
    @ScaledMetric(relativeTo: .largeTitle) private var timerTextSize: CGFloat = 74
    let onVaultUnlocked: () -> Void

    private enum Field: Hashable {
        case duration
        case taskName
    }

    private var isEditable: Bool {
        store.state.phase == .idle || store.state.phase == .finished
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { area in
                    timerContent(area.size)
                }
                if isEditable || focusedField != .duration {
                    primaryControls
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 22).padding(.vertical, vertical == .compact ? 5 : 10)
                        .padding(.bottom, keyboardToolbarClearance)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
            }
            .background(Sky.wash.ignoresSafeArea())
            .toolbarBackground(.hidden, for: .navigationBar)
            .navigationTitle(L("计时器"))
            .navigationBarTitleDisplayMode(.inline)
            .alert(L("计时结束提醒"), isPresented: $showReminders) {
                Button(store.remindersEnabled ? L("关闭提醒") : L("开启提醒")) { store.remindersEnabled.toggle() }
                Button(L("取消"), role: .cancel) {}
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { focusedField = nil; showReminders = true } label: {
                        SkySymbol(icon: store.remindersEnabled ? "bell.fill" : "bell")
                    }.accessibilityLabel(L("计时结束提醒"))
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedField == .duration {
                        Button(L("确认")) { submitInput(start: false) }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("timer-confirm-input")
                        Spacer()
                        Button(L("完成")) { finishDurationInput() }
                    } else {
                        Button(L("完成")) { cancelInput() }
                        Spacer()
                    }
                }
            }
            .alert(L("快捷认证"), isPresented: Binding(
                get: { authStore.biometricError != nil },
                set: { if !$0 { authStore.biometricError = nil } }
            )) {
                Button(L("好"), role: .cancel) { authStore.biometricError = nil }
            } message: {
                Text(authStore.biometricError ?? "")
            }
            .onAppear {
                taskName = ["专注任务", "计时", "計時", "Timer"].contains(store.state.taskName) ? L("计时") : store.state.taskName
                resetDuration()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .background { resetDuration() }
            }
            .onDisappear { cancelInput() }
            .onChange(of: store.state.phase) { phase in
                if phase != .paused { resetDuration() }
            }
            .onChange(of: focusedField) { field in
                dialDraft = false
                durationInput = field == .duration ? "" : String(confirmedMinutes)
            }
        }
    }

    // On iOS 26 the floating keyboard actions can overlap the bottom of the Start button.
    private var keyboardToolbarClearance: CGFloat {
        if #available(iOS 26, *), focusedField == .duration, vertical != .compact { return 32 }
        return 0
    }

    @ViewBuilder
    private func timerContent(_ size: CGSize) -> some View {
        let editing = focusedField == .duration
        let landscape = vertical == .compact && !editing && !entryPractice
        let showOptions = size.height >= 146 && !entryPractice && focusedField != .taskName
        let spacing: CGFloat = size.height < 330 ? 10 : 20
        let reserved: CGFloat = 44 + spacing + (showOptions ? 50 + spacing : 0) + 18
        let side = min(308, size.width - 44, size.height - reserved)
        let layout = landscape ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: spacing))
        layout {
            if entryPractice {
                if size.height >= 116 {
                    // Keep the input reachable when the keyboard or a longer translation needs room.
                    ViewThatFits(in: .vertical) {
                        if !editing && focusedField == nil && size.height >= 440 && !dynamicTypeSize.isAccessibilitySize {
                            VStack(spacing: spacing) {
                                timerDial(side: min(248, size.height - 250))
                                practiceHint
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                        practiceHint.fixedSize(horizontal: false, vertical: true)
                        if editing {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("请在时长框输入刚设置的完整口令，再点键盘“确认”。"))
                                Button(L("暂不练习")) { entryPractice = false }
                            }
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("entry-practice-hint")
                        }
                        ScrollView { practiceHint }
                    }
                    .frame(maxHeight: size.height - spacing - 48)
                }
            } else if landscape {
                timerDial(side: max(120, min(226, size.height - 16, size.width * 0.36)))
            } else if focusedField == .taskName || (!editing && side >= 178) {
                timerDial(side: max(178, side))
            } else if side >= 100 {
                compactDial.frame(height: min(124, side))
            }
            VStack(spacing: spacing) {
                HStack(spacing: 6) {
                    Text(L("计时时长")).font(.headline).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
                    Spacer(minLength: 0)
                    if isEditable && focusedField == nil { stepButton(-1) }
                    durationField
                    if isEditable && focusedField == nil { stepButton(1) }
                }
                .frame(minHeight: 44)
                if showOptions {
                    if isEditable {
                        quickDurations
                    } else {
                        VStack(spacing: 7) {
                            ProgressView(value: min(1.0, max(0, store.progress)))
                            HStack {
                                Text(phaseLabel)
                                Spacer()
                                Text(L("已用 %@", String(describing: formattedTime(max(0, store.state.plannedSeconds - store.remainingSeconds)))))
                            }.font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(maxWidth: 460)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 20)
        .frame(width: size.width, height: size.height)
    }

    private var shownMinutes: Int {
        FocusTimerState.minutes(from: durationInput) ?? confirmedMinutes
    }

    private func chooseOnDial(_ value: Int) {
        guard isEditable, focusedField == nil else { return }
        let minutes = min(FocusTimerState.maximumMinutes, max(1, value))
        guard !dialDraft || minutes != shownMinutes else { return }
        dialDraft = true
        durationInput = String(minutes)
    }

    private func stepButton(_ step: Int) -> some View {
        Button {
            let previous = shownMinutes
            chooseOnDial(previous + step)
            if shownMinutes != previous { TimerHaptics.play(.select) }
        } label: {
            Image(systemName: step < 0 ? "minus" : "plus")
                .font(.headline)
                .frame(width: 34, height: 34)
                .background(Sky.blue.opacity(0.09), in: Circle())
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .disabled(!(1...FocusTimerState.maximumMinutes).contains(shownMinutes + step))
        .accessibilityLabel(step < 0 ? L("减少一分钟") : L("增加一分钟"))
    }

    private var practiceHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("练习进入私人空间")).font(.headline)
            Text(practiceError ? L("请在时长框输入刚设置的完整口令，再点键盘“确认”。") : L("点计时时长，输入刚设置的口令，再点键盘“确认”。平时输入普通分钟数即可计时。"))
                .font(.subheadline)
            Button(L("暂不练习")) { entryPractice = false }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("entry-practice-hint")
    }

    private func resetDuration() {
        confirmedMinutes = store.state.displayMinutes
        cancelInput()
    }

    private func cancelInput() {
        dialDraft = false
        durationInput = String(confirmedMinutes)
        focusedField = nil
    }

    private var dialSeconds: Int {
        guard isEditable else { return store.remainingSeconds }
        return shownMinutes * 60
    }

    private var dialFraction: Double {
        guard isEditable else { return max(0, min(1, 1 - store.progress)) }
        let turn = MinuteDial.minutesPerTurn
        return Double((shownMinutes - 1) % turn + 1) / Double(turn)
    }

    private var compactDial: some View {
        SkyDial(fraction: dialFraction)
            .frame(width: 124, height: 124)
            .overlay {
                Text(formattedTime(dialSeconds))
                    .accessibilityIdentifier("timer-readout")
                    .font(.system(size: 28, weight: .regular, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 18)
            }
    }

    private func timerDial(side: CGFloat) -> some View {
        ZStack {
            SkyDial(fraction: dialFraction, tracking: dialDraft)
            VStack(spacing: side < 240 ? 4 : 7) {
                TextField(L("计时"), text: $taskName)
                    .multilineTextAlignment(.center)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .taskName)
                    .frame(width: min(140, max(66, side - 110)))
                    .disabled(!isEditable || entryPractice)
                    .accessibilityIdentifier("timer-name")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(formattedTime(dialSeconds))
                    .accessibilityIdentifier("timer-readout")
                    .font(.system(size: min(timerTextSize, side * 0.245), weight: .thin, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.35).lineLimit(1)
                    .accessibilityLabel(L("剩余时间 %@", String(describing: formattedTime(dialSeconds))))
                if store.state.phase == .paused || (store.state.phase == .finished && !dialDraft) {
                    Text(phaseLabel).font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        let end = (store.state.endDate ?? Date().addingTimeInterval(Double(dialSeconds)))
                            .formatted(date: dialSeconds >= 86_400 ? .numeric : .omitted, time: .shortened)
                        Image(systemName: store.remindersEnabled ? "bell" : "clock")
                        ViewThatFits(in: .horizontal) {
                            Text(L("结束时间 %@", end))
                            Text(end).accessibilityLabel(L("结束时间 %@", end))
                        }
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(.horizontal, side < 240 ? 39 : 45)
            if isEditable && focusedField == nil {
                MinuteDialTrack(diameter: side, minutes: shownMinutes, update: chooseOnDial)
            }
        }
        .frame(width: side, height: side)
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: 0.8) {
            Task {
                if await authStore.verifyBiometrics() { cancelInput(); onVaultUnlocked() }
            }
        }
        .accessibilityAction(named: Text(L("使用设备认证"))) {
            Task {
                if await authStore.verifyBiometrics() { cancelInput(); onVaultUnlocked() }
            }
        }
    }

    private var durationField: some View {
        HStack(spacing: 8) {
            TextField("", text: $durationInput)
                .accessibilityLabel(L("计时时长"))
                .multilineTextAlignment(.trailing)
                .keyboardType(.numberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focusedField, equals: .duration)
                .frame(minWidth: 48, maxWidth: focusedField == .duration ? 180 : 72)
                .onChange(of: durationInput) { newValue in
                    let digits = newValue.filter { $0 >= "0" && $0 <= "9" }
                    if digits != newValue { durationInput = digits }
                }
                .onSubmit { submitInput(start: false) }
                .accessibilityIdentifier("timer-duration")
            Text(L("分钟")).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
        }
        .font(.body.weight(.semibold)).foregroundStyle(Sky.blue)
        .contentShape(Rectangle())
        .onTapGesture { focusedField = .duration }
        .frame(maxWidth: focusedField == .duration ? 220 : 116, alignment: .trailing)
    }

    @ViewBuilder
    private var primaryControls: some View {
        if isEditable {
            Button { submitInput(start: true) } label: {
                Label(store.state.phase == .finished ? L("再次计时") : L("开始计时"), systemImage: "play.fill")
            }
            .buttonStyle(SkyAction())
            .accessibilityIdentifier("timer-start")
        } else {
            adaptiveButtonLayout {
                Button {
                    performTimerAction(store.endEarly, feedback: .stop)
                } label: { Label(L("结束"), systemImage: "stop.fill") }
                    .buttonStyle(SkyAction(primary: false))
                if store.state.phase == .running {
                    Button {
                        performTimerAction(store.pause, feedback: .pause)
                    } label: { Label(L("暂停"), systemImage: "pause.fill") }
                        .buttonStyle(SkyAction())
                } else {
                    Button {
                        performTimerAction(store.resume, feedback: .start)
                    } label: { Label(L("继续"), systemImage: "play.fill") }
                        .buttonStyle(SkyAction())
                }
            }
        }
    }

    private var quickDurations: some View {
        HStack(spacing: 8) {
            ForEach([5, 10, 25, 30], id: \.self) { minutes in
                let chosen = durationInput == String(minutes)
                Button {
                    if !chosen { TimerHaptics.play(.select) }
                    dialDraft = false
                    focusedField = nil
                    confirmedMinutes = minutes
                    durationInput = String(minutes)
                } label: {
                    Text(L("%@ 分钟", String(describing: minutes))).font(.subheadline.weight(chosen ? .semibold : .regular))
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(chosen ? Sky.blue : Color.primary)
                        .background(chosen ? Sky.blue.opacity(0.09) : Sky.soft, in: RoundedRectangle(cornerRadius: 15))
                        .overlay(RoundedRectangle(cornerRadius: 15).stroke(chosen ? Sky.blue : Color.clear))
                }.buttonStyle(.plain)
            }
        }
    }

    private var adaptiveButtonLayout: AnyLayout {
        if dynamicTypeSize.isAccessibilitySize && vertical != .compact {
            return AnyLayout(VStackLayout(alignment: .center, spacing: 10))
        }
        return AnyLayout(HStackLayout(alignment: .center, spacing: 10))
    }

    private var phaseLabel: String {
        switch store.state.phase {
        case .idle: return L("准备开始")
        case .running: return L("计时中")
        case .paused: return L("已暂停")
        case .finished: return L("本次已完成")
        }
    }

    private func formattedTime(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        if hours > 0 { return String(format: "%02d:%02d:%02d", hours, minutes, remainder) }
        return String(format: "%02d:%02d", minutes, remainder)
    }

    private func finishDurationInput() {
        defer { cancelInput() }
        guard !entryPractice, isEditable,
              let minutes = FocusTimerState.minutes(from: durationInput),
              authStore.canDisplayDuration(durationInput) else { return }
        confirmedMinutes = minutes
    }

    private func submitInput(start: Bool) {
        let input = durationInput
        // Only check fresh user input. An already confirmed duration isn't another attempt.
        let fresh = !start || focusedField == .duration || dialDraft || input != String(confirmedMinutes)
        if fresh && VaultAuthStore.isValidPasscode(input) {
            switch authStore.checkEntry(input) {
            case .unlocked:
                entryPractice = false
                cancelInput()
                onVaultUnlocked()
                return
            case .unavailable:
                // Never save a possible passcode as a timer during a lockout.
                cancelInput()
                if entryPractice { practiceError = true }
                return
            case .mismatch:
                break
            }
        }
        guard !entryPractice, isEditable, let minutes = FocusTimerState.minutes(from: input) else {
            if entryPractice { practiceError = true }
            cancelInput()
            return
        }

        confirmedMinutes = minutes
        cancelInput()
        guard start else { return }
        store.configure(taskName: taskName, seconds: minutes * 60)
        performTimerAction(store.start, feedback: .start)
    }

    private func performTimerAction(_ action: () -> Void, feedback: TimerHaptics.Action) {
        let before = store.state.phase
        action()
        if store.state.phase != before { TimerHaptics.play(feedback) }
    }
}
