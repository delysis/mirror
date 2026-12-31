import AppKit
import MetalKit
import SwiftUI

/// Test-only background markers give us button bounds at the system font
/// size without accessibility permissions or hard-coded screen coordinates.
struct MapControlProbe: NSViewRepresentable {
    final class Marker: NSView {
        var label = ""
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    let label: String
    init(_ label: String) { self.label = label }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.label = label }
}

/// Exercise the normal SwiftUI gestures, MTKViews and file writes inside
/// a non-key test window. All events are delivered directly to this window.
@main @MainActor enum MapInteraction {
    static func views(_ root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(views)
    }

    static func wait<T>(_ label: String, until read: () throws -> T?) throws -> T {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            RunLoop.main.run(until:Date().addingTimeInterval(0.02))
            if let value = try read() { return value }
        } while Date() < deadline
        throw MirrorError("Map test timed out waiting for \(label).")
    }

    static func click(_ window: NSWindow, _ p: CGPoint) {
        precondition(!window.isKeyWindow && window.contentView!.bounds.contains(p))
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event = NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:type == .leftMouseDown ? 1 : 0)!
            window.sendEvent(event)
        }
    }

    static func press(_ label: String, in window: NSWindow) throws {
        let center: CGPoint = try wait(label) {
            guard let control = views(window.contentView!).compactMap({ $0 as? MapControlProbe.Marker })
                .first(where:{ $0.label == label && !$0.isHiddenOrHasHiddenAncestor && !$0.bounds.isEmpty }) else { return nil }
            return control.convert(CGPoint(x:control.bounds.midX,y:control.bounds.midY),to:nil)
        }
        click(window,center)
    }

    // Use the middle of a visible run of pixels on the actual bone. The
    // projection can vary across screens with different backing scales.
    static func point(_ ids: MTLTexture, _ index: Int, in surface: MTKView) throws -> CGPoint {
        let width = ids.width, height = ids.height
        var pixels = [UInt16](repeating:0,count:width*height)
        pixels.withUnsafeMutableBytes {
            ids.getBytes($0.baseAddress!,bytesPerRow:width*2,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
        }
        let region = UInt16(index + 1)
        for y in 2..<(height-2) {
            for x in 2..<(width-2) where pixels[y*width+x] == region {
                guard (-2...2).allSatisfy({ dy in
                    (-2...2).allSatisfy { dx in pixels[(y+dy)*width+x+dx] == region }
                }) else { continue }
                let p = CGPoint(x:(CGFloat(x)+0.5)*surface.bounds.width/CGFloat(width),
                                y:(CGFloat(y)+0.5)*surface.bounds.height/CGFloat(height))
                precondition(MapRenderer.pick(ids,at:p,in:surface.bounds.size) == index)
                let local = CGPoint(x:p.x,y:surface.isFlipped ? p.y : surface.bounds.height-p.y)
                return surface.convert(local,to:nil)
            }
        }
        throw MirrorError("Target missing from the visible map.")
    }

    static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let resources = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let renderer = try Renderer(resources:resources)
        let scene = try StudyScene(renderer,resources:resources)
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:temp) }
        let store = StudyStore(file:temp.appendingPathComponent("Preview.json"))
        var journal = StudyJournal()
        journal.bookmark = .init(id:scene.path.guided[4].key,cue:0)
        let knee = scene.targets.first { $0.name == "Right knee" }!
        journal.record(.steady,at:knee.key,time:.now.addingTimeInterval(-48 * 3600))
        try store.save(journal)

        let window = NSWindow(contentRect:NSRect(x:-20000,y:-20000,width:900,height:640),
                              styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView:StudyView(renderer:renderer,preview:scene,store:store,
            journal:journal,mode:.guided,index:4,map:true))
        window.orderBack(nil)
        defer { window.close() }

        func map(_ layer: MapLayer, back: Bool = false, hidden: Int = 0) throws -> (MTKView,MTLTexture,MapSurface.Driver) {
            try wait("map draw") {
                let panes = views(window.contentView!).compactMap { $0 as? MTKView }
                    .filter { $0.delegate is MapSurface.Driver }
                    .sorted { $0.convert(.zero as CGPoint,to:nil).x < $1.convert(.zero as CGPoint,to:nil).x }
                guard panes.count == 2 else { return nil }
                let pane = panes[back ? 1 : 0]
                let driver = pane.delegate as! MapSurface.Driver
                let frame = driver.state.frame
                guard driver.state.pose.layer == layer, driver.state.pose.hidden.count == hidden else { return nil }
                if frame.pose != driver.state.pose || frame.ids == nil { pane.draw() }
                frame.command?.waitUntilCompleted()
                guard frame.command?.status == .completed, let ids = frame.ids else { return nil }
                return (pane,ids,driver)
            }
        }

        func visit(_ name: String, _ layer: MapLayer, back: Bool = false) throws {
            let i = scene.targets.firstIndex { $0.name == name }!
            let target = scene.targets[i], practice = scene.path.practice(for:target)
            let (pane,ids,driver) = try map(layer,back:back)
            let camera = driver.state.pose
            let previous = journal.visits[target.key] ?? []
            let before = PracticeConsistency(previous).band
            precondition(driver.state.colors[i] == before.rgb)
            click(window,try point(ids,i,in:pane))
            let closeup: StudySurface = try wait(name) {
                views(window.contentView!).compactMap { ($0 as? MTKView)?.delegate as? StudySurface.Driver }
                    .first { !$0.state.orbit.overview }?.state
            }
            let detail = closeup.target
            precondition(closeup.orbit.yaw == camera.yaw && closeup.orbit.pitch == camera.pitch)
            precondition(closeup.orbit.orientation == camera.orientation)
            precondition(detail.key == target.key && detail.cues == practice.cues)
            try press("Next cue",in:window)
            try press("Record Present",in:window)
            let saved: StudyJournal = try wait("check-in") {
                let log = try store.load()
                return log.visits[target.key]?.count == previous.count + 1 ? log : nil
            }
            let entry = saved.last(target.key)!
            precondition(entry.feeling == .present)
            journal.record(.present,at:target.key,time:entry.time)
            precondition(saved == journal)
            try press("Return to body map",in:window)
            let (_,_,returned) = try map(layer,back:back)
            let after: PracticeConsistency.Band = previous.isEmpty ? .once : .often
            precondition(returned.state.colors[i] == after.rgb)
            precondition(returned.state.pose == camera)
            print("PASS native map → \(name) → Present → updated map, preserving pose and bookmark.")
        }

        let (front,first,original) = try map(.bones)
        let i = scene.targets.firstIndex { $0.name == "Right femur" }!
        let start = try point(first,i,in:front)
        let size = front.bounds.size
        let frame = original.state.frame
        let oldPose = original.state.pose
        let local = front.convert(start,from:nil)
        let p = CGPoint(x:local.x,y:front.isFlipped ? local.y : size.height-local.y)
        let rounded = CGSize(width:size.width,height:size.height.nextDown)
        precondition(frame.pick(p,pose:oldPose,size:rounded,wait:true) == i)
        let resized = CGSize(width:size.width,height:size.height-2)
        precondition(frame.pick(p,pose:oldPose,size:resized,wait:true) == nil)
        func drag(_ from: CGPoint) {
            let events: [NSEvent.EventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseUp]
            for (j,type) in events.enumerated() {
                let point = CGPoint(x:from.x + CGFloat(min(2,j)*23),y:from.y)
                let event = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],
                    timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                    context:nil,eventNumber:j,clickCount:1,pressure:j == 3 ? 0:1)!
                window.sendEvent(event)
                RunLoop.main.run(until:Date().addingTimeInterval(0.03))
            }
        }
        let (rear,rearIDs,_) = try map(.bones,back:true)
        let rearStart = try point(rearIDs,i,in:rear)
        precondition(rear.convert(rearStart,from:nil).x > rear.bounds.midX)
        try press("Pan",in:window)
        drag(rearStart)
        let (_,_,forward) = try map(.bones)
        let (_,_,reverse) = try map(.bones,back:true)
        let pan = forward.state.pose.pan
        precondition(pan == reverse.state.pose.pan && pan.x > 0 && forward.state.pose.yaw == 0)
        try press("Reset view and reveal hidden anatomy",in:window)
        try press("Spin",in:window)
        drag(start)
        let (_,_,turned) = try map(.bones)
        precondition(abs(turned.state.pose.yaw) > 0.25)
        precondition(frame.pick(p,pose:oldPose,size:size,wait:true) == nil)
        try press("Zoom in",in:window)
        let (_,_,zoomed) = try map(.bones)
        precondition(zoomed.state.pose.zoom > 1)
        try visit("Right femur",.bones)
        try press("Show marked structures only",in:window)
        let (_,_,filtered) = try map(.bones,hidden:scene.targets.count-journal.visits.count)
        let right = scene.targets.firstIndex { $0.name == "Right femur" }!
        let left = scene.targets.firstIndex { $0.name == "Left femur" }!
        precondition(filtered.state.pose.hidden.contains(left) && !filtered.state.pose.hidden.contains(right))
        try press("Muscles",in:window)
        let (pane,ids,_) = try map(.muscles,back:true)
        let muscle = scene.targets.firstIndex { $0.name == "Left gluteus maximus" }!
        try press("Hide the next surface you select",in:window)
        click(window,try point(ids,muscle,in:pane))
        let (_,_,peeled) = try map(.muscles,back:true,hidden:1)
        precondition(peeled.state.pose.hidden == [muscle])
        try press("Restore last hidden surface",in:window)
        try visit("Left gluteus maximus",.muscles,back:true)
        try press("Joints",in:window)
        try visit(knee.name,.joints)
        print("PASS native marked-only filter, peel and restore, and multiple-day color.")
    }
}
