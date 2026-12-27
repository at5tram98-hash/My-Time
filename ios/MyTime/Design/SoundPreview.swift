import AVFoundation
import AudioToolbox

/// 音を試しに鳴らす（アプリに入れた音、または標準の音）
enum SoundPreview {
    private static var player: AVAudioPlayer?
    private static var round = 0

    static func play(_ name: String?, seconds: Double = 8) {
        stop()
        guard let name, let url = Bundle.main.url(forResource: name, withExtension: nil) else {
            AudioServicesPlaySystemSound(1005)
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        let mine = round
        // 長い音は途中で静かに止める（次の試聴を止めないよう、同じ回だけ）
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            guard mine == round else { return }
            player?.setVolume(0, fadeDuration: 0.4)
        }
    }

    static func stop() { round += 1; player?.stop(); player = nil }
}
