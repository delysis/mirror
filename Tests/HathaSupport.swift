import Foundation
import simd

extension HathaChecks {
    // Observe inputs before the session can synthesize, relabel or hold
    // a joint. An intact rig can still refer to an old displayed image.
    struct Evidence {
        enum Source:Int {case local,partner,hidden}
        private var seen=[Double](repeating:-.infinity,count:24)

        static func current(_ age:Double)->Bool {(-1e-6...0.100001).contains(age)}

        mutating func observe(_ f:PoseFrame,lens:Int) {
            guard f.personCount==1 else {return}
            for j in 0..<12 {
                guard let p=f.joints[names[j]],p.confidence>=0.25,
                      (0...1).contains(p.x),(0...1).contains(p.y) else {continue}
                let index=lens*12+j
                seen[index]=max(seen[index],f.time)
            }
        }

        func source(_ j:Int,lens:Int,now:Double)->Source {
            if Self.current(now-seen[lens*12+j]) {return .local}
            if Self.current(now-seen[(1-lens)*12+j]) {return .partner}
            return .hidden
        }
    }

    // Audit each rendered arm independently. Closest approach in normalized
    // thorax coordinates catches a crossing even with both ends outside.
    // This checks link centerlines against a proxy, not skin triangles.
    struct ViewAudit {
        let age:Double?
        let visible:Bool
        private(set) var contacts=Set<Int>()
        private(set) var crossings=0
        private(set) var insideSockets=0
        private(set) var entries=0

        static func closest(_ a:P,_ b:P)->Float {
            let d=b-a
            let t=clipped(-simd_dot(a,d)/max(1e-10,simd_length_squared(d)),0,1)
            return simd_length(a+d*t)
        }

        init(_ view:Exposure,now:Double) {
            age=view.frame.map{now-$0.time}
            visible=view.rig != nil && !view.idle && view.opacity>0 && age.map(Evidence.current)==true
            guard let rig=view.rig,rig.scale>0 else {return}
            let chest=rig.transforms[0],k=rig.scale
            guard chest.active else {return}
            let band=rig.bands[10]
            let center=chest.camera(P(0,-79-26*band.y,1174),k)
            let inverse=chest.orientation(k).inverse
            let axial=hypot(simd_length(chest.dz)/k,chest.depth.z)
            let radii=P(164*band.x,137*band.y,238*axial)
            precondition(radii.min()>1)
            for i in 0...1 {
                let elbow=P(i==0 ? -212:212,-69,1040)
                for (id,a,b,j) in [(10+i,Rig.glenohumeral[i],elbow,i),(12+i,elbow,EndAtlas.wrist[i],2+i)] {
                    let bone=rig.transforms[id]
                    guard bone.active else {continue}
                    func local(_ p:P)->P {inverse.act(bone.camera(p,k)-center)/k/radii}
                    let start=local(a)
                    let distance=Self.closest(start,local(b))
                    guard distance<0.999 else {continue}
                    contacts.insert(j);contacts.insert(j+2)
                    crossings+=1
                    // An over-wide fitted torso can enclose the socket.
                    // Count this even if the arm immediately moves out.
                    let radius=simd_length(start)
                    if j<2 && radius<0.999 {insideSockets+=1}
                    if j>=2 || distance<min(1,radius)-0.001 {entries+=1}
                }
            }
        }

        func hit(_ joint:Int,_ error:P?)->Bool {
            guard visible,let error,!contacts.contains(joint) else {return false}
            return simd_length(error)<100
        }

        static func check() {
            let input=PoseFrame(pixelBuffer:ScanChecks.base,time:1,personCount:1,
                                joints:["left_elbow":Landmark(x:0.4,y:0.6,confidence:1)])
            var evidence=Evidence()
            evidence.observe(input,lens:1)
            precondition(evidence.source(3,lens:1,now:1.1) == .local)
            precondition(evidence.source(3,lens:0,now:1.1) == .partner)
            precondition(evidence.source(3,lens:1,now:1.101) == .hidden)
            precondition(evidence.source(2,lens:1,now:1) == .hidden)
            var view=Exposure(frame:input,rig:Rig(scale:1),idle:false)
            let live=ViewAudit(view,now:1.02)
            precondition(live.hit(3,P(65,0,0)) && !live.hit(3,nil) && !live.hit(3,P(100,0,0)))
            precondition(!ViewAudit(view,now:1.11).hit(3,P(65,0,0)))
            view.opacity=0
            precondition(!ViewAudit(view,now:1.02).hit(3,.zero))
            precondition(closest(P(-2,0,0),P(2,0,0))==0 && closest(P(-2,-1.1,0),P(2,-1.1,0))>1)
            precondition(closest(P(-2,0,0),P(-1.1,0,0))>1)
            precondition(closest(P(0.95,0,0),P(2,0,0))==0.95)
        }
    }
}
