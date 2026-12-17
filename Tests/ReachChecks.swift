import CoreVideo
import Foundation
import simd

// Same sensor, elbow and wrist. Only the apparent size of the splayed
// hand changes. An isolated foreground pass separates arm width from the
// growing palm, with the normal compositing pass saved for visual review.
func checkReach(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
    let w=1280,h=890,k:Float=1.28
    let pixels=ScanChecks.buffer(w,h,kCVPixelFormatType_32BGRA)
    precondition(CVPixelBufferLockBaseAddress(pixels,[])==0)
    memset(CVPixelBufferGetBaseAddress(pixels)!,12,CVPixelBufferGetBytesPerRow(pixels)*h)
    CVPixelBufferUnlockBaseAddress(pixels,[])
    let elbow=V2(436,642),wrist=V2(327,491)
    let p=Projection(origin:V2(785,426),right:V2(k,0),down:V2(0,k))
    var joints=[String:Landmark]()
    func mark(_ name:String,_ pt:V2) {
        joints[name]=Landmark(x:Double(pt.x)/Double(w),y:Double(pt.y)/Double(h),confidence:0.98)
    }
    mark("right_shoulder",p.at(-160,1315));mark("left_shoulder",p.at(160,1315))
    mark("right_elbow",elbow);mark("right_wrist",wrist)
    mark("left_elbow",V2(1080,708));mark("left_wrist",V2(1125,881))
    mark("left_eye",p.at(30,1518));mark("right_eye",p.at(-30,1518));mark("nose",p.at(0,1499))
    let fan:[V2]=[
        .zero,V2(23,-25),V2(49,-43),V2(73,-57),V2(96,-65),
        V2(23,-86),V2(37,-124),V2(45,-146),V2(53,-166),
        V2(0,-91),V2(0,-134),V2(0,-160),V2(0,-182),
        V2(-19,-86),V2(-31,-125),V2(-38,-148),V2(-45,-168),
        V2(-37,-76),V2(-54,-103),V2(-66,-119),V2(-80,-133)]
    func render(_ plate:Plate,_ size:Float) throws -> (width:Float,palm:Float,image:[UInt32]) {
        var ends=ExtremityPose()
        ends.hands[0] = .init(points:fan.map{wrist+$0*k*size})
        let map=PoseMap(frameSize:V2(Float(w),Float(h)),joints:joints,extremities:ends)
        let frame=PoseFrame(pixelBuffer:pixels,time:1,personCount:1,joints:joints,extremities:ends)
        let rig=Rig(p,map:map,trim:Trim(),plate:plate)
        let arm=rig.transforms[12],hand=rig.transforms[14]
        precondition(arm.active && hand.active && (30...48).allSatisfy{rig.transforms[$0].active})
        precondition(simd_distance(arm.point(-212,1040,y:-69),elbow)<0.5)
        precondition(simd_distance(arm.point(-252,810,y:-116),wrist)<0.5)
        precondition(simd_distance(hand.point(-252,810,y:-116),wrist)<0.5)
        var view=Exposure(frame:frame,rig:rig,plate:plate,look:.cast,idle:false)
        let image=try draw("reach-"+plate.rawValue+(size==1 ? "-far":"-near"),view,w,h)
        for i in rig.transforms.indices where i != 12 && i != 145 {view.rig!.transforms[i].ink.w=0}
        let isolated=try draw(nil,view,w,h)
        let axis=wrist-elbow,n=perpendicular(unit(axis))
        var widths=[Float]()
        for i in 50...76 {
            let center=elbow+axis*(Float(i)/100)
            var extent=0
            for d in -115...115 {
                let q=center+n*Float(d)
                let pixel=isolated[Int(q.y)*w+w-1-Int(q.x)]
                if (pixel>>16)&255>36 {extent+=1}
            }
            widths.append(Float(extent))
        }
        let row=Int(wrist.y-65*k*size)*w,center=w-1-Int(wrist.x),r=Int(112*k*size)
        let palm=((center-r)...(center+r)).filter { (image[row+$0]>>16)&255>36 }
        precondition(!palm.isEmpty)
        return (widths.sorted()[widths.count/2],Float(palm.last!-palm.first!),image)
    }
    var grew=true,tendons=[UInt32]()
    for plate in [Plate.muscle,.bones,.back] {
        let far=try render(plate,1),near=try render(plate,1.8)
        let growth=near.width/far.width
        print("Reach",plate.rawValue,"forearm pixels",far.width,near.width,"gain",growth,"palm",near.palm/far.palm)
        precondition(abs(near.palm/far.palm-1.8)<0.12)
        for y in 400..<800 {
            let chest=(y*w+380)..<(y*w+590)
            precondition(far.image[chest]==near.image[chest],"Local reach scaled the chest")
        }
        if plate == .muscle {tendons=near.image}
        else if plate == .bones {
            // Above the knuckles, orange tendon pixels should follow the
            // spread phalanges instead of continuing up in a rigid fan.
            var orange=0,aligned=0
            for y in 70...235 {for x in 795...1140 {
                let i=y*w+x,c=tendons[i],red=(c>>16)&255
                if red>41 && red>(c&255)+18 {
                    orange+=1
                    if (-5...5).contains(where:{(near.image[i+$0]>>16)&255>36}) {aligned+=1}
                }
            }}
            print("Reach tendon pixels near fingers",aligned,"of",orange)
            precondition(orange>800 && aligned>orange*4/5,"Splayed tendons escaped the finger bones")
        }
        if !(far.width>12 && growth>1.15 && growth<1.90) {grew=false}
    }
    precondition(grew,"Forearm did not follow near hand")

    // Replay through the session too. A direct Rig test would miss a
    // dropped hand observation between camera ingest and temporal fitting.
    let session=Session()
    session.transition(.live)
    session.plate = .back
    var peak:Float=1,previous:Float=1
    for tick in 0...72 {
        let size:Float=1.4-0.4*cos(Float.pi*Float(tick)/36)
        var ends=ExtremityPose()
        if tick != 37 {ends.hands[0] = .init(points:fan.map{wrist+$0*k*size})}
        session.accept(PoseFrame(pixelBuffer:pixels,time:1+Double(tick)/30,
                                 personCount:1,joints:joints,extremities:ends))
        guard let model=session.exposure.rig else {fatalError("Lost cropped reach")}
        let current=model.reach[0].y
        peak=max(peak,current)
        precondition(abs(current-previous)<0.23 && model.reach[1].y==1)
        precondition(model.reach==session.exposure.rig?.reach,"Redrawing changed reach")
        previous=current
    }
    session.transition(.off)
    print("Reach session • peak and return",peak,previous)
    precondition(peak>1.5 && previous<1.12,"Lost approach or retained a stale wrist size")

    // Compare each group against the full muscle pass. Removing the
    // anterior muscles should change the actual raster in all three views.
    for angle:Float in [0,1.18,.pi] {
        let q=Projection(origin:V2(640,163),right:V2(k,0),down:V2(0,k))
        let idle=Rig(q,map:nil,trim:Trim(),plate:.back,idle:true,yaw:angle)
        for group in [135,136,143,144,145,146,147,148] {
            var model=idle
            for id in model.transforms.indices where id != group {model.transforms[id].ink.w=0}
            var view=Exposure(frame:PoseFrame(pixelBuffer:pixels,time:1,personCount:1,joints:[:]),
                              rig:model,plate:.back,look:.cast,idle:false)
            let rear=try draw(nil,view,w,h)
            view.plate = .muscle
            view.spectrum=false
            let all=try draw(nil,view,w,h)
            func area(_ px:[UInt32])->Int {px.lazy.filter{($0>>16)&255>36}.count}
            let n=area(rear)
            precondition(n>200 && n+100<area(all),"Missing posterior selection in group \(group)")
        }
    }
}
