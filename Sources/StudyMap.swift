import SwiftUI

private extension StudyJournal.Feeling {
    var tint: Color {
        switch self {
        case .quiet: Color(red:0.65,green:0.73,blue:0.8)
        case .fleeting: Color(red:0.8,green:0.72,blue:0.95)
        case .present: studyGold
        case .steady: studyMint
        }
    }
    var symbol: String {
        switch self {
        case .quiet: "circle.dashed"
        case .fleeting: "circle.lefthalf.filled"
        case .present: "circle.fill"
        case .steady: "checkmark.circle.fill"
        }
    }
}

struct StudyMark: View {
    let journal: StudyJournal
    let id: String
    var body: some View {
        let last = journal.last(id)
        let steady = journal.stable(id)
        let label = steady ? "Stable" : last?.feeling.rawValue ?? "Unmarked"
        Image(systemName:steady ? "checkmark.seal.fill" : last?.feeling.symbol ?? "circle")
            .foregroundStyle(last?.feeling.tint ?? studyCream.opacity(0.32))
            .accessibilityLabel(label)
            .help(last.map { label + " · " + $0.time.formatted() } ?? label)
    }
}

struct StudyCheckIn: View {
    let target: StudyTarget
    let journal: StudyJournal
    let compact, writable: Bool
    let record: (StudyJournal.Feeling) -> Void
    let history: () -> Void

    var body: some View {
        HStack(spacing:compact ? 2 : 6) {
            ForEach(StudyJournal.Feeling.allCases,id:\.self) { feeling in
                Button { record(feeling) } label: {
                    HStack(spacing:5) {
                        if !compact { Image(systemName:feeling.symbol) }
                        Text(feeling.rawValue).lineLimit(1).minimumScaleFactor(0.78)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(feeling.tint)
                    .padding(.horizontal,compact ? 5:11).frame(height:30)
                    .background(feeling.tint.opacity(0.09),in:Capsule())
                    .frame(minHeight:compact ? 40:44).contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!writable).help(feeling.meaning)
                    .accessibilityLabel("Record \(feeling.rawValue)").accessibilityHint(feeling.meaning)
            }
            let last = journal.last(target.key)
            let label = journal.stable(target.key) ? "Stable" : last?.feeling.rawValue ?? "History"
            Button(action:history) {
                HStack(spacing:5) {
                    Image(systemName:"clock.arrow.circlepath")
                    if last != nil { StudyMark(journal:journal,id:target.key) }
                }.frame(minWidth:42,minHeight:42).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .help("History and meanings" + (last.map { " · " + label + " · " + $0.time.formatted() } ?? ""))
                .accessibilityLabel("History and meanings, \(label)")
        }
    }
}

/// The record contains the user's own reports, including reversals. Playback
/// can pass through an entire practice without adding a single observation.
struct StudyHistory: View {
    let target: StudyTarget
    let journal: StudyJournal
    let writable: Bool
    let undo, forget, erase: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var deleting = false
    @State private var deleteAll = false

    var body: some View {
        VStack(spacing:8) {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("History").font(.caption).foregroundStyle(studyMint)
                    Text(target.title).font(.system(.title3,design:.serif)).lineLimit(2)
                }
                Spacer()
                StudyButton("xmark","Close") { dismiss() }
            }
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    if let reports = journal.visits[target.key] {
                        ForEach(reports.indices.reversed(),id:\.self) { i in
                            let report = reports[i]
                            HStack {
                                Label(report.feeling.rawValue,systemImage:report.feeling.symbol)
                                    .foregroundStyle(report.feeling.tint)
                                Spacer()
                                Text(report.time,format:.dateTime.year().month().day().hour().minute())
                                    .font(.caption.monospacedDigit())
                            }
                        }
                        Divider()
                    }
                    ForEach(StudyJournal.Feeling.allCases,id:\.self) { feeling in
                        VStack(alignment:.leading,spacing:4) {
                            Label(feeling.rawValue,systemImage:feeling.symbol).foregroundStyle(feeling.tint)
                            Text(feeling.meaning)
                        }
                    }
                    Label("Stable",systemImage:"checkmark.seal.fill").foregroundStyle(studyMint)
                    Text("This mark appears after Steady reports on two different days, at least six hours apart. A different response starts a new run.")
                    Text("Your check-ins and place in Realization++ stay on this device. Skipping a place leaves its record unchanged.")
                        .foregroundStyle(studyCream.opacity(0.76))
                }.font(.subheadline).frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,6)
            }
            Divider()
            HStack {
                Button(action:undo) { Label("Undo",systemImage:"arrow.uturn.backward") }
                    .disabled(journal.last(target.key) == nil).help("Remove the last check-in here")
                Spacer()
                Menu {
                    Button(target.title,role:.destructive) { deleteAll = false; deleting = true }
                        .disabled(journal.last(target.key) == nil)
                    Button("Everything",role:.destructive) { deleteAll = true; deleting = true }
                } label: { Label("Erase",systemImage:"trash") }
                    .fixedSize().disabled(journal == StudyJournal())
            }.frame(minHeight:36).disabled(!writable)
        }.padding().background(studyInk).foregroundStyle(studyCream).tint(studyMint).preferredColorScheme(.dark)
        .confirmationDialog(deleteAll ? "Erase all check-ins and your bookmark?" : "Erase all check-ins for \(target.title)?",
                            isPresented:$deleting,titleVisibility:.visible) {
            Button("Erase",role:.destructive) { if deleteAll { erase() } else { forget() } }
            Button("Cancel",role:.cancel) {}
        }
    }
}

enum StudyFilter: String, CaseIterable {
    case path = "Path", revisit = "Revisit", stable = "Stable", history = "History"

    func rows(path: StudyPath, mode: StudyMode, journal: StudyJournal) -> [StudyTarget] {
        let route = path[mode]
        switch self {
        case .path: return route
        case .revisit: return route.filter { journal.last($0.key) != nil && !journal.stable($0.key) }
        case .stable: return route.filter { journal.stable($0.key) }
        case .history:
            let all = path.atlas + path.guided.filter { $0.stage == "Whole" }
            return all.filter { journal.last($0.key) != nil }.sorted {
                (journal.last($0.key)?.time ?? .distantPast) > (journal.last($1.key)?.time ?? .distantPast)
            }
        }
    }
}

struct StudyMap: View {
    let scene: StudyScene
    let mode: StudyMode
    let selected: StudyTarget
    let journal: StudyJournal
    let select: (StudyMode,Int) -> Void
    @State private var filter = StudyFilter.path

    private func open(_ t: StudyTarget) {
        for choice in [mode,.guided,.library] {
            if let index = scene.path[choice].firstIndex(where:{ $0.key == t.key }) {
                select(choice,index)
                return
            }
        }
    }

    // The locator and all marks share the overview projection in StudyScene.
    // Closely spaced dots can overlap. The list below keeps each one selectable.
    private func figure(back: Bool, sites: [StudyTarget], height: CGFloat) -> some View {
        let width = height/2
        let pose = StudyOrbit(yaw:back ? .pi : 0, overview:true)
        func point(_ t: StudyTarget) -> CGPoint {
            CGPoint(x:width/2 + (back ? 1 : -1)*CGFloat(t.focus.x)*height*0.47/900,
                    y:height/2 + CGFloat(775-t.focus.z)*height*0.47/900)
        }
        return StudySurface(scene:scene,target:selected,orbit:pose)
            .frame(width:width,height:height)
            .overlay {
                Canvas { context,_ in
                    for t in sites {
                        guard t.stage != "Whole", let visit = journal.last(t.key) else { continue }
                        let p = point(t)
                        let circle = Path(ellipseIn:CGRect(x:p.x-3,y:p.y-3,width:6,height:6))
                        context.fill(circle,with:.color(visit.feeling.tint))
                        context.stroke(circle,with:.color(studyInk.opacity(0.8)),lineWidth:0.7)
                    }
                    let p = point(selected)
                    context.stroke(Path(ellipseIn:CGRect(x:p.x-6,y:p.y-6,width:12,height:12)),
                                   with:.color(studyGold),lineWidth:1.5)
                }
            }.contentShape(Rectangle())
            .onTapGesture { tap in
                func distance(_ t: StudyTarget) -> CGFloat {
                    let p = point(t)
                    return hypot(p.x-tap.x,p.y-tap.y)
                }
                if let nearest = sites.filter({ $0.stage != "Whole" })
                    .min(by:{ distance($0) < distance($1) }), distance(nearest) < 13 {
                    open(nearest)
                }
            }
            .accessibilityLabel(back ? "Body map, back" : "Body map, front")
    }

    private func row(_ t: StudyTarget) -> some View {
        let active = t.key == selected.key
        return Button { open(t) } label: {
            HStack(spacing:8) {
                StudyMark(journal:journal,id:t.key).frame(width:16)
                VStack(alignment:.leading,spacing:3) {
                    Text(t.title).font(.subheadline.weight(active ? .semibold : .regular))
                        .foregroundStyle(active ? studyGold:studyCream)
                    if let visit = journal.last(t.key) {
                        HStack(spacing:6) {
                            Text(journal.stable(t.key) ? "Stable" : visit.feeling.rawValue).foregroundStyle(visit.feeling.tint)
                            Text(visit.time,format:.dateTime.month().day()).foregroundStyle(studyCream.opacity(0.64))
                        }.font(.caption)
                    }
                }
                Spacer(minLength:0)
                if active { Image(systemName:"chevron.right").font(.caption).foregroundStyle(studyGold) }
            }.padding(.horizontal,9).padding(.vertical,6).frame(minHeight:37)
                .background(active ? studyGold.opacity(0.1) : .clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func entries(_ rows: [StudyTarget], starts: Set<String>) -> some View {
        ForEach(rows,id:\.key) { t in
            let stage = t.stage ?? t.region
            if starts.contains(t.key) {
                Text(stage.uppercased()).tracking(1.6).font(.caption.monospaced())
                    .foregroundStyle(studyMint).padding(.leading,9).padding(.top,10)
            }
            row(t).id(t.key)
        }
        if rows.isEmpty {
            Image(systemName:"circle.dashed").foregroundStyle(studyCream.opacity(0.45))
                .frame(maxWidth:.infinity,minHeight:60).accessibilityLabel("No matching entries")
        }
    }

    private func sectionStarts(_ rows: [StudyTarget]) -> Set<String> {
        guard filter != .history else { return [] }
        var starts = Set<String>()
        var previous: String?
        for t in rows {
            let stage = t.stage ?? t.region
            if previous != stage { starts.insert(t.key) }
            previous = stage
        }
        return starts
    }

    var body: some View {
        let route = scene.path[mode]
        let rows = filter.rows(path:scene.path,mode:mode,journal:journal)
        let starts = sectionStarts(rows)
        let count = route.filter { journal.last($0.key) != nil }.count
        GeometryReader { space in
            VStack(spacing:9) {
                if space.size.height > 380 {
                    let h = min(222,space.size.height*0.34)
                    HStack(spacing:6) {
                        figure(back:false,sites:rows,height:h)
                        figure(back:true,sites:rows,height:h)
                    }.padding(.top,6)
                }
                HStack {
                    Text(filter == .path ? "Check-ins" : filter.rawValue).font(.system(.title3,design:.serif))
                    Spacer()
                    Text(filter == .path ? "\(count) / \(route.count)" : "\(rows.count)")
                        .monospacedDigit().foregroundStyle(studyMint)
                        .help("Recorded places in this view")
                }.padding(.horizontal,8)
                HStack(spacing:0) {
                    ForEach(StudyFilter.allCases,id:\.self) { choice in
                        let active = choice == filter
                        Button { filter = choice } label: {
                            Text(choice.rawValue).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundStyle(active ? studyMint:studyCream)
                                .frame(maxWidth:.infinity,minHeight:32)
                                .background(active ? studyMint.opacity(0.14) : .clear,in:RoundedRectangle(cornerRadius:8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                    }
                }.background(studyCream.opacity(0.04),in:RoundedRectangle(cornerRadius:8))
                ScrollViewReader { scroll in
                    ScrollView {
                        if rows.count > 64 {
                            LazyVStack(alignment:.leading,spacing:1) { entries(rows,starts:starts) }
                        } else {
                            VStack(alignment:.leading,spacing:1) { entries(rows,starts:starts) }
                        }
                    }.onChange(of:selected.key,initial:true) { _,id in scroll.scrollTo(id,anchor:.center) }
                    .onChange(of:filter) { _,_ in
                        if let first = rows.first { scroll.scrollTo(first.key,anchor:.top) }
                    }
                }
            }.padding(.horizontal,10).padding(.top,4).background(studyInk)
        }
    }
}
