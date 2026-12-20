#if DEBUG
import UIKit
import AVFoundation

enum UITestFixtures {
    static func resetIfRequested() {
        #if targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        let fullReset = args.contains("-ui-reset-state")
        guard fullReset || args.contains("-ui-reinstall-keep-keychain") else { return }
        if let bundle = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: bundle) }
        // Keep permission prompts out of unrelated simulator gallery tests.
        UserDefaults.standard.set(false, forKey: "focus-reminders-v1")
        if fullReset {
            try? SecureStore.delete(account: "vault-auth-v1")
            try? SecureStore.delete(account: "vault-key-v1")
            try? BiometricVaultKey.disable()
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        try? FileManager.default.removeItem(at: support.appendingPathComponent("PrivateVault"))
        #endif
    }
    @MainActor
    static func seedMedia(in store: VaultStore) throws {
        guard ProcessInfo.processInfo.arguments.contains("-ui-seed-media"), store.activeItems.isEmpty else { return }
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-store-capture") {
            let locale = UserDefaults.standard.stringArray(forKey: "AppleLanguages")?.first ?? "en"
            func name(_ en: String, _ cn: String, _ tw: String) -> String {
                if locale.hasPrefix("zh-Hans") { return cn }
                if locale.hasPrefix("zh-Hant") { return tw }
                return en
            }
            let groups = [name("Just Us", "两个人的海边", "兩個人的海邊"),
                          name("On the Coast", "沿海旅行", "沿海旅行"),
                          name("Weekends", "周末日常", "週末日常"),
                          name("Mountains", "山与湖", "山與湖")]
            let titles = [name("At Sunset", "日落时分", "日落時分"),
                          name("Rolling Waves", "海浪与礁石", "海浪與礁石"),
                          name("By the Sea", "海边小屋", "海邊小屋"),
                          name("Our Summer", "那年夏天", "那年夏天"),
                          name("Last Light", "余晖", "餘暉"),
                          name("The Coast", "海岸线", "海岸線"),
                          name("Morning Coffee", "清晨的咖啡", "清晨的咖啡"),
                          name("Berry Cake", "莓果蛋糕", "莓果蛋糕"),
                          name("Sunny", "小太阳", "小太陽"),
                          name("Mountain Lake", "雪山湖泊", "雪山湖泊"),
                          name("Palm Beach", "棕榈海滩", "棕櫚海灘"),
                          name("Snow Day", "雪中远行", "雪中遠行")]
            let album = [0,1,1,0,0,1,2,2,2,3,1,3]
            for i in (0..<titles.count).reversed() {
                let video = [1,5,10].contains(i)
                let ext = video ? "mp4" : "jpg"
                guard let url = Bundle.main.url(forResource: String(format:"shore%02d", i+1), withExtension: ext) else {
                    throw ValidationError("Missing screenshot asset \(i+1)")
                }
                let identifier = try store.importData(Data(contentsOf: url), kind: video ? .video : .photo,
                    originalName: titles[i] + "." + ext, album: groups[album[i]], originalState: .notInLibrary)
                try store.editMetadata(identifier, name: titles[i], note: "")
                if [0,4,8,9].contains(i) { try store.setFavorite([identifier], value: true) }
                if [0,2,8,9].contains(i), let item = store.activeItems.first(where: {$0.id == identifier}) {
                    try store.setCover(item)
                }
            }
            guard store.activeItems.count == 12, store.albums.count == 4,
                  store.activeItems.filter({ ($0.videoDuration ?? 0) > 10 }).count == 3 else {
                throw ValidationError("Media verification failed")
            }
            for item in store.activeItems {
                let thumbnail = VaultLocalState.location().appendingPathComponent("Thumbnails").appendingPathComponent(item.id.uuidString + ".jpg")
                guard UIImage(data: try Data(contentsOf: thumbnail)) != nil else {
                    throw ValidationError("Missing thumbnail")
                }
            }
            return
        }
        #endif
        for index in 1...2 {
            let portrait = index == 1 && ProcessInfo.processInfo.arguments.contains("-ui-tall-thumbnail")
            let size = portrait ? CGSize(width: 360, height: 1200) : CGSize(width: 640, height: 480)
            let data = UIGraphicsImageRenderer(size: size).pngData { context in
                (index == 1 ? UIColor.systemTeal : UIColor.systemIndigo).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                let label = "IMG_000\(index)" as NSString
                label.draw(at: CGPoint(x: 130, y: 210), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 40), .foregroundColor: UIColor.white
                ])
            }
            let name = ProcessInfo.processInfo.arguments.contains("-ui-localization")
                ? "IMG_000\(index).png" : "UI测试照片\(index).png"
            try store.importData(data, kind: .photo, originalName: name)
        }
        if ProcessInfo.processInfo.arguments.contains("-ui-seed-video") {
            let video = try makeVideo()
            defer { try? FileManager.default.removeItem(at: video) }
            try store.importData(Data(contentsOf: video), kind: .video, originalName: "UI测试视频.mov")
        }
    }

    private static func makeVideo() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                                                                        AVVideoWidthKey: 320, AVVideoHeightKey: 240])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                                         kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 240])
        writer.add(input)
        guard writer.startWriting() else { throw ValidationError("测试视频无法创建。") }
        writer.startSession(atSourceTime: .zero)
        let deadline = Date().addingTimeInterval(10)
        for index in 0..<12 {
            while !input.isReadyForMoreMediaData {
                guard Date() < deadline else { writer.cancelWriting(); throw ValidationError("测试视频超时。") }
                Thread.sleep(forTimeInterval: 0.005)
            }
            var pixel: CVPixelBuffer?
            CVPixelBufferCreate(nil, 320, 240, kCVPixelFormatType_32ARGB, nil, &pixel)
            guard let pixel else { throw ValidationError("测试视频像素创建失败。") }
            CVPixelBufferLockBaseAddress(pixel, [])
            if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: 320, height: 240,
                                       bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) {
                context.setFillColor(UIColor.systemTeal.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
            }
            CVPixelBufferUnlockBaseAddress(pixel, [])
            guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(index), timescale: 6)) else {
                throw ValidationError("测试视频帧写入失败。")
            }
        }
        input.markAsFinished()
        let finished = DispatchSemaphore(value: 0)
        writer.finishWriting { finished.signal() }
        guard finished.wait(timeout: .now() + 10) == .success, writer.status == .completed else {
            throw ValidationError("测试视频写入失败。")
        }
        return url
    }
}
#endif
