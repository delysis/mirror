import Foundation
import simd

extension Rig {
    mutating func materials(_ p:Plate,pelvicLayer:PelvicLayer = .whole) {
        let ivory=V4(0.99,0.93,0.82,1),coral=V4(1,0.32,0.20,1)
        let teal=V4(0.29,0.86,0.82,1),gold=V4(1,0.72,0.29,1)
        let lamp=p == .radiant, anatomy=p == .whole || lamp
        func dye(_ ids:[Int],_ color:V4,_ alpha:Float) {
            for i in ids where transforms[i].active {transforms[i].ink=V4(color.x,color.y,color.z,alpha)}
        }
        if p == .pelvis {
            // A layer can change without a new frame. Keep the fitted bones
            // and only replace the material assignments on the display copy.
            for i in transforms.indices {transforms[i].ink = .zero}
            switch pelvicLayer {
            case .whole, .bones, .muscle:
                let bones:Float = pelvicLayer == .bones ? 1:pelvicLayer == .whole ? 0.85:0.24
                dye([16,17,125,126,127,128,129,130],ivory,bones)
                if pelvicLayer != .bones {
                    dye([149,150],V4(1,0.45,0.33,1),pelvicLayer == .muscle ? 0.98:0.48)
                    dye([159],gold,0.93)
                }
                if pelvicLayer == .whole {dye([162],teal,0.76)}
            case .floor, .bladder:
                dye([130],ivory,0.25)
                if pelvicLayer == .floor {dye([159],gold,1)}
                else {dye([162],teal,1)}
            }
            return
        }
        if p == .back {
            let orange=V4(1,0.465,0.245,1)
            let pearl=V4(0.98,0.935,0.835,1)
            dye([9,133,134,135,136,137,138,143,144,145,146,147,148,149,150,157,158],orange,0.94)
            dye([10,11,12,13],ivory,0.20)
            dye([14,15]+Array(30...67),ivory,0.41)
            dye([170,171],orange,0.87)
            dye([172],orange,0.89)
            dye([173],orange,0.58)
            dye([174],pearl,0.49)
            dye([1],ivory,0.31)
            dye([25],ivory,0.16)
            dye([0,24,130],ivory,0.29)
            dye([28,29]+Array(106...129),ivory,0.96)
            dye([26,27],ivory,0.59)
            return
        }
        let rose=V4(1,0.49,0.38,1),amber=V4(1,0.65,0.36,1)
        if p == .muscle || anatomy || p == .head {
            let muscles:[Int]
            if p == .head {muscles=Array(131...134)+Array(167...171)}
            else {muscles=Array(131...159)+Array(167...171)}
            for i in muscles {
                let a:Float=p == .muscle ? 0.94:p == .head ? 0.36:lamp ? 0.30:0.26
                dye([i],((i-131)/2)%2==0 ? rose:V4(0.93,0.35,0.27,1),i==159 ? max(a,0.66):a)
            }
        }
        if p == .head || anatomy {
            dye([166],V4(0.99,0.74,0.58,1),p == .head ? 0.80:0.57)
            dye([165],rose,0.63)
        }
        if p == .viscera || p == .torso || anatomy {
            dye([160,163],amber,anatomy ? 0.61:0.96)
            dye([161],V4(0.91,0.34,0.40,1),0.72)
            dye([162],amber,0.86)
            dye([164],rose,0.65)
        }
        if p == .head {
            dye([1,25,24]+Array(106...112),ivory,0.78)
            dye([3],teal,0.4)
            return
        }
        let level:Float=p == .bones ? 1 : lamp ? 0.51 : p == .torso || anatomy ? 0.70 : 0.29
        dye([0,24,26,27,28,29]+Array(106...130),ivory,level)
        if p.showsLimbs {
            dye([1,25],ivory,lamp ? 0.54:p == .muscle ? 0.32:p == .whole ? 0.66:0.93)
            dye(Array(10...21)+Array(30...105),ivory,lamp ? 0.64:p == .muscle ? 0.31:0.96)
        }
        if p == .bones {return}
        if p == .heart || anatomy || p == .torso {
            dye([2,23],coral,0.99)
            dye([5],V4(1,0.42,0.27,1),lamp ? 0.57:0.98)
        }
        if p == .torso || p == .breath || anatomy || p == .heart {
            let main=p == .breath
            dye([3],teal,main ? 1:p == .heart ? 0.19:lamp ? 0.45:0.66)
            dye([22],teal,main ? 0.48:p == .heart ? 0.09:0.22)
            dye([4],main ? gold:teal,main ? 0.80:p == .heart ? 0.1:0.38)
        }
        if p == .viscera || p == .torso || anatomy {
            dye([6],V4(0.84,0.35,0.32,1),lamp ? 0.50:0.84)
            dye([7],V4(1,0.55,0.33,1),lamp ? 0.53:0.87)
            dye([8],gold,lamp ? 0.44:0.78)
        }
        if p == .muscle || anatomy {dye([9],coral,anatomy ? 0.23:0.91)}
    }
}
