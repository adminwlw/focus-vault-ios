import SwiftUI

struct VaultSetupView: View {
    @EnvironmentObject private var authStore: VaultAuthStore
    @State private var passcode = ""
    @State private var confirmation = ""
    @State private var hint = ""
    @State private var errorMessage: String?
    @FocusState private var focusedField: Field?
    let mode: VaultLaunchMode
    let onCreated: () -> Void

    private enum Field: Hashable {
        case passcode
        case confirmation
        case hint
    }

    private var trimmedHint: String {
        hint.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var validation: (field: Field, message: String)? {
        if !passcode.isEmpty && !VaultAuthStore.isValidPasscode(passcode) {
            return (.passcode, L("口令至少需要 4 位数字。"))
        }
        if !confirmation.isEmpty && confirmation != passcode {
            return (.confirmation, L("两次输入的口令不一致。"))
        }
        if !passcode.isEmpty && !trimmedHint.isEmpty && trimmedHint.localizedCaseInsensitiveContains(passcode) {
            return (.hint, L("提示词不能包含完整口令。"))
        }
        return nil
    }

    private var canCreate: Bool {
        VaultAuthStore.isValidPasscode(passcode)
            && confirmation == passcode
            && (trimmedHint.isEmpty || !trimmedHint.localizedCaseInsensitiveContains(passcode))
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
                Form {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "lock.fill").font(.title).foregroundStyle(Sky.blue)
                                .frame(width: 62, height: 62).background(Sky.paper, in: Circle())
                                .shadow(color: Sky.blue.opacity(0.13), radius: 12, y: 6)
                            if mode == .reinstalled {
                                Text(L("本机没有原相册数据，请设置新密码。"))
                                    .font(.headline).multilineTextAlignment(.center)
                                    .accessibilityIdentifier("reinstall-notice")
                            }
                            Text(L("设置至少 4 位数字密码，建议使用 8 位以上。"))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity)
                    }.listRowBackground(Color.clear)
                    Section {
                        SecureField(L("设置口令"), text: $passcode)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focusedField, equals: .passcode)
                            .onSubmit { focusedField = .confirmation }
                            .accessibilityIdentifier("setup-passcode")
                            .id(Field.passcode)
                        if let validation, validation.field == .passcode {
                            validationLabel(validation.message)
                        }
                        SecureField(L("再次输入"), text: $confirmation)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.next)
                            .focused($focusedField, equals: .confirmation)
                            .onSubmit { focusedField = .hint }
                            .accessibilityIdentifier("setup-confirmation")
                            .id(Field.confirmation)
                        if let validation, validation.field == .confirmation {
                            validationLabel(validation.message)
                        }
                        TextField(L("提示词（可选）"), text: $hint)
                            .submitLabel(.done)
                            .focused($focusedField, equals: .hint)
                            .id(Field.hint)
                            .onSubmit {
                                focusedField = nil
                                if canCreate { create() }
                            }

                        if let validation, validation.field == .hint {
                            validationLabel(validation.message)
                        }
                    } header: {
                        Text(L("设置密码"))
                    } footer: {
                        Text(L("密码无法找回。卸载 App 或设备损坏后，私人媒体可能永久丢失。"))
                    }

                    Section {
                        Label(L("媒体会加密保存在 App 内"), systemImage: "lock.shield")
                        Label(L("从系统照片存入时，默认在校验后请求删除原件，可在存入前关闭"), systemImage: "photo.on.rectangle")
                        Label(L("卸载 App 会删除私人媒体，请先自行导出需要保留的项目"), systemImage: "exclamationmark.triangle")
                        Label(L("在计时时长框输入密码，再点键盘「确认」。输入时数字直接可见。"), systemImage: "timer")
                    }
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .onChange(of: focusedField) { field in
                    guard let field else { return }
                    // Keep the next field and validation text above the keyboard toolbar.
                    withAnimation(.easeOut(duration: 0.2)) {
                        scroller.scrollTo(field, anchor: .top)
                    }
                }
                .scrollContentBackground(.hidden)
                .padding(.bottom, focusedField == nil ? 0 : 56)
            }
            .background(Sky.wash.ignoresSafeArea())
            .navigationTitle(L("设置私人空间"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("创建")) { create() }
                        .disabled(!canCreate)
                        .accessibilityIdentifier("setup-create")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(L("完成")) { focusedField = nil }
                }
            }
            .alert(L("无法创建"), isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button(L("好"), role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? L("未知错误"))
            }
        }
    }

    private func validationLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle.fill")
            .font(.footnote)
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("setup-validation")
    }

    private func create() {
        do {
            try authStore.create(passcode: passcode, confirmation: confirmation, hint: trimmedHint, mode: mode)
            focusedField = nil
            onCreated()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
