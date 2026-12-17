import Foundation
import simd

struct Practice {
    private(set) var index=0
    private(set) var elapsed=0.0
    private(set) var paused=false
    private(set) var complete=false
    let prayer:Bool
    let cues:[Cue]
    var cue:Cue {cues[index]}
    var fraction:Double {min(1,elapsed/cue.duration)}
    var progress:Double { (Double(index)+fraction)/Double(cues.count) }
    var remaining:Double { cues.dropFirst(index).reduce(-elapsed){$0+$1.duration} }
    init(_ chapter:Chapter = .room) {
        prayer=chapter == .prayer
        cues=prayer ? Cue.breastplate : Cue.study.contains{$0.chapter==chapter} ? Cue.path:Cue.score
        index=cues.firstIndex{$0.chapter==chapter} ?? 0
    }
    mutating func toggle() {
        if complete {jump(0);paused=false}
        else {paused.toggle()}
    }
    mutating func jump(_ next:Int) {
        let wasComplete=complete
        index=clipped(next,0,cues.count-1)
        elapsed=0
        complete=next>=cues.count
        if complete {elapsed=cue.duration;paused=true}
        else if wasComplete {paused=false}
    }
    mutating func positionPlane(_ position:Double) {
        guard !complete,position.isFinite,cue.stage.isSlice else {return}
        paused=true
        elapsed=clipped(position,0,1)*cue.duration
    }
    mutating func advance(_ dt:Double,speaking:Bool) {
        guard !paused,dt>0,dt.isFinite else {return}
        elapsed=min(cue.duration,elapsed+dt)
        if elapsed>=cue.duration && !speaking {jump(index+1)}
    }

    func light(depth:Float)->Illumination {
        let c=cue
        var a=Illumination(c.aim,depth:depth)
        let prior=index>0 ? cues[index-1]:c
        func ramp(_ seconds:Double)->Float {
            let v=Float(min(1,elapsed/seconds))
            return v*v*(3-2*v)
        }
        let t=ramp(2.4)
        a.guided=true
        a.cameraTech = !prayer
        if c.aim != .all && prior.aim != .all && c.aim != .axial {
            let start=prior.aim.angle
            let turn=atan2(sin(c.aim.angle-start),cos(c.aim.angle-start))
            a.pitch=start+t*turn
        }
        if c.aim == .axial && prior.aim == .root {
            a.pitch=Bearing.root.angle
            a.opposite=t
        }
        if c.aim == .all && prior.aim != .all {
            a.focus=1-t;a.pitch=prior.aim.angle;a.opposite=prior.aim == .axial ? 1-t:0
        } else if prior.aim == .all && c.aim != .all {a.focus=t}
        a.region=c.region
        let soften=Float(exp(-elapsed/5.4))
        a.accent=c.effort ? 0.5+0.48*ramp(2):(c.chapter == .release || c.chapter == .soften) ? 0.15+0.79*soften:0.27
        if c.region == .none {a.accent=0}
        a.strength=c.chapter == .room ? 0.27:c.chapter == .release ? 0.38:0.96
        if c.chapter == .heart && prior.chapter == .release {a.strength=0.38+0.58*t}
        if c.chapter == .focus {
            a.band=true
            a.strength=0.14
        }
        switch c.stage {
        case .down,.up,.posterior,.anterior,.rightward,.leftward,.turn,.volume:
            a.sheet=LightSheet(c.stage,Float(fraction))
            a.strength=0
        case .plain:break
        case .widen:a.lens=ramp(8)
        case .expand:
            a.lens=prior.stage == .widen ? 1:0
            a.surround=0.06+0.94*ramp(prayer ? 8:14)
            a.focus=1-0.65*a.surround
        case .whole:
            a.surround=0.97+0.03*sin(Float(elapsed)*0.64)
            if c.aim == .axial {a.focus=0.35;a.lens=1}
            else {a.focus=min(a.focus,0.35*(1-t))}
            a.accent=0.16
        case .rest:
            let out=prior.stage == .whole ? 1-ramp(8):0
            a.surround=out
            a.strength=0.14+0.82*out
        }
        if complete {a.accent=0;a.strength=0.15;a.surround=0}
        return a
    }
}
