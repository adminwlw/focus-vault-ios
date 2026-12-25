import Foundation
import ImageIO
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
import UIKit
import AVFoundation
import CryptoKit

// Each preview or share owns a separate temporary directory.
struct VaultExport: Identifiable {
    struct File: Sendable {
        let url: URL
        let kind: VaultMediaKind
        let capturedAt: Date?
    }

    fileprivate let folder: URL
    let files: [File]
    var urls: [URL] { files.map(\.url) }
    var id: URL { folder }

    func cleanup() {
        try? FileManager.default.removeItem(at: folder)
    }
}

@MainActor
final class VaultStore: ObservableObject {
    private let fileManager: FileManager
    private let rootURL: URL
    private let mediaURL: URL
    private let thumbnailURL: URL
    private let indexURL: URL
    private let exportURL: URL
    private var installationID: Data?
    private var firstThumbnails: [UUID: Data] = [:]
    private var maintenance: Task<Void, Never>?
    private var sessionID = UUID()
    private var importTask: Task<VaultImportResult, Never>?
    private var failedSelections: [PhotosPickerItem] = []
    private var lastImportAlbum: String?

    @Published private(set) var items: [VaultItem] = [] {
        didSet { activeItems = items.filter { $0.deletedAt == nil }.sorted { $0.importedAt > $1.importedAt } }
    }
    private(set) var activeItems: [VaultItem] = []
    @Published private(set) var albums: [String] = []
    @Published private(set) var isLoaded = false
    @Published private(set) var isBusy = false
    @Published private(set) var importProgress: VaultImportProgress?
    @Published private(set) var retryCount = 0
    @Published var errorMessage: String?

    init(fileManager: FileManager = .default, directory: URL? = nil) {
        self.fileManager = fileManager
        rootURL = directory ?? VaultLocalState.location(in: fileManager)
        mediaURL = rootURL.appendingPathComponent("Media", isDirectory: true)
        thumbnailURL = rootURL.appendingPathComponent("Thumbnails", isDirectory: true)
        indexURL = rootURL.appendingPathComponent("index.vault")
        exportURL = fileManager.temporaryDirectory.appendingPathComponent("FocusVaultExports", isDirectory: true)
        try? fileManager.removeItem(at: exportURL)
        PickedVaultFile.cleanupInterruptedCopies()
    }

    var deletedItems: [VaultItem] {
        items.filter { $0.deletedAt != nil }.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var pendingOriginalItems: [VaultItem] {
        activeItems.filter { $0.originalState != .notInLibrary && $0.originalState != .deletionSucceeded && $0.originalState != .retained }
    }

    #if DEBUG
    func unlock(using key: Data) throws {
        lock()
        publish(try LocalVaultFiles.load(root: rootURL, key: key))
    }
    #endif

    func open(using key: Data) async throws {
        // The previous lock already cleared exports and published the empty state.
        if isLoaded || isBusy || installationID != nil { lock() }
        sessionID = UUID()
        let opening = sessionID
        let root = rootURL
        let index = try await VaultMediaFile.run { try LocalVaultFiles.load(root: root, key: key) }
        try Task.checkCancellation()
        guard sessionID == opening else { throw CancellationError() }
        publish(index)
    }

    private func publish(_ index: VaultIndex) {
        installationID = index.installationID
        items = index.items
        albums = index.albums
        isLoaded = true
        let session = sessionID
        let root = rootURL
        let snapshot = index.items
        let cutoff = Date()
        maintenance = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 750_000_000) } catch { return }
            guard let self, self.sessionID == session, !Task.isCancelled else { return }
            do { try self.purgeExpiredTrash() } catch { self.errorMessage = error.localizedDescription }
            guard !snapshot.isEmpty else { return }
            await Task.detached(priority: .utility) {
                LocalVaultFiles.cleanStaleFiles(root: root, items: snapshot, before: cutoff)
            }.value
        }
    }

    func lock() {
        firstThumbnails.removeAll()
        maintenance?.cancel()
        maintenance = nil
        importTask?.cancel()
        importTask = nil
        importProgress = nil
        failedSelections = []
        lastImportAlbum = nil
        retryCount = 0
        sessionID = UUID()
        isBusy = false
        items = []
        albums = []
        installationID = nil
        isLoaded = false
        errorMessage = nil
        try? fileManager.removeItem(at: exportURL)
    }

    func importSelections(_ selections: [PhotosPickerItem], toAlbum album: String? = nil, preferOriginals: Bool = false) async -> VaultImportResult {
        guard !selections.isEmpty, isLoaded, !isBusy else { return VaultImportResult() }
        let importSession = sessionID
        isBusy = true
        failedSelections = []
        retryCount = 0
        lastImportAlbum = album
        importProgress = VaultImportProgress(total: selections.count)
        let task = Task { await performImport(selections, album: album, session: importSession, preferOriginals: preferOriginals) }
        importTask = task
        let result = await task.value
        if sessionID == importSession {
            isBusy = false
            importProgress = nil
            importTask = nil
            retryCount = failedSelections.count
        }
        return result
    }

    func cancelImport() {
        importProgress?.cancelling = true
        importTask?.cancel()
    }

    func retryImport(preferOriginals: Bool) async -> VaultImportResult {
        await importSelections(failedSelections, toAlbum: lastImportAlbum, preferOriginals: preferOriginals)
    }

    private func performImport(_ selections: [PhotosPickerItem], album: String?, session: UUID, preferOriginals: Bool) async -> VaultImportResult {
        var result = VaultImportResult()
        let canReadOriginals = preferOriginals ? await requestPhotoLibraryReadWriteAccess() : false
        for (index, selection) in selections.enumerated() {
            guard isLoaded, sessionID == session else { result.cancelled = true; return result }
            if Task.isCancelled {
                failedSelections.append(contentsOf: selections[index...])
                result.cancelled = true
                break
            }
            importProgress?.currentName = L("正在读取第 %@ / %@ 项", String(describing: index + 1), String(describing: selections.count))
            do {
                let file: PickedVaultFile
                if canReadOriginals, let id = selection.itemIdentifier,
                   let original = try? await Self.originalPhoto(id) {
                    file = original
                } else if !Task.isCancelled, let picked = try await selection.loadTransferable(type: PickedVaultFile.self) {
                    file = picked
                } else {
                    try Task.checkCancellation()
                    throw ValidationError(L("系统未提供可读取的文件。"))
                }
                defer { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                try Task.checkCancellation()
                guard isLoaded, sessionID == session else { result.cancelled = true; return result }
                importProgress?.currentName = file.url.lastPathComponent
                let kind: VaultMediaKind = selection.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) ? .video : .photo
                let imported = try await importFile(file.url, kind: kind, album: album, sourceIdentifier: selection.itemIdentifier)
                if imported.duplicate { result.duplicateIDs.append(imported.id) }
                else { result.importedIDs.append(imported.id) }
            } catch is CancellationError {
                if sessionID == session { failedSelections.append(contentsOf: selections[index...]) }
                result.cancelled = true
                break
            } catch {
                guard sessionID == session else { result.cancelled = true; return result }
                failedSelections.append(selection)
                result.failures.append(L("第 %@ 项：%@", String(describing: index + 1), String(describing: error.localizedDescription)))
            }
            if sessionID == session { importProgress?.completed = index + 1 }
        }
        return result
    }

    func importFile(_ source: URL, kind: VaultMediaKind, album: String? = nil,
                    sourceIdentifier: String? = nil, fromFiles: Bool = false) async throws -> (id: UUID, duplicate: Bool) {
        guard isLoaded else { throw ValidationError(L("请先解锁私人空间。")) }
        let album = try album.map { try validAlbumName($0) }
        let session = sessionID
        let sourceSize = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        let capacity = try? rootURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        let disk = try? fileManager.attributesOfFileSystem(forPath: rootURL.path)
        let available = capacity?.volumeAvailableCapacityForImportantUsage ?? (disk?[.systemFreeSize] as? NSNumber)?.int64Value
        if let available, Int64(sourceSize) > max(0, (available - 64 * 1_024 * 1_024) / 2) {
            throw ValidationError(L("储存空间不足，原件已保留。请释放空间后重试。"))
        }
        let info = try await VaultMediaFile.run { try VaultMediaFile.inspect(source, kind: kind) }
        guard sessionID == session, isLoaded else { throw CancellationError() }
        // Older indexes have no fingerprint; compare only candidates of the same size and type.
        for candidate in items.filter({ $0.mediaKind == kind && $0.byteCount == info.size }) {
            if let known = candidate.contentDigest, known != info.digest { continue }
            let file = mediaFileURL(for: candidate)
            let hash: String
            do { hash = try await VaultMediaFile.run { try VaultMediaFile.digest(file) } }
            catch is CancellationError { throw CancellationError() }
            catch { continue }
            guard sessionID == session, isLoaded else { throw CancellationError() }
            if hash == info.digest {
                var updated = items
                if let index = updated.firstIndex(where: { $0.id == candidate.id }) {
                    updated[index].contentDigest = hash
                    updated[index].deletedAt = nil
                    // Restoring a duplicate never moves it or replaces its original asset identifier.
                }
                try commit(updated, albums: albums)
                return (candidate.id, true)
            }
        }
        let item = VaultItem(id: UUID(), originalName: source.lastPathComponent,
                             importedAt: Date(), capturedAt: info.capturedAt, mediaKind: kind,
                             byteCount: info.size, albumName: album, isFavorite: false, deletedAt: nil,
                             contentDigest: info.digest, sourceIdentifier: sourceIdentifier,
                             originalState: fromFiles ? .notInLibrary : (sourceIdentifier == nil ? .unknown : .kept),
                             originalCheckedAt: Date(), videoDuration: info.duration)
        let destination = mediaFileURL(for: item)
        do {
            let writtenDigest = try await VaultMediaFile.run { try VaultMediaFile.copyVerified(source, to: destination) }
            guard sessionID == session, isLoaded else { throw CancellationError() }
            guard writtenDigest == info.digest else { throw ValidationError(L("导入期间文件发生变化，原件已保留。")) }
            if let thumbnail = info.thumbnail {
                try protectedWrite(thumbnail, to: thumbnailFileURL(for: item.id))
            }
            try commit(items + [item], albums: albums + (album.map { [$0] } ?? []))
            return (item.id, false)
        } catch {
            try? fileManager.removeItem(at: destination)
            try? fileManager.removeItem(at: thumbnailFileURL(for: item.id))
            throw error
        }
    }

    func requestPhotoLibraryReadWriteAccess() async -> Bool {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if current == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        } else {
            status = current
        }
        return status == .authorized || status == .limited
    }

    func keepOriginals(for ids: Set<UUID>) throws {
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) && updated[index].deletedAt == nil {
            guard updated[index].originalState != .deletionSucceeded, updated[index].originalState != .notInLibrary else { continue }
            updated[index].originalState = .retained
            updated[index].originalCheckedAt = Date()
        }
        try commit(updated, albums: albums)
    }

    // Prefer original bytes for ordinary photos. A picker representation can be transcoded.
    private static func originalPhoto(_ id: String) async throws -> PickedVaultFile? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
              asset.mediaType == .image, !asset.mediaSubtypes.contains(.photoLive),
              asset.burstIdentifier == nil else { return nil }
        let resources = PHAssetResource.assetResources(for: asset)
        guard resources.count == 1, let resource = resources.first, resource.type == .photo else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultImport-" + UUID().uuidString)
        let name = URL(fileURLWithPath: resource.originalFilename).lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", name != "/" else { return nil }
        let file = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do {
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options) { error in
                    if let error { continuation.resume(throwing: error) }
                    else { continuation.resume() }
                }
            }
            try Task.checkCancellation()
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: file.path)
            return PickedVaultFile(url: file)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    // A picker can return a rendered image, a transcoded video or only the still of a Live Photo.
    // Deletion requires an exact match with a single original resource, including its full byte stream.
    private static func matchesOriginal(_ asset: PHAsset, item: VaultItem) async throws -> Bool {
        let resources = PHAssetResource.assetResources(for: asset)
        guard resources.count == 1, let resource = resources.first,
              !asset.mediaSubtypes.contains(.photoLive), asset.burstIdentifier == nil,
              (item.mediaKind == .photo && resource.type == .photo) ||
              (item.mediaKind == .video && resource.type == .video),
              let expected = item.contentDigest else { return false }
        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true
        let bytes = OriginalDigest()
        return try await withCheckedThrowingContinuation { continuation in
            PHAssetResourceManager.default().requestData(for: resource, options: options) { chunk in
                bytes.append(chunk)
            } completionHandler: { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume(returning: bytes.matches(expected)) }
            }
        }
    }

    func verifiedLocalOriginals(_ targets: [VaultItem]) async throws -> ([VaultItem], OriginalRemovalReport) {
        let session = sessionID
        var valid: [VaultItem] = []
        var report = OriginalRemovalReport()
        let counts = Dictionary(grouping: targets, by: { $0.sourceIdentifier })
        for item in targets {
            try Task.checkCancellation()
            guard isLoaded, sessionID == session else { throw CancellationError() }
            guard let source = item.sourceIdentifier, !source.isEmpty, counts[source]?.count == 1,
                  item.originalState != .deletionSucceeded, item.originalState != .notInLibrary else {
                report.skip(item, "原件标识缺失或重复")
                continue
            }
            let file = mediaFileURL(for: item)
            let hash = try? await VaultMediaFile.run { try VaultMediaFile.digest(file) }
            try Task.checkCancellation()
            guard isLoaded, sessionID == session else { throw CancellationError() }
            guard let expected = item.contentDigest, hash == expected else {
                report.skip(item, "本地副本校验失败")
                continue
            }
            valid.append(item)
        }
        return (valid, report)
    }

    @discardableResult
    func deleteOriginals(for ids: Set<UUID>) async throws -> OriginalRemovalReport {
        let session = sessionID
        let targets = activeItems.filter { ids.contains($0.id) }
        guard isLoaded, !targets.isEmpty, targets.count == ids.count else {
            throw ValidationError(L("部分项目无法定位，请在系统「照片」中核对。"))
        }
        let (valid, initial) = try await verifiedLocalOriginals(targets)
        var report = initial
        guard !valid.isEmpty else { throw ValidationError(report.skipped.joined(separator: "\n")) }
        guard await requestPhotoLibraryReadWriteAccess() else {
            throw ValidationError(L("没有照片库修改权限，未删除系统原件。"))
        }
        guard sessionID == session, isLoaded else { throw CancellationError() }
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: valid.compactMap(\.sourceIdentifier), options: nil)
        var lookup: [String: PHAsset] = [:]
        for i in 0..<assets.count {
            let asset = assets.object(at: i)
            lookup[asset.localIdentifier] = asset
        }
        var matching: [PHAsset] = []
        for item in valid {
            try Task.checkCancellation()
            guard sessionID == session, isLoaded else { throw CancellationError() }
            guard let id = item.sourceIdentifier, let asset = lookup[id], asset.canPerform(.delete) else {
                report.skip(item, "原件不可访问或没有删除权限")
                continue
            }
            do {
                if try await Self.matchesOriginal(asset, item: item) { matching.append(asset) }
                else { report.skip(item, "副本与原件不完全一致，或包含实况、连拍、编辑内容") }
            } catch is CancellationError { throw CancellationError() }
            catch { report.skip(item, "读取原件失败，请检查网络后重试") }
        }
        try Task.checkCancellation()
        guard sessionID == session, isLoaded else { throw CancellationError() }
        guard !matching.isEmpty else { throw ValidationError(report.skipped.joined(separator: "\n")) }
        let verified = matching
        try Task.checkCancellation()
        guard isLoaded, session == sessionID, targets.allSatisfy({ items.contains($0) }) else { throw CancellationError() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHPhotoLibrary.shared().performChanges({
                PHAssetChangeRequest.deleteAssets(verified as NSArray)
            }) { success, error in
                if success { continuation.resume() }
                else { continuation.resume(throwing: error ?? ValidationError(L("系统未完成删除，请到「照片」核对。"))) }
            }
        }
        guard sessionID == session, isLoaded else { throw CancellationError() }
        let deleted = Set(verified.map(\.localIdentifier))
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) && updated[index].sourceIdentifier.map(deleted.contains) == true {
            updated[index].originalState = .deletionSucceeded
            updated[index].originalCheckedAt = Date()
        }
        do { try commit(updated, albums: albums) }
        catch { throw ValidationError(L("系统已完成删除请求，但处理记录未能保存，请手动核对系统照片。")) }
        report.deleted = deleted.count
        return report
    }

    func checkOriginals() async throws {
        let session = sessionID
        guard await requestPhotoLibraryReadWriteAccess() else {
            throw ValidationError(L("没有照片库权限，原件状态仍未确认。"))
        }
        guard sessionID == session, isLoaded else { return }
        let identifiers = items.compactMap(\.sourceIdentifier)
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var found = Set<String>()
        fetched.enumerateObjects { asset, _, _ in found.insert(asset.localIdentifier) }
        var updated = items
        for index in updated.indices where updated[index].sourceIdentifier != nil {
            let present = found.contains(updated[index].sourceIdentifier!)
            if updated[index].originalState == .retained { continue }
            if present { updated[index].originalState = .kept }
            else if updated[index].originalState != .deletionSucceeded { updated[index].originalState = .unknown }
            updated[index].originalCheckedAt = Date()
        }
        try commit(updated, albums: albums)
    }

    func editMetadata(_ id: UUID, name: String, note: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.count <= 80, !name.contains(where: \.isNewline), note.count <= 2_000 else {
            throw ValidationError(L("名称最多 80 个字符，备注最多 2000 个字符。"))
        }
        try update(id) {
            $0.displayName = name.isEmpty ? nil : name
            $0.note = note.isEmpty ? nil : note
        }
    }

    func importCapturedImage(_ image: UIImage, toAlbum album: String? = nil) throws {
        guard let data = image.jpegData(compressionQuality: 0.94) else {
            throw ValidationError(L("无法读取刚拍摄的照片。"))
        }
        try importData(data, kind: .photo, originalName: L("相机拍摄.jpg"), capturedAt: Date(), album: album, originalState: .notInLibrary)
    }

    @discardableResult
    func importData(
        _ data: Data,
        kind: VaultMediaKind,
        originalName: String,
        capturedAt: Date? = nil,
        album: String? = nil,
        originalState: OriginalState? = nil
    ) throws -> UUID {
        guard isLoaded else { throw ValidationError(L("私人空间尚未解锁。")) }
        guard !data.isEmpty else { throw ValidationError(L("导入项目为空。")) }
        let decodedImage = kind == .photo ? UIImage(data: data) : nil
        if kind == .photo, decodedImage == nil { throw ValidationError(L("照片格式无法读取。")) }
        var item = VaultItem(
            id: UUID(),
            originalName: originalName,
            importedAt: Date(),
            capturedAt: capturedAt,
            mediaKind: kind,
            byteCount: data.count,
            albumName: album,
            isFavorite: false,
            deletedAt: nil,
            contentDigest: SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined(),
            originalState: originalState,
            originalCheckedAt: originalState == nil ? nil : Date()
        )
        let mediaFile = mediaFileURL(for: item)
        do {
            try protectedWrite(data, to: mediaFile)
            let stored = try Data(contentsOf: mediaFile)
            guard stored == data else { throw ValidationError(L("写入后的媒体校验失败。")) }
            if let decodedImage, let thumbnail = thumbnailData(from: decodedImage) {
                try protectedWrite(
                    thumbnail,
                    to: thumbnailFileURL(for: item.id)
                )
            }
            if kind == .video { item.videoDuration = try createVideoThumbnail(mediaFile, id: item.id) }
            try commit(items + [item], albums: albums + (album.map { [$0] } ?? []))
            return item.id
        } catch {
            try? fileManager.removeItem(at: mediaFile)
            try? fileManager.removeItem(at: thumbnailFileURL(for: item.id))
            throw error
        }
    }

    func data(for item: VaultItem) throws -> Data {
        guard isLoaded else { throw ValidationError(L("私人空间尚未解锁。")) }
        let data = try Data(contentsOf: mediaFileURL(for: item))
        if let expected = item.contentDigest {
            guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected else { throw AppSecurityError.invalidCiphertext }
        }
        return data
    }

    func prepareFirstThumbnails() async {
        let session = sessionID
        let files = activeItems.prefix(12).map { ($0.id, thumbnailFileURL(for: $0.id)) }
        let cached = try? await VaultMediaFile.run {
            var result: [UUID: Data] = [:]
            var remaining = 4 * 1024 * 1024
            for (id, url) in files {
                try Task.checkCancellation()
                guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size > 0, size <= remaining, let data = try? Data(contentsOf: url) else { continue }
                result[id] = data
                remaining -= data.count
            }
            return result
        }
        guard !Task.isCancelled, session == sessionID, isLoaded else { return }
        firstThumbnails = cached ?? [:]
    }

    func thumbnailData(for item: VaultItem) async throws -> Data {
        guard isLoaded else { throw CancellationError() }
        if let data = firstThumbnails.removeValue(forKey: item.id) { return data }
        let session = sessionID
        let url = thumbnailFileURL(for: item.id)
        let original = mediaFileURL(for: item)
        let bytes = try await VaultMediaFile.run {
            if let data = try? Data(contentsOf: url) { return data }
            guard item.mediaKind == .photo else { throw ValidationError(L("视频尚无预览图。")) }
            return try Data(contentsOf: original)
        }
        try Task.checkCancellation()
        guard sessionID == session, isLoaded else { throw CancellationError() }
        return bytes
    }

    func previewURL(for item: VaultItem) throws -> URL {
        guard isLoaded, items.contains(where: { $0.id == item.id }) else { throw CancellationError() }
        return mediaFileURL(for: item)
    }

    func exportFiles(_ ids: Set<UUID>) async throws -> VaultExport {
        guard isLoaded else { throw ValidationError(L("请先解锁私人空间。")) }
        let session = sessionID
        let targets = items.filter { ids.contains($0.id) }
        guard !ids.isEmpty, targets.count == ids.count else {
            throw ValidationError(L("所选项目已发生变化，请重新选择。"))
        }
        try Task.checkCancellation()
        let folder = exportURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete])
        var files: [VaultExport.File] = []
        do {
            for item in targets {
                let source = mediaFileURL(for: item)
                let originalExtension = URL(fileURLWithPath: item.originalName).pathExtension
                let base = URL(fileURLWithPath: item.title).deletingPathExtension().lastPathComponent
                let name = String(base.prefix(80)) + "-" + String(item.id.uuidString.prefix(8))
                let output = folder.appendingPathComponent(name).appendingPathExtension(originalExtension)
                let hash = try await VaultMediaFile.run { try VaultMediaFile.copyVerified(source, to: output) }
                if let expected = item.contentDigest, expected != hash { throw AppSecurityError.invalidCiphertext }
                try Task.checkCancellation()
                guard sessionID == session, isLoaded else { throw CancellationError() }
                let size = try output.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, fileManager.isReadableFile(atPath: output.path) else {
                    throw ValidationError(L("无法读取导出文件，请重试。"))
                }
                files.append(.init(url: output, kind: item.mediaKind, capturedAt: item.capturedAt))
            }
            return VaultExport(folder: folder, files: files)
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    func saveToPhotos(_ ids: Set<UUID>, using library: VaultPhotoLibrary = .system,
                      onCommit: () -> Void = {}) async throws {
        guard isLoaded, !ids.isEmpty else { throw CancellationError() }
        let session = sessionID
        try Task.checkCancellation()
        let authorized = await library.requestAddAccess()
        try Task.checkCancellation()
        guard isLoaded, session == sessionID else { throw CancellationError() }
        guard authorized else { throw VaultPhotoAccessDenied() }

        let export = try await exportFiles(ids)
        defer { export.cleanup() }
        try Task.checkCancellation()
        guard isLoaded, session == sessionID else { throw CancellationError() }
        // Once submitted, PhotoKit owns the transaction. Keep its source files
        // available until it returns, and never retry a write automatically.
        onCommit()
        try await library.save(export.files)
        guard isLoaded, session == sessionID else { throw CancellationError() }
    }

    func toggleFavorite(_ item: VaultItem) throws {
        try update(item.id) { $0.isFavorite.toggle() }
    }

    func assign(_ item: VaultItem, toAlbum album: String?) throws {
        try assign([item.id], toAlbum: album)
    }

    func assign(_ ids: Set<UUID>, toAlbum album: String?) throws {
        let cleaned = try album.map { try validAlbumName($0) }
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) {
            if updated[index].albumName != cleaned { updated[index].isAlbumCover = nil }
            updated[index].albumName = cleaned
        }
        try commit(updated, albums: albums + (cleaned.map { [$0] } ?? []))
    }

    @discardableResult
    func createAlbum(_ name: String, moving ids: Set<UUID> = []) throws -> String {
        let cleaned = try validAlbumName(name)
        guard !albums.contains(where: { $0.localizedCaseInsensitiveCompare(cleaned) == .orderedSame }) else {
            throw ValidationError(L("已存在同名相册，请换一个名称。"))
        }
        try assign(ids, toAlbum: cleaned)
        return cleaned
    }

    func setCover(_ item: VaultItem) throws {
        guard let album = item.albumName, albums.contains(album),
              items.contains(where: { $0.id == item.id && $0.albumName == album && $0.deletedAt == nil }) else {
            throw ValidationError(L("请先将项目移入相册。"))
        }
        var updated = items
        for index in updated.indices where updated[index].albumName == album {
            updated[index].isAlbumCover = updated[index].id == item.id ? true : nil
        }
        try commit(updated, albums: albums)
    }

    func renameAlbum(_ name: String, to newName: String) throws {
        let cleaned = try validAlbumName(newName)
        guard albums.contains(name) else { throw ValidationError(L("相册不存在。")) }
        guard !albums.contains(where: { $0 != name && $0.localizedCaseInsensitiveCompare(cleaned) == .orderedSame }) else {
            throw ValidationError(L("已存在同名相册。"))
        }
        var updated = items
        for index in updated.indices where updated[index].albumName == name { updated[index].albumName = cleaned }
        try commit(updated, albums: albums.map { $0 == name ? cleaned : $0 })
    }

    func deleteAlbum(_ name: String) throws {
        var updated = items
        for index in updated.indices where updated[index].albumName == name {
            updated[index].albumName = nil
            updated[index].isAlbumCover = nil
        }
        try commit(updated, albums: albums.filter { $0 != name })
    }

    private func validAlbumName(_ name: String) throws -> String {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 40, !cleaned.contains(where: \.isNewline) else {
            throw ValidationError(L("相册名称请输入 1–40 个字符。"))
        }
        return cleaned
    }

    func setFavorite(_ ids: Set<UUID>, value: Bool) throws {
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) {
            updated[index].isFavorite = value
        }
        try commit(updated, albums: albums)
    }

    func moveToTrash(_ item: VaultItem) throws {
        try update(item.id) { $0.deletedAt = Date() }
    }

    func moveToTrash(_ ids: Set<UUID>) throws {
        let deletedAt = Date()
        var updated = items
        for index in updated.indices where ids.contains(updated[index].id) {
            updated[index].deletedAt = deletedAt
        }
        try commit(updated, albums: albums)
    }

    func restore(_ item: VaultItem) throws {
        try update(item.id) { $0.deletedAt = nil }
    }

    func deletePermanently(_ item: VaultItem) throws {
        try removePermanently([item])
    }

    func emptyTrash() throws {
        try removePermanently(deletedItems)
    }

    func restoreAllTrash() throws {
        var updated = items
        for index in updated.indices { updated[index].deletedAt = nil }
        try commit(updated, albums: albums)
    }

    private func removePermanently(_ removing: [VaultItem]) throws {
        let ids = Set(removing.map(\.id))
        guard removing.allSatisfy({ $0.deletedAt != nil }) else { throw ValidationError(L("请先移到最近删除。")) }
        // Persist the index first; a failed index write must never destroy referenced media.
        try commit(items.filter { !ids.contains($0.id) }, albums: albums)
        var failed = false
        for item in removing {
            for url in [mediaFileURL(for: item), thumbnailFileURL(for: item.id)] where fileManager.fileExists(atPath: url.path) {
                do { try fileManager.removeItem(at: url) } catch { failed = true }
            }
        }
        if failed { throw ValidationError(L("项目已移出列表，部分本地文件未能清理；下次解锁时会重试。")) }
    }

    private func update(_ id: UUID, mutation: (inout VaultItem) -> Void) throws {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        var updated = items
        mutation(&updated[index])
        try commit(updated, albums: albums)
    }

    private func commit(_ updated: [VaultItem], albums updatedAlbums: [String]) throws {
        guard isLoaded, let installationID else { throw ValidationError(L("私人空间尚未解锁。")) }
        let sortedAlbums = Array(Set(updatedAlbums)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let plaintext = try JSONEncoder().encode(VaultIndex(installationID: installationID, items: updated, albums: sortedAlbums))
        try protectedWrite(plaintext, to: indexURL)
        items = updated
        albums = sortedAlbums
    }

    private func purgeExpiredTrash() throws {
        let cutoff = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        let expired = items.filter { ($0.deletedAt ?? .distantFuture) < cutoff }
        guard !expired.isEmpty else { return }
        try removePermanently(expired)
    }

    private func protectedWrite(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        try fileManager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    private func mediaFileURL(for item: VaultItem) -> URL {
        mediaURL.appendingPathComponent(LocalVaultFiles.name(item))
    }

    private func thumbnailFileURL(for id: UUID) -> URL {
        thumbnailURL.appendingPathComponent(id.uuidString + ".jpg")
    }

    private func thumbnailData(from image: UIImage) -> Data? {
        let maximum: CGFloat = 512
        let ratio = min(maximum / image.size.width, maximum / image.size.height, 1)
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.jpegData(withCompressionQuality: 0.82) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    @discardableResult
    private func createVideoThumbnail(_ url: URL, id: UUID) throws -> Double? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 512, height: 512)
        // A missing preview does not invalidate a successfully copied video.
        if let frame = try? generator.copyCGImage(at: .zero, actualTime: nil),
           let thumbnail = UIImage(cgImage: frame).jpegData(compressionQuality: 0.82) {
            try protectedWrite(thumbnail, to: thumbnailFileURL(for: id))
        }
        let duration = CMTimeGetSeconds(asset.duration)
        return duration.isFinite && duration > 0 ? duration : nil
    }

    private func capturedDate(from data: Data) -> Date? {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
            let value = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: value)
    }
}

private final class OriginalDigest: @unchecked Sendable {
    private let mutex = NSLock()
    private var hash = SHA256()

    func append(_ data: Data) {
        mutex.lock()
        defer { mutex.unlock() }
        hash.update(data: data)
    }

    func matches(_ expected: String) -> Bool {
        mutex.lock()
        defer { mutex.unlock() }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == expected
    }
}
