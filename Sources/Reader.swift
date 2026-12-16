import AVFoundation
import CryptoKit
import Foundation

/// Clips are keyed by exact caption, so reordering a chapter cannot fire a
/// different cue. No model, voice prompt or network is needed during practice.
final class Reader {
    static func filename(_ text:String) -> String {
        let digest=SHA256.hash(data:Data(text.utf8))
        return digest.prefix(16).map {String(format:"%02x",$0)}.joined()+".wav"
    }

    private let directory:URL?
    private var player:AVAudioPlayer?
    private var paused=false
    private let volume:Float

    init(directory:URL?=Bundle.main.resourceURL?.appendingPathComponent("Narration"),
         volume:Float=1) {
        self.directory=directory
        self.volume=volume
    }

    // Pausing AVAudioPlayer clears isPlaying. The in-flight cue must still
    // block the score and resume at the same sample.
    var busy:Bool {paused || player?.isPlaying==true}

    func speak(_ text:String) -> Bool {
        stop()
        guard let url=directory?.appendingPathComponent(Self.filename(text)),
              let clip=try? AVAudioPlayer(contentsOf:url) else {return false}
        clip.volume=volume
        guard clip.play() else {return false}
        player=clip
        return true
    }

    func stop() {
        player?.stop()
        player=nil
        paused=false
    }
    func pause() {
        guard let player,player.isPlaying else {return}
        player.pause()
        paused=true
    }
    func resume() -> Bool {
        guard paused,let player else {return false}
        paused=false
        return player.play()
    }
    deinit {stop()}
}
