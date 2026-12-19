import Foundation
import simd

extension HathaChecks {
    // Change one variable at a time first, then stress combinations on
    // the same trajectory. All shards use the same deterministic schedule.
    static func matrix(seed:UInt64,noiseOverride:UInt64?=nil)->[Trial] {
        var tests=controls
        for var t in controls {
            t.calibrated=false
            t.name=t.path.rawValue+"-without-optics"
            tests.append(t)
        }
        for build in Build.allCases {
            for outfit in Outfit.allCases {
                let label=build.rawValue+"-"+outfit.rawValue
                tests.append(Trial(path:.mid,build:build,outfit:outfit,name:label))
            }
        }
        let macs=HathaDevices.profiles.filter{$0.kind == .mac}
        let phones=HathaDevices.profiles.filter{$0.kind == .phone}
        // Matched historical runs use the configuration generator's state
        // as the noise seed. For independent trials, separate the two
        // streams. Consume exactly one SplitMix64 value per placement so
        // reference and field calibration still get identical motion noise.
        var noiseState=noiseOverride ?? ProcessInfo.processInfo.environment["MIRROR_HATHA_NOISE_SEED"].map { value -> UInt64 in
            guard let n=UInt64(value) else {fatalError("Invalid noise seed")}
            return n
        }
        var state=seed
        func noiseSeed()->UInt64 {
            guard let start=noiseState else {return state}
            var x=start &+ 0x9e3779b97f4a7c15
            noiseState=x
            x=(x ^ (x>>30)) &* 0xbf58476d1ce4e5b9
            x=(x ^ (x>>27)) &* 0x94d049bb133111eb
            return x ^ (x>>31)
        }
        func draw(_ n:Int)->Int {
            state=state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state>>32)%UInt64(n))
        }
        // Keep the original seed schedule stable when adding the new
        // companion case. Reuse each stress trial for field calibration.
        var field=[Trial]()
        let groups=[phones.filter{$0.id != "phone-sensor26"},phones.filter{$0.id=="phone-sensor26"}]
        for group in groups {
            for m in macs {
                for p in group {
                    for sign:Float in [-1,1] {
                        let pair=m.id+"-"+p.id+(sign>0 ? "-r":"-l")
                        var t=Trial(path:.mid,separation:90*sign,focal:V2(m.focal,p.focal),
                                    phoneFPS:p.fps,macFPS:m.fps,name:pair)
                        tests.append(t)
                        let path=Trial.Path.allCases[draw(Trial.Path.allCases.count)]
                        t=Trial(path:path,build:Build.allCases[draw(4)],outfit:Outfit.allCases[draw(3)],
                                separation:sign*Float(69+draw(41)),yaw:Float(draw(15)-7),
                                pitch:V2(Float(draw(19)-9),Float(draw(23)-11)),
                                focal:t.focal,phoneFPS:p.fps,macFPS:m.fps,noise:1.75,
                                selfOcclusion:true,seed:noiseSeed(),name:pair+"-stress")
                        tests.append(t)
                        t.name=pair+"-field"
                        t.scan = .field
                        field.append(t)
                    }
                }
            }
        }
        tests+=field
        for sign:Float in [-1,1] {
            let side=sign>0 ? "r":"l"
            tests.append(Trial(path:.mid,separation:90*sign,yaw:7,name:"azimuth-"+side))
            tests.append(Trial(path:.mid,separation:90*sign,name:"reframe-"+side,reframing:true))
            tests.append(Trial(path:.mid,separation:90*sign,name:"biased-"+side,lensBias:0.1*sign))
        }
        precondition(Set(tests.map(\.label)).count==tests.count)
        return tests
    }

    // Score the wrist on both display ticks and intervening phone exposures.
    // A returning wrist can contradict the transported depth while its
    // elbow remains hidden in that camera. Keep checking after the
    // elbow returns, when the prior can select the wrong wrist depth.
    private struct WristReturn {
        let window:ClosedRange<Int>
        let side:Int
        let position,velocity,step:Float
        var arm:(angle:Float,position:Float,image:Float,speed:Float)?

        static func sample(_ seed:UInt64,_ noise:String?,_ course:String)->Self? {
            switch (seed,noise,course) {
            case (57219831,"52731892","mac-center-phone-ultra13-r-stress"):
                // Losing the elbow at 887 used to reverse the forearm at 892.
                return Self(window:879...909,side:1,position:150,velocity:3400,step:115,
                            arm:(70,310,60,14000))
            case (4117315,"10912367","mac-center-phone-crop-r-field"):
                // One contradictory measurement affected the following half second.
                return Self(window:1818...1850,side:1,position:255,velocity:3200,step:140,
                            arm:(45,255,105,17500))
            case (219203,"394529","mac-center-phone-main26-l-stress"):
                return Self(window:1593...1624,side:0,position:325,velocity:4200,step:140,
                            arm:(70,325,125,17000))
            case (218306,"482671","mac-1080-phone-main26-r-field"):
                // Positive control. Ignoring the isolated wrist loses the
                // hand completely through the middle of Downward Dog.
                return Self(window:1555...1587,side:1,position:250,velocity:6000,step:205,
                            arm:(50,250,85,25000))
            case (2317029,"8930145","mac-center-phone-main26-r-stress"):
                // A difficult lunge still has poor depth. Track its whole handoff.
                return Self(window:410...459,side:1,position:480,velocity:5650,step:190,
                            arm:(90,480,200,23000))
            case (217019,nil,"mac-center-phone-sensor-r-field"):
                return Self(window:1734...1754,side:1,position:400,velocity:6200,step:190)
            case (217912,"984251","mac-center-phone-ultra13-l-stress"):
                return Self(window:1830...1848,side:0,position:430,velocity:3900,step:130)
            case (219203,"394529","mac-720-phone-sensor26-r-field"):
                // Count missing positions 1523–1529 in the full replay.
                // Require a continuous track from the first return onward.
                return Self(window:1530...1542,side:1,position:220,velocity:3400,step:110)
            case (218306,"482671","mac-720-phone-sensor-r-field"):
                return Self(window:1580...1590,side:1,position:430,velocity:8500,step:260)
            case (216513,"671503","mac-1080-phone-sensor-l-field"),
                 (216513,"671503","mac-1080-phone-sensor-l-stress"):
                return Self(window:118...132,side:0,position:160,velocity:1200,step:40)
            case (217356,"851287","mac-center-phone-sensor26-r-stress"):
                return Self(window:219...233,side:1,position:180,velocity:1200,step:50)
            default:return nil
            }
        }
    }

    // At 20 Hz a one-millisecond change in phone lead used to flip
    // the elbow depth during the return from Salute. Test both views
    // after every input, including intermediate phone-only submissions.
    private static func checkStaggeredDescent(_ result:Metrics,_ audit:LimbAudit,lead:Float) {
        let nearSwitch=lead==0.008 || lead==0.009
        let limit:Float=nearSwitch ? 225:375
        precondition(result.fit && result.linked && result.detached==0)
        audit.validateArm(side:0,maxWristStep:220,maxForearmAngle:35,maxUpperAngle:50,
                          bounds:(limit,nearSwitch ? 75:130))
        result.validateWindow(audit.window,["right_elbow","right_wrist"],under:limit,
                              maxVelocityError:7000)
    }

    // Check both arms through the descent and the next 17 display ticks.
    // A returning profile wrist used to reject the correct elbow by a
    // few millimetres and send the hand almost a metre behind its target.
    private static let profileWindow=1040...1105
    private static func checkProfileDescent(_ result:Metrics,_ audit:LimbAudit,lead:Float) {
        precondition(result.fit && result.linked && result.detached==0)
        let original=lead==0.007
        let limit:Float=original ? 205:380
        audit.validateArm(side:0,maxWristStep:original ? 110:235,maxForearmAngle:35,
                          maxUpperAngle:original ? 40:55,bounds:(limit,original ? 75:135))
        audit.validateArm(side:1,maxWristStep:100,maxForearmAngle:25,maxUpperAngle:25,
                          bounds:(145,45))
        result.validateWindow(audit.window,["right_elbow","right_wrist"],under:limit,
                              maxVelocityError:original ? 5000:7600)
    }

    // Mismatched wrist rays on the descent from Salute. Include the
    // next 50 ticks so a late reversal cannot pass as a recovery.
    private static let wristRayWindow=1040...1138
    private static let wristRayTrials:[(noise:UInt64,hz:Float,lead:Float)]=[
        (3146498491,12,0.006), (2169045706,25,0.031),
        (3095406208,60,0.001), (2169045706,24,0.009)
    ]
    private static func checkWristRays(_ result:Metrics,_ audit:LimbAudit,hz:Float) {
        precondition(result.fit && result.linked && result.detached==0)
        let sparse=hz==12
        let limit:Float=sparse ? 205:190
        audit.validateArm(side:0,maxWristStep:sparse ? 205:155,maxForearmAngle:36,
                          maxUpperAngle:36,bounds:(limit,65))
        audit.validateArm(side:1,maxWristStep:sparse ? 190:85,maxForearmAngle:26,
                          maxUpperAngle:26,bounds:sparse ? (210,85):(145,45))
        result.validateWindow(audit.window,["right_elbow","right_wrist"],under:limit,
                              maxVelocityError:5000)
    }

    // The middle pair straddles 20 ms of camera skew by one
    // microsecond. The endpoints test the same return at coarser phase.
    private static let sleeveLeads:[Float]=[6.75,6.906,6.907,7].map{$0/1000}
    private static let sleeveWindow=85...101
    private static let sleeveHoldWindow=60...120

    // Both views observe the right wrist. When the profile lost the elbow
    // the wrist jumped 199 mm even with the arms and cameras stationary.
    private static func checkSleeveHold(_ result:Metrics,_ audit:LimbAudit) {
        precondition(result.fit && result.linked && result.frames==120 && result.detached==0)
        audit.validateArm(side:0,maxWristStep:60,maxForearmAngle:20,maxUpperAngle:20,
                          bounds:(80,30))
        // The opposite elbow remains ambiguous in depth. Require a stable,
        // connected chain on that side throughout the same exposures.
        audit.validateArm(side:1,maxWristStep:60,maxForearmAngle:20,maxUpperAngle:55,
                          bounds:(225,55))
        result.validateWindow(sleeveHoldWindow,["right_elbow","right_wrist"],under:80,
                              maxVelocityError:1800)
    }

    private static func checkSleeve(_ result:Metrics,_ audit:LimbAudit) {
        precondition(result.fit && result.linked && result.frames==120 && result.detached==0)
        // Bound both sides at every exposure, including the phone-only
        // updates. The right hand is still far off early in the descent.
        audit.validateArm(side:0,maxWristStep:190,maxForearmAngle:85,maxUpperAngle:85,
                          bounds:(490,145))
        audit.validateArm(side:1,maxWristStep:140,maxForearmAngle:35,maxUpperAngle:35,
                          bounds:(260,70))
        // Require actual recovery by the time the arm passes the shoulder.
        result.validateWindow(93...98,["right_elbow","right_wrist"],under:135,
                              maxVelocityError:2200)
    }

    // The Mac holds tick 85. The phone resolves depth at 86p and
    // the Mac reports again 4.6 ms later. Splitting the original jump
    // into two rapid steps can pass the step check and triple velocity.
    private static func checkHeldReach(_ result:Metrics,_ audit:LimbAudit) {
        precondition(result.fit && result.linked && result.frames==120 && result.detached==0)
        audit.validateArm(side:0,maxWristStep:180,maxForearmAngle:55,maxUpperAngle:65,
                          bounds:(490,145),maxWristVelocityError:6000)
        audit.validateArm(side:1,maxWristStep:170,maxForearmAngle:35,maxUpperAngle:40,
                          bounds:(325,80),maxWristVelocityError:8000)
        // Check the compound move at display cadence too. The initial
        // wrist depth is still wrong. Require catch-up on the held image.
        let joints=["right_elbow","right_wrist"]
        result.validateWindow(85...92,joints,under:490,maxVelocityError:6000)
        result.validateWindow(87...87,joints,under:235)
        result.validateWindow(91...98,joints,under:120,maxVelocityError:1900)
    }

    // Broad torso, low phone cadence. Lose its shoulder reference and
    // reverse its wrist labels while the Mac loses the reaching elbow.
    private static let identityWindow=173...190
    private static func identityTrial(_ seed:UInt64)->Trial {
        Trial(path:.mid,build:.broad,outfit:.fitted,separation:101,yaw:-4,
              pitch:V2(0,1),focal:V2(811,793),phoneFPS:14,macFPS:30,noise:0.54,
              selfOcclusion:true,seed:seed,name:"wrist-identity",scan:.field,
              phoneLead:0.022,salute:.axial,wristSwap:.phone,reachTowardMac:true)
    }

    private static func checkIdentity(_ result:Metrics,_ audit:LimbAudit,phoneFPS:Float) {
        precondition(result.fit && result.linked && result.frames==240 && result.detached==0)
        audit.validateArm(side:0,maxWristStep:100,maxForearmAngle:75,maxUpperAngle:60,
                          bounds:(210,65))
        let arm=["right_elbow","right_wrist"]
        result.validateWindow(identityWindow,arm,under:210,maxVelocityError:2200)
        // Reacquisition depends on which exposures fall in the gap.
        // Keep the original 14 Hz regression tight and bound the rate sweep too.
        if phoneFPS==14 {
            result.validateWindow(204...215,arm,under:210,maxVelocityError:2800)
        } else {
            result.validateWindow(204...215,arm,under:320,maxVelocityError:7000)
        }
    }

    private static let axialWindow=45...236
    private static let axialLeads:[Float]=[0,6,7,8,14].map{$0/1000}
    private static let axialNames=["axial","axial-right","axial-mac-swap","axial-phone-swap"]

    private static func axialTrial(_ seed:UInt64,_ name:String)->Trial {
        let swap:Trial.WristSwap? = name=="axial-mac-swap" ? .mac : name=="axial-phone-swap" ? .phone:nil
        let right=name=="axial-right"
        return Trial(path:.mid,build:.tall,outfit:.loose,separation:right ? 74:-74,
              pitch:V2(3,-2),focal:V2(801,772),phoneFPS:24,macFPS:30,noise:1.27,
              selfOcclusion:true,seed:seed,name:name,
              scan:.field,phoneLead:0.007,salute:.axial,wristSwap:swap)
    }

    // Point toward the profile camera, then withdraw. Cover all three
    // reversals and every intervening exposure in both rendered views.
    private static func checkAxial(_ test:Trial,_ result:Metrics,_ audit:LimbAudit) {
        precondition(result.fit && result.linked && result.frames==240 && result.detached==0)
        switch test.wristSwap {
        case nil:
            let right=test.separation>0
            audit.validateArm(side:right ? 0:1,maxWristStep:100,maxForearmAngle:35,
                              maxUpperAngle:35,bounds:(250,65))
            let arm=right ? "right_":"left_"
            result.validateWindow(axialWindow,[arm+"elbow",arm+"wrist"],under:250,
                                  maxVelocityError:3000)
        case .mac:
            // The only anchored wrist ray now belongs to the other arm.
            // Reject the near-metre lure even if true depth remains lost.
            audit.validateArm(side:1,maxWristStep:220,maxForearmAngle:90,
                              maxUpperAngle:45,bounds:(450,125))
        case .phone:
            // The phone can lose its entire lower chain here. Previously
            // each renderer lost the forearm for 30 exposures.
            audit.validateArm(side:1,maxWristStep:130,maxForearmAngle:100,
                              maxUpperAngle:45,bounds:(325,125))
        }
    }

    private static func sleeveTrial(_ seed:UInt64,hold:Bool=false)->Trial {
        Trial(path:.moving,build:.standard,outfit:.fitted,separation:86,yaw:2,
              pitch:V2(0,-1),focal:V2(785,731),phoneFPS:19,macFPS:30,noise:1.85,
              selfOcclusion:true,seed:seed,name:hold ? "sleeve-hold":"sleeve",scan:.field,lensBias:-0.055,
              phoneLead:0.00675,salute:.sleeve,holdAfter:hold ? 1.90:nil)
    }

    static func sweep(_ folder:URL,shard:Int,count:Int,seed:UInt64,only:String?=nil)throws {
        precondition((0..<count).contains(shard))
        var tests=matrix(seed:seed)
        // Shift the phone through one Mac interval while preserving exposure
        // order and thus the per-camera noise sequence. Keep enrollment fixed.
        var selected=only,phoneLead:Float?,phoneFPS:Float?
        let holding=Holding.allCases.first { only?.hasSuffix($0.rawValue)==true }
        if let holding,let only {selected=String(only.dropLast(holding.rawValue.count))}
        if let only=selected,let suffix=only.range(of:"-lead-",options:.backwards),
           let lead=Float(only[suffix.upperBound...]),(0...32).contains(lead) {
            selected=String(only[..<suffix.lowerBound])
            phoneLead=lead/1000
        }
        // A named course may also vary the phone rate. Keep the seed
        // and motion fixed. Each new exposure still draws fresh noise.
        if let only=selected,let suffix=only.range(of:"-fps-",options:.backwards),
           let rate=Int(only[suffix.upperBound...]),(1...60).contains(rate) {
            selected=String(only[..<suffix.lowerBound])
            phoneFPS=Float(rate)
        }
        // Keep the ordinary matrix and its RNG stream unchanged. This pair
        // replays an independent high reach with the left wrist cropped
        // by the phone, with and without correlated camera landmark drift.
        if let selected,selected=="salute" || selected=="salute-drift" {
            tests=[Trial(path:.walk,build:.tall,outfit:.fitted,separation:-103,yaw:7,
                         pitch:V2(7,-4),focal:V2(741,788),phoneFPS:15,macFPS:30,noise:2.35,
                         selfOcclusion:true,seed:seed,name:selected,scan:.field,
                         salute:selected=="salute" ? .ordinary:.drift)]
        }
        if selected=="wrist-identity" {tests=[identityTrial(seed)]}
        if let selected,axialNames.contains(selected) {
            tests=[axialTrial(seed,selected)]
        }
        if selected=="sleeve" || selected=="sleeve-hold" {
            tests=[sleeveTrial(seed,hold:selected=="sleeve-hold")]
        }
        var rows=[Metrics.header+",path,build,outfit,yaw,offset,mac_pitch,phone_pitch,mac_focal,phone_focal,mac_fps,phone_fps,jitter_px,occlusion,seed,scan,reframing,lens_bias,fitted,linked,hip_reference,scan_failure"]
        let summary=folder.appendingPathComponent("part-\(shard).csv")
        if let selected {precondition(tests.contains{$0.label==selected},"Unknown Hatha trial")}
        let noise=ProcessInfo.processInfo.environment["MIRROR_HATHA_NOISE_SEED"]
        let matchedNoise=noise==nil
        for (i,base) in tests.enumerated() where i%count==shard && (selected==nil || base.label==selected) {
            // Keep the original test identity for all regression checks.
            var test=base
            if let phoneLead {test.phoneLead=phoneLead}
            if let phoneFPS {
                precondition(test.phoneLead*phoneFPS<1,"Phone lead must be less than one exposure interval")
                test.phoneFPS=phoneFPS
            }
            let label=only ?? test.label
            // Inspect every exposure, including the phone update between
            // two Mac frames. Keep the display-tick metrics comparable.
            let window:ClosedRange<Int>?
            var region=LimbAudit.Region.legs
            switch (seed,noise,test.label) {
            case _ where test.reachTowardMac:
                window=identityWindow;region = .arms
            case _ where test.salute == .axial:
                window=axialWindow;region = .arms
            case (_,_,"sleeve"):
                window=sleeveWindow;region = .arms
            case (_,_,"sleeve-hold"):
                window=sleeveHoldWindow;region = .arms
            case (2317029,_,"mac-center-phone-sensor26-l-field") where test.phoneFPS != base.phoneFPS &&
                wristRayTrials.contains(where:{String($0.noise)==noise && $0.hz==test.phoneFPS}):
                window=wristRayWindow;region = .arms
            case (2317029,"913181172","mac-center-phone-sensor26-l-field") where test.phoneFPS==20:
                window=profileWindow;region = .arms
            case (2317029,"8930145","mac-center-phone-sensor26-l-field"):
                window=1040...1088;region = .arms
            case (566687046,"3560165385","mac-center-phone-sensor26-l-stress"):
                window=1804...1853;region = .arms
            case (821420183,_,"salute"),(821420183,_,"salute-drift"):
                window=1802...1806;region = .arms
            case (3388549661,"237551890","mac-720-phone-sensor26-r-field"):
                window=1537...1580;region = .arms
            case (2145684592,"1675192644","mac-center-phone-crop-l-field"):
                window=760...860;region = .arms
            case (1367111277,"96974832","mac-center-phone-crop-r-field"),
                 (4168267070,"668150806","mac-1080-phone-crop-r-field"):window=1229...1283
            case (4050290423,"174236390","mac-center-phone-crop-r-field"):window=1329...1353
            case (3630361793,"2637904321","mac-1080-phone-crop-r-field"):window=568...583
            case (2317029,"8930145","mac-720-phone-sensor-r-field"):window=1336...1355
            case (211266,"712483","mac-720-phone-sensor26-r-stress"):window=1565...1577
            case (213719,"11033915","mac-1080-phone-main24-r-stress"):
                window=1063...1076;region = .arms
            case (216513,"671503","mac-1080-phone-sensor26-l-stress"):
                window=562...580;region = .arms
            case (216513,"172607821","mac-1080-phone-sensor26-l-stress"):
                window=562...590;region = .arms
            case (23,nil,"mac-center-phone-sensor26-r-stress"):window=1312...1354
            case (21,nil,"mac-center-phone-sensor-r-stress"):window=1588...1605
            case (20261217,nil,"mac-720-phone-crop-r-stress"):window=488...562
            case (218901,"97462","mac-720-phone-crop-r-field"):window=1232...1278
            case (211258,"639205","mac-1080-phone-sensor26-l-stress"):window=824...838
            case (533015488,"442901","mac-1080-phone-sensor26-l-stress"):window=63...92
            case (214137,nil,"mac-1080-phone-sensor26-l-stress"):window=966...990
            case (172313,nil,"mac-center-phone-crop-l-stress"):window=1210...1230
            default:window=nil
            }
            let wrist=WristReturn.sample(seed,noise,test.label)
            let audit=wrist.map {LimbAudit(window:$0.window,region:.arms)}
                ?? window.map {LimbAudit(window:$0,region:region)}
            if seed==4050290423,noise=="174236390",
               test.label=="mac-center-phone-crop-r-field",test.phoneLead==base.phoneLead,holding==nil {
                checkBentReturn(test)
            }
            let result=replay(test,record:only != nil,limbAudit:audit,holding:holding)
            let info=[test.path.rawValue,test.build.rawValue,test.outfit.rawValue,
                      String(test.yaw),String(test.separation),String(test.pitch.x),String(test.pitch.y),
                      String(test.focal.x),String(test.focal.y),String(test.macFPS),String(test.phoneFPS),
                      String(test.noise),String(test.selfOcclusion),String(test.seed),
                      test.scan.rawValue,String(test.reframing),String(test.lensBias),String(result.fit),String(result.linked),
                      String(result.reference),result.scanFailure]
            let row=result.row(label)+","+info.joined(separator:",")
            print("Hatha",row)
            rows.append(row)
            try (rows.joined(separator:"\n")+"\n").write(to:summary,atomically:true,encoding:.utf8)
            if only != nil {
                try result.csv.write(to:folder.appendingPathComponent(label+".csv"),atomically:true,encoding:.utf8)
            }
            if holding==nil,test.name.isEmpty {
                result.validate(test.path)
                // Both depths agree in the frontal image during this plank
                // transition. Check both legs of the chain in world space.
                if test.path == .moving && test.phoneLead==base.phoneLead {
                    result.validateWindow(332...342,["left_knee","left_ankle"],under:150)
                }
            }
            if test.salute == .axial {
                precondition(result.frames==240 || !result.fit)
                if test.reachTowardMac,seed==243553499,test.phoneLead==base.phoneLead,
                   [12,13,14,15,20,24,27,30].contains(test.phoneFPS) {
                    guard let audit else {preconditionFailure("Missing identity audit")}
                    checkIdentity(result,audit,phoneFPS:test.phoneFPS)
                }
                if seed==5197247,test.phoneFPS==24,axialLeads.contains(test.phoneLead),
                   test.wristSwap==nil || test.phoneLead==base.phoneLead {
                    guard let audit else {preconditionFailure("Missing axial reach audit")}
                    checkAxial(test,result,audit)
                }
                continue
            }
            if test.salute == .sleeve {
                precondition(result.frames==120 || !result.fit)
                if seed==43984107,test.phoneFPS==19,sleeveLeads.contains(test.phoneLead) {
                    guard let audit else {preconditionFailure("Missing sleeve audit")}
                    if test.holdAfter != nil {checkSleeveHold(result,audit)}
                    else {checkSleeve(result,audit)}
                }
                if test.holdAfter==nil,seed==2155522564,test.phoneFPS==15,test.phoneLead==0.005 {
                    guard let audit else {preconditionFailure("Missing held reach audit")}
                    checkHeldReach(result,audit)
                }
                continue
            }
            let expected=Int((Float(sequence().count)*1.6*test.macFPS).rounded())
            precondition(result.frames==expected || (result.frames==0 && test.selfOcclusion),
                         "Incomplete Hatha trial: \(test.label)")
            // Timing-specific bounds below apply to the stock camera
            // profile. Exercise the same real solver at alternate rates.
            if test.phoneFPS != base.phoneFPS {
                precondition(result.detached==0)
                if let audit,holding==nil,window==wristRayWindow,
                   wristRayTrials.contains(where:{String($0.noise)==noise &&
                       $0.hz==test.phoneFPS && $0.lead==test.phoneLead}) {
                    checkWristRays(result,audit,hz:test.phoneFPS)
                }
                if let audit,holding==nil,test.phoneFPS==20,seed==2317029,
                   test.label=="mac-center-phone-sensor26-l-field" {
                    if noise=="8930145" {
                        checkStaggeredDescent(result,audit,lead:test.phoneLead)
                    } else if noise=="913181172",test.phoneLead==0.007 || test.phoneLead==0.008 {
                        checkProfileDescent(result,audit,lead:test.phoneLead)
                    }
                }
                continue
            }
            // Follow the first usable sample through the end of the
            // transition. Earlier losses still count in the full score.
            if test.phoneLead==base.phoneLead {
                switch (seed,noise,test.label) {
                case (216513,"671503","mac-720-phone-crop-l-field"):
                    // The silhouette can incorrectly favor swinging a
                    // raised arm behind the head as it starts to descend.
                    if holding==nil {
                        result.validateWindow(1796...1849,["right_wrist"],under:260,maxVelocityError:2500)
                    }
                case (1475283003,"4287289629","mac-1080-phone-crop-r-stress"):
                    // A reach-only correction sent the arm behind the body
                    // at Mountain. Keep the wrist in front through the turn.
                    if holding==nil {result.validateWindow(1071...1075,["left_wrist"],under:125)}
                case (4117315,"10912367","mac-720-phone-crop-l-stress"):
                    if holding==nil {result.validateWindow(1064...1076,["right_wrist"],under:500)}
                case (4117315,"10912367","mac-720-phone-crop-l-field"):
                    if holding==nil {
                        result.validateWindow(1796...1849,["right_wrist"],under:200,maxVelocityError:3800)
                    }
                case (850315900,"4213858095","mac-720-phone-main24-r-stress"):
                    // A wrist can turn behind the torso even when the
                    // upper arm stays forward during Downward Dog.
                    if holding==nil {
                        result.validateWindow(770...840,["left_wrist"],under:350,maxVelocityError:1500)
                    }
                case (5620407,"7830119","mac-1080-phone-main24-r-stress"):
                    if holding==nil {
                        result.validateWindow(310...351,["left_elbow"],under:170,maxVelocityError:2000)
                        result.validateWindow(345...351,["left_wrist"],under:160,maxVelocityError:1400)
                    } else {
                        result.validateWindow(299...351,["left_wrist","left_elbow"],under:230,maxVelocityError:4500)
                    }
                case (191291093,"43702161","mac-1080-phone-main24-r-stress"):
                    if holding==nil {
                        result.validateWindow(1730...1754,["left_elbow"],under:130,maxVelocityError:3000)
                        result.validateWindow(1735...1754,["left_wrist"],under:180,maxVelocityError:1600)
                    }
                default:break
                }
            }
            // A near miss at the endpoint of the two wrist depths must
            // not send a still hand to the opposite end of the segment.
            if holding == .left,seed==1428040500,noise=="152412647",
               test.label=="mac-1080-phone-main24-l-field",
               test.phoneLead==0.005 || test.phoneLead==0.006 {
                result.validateWindow(420...435,["right_wrist"],under:120,maxVelocityError:1000)
            }
            if holding == .right,seed==1677255262,noise=="2572136598",
               test.label=="mac-1080-phone-sensor-l-field",test.phoneLead==0.029 {
                for window in [427...449,873...895,1189...1211] {
                    result.validateWindow(window,["right_wrist"],under:160,maxVelocityError:2000)
                }
            }
            // Follow the elbow before the wrist error peaks. Both
            // markers drop out at 358, which the full score still counts.
            if holding==nil,seed==191291093,noise=="43702161",
               test.label=="mac-center-phone-sensor-r-field",
               test.phoneLead==base.phoneLead || test.phoneLead==0.026 {
                result.validateWindow(310...357,["left_elbow"],under:220,maxVelocityError:3000)
                result.validateWindow(310...357,["left_wrist"],under:390,maxVelocityError:4000)
            }
            if test.salute != nil {
                if let audit,holding==nil,test.phoneLead==0.017 || test.phoneLead==0.018 {
                    audit.validateArm(side:1,maxWristStep:100,maxForearmAngle:25)
                    result.validateWindow(audit.window,["left_wrist"],under:175)
                    precondition(result.detached==0)
                }
                continue
            }
            if seed==3388549661,let audit {
                // At a 2 ms phone lead the right forearm used to reverse
                // during Tabletop to Downward Dog. Check every exposure
                // for either arm held low as well as the bilateral raise.
                for side in 0...1 {
                    audit.validateArm(side:side,maxWristStep:170,maxForearmAngle:45)
                }
                result.validateWindow(audit.window,["right_elbow"],under:180,maxVelocityError:5200)
                result.validateWindow(audit.window,["right_wrist"],under:210,maxVelocityError:5200)
                precondition(result.detached==0)
                continue
            }
            if holding != nil {
                // The other regression windows assume a bilateral lift.
                precondition(result.detached==0)
                continue
            }
            if seed==4117315,noise=="10912367",test.label=="mac-720-phone-crop-l-stress",test.phoneLead==0.029 {
                // Delayed pairing made the same reversal nearly a metre wide.
                result.validateWindow(1010...1110,["right_wrist"],under:550)
            }
            // The recorded failure windows belong to their exact inputs.
            if let wrist,let audit {
                if test.phoneLead==base.phoneLead {
                    audit.validateArm(side:wrist.side,maxWristStep:wrist.step,
                                      maxForearmAngle:wrist.arm?.angle,maxUpperAngle:wrist.arm?.angle,
                                      bounds:wrist.arm.map{($0.position,$0.image)},
                                      maxWristVelocityError:wrist.arm?.speed)
                    let joint=wrist.side==0 ? "right_wrist":"left_wrist"
                    result.validateWindow(wrist.window,[joint],under:wrist.position,maxVelocityError:wrist.velocity)
                }
            } else if let audit {
                let standard=test.phoneLead==base.phoneLead
                switch seed {
                case 566687046:
                    // On the return from Salute, the phone loses both right-arm markers.
                    // Carrying the wrong elbow depth put the wrist a metre off course.
                    audit.validateArm(side:0,maxWristStep:360,maxForearmAngle:60,maxUpperAngle:50,
                                      bounds:(360,110))
                    result.validateWindow(audit.window,["right_elbow"],under:250,maxVelocityError:7500)
                    result.validateWindow(audit.window,["right_wrist"],under:360,maxVelocityError:10000)
                case 2145684592:
                    // The phone still sees the elbow. At 16 and 17 ms
                    // the Mac wrist used to stay on the wrong ray root
                    // throughout Downward Dog despite a close 2D fit.
                    audit.validateArm(side:1,maxWristStep:140,maxForearmAngle:35)
                    result.validateWindow(audit.window,["left_wrist"],under:310,maxVelocityError:3800)
                    if test.phoneLead==0.001 {
                        // Control for a solver that always picks the near
                        // wrist. Slide just that hand behind its elbow.
                        var slide=test
                        slide.slideLeftHand=true
                        let probe=LimbAudit(window:audit.window,region:.arms)
                        let moved=replay(slide,record:false,limbAudit:probe)
                        probe.validateArm(side:1,maxWristStep:90,maxForearmAngle:30)
                        moved.validateWindow(probe.window,["left_wrist"],under:140,maxVelocityError:1800)
                        precondition(moved.detached==0)
                    }
                case 1367111277,4168267070:
                    // Cropping both hips used to straighten the torso
                    // and displace the first returning ankle by over 1 m.
                    guard holding==nil else {break}
                    audit.validateBend(profile:true)
                    let leg=["left_hip","left_knee","left_ankle"]
                    if seed==4168267070 {
                        result.validateWindow(1271...1274,leg,under:330,maxVelocityError:4000)
                        if test.phoneLead==0.017 {result.validateWindow(1269...1270,leg,under:220)}
                    } else {
                        // At some phases the profile returns one tick later.
                        result.validateWindow(1272...1274,leg,under:420,maxVelocityError:4000)
                        if test.phoneLead==0.009 {
                            result.validateWindow(1271...1271,leg,under:360)
                            var rise=test
                            rise.riseFromLunge=true
                            let control=LimbAudit(window:1260...1281)
                            let standing=replay(rise,record:false,limbAudit:control)
                            precondition(standing.fit && standing.linked && standing.detached==0)
                            control.validateBend(profile:false)
                        }
                    }
                case 4050290423,3630361793:
                    // A hip returns with an ankle but no knee. Both depth
                    // branches can give the correct frontal ankle pixel.
                    audit.validate(side:1,thighUnder:55,shinUnder:55,maxAnkleStep:50)
                    result.validateWindow(audit.window,["left_ankle","left_knee"],under:360,maxVelocityError:2500)
                    if seed==4050290423 {
                        if standard {
                            result.validateWindow(1328...1328,["left_ankle","left_knee"],under:240)
                        }
                        // Earlier, a foreshortened shin reappears with
                        // no frontal hip and no usable second projection.
                        result.validateWindow(1270...1314,["right_knee","right_ankle"],under:480,maxVelocityError:4800)
                    }
                case 2317029 where test.label=="mac-center-phone-sensor26-l-field":
                    // On descent the profile loses the elbow, then the wrist.
                    // Rejected stereo used to block even the single-view
                    // reach check. The right wrist went nearly a metre astray.
                    audit.validateArm(side:0,maxWristStep:180,maxForearmAngle:30,maxUpperAngle:40,
                                      bounds:(210,75))
                    result.validateWindow(audit.window,["right_elbow","right_wrist"],under:210,
                                          maxVelocityError:4500)
                    if only==nil {
                        let identity=identityTrial(243553499)
                        let loss=LimbAudit(window:identityWindow,region:.arms)
                        checkIdentity(replay(identity,record:false,limbAudit:loss),loss,phoneFPS:identity.phoneFPS)
                        for name in axialNames {
                            var reach=axialTrial(5197247,name)
                            for lead in reach.wristSwap==nil ? axialLeads:[reach.phoneLead] {
                                reach.phoneLead=lead
                                let probe=LimbAudit(window:axialWindow,region:.arms)
                                checkAxial(reach,replay(reach,record:false,limbAudit:probe),probe)
                            }
                        }
                        var sleeve=sleeveTrial(43984107)
                        var still=sleeveTrial(43984107,hold:true)
                        for lead in sleeveLeads {
                            sleeve.phoneLead=lead
                            let probe=LimbAudit(window:sleeveWindow,region:.arms)
                            let descent=replay(sleeve,record:false,limbAudit:probe)
                            checkSleeve(descent,probe)
                            still.phoneLead=lead
                            let steady=LimbAudit(window:sleeveHoldWindow,region:.arms)
                            checkSleeveHold(replay(still,record:false,limbAudit:steady),steady)
                        }
                        var held=sleeveTrial(2155522564)
                        held.phoneFPS=15
                        held.phoneLead=0.005
                        let heldAudit=LimbAudit(window:sleeveWindow,region:.arms)
                        checkHeldReach(replay(held,record:false,limbAudit:heldAudit),heldAudit)
                        for trial in wristRayTrials {
                            var variant=matrix(seed:seed,noiseOverride:trial.noise)[i]
                            precondition(variant.label==test.label)
                            variant.phoneFPS=trial.hz
                            variant.phoneLead=trial.lead
                            let probe=LimbAudit(window:wristRayWindow,region:.arms)
                            let descent=replay(variant,record:false,limbAudit:probe)
                            checkWristRays(descent,probe,hz:trial.hz)
                        }
                        var staggered=test
                        staggered.phoneFPS=20
                        for lead:Float in [0.008,0.009] {
                            staggered.phoneLead=lead
                            let probe=LimbAudit(window:audit.window,region:.arms)
                            let descent=replay(staggered,record:false,limbAudit:probe)
                            checkStaggeredDescent(descent,probe,lead:lead)
                        }
                        // Draw a second noise stream independently, leaving
                        // the 138 standard trial seeds and summaries intact.
                        var profile=matrix(seed:seed,noiseOverride:913181172)[i]
                        precondition(profile.label==test.label)
                        profile.phoneFPS=20
                        for lead:Float in [0.007,0.008] {
                            profile.phoneLead=lead
                            let probe=LimbAudit(window:profileWindow,region:.arms)
                            let descent=replay(profile,record:false,limbAudit:probe)
                            checkProfileDescent(descent,probe,lead:lead)
                        }
                    }
                case 2317029:
                    // In lunge, losing both frontal hips used to unwind
                    // the hinge. In Low Cobra the far ankle then returned
                    // on the wrong end of its ray, even with a good pixel fit.
                    result.validateWindow(1218...1236,["left_ankle"],under:550,maxVelocityError:7200)
                    if standard {
                        audit.validate(side:1,thighUnder:45,shinUnder:35,maxAnkleStep:65)
                        result.validateWindow(audit.window,["left_ankle"],under:250,maxVelocityError:2200)
                    }
                case 211266:
                    // Downward dog. The hidden shin used to follow pelvis
                    // pitch through a gap after knee and ankle split views.
                    if standard {
                        audit.validate(side:1,thighUnder:12,shinUnder:15,maxAnkleStep:35)
                        result.validateWindow(1550...1577,["left_ankle"],under:150,maxVelocityError:3000)
                        result.validateWindow(audit.window,["left_ankle"],under:85,maxVelocityError:1200)
                    }
                case 213719:
                    // A measured wrist just beyond full extension used to
                    // leave the elbow backwards, especially at a 22 ms lead.
                    if standard || test.phoneLead==0.022 {audit.validateArm(side:1,maxWristStep:185)}
                    result.validateWindow(audit.window,["left_wrist"],under:230,maxVelocityError:4200)
                case 216513:
                    // During Low Cobra a wrist can return before its
                    // elbow. Check the jump between exposures as well
                    // as the elbow branch several frames later.
                    if standard {
                        audit.validateArm(side:0,maxWristStep:225)
                        result.validateWindow(audit.window,["right_elbow"],under:110)
                        if noise=="671503" {
                            result.validateWindow(audit.window,["right_wrist"],under:350,maxVelocityError:7000)
                            result.validateWindow(572...580,["right_wrist"],under:120)
                            result.validateWindow(1297...1344,["right_ankle"],under:560,maxVelocityError:8000)
                        } else {
                            result.validateWindow(audit.window,["right_wrist"],under:180,maxVelocityError:4000)
                        }
                    }
                case 23:
                    // A foreshortened pelvic line used to throw a planted
                    // foot sideways when the Mac recovered both hips.
                    audit.validate(side:1,thighUnder:20,shinUnder:35,maxAnkleStep:100)
                    result.validateWindow(audit.window,["left_ankle"],under:230,maxVelocityError:3200)
                case 21:
                    // Check both the depth error and the correction back
                    // to a visible leg, including intermediate phone ticks.
                    audit.validate(side:1,thighUnder:65,shinUnder:50,maxMissingThigh:standard ? 0:2,
                                   maxMissingShin:standard ? 0:2,maxAnkleStep:200)
                    if standard {
                        result.validateWindow(audit.window,["left_ankle"],under:360,maxVelocityError:6000)
                    }
                case 20261217:
                    // The Mac sees a descending leg while its torso anchor
                    // is held. Even before the shin returns, the thigh
                    // should never point into the opposite hemisphere.
                    audit.validate(side:1,thighUnder:90,shinUnder:90,maxMissingThigh:standard ? 0:2,
                                   maxMissingShin:standard ? 60:62,maxAnkleStep:120)
                    if standard {
                        precondition(result.worst.mm<800)
                        result.validateWindow(508...526,["left_ankle"],under:650,maxVelocityError:3200)
                    }
                case 218901:
                    // The only camera with a torso loses the hips for
                    // one tick. Require direction through the gap and
                    // world position as soon as both cameras return.
                    audit.validateHandoff()
                    result.validateWindow(1273...1278,["right_hip"],under:180)
                    result.validateWindow(1273...1278,["right_ankle"],under:750,maxVelocityError:5000)
                case 211258:
                    // A returning eye used to move the whole torso while
                    // the shoulders were stationary in the Mac image.
                    audit.validateAnchors(mac:(step:40,plane:50),phone:(step:65,plane:90))
                case 533015488:
                    // Arms overhead, both shoulders lost. The outline
                    // must not pull the held chest up to the face before
                    // the handoff to a face-only projection.
                    audit.validateAnchors(mac:(step:80,plane:80),phone:(step:100,plane:100))
                case 214137:
                    // During chair, the two shin depths used to tie on
                    // travel cost. A planted ankle jumped almost 0.5 m.
                    audit.validate(side:0,thighUnder:25,shinUnder:35,maxAnkleStep:175)
                    result.validateWindow(audit.window,["right_ankle"],under:250,maxVelocityError:5000)
                case 172313:
                    // One camera supplies the returning shin, while
                    // the shared knee has retained a different depth.
                    audit.validate(side:1,thighUnder:80,shinUnder:70,maxMissingShin:1,maxAnkleStep:135)
                    if standard {
                        result.validateWindow(audit.window,["left_ankle"],under:560,maxVelocityError:3200)
                    }
                default:preconditionFailure("Missing audit for \(test.label)")
                }
            }
            // A better camera fit exposed two depth jumps. Keep both
            // joints present and check their corrections in both cameras.
            if seed==233009158,noise=="391810",test.label=="mac-1080-phone-crop-r-field",
               test.phoneLead==0.001 {
                result.validateWindow(1406...1412,["right_wrist"],under:300,maxVelocityError:6500)
            }
            if seed==213719,noise=="11138097",test.label=="mac-1080-phone-main24-r-field",
               test.phoneLead==0.017 {
                result.validateWindow(1053...1097,["left_wrist"],under:320)
            }
            if test.phoneLead==base.phoneLead {
                // A lost profile used to straighten the chest before the
                // knee came back. Check the opposite branch in lunge too.
                switch (seed,noise,test.label) {
                // In Cat both wrists stay visible but only the Mac sees
                // the right elbow. Two competing wrist depths used to
                // alternate every frame while the hand barely moved.
                case (216513,"671503","mac-720-phone-crop-l-stress"):
                    result.validateWindow(638...658,["right_wrist"],under:100,maxVelocityError:1000)
                // A weakly supported alternate depth can strand the
                // wrist behind the body for a whole hold. Keep both
                // Downward Dog transitions and the quieter Cobra hold.
                case (57219831,"52731892","mac-1080-phone-main26-r-field"):
                    result.validateWindow(1551...1571,["left_wrist"],under:180,maxVelocityError:1000)
                case (218306,"482671","mac-1080-phone-sensor-r-field"):
                    result.validateWindow(789...809,["left_wrist"],under:310,maxVelocityError:1500)
                case (213719,"881609","mac-1080-phone-sensor26-r-stress"):
                    result.validateWindow(552...572,["left_wrist"],under:90,maxVelocityError:750)
                // Losing the far shoulder during Chair must not throw
                // away the remaining arm's perspective or reverse its depth.
                case (211266,"712483","mac-center-phone-sensor26-l-stress"):
                    result.validateWindow(976...1002,["left_elbow"],under:90,maxVelocityError:2000)
                    result.validateWindow(976...1002,["left_wrist"],under:175,maxVelocityError:5000)
                    result.validateWindow(979...980,["left_wrist"],under:165,maxVelocityError:3000)
                case (217912,"984251","mac-1080-phone-main26-l-stress"):
                    result.validateWindow(976...1002,["left_elbow"],under:100,maxVelocityError:1400)
                    // Both cameras lose the wrist. Check the last visible
                    // reach, the short inferred tail and the first return.
                    result.validateWindow(976...991,["left_wrist"],under:180,maxVelocityError:1800)
                    result.validateWindow(1072...1081,["left_wrist"],under:275,maxVelocityError:2100)
                // A stale pair check can strand the wrist on the wrong
                // side of the body during Half Lift. Test both phone sides,
                // including the far arm with a noisy calibration.
                case (216513,"671503","mac-1080-phone-sensor-l-field"),
                     (216513,"671503","mac-1080-phone-sensor-l-stress"):
                    result.validateWindow(342...360,["right_wrist"],under:150,maxVelocityError:3400)
                case (217356,"851287","mac-center-phone-sensor26-r-stress"):
                    result.validateWindow(342...360,["left_wrist"],under:220,maxVelocityError:3000)
                // Each cycle the near crop brings one ankle back without
                // a knee. A hip-depth guess put the leg through the torso.
                case (217356,"851287","mac-center-phone-crop-r-stress"),
                     (217356,"851287","mac-center-phone-crop-r-field"):
                    for window in [557...585,1325...1353] {
                        result.validateWindow(window,["left_knee","left_ankle"],under:410,maxVelocityError:1600)
                    }
                // One view of the elbow and two noisy wrist rays during
                // extension. Include the correction after losing a wrist.
                case (217019,nil,"mac-1080-phone-ultra13-r-stress"):
                    result.validateWindow(336...356,["left_wrist"],under:210,maxVelocityError:2400)
                case (217019,nil,"mac-center-phone-main26-r-stress"):
                    result.validateWindow(336...356,["left_wrist"],under:230,maxVelocityError:2400)
                // An elbow crossing the phone's depth plane just before
                // the Mac loses it left the wrist on the wrong side.
                case (211266,"712483","mac-1080-phone-sensor26-l-stress"):
                    result.validateWindow(982...1041,["right_elbow"],under:190,maxVelocityError:3500)
                    result.validateWindow(982...1041,["right_wrist"],under:320,maxVelocityError:5000)
                    result.validateWindow(1028...1041,["right_wrist"],under:220,maxVelocityError:900)
                case (211266,"712483","mac-1080-phone-main26-r-stress"):
                    result.validateWindow(1560...1586,["left_wrist"],under:110,maxVelocityError:1200)
                // Lowering a straight arm crosses a depth ambiguity.
                // Overweighting the previous elbow here sent the returning
                // wrist a metre behind its target on the way to Mountain.
                case (213719,"881609","mac-1080-phone-main24-r-stress"):
                    result.validateWindow(1056...1088,["left_wrist"],under:300,maxVelocityError:4500)
                case (213719,"881609","mac-1080-phone-main24-r-field"):
                    result.validateWindow(1056...1088,["left_wrist"],under:240,maxVelocityError:4700)
                case (218306,"482671","mac-1080-phone-crop-r-field"):
                    // With one visible elbow a small disagreement in
                    // wrist height used to alternate between two depths.
                    result.validateWindow(327...338,["left_wrist"],under:75,maxVelocityError:1500)
                    result.validateWindow(1824...1850,["left_wrist"],under:180,maxVelocityError:3600)
                // Partial profile arms during the two transitions between
                // half lift and chair. Test the complete exchange of depth,
                // including the return, in both reconstructions.
                case (213719,"881609","mac-center-phone-main24-r-field"):
                    result.validateWindow(1734...1754,["left_wrist"],under:550,maxVelocityError:5200)
                    result.validateWindow(1745...1747,["left_wrist"],under:400)
                case (217019,nil,"mac-720-phone-sensor26-r-field"):
                    result.validateWindow(324...355,["left_wrist"],under:220,maxVelocityError:5500)
                // Both legs stay planted during the rise. A depth reversal
                // once moved the far ankle 351 mm within one tick.
                case (211266,"712483","mac-1080-phone-sensor26-r-stress"):
                    result.validateWindow(978...1080,["left_knee","left_ankle"],under:320,maxVelocityError:5000)
                // Ankle reappears before either camera sees the knee.
                case (211258,"639205","mac-1080-phone-main24-r-stress"):
                    result.validateWindow(1590...1608,["left_ankle"],under:550,maxVelocityError:5000)
                    result.validateWindow(1598...1598,["left_ankle"],under:360)
                case (211258,"639205","mac-center-phone-ultra13-r-stress"):
                    result.validateWindow(14...20,["right_ankle"],under:340,maxVelocityError:4500)
                case (219203,"394529","mac-720-phone-crop-r-stress"):
                    result.validateWindow(579...596,["right_knee"],under:225,maxVelocityError:4500)
                    result.validateWindow(1252...1260,["right_knee"],under:150,maxVelocityError:2500)
                case (217019,nil,"mac-1080-phone-crop-r-field"):
                    result.validateWindow(588...606,["left_knee"],under:300,maxVelocityError:1000)
                case (3121709,nil,"mac-1080-phone-sensor26-r-field"):
                    result.validateProfileAxes()
                case (3121709,nil,"mac-1080-phone-crop-r-field"):
                    // With neither hip in the profile scan, a steady camera
                    // offset used to spoil every frame, even at rest.
                    result.validateProfileAxes()
                    precondition(result.stillTorsoFrames>0 && result.stillTorsoFrames<result.frames)
                    let moving=result.frames-result.stillTorsoFrames
                    precondition(10*result.stillTorsoHits>=9*result.stillTorsoFrames &&
                                 10*(result.torsoHits-result.stillTorsoHits)>=9*moving,
                                 "Lost simultaneous torso placement during a hold or transition")
                case (3121709,nil,"mac-720-phone-sensor-l-stress"):
                    // Downward dog to lunge. The hip previously fell
                    // below the shoulders and the foot snapped back.
                    result.validateWindow(800...813,["right_ankle"],under:300,maxVelocityError:3000)
                    result.validateWindow(824...838,["right_ankle"],under:225,maxVelocityError:4000)
                    result.validateWindow(582...596,["right_knee"],under:350,maxVelocityError:3000)
                case (172313,nil,"mac-center-phone-sensor-l-stress"):
                    result.validateWindow(582...596,["right_knee"],under:300,maxVelocityError:4500)
                default:break
                }
            }
            guard matchedNoise || test.noise==0 else {continue}
            if test.phoneLead==base.phoneLead {
                // A prior on shin swing can delay the correction until
                // both links rotate at once. Check the entire planted
                // interval, including the two exposures after the jump.
                if seed==2572026 && test.label=="mac-center-phone-sensor-l-field" {
                    result.validateWindow(292...322,["right_ankle"],under:350,maxVelocityError:6500)
                }
                if seed==172313 && test.label=="mac-center-phone-sensor-l-stress" {
                    result.validateWindow(1780...1812,["right_ankle"],under:425,maxVelocityError:8500)
                }
                // Even one missing shoulder must not revert a deep fold to
                // the shoulder-plane scale while the profile still sees it.
                if seed==20261218 && test.label=="mac-1080-phone-sensor-r-field" {
                    result.validateWindow(920...934,["right_ankle"],under:275,maxVelocityError:5000)
                }
                // Recover a stationary foot without snapping both links
                // into place or leaving the old depth stuck for the hold.
                if seed==23 && test.label=="mac-1080-phone-sensor-r-stress" {
                    result.validateWindow(408...434,["left_ankle"],under:650,maxVelocityError:10000)
                    result.validateWindow(418...432,["left_ankle"],under:180)
                }
                // Both ankle rays returned before either knee. A rejected
                // local shin used to cost over a meter of depth.
                if seed==217019 && test.label=="mac-center-phone-sensor-r-stress" {
                    result.validateWindow(1558...1563,["left_ankle"],under:325,maxVelocityError:7000)
                }
            }
            // The first two oblique dropouts lost the forward pitch.
            // In the moving crop a knee reversed depth as the ankle
            // disappeared. Exercise both scan protocols for that trajectory.
            let movingCrop=seed==23 && (test.label=="mac-center-phone-main26-l-stress" ||
                                        test.label=="mac-center-phone-main26-l-field")
            if (seed==21 && test.label=="mac-720-phone-main24-l-field") ||
               (seed==22 && test.label=="mac-center-phone-ultra13-r-stress") || movingCrop {
                precondition(result.anchors>result.frames*9/10 && result.missingPairs<result.frames*2,
                             "Lost oblique pose in \(test.label)")
                result.validateBend(test.label)
                precondition(result.worst.mm<1000,"Lost forward bend in \(test.label)")
                if movingCrop {result.validateKnees(test.label)}
            }
            if seed==20261218 && test.label=="mac-1080-phone-sensor26-r-stress" {
                // The Mac recovered an ankle before either camera saw
                // the knee. A reversed depth survived the next 40 frames.
                result.validateWindow(542...585,["left_knee"],under:350)
                result.validateWindow(542...585,["left_ankle"],under:500)
            }
            if seed==20261218 && test.label=="mac-1080-phone-sensor26-r-field" {
                // In low cobra, a foreshortened profile turned upright
                // and the right ankle reversed in depth, then vanished.
                result.validateWindow(1325...1331,["right_hip","right_ankle"],under:475)
                result.validateProfileRecovery()
                if test.phoneLead==base.phoneLead {
                    precondition(result.worst.mm<1100,"Lost profile depth outside low cobra")
                }
            }
            if seed==22 && test.label=="mac-720-phone-sensor-l-field" {
                // Check the entire planted hold. A single-frame veto
                // could defer the ankle jump to the next phone exposure.
                result.validateWindow(349...370,["right_ankle"],under:325,
                                      maxVelocityError:test.phoneLead==base.phoneLead ? 1000:4000)
            }
            if seed==23 && test.label=="mac-720-phone-crop-r-field" && test.phoneLead==base.phoneLead {
                // The ankle was below the hip but the thigh was folded.
                // Vetoing its first correction moved the full jump to 887.
                result.validateWindow(885...889,["left_ankle"],under:450,maxVelocityError:7000)
            }
            if seed==23 && test.label=="mac-720-phone-ultra13-r-stress" && test.phoneLead==base.phoneLead {
                // The profile still saw the ankle in plank. Discarding
                // the front knee sent the foot 264 mm sideways and back.
                result.validateWindow(507...511,["right_ankle"],under:300,maxVelocityError:3000)
            }
            if seed==214137 && test.label=="mac-720-phone-crop-r-field" {
                // A noisy final width sample used to turn the chest
                // upright in a deep hold and send both knees backwards.
                result.validateWindow(582...591,["left_knee","right_knee"],under:350)
            }
            // The phone update between two Mac ticks retired a held leg
            // just 8 ms before the ankle reappeared. Demand position and
            // continuity on both sides of each return, in both lenses.
            if seed==23 && test.label=="mac-720-phone-sensor26-l-stress" {
                let leg=["right_knee","right_ankle"]
                result.validateWindow(817...819,leg,under:350,maxVelocityError:1200)
                result.validateWindow(1585...1587,leg,under:350,maxVelocityError:2500)
                result.validateWindow(817...823,leg,under:400)
                result.validateWindow(1585...1591,leg,under:400)
            }
            if seed==23 && test.label=="mac-1080-phone-sensor26-l-stress" {
                result.validateWindow(1585...1587,["right_knee","right_ankle"],under:500,maxVelocityError:2500)
                result.validateWindow(1585...1591,["right_ankle"],under:150)
                result.validateWindow(1585...1591,["right_knee"],under:500)
            }
            if seed==20261217 && test.label=="mac-720-phone-crop-l-field" {
                // Low cobra to tabletop. Both knees must recover as the
                // profile returns. The later lunge used to invert the shin.
                result.validateWindow(582...620,["right_knee","left_knee"],under:450)
                result.validateWindow(1315...1315,["right_ankle"],under:350)
                precondition(result.worst.mm<900,"Lost depth during profile crop")
            }
            if seed==21 && test.label=="mac-1080-phone-crop-r-field" {
                // An earlier elbow reversal erased the wrist for 32 frames
                // once the Mac and phone each saw just half the arm.
                result.validateWindow(749...780,["left_wrist"],under:100)
            }
            if seed==21 && test.label=="mac-1080-phone-ultra13-r-stress" {
                // A triangulated wrist past full extension used to reverse
                // the elbow for the following lunge and plank.
                result.validateWindow(433...521,["left_elbow"],under:100)
            }
            if seed==23 && (test.label=="mac-720-phone-sensor26-r-stress" ||
                            test.label=="mac-720-phone-main24-r-field") {
                // A stale wrist or a short observed forearm must not
                // reverse the elbow on either pass through forward fold.
                result.validateWindow(868...897,["left_elbow"],under:120)
                result.validateWindow(1650...1678,["left_elbow"],under:120)
            }
        }
    }
}
