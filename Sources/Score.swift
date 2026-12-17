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
    case focus="Focus", planes="Planes", contact="Touch", survey="Scan", soften="Soften"
    case center="Center", axis="Thread", current="Current"

    var symbol:String {
        switch self {
        case .focus:return "hands.and.sparkles"
        case .planes:return "square.3.layers.3d"
        case .contact:return "heart.circle"
        case .survey:return "scope"
        case .soften:return "leaf"
        case .center:return "circle.dotted"
        case .axis:return "arrow.up.and.down"
        case .current:return "waveform.path"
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
    enum Stage {
        case plain, widen, expand, whole, rest
        case down, up, posterior, anterior, rightward, leftward, turn, volume
    }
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
    // The scanner is an attentional image. A quiet region and an absent
    // sensation are both ordinary answers. The tracker scores neither.
    static let study:[Cue] = [
        Cue(.focus,"Palms","Bring your palms together as if in prayer. Part them by a finger’s width.",13,.hands),
        Cue(.focus,"Band","Feel the band of sensation between the palms. Heat, pressure, or simply the gap.",17,.hands),
        Cue(.focus,"This","As you feel it, say silently, This.",12,.hands),
        Cue(.focus,"Return","If attention wanders, say, Not. Come back to the gap. Then, This.",22,.hands),
        Cue(.focus,"Stay","Stay with that one place for a little while. Begin again whenever you like.",32,.hands),
        Cue(.planes,"Field","Rest your hands. Take in the far left and far right edges of sight together.",14),
        Cue(.planes,"Plane","Let the whole field be one flat picture. Let every part have equal weight.",16),
        Cue(.planes,"Down","Imagine a thin sheet of light. Feel the entire slice as it travels from crown to soles.",18,.none,.all,.down),
        Cue(.planes,"Up","Let it rise from the ground. Keep the places it has passed in awareness.",17,.none,.all,.up),
        Cue(.planes,"Through","From the front of your body, let the plane travel through to your back.",15,.none,.all,.posterior),
        Cue(.planes,"Forward","From the back, come forward. Feel the whole sheet at once.",15,.none,.all,.anterior),
        Cue(.planes,"Across","From your left side to your right. Include the space between your arms and your sides.",16,.none,.all,.rightward),
        Cue(.planes,"Across","Back from right to left. What stays present as the light moves on?",16,.none,.all,.leftward),
        Cue(.planes,"Turn","Stand the sheet through your middle. Turn it slowly around your center.",21,.none,.all,.turn),
        Cue(.planes,"Volume","Let the sheet thicken, until you can feel the whole volume of your body at once.",18,.none,.all,.volume),
        Cue(.planes,"Room","Now sweep the room in your imagination. Include the walls and the space below the floor.",19),
        Cue(.planes,"Sound","Listen in one direction. Now let all the sounds reach you together.",17),
        Cue(.contact,"Touch","If you like, rest one or both hands on your chest. Feel the contact from inside.",16,.ribs),
        Cue(.contact,"Breath","Imagine breathing into the space beneath your hands. Let the breath move at its own pace.",18,.ribs),
        Cue(.contact,"Heart","Notice a beat, warmth, or stillness. Let the room remain here too.",18,.ribs),
        Cue(.survey,"Home","Choose an easy place to return to. It might be the heart, the palms, or the soles.",16,.ribs),
        Cue(.survey,"Reach","From the heart, feel both shoulders. Keep the chest present as you include both hands.",17,.hands),
        Cue(.survey,"Back","Take in the face, the back of the head, and the space between your shoulder blades.",17,.back),
        Cue(.survey,"Below","Include your belly and pelvis. Feel both legs from inside, all the way to the feet.",21,.feet),
        Cue(.survey,"Quiet","Where is sensation faint or absent? Let one quiet patch share the field with your easy place.",21),
        Cue(.soften,"Choose","Stay with a comfortable area. Skip any movement that hurts. Keep breathing freely.",14),
        Cue(.soften,"Intend","Imagine the very start of a tiny squeeze.",6,.body,effort:true),
        Cue(.soften,"Release","Let it go. Feel whatever follows, and keep your easy place in awareness too.",20,.body),
        Cue(.soften,"Hips","Feel the crease of each hip. You can leave the legs resting.",12,.hips),
        Cue(.soften,"Hint","Just intend to float one knee.",6,.hips,effort:true),
        Cue(.soften,"Release","Let the effort go. Feel the depth of the hip, the belly, and your back together.",18,.hips),
        Cue(.soften,"Other","Imagine beginning to lift the other knee.",6,.hips,effort:true),
        Cue(.soften,"Release","Release. Include both sides of the pelvis in the space around the heart.",16,.hips),
        Cue(.soften,"Root","The pelvic floor can simply rest. If a gentle lift feels uncomfortable, skip it.",14,.floor),
        Cue(.soften,"Hint","If easy, imagine the faintest inward lift.",6,.floor,effort:true),
        Cue(.soften,"Release","Let go completely. Feel the space between the sitting bones as you breathe.",22,.floor),
        Cue(.center,"Here","Feel both feet from within. Where is the center you look out from right now?",16,.feet),
        Cue(.center,"There","Picture someone whose opinion matters. As you notice them, where does your center go?",18),
        Cue(.center,"Return","Let them stay in view. Feel your feet, your seat and the middle of your chest at once.",20,.ribs),
        Cue(.center,"Meet","Can you meet their eyes from here? Let the image fade. Look around the room.",18),
        Cue(.axis,"Thread","Imagine a fine, hollow thread from the base of the pelvis to the crown.",17,.back,.axial),
        Cue(.axis,"Up","Without changing the breath, trace attention up through belly, heart, throat and crown.",17,.back,.axial),
        Cue(.axis,"Down","Trace the way back. Is it as easy in this direction? Notice where the thread goes quiet.",19,.back,.axial),
        Cue(.axis,"Check","Can attention travel both ways comfortably, like air through a straw? If not, rest where it is easy.",21,.none,.axial),
        Cue(.current,"Gather","If it feels welcome, sense the belly and heart together. Let any movement come on its own.",17,.abdomen),
        Cue(.current,"Rise","Imagine a current rising up your back and curving over the crown.",18,.skull,.crown),
        Cue(.current,"Mouth","Let it touch the roof of your mouth. Soften your tongue and let the jaw rest.",17,.jaw),
        Cue(.current,"Radiate","If a spark rises from the belly to the heart, let it spread. Stillness is welcome too.",19,.ribs,.axial)
    ]
    static let path:[Cue] = {
        let split=study.firstIndex{$0.chapter == .survey}!
        return Array(study[..<split]) + score.filter{$0.chapter == .heart}
            + Array(study[split...]) + score.filter{$0.chapter == .opening || $0.chapter == .rest}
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
