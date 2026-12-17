import CoreVideo
import Foundation
import simd

/// Change of a visible waistband's slope in a stationary lateral camera.
/// Positive means the front of the band drops. This is a clothing motion cue,
/// not an absolute anatomical angle. Only scalar line parameters survive a frame.
struct PelvicRock {
    private struct Seam {
        let angle, height, contrast:Float
    }
    private var zero:Seam?
    var calibrated:Bool {zero != nil}
    private var samples=[Seam]()
    private var sampling=false
    private var start=0.0
    private var yaw:Float=0
    private var time:Double = -.infinity
    private var seen:Double = -.infinity
    private var value:Float=0

    mutating func update(_ frame:PoseFrame,_ fit:TrackingFit?,reference:Bool,hipCenter:V2?=nil)->Float? {
        let t=frame.time
        guard t.isFinite,t>time else {return nil}
        let gap=t-time
        if reference && !sampling || frame.personCount>1 {self=PelvicRock()}
        sampling=reference
        time=t
        // A paused camera keeps its scalar calibration. Skip the stale
        // transition and resume with fresh evidence on the next frame.
        if !reference && gap>1.5 {return nil}
        guard frame.personCount==1,let fit,!fit.bridging,fit.opacity>0.9 else {return nil}
        let angle=atan2(sin(fit.yaw),cos(fit.yaw))
        guard (1.06...2.08).contains(abs(angle)) else {return nil}
        let span=simd_length(fit.projection.right)*320
        guard span>=78,span<=Float(min(frame.width,frame.height)) else {return nil}
        func hip(_ key:String)->V2? {
            guard let p=frame.joints[key],p.confidence>=0.29,
                  (0...1).contains(p.x),(0...1).contains(p.y) else {return nil}
            return V2(Float(p.x)*Float(frame.width),Float(p.y)*Float(frame.height))
        }
        let left=hip("left_hip"),right=hip("right_hip")
        guard let first=left ?? right else {return nil}
        var center=hipCenter ?? first
        // A sagittal line shortens horizontally as the pelvis turns. Its
        // yaw can differ from the chest, so prefer the current hip line.
        var projection=abs(sin(angle))
        if let left,let right {
            let across=(left-right)/span
            guard simd_length(across)<0.32,abs(across.x)<0.27 else {return nil}
            center=(left+right)*0.5
            let cosine=across.x/0.54
            projection=sqrt(1-cosine*cosine)
        }
        guard (0.85...2.12).contains((center.y-fit.projection.origin.y)/span) else {return nil}
        if !reference && (zero==nil || abs(angle-yaw)>0.49) {return nil}
        guard let line=Self.measure(frame,center,span,reference ? nil:zero) else {return nil}
        let seam=Seam(angle:atan(tan(line.angle)*projection),height:line.height,contrast:line.contrast)
        if reference {
            // Require a sustained, consistent reference in the same profile.
            if t-seen>0.28 || abs(yaw-angle)>0.31 {
                zero=nil
                samples.removeAll(keepingCapacity:true)
                start=t
                yaw=angle
            }
            seen=t
            samples.append(seam)
            if samples.count>24 {samples.removeFirst()}
            guard samples.count>=4,t-start>=0.18 else {return nil}
            func median(_ key:KeyPath<Seam,Float>)->Float {
                samples.map{$0[keyPath:key]}.sorted()[samples.count/2]
            }
            let candidate=Seam(angle:median(\.angle),height:median(\.height),contrast:median(\.contrast))
            let votes=samples.filter{abs($0.angle-candidate.angle)<0.055 &&
                abs($0.height-candidate.height)<0.07 && $0.contrast*candidate.contrast>0}
            zero=votes.count*3>=samples.count*2 ? candidate:nil
            return nil
        }
        guard let zero else {return nil}
        // Image y goes down. Positive yaw faces camera-right before mirroring.
        let delta=(seam.angle-zero.angle)*(yaw>0 ? 1:-1)
        guard abs(delta)<0.49 else {return nil}
        let target=abs(delta)<0.016 ? 0:clipped(delta,-0.35,0.35)
        let dt=t-seen
        if dt>0.32 {value=0}
        let gain=Float(1-exp(-min(dt,0.10)/0.085))
        value+=clipped(target-value,-0.16,0.16)*gain
        seen=t
        return value
    }

    private struct Edge {
        let x,y,contrast:Float
    }

    // Find signed intensity changes in narrow vertical strips around the hips.
    // A belt edge must run across most of the patch, so a hand covering one
    // end, a moving shirt fold and an isolated bright pixel cannot carry it.
    private static func measure(_ frame:PoseFrame,_ center:V2,_ span:Float,_ prior:Seam?)->Seam? {
        let b=frame.pixelBuffer
        guard CVPixelBufferGetPixelFormatType(b)==kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(b,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(b,.readOnly)}
        guard let bytes=CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to:UInt8.self) else {return nil}
        let stride=CVPixelBufferGetBytesPerRow(b)
        let top=Int(center.y-0.55*span),bottom=Int(center.y+0.12*span)
        let r=max(1,Int((span*0.009).rounded()))
        guard top>=r,bottom+r<frame.height else {return nil}
        var columns=[[Edge]]()
        for i in -8...8 {
            let x=Int((center.x+Float(i)*span*0.025).rounded())
            guard x>0,x+1<frame.width else {return nil}
            func luma(_ y:Int)->Int {
                let j=y*stride+x*4
                return Int(bytes[j])+2*Int(bytes[j+1])+Int(bytes[j+2])+Int(bytes[j-3])+Int(bytes[j+5])
            }
            var peaks=[Edge]()
            var peak=0,weight=0,moment=0
            for y in top...bottom {
                let g=y==bottom ? 0:luma(y+r)-luma(y-r)
                if abs(g)<54 || g*peak<0 {
                    if weight>0 {
                        let pos=Float(moment)/Float(weight)
                        peaks.append(Edge(x:(Float(x)-center.x)/span,y:(pos-center.y)/span,contrast:Float(peak)/6))
                    }
                    peak=0;weight=0;moment=0
                }
                if abs(g)>=54 {
                    if abs(g)>abs(peak) {peak=g}
                    weight+=abs(g);moment+=abs(g)*y
                }
            }
            if let prior {peaks.removeAll{$0.contrast*prior.contrast<=0}}
            peaks.sort{abs($0.contrast)>abs($1.contrast)}
            columns.append(Array(peaks.prefix(4)))
        }

        // Seed from widely separated visible columns, even when one end
        // lies behind a hand. Require over half the patch on one line.
        let tolerance=max(1.8/span,0.017)
        var candidates=[(line:Seam,score:Float)]()
        for a in columns.prefix(7).joined() {
            for b in columns.suffix(7).joined() where b.x-a.x>0.23 && a.contrast*b.contrast>0 {
                let slope=(b.y-a.y)/(b.x-a.x),intercept=a.y-slope*a.x
                guard abs(slope)<0.69,(-0.41...0.025).contains(intercept) else {continue}
                if let prior,abs(prior.height-intercept)>0.115 {continue}
                var sx:Float=0,sy:Float=0,sxx:Float=0,sxy:Float=0,n:Float=0
                var score:Float=0,contrast:Float=0
                for column in columns {
                    guard let e=column.first(where:{e in e.contrast*a.contrast>0 &&
                        abs(e.y-intercept-slope*e.x)<tolerance}) else {continue}
                    sx+=e.x;sy+=e.y;sxx+=e.x*e.x;sxy+=e.x*e.y;n+=1
                    contrast+=e.contrast
                    score+=min(1,abs(e.contrast)/32)*(1-0.4*abs(e.y-intercept-slope*e.x)/tolerance)
                }
                guard n>=11,score>=5 else {continue}
                let m=(n*sxy-sx*sy)/(n*sxx-sx*sx)
                let line=Seam(angle:atan(m),height:(sy-m*sx)/n,contrast:contrast/n)
                if let prior {
                    guard (0.30...3.33).contains(line.contrast/prior.contrast) else {continue}
                    score *= 1-abs(line.height-prior.height)*3
                }
                candidates.append((line,score))
            }
        }
        guard let best=candidates.max(by:{$0.score<$1.score}),
              !candidates.contains(where:{$0.score>best.score*0.82 &&
                  (abs($0.line.angle-best.line.angle)>0.09 ||
                   abs($0.line.height-best.line.height)>0.055)}) else {return nil}
        return best.line
    }
}
