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
        self == .saved ? L("已保存到系统相册") : L("导出失败，请重试")
    }
}

struct VaultSharePresenter: ViewModifier {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.openURL) private var openURL
    @Binding var destination: VaultExportDestination?
    @Binding var files: VaultExport?
    let ids: Set<UUID>
    let onLock: () -> Void
    var onPrepared: () -> Void = {}
    @State private var notice: VaultShareNotice?
    @State private var failure: Error?
    @State private var work: Task<Void, Never>?
    @State private var committing = false

    private var blocking: Bool { work != nil }

    func body(content: Content) -> some View {
        content
            .disabled(blocking)
            .allowsHitTesting(!blocking)
            .accessibilityHidden(blocking)
            .overlay {
                if blocking {
                    VaultExportProgress(committing: committing, cancel: cancel, lock: onLock)
                        .ignoresSafeArea(.container)
                }
            }
            .onChange(of: destination) { choice in
                guard let choice else { return }
                destination = nil
                start(choice)
            }
            .onDisappear { work?.cancel() }
            .onChange(of: ids) { _ in work?.cancel() }
            .alert(L("无法导出"), isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } }
            )) {
                if failure is VaultPhotoAccessDenied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Button(L("前往设置")) { openURL(url) }
                }
                Button(L("好"), role: .cancel) { failure = nil }
            } message: {
                Text(failure?.localizedDescription ?? L("请重试。"))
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
        work?.cancel()
    }

    private func start(_ destination: VaultExportDestination) {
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

private struct VaultExportProgress: View {
    let committing: Bool
    let cancel: () -> Void
    let lock: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.22).accessibilityHidden(true)
            VStack(spacing: 14) {
                ProgressView().tint(Sky.blue)
                Text(committing ? L("正在保存到系统相册…") : L("正在准备导出…"))
                    .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                Divider()
                HStack(spacing: 0) {
                    if !committing {
                        Button(L("取消"), action: cancel).frame(maxWidth: .infinity, minHeight: 44)
                        Divider().frame(height: 22)
                    }
                    Button(L("锁定退出"), action: lock).frame(maxWidth: .infinity, minHeight: 44)
                }
                .font(.subheadline.weight(.semibold))
            }
            .tint(Sky.blue)
            .padding(.horizontal, 16).padding(.top, 22).padding(.bottom, 8)
            .frame(maxWidth: 288)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
            .accessibilityIdentifier("vault-export-progress")
            .accessibilityAction(.escape, cancel)
            .padding(.horizontal, 20)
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
