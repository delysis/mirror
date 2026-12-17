import Foundation
import simd
import CoreImage

/// Independent projection from a synthetic head. Perturb the optical anchors,
/// the detector's initial angles and the jaw slide relative to the solver.
@main enum CraniumChecks {
    static var n=0
    static func check(_ ok:Bool,_ label:String) {
        precondition(ok,label)
        n+=1
    }
    static func run() {
        var jawError=[Float](),upperError=[Float](),oldError=[Float]()
        var sampled=0
        for yaw:Float in [-1.12,-0.78,-0.38,0,0.38,0.78,1.12] {
            for pitch:Float in [-0.32,0.03,0.26] {
                for roll:Float in [-0.29,0.21] {
                    for scale:Float in [0.79,2.6] {
                        let across=V2(cos(roll),sin(roll)),down=perpendicular(across)
                        let eye=V2(760,501)
                        func at(_ x:Float,_ y:Float,_ z:Float)->V2 {
                            let axial=y*cos(pitch)-z*sin(pitch)
                            let vertical=y*sin(pitch)+z*cos(pitch)
                            let horizontal=x*cos(yaw)-axial*sin(yaw)
                            return eye+(across*horizontal-down*vertical)*scale
                        }
                        let p=Projection(origin:eye+V2(0,207)*scale,right:V2(scale,0),down:V2(0,scale))
                        var oldUpper:V2?, oldDelta:Float = -1
                        for t:Float in [0,0.13,0.28,0.42,0.54] {
                            let depth=12.0*pow(t/0.54,1.32)
                            let lower=5.1*t/0.54
                            func moved(_ y:Float,_ z:Float)->V2 {
                                let d=V2(y-65.96,z+17.12)
                                let u=cos(t)*d.x-sin(t)*d.y
                                let v=sin(t)*d.x+cos(t)*d.y
                                return at(0,u+65.96-depth,v-17.12-lower)
                            }
                            let jaw=moved(-8.84,-94.74),incisor=moved(-17.84,-64.74)
                            let gape=84*sin(t)-47.62*(1-cos(t))+lower
                            let anchors=FaceAnchors(root:at(0,-16,4),nose:at(0,-38,-32),
                                upperLip:at(0,-27,-59),lowerLip:moved(-24,-62),
                                leftTemple:at(71,46,0),rightTemple:at(-71,46,0))
                            let face=FaceFit(leftEye:at(30.42,0,0),rightEye:at(-30.42,0,0),chin:moved(-17,-102),
                                             yaw:yaw+0.056,pitch:pitch-0.043,gape:gape,anchors:anchors)
                            let box=HeadBox(center:eye+down*37*scale,size:V2(repeating:154*scale),yaw:face.yaw,pitch:face.pitch)
                            var map=PoseMap(frameSize:V2(1600,1300),joints:[:],face:face,head:box)
                            let rig=Rig(p,map:map,trim:Trim(),plate:.whole)
                            let bone=rig.transforms[1],mandible=rig.transforms[25]
                            let upper=bone.point(-0.66,1453,y:-179)
                            let tip=mandible.point(-0.66,1453,y:-179)
                            let chin=mandible.point(-0.66,1423,y:-170)
                            if let oldUpper {
                                check(simd_distance(oldUpper,upper)/scale<4,"Upper jaw drift during opening")
                            } else {oldUpper=upper}
                            let delta=simd_distance(upper,tip)/scale
                            check(delta>oldDelta,"Inverted mandibular travel")
                            oldDelta=delta
                            let dx=SIMD3<Float>(bone.dx.x/scale,bone.dx.y/scale,bone.depth.x)
                            let dy=SIMD3<Float>(bone.dy.x/scale,bone.dy.y/scale,bone.depth.y)
                            let dz=SIMD3<Float>(bone.dz.x/scale,bone.dz.y/scale,bone.depth.z)
                            check(abs(dot(dx,dy))+abs(dot(dx,dz))+abs(dot(dy,dz))<0.001,"Skull shearing")
                            check(simd_distance(bone.point(-0.66,1517.74,y:-161.16),eye)<scale*3,"Orbit center")
                            sampled+=1
                            if t>0.4 && abs(yaw)>0.58 {
                                jawError.append(simd_distance(chin,jaw)/scale)
                                upperError.append(simd_distance(incisor,tip)/scale)
                                map.face?.anchors=nil
                                let simple=Rig(p,map:map,trim:Trim(),plate:.whole)
                                oldError.append(simd_distance(simple.transforms[25].point(-0.66,1423,y:-170),jaw)/scale)
                            }
                        }
                    }
                }
            }
        }
        func mean(_ a:[Float])->Float {a.reduce(0,+)/Float(a.count)}
        print(sampled,"oriented head and jaw poses, projected jaw errors",mean(oldError),mean(jawError),"incisor",mean(upperError),"max",jawError.max()!)
        check(mean(jawError)<6 && mean(jawError)*2<mean(oldError),"Open jaw registration")
        check(mean(upperError)<6,"Lower incisor registration")
    }
    static func croppedHead() {
        // The eyes are just inside the frame. The face detector reports a
        // coherent but half-sized face; no crown sample exists in the mask.
        let size=V2(1000,720),eye=V2(486,22),span:Float=540
        let s=span/320
        let q=Projection(origin:eye+V2(0,350),right:V2(s,0),down:V2(0,s))
        var matte:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,500,360,kCVPixelFormatType_OneComponent8,nil,&matte)==0)
        let b=matte!
        CVPixelBufferLockBaseAddress(b,[])
        let ptr=CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt8.self)
        for y in 0..<360 {
            let half=y<72 ? 75:y<137 ? 45:162
            for x in 0..<500 {ptr[y*CVPixelBufferGetBytesPerRow(b)+x]=abs(x-243)<half ? 255:0}
        }
        CVPixelBufferUnlockBaseAddress(b,[])
        func make(_ yaw:Float,_ k:Float,_ mask:Silhouette?,torso:Float=1)->Rig {
            let line=V2(30.42*cos(yaw)*k,0)
            func point(_ x:Float,_ y:Float,_ z:Float)->V2 {
                eye+V2(x*cos(yaw)-y*sin(yaw),-z)*k
            }
            let anchors=FaceAnchors(root:point(0,-15,4),nose:point(0,-39,-30),
                upperLip:point(0,-27,-61),lowerLip:point(0,-25,-62),
                leftTemple:point(69,48,-1),rightTemple:point(-69,48,-1))
            let face=FaceFit(leftEye:eye+line,rightEye:eye-line,chin:point(0,-16,-102),
                             yaw:yaw,pitch:0,gape:0,anchors:anchors)
            let box=HeadBox(center:eye+V2(0,37*k),size:V2(repeating:152*k),yaw:yaw,pitch:0)
            let m=PoseMap(frameSize:size,joints:[:],face:face,head:box)
            let p=Projection(origin:eye+(q.origin-eye)*torso,right:q.right*torso,down:q.down*torso)
            return Rig(p,map:m,trim:Trim(),plate:.bones,mask:mask)
        }
        for mask in [matte,nil] {
            let rig=Silhouette.read(mask,size:size) {make(0.21,0.94,$0)}
            let skull=rig.transforms[1],jaw=rig.transforms[25]
            let breadth=simd_length(skull.dx)*151
            let chin=jaw.point(-0.66,1423,y:-170)
            check((232...285).contains(breadth),"brow crop shrank the cranium")
            check(abs(chin.y-eye.y-166)<17,"cropped jaw floated above chin")
            check(simd_distance(skull.point(-0.66,1517.74,y:-161.16),eye)<1,"cropped eye anchor")
            let d=Rig.discs[0]
            let neck=rig.transforms[106].point(d.x,d.z,y:d.y)
            check(simd_distance(skull.point(d.x,d.z,y:d.y),neck)<0.01,"cropped cervical attachment")
        }
        for yaw:Float in [-1.23,0,1.23] {
            let rig=make(yaw,s,nil)
            let skull=rig.transforms[1]
            check(abs(simd_length(skull.dx)/s-cos(yaw))<0.04,"ordinary edge profile enlarged")
            check(abs(simd_length(skull.dz)/s-1)<0.04,"ordinary edge height changed")
            for error:Float in [0.49,2.4] {
                let out=Silhouette.read(matte,size:size) {make(yaw,s*error,$0)}
                let head=out.transforms[1]
                let height=simd_length(head.dz)/s
                check((0.74...1.24).contains(height),"gross scale outlier at yaw \(yaw), input \(error), height \(height)")
                let turn=atan2(-head.depth.x,hypot(head.depth.y,head.depth.z))
                check(abs(turn-yaw)<0.10,"size correction changed head turn")
                let d=Rig.discs[0]
                check(simd_distance(head.point(d.x,d.z,y:d.y),out.transforms[106].point(d.x,d.z,y:d.y))<0.01,
                      "rescaled skull detached from C1")
            }
        }
        let bend=Silhouette.read(matte,size:size) {make(0,s,$0,torso:0.64)}
        check(abs(simd_length(bend.transforms[1].dz)/s-1)<0.05,"close head lost supported perspective")
        let giant=make(0,2.4*s,nil)
        check(simd_length(giant.transforms[1].dz)<1.45*s,"unbounded head without outline")
    }
    static func handsAtTemples() {
        let size=V2(960,720),eye=V2(480,197)
        var b:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,960,720,kCVPixelFormatType_OneComponent8,nil,&b)==0)
        let mask=b!
        func joint(_ pt:V2)->Landmark {
            Landmark(x:Double(pt.x/size.x),y:Double(pt.y/size.y),confidence:1)
        }
        // Compare identical head/shoulder positions with zero, one and two
        // hands joining the head outline. Include a lean and a real approach.
        // Close to the lens the eyes project larger than the back of the
        // skull. Losing the dense face must not switch to the smaller scale.
        for (k,s,outline):(Float,Float,Float) in [(1,1,1),(1.08,1,1),(1.28,1,1.28),(1.28,1.28,1.28)] {
            let p=Projection(origin:eye+V2(0,207)*s,right:V2(s,0),down:V2(0,s))
            let line=V2(30.42,0)*k
            let joints=["left_eye":joint(eye+line),"right_eye":joint(eye-line),
                        "left_shoulder":joint(p.origin+p.right*160),"right_shoulder":joint(p.origin-p.right*160)]
            var reference:Bone?
            for (detected,boxed) in [(true,true),(false,true),(false,false)] {
                let face=detected ? FaceFit(leftEye:eye+line,rightEye:eye-line,chin:eye+V2(0,96)*k,yaw:0,pitch:0):nil
                let box=boxed ? HeadBox(center:eye+V2(0,37)*k,size:V2(repeating:152*k),yaw:0,pitch:0):nil
                let fit=TrackingFit(projection:p,joints:joints,yaw:0,partial:true,bridging:false,opacity:1,face:face,head:box)
                for count in 0...2 {
                    CVPixelBufferLockBaseAddress(mask,[])
                    let stride=CVPixelBufferGetBytesPerRow(mask)
                    let ptr=CVPixelBufferGetBaseAddress(mask)!
                    memset(ptr,0,stride*720)
                    for y in 0..<720 {
                        let dy=Float(y-197)/outline
                        let half=Int((dy < -125 ? 0:dy < 101 ? 87:dy < 170 ? 56:204)*outline)
                        let palm=abs(dy)<90 ? Int((k>s ? 126:101)*outline):half
                        let left=count>1 ? palm:half,right=count>0 ? palm:half
                        memset(ptr+y*stride+480-left,255,left+right)
                    }
                    CVPixelBufferUnlockBaseAddress(mask,[])
                    var f=PoseFrame(pixelBuffer:mask,time:0,personCount:1,joints:joints,mask:mask,face:face,head:box)
                    for i in 0..<count {
                        var points=[V2?](repeating:nil,count:21)
                        let x:Float=i==0 ? 90:-90
                        for (j,id) in [0,5,6,7,8].enumerated() {points[id]=eye+V2(x,Float(88-44*j))*k}
                        f.extremities.hands[1-i] = .init(points:points)
                    }
                    let map=PoseMap(frameSize:size,joints:joints,face:face,head:box,
                                    envelope:HeadEnvelope.measure(f,fit:fit),extremities:f.extremities)
                    let skull=Silhouette.read(mask,size:size) {
                        Rig(p,map:map,trim:Trim(),plate:.bones,mask:$0).transforms[1]
                    }
                    check(abs(simd_length(skull.dx)/k-1)<0.025,"Head stopped following approach")
                    if let reference {
                        check(abs(simd_length(skull.dz)/simd_length(reference.dz)-1)<0.02,
                              "Hand or loss of dense face changed skull height")
                        check(simd_distance(skull.point(0,1518,y:-161),reference.point(0,1518,y:-161))<2,
                              "Hand or loss of dense face displaced eyes")
                    } else {reference=skull}
                }
            }
        }
    }
    static func photos(_ path:String) throws {
        let ctx=CIContext()
        for name in ["portrait","male_full_height_hands","pose"] {
            let url=URL(fileURLWithPath:path,isDirectory:true).appendingPathComponent(name+".jpg")
            let im=CIImage(contentsOf:url)!
            for image in [im,im.oriented(.upMirrored)] {
                var b:CVPixelBuffer?
                CVPixelBufferCreate(nil,Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey as String:[:]] as CFDictionary,&b)
                ctx.render(image,to:b!)
                let f=try PoseDetector().detect(b!,time:0)
                guard let head=f.head,let face=f.face,let a=face.anchors else {fatalError("Missing facial observation")}
                var close=f
                close.mask=nil
                let portrait=Rig.faceProjection(close)!
                let lateral=portrait.origin.x-0.5*(face.leftEye.x+face.rightEye.x)
                if abs(face.yaw)>0.68 {
                    check(lateral*face.yaw<0 && abs(lateral)>head.size.y*0.27,"Occipital offset")
                }
                let eye=(face.leftEye+face.rightEye)*0.5
                let k=head.size.y/152
                let p=Projection(origin:eye+V2(0,205)*k,right:V2(k,0),down:V2(0,k))
                let map=PoseMap(frameSize:V2(Float(f.width),Float(f.height)),joints:f.joints,face:face,head:head)
                let rig=Silhouette.read(f.mask,size:map.frameSize) {m in Rig(p,map:map,trim:Trim(),plate:.head,mask:m)}
                let skull=rig.transforms[1],jaw=rig.transforms[25]
                let chin=jaw.point(-0.66,1415.74,y:-177.16)
                let upper=skull.point(-0.66,1456.74,y:-188.16)
                print(name,"box",head.size.y,"chin residual in px",simd_distance(chin,face.chin),"upper lip",simd_distance(upper,a.upperLip))
                check(skull.active && jaw.active,"Visible head")
                if head.size.y>100 {
                    check(simd_distance(chin,face.chin)<head.size.y*0.065,"Chin")
                    check(simd_distance(upper,a.upperLip)<head.size.y*0.075,"Upper lip")
                }
                let moved=face.moved(by:V2(2,4))
                check(simd_distance(moved.anchors!.upperLip,a.upperLip+V2(2,4))<0.01,"Held anchors")
                let average=moved.mixed(with:face,alpha:0.25)
                check(simd_distance(average.anchors!.nose,a.nose+V2(0.5,1))<0.01,"Blended anchors")
            }
        }
    }
    static func main() throws {
        run();croppedHead();handsAtTemples()
        if CommandLine.arguments.count>1 {try photos(CommandLine.arguments[1])}
        print("PASS",n,"head and jaw checks")
    }
}
