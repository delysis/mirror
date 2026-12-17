import AVFoundation
import Foundation
import simd

enum PracticeChecks {
    static func check() {
        for chapter in Chapter.allCases {
            var run=Practice(chapter)
            precondition(run.cue.chapter==chapter)
            let duration=run.remaining
            var visited=0
            while !run.complete {
                let c=run.cue
                if c.effort {
                    precondition(c.duration<7)
                    let next=run.cues[run.index+1]
                    precondition(!next.effort && c.region==next.region && next.duration>=12)
                }
                run.toggle()
                run.advance(12,speaking:false)
                precondition(run.elapsed==0)
                run.toggle()
                run.advance(c.duration+0.1,speaking:true)
                precondition(run.elapsed==c.duration)
                let light=run.light(depth:0.82)
                precondition(light.guided && light.strength.isFinite && light.pitch.isFinite)
                run.advance(0.2,speaking:false)
                visited+=1
                precondition(visited<=run.cues.count)
            }
            precondition(run.remaining<0.001 && run.progress==1 && run.paused)
            run.toggle()
            precondition(!run.complete && !run.paused && run.index==0)
            print("Chapter",chapter.rawValue,"cues",visited,"seconds",duration)
        }
        let s=Session()
        s.voice=false;s.plate = .bones;s.guides=true
        s.begin(.heart)
        precondition(s.plate == .radiant && s.practice != nil && !s.guides)
        s.move(2)
        precondition(s.practice?.cue.aim == .crown)
        s.play();s.move(-1)
        precondition(s.practice?.paused==true && s.practice?.cue.aim == .ahead)
        s.begin(.prayer)
        s.move(100)
        precondition(s.practice?.complete==true)
        s.play()
        precondition(s.practice?.index==0)
        s.finish()
        precondition(s.practice==nil && s.plate == .bones && s.guides)
        var e=Exposure(plate:.radiant)
        let viewport=V2(800,850)
        let layout=Framing(view:viewport,source:viewport,focus:nil)
        let rig=e.setup(viewport).0!
        var hands=Rig(scale:1)
        func palm(_ i:Int,_ target:CameraPoint)->Bone {
            let center=(EndAtlas.wrist[i]+EndAtlas.hand[i][2][1])*0.5
            return .basis(Bone.rotation(0,0,0),.one,pivot:center,target:target,scale:1)
        }
        hands.transforms[14]=palm(0,CameraPoint(390,400,100))
        hands.transforms[15]=palm(1,CameraPoint(410,400,120))
        hands.handAge = .zero
        precondition(palmBand(hands,layout,paired:true) != .zero)
        precondition(palmBand(hands,layout,paired:false) == .zero)
        hands.transforms[15]=palm(1,CameraPoint(410,400,550))
        precondition(palmBand(hands,layout,paired:true) == .zero)
        func visibility(_ p:Practice)->Float {
            CrownLens(rig,layout,p.light(depth:0.82)).visibility
        }
        var opening=Practice(.opening)
        precondition(opening.cue.stage == .widen && visibility(opening)==0)
        opening.advance(8,speaking:false)
        precondition(visibility(opening)==1)
        let full=opening.light(depth:0.82)
        precondition(CrownLens(nil,layout,full).visibility==0)
        precondition(CrownLens(Rig(scale:1),layout,full).visibility==0)
        // A cone that fits only the cropped test portrait would be clipped
        // in the normal full-length atlas. Keep the score's framing stable.
        let window=V2(1210,685)
        var atlas=Exposure(plate:.radiant)
        atlas.illumination=Practice(.heart).light(depth:0.82)
        let before=atlas.setup(window).0!
        atlas.illumination=full
        let during=atlas.setup(window).0!
        precondition(before.scale==during.scale && before.transforms[1].baseX==during.transforms[1].baseX)
        let lens=CrownLens(during,Framing(view:window,source:window,focus:nil),full)
        precondition(lens.center.y+lens.vault.y>window.x*0.5/tan(80*Float.pi/180))
        precondition(simd_distance(full.origin([]),CameraPoint(-0.65,-83,1224))<0.01)
        precondition(Practice(.prayer).light(depth:0.82).origin([])==Illumination().origin([]))
        let upright=PillarPose(during,full)!
        precondition(upright.quality>0.99)
        let crown=lens.center+lens.vault
        let lamp=full.position(during,Framing(view:window,source:window,focus:nil))
        let hit=lens.impact(lamp,1)
        precondition(hit.x==lamp.x && abs(hit.y-crown.y)<0.01 && hit.w==1)
        precondition(lens.impact(lamp+V4(2*lens.radius,0,0,0),1).w==0)
        var shifted=during
        // Same frontal pixels, but 10 cm off in depth. A front-only
        // comparison of crown and source would reward the displacement.
        shifted.transforms[1].depth.w+=100
        let miss=PillarPose(shifted,full)!
        precondition(miss.quality==0)
        var response=PillarResponse()
        for i in 1...96 {
            let stamp=Double(i)/12
            response.update(i>36 && i<=60 ? miss:upright,stamp:stamp,now:stamp,dt:1/12)
            if i==36 || i==96 {precondition(response.value>0.97)}
            if i==60 {precondition(response.value<0.01)}
        }
        // Tilt about the crown so the ray keeps hitting the same point.
        // Either position is inside the angular tolerance, but moving
        // back and forth between them should soften the light.
        var swaying=during
        for i in 97...132 {
            swaying.transforms[1]=during.transforms[1].pivoted(crown,i%2==0 ? 0.13:-0.13,.zero)
            let pose=PillarPose(swaying,full)!
            precondition(pose.quality>0.99)
            let stamp=Double(i)/12
            response.update(pose,stamp:stamp,now:stamp,dt:1/12)
        }
        precondition(response.value<0.02)
        var axis=Practice(.heart)
        axis.jump(axis.cues.firstIndex{$0.aim == .axial}!)
        axis.advance(0.5,speaking:false)
        precondition(axis.light(depth:0.82).usesPillar && axis.light(depth:0.82).direction(during).y>0.99)
        opening.jump(opening.index+1)
        precondition(visibility(opening)==1)
        opening.advance(4,speaking:false)
        precondition(visibility(opening)>0 && visibility(opening)<1)
        opening.advance(6,speaking:false)
        precondition(visibility(opening)==0 && opening.light(depth:0.82).usesPillar)
        for chapter in [Chapter.heart,.prayer] {
            var other=Practice(chapter)
            while !other.complete && other.cue.chapter==chapter {
                other.advance(other.cue.duration,speaking:true)
                precondition(visibility(other)==0)
                if chapter == .prayer {precondition(!other.light(depth:0.82).usesPillar)}
                other.jump(other.index+1)
            }
        }
        let center=e.illumination.position(rig,layout)
        let posterior=Illumination(depth:1).position(rig,layout)
        let anterior=Illumination(depth:0).position(rig,layout)
        precondition(abs(anterior.z-posterior.z-23)<0.01 && center.z<anterior.z-18)
        precondition(simd_distance(V2(anterior.x,anterior.y),V2(posterior.x,posterior.y))<0.01)
        let source=V2(460,310)
        let p=Projection(origin:source,right:V2(1,0),down:V2(0,1))
        for angle:Float in [-1.2,-0.66,0,0.66,1.2] {
            let r=Rig(p,map:nil,trim:Trim(),plate:.radiant,idle:true,yaw:angle)
            let a=Illumination(.ahead).direction(r),b=Illumination(.back).direction(r)
            let c=Illumination(.crown).direction(r),d=Illumination(.root).direction(r)
            precondition(abs(a.x-sin(angle))<0.001 && abs(c.y+1)<0.001)
            precondition(abs(a.z+b.z)<0.001 && abs(d.y-1)<0.001)
            e.illumination.depth=1
            let deep=e.illumination.position(r,layout)
            e.illumination.depth=0
            let front=e.illumination.position(r,layout)
            precondition(abs((front.x-deep.x)-23*sin(angle))<0.01)
        }
        excursion()
        print("PASS cue progression, pause, voice barrier, chapter transitions, heart depth and world directions")
    }

    static func excursion() {
        let size=V2(960,720)
        var buffer:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,960,720,kCVPixelFormatType_OneComponent8,nil,&buffer)==0)
        var trace=Excursion()
        func drive(_ index:Int,_ width:Float,_ factor:Float=1,_ oneSide:Bool=false) -> Float {
            let x=480+Int(14*sin(Double(index)*0.13)),span=450*factor
            let p=Projection(origin:V2(Float(x),153),right:V2(span/320,0),down:V2(0,span/320))
            let start=x-Int(span*(oneSide ? 0.41:width/2))
            let end=x+Int(span*width/2)
            let b=buffer!
            CVPixelBufferLockBaseAddress(b,[])
            let data=CVPixelBufferGetBaseAddress(b)!,pitch=CVPixelBufferGetBytesPerRow(b)
            memset(data,0,pitch*720)
            for y in 145..<710 {memset(data+y*pitch+start,255,end-start)}
            CVPixelBufferUnlockBaseAddress(b,[])
            Silhouette.read(b,size:size) {trace.observe($0,projection:p,yaw:0,time:Double(index)/30)}
            return trace.value
        }
        for n in 0..<35 {precondition(abs(drive(n,0.82))<0.02)}
        for n in 35..<65 {_=drive(n,0.854)}
        let inhale=trace.value
        for n in 65..<92 {_=drive(n,0.79)}
        let exhale=trace.value
        for n in 92..<150 {_=drive(n,0.82,0.64)}
        precondition(inhale>0.34 && exhale < -0.38 && abs(trace.value)<0.03)
        for n in 150..<184 {_=drive(n,1.02,0.64,true)}
        precondition(abs(trace.value)<0.04)
        print("PASS bilateral expansion, return, distance reset and single sleeve rejection",inhale,exhale)
    }
}
