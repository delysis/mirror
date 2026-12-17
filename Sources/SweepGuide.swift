import Foundation

// Captions are also the content keys for the bundled voice. There is no
// speech synthesis or camera-dependent audio generation at runtime.
enum SweepCue:String,CaseIterable {
    case face="Face the Mac."
    case left="Turn slowly to your left."
    case right="Turn slowly to your right."
    case center="Back to center."
    case hold="Hold there."
    case fitted="Fitted."
    case shoulders="Keep both shoulders in view."
    case hips="Keep both hips in view."
    case twist="Turn your shoulders and hips together."
    case outline="Move your elbows away from your sides."
    case pause="Pause for a moment."
    case back="Step back a little."
    case closer="Step a little closer."
    case cameras="Keep both cameras steady."
    case slow="Slow down a little."
    case forward="Keep facing the Mac."
    case single="One person at a time."
    case retry="Try again."
    case farther="A little farther."
    case ease="Ease back a little."

    static func advice(_ reason:String)->SweepCue {
        switch reason {
        case "Shoulders":return .shoulders
        case "Hips":return .hips
        case "Upright","Twist":return .twist
        case "Outline","Geometry":return .outline
        case "Timing","Coverage","Timeout":return .slow
        case "Distance":return .closer
        case "Frame":return .back
        case "Alignment":return .cameras
        case "Turn","Return":return .center
        case "Steady":return .pause
        case "Multiple":return .single
        default:return .retry
        }
    }
}

// The seven bins are in camera space. Positive yaw points to the wearer's
// left in the mirror. A direction change preempts a stale prompt. Corrective
// hints wait for a sustained problem, rather than voicing individual frames.
struct SweepGuide {
    static let angles=[-45,-29,-18,0,18,29,45]
    static let mirroredTargets=Array(angles.indices.reversed())
    private(set) var target=3
    private(set) var issue:String?
    private(set) var coverage=Array(repeating:0.0,count:7)
    private(set) var yaw:Float?
    private var firstSide:Int?
    private var phase=0
    private var lastGain:Double?
    private var lastSpoken = -Double.infinity
    private var lastPrompt:SweepCue?
    private var faults=[String:Int]()
    private var reminders=Set<SweepCue>()
    private var lastGood:Double?
    private var since:Double?

    var degrees:Int {Self.angles[target]}
    var direction:String {degrees==0 ? "Center":degrees>0 ? "Left":"Right"}
    var atTarget:Bool {
        guard let yaw else {return false}
        let a=yaw*180 / .pi
        if degrees==0 {return abs(a)<11}
        if abs(degrees)==45 {return abs(a)>=35 && abs(a)<60 && a*Float(degrees)>0}
        return abs(a-Float(degrees))<5
    }

    mutating func update(time:Double,coverage next:[Double],yaw:Float?,fault:String?,busy:Bool)->SweepCue? {
        guard next.count==7,time.isFinite else {return nil}
        if since==nil {since=time}
        if lastGain==nil || next != coverage {lastGain=time}
        coverage=next
        if let yaw,yaw.isFinite {self.yaw=yaw}
        if let fault {
            faults[fault,default:0]+=1
            if time-(lastGood ?? since ?? time)>0.60 {
                issue=faults.max{$0.value<$1.value}?.key
            }
        } else {
            issue=nil
            lastGood=time
            faults.removeAll(keepingCapacity:true)
        }
        // Pick up a turn already under way in either direction.
        if firstSide==nil {
            if next[2]>0 || next[1]>0 || next[0]>0 {firstSide = -1}
            else if next[4]>0 || next[5]>0 || next[6]>0 {firstSide=1}
        }
        let side=firstSide ?? 1
        let order=[3,3+side,3+2*side,3+3*side,3-side,3-2*side,3-3*side]
        let needed=order.first{next[$0]<1}
        let nextTarget=needed ?? 3
        if target != nextTarget {reminders.removeAll(keepingCapacity:true)}
        target=nextTarget
        let nextPhase=needed==nil ? 2:target==3 ? 0:target>3 ? 1:-1
        let change=phase != nextPhase
        phase=nextPhase
        let elapsed=time-lastSpoken
        let stationary=time-(lastGain ?? time)
        let prompt:SweepCue
        if let issue {
            guard !busy,elapsed>2.6 else {return nil}
            prompt = .advice(issue)
            // A single accepted frame can clear the visible issue even
            // when the target stalls. Repeat advice only at a new target.
            guard !reminders.contains(prompt) else {return nil}
        } else if change || lastPrompt==nil {
            // A normal first bin fills in four frames. Let it finish
            // without starting a phrase the turn cue would cut short.
            if phase==0 && stationary<1.0 {return nil}
            prompt = phase==2 ? .center:phase==0 ? .face:phase==1 ? .left:.right
        } else {
            guard !busy,elapsed>2.7,stationary>1.0 else {return nil}
            if atTarget {prompt = .hold}
            else if target==3 {prompt = .forward}
            else if let yaw,yaw*Float(degrees)>0 {
                prompt=abs(yaw)*180 / .pi>Float(abs(degrees)) ? .ease:.farther
            } else {prompt = target>3 ? .left:.right}
        }
        guard prompt != lastPrompt || elapsed>5 else {return nil}
        if issue != nil {reminders.insert(prompt)}
        lastPrompt=prompt
        lastSpoken=time
        return prompt
    }
}
