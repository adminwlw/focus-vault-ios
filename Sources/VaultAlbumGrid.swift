import SwiftUI

struct VaultAlbumGrid: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var renaming: String?
    @State private var name = ""
    @State private var deleting: String?
    @State private var errorMessage: String?
    var query = ""
    var editable = false
    var selected: String?
    let choose: (String) -> Void

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let albums = store.albums.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }
        let groups = Dictionary(grouping: store.activeItems, by: { $0.albumName ?? "" })
        let column = GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 196 : 128), spacing: 16)
        Group {
            if albums.isEmpty {
                EmptyStateView(search.isEmpty ? L("还没有相册") : L("没有符合条件的相册"),
                               systemImage: "folder",
                               description: search.isEmpty ? L("点右上角「新建相册」创建一个相册。") : L("换个名称试试。"))
                    .padding(.top, 30)
            } else {
                LazyVGrid(columns: [column], alignment: .leading, spacing: 18) {
                    ForEach(albums, id: \.self) { album in
                        tile(album, media: groups[album] ?? [])
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .alert(L("重命名相册"), isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        ), presenting: renaming) { album in
            TextField(L("相册名称"), text: $name).accessibilityIdentifier("album-name")
            Button(L("取消"), role: .cancel) {}
            Button(L("保存")) { perform { try store.renameAlbum(album, to: name) } }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(L("操作失败"), isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button(L("好"), role: .cancel) {} }
        message: { Text(errorMessage ?? "") }
    }

    private func tile(_ album: String, media: [VaultItem]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Button { choose(album) } label: {
                AlbumArt(items: media)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        if selected == album {
                            Image(systemName: "checkmark.circle.fill").font(.title2)
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Sky.blue)
                                .padding(7)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(album)
            .accessibilityValue(localizedCount(media.count, one: "1 项", other: "%@ 项"))
            .accessibilityIdentifier("album-\(album)")
            .contextMenu { if editable { actions(album) } }
            HStack(spacing: 4) {
                Button { choose(album) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(localizedCount(media.count, one: "1 项", other: "%@ 项")).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHidden(true)
                if editable {
                    Menu { actions(album) } label: {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(L("管理%@", String(describing: album)))
                    .accessibilityIdentifier("album-actions-\(album)")
                    .confirmationDialog(L("删除相册？"), isPresented: $deleting.presents(album), titleVisibility: .visible) {
                        Button(L("仅删除相册，保留项目"), role: .destructive) {
                            perform { try store.deleteAlbum(album) }
                        }
                        Button(L("取消"), role: .cancel) {}
                    } message: {
                        Text(L("照片和视频会保留在「全部」中。"))
                    }
                }
            }
        }
    }

    @ViewBuilder private func actions(_ album: String) -> some View {
        Button(L("重命名")) { name = album; renaming = album }
        Button(L("删除相册"), role: .destructive) { deleting = album }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
