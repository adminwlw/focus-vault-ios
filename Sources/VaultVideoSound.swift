import AVFoundation
import Combine
import SwiftUI

enum VaultVideoSound: Equatable {
    case muted, silentOutput, audible

    init(muted: Bool, volume: Float, output: Float) {
        if muted || volume <= 0 { self = .muted }
        else if output <= 0 { self = .silentOutput }
        else { self = .audible }
    }

    var symbol: String {
        switch self {
        case .muted: return "speaker.slash"
        case .silentOutput: return "speaker"
        case .audible: return "speaker.wave.2"
        }
    }
}

@MainActor
final class VaultVideoAudio: ObservableObject {
    @Published private(set) var sound: VaultVideoSound
    private let player: AVPlayer

    init(player: AVPlayer) {
        self.player = player
        let session = AVAudioSession.sharedInstance()
        sound = VaultVideoSound(muted: player.isMuted, volume: player.volume, output: session.outputVolume)

        // AVKit can change player mute independently of the navigation button.
        // Observe the system output without changing it or unmuting on a route change.
        Publishers.CombineLatest3(player.publisher(for: \.isMuted),
                                  player.publisher(for: \.volume),
                                  session.publisher(for: \.outputVolume))
            .map { VaultVideoSound(muted: $0.0, volume: $0.1, output: $0.2) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .assign(to: &$sound)
    }

    func toggle() {
        if player.isMuted || player.volume == 0 {
            if player.volume == 0 { player.volume = 1 }
            player.isMuted = false
        } else {
            player.isMuted = true
        }
    }
}

struct VaultVideoSoundButton: View {
    @StateObject private var audio: VaultVideoAudio

    init(player: AVPlayer) {
        _audio = StateObject(wrappedValue: VaultVideoAudio(player: player))
    }

    var body: some View {
        Button(action: audio.toggle) {
            Image(systemName: audio.sound.symbol)
                .frame(minWidth: 32, minHeight: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(audio.sound == .muted ? L("开启声音") : L("关闭声音"))
        .accessibilityValue(audio.sound == .silentOutput ? L("系统音量为零") : "")
        .accessibilityIdentifier("video-mute")
    }
}
