import SwiftUI

struct VaultSetupView: View {
    @EnvironmentObject private var authStore: VaultAuthStore
    @Environment(\.dismiss) private var dismiss
    @State private var passcode = ""
    @State private var confirmation = ""
    @State private var hint = ""
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?
    var required = false
    let onCreated: () -> Void

    private enum Field: Hashable {
        case passcode
        case confirmation
        case hint
    }

    private var trimmedHint: String {
        hint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canCreate: Bool {
        VaultAuthStore.isValidPasscode(passcode)
            && confirmation == passcode
            && (trimmedHint.isEmpty || !trimmedHint.localizedCaseInsensitiveContains(passcode))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "lock.fill").font(.title).foregroundStyle(Sky.blue)
                            .frame(width: 62, height: 62).background(Sky.paper, in: Circle())
                            .shadow(color: Sky.blue.opacity(0.13), radius: 12, y: 6)
                        Text("设置至少 6 位数字密码，建议使用 8 位以上。")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section {
                    SecureField("设置口令", text: $passcode)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focusedField, equals: .passcode)
                        .onSubmit { focusedField = .confirmation }
                        .accessibilityIdentifier("setup-passcode")
                    SecureField("再次输入", text: $confirmation)
                        .keyboardType(.numberPad)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focusedField, equals: .confirmation)
                        .onSubmit { focusedField = .hint }
                        .accessibilityIdentifier("setup-confirmation")
                    TextField("提示词（可选）", text: $hint)
                        .submitLabel(.done)
                        .focused($focusedField, equals: .hint)
                        .onSubmit {
                            focusedField = nil
                            if canCreate { create() }
                        }

                    if !passcode.isEmpty && !VaultAuthStore.isValidPasscode(passcode) {
                        validationLabel("口令至少需要 6 位数字。")
                    } else if !confirmation.isEmpty && confirmation != passcode {
                        validationLabel("两次输入的口令不一致。")
                    } else if !passcode.isEmpty
                                && !trimmedHint.isEmpty
                                && trimmedHint.localizedCaseInsensitiveContains(passcode) {
                        validationLabel("提示词不能包含完整口令。")
                    }
                } header: {
                    Text("设置密码")
                } footer: {
                    Text("密码无法找回。卸载 App 或设备损坏后，私人媒体可能永久丢失。")
                }

                Section {
                    Label("媒体会加密保存在 App 内", systemImage: "lock.shield")
                    Label("从系统照片存入时，默认在校验后请求删除原件，可在存入前关闭", systemImage: "photo.on.rectangle")
                    Label("卸载 App 会删除私人媒体，请先自行导出需要保留的项目", systemImage: "exclamationmark.triangle")
                    Label("在计时时长框输入密码，再点键盘「确认」。输入时数字直接可见。", systemImage: "timer")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Sky.wash.ignoresSafeArea())
            .navigationTitle("设置私人空间")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !required {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { create() }
                        .disabled(!canCreate)
                        .accessibilityIdentifier("setup-create")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { focusedField = nil }
                }
            }
            .alert("无法创建", isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("好", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "未知错误")
            }
        }
        .interactiveDismissDisabled(required || !passcode.isEmpty || !confirmation.isEmpty || !hint.isEmpty)
    }

    private func validationLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
            .accessibilityIdentifier("setup-validation")
    }

    private func create() {
        do {
            try authStore.create(passcode: passcode, confirmation: confirmation, hint: trimmedHint)
            focusedField = nil
            dismiss()
            onCreated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
