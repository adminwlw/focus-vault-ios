import Foundation

enum VaultLaunchMode: String, Identifiable {
    var id: String { rawValue }
    case firstUse
    case reinstalled
    case existing
}

// Inspect before creating directories, opening the index or running orphan cleanup.
// A missing index by itself is never evidence that resetting the key is safe.
enum VaultLocalState: Equatable {
    case empty
    case indexed

    static func location(in manager: FileManager = .default) -> URL {
        manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PrivateVault", isDirectory: true)
    }

    static func inspect(_ root: URL, manager: FileManager = .default) throws -> VaultLocalState {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try manager.attributesOfItem(atPath: root.path)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            return .empty
        }
        let unsafe = ValidationError(L("本机相册目录不完整。请保留当前安装和数据，暂时无法创建新密码。"))
        guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw unsafe }
        let entries = try manager.contentsOfDirectory(atPath: root.path)
        if entries.contains("index.vault") {
            let index = root.appendingPathComponent("index.vault")
            let meta = try manager.attributesOfItem(atPath: index.path)
            guard meta[.type] as? FileAttributeType == .typeRegular,
                  let length = meta[.size] as? NSNumber, length.int64Value > 0 else { throw unsafe }
            return .indexed
        }
        for name in entries {
            guard name == "Media" || name == "Thumbnails" else { throw unsafe }
            let child = root.appendingPathComponent(name)
            let meta = try manager.attributesOfItem(atPath: child.path)
            guard meta[.type] as? FileAttributeType == .typeDirectory,
                  try manager.contentsOfDirectory(atPath: child.path).isEmpty else { throw unsafe }
        }
        return .empty
    }
}
