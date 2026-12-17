import Foundation

enum PulseSource:String,CaseIterable {
    case off="Off",video="Video",sensor="Sensor",replay="Replay"
    var help:String {
        switch self {
        case .off:return "Stop pulse estimation, Bluetooth and replay. Clear this session’s readings."
        case .video:return "Estimate pace from a steady face in Mac capture. Allow about ten seconds. No beat timing or HRV."
        case .sensor:return "Choose a Bluetooth Heart Rate sensor. Variability requires RR intervals."
        case .replay:return "Open a local text file of beat intervals in milliseconds. Use Live IBI, never sampled data."
        }
    }
}

/// Local playback of real, unevenly spaced beats. No wall-clock dates, BPM
/// series, interpolated samples or arbitrary numeric columns are accepted.
struct IntervalReplay {
    struct Beat {
        let time:Double
        let bpm:Double
        let rmssd:Double?
    }
    let beats:[Beat]
    let start:Double
    var duration:Double { (beats.last?.time ?? 0)+1 }
    init?(_ text:String,start:Double) {
        guard start.isFinite,text.utf8.count<=2_000_000 else {return nil}
        self.start=start
        var timeline=[Beat](),window=HeartIntervals()
        var t=0.0,index=0,count=1,first=true,gap=false
        let headers=["rr","rrms","rrintervalms","ibi","ibims","liveibi","liveibims"]
        for line in text.split(omittingEmptySubsequences:false,whereSeparator:{$0.isNewline}) {
            let row=line.trimmingCharacters(in:.whitespaces.union(CharacterSet(charactersIn:"\u{feff}")))
            if row.isEmpty {gap = !timeline.isEmpty;continue}
            guard !gap else {return nil}
            let fields=row.components(separatedBy:CharacterSet(charactersIn:",;\t")).map{
                $0.trimmingCharacters(in:CharacterSet(charactersIn:" \""))
            }
            if first {
                first=false
                let keys=fields.map{$0.lowercased().filter{$0.isLetter || $0.isNumber}}
                let found=keys.indices.filter{headers.contains(keys[$0])}
                guard !keys.contains(where:{$0.contains("sampled")}) else {return nil}
                if found.count==1 {
                    count=fields.count
                    index=found[0]
                    continue
                }
            }
            guard fields.count==count,let ms=Double(fields[index]),ms.isFinite,
                  (300...2000).contains(ms),timeline.count<100_000 else {return nil}
            let seconds=ms/1000
            t+=seconds
            _=window.append(seconds:seconds)
            timeline.append(Beat(time:t,bpm:60/seconds,rmssd:window.rmssd))
        }
        guard timeline.count>=2 else {return nil}
        beats=timeline
    }

    func last(at now:Double)->Beat? {
        let t=now-start
        guard t>=0,t<duration else {return nil}
        var low=0,high=beats.count
        while low<high {
            let mid=(low+high)/2
            if beats[mid].time<=t {low=mid+1} else {high=mid}
        }
        return low==0 ? nil:beats[low-1]
    }
    func intensity(at now:Double)->Float {
        guard let beat=last(at:now) else {return 0}
        let age=now-start-beat.time
        return Float((1-exp(-age/0.034))*exp(-age/0.20)*1.6)
    }
}
