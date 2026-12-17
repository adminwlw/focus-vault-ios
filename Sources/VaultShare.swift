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

    func body(content: Content) -> some View {
        content
            .disabled(work != nil)
            .confirmationDialog("导出 \(ids.count) 项", isPresented: $isPresented, titleVisibility: .visible) {
                Button("保存到系统相册") { start(.photos) }
                Button("其他分享方式") { start(.share) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("保存后，副本会在系统「照片」中可见。私人空间内的原件会保留。")
            }
            .overlay {
                if work != nil { progress }
            }
            .onDisappear { work?.cancel() }
            .onChange(of: ids) { _ in work?.cancel() }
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
                if let notice, files == nil, store.isLoaded {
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

    private var progress: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView(committing ? "正在保存到系统相册…" : "正在准备导出…")
                if !committing {
                    Button("取消") { work?.cancel() }
                }
                Button("锁定退出", action: onLock)
            }
            .padding(20)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func start(_ destination: Destination) {
        guard work == nil, files == nil, !ids.isEmpty, store.isLoaded else { return }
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
