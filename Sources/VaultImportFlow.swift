import SwiftUI
import PhotosUI
import ImageIO
import Photos
import UniformTypeIdentifiers

struct VaultImportBatch: Identifiable {
    let id = UUID()
    var photos: [PhotosPickerItem] = []
    var files: [URL] = []
    var fromPhotos: Bool { !photos.isEmpty }
    var count: Int { fromPhotos ? photos.count : files.count }
    var videos: Int {
        if fromPhotos {
            return photos.filter { $0.supportedContentTypes.contains { $0.conforms(to: .movie) } }.count
        }
        return files.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .movie) == true }.count
    }
}

struct VaultImportFlow: View {
    @EnvironmentObject private var store: VaultStore
    @Environment(\.dismiss) private var dismiss
    let batch: VaultImportBatch
    @Binding var album: String?
    let onLock: () -> Void
    @State private var removeOriginals = true
    @State private var result = VaultImportResult()
    @State private var stage: Stage = .review
    @State private var failedFiles: [URL] = []
    @State private var fileProgress = 0
    @State private var deleted = 0
    @State private var kept = false
    @State private var warning: String?
    @State private var working: Task<Void, Never>?
    @State private var cancelRequested = false
    @State private var pickedThumbnails: [Int: UIImage] = [:]
    @State private var showDuplicates = false
    @State private var choosingAlbum = false
    private enum Stage { case review, saving, deleting, finished }

    private var imported: [VaultItem] {
        let ids = Set(result.importedIDs)
        return store.activeItems.filter { ids.contains($0.id) }
    }
    private var targets: Set<UUID> { result.targets(in: store.items) }
    private var canRetry: Bool { store.retryCount > 0 && batch.fromPhotos || !failedFiles.isEmpty }
    private var busy: Bool { stage == .saving || stage == .deleting }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    switch stage {
                    case .review: review
                    case .saving, .deleting: progress
                    case .finished: summary
                    }
                }.frame(maxWidth: 520).padding(21).frame(maxWidth: .infinity)
            }
            .navigationTitle(stage == .finished ? L("导入结果") : L("存入私人空间"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if stage == .review {
                    ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if stage == .review {
                        Button(L("存入私人空间")) { start() }
                            .buttonStyle(SkyAction()).padding(.horizontal, 22)
                            .accessibilityIdentifier("import-save")
                    } else if stage == .finished {
                        Button(L("完成")) { dismiss() }
                            .buttonStyle(SkyAction())
                            .frame(maxWidth: 480)
                            .padding(.horizontal, 22).padding(.top, 10)
                            .accessibilityIdentifier("import-done")
                    }
                    VaultLockBar {
                        working?.cancel()
                        store.cancelImport()
                        onLock()
                    }
                }.background(.regularMaterial)
            }
            .sheet(isPresented: $showDuplicates) {
                NavigationStack {
                    List(store.activeItems.filter { result.duplicateIDs.contains($0.id) }) { item in
                        HStack {
                            VaultGridCell(item: item).frame(width: 56, height: 56)
                            VStack(alignment: .leading) {
                                Text(item.title).lineLimit(1)
                                Text(item.albumName ?? L("全部项目")).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .navigationTitle(L("已存在的项目"))
                    .toolbar { Button(L("完成")) { showDuplicates = false } }
                    .safeAreaInset(edge: .bottom) { VaultLockBar(onLock: onLock) }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onDisappear { working?.cancel() }
    }

    private var review: some View {
        VStack(alignment: .leading, spacing: 18) {
            ViewThatFits(in: .horizontal) {
                HStack { reviewHeading; Spacer(); reviewCount }
                VStack(alignment: .leading, spacing: 5) { reviewHeading; reviewCount }
            }
            if batch.fromPhotos {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
                    ForEach(batch.photos.indices, id: \.self) { index in
                        ImportPreview(selection: batch.photos[index], fallback: pickedThumbnails[index])
                    }
                }.task { await loadPickedThumbnails() }
            } else {
                ForEach(batch.files.indices, id: \.self) { index in
                    Label(batch.files[index].lastPathComponent, systemImage: "doc").lineLimit(1)
                }
            }
            VStack(spacing: 12) {
                Button { choosingAlbum.toggle() } label: {
                    HStack {
                        Label(L("存入相册"), systemImage: "folder").foregroundStyle(.primary)
                        Spacer()
                        Text(album ?? L("全部项目")).lineLimit(1)
                        Image(systemName: choosingAlbum ? "chevron.up" : "chevron.down").font(.caption)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("import-album-picker")
                if choosingAlbum {
                    Divider()
                    Button {
                        album = nil
                        choosingAlbum = false
                    } label: {
                        HStack {
                            Label(L("全部项目"), systemImage: "square.grid.2x2")
                            Spacer()
                            if album == nil { Image(systemName: "checkmark") }
                        }.frame(minHeight: 44)
                    }
                    if !store.albums.isEmpty {
                        VaultAlbumGrid(selected: album) { name in
                            album = name
                            choosingAlbum = false
                        }
                    }
                }
                if batch.fromPhotos {
                    Divider()
                    Toggle(isOn: $removeOriginals) { Label(L("删除原件并完成"), systemImage: "trash") }
                        .tint(Sky.blue).accessibilityIdentifier("delete-originals-toggle")
                }
            }
            .padding(17).background(Sky.soft, in: RoundedRectangle(cornerRadius: 19))
            Text(!batch.fromPhotos ? L("来源文件将保留。") : removeOriginals
                 ? L("副本校验通过后，将请求系统删除原件。若开启了 iCloud 照片，其他设备也会同步删除。")
                 : L("仅保存本地副本，系统「照片」中的原件会保留。"))
                .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // A PhotosPicker grant covers the selected representation without broad library access.
    // Downsample one file at a time so a large selection cannot exhaust memory.
    private func loadPickedThumbnails() async {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        for (index, selection) in batch.photos.enumerated() {
            guard !Task.isCancelled, stage == .review else { return }
            guard !selection.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) else { continue }
            if (status == .authorized || status == .limited), let id = selection.itemIdentifier,
               PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject != nil { continue }
            guard let file = try? await selection.loadTransferable(type: PickedVaultFile.self) else { continue }
            defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
            let url = file.url
            let bytes = try? await VaultMediaFile.run { () -> Data in
                guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                      let image = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceCreateThumbnailWithTransform: true,
                          kCGImageSourceThumbnailMaxPixelSize: 225
                      ] as CFDictionary),
                      let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
                else { throw ValidationError(L("无法生成预览。")) }
                return jpeg
            }
            if let bytes, !Task.isCancelled, stage == .review { pickedThumbnails[index] = UIImage(data: bytes) }
        }
    }

    private var reviewHeading: some View { Text(L("已选 %@ 项", String(describing: batch.count))).font(.title2.bold()) }
    private var reviewCount: some View {
        let photos = localizedCount(batch.count - batch.videos, one: "1 张照片", other: "%@ 张照片")
        let videos = localizedCount(batch.videos, one: "1 个视频", other: "%@ 个视频")
        return Text(verbatim: "\(photos) · \(videos)").font(.subheadline).foregroundStyle(.secondary)
    }

    private var progress: some View {
        VStack(spacing: 26) {
            let done = store.importProgress?.completed ?? fileProgress
            Image(systemName: "lock.rectangle.stack.fill").font(.system(size: 72, weight: .light))
                .foregroundStyle(Sky.blue).padding(.top, 60)
            Text(stage == .deleting ? L("正在核对系统原件") : L("正在保存")).font(.title2.bold())
            Label(album ?? L("全部项目"), systemImage: "folder").foregroundStyle(.secondary)
            if stage == .saving {
                ProgressView(value: Double(done), total: Double(max(1, store.importProgress?.total ?? batch.count))) {
                    Text(L("已处理 %@ / %@ 项", String(describing: done), String(describing: store.importProgress?.total ?? batch.count)))
                }.font(.subheadline.monospacedDigit())
                if removeOriginals && batch.fromPhotos {
                    Label(L("校验完成后才会请求删除原件"), systemImage: "checkmark.shield").font(.footnote)
                }
                Button(cancelRequested ? L("正在取消…") : L("取消导入")) {
                    cancelRequested = true
                    store.cancelImport()
                }.disabled(cancelRequested)
            } else {
                ProgressView()
                Text(L("等待系统确认，请保持应用在前台。")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var summary: some View {
        VStack(spacing: 18) {
            let saved = imported
            if saved.isEmpty {
                Image(systemName: result.duplicateIDs.isEmpty ? "exclamationmark.circle" : "square.stack.3d.up")
                    .font(.system(size: 64)).foregroundStyle(Sky.blue).padding(.vertical, 20)
            } else {
                ImportFan(items: Array(saved.prefix(3)), success: warning == nil && result.failures.isEmpty)
                VaultCounts(items: saved)
            }
            Text(localizedCount(saved.count, one: "1 项已存入私人空间", other: "%@ 项已存入私人空间")).font(.title2.bold()).multilineTextAlignment(.center)
            if !saved.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Label(L("本地副本已校验"), systemImage: "checkmark.shield").font(.headline).foregroundStyle(Sky.blue)
                    Divider()
                    if deleted > 0 {
                        Text(L("删除后请到已删除里面删除。")).font(.headline)
                            .accessibilityIdentifier("recently-deleted-reminder")
                        Text(L("系统「照片」  ›  最近删除")).font(.subheadline).foregroundStyle(.secondary)
                    } else if kept {
                        Text(L("已选择保留系统原件")).font(.headline)
                    } else if !batch.fromPhotos {
                        Text(L("来源文件已保留。"))
                    } else {
                        Text(L("系统原件未确认删除")).font(.headline)
                    }
                }.padding(19).background(Sky.blue.opacity(0.065), in: RoundedRectangle(cornerRadius: 20))
            }
            if deleted > 0 {
                Label(localizedCount(deleted, one: "已删除 1 项系统原件", other: "已删除 %@ 项系统原件"), systemImage: "checkmark.circle")
                    .font(.headline).foregroundStyle(Sky.blue)
            }
            if let warning { Text(warning).foregroundStyle(.orange).font(.callout).frame(maxWidth: .infinity, alignment: .leading) }
            if result.cancelled { Text(L("导入已取消，未自动删除原件。")) }
            if !result.duplicateIDs.isEmpty {
                Button(localizedCount(result.duplicateIDs.count, one: "已存在 1 项，查看原分类", other: "已存在 %@ 项，查看原分类")) { showDuplicates = true }
                Text(L("重复项目保留原相册和备注，不删除对应的系统原件。"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if !result.failures.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(localizedCount(result.failures.count, one: "1 项未存入", other: "%@ 项未存入")).font(.headline)
                    ForEach(result.failures.indices, id: \.self) { i in Text(result.failures[i]).font(.footnote) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding().background(Sky.soft, in: RoundedRectangle(cornerRadius: 16))
            }
            if canRetry {
                Button(L("重试未完成的项目")) { start(retry: true) }
                    .buttonStyle(SkyAction()).accessibilityIdentifier("import-retry")
            }
            if batch.fromPhotos && !kept {
                if !targets.isEmpty {
                    Button(localizedCount(targets.count, one: "请求删除 1 项已存入的原件", other: "请求删除 %@ 项已存入的原件")) { working = Task { await requestRemoval() } }
                        .buttonStyle(SkyAction(primary: false))
                    Button(L("保留剩余原件")) { retain() }
                }
                if saved.count > deleted + targets.count {
                    Text(L("部分项目缺少可核对的原件标识，请在系统「照片」中手动检查。"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !saved.isEmpty {
                Label(album ?? L("全部项目"), systemImage: "folder")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func retain() {
        do {
            try store.keepOriginals(for: Set(result.importedIDs))
            kept = true
            warning = nil
        } catch { warning = error.localizedDescription }
    }

    private func start(retry: Bool = false) {
        stage = .saving
        pickedThumbnails.removeAll()
        cancelRequested = false
        warning = nil
        fileProgress = 0
        working = Task { @MainActor in
            let current: VaultImportResult
            if batch.fromPhotos {
                if retry { current = await store.retryImport(preferOriginals: removeOriginals && !kept) }
                else { current = await store.importSelections(batch.photos, toAlbum: album, preferOriginals: removeOriginals && !kept) }
            } else {
                current = await saveFiles(retry ? failedFiles : batch.files)
            }
            guard !Task.isCancelled, store.isLoaded else { return }
            if retry { result.mergeRetry(current) } else { result = current }
            if batch.fromPhotos {
                if !removeOriginals || kept {
                    retain()
                } else if current.canRequestAutomaticDeletion, !cancelRequested,
                          !current.targets(in: store.items).isEmpty {
                    await requestRemoval(only: current.targets(in: store.items))
                    return
                }
            }
            stage = .finished
        }
    }

    private func requestRemoval(only pending: Set<UUID>? = nil) async {
        guard stage != .deleting, !Task.isCancelled, !targets.isEmpty else { return }
        stage = .deleting
        warning = nil
        let ids = pending.map { targets.intersection($0) } ?? targets
        do {
            let report = try await store.deleteOriginals(for: ids)
            deleted += report.deleted
            if !report.skipped.isEmpty { warning = report.skipped.joined(separator: "\n") }
        } catch {
            let ns = error as NSError
            if (ns.domain == PHPhotosErrorDomain && ns.code == PHPhotosError.Code.userCancelled.rawValue) ||
                (ns.domain == NSCocoaErrorDomain && ns.code == NSUserCancelledError) {
                warning = L("已取消删除原件。本地副本已保留。")
            } else { warning = error.localizedDescription }
        }
        stage = .finished
    }

    private func saveFiles(_ urls: [URL]) async -> VaultImportResult {
        var out = VaultImportResult()
        failedFiles = []
        for (index, url) in urls.enumerated() {
            guard !Task.isCancelled, store.isLoaded, !cancelRequested else {
                failedFiles.append(contentsOf: urls[index...])
                out.cancelled = true
                break
            }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let kind: VaultMediaKind = UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true ? .video : .photo
                let saved = try await store.importFile(url, kind: kind, album: album, fromFiles: true)
                if saved.duplicate { out.duplicateIDs.append(saved.id) }
                else { out.importedIDs.append(saved.id) }
            } catch {
                failedFiles.append(url)
                out.failures.append("\(url.lastPathComponent) · \(error.localizedDescription)")
            }
            fileProgress += 1
        }
        return out
    }
}

private struct ImportPreview: View {
    let selection: PhotosPickerItem
    let fallback: UIImage?
    @State private var preview: UIImage?
    private var video: Bool { selection.supportedContentTypes.contains { $0.conforms(to: .movie) } }
    var body: some View {
        RoundedRectangle(cornerRadius: 11).fill(Sky.soft).aspectRatio(1, contentMode: .fit)
            .overlay {
                if let preview = preview ?? fallback { Image(uiImage: preview).resizable().scaledToFill() }
                else { Image(systemName: video ? "video" : "photo").foregroundStyle(.secondary) }
            }
            .overlay(alignment: .bottomTrailing) {
                if video { Image(systemName: "play.fill").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(6) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .task(id: selection) {
                let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                guard status == .authorized || status == .limited,
                      let id = selection.itemIdentifier,
                      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return }
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = false
                PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 225, height: 225),
                    contentMode: .aspectFill, options: options) { image, _ in
                        if let image { Task { @MainActor in preview = image } }
                }
            }
    }
}

struct ImportFan: View {
    let items: [VaultItem]
    let success: Bool
    var body: some View {
        ZStack {
            ForEach(Array(items.indices.reversed()), id: \.self) { j in
                let offset: CGFloat = j == 0 ? 0 : (j == 1 ? -1 : 1)
                VaultGridCell(item: items[j])
                    .frame(width: 106, height: 106).clipShape(RoundedRectangle(cornerRadius: 13))
                    .padding(4).background(Sky.paper, in: RoundedRectangle(cornerRadius: 17))
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 5)
                    .rotationEffect(.degrees(Double(offset) * 11))
                    .offset(x: offset * 72, y: j == 0 ? -7 : 7)
            }
            Image(systemName: success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 40)).symbolRenderingMode(.palette)
                .foregroundStyle(.white, success ? Sky.blue : Color.orange)
                .offset(y: 56)
        }.frame(height: 163).padding(.top, 16)
    }
}
