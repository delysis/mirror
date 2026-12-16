import CoreImage
import Vision
import simd

@main enum JawTests {
  static func main() throws {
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
              let guess=JawOpening.estimate(face:face,box:box,lips:lips)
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
