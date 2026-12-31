import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CoreImage

private let boneWhite=Color(red:0.96,green:0.93,blue:0.84)
private let patina=Color(red:0.47,green:0.88,blue:0.8)
private let ember=Color(red:1,green:0.49,blue:0.37)
private let midnight=Color(red:0.036,green:0.064,blue:0.078)
private let seam=Color.white.opacity(0.11)

private struct ToolStyle:ButtonStyle {
    var active=false
    var strong=false
    var tint=patina
    func makeBody(configuration:Configuration)->some View {
        Content(configuration:configuration,active:active,strong:strong,tint:tint)
    }
    private struct Content:View {
        let configuration:ButtonStyleConfiguration
        let active,strong:Bool
        let tint:Color
        @State private var hover=false
        @Environment(\.isEnabled) private var enabled
        var body:some View {
            configuration.label
                .foregroundStyle(strong ? midnight : active ? tint : hover ? .white : boneWhite.opacity(0.82))
                .background {
                    RoundedRectangle(cornerRadius:9,style:.continuous)
                        .fill(strong ? tint : active ? tint.opacity(hover ? 0.22:0.13):.white.opacity(hover ? 0.085:0))
                }
                .contentShape(Rectangle())
                .opacity(enabled ? (configuration.isPressed ? 0.64:1):0.31)
                .onHover {hover=$0}
        }
    }
}
private struct Tool:View {
    @Environment(\.controlSize) private var size
    let symbol:String
    let tip:String
    var active=false
    var action:()->Void
    init(_ symbol:String,_ tip:String,active:Bool=false,_ action:@escaping ()->Void) {
        self.symbol=symbol;self.tip=tip;self.active=active;self.action=action
    }
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:size == .small ? 13:15,weight:.medium))
                .frame(width:size == .small ? 30:34,height:size == .small ? 24:32)
        }
        .buttonStyle(ToolStyle(active:active))
        .help(tip).accessibilityLabel(tip)
    }
}

private let brass=Color(red:1,green:0.78,blue:0.40)

private struct GuideStrip:View {
    let reading:GuideReading
    let mirrored:Bool

    // Internal positive yaw points toward +x in the camera buffer. Draw
    // arrows in the same coordinates as the anatomy.
    private func angle(_ value:Float?)->String {
        guard let value,value.isFinite else {return "—"}
        let degrees=Int((atan2(sin(value),cos(value))*180/Float.pi).rounded())
        if degrees==0 {return "0°"}
        return ((degrees>0)==mirrored ? "←":"→")+String(abs(degrees))+"°"
    }
    private func cell(_ name:String,_ value:String)->some View {
        HStack(spacing:6) {
            Text(name).font(.system(size:11,weight:.medium)).foregroundStyle(boneWhite.opacity(0.8))
            Text(value).frame(width:43,alignment:.trailing)
                .foregroundStyle(value=="—" ? boneWhite.opacity(0.52):patina)
        }
        .accessibilityElement(children:.combine)
    }
    var body:some View {
        HStack(spacing:15) {
            cell("Scale",reading.scale.map {String(format:"%.0f%%",$0*100)} ?? "—")
            cell("Head",angle(reading.head))
            cell("Chest",angle(reading.chest))
            cell("Hips",angle(reading.hips))
                .help("Hip turn relative to this camera • Level and Rock appear in the standing check")
            if reading.linked {
                Image(systemName:"link").foregroundStyle(patina)
                    .accessibilityLabel("Shared 3D pose")
            }
            if reading.holding {Text("Hold").foregroundStyle(brass)}
        }
        .font(.system(size:12,weight:.medium,design:.monospaced))
        .fixedSize().padding(.horizontal,13).padding(.vertical,9)
        .background(midnight.opacity(0.88),in:RoundedRectangle(cornerRadius:10))
        .overlay {RoundedRectangle(cornerRadius:10).stroke(seam)}
        .help("Scale from each camera’s starting pose • Link means both views project one 3D pose • R to reset • Arrows follow the displayed view")
        .padding(14)
    }
}

struct SweepPanel:View {
    @ObservedObject var s:Session
    let guide:SweepGuide
    let stage:String
    let failure:String?
    private var fitted:Bool {stage=="Fitted"}
    private var finished:Bool {fitted || failure != nil}
    private var validating:Bool {stage=="Return" && guide.coverage.allSatisfy{$0>=1}}

    private func marker(_ index:Int)->some View {
        let degrees=SweepGuide.angles[index]
        let value=fitted ? 1:guide.coverage[index]
        let done=value>=1
        let current = !finished && !validating && index==guide.target
        let color=current ? brass:done ? patina:boneWhite.opacity(0.50)
        let side=degrees==0 ? "Center":degrees>0 ? "Left":"Right"
        let label="\(side) \(abs(degrees))°"
        return VStack(spacing:5) {
            ZStack {
                Circle().stroke(color.opacity(current ? 0.56:0.34),lineWidth:2)
                Circle().trim(from:0,to:value).stroke(color,style:StrokeStyle(lineWidth:2,lineCap:.round))
                    .rotationEffect(.degrees(-90))
                if done {Image(systemName:"checkmark").font(.system(size:9,weight:.bold))}
                else if current {Circle().fill(brass).frame(width:7,height:7)}
            }.frame(width:18,height:18)
            Text("\(abs(degrees))°").font(.system(size:11,weight:.medium,design:.monospaced))
        }.frame(width:32).foregroundStyle(color)
            .accessibilityElement(children:.ignore).accessibilityLabel(label)
            .accessibilityValue("\(current ? "Target, ":"")\(Int(value*100)) percent")
            .help("\(label) • \(Int(value*100))%")
    }

    @ViewBuilder private var instruction:some View {
        if let failure {
            Label(failure,systemImage:"exclamationmark.triangle")
                .foregroundStyle(ember).help(SweepCue.advice(failure).rawValue)
                .accessibilityHint(SweepCue.advice(failure).rawValue)
        } else if fitted {
            Label("Fitted",systemImage:"checkmark.circle.fill").foregroundStyle(patina)
                .help("Sweep saved for both cameras")
        } else {
            let cue:SweepCue=guide.degrees>0 ? .left:guide.degrees<0 ? .right:validating ? .center:.face
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:6) {
                    Image(systemName:guide.degrees==0 ? "scope":guide.degrees>0 ? "arrow.left":"arrow.right")
                    Text(guide.direction)
                    Text("\(abs(guide.degrees))°").monospacedDigit()
                }
                .foregroundStyle(brass).help(cue.rawValue)
                .accessibilityElement(children:.combine).accessibilityHint(cue.rawValue)
                if let issue=guide.issue {
                    Label(issue,systemImage:"exclamationmark.triangle").foregroundStyle(ember)
                        .help(SweepCue.advice(issue).rawValue).accessibilityHint(SweepCue.advice(issue).rawValue)
                } else if guide.atTarget {
                    Text("Hold").foregroundStyle(patina).help(SweepCue.hold.rawValue)
                } else {
                    Text(validating ? "Return":"Turn").foregroundStyle(boneWhite.opacity(0.78)).help(cue.rawValue)
                }
            }
        }
    }

    var body:some View {
        HStack(spacing:13) {
            instruction.frame(width:115,alignment:.leading)
            HStack(spacing:4) {
                ForEach(SweepGuide.mirroredTargets,id:\.self) {i in marker(i)}
            }
            Divider().frame(height:34)
            VStack(spacing:4) {
                Image(systemName:fitted ? "checkmark.seal.fill":"checkmark.seal").font(.system(size:18))
                Text("Verify").font(.system(size:11,weight:.medium))
            }
            .foregroundStyle(fitted ? patina:validating ? brass:boneWhite.opacity(0.48))
            .help("Return to center and hold while both cameras check the fit")
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(fitted ? "Fit verified":validating ? "Hold at center for verification":"Verification pending")
            if let failure {
                Button {s.startSweep()} label: {
                    Label("Retry",systemImage:"arrow.clockwise").frame(width:76,height:32)
                }.buttonStyle(ToolStyle(active:true)).disabled(!s.canSweep)
                    .help("\(SweepCue.advice(failure).rawValue) • Restart Sweep • Shift K")
                    .accessibilityHint(SweepCue.advice(failure).rawValue)
            }
            HStack(spacing:2) {
                Tool(s.sweepAudio ? "speaker.wave.2.fill":"speaker.slash","Sweep audio • N",active:s.sweepAudio) {
                    s.sweepAudio.toggle()
                }.keyboardShortcut("n",modifiers:[])
                    .accessibilityValue(s.sweepAudio ? "On":"Off")
                Tool("xmark",finished ? "Dismiss • Esc":"Cancel Sweep • Esc"){s.dismissSweep()}
            }
        }.font(.system(size:13,weight:.medium)).lineLimit(1).fixedSize()
            .padding(.leading,19).padding(.trailing,10).padding(.vertical,12)
            .background(midnight.opacity(0.95),in:RoundedRectangle(cornerRadius:14))
            .overlay {RoundedRectangle(cornerRadius:14).stroke(seam).allowsHitTesting(false)}
    }
}

private struct RadianceDial:View {
    @ObservedObject var s:Session
    @State private var starting:Double?
    private var amount:Double {s.power/2.3}
    private func adjust(_ value:Double) {
        if s.plate != .radiant {s.plate = .radiant;s.visible=true}
        s.power=min(2.3,max(0,value))
    }
    var body:some View {
        ZStack {
            Circle().trim(from:0,to:0.75).stroke(brass.opacity(0.22),style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(135))
            Circle().trim(from:0,to:0.75*amount).stroke(brass,style:StrokeStyle(lineWidth:2,lineCap:.round)).rotationEffect(.degrees(135))
            Circle().fill(boneWhite).frame(width:4,height:4).offset(y:-10).rotationEffect(.degrees(-135+270*amount))
            Image(systemName:"sun.max.fill").font(.system(size:11)).foregroundStyle(brass)
                .opacity(0.4+0.6*amount).shadow(color:brass.opacity(amount),radius:4)
        }.frame(width:20,height:20).padding(.horizontal,5).padding(.vertical,2)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance:2).onChanged { event in
            if starting==nil {starting=s.power}
            let delta=Double(event.translation.width-event.translation.height)
            adjust((starting ?? s.power)+delta/77)
        }.onEnded {_ in starting=nil})
        .onTapGesture(count:2){adjust(1)}
        .accessibilityElement().accessibilityLabel("Heart radiance")
        .accessibilityValue("\(Int((s.power*100).rounded())) percent")
        .accessibilityAdjustableAction{dir in adjust(s.power+(dir == .increment ? 0.1:-0.1))}
        .help("Heart radiance • Drag up or right • Double-click to reset • [ ]")
    }
}

private struct PulseMenu:View {
    @ObservedObject var s:Session
    @ObservedObject var sensor:HeartSensor
    @State private var invalid=false
    private var state:String {
        switch sensor.state {
        case .off:return "Off"
        case .unavailable:return "Unavailable"
        case .scanning:return "Searching"
        case .connecting:return "Connecting"
        case .connected:
            guard sensor.bpm != nil else {return "Connected"}
            return sensor.rrDriven ? "RR":"Pace"
        }
    }
    private func choose(_ source:PulseSource) {
        invalid=false
        guard source == .replay else {s.selectPulse(source);return}
        let dialog=NSOpenPanel()
        dialog.allowedContentTypes=[.commaSeparatedText,.plainText,.tabSeparatedText]
        dialog.allowsMultipleSelection=false
        dialog.canChooseDirectories=false
        guard dialog.runModal() == .OK,let url=dialog.url else {return}
        guard let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size<=2_000_000,
              let text=try? String(contentsOf:url,encoding:.utf8),
              let replay=IntervalReplay(text,start:ProcessInfo.processInfo.systemUptime)
        else {invalid=true;return}
        s.selectPulse(.replay,replay:replay)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Label("Pulse",systemImage:"waveform.path.ecg").foregroundStyle(brass)
                Spacer()
                if invalid {
                    Label("Invalid",systemImage:"exclamationmark.triangle")
                        .help("Use one raw RR or Live IBI value per line in milliseconds, between 300 and 2000.")
                } else if s.pulseSource == .sensor {
                    Text(state).help(sensor.rrDriven
                        ? "Reported intervals replay with a 1.4 second buffer. Exact timing on your body is unknown."
                        : "With a rate alone the light follows an estimated cadence.")
                } else if s.pulseSource == .video {
                    Text(s.running ? "Estimate":"Offline").help("Video needs active Mac capture. Remain still in even light.")
                }
            }
            HStack(spacing:3) {
                ForEach(PulseSource.allCases,id:\.self) { item in
                    Button {choose(item)} label:{
                        Text(item.rawValue).frame(maxWidth:.infinity,minHeight:28)
                    }.buttonStyle(ToolStyle(active:s.pulseSource==item)).help(item.help).accessibilityHint(item.help)
                }
            }
            if s.pulseSource == .sensor && !sensor.devices.isEmpty {
                Menu {
                    ForEach(sensor.devices) { d in
                        Button(d.name){sensor.select(d.id)}
                    }
                } label:{
                    Text(sensor.devices.first{$0.id==sensor.selected}?.name ?? "Devices")
                }.disabled(sensor.state != .scanning)
            }
            if s.pulseSource != .off {
                let values=s.pulseValues
                HStack {
                    Text(values.bpm.map{String(format:"%.0f bpm",$0)} ?? "— bpm")
                    Spacer()
                    if s.pulseSource != .video {
                        Text(values.rmssd.map{String(format:"RMSSD %.0f ms",$0)} ?? "RMSSD —")
                            .help("Rolling variability from 30–60 seconds of contiguous intervals. Gaps reset the window.")
                    }
                }.font(.system(size:12,design:.monospaced)).foregroundStyle(patina)
            }
        }.font(.system(size:12,weight:.medium))
    }
}

private struct Lamplight:View {
    @ObservedObject var s:Session
    private func dial(_ title:String,_ value:Binding<Double>,_ limits:ClosedRange<Double>,_ units:String)->some View {
        HStack(spacing:9) {
            Text(title).font(.system(size:12,weight:.medium)).frame(width:46,alignment:.leading)
            Slider(value:value,in:limits).controlSize(.small).accessibilityLabel(title)
            let number=units=="%" ? 100*value.wrappedValue:value.wrappedValue
            Text("\(Int(number.rounded()))\(units)").font(.system(size:11,design:.monospaced))
                .frame(width:39,alignment:.trailing).foregroundStyle(boneWhite.opacity(0.8))
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Label("Radiance",systemImage:"sun.max.fill").font(.system(size:17,weight:.medium,design:.serif)).foregroundStyle(brass)
                Spacer()
                Button("Reset"){s.bearing = .all;s.power=1;s.depth=0.82;s.pan=0;s.pitch=0}.controlSize(.small)
            }
            dial("Glow",$s.power,0...2.3,"%")
            dial("Depth",$s.depth,0...1,"%").help("Move the source deeper toward the back of the heart")
            Divider()
            PulseMenu(s:s,sensor:s.heartSensor)
            if let p=s.practice,p.cue.stage.isSlice {
                dial("Plane",Binding(get:{s.practice?.fraction ?? 0},set:{s.positionPlane($0)}),0...1,"%")
                    .help("Move the sheet through this sweep. Resume with Space.")
            }
            if s.practice==nil {
                Divider()
                HStack(spacing:5) {
                    ForEach(Bearing.allCases,id:\.self) { a in
                        Button {
                            s.bearing=a;s.plate = .radiant;s.visible=true
                        } label: {
                            VStack(spacing:5) {
                                Image(systemName:a.symbol).font(.system(size:14,weight:.medium))
                                Text(a.rawValue).font(.system(size:10)).fixedSize()
                            }.frame(width:40,height:46)
                        }.buttonStyle(ToolStyle(active:s.bearing==a,tint:brass)).help(a.rawValue)
                    }
                }
                if s.bearing == .free {
                    dial("Turn",$s.pan,-180...180,"°")
                    dial("Tilt",$s.pitch,-90...90,"°")
                }
            }
        }.tint(brass).padding(18).frame(width:354).preferredColorScheme(.dark)
            .onChange(of:s.power) {_,_ in s.plate = .radiant;s.visible=true}
            .onChange(of:s.depth) {_,_ in s.plate = .radiant;s.visible=true}
    }
}

private struct ScoreBar:View {
    @ObservedObject var s:Session
    let p:Practice
    @State private var chapters=false
    private var time:String {
        let seconds=Int(ceil(p.remaining))
        return String(format:"%d:%02d",seconds/60,seconds%60)
    }
    private func chapterList(_ chaptersToShow:[Chapter])->some View {
        VStack(alignment:.leading,spacing:3) {
            ForEach(chaptersToShow,id:\.self) { c in
                if c == .prayer {Divider().frame(width:162)}
                Button {chapters=false;s.begin(c)} label: {
                    Label(c.rawValue,systemImage:c.symbol).frame(width:142,height:32,alignment:.leading).padding(.horizontal,10)
                }.buttonStyle(ToolStyle(active:p.cue.chapter==c,tint:brass))
            }
        }
    }
    var body:some View {
        VStack(spacing:0) {
            GeometryReader { g in
                ZStack(alignment:.leading) {
                    Rectangle().fill(.white.opacity(0.10))
                    Rectangle().fill(brass).frame(width:g.size.width*p.progress)
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onEnded { x in
                    let i=min(p.cues.count-1,max(0,Int(x.location.x/g.size.width*CGFloat(p.cues.count))))
                    s.move(i-p.index)
                })
            }.frame(height:3).help("Jump to a cue")
            HStack(spacing:10) {
                Button {chapters.toggle()} label: {
                    HStack(spacing:6) {
                        Image(systemName:p.cue.chapter.symbol)
                        Text(p.cue.chapter.rawValue).lineLimit(1).fixedSize()
                        Image(systemName:"chevron.down").font(.system(size:9,weight:.bold))
                    }.font(.system(size:12.5,weight:.medium)).frame(width:124,height:32)
                }.buttonStyle(ToolStyle(active:true,tint:brass)).help("Practice chapters • Focus starts the attention sequence")
                .popover(isPresented:$chapters,arrowEdge:.top) {
                    HStack(alignment:.top,spacing:8) {
                        chapterList(Chapter.allCases.filter{ch in !Cue.study.contains{$0.chapter==ch}})
                        Divider()
                        chapterList(Chapter.allCases.filter{ch in Cue.study.contains{$0.chapter==ch}})
                    }.fixedSize().padding(9).preferredColorScheme(.dark)
                }
                HStack(spacing:2) {
                    Tool("backward.end.fill","Previous • ←"){s.move(-1)}.keyboardShortcut(.leftArrow,modifiers:[])
                    Tool(p.complete ? "arrow.counterclockwise":p.paused ? "play.fill":"pause.fill",
                         p.complete ? "Replay":p.paused ? "Resume • Space":"Pause • Space",active:true){s.play()}
                         .keyboardShortcut(.space,modifiers:[])
                    Tool("forward.end.fill","Next • →"){s.move(1)}.disabled(p.complete).keyboardShortcut(.rightArrow,modifiers:[])
                }
                Spacer(minLength:2)
                if s.captions && !p.complete {
                    Text(p.cue.text).font(.system(size:17,weight:.regular,design:.serif))
                        .multilineTextAlignment(.center).lineSpacing(2).lineLimit(3).minimumScaleFactor(0.81)
                        .foregroundStyle(boneWhite).frame(maxWidth:665)
                } else {
                    Text(p.complete ? "Stillness":p.cue.title).font(.system(size:16,design:.serif)).foregroundStyle(boneWhite)
                }
                Spacer(minLength:2)
                Text(time).font(.system(size:11,design:.monospaced)).foregroundStyle(boneWhite.opacity(0.76)).frame(width:43)
                HStack(spacing:2) {
                    Tool(s.voice ? "speaker.wave.2.fill":"speaker.slash","Narration • N",active:s.voice){s.voice.toggle()}
                        .keyboardShortcut("n",modifiers:[])
                    Tool("captions.bubble","Captions",active:s.captions){s.captions.toggle()}.disabled(!s.voice)
                    Tool("xmark","End practice • Esc"){s.finish()}
                }
            }.padding(.horizontal,20).frame(height:79).background(midnight)
        }
    }
}

private struct Adjustments: View {
    @ObservedObject var s:Session
    private func row(_ label:String,_ value:Binding<Double>,_ range:ClosedRange<Double>)->some View {
        HStack(spacing:12) {
            Text(label).font(.system(size:12,weight:.medium)).frame(width:53,alignment:.leading)
            Slider(value:value,in:range).accessibilityLabel(label).controlSize(.small)
            Text(String(format:"%.0f%%",value.wrappedValue*100))
                .font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary).frame(width:43,alignment:.trailing)
        }
    }
    var body:some View {
        VStack(spacing:15) {
            HStack {
                Text("Registration").font(.system(size:17,weight:.medium,design:.serif))
                Spacer()
                Button("Reset"){s.reset()}.controlSize(.small).help("Reset the fit and return to tracking • R")
            }
            row("Scale",$s.sizeFactor,0.78...1.32)
            row("Head",$s.headFactor,0.80...1.23)
            HStack(spacing:12) {
                Text("Blades").font(.system(size:12,weight:.medium)).frame(width:53,alignment:.leading)
                Slider(value:$s.scapula,in:-15...20,step:1).controlSize(.small).accessibilityLabel("Scapular spacing")
                Button {s.scapula=0} label: {
                    Text(String(format:"%+.0f mm",s.scapula)).font(.system(size:10,design:.monospaced)).frame(width:43,alignment:.trailing)
                }.buttonStyle(.plain).foregroundStyle(patina).help("Reset blade spacing")
            }.help("Fine-tune both shoulder blades • Positive moves outward • Saved with this mirror")
            row("Width",$s.trim.width,0.65...1.40)
            row("Height",$s.trim.height,0.65...1.40)
            row("Across",$s.trim.x,-0.55...0.55)
            row("Down",$s.trim.y,-0.55...0.55)
            Divider()
            row("Light",$s.light,0.0...1.0)
            row("Glow",$s.power,0.0...2.1)
            HStack {
                Button {s.calibrate(frontOnly:true)} label: {Label("Quick",systemImage:"person.crop.rectangle")}
                    .disabled(!s.hasFrame || s.held || s.fixed != nil || s.scanProgress != nil || s.practice != nil)
                    .help("Front only • Keep your shoulders visible • Q")
                if s.dual {
                    Button {s.startSweep()} label: {Label("Sweep",systemImage:"rotate.3d")}
                        .disabled(!s.canSweep)
                        .help("After a paired scan, turn slowly each way and face forward again • Shift K")
                }
                Spacer()
                if let shape=s.shape {
                    Label(String(shape.frontViews),systemImage:"person.fill")
                    Label(String(shape.sideViews),systemImage:"rotate.3d")
                }
            }.font(.system(size:12,design:.monospaced))
            if s.calibrated {
                HStack {
                    Label("Calibrated",systemImage:"checkmark.circle.fill").foregroundStyle(patina)
                    Spacer()
                    Button("Forget"){s.forget()}.help("Clear the saved proportions on this Mac")
                }
            }
        }
        .tint(patina).padding(20).frame(width:315).preferredColorScheme(.dark)
    }
}

private struct StandingBar:View {
    @ObservedObject var s:Session
    @State private var index=0
    private let cues=[
        ("Ground","Feel both feet. Let your knees stay easy."),
        ("Crown","Let your crown rise and your shoulders settle."),
        ("Breath","Let the lower ribs move with an ordinary breath."),
        ("Ease","Use half the effort. Is there more room to breathe?")
    ]
    private func measure(_ name:String,_ angle:Float?,_ help:String,level:Bool=false)->some View {
        let d=angle.map{Int(($0*180 / .pi).rounded())}
        let value=d.map{n in
            if n==0 {return "0°"}
            if level {return (n>0 ? "R↑":"L↑")+String(abs(n))+"°"}
            return (n>0 ? "+":"−")+String(abs(n))+"°"
        } ?? "—"
        return VStack(alignment:.leading,spacing:4) {
            Text(name).font(.system(size:11,weight:.medium)).foregroundStyle(boneWhite.opacity(0.8))
            Text(value).font(.system(size:14,weight:.medium,design:.monospaced))
                .foregroundStyle(d==nil ? boneWhite.opacity(0.46):patina)
        }.frame(width:57,alignment:.leading)
            .accessibilityElement(children:.combine).help(help)
    }
    var body:some View {
        let reading=s.stanceReading
        HStack(spacing:11) {
            HStack(spacing:5) {
                Image(systemName:"figure.stand")
                Text(cues[index].0)
            }.frame(width:80).font(.system(size:13,weight:.medium)).foregroundStyle(brass)
            Tool("chevron.left","Previous standing cue • ←"){index=max(0,index-1)}
                .disabled(index==0).keyboardShortcut(.leftArrow,modifiers:[])
            Text(cues[index].1).font(.system(size:17,design:.serif)).foregroundStyle(boneWhite)
                .lineLimit(2).minimumScaleFactor(0.86).multilineTextAlignment(.center)
                .frame(maxWidth:.infinity)
            Tool(index==cues.count-1 ? "arrow.counterclockwise":"chevron.right",
                 "Next standing cue • →"){index=(index+1)%cues.count}
                .keyboardShortcut(.rightArrow,modifiers:[])
            Divider().frame(height:30)
            measure("Level",reading.level,"Higher hip • Face the camera with both hips visible",level:true)
            if s.dual {
                measure(reading.relative ? "Δ Lean":"Lean",reading.lean,"Shoulder over hip in profile • Positive is forward • Δ from scan")
                measure(reading.relative ? "Δ Head":"Head",reading.head,"Ear over shoulder in profile • Positive is forward • Δ from scan")
                VStack(alignment:.leading,spacing:4) {
                    Text("Δ Shift").font(.system(size:11,weight:.medium)).foregroundStyle(boneWhite.opacity(0.8))
                    Text(reading.shift.map{String(format:"%+.0f%%",$0*100)} ?? "—")
                        .font(.system(size:14,weight:.medium,design:.monospaced))
                        .foregroundStyle(reading.shift==nil ? boneWhite.opacity(0.46):patina)
                }.frame(width:60,alignment:.leading)
                    .help("Hips relative to shoulders • Positive is forward • Percent of shoulder span since scan")
            }
            measure("Δ Rock",reading.rock,s.dual
                    ? "Estimated change from the back outline or waistband since scan • Positive is front down"
                    : "Complete the full scan and return to the same side view • Estimated change since scan • Positive is front down")
            Tool("xmark","Close standing check • D"){s.stance=false}
        }.padding(.horizontal,16).frame(height:62).background(midnight)
    }
}

/// A view onto the reference mesh. It never changes registration or scan state.
private struct AtlasCamera {
    var angle=StudyOrbit()
    var offset=V2.zero
    var panning=false

    func translated(_ delta:CGSize, in size:CGSize)->Self {
        var copy=self
        let w=max(1,Float(size.width)),h=max(1,Float(size.height))
        if panning {
            let pan=offset+V2(Float(delta.width)/w,Float(delta.height)/h)
            let bound=0.48*angle.zoom
            copy.offset=V2(clipped(pan.x,-bound,bound),clipped(pan.y,-bound,bound))
        } else {
            let k=Float.pi/min(w,h)
            copy.angle.yaw=(angle.yaw+k*Float(delta.width)).remainder(dividingBy:2 * .pi)
            copy.angle.pitch=clipped(angle.pitch+k*Float(delta.height),-.pi/2,.pi/2)
        }
        return copy
    }

    func zoomed(_ factor:Float)->Self {
        var copy=self
        copy.angle.zoom=clipped(angle.zoom*factor,0.5,6)
        copy.offset *= copy.angle.zoom/angle.zoom
        return copy
    }

    func apply(to e:inout Exposure,opposite:Bool) {
        // The tracker uses subject yaw. Study uses the viewer's azimuth.
        e.atlasYaw=(opposite ? .pi:0)-angle.yaw
        e.atlasPitch=opposite ? -angle.pitch:angle.pitch
        e.atlasZoom=angle.zoom
        e.atlasHorizontal=offset.x
        e.atlasCenter=offset.y
    }
}

private struct AtlasPane:View {
    let renderer:Renderer
    @ObservedObject var s:Session
    @Binding var camera:AtlasCamera
    @Binding var split:Bool?
    let layer:PelvicLayer
    let quiet:Bool
    @GestureState private var drag=CGSize.zero
    @GestureState private var zoom:CGFloat=1

    private func view(_ pose:AtlasCamera,_ opposite:Bool)->Exposure {
        var exposure=s.exposure
        exposure.pelvicLayer=layer
        pose.apply(to:&exposure,opposite:opposite)
        return exposure
    }

    @ViewBuilder private func image(_ exposure:Exposure,in size:CGSize)->some View {
        #if MIRROR_LAYOUT_TEST
        Image(nsImage:LayoutChecks.atlas(renderer,exposure,in:size)).resizable()
        #else
        MirrorSurface(renderer:renderer,exposure:exposure) {s.error=$0}
        #endif
    }

    private func pane(_ pose:AtlasCamera,_ opposite:Bool,_ size:CGSize)->some View {
        let top = quiet || s.plate == .pelvis ? 0 : MirrorInterface.titleBarHeight
        var e=view(pose,opposite)
        e.atlasTopInset=Float(top/size.height)
        return image(e,in:size).frame(width:size.width,height:size.height).viewFrame(e.facing,top:top)
    }

    private func displacement(_ value:DragGesture.Value,in size:CGSize)->CGSize {
        var delta=value.translation
        if !camera.panning {
            // The starting pane determines handedness for the entire drag.
            let opposite=value.startLocation.x>size.width
            let yaw=camera.angle.yaw + (opposite ? .pi:0)
            if !ViewFacing(yaw:yaw,pitch:camera.angle.pitch).mirrored {delta.width.negate()}
        }
        return delta
    }

    private func controls(_ paired:Bool)->some View {
        HStack(spacing:4) {
            Tool("square.split.2x1","Opposite views",active:paired) {split = !paired}
            DragMode(panning:$camera.panning)
            Divider().frame(height:16).padding(.horizontal,4)
            ForEach(StudyOrbit.angles.indices,id:\.self) { i in
                let (name,yaw,pitch)=StudyOrbit.angles[i]
                let selected=abs((camera.angle.yaw-yaw).remainder(dividingBy:2 * .pi))<0.01 &&
                    abs(camera.angle.pitch-pitch)<0.01
                Button {
                    camera.angle.yaw=yaw
                    camera.angle.pitch=pitch
                } label: {
                    Text(name).font(.system(size:12,weight:.medium))
                        .padding(.horizontal,8).frame(height:28)
                }.buttonStyle(ToolStyle(active:selected))
                .help("View from \(name.lowercased()) • Left and right belong to the body")
            }
            Divider().frame(height:16).padding(.horizontal,4)
            Tool("minus.magnifyingglass","Zoom out • −") {camera=camera.zoomed(1/1.25)}
                .disabled(camera.angle.zoom<=0.5)
            Tool("plus.magnifyingglass","Zoom in • +") {camera=camera.zoomed(1.25)}
                .disabled(camera.angle.zoom>=6)
        }.padding(4).background(midnight,in:RoundedRectangle(cornerRadius:12))
        .overlay {RoundedRectangle(cornerRadius:12).stroke(seam)}
    }

    var body:some View {
        GeometryReader { g in
            let paired=split ?? (g.size.width>=g.size.height*1.6)
            let size=CGSize(width:g.size.width/(paired ? 2:1),height:max(1,g.size.height-(quiet ? 0:48)))
            let pose=camera.translated(drag,in:size).zoomed(Float(zoom))
            VStack(spacing:0) {
                HStack(spacing:0) {
                    pane(pose,false,size)
                    if paired {
                        pane(pose,true,size)
                    }
                }
                .overlay {if paired {seam.frame(width:1)}}
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:2)
                    .updating($drag) { value,d,_ in d=displacement(value,in:size) }
                    .onEnded {camera=camera.translated(displacement($0,in:size),in:size)})
                .simultaneousGesture(MagnifyGesture()
                    .updating($zoom) { value,z,_ in z=value.magnification }
                    .onEnded {camera=camera.zoomed(Float($0.magnification))})
                .accessibilityElement(children:.ignore)
                .accessibilityLabel(s.plate.detailed)
                .accessibilityValue(paired ? pose.angle.orientation.rawValue + ", " + ViewFacing(yaw:pose.angle.yaw + .pi,pitch:-pose.angle.pitch).rawValue : pose.angle.orientation.rawValue)
                .accessibilityHint(camera.panning ? "Drag to move the body. Pinch to zoom." :
                    "Drag to rotate the body. Pinch to zoom.")
                if !quiet {controls(paired).frame(height:48)}
            }
        }.clipped()
    }
}

private struct CameraPane:View {
    let renderer:Renderer
    @ObservedObject var stream:Session
    @ObservedObject var controls:Session
    let quiet:Bool
    let pelvicLayer:PelvicLayer
    private var exposure:Exposure {
        var e=stream.exposure(using:controls)
        e.pelvicLayer=pelvicLayer
        return e
    }
    private var isPhone:Bool {stream !== controls}
    private var retry:Bool {isPhone && controls.room==nil && !stream.running && controls.state == .live}
    @ViewBuilder private func image(_ exposure:Exposure)->some View {
        #if MIRROR_LAYOUT_TEST
        if let img=NSImage(contentsOfFile:LayoutChecks.canvas) {
            Image(nsImage:img).resizable().scaledToFit()
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        } else {Color.black}
        #else
        MirrorSurface(renderer:renderer,exposure:exposure) { message in
            stream.stop()
            controls.error=message
        }
        #endif
    }
    private var badge:some View {
        HStack(spacing:7) {
            Image(systemName:isPhone ? "iphone":"laptopcomputer")
            Text(isPhone ? (controls.room?.primary?.rawValue.capitalized ?? "iPhone"):"Mac")
            Circle().fill(stream.hasFrame ? patina:brass).frame(width:6,height:6)
            Text(stream.status).foregroundStyle(boneWhite.opacity(0.82))
        }.font(.system(size:12,weight:.medium))
            .foregroundStyle(boneWhite).padding(.horizontal,11).frame(height:30)
            .background(midnight.opacity(0.88),in:Capsule())
            .overlay {Capsule().stroke(seam)}
            .help(stream.statusHelp).padding(14)
    }
    var body:some View {
        GeometryReader { g in
            let e=exposure
            let top = quiet || stream.plate == .pelvis ? 0 : MirrorInterface.titleBarHeight
            image(e)
                .frame(width:g.size.width,height:g.size.height)
                .viewFrame(e.facing,trailing:!quiet && controls.dual,top:top)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:2).onChanged {
                    stream.drag(start:$0.startLocation,translation:$0.translation,in:g.size)
                }.onEnded {_ in stream.endDrag()})
                .overlay(alignment:.topLeading) {
                    if !quiet && controls.dual {badge.padding(.top,top)}
                }
                .overlay(alignment:.bottomLeading) {
                    if !quiet,let reading=stream.guideReading {GuideStrip(reading:reading,mirrored:e.facing.mirrored)}
                }
                .overlay {
                    if retry {
                        Button {controls.retryPhone()} label: {
                            Label("Retry",systemImage:"arrow.clockwise").frame(width:94,height:34)
                        }.buttonStyle(ToolStyle(active:true)).help("Reconnect the iPhone")
                    } else if isPhone && !stream.hasFrame {
                        ProgressView().controlSize(.small)
                    }
                }
        }.clipped()
    }
}

struct SensorPanel:View {
    @ObservedObject var room:SensorRoom
    let close:()->Void
    private static let context=CIContext()
    static func qr(_ code:String)->CGImage? {
        let params:[String:Any]=["inputMessage":Data(code.utf8),"inputCorrectionLevel":"M"]
        guard let image=CIFilter(name:"CIQRCodeGenerator",parameters:params)?.outputImage else {return nil}
        let enlarged=image.transformed(by:CGAffineTransform(scaleX:6,y:6))
        return context.createCGImage(enlarged,from:enlarged.extent)
    }
    var body:some View {
        VStack(spacing:16) {
            HStack {
                Label("Sensors",systemImage:"iphone.radiowaves.left.and.right")
                    .font(.system(size:17,weight:.medium,design:.serif))
                Spacer()
                Text(String(room.count)+"/3").font(.system(.caption,design:.monospaced))
                Tool("power","Disconnect phones and retire this code",active:true,close)
            }
            Group {
                if let code=room.code,let qr=Self.qr(code) {
                    Image(decorative:qr,scale:1).interpolation(.none).resizable().scaledToFit()
                        .padding(21).background(Color.white,in:RoundedRectangle(cornerRadius:12))
                        .accessibilityLabel("Pair Mirror Sensor").help("Scan with Mirror Sensor on the same local network")
                } else if room.failed {
                    Label("Offline",systemImage:"wifi.slash").foregroundStyle(ember)
                        .help("Connect to a local network, then restart pairing")
                } else {ProgressView().controlSize(.small)}
            }.frame(width:246,height:246)
            HStack(spacing:0) {
                ForEach(SensorRole.allCases,id:\.rawValue) { role in
                    let live=room.active.contains(role)
                    let depth=room.depth.contains(role)
                    VStack(spacing:6) {
                        Image(systemName:depth ? "sensor.tag.radiowaves.forward":live ? "iphone":"circle.dotted")
                            .font(.system(size:18))
                        Text(role.rawValue.capitalized).font(.system(size:12,weight:.medium))
                    }.frame(maxWidth:.infinity)
                        .foregroundStyle(live ? patina:boneWhite.opacity(0.48))
                        .help(depth ? "Receiving depth":live ? "Receiving landmarks":"No stream")
                }
            }
        }.foregroundStyle(boneWhite).frame(width:246).padding(20).background(midnight)
    }
}

struct MirrorInterface:View {
    // Stay within the native drag region even on systems with a shorter bar.
    static let titleBarHeight=NSWindow.frameRect(forContentRect:.zero,styleMask:.titled).height
    static let chromeHeight:CGFloat=62+1
    let renderer:Renderer
    @ObservedObject var s:Session
    @State private var tuning=false
    @State private var source=false
    @State private var quiet=false
    @State private var glow=false
    @State private var sensors=false
    @State private var studyEntry:StudyEntry?
    @State private var atlas=AtlasCamera()
    @State private var split:Bool?
    @State private var pelvicLayer:PelvicLayer = .whole
    private var exploring:Bool {!s.running && s.practice==nil}
    private func resetAtlas() {
        atlas=AtlasCamera()
        if s.plate == .back {atlas.angle.yaw = .pi}
        if s.plate == .pelvis && pelvicLayer == .floor {atlas.angle.pitch = -.pi/2}
    }
    private var pelvicLayers:some View {
        HStack(spacing:2) {
            ForEach(PelvicLayer.allCases,id:\.self) { layer in
                Button {
                    // Keep the view fixed across layers at the same scale.
                    let reframe=pelvicLayer.height != layer.height
                    pelvicLayer=layer
                    s.visible=true
                    if reframe {resetAtlas()}
                } label: {
                    Text(layer.rawValue).font(.system(size:12,weight:.medium))
                        .padding(.horizontal,10).frame(height:28)
                }
                .buttonStyle(ToolStyle(active:pelvicLayer==layer,tint:brass))
                .help(layer == .floor ? "Pelvic floor":"Pelvis • "+layer.rawValue)
            }
        }
        .padding(4).background(midnight.opacity(0.92),in:RoundedRectangle(cornerRadius:12))
        .overlay {RoundedRectangle(cornerRadius:12).stroke(seam)}
    }
    private var practiceTools:some View {
        HStack(spacing:2) {
            RadianceDial(s:s)
            Button {glow.toggle()} label: {
                Image(systemName:"chevron.down").font(.system(size:10,weight:.bold)).frame(width:18,height:24)
            }.buttonStyle(ToolStyle(active:glow,tint:brass))
                .help("Heart depth and direction • L").keyboardShortcut("l",modifiers:[])
                .popover(isPresented:$glow,arrowEdge:.bottom){Lamplight(s:s)}
            Button {if s.practice==nil {s.begin()} else {s.finish()}} label: {
                HStack(spacing:6) {
                    Image(systemName:"sparkles")
                    Text("Practice").font(.system(size:12,weight:.medium))
                }.frame(width:85,height:24)
            }.buttonStyle(ToolStyle(active:s.practice != nil,tint:brass))
                .disabled(s.scanProgress != nil)
                .help(s.practice==nil ? "Camera Tech • Guided relaxation and attention • T":"End practice • T")
                .keyboardShortcut("t",modifiers:[])
        }
    }

    private var header:some View {
        HStack(spacing:4) {
            HStack(spacing:8) {
                Circle().fill(s.running ? (s.activeFit == nil || s.held ? .orange : patina) : s.state == .off ? boneWhite.opacity(0.48):ember).frame(width:6,height:6)
                Text(s.status.uppercased()).font(.system(size:10.5,weight:.medium,design:.monospaced))
                    .tracking(1.5).foregroundStyle(boneWhite.opacity(0.88)).lineLimit(1).fixedSize()
            }.help(s.statusHelp)
            Tool("info.circle","Anatomy and narration credits") {source.toggle()}
                .popover(isPresented:$source,arrowEdge:.bottom) {credits}
            Button {
                if let p=s.practice,!p.paused {s.play()}
                if s.running {s.stop()}
                studyEntry = .practice
            } label: {
                HStack(spacing:5) {
                    Image(systemName:"book.closed")
                    if exploring { Text("Study").font(.system(size:12,weight:.medium)) }
                }.padding(.horizontal,7).frame(minWidth:30,minHeight:24)
            }.buttonStyle(ToolStyle(active:studyEntry == .practice))
             .help("Study • Realization++, anatomy and practice history • I")
             .accessibilityLabel("Study")
             .keyboardShortcut("i",modifiers:[])
             .sheet(item:$studyEntry) { entry in
                 StudyView(renderer:renderer,startInPelvis:s.plate == .pelvis,startOnMap:entry == .map)
                     .frame(minWidth:695,idealWidth:940,minHeight:465,idealHeight:675)
             }
            if exploring {
                Button {
                    studyEntry = .map
                } label: {
                    Label("Map",systemImage:"map").font(.system(size:12,weight:.medium))
                        .padding(.horizontal,7).frame(height:24)
                }.buttonStyle(ToolStyle(active:studyEntry == .map))
                 .help("Body map • Select anatomy for Realization++ • M")
                 .keyboardShortcut("m",modifiers:[])
            }
            Spacer(minLength:12)
            if s.state == .denied {
                Tool("gearshape","Camera privacy settings"){s.cameraSettings()}
            }
            practiceTools
            if s.practice == nil {
            Tool(s.held ? "play.fill":"pause.fill",s.held ? "Resume • Space":"Freeze • Space",active:s.held){s.freeze()}
                .keyboardShortcut(.space,modifiers:[]).disabled(!s.hasFrame)
            Button {s.calibrate()} label: {
                HStack(spacing:6) {
                    if let f=s.scanProgress {
                        ZStack {
                            Circle().stroke(patina.opacity(0.25),lineWidth:2)
                            Circle().trim(from:0,to:f).stroke(patina,lineWidth:2).rotationEffect(.degrees(-90))
                        }.frame(width:14,height:14)
                    } else {
                        Image(systemName:s.calibrationFailed ? "arrow.clockwise":s.calibrated ? "checkmark.circle":"person.crop.rectangle")
                    }
                    Text(s.scanProgress != nil ? "Cancel" : s.calibrationFailed ? "Retry":s.calibrated ? "Rescan":"Scan")
                        .font(.system(size:12,weight:.medium))
                }.frame(width:78,height:24)
            }.buttonStyle(ToolStyle(active:s.progress != nil || s.calibrated))
                .help(s.scanProgress != nil ? "Cancel calibration • K" : s.dual ? "Face the Mac • K for both angles • Shift K to refine with a slow turn • Q for front only":"Front, side, then front again • K   /   Front only • Q")
                .keyboardShortcut("k",modifiers:[]).disabled(!s.hasFrame || s.held || s.fixed != nil)
            if s.dual {
                Button {if s.sweeping {s.dismissSweep()} else {s.startSweep()}} label: {
                    Label("Sweep",systemImage:"rotate.3d")
                        .font(.system(size:12,weight:.medium)).frame(width:78,height:24)
                }.buttonStyle(ToolStyle(active:s.sweeping || s.canSweep,tint:s.sweeping ? brass:patina))
                    .keyboardShortcut("k",modifiers:.shift).disabled(!s.sweeping && !s.canSweep)
                    .help(s.sweeping ? "Cancel Sweep • Shift K":"After a paired scan, turn slowly each way and face forward again • Shift K")
                    .accessibilityLabel(s.sweeping ? "Cancel Sweep":"Sweep")
                    .accessibilityHint("Refine a paired scan by slowly turning each way")
            }
            Button(""){s.calibrate(frontOnly:true)}.frame(width:0,height:0).opacity(0)
                .keyboardShortcut("q",modifiers:[]).disabled(!s.hasFrame || s.held || s.fixed != nil || s.scanProgress != nil)
                .accessibilityHidden(true)
            Tool(s.fixed == nil ? "pin":"pin.fill","Pin the torso and drag either shoulder ring • P",active:s.fixed != nil){s.pin()}
                .keyboardShortcut("p",modifiers:[]).disabled(!s.canPin)
            }
            Tool("scope",s.plate == .back ? "Crosses mark the inner edge and lower tip of each blade • G":"Gold rings show camera landmarks. Mint dots show the fitted model. • G",active:s.guides){s.guides.toggle()}
                .keyboardShortcut("g",modifiers:[])
            Tool("slider.horizontal.3","Registration and camera light • A",active:tuning){tuning.toggle()}
                .keyboardShortcut("a",modifiers:[]).popover(isPresented:$tuning,arrowEdge:.bottom) {Adjustments(s:s)}
            Tool("figure.stand","Standing check • D",active:s.stance){s.stance.toggle()}
                .keyboardShortcut("d",modifiers:[]).disabled(s.practice != nil)
            Tool("iphone",s.dual ? "Remove the iPhone view • U":"Add iPhone via Continuity Camera • U",active:s.dual){s.togglePhone()}
                .keyboardShortcut("u",modifiers:[]).disabled(s.room != nil || (s.held && !s.dual))
            Tool("qrcode","Mirror Sensor • Local pairing • J",active:s.room != nil) {
                if s.room==nil {s.openSensors()}
                sensors.toggle()
            }.keyboardShortcut("j",modifiers:[])
                .disabled(s.room==nil && (s.held || s.progress != nil))
                .popover(isPresented:$sensors,arrowEdge:.bottom) {
                    if let room=s.room {
                        SensorPanel(room:room) {sensors=false;s.closeSensors()}
                    }
                }
            Button {s.startOrStop()} label: {
                HStack(spacing:8) {
                    Image(systemName:s.running ? "stop.fill":"video.fill").font(.system(size:13))
                    Text(s.running ? "Stop":s.dual ? "Pair":"Camera").font(.system(size:12,weight:.semibold))
                }.frame(width:90,height:24)
            }.buttonStyle(ToolStyle(strong:true,tint:s.running ? ember:boneWhite))
                .padding(.leading,8).help(s.running ? "Stop capture • C":s.dual ? "Start Mac and iPhone cameras • C":"Start the built-in camera • C")
                .keyboardShortcut("c",modifiers:[])
        }
        .controlSize(.small)
        .padding(.leading,88).padding(.trailing,12)
        .frame(height:Self.titleBarHeight)
        .shadow(color:.black.opacity(0.6),radius:2,y:1)
        .background { GlassHeader() }
    }

    private var credits:some View {
        let text=["Anatomy","Voice"].compactMap { name in
            Bundle.main.url(forResource:name,withExtension:"txt").flatMap{try? String(contentsOf:$0,encoding:.utf8)}
        }.joined(separator:"\n\n")
        return ScrollView {
            Text(text).textSelection(.enabled).font(.system(size:13)).lineSpacing(3)
                .frame(maxWidth:.infinity,alignment:.leading).padding(24)
        }.frame(width:435,height:395).preferredColorScheme(.dark)
    }

    @ViewBuilder private var scanDisplay:some View {
        if let stage=s.sweepStage {
            SweepPanel(s:s,guide:s.sweepGuide,stage:stage,failure:s.sweepFailure).padding(.bottom,25)
        } else if let scan=s.scanStatus {
            let step:Int=scan.stage == .front ? 0:scan.stage == .side ? 1:2
            let labels=scan.paired ? ["Mac","iPhone"]:scan.frontOnly ? ["Front"]:["Front","Side","Return"]
            HStack(spacing:16) {
                ForEach(labels.indices,id:\.self) { i in
                    VStack(spacing:7) {
                        HStack(spacing:5) {
                            Image(systemName:scan.paired ? (i==0 ? "laptopcomputer":"iphone"):i<step ? "checkmark":i==1 ? "rotate.3d":"person.fill")
                            Text(labels[i]).fontWeight(.medium).fixedSize()
                        }
                        ZStack(alignment:.leading) {
                            Capsule().fill(.white.opacity(0.15)).frame(width:84,height:3)
                            Capsule().fill(patina).frame(width:84*(scan.paired && i==1 ? scan.sideProgress:i<step ? 1:i==step ? scan.stageProgress:0),height:3)
                        }
                    }.foregroundStyle(scan.paired || i==step ? boneWhite:i<step ? patina:boneWhite.opacity(0.44))
                }
                Divider().frame(height:28)
                Text(scan.quality == .capturing ? "Hold":scan.paired && scan.quality == .turn ? "Profile":scan.quality.rawValue.capitalized)
                    .foregroundStyle(patina).fontWeight(.medium).frame(width:66)
            }.font(.system(size:13)).fixedSize().padding(.horizontal,20).padding(.vertical,14)
                .background(midnight.opacity(0.93),in:RoundedRectangle(cornerRadius:14))
                .overlay {RoundedRectangle(cornerRadius:14).stroke(.white.opacity(0.10))}
                .padding(.bottom,25).allowsHitTesting(false)
        }
    }

    private var footer:some View {
        HStack(spacing:3) {
            ForEach(Array(Plate.allCases.enumerated()),id:\.offset) { i,plate in
                let shortcut=plate == .pelvis ? "y":String((i+1)%10)
                Button {s.plate=plate;s.visible=true} label: {
                    HStack(spacing:5) {
                        if plate == .radiant {Image(systemName:"sun.max.fill").foregroundStyle(Color(red:1,green:0.77,blue:0.39))}
                        Text(plate.rawValue)
                    }.font(.system(size:12.5,weight:.medium))
                        .lineLimit(1).fixedSize().padding(.horizontal,5).frame(height:32)
                }
                .buttonStyle(ToolStyle(active:plate==s.plate))
                .help("\(plate.detailed) • \(shortcut.uppercased())")
                .keyboardShortcut(KeyEquivalent(Character(shortcut)),modifiers:[])
            }
            Spacer(minLength:8)
            if !exploring {
                Button {
                    s.look=Look(rawValue:(s.look.rawValue+1)%Look.allCases.count) ?? .glass
                } label: {
                    Label(s.look.label,systemImage:s.look.symbol)
                        .font(.system(size:12,weight:.medium)).frame(width:76,height:32)
                }.buttonStyle(ToolStyle(active:true)).disabled(!s.hasFrame)
                    .help("Glass, Room, Cast • B").keyboardShortcut("b",modifiers:[])
            }
            Tool("circle.hexagongrid.fill","Spectrum • S",active:s.spectrum){s.spectrum.toggle()}
                .keyboardShortcut("s",modifiers:[])
            if !exploring {
                Tool(s.focus == nil ? "plus.magnifyingglass":"minus.magnifyingglass","Close-up • Z",active:s.focus != nil){s.magnify()}
                    .keyboardShortcut("z",modifiers:[]).disabled(!s.hasFrame || s.plate == .head || s.plate == .pelvis || s.progress != nil)
            }
            Tool(s.visible ? "eye":"eye.slash","Toggle anatomy • V",active:!s.visible){s.visible.toggle()}
                .keyboardShortcut("v",modifiers:[])
            Slider(value:$s.opacity,in:0...1,onEditingChanged:{if $0 {s.visible=true}})
                .frame(minWidth:72,idealWidth:102,maxWidth:150)
                .accessibilityLabel("Anatomy opacity").help("Anatomy opacity").tint(patina).controlSize(.small)
            Tool("arrow.counterclockwise",exploring ? "Reset view • R":"Reset registration • R") {
                if exploring {resetAtlas()} else {s.reset()}
            }
                .keyboardShortcut("r",modifiers:[]).padding(.leading,6)
            Tool("viewfinder","Hide controls • H",active:quiet){quiet=true}
                .keyboardShortcut("h",modifiers:[])
        }
        .padding(.horizontal,17).frame(height:62).background(midnight)
    }

    private var surface:some View {
        VStack(spacing:0) {
            if s.plate == .pelvis && !quiet {pelvicLayers.frame(height:46).padding(.top,Self.titleBarHeight)}
            if exploring {
                AtlasPane(renderer:renderer,s:s,camera:$atlas,split:$split,layer:pelvicLayer,quiet:quiet)
            } else {
                HStack(spacing:0) {
                    CameraPane(renderer:renderer,stream:s,controls:s,quiet:quiet,pelvicLayer:pelvicLayer)
                    if let phone=s.phone,s.running {
                        seam.frame(width:1)
                        CameraPane(renderer:renderer,stream:phone,controls:s,quiet:quiet,pelvicLayer:pelvicLayer)
                    }
                }
            }
        }
        .onTapGesture(count:2){quiet.toggle()}
        .overlay(alignment:.topTrailing) {quietTools}
        .overlay(alignment:.bottom) {
            scanDisplay.padding(.bottom,s.guides && !quiet ? 47:0)
        }
    }
    @ViewBuilder private var quietTools:some View {
                if quiet {
                    HStack(spacing:5) {
                        if s.running {
                            Tool("stop.fill","Stop capture • C") {s.stop();quiet=false}.keyboardShortcut("c",modifiers:[])
                        }
                        Tool("viewfinder","Show controls • H") {quiet=false}.keyboardShortcut("h",modifiers:[])
                    }.padding(3).background(midnight.opacity(0.74),in:RoundedRectangle(cornerRadius:11))
                    .padding(12)
                }
    }
    var body:some View {
        VStack(spacing:0) {
            surface.overlay(alignment:.top) { if !quiet {header} }
            if let p=s.practice {ScoreBar(s:s,p:p)}
            else if !quiet {
                if s.stance && s.running {seam.frame(height:1);StandingBar(s:s)}
                seam.frame(height:1);footer
            }
        }
        .background(midnight).ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onExitCommand {
            if s.practice != nil {s.finish();quiet=false}
            else if s.sweepStage != nil {s.dismissSweep()}
            else if s.scanProgress != nil {s.calibrate()}
            else if quiet {quiet=false}
            else if s.held {s.freeze()}
        }
        .onKeyPress(keys:["[","]"]) { key in
            s.plate = .radiant;s.visible=true
            s.power=min(2.3,max(0,s.power+(key.characters=="[" ? -0.08:0.08)))
            return .handled
        }
        .onKeyPress(keys: ["+", "=", "-"]) { key in
            if exploring {
                atlas=atlas.zoomed(key.characters=="-" ? 1/1.25:1.25)
                return .handled
            }
            guard s.hasFrame else {return .ignored}
            s.sizeFactor=min(1.32,max(0.78,s.sizeFactor+(key.characters=="-" ? -0.025:0.025)))
            return .handled
        }
        .onAppear { resetAtlas() }
        .onChange(of:s.plate) {_,_ in resetAtlas()}
        .onChange(of:s.state) {_,value in if value != .live && value != .starting {quiet=false}}
        .alert("Display",isPresented:Binding(get:{s.error != nil},set:{if !$0 {s.error=nil}})) {
            Button("OK"){s.error=nil}
        } message: {Text(s.error ?? "")}
    }
}
