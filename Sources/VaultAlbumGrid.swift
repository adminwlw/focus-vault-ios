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
                EmptyStateView(search.isEmpty ? "还没有相册" : "没有符合条件的相册",
                               systemImage: "folder",
                               description: search.isEmpty ? "点右上角「新建相册」创建一个相册。" : "换个名称试试。")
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
        .alert("重命名相册", isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } }
        ), presenting: renaming) { album in
            TextField("相册名称", text: $name).accessibilityIdentifier("album-name")
            Button("取消", role: .cancel) {}
            Button("保存") { perform { try store.renameAlbum(album, to: name) } }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .confirmationDialog("删除相册？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { album in
            Button("仅删除相册，保留项目", role: .destructive) {
                perform { try store.deleteAlbum(album) }
            }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text("照片和视频会保留在「全部」中。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) { Button("好", role: .cancel) {} }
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
            .accessibilityValue("\(media.count) 项")
            .accessibilityIdentifier("album-\(album)")
            .contextMenu { if editable { actions(album) } }
            HStack(spacing: 4) {
                Button { choose(album) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(album).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(media.count) 项").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityHidden(true)
                if editable {
                    Menu { actions(album) } label: {
                        Image(systemName: "ellipsis").frame(width: 40, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("管理\(album)")
                    .accessibilityIdentifier("album-actions-\(album)")
                }
            }
        }
    }

    @ViewBuilder private func actions(_ album: String) -> some View {
        Button("重命名") { name = album; renaming = album }
        Button("删除相册", role: .destructive) { deleting = album }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = error.localizedDescription }
    }
}
