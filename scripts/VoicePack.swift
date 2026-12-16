import AVFoundation
import Foundation

@main enum VoicePack {
    static func fail(_ error:String) -> Never {
        FileHandle.standardError.write(Data((error+"\n").utf8))
        exit(1)
    }

    static func main() throws {
        let cues=Cue.score+Cue.breastplate
        let args=CommandLine.arguments
        if args.count==2,args[1]=="--lines" {
            for cue in cues {print(cue.text)}
            return
        }
        guard (2...3).contains(args.count) else {fail("Usage: VoicePack --lines | source [destination]")}
        let source=URL(fileURLWithPath:args[1],isDirectory:true)
        let fm=FileManager.default
        var clips=Set<String>()
        var seconds=0.0
        var shortest=Double.infinity
        for (i,cue) in cues.enumerated() {
            let name=Reader.filename(cue.text)
            let url=source.appendingPathComponent(name)
            let tag="Cue \(i+1) • \(cue.title) • \(name)"
            guard let file=try? AVAudioFile(forReading:url),
                  file.processingFormat.channelCount==1,file.processingFormat.sampleRate==24000,
                  file.length>6000,file.length<24000*24,
                  let buffer=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:UInt32(file.length))
            else {fail("\(tag) missing or incompatible")}
            try file.read(into:buffer)
            guard let samples=buffer.floatChannelData?[0],Int64(buffer.frameLength)==file.length else {
                fail("\(tag) truncated")
            }
            let values=UnsafeBufferPointer(start:samples,count:Int(buffer.frameLength))
            guard values.allSatisfy({$0.isFinite && abs($0)<0.99}),
                  values.contains(where:{abs($0)>0.03}) else {fail("\(tag) silent or clipped")}
            let duration=Double(file.length)/file.processingFormat.sampleRate
            let rest=cue.duration-duration
            guard rest>0.4 else {fail("\(tag) too long for its slot")}
            seconds+=duration
            shortest=min(shortest,rest)
            clips.insert(name)
        }
        if args.count==3 {
            let output=URL(fileURLWithPath:args[2],isDirectory:true)
            // Copy only clips referenced by this score, never the user's voice prompt.
            try fm.createDirectory(at:output,withIntermediateDirectories:true)
            for name in clips {
                try Data(contentsOf:source.appendingPathComponent(name)).write(
                    to:output.appendingPathComponent(name),options:.atomic)
            }
        }
        print(String(format:"PASS %d cues • %.1f s spoken • shortest rest %.2f s",cues.count,seconds,shortest))
    }
}
