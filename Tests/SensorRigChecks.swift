import Foundation

// Exercise the observation and ownership paths without starting the hub.
func checkSensorRig() {
    // At 600 px focal length, 2 m range and 0.4 m shoulder span we see
    // 120 px across and 180 px down the torso. Reverse both label pairs
    // to model a detector that treats a back view as a frontal image.
    func sample(_ role:SensorRole,fx:Float=600,z:Float=2,people:Int=1,
                backSign:Float = -1,turned:Bool=false)->SensorFrame {
        let c:Float=role == .back ? backSign*(turned ? 0.8:1):0
        let d:Float=role == .back && turned ? backSign*0.6:0
        var marks=[String:SensorJoint]()
        for (part,y,factor) in [("shoulder",Float(0.25),Float(1)),("hip",0.55,0.5)] {
            for side:Float in [-1,1] {
                let name=(side>0 ? "left_":"right_")+part
                marks[name]=SensorJoint(x:0.5+side*factor*c*60/800,y:y,confidence:0.96,
                                        meters:z+side*factor*d*0.2)
            }
        }
        marks["chest"]=SensorJoint(x:0.5,y:0.34,confidence:0.96,meters:z)
        return SensorFrame(role:role,width:800,height:600,fx:fx,fy:fx,cx:400,cy:300,personCount:people,
                           joints:marks,jpeg:Data(),mask:Data(),maskWidth:0,maskHeight:0)
    }

    let room=SensorRoom()
    var switches=[SensorRole?](),delivered=[SensorRole]()
    room.onSwitch={switches.append($0)}
    room.onPrimary={frame,_ in delivered.append(frame.role)}
    func put(_ id:String,_ role:SensorRole,_ t:Double) {
        room.receive(id,sample(role),time:t,now:t+0.01)
    }
    put("rear",.back,1)
    precondition(room.primary==nil && switches.isEmpty)
    put("a",.left,1)
    put("other",.left,1.02)
    put("a",.left,1)
    room.receive("b",sample(.right),time:1,now:1.2)
    precondition(delivered == [.left] && room.active == [.left,.back])
    for _ in 0..<10 {room.rig.calibrate(time:1.05,ratio:1.5)}
    precondition(!room.rig.calibrated(.left),"Repeated observations counted as fresh")
    for i in 1...5 {
        let t=1+Double(i)*0.06
        put("a",.left,t)
        put("b",.right,t)
        put("rear",.back,t)
        room.rig.calibrate(time:t,ratio:1.5)
    }
    precondition(room.depth == [.left,.right,.back] && SensorRole.allCases.allSatisfy(room.rig.calibrated))
    precondition(abs((room.rig.depthSpan(.left,time:1.30) ?? 0)-120)<0.01)
    room.receive("a",sample(.left,fx:750,z:1.5),time:1.35,now:1.36)
    precondition(abs((room.rig.depthSpan(.left,time:1.35) ?? 0)-200)<0.01)
    precondition(room.rig.depthSpan(.left,time:1.51)==nil)
    let stale=room.rig.evidence(time:1.51,primary:.left,ratio:1.5,hipRatio:0.5)
    precondition(stale.chest.isEmpty && stale.hips.isEmpty)

    put("b",.right,2.1)
    put("rear",.back,2.1)
    room.expire(2.25)
    precondition(switches == [.left,.right] && room.active == [.right,.back] && !room.rig.calibrated(.left))
    put("b",.right,2.3)
    precondition(delivered.last == .right)
    room.receive("b",sample(.right,people:2),time:2.31,now:2.32)
    precondition(room.rig.depthSpan(.right,time:2.32)==nil,"Crowd retained old measurements")
    room.leave("b")
    precondition(room.primary==nil && room.active == [.back])
    put("other",.left,2.35)
    precondition(room.primary == .left && room.rig.depthSpan(.left,time:2.35)==nil)
    room.stop()
    precondition(room.active.isEmpty && room.depth.isEmpty && !room.rig.calibrated(.back))

    for sign:Float in [-1,1] {
        var rig=SensorRig()
        for i in 0..<5 {
            let t=Double(i)/20
            for role in SensorRole.allCases {rig.ingest(sample(role,backSign:sign),time:t)}
            rig.calibrate(time:t,ratio:1.5)
        }
        rig.ingest(sample(.back,backSign:sign,turned:true),time:0.24)
        let axes=rig.evidence(time:0.24,primary:.left,ratio:1.5,hipRatio:0.5)
        for rays in [axes.chest,axes.hips] {
            precondition(rays.count==3 && rays.allSatisfy{$0.quality>0})
            let projected=rays.filter{$0.y != nil}
            precondition(projected.contains{abs($0.offset - .pi/2)<0.001 && abs($0.x)<0.001})
            precondition(projected.contains{abs($0.offset - .pi)<0.001 && abs($0.x+0.8)<0.001})
            precondition(rays.contains{$0.y==nil && abs($0.offset - .pi/2)<0.001 && abs($0.x+0.6)<0.001})
        }
    }

    let packet=sample(.right).encoded()!
    precondition(SensorFrame.decode(packet)?.role == .right)
    // Bypass the sender's validation to test the receiving boundary.
    let fields=try! PropertyListSerialization.propertyList(from:packet,format:nil) as! [String:Any]
    for (key,value) in [("width",1921),("maskWidth",513),("cx",801),("personCount",-1),("fx",0)] {
        var invalid=fields
        invalid[key]=value
        let data=try! PropertyListSerialization.data(fromPropertyList:invalid,format:.binary,options:0)
        precondition(SensorFrame.decode(data)==nil,"Invalid sensor field accepted: "+key)
    }
    precondition(sample(.left,z:31).encoded()==nil && SensorFrame.decode(Data(count:1_000_001))==nil)
    print("PASS sensor ownership, side failover, three-view calibration, depth, axis signs and packet bounds")
}
