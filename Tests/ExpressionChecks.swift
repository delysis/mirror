import Foundation
import simd

/// Reproduce a tight laptop crop. Vary the soft lip landmarks and face
/// rectangle while the jaw, shoulders and upper face stay still. Measure
/// the final clavicle ends and incisor separation, after all pose filters.
func checkExpression() {
    let mac=Session()
    mac.plate = .bones
    mac.transition(.live)
    defer {mac.transition(.off)}
    let span:Float=360,k=span/320
    let frame=ScanChecks.fixture(yaw:0,shoulders:142)
    let eyes=V2(640,208)
    let dx=V2(30.42*k,0)
    var jaw=JawTracker()
    var tick=0
    func pose(lips:Float,drop:Float,shrug:Float=0)->(collar:[V2],gap:Float) {
        tick+=1
        let time=Double(tick)/30
        func at(_ x:Float,_ y:Float)->V2 {eyes+V2(x,y)*k}
        let a=FaceAnchors(root:at(0,-4),nose:at(0,30),
            upperLip:at(0,61-lips*0.46),lowerLip:at(0,61+lips*0.54),
            leftTemple:at(69,1),rightTemple:at(-69,1))
        var face=FaceFit(leftEye:eyes+dx,rightEye:eyes-dx,chin:at(0,102+drop),
                         yaw:0,pitch:0,anchors:a,lipGap:lips)
        face.gape=jaw.update(face:face,people:1,time:time)
        let head=HeadBox(center:at(0,16+lips*0.4),size:V2(repeating:(152+lips)*k),yaw:0,pitch:0)
        var joints=[String:Landmark]()
        func mark(_ name:String,_ p:V2) {
            joints[name]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.95)
        }
        mark("nose",a.nose);mark("left_eye",face.leftEye);mark("right_eye",face.rightEye)
        mark("left_shoulder",at(160,208-shrug));mark("right_shoulder",at(-160,208))
        mark("neck",at(0,208-shrug/2))
        mac.accept(PoseFrame(pixelBuffer:frame.pixelBuffer,time:time,personCount:1,joints:joints,
                             face:face,head:head))
        let bones=mac.exposure.rig!.transforms
        var points=[V2]()
        for i in 0...1 {
            let b=bones[26+i]
            for p in [Rig.sternoclavicular[i],Rig.acromioclavicular[i]] {
                points.append(b.point(p.x,p.z,y:p.y))
            }
        }
        func tooth(_ id:Int)->V2 {bones[id].point(-0.6,1453,y:-179)}
        return (points,simd_distance(tooth(1),tooth(25)))
    }
    for _ in 0..<30 {_=pose(lips:0,drop:0)}
    let rest=pose(lips:0,drop:0)
    var drift:Float=0,separation:Float=0
    for i in 0..<60 {
        let smile=pose(lips:22*abs(sin(Float(i)*0.14)),drop:0)
        for j in rest.collar.indices {drift=max(drift,simd_distance(rest.collar[j],smile.collar[j]))}
        separation=max(separation,smile.gap)
    }
    var open:Float=0,raised:Float=0
    for _ in 0..<22 {open=pose(lips:28,drop:22).gap}
    for _ in 0..<22 {raised=rest.collar[3].y-pose(lips:18,drop:0,shrug:35).collar[3].y}
    print("Expression • collar drift",drift,"closed gap",separation,"open gap",open,"shrug",raised)
    precondition(drift<2 && separation<1 && open>18 && raised>12)
}
