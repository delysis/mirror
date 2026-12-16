import CoreVideo
import Foundation
import simd

// Deterministic camera-space replay. A moving wrist, rotating hand, bad
// detection, occlusion, foot reversal, heel raise and all distal interfaces.
// Compile with -D PRIOR against v4 to reproduce the earlier residuals.
@main enum DistalChecks {
    typealias P=SIMD3<Float>
    static var count=0
    static func check(_ ok:Bool,_ why:String) {
        #if !PRIOR
        precondition(ok,why)
        #endif
        count+=1
    }
    static let size=V2(1000,900)
    static func mark(_ at:V2)->Landmark {
        Landmark(x:Double(at.x/size.x),y:Double(at.y/size.y),confidence:0.95)
    }
    static func palm(_ at:V2,_ angle:Float,_ k:Float=1)->[V2?] {
        let unroll=V2(cos(angle),sin(angle))
        var marks:[V2?]=[at]
        for digit in 0...4 {
            let s=Float(digit)
            for link in 0...3 {
                let x:Float=digit==0 ? -32-Float(link)*14:(s-2.5)*(18+2*Float(link))
                let y:Float=digit==0 ? 28+Float(link)*19:89+Float(link)*26-(s-2)*(s-2)*3
                marks.append(at+(x*unroll+y*perpendicular(unroll))*k)
            }
        }
        return marks
    }
    static func replay() {
        var tracker=ExtremityTracker()
        var errors=[Float](), reversal:Float=0, prediction:Float=0
        for i in 0..<32 {
            let wrist=V2(320+5*Float(i),505)
            let angle=Float(i)*0.065
            let truth=palm(wrist,angle,1+Float(i)*0.007)
            var observed=truth
            if (5...8).contains(i) {observed[12]=nil}
            if i==16 {observed=palm(wrist,angle + .pi,1.1)}
            var m=["right_wrist":mark(wrist),"right_elbow":mark(wrist-V2(38,196)),
                   "right_shoulder":mark(V2(315,145)),"left_shoulder":mark(V2(635,145))]
            let samples=i==23 ? []:[HandSample(points:observed,side:0)!]
            if i==23 {m["right_wrist"]=nil}
            let out=tracker.update(samples,joints:&m,mask:nil,size:size,time:1+Double(i)/30)
            guard let pts=out.hands[0]?.points,let tip=pts[12] else {fatalError("Lost hand")}
            let d=simd_distance(tip,truth[12]!)
            if (5...8).contains(i) {errors.append(d)}
            if i==16 {reversal=d}
            if i==23 {prediction=simd_distance(pts[0]!,wrist)}
        }
        print("4-frame missing middle fingertip max px",errors.max()!,"false reversal px",reversal,"one-frame wrist prediction px",prediction)
        check(errors.max()!<2,"occluded joint must move with palm")
        check(reversal<18,"single erroneous hand reversal")
        check(prediction<2,"brief wrist loss")
    }

    static func mask(_ side:Float,_ raised:Bool=false)->CVPixelBuffer {
        var result:CVPixelBuffer?
        let width=Int(size.x),height=Int(size.y)
        precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_OneComponent8,nil,&result)==0)
        let b=result!
        CVPixelBufferLockBaseAddress(b,[])
        defer {CVPixelBufferUnlockBaseAddress(b,[])}
        let bytes=CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt8.self)
        let stride=CVPixelBufferGetBytesPerRow(b)
        memset(bytes,0,stride*height)
        for x in -18...160 {
            for y in -16...135 {
                let top=raised ? min(82,Int(0.72*Float(x))-23):-8
                let bottom=raised ? min(124,Int(0.84*Float(x))+46):55
                if y>=top && y<=bottom {bytes[(590+y)*stride+410+Int(side)*x]=255}
            }
        }
        return b
    }
    static func feet() {
        var tracker=ExtremityTracker()
        var m=["right_shoulder":mark(V2(340,142)),"left_shoulder":mark(V2(660,142)),
               "right_ankle":mark(V2(410,590)),"right_knee":mark(V2(411,279))]
        let good=mask(1),bad=mask(-1)
        var delta:Float=0,previous=V2.zero
        for i in 0...15 {
            let f=tracker.update([],joints:&m,mask:i==6 ? bad:good,size:size,time:Double(i)/30)
            let d=f.feet[0]!.direction
            if i>0 {delta=max(delta,simd_distance(previous,d))}
            previous=d
        }
        print("One-frame wrong shoe direction, worst toe travel px",delta)
        check(delta<0.5,"one frame silhouette reversal")
        #if !PRIOR
        var lifted:Float=0
        for i in 16...33 {
            let f=tracker.update([],joints:&m,mask:mask(1,true),size:size,time:Double(i)/30)
            lifted=f.feet[0]!.toeLift
        }
        print("Visible contact and heel raise, projected toe extension",lifted)
        check(lifted>0.08 && lifted<=0.65,"visible planted toe pad")
        #endif
    }
    static func joints() throws {
        struct Record:Decodable {let pivot,tip:[Float]}
        let parts=try JSONDecoder().decode([Record].self,from:Data(contentsOf:URL(fileURLWithPath:"Resources/parts.json")))
        let p=Projection(origin:V2(500,174),right:V2(1,0),down:V2(0,1))
        var joins:Float=0,peak:Float=0
        for frame in 0..<54 {
            var marks=[String:Landmark]()
            var x=ExtremityPose()
            for i in 0...1 {
                let side:Float=i==0 ? -1:1
                let name=i==0 ? "right_":"left_"
                let wrist=V2(500+side*217,602)
                marks[name+"wrist"]=mark(wrist)
                marks[name+"elbow"]=mark(V2(500+side*235,390))
                marks[name+"ankle"]=mark(V2(500+side*90,790))
                marks[name+"knee"]=mark(V2(500+side*101,593))
                var points=palm(wrist,Float(frame)*0.091)
                if i==1 {points=points.map{$0.map{V2(2*wrist.x-$0.x,$0.y)}}}
                if frame==8 {points[12]=wrist+V2(100*side,91)}
                if frame==19 {points[9]=nil}
                if frame==29 {points[8]=points[7]}
                x.hands[i] = .init(points:points)
                x.feet[i] = .init(direction:V2(side*118,111))
                #if !PRIOR
                x.feet[i]!.toeLift=Float(frame)/100
                #endif
            }
            let map=PoseMap(frameSize:size,joints:marks,extremities:x)
            let rig=Rig(p,map:map,trim:Trim(),plate:.whole)
            let b=rig.transforms
            func join(_ a:Int,_ c:Int,_ ref:P) {
                let gap=simd_distance(b[a].camera(ref,1),b[c].camera(ref,1))
                check(gap<0.004,"broken 3D chain \(a) to \(c)")
                joins=max(joins,gap)
            }
            for i in 0...1 {
                join(10+i,12+i,P(parts[12+i].pivot))
                join(12+i,14+i,P(parts[14+i].pivot))
                join(18+i,20+i,P(parts[20+i].pivot))
                for base in [30+i*19,68+i*19] {
                    let parent=base<68 ? 14+i:20+i
                    let axis=P(parts[parent].pivot)
                    let size=simd_distance(b[parent].camera(axis,1),b[parent].camera(axis+P(1,0,0),1))
                    for j in 0..<19 {
                        let index=base+j
                        let a=P(parts[index].pivot),z=P(parts[index].tip)
                        join([0,3,7,11,15].contains(j) ? parent:index-1,index,a)
                        let length=simd_distance(b[index].camera(a,1),b[index].camera(z,1))
                        let ratio=length/(size*simd_distance(a,z))
                        check(ratio.isFinite && ratio>0.98 && ratio<1.162,"distal stretch \(index) \(ratio)")
                        peak=max(peak,ratio)
                    }
                }
            }
        }
        print("Maximum 3D connection gap px",joins,"largest relative distal length",peak)
    }
    static func main() throws {
        replay();feet();try joints()
        print("Completed",count,"distal checks")
    }
}
