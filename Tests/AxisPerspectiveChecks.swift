import Foundation
import simd

// A centered calibration followed by a close forward bend. The phone sees
// the shoulders near one edge of a wide lens. Perspective separates them
// horizontally even though the person has neither turned nor tilted.
func checkAxisPerspective() {
    typealias P=CameraPoint
    let rad=Float.pi/180,center=V2(640,360)
    let front=ScanChecks.fixture(yaw:0,shoulders:142)
    var worst:Float=0
    for sign:Float in [-1,1] {
        let offset=sign*75*rad
        let side=ScanChecks.fixture(yaw:offset,shoulders:105)
        let phoneRotation=simd_quatf(angle:-offset,axis:P(0,1,0))
        for loseShoulder in [false,true] {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .radiant
            for tick in 1...133 {
                let t=Double(tick)/30
                let u=clipped(Float(tick-75)/36,0,1)
                let pitch=u*59*rad
                func frame(_ lateral:Bool)->PoseFrame {
                    let time=t-(lateral ? 0.01:0)
                    if tick<=75 {
                        let f=lateral ? side:front
                        return PoseFrame(pixelBuffer:f.pixelBuffer,time:time,personCount:1,
                                         joints:f.joints,mask:f.mask,face:f.face,head:f.head)
                    }
                    let focal:Float=lateral ? 700:900
                    let range=focal*320/(lateral ? 105:142)*(1-u)+(lateral ? 2450:870)*u
                    let anchor=V2(lateral ? -sign*0.6*u*focal:0,-207*(1-u)+(lateral ? -50:40)*u)
                    let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:center*2)!
                    func pixel(_ p:P)->V2 {
                        let q=lateral ? phoneRotation.act(p):p
                        return center+(anchor*range+V2(q.x,q.y)*focal)/(range+q.z)
                    }
                    var joints=[String:Landmark]()
                    func mark(_ name:String,_ p:P) {
                        let v=pixel(p)/(center*2)
                        guard v.min()>=0,v.max()<=1 else {return}
                        joints[name]=Landmark(x:Double(v.x),y:Double(v.y),confidence:0.96)
                    }
                    for s:Float in [-1,1] {
                        let key=s<0 ? "right_":"left_"
                        let cropped = !lateral && u>0.5
                        if !cropped || !loseShoulder || s<0 {mark(key+"shoulder",P(s*160,0,0))}
                        if !cropped {mark(key+"hip",P(s*87,504*cos(pitch),504*sin(pitch)))}
                        mark(key+"eye",P(s*30,-143,-120))
                    }
                    let face=lateral ? nil:FaceFit(leftEye:pixel(P(30,-143,-120)),rightEye:pixel(P(-30,-143,-120)),
                                                   chin:pixel(P(0,-50,-120)),yaw:0,pitch:0)
                    let k=focal/(range-120)
                    let box=lateral ? nil:HeadBox(center:pixel(P(0,-113,-120)),size:V2(repeating:160*k),yaw:0,pitch:0)
                    return PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,joints:joints,
                                     face:face,head:box,optics:optics)
                }
                phone.accept(frame(true))
                mac.accept(frame(false))
                if tick==18 {mac.calibrate()}
                guard tick>=94 else {continue}
                guard mac.calibrated,let rig=mac.exposure.rig else {fatalError("Off-axis bend lost the front rig")}
                let q=rig.transforms[0].orientation(rig.scale)
                let across=q.act(P(1,0,0))
                worst=max(worst,abs(atan2(across.y,across.x))/rad)
                if tick>=124 {
                    let up=q.act(P(0,0,1))
                    precondition(abs(atan2(-up.z,-up.y)-pitch)<12*rad,"Lost real forward bend")
                }
            }
        }
    }
    print("Off-axis forward bends • maximum false shoulder roll in degrees",worst)
    precondition(worst<12,"Off-axis shoulder parallax became a tilted torso")
}
