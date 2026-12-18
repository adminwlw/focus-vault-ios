import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var timerStore: FocusTimerStore
    @Environment(\.openURL) private var openURL

    @AppStorage(TimerHaptics.preferenceKey) private var interactionHaptics = true

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    private var reminderHelp: String {
        if !timerStore.options.sound {
            return L("锁屏时仅发送无声通知。App 内振动需设备开启振动功能。")
        }
        if #available(iOS 26.0, *), timerStore.options.useSystemAlarm {
            if !timerStore.alarmFallback {
                return L("首次计时请允许闹钟。锁屏后由系统闹钟提醒，静音或专注模式下也可能响铃。锁屏响铃时长和振动由系统控制。")
            }
            return L("系统闹钟不可用，锁屏时改用最长 24 秒的通知音。请检查闹钟权限。")
        }
        return L("锁屏时使用 24 秒通知音，声音和振动遵循系统设置。")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "timer").font(.system(size: 54, weight: .light))
                            .foregroundStyle(.white).frame(width: 92, height: 92)
                            .background(LinearGradient(colors: [.cyan, .blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 24))
                            .shadow(color: Sky.blue.opacity(0.25), radius: 12, y: 8)
                        Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Time Den").font(.title2.bold())
                        Text(L("版本 %@", String(describing: versionLabel))).font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 22).frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section {
                    Toggle(L("操作触感"), isOn: $interactionHaptics)
                        .accessibilityIdentifier("timer-haptics-toggle")
                } footer: {
                    Text(L("用于计时器和秒表的按钮及表盘调节，不影响计时结束提醒。"))
                }
                Section(L("提醒")) {
                    Toggle(L("计时结束提醒"), isOn: $timerStore.remindersEnabled)
                        .accessibilityIdentifier("timer-alert-toggle")
                    if timerStore.remindersEnabled {
                        Toggle(L("响铃"), isOn: $timerStore.options.sound)
                        Toggle(L("App 内振动"), isOn: $timerStore.options.vibration)
                        Picker(L("提醒时长"), selection: $timerStore.options.continuous) {
                            Text(L("直到手动停止")).tag(true)
                            Text(L("24 秒")).tag(false)
                        }
                        LabeledContent(L("稍后提醒"), value: L("5 分钟"))
                        Text(reminderHelp).font(.footnote).foregroundStyle(.secondary)
                        if timerStore.notificationsDenied || (timerStore.alarmFallback && timerStore.options.useSystemAlarm) {
                            if timerStore.notificationsDenied {
                                Text(L("后台提醒或通知声音不可用，请在系统设置中检查权限。"))
                                    .font(.footnote).foregroundStyle(.orange)
                            }
                            Button(L("打开系统设置")) {
                                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                                openURL(url)
                            }
                        }
                    }
                }

            }.scrollContentBackground(.hidden).background(Sky.wash.ignoresSafeArea())
            .navigationTitle(L("设置"))
            .task { await timerStore.refreshNotificationStatus() }
        }
    }
}

