import Foundation
import CryptoKit

enum LocalVaultFiles {
    private static let migrationLock = NSLock()

    static func name(_ item: VaultItem) -> String {
        let ext = URL(fileURLWithPath: item.originalName).pathExtension.lowercased()
        let video = ["mov", "mp4", "m4v", "3gp"].contains(ext) ? ext : "mov"
        return item.id.uuidString + "." + (item.mediaKind == .video ? video : "photo")
    }

    // Only the installation identifier is stored. The key stays in Keychain.
    static func load(root: URL, key: Data) throws -> VaultIndex {
        migrationLock.lock()
        defer { migrationLock.unlock() }
        try Task.checkCancellation()
        let identity = Data(SHA256.hash(data: key))
        let state = try VaultLocalState.inspect(root)
        let fm = FileManager.default
        let media = root.appendingPathComponent("Media")
        let thumbs = root.appendingPathComponent("Thumbnails")
        for directory in [media, thumbs] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.protectionKey: FileProtectionType.complete])
        }
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: root.path)
        var location = root
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try location.setResourceValues(flags)
        guard state == .indexed else {
            return VaultIndex(installationID: identity, items: [], albums: [])
        }
        let url = root.appendingPathComponent("index.vault")
        let bytes = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        if let index = try? decoder.decode(VaultIndex.self, from: bytes) {
            guard index.version == 4, index.installationID == identity,
                  Set(index.items.map(\.id)).count == index.items.count else { throw AppSecurityError.invalidCiphertext }
            return index
        }

        // Old originals stay in place until the complete new index has been published.
        let old = try CryptoBox.open(bytes, using: key)
        var index: VaultIndex
        if let legacy = try? decoder.decode(VaultIndex.self, from: old) {
            guard (2...3).contains(legacy.version) else { throw ValidationError(L("相册数据版本暂不受支持。")) }
            index = legacy
        } else {
            let items = try decoder.decode([VaultItem].self, from: old)
            index = VaultIndex(items: items, albums: Array(Set(items.compactMap(\.albumName))).sorted())
        }
        guard Set(index.items.map(\.id)).count == index.items.count else { throw AppSecurityError.invalidCiphertext }
        var replaced: [URL] = []
        for i in index.items.indices {
            try Task.checkCancellation()
            let item = index.items[i]
            let prior = item.id.uuidString + ".vault"
            let source = media.appendingPathComponent(prior)
            let target = media.appendingPathComponent(name(item))
            let hash: String
            if fm.fileExists(atPath: target.path) {
                // A verified copy may already exist after an interrupted migration.
                hash = try VaultMediaFile.digest(target)
                guard let expected = item.contentDigest ?? (try? VaultMediaFile.decryptedDigest(source, key: key, requireChunked: item.isChunked == true)),
                      expected == hash else { throw AppSecurityError.invalidCiphertext }
            } else {
                hash = try VaultMediaFile.decrypt(source, to: target, key: key, requireChunked: item.isChunked == true)
                guard try VaultMediaFile.digest(target) == hash else {
                    try? fm.removeItem(at: target)
                    throw AppSecurityError.invalidCiphertext
                }
            }
            guard item.contentDigest == nil || item.contentDigest == hash,
                  try target.resourceValues(forKeys: [.fileSizeKey]).fileSize == item.byteCount else {
                throw AppSecurityError.invalidCiphertext
            }
            let thumbnail = thumbs.appendingPathComponent(prior)
            if fm.fileExists(atPath: thumbnail.path) {
                let image = try CryptoBox.open(Data(contentsOf: thumbnail), using: key)
                try image.write(to: thumbs.appendingPathComponent(item.id.uuidString + ".jpg"),
                                options: [.atomic, .completeFileProtection])
                replaced.append(thumbnail)
            }
            replaced.append(source)
            index.items[i].isChunked = nil
        }
        index.version = 4
        index.installationID = identity
        try Task.checkCancellation()
        try JSONEncoder().encode(index).write(to: url, options: [.atomic, .completeFileProtection])
        for file in replaced { try? fm.removeItem(at: file) }
        return index
    }

    static func cleanStaleFiles(root: URL, items: [VaultItem], before: Date) {
        let retained = Set(items.map(\.id))
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey]
        for folder in ["Media", "Thumbnails"] {
            let url = root.appendingPathComponent(folder)
            guard let files = try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) else { continue }
            for file in files {
                guard let id = UUID(uuidString: String(file.lastPathComponent.prefix(36))), !retained.contains(id),
                      ["photo", "jpg", "mp4", "mov", "m4v", "3gp", "partial"].contains(file.pathExtension),
                      let meta = try? file.resourceValues(forKeys: keys), meta.isRegularFile == true,
                      let created = meta.creationDate, created < before.addingTimeInterval(-3600) else { continue }
                try? fm.removeItem(at: file)
            }
        }
    }
}
