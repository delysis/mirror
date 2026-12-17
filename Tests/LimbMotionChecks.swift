import CoreVideo
import simd

// Independently rotate a pair of canonical observations through the rear
// seam. Both cameras see the same true joints in their common frame.
func checkLimbMotion() {
    typealias P = CameraPoint
    let dt: Float = 1/30
    let chest = P(0,-77,1315), elbow = P(-212,-69,1040), knee = P(-73,-82,374)
    let wrist = EndAtlas.wrist[0], ankle = EndAtlas.ankle[0], gh = Rig.glenohumeral[0]
    var surface: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,32,32,kCVPixelFormatType_32BGRA,nil,&surface)==0)
    var marks = [String:Landmark]()
    for side in ["left_","right_"] {
        for joint in ["shoulder","elbow","wrist","knee","ankle"] {
            marks[side+joint] = Landmark(x:0.5,y:0.5,confidence:0.97)
        }
    }
    enum Input {case good, swapped, missing, spin}
    func solve(_ yaw:Float, _ previous:Rig?, _ input:Input = .good,
               reach:Float=0, elapsed:Float=dt, calibrated:Bool=false) -> Rig {
        let torso = Bone.rotation(0,yaw,0)
        let basis = Bone.basis(torso,P(repeating:1),pivot:chest,target:.zero,scale:1)
        var observation = Rig(scale:1)
        if input != .missing {
            for id in [26,27,28,29] + Array(10...21) + Array(30...105) {
                observation.transforms[id] = basis
            }
            if input == .swapped {
                for (id,pivot) in [(28,gh),(10,elbow),(12,wrist),(16,knee),(18,ankle)] {
                    for i in 0...1 {
                        let p = pivot*P(i==0 ? 1:-1,1,1)
                        let other = basis.camera(p*P(-1,1,1),1)
                        observation.transforms[id+i] = Bone.basis(torso,P(repeating:1),pivot:p,target:other,scale:1)
                    }
                }
            }
            if reach != 0 || input == .spin {
                let q = torso * simd_quatf(angle: input == .spin ? .pi:reach, axis:P(0,1,0))
                let pivot = input == .spin ? wrist:gh
                for id in (input == .spin ? [14]:[10,12,14]) + Array(30...48) {
                    observation.transforms[id] = Bone.basis(q,P(repeating:1),pivot:pivot,target:basis.camera(pivot,1),scale:1)
                }
            }
        }
        let f = PoseFrame(pixelBuffer:surface!,time:0,personCount:1,joints:input == .missing ? [:]:marks)
        var model = Rig(scale:1)
        model.transforms[0] = basis
        model.transforms[130] = basis
        if calibrated {
            for i in 0..<12 {model.limbs[i]=V4(0.86,0,0,i%4<2 ? 1.14:0.91)}
        }
        model.mergeLimbs(observation,observation,offset:.pi/2,front:f,side:f,previous:previous,dt:elapsed)
        return model
    }
    func check(_ rig:Rig, _ yaw:Float, reach:Float=0) {
        let b = rig.transforms
        let q = Bone.rotation(0,yaw,0)
        func joint(_ a:Int,_ c:Int,_ p:P) {
            precondition(b[a].active && b[c].active)
            precondition(simd_distance(b[a].camera(p,1),b[c].camera(p,1))<0.004,"Split joint \(a) / \(c)")
        }
        for i in 0...1 {
            joint(0,26+i,Rig.sternoclavicular[i])
            joint(26+i,28+i,Rig.acromioclavicular[i])
            joint(28+i,10+i,Rig.glenohumeral[i])
            joint(10+i,12+i,elbow*P(i==0 ? 1:-1,1,1))
            joint(12+i,14+i,EndAtlas.wrist[i])
            joint(16+i,18+i,knee*P(i==0 ? 1:-1,1,1))
            joint(18+i,20+i,EndAtlas.ankle[i])
            var index=30+i*19
            for finger in EndAtlas.hand[i] {
                var parent=14+i
                for point in finger.dropLast() {
                    joint(parent,index,point)
                    parent=index
                    index+=1
                }
            }
        }
        let hand = gh + simd_quatf(angle:reach,axis:P(0,1,0)).act(wrist-gh)
        precondition(simd_distance(b[12].camera(wrist,1),q.act(hand-chest))<0.03,"Arm lagged or switched sides")
        precondition(simd_distance(b[18].camera(ankle,1),q.act(ankle-chest))<0.03,"Leg lagged or switched sides")
    }
    let initial:Float=2.5
    var last=solve(initial,nil)
    for n in 1...10 {
        let yaw=initial+Float(n)*0.13
        let input:Input = n==5 ? .swapped:(6...8).contains(n) ? .missing:.good
        last=solve(yaw,last,input)
        check(last,yaw)
    }
    let yaw:Float=3.8
    check(solve(yaw,last,reach:1.2,elapsed:0),yaw)
    let spin=solve(yaw,last,.spin)
    check(spin,yaw)
    let angle = (spin.transforms[14].orientation(1)*last.transforms[14].orientation(1).inverse).angle
    precondition(min(angle,2 * .pi-angle)<=14*dt+0.001,"Unbounded wrist roll")
    for n in 1...5 {
        let reach=Float(n)*0.25
        last=solve(yaw,last,reach:reach)
        check(last,yaw,reach:reach)
    }
    for _ in 0..<9 {last=solve(yaw,last,.missing)}
    for id in Array(10...21)+Array(30...105) {precondition(!last.transforms[id].active,"Carried stale limb")}
    check(solve(yaw,last),yaw)
    let reset=solve(yaw,solve(yaw,nil),reach:1.8,elapsed:0.7)
    check(reset,yaw,reach:1.8)
    var calibrated=solve(yaw,nil,calibrated:true)
    for i in 1...5 {
        calibrated=solve(yaw+Float(i)*0.08,calibrated,.missing,calibrated:true)
        for (id,a,b) in [(10,gh,elbow),(12,elbow,wrist),(16,P(-87,-80,811),knee),(18,knee,ankle)] {
            let link=calibrated.transforms[id]
            let expected=simd_distance(a,b)*calibrated.limbs[id-10].w
            precondition(abs(simd_distance(link.camera(a,1),link.camera(b,1))-expected)<0.005,
                         "Changed calibrated length during a gap")
        }
    }
    print("PASS rear turn, swapped sides, limb gaps, wrist spin, fast reach and time discontinuity")
}

#if LIMB_MOTION_MAIN
@main enum LimbMotionChecks {
    static func main() {checkLimbMotion()}
}
#endif
