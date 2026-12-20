import SwiftUI

struct VaultOriginalsView: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let onLock: () -> Void
    private enum Filter: String, CaseIterable, Identifiable {
        case pending = "待处理", retained = "已保留", deleted = "已删除", all = "全部"
        var id: Self { self }
    }
    @State private var filter: Filter = .all
    @State private var deletingID: UUID?
    @State private var checking = false
    @State private var message: String?

    private var visible: [VaultItem] {
        switch filter {
        case .pending: return store.pendingOriginalItems
        case .retained: return store.activeItems.filter { $0.originalState == .retained }
        case .deleted: return store.activeItems.filter { $0.originalState == .deletionSucceeded }
        case .all: return store.activeItems.filter { $0.originalState != .notInLibrary }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker(L("显示"), selection: $filter) {
                        ForEach(Filter.allCases) { option in Text(L(option.rawValue)).tag(option) }
                    }.pickerStyle(.segmented)
                    Text(L("状态代表最近一次操作或检查。无法访问、找不到原件时只标记为未确认，不代表已彻底清理。"))
                        .font(.footnote).foregroundStyle(.secondary)
                    Button(checking ? L("正在检查…") : L("重新检查原件状态")) {
                        checking = true
                        Task {
                            defer { checking = false }
                            do { try await store.checkOriginals() } catch { message = error.localizedDescription }
                        }
                    }.disabled(checking)
                } footer: { Text(L("主动检查需要照片库权限，系统将询问授权。不会自动删除任何照片。")) }
                if visible.isEmpty { Text(L("暂无相关记录")).foregroundStyle(.secondary) }
                ForEach(visible) { item in
                    HStack(alignment: .top, spacing: 12) {
                        VaultGridCell(item: item).frame(width: 58, height: 58).clipped().accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title).lineLimit(2)
                            Text(item.originalStatus).font(.caption).foregroundStyle(.secondary)
                            if let checked = item.originalCheckedAt {
                                Text(L("更新于 %@", String(describing: checked.formatted(date: .abbreviated, time: .shortened))))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            if item.sourceIdentifier != nil, item.originalState != .deletionSucceeded {
                                Button(role: .destructive) { deletingID = item.id } label: {
                                    Text(L("请求删除系统原件")).font(.subheadline)
                                        .frame(minHeight: 44).contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .confirmationDialog(L("请求系统删除原件？"), isPresented: $deletingID.presents(item.id),
                                                    titleVisibility: .visible) {
                                    Button(L("请求系统删除"), role: .destructive) {
                                        Task {
                                            do { try await store.deleteOriginals(for: [item.id]) }
                                            catch { message = error.localizedDescription }
                                        }
                                    }
                                    Button(L("取消"), role: .cancel) {}
                                } message: {
                                    Text(L("本地副本保留。删除会影响启用 iCloud 照片的其他设备，仍需自行核对系统最近删除。"))
                                }
                            }
                        }
                    }
                }
                Section {
                    Text(L("删除后请到已删除里面删除。请在系统「照片」的「最近删除」中手动清理。"))
                        .font(.footnote)
                }
            }
            .navigationTitle(L("系统原件"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
            .alert(L("处理结果"), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button(L("好"), role: .cancel) { message = nil }
            } message: { Text(message ?? "") }
        }
    }
}

struct VaultLockBar: View {
    let onLock: () -> Void
    var body: some View {
        Button(action: onLock) { Label(L("锁定退出"), systemImage: "lock.fill").frame(maxWidth: .infinity, minHeight: 44) }
            .accessibilityIdentifier("modal-lock")
            .padding(.horizontal).padding(.vertical, 4).background(.regularMaterial)
    }
}

struct VaultMetadataEditor: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let item: VaultItem
    let onLock: () -> Void
    @State private var name = ""
    @State private var note = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VaultGridCell(item: item).frame(width: 142, height: 142)
                        .clipShape(RoundedRectangle(cornerRadius: 13)).padding(5)
                        .background(Sky.paper, in: RoundedRectangle(cornerRadius: 17))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
                        .frame(maxWidth: .infinity)
                }.listRowBackground(Color.clear)
                Section(L("名称")) { TextField(L("使用原文件名"), text: $name).accessibilityIdentifier("media-display-name") }
                Section(L("备注")) { TextEditor(text: $note).frame(minHeight: 120).accessibilityIdentifier("media-note") }
                Section(L("文件信息")) {
                    LabeledContent(L("原文件名"), value: item.originalName)
                    LabeledContent(L("大小"), value: ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file))
                    LabeledContent(L("导入日期"), value: item.importedAt.formatted(date: .abbreviated, time: .shortened))
                    Text(item.originalStatus).font(.footnote)
                }
            }
            .navigationTitle(L("名称与备注")).navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("保存")) {
                        do { try store.editMetadata(item.id, name: name, note: note); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .onAppear { name = item.displayName ?? ""; note = item.note ?? "" }
            .alert(L("无法保存"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button(L("好"), role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
    }
}

struct VaultBiometricSettings: View {
    @EnvironmentObject private var authStore: VaultAuthStore
    @State private var working = false
    @State private var error: String?
    var body: some View {
        Form {
            Section {
                Toggle(L("面容 ID / 触控 ID 快捷进入"), isOn: Binding(get: { authStore.biometricsEnabled }, set: { enabled in
                    working = true
                    Task {
                        defer { working = false }
                        do { try await authStore.setBiometricsEnabled(enabled) }
                        catch { self.error = error.localizedDescription }
                    }
                }))
                .disabled(working || (!BiometricVaultKey.available && !authStore.biometricsEnabled))
                .accessibilityIdentifier("vault-biometric-toggle")
                if working { ProgressView(L("正在设置…")) }
            } footer: {
                Text(L("开启后，长按公开计时器的圆环即可主动认证。打开 App 不会自动弹出认证；原数字口令始终可以使用。"))
            }
            Section {
                Text(BiometricVaultKey.available ? L("更改设备已录入的面容或指纹后，需要用原口令进入并重新开启。") : L("请先在系统设置中启用面容 ID 或触控 ID。当前仍可使用原口令。"))
                    .font(.footnote)
            }
            if let t = authStore.timing, let ready = t.ready, let appeared = t.appeared {
                Section {
                    elapsed("系统认证", t.returned - t.requested)
                    elapsed("凭据核对", t.verified - t.returned)
                    elapsed("相册加载", ready - t.verified)
                    elapsed("页面准备", max(0, appeared - ready))
                    if let active = t.reactivated {
                        elapsed("认证返回后等待前台", max(0, active - t.returned))
                    }
                } header: {
                    Text(L("本次快捷认证"))
                } footer: {
                    Text(L("系统认证包含识别和系统返回结果的时间。等待前台可能与加载重叠。锁定后清除。"))
                }
            }
        }
        .navigationTitle(L("快捷认证")).navigationBarTitleDisplayMode(.inline)
        .alert(L("快捷认证"), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(L("好"), role: .cancel) { error = nil }
        } message: { Text(error ?? "") }
    }
    private func elapsed(_ title: String, _ seconds: TimeInterval) -> some View {
        LabeledContent(L(title), value: "\(Int((seconds * 1000).rounded())) ms")
            .monospacedDigit()
    }

}

struct VaultUsageHelp: View {
    var body: some View {
        List {
            Section(L("进入私人空间")) {
                Text(L("在时长框输入完整口令，再点“确认”。也可转动圆环选中与口令相同的分钟数，再点“开始计时”。有前导零或超过 1440 的口令请用键盘输入。"))
                Text(L("普通分钟数用于计时。口令输错后连续重试会短暂等待，稍后再试即可。"))
                Text(L("开启快捷认证后可长按计时圆环。认证只由你主动触发。"))
            }
            Section(L("照片和视频")) {
                Text(L("从系统照片存入时，默认在核验副本后请求删除原件。可在存入前关闭。仅在系统确认后删除，系统「最近删除」需手动清理。"))
                Text(L("重复媒体会复用已有项目；最近删除中的同一项目会恢复。搜索支持名称、备注、相册和日期，也可单独选择日期。"))
                Text(L("视频默认暂停且静音，点击播放与声音按钮后才播放或开启声音。"))
            }
            Section(L("退出与导出")) {
                Text(L("从相册内容区最左边缘向右滑动可锁定。选择时横滑可连续勾选或取消，竖滑滚动，右滑不会退出。"))
                Text(L("导出会在文件或其他 App 留下可见副本；批量导出前请确认保存位置。"))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("usage-export-note")
            }
        }
        .navigationTitle(L("使用说明")).navigationBarTitleDisplayMode(.inline)
    }
}
