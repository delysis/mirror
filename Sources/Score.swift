import Foundation

enum Bearing:String,CaseIterable {
    case all="All", ahead="Ahead", crown="Crown", back="Back", root="Root", axial="Axis", free="Aim"
    var symbol:String {
        switch self {
        case .all:return "sun.max"
        case .ahead:return "circle.circle.fill"
        case .crown:return "arrow.up"
        case .back:return "circle.dashed"
        case .root:return "arrow.down"
        case .axial:return "arrow.up.and.down"
        case .free:return "scope"
        }
    }
    var angle:Float {
        switch self {
        case .crown,.axial:return .pi/2
        case .back:return .pi
        case .root:return .pi*1.5
        default:return 0
        }
    }
}

enum Region:Int {
    case none, feet, calves, thighs, hips, floor, abdomen, hands, arms, shoulders, jaw, eyes, ribs, skull, body, back
}

enum Chapter:String,CaseIterable {
    case room="Room", release="Release", heart="Heart", opening="Opening", prayer="Breastplate", rest="Stillness"
    var symbol:String {
        switch self {
        case .room:return "viewfinder"
        case .release:return "hand.raised"
        case .heart:return "heart"
        case .opening:return "sun.max"
        case .prayer:return "cross"
        case .rest:return "moon"
        }
    }
}

/// An authored score. Each cue has its own period of silence after the words.
/// A contraction always gives way to a longer release on the same geometry.
struct Cue {
    let chapter:Chapter
    let title:String
    let text:String
    let duration:Double
    let region:Region
    let aim:Bearing
    let effort:Bool
    let stage:Stage
    enum Stage {case plain, widen, expand, whole, rest}
    init(_ chapter:Chapter,_ title:String,_ text:String,_ seconds:Double,
         _ region:Region = .none,_ aim:Bearing = .all,_ stage:Stage = .plain,effort:Bool=false) {
        self.chapter=chapter;self.title=title;self.text=text;duration=seconds
        self.region=region;self.aim=aim;self.stage=stage;self.effort=effort
    }

    static let score:[Cue] = {
        var cues:[Cue]=[
            Cue(.room,"Room","Face a wall a few paces away. Feel the floor taking your weight.",13),
            Cue(.room,"Left","Imagine a camera high in the left corner of that wall, looking at you.",12),
            Cue(.room,"Notice","Where do you feel its attention?",9),
            Cue(.room,"Right","Place a second camera high on the right. What changes?",14),
            Cue(.room,"Behind","A third camera, just as high, on the wall behind you. Feel it looking at your back.",15,.back),
            Cue(.room,"Return","Take the cameras down. Feel the whole shape of your body at once.",15,.body),
            Cue(.release,"Weight","Let your breath come and go. Use just enough effort to feel the difference when you let go.",12)
        ]
        func pair(_ title:String,_ region:Region,_ tension:String,_ release:String) {
            cues.append(Cue(.release,title,tension,5.5,region,effort:true))
            cues.append(Cue(.release,title,release,16,region))
        }
        pair("Feet",.feet,"Curl your toes gently for three seconds.","Uncurl. Feel the space between the toes, then the soles against the floor.")
        pair("Calves",.calves,"Press the balls of your feet down lightly.","Release. Let the weight settle all the way back into your heels.")
        pair("Thighs",.thighs,"Firm the fronts of your thighs a little.","Let the knees soften. Notice the backs of the legs.")
        pair("Hips",.hips,"Gently squeeze the seat for a moment.","Release. Feel the two sides of the pelvis settle separately.")
        cues.append(Cue(.release,"Root","Notice the floor of the pelvis, between the sitting bones. Let it widen with the next easy breath.",18,.floor))
        pair("Belly",.abdomen,"Gently draw the belly inward. Keep breathing.","Let it go. Notice the movement beneath the lowest ribs.")
        pair("Hands",.hands,"Make two loose fists for a moment.","Unfold your hands. Feel the centers of the palms and the tips of the fingers.")
        pair("Arms",.arms,"Bend the elbows and lightly firm your arms.","Let the arms hang. Follow their weight up to the sockets of the shoulders.")
        pair("Shoulders",.shoulders,"Draw your shoulders a little toward your ears.","Let them fall. Feel the collarbones widen and the shoulder blades settle against the ribs.")
        pair("Face",.eyes,"Lift your eyebrows for a moment.","Smooth the forehead. Let the eyes rest in their sockets.")
        cues += [
            Cue(.release,"Jaw","Let your teeth part. Let the tongue lie broad and quiet in the mouth.",14,.jaw),
            Cue(.release,"Back","Feel the space between the shoulder blades. Notice the breath arriving there.",16,.back),
            Cue(.heart,"Ahead","Imagine a camera deep in your heart, looking straight ahead through the ribs.",16,.ribs,.ahead),
            Cue(.heart,"Notice","What are you noticing?",10,.none,.ahead),
            Cue(.heart,"Crown","Swivel it a quarter turn upward. Look out through the crown of your head.",17,.skull,.crown),
            Cue(.heart,"Back","Another quarter turn. Look out through your back, between your shoulder blades.",17,.back,.back),
            Cue(.heart,"Root","Turn it straight down. Look through the floor of your pelvis, through the perineum.",17,.floor,.root),
            Cue(.heart,"Axis","Give the camera a second lens. Look up through the crown and down through the root at once.",18,.none,.axial),
            Cue(.heart,"Notice","Can you feel both ends of that column from inside the heart?",15,.none,.axial),
            Cue(.opening,"Dome","Let the whole dome of the skull become a clear fish-eye lens. How wide can the view become?",21,.skull,.axial,.widen),
            Cue(.opening,"Open","Breathe into the illuminated column. As you breathe out, let the light spread and curve around you.",20,.none,.axial,.expand),
            Cue(.opening,"Surround","Let it rise through the center and return around the outside, like a fountain.",18,.none,.axial,.whole),
            Cue(.opening,"Whole","Feel your body as one shape. Let the light fill it, then spill a little past the skin.",20,.body,.all,.whole),
            Cue(.rest,"Stillness","Let the image go. What is still here?",22,.none,.all,.rest),
            Cue(.rest,"Room","Feel your feet again. Let your eyes find the room.",12,.feet,.all,.rest)
        ]
        return cues
    }()
    // A separate recitation, selected explicitly from the chapter menu.
    static let breastplate:[Cue]=[
        Cue(.prayer,"Within","Christ be with me, Christ within me,",9,.ribs),
        Cue(.prayer,"Behind","Christ behind me,",6,.back,.back),
        Cue(.prayer,"Before","Christ before me,",6,.ribs,.ahead),
        Cue(.prayer,"Beside","Christ beside me, Christ to win me,",9,.arms),
        Cue(.prayer,"Restore","Christ to comfort and restore me.",10,.body),
        Cue(.prayer,"Beneath","Christ beneath me,",7,.floor,.root),
        Cue(.prayer,"Above","Christ above me,",7,.skull,.crown),
        Cue(.prayer,"Quiet","Christ in quiet, Christ in danger,",10,.none,.axial),
        Cue(.prayer,"Hearts","Christ in hearts of all that love me,",10,.none,.axial,.expand),
        Cue(.prayer,"Stranger","Christ in mouth of friend and stranger.",15,.body,.all,.whole)
    ]
}
