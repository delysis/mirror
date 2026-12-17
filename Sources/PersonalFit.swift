import CoreVideo
import Foundation
import simd

/// A correction to a measured *projected* span. Do not undo foreshortening
/// here. The turn tracker recovers a 3D basis independently.
struct RefinedFit {
    let projection: Projection
    let joints: [String: Landmark]
    let yaw: Float
}

private func middle(_ xs: [Float]) -> Float? {
    guard !xs.isEmpty else { return nil }
    let s = xs.sorted()
    return (s[s.count / 2] + s[(s.count - 1) / 2]) * 0.5
}

extension ExtremityPose {
    // The foreground mask merges hands and clothing. In the band sampled
    // above the socket either hand can supply a false sleeve edge.
    func coversCap(_ socket:V2,down:V2)->Bool {
        let center=socket-down*0.10
        let radius2=simd_length_squared(down)*0.26*0.26
        return hands.contains { hand in
            hand?.points.contains { point in
                point.map {simd_distance_squared($0,center)<radius2} ?? false
            } ?? false
        }
    }

    func coversShirt(_ origin:V2,across:V2)->Bool {
        let down=perpendicular(across)
        return coversCap(origin-across*0.5,down:down) || coversCap(origin+across*0.5,down:down)
    }
}

struct Silhouette {
    let data: UnsafePointer<UInt8>
    let width, height, row: Int
    let scale: V2

    // Restrict the borrowed mask to its lock lifetime. No image or pointer
    // enters the tracking history or the saved calibration.
    static func read<T>(_ pixel: CVPixelBuffer?, size: V2, _ action: (Silhouette?) -> T) -> T {
        guard let pixel, CVPixelBufferGetPixelFormatType(pixel) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(pixel, .readOnly) == kCVReturnSuccess else {return action(nil)}
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        guard let raw = CVPixelBufferGetBaseAddress(pixel) else {return action(nil)}
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        let m = Silhouette(data: raw.assumingMemoryBound(to: UInt8.self), width:w, height:h,
                           row:CVPixelBufferGetBytesPerRow(pixel), scale:V2(Float(w),Float(h))/size)
        return action(m)
    }

    /// Return nil outside the camera. A cropped edge is no evidence of skin.
    func inside(_ p: V2) -> Bool? {
        let a = p * scale
        guard a.x >= 0, a.x < Float(width), a.y >= 0, a.y < Float(height) else {return nil}
        return data[Int(a.y)*row + Int(a.x)] >= 124
    }

    /// Ray direction has length equal to the shoulder span. Two exterior
    /// samples reject single-pixel holes in the lower-resolution matte.
    func edge(from start: V2, along direction: V2, limit: Float) -> Float? {
        guard inside(start) == true else {return nil}
        let step = clipped(0.75 / max(1,simd_length(direction * scale)), 0.004, 0.023)
        var t = step, prev = false
        while t <= limit {
            guard let ok = inside(start + t * direction) else {return nil}
            if !ok && prev { return max(0,t-1.5*step) }
            prev = !ok
            t += step
        }
        return nil
    }

    /// A laptop crop often cuts the arm above the elbow. Fit a short shaft
    /// inside the sleeve and keep the inferred joint beyond the crop.
    /// The endpoint is deliberately outside the image, as is the distal flare.
    func croppedArm(start:V2, across:V2, side:Float, size:V2, priorSlope:Float?) -> V2? {
        let span = simd_length(across), v = perpendicular(across), out = across*side
        let room = (size.y-start.y)/span
        guard (0.19...0.815).contains(room), abs(across.y)<0.46*span else {return nil}
        var slopes = [Float]()
        for t:Float in [0.065,0.098,0.135,0.18,0.225,0.28,0.345,0.41,0.49,0.57,0.65,0.73] {
            let p = start + v*t
            let probe = 0.22*t
            // Search near the predicted center first. A thin gap between
            // the sleeve and trunk should not be mistaken for the outer edge.
            let offsets:[Float] = [probe,probe+0.065,probe-0.065,probe+0.12,probe-0.12]
            guard let a = offsets.first(where:{inside(p+out*$0) == true}) else {continue}
            let seed = p+out*a
            guard let b = edge(from:seed,along:out,limit:0.42),
                  (0.057...0.59).contains(a+b) else {continue}
            var center = a+b-0.167
            if let inner = edge(from:seed,along:-out,limit:0.35),
               (0.16...0.43).contains(inner+b) {
                center = a+(b-inner)*0.5
            }
            // For a short observed segment avoid amplifying a pixel of mask
            // error into an extreme arm angle.
            slopes.append(clipped(center/max(t,0.19),-0.14,0.73))
        }
        guard slopes.count >= 3, let slope = middle(slopes),
              (middle(slopes.map{abs($0-slope)}) ?? 1)<0.19 else {return nil}
        let stable = priorSlope.map{$0+clipped(slope-$0,-0.25,0.25)*0.42} ?? slope
        let axis = unit(v+out*stable)
        let end = start + axis*(span*0.89)
        guard end.y > size.y+span*0.068 else {return nil}
        let visible = (size.y-start.y)/axis.y
        for t:Float in [0.14,0.39,0.64,0.89] {
            let p = start+axis*(t*visible)
            guard inside(p+out*0.042) == true, inside(p-out*0.042) == true else {return nil}
        }
        return end
    }

    /// Refine the visible far end of a bone using transverse sections of the
    /// surrounding limb. Where arm and trunk merge there may be just one edge.
    /// A lone edge only repels the bone, never attracts it toward the outline.
    func endpoint(start:V2, end:V2, span:Float, radius:Float) -> V2? {
        let segment = end-start
        guard simd_length(segment) > span*0.105 else {return nil}
        let n = perpendicular(unit(segment))*span
        var shifts = [Float]()
        for t:Float in [0.62,0.74,0.86,0.95] {
            let p = start + segment*t
            var offset:Float = 0
            if inside(p) != true {
                guard let first = [Float](arrayLiteral:-0.035,0.035,-0.07,0.07,-0.105,0.105)
                    .first(where:{inside(p + $0*n) == true}) else {continue}
                offset = first
            }
            let c = p + offset*n
            let a = edge(from:c,along:-n,limit:radius*2.75)
            let b = edge(from:c,along:n,limit:radius*2.75)
            let correction:Float
            if let a, let b, a+b >= radius*0.85, a+b <= radius*3.15 {
                correction = (b-a)*0.5
            } else if let a, a < radius*0.87, (b ?? 1)>a {
                correction = radius*0.87-a
            } else if let b, b < radius*0.87, (a ?? 1)>b {
                correction = b-radius*0.87
            } else {
                correction = 0
            }
            shifts.append((correction+offset)/t)
        }
        guard shifts.count >= 3, let delta = middle(shifts) else {return nil}
        let q = end + clipped(delta*0.90, -0.105, 0.105)*n
        if inside(q) == true { return q }
        // A pose detector sometimes guesses an elbow beyond the subject.
        // Only move a short way back along the same observed segment.
        for f:Float in [0.035,0.07,0.105] {
            let p = q - unit(segment)*span*f
            if inside(p) == true {return p}
        }
        return nil
    }
}

struct PersonalFit {
    private struct Profile: Codable {
        var version = 1
        let breadth: Float      // projected shoulder span / Vision span
        let depth: Float        // shoulder joint inset from the clothing edge
        let envelope: Float?    // observed shirt width / corrected span
        let eyes: Float?        // eye separation / corrected span
        let height: Float?      // shoulder–hip length / corrected span
        var shape:ScanShape?
        var valid:Bool {
            (version == 1 || version == 2 && shape != nil) && (shape?.valid ?? true) && (0.91...1.09).contains(breadth) && (0.10...0.25).contains(depth)
                && (envelope.map{(0.91...1.86).contains($0)} ?? true)
                && (eyes.map{(0.105...0.32).contains($0)} ?? true)
                && (height.map{(0.95...2.2).contains($0)} ?? true)
                && (eyes != nil || envelope != nil || height != nil)
        }
    }
    private struct Observations {
        var leftTop, rightTop, width, center, eyeSpan: Float?
        var sideways = false
        var level:Float? {
            guard let a = leftTop, let b = rightTop else {return nil}
            return (a+b)*0.5
        }
    }
    private struct History {
        let time: Double
        let size, origin, across: V2
        let breadth, lateral, vertical, slope: Float
        let joints: [String: Landmark]
    }
    private var profile: Profile?
    private var sweep: BodyScan?
    var shape: ScanShape? {profile?.shape}
    var scanStatus: ScanStatus? {sweep?.status}
    private var previous: History?
    private var firstFrame: Double?
    private var samples = [(time:Double, value:Profile)]()
    private(set) var progress:Double?
    private(set) var failed = false
    var calibrated:Bool {profile != nil}
    var referenceAspect:Float? {profile?.height.map {1/$0}}
    var referenceEyes:Float? {profile?.eyes}
    var saved:Data? {
        guard let profile else {return nil}
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys
        return try? coder.encode(profile)
    }
    init(saved:Data? = nil) {
        if let saved, let decoded = try? JSONDecoder().decode(Profile.self, from:saved), decoded.valid {
            profile = decoded
        }
    }
    // A turn refines the cross sections. Keep the neutral scan's shoulder
    // insets, eye spacing and length references, including during collection.
    mutating func refineShape(_ shape:ScanShape)->Bool {
        guard progress==nil,var candidate=profile,candidate.shape != nil else {return false}
        candidate.shape=shape
        guard candidate.valid else {return false}
        profile=candidate
        return true
    }
    /// Run after turn tracking so side views can use its recovered frontal
    /// scale. Keep the previous profile until every requested stage succeeds.
    mutating func beginScan(frontOnly:Bool = false,paired:Bool = false) {
        cancelCalibration()
        previous=nil
        sweep=BodyScan(frontOnly:frontOnly,paired:paired)
        progress=0
    }
    mutating func scanFrame(_ f:PoseFrame,tracked:TrackingFit?,sideFrame:PoseFrame? = nil,sideFit:TrackingFit? = nil) {
        guard sweep != nil else {return}
        if let result=sweep?.consume(f,tracked:tracked,sideFrame:sideFrame,sideFit:sideFit) {
            let shape=result.shape
            let candidate=Profile(version:2,breadth:result.breadth,depth:result.depth,
                envelope:shape.shoulderWidth,eyes:result.eyes,height:shape.torsoLength,shape:shape)
            cancelCalibration()
            if candidate.valid {profile=candidate;previous=nil}
            else {failed=true}
        } else if sweep?.failed == true {
            cancelCalibration()
            failed=true
        } else {progress=sweep?.progress}
    }
    // Single-frame-stream compatibility for clients without turn tracking.
    mutating func beginCalibration() {
        cancelCalibration()
        progress = 0
    }
    mutating func cancelCalibration() {
        sweep=nil
        firstFrame = nil
        samples.removeAll(keepingCapacity:true)
        progress = nil
        failed = false
    }
    mutating func resetTracking() {
        previous = nil
        cancelCalibration()
    }
    mutating func clearCalibration() {
        resetTracking()
        profile = nil
    }

    private static func observe(_ m:Silhouette?, frame f:PoseFrame, origin:V2, across:V2) -> Observations {
        let span = simd_length(across), down = perpendicular(across)
        var o = Observations()
        if let face = f.face, abs(face.yaw) < 0.34, abs(face.pitch) < 0.48 {
            let ratio = simd_distance(face.leftEye,face.rightEye)/span
            if (0.105...0.32).contains(ratio) { o.eyeSpan = ratio }
        }
        guard let m else {return o}
        // The superior surface of the acromion lies roughly 0.12 shoulder
        // spans above the joint in this atlas. Sample outside the neck.
        func top(_ sign:Float) -> Float? {
            let values = [Float](arrayLiteral:0.39,0.425,0.46,0.485).compactMap { x -> Float? in
                let p = origin + across*(x*sign) + down*0.095
                guard let t = m.edge(from:p,along:-down,limit:0.44) else {return nil}
                return t-0.095
            }
            return values.count >= 3 ? middle(values) : nil
        }
        o.leftTop = top(1)
        o.rightTop = top(-1)
        var widths = [Float](), centers = [Float]()
        for y:Float in [0.015,0.045,0.085,0.115] {
            let p = origin + down*y
            guard let a = m.edge(from:p,along:-across,limit:0.92),
                  let b = m.edge(from:p,along:across,limit:0.92),
                  min(a,b) > 0.40 else {continue}
            widths.append(a+b)
            centers.append((b-a)*0.5)
        }
        if widths.count >= 3, let w = middle(widths) {
            o.sideways = w > 1.59
            if (1.07...1.59).contains(w), let c = middle(centers), abs(c)<0.15 {
                o.width = w
                o.center = c
            }
        }
        return o
    }

    private mutating func collect(_ candidate:Profile?, time:Double) {
        guard sweep == nil,progress != nil else {return}
        if firstFrame == nil {firstFrame = time}
        if time-(firstFrame ?? time) > 4 || !time.isFinite {
            cancelCalibration()
            failed = true
            return
        }
        guard let c = candidate, c.valid else {return}
        if let prior = samples.last {
            guard time > prior.time else {return}
            if time-prior.time > 0.48 { samples.removeAll(keepingCapacity:true) }
        }
        samples.append((time,c))
        if samples.count > 150 {samples.removeFirst()}
        let elapsed = time-(samples.first?.time ?? time)
        progress = min(0.99, elapsed/0.92, Double(samples.count)/8)
        guard samples.count >= 8, elapsed >= 0.92 else {return}
        func robust(_ key:KeyPath<Profile,Float?>, tolerance:Float) -> Float? {
            let xs = samples.compactMap{$0.value[keyPath:key]}
            guard xs.count*2 >= samples.count,let median = middle(xs),
                  let mad = middle(xs.map {abs($0-median)}),mad <= tolerance else {return nil}
            return median
        }
        let result = Profile(breadth:middle(samples.map{$0.value.breadth}) ?? 1,
                             depth:middle(samples.map{$0.value.depth}) ?? 0.17,
                             envelope:robust(\.envelope,tolerance:0.056),
                             eyes:robust(\.eyes,tolerance:0.014),
                             height:robust(\.height,tolerance:0.085))
        if result.valid {
            profile = result
            cancelCalibration()
        } else {
            samples.removeFirst()
        }
    }

    mutating func update(_ f:PoseFrame, fit:TorsoFit?) -> RefinedFit? {
        guard let fit, f.personCount == 1, f.width > 0, f.height > 0, f.time.isFinite else {
            previous = nil
            collect(nil,time:f.time)
            return nil
        }
        let size = V2(Float(f.width),Float(f.height))
        guard simd_length(fit.horizontal.v) > 0.01 else {return nil}
        return Silhouette.read(f.mask,size:size) { mask in
            refine(f,fit:fit,size:size,mask:mask)
        }
    }

    private mutating func refine(_ f:PoseFrame, fit:TorsoFit, size:V2, mask:Silhouette?) -> RefinedFit {
        let origin = fit.origin.v, across = fit.horizontal.v*320, down = perpendicular(across)
        let span = simd_length(across)
        let covered=f.extremities.coversShirt(origin,across:across)
        let o = Self.observe(covered ? nil:mask,frame:f,origin:origin,across:across)
        let rawHeight = simd_length(fit.down.v)*503/span
        let narrow = o.sideways || (!fit.partial && rawHeight>2)
        let estimate = narrow ? Float(1) : clipped(1 + 0.76*((o.width ?? 1.355)/1.355-1),0.91,1.085)
        let height:Float? = fit.partial ? nil : rawHeight/estimate
        let shoulderInset = clipped((o.level ?? 0.17)*0.40 + 0.17*0.60,0.145,0.205)
        let candidate = Profile(breadth:estimate,depth:shoulderInset,envelope:o.width.map{$0/estimate},
                                eyes:o.eyeSpan.map{$0/estimate},height:height)
        let turnedHead = abs(f.face?.yaw ?? f.head?.yaw ?? 0)>0.5
        collect(narrow || turnedHead || abs(across.y)/span>0.33 ? nil:candidate,time:f.time)

        // Prevent a previous user's proportions from feeding back into a new scan.
        let active=sweep == nil ? profile:nil
        // With the hips out of frame, a sleeve and the rib cage often
        // share a contour. Keep the scanned shoulder correction across
        // reacquisition. Clothing must not seed the new distance estimate.
        let desk = fit.partial && !narrow && o.eyeSpan != nil
        var breadth = desk ? (active?.breadth ?? 1) : estimate
        if let p = active, !narrow, !desk {
            // Estimate span from the same shirt contour and face scale that
            // were observed during calibration. Never inflate a narrow turn.
            var sum = p.breadth, weight:Float = 1
            if let outer = o.width, let ref = p.envelope {
                sum += 1.5*clipped(outer/ref,0.89,1.08)
                weight += 1.5
            }
            if let eyes = o.eyeSpan, let ref = p.eyes, (0.84...1.13).contains(eyes/ref) {
                sum += 0.85*(eyes/ref)
                weight += 0.85
            }
            // A second independent scale cue when the pelvis is visible.
            if !fit.partial, let ratio=p.shape?.torsoLength, (0.86...1.14).contains(rawHeight/ratio) {
                sum += 0.72*(rawHeight/ratio)
                weight += 0.72
            }
            breadth = clipped(sum/weight,0.91,1.09)
        }
        var lateral = narrow ? 0 : clipped((o.center ?? 0)*0.54,-0.045,0.045)
        var vertical:Float = 0, slope:Float = 0
        if !narrow, let a = o.leftTop, let b = o.rightTop, abs(a-b)<0.15 {
            vertical = clipped((active?.depth ?? 0.17)*breadth-(a+b)*0.5,-0.052,0.088)*0.86
            slope = clipped((b-a)*0.56,-0.065,0.065)
        }
        var last:History?
        if let h = previous, h.size == size, (0.0001...0.30).contains(f.time-h.time),
           simd_distance(origin,h.origin)<span*0.41, simd_distance(h.across,across)<span*0.32 {
            last = h
            let g = Float(1 - exp(-(f.time-h.time)/0.105))
            if covered {
                // Carry only the relative contour correction. The measured
                // shoulder line still follows a shrug, roll or step forward.
                breadth=h.breadth
                lateral=h.lateral
                vertical=h.vertical
                slope=h.slope
            } else if !narrow {
                breadth = h.breadth+(breadth-h.breadth)*g
                lateral = h.lateral+(lateral-h.lateral)*g
                vertical = h.vertical+(vertical-h.vertical)*g
                slope = h.slope+(slope-h.slope)*g
            }
        }
        let corrected = origin + across*lateral + down*vertical
        let refinedX = across*breadth + down*slope
        var refinedY = fit.down.v
        if fit.partial {
            let ratio = active?.height ?? (503.0/320)
            // Keep the smoothed direction and any residual hip information.
            let k = clipped((ratio*breadth)/rawHeight,0.86,1.14)
            refinedY *= k
        } else {
            refinedY -= (corrected-origin)/503
        }
        let q = Projection(origin:corrected,right:refinedX/320,down:refinedY)
        let j = Self.limbs(f,q:q,size:size,mask:mask,last:last,cropped:fit.partial && !narrow,shape:active?.shape)
        previous = History(time:f.time,size:size,origin:origin,across:across,
                           breadth:breadth,lateral:lateral,vertical:vertical,slope:slope,joints:j)
        // A silhouette does not distinguish a left turn from a right turn.
        // Signed depth comes from the separate temporal turn tracker.
        return RefinedFit(projection:q,joints:j,yaw:0)
    }

    private static func limbs(_ f:PoseFrame, q:Projection, size:V2, mask:Silhouette?, last:History?, cropped:Bool, shape:ScanShape?) -> [String:Landmark] {
        var joints = f.joints
        let span = simd_length(q.right)*320
        func observed(_ key:String, _ minimum:Double) -> V2? {
            guard let l = f.joints[key], l.confidence >= minimum,
                  (0...1).contains(l.x), (0...1).contains(l.y) else {return nil}
            return V2(Float(l.x),Float(l.y))*size
        }
        func refine(_ key:String, from start:V2?, radius:Float, confidence:Double) -> V2? {
            guard let start, let raw = observed(key,confidence), let l = f.joints[key] else {
                joints[key] = nil
                return nil
            }
            var p = raw
            if let mask {
                guard let end = mask.endpoint(start:start,end:raw,span:span,radius:radius) else {
                    joints[key] = nil
                    return nil
                }
                p = end
            }
            if let h = last, let old = h.joints[key] {
                let prev = V2(Float(old.x),Float(old.y))*size
                let movement = simd_distance(prev,p)/span
                let tau = 0.066-0.058*Double(min(1,movement/0.075))
                let alpha = Float(1-exp(-(f.time-h.time)/tau))
                let filtered = prev + (p-prev)*alpha
                if mask?.inside(filtered) != false {p = filtered}
            }
            let point = p/size
            joints[key] = Landmark(x:Double(point.x),y:Double(point.y),confidence:l.confidence)
            return p
        }
        for side:Float in [-1,1] {
            let key = side < 0 ? "right_":"left_"
            func radius(_ group:Int, _ fallback:Float)->Float {
                guard let shape else {return fallback}
                let width=shape.limbs[group+(side>0 ? 1:0)].z
                return width>0 ? clipped(width*0.435,0.78*fallback,1.28*fallback):fallback
            }
            let shoulder = q.at(160*side,1315)
            if let source = f.joints[key+"shoulder"] {
                let value = shoulder/size
                joints[key+"shoulder"] = Landmark(x:Double(value.x),y:Double(value.y),confidence:source.confidence)
            }
            let wrist = observed(key+"wrist",0.32)
            let elbow = refine(key+"elbow",from:shoulder,radius:radius(0,0.118),confidence:wrist == nil ? 0.53:0.32)
            // A valid wrist is an independent endpoint. Losing its parent
            // removes the sleeve axis for refinement, not the measurement.
            if cropped,elbow == nil,let wrist,mask?.inside(wrist) != false {
                joints[key+"wrist"]=f.joints[key+"wrist"]
            } else {
                _ = refine(key+"wrist",from:elbow,radius:radius(2,0.082),confidence:0.32)
            }
            // Vision sometimes places the missing elbow just inside the crop.
            // Require both a short reach and bottom-edge contact to replace it.
            let truncated = elbow.map {size.y-$0.y < 0.088*span && simd_distance($0,shoulder)<0.71*span} ?? true
            if cropped, truncated, wrist == nil, let mask {
                let ext = key+"elbow_extended"
                var priorSlope:Float?
                if let last, let end = last.joints[ext], let base = last.joints[key+"shoulder"] {
                    let d = V2(Float(end.x-base.x),Float(end.y-base.y))*size
                    let along = simd_dot(d,perpendicular(last.across))
                    if along>0 {priorSlope=side*simd_dot(d,last.across)/along}
                }
                if let end = mask.croppedArm(start:shoulder,across:q.right*320,side:side,size:size,priorSlope:priorSlope) {
                    let p = end/size
                    joints[key+"elbow"] = nil
                    joints[ext] = Landmark(x:Double(p.x),y:Double(p.y),confidence:0.38)
                }
            }
            let hip = observed(key+"hip",0.30) == nil ? nil : q.at(88*side,812)
            let knee = refine(key+"knee",from:hip,radius:radius(6,0.155),confidence:0.34)
            _ = refine(key+"ankle",from:knee,radius:radius(8,0.103),confidence:0.33)
        }
        return joints
    }
}
