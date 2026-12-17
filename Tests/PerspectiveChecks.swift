import CoreVideo
import Foundation
import simd

// Compare actual isolated Metal coverage to independently projected atlas
// vertices. The observed frame is blank, so it cannot guide the fit.
func checkPerspective(_ draw:(String?,Exposure,Int,Int)throws->[UInt32],resources:URL) throws {
    typealias P=CameraPoint
    let w=1280,h=720
    let source=ScanChecks.buffer(w,h,kCVPixelFormatType_32BGRA)
    precondition(CVPixelBufferLockBaseAddress(source,[])==0)
    memset(CVPixelBufferGetBaseAddress(source)!,0,h*CVPixelBufferGetBytesPerRow(source))
    CVPixelBufferUnlockBaseAddress(source,[])
    let frame=PoseFrame(pixelBuffer:source,time:0,personCount:1,joints:[:])
    // Round trip the actual inverse used for paired tracking, with distinct
    // principal points, offsets and magnification in each view.
    func view(_ origin:P,_ principal:V2,_ f:Float,_ k:Float)->(Rig,PoseFrame) {
        var rig=Rig(scale:k)
        rig.perspective=V4(principal.x,principal.y,origin.z,1/f)
        let aspect:Float=f>900 ? 1.02:0.977
        rig.verticalLens=V2(origin.y,aspect)
        let optics=CameraOptics(focal:V2(f,f*aspect),center:principal,size:V2(Float(w),Float(h)))
        func shoulder(_ side:Float)->Landmark {
            Landmark(x:Double(origin.x+side*160*k)/Double(w),y:Double(origin.y)/Double(h),confidence:1)
        }
        let input=PoseFrame(pixelBuffer:source,time:0,personCount:1,
                            joints:["right_shoulder":shoulder(-1),"left_shoulder":shoulder(1)],optics:optics)
        return (rig,input)
    }
    let a=P(592,305,71),b=P(727,268,-49),scales=V2(0.8,0.36)
    let (mac,front)=view(a,V2(671,348),910,scales.x)
    let (phone,side)=view(b,V2(624,327),824,scales.y)
    for offset:Float in [-1.21,1.33] {
        let turn=simd_quatf(angle:-offset,axis:P(0,1,0))
        let pair=PairedProjection(front,side,offset:offset,scales:scales)!
        var missing=side
        missing.optics=nil
        precondition(PairedProjection(front,missing,offset:offset,scales:scales)==nil)
        for world in [P(-191,-55,-297),P(119,165,223)] {
            let left=mac.projected(a+world*mac.scale),right=phone.projected(b+turn.act(world)*phone.scale)
            precondition(simd_distance(pair.locate(left,right)!,world)<0.002)
        }
    }
    // Replay the same inferred intrinsics for 300 ms. Holding the last
    // measurement must not extend its lifetime by a second hold interval.
    func bodyRig(_ yaw:Float,_ origin:P,_ k:Float)->Rig {
        var r=Rig(scale:k)
        let basis=Bone.basis(Bone.rotation(0,yaw,0),P(repeating:k),
                             pivot:P(0,-77,1315),target:origin,scale:k)
        for id in [0,113,122,130] {r.transforms[id]=basis}
        return r
    }
    let left=bodyRig(0,a,scales.x),right=bodyRig(-.pi/2,b,scales.y)
    var previous:SharedBody?
    for tick in 0...20 {
        let t=Double(tick)/30
        var inferred=tick<=9 ? front.optics:nil
        inferred?.inferredAt=0
        let f=PoseFrame(pixelBuffer:source,time:t,personCount:1,joints:front.joints,optics:inferred)
        let g=PoseFrame(pixelBuffer:source,time:t,personCount:1,joints:side.joints,optics:side.optics)
        let body=SharedBody(left,right,front:f,other:g,macSource:.measured,phoneSource:.measured,offset:.pi/2,
                            head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:previous)!
        let lens=body.view(phone:false)
        if tick<=9 {
            precondition(abs(lens.perspective.w*910-1)<0.0001 && abs(lens.verticalLens.y-1.02)<0.0001)
        } else if tick>=18 {
            precondition(lens.perspective.w==0)
        } else if tick==12 {
            precondition(lens.perspective.w>0 && lens.perspective.w*910<1)
        }
        precondition(abs(body.view(phone:true).perspective.w*824-1)<0.0001)
        previous=body
    }
    // When just the face remains, the observed eye midpoint is already a
    // pixel position. The calibrated rendering must land back on it.
    let orbit=P(-0.66,-161.16,1517.74)
    for target in [V2(440,160),V2(876,240)] {
        var close=left
        close.transforms[1]=Bone.basis(Bone.rotation(0,0,0),P(repeating:scales.x),pivot:orbit,
                                        target:P(target.x,target.y,0),scale:scales.x)
        let eye=Landmark(x:Double(target.x+24)/Double(w),y:Double(target.y)/Double(h),confidence:1)
        let f=PoseFrame(pixelBuffer:source,time:0,personCount:1,joints:["left_eye":eye],optics:front.optics)
        let body=SharedBody(close,right,front:f,other:side,macSource:.portrait,phoneSource:.measured,offset:.pi/2,
                            head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim())!
        let rig=body.view(phone:false)
        let result=rig.projected(rig.transforms[1].camera(orbit,rig.scale))
        precondition(simd_distance(result,target)<0.01,"Portrait eye midpoint \(result), expected \(target)")
    }
    // The same single eye is not an origin measurement when a held
    // projection already carries the shoulders. Exercise each lens with
    // a disappearing and returning eye, even without a fresh shoulder pair.
    for phoneHeld in [false,true] {
        var last:SharedBody?
        for tick in 0...5 {
            let eye=Landmark(x:0.74,y:0.31,confidence:0.96)
            func observed(_ frame:PoseFrame,held:Bool)->PoseFrame {
                var joints=frame.joints
                if held && tick>2 {joints.removeAll()}
                if held && !tick.isMultiple(of:2) {joints["left_eye"]=eye}
                return PoseFrame(pixelBuffer:source,time:Double(tick)/30,personCount:1,joints:joints,optics:frame.optics)
            }
            let f=observed(front,held:!phoneHeld),g=observed(side,held:phoneHeld)
            var main=left,profile=right
            let k=phoneHeld ? scales.y:scales.x
            let skull=Bone.basis(Bone.rotation(0,0,0),P(repeating:k),pivot:orbit,target:P(925,223,0),scale:k)
            if phoneHeld {profile.transforms[1]=skull}
            else {main.transforms[1]=skull}
            let body=SharedBody(main,profile,front:f,other:g,
                                macSource:phoneHeld ? .measured:.held,phoneSource:phoneHeld ? .held:.measured,
                                offset:.pi/2,head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:last)!
            for isPhone in [false,true] {
                let view=body.view(phone:isPhone)
                let actual=view.transforms[0].camera(P(0,-77,1315),view.scale)
                precondition(simd_distance(actual,isPhone ? b:a)<0.01,"An eye moved the held chest")
            }
            last=body
        }
    }
    let mesh=try Data(contentsOf:resources.appendingPathComponent("mesh.bin"),options:.mappedIfSafe)
    let arm=mesh.withUnsafeBytes { (raw:UnsafeRawBufferPointer)->[P] in
        var result=[P]()
        for i in 0..<Int(raw.loadUnaligned(as:UInt32.self)) {
            let q=raw.loadUnaligned(fromByteOffset:8+16*i,as:SIMD4<Int16>.self)
            guard q.w==12 else {continue}
            result.append(P(Float(q.x),Float(q.y),Float(q.z))/16)
        }
        return result
    }
    precondition(!arm.isEmpty)
    let principal=V2(718,318),f:Float=900,k:Float=0.91,anchor:Float=81
    let pivot=P(-212,-69,1040)
    func reference(_ camera:P,_ calibrated:Bool)->V2 {
        let xy=V2(camera.x,camera.y)
        guard calibrated else {return xy}
        let z=(f+camera.z-anchor)/k
        let relative=V2(xy.x-principal.x,(xy.y-251)*1.024+251-principal.y)
        return principal+relative/k*(f/z)
    }
    func bounds(_ points:[V2])->V4 {
        precondition(!points.isEmpty)
        var lo=points[0],hi=points[0]
        for p in points {lo=simd_min(lo,p);hi=simd_max(hi,p)}
        return V4(lo.x,lo.y,hi.x,hi.y)
    }
    var maxError:Float=0
    for offset:Float in [-255,238,0] {
        let calibrated=offset != 0
        let elbow=P(452,251,anchor+offset)
        var bone=Bone.basis(Bone.rotation(-0.22,0.41,-0.13),P(repeating:k),pivot:pivot,target:elbow,scale:k)
        bone.ink=V4(1,0.82,0.75,1)
        var rig=Rig(scale:k)
        if calibrated {
            rig.perspective=V4(principal.x,principal.y,anchor,1/f)
            rig.verticalLens=V2(251,1.024)
        }
        rig.transforms[12]=bone
        let expected=bounds(arm.map{reference(bone.camera($0,k),calibrated)})
        let exposure=Exposure(frame:frame,rig:rig,plate:.bones,look:.cast,idle:false,spectrum:false,paired:true)
        let image=try draw(nil,exposure,w,h)
        var covered=[V2]()
        for i in image.indices where (image[i]>>16)&255>36 {
            covered.append(V2(Float(w-i%w)-0.5,Float(i/w)+0.5))
        }
        let actual=bounds(covered)
        let error=simd_abs(actual-expected).max()
        maxError=max(maxError,error)
        precondition(error<3,"Projected arm bounds \(actual) vs pinhole \(expected)")
        // The guide's two hip sockets have different depths, as in a turn.
        rig.guides=Array(repeating:.zero,count:4)
        rig.transforms[130]=Bone.basis(Bone.rotation(0,1.1,0),P(repeating:k),pivot:P(0,-80,811),
                                      target:elbow,scale:k)
        let guide=exposure.checks(rig)[0]
        for i in 0...1 {
            let point=rig.transforms[130].camera(P(i==0 ? -87:87,-80,811),k)
            precondition(simd_distance(V2(guide[i*2],guide[i*2+1]),reference(point,calibrated))<0.001)
        }
        if calibrated {
            precondition(abs(rig.lensGain(anchor-2*f)-1/0.45)<0.0001)
        } else {
            precondition(rig.projected(elbow)==V2(elbow.x,elbow.y))
        }
    }
    print("PASS paired perspective • near, far, absent intrinsics, hip guides, max arm edge error px",maxError)
}
