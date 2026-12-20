import XCTest
import UIKit
import AVFoundation
@testable import FocusVault

@MainActor
final class VaultUpgradeTests: XCTestCase {
    private func photo(_ color: UIColor = .purple) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).pngData { context in
            color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
    }

    func testFileImportDeduplicatesPersistsMetadataAndRestoresTrash() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let key = try CryptoBox.randomData(count: 32)
        let store = VaultStore(directory: root.appendingPathComponent("vault"))
        try store.unlock(using: key)
        defer { store.lock() }
        let source = root.appendingPathComponent("original.png")
        let bytes = photo()
        try bytes.write(to: source)
        let first = try await store.importFile(source, kind: .photo, album: "生活", sourceIdentifier: "source-photo")
        XCTAssertFalse(first.duplicate)
        XCTAssertNil(store.items[0].isChunked)
        let local = try store.previewURL(for: store.items[0])
        XCTAssertEqual(try Data(contentsOf: local), bytes)
        let thumb = try await store.thumbnailData(for: store.items[0])
        XCTAssertNotNil(UIImage(data: thumb))
        let index = try Data(contentsOf: root.appendingPathComponent("vault/index.vault"))
        XCTAssertEqual(try JSONDecoder().decode(VaultIndex.self, from: index).version, 4)
        try store.editMetadata(first.id, name: "周末", note: "海边散步")
        try store.moveToTrash(store.items[0])
        let again = try await store.importFile(source, kind: .photo, album: "家人", sourceIdentifier: "source-photo")
        XCTAssertTrue(again.duplicate)
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertEqual(store.activeItems.count, 1)
        store.lock()
        try store.unlock(using: key)
        XCTAssertEqual(store.items[0].title, "周末")
        XCTAssertEqual(store.items[0].note, "海边散步")
        XCTAssertEqual(store.items[0].albumName, "生活")
        XCTAssertEqual(store.items[0].originalState, .kept)
        XCTAssertEqual(store.pendingOriginalItems.count, 1)
        XCTAssertEqual(try store.data(for: store.items[0]), bytes)
        let exported = try await store.exportFiles([first.id])
        let file = try XCTUnwrap(exported.urls.first)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let another = try await store.exportFiles([first.id])
        XCTAssertNotEqual(another.id, exported.id)
        exported.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(another.urls.first)), bytes)
        another.cleanup()
        for missing in [Set<UUID>(), Set([first.id, UUID()])] {
            do {
                _ = try await store.exportFiles(missing)
                XCTFail("Empty or partial exports must not open a share sheet")
            } catch is ValidationError {}
        }
    }

    func testDirectSaveSubmitsOneBatchAndRetainsVaultItems() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1_680_000_000)
        let first = photo(.purple), second = photo(.yellow)
        let a = try store.importData(first, kind: .photo, originalName: "a.png", capturedAt: date)
        let b = try store.importData(second, kind: .photo, originalName: "b.png")
        let original = store.items
        var commits = 0
        var writes = 0
        var urls: [URL] = []
        let library = VaultPhotoLibrary(requestAddAccess: { true }, save: { files in
            writes += 1
            XCTAssertEqual(commits, 1)
            urls = files.map(\.url)
            XCTAssertEqual(files.map(\.kind), [.photo, .photo])
            XCTAssertEqual(files.first?.capturedAt, date)
            let bytes = try urls.map { try Data(contentsOf: $0) }
            XCTAssertEqual(bytes, [first, second])
        })
        try await store.saveToPhotos([a, b], using: library) { commits += 1 }
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(store.items, original)
        XCTAssertTrue(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    func testDirectSaveHonorsDenialAndLockAndCleansUpOnWriteFailure() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let id = try store.importData(photo(), kind: .photo, originalName: "test.png")
        let denied = VaultPhotoLibrary(requestAddAccess: { false }, save: { _ in XCTFail("Permission denied") })
        do {
            try await store.saveToPhotos([id], using: denied)
            XCTFail("Must report missing access")
        } catch is VaultPhotoAccessDenied {}

        var temp: URL?
        let failing = VaultPhotoLibrary(requestAddAccess: { true }, save: { files in
            temp = files.first?.url
            throw ValidationError("Write failed")
        })
        do {
            try await store.saveToPhotos([id], using: failing)
            XCTFail("Must not report success on a failed write")
        } catch is ValidationError {}
        let file = try XCTUnwrap(temp)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.activeItems.map(\.id), [id])

        let locked = VaultPhotoLibrary(requestAddAccess: { store.lock(); return true },
                                       save: { _ in XCTFail("Vault locked") })
        do {
            try await store.saveToPhotos([id], using: locked)
            XCTFail("Must stop after locking")
        } catch is CancellationError {}
    }

    func testOnlyCompletedPhotoLibrarySaveShowsSuccess() {
        XCTAssertEqual(VaultShareNotice.result(activity: .saveToCameraRoll, completed: true, error: nil), .saved)
        XCTAssertNil(VaultShareNotice.result(activity: .saveToCameraRoll, completed: false, error: nil))
        XCTAssertNil(VaultShareNotice.result(activity: .airDrop, completed: true, error: nil))
        XCTAssertNil(VaultShareNotice.result(activity: nil, completed: false, error: nil))
        XCTAssertEqual(VaultShareNotice.result(activity: .saveToCameraRoll, completed: true,
                                               error: ValidationError("无法写入")), .failed)
    }

    func testLegacyFingerprintIsComparedBeforeAddingDuplicate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let key = try CryptoBox.randomData(count: 32)
        let store = VaultStore(directory: root)
        try store.unlock(using: key)
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let bytes = photo()
        try store.importData(bytes, kind: .photo, originalName: "legacy.png")
        var legacy = store.items[0]
        let current = try store.previewURL(for: legacy)
        let legacyFile = current.deletingPathExtension().appendingPathExtension("vault")
        try CryptoBox.seal(bytes, using: key).write(to: legacyFile)
        try FileManager.default.removeItem(at: current)
        legacy.contentDigest = nil
        try CryptoBox.seal(JSONEncoder().encode([legacy]), using: key).write(to: root.appendingPathComponent("index.vault"))
        store.lock()
        try store.unlock(using: key)
        let source = root.appendingPathComponent("again.png")
        try bytes.write(to: source)
        let result = try await store.importFile(source, kind: .photo)
        XCTAssertTrue(result.duplicate)
        XCTAssertEqual(store.items.count, 1)
        XCTAssertNotNil(store.items[0].contentDigest)
    }

    func testFailedFileCommitRemovesStagedMedia() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("index.vault"), withIntermediateDirectories: true)
        let source = root.appendingPathComponent("sample.png")
        try photo().write(to: source)
        do { _ = try await store.importFile(source, kind: .photo); XCTFail("Must reject failed index commit") }
        catch {}
        XCTAssertTrue(store.items.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Media").path).isEmpty)
    }

    func testSearchDatesNotesAndMetadataValidation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        try store.importData(photo(), kind: .photo, originalName: "source.png", album: "旅行")
        let id = store.items[0].id
        try store.editMetadata(id, name: "海边", note: "周末散步")
        let item = store.items[0]
        XCTAssertTrue(item.matches(query: "周末", dateScope: .all))
        XCTAssertTrue(item.matches(query: "旅行", dateScope: .week))
        XCTAssertFalse(item.matches(query: "工作", dateScope: .all))
        XCTAssertFalse(item.matches(query: "", dateScope: .all, day: Date().addingTimeInterval(-5 * 86_400)))
        XCTAssertFalse(item.matches(query: "", dateScope: .week, now: Date().addingTimeInterval(20 * 86_400)))
        XCTAssertThrowsError(try store.editMetadata(id, name: String(repeating: "长", count: 81), note: ""))
        XCTAssertEqual(store.items[0].title, "海边")
    }

    func testDamagedStoredFileCannotRequestOriginalDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("sample.png")
        try photo().write(to: source)
        let item = try await store.importFile(source, kind: .photo, sourceIdentifier: "fake-source")
        let encrypted = try store.previewURL(for: store.items[0])
        try Data("damaged".utf8).write(to: encrypted)
        do { try await store.deleteOriginals(for: [item.id]); XCTFail("Must fail before requesting Photos authorization") }
        catch {}
        XCTAssertEqual(store.items[0].originalState, .kept)
    }

    func testMixedOriginalBatchIsolatesMissingAndDamagedCopies() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.png")
        for (index, color) in [UIColor.red, .green, .blue, .purple].enumerated() {
            try photo(color).write(to: source)
            _ = try await store.importFile(source, kind: .photo, sourceIdentifier: "asset-\(index)")
        }
        let items = store.items
        let first = try store.previewURL(for: items[0])
        try Data([1]).write(to: first)
        try FileManager.default.removeItem(at: store.previewURL(for: items[2]))
        let (valid, report) = try await store.verifiedLocalOriginals(items)
        XCTAssertEqual(valid.map(\.id), [items[1].id, items[3].id])
        XCTAssertEqual(report.skipped.count, 2)
        XCTAssertEqual(report.deleted, 0)
        var duplicate = items[1]
        duplicate.id = UUID()
        let (unique, repeated) = try await store.verifiedLocalOriginals([items[1], duplicate, items[3]])
        XCTAssertEqual(unique.map(\.id), [items[3].id])
        XCTAssertEqual(repeated.skipped.count, 2)
        let partial = VaultImportResult(importedIDs: [items[1].id], duplicateIDs: [items[3].id], failures: ["failed"])
        XCTAssertTrue(partial.canRequestAutomaticDeletion)
        XCTAssertEqual(partial.targets(in: items), [items[1].id])
        XCTAssertFalse(VaultImportResult(duplicateIDs: [items[0].id]).canRequestAutomaticDeletion)
        XCTAssertFalse(VaultImportResult(importedIDs: [items[1].id], cancelled: true).canRequestAutomaticDeletion)
    }

    func testOnlyCurrentVerifiedNewMediaCanRequestDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("new.png")
        try photo().write(to: source)
        let saved = try await store.importFile(source, kind: .photo, sourceIdentifier: "picked")
        try photo(.red).write(to: source)
        let other = try await store.importFile(source, kind: .photo, sourceIdentifier: "other")
        var batch = VaultImportResult(importedIDs: [saved.id])
        XCTAssertTrue(batch.canRequestAutomaticDeletion)
        XCTAssertEqual(batch.targets(in: store.items), [saved.id])
        batch.failures = ["unavailable"]
        XCTAssertTrue(batch.canRequestAutomaticDeletion)
        batch.mergeRetry(VaultImportResult(duplicateIDs: [other.id]))
        XCTAssertTrue(batch.canRequestAutomaticDeletion)
        XCTAssertEqual(batch.targets(in: store.items), [saved.id])
        batch.duplicateIDs = []
        batch.cancelled = true
        XCTAssertFalse(batch.canRequestAutomaticDeletion)
        try store.moveToTrash([saved.id])
        XCTAssertTrue(batch.targets(in: store.items).isEmpty)
    }

    func testRetainChoiceAndCoverSurviveDuplicateAndReload() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        let key = try CryptoBox.randomData(count: 32)
        try store.unlock(using: key)
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("cover.png")
        try photo().write(to: source)
        let saved = try await store.importFile(source, kind: .photo, album: "海岸", sourceIdentifier: "a")
        try store.setCover(XCTUnwrap(store.items.first))
        try store.keepOriginals(for: [saved.id])
        let again = try await store.importFile(source, kind: .photo, album: "其他", sourceIdentifier: "b")
        XCTAssertTrue(again.duplicate)
        store.lock()
        try store.unlock(using: key)
        let item = try XCTUnwrap(store.items.first)
        XCTAssertEqual(item.albumName, "海岸")
        XCTAssertEqual(item.sourceIdentifier, "a")
        XCTAssertEqual(item.originalState, .retained)
        XCTAssertTrue(store.pendingOriginalItems.isEmpty)
        XCTAssertTrue(VaultImportResult(importedIDs: [saved.id]).targets(in: store.items).isEmpty)
        XCTAssertEqual(item.isAlbumCover, true)
        try store.assign(item, toAlbum: "旅行")
        XCTAssertNil(store.items[0].isAlbumCover)
    }

    func testLocalFileIsNotAnOriginalDeletionTarget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VaultStore(directory: root)
        try store.unlock(using: CryptoBox.randomData(count: 32))
        defer { store.lock(); try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("local.png")
        try photo().write(to: source)
        let saved = try await store.importFile(source, kind: .photo, fromFiles: true)
        XCTAssertTrue(store.pendingOriginalItems.isEmpty)
        XCTAssertTrue(VaultImportResult(importedIDs: [saved.id]).targets(in: store.items).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testVideoMuteFollowsExternalPlayerChanges() async throws {
        let player = VaultPlayback.makePlayer(url: URL(fileURLWithPath: "/unused-test.mov"))
        let audio = VaultVideoAudio(player: player)
        XCTAssertEqual(audio.sound, .muted)
        player.isMuted = false
        for _ in 0..<50 where audio.sound == .muted {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertNotEqual(audio.sound, .muted)
        player.isMuted = true
        for _ in 0..<50 where audio.sound != .muted {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(audio.sound, .muted)
        XCTAssertEqual(VaultVideoSound(muted: false, volume: 1, output: 0), .silentOutput)
        XCTAssertEqual(VaultVideoSound(muted: false, volume: 1, output: 0.5), .audible)
        XCTAssertEqual(VaultVideoSound(muted: true, volume: 1, output: 0.5), .muted)
    }

    func testVideoStartsPausedAndMuted() {
        let player = VaultPlayback.makePlayer(url: URL(fileURLWithPath: "/unused-test.mov"))
        XCTAssertTrue(player.isMuted)
        XCTAssertEqual(player.rate, 0)
    }

    func testChunkedFilesRejectTamperingTruncationAndWrongKey() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.bin")
        let encrypted = root.appendingPathComponent("encrypted.vault")
        let key = try CryptoBox.randomData(count: 32)
        let bytes = Data(repeating: 37, count: 2_097_159)
        try bytes.write(to: source)
        let fingerprint = try VaultMediaFile.encrypt(source, to: encrypted, key: key)
        XCTAssertEqual(try VaultMediaFile.digest(source), fingerprint)
        XCTAssertEqual(try VaultMediaFile.data(encrypted, key: key), bytes)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: CryptoBox.randomData(count: 32)))
        let valid = try Data(contentsOf: encrypted)
        var corrupted = valid
        corrupted[50] ^= 1
        try corrupted.write(to: encrypted)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: key))
        try Data(valid.dropLast()).write(to: encrypted)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: key))
        try (valid + Data([0])).write(to: encrypted)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: key))
        var changedHeader = valid
        changedHeader[16] ^= 1
        try changedHeader.write(to: encrypted)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: key))
        var changedMagic = valid
        changedMagic[0] ^= 1
        try changedMagic.write(to: encrypted)
        XCTAssertThrowsError(try VaultMediaFile.decryptedDigest(encrypted, key: key, requireChunked: true))
        let output = root.appendingPathComponent("output.bin")
        XCTAssertThrowsError(try VaultMediaFile.decrypt(encrypted, to: output, key: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testOneGiBFileRoundTripWithoutWholeFileBuffers() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("one-gib.bin")
        try Data().write(to: source)
        let output = try FileHandle(forWritingTo: source)
        let block = Data(repeating: 73, count: 1_048_576)
        for _ in 0..<1_024 { try output.write(contentsOf: block) }
        try output.close()
        let localCopy = root.appendingPathComponent("localCopy.vault")
        let restored = root.appendingPathComponent("restored.bin")
        let fingerprint = try await VaultMediaFile.run {
            let hash = try VaultMediaFile.copyVerified(source, to: localCopy)
            try VaultMediaFile.copyVerified(localCopy, to: restored)
            return hash
        }
        let restoredDigest = try await VaultMediaFile.run { try VaultMediaFile.digest(restored) }
        XCTAssertEqual(try restored.resourceValues(forKeys: [.fileSizeKey]).fileSize, 1_073_741_824)
        XCTAssertEqual(restoredDigest, fingerprint)
    }

    func testCancelledFileOperationDoesNotPublishOutput() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.bin")
        let destination = root.appendingPathComponent("destination.vault")
        try Data(repeating: 12, count: 2_097_152).write(to: source)
        let operation = Task {
            try await VaultMediaFile.run { try VaultMediaFile.copyVerified(source, to: destination) }
        }
        operation.cancel()
        do { _ = try await operation.value; XCTFail("Cancelled operation must not succeed") }
        catch is CancellationError {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }
}
