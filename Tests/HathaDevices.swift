import Foundation

/// Synthetic delivered views. No measured Mac FOV or fixed Continuity crop
/// is implied by a hardware family. See docs/camera-profiles.md.
enum HathaDevices {
    enum Kind { case mac, phone }
    struct Profile {
        let id:String
        let kind:Kind
        let focal:Float        // square pixels, normalized to 1280 x 720
        let fps:Float          // simulation cadence
        let basis:String
    }

    private static func equivalent(_ mm:Float)->Float {1280*mm/36}
    static let profiles:[Profile] = [
        Profile(id:"mac-720",kind:.mac,focal:640/tan(Float.pi/6),fps:30,basis:"60 degree narrow stress"),
        Profile(id:"mac-1080",kind:.mac,focal:910,fps:30,basis:"Existing Hatha reference"),
        Profile(id:"mac-center",kind:.mac,focal:640,fps:30,basis:"90 degree wide stress"),
        Profile(id:"phone-main26",kind:.phone,focal:equivalent(26),fps:30,basis:"26 mm equivalent estimate"),
        Profile(id:"phone-main24",kind:.phone,focal:equivalent(24),fps:30,basis:"24 mm equivalent estimate"),
        Profile(id:"phone-ultra13",kind:.phone,focal:equivalent(13),fps:30,basis:"13 mm equivalent estimate"),
        Profile(id:"phone-crop",kind:.phone,focal:equivalent(26)*1.25,fps:30,basis:"1.25x crop stress"),
        Profile(id:"phone-sensor",kind:.phone,focal:equivalent(24),fps:15,basis:"24 mm estimate at Companion timer cap"),
        Profile(id:"phone-sensor26",kind:.phone,focal:equivalent(26),fps:15,basis:"26 mm estimate at Companion timer cap")
    ]

    static func check() {
        precondition(Set(profiles.map(\.id)).count==profiles.count)
        for p in profiles {
            precondition(!p.id.isEmpty && p.id.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0==45 })
            precondition(!p.basis.isEmpty && [15,30].contains(p.fps))
            precondition((45...115).contains(2*atan(640/p.focal)*180/Float.pi))
        }
        let mac=profiles.filter{$0.kind == .mac},phone=profiles.filter{$0.kind == .phone}
        precondition(mac.count>=3 && mac.contains{$0.focal==910} &&
                     mac.contains{$0.focal<=640} && mac.contains{$0.focal>1100})
        for f:Float in [462.22,853.33,924.44,1155.56] {
            precondition(phone.contains{$0.fps==30 && abs($0.focal-f)<0.01})
        }
        precondition(phone.contains{$0.fps==15 && abs($0.focal-853.33)<0.01})
        precondition(phone.contains{$0.fps==15 && abs($0.focal-924.44)<0.01})
        print("PASS Hatha virtual lens coverage",mac.count,"Mac and",phone.count,"phone scenarios")
    }
}
