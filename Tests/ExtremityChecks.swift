import CoreImage
import Foundation
import simd

@main enum ExtremityChecks {
    static func main() throws {
        let size=V2(1000,1000)
        func mark(_ p:V2)->Landmark { Landmark(x:Double(p.x/size.x),y:Double(p.y/size.y),confidence:0.9) }
        func palm(_ origin:V2,_ side:Int,_ chirality:Int?) -> HandSample {
            let s:Float=side==0 ? -1:1
            var points:[V2?]=[origin]
            for d in 0..<5 {
                for j in 0..<4 {
                    let x:Float=Float(2-d)*s*18 + (d==0 ? Float(j)*s*10:0)
                    let y:Float=d==0 ? 28+Float(j)*21:84+Float(j)*24
                    points.append(origin+V2(x,y))
                }
            }
            return HandSample(points:points,side:chirality)!
        }
        var tracker=ExtremityTracker()
        let base=Projection(origin:V2(500,202),right:V2(1,0),down:V2(0,1))
        for (n,delta) in [Float](arrayLiteral:180,60,10,-10,-60,-180).enumerated() {
            let r=V2(500-delta,520), l=V2(500+delta,525)
            var joints=["right_wrist":mark(r),"left_wrist":mark(l),
                        "left_elbow":mark(V2(585,421)),"right_elbow":mark(V2(415,421))]
            let a=palm(r,0,0),b=palm(l,1,1)
            let ordered=n%2==0 ? [a,b]:[b,a]
            let hands=tracker.update(ordered,joints:&joints,mask:nil,size:size,time:1+Double(n)/30)
            for i in 0...1 {
                let h=hands.hands[i]!
                precondition(simd_distance(h.points[0]!,i==0 ? r:l)<1)
                precondition((h.points[4]!.x-h.points[0]!.x)*(i==0 ? -1:1)>0)
            }
            let map=PoseMap(frameSize:size,joints:joints,extremities:hands)
            let rig=Rig(base,map:map,trim:Trim(),plate:.whole)
            for group in [14,15]+Array(30...67) {
                let b=rig.transforms[group]
                precondition(b.active && b.baseX.x.isFinite && b.side.x.isFinite && b.depth.w.isFinite)
            }
            if n==5 {
                joints["right_wrist"]=mark(r+V2(10,10))
                let gap=tracker.update([],joints:&joints,mask:nil,size:size,time:1.22)
                precondition(simd_distance(gap.hands[0]!.points[0]!,r+V2(10,10))<1)
                let gone=tracker.update([],joints:&joints,mask:nil,size:size,time:1.51)
                precondition(gone.hands.allSatisfy{$0==nil})
            }
        }
        var weak=["right_wrist":mark(V2(290,510)),"left_wrist":mark(V2(710,580))]
        let order=tracker.update([palm(V2(710,580),1,nil),palm(V2(290,510),0,nil)],
                                 joints:&weak,mask:nil,size:size,time:2)
        precondition(order.hands[0]!.points[0]!.x<300 && order.hands[1]!.points[0]!.x>700)
        // Frontal foreshortening must leave the heel under the ankle, with
        // a visible metatarsal fan, even when the shoe projects very long.
        var toes=ExtremityPose()
        toes.feet=[.init(direction:V2(-86,190)),.init(direction:V2(86,190))]
        let feet=["right_ankle":mark(V2(425,766)),"left_ankle":mark(V2(575,766))]
        let shoe=PoseMap(frameSize:size,joints:feet,extremities:toes)
        let feetRig=Rig(base,map:shoe,trim:Trim(),plate:.bones)
        let right=feetRig.transforms[20],left=feetRig.transforms[21]
        let rHeel=right.point(-64.306,-43.8,y:-26.065)
        let lHeel=left.point(63.773,-43.697,y:-25.846)
        let rBig=right.point(-121.572,-65.618,y:-234.348)
        let rSmall=right.point(-166.978,-68.103,y:-186.271)
        let lBig=left.point(122.017,-66.373,y:-234.225)
        let lSmall=left.point(167.866,-68.577,y:-185.704)
        precondition(lHeel.x-rHeel.x>90 && rBig.x-rSmall.x>40 && lSmall.x-lBig.x>40)
        print("PASS mirrored-order independence, crossed arms, brief gap, timeout, both 19-link hands, foreshortened feet")
        guard CommandLine.arguments.count>1 else {return}
        let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let ctx=CIContext()
        for name in ["male_full_height_hands","portrait","pose"] {
            let img=CIImage(contentsOf:folder.appendingPathComponent(name+".jpg"))!
            let w=Int(img.extent.width),h=Int(img.extent.height)
            var b:CVPixelBuffer?
            let flags=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
            precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,flags,&b)==0)
            ctx.render(img,to:b!)
            let f=try PoseDetector().detect(b!,time:1)
            let map=PoseMap(frameSize:V2(Float(w),Float(h)),joints:f.joints,extremities:f.extremities)
            let r=map.joint("right_shoulder")!,l=map.joint("left_shoulder")!
            let p=Projection(origin:(r+l)*0.5,right:(l-r)/320,down:perpendicular(l-r)/320)
            let rig=Rig(p,map:map,trim:Trim(),plate:.whole)
            let hands=f.extremities.hands
            print(name,hands.map{$0?.points.compactMap{$0}.count ?? 0},f.extremities.feet.map{$0?.direction as Any})
            if name=="portrait" {
                precondition((hands[0]?.points[0]?.x ?? 0)>400,"crossed right hand")
                precondition(hands[1]==nil,"occluded hand")
                continue
            }
            for group in [14,15,20,21]+Array(30...105) {
                let b=rig.transforms[group]
                precondition(b.active && b.baseX.x.isFinite && b.side.x.isFinite && b.depth.w.isFinite,
                             "inactive or invalid group \(group)")
            }
            for i in 0...1 {
                let ankle=map.joint(i==0 ? "right_ankle":"left_ankle")!
                let toe=ankle+f.extremities.feet[i]!.direction
                let target:V2 = name=="pose" ? (i==0 ? V2(303,630):V2(738,634)) : (i==0 ? V2(226,904):V2(379,900))
                print(name,"foot",i,toe,"target",target)
                precondition(simd_distance(toe,target)<18)
            }
            if name=="male_full_height_hands" {
                precondition(hands.allSatisfy{($0?.points.compactMap{$0}.count ?? 0)==21})
                let tip=rig.transforms[40].point(-277.744,654.713,y:-194.809)
                let target=hands[0]!.points[12]!
                print("middle finger",tip,target)
                precondition(simd_distance(tip,target)<6)
            }
        }
        print("PASS Apple Vision hand landmarks and ankle-to-silhouette foot directions")
    }
}
