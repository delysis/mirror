import Foundation
import Combine

/// One owner per anatomical position. Callbacks and the tracking sessions
/// share the main queue. A replacement camera gets a fresh calibration.
final class SensorRoom:ObservableObject {
    private let hub=SensorHub()
    private var owners=[SensorRole:String]()
    private var last=[SensorRole:Double]()
    private var timer:Timer?
    var rig=SensorRig()
    @Published private(set) var code:String?
    @Published private(set) var failed=false
    @Published private(set) var count=0
    @Published private(set) var primary:SensorRole?
    @Published private(set) var active=Set<SensorRole>()
    @Published private(set) var depth=Set<SensorRole>()
    var onSwitch:((SensorRole?)->Void)?
    var onPrimary:((SensorFrame,Double)->Void)?
    func start() {
        hub.onCode={ [weak self] code in self?.code=code;self?.failed=code==nil }
        hub.onCount={ [weak self] in self?.count=$0 }
        hub.onLeave={ [weak self] in self?.leave($0) }
        hub.onFrame={ [weak self] id,bytes,time in
            let now=ProcessInfo.processInfo.systemUptime
            guard now-time<=0.15,let frame=SensorFrame.decode(bytes) else {return}
            self?.receive(id,frame,time:time,now:now)
        }
        timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){ [weak self] _ in
            self?.expire(ProcessInfo.processInfo.systemUptime)
        }
        hub.start()
    }
    func receive(_ id:String,_ frame:SensorFrame,time:Double,now:Double) {
        let role=frame.role
        guard (0...0.15).contains(now-time),time>(last[role] ?? -.infinity) else {return}
        if let previous=owners.first(where:{$0.value==id}),previous.key != role {leave(id)}
        guard owners[role]==nil || owners[role]==id else {return}
        owners[role]=id
        last[role]=time
        rig.ingest(frame,time:time)
        if !active.contains(role) {active.insert(role)}
        let measured=frame.joints["chest"]?.meters != nil
        if measured != depth.contains(role) {
            if measured {depth.insert(role)} else {depth.remove(role)}
        }
        if primary==nil,role != .back {primary=role;onSwitch?(role)}
        if primary==role {onPrimary?(frame,time)}
    }
    func expire(_ now:Double) {
        for (role,id) in owners where now-(last[role] ?? 0)>0.85 {leave(id)}
    }
    func leave(_ id:String) {
        guard let role=owners.first(where:{$0.value==id})?.key else {return}
        rig.remove(role)
        owners[role]=nil;last[role]=nil
        active.remove(role);depth.remove(role)
        if primary==role {
            primary=SensorRole.allCases.first{$0 != .back && active.contains($0)}
            onSwitch?(primary)
        }
    }
    func stop() {
        timer?.invalidate();timer=nil
        onSwitch=nil;onPrimary=nil
        hub.stop()
        rig=SensorRig();owners.removeAll();last.removeAll()
        primary=nil;active=[];depth=[];code=nil
    }
    deinit {timer?.invalidate()}
}
