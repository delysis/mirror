import Foundation

/// Positions are the wearer's anatomical sides while facing the Mac.
enum SensorRole:String,CaseIterable,Codable {
    case left,right,back
}

struct SensorJoint:Codable {
    let x,y,confidence:Float
    let meters:Float?
}

/// The raster, intrinsics and samples all describe one unmirrored exposure.
/// One packet carries sparse depth. No full scene mesh leaves the phone.
struct SensorFrame:Codable {
    let role:SensorRole
    let width,height:Int
    let fx,fy,cx,cy:Float
    let personCount:Int
    let joints:[String:SensorJoint]
    let jpeg:Data
    let mask:Data
    let maskWidth,maskHeight:Int

    private var valid:Bool {
        guard (80...1920).contains(width),(80...1920).contains(height),
              (20...8000).contains(fx),(20...8000).contains(fy),
              (0...Float(width)).contains(cx),(0...Float(height)).contains(cy),
              (0...100).contains(personCount),joints.count<=64,
              (0...512).contains(maskWidth),(0...512).contains(maskHeight),
              mask.count==maskWidth*maskHeight,
              mask.isEmpty || (maskWidth>8 && maskHeight>8),
              jpeg.isEmpty || ((4...950_000).contains(jpeg.count) && jpeg.starts(with:[0xff,0xd8]))
              else {return false}
        return joints.allSatisfy { key,p in
            key.utf8.count<=40 && (0...1).contains(p.x) && (0...1).contains(p.y) &&
            (0...1).contains(p.confidence) && (p.meters.map{(0.05...30).contains($0)} ?? true)
        }
    }
    func encoded()->Data? {
        let encoder=PropertyListEncoder()
        encoder.outputFormat = .binary
        guard valid,let data=try? encoder.encode(self),data.count<=1_000_000 else {return nil}
        return data
    }
    static func decode(_ data:Data)->Self? {
        guard data.count<=1_000_000,let f=try? PropertyListDecoder().decode(Self.self,from:data),
              f.valid else {return nil}
        return f
    }
}
