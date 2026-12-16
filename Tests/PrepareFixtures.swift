import CoreImage
import Foundation

let base=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let src=CIImage(contentsOf:base.appendingPathComponent("male_full_height_hands.jpg"))!
let frame=src.cropped(to:.init(x:0,y:641,width:638,height:359))
    .transformed(by:.init(translationX:0,y:-641))
    .transformed(by:.init(scaleX:1280/638,y:720/359))
    .cropped(to:.init(x:0,y:0,width:1280,height:720))
let ctx=CIContext(options:[.cacheIntermediates:false])
var b:CVPixelBuffer?
let p=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,p,&b)==0)
ctx.render(frame,to:b!)
try ctx.writeJPEGRepresentation(of:CIImage(cvPixelBuffer:b!),to:base.appendingPathComponent("laptop720b.jpg"),colorSpace:CGColorSpaceCreateDeviceRGB())
