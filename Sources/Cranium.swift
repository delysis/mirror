import Foundation
import simd

/// The lower teeth, tongue and chin rotate together. The two condyles
/// simultaneously travel forward and down along the articular eminences.
/// A fixed pivot alone wrongly retracts the jaw on a large opening. These
/// smooth priors are bounded by the scale of the excursions in PMID 10708667
/// and 15777532. The observed lip and chin positions constrain the motion.
struct JawTravel {
    let angle:Float
    let forward:Float
    let drop:Float

    init(_ angle:Float) {
        self.angle=angle
        let t=clipped(angle/0.57,0,1)
        forward=13.2*t*(0.28+0.72*t)
        drop=5.6*t*(0.62+0.38*t)
    }
    var incisalGap:Float {84*sin(angle)-47.62*(1-cos(angle))+drop}
    static func opening(_ millimetres:Float)->JawTravel {
        let g=clipped(millimetres,0,45)
        var angle=g/84
        for _ in 0..<4 {
            let m=JawTravel(angle)
            let derivative=84*cos(angle)-47.62*sin(angle)+6.1+13.1*angle
            angle=clipped(angle+(g-m.incisalGap)/max(26,derivative),0,0.61)
        }
        return JawTravel(angle)
    }
    func applied(to skull:Bone)->Bone {
        var jaw=skull.hinged(angle).translated(-forward*skull.dy-drop*skull.dz)
        jaw.depth.w -= forward*skull.depth.y+drop*skull.depth.z
        return jaw
    }
}

/// Fit one camera-space rotation for the whole cranium, two shape scales,
/// an orbital offset and a separate jaw angle. In particular, the direction
/// from the eyes to an open chin is not an axis of the skull.
private struct CranialFit {
    typealias State=SIMD8<Float>
    struct Sample {
        let image:V2
        let radius:Float
        let weight:Float
    }

    let center:V2
    let k:Float
    let model:[Sample]
    let prior:State
    let sigma:State
    let maskDepth:Float
    let observedLipGap:Float
    let opening:Float

    init?(_ pose:PoseMap,_ original:Bone,_ scale:Float,_ shape:ScanShape?) {
        guard let f=pose.face,let a=f.anchors,pose.envelope?.incomplete != true,
              original.active,scale>0.01 else {return nil}
        let mid=(f.leftEye+f.rightEye)*0.5
        let line=f.leftEye-f.rightEye, gap=simd_length(line)
        let extent=pose.head?.size.y ?? scale*151
        // At tiny scales an inferred far eye can move several millimetres
        // per sensor pixel. Preserve the long ear/nose solver in this case.
        guard extent>48,gap>5,line.x>0,extent>scale*88 else {return nil}
        let faceScale=extent/152
        let bodyScale=clipped(scale,faceScale*0.73,faceScale*1.23)
        let turn=clipped((abs(f.yaw)-0.43)/0.69,0,1)
        let orbitScale=clipped(gap/(60.84*max(0.32,cos(f.yaw))),faceScale*0.74,faceScale*1.26)
        let s=(faceScale*0.69+bodyScale*0.31)*(0.42+0.53*turn)+orbitScale*(0.58-0.53*turn)
        guard s.isFinite,s>0.05 else {return nil}
        let eyeAxis=unit(line),normal=perpendicular(eyeAxis)
        let noseLevel=simd_dot(a.nose-mid,normal)/s
        let lipLevel=simd_dot(a.upperLip-mid,normal)/s
        let chinLevel=simd_dot(f.chin-mid,normal)/s
        guard (-19...66).contains(noseLevel),(18...99).contains(lipLevel),
              (49...177).contains(chinLevel) else {return nil}
        let aperture=JawTravel.opening(f.gape)
        let boxYaw=clipped(f.yaw,-1.48,1.48)
        let previous=atan2(-original.depth.x,hypot(original.depth.y,original.depth.z))
        let yaw=boxYaw+(previous-boxYaw)*turn*0.73
        let pitch=clipped(f.pitch,-0.6,0.6)
        let initialRoll=atan2(eyeAxis.y,eyeAxis.x)
        let supportRoll=atan2(original.dx.y,original.dx.x)
        let roll=initialRoll+clipped(supportRoll-initialRoll,-0.4,0.4)*turn
        let width=shape?.headWidth.map{clipped($0*scale*320/(s*174),0.86,1.14)} ?? 1
        let depth=shape?.headDepth.map{clipped($0*scale*320/(s*218),0.78,1.22)} ?? 1
        // The front/side scan sets the depth prior. The orbital and vertical
        // landmark baselines then determine projected breadth and height.
        maskDepth=1+0.56*(depth-1)
        let initialWidth=1+0.30*(width-1)
        let bared=f.gape<2 && f.lipGap>4
        let lipWeight:Float=bared ? 0:0.36
        let initialHeight=clipped(lipWeight*lipLevel/61+(1-lipWeight)*chinLevel/(101+0.68*f.gape),0.83,1.20)
        let priorHeight=1+(initialHeight-1)*0.48
        prior=State(yaw,pitch,roll,initialWidth,priorHeight,aperture.angle,0,0)
        sigma=State(0.18,0.185,0.096+0.065*turn,0.119,0.137,f.gape>1 ? 0.066:0.004,2.6+2*turn,2.6+2*turn)
        center=mid
        k=s
        opening=f.gape
        observedLipGap=simd_dot(a.lowerLip-a.upperLip,normal)/s
        var samples=[Sample]()
        func add(_ q:V2,_ r:Float,_ weight:Float=1) {
            samples.append(Sample(image:(q-mid)/s,radius:r,weight:weight))
        }
        add(f.leftEye,2.4+turn*1.85)
        add(f.rightEye,2.4+turn*1.85)
        add(a.root,5.1)
        add(a.nose,6.3)
        add(a.upperLip,5.7,bared ? 0:1)
        add(f.chin,7.6)
        // Lip motion includes soft tissue sliding over the lower teeth.
        // It carries much less information under a smile or a closed mouth.
        let agreement=abs(observedLipGap-f.gape)
        add(a.lowerLip,9.2,bared ? 0:(f.gape<3 || agreement>12 ? 0.05:0.56))
        add(a.leftTemple,10.5,0.65-turn*0.34)
        add(a.rightTemple,10.5,0.65-turn*0.34)
        // Visible-side ear only. Do not force a hallucinated far ear into
        // the frontal fit, especially if the detected head is partly cropped.
        for sign:Float in [1,-1] {
            let ear=pose.joint(sign>0 ? "left_ear":"right_ear",0.46)
            let valid=ear.map{simd_distance($0,mid)/s} ?? 0
            let near=sign*yaw<0
            add(ear ?? mid,9.0,near && (37...164).contains(valid) ? 0.15+turn*0.9:0)
        }
        guard samples.allSatisfy({$0.image.x.isFinite && $0.image.y.isFinite}) else {return nil}
        model=samples
    }

    /// Positions use the atlas corneal midline as origin. The optical surface
    /// points include soft tissue over the bridge, nose, lips and chin. Compute
    /// the sliding and rotating jaw first, then apply the one skull rotation.
    func projected(_ x:State)->[V2] {
        let c=cos(x[0]),s=sin(x[0]),cp=cos(x[1]),sp=sin(x[1])
        let across=V2(cos(x[2]),sin(x[2])),down=perpendicular(across)
        let dx=across*(c*x[3])
        let dy = -(across*(s*cp)+down*sp)*(x[3]*maskDepth)
        let dz=(across*(s*sp)-down*cp)*x[4]
        let offset=V2(x[6],x[7])
        func pt(_ u:Float,_ v:Float,_ w:Float)->V2 {offset+dx*u+dy*v+dz*w}
        let opening=JawTravel(x[5])
        let r=cos(opening.angle),t=sin(opening.angle)
        func mandible(_ y:Float,_ z:Float)->V2 {
            let relativeY=y-65.96,relativeZ=z+17.12
            let v=r*relativeY-t*relativeZ+65.96-opening.forward
            let w=t*relativeY+r*relativeZ-17.12-opening.drop
            return pt(0,v,w)
        }
        return [pt(30.42,0,0),pt(-30.42,0,0),
                pt(0,-15,4),pt(0,-39,-30),pt(0,-27,-61),
                mandible(-16,-102),mandible(-25,-62),
                pt(69,48,-1),pt(-69,48,-1),pt(70,84,-15),pt(-70,84,-15)]
    }

    /// Iteratively reweighted least squares with a bounded influence function.
    /// All residuals are in local millimetres, independent of sensor resolution.
    /// An 8 x 8 positive definite system is small enough to solve every frame.
    func solve(fixedJaw:Bool)->State {
        var x=prior
        for _ in 0..<5 {
            let base=projected(x)
            var rows=[State](repeating:.zero,count:8)
            var b=State.zero
            var du=[State](repeating:.zero,count:base.count)
            var dv=du
            for j in 0..<8 {
                // Keep the paired opening fixed while fitting local landmarks.
                if fixedJaw && j==5 {rows[j][j]=1; continue}
                let step:Float=j<6 ? 0.001:0.05
                var shifted=x
                shifted[j]+=step
                let p=projected(shifted)
                for i in base.indices {
                    let v=(p[i]-base[i])/step
                    du[i][j]=v.x; dv[i][j]=v.y
                }
                let precision=1/(sigma[j]*sigma[j])
                rows[j][j]=precision*1.06
                b[j]=(prior[j]-x[j])*precision
            }
            for (i,m) in model.enumerated() where m.weight>0 {
                let d=m.image-base[i]
                let w=m.weight/(m.radius*m.radius+0.24*simd_length_squared(d))
                let u=du[i]*w,v=dv[i]*w
                b += u*d.x+v*d.y
                for j in 0..<8 {rows[j]+=u*du[i][j]+v*dv[i][j]}
            }
            for j in 0..<8 {
                let scale=rows[j][j]
                guard scale.isFinite,scale>0 else {return prior}
                let row=rows[j]/scale,rhs=b[j]/scale
                rows[j]=row; b[j]=rhs
                for i in 0..<8 where i != j {
                    let a=rows[i][j]
                    rows[i]-=row*a
                    b[i]-=rhs*a
                }
            }
            x+=b
            x[0]=clipped(x[0],max(-1.48,prior[0]-0.33),min(1.48,prior[0]+0.33))
            x[1]=clipped(x[1],max(-0.62,prior[1]-0.31),min(0.62,prior[1]+0.31))
            x[2]=clipped(x[2],prior[2]-0.22,prior[2]+0.22)
            x[3]=clipped(x[3],0.76,1.26)
            x[4]=clipped(x[4],max(0.76,x[3]*0.84),min(1.28,x[3]*1.22))
            if !fixedJaw {
                x[5]=opening<0.8 ? 0:clipped(x[5],max(0,prior[5]-0.095),min(0.61,prior[5]+0.095))
            }
            x[6]=clipped(x[6],-5,5); x[7]=clipped(x[7],-5,5)
            if b.magnitudeLimit<0.0008 {break}
        }
        return x
    }

    func build(_ x:State,_ factor:Float,_ bodyScale:Float)->Bone {
        let c=cos(x[0]),s=sin(x[0]),cp=cos(x[1]),sp=sin(x[1])
        let across=V2(cos(x[2]),sin(x[2])),down=perpendicular(across)
        let dx=across*(c*x[3]*k*factor)
        let dy = -(across*(s*cp)+down*sp)*(x[3]*maskDepth*k*factor)
        let dz=(across*(s*sp)-down*cp)*(x[4]*k*factor)
        let eyes=center+V2(x[6],x[7])*k
        let origin=eyes+0.66*dx+161.16*dy-1517.74*dz
        var depth=V4(-s*x[3],-cp*c*x[3]*maskDepth,sp*c*x[4],0)
        // Convert from optical scale to the common depth unit used by the
        // cervical chain and Metal. This keeps the basis orthogonal even in
        // a close-up where the skull is much nearer than the shoulders.
        depth *= k*factor/bodyScale
        depth.w=77*depth.y-1518*depth.z
        return Bone(origin,dx,dz,dy,depth)
    }
}

private extension SIMD8 where Scalar==Float {
    var magnitudeLimit:Float {
        var r:Float=0
        for j in 0..<8 {r=Swift.max(r,abs(self[j]))}
        return r
    }
}

extension Rig {
    /// Check the final fit, including the dense solve, before C1 is attached.
    /// The two projected rows of a rigid rotation each have unit length.
    /// Measuring both avoids treating the vanishing eye gap as scale in profile.
    mutating func boundHeadScale(_ m:PoseMap,_ p:Projection,_ factor:Float,
                                 _ mask:Silhouette?,_ shape:ScanShape?) {
        let skull=transforms[1], k=simd_length(p.right)
        guard skull.active,k>0.01,factor>0 else {return}
        let power=simd_length_squared(skull.dx)+simd_length_squared(skull.dy)+simd_length_squared(skull.dz)
        let relative=sqrt(power*0.5)/(k*factor)
        guard relative.isFinite,relative>0.01,relative<0.83 || relative>1.19 else {return}
        let eye=skull.point(-0.66,1517.74,y:-161.16)
        let angle=m.face?.yaw ?? m.head?.yaw ?? atan2(-skull.depth.x,hypot(skull.depth.y,skull.depth.z))
        let width=clipped(shape?.headWidth ?? 0.54,0.46,0.63)
        let depth=clipped(shape?.headDepth ?? 0.68,0.57,0.78)
        let expected=hypot(width*cos(angle),depth*sin(angle))*320*k
        // A forward bend can genuinely bring the head much nearer the lens.
        // Let a coherent, two-sided outline override the wider torso prior.
        var target=clipped(relative,0.79,1.39)
        if let mask {
            let u=unit(p.right),v=perpendicular(u)
            let center=eye+skull.dy*(42/(relative*factor))
            var widths=[Float]()
            for t:Float in [-0.14,-0.07,0,0.07,0.14] {
                let row=center+v*(t*expected)
                guard let a=mask.edge(from:row,along:-u*expected,limit:1.64),
                      let b=mask.edge(from:row,along:u*expected,limit:1.64),
                      (0.65...1.95).contains(a+b) else {continue}
                widths.append(a+b)
            }
            if widths.count>=3 {
                let mid=widths.sorted()[widths.count/2]
                if widths.filter({abs($0-mid)<0.10*mid}).count>=3 {
                    target=clipped(relative,max(0.76,mid*0.84),min(1.83,mid*1.13))
                    // A near skull already measured from the face need not
                    // grow to fill a pair of palms. Keep tiny-crop recovery.
                    if relative>1,target>relative,
                       HeadEnvelope.coveredTemple(m.extremities,center:center,across:u*(relative*expected)) {
                        target=relative
                    }
                }
            }
        }
        guard abs(target-relative)>0.001 else {return}
        // Scale the articulated jaw with the cranium, keeping the same eye
        // pivot, turn, crown correction, manual size and dental opening.
        let height=simd_length(skull.dz)/(k*factor)
        let floor=0.76*cos(clipped(m.face?.pitch ?? m.head?.pitch ?? 0,-0.62,0.62))
        let gain=max(target/relative,min(0.96/relative,floor/max(0.01,height)))
        for i in [1,25] {
            let original=transforms[i]
            var bone=original.pivoted(eye,0,.zero,gain)
            bone.side.z=original.side.z
            bone.depth *= gain
            transforms[i]=bone
        }
    }

    mutating func refineHead(_ m:PoseMap,_ p:Projection,_ headSize:Float,_ mask:Silhouette?,_ shape:ScanShape?=nil,fixedJaw:Bool=false) {
        guard let fit=CranialFit(m,transforms[1],scale,shape) else {return}
        let state=fit.solve(fixedJaw:fixedJaw)
        var skull=fit.build(state,headSize,scale)
        let eye=skull.point(-0.66,1517.74,y:-161.16)
        guard simd_distance(eye,fit.center)<fit.k*8,simd_distance(eye,p.origin)<scale*435 else {return}
        skull.containCrown(mask)
        transforms[1]=skull
        transforms[25]=JawTravel(state[5]).applied(to:skull)
    }
}

extension Rig {
    /// Portrait fallback when both shoulders are outside the camera. The
    /// cervical column starts at the occiput, posterior to the eyes. Turning
    /// the head moves this projected root much farther than a frontal fit.
    static func faceProjection(_ frame:PoseFrame)->Projection? {
        guard frame.personCount<=1 else {return nil}
        let eye:V2,axis:V2,k:Float,yaw:Float,pitch:Float
        if let face=frame.face {
            let d=face.leftEye-face.rightEye
            guard simd_length(d)>2 else {return nil}
            eye=(face.leftEye+face.rightEye)*0.5
            yaw=clipped(face.yaw,-1.49,1.49)
            pitch=clipped(face.pitch,-0.55,0.55)
            let roll=atan2(d.y,d.x)
            let profile=clipped((abs(yaw)-0.53)/0.80,0,1)
            let corrected=roll*(1-0.50*profile)
            axis=V2(cos(corrected),sin(corrected))
            let orbital=simd_length(d)/(60.84*max(0.32,cos(yaw)))
            if let box=frame.head {
                let nominal=box.size.y/152
                let prior=clipped(orbital,0.77*nominal,1.29*nominal)
                k=prior+(nominal-prior)*(0.24+0.67*profile)
            } else {k=orbital}
        } else if let box=frame.head {
            yaw=clipped(box.yaw,-1.49,1.49)
            pitch=clipped(box.pitch,-0.32,0.32)
            k=box.size.y/153
            axis=V2(1,0)
            eye=box.center+V2(sin(yaw)*box.size.x*0.095,-box.size.y*0.155)
        } else {return nil}
        guard k.isFinite,k>0.08,eye.x.isFinite,eye.y.isFinite else {return nil}
        let normal=perpendicular(axis)
        let posterior = -(axis*(sin(yaw)*cos(pitch))+normal*sin(pitch))*k
        let superior=(axis*(sin(yaw)*sin(pitch))-normal*cos(pitch))*k
        let root=eye+posterior*97.16-superior*44.74
        // A tilted head need not imply a tilted torso. Retain a small
        // component of the observed roll while keeping T1 below the skull.
        let trunk=unit(V2(0.70,0)+axis*0.30)
        let down=perpendicular(trunk)*k
        return Projection(origin:root+down*158,right:trunk*k,down:down)
    }
}
