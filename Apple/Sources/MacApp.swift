import ImageIO
import Darwin
import Combine
import SwiftUI
import AppKit
import SceneKit
import CoreGraphics
import ApplicationServices
import OSLog

// Local opt-in diagnostic: types and timing only, no coordinates, text or key data.
@MainActor private enum ClickTrace {
    static let log=Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"ClickTrace")
    #if DEBUG
    static let until=ProcessInfo.processInfo.arguments.contains("--trace-clicks") ? ProcessInfo.processInfo.systemUptime+240:0
    static var enabled:Bool { ProcessInfo.processInfo.systemUptime<until }
    #else
    static let enabled=false
    #endif
}
@MainActor final class Pointer {
    var remoteKeyboardMods=0
    var down = false
    var remainder = CGPoint.zero
    private var lookupTask:Task<Void,Never>?
    private var lookupLift:CGEvent?
    func finishLookup() {
        guard let lift=lookupLift else{return}
        lookupTask?.cancel();lookupTask=nil;lookupLift=nil
        lift.flags=RemotePointerModifierPolicy.flags(for:.leftMouseUp,
            with:CGEventSource.flagsState(.hidSystemState),remoteMods:remoteKeyboardMods)
        lift.post(tap:.cghidEventTap)
    }
    func stop() {
        finishLookup()
        if down { mouse(.leftMouseUp, current) }
        down = false; remainder = .zero; lastClick=nil
    }
    var current: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    func mouse(_ t: CGEventType, _ p: CGPoint, _ count: Int64 = 1) {
        let button: CGMouseButton = (t == .rightMouseDown || t == .rightMouseUp) ? .right : .left
        guard let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: button) else { return }
        if t != .mouseMoved && t != .leftMouseDragged { e.setIntegerValueField(.mouseEventClickState, value: count) }
        let incoming=CGEventSource.flagsState(.hidSystemState)
        e.flags=RemotePointerModifierPolicy.flags(for:t,with:incoming,remoteMods:remoteKeyboardMods)
        e.post(tap: .cghidEventTap)
        if ClickTrace.enabled && (t == .leftMouseDown || t == .leftMouseUp) {
            ClickTrace.log.notice("posted left down=\(t == .leftMouseDown,privacy:.public) ctrl=\(e.flags.contains(.maskControl),privacy:.public) command=\(e.flags.contains(.maskCommand),privacy:.public) count=\(count,privacy:.public)")
        }
    }
    private var smartZoomed=Set<String>()
    private func shortcut(_ code:CGKeyCode,_ flags:CGEventFlags,releaseFlags:CGEventFlags?=nil) {
        guard let on=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:true),
              let off=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:false) else{return}
        on.flags=flags;off.flags=releaseFlags ?? flags
        on.post(tap:.cghidEventTap);off.post(tap:.cghidEventTap)
    }
    private func launchSystemApp(_ name:String)->Bool {
        let url=URL(fileURLWithPath:"/System/Applications/\(name).app")
        guard FileManager.default.fileExists(atPath:url.path) else{return false}
        NSWorkspace.shared.openApplication(at:url,configuration:NSWorkspace.OpenConfiguration())
        return true
    }
    private var spaceHotkey:Task<Void,Never>?
    private func sendSystemArrow(_ arrow:CGKeyCode) {
        guard spaceHotkey==nil,
              let source=CGEventSource(stateID:.hidSystemState) else{return}
        let currently=CGEventSource.flagsState(.hidSystemState)
        let forbidden:CGEventFlags=[.maskShift,.maskCommand,.maskAlternate]
        guard currently.intersection(forbidden).isEmpty else{return}
        let controlHeld=currently.contains(.maskControl)
        let mods:CGEventFlags = [.maskControl,.maskSecondaryFn,.maskNumericPad]
        func event(_ key:CGKeyCode,_ pressed:Bool,_ flags:CGEventFlags)->CGEvent? {
            guard let event=CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:pressed) else{return nil}
            event.flags=flags
            return event
        }
        guard let arrowDown=event(arrow,true,mods),let arrowUp=event(arrow,false,mods),
              let ctrlDown=event(59,true,.maskControl),let ctrlUp=event(59,false,[]) else{return}
        spaceHotkey=Task { @MainActor in
            defer {spaceHotkey=nil}
            if !controlHeld {
                ctrlDown.post(tap:.cghidEventTap)
                try? await Task.sleep(for:.milliseconds(24))
            }
            arrowDown.post(tap:.cghidEventTap)
            try? await Task.sleep(for:.milliseconds(34))
            arrowUp.post(tap:.cghidEventTap)
            if !controlHeld {ctrlUp.post(tap:.cghidEventTap)}
            gesturesLog.notice("SYSTEM_ARROW_POSTED code=\(arrow, privacy:.public)")
        }
    }
    private func pressNotificationClock()->Bool {
        // Target only the clock in Apple's Control Center menu bar; never read notifications.
        guard AXIsProcessTrusted() else{
            gesturesLog.notice("NOTIFICATION_AX_NOT_TRUSTED")
            return false
        }
        func value(_ element:AXUIElement,_ attribute:String)->CFTypeRef? {
            var result:CFTypeRef?
            return AXUIElementCopyAttributeValue(element,attribute as CFString,&result) == .success ? result:nil
        }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.controlcenter") {
            let root=AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root,0.35)
            guard let candidate=value(root,"AXExtrasMenuBar"),CFGetTypeID(candidate)==AXUIElementGetTypeID()
            else{continue}
            let bar=candidate as! AXUIElement
            var items=value(bar,kAXChildrenAttribute) as? [AXUIElement] ?? []
            items += items.flatMap{value($0,kAXChildrenAttribute) as? [AXUIElement] ?? []}
            let labels:Set<String>=["clock","时钟","時鐘","日期与时间","日期與時間","date and time","notification center","notification centre","通知中心"]
            for item in items {
                let id=(value(item,kAXIdentifierAttribute) as? String ?? "").lowercased()
                let named=[kAXTitleAttribute,kAXDescriptionAttribute,kAXHelpAttribute].contains { name in
                    let label=(value(item,name) as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                    return labels.contains(label)
                }
                guard id=="com.apple.menuextra.clock" || id.hasSuffix(".clock") || named else{continue}
                let result=AXUIElementPerformAction(item,kAXPressAction as CFString)
                if result == .success {return true}
                gesturesLog.notice("NOTIFICATION_CLOCK_AXPRESS_FAILED")
            }
        }
        gesturesLog.notice("NOTIFICATION_CLOCK_NOT_ACCESSIBLE")
        return false
    }
    private let gesturesLog=Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"Gestures")
    private func gesture(_ k:UInt8,_ direction:Double){
        guard !down else{return}
        let id=NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        let browser=["com.apple.Safari","com.google.Chrome","org.mozilla.firefox","com.microsoft.edgemac","com.brave.Browser"].contains(id)
        let preview=id=="com.apple.Preview"
        gesturesLog.notice("ADVANCED_GESTURE id=\(k, privacy:.public) compatibleApp=\(browser || preview, privacy:.public)")
        switch k {
        case 10:
            guard direction != 0,browser || preview else{return}
            shortcut(direction>0 ? 24:27,direction>0 && preview ? [.maskCommand,.maskShift]:.maskCommand)
            smartZoomed.remove(id)
        case 11:
            guard preview,direction != 0 else{return}
            shortcut(direction<0 ? 37:15,.maskCommand)
        case 12:
            guard browser || preview else{return}
            if smartZoomed.remove(id) != nil {shortcut(29,.maskCommand)}
            else {
                let flags:CGEventFlags=preview ? [.maskCommand,.maskShift]:.maskCommand
                shortcut(24,flags);shortcut(24,flags)
                smartZoomed.insert(id)
            }
        case 13:
            guard direction != 0 else{return}
            if browser {shortcut(direction>0 ? 33:30,.maskCommand)}
            else if preview {shortcut(direction>0 ? 116:121,[])}
        case 14:
            if pressNotificationClock() {gesturesLog.notice("NOTIFICATION_CLOCK_PRESSED")}
            else {
                gesturesLog.notice("NOTIFICATION_CLOCK_UNAVAILABLE_SHORTCUT_FALLBACK")
                shortcut(45,.maskSecondaryFn)
            }
        case 15:
            finishLookup()
            guard let press=CGEvent(keyboardEventSource:nil,virtualKey:2,keyDown:true),
                  let lift=CGEvent(keyboardEventSource:nil,virtualKey:2,keyDown:false) else{return}
            press.flags=[.maskControl,.maskCommand]
            press.post(tap:.cghidEventTap)
            lookupLift=lift
            lookupTask=Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(65))
                if !Task.isCancelled {self?.finishLookup()}
            }
        case 16: shortcut(4,.maskSecondaryFn)
        case 17:
            if !launchSystemApp("Apps"),!launchSystemApp("Launchpad"){shortcut(0,[.maskSecondaryFn,.maskShift])}
        case 18: if !launchSystemApp("Mission Control"){shortcut(126,.maskControl)}
        case 19: sendSystemArrow(125)
        case 20:
            if direction != 0 {sendSystemArrow(direction>0 ? 123:124)}
        default:break
        }
    }
    var lastClick: (TimeInterval, CGPoint, Int64)?
    func handle(_ data: Data) {
        guard let (k,x,y) = Wire.unpack(data) else { return }
        if k != 1 {finishLookup()}
        let p = current
        switch k {
        case 1:
            let q = CGPoint(x:p.x + x, y:p.y + y)
            let screens = NSScreen.screens
            let h = screens.first?.frame.height ?? 0
            let rects = screens.map { CGRect(x:$0.frame.minX,y:h-$0.frame.maxY,width:$0.frame.width,height:$0.frame.height) }
            let clamped = rects.map { r in CGPoint(x:min(max(q.x,r.minX),r.maxX-1),y:min(max(q.y,r.minY),r.maxY-1)) }.min {
                hypot($0.x-q.x,$0.y-q.y) < hypot($1.x-q.x,$1.y-q.y)
            } ?? q
            mouse(down ? .leftMouseDragged : .mouseMoved,clamped)
        case 2:
            remainder.x += x; remainder.y += y
            let dx=Int32(remainder.x), dy=Int32(remainder.y)
            if dx != 0 || dy != 0 {
                remainder.x -= Double(dx); remainder.y -= Double(dy)
                CGEvent(scrollWheelEvent2Source:nil, units:.pixel, wheelCount:2, wheel1:dy, wheel2:dx, wheel3:0)?.post(tap:.cghidEventTap)
            }
        case 3: if !down { lastClick=nil; down=true; mouse(.leftMouseDown,p) }
        case 4: stop()
        case 5:
            guard !down else {
                if ClickTrace.enabled {ClickTrace.log.notice("tap suppressed: button already held")}
                return
            }
            let now=ProcessInfo.processInfo.systemUptime
            let c: Int64
            if let last=lastClick, last.2<3, now-last.0 <= NSEvent.doubleClickInterval, hypot(p.x-last.1.x,p.y-last.1.y)<5 {
                c=last.2+1
            } else { c=1 }
            lastClick=(now,p,c)
            mouse(.leftMouseDown,p,c); mouse(.leftMouseUp,p,c)
        case 6: if !down { lastClick=nil; mouse(.rightMouseDown,p); mouse(.rightMouseUp,p) }
        case 7: stop(); lastClick=nil
        case 10...20: gesture(k,x)
        default: break
        }
    }
}

// The panel reflects connection and authorization state without intercepting input
// or trying to infer physical finger positions.
private enum MacPanelLink: Equatable {
    case searching, permission, usb, wifi, bluetooth
    static func status(route:String?,ready:Bool)->Self {
        guard let route else{return .searching}
        guard ready else{return .permission}
        switch route {
        case "USB":return .usb
        case "蓝牙":return .bluetooth
        default:return .wifi
        }
    }
    var symbol:String {
        switch self {
        case .searching:"link.badge.plus"
        case .permission:"lock.fill"
        case .usb:"cable.connector"
        case .wifi:"wifi"
        case .bluetooth:"antenna.radiowaves.left.and.right"
        }
    }
    var label:String {
        switch self {
        case .searching:"请用数据线连接"
        case .permission:"已连接，等待 macOS 输入授权"
        case .usb:"USB 已连接"
        case .wifi:"Wi-Fi 已连接"
        case .bluetooth:"蓝牙已连接"
        }
    }
    var caption:String {
        switch self {
        case .searching:"请用数据线连接"
        case .permission:"已连接 · 需要辅助功能权限"
        case .usb:"USB 有线已连接"
        case .wifi:"Wi-Fi 已连接"
        case .bluetooth:"蓝牙已连接"
        }
    }
    var captionDuration:Duration? {
        switch self {
        case .searching:.seconds(4)
        case .permission:nil // Shown separately while a permission is needed.
        case .usb,.wifi,.bluetooth:.seconds(3)
        }
    }
    var isLive:Bool {self != .searching && self != .permission}
}

private enum PadPanelGesture:Equatable {
    case glide, scroll, press, lift, click, secondaryClick, systemGesture
    static func packet(_ key:UInt8)->Self? {
        switch key {
        case 1:.glide
        case 2:.scroll
        case 3:.press
        case 4,7:.lift
        case 5:.click
        case 6:.secondaryClick
        case 10...20:.systemGesture
        default:nil
        }
    }
}

@MainActor private final class MacPanelFeedback:ObservableObject {
    struct Mark:Identifiable {
        let id=UUID()
        let kind:PadPanelGesture
        let at:Date
        let from:CGPoint
        let point:CGPoint
        let contacts:Int
        func location(at date:Date,reduceMotion:Bool)->CGPoint {
            guard !reduceMotion else{return point}
            let t=min(1,max(0,date.timeIntervalSince(at))/0.082)
            let f=1-pow(1-t,3)
            return CGPoint(x:from.x+(point.x-from.x)*f,y:from.y+(point.y-from.y)*f)
        }
    }
    @Published private(set) var mark:Mark?
    @Published private(set) var held=false
    @Published private(set) var contactPoints:[CGPoint]=[]
    @Published private(set) var contactOpacity:Double=0
    private var contactDismissal:Task<Void,Never>?
    var isVisible=false

    func contacts(_ points:[CGPoint]) {
        guard isVisible else{return}
        contactDismissal?.cancel()
        if points.isEmpty {
            contactOpacity=0
            contactDismissal=Task { @MainActor [weak self] in
                try? await Task.sleep(for:.milliseconds(150))
                guard !Task.isCancelled else{return}
                self?.contactPoints=[]
            }
        } else {
            contactPoints=points
            contactOpacity=1
        }
    }

    func clearContacts() {
        contactDismissal?.cancel();contactDismissal=nil
        contactOpacity=0;contactPoints=[]
    }
    private var point=CGPoint(x:0.5,y:0.5)
    private var lastFrame=Date.distantPast
    private var gestureAt=Date.distantPast

    func reset() {
        clearContacts()
        if held {held=false}
        if mark != nil {mark=nil}
        point=CGPoint(x:0.5,y:0.5)
        lastFrame = .distantPast
        gestureAt = .distantPast
    }
    func expire(id:UUID) {
        if mark?.id == id {mark=nil}
    }
    func receive(_ key:UInt8,x:Double,y:Double) {
        guard isVisible,let kind=PadPanelGesture.packet(key) else{return}
        let now=Date()
        if kind == .lift {
            if held {held=false}
            // A release/drag cleanup after a tap is not a substitute for its ripple.
            return
        }
        if now.timeIntervalSince(gestureAt)>0.65 && !held {point=CGPoint(x:0.5,y:0.5)}
        gestureAt=now
        let from=mark?.location(at:now,reduceMotion:false) ?? point
        if kind == .glide || kind == .scroll {
            let scrolling=kind == .scroll
            point.x=min(0.83,max(0.17,point.x+x/(scrolling ? 660:470)))
            point.y=min(0.83,max(0.17,point.y+y/(scrolling ? 540:360)))
        }
        if kind == .press {held=true}
        if (kind == .glide || kind == .scroll) && now.timeIntervalSince(lastFrame)<0.034 {return}
        if (kind == .glide || kind == .scroll),let mark,
           (mark.kind == .click || mark.kind == .secondaryClick),
           now.timeIntervalSince(mark.at)<0.15 {return}
        lastFrame=now
        let contacts:Int
        switch key {
        case 2,6,10...14: contacts=2
        case 15: contacts=3
        case 16...20: contacts=4
        default: contacts=1
        }
        mark=Mark(kind:kind,at:now,from:from,point:point,contacts:contacts)
    }
}


@MainActor private final class TrackpadGeometry {
    let scene=SCNScene()
    let camera=SCNNode()
    private let device=SCNNode()
    private let face=SCNNode()
    private let faceMaterial=SCNMaterial()
    private let switchMaterial=SCNMaterial()
    private var state:MacPanelLink?
    private var pressed=false
    private var isPresented=true
    private var playbackStamp=UUID()
    // Apple USB-C (2024) specifications: 160 × 114.9 × 4.9–10.9 mm.
    // One scene unit = 20 mm. Port details/corner radii are estimated from the user guide.
    let width:CGFloat=8
    let height:CGFloat=5.745
    let front:CGFloat=0.245
    let rear:CGFloat=0.545
    let glassThickness:CGFloat=0.044
    private let radius:CGFloat=0.39
    private var slope:CGFloat {(rear-front)/height}
    private func top(_ y:CGFloat)->CGFloat {(front+rear)/2+slope*y}

    init() {
        let chassis=metal(0.76), edge=metal(0.90), under=metal(0.56)
        scene.rootNode.addChildNode(device)
        device.addChildNode(housing(chassis:chassis,edge:edge,under:under))
        buildRearPanel(material:chassis)

        faceMaterial.lightingModel = .blinn
        faceMaterial.specular.contents=NSColor(white:0.15,alpha:1)
        faceMaterial.shininess=0.24
        let edgeGlass=metal(0.76)
        let shape=SCNShape(path:profile(width:width-0.015,height:height-0.015,radius:radius),
                           extrusionDepth:glassThickness)
        shape.chamferRadius=0.010
        shape.materials=[faceMaterial,edgeGlass,edgeGlass,edgeGlass,edgeGlass]
        face.geometry=shape
        face.eulerAngles.x=atan(slope)
        face.position.z=top(0)-glassThickness/2
        device.addChildNode(face)

        let lens=SCNCamera()
        lens.usesOrthographicProjection=true
        lens.projectionDirection = .horizontal
        lens.orthographicScale=5.52
        lens.zNear=0.1;lens.zFar=40
        camera.camera=lens
        // Rear three-quarter view: the center socket and switch are real geometry.
        camera.position=SCNVector3(0,DeskDeviceViewAngle.cameraY,DeskDeviceViewAngle.cameraZ)
        camera.look(at:SCNVector3(0,0,DeskDeviceViewAngle.aimZ),up:SCNVector3(0,1,0),localFront:SCNVector3(0,0,-1))
        scene.rootNode.addChildNode(camera)
        light(.ambient,color:NSColor(white:0.91,alpha:1),power:475,at:SCNVector3(0,0,0))
        light(.directional,color:NSColor(srgbRed:0.88,green:0.93,blue:1,alpha:1),
              power:545,at:SCNVector3(-4,6,7))
        light(.directional,color:NSColor(white:0.95,alpha:1),
              power:225,at:SCNVector3(6,-2.8,2.8))
        scene.background.contents=NSColor.clear
        update(link:.searching,pressed:false,reduceMotion:true)
    }

    @discardableResult func update(link:MacPanelLink,pressed:Bool,reduceMotion:Bool)->Bool {
        guard state != link || self.pressed != pressed else{return false}
        let changedFace=self.pressed != pressed
        SCNTransaction.begin()
        SCNTransaction.animationDuration=reduceMotion ? 0 : (changedFace ? 0.115:0.22)
        SCNTransaction.animationTimingFunction=CAMediaTimingFunction(name:.easeOut)
        if state != link {
            let colors=link.isLive
                ? [NSColor(srgbRed:0.98,green:0.985,blue:0.995,alpha:1),NSColor(srgbRed:0.83,green:0.85,blue:0.88,alpha:1)]
                : [NSColor(white:0.91,alpha:1),NSColor(white:0.77,alpha:1)]
            faceMaterial.diffuse.contents=glassFinish(colors)
            switchMaterial.diffuse.contents=link.isLive
                ? NSColor(srgbRed:0.29,green:0.63,blue:0.28,alpha:1)
                : NSColor(white:0.17,alpha:1)
        }
        face.position.z=top(0)-glassThickness/2-(pressed ? 0.031:0)
        face.eulerAngles.x=atan(slope)+(pressed ? 0.003:0)
        SCNTransaction.commit()
        state=link;self.pressed=pressed
        return true
    }

    private struct Pose {
        let size:CGFloat
        let offset:SCNVector3
        static let resting=Pose(size:1,offset:SCNVector3Zero)
        // On the full panel canvas this is about 19 pt wide, roughly a menu bar glyph.
        static let tucked=Pose(size:0.088,offset:SCNVector3(0,3.42,0))
    }

    nonisolated static let showcaseOpenDuration:Double=0.47
    nonisolated static let showcaseCloseDuration:Double=0.32
    nonisolated static func openSpring(_ fraction:CGFloat)->CGFloat {
        MacSectionMetrics.showcaseSpring(fraction)
    }

    @discardableResult func present(_ open:Bool,immediate:Bool,reduceMotion:Bool)->Bool {
        guard isPresented != open else{return false}
        isPresented=open
        let live=device.presentation
        let current=(live.scale,live.position)
        device.removeAction(forKey:"showcase")
        SCNTransaction.begin()
        SCNTransaction.disableActions=true
        device.eulerAngles=SCNVector3Zero
        if immediate || reduceMotion {
            let pose=open || reduceMotion ? Pose.resting:.tucked
            device.scale=SCNVector3(pose.size,pose.size,pose.size)
            device.position=pose.offset
            SCNTransaction.commit()
            return true
        }
        device.scale=current.0
        device.position=current.1
        SCNTransaction.commit()

        func eased(_ action:SCNAction)->SCNAction {
            action.timingFunction={t in t*t*(3-2*t)}
            return action
        }
        let action:SCNAction
        if open {
            // Continuous, damped motion with a small overshoot.
            // Scale and translation share one curve, rather than stop between phases.
            let startScale=current.0.x
            let startX=current.1.x,startY=current.1.y,startZ=current.1.z
            let duration=Self.showcaseOpenDuration
            action = .customAction(duration:duration) {node,elapsed in
                let p=Self.openSpring(elapsed/duration)
                let size=startScale+(1-startScale)*p
                node.scale=SCNVector3(size,size,size)
                node.position=SCNVector3(startX*(1-p),startY*(1-p),startZ*(1-p))
            }
        } else {
            action=eased(.group([
                .scale(to:Pose.tucked.size,duration:Self.showcaseCloseDuration),
                .move(to:Pose.tucked.offset,duration:Self.showcaseCloseDuration)
            ]))
        }
        device.runAction(action,forKey:"showcase")
        return true
    }

    func sustainPlayback(_ seconds:Double,in view:SCNView) {
        let stamp=UUID()
        playbackStamp=stamp
        view.isPlaying=true
        DispatchQueue.main.asyncAfter(deadline:.now()+seconds){[weak self,weak view] in
            if self?.playbackStamp == stamp {view?.isPlaying=false}
        }
    }

    private func silhouette(inset:CGFloat)->[(x:CGFloat,y:CGFloat,nx:CGFloat,ny:CGFloat)] {
        let r=radius-inset
        let cx=width/2-radius,cy=height/2-radius
        let centers:[(CGFloat,CGFloat)]=[(cx,cy),(-cx,cy),(-cx,-cy),(cx,-cy)]
        return (0..<4).flatMap {corner in
            (0...12).map {step in
                let t=(CGFloat(corner)+CGFloat(step)/12)*CGFloat.pi/2
                return (centers[corner].0+r*cos(t),centers[corner].1+r*sin(t),cos(t),sin(t))
            }
        }
    }

    private func housing(chassis:SCNMaterial,edge:SCNMaterial,under:SCNMaterial)->SCNNode {
        // Four profile rings. Their upper Z values follow the real wedge slope.
        let bands:[(CGFloat,(CGFloat)->CGFloat,CGFloat)]=[
            (0.036,{_ in 0.018},-0.79),
            (0,{_ in 0.051},-0.23),
            (0,{[self] y in top(y)-glassThickness-0.035},0.24),
            (0.039,{[self] y in top(y)-glassThickness},0.74)
        ]
        let count=52
        var vertices=[SCNVector3](),normals=[SCNVector3]()
        for (inset,z,nz) in bands {
            for p in silhouette(inset:inset) {
                vertices.append(SCNVector3(p.x,p.y,z(p.y)))
                let length=sqrt(1+nz*nz)
                normals.append(SCNVector3(p.nx/length,p.ny/length,nz/length))
            }
        }
        var elements=[SCNGeometryElement]()
        for ring in 0..<3 {
            var indices=[UInt16]()
            for i in 0..<count {
                if ring==1 && i==12 {continue} // Independent rear wall has two actual holes.
                let j=(i+1)%count
                let a=UInt16(ring*count+i),b=UInt16(ring*count+j)
                let c=a+UInt16(count),d=b+UInt16(count)
                indices += [a,b,c,b,d,c]
            }
            elements.append(SCNGeometryElement(indices:indices,primitiveType:.triangles))
        }
        let mesh=SCNGeometry(sources:[SCNGeometrySource(vertices:vertices),SCNGeometrySource(normals:normals)],elements:elements)
        mesh.materials=[under,chassis,edge]
        let node=SCNNode(geometry:mesh)
        let bottom=SCNShape(path:profile(width:width-0.072,height:height-0.072,radius:radius-0.036),extrusionDepth:0)
        under.isDoubleSided=true
        bottom.materials=[under]
        let plate=SCNNode(geometry:bottom)
        plate.position.z=0.018
        node.addChildNode(plate)
        return node
    }

    private func buildRearPanel(material:SCNMaterial) {
        let lower:CGFloat=0.051
        let upper=rear-glassThickness-0.035
        let w=width-2*radius
        let usb=CGRect(x:-0.225,y:0.196,width:0.45,height:0.135)
        let power=CGRect(x:2.96,y:0.239,width:0.37,height:0.120)
        let wall=NSBezierPath(rect:CGRect(x:-w/2,y:lower,width:w,height:upper-lower))
        for (hole,r) in [(usb,0.067),(power,0.038)] {
            wall.append(NSBezierPath(roundedRect:hole,xRadius:r,yRadius:r).reversed)
        }
        wall.flatness=0.003
        let shape=SCNShape(path:wall,extrusionDepth:0.012)
        let rearMetal=material.copy() as! SCNMaterial
        rearMetal.isDoubleSided=true
        shape.materials=[rearMetal]
        let plate=SCNNode(geometry:shape)
        plate.position.y=height/2-0.004
        plate.eulerAngles.x = .pi/2
        device.addChildNode(plate)
        let cavity=metal(0.055)
        func inset(_ rect:CGRect,material:SCNMaterial,inward:CGFloat,radius:CGFloat) {
            let part=SCNShape(path:NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius),extrusionDepth:0.006)
            material.isDoubleSided=true
            part.materials=[material]
            let node=SCNNode(geometry:part)
            node.position.y=height/2-inward
            node.eulerAngles.x = .pi/2
            device.addChildNode(node)
        }
        inset(usb.insetBy(dx:-0.017,dy:-0.012),material:cavity,inward:0.031,radius:0.064)
        inset(CGRect(x:-0.159,y:0.253,width:0.318,height:0.027),material:metal(0.25),inward:0.014,radius:0.01)
        inset(power.insetBy(dx:-0.012,dy:-0.008),material:cavity,inward:0.025,radius:0.035)
        switchMaterial.lightingModel = .constant
        inset(CGRect(x:2.99,y:0.259,width:0.15,height:0.076),material:switchMaterial,inward:0.011,radius:0.016)
        inset(CGRect(x:3.15,y:0.253,width:0.15,height:0.086),material:metal(0.58),inward:0.008,radius:0.017)
        let strip=metal(0.40)
        inset(CGRect(x:-3.10,y:0.223,width:2.47,height:0.097),material:strip,inward:-0.006,radius:0.029)
    }

    private func light(_ kind:SCNLight.LightType,color:NSColor,power:CGFloat,at:SCNVector3) {
        let node=SCNNode(),light=SCNLight()
        light.type=kind;light.color=color;light.intensity=power
        node.light=light;node.position=at
        if kind != .ambient {node.look(at:SCNVector3Zero)}
        scene.rootNode.addChildNode(node)
    }
    private func metal(_ tone:CGFloat)->SCNMaterial {
        let material=SCNMaterial()
        material.lightingModel = .blinn
        material.diffuse.contents=NSColor(white:tone,alpha:1)
        material.specular.contents=NSColor(white:0.44,alpha:1)
        material.shininess=0.38
        return material
    }
    private func profile(width:CGFloat,height:CGFloat,radius:CGFloat)->NSBezierPath {
        let profile=NSBezierPath(roundedRect:CGRect(x:-width/2,y:-height/2,width:width,height:height),
                                 xRadius:radius,yRadius:radius)
        profile.flatness=0.009
        return profile
    }
    private func glassFinish(_ shades:[NSColor])->NSImage {
        NSImage(size:NSSize(width:224,height:136),flipped:false) {rect in
            NSGradient(colors:shades)?.draw(in:rect,angle:-35)
            return true
        }
    }
}

private struct TrackpadModelView:NSViewRepresentable {
    let link:MacPanelLink
    let pressed:Bool
    let presented:Bool
    let reduceMotion:Bool
    func makeCoordinator()->TrackpadGeometry {TrackpadGeometry()}
    func makeNSView(context:Context)->SCNView {
        let view=SCNView(frame:.zero,options:nil)
        view.scene=context.coordinator.scene
        view.pointOfView=context.coordinator.camera
        view.backgroundColor = .clear
        view.antialiasingMode = .multisampling4X
        view.rendersContinuously=false
        view.allowsCameraControl=false
        context.coordinator.present(presented,immediate:true,reduceMotion:reduceMotion)
        return view
    }
    func updateNSView(_ view:SCNView,context:Context) {
        let stateChanged=context.coordinator.update(link:link,pressed:pressed,reduceMotion:reduceMotion)
        let animated=context.coordinator.present(presented,immediate:false,reduceMotion:reduceMotion)
        if animated && !reduceMotion {context.coordinator.sustainPlayback(presented ? 0.55:0.40,in:view)}
        else if stateChanged && !reduceMotion && !view.isPlaying {context.coordinator.sustainPlayback(0.26,in:view)}
        if stateChanged || animated {view.needsDisplay=true}
    }
}

private enum PadIndicatorBreath {
    static let period:Double=3.35
    static func amount(_ elapsed:Double)->Double {
        (1-cos(2*Double.pi*max(0,elapsed)/period))/2
    }
}

private struct BreathingPadIndicator:View {
    let link:MacPanelLink
    let visible:Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private final class Breathing:ObservableObject {
        @Published var epoch=Date()
    }
    @StateObject private var breathing=Breathing()
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/25,paused:!visible || reduceMotion)){clock in
            let wave=reduceMotion ? 0.42:PadIndicatorBreath.amount(clock.date.timeIntervalSince(breathing.epoch))
            let light=link.isLive ? 1.0:0.71
            Image(systemName:link.symbol)
                .font(.system(size:23,weight:.medium))
                .foregroundStyle(Color(red:0.16,green:0.21,blue:0.27).opacity(light*(0.76+0.16*wave)))
                .shadow(color:.white.opacity(0.29*light),radius:3.4)
                .shadow(color:.white.opacity(0.16*light),radius:6.2)
        }
        .opacity(visible ? 1:0)
        .animation(.easeInOut(duration:visible ? 0.25:MenuPanelFlight.indicatorFadeOut),value:visible)
        .onChange(of:visible){_,isVisible in if isVisible {breathing.epoch=Date()}}
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DeviceContactShadow:View {
    let width:CGFloat
    var body:some View {
        ZStack {
            Capsule().fill(.black.opacity(0.38))
                .frame(width:width,height:9).blur(radius:9)
                .offset(x:1.5,y:2.5)
            Capsule().fill(.black.opacity(0.37))
                .frame(width:width*0.91,height:4).blur(radius:3.1)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private enum TrackpadProductPhoto {
    static let image:CGImage? = {
        guard let url=Bundle.main.url(forResource:"AppleMagicTrackpad-MXK93",withExtension:"png"),
              let source=CGImageSourceCreateWithURL(url as CFURL,nil),
              let full=CGImageSourceCreateImageAtIndex(source,0,nil),
              full.width==1200,full.height==1200 else{return nil}
        return full.cropping(to:MacSectionMetrics.trackpadPhotoSource)
    }()
}

private struct PhysicalTrackpad:View {
    let link:MacPanelLink
    let presented:Bool
    let showIndicator:Bool
    let showcase:CGFloat
    @ObservedObject var feedback:MacPanelFeedback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let shell=RoundedRectangle(cornerRadius:15,style:.continuous)
    private var depressed:Bool {
        feedback.held || feedback.mark?.kind == .click || feedback.mark?.kind == .secondaryClick
    }
    var body:some View {
        ZStack {
            DeviceContactShadow(width:211)
                .frame(maxHeight:.infinity,alignment:.bottom)
                .padding(.bottom,TrackpadProductPhoto.image==nil ? 25:17)
            if let photo=TrackpadProductPhoto.image {
                Image(decorative:photo,scale:1)
                    .resizable().interpolation(.high)
                    .aspectRatio(contentMode:.fit)
                    .frame(width:MacSectionMetrics.trackpadPhotoWidth,height:MacSectionMetrics.trackpadPhotoHeight)
                    .scaleEffect(depressed && !reduceMotion ? 0.993:1)
                    .animation(reduceMotion ? nil : .easeOut(duration:0.115),value:depressed)
                    .allowsHitTesting(false)
            } else {
                TrackpadModelView(link:link,pressed:depressed,presented:presented,reduceMotion:reduceMotion)
                    .allowsHitTesting(false)
            }
            if link.isLive && !feedback.contactPoints.isEmpty {
                let points=feedback.contactPoints
                Canvas {context,size in
                    for point in points {
                        let center=CGPoint(x:point.x*size.width,y:point.y*size.height)
                        drawContactGlow(context,center:center,radius:points.count>2 ? 11:15,opacity:1)
                    }
                }
                .frame(width:TrackpadProductPhoto.image==nil ? 229:209,
                       height:TrackpadProductPhoto.image==nil ? 128:149)
                .clipShape(shell)
                .opacity(feedback.contactOpacity)
                .animation(reduceMotion ? nil:.easeOut(duration:0.13),value:feedback.contactOpacity)
                .allowsHitTesting(false)
            } else if link.isLive,let mark=feedback.mark {
                TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)){clock in
                    marks(mark,now:clock.date).clipShape(shell)
                }
                .frame(width:TrackpadProductPhoto.image==nil ? 229:209,
                       height:TrackpadProductPhoto.image==nil ? 128:149)
                .offset(y:TrackpadProductPhoto.image==nil ? 2:0)
                .allowsHitTesting(false)
            }
            BreathingPadIndicator(link:link,visible:showIndicator)
                .offset(y:3)
        }
        .frame(width:296,height:202)
        .scaleEffect(TrackpadProductPhoto.image==nil ? 1:0.088+0.912*showcase)
        .offset(y:TrackpadProductPhoto.image==nil ? 0:-68*(1-showcase))
        .accessibilityElement(children:.ignore)
        .accessibilityLabel(link.label)
        .help(link.label)
        .task(id:feedback.mark?.id) {
            guard let mark=feedback.mark else{return}
            let click=mark.kind == .click || mark.kind == .secondaryClick
            try? await Task.sleep(for:.milliseconds(click ? 205:560))
            guard !Task.isCancelled else{return}
            feedback.expire(id:mark.id)
        }
    }

    private func marks(_ mark:MacPanelFeedback.Mark,now:Date)->some View {
        Canvas {context,size in
            let age=max(0,now.timeIntervalSince(mark.at))
            let tap=mark.kind == .click || mark.kind == .secondaryClick
            let t=reduceMotion ? 0.16:min(1,age/(tap ? 0.205:0.56))
            let pass=max(0,(t-(tap ? 0.16:0.23))/(tap ? 0.84:0.77))
            let opacity=1-pass*pass*(3-2*pass)
            let point=mark.location(at:now,reduceMotion:reduceMotion)
            let p=CGPoint(x:point.x*size.width,y:point.y*size.height)
            // Older controllers do not report contacts. Show one activity glow,
            // not fabricated positions for fingers we cannot locate.
            drawContactGlow(context,center:p,radius:15,opacity:opacity)
        }
    }

    private func drawContactGlow(_ context:GraphicsContext,center p:CGPoint,radius reach:CGFloat,opacity:Double) {
        let shape=Path(ellipseIn:CGRect(x:p.x-reach,y:p.y-reach,width:reach*2,height:reach*2))
        context.fill(shape,with:.radialGradient(
            Gradient(stops:[.init(color:.white.opacity(opacity),location:0),
                            .init(color:.white.opacity(0.66*opacity),location:0.35),
                            .init(color:.white.opacity(0.20*opacity),location:0.68),
                            .init(color:.white.opacity(0),location:1)]),
            center:p,startRadius:0,endRadius:reach
        ))
    }

}

@MainActor private final class GlassPanelPresentation:ObservableObject {
    @Published var expanded=false
    @Published var modelOpacity:CGFloat=0
    @Published var indicatorVisible=false
    @Published var keyboardAmount:CGFloat=0
    @Published var visibleListHeight:CGFloat=0
    @Published var keyboardMotion:CGFloat=0
    @Published var trackpadCompression:CGFloat=0
    @Published var keyboardShowcase:CGFloat=0
}

private enum MacPanelText {
    // The trackpad artwork stays white in both appearances.
    static let padCaption=Color(white:0.12)
    static let padLink=Color(red:0.0,green:0.28,blue:0.60)

    // Resolve against the material's current appearance, even while this panel is open.
    static let primary=Color(nsColor: .labelColor)
    static let secondary=Color(nsColor: .secondaryLabelColor)
    static let link=Color(nsColor: .linkColor)
}

private struct MacTrackpadPanel:View {
    @ObservedObject var model:MacModel
    @ObservedObject var presentation:GlassPanelPresentation
    let quit:()->Void
    let manage:()->Void
    let relaunchAfterPermission:()->Void
    private var showCaption:Bool {
        presentation.indicatorVisible && (model.showConnectionCaption || !model.hasInputAccess)
    }
    var body:some View {
        let amount=presentation.keyboardAmount
        let motion=presentation.keyboardMotion
        let boardTravel=presentation.trackpadCompression
        let shellProgress=min(1,max(0,amount))
        let padScale=MacSectionMetrics.boardScale(shellProgress)
        let padCenter=MacSectionMetrics.trackpadCenter(boardTravel)
        let showcaseScale=0.088+(1-0.088)*presentation.keyboardShowcase
        let width=MacSectionMetrics.width(shellProgress)
        let listHeight=presentation.visibleListHeight
        return ZStack(alignment:.top) {
        ZStack(alignment:.bottomTrailing) {
            if amount>0 || motion>0 {
                ZStack {
                    DeviceContactShadow(width:MacSectionMetrics.keyboardWidth*0.91)
                        .offset(y:MacSectionMetrics.keyboardPhotoHeight/2)
                    KeyboardProductPhoto(pressed:model.litKeyCodes)
                }
                .frame(width:MacSectionMetrics.keyboardWidth,height:150)
                // Menu-bar flight is independent of the horizontal remote layout.
                // The image, highlight, metal edge and shadow travel together.
                .scaleEffect(showcaseScale,anchor:.bottom)
                .opacity(presentation.modelOpacity * MenuPanelFlight.keyboardFade(motion))
                .position(x:MacSectionMetrics.slidingKeyboardCenter(motion:motion,board:boardTravel,layout:shellProgress)-(100*(1-presentation.keyboardShowcase)),
                          y:MacSectionMetrics.deviceCenterY-(61*(1-presentation.keyboardShowcase)))
                .accessibilityHidden(!model.keyboardVisible)
                .allowsHitTesting(false)
            }
            PhysicalTrackpad(link:model.visualLink,presented:presentation.expanded,showIndicator:presentation.indicatorVisible,showcase:presentation.keyboardShowcase,feedback:model.feedback)
                .scaleEffect(padScale)
                .opacity(presentation.modelOpacity)
                .position(x:padCenter,y:MacSectionMetrics.deviceCenterY)
            VStack(spacing:3) {
                Text(model.connectionCaption)
                    .font(.system(size:11,weight:.medium))
                    .foregroundStyle(MacPanelText.padCaption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal:false,vertical:true)
                if !model.hasInputAccess {
                    HStack(spacing:4) {
                        permissionLink("打开辅助功能设置",action:{model.openInputPermissionSettings()})
                            .help("在系统设置中允许极简触控板控制指针")
                        if model.hasOpenedInputSettings {
                            permissionLink("授权后重新打开",action:relaunchAfterPermission)
                                .help("重新打开极简触控板，让它读取刚授予的权限")
                        }
                    }
                }
            }
            .frame(width:(MacSectionMetrics.trackpadPhotoWidth-12)*padScale,height:50,alignment:.top)
            .position(x:padCenter,y:147)
            .opacity(showCaption ? 1:0)
            .animation(.easeInOut(duration:presentation.indicatorVisible ? 0.25:MenuPanelFlight.indicatorFadeOut),
                       value:showCaption)
            .allowsHitTesting(showCaption && !model.hasInputAccess)
            .accessibilityHidden(!showCaption)
            Button(action:manage) {
                Image(systemName:model.showControllerList ? "chevron.up" : "externaldrive.connected.to.line.below")
                    .font(.system(size:13,weight:.medium)).foregroundStyle(.secondary)
                    .frame(width:28,height:26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(model.showControllerList ? "收起设备列表":"展开设备列表")
            .accessibilityLabel(model.showControllerList ? "收起设备列表":"展开设备列表")
            .padding(.leading,9).padding(.bottom,7)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomLeading)
            .allowsHitTesting(presentation.expanded)
            Button(action:quit) {
                Image(systemName:"power")
                    .font(.system(size:13,weight:.medium))
                    .foregroundStyle(.secondary)
                    .frame(width:28,height:26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("退出极简触控板")
            .accessibilityLabel("退出极简触控板")
            .keyboardShortcut("q",modifiers:.command)
            .padding(.trailing,9)
            .padding(.bottom,7)
        }
        .frame(width:width,height:MacSectionMetrics.board)
        .clipped()
        if listHeight>0 {
            VStack(spacing:0) {
                Divider().padding(.horizontal,12)
                ControllerManager(model:model,availableWidth:width)
            }
            .frame(width:width,height:model.controllerPanelHeight,alignment:.top)
            .frame(width:width,height:listHeight,alignment:.top)
            .clipped()
            .opacity(MenuPanelFlight.phase(listHeight/model.controllerPanelHeight,from:0,to:0.56))
            .offset(y:MacSectionMetrics.board)
            .allowsHitTesting(model.showControllerList)
            .accessibilityHidden(!model.showControllerList)
        }
        }
        .frame(width:width,height:MacSectionMetrics.board+listHeight,alignment:.top)
        .clipped()
        .accessibilityElement(children:.contain)
        .accessibilityLabel("极简触控板")
    }
    private func permissionLink(_ label:String,action:@escaping ()->Void)->some View {
        Button(action:action) {
            Text(label)
                .font(.system(size:11,weight:.medium))
                .underline()
                .foregroundStyle(MacPanelText.padLink)
                .padding(.horizontal,6)
                .padding(.vertical,3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private enum MenuPanelDismissal {
    static func isOutside(_ screenPoint:CGPoint,status:CGRect,panel:CGRect)->Bool {
        guard !status.insetBy(dx:-3,dy:-2).contains(screenPoint) else{return false}
        return !panel.contains(screenPoint)
    }
}

private enum MenuPanelFlight {
    static let indicatorFadeOut:Double=0.120
    static let leadOutMilliseconds=140
    static func windowFrame(from:CGRect,to:CGRect,t:CGFloat,opening:Bool)->CGRect {
        let u=opening ? phase(t,from:0.075,to:0.60) : phase(t,from:0.23,to:0.88)
        func blend(_ a:CGFloat,_ b:CGFloat)->CGFloat {a+(b-a)*u}
        return CGRect(x:blend(from.minX,to.minX),y:blend(from.minY,to.minY),
                      width:blend(from.width,to.width),height:blend(from.height,to.height))
    }
    static func phase(_ t:CGFloat,from start:CGFloat,to end:CGFloat)->CGFloat {
        let p=min(1,max(0,(t-start)/(end-start)))
        return p*p*(3-2*p)
    }
    static func keyboardFade(_ progress:CGFloat)->CGFloat {phase(progress,from:0.06,to:0.88)}
    static func sectionProgress(_ t:CGFloat)->CGFloat {phase(t,from:0,to:1)}
    static func shellFade(_ t:CGFloat,opening:Bool)->CGFloat {
        opening ? phase(t,from:0.035,to:0.63) : phase(t,from:0.25,to:0.95)
    }
    static func boardFade(_ t:CGFloat,opening:Bool)->CGFloat {
        opening ? phase(t,from:0.23,to:0.70):phase(t,from:0.12,to:0.52)
    }
    struct Glyph:Equatable {
        let chevron:Bool
        let opacity:CGFloat
        let y:CGFloat
        static func resting(_ open:Bool)->Self {Self(chevron:open,opacity:1,y:0)}
    }
    static func glyph(from start:Glyph,opening:Bool,t:CGFloat,reduceMotion:Bool)->Glyph {
        let threshold:CGFloat=opening ? 0.31:0.41
        let arrival:CGFloat=opening ? 0.58:0.87
        let offset:CGFloat=reduceMotion ? 0:-4.2
        func mix(_ a:CGFloat,_ b:CGFloat,_ p:CGFloat)->CGFloat {a+(b-a)*p}
        if start.chevron==opening {
            let p=phase(t,from:0,to:arrival)
            return Glyph(chevron:opening,opacity:mix(start.opacity,1,p),y:mix(start.y,0,p))
        }
        if t<threshold {
            let p=phase(t,from:0,to:threshold)
            return Glyph(chevron:start.chevron,opacity:mix(start.opacity,0,p),y:mix(start.y,opening ? offset:0,p))
        }
        let p=phase(t,from:threshold,to:arrival)
        return Glyph(chevron:opening,opacity:p,y:opening ? 0:mix(offset,0,p))
    }

}

@MainActor private final class MacPanelClipView:NSView {
    weak var artwork:NSView?
    var artworkSize=NSSize(width:296,height:202)
    func placeArtwork() {
        artwork?.frame=NSRect(x:(bounds.width-artworkSize.width)/2,y:bounds.height-artworkSize.height,
                              width:artworkSize.width,height:artworkSize.height)
    }
    override func resizeSubviews(withOldSize oldSize:NSSize) {
        super.resizeSubviews(withOldSize:oldSize)
        placeArtwork()
    }
    override func layout() {
        super.layout()
        placeArtwork()
    }
}

@MainActor private final class MenuStatusContent:NSView {
    let glyph=NSImageView(frame:NSRect(x:0,y:0,width:19,height:15))
    private let progress=NSTextField(labelWithString:"")
    private var glyphY:CGFloat=0
    private var glyphWidth:CGFloat {NSStatusBar.system.thickness}

    override init(frame:NSRect) {
        super.init(frame:frame)
        autoresizingMask=[.width,.height]
        setAccessibilityElement(false)
        glyph.imageScaling = .scaleNone
        glyph.imageAlignment = .alignCenter
        glyph.contentTintColor = .labelColor
        glyph.setAccessibilityElement(false)
        glyph.wantsLayer=true
        addSubview(glyph)
        progress.font = .monospacedDigitSystemFont(ofSize:12,weight:.medium)
        progress.alignment = .right
        progress.lineBreakMode = .byTruncatingTail
        progress.setAccessibilityElement(false)
        progress.isHidden=true
        addSubview(progress)
    }
    required init?(coder:NSCoder) {fatalError()}
    override func hitTest(_ point:NSPoint)->NSView? {nil}

    // Extend to the left so the glyph and the panel opened from it stay put.
    var glyphSlot:CGRect {
        let width=progress.isHidden ? bounds.width:min(bounds.width,glyphWidth)
        return CGRect(x:bounds.maxX-width,y:bounds.minY,width:width,height:bounds.height)
    }
    func positionGlyph(_ offset:CGFloat) {
        glyphY=offset
        glyph.setFrameOrigin(NSPoint(x:glyphSlot.midX-9.5,y:bounds.midY-7.5+offset))
    }
    override func layout() {
        super.layout()
        positionGlyph(glyphY)
        progress.frame=CGRect(x:4,y:bounds.midY-8,width:max(0,glyphSlot.minX-6),height:16)
    }
    func show(_ text:String?,in item:NSStatusItem) {
        progress.stringValue=text ?? ""
        let hidden=text == nil
        guard progress.isHidden != hidden else{return}
        progress.isHidden=hidden
        // Reserve a constant width even as the digit count changes.
        item.length=hidden ? NSStatusItem.squareLength:glyphWidth+80
        needsLayout=true
    }
}

@MainActor private final class MacGlassPanel:NSPanel {
    override var canBecomeKey:Bool {true}
    override var canBecomeMain:Bool {false}
}

private struct PermissionSettingsVisit {
    private var started:TimeInterval?
    private var seenSettings=false
    private var leftAt:TimeInterval?

    mutating func begin(now:TimeInterval) {
        started=now
        seenSettings=false
        leftAt=nil
    }

    mutating func shouldReopen(settingsFrontmost:Bool,hasAccess:Bool,now:TimeInterval)->Bool {
        guard let started else{return false}
        if hasAccess || now-started>600 {
            self=Self()
            return false
        }
        if settingsFrontmost {
            seenSettings=true
            leftAt=nil
            return false
        }
        guard seenSettings else{return false}
        if leftAt == nil {leftAt=now}
        guard let leftAt,now-leftAt>=0.7 else{return false}
        self=Self() // At most one automatic relaunch for this visit.
        return true
    }
}

@MainActor final class MacModel: ObservableObject {
    static let shared = MacModel()
    private let log = Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"USB")
    @Published private(set) var info = "请用数据线连接"
    @Published private(set) var ready = false
    @Published private(set) var hasInputAccess = CGPreflightPostEventAccess()
    @Published fileprivate var hasOpenedInputSettings=false
    @Published fileprivate var showConnectionCaption=false
    private var captionTask:Task<Void,Never>?
    fileprivate let feedback=MacPanelFeedback()
    private var permissionVisit=PermissionSettingsVisit()
    fileprivate var reopenAfterPermissionVisit:(()->Void)?
    @Published fileprivate var visualLink:MacPanelLink = .searching
    private let pointer = Pointer()
    // A slot exists while an app is connecting over USB or has completed USB trust.
    // A pending slot never participates in Wi-Fi/Bluetooth or input routing.
    @MainActor private final class Slot {
        let record:TrustedController
        var trusted:Bool
        var attachment:String?
        var lastSeen=Date()
        var apple:PadPairRecord?
        var direct:DirectUSB?
        var usbRetry=Date.distantPast
        var platform:ControllerPlatform {record.platform}
        var cable:HostInputSource {platform == .apple ? .appleCable : (platform == .harmony ? .harmonyCable:.androidCable)}
        var radio:HostInputSource {platform == .apple ? .appleWireless : (platform == .harmony ? .harmonyWireless:.androidWireless)}
        #if !PAD_APPLE_COMPANION
        var bluetooth:HostInputSource {platform == .harmony ? .harmonyBluetooth:.androidBluetooth}
        var identity:AndroidWiFiIdentity?
        var wireless:AndroidWiFiHost?
        var usb:AndroidHostUSB?
        var wifiRetry=Date.distantPast
        #endif
        init(_ record:TrustedController,trusted:Bool) {
            self.record=record;self.trusted=trusted
        }
        func stopCable() {
            direct?.stop();direct=nil
            #if !PAD_APPLE_COMPANION
            usb?.stop();usb=nil
            #endif
        }
        func stop(){
            stopCable();apple=nil
            #if !PAD_APPLE_COMPANION
            wireless?.stop();wireless=nil;identity=nil
            #endif
        }
    }
    // The Android process owns a unique ticket for this one live route.
    // A remembered serial or even a pre-authorized adb device is never enough.
    @Published fileprivate private(set) var mirroringID:String?
    @Published fileprivate private(set) var mirrorReadyID:String?
    @Published fileprivate private(set) var mirrorMessage=""
    private var mirrorKey:String?
    private var mirrorDeadline:TimeInterval=0
    private var mirrorWorker:Process?
    private var mirrorPipe:FileHandle?
    private var mirrorDrag:MirrorDrag?
    fileprivate var mirrorTransferStatus:((String?)->Void)?
    fileprivate private(set) var mirrorWindow:MirrorWindow?
    @Published fileprivate private(set) var mirrorStartingID:String?
    private var mirrorMessageDeadline:TimeInterval=0
    private func mirrorError(_ message:String) {
        mirrorMessage=message
        mirrorMessageDeadline=mirrorClock+5
    }
    private var mirrorClock:TimeInterval {ProcessInfo.processInfo.systemUptime}

    private func observeMirror(_ data:Data, from slot:Slot) {
        guard data.count==9,data.first==8,slot.platform == .android,slot.trusted else{return}
        let bytes=Array(data)
        func bits(_ i:Int)->UInt32 {
            var value:UInt32=0
            for j in 0..<4 {value |= UInt32(bytes[i+j]) << (j*8)}
            return value
        }
        let x=bits(1),y=bits(5)
        guard x & 0xff800000 == 0xc5000000, y & 0xff800000 == 0x45000000 else{return}
        let number=UInt64(x & 0x7fffff)<<23 | UInt64(y & 0x7fffff)
        let key=String(format:"%012llx",number)
        if mirrorReadyID != slot.record.id || mirrorKey != key {
            clearMirror()
            mirrorKey=key
            mirrorReadyID=slot.record.id
        }
        mirrorDeadline=mirrorClock+1.9
    }
    private func stopMirror() {
        mirrorWindow?.stop()
        mirrorWindow=nil
        mirrorDrag?.stop()
        mirrorDrag=nil
        if mirrorStartingID != nil {mirrorStartingID=nil}
        let worker=mirrorWorker
        mirrorWorker=nil
        try? mirrorPipe?.close()
        mirrorPipe=nil
        if let worker,worker.isRunning {worker.terminate()}
        if mirroringID != nil {mirroringID=nil}
    }
    private func clearMirror() {
        stopMirror()
        mirrorKey=nil
        if !mirrorMessage.isEmpty {mirrorMessage=""}
        if mirrorReadyID != nil {mirrorReadyID=nil}
    }
    private func mirrorTick() {
        if !mirrorMessage.isEmpty && mirrorClock>=mirrorMessageDeadline {mirrorMessage=""}
        guard let id=mirrorReadyID else{return}
        guard running,mirrorClock<mirrorDeadline,slots[id]?.trusted==true,owners[.android]==id
        else { clearMirror();return }
        if let worker=mirrorWorker,worker.isRunning {
            do {try mirrorPipe?.write(contentsOf:Data([46]))} catch {stopMirror()}
        }
    }
    fileprivate func toggleMirror(_ record:TrustedController) {
        if mirroringID==record.id || mirrorStartingID==record.id {clearMirror();return}
        mirrorMessage=""
        guard running,record.platform == .android,record==slots[record.id]?.record,
              mirrorReadyID==record.id,owners[.android]==record.id,mirrorClock<mirrorDeadline,
              let ticket=mirrorKey,mirrorWorker==nil else{
            mirrorError("请在安卓上打开新版极简触控板，连接后再试。");return
        }
        let bundle=Bundle.main.bundleURL
        let tools=bundle.appendingPathComponent("Contents/Resources/MirrorTools").path
        let legacyTools=bundle.appendingPathComponent("Contents/Helpers/scrcpy").path
        func executable(_ name:String, extra:[String]=[])->String? {
            let local=FileManager.default.homeDirectoryForCurrentUser.path+"/.local/share/minimal-trackpad/scrcpy-5.2"
            return ([tools,legacyTools,local,"/opt/homebrew/bin","/usr/local/bin"]+extra).map{$0+"/"+name}
                .first{FileManager.default.isExecutableFile(atPath:$0)}
        }
        guard let helper=Bundle.main.url(forAuxiliaryExecutable:"mirror-guard"),
              let adb=executable("adb",extra:[FileManager.default.homeDirectoryForCurrentUser.path+"/Library/Android/sdk/platform-tools"]),
              let scrcpy=executable("scrcpy") else {
            mirrorError("电脑缺少镜像组件。请安装 scrcpy 和 Android 平台工具。");return
        }
        let process=Process(),pipe=Pipe()
        guard fcntl(pipe.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1) != -1 else {
            mirrorError("无法建立镜像控制通道。");return
        }
        process.executableURL=helper
        let status=Pipe()
        let server=URL(fileURLWithPath:tools).appendingPathComponent("scrcpy-server")
        let native=FileManager.default.isReadableFile(atPath:server.path)
        process.arguments=[adb,scrcpy,native ? "--mac-native" : "--mac-session"]
        process.standardInput=pipe
        process.standardOutput=status
        process.standardError=FileHandle.nullDevice
        process.terminationHandler={ [weak self] p in
            DispatchQueue.main.async { [weak self] in
                guard let self,self.mirrorWorker===p else{return}
                self.stopMirror()
                switch p.terminationStatus {
                case 0,25: break
                case 20: self.mirrorError("缺少 scrcpy 或 Android 平台工具。")
                case 21,22: self.mirrorError("请解锁安卓并允许这台电脑调试。无线连接需先配对无线调试。")
                case 23: self.mirrorError("请将极简触控板留在安卓前台，再点一次镜像。")
                case 24: self.mirrorError("镜像窗口无法打开，请检查 scrcpy 版本与连接。")
                default: self.mirrorError("镜像连接已结束。")
                }
            }
        }
        do {
            try process.run()
            mirrorWorker=process
            mirrorPipe=pipe.fileHandleForWriting
            mirrorStartingID=record.id
            try mirrorPipe?.write(contentsOf:Data((ticket+"\n").utf8))
            // The guard emits one short line only after the phone has replied.
            // A failed handshake must never mute a working trackpad.
            let reader=status.fileHandleForReading
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                defer { try? reader.close() }
                var response=Data()
                while response.count<300, response.last != 10 {
                    guard let byte=try? reader.read(upToCount:1),!byte.isEmpty else{return}
                    response.append(byte)
                }
                let endpoint=MirrorEndpoint(response)
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.mirrorWorker===process,process.isRunning,
                          self.mirrorStartingID==record.id,self.mirrorKey==ticket else{return}
                    guard let endpoint else {
                        self.stopMirror()
                        self.mirrorError("无法确认镜像设备，请重新连接。")
                        return
                    }
                    if let source=self.mobileRoutes[.android] {
                        self.lost(source)
                        self.freshness[source]=Date()
                    }
                    self.mirrorStartingID=nil
                    self.mirroringID=record.id
                    let executable=URL(fileURLWithPath:adb)
                    let drag=MirrorDrag(endpoint:endpoint,adb:executable,native:native)
                    self.mirrorDrag=drag
                    drag.status = { [weak self,weak drag] message in
                        guard let self,let drag,self.mirrorDrag===drag else{return}
                        self.mirrorTransferStatus?(message)
                    }
                    if native {
                        self.mirrorWindow=MirrorWindow(endpoint:endpoint,adb:executable,jar:server,drag:drag) { [weak self] failed in
                            guard let self,self.mirrorWorker===process else{return}
                            self.stopMirror()
                            if failed { self.mirrorError("镜像画面已中断，请检查手机连接。") }
                        }
                    }
                }
            }
        } catch {
            stopMirror()
            mirrorError("无法启动镜像组件，请检查安装。")
        }
    }
    fileprivate var deviceNotice:String {controllerMessage.isEmpty ? mirrorMessage : controllerMessage}
    private var slots=[String:Slot]()
    private var owners=[ControllerPlatform:String]()
    private var mobileRoutes=[ControllerPlatform:HostInputSource]()
    private func drop(_ slot:Slot,_ source:HostInputSource) {
        guard owners[slot.platform]==slot.record.id,mobileRoutes[slot.platform]==source else{return}
        if slot.platform == .android {clearMirror()}
        owners[slot.platform]=nil;mobileRoutes[slot.platform]=nil
        lost(source)
        syncAccess()
    }
    private func receive(_ data:Data,slot:Slot,source:HostInputSource) {
        guard running,slots[slot.record.id]===slot else{return}
        if !slot.trusted {
            guard source==slot.cable,slot.attachment != nil,slot.record.confirmsUSB(data) else{return}
            slot.trusted=true
            store.records.append(slot.record)
            store.cleanup.remove(slot.record.credential)
            saveTrust()
        }
        let platform=slot.platform
        let old=mobileRoutes[platform]
        guard source.canReplace(old) else{return}
        // The first live owner keeps the route. Never interleave presses from
        // two controllers using the same transport and platform.
        if old==source && owners[platform] != slot.record.id {return}
        if old != source {
            if let old {
                if platform == .android {clearMirror()}
                lost(old)
            }
            owners[platform]=slot.record.id
            mobileRoutes[platform]=source
            freshness[source]=Date()
            if source == .appleCable {radio?.stop();radioRoute=nil}
            syncAccess()
        }
        observeMirror(data,from:slot)
        if mirroringID==slot.record.id {
            freshness[source]=Date()
            return
        }
        accept(data,from:source)
    }
    #if !PAD_APPLE_COMPANION
    private lazy var mobileBLE=MobileBluetoothHost { [weak self] platform,token,frame in
        guard let self,let slot=self.slots.values.first(where:{
            $0.platform==platform && $0.trusted && $0.identity?.token==token
        }) else{return}
        self.receive(frame,slot:slot,source:slot.bluetooth)
    }
    private func startWiFi(_ slot:Slot) throws {
        guard slot.wireless==nil,let identity=slot.identity else{throw CocoaError(.fileReadUnknown)}
        let service=AndroidWiFiHost()
        try service.start(identity:identity,frames:{ [weak self,weak slot] data in
            if let slot {self?.receive(data,slot:slot,source:slot.radio)}
        },disconnected:{ [weak self,weak slot] in
            if let slot {self?.drop(slot,slot.radio)}
        },closed:{ [weak self,weak slot] in
            guard let self,let slot else{return}
            slot.wireless=nil
            self.drop(slot,slot.radio)
        })
        slot.wireless=service
    }
    private func startCable(_ slot:Slot,serial:String,identity:AndroidWiFiIdentity) {
        let host=AndroidHostUSB(frames:{[weak self,weak slot] data in
            if let slot {self?.receive(data,slot:slot,source:slot.cable)}
        },offline:{[weak self,weak slot] in
            if let slot {self?.drop(slot,slot.cable)}
        },closed:{[weak self,weak slot] in
            guard let self,let slot else{return}
            slot.usb=nil
            self.drop(slot,slot.cable)
        })
        do {try host.start(serial:serial,enroll:identity.enroll);slot.usb=host}
        catch {log.error("MOBILE_USB_START_FAILED")}
    }
    #endif
    private var arbiter=InputArbiter()
    private var freshness:[HostInputSource:Date]=[:]
    private var inputWitness=Set<HostInputSource>()
    @Published fileprivate var keyboardVisible=false
    @Published fileprivate private(set) var litKeyCodes=Set<Int>()
    private var keyboardSource:HostInputSource?
    // Keep a short tap visible even if both edges arrive in the same USB read.
    // Visual timing must never hold a real key down or delay its key-up packet.
    private var keyLights=[Int:Task<Void,Never>]()
    private func lightKey(_ code:Int,minimum:Duration) {
        keyLights[code]?.cancel()
        if !litKeyCodes.contains(code) {litKeyCodes.insert(code)}
        keyLights[code]=Task { @MainActor [weak self] in
            do {try await Task.sleep(for:minimum)} catch {return}
            guard !Task.isCancelled,let self else{return}
            self.keyLights[code]=nil
            if !self.heldKeys.ordered.contains(code) {self.litKeyCodes.remove(code)}
        }
    }

    private func clearKeyLights() {
        for task in keyLights.values {task.cancel()}
        keyLights.removeAll(keepingCapacity:true)
        if !litKeyCodes.isEmpty {litKeyCodes.removeAll(keepingCapacity:true)}
    }
    private var repeatTask:Task<Void,Never>?
    private var heldKeys=PadHeldKeys()
    private var remoteCapsLock=false

    private func postKeyboard(_ code:Int,down:Bool,mods:Int,repeated:Bool=false,modifier:Bool=false) {
        guard let event=CGEvent(keyboardEventSource:nil,virtualKey:CGKeyCode(code),keyDown:down)
        else{return}
        if code==57 && down && !repeated {remoteCapsLock.toggle()}
        pointer.finishLookup()
        var flags:CGEventFlags = remoteCapsLock ? [.maskAlphaShift]:[]
        if mods&1 != 0{flags.insert(.maskShift)}
        if mods&2 != 0{flags.insert(.maskControl)}
        if mods&4 != 0{flags.insert(.maskAlternate)}
        if mods&8 != 0{flags.insert(.maskCommand)}
        event.flags=flags
        if (123...126).contains(code) {event.flags.formUnion([.maskNumericPad,.maskSecondaryFn])}
        if modifier || code==57 {event.type = .flagsChanged}
        if repeated {event.setIntegerValueField(.keyboardEventAutorepeat,value:1)}
        event.post(tap:.cghidEventTap)
    }

    private func scheduleKeyRepeat() {
        repeatTask?.cancel();repeatTask=nil
        let interval=NSEvent.keyRepeatInterval
        let delay=NSEvent.keyRepeatDelay
        guard let code=heldKeys.repeatKey,interval.isFinite,delay.isFinite,interval>0,delay>0,
              interval<1,delay<10 else{return}
        repeatTask=Task { @MainActor [weak self] in
            try? await Task.sleep(for:.seconds(max(0.08,delay)))
            while !Task.isCancelled {
                guard let self,self.ready,CGPreflightPostEventAccess(),self.heldKeys.repeatKey==code else{return}
                self.postKeyboard(code,down:true,mods:self.heldKeys.modifiers,repeated:true)
                try? await Task.sleep(for:.seconds(max(0.015,interval)))
            }
        }
    }

    private func releaseKeyboardKeys() {
        clearKeyLights()
        repeatTask?.cancel();repeatTask=nil
        pointer.remoteKeyboardMods=0
        for code in heldKeys.ordered.reversed() {
            heldKeys.release(code)
            postKeyboard(code,down:false,mods:heldKeys.modifiers,modifier:(PadKey.byCode[code]?.flag ?? 0) != 0)
        }
    }

    private func resetKeyboard(_ source:HostInputSource?=nil) {
        if let source,keyboardSource != source{return}
        releaseKeyboardKeys()
        if remoteCapsLock {remoteCapsLock=false;postKeyboard(57,down:false,mods:0)}
        keyboardSource=nil
        if keyboardVisible{keyboardVisible=false;log.notice("REMOTE_KEYBOARD_COLLAPSED")}
    }
    private func acceptKeyboard(_ kind:UInt8,_ x:Double,_ y:Double,from source:HostInputSource) {
        guard ready,CGPreflightPostEventAccess() else{return}
        if kind==22 {
            guard (x==0 && y==0) || (x==1 && (y==0 || y==1)) else{return}
            if x==1 {
                if keyboardSource != nil && keyboardSource != source {resetKeyboard()}
                if keyboardSource != source || (y==1 && !heldKeys.ordered.isEmpty) {
                    releaseKeyboardKeys()
                }
                keyboardSource=source
                if !keyboardVisible {
                    keyboardVisible=true
                    log.notice("REMOTE_KEYBOARD_EXPANDED")
                }
            } else {resetKeyboard(source)}
            return
        }
        guard keyboardSource==source,keyboardVisible,let (code,mods)=PadKey.decode(x,y) else{return}
        if kind==24 || kind==25 {
            guard mods==0 else{return}
            let previous=heldKeys.repeatKey
            let down=kind==24
            guard down ? heldKeys.press(code) : heldKeys.release(code) else{return}
            pointer.remoteKeyboardMods=heldKeys.modifiers
            postKeyboard(code,down:down,mods:heldKeys.modifiers,modifier:(PadKey.byCode[code]?.flag ?? 0) != 0)
            if down {lightKey(code,minimum:.milliseconds(80))}
            else if keyLights[code]==nil {litKeyCodes.remove(code)}
            if previous != heldKeys.repeatKey {scheduleKeyRepeat()}
            return
        }
        // Compatibility with controllers using the original tap packet.
        guard kind==21,!heldKeys.ordered.contains(code) else{return}
        postKeyboard(code,down:true,mods:mods)
        postKeyboard(code,down:false,mods:heldKeys.modifiers)
        // The phone sends the globe action as one Ctrl-Space tap.
        let visualCode = (code==49 && mods==2) ? PadKey.globe.code : code
        lightKey(visualCode,minimum:.milliseconds(130))
    }
    @Published fileprivate var showControllerList=false
    @Published fileprivate var controllerMessage=""
    @Published fileprivate var connectionCaption="请用数据线连接"
    @Published fileprivate var remembered=[TrustedController]()
    private var store=ControllerStore()
    private var gate=USBRemovalGate()
    private var discoveryInProgress=false
    private var nextScan=Date.distantPast
    private var nextCleanup=Date.distantPast
    private var scanID=UUID()
    private func saveTrust(){
        store.blocked=Array(gate.blocked)
        store.save()
        #if PAD_APPLE_COMPANION
        let visible=store.records.filter{$0.platform == .apple}
        #else
        let visible=store.records
        #endif
        if remembered != visible {remembered=visible}
    }
    private func loadControllerTrust(){
        store=ControllerStore.load()
        gate=USBRemovalGate(store.blocked)
        for record in store.records {
            #if PAD_APPLE_COMPANION
            guard record.platform == .apple else{continue}
            #endif
            slots[record.id]=Slot(record,trusted:true)
        }
        saveTrust()
        cleanupCredentials()
    }
    // Cleanup includes any unconfirmed handshake interrupted by a previous exit.
    // The queue stores only an opaque account, never the removed serial or secret.
    private func cleanupCredentials(){
        let before=store.cleanup
        let live=Set(slots.values.map{$0.record.credential})
        for ref in before.subtracting(live) {
            if ref.platform == .apple {
                if PadTrust.forgetMacHostRecord(account:ref.keychainAccount) {store.cleanup.remove(ref)}
            } else {
                #if !PAD_APPLE_COMPANION
                do {
                    try AndroidWiFiIdentity.forgetPairingToken(for:ref.platform,account:ref.account)
                    store.cleanup.remove(ref)
                } catch {log.error("CREDENTIAL_CLEANUP_RETRY")}
                #endif
            }
        }
        if before != store.cleanup {saveTrust()}
        #if PAD_APPLE_COMPANION
        let pending=store.cleanup.subtracting(live).filter{$0.platform == .apple}
        #else
        let pending=store.cleanup.subtracting(live)
        #endif
        let message=pending.isEmpty ? "" : "控制已停用，正在重试清理凭据。"
        if message != controllerMessage {controllerMessage=message}
        nextCleanup=Date().addingTimeInterval(8)
    }
    private func controllerDisplayName(_ platform:ControllerPlatform)->String {
        guard let id=owners[platform],let slot=slots[id] else{return platform.display}
        return slot.record.name
    }
    fileprivate func refreshControllers(){
        guard running,!discoveryInProgress else{return}
        discoveryInProgress=true
        nextScan=Date().addingTimeInterval(1)
        let token=UUID();scanID=token
        let known=Dictionary(uniqueKeysWithValues:slots.values.filter{$0.platform != .apple}.map{($0.record.serial,$0.platform)})
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let found=ControllerUSBRegistry.discover(known:known)
            DispatchQueue.main.async { [weak self] in
                guard let self,self.running,self.scanID==token else{return}
                self.discoveryInProgress=false
                if let found {self.applyUSB(found)}
            }
        }
    }
    private func applyUSB(_ devices:[ControllerUSBDevice]) {
        let now=Date()
        if !gate.blocked.isEmpty {
            let count=gate.blocked.count
            gate.prune(connected:Set(devices.map(\.attachment)))
            if count != gate.blocked.count {saveTrust()}
        }
        for device in devices where gate.allows(device) {
            let slot:Slot
            if let current=slots[device.key] {slot=current}
            else {
                let record=TrustedController(platform:device.platform,serial:device.serial,name:device.name,account:UUID().uuidString)
                slot=Slot(record,trusted:false)
                slots[device.key]=slot
                store.cleanup.insert(record.credential)
                saveTrust()
            }
            slot.attachment=device.attachment
            slot.lastSeen=now
        }
        for slot in Array(slots.values) where slot.attachment != nil && !devices.contains(where:{$0.key==slot.record.id}) {
            // Switching to accessory mode briefly removes the original USB entry.
            guard now.timeIntervalSince(slot.lastSeen) > (slot.platform == .apple ? 1.5:6) else{continue}
            slot.attachment=nil
            slot.stopCable()
            drop(slot,slot.cable)
            if !slot.trusted {discard(slot)}
        }
        refreshTransports()
    }
    private func discard(_ slot:Slot) {
        if mirrorReadyID==slot.record.id {clearMirror()}
        slots[slot.record.id]=nil
        if let source=mobileRoutes[slot.platform] {drop(slot,source)}
        slot.stop()
        store.records.removeAll{$0.id==slot.record.id}
        store.cleanup.insert(slot.record.credential)
        saveTrust()
        refreshTransports()
        cleanupCredentials()
        syncAccess()
    }
    fileprivate func forgetController(_ record:TrustedController){
        guard let slot=slots[record.id],slot.record==record else{return}
        // The accessory may have changed USB identity since the previous poll.
        // Invalidate any in-flight discovery result before dropping the owner.
        scanID=UUID();discoveryInProgress=false
        gate.remove(slot.attachment)
        gate.remove(ControllerUSBRegistry.currentAttachment(record))
        discard(slot)
    }
    private var contactSnapshotSources=Set<HostInputSource>()
    private var contactSnapshotOwner:HostInputSource?
    // Post literal Unicode, without the clipboard, simulated shortcuts or Return.
    private func insertDictation(_ text:String) {
        guard let pid=NSWorkspace.shared.frontmostApplication?.processIdentifier else{return}
        for scalar in text.unicodeScalars {
            let units=Array(String(scalar).utf16)
            for down in [true,false] {
                guard let event=CGEvent(keyboardEventSource:nil,virtualKey:0,keyDown:down) else{return}
                event.flags=[]
                event.keyboardSetUnicodeString(stringLength:units.count,unicodeString:units)
                event.postToPid(pid)
            }
        }
    }
    private var dictations=[HostInputSource:DictationWire.Decoder]()
    private func lost(_ source:HostInputSource){
        dictations[source]=nil
        contactSnapshotSources.remove(source)
        if contactSnapshotOwner==source {contactSnapshotOwner=nil;feedback.clearContacts()}
        clickTraceContacts.removeValue(forKey:source);freshness.removeValue(forKey:source);inputWitness.remove(source);resetKeyboard(source)
        if arbiter.lost(source){pointer.stop();feedback.reset()}
    }

    private var timer: Timer?
    private var radioRoute:String?
    private var radio:PadWireless?
    private var running=false
    func start() {
        guard !running else{return}
        running=true
        loadControllerTrust()
        flashConnectionCaption(for:.searching)
        radio=PadWireless(host:true,onState:{[weak self] route in
            guard let self,self.running else{return}
            self.radioRoute=route
            if route==nil,let owner=self.owners[.apple],let slot=self.slots[owner] {
                self.drop(slot,.appleWireless)
            }
        },onFrame:{[weak self] frame in
            guard let self,let id=self.radio?.activeID,
                  let slot=self.slots.values.first(where:{$0.trusted && $0.apple?.id==id}) else{return}
            self.receive(frame,slot:slot,source:.appleWireless)
        })
        refreshControllers()
        refreshTransports()
        let refresh=Timer(timeInterval:0.4,repeats:true){[weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        timer=refresh
        RunLoop.main.add(refresh,forMode:.common)
    }
    private func startApple(_ slot:Slot,_ record:PadPairRecord){
        let direct=DirectUSB()
        slot.direct=direct
        do {
            try direct.start(record,udid:slot.record.serial) { [weak self,weak slot,weak direct] tag,data in
                guard let self,let slot,let direct,slot.direct===direct,self.running else{return}
                switch tag {
                case 0:self.drop(slot,.appleCable)
                case 1:break // socket open is not a completed USB exchange
                case 2:self.receive(data,slot:slot,source:.appleCable)
                default:
                    slot.direct=nil
                    self.drop(slot,.appleCable)
                }
            }
        } catch {slot.direct=nil;log.error("USB_HELPER_START_FAILED")}
    }
    private func refreshTransports(){
        guard running else{return}
        let now=Date()
        #if !PAD_APPLE_COMPANION
        var keys=[ControllerPlatform:[Data]]()
        #endif
        for slot in slots.values {
            let record=slot.record
            if slot.platform == .apple {
                if slot.apple==nil,now>=slot.usbRetry {
                    slot.apple=PadTrust.host(account:record.credential.keychainAccount,create:slot.attachment != nil)
                    if slot.apple==nil {slot.usbRetry=now.addingTimeInterval(5)}
                }
                if slot.attachment != nil,slot.direct==nil,let pair=slot.apple,now>=slot.usbRetry {
                    slot.usbRetry=now.addingTimeInterval(2)
                    startApple(slot,pair)
                }
                continue
            }
            #if !PAD_APPLE_COMPANION
            if slot.identity==nil,now>=slot.wifiRetry {
                do {slot.identity=try AndroidWiFiIdentity.load(for:slot.platform,account:record.account)}
                catch {slot.wifiRetry=now.addingTimeInterval(6);log.error("MOBILE_IDENTITY_LOAD_FAILED")}
            }
            guard let identity=slot.identity else{continue}
            if slot.attachment != nil,slot.usb==nil,now>=slot.usbRetry {
                slot.usbRetry=now.addingTimeInterval(2)
                startCable(slot,serial:record.serial,identity:identity)
            }
            guard slot.trusted else{continue}
            // A wired device does not need another permission prompt or a
            // second listener until it actually switches away from the cable.
            if mobileRoutes[slot.platform]==slot.cable,owners[slot.platform]==record.id {
                slot.wireless?.stop();slot.wireless=nil;slot.wifiRetry = .distantPast
                continue
            }
            keys[slot.platform,default:[]].append(identity.token)
            if slot.wireless==nil,now>=slot.wifiRetry {
                slot.wifiRetry=now.addingTimeInterval(6)
                do {try startWiFi(slot)}
                catch {log.error("MOBILE_WIFI_START_FAILED")}
            }
            #endif
        }
        #if !PAD_APPLE_COMPANION
        mobileBLE.update(keys)
        #endif
        let records=remembered.compactMap{slots[$0.id]?.apple}
        radio?.setHostRecords(records)
        if !records.isEmpty,mobileRoutes[.apple] != .appleCable {radio?.start()}
    }
    private var clickTraceContacts:[HostInputSource:(peak:Int,start:TimeInterval)]=[:]
    private func accept(_ data:Data,from source:HostInputSource) {
        guard running else{return}
        if data.first==DictationWire.tag {
            guard ready,CGPreflightPostEventAccess(),heldKeys.ordered.isEmpty,
                  arbiter.dragOwner==nil else{dictations[source]=nil;return}
            freshness[source]=Date()
            if let text=dictations[source,default:.init()].take(data) {
                dictations[source]=nil
                insertDictation(text)
            }
            return
        }
        if data.first==TouchSnapshot.tag {
            guard ready,let points=TouchSnapshot.unpack(data) else{return}
            freshness[source]=Date()
            if ClickTrace.enabled {
                if !points.isEmpty {
                    let prior=clickTraceContacts[source]
                    clickTraceContacts[source]=(max(prior?.peak ?? 0,points.count),prior?.start ?? ProcessInfo.processInfo.systemUptime)
                } else if let attempt=clickTraceContacts.removeValue(forKey:source),attempt.peak==1 {
                    let elapsed=Int((ProcessInfo.processInfo.systemUptime-attempt.start)*1000)
                    ClickTrace.log.notice("single contact ended milliseconds=\(elapsed,privacy:.public)")
                }
            }
            contactSnapshotSources.insert(source)
            if !points.isEmpty {contactSnapshotOwner=source}
            if contactSnapshotOwner==source {feedback.contacts(points)}
            return
        }
        guard let (kind,x,y)=Wire.unpack(data) else{return}
        if kind==9 {return}
        if kind != 8 {dictations[source]=nil}
        freshness[source]=Date()
        if kind==7,keyboardSource==source {
            releaseKeyboardKeys()
        }
        if kind==21 || kind==22 || kind==24 || kind==25 {acceptKeyboard(kind,x,y,from:source);return}
        if ClickTrace.enabled && kind==5 {
            ClickTrace.log.notice("tap packet source=\(String(describing:source),privacy:.public) ready=\(self.ready,privacy:.public) access=\(CGPreflightPostEventAccess(),privacy:.public)")
        }
        if ready && CGPreflightPostEventAccess() {
            let decision=arbiter.decide(source:source,kind:kind)
            if ClickTrace.enabled && kind==5 && decision == .skip {
                ClickTrace.log.notice("tap skipped by input ownership")
            }
            if decision == .skip {return}
            if decision == .resetThenSend {pointer.stop();feedback.reset()}
            pointer.handle(data)
            if inputWitness.insert(source).inserted {
                log.notice("UNIFIED_INPUT source=\(String(describing:source), privacy:.public)")
            }
            if !contactSnapshotSources.contains(source) {feedback.receive(kind,x:x,y:y)}
        }
        else if ready {syncAccess()}
    }
    private func tick() {
        guard running else { return }
        mirrorTick()
        if Date()>=nextScan {refreshControllers()}
        if Date()>=nextCleanup && !store.cleanup.isEmpty {cleanupCredentials()}
        for source in freshness.filter({Date().timeIntervalSince($0.value)>1.5}).map({$0.key}) {
            if let platform=mobileRoutes.first(where:{$0.value==source})?.key {
                if platform == .android {clearMirror()}
                mobileRoutes[platform]=nil;owners[platform]=nil
            }
            lost(source)
        }
        refreshTransports()
        syncAccess()
        if permissionVisit.shouldReopen(
            settingsFrontmost:NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.apple.systempreferences",
            hasAccess:hasInputAccess,now:ProcessInfo.processInfo.systemUptime) {
            log.notice("PERMISSION_AUTO_REOPEN")
            reopenAfterPermissionVisit?()
        }
    }
    private func syncAccess() {
        let appleRoute=mobileRoutes[.apple].map{$0 == .appleCable ? "USB":(radioRoute ?? "Wi‑Fi")}
        let route=appleRoute ?? mobileRoutes.values.max(by:{$0.priority<$1.priority})?.mobileRoute
        let access=CGPreflightPostEventAccess()
        if hasInputAccess != access {hasInputAccess=access}
        if access && hasOpenedInputSettings {hasOpenedInputSettings=false}
        let allow=route != nil && access
        if !allow && ready {pointer.stop();feedback.reset();arbiter.reset();dictations.removeAll();resetKeyboard()}
        let nextVisual=MacPanelLink.status(route:route,ready:allow)
        var endpoints:[String]=[]
        if let appleRoute {
            endpoints.append(MacSectionMetrics.connectionLine(route:appleRoute,device:controllerDisplayName(.apple)))
        }
        for platform in [ControllerPlatform.android,.harmony] {
            guard let source=mobileRoutes[platform] else{continue}
            endpoints.append(MacSectionMetrics.connectionLine(route:source.mobileRoute,device:controllerDisplayName(platform)))
        }
        let caption=endpoints.isEmpty ? (remembered.isEmpty ? "请用数据线连接":"正在寻找设备") :
            endpoints.joined(separator:"\n") + (allow ? "":"\n需要辅助功能权限")
        let changed=connectionCaption != caption
        if changed {connectionCaption=caption}
        if visualLink != nextVisual || changed {
            if visualLink != nextVisual {visualLink=nextVisual}
            flashConnectionCaption(for:nextVisual)
        }
        if ready != allow {ready=allow;log.notice("USB_INPUT_READY: \(allow, privacy:.public)")}
        let message=caption.replacingOccurrences(of:"\n",with:" · ")
        if info != message {info=message}
    }
    private func flashConnectionCaption(for state:MacPanelLink) {
        captionTask?.cancel()
        let duration=state.captionDuration
        showConnectionCaption=duration != nil
        guard let duration else{return}
        captionTask=Task { @MainActor [weak self] in
            try? await Task.sleep(for:duration)
            guard !Task.isCancelled else{return}
            self?.showConnectionCaption=false
        }
    }
    fileprivate func openInputPermissionSettings() {
        guard !CGPreflightPostEventAccess() else{syncAccess();return}
        hasOpenedInputSettings=true
        permissionVisit.begin(now:ProcessInfo.processInfo.systemUptime)
        if !CGRequestPostEventAccess(),
           let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        syncAccess()
    }
    func stop() {
        captionTask?.cancel();captionTask=nil;showConnectionCaption=false
        permissionVisit=PermissionSettingsVisit()
        clearMirror()
        running=false;scanID=UUID();discoveryInProgress=false
        timer?.invalidate();timer=nil
        pointer.stop();feedback.reset();arbiter.reset();dictations.removeAll();freshness.removeAll();resetKeyboard()
        radio?.stop();radio=nil;radioRoute=nil
        #if !PAD_APPLE_COMPANION
        mobileBLE.update([:])
        #endif
        for slot in slots.values {slot.stop()}
        slots.removeAll();mobileRoutes.removeAll();owners.removeAll()
        cleanupCredentials()
        ready=false
    }
}
private extension MacModel {
    var controllerPanelHeight:CGFloat {
        MacSectionMetrics.controllerHeight(remembered.count,hasMessage:!deviceNotice.isEmpty)
    }
}

private struct ControllerManager:View {
    @ObservedObject var model:MacModel
    let availableWidth:CGFloat
    private static let downloadPage=URL(string:"https://github.com/qu-bl/mac-trackpad#直接安装")!
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            ScrollView {
                VStack(spacing:3) {
                    ForEach(model.remembered) { record in
                        row(record.name,subtitle:"…"+String(record.serial.suffix(5))) {
                            if record.platform == .android {
                                let active = model.mirroringID==record.id
                                let starting = model.mirrorStartingID==record.id
                                Button(starting ? "取消启动" : (active ? "停止镜像":"开启镜像")) {model.toggleMirror(record)}
                                    .buttonStyle(.borderless)
                                    .disabled(!active && model.mirrorReadyID != record.id)
                                    .foregroundStyle(active ? Color.red : MacPanelText.link)
                                    .fixedSize()
                                    .help(active ? "在安卓系统文件管理器里长按文件，拖到 Mac 桌面即可复制。" : "安卓需允许此电脑调试。关闭窗口或划掉手机端应用即可停止。")
                            }
                            Button("移除",role:.destructive){model.forgetController(record)}
                                .buttonStyle(.borderless)
                        }
                    }
                    if model.remembered.isEmpty {
                        Text("插入数据线，自动连接").font(.caption).foregroundStyle(MacPanelText.secondary)
                            .frame(maxWidth:.infinity,alignment:.leading).frame(height:27)
                    }
                }
            }
            .frame(maxWidth:.infinity)
            .frame(height:MacSectionMetrics.controllerRowsHeight(model.remembered.count))
            if !model.deviceNotice.isEmpty {
                Text(model.deviceNotice).font(.caption2).foregroundStyle(MacPanelText.secondary)
                    .lineLimit(2).frame(height:23,alignment:.topLeading)
            }
            HStack(spacing:3) {
                Spacer(minLength:0)
                if model.remembered.isEmpty {
                    Text("手机或平板还没有安装？").foregroundStyle(MacPanelText.secondary)
                }
                Link("前往下载",destination:Self.downloadPage)
                    .foregroundStyle(MacPanelText.link)
                    .help("手机或平板还没有安装？打开下载与安装说明")
            }
            .font(.system(size:11))
            .frame(height:16,alignment:.leading)
        }
        .padding(.horizontal,13).padding(.vertical,8)
        .frame(width:availableWidth,alignment:.topLeading)
    }
    private func row<Action:View>(_ title:String,subtitle:String,@ViewBuilder action:()->Action)->some View{
        HStack(spacing:7) {
            Text(title).font(.system(size:12)).foregroundStyle(MacPanelText.primary).lineLimit(2).layoutPriority(1)
            Text(subtitle).font(.caption).foregroundStyle(MacPanelText.secondary)
            Spacer(minLength:5)
            action().font(.system(size:11))
        }
        .frame(maxWidth:.infinity,minHeight:27,maxHeight:27,alignment:.leading)
    }
}
@MainActor final class TouchAppDelegate:NSObject,NSApplicationDelegate {
    private let model=MacModel.shared
    private let log=Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"USB")
    private var item:NSStatusItem?
    private var relaunchingForPermission=false
    private var subscription:AnyCancellable?
    private var glassPanel:MacGlassPanel?
    private let presentation=GlassPanelPresentation()
    private var panelTransition:Task<Void,Never>?
    private var sectionTransition:Task<Void,Never>?
    private var sectionDestination:CGRect?
    private var panelWantsVisible=false
    private var panelOpenedAt:TimeInterval=0
    private var panelBackdrop:NSVisualEffectView?
    private var compactPanelFrame=CGRect.zero
    private var statusShowsChevron=false
    private var menuContent:MenuStatusContent?
    private var transferMessage:String?
    private var renderedGlyph=MenuPanelFlight.Glyph.resting(false)
    private var panelExpandedSize:NSSize {
        NSSize(width:MacSectionMetrics.width(model.keyboardVisible ? 1:0),
               height:MacSectionMetrics.height(model.keyboardVisible,model.showControllerList))
    }
    private var localPanelMonitor:Any?
    private var globalPanelMonitor:Any?
    private var spaceObservation:NSObjectProtocol?
    func applicationDidFinishLaunching(_ note:Notification) {
        model.reopenAfterPermissionVisit = {[weak self] in self?.reopenAfterPermission()}
        spaceObservation=NSWorkspace.shared.notificationCenter.addObserver(
            forName:NSWorkspace.activeSpaceDidChangeNotification,object:nil,queue:.main
        ){_ in Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"Gestures").notice("SPACE_CHANGED")}
        NSApplication.shared.setActivationPolicy(.accessory)
        let status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item=status
        if let button=status.button {
            button.title=""
            button.image=nil
            button.isBordered=false
            let content=MenuStatusContent(frame:button.bounds)
            content.glyph.image=Self.trackpadIcon
            button.addSubview(content)
            menuContent=content
            applyMenuGlyph(.resting(false))
            button.target=self
            button.action=#selector(togglePanel)
            button.sendAction(on:[.leftMouseDown])
        }
        // Transfer ticks only update the status item, never the SwiftUI panel.
        model.mirrorTransferStatus = { [weak self] message in
            guard let self,let item=self.item,self.transferMessage != message else{return}
            self.transferMessage=message
            self.menuContent?.show(message,in:item)
            self.refreshStatusLabel()
        }
        subscription=model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
        if status.button != nil {log.notice("MENU_BAR_ITEM_CREATED")}
        model.start()
        #if DEBUG
        let presentManager=ProcessInfo.processInfo.arguments.contains("--show-controller-manager")
        if ProcessInfo.processInfo.arguments.contains("--connection-check") {
            let status="TouchMac inputAccess=\(model.hasInputAccess) registered=\(model.remembered.map{ $0.platform.rawValue }.joined(separator:","))\n"
            try? FileHandle.standardOutput.write(contentsOf:Data(status.utf8))
        }
        if presentManager {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45){[weak self] in
                guard let self else{return}
                self.model.showControllerList=true;self.togglePanel();self.model.refreshControllers()
            }
        }
        #endif
        if ProcessInfo.processInfo.arguments.contains("--show-status-panel") {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.45) { [weak self] in self?.togglePanel() }
        }
    }
    // Double-clicking an already running menu-bar app should reveal the
    // connected-device controls. Mirroring still requires an explicit click.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let mirror = model.mirrorWindow {
            mirror.bringForward()
        } else if !panelWantsVisible {
            model.showControllerList = true
            togglePanel()
            model.refreshControllers()
        }
        return false
    }
    private func makeGlassPanel()->MacGlassPanel {
        let size=panelExpandedSize
        let panel=MacGlassPanel(contentRect:NSRect(origin:.zero,size:size),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isMovable=false
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow=false
        panel.level = .statusBar
        panel.collectionBehavior=[.moveToActiveSpace,.fullScreenAuxiliary]
        panel.hidesOnDeactivate=false
        panel.isReleasedWhenClosed=false
        panel.title="极简触控板"
        let container=MacPanelClipView(frame:NSRect(origin:.zero,size:size))
        container.artworkSize=size
        let effect=NSVisualEffectView(frame:container.bounds)
        effect.autoresizingMask=[.width,.height]
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        // A mask clips the native material; it does not draw a stroke or shadow.
        let mask=NSImage(size:NSSize(width:32,height:32),flipped:false) {rect in
            NSColor.white.setFill()
            NSBezierPath(roundedRect:rect,xRadius:15,yRadius:15).fill()
            return true
        }
        mask.capInsets=NSEdgeInsets(top:15,left:15,bottom:15,right:15)
        mask.resizingMode = .stretch
        effect.maskImage=mask
        container.wantsLayer=true
        container.layer?.cornerRadius=15
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds=true
        container.addSubview(effect)
        panelBackdrop=effect
        let root=NSViewController()
        root.view=container
        let hosting=NSHostingController(rootView:MacTrackpadPanel(
            model:model,presentation:presentation,
            quit:{[weak self] in self?.quitApp()},
            manage:{[weak self] in self?.showControllerManager()},
            relaunchAfterPermission:{[weak self] in self?.reopenAfterPermission()}))
        if #available(macOS 14.0,*) {hosting.safeAreaRegions=[]}
        root.addChild(hosting)
        if #available(macOS 13.0,*) {hosting.sizingOptions=[]}
        // A fixed-size canvas can be clipped by a genuinely tiny window.
        // Do not add constraints that can turn its ideal size into a window minimum.
        hosting.view.translatesAutoresizingMaskIntoConstraints=true
        hosting.view.autoresizingMask=[]
        container.addSubview(hosting.view)
        container.artwork=hosting.view
        container.placeArtwork()
        panel.contentViewController=root
        panel.contentMinSize = .zero
        return panel
    }
    private func applyMenuGlyph(_ pose:MenuPanelFlight.Glyph) {
        guard let content=menuContent else{return}
        let glyph=content.glyph
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if renderedGlyph.chevron != pose.chevron {
            glyph.alphaValue=0
            glyph.image=pose.chevron ? Self.chevronIcon:Self.trackpadIcon
        }
        content.positionGlyph(pose.y)
        glyph.alphaValue=pose.opacity
        renderedGlyph=pose
        CATransaction.commit()
    }

    @objc private func togglePanel() {
        if panelWantsVisible {
            log.notice("STATUS_ICON_CLOSE_REQUESTED")
            closePanel()
            return
        }
        log.notice("STATUS_ICON_OPEN_REQUESTED")
        guard let button=item?.button,let host=button.window else{return}
        panelTransition?.cancel()
        sectionTransition?.cancel();sectionTransition=nil;sectionDestination=nil
        presentation.keyboardAmount=model.keyboardVisible ? 1:0
        presentation.keyboardMotion=presentation.keyboardAmount
        presentation.trackpadCompression=presentation.keyboardAmount
        let panel=glassPanel ?? makeGlassPanel()
        glassPanel=panel
        let anchor=host.convertToScreen(button.convert(menuContent?.glyphSlot ?? button.bounds,to:nil))
        let limits=(host.screen ?? NSScreen.main)?.visibleFrame ?? anchor.insetBy(dx:-300,dy:-220)
        let top=anchor.minY-8
        let extra=MacSectionMetrics.listHeight(model.showControllerList,top:top,screenBottom:limits.minY+6,preferred:model.controllerPanelHeight)
        presentation.visibleListHeight=extra
        let size=NSSize(width:panelExpandedSize.width,height:MacSectionMetrics.board+extra)
        if let canvas=panel.contentView as? MacPanelClipView {canvas.artworkSize=size;canvas.placeArtwork()}
        let compactX=min(max(anchor.midX-MacSectionMetrics.compactWidth/2,limits.minX+6),
                         limits.maxX-MacSectionMetrics.compactWidth-6)
        let x=min(max(compactX,limits.minX+6),limits.maxX-size.width-6)
        let y=max(limits.minY+6,anchor.minY-size.height-8)
        let expanded=CGRect(origin:NSPoint(x:x,y:y),size:size)
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let fresh = !panel.isVisible
        let useHandoff=fresh && !reduce
        compactPanelFrame=CGRect(x:anchor.midX-34,y:expanded.maxY-46,width:68,height:46)
        if fresh {
            presentation.keyboardShowcase=reduce ? 1:0
            panel.setFrame(reduce ? expanded:compactPanelFrame,display:false)
            panel.alphaValue=reduce ? 0:0.88
            panelBackdrop?.alphaValue=reduce ? 0:0.26
            presentation.modelOpacity=0
        }
        presentation.indicatorVisible=false
        setStatusChevron(true)
        panel.makeKeyAndOrderFront(nil)
        guard panel.isVisible else{setStatusChevron(false);applyMenuGlyph(.resting(false));return}
        panelWantsVisible=true
        panelOpenedAt=NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime
        model.feedback.isVisible=true
        beginPanelMonitoring()
        panelTransition=Task { @MainActor [weak self] in
            guard !Task.isCancelled,let self,self.panelWantsVisible else{return}
            if !useHandoff {self.presentation.expanded=true}
            await self.flyPanel(panel,opacity:1,targetFrame:reduce ? nil:expanded,
                                duration:reduce ? 0.12:(useHandoff ? 0.59:0.48),
                                opening:true,handoff:useHandoff)
            guard !Task.isCancelled,self.panelWantsVisible else{return}
            self.applyMenuGlyph(.resting(true))
            self.presentation.indicatorVisible=true
            self.resizeSectionsIfNeeded()
            self.log.notice("STATUS_PANEL_OPENED")
        }
    }

    private func flyPanel(_ panel:MacGlassPanel,opacity:CGFloat,targetFrame:CGRect?,duration:TimeInterval,
                          opening:Bool,handoff:Bool) async {
        let alpha=panel.alphaValue
        let initialFrame=panel.frame
        let openingWidth=Int(initialFrame.width.rounded()),openingHeight=Int(initialFrame.height.rounded())
        let backdropAlpha=panelBackdrop?.alphaValue ?? 0
        let boardAlpha=presentation.modelOpacity
        let initialGlyph=renderedGlyph
        let initialShowcase=presentation.keyboardShowcase
        let reduceMotion=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let start=ProcessInfo.processInfo.systemUptime
        while !Task.isCancelled {
            let elapsed=ProcessInfo.processInfo.systemUptime-start
            let progress=min(1,elapsed/duration)
            let t=CGFloat(progress)
            if handoff && opening && t>=0.17 && !presentation.expanded {presentation.expanded=true}
            let pose:CGFloat
            if reduceMotion {
                pose=1
            } else if opening {
                let delay=handoff ? duration*0.17:0
                let progress=CGFloat((elapsed-delay)/TrackpadGeometry.showcaseOpenDuration)
                pose=initialShowcase+(1-initialShowcase)*TrackpadGeometry.openSpring(progress)
            } else {
                let progress=CGFloat(elapsed/TrackpadGeometry.showcaseCloseDuration)
                pose=initialShowcase*(1-MenuPanelFlight.phase(progress,from:0,to:1))
            }
            let showcase=t>=1 && !reduceMotion ? (opening ? 1:0) : pose
            if presentation.keyboardShowcase != showcase {presentation.keyboardShowcase=showcase}
            // The borderless frosted window and the board animate on independent beats.
            if let targetFrame {
                let frame=MenuPanelFlight.windowFrame(from:initialFrame,to:targetFrame,t:t,opening:opening)
                if panel.frame != frame {panel.setFrame(frame,display:true)}
            }
            let frameFade=MenuPanelFlight.shellFade(t,opening:opening)
            let contentFade=opening ? MenuPanelFlight.phase(t,from:0,to:0.19)
                                   : MenuPanelFlight.phase(t,from:0.86,to:1)
            panelBackdrop?.alphaValue=backdropAlpha+(opacity-backdropAlpha)*frameFade
            panel.alphaValue=alpha+(opacity-alpha)*contentFade
            let boardOpacity=boardAlpha+(opacity-boardAlpha)*MenuPanelFlight.boardFade(t,opening:opening)
            if presentation.modelOpacity != boardOpacity {presentation.modelOpacity=boardOpacity}
            applyMenuGlyph(MenuPanelFlight.glyph(from:initialGlyph,opening:opening,t:t,reduceMotion:reduceMotion))
            if progress>=1 {
                let final=panel.frame
                let width=Int(final.width.rounded()),height=Int(final.height.rounded())
                log.notice("STATUS_SHELL_SIZES opening=\(opening, privacy:.public) from=\(openingWidth, privacy:.public)x\(openingHeight, privacy:.public) to=\(width, privacy:.public)x\(height, privacy:.public)")
                return
            }
            try? await Task.sleep(for:.milliseconds(14))
        }
    }

    private func closePanel(immediately:Bool=false) {
        guard immediately || panelWantsVisible else{return}
        panelWantsVisible=false
        sectionTransition?.cancel();sectionTransition=nil;sectionDestination=nil
        panelTransition?.cancel()
        panelTransition=nil
        let wasExpanded=presentation.expanded
        let hadIndicator=presentation.indicatorVisible
        presentation.indicatorVisible=false
        if let localPanelMonitor {NSEvent.removeMonitor(localPanelMonitor);self.localPanelMonitor=nil}
        if let globalPanelMonitor {NSEvent.removeMonitor(globalPanelMonitor);self.globalPanelMonitor=nil}
        model.feedback.isVisible=false
        model.feedback.reset()
        if immediately {presentation.expanded=false;setStatusChevron(false);applyMenuGlyph(.resting(false));glassPanel?.orderOut(nil);return}
        guard let panel=glassPanel else{setStatusChevron(false);applyMenuGlyph(.resting(false));return}
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let useHandoff=wasExpanded && !reduce && panel.alphaValue>0.25
        panelTransition=Task { @MainActor [weak self] in
            guard !Task.isCancelled,let self,!self.panelWantsVisible else{return}
            if hadIndicator {
                try? await Task.sleep(for:.milliseconds(MenuPanelFlight.leadOutMilliseconds))
                guard !Task.isCancelled,!self.panelWantsVisible else{return}
            }
            self.presentation.expanded=false
            await self.flyPanel(panel,opacity:0,targetFrame:reduce ? nil:self.compactPanelFrame,
                                duration:reduce ? 0.12:(useHandoff ? 0.38:0.23),
                                opening:false,handoff:useHandoff)
            guard !Task.isCancelled,!self.panelWantsVisible else{return}
            self.setStatusChevron(false)
            self.applyMenuGlyph(.resting(false))
            panel.orderOut(nil)
            self.log.notice("STATUS_PANEL_CLOSED")
        }
    }

    private func dismissForOutsideClick(at point:CGPoint,timestamp:TimeInterval) {
        guard panelWantsVisible,let panel=glassPanel,let button=item?.button,let host=button.window,
              timestamp>=panelOpenedAt else{return}
        let anchor=host.convertToScreen(button.convert(button.bounds,to:nil))
        if MenuPanelDismissal.isOutside(point,status:anchor,panel:panel.frame) {
            closePanel()
        }
    }
    private func beginPanelMonitoring() {
        guard localPanelMonitor == nil,globalPanelMonitor == nil else{return}
        localPanelMonitor=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.keyDown]){[weak self] event in
            let keyDown=event.type == .keyDown
            let escape=keyDown && event.keyCode==53
            let stamp=event.timestamp
            let point=NSEvent.mouseLocation
            let handled=MainActor.assumeIsolated {
                guard let self else{return false}
                if escape {self.closePanel();return true}
                if !keyDown {self.dismissForOutsideClick(at:point,timestamp:stamp)}
                return false
            }
            return handled ? nil:event
        }
        globalPanelMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]){[weak self] event in
            let point=NSEvent.mouseLocation
            let stamp=event.timestamp
            Task { @MainActor in self?.dismissForOutsideClick(at:point,timestamp:stamp) }
        }
    }
    private func setStatusChevron(_ shown:Bool) {
        guard statusShowsChevron != shown else{return}
        statusShowsChevron=shown
        refresh()
    }
    private func refresh() {
        resizeSectionsIfNeeded()
        refreshStatusLabel()
    }
    private func refreshStatusLabel() {
        let message=transferMessage ?? model.info
        item?.button?.toolTip=(statusShowsChevron ? "收起极简触控板":"极简触控板")+" · "+message
        let label=statusShowsChevron ? "收起极简触控板":"展开极简触控板"
        item?.button?.setAccessibilityLabel(statusShowsChevron && transferMessage == nil ? label:label+"："+message)
    }
    private static let chevronIcon:NSImage = {
        let image=NSImage(size:NSSize(width:19,height:15),flipped:false){_ in
            NSColor.black.setStroke()
            let path=NSBezierPath()
            path.move(to:NSPoint(x:5.2,y:9.4))
            path.line(to:NSPoint(x:9.5,y:5.4))
            path.line(to:NSPoint(x:13.8,y:9.4))
            path.lineWidth=1.65
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
            return true
        }
        image.isTemplate=true
        return image
    }()
    private static let trackpadIcon:NSImage = drawTouchGestureIcon()
    private static func drawTouchGestureIcon()->NSImage {
        let hand=NSImage(systemSymbolName:"hand.point.up.left.fill",accessibilityDescription:nil)
            ?? NSImage(systemSymbolName:"hand.point.up.fill",accessibilityDescription:nil)
        let image=NSImage(size:NSSize(width:19,height:15),flipped:false) {_ in
            // An open outline gives the fingertip and wrist their own negative space.
            // No fill or bloom in the menu bar; connection glow lives on the 3D pad.
            NSColor.black.setStroke()
            let pad=NSBezierPath()
            pad.move(to:NSPoint(x:9.0,y:3.00))
            pad.line(to:NSPoint(x:4.20,y:3.00))
            pad.curve(to:NSPoint(x:2.05,y:5.15),controlPoint1:NSPoint(x:2.98,y:3.00),controlPoint2:NSPoint(x:2.05,y:3.93))
            pad.line(to:NSPoint(x:2.05,y:11.08))
            pad.curve(to:NSPoint(x:4.20,y:13.23),controlPoint1:NSPoint(x:2.05,y:12.30),controlPoint2:NSPoint(x:2.98,y:13.23))
            pad.line(to:NSPoint(x:14.77,y:13.23))
            pad.curve(to:NSPoint(x:16.92,y:11.08),controlPoint1:NSPoint(x:15.99,y:13.23),controlPoint2:NSPoint(x:16.92,y:12.30))
            pad.line(to:NSPoint(x:16.92,y:9.08))
            pad.lineWidth=1.27
            pad.lineCapStyle = .round
            pad.lineJoinStyle = .round
            pad.stroke()

            if let hand {
                let fit=CGRect(x:9.45,y:0.48,width:9.35,height:9.78)
                let ratio=hand.size.width/max(1,hand.size.height)
                let w=min(fit.width,fit.height*ratio)
                let h=w/max(0.01,ratio)
                let position=CGRect(x:fit.midX-w/2,y:fit.midY-h/2,width:w,height:h)
                hand.draw(in:position,from:.zero,operation:.sourceOver,fraction:1)
            } else {
                let handLine=NSBezierPath()
                handLine.move(to:NSPoint(x:16.6,y:2.3))
                handLine.line(to:NSPoint(x:11.7,y:7.7))
                handLine.move(to:NSPoint(x:14.0,y:5.2))
                handLine.line(to:NSPoint(x:17.0,y:5.1))
                handLine.lineWidth=1.6
                handLine.lineCapStyle = .round
                handLine.stroke()
            }
            return true
        }
        image.isTemplate=true
        return image
    }
    private func reopenAfterPermission() {
        guard !relaunchingForPermission,!model.hasInputAccess,model.hasOpenedInputSettings else{return}
        relaunchingForPermission=true
        let options=NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance=true
        options.addsToRecentItems=false
        options.arguments=["--show-status-panel"]
        model.stop()
        NSWorkspace.shared.openApplication(at:Bundle.main.bundleURL,configuration:options) { [weak self] app,error in
            let opened=app != nil && error == nil
            Task { @MainActor in
                guard let self else{return}
                if opened {self.quitApp()}
                else {
                    self.relaunchingForPermission=false
                    self.model.start()
                    self.log.error("PERMISSION_RELAUNCH_FAILED")
                }
            }
        }
    }
    private func showControllerManager() {
        guard panelWantsVisible,presentation.indicatorVisible,
              glassPanel?.contentView is MacPanelClipView else{return}
        model.showControllerList.toggle()
        if model.showControllerList{model.refreshControllers()}
        resizeSectionsIfNeeded()
    }
    private func resizeSectionsIfNeeded() {
        guard panelWantsVisible,presentation.indicatorVisible,
              let panel=glassPanel,let canvas=panel.contentView as? MacPanelClipView,
              let button=item?.button,let host=button.window else{return}
        let size=panelExpandedSize
        let anchor=host.convertToScreen(button.convert(menuContent?.glyphSlot ?? button.bounds,to:nil))
        let limits=(host.screen ?? NSScreen.main)?.visibleFrame ?? anchor.insetBy(dx:-300,dy:-220)
        let compactX=min(max(anchor.midX-MacSectionMetrics.compactWidth/2,limits.minX+6),
                         limits.maxX-MacSectionMetrics.compactWidth-6)
        let x=min(max(compactX,limits.minX+6),limits.maxX-size.width-6)
        // Reserve height downward; a cramped display clips the list, not the header.
        let top=panel.frame.maxY
        let listHeight=MacSectionMetrics.listHeight(model.showControllerList,top:top,screenBottom:limits.minY+6,preferred:model.controllerPanelHeight)
        let frame=MacSectionMetrics.frameBelow(top:top,x:x,width:size.width,extra:listHeight)
        guard sectionDestination != frame else{return}
        let amount:CGFloat=model.keyboardVisible ? 1:0
        guard panel.frame != frame || presentation.keyboardAmount != amount || presentation.keyboardMotion != amount || presentation.trackpadCompression != amount else{return}
        sectionTransition?.cancel()
        sectionDestination=frame
        let previous=panel.frame
        let initialAmount=presentation.keyboardAmount
        let initialListHeight=presentation.visibleListHeight
        let listMoving=initialListHeight != listHeight
        let initialMotion=presentation.keyboardMotion
        let initialCompression=presentation.trackpadCompression
        let keyboardMoving=initialAmount != amount || initialMotion != amount || initialCompression != amount
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration:Double=keyboardMoving ? (amount==1 ? 0.47:0.40):0.19
        if keyboardMoving {
            log.notice("REMOTE_KEYBOARD_SOFT_SPRING opening=\(amount==1,privacy:.public)")
        }
        sectionTransition=Task { @MainActor [weak self] in
            guard let self else{return}
            let start=ProcessInfo.processInfo.systemUptime
            while !Task.isCancelled && self.panelWantsVisible {
                let t=reduce ? 1:min(1,CGFloat((ProcessInfo.processInfo.systemUptime-start)/duration))
                let u=MenuPanelFlight.sectionProgress(t)
                func between(_ a:CGFloat,_ b:CGFloat)->CGFloat {a+(b-a)*u}
                let current=CGRect(x:between(previous.minX,frame.minX),y:between(previous.minY,frame.minY),
                                   width:between(previous.width,frame.width),height:between(previous.height,frame.height))
                self.presentation.visibleListHeight=between(initialListHeight,listHeight)
                self.presentation.keyboardAmount=between(initialAmount,amount)
                self.presentation.keyboardMotion=MacSectionMetrics.keyboardTravel(from:initialMotion,to:amount,at:t)
                self.presentation.trackpadCompression=MacSectionMetrics.trackpadTravel(from:initialCompression,to:amount,at:t)
                canvas.artworkSize=current.size
                panel.setFrame(current,display:true)
                canvas.placeArtwork()
                if t>=1 {
                    self.sectionDestination=nil
                    if listMoving {
                        let delta=Int((panel.frame.maxY-previous.maxY).rounded())
                        self.log.notice("DEVICE_LIST_RESIZED height=\(Int(panel.frame.height.rounded()),privacy:.public) top_delta=\(delta,privacy:.public)")
                    }
                    return
                }
                try? await Task.sleep(for:.milliseconds(13))
            }
        }
    }

    @objc private func quitApp() { NSApplication.shared.terminate(nil) }
    func applicationWillTerminate(_ note:Notification) {
        if let spaceObservation {NSWorkspace.shared.notificationCenter.removeObserver(spaceObservation)}
        closePanel(immediately:true)
        model.stop()
        if let item {NSStatusBar.system.removeStatusItem(item)}
    }
}
@main enum MinimalTouchHost {
    @MainActor static func main() {
        let app=NSApplication.shared
        let delegate=TouchAppDelegate()
        app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }
}

