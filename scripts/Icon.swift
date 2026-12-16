// From the project directory, run: swift scripts/Icon.swift [optional preview directory]
// Geometry is in a 1024-point, top-down coordinate system. All glyphs are paths.
import AppKit
import simd

typealias P = SIMD2<Double>
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func ink(_ value: Int, _ alpha: Double = 1) -> CGColor {
    let c = [16, 8, 0].map { CGFloat((value >> $0) & 255) / 255 }
    return CGColor(colorSpace: rgb, components: c + [CGFloat(alpha)])!
}
func pt(_ p: P) -> CGPoint { CGPoint(x: p.x, y: p.y) }
func path(_ points: [P], closed: Bool = false) -> CGPath {
    let path = CGMutablePath()
    path.move(to: pt(points[0]))
    for i in stride(from: 1, to: points.count, by: 3) {
        path.addCurve(to: pt(points[i + 2]), control1: pt(points[i]), control2: pt(points[i + 1]))
    }
    if closed { path.closeSubpath() }
    return path
}
func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
}

// A cubic centreline and a gently changing width give each rib a tapered return.
struct Ribbon {
    var points: [P]
    var radii: [Double]
    var steps = 48
    func outline(_ lower: Double = -1, _ upper: Double = 1,
                 range: ClosedRange<Double> = 0...1) -> CGPath {
        var a = [CGPoint](), b = [CGPoint]()
        let count = radii.count - 1
        for i in 0...(count * steps) {
            let t = Double(i) / Double(count * steps)
            if !range.contains(t) { continue }
            let part = min(count - 1, i / steps)
            let j = 3 * part
            let p0 = points[j], p1 = points[j + 1], p2 = points[j + 2], p3 = points[j + 3]
            let f = t * Double(count) - Double(part), h = 1 - f
            let u = h * p0 + f * p1, v = h * p1 + f * p2, w = h * p2 + f * p3
            let x = h * u + f * v, y = h * v + f * w
            let p = h * x + f * y
            let direction = simd_normalize(y - x)
            let radius = radii[part] + f * f * (3 - 2*f) * (radii[part + 1] - radii[part])
            let normal = radius * P(-direction.y, direction.x)
            a.append(pt(p + lower * normal)); b.append(pt(p + upper * normal))
        }
        let curve = CGMutablePath()
        curve.addLines(between: a + b.reversed())
        curve.closeSubpath()
        return curve
    }
}

struct Icon {
    let g: CGContext
    let size: Int
    var tiny: Bool { size <= 32 }
    var detail: Bool { size >= 128 }
    func fill(_ p: CGPath, _ color: CGColor) {
        g.addPath(p); g.setFillColor(color); g.fillPath()
    }
    func line(_ p: CGPath, _ color: CGColor, _ width: Double) {
        g.addPath(p); g.setStrokeColor(color); g.setLineWidth(width); g.strokePath()
    }
    func wash(_ p: CGPath, _ colors: [Int], from: P, to: P) {
        g.saveGState()
        g.addPath(p); g.clip()
        g.drawLinearGradient(gradient(colors.map { ink($0) }), start: pt(from), end: pt(to),
                             options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        g.restoreGState()
    }
    func bloom(_ center: P, _ radius: Double, _ color: Int, _ opacity: Double) {
        g.drawRadialGradient(gradient([ink(color, opacity), ink(color, 0)]),
                             startCenter: pt(center), startRadius: 0, endCenter: pt(center),
                             endRadius: radius, options: [])
    }
    func tile() {
        let mask = CGMutablePath()
        mask.move(to: CGPoint(x: 512, y: 100))
        for i in 0..<4 {
            let transform = CGAffineTransform(translationX: 512, y: 512).rotated(by: Double(i) * .pi/2)
            func corner(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: x - 512, y: y - 512).applying(transform)
            }
            mask.addLine(to: corner(644, 100))
            mask.addCurve(to: corner(867, 157), control1: corner(760, 100), control2: corner(818, 108))
            mask.addCurve(to: corner(924, 380), control1: corner(916, 206), control2: corner(924, 264))
            mask.addLine(to: corner(924, 512))
        }
        mask.closeSubpath()
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: -Double(g.width)*0.012),
                    blur: Double(g.width)*0.02, color: ink(0x001018, 0.3))
        fill(mask, ink(0x081B23))
        g.restoreGState()
        wash(mask, [0x174550, 0x082C35, 0x041820], from: P(435,95), to: P(630,910))
        g.addPath(mask); g.clip()
        bloom(P(361,167), 505, 0x448892, 0.22)
        bloom(P(612,535), 354, 0x4C8175, 0.19)
        if detail {
            line(mask, ink(0x92C5C0, 0.43), 5)
            g.saveGState()
            g.translateBy(x: 0, y: 5)
            line(mask, ink(0x91CCC2, 0.11), 4)
            g.restoreGState()
        }
    }
    func paired(_ draw: () -> Void) {
        for side in [1.0, -1.0] {
            g.saveGState()
            g.scaleBy(x: side, y: 1)
            draw()
            g.restoreGState()
        }
    }
    func cage() {
        // Each row describes an outer turning point and an anterior insertion.
        let arcs: [[Double]] = [
            [171, 276, 30, 319], [209, 347, 26, 388], [242, 423, 24, 453],
            [264, 501, 24, 510], [276, 579, 24, 562], [274, 658, 27, 609],
            [251, 721, 116, 669]
        ]
        if !tiny {
            // Posterior arches and vertebrae recede into the teal ground.
            for y in stride(from: 193, through: 813, by: 39) {
                let w = y < 255 ? 21.0 : 25.0
                let slab = CGPath(roundedRect: CGRect(x: -w, y: Double(y), width: 2*w, height: 33),
                                  cornerWidth: 9, cornerHeight: 9, transform: nil)
                wash(slab, [0x30606A, 0x608081, 0x30606A], from: P(-w,0), to: P(w,0))
            }
            paired {
                for (idx, a) in arcs.enumerated() {
                    let x = a[0], y = a[1], base = 204 + Double(idx)*48
                    let band = Ribbon(points: [P(13,base), P(x*0.45,base-4), P(x-6,y-72), P(x,y+1)],
                                      radii: [7,13])
                    fill(band.outline(), ink(0x6F9494, 0.85))
                    if detail { fill(band.outline(-0.92,-0.68), ink(0x96B9B2, 0.65)) }
                }
            }
        }
        paired {
            for (idx, a) in arcs.enumerated().reversed() {
                if tiny && idx == 6 { continue }
                let x = a[0], y = a[1], end = a[2], h = a[3]
                let pressure = Double(idx) / 6
                let tip = min(x-44, x * 0.57 + pressure * 45)
                let curve = idx == 6 ? Ribbon(points:[
                    P(233,667),P(249,684),P(253,710),P(251,723),
                    P(248,748),P(226,744),P(193,724)
                ],radii:[1,13,13]) : Ribbon(points: [
                    P(x-26,y-(idx == 0 ? 35:56)), P(x-7,y-41), P(x-1,y-19), P(x,y),
                    P(x+2,y+39), P(tip+36,h+22+pressure*55), P(tip,h+17+pressure*45),
                    P(tip-41,h+11+pressure*34), P(end+36,h-2), P(end,h)
                ], radii: [1, tiny ? 22 : 13, tiny ? 23 : 17.5, tiny ? 20 : 12])
                let ribbon = curve.outline()
                line(ribbon, ink(0x061E24,0.6), 5)
                wash(ribbon, [0x89A69E,0xE5E0C6,0xFBF1D6,0xDADCC3],
                     from: P(x+10,y), to: P(end,h))
                if detail {
                    fill(curve.outline(-0.95,-0.57), ink(0x587A74, 0.36))
                    fill(curve.outline(0.62,0.87), ink(0xFFFFF0, 0.65))
                    fill(curve.outline(-0.43,-0.33,range: 0.39...0.90), ink(0x527068, 0.42))
                }
            }
            let border = Ribbon(points: [
                P(19,594), P(65,615), P(113,680), P(167,707),
                P(209,728), P(230,757), P(225,785),
                P(223,797), P(216,808), P(209,818)
            ], radii: [16,17,11,0.7])
            let rim = border.outline()
            wash(rim,[0xDAD5B4,0xF4EACC,0x85A79F],from:P(33,614),to:P(225,798))
            if detail {
                fill(border.outline(-0.92,-0.66),ink(0xFFFAE4,0.5))
                fill(border.outline(0.51,0.91),ink(0x3C615A,0.35))
            }
            if !tiny {
                let floating = Ribbon(points: [P(38,665), P(60,668),P(116,710),P(150,748),
                                               P(168,767),P(176,787),P(174,799)],
                                      radii:[1.5,9,1])
                fill(floating.outline(),ink(0x9FB5A6,0.74))
            }
        }
        let sternum = path([
            P(-42,252), P(-18,254),P(-16,269),P(0,269),
            P(16,269),P(18,254),P(42,252),
            P(56,276),P(44,307),P(32,332),
            P(16,387),P(34,482),P(26,560),
            P(23,608),P(12,649),P(0,662),
            P(-12,649),P(-23,608),P(-26,560),
            P(-34,482),P(-16,387),P(-32,332),
            P(-44,307),P(-56,276),P(-42,252)
        ],closed:true)
        wash(sternum,[0xD2D6BD,0xFAF1D4,0xBFCCB4],from:P(-31,0),to:P(35,0))
        paired {
            let clavicle = Ribbon(points:[
                P(45,271),P(74,279),P(95,264),P(136,248),
                P(191,227),P(214,219),P(272,224)
            ],radii:[19,14,16])
            let curve = CGMutablePath()
            curve.addPath(clavicle.outline())
            curve.addEllipse(in: CGRect(x:26,y:252,width:38,height:38))
            curve.addEllipse(in: CGRect(x:256,y:208,width:32,height:32))
            g.saveGState()
            g.setShadow(offset: CGSize(width:0, height:-Double(g.width)*0.005),
                        blur: Double(g.width)*0.006, color:ink(0x021D22,0.8))
            fill(curve,ink(0xDAD7C2)); g.restoreGState()
            wash(curve,[0xD6DBC3,0xFFF4DA,0xE6E2C9],from:P(37,270),to:P(282,209))
            if detail {
                fill(clavicle.outline(-0.86,-0.59),ink(0xFFFFEF,0.74))
                fill(clavicle.outline(0.55,0.93),ink(0x627B72,0.43))
            }
        }
    }
    func heart() {
        // Anterior view. The apex descends toward the wearer's left.
        let organ = path([
            P(-27,481), P(-42,438),P(-26,413),P(5,417),
            P(6,396),P(20,382),P(36,376),
            P(35,365),P(29,350),P(22,339),
            P(24,334),P(38,330),P(43,332),
            P(50,345),P(52,366),P(60,364),
            P(65,362),P(64,341),P(63,326),
            P(67,323),P(79,323),P(82,327),
            P(84,342),P(79,361),P(84,363),
            P(89,366),P(99,347),P(103,335),
            P(111,334),P(119,340),P(121,344),
            P(116,356),P(103,370),P(106,376),
            P(134,391),P(140,418),P(135,447),
            P(194,475),P(198,537),P(181,592),
            P(173,624),P(171,665),P(137,659),
            P(78,650),P(4,613),P(-22,568),
            P(-39,542),P(-38,506),P(-27,481)
        ],closed:true)
        g.saveGState()
        g.setShadow(offset: CGSize(width:0,height:-Double(g.width)*0.008),blur:Double(g.width)*0.023,
                    color:ink(0x051218,0.75))
        line(organ,ink(0x09252B),tiny ? 22 : 8)
        g.restoreGState()
        wash(organ, [0xFF9860,0xF55237,0xCC3228],from:P(0,387),to:P(163,648))
        if tiny { return }
        g.saveGState()
        g.addPath(organ); g.clip()
        bloom(P(134,500),116,0xFFB251,0.54)
        let arch = path([P(8,418),P(18,361),P(126,342),P(133,416),
                         P(108,419),P(97,426),P(90,429),
                         P(85,389),P(41,394),P(15,423),
                         P(11,426),P(4,422),P(8,418)],closed:true)
        wash(arch,[0xFF9359,0xFB603A,0xBE3424],from:P(59,367),to:P(80,420))
        if detail {
            for (x,y,angle) in [(33.0,336.0,-0.35),(72.0,326.0,0.025),(112.0,340.0,0.46)] {
                g.saveGState(); g.translateBy(x:x,y:y); g.rotate(by:angle)
                let tip = CGPath(ellipseIn:CGRect(x:-10,y:-3,width:20,height:8), transform:nil)
                fill(tip,ink(0x86241D)); line(tip,ink(0xFFAB76),2)
                g.restoreGState()
            }
        }
        let ventricle = path([
            P(87,457),P(60,481),P(68,524),P(99,553),
            P(126,578),P(117,626),P(150,672),
            P(52,638),P(-16,606),P(-33,555),
            P(-12,509),P(42,493),P(87,457)
        ],closed:true)
        wash(ventricle,[0xFC6C41,0xE94530,0xAE2526],from:P(56,489),to:P(10,628))
        let artery = path([
            P(20,505),P(45,436),P(87,428),P(149,411),
            P(168,417),P(168,437),P(154,444),
            P(98,450),P(74,473),P(70,494),
            P(56,490),P(37,493),P(20,505)
        ],closed:true)
        line(artery,ink(0x921F1E,0.62),6)
        wash(artery,[0xC32B28,0xFF7340,0xFFAE73],from:P(76,486),to:P(66,426))
        if detail {
            for i in 0..<10 {
                let d = Double(i)*6
                let hatch = path([P(-3+d,543+0.14*d),P(33+d,605+0.22*d),P(86+d*0.66,627+0.19*d),P(130+d*0.31,643+0.03*d)])
                line(hatch,ink(0x8D201F,0.20),2.2)
            }
            for (vein, width) in [
                ([P(71,492),P(69,527),P(121,538),P(121,583),P(121,611),P(133,636),P(145,647)],5.0),
                ([P(85,523),P(108,531),P(136,503),P(163,516)],3.5),
                ([P(118,567),P(125,573),P(145,566),P(151,557)],3),
                ([P(107,547),P(78,542),P(36,558),P(17,547)],3),
                ([P(-35,541),P(-12,504),P(36,480),P(65,494)],5),
                ([P(15,420),P(46,392),P(85,392),P(90,427)],7),
                ([P(-25,425),P(-15,438),P(-13,467),P(0,474)],4)
            ] {
                line(path(vein),ink(0x901E20,0.66),width)
                g.saveGState(); g.translateBy(x: -2, y: -3)
                line(path(vein),ink(0xFFC68E,0.55),width*0.47)
                g.restoreGState()
            }
        }
        g.restoreGState()
    }
    func draw() {
        g.setLineCap(.round); g.setLineJoin(.round)
        tile()
        g.translateBy(x: 512,y:0)
        cage()
        heart()
    }
}

func png(_ size: Int) throws -> Data {
    let pixels = max(1024, size*2)
    func bitmap(_ n: Int) -> CGContext {
        CGContext(data:nil, width:n, height:n, bitsPerComponent:8, bytesPerRow:4*n,
                  space:rgb, bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    let g = bitmap(pixels)
    g.translateBy(x:0,y:Double(pixels))
    g.scaleBy(x: Double(pixels)/1024,y: -Double(pixels)/1024)
    Icon(g:g,size:size).draw()
    let output = bitmap(size)
    output.interpolationQuality = .high
    output.draw(g.makeImage()!,in:CGRect(x:0,y:0,width:size,height:size))
    return NSBitmapImageRep(cgImage: output.makeImage()!).representation(using:.png,properties:[:])!
}

let files = FileManager.default
let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
let icon = root.appendingPathComponent("Resources/Mirror.icns")
let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".iconset")
try files.createDirectory(at:temp,withIntermediateDirectories:true)
defer { try? files.removeItem(at:temp) }
let preview = CommandLine.arguments.dropFirst().first.map { URL(fileURLWithPath:$0,isDirectory:true) }
if let preview { try files.createDirectory(at:preview,withIntermediateDirectories:true) }
var rendered = [Int:Data]()
for n in [16,32,128,256,512] {
    for scale in [1,2] {
        let size = n*scale
        if rendered[size] == nil { rendered[size] = try png(size) }
        let name = "icon_\(n)x\(n)" + (scale == 2 ? "@2x" : "") + ".png"
        try rendered[size]!.write(to:temp.appendingPathComponent(name))
        if let preview { try rendered[size]!.write(to:preview.appendingPathComponent("Mirror-\(size).png")) }
    }
}
let pack = Process()
pack.executableURL = URL(fileURLWithPath:"/usr/bin/iconutil")
pack.arguments = ["--convert","icns","--output",icon.path,temp.path]
try pack.run(); pack.waitUntilExit()
if pack.terminationStatus != 0 { exit(pack.terminationStatus) }
print(icon.path)
