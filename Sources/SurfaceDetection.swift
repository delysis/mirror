import CoreVideo
import Vision
import simd

/// Positions are in original, top-left camera pixels. Positive yaw moves the
/// nose to image-right, positive pitch nods down. All angles are radians.
struct HeadBox {
    // Vision's feature rectangle encloses eyes through chin, not all the hair.
    let center, size: SIMD2<Float>
    let yaw, pitch: Float
}

struct FaceFit {
    // Left refers to the subject, whose left eye is on the right of the image.
    let leftEye, rightEye, chin: SIMD2<Float>
    let yaw, pitch: Float
    // Independent estimates in atlas millimetres. Only gape moves the teeth.
    var gape: Float = 0
    var anchors:FaceAnchors? = nil
    var lipGap:Float = 0
}

/// Landmarks in original camera pixels. Keep the lip edges separate so a
/// moving lower lip can never drag the maxilla around with the mandible.
struct FaceAnchors {
    typealias Point = SIMD2<Float>
    let root, nose, upperLip, lowerLip, leftTemple, rightTemple:Point
    func shifted(_ d:Point)->FaceAnchors {
        FaceAnchors(root:root+d,nose:nose+d,upperLip:upperLip+d,lowerLip:lowerLip+d,
                    leftTemple:leftTemple+d,rightTemple:rightTemple+d)
    }
    func blended(from old:FaceAnchors?,by t:Float)->FaceAnchors {
        guard let old else {return self}
        func mix(_ a:Point,_ b:Point)->Point {a+(b-a)*t}
        return FaceAnchors(root:mix(old.root,root),nose:mix(old.nose,nose),
                   upperLip:mix(old.upperLip,upperLip),lowerLip:mix(old.lowerLip,lowerLip),
                   leftTemple:mix(old.leftTemple,leftTemple),rightTemple:mix(old.rightTemple,rightTemple))
    }
}

extension FaceFit {
    func moved(by shift:SIMD2<Float>)->FaceFit {
        FaceFit(leftEye:leftEye+shift,rightEye:rightEye+shift,chin:chin+shift,
                yaw:yaw,pitch:pitch,gape:gape,anchors:anchors?.shifted(shift),lipGap:lipGap)
    }
    func mixed(with old:FaceFit,alpha:Float)->FaceFit {
        func mix(_ a:SIMD2<Float>,_ b:SIMD2<Float>)->SIMD2<Float> {a+(b-a)*alpha}
        return FaceFit(leftEye:mix(old.leftEye,leftEye),rightEye:mix(old.rightEye,rightEye),
                       chin:mix(old.chin,chin),yaw:old.yaw+alpha*(yaw-old.yaw),
                       pitch:old.pitch+alpha*(pitch-old.pitch),gape:old.gape+alpha*(gape-old.gape),
                       anchors:anchors?.blended(from:old.anchors,by:alpha),
                       lipGap:old.lipGap+alpha*(lipGap-old.lipGap))
    }
}

struct SurfaceDetection {
    typealias Pixel = SIMD2<Float>
    var mask: CVPixelBuffer?
    var head: HeadBox?
    var face: FaceFit?
    var count = 0

    // Keep a fresh segmentation request for each input. Vision can otherwise
    // retain a previous matte, which drags a silhouette behind fast movement.
    // Request the face rectangle explicitly: implicit detection in the landmark
    // request can return quantized yaw, no pitch, and miss partially covered faces.
    static func detect(_ handler: VNImageRequestHandler, size: CGSize,
                       body: VNDetectHumanBodyPoseRequest, camera: CVPixelBuffer? = nil,
                       jaw:inout JawTracker,time:Double) throws -> SurfaceDetection {
        var out=try measure(handler,size:size,body:body,camera:camera)
        let people=max(out.count,body.results?.count ?? 0)
        let opening=jaw.update(face:out.face,people:people,time:time)
        out.face?.gape=opening
        return out
    }

    private static func measure(_ handler:VNImageRequestHandler,size:CGSize,
                                body:VNDetectHumanBodyPoseRequest,camera:CVPixelBuffer?) throws -> SurfaceDetection {
        var out = SurfaceDetection()
        let segment = VNGeneratePersonSegmentationRequest()
        segment.outputPixelFormat = kCVPixelFormatType_OneComponent8
        segment.qualityLevel = .balanced
        let rectangles = VNDetectFaceRectanglesRequest()
        rectangles.revision = VNDetectFaceRectanglesRequestRevision3
        do {
            try handler.perform([body, segment, rectangles])
        } catch {
            // Optional measurements fail independently. Don't read the reused
            // pose request unless it completed successfully on this image.
            try handler.perform([body])
            try? handler.perform([segment])
            try? handler.perform([rectangles])
        }
        if let buffer = segment.results?.first?.pixelBuffer,
           CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8 {
            out.mask = buffer
        }
        let valid = (rectangles.results ?? []).filter { f in
            f.confidence >= 0.47 && f.boundingBox.width*size.width >= 26 &&
            f.boundingBox.height*size.height >= 26
        }
        out.count = valid.count
        guard valid.count == 1, (body.results?.count ?? 0) <= 1 else { return out }
        let rect = valid[0], box = rect.boundingBox
        let center = Pixel(Float(box.midX*size.width), Float((1-box.midY)*size.height))
        let extent = Pixel(Float(box.width*size.width), Float(box.height*size.height))
        let yaw = rect.yaw?.floatValue ?? 0, pitch = rect.pitch?.floatValue ?? 0
        guard yaw.isFinite, pitch.isFinite, center.x.isFinite, center.y.isFinite,
              extent.x.isFinite, extent.y.isFinite else { return out }
        let head = HeadBox(center:center, size:extent, yaw:yaw, pitch:pitch)
        out.head = head
        let request = VNDetectFaceLandmarksRequest()
        request.constellation = .constellation76Points
        request.inputFaceObservations = [rect]
        guard (try? handler.perform([request])) != nil,
              let marks = request.results?.first?.landmarks, marks.confidence >= 0.52
        else { return out }
        out.face = fit(marks, head:head, size:size, camera:camera)
        if let corrected=out.face?.yaw, corrected != yaw {
            out.head=HeadBox(center:center,size:extent,yaw:corrected,pitch:pitch)
        }
        return out
    }

    private static func fit(_ marks: VNFaceLandmarks2D, head: HeadBox, size: CGSize, camera: CVPixelBuffer?) -> FaceFit? {
        func pixels(_ region: VNFaceLandmarkRegion2D?) -> [Pixel] {
            region?.pointsInImage(imageSize:size).map { Pixel(Float($0.x), Float(size.height-$0.y)) } ?? []
        }
        func eye(_ region: VNFaceLandmarkRegion2D?) -> Pixel? {
            let border = pixels(region)
            guard border.count >= 4 else { return nil }
            return border.reduce(.zero,+) / Float(border.count)
        }
        let contour = pixels(marks.faceContour)
        guard let a = eye(marks.leftEye), let b = eye(marks.rightEye),
              contour.count >= 9, contour.count % 2 == 1 else { return nil }
        let left = a.x > b.x ? a:b, right = a.x > b.x ? b:a
        // The contour runs from one temple over the mandible to the other.
        // Taking its midpoint instead of max(y) keeps the chin stable in roll.
        let chin = contour[contour.count/2]
        let gap = simd_distance(left,right)
        let length = simd_distance(chin,(left+right)*0.5)
        // A covered mouth can cause a plausible-confidence but miniature,
        // rotated landmark constellation. Reject a narrow eye span in a frontal
        // box, while retaining the expected foreshortening in profile.
        let minimumGap = head.size.x * (0.12 + 0.15 * abs(cos(head.yaw)))
        guard [left,right,chin].allSatisfy({ $0.x >= 0 && $0.y >= 0 &&
            $0.x < Float(size.width) && $0.y < Float(size.height) }),
              gap > max(5,minimumGap), gap < 0.68*head.size.x,
              length > 0.30*head.size.y, length < 1.18*head.size.y
        else { return nil }
        // Vision's rectangle yaw is in unmirrored camera space. Keep its
        // magnitude. Only repair the sign if two independent offsets in the
        // 76-point fit both strongly contradict it. Project onto the eye axis
        // so that roll, the display mirror, and the shape of a beard do not
        // enter this test. Crest point 3 is the tip before the two side points.
        let crest=pixels(marks.noseCrest)
        var yaw=head.yaw
        if crest.count==6, abs(yaw)>0.22 {
            let mid=(left+right)*0.5, axis=(left-right)/gap
            let temples=(contour[0]+contour[contour.count-1])*0.5
            let noseOffset=simd_dot(crest[3]-mid,axis)/head.size.x
            let eyeOffset=simd_dot(mid-temples,axis)/head.size.x
            if abs(noseOffset)>0.084, abs(eyeOffset)>0.105,
               noseOffset*eyeOffset>0, noseOffset*yaw<0 {yaw = -yaw}
        }
        var face = FaceFit(leftEye:left,rightEye:right,chin:chin,yaw:yaw,pitch:head.pitch)
        let lips=pixels(marks.innerLips)
        if crest.count==6,lips.count==6,let first=contour.first,let last=contour.last {
            let leftTemple=first.x>last.x ? first:last
            let rightTemple=first.x>last.x ? last:first
            face.anchors=FaceAnchors(root:crest[0],nose:crest[3],upperLip:lips[1],lowerLip:lips[4],
                                     leftTemple:leftTemple,rightTemple:rightTemple)
        }
        face.lipGap = LipAperture.estimate(face:face, box:head, lips:lips,
                                       outer:pixels(marks.outerLips), camera:camera)
        return face
    }
}

/// One history per detector. Measure the mandible relative to rigid upper
/// landmarks, independently of the lips and the expanding face rectangle.
struct JawTracker {
    private typealias P=SIMD2<Float>
    private struct Rest {
        let height:Float
        let nose:Float?
    }
    private var closed=[Rest]()
    private var initial:Rest?
    private var last:(time:Double,mid:P,scale:Float)?
    private var opening:Float=0

    mutating func update(face:FaceFit?,people:Int,time:Double)->Float {
        if people>1 || !time.isFinite {self=JawTracker();return 0}
        if let last,time<=last.time || time-last.time>0.42 {self=JawTracker()}
        guard people==1,let face,face.lipGap.isFinite else {return 0}
        let mid=(face.leftEye+face.rightEye)*0.5
        let axis=face.leftEye-face.rightEye,gap=simd_length(axis)
        guard gap.isFinite,gap>6,abs(face.yaw)<1.28,abs(face.pitch)<0.58 else {
            // Do not learn a new baseline from an occluded eye or steep nod.
            return time-(last?.time ?? -.infinity)<0.12 ? opening:0
        }
        let right=axis/gap,down=P(-right.y,right.x)
        let eyeScale=gap/(60.84*cos(face.yaw))
        if let last,simd_distance(mid,last.mid)>100*max(eyeScale,last.scale) ||
            !(0.56...1.78).contains(eyeScale/last.scale) {self=JawTracker()}

        // Root-to-tip nose vector from CranialFit. Its projected length
        // stays useful as the eye line foreshortens. Learn its individual
        // proportion at rest, so it cannot introduce a scale discontinuity.
        let c=cos(face.pitch),s=sin(face.pitch),turn=sin(face.yaw)
        var nose:Float?
        if let anchors=face.anchors {
            let nominal=hypot(34*c+24*s,turn*(24*c-34*s))
            let ratio=simd_distance(anchors.nose,anchors.root)/(nominal*eyeScale)
            if (0.55...1.60).contains(ratio) {nose=ratio}
        }
        let rest=closed.isEmpty ? initial:closed.sorted{$0.height<$1.height}[closed.count/2]
        var scale=eyeScale
        if let nose,let ref=rest?.nose {
            let gain=min(0.82,0.20+0.68*turn*turn)
            scale*=1+gain*max(-0.25,min(0.25,nose/ref-1))
        }
        // The optical chin lies about 16 mm anterior to the eye plane.
        // Remove the rigid nod before attributing travel to the jaw.
        let depth:Float=face.anchors == nil ? 0:16
        let chin=(face.chin-mid)/scale
        let height=(simd_dot(chin,down)-depth*s)/c
        guard (55...178).contains(height) else {return 0}
        last=(time,mid,eyeScale)
        let sample=Rest(height:height,nose:nose)
        if initial==nil {initial=sample}
        if face.lipGap<1.5 && (closed.isEmpty || abs(height-(rest?.height ?? height))<5) {
            // Median of recent closed poses resists single-frame chin errors.
            // Neither a yawn nor held exposed teeth can enlarge this baseline.
            if closed.count==15 {closed.removeFirst()}
            closed.append(sample)
        }
        guard let rest else {return 0}
        let vertical=(height-rest.height)*c
        // Opening rotates the chin down and back. At yaw, the latter
        // component is observable across the eye line. Project the residual
        // onto that motion, with less weight on inferred profile landmarks.
        let retreat=turn*(depth*c-rest.height*s)-simd_dot(chin,right)
        let dx:Float=face.anchors == nil ? 0:turn*(c+s)
        let dy:Float=face.anchors == nil ? c:c-s
        let travel=(vertical*dy+0.55*retreat*dx)/max(0.25,dy*dy+0.55*dx*dx)
        let noise=max(2.7,1.15/scale)+1.8*turn*turn
        // Lip separation limits a noisy chin excursion but cannot initiate
        // an opening. A little movement with closed lips is still possible.
        opening=min(45,6+1.22*face.lipGap,max(0,travel-noise)*1.35)
        return opening
    }
}

/// Estimate the soft-tissue aperture along the face's own vertical.
/// Vision's 76-point constellation orders the upper three left-to-right and
/// returns along the lower lip. A smile can part the lips without lowering the
/// mandible very much. Give less weight to a wide, shallow aperture.
enum LipAperture {
    typealias P = SIMD2<Float>
    static func estimate(face:FaceFit, box:HeadBox, lips:[P], outer:[P] = [],
                         camera:CVPixelBuffer? = nil) -> Float {
        let eyeVector = face.leftEye-face.rightEye
        let span = simd_length(eyeVector)
        guard lips.count == 6, span > 4, box.size.x >= 38,
              lips.allSatisfy({$0.x.isFinite && $0.y.isFinite}) else { return 0 }
        let x = eyeVector/span, y = P(-x.y,x.x)
        let front = max(0,cos(face.yaw))
        let nod = max(0.76,cos(face.pitch))
        // Atlas corneas are 60 mm apart. As the far eye becomes occluded,
        // rely on the uncompressed vertical scale of Vision's square face box.
        let fromBox = box.size.y/152
        let fromEyes = span/(60 * max(0.45,front))
        let trust = max(0,min(0.82,(front-0.55)*2.0))
        let scale = fromBox + trust*(min(fromBox*1.30,max(fromBox*0.72,fromEyes))-fromBox)
        guard scale > 0, scale.isFinite else { return 0 }
        let center = (lips[1]+lips[4])*0.5
        let toChin = simd_dot(face.chin-center,y)/scale
        let lowerFace = simd_dot(center-(face.leftEye+face.rightEye)*0.5,y)/scale
        guard toChin > 10, lowerFace > 18, lowerFace < 105 else { return 0 }
        let open = (0..<3).map { max(0,simd_dot(lips[5-$0]-lips[$0],y)) }
        let separation = 0.60*open[1] + 0.20*(open[0]+open[2])
        var gap = separation/(scale*nod)
        let mouthWidth = (outer.map{simd_dot($0-center,x)}.max() ?? 0)
                       - (outer.map{simd_dot($0-center,x)}.min() ?? 0)
        let width = mouthWidth/scale
        let smile = min(1,max(0,(width-56)/16)) * min(1,max(0,(22-gap)/9))
        // For wide yawns the landmark model sometimes places the lower lip
        // inside the mouth. A contiguous dark cavity across the centre can
        // support a larger estimate. Keep this correction local to the lips.
        if let camera, front > 0.65, gap > 7, width > 25, scale > 0.50 {
            let dark = cavity(camera, center, x, y, scale, nod, toChin, gap)
            gap = max(gap,min(2.5*gap,dark))
        }
        let deadband = max(2.2,0.90/scale)
        return min(45,max(0,(gap-deadband)*1.10*(1-0.63*smile)))
    }

    private static func cavity(_ image:CVPixelBuffer, _ center:P, _ x:P, _ y:P,
                               _ scale:Float, _ nod:Float, _ chin:Float, _ lipGap:Float) -> Float {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(image,.readOnly) == kCVReturnSuccess else {return 0}
        defer { CVPixelBufferUnlockBaseAddress(image,.readOnly) }
        guard let bytes = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to:UInt8.self)
        else { return 0 }
        let w=CVPixelBufferGetWidth(image), h=CVPixelBufferGetHeight(image)
        let row=CVPixelBufferGetBytesPerRow(image)
        func luminance(_ u:Float,_ v:Float) -> Float {
            let p = center + (u*scale)*x + (v*scale*nod)*y
            guard p.x>=0,p.y>=0,p.x<Float(w),p.y<Float(h) else {return 255}
            let i=Int(p.y)*row+Int(p.x)*4
            return (Float(bytes[i+2])*3 + Float(bytes[i+1])*6 + Float(bytes[i]))*0.1
        }
        let cheeks = [luminance(-34,-19),luminance(34,-19),
                      luminance(-29,-12),luminance(29,-12)].sorted()
        let reference = (cheeks[1]+cheeks[2])*0.5
        guard reference >= 22, reference < 250 else {return 0}
        let cutoff = reference*0.55
        func dark(_ v:Int) -> Bool {
            let d=Float(v)
            return luminance(-5,d) < cutoff && luminance(0,d) < cutoff && luminance(5,d) < cutoff
        }
        guard let seed = (0...7).first(where:dark) else {return 0}
        var a=seed,b=seed
        while a > -17 && dark(a-1) {a-=1}
        let limit=Int(min(40,chin/nod-9))
        while b < limit && dark(b+1) {b+=1}
        guard b<limit,a > -17,b-a > 6 else {return 0}
        // Teeth can split a dark run. Count from the observed upper lip when
        // the cavity extends below the landmark for the lower lip.
        return max(Float(b-a+1),Float(b)+0.5*lipGap)
    }
}
