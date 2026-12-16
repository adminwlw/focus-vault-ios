import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var timerStore: FocusTimerStore
    @Environment(\.openURL) private var openURL

    private var versionLabel: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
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
                        Text("计时器").font(.title2.bold())
                        Text("版本 \(versionLabel)").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 22).frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section("提醒") {
                    Toggle("计时结束提醒", isOn: $timerStore.remindersEnabled)
                    if timerStore.notificationsDenied {
                        Text("通知权限已关闭。计时和秒表仍可正常使用，但后台结束时不会提醒。可在系统设置中重新开启。")
                            .font(.footnote)
                            .foregroundStyle(.red)
                        Button("打开系统设置") {
                            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                            openURL(url)
                        }
                    }
                    Text("只在开启时请求通知权限。关闭提醒不会影响计时和秒表。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

            }.scrollContentBackground(.hidden).background(Sky.wash.ignoresSafeArea())
            .navigationTitle("设置")
        }
    }
}

