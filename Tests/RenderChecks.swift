import CoreImage
import AppKit
import Metal
import simd
import ImageIO

/// Offline integration harness. The inputs are synthetic poses and public stills.
@main struct RenderChecks {
    static func checkAtlas(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        let size=V2(720,500)
        let directions:[(Float,Float,CameraPoint,ViewFacing)]=[
            (0,0,CameraPoint(0,-1,0),.mirror), (.pi,0,CameraPoint(0,1,0),.back),
            (-.pi/2,0,CameraPoint(1,0,0),.side), (.pi/2,0,CameraPoint(-1,0,0),.side),
            (0,.pi/2,CameraPoint(0,0,1),.above), (0,-.pi/2,CameraPoint(0,0,-1),.below)]
        // Orbit can wrap through profile in either direction. A stale live
        // orientation must never override the angle of an independent pane.
        for degrees in stride(from:-540,through:540,by:5) {
            let yaw=Float(degrees)*Float.pi/180
            let angle=abs(degrees)%360
            let direct=angle>=90 && angle<=270
            let pane=Exposure(atlasYaw:yaw,liveFacing:direct ? .mirror:.back)
            precondition(pane.facing.mirrored == !direct)
        }
        // An almost side-on camera can wobble across profile repeatedly.
        // Reflection should resume only after a clear turn toward the camera.
        for sign in [Float(-1),Float(1)] {
            var feed=ViewFacing.mirror
            for degrees in [90,88,92,87,93,140,180,95,89] {
                feed.follow(yaw:sign*Float(degrees)*Float.pi/180)
                precondition(!feed.mirrored)
                if degrees>=140 {precondition(feed == .back)}
            }
            feed.follow(yaw:0)
            precondition(feed == .mirror)
        }
        for plate in Plate.allCases {
            var e=Exposure(plate:plate)
            let initial=e.setup(size).0!
            for (yaw,pitch,expected,facing) in directions {
                e.atlasYaw=yaw
                e.atlasPitch=pitch
                e.atlasZoom=1.7
                e.atlasCenter=0.125
                e.atlasHorizontal=0.2
                let rig=e.setup(size).0!
                precondition(e.facing==facing)
                precondition(abs(rig.scale-initial.scale*1.7)<0.001)
                let bone=rig.transforms[130]
                precondition(simd_distance(CameraPoint(bone.depth.x,bone.depth.y,bone.depth.z),expected)<0.001)
                let a=bone.camera(CameraPoint(-87,-80,811),rig.scale)
                let b=bone.camera(CameraPoint(87,-80,811),rig.scale)
                precondition(abs(simd_distance(a,b)/rig.scale-174)<0.01)
                if plate == .pelvis {
                    var p=bone.point(0,e.pelvicLayer.center)
                    if facing == .mirror {p.x=size.x-p.x}
                    precondition(simd_distance(p,size*V2(0.7,0.625))<0.01)
                }
            }
        }
        let w=420,h=380
        var e=Exposure(plate:.pelvis)
        var dark=e
        dark.opacity=0
        let blank=try draw(nil,dark,w,h)
        // The default light view must fit the same head and feet as Whole.
        // Pan right to catch a second flip in the final Metal pass. Disable
        // bloom so that only actual anatomy can light the area below each ankle.
        let viewport=V2(Float(w),Float(h))
        for yaw in [Float(0),Float.pi] {
            let light=Exposure(plate:.radiant,power:0,atlasYaw:yaw,atlasHorizontal:0.2)
            let whole=Exposure(plate:.whole,atlasYaw:yaw,atlasHorizontal:0.2)
            let model=light.setup(viewport).0!,reference=whole.setup(viewport).0!
            precondition(model.scale==reference.scale)
            let crown=model.transforms[1].point(0,1632)
            precondition(crown.y>0 && simd_distance(crown,reference.transforms[1].point(0,1632))<0.01)
            let pixels=try draw(nil,light,w,h)
            for i in 0...1 {
                let side:Float=i==0 ? -74:74
                var ankle=model.transforms[20+i].point(side,-3,y:-74)
                precondition(simd_distance(ankle,reference.transforms[20+i].point(side,-3,y:-74))<0.01)
                if yaw==0 {ankle.x=viewport.x-ankle.x}
                precondition(i==0 ? ankle.x>0.7*viewport.x:ankle.x<0.7*viewport.x)
                let x=Int(ankle.x),y=Int(ankle.y)
                precondition(x>=12 && x+12<w && y>0 && y+16<h)
                var lit=0
                for v in (y+2)...(y+16) {
                    for u in (x-12)...(x+12) where pixels[v*w+u] != blank[v*w+u] {lit+=1}
                }
                precondition(lit>20,"Missing foot in panned Radiance view")
            }
        }
        var prior=[[UInt32]]()
        for layer in PelvicLayer.allCases {
            e.pelvicLayer=layer
            for (yaw,pitch,_,_) in directions {
                e.atlasYaw=yaw
                e.atlasPitch=pitch
                let model=e.setup(size).0!
                let visible=Set(model.transforms.indices.filter {model.transforms[$0].ink.w>0})
                precondition(visible.contains(130) && !visible.contains(1) && !visible.contains(2))
                if layer == .floor {precondition(visible == [130,159])}
                if layer == .bladder {precondition(visible == [130,162])}
                if layer == .bones {precondition(visible.allSatisfy {$0<=130})}
                let name=yaw==0 && pitch==0 ? "pelvis-"+layer.rawValue:nil
                let pixels=try draw(name,e,w,h)
                precondition(zip(pixels,blank).filter {$0 != $1}.count>3500,"Pelvic view is empty")
                if name != nil {
                    for frame in prior {precondition(zip(frame,pixels).filter {$0 != $1}.count>3000)}
                    prior.append(pixels)
                }
            }
        }
        // A solo hip measurement enables close-up. Neither extrapolation
        // from the chest nor the presence of another person should crop.
        let image=ScanChecks.base
        let src=V2(Float(CVPixelBufferGetWidth(image)),Float(CVPixelBufferGetHeight(image)))
        let joint=Landmark(x:0.5,y:0.5,confidence:0.96)
        let p=Projection(origin:src*0.5-V2(0,245),right:V2(0.5,0),down:V2(0,0.5))
        let model=Rig(p,map:nil,trim:Trim(),plate:.pelvis,idle:true)
        e=Exposure(frame:PoseFrame(pixelBuffer:image,time:0,personCount:1,joints:[:]),
                   rig:model,plate:.pelvis,idle:false)
        let k=e.framing(size,src).k
        e.frame=PoseFrame(pixelBuffer:image,time:1,personCount:1,joints:["left_hip":joint])
        precondition(e.framing(size,src).k>k*1.5)
        e.others=[model]
        precondition(e.framing(size,src).k==k)
        print("PASS orbit and pan, full-body Radiance, 30 pelvic renders, solo crop and group framing")
    }

    /// Use one asymmetric camera image and one set of marker coordinates for
    /// both views. The camera composite and the separate guide pass must agree.
    static func checkLiveFacing(_ front:Exposure,_ plain:[UInt32],
                                _ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        precondition(!front.idle && front.facing == .mirror && !front.guides && front.opacity==0)
        let frame=front.frame!,w=frame.width,h=frame.height
        precondition(plain.count==w*h)
        var rear=front
        rear.liveFacing = .back
        let direct=try draw(nil,rear,w,h)
        let buffer=frame.pixelBuffer
        precondition(CVPixelBufferLockBaseAddress(buffer,.readOnly)==0)
        let source=CVPixelBufferGetBaseAddress(buffer)!
        var errors=0
        for y in stride(from:0,to:h,by:11) {
            for x in stride(from:0,to:w,by:13) {
                let original=source.loadUnaligned(fromByteOffset:y*CVPixelBufferGetBytesPerRow(buffer)+4*x,as:UInt32.self)
                if plain[y*w+(w-1-x)]&0xffffff != original&0xffffff {errors+=1}
                if direct[y*w+x]&0xffffff != original&0xffffff {errors+=1}
            }
        }
        CVPixelBufferUnlockBaseAddress(buffer,.readOnly)
        precondition(errors<3,"Live image disagrees with sensor orientation")

        var mirror=front
        mirror.guides=true
        rear.guides=true
        let a=try draw(nil,mirror,w,h),b=try draw(nil,rear,w,h)
        var ink=0,unmatched=0
        for y in 0..<h {
            for x in 0..<w {
                let i=y*w+x,j=y*w+(w-1-x)
                let first=a[i] != plain[i],second=b[j] != direct[j]
                if first || second {ink+=1}
                if first != second {unmatched+=1}
            }
        }
        precondition(ink>500 && unmatched*100<ink*3,"Guides separated from the camera image")
        print("PASS frontal reflection and direct rear camera, guide pixels",ink,"unmatched",unmatched)
    }

    /// Swap observation order every frame while two independent subjects move.
    /// Compare the final mirrored pixels against renders with each person omitted.
    static func checkCrowd(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        let w=1280,h=720
        let image=ScanChecks.buffer(w,h,kCVPixelFormatType_32BGRA)
        precondition(CVPixelBufferLockBaseAddress(image,[])==0)
        memset(CVPixelBufferGetBaseAddress(image)!,12,CVPixelBufferGetBytesPerRow(image)*h)
        CVPixelBufferUnlockBaseAddress(image,[])
        let pose=ScanChecks.fixture(yaw:0).joints
        func body(_ x:Double,_ scale:Double)->[String:Landmark] {
            pose.mapValues {p in
                Landmark(x:x+(p.x-0.5)*scale,y:0.25+(p.y-0.25)*scale,confidence:p.confidence)
            }
        }
        let session=Session()
        session.transition(.live)
        defer { session.transition(.off) }
        session.plate = .bones
        var tracker=CrowdTracker(),tick=0
        func step(_ poses:[[String:Landmark]])->[CrowdPose] {
            tick+=1
            let time=Double(tick)/30
            let tracks=tracker.update(poses,width:w,height:h,time:time)
            precondition(tracks.count==poses.count)
            var frame=PoseFrame(pixelBuffer:image,time:time,personCount:1,joints:tracks[0].joints)
            frame.subjectID=tracks[0].id
            if tracks.count>1 {frame.crowd=tracks}
            session.accept(frame)
            return tracks
        }
        func center(_ rig:Rig)->Float {
            rig.pixel(rig.transforms[0],0,1315).x/Float(w)
        }
        let a=body(0.24,1),b=body(0.77,0.8)
        let primary=step([a])[0].id
        precondition(session.exposure.rig != nil && session.exposure.others.isEmpty)
        let second=step([b,a])[1].id
        precondition(second != primary)
        session.calibrate()
        precondition(session.progress==nil && session.exposure.others.count==1)
        for i in 0..<20 {
            let d=Double(i)*0.003
            let left=body(0.24+d,1),right=body(0.77-d,0.8)
            let tracks=step(i%2==0 ? [left,right]:[right,left])
            precondition(tracks[0].id==primary && tracks[1].id==second)
            let view=session.exposure
            precondition(view.rig != nil && view.others.count==1)
            precondition(abs(center(view.rig!)-Float(0.24+d))<0.04)
            precondition(abs(center(view.others[0])-Float(0.77-d))<0.04)
        }
        let pair=session.exposure
        var firstOnly=pair
        firstOnly.others=[]
        var secondOnly=firstOnly
        secondOnly.rig=pair.others[0]
        let both=try draw(nil,pair,w,h)
        let first=try draw(nil,firstOnly,w,h)
        let last=try draw(nil,secondOnly,w,h)
        var addedLeft=0,addedRight=0
        for i in both.indices {
            if i%w<w/2 {
                if both[i] != first[i] {addedLeft+=1}
            } else if both[i] != last[i] {addedRight+=1}
        }
        precondition(addedLeft>1000 && addedRight>1000,"One skeleton missing from the composite")
        session.freeze()
        _=step([a])
        precondition(session.exposure.others.count==1)
        session.freeze()
        _=step([a])
        precondition(session.exposure.others.isEmpty && session.exposure.rig != nil)
        let again=step([b,a])
        precondition(again[0].id==primary && again[1].id==second && session.exposure.others.count==1)
        _=step([b])
        precondition(session.exposure.others.isEmpty && center(session.exposure.rig!)>0.65)
        // A 21-pixel body remains as the nearer visitor walks out.
        // Test both orders, the rendered centers and the actual ID passed
        // into Session. Holding the departed person's pose is a failure.
        var distant = [String:Landmark]()
        func mark(_ dx: Double, _ dy: Double) -> Landmark {
            Landmark(x: 0.29 + dx * 21 / 320 / Double(w),
                     y: 0.36 + dy * 21 / 320 / Double(h), confidence: 0.85)
        }
        for (side, sign) in [("left_", 1.0), ("right_", -1.0)] {
            distant[side + "shoulder"] = mark(160 * sign, 0)
            distant[side + "eye"] = mark(34 * sign, -175)
            distant[side + "hip"] = mark(88 * sign, 503)
            distant[side + "knee"] = mark(88 * sign, 924)
            distant[side + "ankle"] = mark(88 * sign, 1347)
        }
        distant["nose"] = mark(0, -146)
        distant["neck"] = mark(0, 0)
        distant["root"] = mark(0, 503)
        let guest = step([b,distant])[1].id
        for i in 0..<12 {
            let tracks = step(i%2 == 0 ? [distant,b] : [b,distant])
            precondition(tracks[0].id == second && tracks[1].id == guest)
            let frame = session.exposure
            precondition(frame.others.count == 1 && abs(center(frame.others[0])-0.29)<0.005)
        }
        for _ in 0..<12 {
            precondition(step([distant])[0].id == guest)
            let frame = session.exposure
            precondition(frame.others.isEmpty && frame.rig.map {abs(center($0)-0.29)<0.005} == true)
        }
        var fragment = distant
        fragment["left_hip"] = nil
        var isolated = CrowdTracker()
        precondition(isolated.update([fragment],width:w,height:h,time:1).isEmpty)
        // Same geometry, different confidence. A more complete copy
        // with a weak eye cannot displace the one that actually fits.
        var duplicate = distant
        let eye = distant["left_eye"]!
        duplicate["left_eye"] = Landmark(x:eye.x,y:eye.y,confidence:0.37)
        duplicate["left_wrist"] = mark(175, 486)
        for charts in [[distant,duplicate],[duplicate,distant]] {
            let resolved = isolated.update(charts,width:w,height:h,time:2)
            precondition(resolved.count==1 && resolved.first?.joints==distant)
            isolated = CrowdTracker()
        }
        // A noisy extra chart must neither create a second rig nor
        // replace the usable eyes. Run through the real group fit.
        let echo=duplicate.mapValues {Landmark(x:$0.x+0.45/Double(w),y:$0.y,confidence:$0.confidence)}
        let repeated=Session()
        repeated.transition(.live)
        for i in 0..<18 {
            let t=Double(i+1)/25
            let charts=i%2==0 ? [echo,distant]:[distant,echo]
            let resolved=isolated.update(charts,width:w,height:h,time:t)
            precondition(resolved.count==1 && resolved[0].joints==distant)
            var frame=PoseFrame(pixelBuffer:image,time:t,personCount:1,joints:resolved[0].joints)
            frame.crowd=resolved
            frame.subjectID=resolved[0].id
            repeated.accept(frame)
            let view=repeated.exposure
            precondition(view.others.isEmpty && view.rig.map {abs(center($0)-0.29)<0.005}==true)
        }
        repeated.transition(.off)
        print("PASS one fitted rig through repeated distant detections")
        // A replacement appears near the same neck location beyond
        // prediction range. A proportionate return keeps the prior ID.
        for replacement in [false,true] {
            var identity = CrowdTracker()
            let pair = identity.update([b,distant],width:w,height:h,time:0)
            _ = identity.update([b],width:w,height:h,time:0.1)
            var returning = distant
            if replacement {
                returning["left_hip"] = mark(112,503)
                returning["right_hip"] = mark(-112,503)
            }
            let after = identity.update([returning,b],width:w,height:h,time:0.32)
            precondition(pair.count==2 && after.count==2 && pair[0].id==after[0].id)
            precondition((pair[1].id != after[1].id)==replacement)
        }
        print("PASS distant handoff to last visible person")
        // Three independent walkers. One leaves as a different
        // guest loses a shoulder. Promoting the fully visible guest
        // must preserve the partial guest's own recent measurements.
        tracker=CrowdTracker()
        session.transition(.off)
        session.transition(.live)
        let front=body(0.5,1),next=body(0.75,0.8),third=body(0.22,0.7)
        var clipped=third
        clipped["left_shoulder"]=nil
        for _ in 0..<12 {
            _=step([front,next,third])
            precondition(session.exposure.others.count==2)
        }
        for i in 0..<10 {
            _=step([i<7 ? clipped:third,next])
            let frame=session.exposure
            precondition(frame.rig.map {abs(center($0)-0.75)<0.04}==true)
            precondition(frame.others.count==1 && abs(center(frame.others[0])-0.22)<0.04)
        }
        _=step([next])
        precondition(session.exposure.others.isEmpty)
        print("PASS partially obscured guest survives primary handoff")
        // The lead leaves temporarily. Their stand-in is still there
        // on return but has lost a shoulder or both hip measurements.
        func distantBody(_ x:Double,_ width:Double,_ height:Double)->[String:Landmark] {
            func p(_ dx:Double,_ dy:Double)->Landmark {
                Landmark(x:(x+dx)/Double(w),y:(298+dy)/Double(h),confidence:0.95)
            }
            return ["neck":p(0,0),"root":p(0,height),"nose":p(0,-0.32*height),
                    "left_shoulder":p(width/2,0),"right_shoulder":p(-width/2,0),
                    "left_hip":p(width/4,height),"right_hip":p(-width/4,height)]
        }
        let lead=distantBody(630,76,122),witness=distantBody(190,32,51)
        let standIn=distantBody(810,39,62)
        for hidden in [["left_shoulder"],["left_hip","right_hip","root","nose"]] {
            tracker=CrowdTracker()
            session.transition(.off)
            session.transition(.live)
            var id:Int?
            for i in 0..<22 {
                var group=[witness]
                if i<6 || i>=12 {group.append(lead)}
                let subject=(11..<17).contains(i) ? standIn.filter{!hidden.contains($0.key)}:standIn
                group.append(subject)
                let row=step(group)
                let seen=row.first{$0.joints==subject}?.id
                if i==0 {id=seen}
                precondition(seen != nil && seen==id)
                if i==10 {precondition(row.first?.id==id)}
                if i==12 {precondition(row.first?.joints==lead)}
                let view=session.exposure
                let rigs=[view.rig].compactMap{$0}+view.others
                precondition(rigs.count==row.count && rigs.filter{abs(center($0)*Float(w)-810)<12}.count==1)
            }
            _=step([lead,witness])
            precondition(session.exposure.others.count==1)
        }
        print("PASS returning lead keeps the partially visible guest on their own rig")
        // A small returning primary at the edge keeps a slot even when
        // more central candidates would fill the renderer on their own.
        var full=CrowdTracker()
        let edge=body(0.08,0.55)
        let id=full.update([edge],width:w,height:h,time:1)[0].id
        let row=(1...5).map{body(0.08+0.165*Double($0),0.7)}
        let five=full.update(row+[[:],edge],width:w,height:h,time:1.04)
        precondition(five.count==5 && five.first?.id==id && Set(five.map(\.id)).count==5)
        precondition(five.contains{$0.joints["left_shoulder"]?.x==row[2]["left_shoulder"]?.x})
        let alone=full.update([[:],edge],width:w,height:h,time:1.08)
        precondition(alone.count==1 && alone.first?.id==id)
        print("PASS crowd ordering, motion, freeze, departure and mirrored pixels",addedLeft,addedRight)
    }

    // Meter above black level, ignore isolated highlights and never
    // brighten the display buffer or apply a filter to non-BGRA data.
    static func checkDarkMeter() {
        let w=127,h=73
        let image=ScanChecks.buffer(w,h,kCVPixelFormatType_32BGRA)
        let row=CVPixelBufferGetBytesPerRow(image)
        // A lighter background can occupy a quarter of a dark scene.
        // Keep flat, adequately lit and out-of-range frames untouched.
        let cases=[(0,0,0,false),(18,26,26,false),(4,22,22,true),(4,36,36,false),
                   (4,37,37,false),(20,140,140,false),(13,25,47,true),(13,40,47,false),
                   (13,25,71,true),(13,25,72,false),(13,25,73,false)]
        for (low,middle,high,lift) in cases {
            precondition(CVPixelBufferLockBaseAddress(image,[])==0)
            let p=CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to:UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let i=y*row+4*x
                    let value=UInt8(x==1 ? 255:x<w/2 ? low:x<3*w/4 ? middle:high)
                    p[i]=value; p[i+1]=value; p[i+2]=value; p[i+3]=255
                }
            }
            let before=Data(bytes:p,count:row*h)
            CVPixelBufferUnlockBaseAddress(image,[])
            let adjusted=PoseDetector.inferenceImage(image)
            precondition((adjusted != nil)==lift)
            let held=PoseDetector.inferenceImage(image,wasDim:true)
            precondition((held != nil)==(lift || high==26 || high==36 || high==72))
            if let adjusted {precondition(adjusted.extent==CGRect(x:0,y:0,width:w,height:h))}
            precondition(CVPixelBufferLockBaseAddress(image,.readOnly)==0)
            precondition(Data(bytes:CVPixelBufferGetBaseAddress(image)!,count:row*h)==before)
            CVPixelBufferUnlockBaseAddress(image,.readOnly)
        }
        let mask=ScanChecks.buffer(w,h,kCVPixelFormatType_OneComponent8)
        precondition(PoseDetector.inferenceImage(mask)==nil)
    }

    // Exercise Vision as well as the synthetic association tests. A single
    // full-frame matte may be drawn but must never size either person's rig.
    static func checkGroupDetection(_ fixtures:URL) throws {
        let photo=CIImage(contentsOf:fixtures.appendingPathComponent("male_full_height_hands.jpg"))!
        let rect=CGRect(x:0,y:0,width:1280,height:720)
        var pair=CIImage(color:.black).cropped(to:rect)
        for (x,height) in [(310.0,0.94),(940.0,0.92)] {
            let k=height*rect.height/photo.extent.height
            let placed=photo.transformed(by:.init(scaleX:k,y:k))
                .transformed(by:.init(translationX:x-photo.extent.width*k/2,y:0))
            pair=placed.composited(over:pair)
        }
        let image=ScanChecks.buffer(1280,720,kCVPixelFormatType_32BGRA)
        CIContext().render(pair.cropped(to:rect),to:image)
        let f=try PoseDetector().detect(image,time:1)
        precondition(f.crowd.count==2 && f.subjectID==f.crowd.first?.id)
        precondition(f.mask==nil && f.spatial==nil && f.face==nil && f.head==nil)
        let session=Session()
        session.transition(.live)
        defer {session.transition(.off)}
        session.accept(f)
        let view=session.exposure
        guard let first=view.rig,view.others.count==1 else {preconditionFailure("Missing crowd rig")}
        let centers=[first,view.others[0]].map{$0.pixel($0.transforms[0],0,1315).x}.sorted()
        precondition(abs(centers[0]-310)<40 && abs(centers[1]-940)<40)
        print("PASS Vision pair with independent fits",centers)
        checkDetailMerging()

        // Four independently placed, small, dim figures. Full-frame Vision
        // found four partial charts here but only one produced a usable rig.
        var distant = CIImage(color:.black).cropped(to:rect)
        let targets = [160.0, 480, 800, 1120]
        for x in targets {
            let k = 190 / photo.extent.height
            let actor = photo.transformed(by:.init(scaleX:k, y:k))
                .transformed(by:.init(translationX:x-photo.extent.width*k/2, y:245))
                .applyingFilter("CIExposureAdjust", parameters:["inputEV":-4.0])
            distant = actor.composited(over:distant)
        }
        CIContext().render(distant.cropped(to:rect), to:image)
        let group = try PoseDetector().detect(image, time:1)
        let fresh = Session()
        fresh.transition(.live)
        defer { fresh.transition(.off) }
        fresh.accept(group)
        let scene = fresh.exposure
        let positions = ([scene.rig].compactMap { $0 } + scene.others)
            .map { $0.pixel($0.transforms[0], 0, 1315).x }.sorted()
        precondition(Set(group.crowd.map { $0.id }).count == targets.count)
        precondition(positions.count == targets.count && zip(positions, targets).allSatisfy { abs(Double($0) - $1) < 30 })
        print("PASS distant Vision group", positions)
    }

    private static func checkDetailMerging() {
        let size = CGSize(width:1280, height:720)
        let left = CGRect(x:0, y:0, width:736, height:720)
        let right = CGRect(x:544, y:0, width:736, height:720)
        func person(_ x: Double, span: Double = 44, confidence: Double = 0.9) -> BodyDetail.Chart {
            func p(_ dx: Double, _ dy: Double) -> Landmark {
                Landmark(x:(x+dx*span)/1280, y:(240+dy*span)/720, confidence:confidence)
            }
            return ["left_shoulder":p(0.5,0), "right_shoulder":p(-0.5,0),
                    "left_hip":p(0.35,1.5), "right_hip":p(-0.35,1.5)]
        }
        let center = person(640), near = person(300, span:120)
        precondition(!BodyDetail.needed([near], faces:1, size:size))
        precondition(BodyDetail.needed([near], faces:2, size:size))
        precondition(BodyDetail.needed([center], faces:0, size:size))
        precondition(!BodyDetail.needed([], faces:0, size:CGSize(width:720, height:1280)))
        var weak = person(633, confidence:0.35)
        weak["left_wrist"] = Landmark(x:0.6, y:0.9, confidence:1)
        var charts = [near, weak]
        BodyDetail.merge([person(305), center, person(722)], tile:left, into:&charts, size:size)
        // No carry-over of an unconfirmed limb, protected foreground, and
        // no new person at the cut edge until the other side confirms it.
        precondition(charts == [near, center])
        BodyDetail.merge([person(642, confidence:0.6), person(722)], tile:right, into:&charts, size:size)
        precondition(charts == [near, center, person(722)])
        var crop = person(910)
        crop["left_hip"] = nil
        BodyDetail.merge([crop, person(1020, confidence:0.28)], tile:right, into:&charts, size:size)
        precondition(charts == [near, center, person(722)])
        let close = [person(610), person(640)]
        charts = close
        BodyDetail.merge([person(625)], tile:left, into:&charts, size:size)
        precondition(charts == close)
    }

    static func checkLight(_ save:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        checkVideoPulse()
        checkHeartSensor()
        let plain="1000\n980\n1020\n"
        let file=IntervalReplay(plain,start:10)!
        precondition(file.last(at:10.99)==nil && file.last(at:11)?.bpm==60)
        precondition(file.intensity(at:11.05)>0.5 && file.last(at:14)==nil)
        let raw="time,Live IBI (ms)\r\n"+String(repeating:"0,1000\r\n1,980\r\n",count:20)
        let valid=IntervalReplay(raw,start:0)!
        precondition(abs(valid.last(at:37)!.rmssd! - 20)<1e-6)
        for bad in ["","1000\n\n990","0.86\n0.92","1000\nNaN","Sampled IBI\n890\n900","time,bpm\n0,60\n1,61",
                    "1000\n?\n900","1000,1100\n1050,1000","rr,ibi\n800,800\n801,801"] {
            precondition(IntervalReplay(bad,start:0)==nil)
        }
        let session=Session()
        precondition(session.pulseSource == .off && !session.running)
        session.selectPulse(.replay,replay:valid)
        session.selectPulse(.video)
        precondition(!session.running && session.pulseValues.rmssd==nil && session.pulseValues.bpm==nil)
        session.selectPulse(.off)
        session.voice=false
        session.begin(.planes)
        session.move(2)
        session.positionPlane(0.3)
        precondition(session.practice?.paused==true && session.practice?.fraction==0.3)
        session.finish()

        var p=Practice(.focus)
        var e=Exposure(plate:.radiant)
        let w=720,h=900
        var counts=[Int]()
        for (index,cue) in p.cues.enumerated() where cue.stage.isSlice {
            p.jump(index)
            p.positionPlane(0.5)
            e.illumination=p.light(depth:0.82)
            precondition(e.illumination.sheet != nil && e.illumination.strength==0)
            let mid=try save("section-"+cue.title+"-\(index)",e,w,h)
            let lit=mid.indices.filter{mid[$0] & 255 > 40}
            counts.append(lit.count)
            precondition(lit.count>100)
            var bright=e
            bright.power=2.3
            bright.illumination.pulse=1
            let again=try save(nil,bright,w,h)
            precondition(mid==again)
            if cue.stage == .down {
                // Prove a horizontal cut is localized at its physical height,
                // and that moving the sheet moves the section down the body.
                let top=lit.first!/w,bottom=lit.last!/w
                precondition(bottom-top<28)
                p.positionPlane(0.79)
                e.illumination=p.light(depth:0.82)
                let low=try save(nil,e,w,h)
                let first=low.firstIndex{$0 & 255 > 40}!
                precondition(first/w>bottom+130)
            }
        }
        precondition(counts.count==8 && counts[0]==counts[1] && counts[2]==counts[3] && counts[4]==counts[5])
        // Losing the skeleton must not expose the camera behind the slice.
        var buffer:CVPixelBuffer?
        let attr=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any],
                  kCVPixelBufferMetalCompatibilityKey as String:true] as CFDictionary
        precondition(CVPixelBufferCreate(nil,192,224,kCVPixelFormatType_32BGRA,attr,&buffer)==0)
        let image=buffer!
        CVPixelBufferLockBaseAddress(image,[])
        memset(CVPixelBufferGetBaseAddress(image)!,240,CVPixelBufferGetBytesPerRow(image)*224)
        CVPixelBufferUnlockBaseAddress(image,[])
        var lost=Exposure(frame:PoseFrame(pixelBuffer:image,time:0,personCount:0,joints:[:]),
                          plate:.radiant,look:.room,idle:false)
        lost.illumination=e.illumination
        let blackout=try save(nil,lost,192,224)
        precondition(blackout.allSatisfy{$0 & 0x00ffffff < 0x101010})
        let dark=Exposure(plate:.radiant)
        var bright=dark
        bright.illumination.pulse=1
        let off=try save(nil,dark,w,h),on=try save(nil,bright,w,h)
        let changed=zip(off,on).filter{$0 != $1}.count
        precondition(changed>400 && changed<w*h/3)
        print("PASS local pulse, replay, opt-in and eight isolated sections",counts,changed)
    }

    /// Spin the entire model, without asking a human neck to turn 180 degrees.
    /// The blank frame supplies viewport dimensions for the normal live projection.
    static func backChecks(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        let width=1120,height=1280
        var buffer:CVPixelBuffer?
        let attributes=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any],
                        kCVPixelBufferMetalCompatibilityKey as String:true] as CFDictionary
        precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,attributes,&buffer)==0)
        let surface=buffer!
        precondition(CVPixelBufferLockBaseAddress(surface,[])==0)
        memset(CVPixelBufferGetBaseAddress(surface)!,12,CVPixelBufferGetBytesPerRow(surface)*height)
        CVPixelBufferUnlockBaseAddress(surface,[])
        let frame=PoseFrame(pixelBuffer:surface,time:0,personCount:1,joints:[:])
        let basis=Projection(origin:V2(560,890),right:V2(2.5,0),down:V2(0,2.5))
        func portrait(_ yaw:Float)->Exposure {
            let model=Rig(basis,map:nil,trim:Trim(),plate:.back,idle:true,yaw:yaw)
            return Exposure(frame:frame,rig:model,plate:.back,look:.cast,idle:false,liveFacing:ViewFacing(yaw:yaw))
        }
        let front=portrait(0)
        var plain=front
        plain.spectrum=false
        let turn=portrait(.pi/4),profile=portrait(.pi/2),rear=portrait(.pi)
        let a=try draw("back-front",front,width,height)
        _=try draw("back-front-natural",plain,width,height)
        _=try draw("back-turn",turn,width,height)
        let b=try draw("back-profile",profile,width,height)
        let c=try draw("back-posterior",rear,width,height)

        let parts=front.rig!.transforms
        precondition(parts.count>174)
        for id in [1,174] {
            precondition(parts[id].active && parts[id].ink.w>0 && parts[id].ink.w<1,
                         "Expected translucent skull and galea")
        }
        let pearl=parts[174].ink
        precondition(max(pearl.x,pearl.y,pearl.z)-min(pearl.x,pearl.y,pearl.z)<0.3)
        // Remove each region from the actual composition. A nonempty buffer or
        // a valid mesh alone cannot catch a missing pass or an occluded scalp.
        func contribution(_ ids:[Int],_ view:Exposure,_ original:[UInt32]) throws {
            var omitted=view
            for id in ids {omitted.rig!.transforms[id].ink.w=0}
            let control=try draw(nil,omitted,width,height)
            var changed=0
            for i in 0..<(width*540) where original[i] != control[i] {changed+=1}
            print("Back cranial groups",ids,"visible pixels",changed)
            precondition(changed>400,"Missing cranial surface \(ids)")
        }
        try contribution([173],front,a)
        try contribution([170,171],profile,b)
        try contribution([174],profile,b)
        try contribution([172],rear,c)

        // Isolate the neck so occasional cool bone highlights and the dark
        // backdrop cannot masquerade as a blue muscle in either palette.
        for var view in [front,plain] {
            for id in parts.indices where id != 133 && id != 134 {view.rig!.transforms[id].ink.w=0}
            let pixels=try draw(nil,view,width,height)
            var warm=0,cool=0
            for pixel in pixels {
                let r=Int(pixel>>16&255),b=Int(pixel&255)
                if r>b+20 {warm+=1}
                if b>r+20 {cool+=1}
            }
            precondition(warm>3000 && warm>cool*3,"Neck lost its warm muscle color")
        }
        print("PASS Back scalp visibility and neck color in both palettes")
    }

    /// Measure the emergent cone in the final mirrored image, independent
    /// of the renderer's lens uniforms. Use blank synthetic camera planes.
    static func domeChecks(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
        let views:[(String,Int,Int,Float,Float)]=[
            ("front",1280,960,1.32,0),("profile",1280,960,1.32,.pi/2),
            ("close",810,840,2.12,0),("oblique",960,840,1.15,-0.8)
        ]
        for (name,w,h,k,yaw) in views {
            // A narrow feed leaves side margins. The outgoing light must
            // pass through both the silhouette and the image boundary.
            let width=name=="oblique" ? 420:w
            let buffer=ScanChecks.buffer(width,h,kCVPixelFormatType_32BGRA)
            precondition(CVPixelBufferLockBaseAddress(buffer,[])==0)
            memset(CVPixelBufferGetBaseAddress(buffer)!,12,CVPixelBufferGetBytesPerRow(buffer)*h)
            CVPixelBufferUnlockBaseAddress(buffer,[])
            let frame=PoseFrame(pixelBuffer:buffer,time:0,personCount:1,joints:[:])
            let right=V2(1,0),up=V2(0,-1)
            let origin=V2(Float(width)*0.5,Float(h)*(name=="close" ? 0.82:0.75))
            let pose=Projection(origin:origin,right:k*right,down:(-k)*up)
            var model=Rig(pose,map:nil,trim:Trim(),plate:.radiant,idle:true,yaw:yaw)
            if name=="oblique" {
                model.transforms[1].side.z=0.78
                model.finishSurfaces(.radiant)
            }
            var e=Exposure(frame:frame,rig:model,plate:.radiant,look:.cast,idle:false)
            let size=V2(Float(w),Float(h)),src=V2(Float(width),Float(h))
            e.paired=name=="oblique"
            e.illumination=Practice(.room).light(depth:0.82)
            let initial=e.framing(size,src)
            var step=Practice(.opening)
            step.advance(4,speaking:false)
            e.illumination=step.light(depth:0.82)
            let half=name=="front" ? try draw("dome-half",e,w,h):nil
            step.advance(5,speaking:false)
            e.illumination=step.light(depth:0.82)
            let pixels=try draw("dome-"+name,e,w,h)
            let lift:Float=name=="oblique" ? 0.78:1
            let tip=model.pixel(model.transforms[1],-0.65,1518+120*lift,y:-79)
            let heart=model.pixel(model.transforms[2],-0.65,1224,y:-83)
            let layout=e.framing(size,src)
            precondition(initial.k==layout.k && initial.offset==layout.offset)
            let focus=layout.offset+layout.k*V2(heart.x,tip.y)
            precondition(focus.y>size.x*0.5/tan(80*Float.pi/180))
            e.illumination.alignment=0
            let moving=name=="front" ? try draw("dome-moving",e,w,h):nil
            e.illumination.alignment=1
            func sample(_ image:[UInt32],_ delta:V2)->UInt32 {
                let p=focus+delta
                let x=w-1-Int(p.x),y=Int(p.y)
                precondition((0..<w).contains(x) && (0..<h).contains(y))
                return image[y*w+x]
            }
            for sign:Float in [-1,1] {
                func edge(_ image:[UInt32],_ start:Int)->Float {
                    for i in stride(from:356,through:start*4,by:-1) {
                        let angle=Float(i)*Float.pi/720
                        let ray=up*cos(angle)+right*(sign*sin(angle))
                        let r=sample(image,ray*(name=="close" ? 200:280))>>16 & 255
                        if r>75 {return Float(i)/4}
                    }
                    return 0
                }
                let degrees=edge(pixels,70)
                print("Dome",name,sign,degrees)
                precondition(abs(degrees-80)<1.5)
                if let half {precondition(abs(edge(half,30)-41)<3)}
                if let moving {precondition(edge(moving,30)==0)}
            }
            // A clear, cool specular edge should track the top of the
            // cranium even when the height above the eyes is corrected.
            let crown=sample(pixels,V2((tip.x-heart.x)*layout.k,0))
            precondition(crown & 255 > 205)
            if name=="front" {
                step.toggle()
                step.advance(5,speaking:false)
                precondition(step.light(depth:0.82).lens==1 && step.elapsed==9)
                e.power=0
                let dark=try draw(nil,e,w,h)
                e.illumination.lens=0
                let control=try draw(nil,e,w,h)
                precondition(dark==control)
            }
        }
        print("PASS Dome aperture, crown registration and unlit control")
    }

    static func main() throws {
        let args=CommandLine.arguments
        if args.dropFirst().first=="--ankles" {
            guard args.count==3 || (args.count==4 && args[3]=="--split") else {
                fatalError("Expected --ankles file [--split]")
            }
            try HathaChecks.ankles(URL(fileURLWithPath:args[2]),split:args.count==4)
            return
        }
        if args.dropFirst().first=="--wrists" {
            guard args.count==5,let index=Int(args[4]),(0..<48).contains(index),
                  args[3]=="reach" || (args[3]=="gap" && index%6<2) else {
                fatalError("Expected --wrists file reach|gap index (gap uses the first pair per rig)")
            }
            let test=HathaChecks.Wrist(index:index,gap:args[3]=="gap")
            try test.run(URL(fileURLWithPath:args[2]))
            return
        }
        if args.dropFirst().first=="--hatha" {
            guard (6...7).contains(args.count),let shard=Int(args[3]),
                  let count=Int(args[4]),let seed=UInt64(args[5]) else {
                fatalError("Expected --hatha folder shard count seed [trial]")
            }
            try HathaChecks.sweep(URL(fileURLWithPath:args[2]),shard:shard,count:count,
                                  seed:seed,only:args.count==7 ? args[6]:nil)
            return
        }
        let crowdOnly=ProcessInfo.processInfo.environment["MIRROR_CROWD_ONLY"]=="1"
        if !crowdOnly && ProcessInfo.processInfo.environment["MIRROR_BACK_ONLY"] != "1" {
            checkExpression()
            checkPairedHead()
            checkRearTurns()
            checkAxisContinuity()
            checkHeadingRecovery()
            checkLimbMotion()
            checkPairedReach()
            checkCoveredShoulder()
            checkShirtRange()
            try BrainChecks.main()
            checkCropContinuity()
            checkTurnScan()
            checkSweepSession()
            checkSideGuide()
            checkMacRock()
            checkMacLevel()
            checkPairedClose()
            checkArmSweep()
            checkOptics()
            checkProfileStability()
            checkHinge()
            checkObliqueBend()
            checkPairedBend()
            checkAxisPerspective()
            checkSweepReference()
            checkLegContinuity()
            checkLegOcclusion()
            checkCrossedArms()
            try HathaChecks.run(URL(fileURLWithPath:CommandLine.arguments[3]))
            checkSensorRig()
            checkSensorImages()
            checkSensorSession()
            PairedChecks.run()
        }
        let resources=URL(fileURLWithPath:args[1],isDirectory:true)
        let fixtures=URL(fileURLWithPath:args[2],isDirectory:true)
        let out=URL(fileURLWithPath:args[3],isDirectory:true)
        let r=try Renderer(resources:resources)
        @discardableResult func save(_ name:String?,_ e:Exposure,_ width:Int,_ height:Int) throws -> [UInt32] {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
            d.storageMode = .shared
            d.usage = [.renderTarget,.shaderRead]
            let img=r.device.makeTexture(descriptor:d)!
            try r.render(e,to:img,wait:true)
            var pixels=[UInt32](repeating:0,count:width*height)
            pixels.withUnsafeMutableBytes { img.getBytes($0.baseAddress!,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0) }
            guard let name else {return pixels}
            let data=pixels.withUnsafeBytes{Data($0)}
            let cs=CGColorSpace(name:CGColorSpace.sRGB)!
            let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:cs,
                              bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                              provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            let dest=CGImageDestinationCreateWithURL(out.appendingPathComponent(name+".png") as CFURL,"public.png" as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image,nil)
            precondition(CGImageDestinationFinalize(dest))
            return pixels
        }
        if ProcessInfo.processInfo.environment["MIRROR_BACK_ONLY"] != "1" {
            try checkCrowd(save)
            checkCrowdPair()
            checkCrowdPlacement()
            checkCrowdLens()
            checkCrowdReach()
            checkDarkMeter()
            try checkGroupDetection(fixtures)
        }
        if crowdOnly {return}
        try backChecks(save)
        if ProcessInfo.processInfo.environment["MIRROR_BACK_ONLY"]=="1" {return}
        try checkAtlas(save)
        try checkLight(save)
        try domeChecks(save)
        try checkReach(save)
        try checkPerspective(save,resources:resources)
        try checkForwardReach(save)
        let portrait=pairedPortrait()
        try save("paired-head-front",portrait.0,540,620)
        try save("paired-head-profile",portrait.1,540,620)
        Articulation.check()
        PracticeChecks.check()
        let ctx=CIContext(options:[.cacheIntermediates:false])
        let detector=PoseDetector()
        func pose(_ file:String, crop:Int=0) throws -> PoseFrame {
            var image=CIImage(contentsOf:fixtures.appendingPathComponent(file+".jpg"))!
            if crop>0 {
                let top=image.extent.height-CGFloat(crop)
                image=image.cropped(to:CGRect(x:0,y:top,width:image.extent.width,height:CGFloat(crop)))
                    .transformed(by:.init(translationX:0,y:-top))
            }
            var b:CVPixelBuffer?
            let attr:[String:Any]=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any],kCVPixelBufferMetalCompatibilityKey as String:true]
            precondition(CVPixelBufferCreate(nil,Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA,attr as CFDictionary,&b)==0)
            ctx.render(image,to:b!)
            return try detector.detect(b!,time:ProcessInfo.processInfo.systemUptime)
        }
        let s=Session()
        for p in Plate.allCases {
            s.plate=p
            if p == .back {precondition(s.exposure.facing == .back)}
            try save(p.rawValue,s.exposure,780,850)
        }
        do {
            var e=Exposure(plate:.radiant)
            var shots=[[UInt32]]()
            for aim in Bearing.allCases {
                e.illumination=Illumination(aim,yaw:0.76,pitch:0.38)
                shots.append(try save("light-"+aim.rawValue,e,660,810))
            }
            func delta(_ i:Int,_ j:Int)->Int {zip(shots[i],shots[j]).filter{$0 != $1}.count}
            precondition(delta(1,3)>2400 && delta(2,4)>2400 && delta(0,6)>2400)
            var p=Practice(.opening)
            p.jump(p.index+1)
            p.advance(15,speaking:false)
            e.illumination=p.light(depth:0.82)
            let surround=try save("surround",e,860,1060)
            e.illumination.alignment=0
            let soft=try save(nil,e,860,1060)
            precondition(zip(surround,soft).filter{$0 != $1}.count>1500)
            e.illumination.alignment=1
            e.plate = .breath
            e.excursion = -0.75
            let a=try save("exhale",e,710,750)
            e.excursion=0.75
            let b=try save("inhale",e,710,750)
            precondition(zip(a,b).filter{$0 != $1}.count>1500)
            print("PASS rendered light steering and moving thorax")
        }
        let spatial=SpatialDetector()
        var t=0
        for (file,crop,name,plate,w,h) in [("male_full_height_hands",0,"standing",Plate.whole,840,1240),
                                           ("male_full_height_hands",560,"chest",.torso,1050,900),
                                           ("laptop720b",0,"desk",.heart,1280,720),
                                           ("pose",0,"lunge",.bones,1280,860),
                                           ("portrait",0,"portrait",.whole,820,1024)] {
            let f=try pose(file,crop:crop)
            s.transition(.live)
            s.accept(f)
            s.plate=plate

            print(name,f.width,f.height,f.joints.count,s.status)
            precondition(s.activeFit != nil)
            let a=try save(name,s.exposure,w,h)
            if name=="lunge" || name=="standing" {
                var replay=f
                replay.spatial=spatial.measure(f.pixelBuffer,joints:f.joints,people:1,time:f.time)
                precondition(replay.spatial != nil)
                let volume=Session()
                volume.transition(.live)
                volume.plate = .bones
                volume.accept(replay)
                try save(name+"-spatial",volume.exposure,w,h)
                volume.guides=true
                try save(name+"-spatial-guides",volume.exposure,w,h)
                volume.guides=false
                print(name,"spatial",replay.spatial!.torsoYaw,replay.spatial!.pelvisYaw,replay.spatial!.pitch)
                volume.plate = .radiant
                try save(name+"-light",volume.exposure,w,h)
                volume.stop()
            }
            if name=="lunge" {try save("Lunge-Bones",s.exposure,1600,1067)}
            s.plate = .radiant
            let lit=try save(name+"-Radiance",s.exposure,w,h)
            s.power=0
            let dark=try save(name+"-unlit",s.exposure,w,h)
            precondition(zip(lit,dark).filter{$0 != $1}.count>500)
            s.power=1
            if name=="lunge" {
                try save("Lunge-Fit",s.exposure,1600,1067)
                Articulation.lunge(s.exposure.rig!)
            }
            if name=="portrait" {
                let close=Session()
                close.transition(.live);close.plate = .head
                close.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:0,joints:[:],mask:f.mask,face:f.face,head:f.head))
                precondition(close.exposure.rig?.transforms[1].active==true)
                precondition(close.exposure.rig?.transforms[0].ink.w==0)
                try save("face-only",close.exposure,820,1024)
                close.stop()
            }
            do {
                s.plate = .head
                try save(name+"-Head",s.exposure,w,h)
            }
            s.plate=plate

            for look in Look.allCases {
                s.look=look
                try save(name+"-"+look.label,s.exposure,w,h)
            }
            s.look = .glass
            // These front-facing fixtures have the wearer's left shoulder
            // at larger x in the original camera coordinates.
            let marks=s.exposure.rig!.guides
            precondition(marks[1].x>marks[0].x)
            if name=="chest" || name=="lunge" {
                s.plate = .back
                try save(name+"-blades",s.exposure,w,h)
                s.guides=true
                try save(name+"-palpation",s.exposure,w,h)
                s.guides=false;s.plate=plate
            }
            if name=="desk" || name=="chest" || name=="portrait" {
                s.plate = .whole
                try save(name+"-Whole",s.exposure,w,h)
                if name=="desk" {
                    try Articulation.desk(s.exposure.rig!,resources)
                    // A second with shoulders visible should produce a reusable
                    // profile. Exercise this on an isolated, in-memory session.
                    let trial=Session()
                    trial.transition(.live);trial.accept(f);trial.calibrate(frontOnly:true)
                    for i in 1...52 {
                        trial.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+Double(i)/30,
                            personCount:f.personCount,joints:f.joints,mask:f.mask,face:f.face,head:f.head))
                    }
                    precondition(trial.calibrated)
                    try Articulation.desk(trial.exposure.rig!,resources)
                    trial.forget()
                    precondition(!trial.calibrated)
                    trial.stop()
                }
                s.plate=plate
            }
            s.guides=true
            try save(name+"-guides",s.exposure,w,h)
            s.guides=false
            s.visible=false
            let plain=try save(name+"-plain",s.exposure,w,h)
            if name=="desk" {try checkLiveFacing(s.exposure,plain,save)}
            // Compare against the same shell and lighting without any anatomy.
            var control=s.exposure
            control.rig=nil;control.opacity=0.95
            let shell=try save(name+"-shell",control,w,h)
            let affected=zip(shell,a).filter{$0 != $1}.count
            print("Tissue pixels",affected)
            precondition(affected>1000)
            s.visible=true
            s.magnify()
            precondition(s.focus != nil)
            try save(name+"-zoom",s.exposure,w,h)
            // Drag and pin in displayed coordinates, including letterboxing.

            let viewport=V2(Float(w),Float(h)),src=V2(Float(f.width),Float(f.height))
            let size=CGSize(width:w,height:h)
            let layout=Framing(view:viewport,source:src,focus:s.focus)
            let start=CGPoint(x:w/2,y:h/2)
            let dragSign:Float=s.exposure.facing == .mirror ? -1:1
            let before=s.exposure.rig!.guides[2]
            s.drag(start:start,translation:CGSize(width:20,height:10),in:size)
            s.endDrag()
            let moved=s.exposure.rig!.guides[2]
            precondition(simd_distance((moved-before)*layout.k,V2(20*dragSign,10))<0.01)
            s.reset()
            s.pin()
            precondition(s.fixed != nil)
            let markers=s.exposure.rig!.guides
            let plainLayout=Framing(view:viewport,source:src,focus:nil)
            let ring=markers[1]*plainLayout.k+plainLayout.offset
            let reflect=s.exposure.facing == .mirror
            let screenX=reflect ? Float(w)-ring.x:ring.x
            s.drag(start:CGPoint(x:CGFloat(screenX),y:CGFloat(ring.y)),translation:CGSize(width:6,height:11),in:size)
            s.endDrag()
            let after=s.exposure.rig!.guides
            precondition(simd_distance(after[0],markers[0])<0.01)
            precondition(simd_distance((after[1]-markers[1])*plainLayout.k,V2(reflect ? -6:6,11))<0.01)
            s.reset()
            precondition(s.fixed==nil && s.focus==nil && s.trim==Trim())
            s.freeze()
            let blank=PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.1,personCount:0,joints:[:])
            s.accept(blank)
            precondition(s.held && s.activeFit != nil)
            s.freeze()
            s.accept(blank)
            // The display is allowed to bridge a missing pose, then releases it.
            s.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.65,personCount:0,joints:[:]))
            precondition(s.exposure.rig==nil)
            s.pin()
            precondition(s.fixed != nil && s.exposure.rig != nil)
            s.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.70,personCount:2,joints:[:]))
            precondition(s.fixed==nil && s.exposure.rig==nil && !s.canPin)
            s.expire(at:f.time+1.7)
            precondition(!s.hasFrame)
            s.stop()
            precondition(!s.hasFrame && s.state == .off)
            t+=1
        }
        print("Passed all",Plate.allCases.count,"plates and",t,"camera fixtures")
    }
}
