import AppKit
import SwiftUI
import simd

private struct Match {
    // Only a validated, contemporaneous mask belongs in the measurement
    // frame. Substitute a held matte at the final presentation boundary.
    var frame:PoseFrame
    var displayMask:CVPixelBuffer?
    var fit:TrackingFit?
    var envelope:HeadEnvelope?
    var trunk:Trunk?
    var standing:StandingSample?
    var excursion:Float

    var displayFrame:PoseFrame {
        var image=frame
        image.mask=displayMask
        return image
    }

    // A late image stays in its own pane. It cannot provide joints, a
    // previous face, or a silhouette to the still-moving mannequin.
    var withoutEvidence:Match {
        let blank=PoseFrame(pixelBuffer:frame.pixelBuffer,time:frame.time,personCount:0,joints:[:])
        return Match(frame:blank,excursion:0)
    }

    // With both shoulders hidden the wrist labels can invert independently.
    // Require the other view to contradict their height order and the local
    // elbow evidence to favor the shorter assignment. Crossed arms alone
    // cannot trigger this correction.
    private func reversedWrists(_ partner:PoseFrame)->Bool {
        guard frame.personCount==1,partner.personCount==1,abs(frame.time-partner.time)<=0.05 else {return false}
        func point(_ f:PoseFrame,_ key:String)->V2? {
            guard let j=f.joints[key],j.confidence>0.5,(0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return V2(Float(j.x)*Float(f.width),Float(j.y)*Float(f.height))
        }
        guard point(frame,"left_shoulder")==nil,point(frame,"right_shoulder")==nil,
              point(partner,"left_shoulder") != nil || point(partner,"right_shoulder") != nil,
              let l=point(frame,"left_wrist"),let r=point(frame,"right_wrist"),
              let a=point(partner,"left_wrist"),let b=point(partner,"right_wrist") else {return false}
        let d=l-r,e=a-b
        guard d.y*e.y<0,abs(d.y)>abs(d.x),abs(e.y)>abs(e.x) else {return false}
        // A few pixels of wrist jitter can reverse both projected orders.
        // Require separated observations and a meaningful reduction in the
        // sum of squared projected forearm lengths.
        let span=BodyAxes(frame).minimumSpan
        guard abs(d.y)>span,abs(e.y)>BodyAxes(partner).minimumSpan else {return false}
        var gain:Float=0
        if let p=point(frame,"left_elbow") {gain+=simd_distance_squared(l,p)-simd_distance_squared(r,p)}
        if let p=point(frame,"right_elbow") {gain+=simd_distance_squared(r,p)-simd_distance_squared(l,p)}
        return gain>span*span
    }

    // Keep the raw observations available to calibration and diagnostics.
    // Relabel the whole chain on the local copy used to build the rig.
    func assigned(_ pose:PairedPose.Solution?,phone:Bool,partner:PoseFrame)->Match {
        guard let pose,let fit else {return self}
        let arms=pose.swapped(phone:phone,hips:false),legs=pose.swapped(phone:phone,hips:true)
        let wrists = !arms && !pose.swapped(phone:!phone,hips:false) && reversedWrists(partner)
        guard arms || legs || wrists else {return self}
        var result=self,joints=fit.joints,raw=frame.joints,ends=frame.extremities
        func reverse(_ parts:[String]) {
            for part in parts {
                let l="left_"+part,r="right_"+part
                (joints[l],joints[r])=(joints[r],joints[l])
                (raw[l],raw[r])=(raw[r],raw[l])
            }
        }
        if arms {
            reverse(["shoulder","elbow","wrist"])
            ends.hands.swapAt(0,1)
            result.trunk?.shoulders.swapAt(0,1)
            result.trunk?.arm.swapAt(0,1)
        } else if wrists {
            reverse(["wrist"])
            ends.hands.swapAt(0,1)
        }
        if legs {
            reverse(["hip","knee","ankle"])
            ends.feet.swapAt(0,1)
            if let n=trunk?.depth.count,n>=4 {
                result.trunk?.depth.swapAt(0,1)
                result.trunk?.depth.swapAt(2,3)
            }
        }
        result.frame=PoseFrame(pixelBuffer:frame.pixelBuffer,time:frame.time,personCount:frame.personCount,
                               joints:raw,mask:frame.mask,face:frame.face,head:frame.head,extremities:ends,
                               spatial:frame.spatial,optics:frame.optics)
        result.fit=TrackingFit(projection:fit.projection,joints:joints,yaw:fit.yaw,partial:fit.partial,
                               bridging:fit.bridging,opacity:fit.opacity,face:fit.face,head:fit.head)
        return result
    }
}

// Main queue only. A selected frame pair, the atlas and its two projections
// are a single snapshot. A slider redraw can invalidate the geometry but
// cannot advance tracking or select a different instant in the second pane.
private struct PairSettings:Equatable {
    let plate:Plate
    let trim,otherTrim:Trim
    let head,scapula:Double
}
private struct PairSnapshot {
    let main,side:Match
    let pose:PairedPose.Solution?
    let offset:Float?
    let head:PairedHead?
    let previous:SharedBody?
    let exposurePeriod:Float
    var submissionStep:Double?
    var heldFrom:Rig?
    var rendered:(settings:PairSettings,main:Rig?,side:Rig?,shared:Bool)?
    var excursion:Float {abs(main.excursion)>abs(side.excursion) ? main.excursion:side.excursion}
}


// Keep the fit check independent of framing, manual trim and the saved scan.
// A short, steady frontal sample sets 100% once. Walking toward the camera
// must never move this reference, even when a shoulder drops out.
private struct GuideScale {
    private(set) var reference:Float?
    private var sample:(start:Double,last:Double,anchor:Float,mean:Float,n:Int)?

    mutating func observe(_ f:PoseFrame,_ fit:TrackingFit?,profile:Bool=false) {
        guard reference == nil else {return}
        guard let fit,!fit.bridging,profile ? abs(cos(fit.yaw))<0.48:abs(fit.yaw)<0.15,f.personCount==1,
              (f.joints["left_shoulder"]?.confidence ?? 0)>=0.4,
              (f.joints["right_shoulder"]?.confidence ?? 0)>=0.4
        else {sample=nil;return}
        let span=simd_length(fit.projection.right)*320
        guard span.isFinite,span>1 else {sample=nil;return}
        guard var s=sample,f.time>s.last,f.time-s.last<0.25,
              abs(span/s.anchor-1)<0.035 else {
            sample=(f.time,f.time,span,span,1)
            return
        }
        s.last=f.time
        s.n+=1
        s.mean+=(span-s.mean)/Float(s.n)
        if s.n>=5,f.time-s.start>=0.4 {reference=s.mean;sample=nil}
        else {sample=s}
    }
}

// In a desk crop the shoulder pair supplies both center and scale. When
// fingers cross one socket, a single bad lateral marker can move both.
// Keep the uncovered side and both vertical observations (including a
// shrug). Check the width against upper-face motion since the last clear
// pair. The raw camera frame still drives the diagnostic rings.
private struct DeskShoulders {
    private var clear:(time:Double,width:Float,eyes:Float?,dense:Float?)?

    mutating func filtered(_ f:PoseFrame)->PoseFrame {
        let size=V2(Float(f.width),Float(f.height))
        let map=PoseMap(frameSize:size,joints:f.joints)
        guard f.personCount==1,map.joint("right_hip")==nil || map.joint("left_hip")==nil,
              let r=map.joint("right_shoulder",0.35),let l=map.joint("left_shoulder",0.35),
              l.x-r.x>45,abs(l.y-r.y)<0.36*(l.x-r.x) else {clear=nil;return f}
        let width=l.x-r.x,down=perpendicular(l-r)
        let left=f.extremities.coversCap(l,down:down)
        let right=f.extremities.coversCap(r,down:down)
        let eyes=map.joint("left_eye").flatMap { a in map.joint("right_eye").map{simd_distance(a,$0)} }
        let dense=f.face.map { simd_distance($0.leftEye,$0.rightEye)/cos($0.yaw) }
        guard abs(f.face?.yaw ?? f.head?.yaw ?? 0)<0.55 else {clear=nil;return f}
        if !left && !right {
            clear=(f.time,width,eyes,dense)
            return f
        }
        guard left != right,let ref=clear,(0...4).contains(f.time-ref.time) else {return f}
        func ratio(_ now:Float?,_ old:Float?)->Float? {
            guard let now,let old,min(now,old)>9 else {return nil}
            return now/old
        }
        let zoom=ratio(dense,ref.dense) ?? ratio(eyes,ref.eyes)
        guard zoom != nil || f.time-ref.time<0.35 else {return f}
        let expected=ref.width*(zoom ?? 1)
        guard expected.isFinite,(0.70...1.30).contains(width/expected),
              abs(width-expected)>0.035*expected else {return f}
        let name=left ? "left_shoulder":"right_shoulder"
        guard let mark=f.joints[name] else {return f}
        let x=left ? r.x+expected:l.x-expected
        guard x>=0,x<size.x else {return f}
        var joints=f.joints
        joints[name]=Landmark(x:Double(x/size.x),y:mark.y,confidence:mark.confidence)
        return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:f.personCount,joints:joints,
                         mask:f.mask,face:f.face,head:f.head,extremities:f.extremities,spatial:f.spatial,optics:f.optics)
    }
}

struct GuideReading {
    var scale:Float?
    var head:Float?
    var chest:Float?
    var hips:Float?
    var holding=false
    var linked=false
}

// Extra bodies have independent motion histories. They never inherit the
// primary person's scan, hand estimates, depth measurements or face.
private struct GuestTrack {
    private(set) var profile=ProfileTracker()
    private(set) var registration=Registration()
    private var personal=PersonalFit()
    private(set) var turns=TurnTracker()
    private(set) var stability=Stability()
    private(set) var motion=Motion()
    private(set) var time:Double = -.infinity

    init() {}

    init(time:Double,registration:Registration,turns:TurnTracker,profile:ProfileTracker,
         stability:Stability,motion:Motion) {
        self.time=time
        self.registration=registration
        self.turns=turns
        self.profile=profile
        self.stability=stability
        self.motion=motion
    }

    mutating func update(_ person:CrowdPose,in raw:PoseFrame)->Match? {
        time=raw.time
        let f=PoseFrame(pixelBuffer:raw.pixelBuffer,time:time,personCount:1,joints:person.aligned ?? person.joints,
                        optics:raw.optics)
        let fit=registration.update(joints:f.joints,people:1,width:f.width,height:f.height,time:time,group:true)
        let refined=personal.update(f,fit:fit)
        var tracked=turns.update(f,refined:refined,partial:fit?.partial ?? true,
                                 aspect:personal.referenceAspect,eyes:personal.referenceEyes)
        if let side=profile.update(f,tracked:tracked,torsoRatio:nil,group:true) {tracked=side}
        guard let pose=stability.update(f,fit:tracked,shape:nil,side:false,subject:person),!pose.bridging else {return nil}
        stability.accept(pose,at:time)
        let map=PoseMap(frameSize:V2(Float(f.width),Float(f.height)),joints:pose.joints)
        let trunk=motion.update(map,pose.projection,yaw:pose.yaw,time:time,mask:nil,
                                shape:nil,spatial:nil,raw:f.joints,source:f,liveLandmarks:true,group:true)
        return Match(frame:f,fit:pose,trunk:trunk,excursion:0)
    }
}

final class Session:ObservableObject {
    private var guests=[Int:GuestTrack]()
    private var guestMatches=[Match]()
    private var inGroup:Bool {match?.frame.isGroup==true}
    private var groupPresent:Bool {inGroup || phone?.inGroup==true || front?.inGroup==true}
    private var subject:(id:Int,time:Double,lastGroup:Double?)?
    // Only the owner stores these stream-local IDs. After a crowd splits,
    // seeing one body per view is insufficient evidence of a common body.
    private var interruptedPair:(main:Int?,side:Int?,time:Double)?

    private func independentViews(_ raw:PoseFrame)->Bool {
        let other=isPhone ? front:phone
        let multiple=raw.isGroup || other?.inGroup==true
        guard let owner=isPhone ? front:self,owner.dual else {return multiple}
        if multiple {
            if owner.interruptedPair==nil {
                // Without a recent linked pair we need an explicit neutral scan.
                if let prior=owner.snapshot,prior.rendered?.shared==true,
                   abs(raw.time-prior.main.frame.time)<=0.15,abs(raw.time-prior.side.frame.time)<=0.15 {
                    owner.interruptedPair=(prior.main.frame.subjectID,prior.side.frame.subjectID,raw.time)
                } else {
                    owner.interruptedPair=(nil,nil,raw.time)
                }
            } else if let last=owner.interruptedPair?.time {
                owner.interruptedPair?.time=max(last,raw.time)
            }
            return true
        }
        guard let prior=owner.interruptedPair else {return false}
        // Require an uninterrupted match through the local reassignment
        // window. A fleeting match during a crossing cannot unlock fusion.
        guard let a=prior.main,let b=prior.side,let frame=other?.match?.frame,
              abs(raw.time-frame.time)<=0.15,
              raw.subjectID==(isPhone ? b:a),frame.subjectID==(isPhone ? a:b) else {
            owner.interruptedPair?.time=max(prior.time,raw.time)
            return true
        }
        guard min(raw.time,frame.time)-prior.time>CrowdTracker.retention else {return true}
        owner.interruptedPair=nil
        return false
    }

    private func updateGroup(_ raw:PoseFrame,demoted:(id:Int,track:GuestTrack)?) {
        guestMatches.removeAll(keepingCapacity:true)
        if !guests.isEmpty {guests=guests.filter{raw.time-$0.value.time<0.45}}
        guard !raw.crowd.isEmpty else {return}
        for person in raw.crowd.dropFirst() {
            if let guest=guests[person.id,default:GuestTrack()].update(person,in:raw) {
                guestMatches.append(guest)
            } else if var demoted,demoted.id==person.id,let fit=demoted.track.update(person,in:raw) {
                guests[person.id]=demoted.track
                guestMatches.append(fit)
            }
        }
    }

    private let camera:MirrorCamera
    private let source:CameraSource
    private var profileTracker=ProfileTracker()
    private var stability=Stability()
    private var desk=DeskShoulders()
    private var fusion=PairedPose()
    private var recent=[Match]()
    private var snapshot:PairSnapshot?
    private var lastBody:SharedBody?
    private var lastSubmission:Double?
    private var pair:PairSnapshot? {
        guard let base=isPhone ? front:self,base.fixed==nil,base.progress==nil,
              base.phone?.fixed==nil else {return nil}
        return base.snapshot
    }
    private var shown:Match? {
        guard let pair else {return match}
        return isPhone ? pair.side:pair.main
    }
    private var pairedPose:PairedPose.Solution? {pair?.pose}
    private var displayedTrunk:Trunk? {
        guard var body=shown?.trunk else {return nil}
        pairedPose?.project(&body,phone:isPhone)
        return body
    }
    private func clearPair() {
        guard let base=isPhone ? front:self else {return}
        base.recent.removeAll()
        base.phone?.recent.removeAll()
        base.snapshot=nil
        base.lastBody=nil
        base.lastSubmission=nil
        if isPhone {base.objectWillChange.send()}
    }
    // Only the leading stream needs history. At 30 fps two prior samples
    // cover a typical delayed wireless image. Never wait for a stalled feed.
    private func nearest(to t:Double)->Match? {
        guard var best=match else {return nil}
        for sample in recent where abs(sample.frame.time-t)+0.002<abs(best.frame.time-t) {
            best=sample
        }
        return best
    }
    // Estimate exposure spacing over the same short history used for
    // pairing. Use the faster lens so one stalled camera cannot inflate it.
    private func period(endingAt time:Double)->Double {
        guard let first=recent.last else {return 1/30}
        return (time-first.frame.time)/Double(recent.count)
    }
    private func publishPair() {
        guard let phone else {return}
        defer {objectWillChange.send()}
        guard interruptedPair==nil,!groupPresent,progress==nil,fixed==nil,phone.fixed==nil,
              let main=match,let side=phone.match,
              main.frame.personCount<=1,side.frame.personCount<=1 else {snapshot=nil;lastSubmission=nil;return}
        // A held nearest pair still consumed a submission. Measure spacing
        // before matching, without changing the solver's observation times.
        let stamp=max(main.frame.time,side.frame.time)
        let step=lastSubmission.map { stamp-$0 }
        lastSubmission=max(stamp,lastSubmission ?? stamp)
        var a=main,b=side
        let leading=a.frame.time>b.frame.time
        if abs(a.frame.time-b.frame.time)<=0.15 {
            if leading {a=nearest(to:b.frame.time) ?? a}
            else {b=phone.nearest(to:a.frame.time) ?? b}
        }
        if abs(a.frame.time-b.frame.time)>0.10 {
            guard fusion.offset != nil else {snapshot=nil;return}
            a=leading ? main:main.withoutEvidence
            b=leading ? side.withoutEvidence:side
        }
        let f=a.frame,g=b.frame
        if let lastBody,max(f.time,g.time)<lastBody.time-0.001 {return}
        if let old=snapshot,old.main.frame.time==f.time,old.side.frame.time==g.time,
           old.offset==fusion.offset {
            // Finish a pending display correction on a held pair without
            // integrating its landmarks again. Preserve the same starting
            // pose on a settings redraw. Getters never advance the clock.
            if let from=lastBody?.displayed,let step,step>0 {
                snapshot?.heldFrom=from
                snapshot?.submissionStep=step
                snapshot?.rendered=nil
                lastBody?.prepareDisplay(previous:nil,step:step,heldFrom:from,period:old.exposurePeriod)
            }
            return
        }
        var pose:PairedPose.Solution?
        // A close crop can still supply face evidence when neither body
        // detector reports a skeleton.
        let head=PairedHead.solve(f.face,g.face,offset:fusion.offset)
        if let tracked=a.fit,let sideFit=b.fit,var body=a.trunk,
           f.personCount==1,g.personCount==1 {
            let widths=V2(simd_length(tracked.projection.right),simd_length(sideFit.projection.right))*320
            let hipRatio=shape?.hipSpan ?? 174.0/320
            var extra=SensorEvidence()
            if let room,let role=room.primary {
                extra=room.rig.evidence(time:f.time,primary:role,
                    ratio:shape?.torsoLength ?? torsoRatio ?? 503.0/320,hipRatio:hipRatio)
            }
            // Use the selected side frame, which can precede the newest
            // phone frame. A valid contour does not require a second copy
            // of the hip or shoulder from the standing check.
            body.pelvicRock=b.trunk?.pelvicRock
            fusion.update(BodyAxes(f,spatialLevel:body.spatialLevel),
                          BodyAxes(g,spatialLevel:b.trunk?.spatialLevel),
                          widths:widths,hipRatio:hipRatio,body:body,extra:extra,head:head,
                          ratio:shape?.torsoLength ?? torsoRatio ?? 1.575)
            pose=fusion.current(max(f.time,g.time))
        }
        let period=min(period(endingAt:main.frame.time),phone.period(endingAt:side.frame.time))
        snapshot=PairSnapshot(main:a,side:b,pose:pose,offset:fusion.offset,head:head,previous:lastBody,
                              exposurePeriod:Float(period),submissionStep:step)
        // Integrate at capture cadence, even if the view coalesces several
        // updates. Redraws reuse this same initial condition and time step.
        if let snapshot,snapshot.offset != nil {
            _=pairedRigs(snapshot,side:false,advance:true)
        }
    }
    private var standing=Standing()
    private var belt=PelvicRock()
    private var contour=HipContour()
    private var measuringRock=false
    private func clearRock() {
        belt=PelvicRock()
        contour=HipContour()
        measuringRock=false
    }
    /// Use only this frame's evidence, never the matte held for a fade.
    /// The reference lives for this camera session and profile direction.
    private func profileRock(_ f:PoseFrame,_ fit:TrackingFit?,reference:Bool,hipCenter:V2?=nil)->Float? {
        if reference {measuringRock=true}
        guard measuringRock else {return nil}
        let seam=belt.update(f,fit,reference:reference,hipCenter:hipCenter)
        let outline=contour.update(f,fit,reference:reference,hipCenter:hipCenter)
        guard !reference else {return nil}
        // A flat outline cannot veto a clearly rotating waistband.
        if let seam,let outline,abs(seam-outline)<0.10 {return seam*0.82+outline*0.18}
        return seam ?? outline
    }
    private var torsoRatio:Float?
    private weak var front:Session?
    @Published var stance=false
    var stanceReading:StanceReading {
        var value=standing.reading
        if let pose=pairedPose {
            value.paired=true
            value.turn=pose.hipsObserved ? pose.hips:nil
            value.level=pose.levelObserved ? pose.hipRoll:nil
            value.rock=pose.rock
        } else if !dual {
            let body=shown?.trunk
            value.level=body?.levelObserved==true ? body?.hipRoll:nil
            value.rock=body?.pelvicRock
        }
        return value
    }
    var isPhone:Bool {source == .phone}
    var pairedScan:Bool {scanStatus?.paired == true}
    @Published private(set) var phone:Session?
    @Published private(set) var room:SensorRoom?
    var dual:Bool {phone != nil}
    private var tracker=Registration()
    private var turns=TurnTracker()
    private var motion=Motion()
    private var expansion=Excursion()
    private static let profileKey="mirror.profile.v21"
    private let preferences:UserDefaults?
    private var personal:PersonalFit
    private var lastMask:(pixels:CVPixelBuffer,time:Double)?
    private var lastContour:(band:HeadEnvelope,at:V2,time:Double)?
    private var timer:Timer?
    @Published private(set) var state:CameraState = .off
    @Published private var match:Match?
    @Published var plate:Plate = .radiant {
        didSet { if plate != oldValue {focus=nil;dragStart=nil;phone?.plate=plate} }
    }
    @Published var power=1.0 {didSet {preferences?.set(power,forKey:"mirror.power")}}
    @Published var depth=0.82 {didSet {preferences?.set(depth,forKey:"mirror.light.depth")}}
    @Published var scapula=0.0 {didSet {preferences?.set(scapula,forKey:"mirror.scapula")}}
    @Published var bearing:Bearing = .all
    @Published var pan=0.0
    @Published var pitch=0.0
    @Published private(set) var practice:Practice?
    @Published var voice=true {
        didSet {
            preferences?.set(voice,forKey:"mirror.narration")
            if voice {speak()} else {reader?.stop();pendingCue=false;captions=true}
        }
    }
    @Published var captions=true
    private var reader:Reader?
    private var pendingCue=false
    private var practiceTimer:Timer?
    private var tick:Double=0
    private var pillar=PillarResponse()
    private var priorView:(plate:Plate,visible:Bool,guides:Bool,focus:V2?)?
    // A single, explicitly selected source lights both panes. No setting,
    // sample, device identifier or local replay survives closing the app.
    let heartSensor=HeartSensor()
    @Published private(set) var pulseSource:PulseSource = .off
    private var videoPulse=VideoPulse()
    private var videoRate:VideoPulse.Reading?
    private var playback:IntervalReplay?
    private var pulseTimer:Timer?
    private var uptime:Double {ProcessInfo.processInfo.systemUptime}

    func selectPulse(_ source:PulseSource,replay:IntervalReplay?=nil) {
        guard !isPhone,source != .replay || replay != nil else {return}
        pulseTimer?.invalidate()
        pulseTimer=nil
        heartSensor.stop()
        resetVideo()
        playback=source == .replay ? replay:nil
        pulseSource=source
        guard source != .off else {return}
        plate = .radiant
        visible=true
        if source == .sensor {heartSensor.start()}
        // Live camera frames already redraw the view. Sensor and file
        // playback must also work over the untracked atlas with capture off.
        if source != .video {
            let timer=Timer(timeInterval:1/24,repeats:true) {[weak self] _ in
                guard let self else {return}
                if let file=self.playback,self.uptime-file.start>=file.duration {
                    self.selectPulse(.off)
                } else if !self.held && self.plate == .radiant && self.visible {
                    self.objectWillChange.send()
                }
            }
            pulseTimer=timer
            RunLoop.main.add(timer,forMode:.common)
        }
    }
    private func resetVideo() { videoPulse.reset();videoRate=nil }
    var pulseValues:(bpm:Double?,rmssd:Double?) {
        let now=uptime
        switch pulseSource {
        case .off:return (nil,nil)
        case .video:
            guard let v=videoRate,(0..<1).contains(now-v.time) else {return (nil,nil)}
            return (v.bpm,nil)
        case .sensor:return (heartSensor.bpm,heartSensor.rmssd)
        case .replay:
            let beat=playback?.last(at:now)
            return (beat?.bpm,beat?.rmssd)
        }
    }
    private var pulseLight:Float {
        guard !held else {return 0}
        switch pulseSource {
        case .off:return 0
        case .video:return videoRate?.intensity(at:uptime) ?? 0
        case .sensor:return heartSensor.intensity(at:uptime)
        case .replay:return playback?.intensity(at:uptime) ?? 0
        }
    }

    var illumination:Illumination {
        var light=practice?.light(depth:Float(depth)) ?? Illumination(bearing,depth:Float(depth),
            yaw:Float(pan)*Float.pi/180,pitch:Float(pitch)*Float.pi/180)
        if running && light.usesPillar {light.alignment=pillar.value}
        if light.sheet==nil {light.pulse=pulseLight}
        return light
    }
    @Published var spectrum=true
    var scanStatus:ScanStatus? {personal.scanStatus}
    // A moving scan observes the live paired solve. It must not switch off
    // fusion or clear the standing references as a new neutral scan would.
    private var sweep:TurnScan?
    // A restored shape or a reacquired pair can have no live reference.
    // Keep the neutral observations separate until the sweep validates.
    private struct SweepReference {
        var standing=Standing()
        var belt=PelvicRock()
        var contour=HipContour()
        var last:Double = -.infinity

        mutating func sample(_ a:Match,_ b:Match) {
            guard let front=a.standing,let side=b.standing,let fit=b.fit,
                  b.frame.time>last,abs(front.time-side.time)<=0.10,
                  abs(front.lean ?? 1)<0.22,abs(side.lean ?? 1)<0.28 else {return}
            last=b.frame.time
            var torso:Trunk?
            standing.update(time:front.time,front:front,side:side,rock:nil,sampling:true,torso:&torso)
            _=belt.update(b.frame,fit,reference:true)
            if b.frame.mask != nil {_=contour.update(b.frame,fit,reference:true)}
        }
    }
    private var neutralSweep=SweepReference()
    private var sweepResult:String?
    private(set) var sweepGuide=SweepGuide()
    private(set) var sweepFailure:String?
    private var coach:Reader?
    private var chime:NSSound?
    @Published var sweepAudio=true {
        didSet {
            preferences?.set(sweepAudio,forKey:"mirror.sweepAudio")
            if !sweepAudio {stopCues()}
        }
    }
    var sweeping:Bool {sweep != nil}
    var scanProgress:Double? {sweep?.progress ?? progress}
    var sweepStage:String? {sweep?.stage ?? sweepResult}
    var canSweep:Bool {
        guard interruptedPair==nil,!groupPresent,!held,fixed==nil,practice==nil,scanProgress==nil,
              let shape,shape.sideViews>0,shape.torsoLength != nil,
              let a=match?.frame,let b=phone?.match?.frame,
              a.personCount==1,b.personCount==1,abs(a.time-b.time)<=0.15 else {return false}
        return fusion.offset != nil
    }
    var shape:ScanShape? {personal.shape}
    @Published var trim=Trim()
    @Published var opacity=0.95
    @Published var light=0.81
    @Published var look:Look = .glass
    @Published var sizeFactor:Double=1
    @Published var headFactor:Double=1
    var calibrated:Bool {personal.calibrated}
    var progress:Double? {personal.progress}
    var calibrationFailed:Bool {personal.failed}
    private var guideScale=GuideScale()
    @Published var guides=false {
        didSet {if guides != oldValue {guideScale=GuideScale();phone?.guides=guides}}
    }
    var guideReading:GuideReading? {
        guard guides,state == .live,fixed == nil,practice == nil,
              let m=shown else {return nil}
        var result=GuideReading()
        guard m.frame.personCount<=1 else {return result}
        // The tracker carries the face and pelvis through short dropouts.
        // Don't display a stale angle as a new measurement.
        result.head=m.frame.face?.yaw ?? m.frame.head?.yaw
        var angles:V2?
        if let pair,let base=isPhone ? front:self,pair.offset != nil,
           let rendered=base.pairedRigs(pair,side:isPhone),base.snapshot?.rendered?.shared==true {
            result.linked=true
            func heading(_ i:Int)->Float {
                let bone=rendered.transforms[i]
                return atan2(-bone.depth.x*rendered.scale,bone.dx.x)
            }
            angles=V2(heading(0),heading(130))
            let skull=rendered.transforms[1]
            if skull.active,pair.head != nil {
                result.head=atan2(-skull.depth.x*rendered.scale,skull.dx.x)
            }
        }
        guard let fit=m.fit else {return result}
        if fit.bridging {result.holding=true;return result}
        result.scale=guideScale.reference.map {simd_length(fit.projection.right)*320/$0}
        let body=displayedTrunk
        result.chest=angles?.x ?? body?.chestYaw ?? fit.yaw
        if let body,pairedPose?.hipsObserved ?? (body.support>0.85 || body.pairedPelvis != nil) {
            result.hips=angles?.y ?? body.hipYaw
        }
        return result
    }
    @Published var visible=true
    @Published private(set) var held=false
    @Published private(set) var fixed:Projection?
    @Published private(set) var focus:V2?
    @Published var error:String?
    private var liveFacing:ViewFacing = .mirror
    private var dragStart:(trim:Trim, p:Projection, target:Int, scale:Float, sign:Float)?

    init(preferences:UserDefaults? = nil, source:CameraSource = .mac) {
        self.source=source
        camera=MirrorCamera(source:source)
        self.preferences=preferences
        if let prefs=preferences {
            // Import only known values, once. Forget must not restore a prior scan.
            if !prefs.bool(forKey:"mirror.migrated.v21") {
                if let old=prefs.persistentDomain(forName:"org.unlatching.transparencymirror20") {
                    if prefs.data(forKey:Self.profileKey)==nil,
                       let data=old["mirror.profile.v20"] as? Data,PersonalFit(saved:data).calibrated {
                        prefs.set(data,forKey:Self.profileKey)
                    }
                    for key in ["mirror.power","mirror.light.depth","mirror.scapula","mirror.narration","mirror.sweepAudio"] {
                        if prefs.object(forKey:key)==nil,let value=old[key] as? NSNumber {
                            prefs.set(value,forKey:key)
                        }
                    }
                }
                prefs.set(true,forKey:"mirror.migrated.v21")
            }
            power=clipped(prefs.object(forKey:"mirror.power") as? Double ?? 1,0,2.3)
            depth=clipped(prefs.object(forKey:"mirror.light.depth") as? Double ?? 0.82,0,1)
            scapula=clipped(prefs.object(forKey:"mirror.scapula") as? Double ?? 0,-15,20)
            voice=prefs.object(forKey:"mirror.narration") as? Bool ?? true
            sweepAudio=prefs.object(forKey:"mirror.sweepAudio") as? Bool ?? true
        }
        personal=PersonalFit(saved:preferences?.data(forKey:Self.profileKey))
        camera.onState = { [weak self] state in
            guard let self else {return}
            self.transition(state)
            // Ask for permission only once. A failing phone never owns the Mac lifecycle.
            if state == .live,self.room==nil {self.phone?.camera.start()}
        }
        camera.onFrame = { [weak self] f in self?.accept(f) }
    }
    private func replacePhone(_ enabled:Bool) {
        interruptedPair=nil
        clearPair()
        clearRock()
        cancelSweep()
        if pairedScan {personal.cancelCalibration()}
        standing=Standing()
        fusion=PairedPose()
        phone?.stop()
        phone=nil
        if enabled {
            let other=Session(source:.phone)
            other.front=self
            other.plate=plate
            other.guides=guides
            other.personal=PersonalFit(saved:personal.saved)
            phone=other
            if state == .live {
                if room == nil {other.camera.start()} else {other.transition(.live)}
            }
        }
    }
    func togglePhone() {
        guard source == .mac,room==nil else {return}
        replacePhone(!dual)
    }
    func openSensors() {
        guard source == .mac,room==nil,progress==nil,!held else {return}
        let sensors=SensorRoom()
        attachSensors(sensors)
        sensors.start()
    }
    func attachSensors(_ sensors:SensorRoom) {
        replacePhone(false)
        room=sensors
        sensors.onSwitch={ [weak self] role in self?.replacePhone(role != nil) }
        sensors.onPrimary={ [weak self] frame,time in
            guard let self,self.state == .live,!self.held,let phone=self.phone,
                  let pose=frame.pose(time:time) else {return}
            if phone.state != .live {phone.transition(.live)}
            phone.accept(pose)
        }
    }
    func closeSensors() {
        guard let room else {return}
        room.stop()
        self.room=nil
        replacePhone(false)
    }
    func retryPhone() {
        guard room==nil,state == .live,let phone,!phone.running else {return}
        phone.camera.start()
    }
    func begin(_ chapter:Chapter = .room) {
        cancelSweep()
        if practice == nil {priorView=(plate,visible,guides,focus)}
        if progress != nil {personal.cancelCalibration()}
        if held {freeze()}
        fixed=nil;guides=false;visible=true;plate = .radiant;focus=nil
        practice=Practice(chapter)
        pillar=PillarResponse()
        tick=ProcessInfo.processInfo.systemUptime
        if !voice {captions=true}
        speak()
        practiceTimer?.invalidate()
        let timer=Timer(timeInterval:1.0/12,repeats:true) { [weak self] _ in
            self?.practiceTick(ProcessInfo.processInfo.systemUptime)
        }
        practiceTimer=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func speak() {
        pendingCue=false
        guard voice,let p=practice,!p.complete else {return}
        if p.paused {pendingCue=true;return}
        if reader==nil {reader=Reader()}
        if reader?.speak(p.cue.text) != true {captions=true}
    }
    // Measure once on the controlling session. The phone renders the same
    // response even when its view alone would hide a forward head offset.
    private func observePillar(_ light:Illumination,_ now:Double,_ dt:Double) {
        guard running,light.usesPillar else {pillar=PillarResponse();return}
        func usable(_ m:Match)->Bool {
            let f=m.frame
            guard f.personCount==1,m.fit?.bridging==false,(-0.025...0.25).contains(now-f.time) else {return false}
            let head=f.face != nil || f.head != nil || (f.joints["nose"]?.confidence ?? 0)>0.35
            return head && ["left_shoulder","right_shoulder"].contains{(f.joints[$0]?.confidence ?? 0)>0.35}
        }
        var observation:PillarPose?
        var stamp=now
        if !held && fixed==nil && progress==nil && !sweeping {
            if let pair,let body=lastBody,pair.offset != nil,
               abs(body.time-max(pair.main.frame.time,pair.side.frame.time))<0.002,
               usable(pair.main) || usable(pair.side) {
                observation=body.pillar(light)
                stamp=body.time
            } else if let m=match,usable(m),
                      let rig=candidate(m,controls:self,pose:nil,head:nil,portrait:false)?.rig {
                observation=PillarPose(rig,light)
                stamp=m.frame.time
            }
        }
        pillar.update(observation,stamp:stamp,now:now,dt:dt)
    }
    func practiceTick(_ now:Double) {
        let dt=now-tick
        tick=now
        guard var p=practice,!p.paused,dt>0 else {return}
        let previous=p.index
        // Do not skip ahead when the Mac sleeps or rendering stalls.
        p.advance(min(dt,0.35),speaking:reader?.busy ?? false)
        observePillar(p.light(depth:Float(depth)),now,dt)
        practice=p
        if previous != p.index {speak()}
    }
    func positionPlane(_ position:Double) {
        guard var p=practice,p.cue.stage.isSlice else {return}
        p.positionPlane(position)
        reader?.stop()
        pendingCue=false
        practice=p
    }
    func move(_ delta:Int) {
        guard var p=practice else {return}
        pillar=PillarResponse()
        p.jump(p.index+delta)
        reader?.stop();practice=p
        tick=ProcessInfo.processInfo.systemUptime
        speak()
    }
    func play() {
        guard var p=practice else {return}
        let restart=p.complete
        p.toggle();practice=p;tick=ProcessInfo.processInfo.systemUptime
        if p.paused {reader?.pause()}
        else if restart {speak()}
        else if voice {
            if reader?.busy==true {
                if reader?.resume() != true {captions=true}
            } else if pendingCue {speak()}
        }
    }
    func finish() {
        pendingCue=false
        reader?.stop()
        practiceTimer?.invalidate();practiceTimer=nil
        practice=nil
        if let v=priorView {
            plate=v.plate;visible=v.visible;guides=v.guides;focus=hasFrame ? v.focus:nil
        }
        priorView=nil
    }
    func transition(_ s:CameraState) {
        state=s
        timer?.invalidate()
        timer=nil
        if s != .live {
            liveFacing = .mirror
            // A new detector restarts the ID namespace.
            if isPhone {front?.interruptedPair?.side=nil}
            interruptedPair=nil
            phone?.stop()
            clear()
        } else {
            timer=Timer.scheduledTimer(withTimeInterval:0.25,repeats:true) { [weak self] _ in
                self?.expire(at:ProcessInfo.processInfo.systemUptime)
            }
        }
    }
    private func clear(keepingGuests:Bool=false) {
        subject=nil
        if !keepingGuests {guests.removeAll()}
        guestMatches.removeAll()
        resetVideo()
        pillar=PillarResponse()
        cancelSweep()
        if front?.sweeping==true {front?.finishSweep("Timing")}
        clearPair()
        clearRock()
        front?.standing=Standing()
        front?.fusion=PairedPose()
        fusion=PairedPose()
        standing=Standing()
        profileTracker.reset()
        stability=Stability()
        desk=DeskShoulders()
        torsoRatio=nil
        guideScale=GuideScale()
        match=nil
        lastMask=nil;lastContour=nil
        focus=nil
        held=false
        fixed=nil
        dragStart=nil
        tracker.reset()
        turns.reset();motion=Motion();expansion=Excursion()
        personal.resetTracking()
    }
    func startSweep() {
        guard canSweep,let shape,let offset=fusion.offset else {return}
        cancelSweep()
        sweep=TurnScan(shape:shape,offset:offset)
        objectWillChange.send()
    }
    private func stopCues() {
        coach?.stop()
        chime?.stop()
        chime=nil
    }
    private func sound(_ cue:SweepCue,terminal:Bool=false) {
        // Only a running desktop session has preferences. Offline tests
        // exercise the same guide without touching the user's audio output.
        guard preferences != nil,sweepAudio else {return}
        if terminal {
            stopCues()
            chime=NSSound(named:NSSound.Name(cue == .fitted ? "Glass":"Basso"))
            chime?.volume=0.36
            chime?.play()
        }
        if coach==nil {coach=Reader(volume:0.91)}
        _=coach?.speak(cue.rawValue)
    }
    func dismissSweep() {
        cancelSweep()
        objectWillChange.send()
    }
    private func cancelSweep() {
        stopCues()
        neutralSweep=SweepReference()
        sweepGuide=SweepGuide()
        sweep=nil
        sweepResult=nil
        sweepFailure=nil
    }
    private func finishSweep(_ failure:String?=nil) {
        neutralSweep=SweepReference()
        sweep=nil
        sweepFailure=failure
        sweepResult=failure==nil ? "Fitted":"Retry"
        sound(failure.map(SweepCue.advice) ?? .fitted,terminal:true)
        objectWillChange.send()
    }
    private func collectSweep(_ f:PoseFrame,_ side:PoseFrame?) {
        guard sweeping else {return}
        guard f.personCount<=1,(side?.personCount ?? 0)<=1 else {finishSweep("Multiple");return}
        guard let side,abs(f.time-side.time)<0.85 else {finishSweep("Timing");return}
        guard fusion.offset != nil else {finishSweep("Alignment");return}
        let result=sweep?.observe(f,side)
        guard let current=sweep else {return}
        if current.failed {finishSweep(current.issue ?? "Geometry");return}
        if current.issue==nil,abs(current.yaw ?? 1)<0.15,
           let pair=snapshot,pair.main.frame.time==f.time,pair.side.frame.time==side.time {
            neutralSweep.sample(pair.main,pair.side)
        }
        guard let result else {
            if let hint=sweepGuide.update(time:f.time,coverage:current.coverage,yaw:current.yaw,
                                          fault:current.issue,busy:coach?.busy==true) {
                sound(hint)
            }
            return
        }
        var candidate=personal
        guard candidate.refineShape(result.shape),let data=candidate.saved else {finishSweep("Geometry");return}
        personal=candidate
        neutralSweep.standing.finishScan()
        if !standing.calibrated,neutralSweep.standing.calibrated {
            standing=neutralSweep.standing
        }
        if let phone {
            if !phone.belt.calibrated,neutralSweep.belt.calibrated {phone.belt=neutralSweep.belt}
            if !phone.contour.calibrated,neutralSweep.contour.calibrated {phone.contour=neutralSweep.contour}
            phone.measuringRock=phone.belt.calibrated || phone.contour.calibrated
        }
        fusion.refineOffset(result.offset)
        snapshot=nil
        publishPair()
        phone?.personal=PersonalFit(saved:data)
        preferences?.set(data,forKey:Self.profileKey)
        finishSweep()
    }
    func calibrate(frontOnly:Bool=false) {
        if sweeping {dismissSweep();return}
        cancelSweep()
        if progress != nil {personal.cancelCalibration();standing=Standing();clearRock();phone?.clearRock()}
        else if hasFrame && !groupPresent && !held && fixed == nil {
            let priorScale=guideScale
            let phoneScale=phone?.guideScale
            reset()
            guideScale=priorScale
            if let phoneScale {phone?.guideScale=phoneScale}
            interruptedPair=nil
            personal.beginScan(frontOnly:frontOnly,paired:dual)
            if pairedScan {room?.rig.reset()}
            phone?.measuringRock=pairedScan
        }
        objectWillChange.send()
    }
    func forget() {
        room?.rig.reset()
        personal.clearCalibration()
        phone?.personal.clearCalibration()
        scapula=0
        preferences?.removeObject(forKey:Self.profileKey)
        reset()
        turns.reset();motion=Motion()
        objectWillChange.send()
    }
    func expire(at time:Double) {
        if !held,let frame=match?.frame,time-frame.time>0.85 { clear() }
    }
    func accept(_ raw:PoseFrame) {
        guard state == .live,!held,raw.time.isFinite else {return}
        if let t=match?.frame.time,raw.time<=t {return}
        if let old=match?.frame,old.width != raw.width || old.height != raw.height {clear()}
        let group=independentViews(raw)
        var demoted:(id:Int,track:GuestTrack)?
        // Blank frames cannot announce a handoff. Compare with the last
        // actual observation while its ID is still eligible for matching.
        if let id=raw.subjectID {
            var lastGroup=subject.flatMap { $0.id==id ? $0.lastGroup:nil }
            if let prior=subject,prior.id != id,raw.time-prior.time<=CrowdTracker.retention {
                // A guest returning to the lead can demote a still-visible
                // person mid-crop. Prefer a fresh fit. Only their own group
                // history can rescue that frame, never an old scan or image.
                if prior.lastGroup==prior.time,raw.crowd.count>1 {
                    demoted=(prior.id,GuestTrack(time:prior.time,registration:tracker,turns:turns,
                                                profile:profileTracker,stability:stability,motion:motion))
                }
                let returning=guests.removeValue(forKey:id)
                clear(keepingGuests:true)
                // The new primary may have been in view the whole time.
                // Carry only their own recent motion across the handoff.
                if let returning,raw.time-returning.time<=CrowdTracker.retention {
                    lastGroup=returning.time
                    tracker=returning.registration
                    turns=returning.turns
                    profileTracker=returning.profile
                    stability=returning.stability
                    motion=returning.motion
                }
            }
            subject=(id,raw.time,raw.isGroup ? raw.time:lastGroup)
        }
        if group {
            let owner=isPhone ? front:self
            if owner?.sweeping==true {owner?.finishSweep("Multiple")}
            if owner?.progress != nil {owner?.personal.cancelCalibration()}
            if !inGroup && raw.isGroup {
                clearPair()
                owner?.fusion.resetMotion()
                owner?.standing=Standing()
                lastMask=nil;lastContour=nil;desk=DeskShoulders()
                resetVideo()
            }
        }
        updateGroup(raw,demoted:demoted)
        if pulseSource == .video && !raw.isGroup {
            videoRate=videoPulse.update(raw.pixelBuffer,face:raw.personCount<=1 ? raw.face:nil,time:raw.time)
        }
        if isPhone || dual || personal.progress != nil || raw.time-(match?.frame.time ?? 0)>0.4 {
            desk=DeskShoulders()
        }
        var f=group || isPhone || dual || personal.progress != nil ? raw:desk.filtered(raw)
        if let primary=f.crowd.first,primary.id==f.subjectID,let aligned=primary.aligned {
            f.joints=aligned
        }
        // In low light the same distant person may be the only detection
        // for a few frames. Allow the group fit on current measurements
        // for that ID only. Solo observations never extend the deadline.
        let recentGroup=f.subjectID != nil && subject?.lastGroup.map {
            (0...CrowdTracker.retention).contains(f.time-$0)
        } == true
        let fit=tracker.update(joints:f.joints,people:f.personCount,width:f.width,height:f.height,
                               time:f.time,group:f.isGroup,recentGroup:recentGroup)
        if f.personCount>1 {
            clearRock()
            clearPair()
            fixed=nil;dragStart=nil
            if front?.sweeping==true {front?.finishSweep("Multiple")}
            fusion=PairedPose();front?.fusion=PairedPose()
        }
        let sampling=personal.progress != nil
        let refined=personal.update(f,fit:fit)
        var tracked=turns.update(f,refined:refined,partial:fit?.partial ?? true,
                                 aspect:personal.referenceAspect,eyes:personal.referenceEyes)
        // A bystander entering or leaving cannot decide whether the
        // current torso can turn past profile. Use the same signed
        // shoulder and hip measurements on independent tracked views.
        // A live pair owns its orientation. Selecting a phone that
        // has not started yet must leave the Mac independently usable.
        let signedTurn=f.isGroup || (f.subjectID != nil && (group || (!isPhone && phone?.state != .live)))
        if isPhone || signedTurn {
            let ratio=personal.shape?.torsoLength ?? front?.torsoRatio
            if let profile=profileTracker.update(f,tracked:tracked,torsoRatio:ratio,group:signedTurn) {tracked=profile}
        }
        let side=group ? nil:phone?.match
        let axes=BodyAxes(f)
        let base=group ? nil:(isPhone ? front:self)
        let offset=base?.fusion.offset
        let other=group ? nil:(isPhone ? front?.match:side)
        let concurrent=other.map {abs($0.frame.time-f.time)<=0.15 && $0.frame.personCount==1} ?? false
        let shared=base?.progress==nil ? base?.fusion.prior(f.time):nil
        let viewOffset=isPhone ? (offset ?? 0):0
        if !group,isPhone,let role=front?.room?.primary,offset==nil || front?.pairedScan==true {
            let ratio=personal.shape?.torsoLength ?? front?.torsoRatio ?? 503.0/320
            tracked=axes.registered(f,tracked,ratio:ratio,yaw:role.azimuth)
        }
        // A reversed shoulder baseline still needs a camera-right basis
        // when the partner stream stalls. Never let an outage switch the
        // surviving lens back to the frontal roll convention mid-turn.
        if let offset,base?.progress==nil {
            let yaw=shared.map{$0.chest+viewOffset} ?? tracked?.yaw ?? viewOffset
            let ratio=personal.shape?.torsoLength ?? base?.torsoRatio ?? 503.0/320
            tracked=axes.registered(f,tracked,ratio:ratio,yaw:yaw)
            // A noisy heading can disqualify the only visible flank. A
            // close frontal face can corroborate the calibrated side view
            // through a shoulder crop and the return from a deep bend.
            // The flank still supplies the direction. Never replace a live fit.
            if isPhone,concurrent,tracked?.bridging != false,let other,
               let chord=axes.profileChord(offset) {
                let front=BodyAxes(other.frame),d=chord.top-chord.bottom
                let level=front.chest.line.map{$0.x>35 && abs($0.y)<0.28*$0.x} ?? false
                let close=front.hip.middle==nil && (front.faceSpan ?? 0)>front.minimumSpan &&
                    (other.frame.face.map{abs($0.leftEye.y-$0.rightEye.y)<0.25*($0.leftEye.x-$0.rightEye.x)} ?? false)
                if close || (level && abs(d.x)>0.56*simd_length(d)) {
                    tracked=axes.registered(f,tracked,ratio:ratio,yaw:offset)
                }
            }
            if !isPhone,concurrent,let other,
               let span=axes.hingeSpan(profile:BodyAxes(other.frame),offset:offset) {
                tracked=axes.folded(f,local:tracked,span:span,ratio:ratio,yaw:yaw)
            }
            if concurrent,axes.hip.middle==nil,let local=tracked,let other,let second=other.fit {
                let prior=match.flatMap { f.time-$0.frame.time<0.25 ? $0.fit:nil }
                tracked=axes.croppedFit(local,other:BodyAxes(other.frame),otherFit:second,
                    offset:offset,yaw:yaw,prior:prior.map{320*simd_length($0.projection.right)},ratio:ratio)
            }
        }
        tracked=stability.update(f,fit:tracked,shape:personal.shape,side:isPhone,subject:f.crowd.first)
        if let base,base.progress==nil,concurrent,let local=tracked,let other,let second=other.fit {
            let ratio=personal.shape?.torsoLength ?? base.torsoRatio ?? 503.0/320
            tracked=base.fusion.constrain(local,axes,other:BodyAxes(other.frame),
                                         second:second,phone:isPhone,ratio:ratio,
                                         confirmedCrop:stability.confirmedCrop)
        }
        if let offset,base?.progress==nil,let other,concurrent {
            let ratio=personal.shape?.torsoLength ?? base?.torsoRatio ?? 503.0/320
            let yaw=shared.map{$0.chest+viewOffset} ?? tracked?.yaw ?? viewOffset
            tracked=axes.obliqueFold(f,BodyAxes(other.frame),ratio:ratio,yaw:yaw,offset:offset,phone:isPhone,
                                     local:tracked,prior:match?.fit,elapsed:f.time-(match?.frame.time ?? f.time))
        }
        if !group,isPhone,let sensors=front?.room,let role=sensors.primary,let local=tracked,
           front?.progress==nil {
            tracked=sensors.rig.constrain(local,role:role,time:f.time)
        }
        if let tracked {stability.accept(tracked,at:f.time)}
        // Test the newly acquired mask against the tracked torso before
        // collecting measurements. A nonnil buffer alone is insufficient.
        let displayMask:CVPixelBuffer?
        if let pose=tracked {
            let size=V2(Float(f.width),Float(f.height)),origin=pose.projection.origin
            let current=Silhouette.read(f.mask,size:size) { m in
                m?.inside(origin)==true || m?.inside(origin+pose.projection.down*42)==true
            }
            if current,let pixels=f.mask {lastMask=(pixels,f.time)}
            else {
                f.mask=nil
                if let lastMask,f.time-lastMask.time>=0.42 {self.lastMask=nil}
            }
            displayMask=lastMask?.pixels
        } else {
            lastMask=nil
            displayMask=f.mask
            f.mask=nil
        }
        var frame=raw
        frame.mask=f.mask
        let sample=StandingSample(f,tracked,side:isPhone,offset:offset,shared:shared)
        let upright=side?.standing.map {abs(f.time-$0.time)<=0.15 && abs($0.lean ?? 2)<0.34} ?? !dual
        if !isPhone,upright,personal.shape?.torsoLength==nil,let ratio=sample?.ratio,(1.05...2.08).contains(ratio),abs(tracked?.yaw ?? 2)<0.22 {
            let last=torsoRatio ?? ratio
            torsoRatio=last+clipped(ratio-last,-0.10,0.10)*0.12
        }
        let paired=pairedScan
        let sideHold = !dual && scanStatus?.stage == .side
        let before=scanStatus?.count ?? 0
        if sampling {
            personal.scanFrame(f,tracked:tracked,sideFrame:side?.frame,sideFit:side?.fit)
            if !dual && !isPhone {
                // Only a side sample accepted by the neutral scan can
                // establish zero. Discard interrupted and failed holds.
                if personal.failed || (sideHold && scanStatus?.stage == .side &&
                    (scanStatus?.count ?? 0)<before) {clearRock()}
                if sideHold && ((scanStatus?.count ?? 0)>before || scanStatus?.stage == .returning) {
                    _=profileRock(f,tracked,reference:true)
                }
            }
        }
        if sampling && personal.progress==nil && !personal.failed,let data=personal.saved {
            preferences?.set(data,forKey:Self.profileKey)
            phone?.personal=PersonalFit(saved:data)
            torsoRatio=personal.shape?.torsoLength ?? torsoRatio
        }
        var envelope:HeadEnvelope?
        if let pose=tracked {
            let origin=pose.projection.origin
            envelope=HeadEnvelope.measure(frame,fit:pose)
            if let b=envelope {
                if let old=lastContour, b.incomplete && old.band.incomplete,
                   f.time-old.time<0.12,simd_distance(old.band.center,b.center)<b.breadth*0.09 {
                    let a=Float(1-exp(-(f.time-old.time)/0.046))
                    let c=old.band
                    func mix(_ x:V2,_ y:V2)->V2 {x+(y-x)*a}
                    envelope=HeadEnvelope(center:mix(c.center,b.center),chin:mix(c.chin,b.chin),
                        breadth:c.breadth+(b.breadth-c.breadth)*a,crown:mix(c.crown,b.crown),
                        axis:unit(mix(c.axis,b.axis)),incomplete:true)
                }
                lastContour=(envelope ?? b,origin,f.time)
            } else if let last=lastContour,last.band.incomplete,f.time-last.time<0.19,
                      abs(pose.head?.yaw ?? pose.yaw)<0.52 {
                let offset=origin-last.at,b=last.band
                envelope=HeadEnvelope(center:b.center+offset,chin:b.chin+offset,breadth:b.breadth,
                                      crown:b.crown+offset,axis:b.axis,incomplete:true)
            } else {lastContour=nil}
        } else {lastContour=nil}
        // The temporal solve runs exactly once per accepted camera frame.
        // Redrawing a frozen view or moving a slider never advances the filters.
        var trunk:Trunk?
        if let pose=tracked {
            let size=V2(Float(f.width),Float(f.height))
            var m=PoseMap(frameSize:size,joints:pose.joints,extremities:f.extremities)
            trunk=Silhouette.read(f.mask,size:size) { mask in
                expansion.observe(pose.bridging ? nil:mask,projection:pose.projection,yaw:pose.yaw,time:f.time)
                m.centerHips(mask,projection:pose.projection)
                return motion.update(m,pose.projection,yaw:pose.yaw,time:f.time,mask:mask,
                                     shape:sampling ? nil:personal.shape,spatial:f.spatial,raw:f.joints,source:f,
                                     pairedYaw:shared.map{$0.chest+viewOffset},
                                     pairedHip:shared.map{$0.hips+viewOffset},pairedRoll:shared?.hipRoll,
                                     liveLandmarks:!pose.bridging && f.personCount==1,group:signedTurn)
            }
        } else {motion=Motion();expansion=Excursion()}
        if guides,practice == nil,fixed == nil {
            if f.personCount>1 {guideScale=GuideScale()}
            else {guideScale.observe(f,tracked,profile:isPhone)}
        }
        if isPhone {
            // Evaluate every new phone observation, even if the front view
            // lost a hip. The renderer's carried matte is never a measurement.
            let reference=front?.pairedScan == true
            if shared.map({abs(cos($0.hips+viewOffset))<0.46}) ?? true {
                trunk?.pelvicRock=profileRock(f,tracked,reference:reference,hipCenter:sample?.hipCenter)
            }
            if var body=trunk {
                if let sample {
                    let delta=sample.hipCenter-body.center
                    if simd_length(delta)<0.39*sample.scale {
                        body.center += delta*0.68
                        body.support=max(body.support,0.74)
                    }
                }
                trunk=body
            }
        } else {
            if !dual,!sampling,measuringRock {
                trunk?.pelvicRock=profileRock(f,tracked,reference:false)
            }
            let accepted = !paired || (scanStatus?.count ?? 0)>before || (progress==nil && !personal.failed)
            if f.personCount>1 || (side?.frame.personCount ?? 0)>1 || (paired && before>0 && scanStatus?.count==0) {
                standing=Standing()
                phone?.clearRock()
                if paired {room?.rig.reset()}
            }
            if accepted,let side,let mainFit=tracked,let secondFit=side.fit,
               f.personCount==1,side.frame.personCount==1 {
                fusion.calibrate(f,side.frame,front:mainFit,side:secondFit)
                if paired || (fusion.offset==nil && abs(mainFit.yaw)<0.20) {
                    room?.rig.calibrate(time:f.time,ratio:shape?.torsoLength ?? torsoRatio ?? 503.0/320)
                }
            }
            if accepted {
                standing.update(time:f.time,front:sample,side:side?.standing,
                                rock:side?.trunk?.pelvicRock,sampling:paired,torso:&trunk,
                                projection:tracked?.projection,ratio:personal.shape?.torsoLength ?? torsoRatio)
            }
            if paired && progress==nil {
                if personal.failed {standing=Standing();phone?.clearRock()}
                else {
                    standing.finishScan()
                    fusion.neutral(at:f.time)
                }
            }
        }
        if let base,base.progress==nil,base.fusion.offset != nil,f.personCount==1,
           let tracked,!tracked.bridging,var body=trunk,
           !concurrent || other?.fit==nil || other?.fit?.bridging==true {
            base.fusion.observeSingle(axes,width:320*simd_length(tracked.projection.right),phone:isPhone,
                                      hipRatio:shape?.hipSpan ?? 174.0/320,body:&body)
            trunk=body
        }
        if base?.dual==true,base?.progress==nil,let last=match,!last.frame.isGroup,
           last.frame.personCount<=1,f.personCount<=1,f.time>last.frame.time {
            recent.insert(last,at:0)
            recent.removeAll{f.time-$0.frame.time>0.15}
            if recent.count>2 {recent.removeLast()}
        } else {recent.removeAll()}
        match=Match(frame:frame,displayMask:displayMask,fit:tracked,envelope:envelope,trunk:trunk,
                    standing:sample,excursion:expansion.value)
        if group && isPhone {front?.objectWillChange.send()}
        base?.publishPair()
        if !isPhone,sweeping {
            // Continue the timeout clock even when no aligned pair exists.
            collectSweep(snapshot?.main.frame ?? f,(snapshot?.side ?? side)?.frame)
        }
        // Keep a close-up attached to the body across changes in distance.
        if let current=focus,let tracked,fixed==nil {
            let next=tracked.projection.applying(applied).at(0,focusHeight)
            let span=simd_length(tracked.projection.right)*320
            let offset=simd_distance(current,next)/max(1,span)
            focus=current+(next-current)*clipped(0.14+offset*2.7,0.14,1)
        }
    }
    var running:Bool {state == .live || state == .starting || state == .authorizing}
    var hasFrame:Bool {match != nil}
    var canPin:Bool {hasFrame && (match?.frame.personCount ?? 2) <= 1}
    var activeFit:Projection? {
        if let fixed {return fixed}
        if let p=shown?.fit {return p.projection}
        guard plate == .head,let f=shown?.frame,f.personCount<=1 else {return nil}
        return Rig.faceProjection(f)
    }
    var status:String {
        switch state {
        case .off: return "Atlas"
        case .authorizing: return "Permission"
        case .starting: return "Starting"
        case .live:
            if pairedScan {return "Pairing"}
            if let scan=scanStatus {
                switch scan.stage {case .front:return "Front"; case .side:return "Side"; case .returning:return "Return"}
            }
            if held {return "Frozen"}
            if fixed != nil {return "Pinned"}
            if !guestMatches.isEmpty {return "Group"}
            if let p=shown?.fit {
                if abs(cos(displayedTrunk?.chestYaw ?? p.yaw))<0.72 {return "Profile"}
                if p.bridging {return "Holding"}
                return p.partial ? "Shoulders":"Tracking"
            }
            if (shown?.frame.personCount ?? 0)>1 {return "Multiple"}
            if plate == .head && activeFit != nil {return "Face"}
            return "Searching"
        case .denied: return "Denied"
        case .unavailable: return "Unavailable"
        case .interrupted: return "Interrupted"
        case .failed(let reason):return reason
        }
    }
    var statusHelp:String {
        switch status {
        case "Pairing":return "Face the Mac with the iPhone to one side • Keep both hips and shoulders in view"
        case "Atlas": return "Reference anatomy • Camera off"
        case "Profile":return pairedPose == nil ? "Using the current turn and the last frontal proportions":"Tracking the same torso and pelvis from both cameras"
        case "Holding":return "Following the silhouette through a gap in the joint detections"
        case "Front":return "Face forward with your shoulders relaxed"
        case "Side":return "Turn your body to either side and hold still"
        case "Return":return "Face forward again"
        case "Face":return "Following facial landmarks"
        case "Shoulders": return "Both shoulders tracked • Torso length estimated"
        case "Tracking": return "Shoulders and hips tracked"
        case "Pinned": return "Manual placement • Drag the shoulder rings or the atlas"
        case "Searching": return "Face the camera with both shoulders in view"
        case "Group": return "Tracking each person independently"
        case "Multiple": return "More than one person in frame"
        case "Frozen": return "Still frame • Capture continues until stopped"
        case "Denied": return "Allow camera access in System Settings"
        default: return status
        }
    }
    func startOrStop() {
        if running {stop()} else {camera.start()}
    }
    func stop() {
        if pulseSource != .off {selectPulse(.off)}
        closeSensors()
        camera.stop()
    }
    func freeze() {
        guard hasFrame else {return}
        setFrozen(!held)
        phone?.setFrozen(held)
    }
    private func setFrozen(_ value:Bool) {
        cancelSweep()
        resetVideo()
        held=value
        if !held {
            clearPair()
            fusion.resetMotion();stability=Stability();desk=DeskShoulders();profileTracker.reset()
            tracker.reset();turns.reset();motion=Motion();expansion=Excursion();personal.resetTracking()
        }
        else if progress != nil {personal.cancelCalibration()}
    }
    func cameraSettings() {
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }
    func pin() {
        cancelSweep()
        if progress != nil {personal.cancelCalibration()}
        if fixed != nil {fixed=nil;dragStart=nil;return}
        guard canPin,let f=match?.frame else {return}
        let w=Float(f.width),h=Float(f.height)
        let k=min(w*0.58,h*0.64)/320
        fixed=activeFit ?? Projection(origin:V2(w*0.5,h*0.41),right:V2(k,0),down:V2(0,k))
        visible=true
    }
    var applied:Trim {
        var t=trim
        t.width *= sizeFactor
        t.height *= sizeFactor
        return t
    }
    private var focusHeight:Float {
        plate == .heart || plate == .breath ? 1190:plate == .viscera ? 1020:1120
    }
    func magnify() {
        guard let f=match?.frame else {return}
        if focus != nil {focus=nil;return}
        focus=activeFit?.applying(applied).at(0,focusHeight) ?? V2(Float(f.width)*0.5,Float(f.height)*0.5)
    }
    func reset() {
        guests.removeAll();guestMatches.removeAll()
        pillar=PillarResponse()
        clearPair()
        cancelSweep()
        phone?.reset()
        fusion=PairedPose()
        clearRock()
        profileTracker.reset()
        stability=Stability()
        standing=Standing()
        guideScale=GuideScale()
        desk=DeskShoulders()
        fixed=nil
        trim=Trim()
        sizeFactor=1;headFactor=1
        tracker.reset();turns.reset();motion=Motion();expansion=Excursion();personal.resetTracking()
        lastMask=nil;lastContour=nil
        focus=nil
        dragStart=nil
    }
    var exposure:Exposure {exposure(using:self)}
    private func candidate(_ m:Match,controls:Session,pose:PairedPose.Solution?,
                           head:PairedHead?,portrait:Bool,guest:Bool=false)->(rig:Rig,source:SharedBody.Registration)? {
        let f=m.frame,t=m.fit
        let p:Projection,source:SharedBody.Registration
        if let fixed {p=fixed;source = .held}
        else if let t {p=t.projection;source=t.bridging ? .held:.measured}
        else if portrait,let face=Rig.faceProjection(f) {p=face;source = .portrait}
        else {return nil}
        var trunk=m.trunk
        if let pose,var observed=trunk {pose.project(&observed,phone:isPhone);trunk=observed}
        let map=PoseMap(frameSize:V2(Float(f.width),Float(f.height)),joints:t?.joints ?? f.joints,
                        face:t?.face ?? f.face,head:t?.head ?? f.head,envelope:m.envelope,
                        extremities:f.extremities,trunk:trunk)
        let rig=Silhouette.read(f.mask,size:map.frameSize) {mask in
            Rig(p,map:fixed == nil ? map:nil,trim:guest ? Trim():applied,plate:plate,yaw:fixed == nil ? t?.yaw ?? 0:0,
                headSize:guest ? 1:Float(controls.headFactor),shape:!guest && progress == nil ? shape:nil,mask:mask,
                scapula:guest ? 0:Float(controls.scapula),pairedHead:head,monocular:pair == nil)
        }
        return (rig,source)
    }

    private func pairedRigs(_ pair:PairSnapshot,side:Bool,advance:Bool=false)->Rig? {
        guard let phone else {return nil}
        let settings=PairSettings(plate:plate,trim:applied,otherTrim:phone.applied,
                                  head:headFactor,scapula:scapula)
        if let cached=pair.rendered,cached.settings==settings {return side ? cached.side:cached.main}
        let a=pair.main.assigned(pair.pose,phone:false,partner:pair.side.frame)
        let b=pair.side.assigned(pair.pose,phone:true,partner:pair.main.frame)
        let portrait=plate == .head || (pair.offset != nil && (a.fit != nil || b.fit != nil))
        let first=candidate(a,controls:self,pose:pair.pose,head:pair.head,portrait:portrait)
        let second=phone.candidate(b,controls:self,pose:pair.pose,
                    head:pair.head?.projected(pair.offset ?? 0),portrait:portrait)
        let single:Bool? = first == nil ? true:(second == nil ? false:nil)
        if let mainRig=first?.rig ?? second?.rig,let phoneRig=second?.rig ?? first?.rig,let offset=pair.offset,
           var model=SharedBody(mainRig,phoneRig,front:a.frame,other:b.frame,
                                macSource:first?.source ?? .held,
                                phoneSource:second?.source ?? .held,
                                offset:offset,head:pair.head,plate:plate,shape:shape,
                                headFactor:Float(headFactor),trim:applied,
                                previous:pair.previous,onlyPhone:single,rawProfile:BodyAxes(pair.side.frame)) {
            model.prepareDisplay(previous:pair.previous,step:pair.submissionStep,
                                 heldFrom:pair.heldFrom,period:pair.exposurePeriod)
            if advance {lastBody=model}
            snapshot?.rendered=(settings,first == nil ? nil:model.view(phone:false),
                                second == nil ? nil:model.view(phone:true),single==nil)
        } else {
            if advance {lastSubmission=nil}
            snapshot?.rendered=(settings,first?.rig,second?.rig,false)
        }
        return side ? snapshot?.rendered?.side:snapshot?.rendered?.main
    }

    func exposure(using controls:Session)->Exposure {
        let match=shown
        let rig:Rig?
        if let pair,let base=isPhone ? front:self {
            rig=base.pairedRigs(pair,side:isPhone)
        } else {
            rig=match.flatMap{candidate($0,controls:controls,pose:nil,head:nil,portrait:plate == .head)?.rig}
        }
        let scanning=controls.progress != nil
        var travel:Float?
        if isPhone,!scanning,fixed==nil,let sample=match?.standing,
           let time=controls.match?.frame.time,abs(sample.time-time)<=0.15,
           let shift=controls.stanceReading.shift {
            travel=shift*sample.direction*sample.scale
        }
        let single = !controls.dual && !scanning && fixed==nil
        var exposure=Exposure(frame:match?.displayFrame,rig:rig,plate:plate,look:controls.look,
                        guides:guides || fixed != nil,idle:!running && source == .mac,
                        opacity:scanning ? 0.12:controls.visible ? Float(controls.opacity)*(fixed == nil ? match?.fit?.opacity ?? 1:1):0,
                        light:Float(controls.light),focus:focus,spectrum:controls.spectrum,power:Float(controls.power),scanning:scanning,pinned:fixed != nil,illumination:controls.illumination,
                        excursion:!scanning && fixed==nil ? (pair?.excursion ?? expansion.value):0,paired:controls.dual,
                        profileTravel:travel,
                        showLevel:single && match?.trunk?.levelObserved==true,
                        showRock:single && match?.trunk?.pelvicRock != nil)
        if fixed==nil && !guestMatches.isEmpty {
            exposure.others=guestMatches.compactMap {
                candidate($0,controls:controls,pose:nil,head:nil,portrait:false,guest:true)?.rig
            }
            if exposure.rig==nil && !exposure.others.isEmpty {
                exposure.rig=exposure.others.removeFirst()
            }
            exposure.opacity=controls.visible ? Float(controls.opacity):0
        }
        // A feed has one image, even when there are several people. Follow
        // the primary subject in this camera's coordinates. Hold during loss,
        // pinning and active manipulation to keep registration continuous.
        if fixed == nil,dragStart == nil {
            if pair != nil,let base=isPhone ? front:self,base.snapshot?.rendered?.shared==true,
               let rig,let chest=rig.transforms.first,chest.active {
                liveFacing.follow(yaw:atan2(-chest.depth.x*rig.scale,chest.dx.x))
            } else if let fit=match?.fit,!fit.bridging {
                liveFacing.follow(yaw:displayedTrunk?.chestYaw ?? fit.yaw)
            }
        }
        exposure.liveFacing=liveFacing
        if exposure.idle && plate == .back {exposure.atlasYaw = .pi}
        return exposure
    }
    func drag(start:CGPoint,translation:CGSize,in size:CGSize) {
        guard let f=match?.frame,let p=activeFit,progress==nil else {return}
        if dragStart == nil {
            let s=V2(Float(size.width),Float(size.height)), frame=V2(Float(f.width),Float(f.height))
            let view=exposure
            let layout=view.framing(s,frame)
            let k=layout.k
            var hit=start.v
            if view.facing.mirrored {hit.x=s.x-hit.x}
            hit=(hit-layout.offset)/k
            guard hit.x>=0,hit.y>=0, hit.x<=frame.x, hit.y<=frame.y else {return}
            var target=0
            if fixed != nil {
                let q=p.applying(applied)
                for i in [-1,1] where simd_distance(q.at(Float(i*160),1315),hit)*k<24 {target=i}
            }
            dragStart=(applied,p,target,k,view.facing.sign)
        }
        guard let d=dragStart else {return}
        let delta=V2(d.sign*Float(translation.width),Float(translation.height))/d.scale
        if fixed != nil {
            let base=d.p.applying(d.trim)
            if d.target==0 {
                fixed=Projection(origin:d.p.origin+delta,right:d.p.right,down:d.p.down)
            } else {
                let newX=base.right+delta*Float(d.target)/320
                guard newX.x>0.1,simd_length(newX)*320<Float(f.width)*1.2 else {return}
                let qx=newX/Float(d.trim.width)
                let qy=perpendicular(qx)
                let center=base.origin+delta*0.5-qx*Float(d.trim.x*320)-qy*Float(d.trim.y*320)
                fixed=Projection(origin:center,right:qx,down:qy)
            }
        } else {
            let offset=simd_inverse(simd_float2x2(columns:(d.p.right,d.p.down)))*delta/320
            trim.x=clipped(d.trim.x+Double(offset.x),-0.55,0.55)
            trim.y=clipped(d.trim.y+Double(offset.y),-0.55,0.55)
        }
    }
    func endDrag() {dragStart=nil}
    deinit {timer?.invalidate();practiceTimer?.invalidate();pulseTimer?.invalidate();heartSensor.stop()}
}
