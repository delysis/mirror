import AppKit
import SwiftUI

final class Application:NSObject,NSApplicationDelegate,NSWindowDelegate {
    private var window:NSWindow?
    private let session=Session(preferences:.standard)
    func applicationDidFinishLaunching(_ n:Notification) {
        do {
            guard let url=Bundle.main.resourceURL else {throw MirrorError("Missing resources.")}
            SpatialDetector.prepare()
            let renderer=try Renderer(resources:url)
            let main=NSMenu()
            let item=main.addItem(withTitle:"Transparency Mirror",action:nil,keyEquivalent:"")
            let appMenu=NSMenu()
            appMenu.addItem(withTitle:"About Transparency Mirror",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
            appMenu.addItem(.separator())
            appMenu.addItem(withTitle:"Hide Transparency Mirror",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
            appMenu.addItem(withTitle:"Quit Transparency Mirror",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
            item.submenu=appMenu
            let win=main.addItem(withTitle:"Window",action:nil,keyEquivalent:"")
            let menu=NSMenu(title:"Window")
            menu.addItem(withTitle:"Minimize",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
            menu.addItem(withTitle:"Full Screen",action:#selector(NSWindow.toggleFullScreen(_:)),keyEquivalent:"f").keyEquivalentModifierMask=[.command,.control]
            menu.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
            win.submenu=menu
            NSApp.mainMenu=main
            let space=NSScreen.main?.visibleFrame.size ?? NSSize(width:1280,height:800)
            let w=min(max(1040,space.width*0.85),1280)
            let h=min(max(530,space.height*0.9),w*9/16+MirrorInterface.chromeHeight)
            let frame=NSRect(x:0,y:0,width:w,height:h)
            let window=NSWindow(contentRect:frame,styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
            window.title="Transparency Mirror 19"
            window.titlebarAppearsTransparent=true
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .none
            window.backgroundColor=NSColor(srgbRed:0.036,green:0.064,blue:0.078,alpha:1)
            window.appearance=NSAppearance(named:.darkAqua)
            window.collectionBehavior=[.fullScreenPrimary]
            window.minSize=NSSize(width:1040,height:530)
            window.isReleasedWhenClosed=false
            window.delegate=self
            if CommandLine.arguments.contains("--pair") {
                session.togglePhone()
            }
            if session.dual || CommandLine.arguments.contains("--bones") {
                session.plate = .bones
                session.guides=true
                session.stance=true
            }
            if CommandLine.arguments.contains("--back") {
                session.plate = .back
                session.guides=true
            }
            let host=NSHostingView(rootView:MirrorInterface(renderer:renderer,s:session))
            host.sizingOptions=[]
            window.contentView=host
            window.setContentSize(frame.size)
            window.center()
            self.window=window
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps:true)
        } catch {
            NSAlert(error:error).runModal()
            NSApp.terminate(nil)
        }
    }
    func windowWillClose(_ n:Notification) {session.stop()}
    func applicationWillTerminate(_ n:Notification) {session.stop()}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
}

let application=NSApplication.shared
application.setActivationPolicy(.regular)
let delegate=Application()
application.delegate=delegate
application.run()
