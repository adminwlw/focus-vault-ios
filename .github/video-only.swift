import Foundation
import AVFoundation
let source = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
let output = AVMutableComposition()
let video = source.tracks(withMediaType: .video)[0]
let target = output.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
try target.insertTimeRange(video.timeRange, of: video, at: .zero)
target.preferredTransform = video.preferredTransform
let exporter = AVAssetExportSession(asset: output, presetName: AVAssetExportPresetPassthrough)!
exporter.outputURL = URL(fileURLWithPath: CommandLine.arguments[2])
exporter.outputFileType = .mp4
let waitForVideo = DispatchSemaphore(value: 0)
exporter.exportAsynchronously { waitForVideo.signal() }
guard waitForVideo.wait(timeout: .now() + 60) == .success, exporter.status == .completed else { fatalError("Could not export silent video") }
