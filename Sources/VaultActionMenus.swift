import SwiftUI

enum VaultExportDestination: Equatable { case photos, share }

// Let the tapped button anchor the system menu, including in a scrolled grid.
extension View {
    func vaultExportMenu(isPresented: Binding<Bool>, count: Int,
                         destination: Binding<VaultExportDestination?>) -> some View {
        confirmationDialog(localizedCount(count, one: "导出 1 项", other: "导出 %@ 项"), isPresented: isPresented, titleVisibility: .visible) {
            Button(L("保存到系统相册")) { destination.wrappedValue = .photos }
            Button(L("其他分享方式")) { destination.wrappedValue = .share }
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("副本会在系统「照片」中可见，私人空间仍保留原件。"))
        }
    }

    func vaultTrashMenu(isPresented: Binding<Bool>, count: Int? = nil,
                        onConfirm: @escaping () -> Void) -> some View {
        confirmationDialog(L("移到最近删除？"), isPresented: isPresented, titleVisibility: .visible) {
            Button(count.map { localizedCount($0, one: "移动 1 个项目", other: "移动 %@ 个项目") } ?? L("移到最近删除"), role: .destructive, action: onConfirm)
            Button(L("取消"), role: .cancel) {}
        } message: {
            Text(L("项目将在 30 天后自动永久删除。"))
        }
    }
}

extension Binding {
    // Only the matching menu may clear its pending selection when dismissed.
    func presents<ID: Equatable>(_ id: ID) -> Binding<Bool> where Value == ID? {
        Binding<Bool>(get: { wrappedValue == id }, set: { shown in
            if shown { wrappedValue = id }
            else if wrappedValue == id { wrappedValue = nil }
        })
    }
}

struct VaultBottomActionStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 4) {
            configuration.icon.font(.system(size: 19, weight: .regular))
                .frame(height: 23)
            configuration.title.font(.caption).lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(Rectangle())
    }
}
