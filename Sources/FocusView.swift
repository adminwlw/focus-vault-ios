import SwiftUI

struct FocusView: View {
    @EnvironmentObject private var store: FocusTimerStore
    @EnvironmentObject private var authStore: VaultAuthStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vertical
    @State private var showReminders = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var taskName = "计时"
    @State private var durationInput = String(FocusTimerState.defaultMinutes)
    @State private var confirmedMinutes = FocusTimerState.defaultMinutes
    @AppStorage("vault-entry-practice-needed") private var entryPractice = false
    @State private var practiceError = false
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
            ScrollView {
                VStack(spacing: focusedField == .duration ? 14 : 22) {
                    if entryPractice {
                        practiceHint
                    } else if focusedField != .duration {
                        timerDial
                    } else if vertical != .compact && !dynamicTypeSize.isAccessibilitySize {
                        compactDial
                    }
                    HStack {
                        Text("计时时长").font(.headline)
                        Spacer(minLength: 4)
                        durationField
                    }
                    .padding(.horizontal, 6)
                    .frame(minHeight: 44)
                    if isEditable {
                        quickDurations
                    } else {
                        VStack(spacing: 7) {
                            ProgressView(value: min(1.0, max(0, store.progress)))
                            HStack {
                                Text(phaseLabel)
                                Spacer()
                                Text("已用 \(formattedTime(max(0, store.state.plannedSeconds - store.remainingSeconds)))")
                            }.font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    if !isEditable { primaryControls.padding(.top, 8) }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 22).padding(.vertical, 18)
                .frame(maxWidth: .infinity)
            }
            .background(Sky.wash.ignoresSafeArea())
            .toolbarBackground(.hidden, for: .navigationBar)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isEditable {
                    primaryControls
                        .frame(maxWidth: 480)
                        .padding(.horizontal, 22).padding(.vertical, 10)
                        .frame(maxWidth: .infinity)
                        .background(.regularMaterial)
                }
            }
            .navigationTitle("计时器")
            .navigationBarTitleDisplayMode(entryPractice || focusedField == .duration ? .inline : .automatic)
            .confirmationDialog("计时结束提醒", isPresented: $showReminders, titleVisibility: .visible) {
                Button(store.remindersEnabled ? "关闭提醒" : "开启提醒") { store.remindersEnabled.toggle() }
                Button("取消", role: .cancel) {}
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showReminders = true } label: {
                        SkySymbol(icon: store.remindersEnabled ? "bell.fill" : "bell")
                    }.accessibilityLabel("计时结束提醒")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    if focusedField == .duration {
                        Button("确认") { submitInput(start: false) }
                            .fontWeight(.semibold)
                            .accessibilityIdentifier("timer-confirm-input")
                        Spacer()
                        Button("完成") { cancelInput() }
                    } else {
                        Button("完成") { cancelInput() }
                        Spacer()
                    }
                }
            }
            .onAppear {
                taskName = store.state.taskName == "专注任务" ? "计时" : store.state.taskName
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
                durationInput = field == .duration ? "" : String(confirmedMinutes)
            }
        }
    }

    private var practiceHint: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("练习进入私人空间").font(.headline)
            Text(practiceError ? "请在时长框输入刚设置的完整口令，再点键盘“确认”。" : "点计时时长，输入刚设置的口令，再点键盘“确认”。平时输入普通分钟数即可计时。")
                .font(.subheadline)
            Button("暂不练习") { entryPractice = false }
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
        durationInput = String(confirmedMinutes)
        focusedField = nil
    }

    private var dialSeconds: Int {
        guard isEditable else { return store.remainingSeconds }
        return (FocusTimerState.minutes(from: durationInput) ?? confirmedMinutes) * 60
    }

    private var dialFraction: Double {
        isEditable ? min(1, Double(dialSeconds) / 3600) : max(0, min(1, 1 - store.progress))
    }

    private var compactDial: some View {
        SkyDial(fraction: dialFraction)
            .frame(width: 124, height: 124)
            .overlay {
                Text(formattedTime(dialSeconds))
                    .font(.system(size: 28, weight: .regular, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.horizontal, 18)
            }
    }

    private var timerDial: some View {
        let side: CGFloat = vertical == .compact ? 209 : 308
        return ZStack {
            SkyDial(fraction: dialFraction)
            VStack(spacing: 7) {
                HStack(spacing: 4) {
                    TextField("计时", text: $taskName)
                        .multilineTextAlignment(.center)
                        .submitLabel(.done)
                        .focused($focusedField, equals: .taskName)
                        .frame(width: 94).disabled(!isEditable)
                        .accessibilityIdentifier("timer-name")
                    if isEditable { Image(systemName: "pencil").font(.footnote) }
                }
                .font(.subheadline).foregroundStyle(.secondary)
                Text(formattedTime(dialSeconds))
                    .font(.system(size: min(timerTextSize, 76), weight: .thin, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.35).lineLimit(1)
                    .accessibilityLabel("剩余时间 \(formattedTime(dialSeconds))")
                if store.state.phase == .paused || store.state.phase == .finished {
                    Text(phaseLabel).font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: store.remindersEnabled ? "bell" : "clock")
                        Text((store.state.endDate ?? Date().addingTimeInterval(Double(dialSeconds))).formatted(date: .omitted, time: .shortened) + " 结束")
                    }.font(.footnote).foregroundStyle(.secondary)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .lineLimit(1).minimumScaleFactor(0.65)
            .padding(.horizontal, side < 240 ? 39 : 45)
        }
        .frame(maxWidth: side).aspectRatio(1, contentMode: .fit)
        .contentShape(Circle())
        .onLongPressGesture(minimumDuration: 0.8) {
            Task {
                if await authStore.verifyBiometrics() { cancelInput(); onVaultUnlocked() }
            }
        }
        .accessibilityAction(named: Text("使用设备认证")) {
            Task {
                if await authStore.verifyBiometrics() { cancelInput(); onVaultUnlocked() }
            }
        }
    }

    private var durationField: some View {
        HStack(spacing: 8) {
            TextField("分钟", text: $durationInput)
                .multilineTextAlignment(.trailing)
                .keyboardType(.numberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($focusedField, equals: .duration)
                .frame(minWidth: 92, maxWidth: 180)
                .onChange(of: durationInput) { newValue in
                    let digits = newValue.filter { $0 >= "0" && $0 <= "9" }
                    if digits != newValue { durationInput = digits }
                }
                .onSubmit { submitInput(start: false) }
                .accessibilityIdentifier("timer-duration")
            Text("分钟")
            Image(systemName: "pencil").font(.footnote)
        }
        .font(.body.weight(.semibold)).foregroundStyle(Sky.blue)
        .contentShape(Rectangle())
        .onTapGesture { focusedField = .duration }
        .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 220, alignment: .trailing)
    }

    @ViewBuilder
    private var primaryControls: some View {
        if isEditable {
            Button { submitInput(start: true) } label: {
                Label(store.state.phase == .finished ? "再次计时" : "开始计时", systemImage: "play.fill")
            }
            .buttonStyle(SkyAction())
            .accessibilityIdentifier("timer-start")
        } else {
            adaptiveButtonLayout {
                Button { store.endEarly() } label: { Label("结束", systemImage: "stop.fill") }
                    .buttonStyle(SkyAction(primary: false))
                if store.state.phase == .running {
                    Button { store.pause() } label: { Label("暂停", systemImage: "pause.fill") }
                        .buttonStyle(SkyAction())
                } else {
                    Button { store.resume() } label: { Label("继续", systemImage: "play.fill") }
                        .buttonStyle(SkyAction())
                }
            }
        }
    }

    private var quickDurations: some View {
        adaptiveButtonLayout {
            ForEach([5, 10, 25, 30], id: \.self) { minutes in
                let chosen = durationInput == String(minutes)
                Button {
                    focusedField = nil
                    confirmedMinutes = minutes
                    durationInput = String(minutes)
                } label: {
                    Text("\(minutes) 分钟").font(.subheadline.weight(chosen ? .semibold : .regular))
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
        if dynamicTypeSize.isAccessibilitySize {
            return AnyLayout(VStackLayout(alignment: .center, spacing: 10))
        }
        return AnyLayout(HStackLayout(alignment: .center, spacing: 10))
    }

    private var phaseLabel: String {
        switch store.state.phase {
        case .idle: return "准备开始"
        case .running: return "计时中"
        case .paused: return "已暂停"
        case .finished: return "本次已完成"
        }
    }

    private func formattedTime(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remainder = seconds % 60
        if hours > 0 { return String(format: "%02d:%02d:%02d", hours, minutes, remainder) }
        return String(format: "%02d:%02d", minutes, remainder)
    }

    private func submitInput(start: Bool) {
        let input = durationInput
        if VaultAuthStore.isValidPasscode(input), authStore.verify(input, quietly: true) {
            entryPractice = false
            cancelInput()
            onVaultUnlocked()
            return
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
        store.start()
    }
}
