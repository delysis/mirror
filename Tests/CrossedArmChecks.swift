import Foundation
import simd

func checkCrossedArms() {
    typealias P=CameraPoint
    enum Input: CaseIterable {case clean, flippedMac, flippedPhone, both, profileOnly, crossed, behind}
    for sign:Float in [-1,1] {
        let offset=sign*99*Float.pi/180
        let elbows=[P(-212,-69,1040),P(212,-69,1040)]
        func observe(_ tick:Int,_ input:Input,_ phone:Bool,_ crossing:Float)->(Rig,PoseFrame) {
            let angle=phone ? offset:0
            let k:Float=phone ? 0.68:1.12
            let center=phone ? V2(600,225):V2(640,102)
            let q=simd_quatf(angle:-angle,axis:P(0,1,0))
            let flipped=phone ? input == .flippedPhone || input == .both:input == .flippedMac || input == .both
            var joints=[String:Landmark]()
            func mark(_ name:String,_ p:P) {
                let v=q.act(p)
                let point=center+V2(v.x,v.y)*k
                joints[name]=Landmark(x:Double(point.x/1280),y:Double(point.y/720),confidence:0.96)
            }
            for s:Float in [-1,1] {
                let key=s<0 ? "right_":"left_"
                let d=flipped ? -s:s
                mark(key+"shoulder",P(160*d,0,0))
                if phone {mark(key+"hip",P(87*s,504,0))}
                if phone || input != .profileOnly {
                    let depth:Float=input == .behind ? 1:-1
                    let line=simd_normalize(P(d*(27-94*crossing),273-84*crossing,-28+depth*197*crossing))
                    let elbow=P(162*d,0,0)+line*280
                    let forearm=simd_normalize(P(-d*(79+149*crossing),221-272*crossing,-40+depth*55*crossing))
                    mark(key+"elbow",elbow)
                    mark(key+"wrist",elbow+forearm*238)
                }
            }
            if !phone && input != .clean && input != .crossed && input != .behind {
                joints.removeValue(forKey:"right_shoulder")
            }
            let f=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,personCount:1,joints:joints)
            let p=Projection(origin:center,right:V2(k,0),down:V2(0,k))
            let map=PoseMap(frameSize:V2(1280,720),joints:joints)
            return (Rig(p,map:map,trim:Trim(),plate:.bones,yaw:angle,monocular:false),f)
        }
        for input in Input.allCases {
            var previous:SharedBody?
            var minimum=V2(repeating:Float.infinity)
            for tick in 0..<36 {
                let mode:Input=tick<6 ? .clean:input
                let crossing:Float=mode == .crossed || mode == .behind ? min(1,Float(tick-6)/16):0
                let (a,front)=observe(tick,mode,false,crossing)
                let (b,other)=observe(tick,mode,true,crossing)
                guard let model=SharedBody(a,b,front:front,other:other,macSource:mode == .clean || crossing>0 ? .measured:.held,
                    phoneSource:.measured,offset:offset,head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),
                    previous:previous) else {fatalError("Lost pair")}
                previous=model
                let m=model.view(phone:false)
                let origin=m.transforms[0].camera(P(0,-77,1315),m.scale)
                for i in 0...1 {
                    let upper=m.transforms[10+i],lower=m.transforms[12+i]
                    checkRibClearance(m,i)
                    let bend=upper.camera(elbows[i],m.scale),tip=lower.camera(EndAtlas.wrist[i],m.scale)
                    let s:Float=i==0 ? -1:1
                    let points=V2(bend.x-origin.x,tip.x-origin.x)*s/m.scale
                    minimum=simd_min(minimum,points)
                    if crossing==1 && tick==35 {
                        let depth=(tip.z-origin.z)/m.scale
                        precondition(points.y < -95 && (mode == .behind ? depth>100:depth < -140),
                                     "Lost a real crossing, wrist \(points.y), depth \(depth)")
                    }
                }
            }
            print("Paired arms",sign,input,"minimum elbow and wrist offsets",minimum)
            if input != .crossed && input != .behind {
                precondition(minimum.x>140 && minimum.y>60,"Exchanged arms during crop")
            }
        }
    }
}

#if ARM_CROSS_MAIN
@main enum ArmCrossChecks {
    static func main() {
        checkCrossedArms()
        if CommandLine.arguments.count>1 {checkLimbMotion();checkPairedReach()}
    }
}
#endif
