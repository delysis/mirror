import CoreVideo
import simd

/// The far leg disappears behind the near leg in profile. Either foot
/// can step forward or back while its partner stays on the same spot.
func checkLegOcclusion() {
    var image:CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,nil,&image)==0)
    for delay in [false,true] {
        var worst=V4.zero,dropped=V4.zero
        for far in 0...1 {
            for swing in 0...1 {
                for step:Float in [-220,220] {
                    for height:Float in [770,805] {
                        let trial=OccludedStep(far:far,swing:swing,travel:step,height:height)
                        // A missed detection or a low confidence duplicate
                        // on either side of each confidence threshold.
                        for confidence:Double in [0,0.24,0.25,0.49,0.50] {
                            let peak=trial.run(image!,delay:delay,duplicate:confidence)
                            let limits=V4(65,70,75,5)
                            precondition((peak-limits).max()<0,
                                         "Profile step: far \(far), swing \(swing), travel \(step), height \(height), duplicate \(confidence), delayed \(delay): \(peak)")
                            worst=simd_max(worst,peak)
                        }
                        // Drop the far joints during swing or after landing.
                        // The other leg's ray is then actively misleading.
                        for angle:Float in [72,108] {
                            for gap:ClosedRange<Float> in [22...36,40...50] {
                                let test=OccludedStep(far:far,swing:swing,travel:step,height:height,angle:angle,gap:gap)
                                let peak=test.run(image!,delay:delay,duplicate:0)
                                precondition((peak-V4(95,95,100,65)).max()<0,
                                             "Profile gap: far \(far), swing \(swing), travel \(step), height \(height), angle \(angle), gap \(gap), delayed \(delay): \(peak)")
                                dropped=simd_max(dropped,peak)
                            }
                        }
                    }
                }
            }
        }
        print("Leg overlap • phone Hz",delay ? 15:30,"planted, 200 ms slide, swing and landing mm",worst,"with gaps",dropped)
    }
}

private struct OccludedStep {
    typealias P=CameraPoint
    let far,swing:Int
    let travel,height:Float
    var angle:Float=90,gap:ClosedRange<Float>?=nil
    private let hips=[P(-87,-80,811),P(87,-80,811)],knees=[P(-73,-82,374),P(73,-82,374)]
    private let center=V2(640,360),focal:Float=910,range:Float=3700
    private var offset:Float {(far==0 ? -1:1)*angle*(Float.pi/180)}

    // At 30 ticks/s, move the pelvis halfway as far as the moving
    // ankle over 700 ms. Pause for 400 ms, then retrace the step.
    private func stride(_ t:Float)->Float {
        let u=clipped(min(t-18,72-t)/21,0,1)
        return 0.5-0.5*cos(u*Float.pi)
    }

    private func foot(_ i:Int,_ t:Float)->P {
        let phase:Float=i==swing ? stride(t):0
        return P(hips[i].x,height+504-780-48*sin(phase*Float.pi),travel*phase)
    }

    private func view(_ image:CVPixelBuffer,_ phone:Bool,_ t:Float,_ duplicate:Double)->(Rig,PoseFrame) {
        let yaw=phone ? offset:0,r=simd_quatf(angle:-yaw,axis:P(0,1,0))
        let chest=P(0,-780,0.5*travel*stride(t))
        let k=focal/(range+r.act(chest).z)
        func pixel(_ p:P)->V2 {
            let v=r.act(p)
            return center+V2(v.x,v.y)*(focal/(range+v.z))
        }
        var joints=[String:Landmark]()
        func mark(_ key:String,_ xy:V2,_ q:Double=0.95) {
            let uv=xy/(2*center)
            precondition(uv.min()>0 && uv.max()<1)
            joints[key]=Landmark(x:Double(uv.x),y:Double(uv.y),confidence:q)
        }
        // Solve the sagittal knee directly from the known link lengths.
        // Only the projected, perturbed measurements enter the tracker.
        func knee(_ i:Int)->P {
            let hip=chest+P(hips[i].x,504,0),v=foot(i,t)-hip
            let a=simd_distance(hips[i],knees[i]),b=simd_distance(knees[i],EndAtlas.ankle[i])
            let d=simd_length(v),along=(a*a-b*b+d*d)/(2*d)
            return hip+(v*along+P(0,v.z,-v.y)*sqrt(a*a-along*along))/d
        }
        let ankles=[pixel(foot(0,t)),pixel(foot(1,t))]
        let bends=[pixel(knee(0)),pixel(knee(1))]
        for i in 0...1 {
            let name=i==0 ? "right_":"left_"
            mark(name+"shoulder",pixel(chest+P(i==0 ? -160:160,0,0)))
            mark(name+"hip",pixel(chest+P(hips[i].x,504,0)))
            for (part,p) in [("knee",bends),("ankle",ankles)] {
                // Start with a short, clean stereo hold. Afterward a new
                // side ray becomes available when the legs separate.
                let hidden=simd_distance(p[0],p[1])<65*k || gap?.contains(t)==true
                if phone && t>=0 && i==far && hidden {
                    if duplicate>0 {mark(name+part,p[1-i],duplicate)}
                } else {
                    let jitter:Float=phone || t<0 ? 0:1.4*sin(t*(part=="knee" ? 1.36:0.84))
                    mark(name+part,p[i]+V2(0,jitter))
                }
            }
        }
        // Isolate limb recovery with an exact, moving torso in each view.
        let basis=r*Bone.rotation(0,0,0)
        let uv=pixel(chest),anchor=P(uv.x,uv.y,0)
        var rig=Rig(scale:k)
        rig.transforms[0]=Bone.basis(basis,P(repeating:k),pivot:P(0,-77,1315),target:anchor,scale:k)
        rig.transforms[130]=Bone.basis(basis,P(repeating:k),pivot:P(0,-80,811),target:anchor+P(0,504*k,0),scale:k)
        let map=PoseMap(frameSize:2*center,joints:joints)
        for i in 0...1 {rig.leg(map,i,i==0 ? -1:1,yaw)}
        let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:2*center)!
        return (rig,PoseFrame(pixelBuffer:image,time:Double(t+7)/30,personCount:1,joints:joints,optics:optics))
    }

    func run(_ image:CVPixelBuffer,delay:Bool,duplicate:Double)->V4 {
        var peak=V4.zero,previous:SharedBody?
        var history=[[P]](repeating:[],count:4)
        for tick in -6...84 {
            // Score both displays against the newest exposure, including
            // frames with the previous 15 Hz sample from the phone.
            let t=Float(tick),sideTime=delay ? 2*floor(t/2)-0.008*30:t
            let (a,front)=view(image,false,t,duplicate)
            let (b,side)=view(image,true,sideTime,duplicate)
            let missing=gap?.contains(sideTime)==true
            if tick==6 || tick==39 || tick==45 || tick==52 || missing {
                // Require both the intended loss and a genuine reappearance.
                let key=far==0 ? "right_ankle":"left_ankle"
                precondition((side.joints[key]?.confidence ?? 0)==(tick==6 || missing ? duplicate:0.95))
            }
            let body=SharedBody(a,b,front:front,other:side,macSource:.measured,phoneSource:.measured,offset:offset,
                                head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:previous)!
            previous=body
            for v in 0...1 {
                let rig=body.view(phone:v==1),links=rig.transforms,k=rig.scale
                let undo=simd_quatf(angle:v==1 ? offset:0,axis:P(0,1,0))
                for i in 0...1 {
                    let thigh=links[16+i],shin=links[18+i]
                    precondition(thigh.active && shin.active,"Missing leg during profile overlap")
                    precondition(simd_distance(links[130].camera(hips[i],k),thigh.camera(hips[i],k))<0.005)
                    precondition(simd_distance(thigh.camera(knees[i],k),shin.camera(knees[i],k))<0.005)
                    let p=shin.camera(EndAtlas.ankle[i],k)
                    // The affine rig stores depth relative to the shoulder
                    // plane. Undo that camera's pose before scoring in mm.
                    let ankle=undo.act((p-P(center.x,center.y,0))/k+P(0,0,focal/k-range))
                    let error=simd_distance(ankle,foot(i,t))
                    precondition(error.isFinite)
                    let j=2*v+i
                    if i != swing || tick<=18 || tick>=72 {
                        peak.x=max(peak.x,error)
                        for old in history[j].suffix(6) {peak.y=max(peak.y,simd_distance(ankle,old))}
                        history[j].append(ankle)
                    } else {
                        history[j].removeAll(keepingCapacity:true)
                        peak.z=max(peak.z,error)
                        if (42...48).contains(tick) {peak.w=max(peak.w,error)}
                    }
                }
            }
        }
        return peak
    }
}
