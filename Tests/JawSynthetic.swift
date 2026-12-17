import CoreImage
import Vision
import simd

@main enum JawTests {
  // Generate a rigid upper face and a translating/rotating mandible.
  // Lip separation is an independent control, including on the first frame.
  static func movement() {
    typealias P=SIMD2<Float>
    func face(_ lips:Float,_ angle:Float,yaw:Float=0,pitch:Float=0,roll:Float=0,
              zoom:Float=1,height:Float=102,offset:Float=0)->FaceFit {
      let right=P(cos(roll),sin(roll)),down=P(-right.y,right.x)
      func point(_ x:Float,_ y:Float,_ z:Float)->P {
        let a=y*cos(pitch)-z*sin(pitch)
        let b=y*sin(pitch)+z*cos(pitch)
        return P(450+offset,250)+(right*(x*cos(yaw)-a*sin(yaw))-down*b)*zoom
      }
      let lift=5.1*angle/0.54,slide=12*pow(angle/0.54,1.32)
      let y=65.96-81.96*cos(angle)+(height-17.12)*sin(angle)-slide
      let z = -17.12-81.96*sin(angle)-(height-17.12)*cos(angle)-lift
      let jaw=point(0,y,z)
      var f=FaceFit(leftEye:point(30.42,0,0),rightEye:point(-30.42,0,0),
                    chin:jaw,yaw:yaw,pitch:pitch)
      let edges=[point(-12,-27,-56),point(0,-27,-56),point(12,-27,-56),
                 point(12,-27,-56-lips),point(0,-27,-56-lips),point(-12,-27,-56-lips)]
      f.anchors=FaceAnchors(root:point(0,-15,4),nose:point(0,-39,-30),
                            upperLip:edges[1],lowerLip:edges[4],
                            leftTemple:point(69,48,-1),rightTemple:point(-69,48,-1))
      let box=HeadBox(center:point(0,0,-35),size:P(repeating:(152+lips)*zoom),yaw:yaw,pitch:pitch)
      f.lipGap=LipAperture.estimate(face:f,box:box,lips:edges)
      return f
    }
    for side:Float in [-1,1] {
      var jaw=JawTracker()
      for i in 0..<130 {
        let t=Float(i)/30,turn=side*1.10*sin(1.69*t)
        let angle:Float=(55...89).contains(i) ? 0.40:0
        let gap:Float=i<10 ? 0:angle>0 ? 30:19
        let f=face(gap,angle,yaw:turn,pitch:0.33*sin(t*3),roll:0.45*cos(t),zoom:1+0.38*sin(t))
        let opening=jaw.update(face:f,people:1,time:Double(i)/30)
        if gap>0 {precondition(f.lipGap>10,"Expected visible lip separation")}
        if angle==0 {precondition(opening==0,"Static teeth separated in motion")}
        else {precondition((22...43).contains(opening),"Missed a turning jaw")}
      }
    }
    var jaw=JawTracker()
    func observe(_ f:FaceFit?,_ t:Double,_ people:Int=1)->Float {jaw.update(face:f,people:people,time:t)}
    precondition(observe(face(21,0),0)==0,"Teeth already visible on startup")
    for i in 1...50 {precondition(observe(face(20,0),Double(i)/30)==0)}
    precondition(observe(face(23,0.32),1.7)>18)
    precondition(observe(nil,1.72,0)==0)
    precondition(observe(face(23,0.32),1.8)>18,"Brief dropout erased calibration")
    precondition(observe(nil,1.82,2)==0)
    precondition(observe(face(18,0,height:119),1.85)==0,"New subject inherited old jaw")
    precondition(observe(face(0,0,height:97),2.8)==0)
    precondition(observe(face(18,0,height:116,offset:290),2.85)==0,"Position jump inherited old jaw")
    precondition(observe(face(0,0),4)==0)
    precondition(observe(face(18,0,height:119),5)==0,"Long absence retained calibration")
    precondition(observe(face(18,0.4,yaw:1.5),5.2)==0)
    precondition(observe(face(20,0.4,pitch:0.75),5.3)==0)
    print("PASS jaw vs lips, yaw, nod, roll, zoom, dropout and partner changes")
  }

  static func main() throws {
    movement()
    typealias P=SIMD2<Float>
    for heading:Float in [0,0.55,-0.70,1.2] {
      for roll:Float in [0,0.4,-0.6] {
        for pitch:Float in [0,-0.4,0.3] {
          for scale:Float in [0.6,1,3] {
            let x=P(cos(roll),sin(roll)),y=P(-x.y,x.x)
            func project(_ u:Float,_ v:Float)->P {P(400,240)+x*(scale*u*cos(heading))+y*(scale*v*cos(pitch))}
            let box=HeadBox(center:project(0,35),size:P(repeating:152*scale),yaw:heading,pitch:pitch)
            var prev:Float = -1
            for gap:Float in [0,1,2,4,10,18,28,42,55] {
              let face=FaceFit(leftEye:project(30,0),rightEye:project(-30,0),chin:project(0,96+gap),yaw:heading,pitch:pitch)
              let lips=[project(-12,56),project(0,56),project(12,56),project(12,56+gap),project(0,56+gap),project(-12,56+gap)]
              let guess=LipAperture.estimate(face:face,box:box,lips:lips)
              precondition(guess>=prev && guess<=45)
              if gap<=2 {precondition(guess==0)}
              if gap>=28 {precondition(guess>=26)}
              prev=guess
            }
          }
        }
      }
    }
    print("PASS 972 synthetic aperture checks")
  }
}
