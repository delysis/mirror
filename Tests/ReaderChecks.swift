import AVFoundation
import Foundation

/// Exercise the real device player only when requested, always muted.
@main enum ReaderChecks {
    static func main() {
        let url=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let r=Reader(directory:url,volume:0)
        precondition(!r.busy)
        precondition(!r.speak("A missing clip should allow captions to take over."))
        precondition(!r.busy)
        let first=Cue.score[0].text
        precondition(r.speak(first) && r.busy)
        Thread.sleep(forTimeInterval:0.1)
        r.pause()
        precondition(r.busy)
        precondition(r.resume() && r.busy)
        r.pause()
        precondition(r.speak(Cue.breastplate[0].text) && r.busy)
        precondition(!r.resume())
        r.stop()
        precondition(!r.busy && !r.resume())
        precondition(r.speak(Cue.breastplate[2].text))
        let deadline=ProcessInfo.processInfo.systemUptime+6
        while r.busy && ProcessInfo.processInfo.systemUptime<deadline {
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.05))
        }
        precondition(!r.busy)
        print("PASS muted playback, pause, resume, jump, stop, natural finish and missing audio")
    }
}
