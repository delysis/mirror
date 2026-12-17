import CoreMedia
import CoreVideo
import Foundation
import simd

/// Generated buffers only. Exercise the attachment format used by Core Media,
/// an independently projected Vision observation, and a video-free phone.
func checkOptics() {
    typealias XY=SIMD2<Float>
    typealias P=SIMD3<Float>
    let size=XY(1280,720),center=XY(642.5,347.25),focal=XY(910,911)
    let expected=CameraOptics(focal:focal,center:center,size:size)!
    precondition(CameraOptics(focal:XY(.nan,800),center:center,size:size)==nil)
    precondition(CameraOptics(focal:XY(910,400),center:center,size:size)==nil)
    precondition(CameraOptics(focal:focal,center:.zero,size:size)==nil)
    precondition(CameraOptics(focal:focal,center:center,size:.zero)==nil)
    var buffer:CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,nil,&buffer)==noErr)
    let pixels=buffer!
    var format:CMVideoFormatDescription?
    precondition(CMVideoFormatDescriptionCreateForImageBuffer(allocator:nil,imageBuffer:pixels,
                                                              formatDescriptionOut:&format)==noErr)
    var timing=CMSampleTimingInfo(duration:CMTime(value:1,timescale:30),presentationTimeStamp:.zero,
                                  decodeTimeStamp:.invalid)
    var sample:CMSampleBuffer?
    precondition(CMSampleBufferCreateReadyWithImageBuffer(allocator:nil,imageBuffer:pixels,
        formatDescription:format!,sampleTiming:&timing,sampleBufferOut:&sample)==noErr)
    precondition(CameraOptics.attached(sample!)==nil)
    func attach(_ data:Data)->CameraOptics? {
        CMSetAttachment(sample!,key:kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                        value:data as CFData,attachmentMode:kCMAttachmentMode_ShouldPropagate)
        return CameraOptics.attached(sample!)
    }
    let matrix=simd_float3x3(columns:(P(focal.x,0,0),P(0,focal.y,0),P(center.x,center.y,1)))
    precondition(attach(withUnsafeBytes(of:matrix){Data($0)})==expected)
    precondition(attach(withUnsafeBytes(of:matrix.transpose){Data($0)})==nil)
    precondition(attach(Data(count:36))==nil)

    let points:[P]=[P(-0.17,-0.44,-2.5),P(0.17,-0.44,-2.5),P(-0.14,0.06,-2.6),P(0.14,0.06,-2.6),
                    P(-0.13,0.42,-2.45),P(0.13,0.42,-2.58),P(-0.14,0.79,-2.73),P(0.14,0.79,-2.71),
                    P(0,-0.19,-2.55)]
    let image=points.map {center+XY($0.x,$0.y)*(910 / -$0.z)}
    let names=["right_shoulder","left_shoulder","right_hip","left_hip"]
    var marks=[String:Landmark]()
    for i in names.indices {
        let p=image[i]/size
        marks[names[i]]=Landmark(x:Double(p.x),y:Double(p.y),confidence:0.97)
    }
    let geometry=SpatialGeometry(camera:points,image:image,confidence:1)
    let pose=geometry.solve(pixels,joints:marks,people:1,time:3)!
    let inferred=pose.optics(at:3.1)!
    precondition(inferred.inferredAt==3 && simd_distance(inferred.focal,XY(repeating:910))<0.001 &&
                 simd_distance(inferred.center,center)<0.001 && inferred.size==size)
    precondition(pose.optics(at:2.99)==nil && pose.optics(at:3.33)==nil)
    var bad=image
    bad[8].y+=45
    precondition(SpatialGeometry(camera:points,image:bad,confidence:1)
                    .solve(pixels,joints:marks,people:1,time:3)==nil)

    let sensor=SensorFrame(role:.left,width:960,height:540,fx:651,fy:652,cx:480.5,cy:269.25,
                           personCount:1,joints:[:],jpeg:Data(),mask:Data(),maskWidth:0,maskHeight:0)
    let frame=SensorFrame.decode(sensor.encoded()!)!.pose(time:2)!
    precondition(frame.optics==CameraOptics(focal:XY(651,652),center:XY(480.5,269.25),size:XY(960,540)))
    print("PASS camera optics • sample matrix, rejected skew, registered Vision rays, expiry and phone intrinsics")
}
