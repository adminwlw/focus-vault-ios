import Foundation
import Photos

struct VaultPhotoAccessDenied: LocalizedError {
    var errorDescription: String? {
        L("请在系统设置中允许添加照片，再重新保存。")
    }
}

struct VaultPhotoLibrary {
    let requestAddAccess: @MainActor () async -> Bool
    let save: @MainActor ([VaultExport.File]) async throws -> Void

    static let system = VaultPhotoLibrary(
        requestAddAccess: {
            var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
            if status == .notDetermined {
                status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            }
            return status == .authorized || status == .limited
        },
        save: { files in
            try await PHPhotoLibrary.shared().performChanges {
                for file in files {
                    let asset = PHAssetCreationRequest.forAsset()
                    if let capturedAt = file.capturedAt { asset.creationDate = capturedAt }
                    let options = PHAssetResourceCreationOptions()
                    // Keep the private display name out of the Photos filename.
                    options.originalFilename = UUID().uuidString + "." + file.url.pathExtension
                    asset.addResource(with: file.kind == .photo ? .photo : .video,
                                      fileURL: file.url, options: options)
                }
            }
        }
    )
}
