import Combine
import SwiftUI
import AppKit
import CoreGraphics
import OSLog

@MainActor final class Pointer {
    var down = false
    var remainder = CGPoint.zero
    func stop() {
        if down { mouse(.leftMouseUp, current) }
        down = false; remainder = .zero
    }
    var current: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    func mouse(_ t: CGEventType, _ p: CGPoint, _ count: Int64 = 1) {
        let button: CGMouseButton = (t == .rightMouseDown || t == .rightMouseUp) ? .right : .left
        guard let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: button) else { return }
        if t != .mouseMoved && t != .leftMouseDragged { e.setIntegerValueField(.mouseEventClickState, value: count) }
        e.post(tap: .cghidEventTap)
    }
    var lastClick: (TimeInterval, CGPoint, Int64)?
    func handle(_ data: Data) {
        guard let (k,x,y) = Wire.unpack(data) else { return }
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
            guard !down else { return }
            let now=ProcessInfo.processInfo.systemUptime
            let c: Int64
            if let last=lastClick, now-last.0 <= NSEvent.doubleClickInterval, hypot(p.x-last.1.x,p.y-last.1.y)<5 {
                c=last.2+1
            } else { c=1 }
            lastClick=(now,p,c)
            mouse(.leftMouseDown,p,c); mouse(.leftMouseUp,p,c)
        case 6: if !down { lastClick=nil; mouse(.rightMouseDown,p); mouse(.rightMouseUp,p) }
        case 7: stop(); lastClick=nil
        default: break
        }
    }
}

@MainActor final class DirectUSB {
    let task = Process()
    let pipe = Pipe()
    var buffer = Data()
    var active = false
    var callback:((UInt8,Data)->Void)?
    func start(_ enrollment:PadPairRecord?, _ callback:@escaping (UInt8,Data)->Void) throws {
        guard let script=Bundle.main.url(forResource:"usb-local",withExtension:"py"),
              let udid=Bundle.main.object(forInfoDictionaryKey:"TouchPadTrustedUSBDevice") as? String,
              !udid.isEmpty else { throw CocoaError(.fileNoSuchFile) }
        self.callback=callback
        task.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        task.arguments=[script.path,"--direct","--udid",udid]
        let input=Pipe()
        if enrollment != nil {
            task.arguments?.append("--enroll");task.standardInput=input
        }
        task.standardOutput=pipe
        pipe.fileHandleForReading.readabilityHandler={ [weak self] h in
            let d=h.availableData
            Task { @MainActor [weak self] in self?.read(d) }
        }
        task.terminationHandler={ [weak self] _ in Task { @MainActor in
            guard let self,self.active else {return}
            self.active=false
            self.callback?(3,Data())
        }}
        try task.run()
        active=true
        if let enrollment {
            try input.fileHandleForWriting.write(contentsOf:enrollment.wired)
            try input.fileHandleForWriting.close()
        }
    }
    private func read(_ d:Data) {
        guard active,!d.isEmpty else {return}
        buffer.append(d)
        while buffer.count>=10 {
            let frame=buffer.prefix(10)
            if let tag=frame.first { callback?(tag, Data(frame.dropFirst())) }
            buffer.removeFirst(10)
        }
    }
    func stop() {
        active=false;callback=nil
        pipe.fileHandleForReading.readabilityHandler=nil
        if task.isRunning {task.terminate()}
    }
}

@MainActor final class MacModel: ObservableObject {
    static let shared = MacModel()
    private let log = Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"USB")
    @Published private(set) var info = "正在寻找 iPhone"
    @Published private(set) var ready = false
    private let pointer = Pointer()
    private var link: DirectUSB?
    private var timer: Timer?
    private var connected = false // wired only
    private var radioRoute:String?
    private var radio:PadWireless?
    private var hasEnrolledPhone=UserDefaults.standard.bool(forKey:"wiredPhoneEnrolled")
    private var lastPacket = Date.distantPast
    private var generation = UUID()
    private var running = false
    func start() {
        guard !running else { return }
        running=true
        radio=PadWireless(host:true,onState:{[weak self] route in
            guard let self,self.running,!self.connected else{return}
            self.pointer.stop()
            self.radioRoute=route
            if route != nil {self.lastPacket=Date()}
            self.syncAccess()
        },onFrame:{[weak self] frame in
            guard let self,self.running,!self.connected,self.radioRoute != nil else{return}
            self.accept(frame)
        })
        startRadioIfTrusted()
        log.notice("USB_AUTO_START")
        beginTransport()
        timer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true){[weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }
    private func beginTransport() {
        let token=UUID(); generation=token
        let l=DirectUSB(); link=l
        do {
            try l.start(PadTrust.host()) { [weak self] tag,data in
                guard let self,self.generation==token,self.running else {return}
                switch tag {
                case 0:
                    self.log.notice("USB_DISCONNECTED")
                    self.pointer.stop();self.connected=false;self.radioRoute=nil;self.startRadioIfTrusted();self.syncAccess()
                case 1:
                    self.log.notice("USB_CONNECTED")
                    self.pointer.stop();self.connected=true;self.radioRoute=nil;self.radio?.stop()
                    self.lastPacket=Date();self.syncAccess()
                case 2:
                    guard self.connected else{return}
                    self.accept(data)
                default:
                    self.connected=false; self.radioRoute=nil; self.ready=false
                    self.pointer.stop();self.link=nil;self.startRadioIfTrusted()
                    self.info="正在重启 USB 连接"
                }
            }
        } catch { log.error("USB_HELPER_START_FAILED: \(error.localizedDescription, privacy:.public)");link=nil; info="正在重试 USB 连接" }
    }
    private func startRadioIfTrusted(){
        if hasEnrolledPhone && !connected {radio?.start()}
    }
    private func accept(_ data:Data) {
        guard let (kind,_,_)=Wire.unpack(data) else{return}
        if kind==9 {
            guard connected else{return}
            if !hasEnrolledPhone {
                hasEnrolledPhone=true;UserDefaults.standard.set(true,forKey:"wiredPhoneEnrolled")
                log.notice("WIRED_ENROLLMENT_CONFIRMED")
            }
            return
        }
        lastPacket=Date()
        if ready && CGPreflightPostEventAccess() {pointer.handle(data)}
        else if ready {syncAccess()}
    }
    private func tick() {
        guard running else { return }
        if link == nil {beginTransport()}
        guard connected || radioRoute != nil else {return}
        if Date().timeIntervalSince(lastPacket)>1.5 {pointer.stop()}
        syncAccess()
    }
    private func syncAccess() {
        let route=connected ? "USB" : radioRoute
        let allow=route != nil && CGPreflightPostEventAccess()
        if !allow && ready {pointer.stop()}
        if ready != allow {ready=allow;log.notice("USB_INPUT_READY: \(allow, privacy:.public)")}
        let message=route.map {allow ? $0+" 已连接":$0+" 已连接 · 等待 macOS 输入授权"} ?? "正在寻找已登记的 iPhone"
        if info != message {info=message}
    }
    func stop() {
        running=false;generation=UUID();timer?.invalidate();timer=nil
        pointer.stop();link?.stop();link=nil;radio?.stop();radio=nil;radioRoute=nil;ready=false;connected=false
    }
}
@MainActor final class TouchAppDelegate:NSObject,NSApplicationDelegate {
    private let model=MacModel.shared
    private let log=Logger(subsystem:"io.bolin.minimaltrackpad.mac",category:"USB")
    private var item:NSStatusItem?
    private var subscription:AnyCancellable?
    private let current=NSMenuItem(title:"正在寻找 iPhone",action:nil,keyEquivalent:"")
    func applicationDidFinishLaunching(_ note:Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        let status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item=status
        let menu=NSMenu()
        menu.autoenablesItems=false
        let title=NSMenuItem(title:"极简触控板",action:nil,keyEquivalent:"")
        title.isEnabled=false;current.isEnabled=false
        menu.addItem(title);menu.addItem(current);menu.addItem(.separator())
        let quit=NSMenuItem(title:"退出极简触控板",action:#selector(quitApp),keyEquivalent:"q")
        quit.target=self
        menu.addItem(quit)
        status.menu=menu
        subscription=model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
        refresh()
        if status.button != nil {log.notice("MENU_BAR_ITEM_CREATED")}
        model.start()
    }
    private func refresh() {
        let message=model.info
        current.title=message
        let symbol:String
        if model.ready {symbol="trackpad.fill"}
        else if model.info.contains("授权") {symbol="exclamationmark.circle"}
        else {symbol="trackpad"}
        if let image=NSImage(systemSymbolName:symbol,accessibilityDescription:message) {
            image.isTemplate=true
            item?.button?.image=image
        } else {
            item?.button?.title="触控板"
        }
        item?.button?.toolTip="极简触控板 · "+message
        item?.button?.setAccessibilityLabel("极简触控板："+message)
    }
    @objc private func quitApp() { NSApplication.shared.terminate(nil) }
    func applicationWillTerminate(_ note:Notification) {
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

