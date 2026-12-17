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
    @Binding var files: VaultExport?
    @State private var notice: VaultShareNotice?

    func body(content: Content) -> some View {
        content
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
