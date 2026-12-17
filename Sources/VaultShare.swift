import SwiftUI
import UIKit

enum VaultShareNotice: Equatable {
    case saved, failed

    static func result(activity: UIActivity.ActivityType?, completed: Bool, error: Error?) -> Self? {
        if error != nil { return .failed }
        guard completed, activity == .saveToCameraRoll else { return nil }
        return .saved
    }

    var message: String {
        self == .saved ? "已保存到系统相册" : "导出失败，请重试"
    }
}

struct VaultSharePresenter: ViewModifier {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.openURL) private var openURL
    @Binding var isPresented: Bool
    @Binding var files: VaultExport?
    let ids: Set<UUID>
    let onLock: () -> Void
    var onPrepared: () -> Void = {}
    @State private var notice: VaultShareNotice?
    @State private var failure: Error?
    @State private var work: Task<Void, Never>?
    @State private var committing = false

    private enum Destination { case photos, share }

    private var blocking: Bool { isPresented || work != nil }

    func body(content: Content) -> some View {
        content
            .disabled(blocking)
            .allowsHitTesting(!blocking)
            .accessibilityHidden(blocking)
            .overlay {
                if blocking {
                    VaultExportPanel(count: ids.count, preparing: work != nil, committing: committing,
                                     save: { start(.photos) }, share: { start(.share) },
                                     cancel: cancel, lock: onLock)
                        .ignoresSafeArea(.container)
                }
            }
            .onDisappear { work?.cancel() }
            .onChange(of: ids) { _ in
                if isPresented { isPresented = false }
                work?.cancel()
            }
            .alert("无法导出", isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {
                if failure is VaultPhotoAccessDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button("前往设置") { openURL(url) }
                }
                Button("好", role: .cancel) { failure = nil }
            } message: {
                Text(failure?.localizedDescription ?? "请重试。")
            }
            .sheet(item: $files) { export in
                VaultShareSheet(export: export) { result in
                    guard store.isLoaded, files == nil || files?.id == export.id else { return }
                    files = nil
                    notice = result
                }
            }
            .onChange(of: files?.id) { id in
                if id != nil { notice = nil }
            }
            .overlay(alignment: .top) {
                if let notice, files == nil, !blocking, store.isLoaded {
                    HStack(spacing: 8) {
                        Image(systemName: notice == .saved ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(notice == .saved ? Color.green : Color.orange)
                        Text(notice.message).font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.top, 16)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("vault-share-notice")
                    .task(id: notice) {
                        UIAccessibility.post(notification: .announcement, argument: notice.message)
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        if !Task.isCancelled { self.notice = nil }
                    }
                }
            }
    }

    private func cancel() {
        guard !committing else { return }
        isPresented = false
        work?.cancel()
    }

    private func start(_ destination: Destination) {
        guard isPresented, work == nil, files == nil, !ids.isEmpty, store.isLoaded else { return }
        isPresented = false
        notice = nil
        failure = nil
        work = Task { @MainActor in
            defer { work = nil; committing = false }
            do {
                switch destination {
                case .photos:
                    try await store.saveToPhotos(ids) { committing = true }
                    guard store.isLoaded, !Task.isCancelled else { return }
                    notice = .saved
                case .share:
                    let export = try await store.exportFiles(ids)
                    guard store.isLoaded, !Task.isCancelled else { export.cleanup(); return }
                    files = export
                }
                onPrepared()
            } catch is CancellationError {} catch {
                if store.isLoaded, !Task.isCancelled { failure = error }
            }
        }
    }
}

private struct VaultExportPanel: View {
    let count: Int
    let preparing: Bool
    let committing: Bool
    let save: () -> Void
    let share: () -> Void
    let cancel: () -> Void
    let lock: () -> Void

    var body: some View {
        GeometryReader { area in
            let compact = area.size.height < 440
            let width = min(preparing ? 288 : 336, max(1, area.size.width - 40))
            ZStack {
                Color.black.opacity(0.36)
                    .onTapGesture { if !preparing { cancel() } }
                    .accessibilityHidden(true)
                ViewThatFits(in: .vertical) {
                    panel(compact: compact).fixedSize(horizontal: false, vertical: true)
                    ScrollView { panel(compact: true) }
                }
                .frame(width: width)
                .background(Sky.paper, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
                .accessibilityIdentifier("vault-export-panel")
                .accessibilityAction(.escape, cancel)
                .padding(.vertical, compact ? 16 : 42)
            }
            .frame(width: area.size.width, height: area.size.height, alignment: .center)
        }
    }

    private func panel(compact: Bool) -> some View {
        VStack(spacing: compact ? 8 : 12) {
            if preparing {
                ProgressView().controlSize(.large).tint(Sky.blue)
                Text(committing ? "正在保存到系统相册…" : "正在准备导出…")
                    .font(.headline)
                if !committing { Button("取消", action: cancel).buttonStyle(SkyAction(primary: false)) }
                Button("锁定退出", action: lock).frame(minHeight: 44)
            } else {
                if !compact {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 24, weight: .medium)).foregroundStyle(Sky.blue)
                        .frame(width: 54, height: 54)
                        .background(Sky.blue.opacity(0.09), in: Circle())
                        .accessibilityHidden(true)
                }
                Text("导出 \(count) 项").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Text("副本会在系统「照片」中可见，私人空间仍保留原件。")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, compact ? 0 : 6)
                Button("保存到系统相册", action: save).buttonStyle(SkyAction())
                Button("其他分享方式", action: share).buttonStyle(SkyAction(primary: false))
                Button("取消", action: cancel)
                    .foregroundStyle(.secondary).frame(minHeight: 44)
            }
        }
        .multilineTextAlignment(.center)
        .tint(Sky.blue)
        .padding(.horizontal, 20)
        .padding(.top, compact ? 12 : 24)
        .padding(.bottom, compact ? 6 : 10)
        .frame(maxWidth: .infinity)
    }
}

private struct VaultShareSheet: UIViewControllerRepresentable {
    let export: VaultExport
    let onComplete: (VaultShareNotice?) -> Void

    func makeCoordinator() -> VaultExport { export }

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: export.urls, applicationActivities: nil)
        controller.view.accessibilityIdentifier = "vault-share-sheet"
        controller.completionWithItemsHandler = { activity, completed, _, error in
            let result = VaultShareNotice.result(activity: activity, completed: completed, error: error)
            DispatchQueue.main.async { onComplete(result) }
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: UIActivityViewController, coordinator: VaultExport) {
        coordinator.cleanup()
    }
}
