import Foundation
import CoreVideo

/// Replay actual wire packets through the side session, paired scan and
/// rendered pelvis. The primary cameras then lose both hip baselines.
func checkSensorSession() {
    let mac=Session(),room=SensorRoom()
    mac.attachSensors(room)
    defer {mac.stop()}
    mac.guides=true
    let front=ScanChecks.fixture(yaw:0,shoulders:142)
    let span:Float=120
    func packet(_ role:SensorRole,_ turn:Float=0,missing:Bool=false)->SensorFrame {
        let frame=ScanChecks.fixture(yaw:role.azimuth,shoulders:span)
        let mask=frame.mask!
        precondition(CVPixelBufferLockBaseAddress(mask,.readOnly)==0)
        defer {CVPixelBufferUnlockBaseAddress(mask,.readOnly)}
        let ptr=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
        var bytes=Data(count:256*144)
        for y in 0..<144 {
            for x in 0..<256 {bytes[y*256+x]=ptr[(y*5/2)*CVPixelBufferGetBytesPerRow(mask)+x*5/2]}
        }
        var joints=[String:SensorJoint]()
        for (name,j) in frame.joints where (0...1).contains(j.y) && (0...1).contains(j.x) {
            joints[name]=SensorJoint(x:Float(j.x),y:Float(j.y),confidence:0.92,meters:nil)
        }
        for sign:Float in [-1,1] {
            let name=sign>0 ? "left_hip":"right_hip"
            let yaw=role.azimuth+turn
            let x=0.5+sign*0.27*span*cos(yaw)/1280
            let z=2+sign*0.27*0.4*sin(yaw)
            joints[name]=missing ? nil:SensorJoint(x:x,y:333/720,confidence:0.92,meters:z)
        }
        joints["root"]=SensorJoint(x:0.5,y:333/720,confidence:0.9,meters:2)
        joints["chest"]=SensorJoint(x:0.5,y:0.26,confidence:0.9,meters:2)
        let result=SensorFrame(role:role,width:960,height:540,fx:450,fy:450,cx:480,cy:270,
            personCount:1,joints:joints,jpeg:Data(),mask:bytes,maskWidth:256,maskHeight:144)
        return SensorFrame.decode(result.encoded()!)!
    }
    let neutral=SensorRole.allCases.map{packet($0)}
    room.receive("left",neutral[0],time:0,now:0.02)
    precondition(mac.phone != nil && !mac.phone!.hasFrame && !mac.running)
    mac.transition(.live)
    var tick=1
    func run(_ count:Int,_ packets:[SensorFrame],missing:Bool=false) {
        for _ in 0..<count {
            let t=Double(tick)/15
            tick+=1
            for packet in packets {
                room.receive(packet.role.rawValue,packet,time:t-0.035,now:t)
            }
            var marks=front.joints
            if missing {marks["left_hip"]=nil;marks["right_hip"]=nil}
            mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,
                                 joints:marks,mask:front.mask,face:front.face,head:front.head))
        }
    }
    run(12,neutral)
    mac.calibrate()
    precondition(mac.pairedScan)
    run(36,neutral)
    precondition(mac.calibrated && mac.progress==nil && mac.stanceReading.paired,
                 "Sensor scan failed: \(String(describing:mac.scanStatus))")
    precondition(SensorRole.allCases.allSatisfy(room.rig.calibrated))
    let primary=packet(.left,missing:true)
    for angle:Float in [0.32,-0.32] {
        run(18,[primary,packet(.right,angle),packet(.back,angle)],missing:true)
        let bone=mac.exposure.rig!.transforms[130]
        let rendered=atan2(-bone.depth.x*mac.exposure.rig!.scale,bone.dx.x)
        print("Auxiliary hip angle",angle,"rendered",rendered,"reading",mac.stanceReading.turn as Any)
        precondition(abs((mac.stanceReading.turn ?? 8)-angle)<0.065 && abs(rendered-angle)<0.065)
    }
    run(14,[primary],missing:true)
    precondition(mac.stanceReading.turn==nil,"Stale auxiliary hips survived")
    room.leave("left")
    precondition(mac.phone != nil && !mac.phone!.hasFrame)
    mac.closeSensors()
    precondition(mac.room==nil && mac.phone==nil && mac.hasFrame)
    print("PASS wire packets through three-phone scan, auxiliary hip constraint, expiry and removal")
}
