import Foundation
import simd

/// A bilateral change in size below the armpits, after removing the pose's
/// scale, roll and translation. Only normalized widths survive a frame.
/// A moving arm, a large turn or a step toward the lens suspends estimation.
struct Excursion {
    private struct Section {
        var left,right:Float
    }
    private var resting=[Int:Section]()
    private var previous:(time:Double,span:Float,center:V2,angle:Float,yaw:Float)?
    private var quiet:Double=0
    private(set) var value:Float=0

    mutating func observe(_ mask:Silhouette?,projection p:Projection,yaw:Float,time:Double) {
        let width=simd_length(p.right)*320
        let angle=atan2(p.right.y,p.right.x)
        let last=previous
        let dt=time-(last?.time ?? time)
        previous=(time,width,p.origin,angle,yaw)
        guard let last,dt>0,dt<0.32,width>1 else {
            resting.removeAll(keepingCapacity:true);value=0;quiet=0;return
        }
        let stable=abs(log(width/last.span))<0.010+Float(dt)*0.13 &&
            abs(angle-last.angle)<0.019+Float(dt)*0.28 &&
            abs(yaw-last.yaw)<0.040+Float(dt)*0.37 &&
            simd_distance(p.origin,last.center)<width*(0.014+Float(dt)*0.27)
        let fade=Float(exp(-dt/0.38))
        guard let mask,stable,abs(yaw)<0.42,width*mask.scale.x>60 else {
            value*=fade;quiet=0;resting.removeAll(keepingCapacity:true);return
        }
        let axis=unit(p.right)*width
        let down=perpendicular(axis)
        var current=[Int:Section]()
        var shifts=[Float]()
        for i in 0..<9 {
            let center=p.origin+down*(0.347+Float(i)*0.053)
            guard let l=mask.edge(from:center,along:-axis,limit:0.59),
                  let r=mask.edge(from:center,along:axis,limit:0.59),
                  (0.56...1.025).contains(l+r),abs(l-r)<0.145 else {continue}
            current[i]=Section(left:l,right:r)
            if let ref=resting[i] {
                let a=l-ref.left,b=r-ref.right
                if abs(a-b)<0.044 && abs(a+b)<0.084 {shifts.append(a+b)}
            }
        }
        guard current.count>=5 else {
            resting.removeAll(keepingCapacity:true);quiet=0;value*=fade;return
        }
        quiet+=dt
        if shifts.count<5 {
            resting=current;quiet=0;value*=fade;return
        }
        let mid=shifts.sorted()[shifts.count/2]
        let inliers=shifts.filter{abs($0-mid)<0.014}
        guard inliers.count>=5 else {value*=fade;return}
        let mean=inliers.reduce(0,+)/Float(inliers.count)
        let baseline=Float(1-exp(-dt/(quiet<0.35 ? 0.16:4.3)))
        for (i,c) in current {
            let ref=resting[i] ?? c
            resting[i]=Section(left:ref.left+baseline*(c.left-ref.left),
                               right:ref.right+baseline*(c.right-ref.right))
        }
        let signal=copysign(max(0,abs(mean)-0.003),mean)
        let target=quiet>0.38 ? clipped(signal/0.041,-1,1):0
        value += (target-value)*Float(1-exp(-dt/0.19))
    }
}
