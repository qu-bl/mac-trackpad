import SwiftUI
import StoreKit
import UIKit
import Combine
import WebKit

private func displayPairingID(_ id:Data)->String? {
    guard id.count==16 else{return nil}
    let bytes=Array(id)
    return stride(from:0,to:bytes.count,by:4).map { index in
        bytes[index..<(index+4)].map{String(format:"%02X",Int($0))}.joined()
    }.joined(separator:"  ")
}

@MainActor final class PhoneModel:ObservableObject {
    @Published private(set) var info="正在寻找 Mac"
    @Published private(set) var allowed=false
    @Published private(set) var wiredRegistered=false
    @Published private(set) var rememberedHostID:String?
    @Published private(set) var guideStatus="正在查找…"
    private var link:USBLink?
    private var radio:PadWireless?
    private var radioRoute:String?
    private var usbActive=false
    private var pendingEnrollmentAck=false
    private var hasTrustedMac=UserDefaults.standard.bool(forKey:"hasWiredMac")
    private func applyRadio(_ route:String?) {
        guard !usbActive else{return}
        radioRoute=route
        info=route.map{$0+" 已连接"} ?? "正在寻找已登记的 Mac"
        allowed=route != nil
    }
    private var generation=UUID()
    func start() {
        guard link == nil else {return}
        let token=UUID();generation=token
        let status:(String)->Void={ [weak self] s in DispatchQueue.main.async {
            guard let self,self.generation==token else {return}
            if s=="USB 已连接" {
                self.usbActive=true;self.radioRoute=nil;self.radio?.stop()
                self.info=s;self.allowed=true
                if self.pendingEnrollmentAck {
                    self.pendingEnrollmentAck=false
                    self.wiredRegistered=true
                    self.guideStatus="已连接并记住设备"
                    self.send("enrolled",0,0)
                } else if !self.wiredRegistered {
                    self.guideStatus="已连接，等待设备登记"
                }
            } else {
                self.guideStatus=s=="正在连接" ? "正在连接…" : "正在查找…"
                self.usbActive=false
                if self.hasTrustedMac {
                    self.radio?.start()
                    self.applyRadio(self.radioRoute)
                } else {
                    self.info="首次使用请插线";self.allowed=false
                }
            }
        }}
        let w=PadWireless(host:false,onState:{[weak self] n in self?.applyRadio(n)},onFrame:{_ in})
        radio=w
        let l=USBLink(host:false,status:status,receive:{_ in},enrolled:{[weak self] record in DispatchQueue.main.async {
            guard let self,self.generation==token else{return}
            if PadTrust.remember(record){
                self.rememberedHostID=displayPairingID(record.id)
                self.hasTrustedMac=true;self.pendingEnrollmentAck=true
                UserDefaults.standard.set(true,forKey:"hasWiredMac")
            }
        }})
        link=l;l.start()
    }
    func stop() {
        send("release",0,0);generation=UUID()
        allowed=false;link?.stop();link=nil;radio?.stop();radio=nil;radioRoute=nil;usbActive=false;pendingEnrollmentAck=false;info="正在寻找 Mac"
    }
    private func sendFrame(_ data:Data?) {
        guard allowed,let data else{return}
        if usbActive {link?.send(data)} else {radio?.sendFrame(data)}
    }
    func send(_ kind:String,_ x:Double,_ y:Double) {sendFrame(Wire.pack(kind,x,y))}
    private(set) var contactSequence=0
    private(set) var hasActiveContacts=false
    func sendContacts(_ points:[CGPoint]) {
        hasActiveContacts = !points.isEmpty
        if hasActiveContacts {contactSequence &+= 1}
        sendFrame(TouchSnapshot.pack(points))
    }
}
struct PadView:UIViewRepresentable {
    let enabled:Bool
    var transparent=false
    let send:(String,Double,Double)->Void
    var onKeyboardGesture:(()->Void)? = nil
    var onContacts:(([CGPoint])->Void)? = nil
    var contactBoundary:CGRect?=nil
    var contactCorner:CGFloat=0
    func makeUIView(context:Context)->TouchSurface {
        let input=TouchSurface(frame:.zero)
        input.onKeyboardGesture=onKeyboardGesture
        input.onContacts=onContacts
        if transparent {
            input.backgroundColor = .clear
            input.isOpaque=false
        }
        return input
    }
    func updateUIView(_ v:TouchSurface,context:Context) {
        v.onKeyboardGesture=onKeyboardGesture
        v.onContacts=onContacts
        if v.contactBoundary != contactBoundary {
            v.cancelInput(releaseRemote:false)
            v.contactBoundary=contactBoundary
        }
        v.contactCorner=contactCorner
        if !enabled && v.isUserInteractionEnabled {v.cancelInput()}
        v.isUserInteractionEnabled=enabled;v.send=send
    }
    static func dismantleUIView(_ v:TouchSurface,coordinator:()){v.cancelInput()}
}
private func guideTransition(reduceMotion:Bool)->AnyTransition {
    let fadeOut=reduceMotion ? 0.14:0.32
    let fadeIn=reduceMotion ? 0.22:0.46
    return .asymmetric(
        insertion:.opacity.animation(.easeInOut(duration:fadeIn).delay(fadeOut)),
        removal:.opacity.animation(.easeInOut(duration:fadeOut))
    )
}

private struct ConnectionGuideSequence {
    enum Step:Hashable {case searching, connecting, established, remembered, ready}
    var inlineStatus:String {
        switch step {
        case .searching,.ready: ""
        case .connecting: "正在连接电脑"
        case .established: "已建立连接"
        case .remembered: "已记住该设备"
        }
    }
    private(set) var step:Step = .searching
    private var minimumElapsed=false
    var dwellMilliseconds:Int {
        switch step {
        case .searching,.connecting:2400
        case .established:1500
        case .remembered:1600
        case .ready:2000
        }
    }
    mutating func update(linkBusy:Bool,registered:Bool,elapsed:Bool=false) {
        minimumElapsed=minimumElapsed || elapsed
        guard minimumElapsed else{return}
        let next:Step
        switch step {
        case .searching: next=linkBusy || registered ? .connecting:.searching
        case .connecting: next=registered ? .established:(linkBusy ? .connecting:.searching)
        case .established: next=registered ? .remembered:.searching
        case .remembered: next=registered ? .ready:.searching
        case .ready: return
        }
        if step != next {
            minimumElapsed=false
            step=next
        }
    }
}

private enum HeadingGlyphTiming {
    static let startDelay=0.34
    static let glyphFade=0.27
    static let lastGlyphDelay=0.46

    static func opacity(elapsed:Double,index:Int,count:Int)->Double {
        let lag=count>1 ? lastGlyphDelay*Double(index)/Double(count-1):0
        let t=min(1,max(0,(elapsed-lag)/glyphFade))
        return t*t*(3-2*t)
    }
}

@available(iOS 18.0,*)
private struct GuideGlyphRenderer:TextRenderer {
    let elapsed:Double
    func draw(layout:Text.Layout,in context:inout GraphicsContext) {
        if elapsed>=HeadingGlyphTiming.lastGlyphDelay+HeadingGlyphTiming.glyphFade {
            for line in layout {context.draw(line)}
            return
        }
        guard elapsed>0 else{return}
        let glyphs=layout.flatMap{line in line.flatMap{run in Array(run)}}
        for (i,glyph) in glyphs.enumerated(){
            let opacity=HeadingGlyphTiming.opacity(elapsed:elapsed,index:i,count:glyphs.count)
            guard opacity>0 else{continue}
            var layer=context
            layer.opacity*=opacity
            layer.draw(glyph)
        }
    }
}

struct GuideHeading:View {
    let text:LocalizedStringKey
    var isStrong=true
    var size:CGFloat=52
    var glyphByGlyph=false
    var glow:Double=1
    var weight:Font.Weight = .black
    @ScaledMetric(relativeTo:.largeTitle) private var defaultSize:CGFloat=52
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start:Date?
    @State private var finished=false
    private var heading:some View {
        Text(text)
            .font(.system(size:min(104,defaultSize*size/52),weight:weight))
            .foregroundStyle(.white.opacity(isStrong ? 1:0.68))
            .shadow(color:.white.opacity(glow*(isStrong ? 0.65:0.22)),radius:isStrong ? 11:5)
            .shadow(color:.white.opacity(isStrong ? glow*0.32:0),radius:24)
            .fixedSize(horizontal:false,vertical:true)
            .accessibilityAddTraits(.isHeader)
    }
    var body:some View {
        if #available(iOS 18.0,*),glyphByGlyph,!reduceMotion,!finished {
            TimelineView(.animation){clock in
                heading.textRenderer(GuideGlyphRenderer(elapsed:start.map{clock.date.timeIntervalSince($0)} ?? 0))
            }
            .task{
                let delay=HeadingGlyphTiming.startDelay
                start=Date().addingTimeInterval(delay)
                try? await Task.sleep(for:.seconds(delay+HeadingGlyphTiming.lastGlyphDelay+HeadingGlyphTiming.glyphFade+0.07))
                guard !Task.isCancelled else{return}
                finished=true
            }
        } else {
            heading
        }
    }
}

private struct ConnectionCableIllustration:View {
    var compact=false

    // One projection for the port, plug and cable: positive depth points out from the port.
    private func projected(_ u:CGFloat,_ v:CGFloat,_ depth:CGFloat)->CGPoint {
        CGPoint(x:124+u+0.18*v-0.66*depth,y:35-0.13*u+0.90*v+0.66*depth)
    }
    private func profile(_ depth:CGFloat,_ w:CGFloat,_ h:CGFloat,_ r:CGFloat)->[CGPoint] {
        let x=w/2-r, y=h/2-r
        let centers:[(CGFloat,CGFloat,Double)]=[(x,y,0),(-x,y,90),(-x,-y,180),(x,-y,270)]
        return centers.flatMap{cx,cy,angle in
            (0...5).map{i in
                let theta=(angle+Double(i)*18)*Double.pi/180
                return projected(cx+r*cos(theta),cy+r*sin(theta),depth)
            }
        }
    }
    private func closed(_ points:[CGPoint])->Path {
        var path=Path()
        guard let start=points.first else{return path}
        path.move(to:start)
        for p in points.dropFirst(){path.addLine(to:p)}
        path.closeSubpath()
        return path
    }
    private func hull(_ points:[CGPoint])->Path {
        let sorted=points.sorted{$0.x == $1.x ? $0.y < $1.y : $0.x < $1.x}
        func side(_ values:[CGPoint])->[CGPoint] {
            var result:[CGPoint]=[]
            for p in values {
                while result.count>1 {
                    let a=result[result.count-2],b=result[result.count-1]
                    if (b.x-a.x)*(p.y-a.y)-(b.y-a.y)*(p.x-a.x)>0{break}
                    result.removeLast()
                }
                result.append(p)
            }
            return result
        }
        return closed(Array(side(sorted).dropLast())+Array(side(Array(sorted.reversed())).dropLast()))
    }
    private func drawing(progress:Double)->some View {
        Canvas{ctx,size in
            let scale=min(size.width/214,size.height/116)
            var ink=ctx
            ink.translateBy(x:(size.width-214*scale)/2,y:(size.height-116*scale)/2)
            ink.scaleBy(x:scale,y:scale)
            let stroke=StrokeStyle(lineWidth:1.45,lineCap:.round,lineJoin:.round)
            func outline(_ path:Path,_ opacity:Double){
                ink.stroke(path,with:.color(.white.opacity(opacity)),style:stroke)
            }
            let front=profile(0,112,24,7)
            let back=profile(-24,112,24,7)
            let chassis=hull(front+back)
            ink.fill(chassis,with:.linearGradient(
                Gradient(colors:[Color(white:0.27),Color(white:0.12)]),
                startPoint:CGPoint(x:128,y:14),endPoint:CGPoint(x:128,y:54)))
            outline(chassis,0.42)
            let face=closed(front)
            ink.fill(face,with:.color(Color(white:0.14)))
            outline(face,0.46)

            let port=closed(profile(0.3,46,10,5))
            ink.fill(port,with:.color(.black))
            outline(port,0.72)
            let tongue=closed(profile(0.34,32,2.0,1))
            ink.fill(tongue,with:.color(.white.opacity(0.38)))

            let nose=CGFloat(31-51*progress)
            let shellFront=nose+20
            let shellBack=shellFront+23
            let exit=projected(0,0,shellBack)
            var wire=Path()
            wire.move(to:exit)
            wire.addCurve(to:CGPoint(x:28,y:112),
                          control1:projected(0,0,shellBack+15),control2:CGPoint(x:62,y:108))
            ink.stroke(wire,with:.color(.white.opacity(0.60)),style:StrokeStyle(lineWidth:2.0,lineCap:.round))

            // Clip away any metal that has passed the socket plane (depth zero).
            if shellFront>0.5 {
                let exposed=hull(profile(max(0.35,nose),41,7.5,3.75)+profile(shellFront,41,7.5,3.75))
                ink.fill(exposed,with:.linearGradient(
                    Gradient(colors:[Color(white:0.82),Color(white:0.48)]),
                    startPoint:projected(0,-4,max(0.35,nose)),
                    endPoint:projected(0,5,shellFront)))
                outline(exposed,0.75)
            }
            let near=profile(shellBack,52,18,6)
            let shell=hull(profile(shellFront,52,18,6)+near)
            ink.fill(shell,with:.color(Color(white:0.15)))
            outline(shell,0.90)
            let cap=closed(near)
            ink.fill(cap,with:.color(Color(white:0.10)))
            outline(cap,0.38)
            var tail=Path()
            tail.move(to:exit);tail.addLine(to:projected(0,0,shellBack+8))
            ink.stroke(tail,with:.color(.white.opacity(0.62)),style:StrokeStyle(lineWidth:3,lineCap:.round))
        }
        .frame(width:compact ? 148:196,height:compact ? 82:108)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    var body:some View {
        drawing(progress:0.22)
    }
}

private struct ConnectingDots:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start=Date()
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)){clock in
            HStack(spacing:10){
                ForEach(0..<3){i in
                    let phase=clock.date.timeIntervalSince(start)*2*Double.pi/1.35 - Double(i)*2*Double.pi/3
                    let wave=max(0,sin(phase))
                    Circle().fill(.white.opacity(reduceMotion ? 0.68:0.30+0.70*wave))
                        .frame(width:7,height:7)
                }
            }
            .frame(height:12)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}




// Finished local video renders only, without a network dependency or editable mesh.
// Local, noninteractive GPU surface. SwiftUI retains gesture handling and lesson progress.
private struct ContinuousGestureHand: UIViewRepresentable {
    let pose: Int
    let drawing: CGRect
    let viewport: CGSize
    let active: Bool
    let reduced: Bool

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        private var ready = false
        private var pending = ""
        private var sent = ""
        private var restarted = false
        func load(_ view: WKWebView) {
            guard let dir = Bundle.main.resourceURL?.appendingPathComponent("GestureHand",isDirectory:true) else {return}
            ready = false
            sent = ""
            view.loadFileURL(dir.appendingPathComponent("index.html"),allowingReadAccessTo:dir)
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            flush(webView)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            if !restarted { restarted = true; load(webView) }
        }
        func set(_ values: [Double], in view: WKWebView) {
            guard values.allSatisfy({$0.isFinite}),
                  let bytes=try? JSONEncoder().encode(values) else {return}
            pending=String(decoding:bytes,as:UTF8.self)
            flush(view)
        }
        private func flush(_ view: WKWebView) {
            guard ready, !pending.isEmpty, pending != sent else {return}
            sent=pending
            view.evaluateJavaScript("window.setHand("+sent+")",completionHandler:nil)
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> WKWebView {
        let config=WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view=WKWebView(frame:.zero,configuration:config)
        view.isOpaque=true
        view.backgroundColor = .black
        view.underPageBackgroundColor = .black
        view.scrollView.backgroundColor = .black
        view.scrollView.isScrollEnabled=false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isUserInteractionEnabled=false
        view.accessibilityElementsHidden=true
        view.navigationDelegate=context.coordinator
        context.coordinator.load(view)
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {
        guard viewport.width > 0, viewport.height > 0 else {return}
        context.coordinator.set([Double(pose), active ? 1:0, reduced ? 1:0,
            Double(drawing.minX),Double(drawing.minY),Double(drawing.width),
            Double(viewport.width),Double(viewport.height)],in:view)
    }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.navigationDelegate=nil
        view.stopLoading()
    }
}

private enum PracticeGesture:Int,CaseIterable {
    case move, click, doubleClick, scroll, secondaryClick, smartZoom, zoom, rotate, page, notifications,
         drag, lookup, mission, appExpose, spaces, desktop, apps, keyboard

    // Normalized center of the lit fingertip bounds over each entire gesture.
    // Keep it fixed during playback so swipes and pinches retain their motion.
    private var contactCenter:CGPoint {
        switch self {
        case .move: CGPoint(x:0.4146,y:0.1648)
        case .click: CGPoint(x:0.3966,y:0.1514)
        case .doubleClick: CGPoint(x:0.3947,y:0.1527)
        case .scroll: CGPoint(x:0.4268,y:0.1418)
        case .secondaryClick: CGPoint(x:0.4300,y:0.1309)
        case .smartZoom: CGPoint(x:0.4284,y:0.1320)
        case .zoom: CGPoint(x:0.3989,y:0.2003)
        case .rotate: CGPoint(x:0.3969,y:0.1859)
        case .page: CGPoint(x:0.4515,y:0.1615)
        case .notifications: CGPoint(x:0.5000,y:0.1650)
        case .drag: CGPoint(x:0.4725,y:0.1518)
        case .lookup: CGPoint(x:0.4577,y:0.1297)
        case .mission: CGPoint(x:0.4944,y:0.1394)
        case .appExpose: CGPoint(x:0.4944,y:0.1518)
        case .spaces: CGPoint(x:0.4990,y:0.1634)
        case .desktop: CGPoint(x:0.4403,y:0.1822)
        case .apps: CGPoint(x:0.4371,y:0.1855)
        case .keyboard: CGPoint(x:0.4825,y:0.1913)
        }
    }

    func landscapeHandFrame(in size:CGSize)->CGRect {
        let side=max(1,min(size.width*1.62,size.height*3))
        let anchor=contactCenter
        return CGRect(x:size.width/2-anchor.x*side,y:size.height/2-anchor.y*side,
                      width:side,height:side)
    }

    var fingers:Int {
        switch self {
        case .move,.click,.doubleClick: 1
        case .scroll,.secondaryClick,.smartZoom,.zoom,.rotate,.page,.notifications: 2
        case .drag,.lookup: 3
        case .desktop,.apps,.mission,.appExpose,.spaces: 4
        case .keyboard: 5
        }
    }
    var action:String? {
        switch self {
        case .smartZoom: "smartZoom"
        case .zoom: "zoom"
        case .rotate: "rotate"
        case .page: "page"
        case .notifications: "notifications"
        case .lookup: "lookup"
        case .desktop: "desktop"
        case .apps: "apps"
        case .mission: "mission"
        case .appExpose: "appExpose"
        case .spaces: "spaces"
        default:nil
        }
    }
    var title:String {
        switch self {
        case .move: "单指移动"
        case .click: "单指轻点"
        case .doubleClick: "单指双击"
        case .scroll: "双指滚动"
        case .secondaryClick: "双指轻点"
        case .smartZoom: "智能缩放"
        case .zoom: "双指捏合缩放"
        case .rotate: "双指旋转"
        case .page: "在页面之间轻扫"
        case .notifications: "打开通知中心"
        case .drag: "三指拖移"
        case .lookup: "查询与数据检测"
        case .desktop: "显示桌面"
        case .apps: "显示应用"
        case .mission: "调度中心"
        case .appExpose: "应用 Exposé"
        case .spaces: "切换桌面与全屏应用"
        case .keyboard: "呼出键盘"
        }
    }
    var instruction:String {
        switch self {
        case .move: "单指滑动，移动 Mac 上的指针。"
        case .click: "单指轻点一下，执行鼠标左键单击。"
        case .doubleClick: "单指快速轻点两次，执行双击。"
        case .scroll: "双指一起上下滑动，滚动页面。"
        case .secondaryClick: "双指同时轻点，打开右键菜单。"
        case .smartZoom: "双指轻点两次，在浏览器或「预览」里放大或恢复缩放。"
        case .zoom: "双指张开或捏合，在浏览器或「预览」里分级缩放。"
        case .rotate: "双指旋转，在「预览」里旋转当前图片或 PDF 页面。"
        case .page: "双指在屏幕中部快速横扫，返回或前进浏览器页面。"
        case .notifications: "靠近屏幕右沿放下两根手指，一起向左滑动。"
        case .drag: "三指一起滑动，把鼠标指针下的对象拖到新位置；抬手放下。"
        case .lookup: "把指针移到 Mac 上的词语上，再用三指轻点查询。"
        case .desktop: "拇指和另外三指张开，再抬起，显示桌面。"
        case .apps: "拇指和另外三指捏合，再抬起，打开应用列表。"
        case .mission: "四指一起向上滑，再抬起，查看所有窗口和桌面。"
        case .appExpose: "四指一起向下滑，再抬起，查看当前应用的窗口。"
        case .spaces: "四指一起向左或向右滑，再抬起，切换桌面或全屏应用。"
        case .keyboard: "五指同时按住约半秒，键盘会从上方滑入。"
        }
    }
    var next:Self? { Self(rawValue:rawValue+1) }
}

private enum GestureHandLayout {
    // The upright OK pose fills its square vertically. Keep the highest fingertip
    // below the heading even at the peak of the 3D hand's upward movement.
    static func finaleFrame(in size:CGSize)->CGRect {
        let wide=size.width>size.height
        let side=max(1,min(size.width*1.46,size.height*(wide ? 1.68:0.89)))
        let top=wide ? size.height*0.13 : (size.height-side)*0.5+size.height*0.055
        return CGRect(x:(size.width-side)/2,y:top,width:side,height:side)
    }
}

private enum KeyboardPracticeStep {
    case waiting, presented, completed
    mutating func hold() {
        if self == .waiting {self = .presented}
    }
    mutating func dismiss() -> Bool {
        guard self == .presented else{return false}
        self = .completed
        return true
    }
    mutating func interrupt() {
        if self == .presented {self = .waiting}
    }
}

private struct PracticeRecognition {
    private var distance=0.0
    private var scrollingY=0.0
    private var holding=false

    mutating func accept(_ gesture:PracticeGesture,_ kind:String,_ x:Double,_ y:Double)->Bool {
        if let action=gesture.action {return kind==action}
        switch kind {
        case "leftDown":
            holding=true
            distance=0
        case "leftUp":
            let passed=gesture == .drag && holding && distance>=8
            holding=false
            distance=0
            return passed
        case "release":
            self=Self()
        case "move":
            guard (gesture == .move && !holding) || (gesture == .drag && holding) else{return false}
            distance += (x*x+y*y).squareRoot()
            return gesture == .move && distance>=8
        case "scroll":
            guard gesture == .scroll else{return false}
            scrollingY += abs(y)
            return scrollingY>=3
        case "click":
            return (gesture == .click && x==1) || (gesture == .doubleClick && x>=2)
        case "rightClick":
            return gesture == .secondaryClick
        default:break
        }
        return false
    }
}

private struct GestureCelebration:View {
    let started:Date
    private let colors:[Color] = [
        Color(red:0.98,green:0.30,blue:0.42), Color(red:1,green:0.54,blue:0.22),
        Color(red:1,green:0.83,blue:0.32), Color(red:0.35,green:0.95,blue:0.70),
        Color(red:0.28,green:0.70,blue:1), Color(red:0.66,green:0.46,blue:1),
        Color(red:1,green:0.47,blue:0.75)
    ]
    private func noise(_ index:Int,_ seed:Int)->Double {
        let x = sin(Double(index*53+seed*113+17)*12.9898)*43758.5453
        return x-floor(x)
    }
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/120.0)) { tick in
            let time = tick.date.timeIntervalSince(started)
            Canvas { context,size in
                let width=size.width,height=size.height
                let unit=min(width,height)
                // Two brief, airy bursts around the hand, using thin light trails rather than a flash.
                for burst in 0..<2 {
                    let age=time-(burst == 0 ? 0.54:0.79)
                    guard age>=0 && age<1.13 else {continue}
                    let center=CGPoint(x:width*(burst == 0 ? 0.22:0.78),
                                       y:height*(burst == 0 ? 0.44:0.37))
                    let u=age/1.13
                    let alpha=min(1,age/0.08)*pow(1-u,1.5)
                    for i in 0..<29 {
                        let angle=Double(i)*2*Double.pi/29 + (noise(i,burst+3)-0.5)*0.24
                        let speed=unit*(0.12+noise(i,burst+6)*0.19)
                        let radius=speed*(1-exp(-3.15*age))
                        let trail=radius-unit*(0.013+0.022*noise(i,burst+9))
                        let x=cos(angle),y=sin(angle)
                        let gravity=unit*0.13*age*age
                        let point=CGPoint(x:center.x+x*radius,y:center.y+y*radius+gravity)
                        let tail=CGPoint(x:center.x+x*max(0,trail),y:center.y+y*max(0,trail)+gravity)
                        let tint=colors[(i+burst*2)%colors.count]
                        var streak=Path();streak.move(to:tail);streak.addLine(to:point)
                        context.stroke(streak,with:.color(tint.opacity(alpha*0.80)),
                                       style:StrokeStyle(lineWidth:1.15,lineCap:.round))
                        let dot=CGRect(x:point.x-1,y:point.y-1,width:2,height:2)
                        context.fill(Path(ellipseIn:dot),with:.color(.white.opacity(alpha*0.78)))
                    }
                }
                // Paper rotates in two axes, so the pieces alternately show their face and thin edge.
                for i in 0..<70 {
                    let delay=0.66+0.34*noise(i,2)
                    let age=time-delay
                    guard age>=0 && age<2.28 else {continue}
                    let side=i%2 == 0 ? -1.0:1.0
                    let fromX=width*(0.5+side*0.26)
                    let speed=unit*(0.16+0.37*noise(i,4))
                    let drift=side*(0.12+0.63*noise(i,8))+(noise(i,7)-0.5)*0.62
                    let x=fromX+speed*drift*age+sin(age*3.1+noise(i,5)*6.2)*unit*0.046*age
                    let y=height*(0.50+0.09*noise(i,10))-speed*(1.11+noise(i,9))*age+unit*0.34*age*age
                    let opacity=min(1,age/0.10)*min(1,(2.28-age)/0.48)
                    let face=0.20+0.80*abs(cos(age*(4.5+noise(i,6)*7)+Double(i)))
                    let length=3+7*noise(i,12)
                    let paperWidth=(2+3.6*noise(i,14))*face
                    let tint=colors[(i*3+i/7)%colors.count]
                    var paper=context
                    paper.translateBy(x:x,y:y)
                    paper.rotate(by:.radians(age*(noise(i,16)*7-3.5)+Double(i)))
                    let rect=CGRect(x:-paperWidth/2,y:-length/2,width:paperWidth,height:length)
                    paper.fill(Path(roundedRect:rect,cornerRadius:0.65),with:.color(tint.opacity(opacity)))
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct GesturePractice:View {
    let connected:Bool
    let send:(String,Double,Double)->Void
    let done:()->Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var keyboardStep=KeyboardPracticeStep.waiting
    @State private var practiceKeys=Set<Int>()
    #if DEBUG && !PAD_STORE_DISTRIBUTION
    @State private var current:PracticeGesture =
        (PadAccess.allowsPreview && (ProcessInfo.processInfo.arguments.contains("--preview-keyboard-lesson") ||
         ProcessInfo.processInfo.arguments.contains("--preview-gesture-completion"))) ? .keyboard :
        ProcessInfo.processInfo.arguments.contains("--preview-four-finger-gesture") ? .mission :
        (ProcessInfo.processInfo.arguments.contains("--preview-notification-gesture") ? .notifications:.move)
    #else
    @State private var current:PracticeGesture = .move
    #endif
    @State private var recognition=PracticeRecognition()
    @State private var passed=false
    @State private var didFinish=false
    @State private var finaleStarted:Date?
    @State private var showCelebration = false
    private var finalePreview:Bool {
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        ProcessInfo.processInfo.arguments.contains("--preview-gesture-completion")
        #else
        false
        #endif
    }
    private func showFinale() {
        guard finaleStarted == nil else {return}
        let date=Date()
        finaleStarted=date
        showCelebration = !reduceMotion
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        if finalePreview || hitTestPreview {print("GESTURE_FINALE_PRESENTED")}
        #endif
    }

    private var hitTestPreview:Bool {
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        return ProcessInfo.processInfo.arguments.contains("--preview-gesture-hit-test")
        #else
        return false
        #endif
    }
    private var practicingKeyboard:Bool {current == .keyboard && !didFinish}
    private func showKeyboard() {
        guard practicingKeyboard,phase == .active,connected,!passed else{return}
        keyboardStep.hold()
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        if hitTestPreview {print("LESSON_KEYBOARD opened")}
        #endif
    }
    private func dismissKeyboard() {
        guard practicingKeyboard,phase == .active,connected,keyboardStep.dismiss() else{return}
        practiceKeys.removeAll()
        passed=true
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        if hitTestPreview {print("LESSON_KEYBOARD dismissed")}
        #endif
    }
    private func interruptPractice() {
        recognition=PracticeRecognition()
        keyboardStep.interrupt()
        practiceKeys.removeAll()
    }
    private func receive(_ kind:String,_ x:Double,_ y:Double) {
        guard phase == .active,connected,current != .keyboard else{return}
        // A partial multi-finger contact must not open a menu during a 3/4-finger lesson.
        guard !(!didFinish && current.fingers>=3 && (kind=="rightClick" || kind=="smartZoom")) else{return}
        // Send recognized actions to the real Mac; only lesson progression is local.
        send(kind,x,y)
        guard !passed,!didFinish,recognition.accept(current,kind,x,y) else{return}
        withAnimation(.easeInOut(duration:0.22)){passed=true}
    }
    private func advanceAfterNeutral() {
        guard passed, !didFinish else { return }
        if let next=current.next {
            recognition=PracticeRecognition()
            withAnimation(.easeInOut(duration:reduceMotion ? 0.14:0.28)){
                current=next
                passed=false
            }
        } else {
            withAnimation(.easeInOut(duration:reduceMotion ? 0.16:0.34)){didFinish=true}
        }
    }
    var body:some View {
        ZStack {
            GeometryReader { geo in
                let compact=geo.size.height<460
                let centerTouches=compact && geo.size.width>geo.size.height && !didFinish
                let showOK=didFinish
                let frame: CGRect = {
                    if showOK {return GestureHandLayout.finaleFrame(in:geo.size)}
                    if centerTouches {return current.landscapeHandFrame(in:geo.size)}
                    let side=max(1,min(geo.size.width*(compact ? 1.04:2.35),geo.size.height*(compact ? 1.54:1.36)))
                    return CGRect(x:(geo.size.width-side)/2,y:geo.size.height*(compact ? 0.65:0.74)-side/2,
                                  width:side,height:side)
                }()
                ZStack {
                    ContinuousGestureHand(pose: showOK ? PracticeGesture.allCases.count : current.rawValue,
                        drawing:frame,viewport:geo.size,
                        active:phase == .active && (showOK || !practicingKeyboard || keyboardStep != .presented),
                        reduced:reduceMotion)
                    .frame(width:geo.size.width,height:geo.size.height)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    if let finaleStarted,showCelebration && !reduceMotion {
                        GestureCelebration(started:finaleStarted)
                    }
                    // Overlay text separately; the large hand is free to draw
                    // beyond its old card without clipping fingertip motion.
                    VStack(spacing:compact ? 5:13){
                    Text(didFinish ? "学习完成" : "学习手势")
                        .contentTransition(.opacity)
                        .font(.system(size:compact ? 36:54,weight:.heavy,design:.default))
                        .foregroundStyle(.white.opacity(0.73))
                        .shadow(color:.white.opacity(0.55),radius:9)
                        .shadow(color:.white.opacity(0.29),radius:22)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength:0)
                    if !didFinish {
                    VStack(spacing:compact ? 5:9){
                        Text(current.title)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(passed ? Color.mint : .white)
                        Text(connected ? current.instruction : "请重新连接 Mac 后继续。")
                            .font(.body)
                            .foregroundStyle(.white.opacity(centerTouches ? 0.86:0.66))
                    }
                    .id(current)
                    .transition(.opacity)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth:centerTouches ? .infinity:430)
                    .background {
                        if centerTouches {
                            // Fade only the palm under the captions, including the unsafe edges.
                            LinearGradient(stops:[.init(color:.clear,location:0),
                                                  .init(color:.black.opacity(0.09),location:0.20),
                                                  .init(color:.black.opacity(0.35),location:0.33),
                                                  .init(color:.black.opacity(0.69),location:0.48),
                                                  .init(color:.black.opacity(0.87),location:0.67),
                                                  .init(color:.black.opacity(0.98),location:1)],
                                           startPoint:.top,endPoint:.bottom)
                                .padding(.top,-86).padding(.bottom,-52).padding(.horizontal,-128)
                        }
                    }
                    .accessibilityElement(children:.combine)
                    }
                }
                .padding(.horizontal,28)
                .padding(.top,compact ? 1:13)
                .padding(.bottom,compact ? 8:26)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
                .frame(width:geo.size.width,height:geo.size.height)
            }
            .allowsHitTesting(false)
            .opacity(keyboardStep == .presented ? 0:1)
            .animation(.easeOut(duration:0.16),value:keyboardStep)
            // Only the five-finger lesson listens for a hold. Its keyboard is local.
            PadView(enabled:phase == .active && (connected || hitTestPreview) && keyboardStep == .waiting,
                    transparent:true,send:receive,onKeyboardGesture:practicingKeyboard ? showKeyboard:nil)
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            if practicingKeyboard {
                GeometryReader { outer in
                    GeometryReader { window in
                        let deck=KeyboardDeck(window:window,safe:outer.safeAreaInsets)
                        let visible=keyboardStep == .presented
                        ZStack(alignment:.topLeading) {
                            KeyboardOverlay(deck:deck,size:window.size,ready:connected && phase == .active,
                                shown:visible,held:practiceKeys,identity:"practice",edge:{key,down in
                                    if down {practiceKeys.insert(key.code)}
                                    else {practiceKeys.remove(key.code)}
                                },dismiss:dismissKeyboard)
                            if visible {
                                Text("轻点键盘右上角的黑色按键收起键盘")
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.86))
                                    .multilineTextAlignment(.center)
                                    .frame(width:max(1,deck.pad.width-30))
                                    .position(x:deck.pad.midX,y:deck.pad.midY-min(outer.safeAreaInsets.bottom/2,12))
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width:window.size.width,height:window.size.height)
                    }
                    .ignoresSafeArea(.container)
                }
                .environment(\.layoutDirection,.leftToRight)
                .allowsHitTesting(keyboardStep == .presented)
            }
        }
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        .task {
            if finalePreview {
                withAnimation(.easeInOut(duration:0.24)){passed=true}
            }
            guard hitTestPreview else { return }
            try? await Task.sleep(for:.milliseconds(1000))
            guard !Task.isCancelled,let window = UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene})
                .filter({$0.activationState == .foregroundActive}).flatMap(\.windows)
                .first(where:{$0.isKeyWindow && $0.windowLevel == .normal}) else { return }
            let xs = [0.18,0.50,0.82], ys = [0.14,0.50,0.86]
            var passedPoints = 0
            for x in xs {
                for y in ys {
                    let p = CGPoint(x:window.bounds.width*x,y:window.bounds.height*y)
                    if window.hitTest(p,with:nil) is TouchSurface { passedPoints += 1 }
                }
            }
            print("GESTURE_HIT_TEST \(passedPoints)/9")
            guard ProcessInfo.processInfo.arguments.contains("--check-keyboard-lesson"),
                  practicingKeyboard else{return}
            // Device check only. Exercise the lesson's installed callback after
            // the hand has landed. Touch timing is checked in replay-input.py.
            try? await Task.sleep(for:.seconds(3))
            guard !Task.isCancelled,phase == .active else{return}
            let center=CGPoint(x:window.bounds.midX,y:window.bounds.midY)
            (window.hitTest(center,with:nil) as? TouchSurface)?.onKeyboardGesture?()
            try? await Task.sleep(for:.milliseconds(850))
            guard !Task.isCancelled,keyboardStep == .presented else{return}
            func panel(_ v:UIView)->PadKeyboardTouch.Surface? {
                if let s=v as? PadKeyboardTouch.Surface {return s}
                for child in v.subviews {if let s=panel(child){return s}}
                return nil
            }
            guard let surface=panel(window) else {print("LESSON_KEYBOARD missing");return}
            let button=surface.hideKey
            let point=surface.convert(CGPoint(x:button.frame.midX,y:button.frame.midY),to:window)
            let reachable=window.hitTest(point,with:nil) === button
            print("LESSON_KEYBOARD button=\(reachable) size=\(surface.bounds.size)")
            try? await Task.sleep(for:.seconds(5))
            guard !Task.isCancelled,phase == .active,reachable,button.window===window else{return}
            button.sendActions(for:.touchUpInside)
        }
        #endif
        .onChange(of:phase){_,new in if new != .active {interruptPractice()} }
        .onChange(of:connected){_,new in if !new {interruptPractice()} }
        .task(id:didFinish) {
            guard didFinish else {return}
            showFinale()
        }
        .task(id:finaleStarted) {
            guard finaleStarted != nil else {return}
            try? await Task.sleep(for:.milliseconds(reduceMotion ? 650:3040))
            guard !Task.isCancelled else {return}
            showCelebration=false
            if !finalePreview {
                #if DEBUG && !PAD_STORE_DISTRIBUTION
                if hitTestPreview {print("LESSON_FINISHED")}
                #endif
                done()
            }
        }
        .task(id:passed){
            guard passed else{return}
            try? await Task.sleep(for:.milliseconds(reduceMotion ? 330:600))
            guard !Task.isCancelled else{return}
            advanceAfterNeutral()
        }
    }
}


enum GuidePage:Hashable {
    case welcome, connection, gestures, support

    var next:Self? {
        switch self {
        case .welcome: .connection
        case .connection: .gestures
        case .gestures: .support
        case .support: nil
        }
    }
}

private enum GuideCompletion {
    static func finished(persisted:Bool,preview:Bool,completedThisLaunch:Bool)->Bool {
        completedThisLaunch || (!preview && persisted)
    }
    static func tapAllowed(stage:GuidePage,connectionReady:Bool,hasReadTime:Bool)->Bool {
        stage == .support || (hasReadTime && (stage != .connection || connectionReady))
    }
    static func next(after stage:GuidePage,preview:Bool,previewPages:Bool)->GuidePage? {
        if preview && previewPages && stage == .welcome {return .support}
        return stage.next
    }
    static func manualDwellMilliseconds(stage:GuidePage,reduceMotion:Bool)->Int {
        // The first tap on a support page must work even during the fade.
        stage == .support ? 0 : stage == .welcome ? 1500:(reduceMotion ? 360:780)
    }
}


enum PadAccessState:Equatable {
    case checking,free,unlocked
}

// One deadline per iPhone foreground visit. Inactive interruptions such as
// Control Center and the purchase sheet must not create a second deadline.
struct PhoneSupportVisit {
    private var opened=false
    private(set) var deadline:ContinuousClock.Instant?
    mutating func open(at now:ContinuousClock.Instant,usingPad:Bool) {
        guard !opened else{return}
        opened=true
        // A first run already has a support page at the end of the lessons.
        if usingPad {deadline=now.advanced(by:.seconds(5))}
    }
    mutating func enterBackground() {self=Self()}
    mutating func consume(at now:ContinuousClock.Instant,state:PadAccessState,
                          available:Bool,idle:Bool)->Bool {
        guard let deadline,now >= deadline,state == .free,available,idle else{return false}
        self.deadline=nil
        return true
    }
}

// Keep the less frequent reminder schedule on iPad.
struct SupportReminders {
    private var opened=false
    private var backgrounded:Date?
    mutating func enterBackground(at date:Date) {backgrounded=date}
    mutating func open(at date:Date)->Bool {
        defer {opened=true;backgrounded=nil}
        return !opened || backgrounded.map{date.timeIntervalSince($0)>=300} == true
    }
    static func shouldOffer(state:PadAccessState,completed:Bool,idle:Bool,
                            now:Date,defaults:UserDefaults = .standard)->Bool {
        guard state == .free,completed,idle else{return false}
        let key="pad.support.remainingOpens.v1"
        let left=defaults.integer(forKey:key)
        if left==0 {
            // Existing installations also get a grace period when upgrading.
            postpone(now:now,defaults:defaults)
            return false
        }
        if left>1 {defaults.set(left-1,forKey:key);return false}
        guard now.timeIntervalSince1970>=defaults.double(forKey:"pad.support.earliest.v1") else{return false}
        postpone(now:now,defaults:defaults)
        return true
    }
    static func postpone(now:Date,defaults:UserDefaults = .standard,opens:Int=Int.random(in:3...6)) {
        defaults.set(opens,forKey:"pad.support.remainingOpens.v1")
        defaults.set(now.addingTimeInterval(8*3600).timeIntervalSince1970,forKey:"pad.support.earliest.v1")
    }
}

@MainActor final class PadAccess:ObservableObject {
    #if PAD_STORE_DISTRIBUTION && !PAD_SELF_BUILT
    static let allowsPreview=false
    #else
    static let allowsPreview=true
    #endif
    var isStore:Bool {!Self.allowsPreview}
    private let buyoutID=(Bundle.main.object(forInfoDictionaryKey:"TouchPadBuyoutProductID") as? String) ?? ""
    private let pendingBuyoutKey="pad.pendingBuyoutStarted.v2"
    private let lastCelebratedKey="pad.lastCelebratedBuyout.v1"
    private var restoring=false
    private var purchasing=false
    private var earlyUpdates:[StoreKit.Transaction]=[]
    private var generation=0
    @Published private(set) var state:PadAccessState = PadAccess.allowsPreview ? .unlocked:.checking
    @Published private(set) var buyout:StoreKit.Product?
    @Published private(set) var loading=false
    @Published private(set) var busy=false
    @Published private(set) var message:String?
    @Published private(set) var thankYouID:UInt64?
    var thankingBuyer:Bool {thankYouID != nil}
    @Published private(set) var animationPending=false
    @Published private(set) var waitingForApproval=false
    @Published private(set) var retryOffered=false
    var canOfferSupport:Bool {state == .free && !waitingForApproval && buyout != nil}
    var canRequestPurchase:Bool {state == .free && (!waitingForApproval || retryOffered) && buyout != nil}
    var closeAfterUnlock:Bool {state == .unlocked && !busy && !thankingBuyer}

    // Ask to Buy can expire without a rejection callback. Never let an abandoned
    // request block a future purchase or match a later order indefinitely.
    private var pendingStart:Date? {
        let time=UserDefaults.standard.double(forKey:pendingBuyoutKey)
        guard time>0 else{return nil}
        let start=Date(timeIntervalSince1970:time)
        guard (0..<86_400).contains(Date().timeIntervalSince(start)) else {
            UserDefaults.standard.removeObject(forKey:pendingBuyoutKey)
            return nil
        }
        return start
    }

    private func clearPendingOrder() {
        UserDefaults.standard.removeObject(forKey:pendingBuyoutKey)
        waitingForApproval=false
        retryOffered=false
    }

    func dismissSupport() {
        // A delayed approval may arrive after leaving this page. The help page
        // can show that one pending result, but never a consumed celebration.
        if !animationPending {thankYouID=nil}
        retryOffered=false
        message=nil
    }

    // Keep entitlement and celebration separate. Only a new, verified paid order can
    // create this event, never a query of existing entitlements, a restore, or a preview.
    private func acceptVerifiedBuyout(_ tx:StoreKit.Transaction,initiatedAt:Date) {
        generation+=1
        clearPendingOrder()
        if !restoring,tx.environment == .production,tx.ownershipType == .purchased,
           tx.reason == .purchase,tx.id == tx.originalID,tx.purchaseDate >= initiatedAt,
           let amount=tx.price,amount>0,
           UserDefaults.standard.string(forKey:lastCelebratedKey) != String(tx.id),
           thankYouID != tx.id {
            animationPending=true
            thankYouID=tx.id
        }
        state = .unlocked
        message=nil
    }

    func takeCelebration(for id:UInt64)->Bool {
        guard isStore,state == .unlocked,thankYouID==id,animationPending else{return false}
        animationPending=false
        UserDefaults.standard.set(String(id),forKey:lastCelebratedKey)
        return true
    }
    func runStore() async {
        guard isStore else{return}
        for await result in StoreKit.Transaction.updates {
            guard !Task.isCancelled else{return}
            guard case .verified(let transaction)=result,transaction.productID==buyoutID,
                  transaction.productType == .nonConsumable else{continue}
            // Serialize updates with the purchase sheet. An early entitlement
            // refresh must not dismiss the page before purchase() returns.
            if purchasing {earlyUpdates.append(transaction);continue}
            await processUpdate(transaction)
        }
    }

    private func processUpdate(_ transaction:StoreKit.Transaction) async {
        if !restoring,transaction.revocationDate==nil,
           transaction.ownershipType == .purchased,transaction.id == transaction.originalID,
           transaction.reason == .purchase,let start=pendingStart,transaction.purchaseDate>=start {
            acceptVerifiedBuyout(transaction,initiatedAt:start)
        } else {
            // An existing grant, a restore or a revocation only changes access.
            if transaction.revocationDate != nil,let start=pendingStart,transaction.purchaseDate>=start {
                clearPendingOrder()
            }
            guard await refreshEntitlements() else{return}
        }
        await transaction.finish()
    }
    @discardableResult func refreshEntitlements() async -> Bool {
        guard isStore else{return false}
        generation+=1
        let token=generation
        var granted=false
        var uncertain=false
        for await result in StoreKit.Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction):
                if transaction.productID==buyoutID,transaction.productType == .nonConsumable,transaction.revocationDate==nil {granted=true}
            case .unverified(let transaction,_):
                if transaction.productID==buyoutID {uncertain=true}
            }
        }
        guard token==generation,!Task.isCancelled else{return false}
        if uncertain && !granted {
            if state != .unlocked {state = .checking}
            message="暂时无法核验购买状态，请稍后重试。"
            return false
        }
        state=granted ? .unlocked:.free
        waitingForApproval = !granted && pendingStart != nil
        if !waitingForApproval {retryOffered=false}
        if !granted,thankingBuyer {animationPending=false;dismissSupport()}
        return true
    }
    func loadProducts() async {
        guard isStore,!loading,buyout==nil,!buyoutID.isEmpty else{return}
        loading=true
        defer {loading=false}
        do {
            let products=try await StoreKit.Product.products(for:[buyoutID])
            buyout=products.first{$0.id==buyoutID && $0.type == .nonConsumable && $0.price>0}
            message=buyout == nil ? "暂时无法读取商店信息，请稍后重试。":nil
        } catch {message="暂时无法读取商店信息，请稍后重试。"}
    }
    // This button only rechecks access. Starting a replacement request always
    // requires a separate, explicit press of the purchase button.
    func recheckPendingOrder() async {
        guard isStore,!busy,waitingForApproval else{return}
        busy=true
        defer {busy=false}
        guard await refreshEntitlements(),state == .free else{return}
        // A status query must not discard an approval that may still arrive.
        retryOffered=waitingForApproval
        message="尚未收到付款确认。原申请已拒绝或取消时，可重新购买。"
    }

    func purchaseBuyout() async {
        guard isStore,!busy,canRequestPurchase,let buyout else{return}
        busy=true;message=nil
        defer {busy=false}
        // Another device may already have purchased since the page appeared.
        guard await refreshEntitlements(),canRequestPurchase else{return}
        retryOffered=false
        purchasing=true
        var finishedID:UInt64?
        do {
            let startedAt=Date(timeIntervalSince1970:floor(Date().timeIntervalSince1970))
            switch try await buyout.purchase(){
            case .success(.verified(let transaction)):
                if transaction.productID==buyoutID,transaction.productType == .nonConsumable,
                   transaction.revocationDate==nil {
                    acceptVerifiedBuyout(transaction,initiatedAt:startedAt)
                    finishedID=transaction.id
                    await transaction.finish()
                } else {
                    message="未能核验这笔交易。"
                }
            case .success(.unverified(_,_)):message="未能核验这笔交易。"
            case .pending:
                UserDefaults.standard.set(startedAt.timeIntervalSince1970,forKey:pendingBuyoutKey)
                waitingForApproval=true
            case .userCancelled:break
            @unknown default:message="暂时无法完成，请稍后重试。"
            }
        } catch {message="商店暂时不可用，请稍后重试。"}
        purchasing=false
        let updates=earlyUpdates
        earlyUpdates.removeAll()
        for update in updates where update.id != finishedID || update.revocationDate != nil {
            await processUpdate(update)
        }
    }
    func restore() async {
        guard isStore,!busy else{return}
        busy=true;message=nil;restoring=true
        defer {busy=false;restoring=false}
        // StoreKit often has the signed entitlement already. Avoid an account
        // prompt just to re-read a verified, non-revoked purchase.
        if await refreshEntitlements(), state == .unlocked {
            clearPendingOrder()
            message=nil
            return
        }
        guard !Task.isCancelled else{return}
        var failure:String? = "未找到可恢复的买断购买。"
        do {
            try await StoreKit.AppStore.sync()
        } catch StoreKitError.userCancelled {
            failure=nil
        } catch {
            failure="未能恢复购买，请稍后重试。"
        }
        // A signed update may have arrived while the system sheet was open.
        guard !Task.isCancelled,await refreshEntitlements() else{return}
        if state == .unlocked {clearPendingOrder();message=nil}
        else {message=failure}
    }
}

private struct SupportPress:ButtonStyle {
    let reduced:Bool
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.83:1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.96:1)
            .animation(reduced ? nil:configuration.isPressed ? .smooth(duration:0.12):.spring(duration:0.42,bounce:0.22),
                       value:configuration.isPressed)
    }
}

// Times are relative to verified success, not the initial press or the StoreKit sheet.
private struct SupportBeat {
    let t:Double
    func ease(_ begin:Double,_ end:Double)->Double {
        let x=min(1,max(0,(t-begin)/(end-begin)))
        return x*x*(3-2*x)
    }
    private func hit(_ center:Double,_ width:Double)->Double {
        let x=(t-center)/width
        return exp(-x*x)
    }
    var pulse:Double {hit(0.52,0.105)+0.76*hit(0.91,0.092)+0.44*hit(1.10,0.09)}
    var unfold:Double {ease(1.28,1.86)}
    var closed:Double {ease(0.04,0.46)*(1-unfold)}
    var rebound:Double {6*hit(1.86,0.11)-2*hit(2.02,0.1)}
}

private struct SupportSeal:View {
    let beat:SupportBeat
    @ScaledMetric(relativeTo:.headline) private var point:CGFloat=17
    private let letters=Array("感谢付费支持")
    private var light:some View {
        ZStack {
            Circle().fill(RadialGradient(colors:[.pink.opacity(0.51),.pink.opacity(0.13),.clear],
                                          center:.center,startRadius:24,endRadius:122))
                .frame(width:248,height:248)
                .scaleEffect(0.85+beat.pulse*0.18)
                .opacity(beat.closed)
            ForEach(0..<2) { index in
                let age=beat.t-(index==0 ? 0.40:0.89)
                let u=min(1,max(0,age/0.86))
                let diameter=58+145*(1-pow(1-u,2))
                Circle().stroke(.pink.opacity(0.55*(1-u)*(1-u)),lineWidth:1.6-u)
                    .frame(width:diameter,height:diameter)
                    .opacity(age>0 ? 1:0)
            }
        }
    }
    private var message:some View {
        HStack(spacing:0) {
            ForEach(letters.indices,id:\.self) { i in
                let start=1.50+Double(i)*0.045
                let reveal=beat.ease(start,start+0.32)
                Text(String(letters[i]))
                    .frame(width:point)
                    .opacity(reveal)
                    .offset(y:8*(1-reveal))
                    .blur(radius:2.8*(1-reveal))
            }
        }
        .font(.system(size:point,weight:.semibold))
        .foregroundStyle(.black)
        .offset(x:point*0.78)
    }
    var body:some View {
        GeometryReader { geo in
            let h=geo.size.height+(74-geo.size.height)*beat.closed+beat.pulse*6
            let w=geo.size.width+(h-geo.size.width)*beat.closed+beat.rebound
            let old=1-beat.ease(0,0.19)
            let heart=beat.ease(0.23,0.49)
            let icon=point*1.04+(39-point*1.04)*beat.closed
            ZStack {
                light
                Capsule().fill(.white)
                    .frame(width:w,height:h)
                    .shadow(color:.white.opacity(beat.closed*0.32),radius:8)
                Text("立即购买")
                    .font(.headline)
                    .foregroundStyle(.black)
                    .blur(radius:3*(1-old)).opacity(old)
                Image(systemName:"heart.fill")
                    .font(.system(size:44,weight:.semibold))
                    .foregroundStyle(LinearGradient(colors:[Color(red:1,green:0.36,blue:0.45),.pink,
                                                          Color(red:0.92,green:0.04,blue:0.24)],
                                                    startPoint:.topLeading,endPoint:.bottomTrailing))
                    .scaleEffect(icon/44*heart*(1+beat.pulse*0.16))
                    .rotationEffect(.degrees(-12*(1-heart)))
                    .offset(x:-point*3.22*beat.unfold,y:5*(1-heart))
                    .opacity(heart)
                message
            }
            .position(x:geo.size.width/2,y:geo.size.height/2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// A fixed set of paper strips keeps each trajectory continuous across frames and rotation.
private struct SupportConfetti:View {
    let start:Date
    static let lifetime=6.0
    struct Strip {
        let jet:Bool
        let startX,targetX,delay,lift,peak,speed,phase,sway,spin,turn,length,width:Double
        let color:CGColor
        init(_ index:Int) {
            func value(_ key:Int)->Double {
                let n=sin(Double(index*37+key*107+19)*12.9898)*43758.5453
                return n-floor(n)
            }
            jet=index%4<2
            startX=index%2==0 ? -0.02:1.02
            targetX=value(1)
            // The first wave follows the heart, the second the expansion into the thank-you label.
            let launch=index%5<2 ? 1.72:0.33
            delay=launch+(jet ? value(2)*0.24:0.18+value(2)*1.42)
            lift=index%12<2 ? 0.19+0.47*value(3):0.57+0.58*value(3)
            peak=0.46+0.44*value(4)
            speed=0.37+0.30*value(5)
            phase=6.283*value(6)
            sway=10+29*value(7)
            spin=(2.2+value(8)*4.3)*(value(12)<0.5 ? 1:-1)
            turn=4.2+6.4*value(9)
            length=6.5+9.5*value(10)
            width=2.9+4.4*value(11)
            color=Self.palette[Int(value(13)*Double(Self.palette.count))]
        }
        private static let palette:[CGColor]=[
            (1.0,0.24,0.34),(1,0.59,0.12),(1,0.85,0.21),(0.23,0.87,0.50),
            (0.19,0.82,0.97),(0.24,0.51,1),(0.72,0.49,1),(1,0.38,0.69),(0.96,0.95,0.86)
        ].map{CGColor(red:$0.0,green:$0.1,blue:$0.2,alpha:1)}
    }
    static let strips=(0..<1160).map(Strip.init)
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/120.0)) { clock in
            let t=clock.date.timeIntervalSince(start)
            Canvas { graphics,size in
                let w=size.width,h=size.height
                let count=min(Self.strips.count,max(345,Int(w*h/550)))
                let unit=min(1.22,max(0.82,min(w,h)/395))
                let fade=min(1,max(0,(Self.lifetime-t)/0.55))
                graphics.withCGContext { g in
                    for piece in Self.strips.prefix(count) {
                        let age=t-piece.delay
                        guard age>0 else{continue}
                        let down=max(0,age-(piece.jet ? piece.peak:0))
                        // Acceleration falls off as each light strip reaches its terminal velocity.
                        let fall=piece.speed*(down-0.20*(1-exp(-5*down)))
                        let rise=piece.jet ? 0.94-piece.lift*(1-pow(max(0,1-age/piece.peak),2.45)) : -0.035
                        let y=(rise+fall)*h+8*sin(age*5+piece.phase)
                        guard y > -20,y<h+20 else{continue}
                        let drift=piece.sway*unit*(sin(age*2.9+piece.phase)-sin(piece.phase))
                        let travel=piece.jet ? (piece.startX-piece.targetX)*exp(-4.6*age):0
                        let x=w*(piece.targetX+travel)+drift
                        guard x > -20,x<w+20 else{continue}
                        let front=cos(piece.phase+piece.turn*age)
                        let face=0.11+0.89*abs(front)
                        let a=unit*piece.width*face
                        let b=unit*piece.length
                        let dx=(x-w/2)/min(w*0.43,190)
                        let dy=(y-h*0.46)/min(h*0.38,175)
                        let contrast=0.24+0.76*min(1,dx*dx+dy*dy)
                        g.saveGState()
                        g.translateBy(x:x,y:y)
                        g.rotate(by:piece.phase+age*piece.spin+0.34*sin(age*4+piece.phase))
                        g.setAlpha(fade*contrast*(front>0 ? 1:0.72))
                        g.setFillColor(piece.color)
                        g.fill(CGRect(x:-a*0.5,y:-b*0.5,width:a,height:b))
                        g.restoreGState()
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PadPrivacy:View {
    var body:some View {
        List {
            Section("触摸与输入") {
                Text("使用时，触点位置、手势、按键及组合键会发送到当前连接的 Mac，交给前台应用处理。请只连接你信任的电脑。极简触控板不会将这些内容上传给开发者，也不会保存打字记录。")
            }
            Section("设备和权限") {
                Text("首次通过 USB 登记。为找回已登记的电脑，App 会按需使用本地网络和蓝牙。配对凭据保存在本机钥匙串中，不经 iCloud 同步。你可在系统设置中关闭无线权限，并在 Mac 配套端移除登记。")
            }
            Section("购买与本机记录") {
                Text("Apple 处理支付与恢复。App 通过 StoreKit 核验购买状态，并在本机保存引导进度、提醒间隔、待确认购买的发起时间及上次已致谢的交易编号。App 不接收银行卡信息，不含广告或跨应用追踪。")
            }
            Section("外部链接与反馈") {
                Text("仅在你点击复制时写入下载链接，不读取剪贴板。访问 GitHub 时适用其隐私政策。公开反馈请勿附上设备标识、凭据、输入内容或购买收据。")
                Link("查看完整隐私政策",destination:URL(string:"https://github.com/qu-bl/mac-trackpad/blob/main/docs/privacy.md")!)
                Link("联系开发者 · GitHub Issues",destination:PadHelp.issues)
            }
        }
        .navigationTitle("隐私政策")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct PadHelp:View {
    static let issues=URL(string:"https://github.com/qu-bl/mac-trackpad/issues")!
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var access:PadAccess
    @State private var showingPurchase=false
    var body:some View {
        NavigationStack {
            List {
                Section("首次连接") {
                    Text("在 Mac 上打开配套端，允许“辅助功能”。解锁这台设备，用数据线连接并按系统提示信任电脑。在 Mac 菜单栏打开极简触控板，核对设备后点“登记”。")
                    Text("登记后可以保留有线连接，或开启本地网络和蓝牙使用无线连接。无法连接时，请先检查数据线能否传输数据，并确认 Mac 配套端正在运行。")
                }
                Section("键盘") {
                    Text("五指按住约半秒可展开键盘。轻点键盘右上角的箭头即可收回。")
                }
                if access.isStore {
                    Section("支持开发") {
                        if access.state == .unlocked,access.animationPending {
                            Button("购买已确认，查看感谢"){showingPurchase=true}
                        } else if access.state == .unlocked {Text("已买断，感谢支持")}
                        else {
                            Button("买断与恢复购买"){showingPurchase=true}
                        }
                    }
                }
                Section {
                    NavigationLink("隐私政策"){PadPrivacy()}
                    Link("问题反馈 · GitHub Issues",destination:Self.issues)
                } footer:{Text("反馈内容公开可见，请勿提交设备标识、凭据或收据。")}
            }
            .navigationTitle("使用帮助")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {ToolbarItem(placement:.confirmationAction){Button("完成"){dismiss()}}}
        }
        .fullScreenCover(isPresented:$showingPurchase,onDismiss:{access.dismissSupport()}) {
            Introduction(stage:.support,state:"",paired:false,rememberedHostID:nil,connected:false,
                send:{_,_,_ in},advance:{showingPurchase=false},access:access,isPreview:false)
                .background(Color.black.ignoresSafeArea())
                .preferredColorScheme(.dark)
        }
    }
}

struct Introduction:View {
    let stage:GuidePage
    let state:String
    let paired:Bool
    let rememberedHostID:String?
    let connected:Bool
    let send:(String,Double,Double)->Void
    let advance:()->Void
    @ObservedObject var access:PadAccess
    let isPreview:Bool
    @State private var celebrationStart:Date?
    private var celebrationRequest:UInt64? {
        stage == .support && !isPreview && !showDetails && scenePhase == .active ? access.thankYouID:nil
    }
    private var thanking:Bool { !isPreview && access.thankingBuyer }
    private var accessState:PadAccessState {isPreview ? .free:access.state}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var scenePhase
    @State private var connection=ConnectionGuideSequence()
    @State private var hasReadTime=false
    @State private var welcomeVisible=false
    @State private var copyReceipt:UUID?
    @State private var showDetails=false
    private struct DwellKey:Equatable{
        let step:ConnectionGuideSequence.Step
        let active:Bool
    }
    private var canAdvance:Bool{
        GuideCompletion.tapAllowed(stage:stage,connectionReady:connection.step == .ready,hasReadTime:hasReadTime)
    }
    private var canStartHere:Bool {
        canAdvance && !access.busy && !showDetails
    }
    private var repository:URL?{configuredURL("TouchPadSourceURL")}
    private var sourceBlue:Color {Color(red:0.42,green:0.72,blue:1)}
    private var sourcePublished:Bool {
        repository != nil && (Bundle.main.object(forInfoDictionaryKey:"TouchPadSourcePublished") as? Bool == true)
    }
    private static let githubMark:UIImage? = {
        guard let url=Bundle.main.url(forResource:"GitHub_Invertocat_White",withExtension:"png"),
              let image=UIImage(contentsOfFile:url.path) else{return nil}
        return image.preparingForDisplay() ?? image
    }()
    @ViewBuilder private func githubLogo(_ size:CGFloat)->some View {
        if let mark=Self.githubMark {
            Image(uiImage:mark).renderingMode(.original).resizable().scaledToFit()
                .frame(width:size,height:size)
                .accessibilityHidden(true)
        }
    }
    private func sourceLabel(compact:Bool)->some View {
        HStack(spacing:9) {
            githubLogo(compact ? 21:23)
            Text("已在 GitHub 公开源码")
                .font(.headline.weight(.semibold))
            Image(systemName:"arrow.up.right")
                .font(.footnote.weight(.semibold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(sourceBlue)
        .frame(minHeight:44)
        .contentShape(Rectangle())
    }
    @ViewBuilder private func welcomeSource(compact:Bool)->some View {
        if let repository,sourcePublished {
            Link(destination:repository){sourceLabel(compact:compact)}
                .buttonStyle(.plain)
                .accessibilityLabel(Text("源代码已公开，前往 GitHub 源码仓库"))
        }
    }
    private func macDownloadButton(url:URL)->some View {
        let copied=copyReceipt != nil
        let confirmation="已复制，在 Mac 上打开即可下载"
        return Button {
            UIPasteboard.general.string=url.absoluteString
            copyReceipt=UUID()
            UIAccessibility.post(notification:.announcement,argument:confirmation)
        } label:{
            HStack(spacing:7) {
                Text(copied ? confirmation:"复制 Mac 端下载链接")
                Image(systemName:copied ? "checkmark":"doc.on.doc")
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(copied ? 0.95:0.76))
            .frame(minHeight:44)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil:.easeOut(duration:0.18),value:copied)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制 Mac 端下载链接")
        .accessibilityHint("复制后在 Mac 浏览器中粘贴并打开")
        .task(id:copyReceipt) {
            guard copyReceipt != nil else{return}
            try? await Task.sleep(for:.milliseconds(2600))
            guard !Task.isCancelled else{return}
            copyReceipt=nil
        }
    }
    private func configuredURL(_ name:String)->URL? {
        guard let value=Bundle.main.object(forInfoDictionaryKey:name) as? String,
              let url=URL(string:value),url.scheme=="https",let host=url.host,!host.isEmpty
        else{return nil}
        return url
    }
    private func updateConnection(elapsed:Bool=false) {
        guard stage == .connection,scenePhase == .active else{return}
        let busy=state=="正在连接…" || state=="已连接，等待设备登记"
        withAnimation(.easeInOut(duration:reduceMotion ? 0.36:0.78)){
            connection.update(linkBusy:busy,registered:paired,elapsed:elapsed)
        }
    }
    private func detail(_ key:LocalizedStringKey)->some View {
        Text(key).font(.subheadline)
            .foregroundStyle(.white.opacity(0.67))
            .fixedSize(horizontal:false,vertical:true)
    }
    private var displayedPrice:String? {access.buyout?.displayPrice}
    private var canPurchase:Bool {
        !isPreview && access.canRequestPurchase && !access.busy
    }
    private var supportNote:some View {
        Text(accessState == .unlocked ? "已永久解锁":"付费后不再弹出此页面")
            .foregroundStyle(.white.opacity(0.76))
            .shadow(color:.white.opacity(0.30),radius:3)
            .fixedSize(horizontal:false,vertical:true)
            .frame(minHeight:44)
            .allowsHitTesting(false)
    }
    private func pressBuyout() {
        guard !isPreview else{return}
        if accessState == .unlocked {
            if canStartHere {advance()}
        } else if canPurchase {
            Task {await access.purchaseBuyout()}
        }
    }
    private func buyoutButton(compact:Bool)->some View {
        let unlocked=accessState == .unlocked
        let pending = !isPreview && !unlocked && access.waitingForApproval && !access.retryOffered
        let retry = !isPreview && access.isStore && !unlocked && !pending && !canPurchase && !access.busy
        let title=thanking ? "感谢付费支持":unlocked ? "继续使用":pending ? "检查购买状态":
            retry ? (access.loading ? "正在读取…" : "重新获取价格"):access.retryOffered ? "重新发起购买":"立即购买"
        return Button {
            if pending {
                Task {await access.recheckPendingOrder()}
            } else if retry {
                Task {
                    if access.state == .checking {_ = await access.refreshEntitlements()}
                    if access.state == .free {await access.loadProducts()}
                }
            } else {pressBuyout()}
        } label:{
            HStack(spacing:7) {
                if thanking {
                    Image(systemName:"heart.fill").foregroundStyle(.pink).accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.horizontal,20)
            .padding(.vertical,10)
            .frame(maxWidth:.infinity,minHeight:compact ? 48:52)
            .background(.white,in:Capsule())
            .opacity(thanking && !reduceMotion && !dynamicType.isAccessibilitySize ? 0:1)
            .overlay {
                if thanking,!reduceMotion,!dynamicType.isAccessibilitySize {
                    if let start=celebrationStart {
                        TimelineView(.animation(minimumInterval:1.0/120.0)) { clock in
                            let t=clock.date.timeIntervalSince(start)
                            SupportSeal(beat:SupportBeat(t:t))
                        }
                    } else {
                        SupportSeal(beat:SupportBeat(t:access.animationPending ? 0:3))
                    }
                }
            }
            .contentShape(Capsule())
        }
        .accessibilityLabel(Text(title))
        .buttonStyle(SupportPress(reduced:reduceMotion))
        .sensoryFeedback(.success,trigger:thanking) { wasPaid,isPaid in !wasPaid && isPaid }
        .frame(maxWidth:248)
        .disabled(isPreview || access.busy || (!unlocked && access.loading))
        .accessibilityHint(Text(unlocked ? "关闭支持页":retry || pending ? "重新核验商店信息，不会发起购买":"通过 App Store 一次性买断"))
        .padding(.top,compact ? 14:34)
    }
    private func supportPage(compact:Bool)->some View {
        let unlocked=accessState == .unlocked
        return VStack(spacing:0) {
            if !unlocked || thanking,let price=displayedPrice {
                Text(verbatim:price)
                    .font(.system(size:compact ? 66:78,weight:.semibold,design:.rounded))
                    .tracking(-1.6)
                    .allowsHitTesting(false)
                    .minimumScaleFactor(0.34)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                ZStack {
                    Text("一次性买断，无需订阅")
                        .opacity(thanking ? 0:1)
                        .accessibilityHidden(thanking)
                        .animation(.easeOut(duration:0.18),value:thanking)
                    Text("谢谢你，让我能继续打磨这块触摸板。")
                        .opacity(thanking ? 1:0)
                        .offset(y:thanking || reduceMotion ? 0:7)
                        .blur(radius:thanking || reduceMotion ? 0:3)
                        .accessibilityHidden(!thanking)
                        .animation(.easeOut(duration:reduceMotion ? 0.2:0.52).delay(thanking && !reduceMotion ? 1.75:0),value:thanking)
                }
                    .font(.headline.weight(.medium))
                    .lineLimit(dynamicType.isAccessibilitySize ? nil:1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white.opacity(0.71))
                    .padding(.top,4)
                    .allowsHitTesting(false)
            } else {
                Text(unlocked ? "已解锁":"一次性买断")
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .accessibilityAddTraits(.isHeader)
                if !unlocked {
                    Text(access.loading ? "正在读取价格…" : "暂未获取价格")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.68))
                        .padding(.top,8)
                }
            }
            buyoutButton(compact:compact)
            Button {showDetails=true} label:{
                Text("既然已经开源为什么还要收费？")
                    .underline()
                    .font(.subheadline.weight(.medium))
                    .lineLimit(dynamicType.isAccessibilitySize ? nil:2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal:false,vertical:true)
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(minWidth:112,minHeight:44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(thanking ? 0:1)
            .allowsHitTesting(!thanking)
            .accessibilityHidden(thanking)
            .animation(.easeOut(duration:0.20),value:thanking)
            if !isPreview,let message=access.message {detail(LocalizedStringKey(message))}
            else if !isPreview,access.waitingForApproval {detail("交易正在等待确认，可以先继续使用。")}
        }
        .fixedSize(horizontal:false,vertical:true)
    }
    @ViewBuilder private var restoreLink:some View {
        if access.isStore && !isPreview && accessState != .unlocked {
            Button {
                Task {await access.restore()}
            } label:{
                Text("恢复购买").frame(minWidth:48,minHeight:44).contentShape(Rectangle())
            }
            .disabled(access.busy)
        }
    }
    @ViewBuilder private var buildLink:some View {
        if !thanking,sourcePublished,let repository {
            Link(destination:repository) {
                HStack(spacing:4) {
                    Text("免费自建").underline()
                    Image(systemName:"arrow.up.right").font(.caption.weight(.semibold)).accessibilityHidden(true)
                }
                .frame(minWidth:48,minHeight:44)
                .contentShape(Rectangle())
            }
            .accessibilityHint(Text("前往 GitHub 源码仓库"))
        }
    }
    private func supportRow(spacing:CGFloat)->some View {
        HStack(spacing:spacing) {
            restoreLink
            supportNote
            buildLink
        }
        .fixedSize(horizontal:true,vertical:false)
    }
    private var supportFooter:some View {
        ViewThatFits(in:.horizontal) {
            supportRow(spacing:16)
            supportRow(spacing:12).font(.footnote.weight(.medium))
            supportRow(spacing:7).font(.caption2.weight(.medium))
            VStack(spacing:0) {
                supportNote
                HStack(spacing:28) {restoreLink;buildLink}
            }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white.opacity(0.63))
        .buttonStyle(.plain)
    }
    private var supportDetails:some View {
        NavigationStack {
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    detail("买测试设备要花钱，适配新系统、修复问题要花时间。只靠为爱发电，很难一直做下去。")
                    if sourcePublished,let repository {
                        detail("如果你不想付费，也不想再看到这个页面，可以用已公开的源码自行构建。")
                        Link(destination:repository) {
                            Text(verbatim:repository.absoluteString)
                                .underline()
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(sourceBlue)
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint(Text("前往 GitHub 源码仓库"))
                    }
                }
                .lineSpacing(4)
                .multilineTextAlignment(.leading)
                .frame(maxWidth:480,alignment:.leading)
                .padding(24)
            }
            .navigationTitle("既然已经开源为什么还要收费？")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.confirmationAction) {Button("完成"){showDetails=false}}
            }
        }
        .presentationDetents([.medium,.large])
        .presentationDragIndicator(.visible)
    }
    @ViewBuilder private func words(horizontal:Bool,compact:Bool)->some View {
        if stage == .welcome {
            VStack(spacing:2){
                GuideHeading(text:"欢迎使用",size:compact ? 60:70,glyphByGlyph:true,glow:0.27)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .allowsHitTesting(false)
                GuideHeading(text:"Mac 触摸板",isStrong:false,size:compact ? 43:50,glow:0)
                    .lineLimit(1).minimumScaleFactor(0.55)
                    .allowsHitTesting(false)
                VStack(spacing:compact ? 9:12) {
                    welcomeSource(compact:compact)
                    if let download=configuredURL("TouchPadMacDownloadURL") {
                        macDownloadButton(url:download)
                    }
                }
                .padding(.top,compact ? 6:12)
                .opacity(welcomeVisible ? 1:0)
                .offset(y:welcomeVisible || reduceMotion ? 0:10)
                .animation(reduceMotion ? nil:.easeOut(duration:0.54).delay(0.57),value:welcomeVisible)
            }
        } else if stage == .support {
            supportPage(compact:compact)
        } else {
            let arrangement=horizontal
                ? AnyLayout(HStackLayout(alignment:.center,spacing:25))
                : AnyLayout(VStackLayout(alignment:.center,spacing:13))
            let connectionTitleSize:CGFloat=horizontal ? 30:35
            arrangement{
                ConnectionCableIllustration(compact:horizontal)
                    .transaction { $0.animation=nil }
                // Keep the cable and text frame in place; only the final instruction
                // changes the page, and all intermediate statuses share one line.
                ZStack {
                    connectionProgress(size:connectionTitleSize,measuring:true)
                    unplugInstruction(size:connectionTitleSize)
                }
                .hidden()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
                .frame(maxWidth:horizontal ? 365:.infinity)
                .overlay(alignment:horizontal ? .center : .top) {
                    ZStack {
                        if connection.step == .ready {
                            unplugInstruction(size:connectionTitleSize)
                                .transition(guideTransition(reduceMotion:reduceMotion))
                        } else {
                            connectionProgress(size:connectionTitleSize)
                                .transition(guideTransition(reduceMotion:reduceMotion))
                        }
                    }
                }
            }
        }
    }
    private func connectionProgress(size:CGFloat,measuring:Bool=false)->some View {
        VStack(spacing:13){
            GuideHeading(text:"请先使用数据线连接到电脑",size:size,weight:.semibold)
            Text("已记住该设备")
                .font(.body.weight(.regular))
                .hidden()
                .accessibilityHidden(true)
                .overlay {
                    Text(verbatim:measuring ? "" : connection.inlineStatus)
                        .font(.body.weight(.regular))
                        .foregroundStyle(.white.opacity(0.72))
                        .contentTransition(.opacity)
                        .accessibilityHidden(measuring || connection.inlineStatus.isEmpty)
                }
        }
        .frame(maxWidth:.infinity)
        .fixedSize(horizontal:false,vertical:true)
    }
    private func unplugInstruction(size:CGFloat)->some View {
        VStack(spacing:13){
            GuideHeading(text:"现在可以拔出数据线了",size:size,weight:.semibold)
            detail("可通过 Wi‑Fi 或蓝牙继续使用，也可以保留有线连接。推荐有线：更稳定、响应更快。")
        }
        .frame(maxWidth:.infinity)
        .fixedSize(horizontal:false,vertical:true)
    }
    var body:some View {
        if stage == .gestures {
            GesturePractice(connected:connected,send:send,done:advance)
        } else {
            standardPage
        }
    }
    private var standardPage:some View {
        GeometryReader { geo in
            let compact=geo.size.height<480
            let horizontal=geo.size.width>geo.size.height && !dynamicType.isAccessibilitySize
            let margin:CGFloat=stage == .connection ? (compact ? 15:24) : (compact ? 8:18)
            let pageWidth:CGFloat=stage == .support ? 400 : (stage == .connection && horizontal ? 660:540)
            ScrollView {
                VStack(spacing:stage == .connection ? (compact ? 16:30) : 0){
                    if stage != .connection {Spacer(minLength:0)}
                    words(horizontal:horizontal,compact:compact)
                        .allowsHitTesting(stage != .connection)
                    if stage == .support {
                        let hint=Button(action:advance) {
                            Text("点击任意位置继续")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.56))
                                .fixedSize(horizontal:false,vertical:true)
                                .frame(maxWidth:.infinity,minHeight:compact ? 32:44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .opacity(canStartHere && !thanking ? 1:0)
                        .animation(.easeOut(duration:0.2),value:thanking)
                        .allowsHitTesting(!thanking)
                        .accessibilityHidden(thanking)
                        .disabled(!canStartHere)
                        .accessibilityHint("进入触摸板")
                        if dynamicType.isAccessibilitySize {
                            hint
                        } else {
                            Spacer(minLength:compact ? 32:44)
                                .overlay {hint.fixedSize()}
                        }
                        supportFooter
                            .allowsHitTesting(!thanking)
                            .animation(.easeInOut(duration:0.25),value:thanking)
                    } else {
                        if stage == .welcome {Spacer(minLength:compact ? 8:20)}
                        Text(stage == .welcome ? "轻点继续":"点击任意位置继续")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.60))
                            .frame(minHeight:stage == .welcome ? 44:nil)
                            .opacity(canAdvance ? 1:0)
                            .onTapGesture {if canAdvance {advance()}}
                            .accessibilityHidden(!canAdvance)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction{if canAdvance{advance()}}
                    }
                }
                .opacity(stage == .welcome && !welcomeVisible ? 0:1)
                .multilineTextAlignment(.center)
                .frame(maxWidth:pageWidth)
                .frame(minHeight:max(1,geo.size.height-2*margin),alignment:.center)
                .padding(.horizontal,20).padding(.vertical,margin)
                .frame(maxWidth:.infinity)
                .background {
                    // Keep the continuation tap behind links and the purchase button.
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture {
                            let allowed=stage == .support ? canStartHere:canAdvance
                            if allowed {advance()}
                        }
                        .accessibilityHidden(true)
                }
            }
            .scrollIndicators(.hidden)
        }
        .background {
            if stage == .support {
                Color.black.ignoresSafeArea().contentShape(Rectangle())
                    .onTapGesture {if canStartHere {advance()}}
                    .accessibilityHidden(true)
            }
            if let start=celebrationStart,thanking,!reduceMotion {
                SupportConfetti(start:start).ignoresSafeArea()
            }
        }
        .task(id:celebrationRequest) {
            guard let request=celebrationRequest,access.takeCelebration(for:request) else{return}
            UIAccessibility.post(notification:.announcement,argument:"感谢付费支持，触摸板已永久解锁。")
            guard !reduceMotion else{return}
            celebrationStart=Date()
            defer {celebrationStart=nil}
            try? await Task.sleep(for:.seconds(SupportConfetti.lifetime))
        }
        .sheet(isPresented:$showDetails) {supportDetails}
        .task {
            if stage == .welcome { _ = Self.githubMark }
            if stage == .support,!isPreview,access.isStore {
                if access.state == .checking {_ = await access.refreshEntitlements()}
                if access.state == .free {await access.loadProducts()}
            }
            #if DEBUG && !PAD_STORE_DISTRIBUTION
            if isPreview && ProcessInfo.processInfo.arguments.contains("--preview-guide-pages") {
                print("GUIDE_PAGE \(stage) published=\(sourcePublished) mark=\(Self.githubMark != nil) preview=\(isPreview)")
            }
            #endif
        }
        .onChange(of:state){_,_ in updateConnection()}
        .onChange(of:paired){_,_ in updateConnection()}
        .task(id:DwellKey(step:connection.step,active:scenePhase == .active)){
            guard scenePhase == .active else{return}
            if stage != .connection {
                if stage == .welcome && !welcomeVisible {
                    try? await Task.sleep(for:.milliseconds(50))
                    guard !Task.isCancelled else{return}
                    withAnimation(.easeInOut(duration:reduceMotion ? 0.36:0.78)){welcomeVisible=true}
                }
                guard stage != .support,!hasReadTime else{return}
                try? await Task.sleep(for:.milliseconds(GuideCompletion.manualDwellMilliseconds(stage:stage,reduceMotion:reduceMotion)))
                guard !Task.isCancelled else{return}
                withAnimation(.easeOut(duration:0.2)){hasReadTime=true}
                return
            }
            let displayed=connection.step
            if displayed == .ready && hasReadTime{return}
            try? await Task.sleep(for:.milliseconds(connection.dwellMilliseconds))
            guard !Task.isCancelled,connection.step==displayed else{return}
            if displayed == .ready {
                withAnimation(.easeOut(duration:0.2)){hasReadTime=true}
            } else {
                updateConnection(elapsed:true)
            }
        }
    }
}

private enum PadIndicatorPresentation {
    static let startDelay=40
    static let fadeIn=460
    static let reducedFadeIn=230
    static let displayDuration=5000
    static let fadeOut=680
    static let cleanupSlack=160
    static func fadeInMilliseconds(reduceMotion:Bool)->Int {reduceMotion ? reducedFadeIn:fadeIn}
    static func holdMilliseconds(reduceMotion:Bool)->Int {
        displayDuration-fadeInMilliseconds(reduceMotion:reduceMotion)-fadeOut
    }
    static var lifetime:Int {startDelay+displayDuration+cleanupSlack}
    static func route(allowed:Bool,status:String)->String {
        guard allowed else{return "offline"}
        let normalized=String(status.lowercased().filter{!$0.isWhitespace && !"-‐‑–—".contains($0)})
        if normalized.contains("usb"){return "usb"}
        if normalized.contains("wifi"){return "wifi"}
        if normalized.contains("蓝牙") || normalized.contains("bluetooth"){return "bluetooth"}
        return "radio"
    }
}
private enum PadIndicatorKind:Equatable {
    case orientation
    case route(connected:Bool,icon:String)
}

private struct PadIndicator:View {
    let kind:PadIndicatorKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown=false
    @State private var settled=false
    private var symbol:String {
        switch kind {
        case .orientation: "trackpad"
        case .route(let connected,let icon): connected ? icon:"xmark.circle"
        }
    }
    @ViewBuilder private var glyph:some View {
        if case .orientation=kind,UIImage(systemName:symbol)==nil {
            RoundedRectangle(cornerRadius:13)
                .strokeBorder(lineWidth:7)
                .overlay(alignment:.bottom) {
                    Capsule().frame(width:75,height:5).padding(.bottom,12)
                }
                .frame(width:133,height:91)
        } else {
            Image(systemName:symbol)
        }
    }
    var body:some View {
        glyph
            .font(.system(size:116,weight:.heavy))
            .foregroundStyle(.white.opacity(0.54))
            .shadow(color:.white.opacity(0.16),radius:13)
            .scaleEffect(reduceMotion || settled ? 1:0.92)
            .opacity(shown ? 1:0)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task{
                let rise=PadIndicatorPresentation.fadeInMilliseconds(reduceMotion:reduceMotion)
                try? await Task.sleep(for:.milliseconds(PadIndicatorPresentation.startDelay))
                guard !Task.isCancelled else{return}
                withAnimation(.easeOut(duration:Double(rise)/1000)){settled=true;shown=true}
                try? await Task.sleep(for:.milliseconds(rise+PadIndicatorPresentation.holdMilliseconds(reduceMotion:reduceMotion)))
                guard !Task.isCancelled else{return}
                withAnimation(.easeInOut(duration:Double(PadIndicatorPresentation.fadeOut)/1000)){shown=false}
            }
    }
}

private struct KeyboardOverlay:View {
    let deck:KeyboardDeck
    let size:CGSize
    let ready:Bool
    let shown:Bool
    let held:Set<Int>
    let identity:String
    let edge:(PadKey,Bool)->Void
    let dismiss:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motion:Animation {
        if reduceMotion {return .easeOut(duration:0.13)}
        return shown ? .timingCurve(0.18,0.80,0.25,1,duration:0.42)
                     : .timingCurve(0.45,0,0.84,0.40,duration:0.27)
    }
    var body:some View {
        let keys=deck.keyboard
        ZStack(alignment:.topLeading) {
            if shown {
                KeyboardDeckGuide(deck:deck)
                    .allowsHitTesting(false).accessibilityHidden(true)
                    .transition(.opacity)
                PhoneKeyboard(held:held,edge:edge,dismiss:dismiss)
                    .frame(width:keys.width,height:keys.height)
                    .position(x:keys.midX,y:keys.midY)
                    .id(identity)
                    .transition(reduceMotion ? .opacity:.offset(y:-keys.maxY-2))
            }
        }
        .frame(width:size.width,height:size.height,alignment:.topLeading)
        .animation(motion,value:shown)
        .allowsHitTesting(shown && ready)
    }
}

private struct PhoneInputDeck:View {
    let safe:EdgeInsets
    let ready:Bool
    let shown:Bool
    let held:Set<Int>
    let model:PhoneModel
    let edge:(PadKey,Bool)->Void
    let toggle:(Bool)->Void
    let release:()->Void
    var body:some View {
        GeometryReader { window in
            let deck=KeyboardDeck(window:window,safe:safe)
            let pad=shown ? deck.pad:CGRect(origin:.zero,size:window.size)
            ZStack(alignment:.topLeading) {
                Color.black.allowsHitTesting(false)
                PadView(enabled:ready,send:model.send,onKeyboardGesture:{toggle(!shown)},
                        onContacts:model.sendContacts,contactBoundary:shown ? pad:nil,
                        contactCorner:shown ? deck.corner:0)
                    .frame(width:pad.width,height:pad.height)
                    .position(x:pad.midX,y:pad.midY)
                    .id(model.info)
                KeyboardOverlay(deck:deck,size:window.size,ready:ready,shown:shown,
                    held:held,identity:model.info,edge:edge,dismiss:{toggle(false)})
            }
            .frame(width:window.size.width,height:window.size.height,alignment:.topLeading)
            .onChange(of:deck) {_,_ in if shown {release()} }
        }
        .ignoresSafeArea(.container)
        .environment(\.layoutDirection,.leftToRight)
    }
}

@main struct MinimalTouchPhone:App {
    #if DEBUG && !PAD_STORE_DISTRIBUTION
    @State private var previewKeyboardLesson=ProcessInfo.processInfo.arguments.contains("--preview-keyboard-lesson")
    private let previewOnboarding=ProcessInfo.processInfo.arguments.contains("--preview-onboarding")
    #else
    private let previewKeyboardLesson=false
    private let previewOnboarding=false
    #endif
    @State private var keyboardShown=false
    @State private var heldKeyboard=PadHeldKeys()
    private func releaseKeyboardKeys() {
        for code in heldKeyboard.ordered.reversed() {model.send("keyboardUp",Double(code),0)}
        heldKeyboard=PadHeldKeys()
    }
    private func toggleKeyboard(_ visible:Bool){
        guard visible != keyboardShown else {return}
        releaseKeyboardKeys()
        keyboardShown=visible
        model.send("keyboardVisible",visible ? 1:0,0)
    }
    private func keyEdge(_ key:PadKey,_ down:Bool) {
        if down {
            guard keyboardShown,model.allowed,finished,phase == .active else{return}
            if heldKeyboard.ordered.isEmpty {model.send("keyboardVisible",1,0)}
            if key == .globe {
                if heldKeyboard.ordered.isEmpty {model.send("keyboardTap",49,2)}
                return
            }
            guard heldKeyboard.press(key.code) else{return}
        } else {
            guard heldKeyboard.release(key.code) else{return}
        }
        model.send(down ? "keyboardDown":"keyboardUp",Double(key.code),0)
    }

    @StateObject var model=PhoneModel()
    @StateObject var access=PadAccess()
    @Environment(\.scenePhase) var phase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage("didFinishPhoneOnboarding_v1") private var savedCompletion=false
    @State private var completedThisLaunch=false
    @State private var reminders=SupportReminders()
    @State private var phoneVisit=PhoneSupportVisit()
    private var isPhone:Bool {UIDevice.current.userInterfaceIdiom == .phone}
    @State private var showingReminder=false
    @State private var showingHelp=false
    private var offersHelp:Bool {
        !previewOnboarding && !previewKeyboardLesson &&
            (finished ? !model.allowed : (visiblePage == .welcome || visiblePage == .connection))
    }
    private var finished:Bool{
        GuideCompletion.finished(persisted:savedCompletion,preview:previewOnboarding,
                                 completedThisLaunch:completedThisLaunch) && !showingReminder
    }
    private var visiblePage:GuidePage {
        showingReminder ? .support:step
    }
    @MainActor private func checkOnOpen() async {
        guard phase == .active,!previewOnboarding,access.isStore else{return}
        let now=Date()
        if isPhone {phoneVisit.open(at:.now,usingPad:finished)}
        let newVisit = !isPhone && reminders.open(at:now)
        guard !access.busy else{return}
        let contacts=model.contactSequence
        let eligible=newVisit && savedCompletion && finished && !keyboardShown
        let checked=await access.refreshEntitlements()
        guard !Task.isCancelled,phase == .active else{return}
        if checked,access.state == .free {await access.loadProducts()}
        if isPhone {
            guard checked,let deadline=phoneVisit.deadline else{return}
            // Fetch StoreKit state during the five seconds, not before the timer starts.
            do {
                try await Task.sleep(until:deadline,clock:.continuous)
                while !Task.isCancelled,phase == .active,finished,
                      access.canOfferSupport,!access.busy,!access.thankingBuyer {
                    // Never take a drag, key-up or the closing tap of a sheet.
                    let idle = !showingHelp && !model.hasActiveContacts && heldKeyboard.ordered.isEmpty
                    if phoneVisit.consume(at:.now,state:access.state,available:access.canOfferSupport,idle:idle) {
                        indicatorTask?.cancel()
                        indicator=nil
                        model.send("release",0,0)
                        withAnimation(.easeOut(duration:reduceMotion ? 0.10:0.24)) {
                            showingReminder=true
                        }
                        return
                    }
                    try await Task.sleep(for:.milliseconds(100))
                }
            } catch {return} // The scene left the foreground.
            return
        }
        if eligible,checked,phase == .active,!Task.isCancelled,finished,!access.busy,!access.thankingBuyer,
           !showingHelp,access.canOfferSupport,
           Date().timeIntervalSince(now)<0.35,
           SupportReminders.shouldOffer(state:access.state,completed:savedCompletion,
                                        idle:!keyboardShown && contacts==model.contactSequence,now:now) {
            showingReminder=true
        }
    }
    @State private var step:GuidePage = {
        #if DEBUG && !PAD_STORE_DISTRIBUTION
        let arguments=ProcessInfo.processInfo.arguments
        guard PadAccess.allowsPreview,arguments.contains("--preview-onboarding") else{return .welcome}
        if arguments.contains("--preview-support-page"){return .support}
        if arguments.contains("--preview-gesture-practice") || arguments.contains("--preview-notification-gesture") || arguments.contains("--preview-four-finger-gesture") || arguments.contains("--preview-gesture-completion"){return .gestures}
        #endif
        return .welcome
    }()
    @State private var lastAdvance=Date.distantPast
    @State private var indicator:PadIndicatorKind?
    @State private var indicatorIdentity=UUID()
    @State private var indicatorTask:Task<Void,Never>?
    @State private var routeTask:Task<Void,Never>?
    @State private var previousRoute:String?
    private let heartbeat=Timer.publish(every:0.4,on:.main,in:.common).autoconnect()
    private func advance() {
        if visiblePage != .support && Date().timeIntervalSince(lastAdvance)<0.22{return}
        lastAdvance=Date()
        if visiblePage == .gestures && !previewOnboarding && !access.canOfferSupport {
            finishGuide()
            return
        }
        if visiblePage != .support {
            withAnimation(.easeInOut(duration:reduceMotion ? 0.36:0.78)){
                #if DEBUG && !PAD_STORE_DISTRIBUTION
                let pages=ProcessInfo.processInfo.arguments.contains("--preview-guide-pages")
                #else
                let pages=false
                #endif
                if let next=GuideCompletion.next(after:step,preview:previewOnboarding,previewPages:pages) {
                    step=next
                }
            }
            return
        }
        guard !access.busy else{return}
        finishGuide()
    }
    @MainActor private func finishGuide() {
        withAnimation(.easeInOut(duration:reduceMotion ? 0.36:0.78)){
            previousRoute=route
            completedThisLaunch=true
            if !previewOnboarding {
                if !isPhone && !savedCompletion && access.state == .free {SupportReminders.postpone(now:Date())}
                savedCompletion=true
                showingReminder=false
                access.dismissSupport()
            }
        }
    }
    @MainActor private func syncScreen() {
        UIApplication.shared.isIdleTimerDisabled = phase == .active && model.allowed && (finished || visiblePage == .gestures)
    }
    private var route:String {
        PadIndicatorPresentation.route(allowed:model.allowed,status:model.info)
    }
    private func present(_ kind:PadIndicatorKind) {
        guard finished,phase == .active else{return}
        indicatorTask?.cancel()
        indicatorIdentity=UUID()
        indicator=kind
        let lifetime=PadIndicatorPresentation.lifetime
        indicatorTask=Task{ @MainActor in
            try? await Task.sleep(for:.milliseconds(lifetime))
            guard !Task.isCancelled else{return}
            indicator=nil
        }
    }
    private func routeChanged() {
        guard finished,phase == .active else{return}
        routeTask?.cancel()
        routeTask=Task{ @MainActor in
            try? await Task.sleep(for:.milliseconds(260))
            guard !Task.isCancelled,phase == .active else{return}
            let current=route
            defer{previousRoute=current}
            guard let previousRoute,current != previousRoute else{return}
            let icon:String
            switch current{
            case "usb":icon="cable.connector"
            case "wifi":icon="wifi"
            case "bluetooth":icon="antenna.radiowaves.left.and.right"
            default:icon="link"
            }
            present(.route(connected:current != "offline",icon:icon))
        }
    }
    #if DEBUG && !PAD_STORE_DISTRIBUTION
    // Hit-test the actual window and activate only the local close button.
    // InputCheck never generates text or remote key events.
    @MainActor private func checkTrialLayout() async {
        guard ProcessInfo.processInfo.arguments.contains("--verify-input") else{return}
        for _ in 0..<40 {
            try? await Task.sleep(for:.milliseconds(250))
            if Task.isCancelled {return}
            if UIApplication.shared.applicationState == .active && finished && model.allowed {break}
        }
        print("INPUT_CHECK active=\(UIApplication.shared.applicationState == .active) ready=\(model.allowed) guideDone=\(finished) wired=\(model.info.contains("USB"))")
        guard UIApplication.shared.applicationState == .active,finished,model.allowed,!keyboardShown,
              let window=UIApplication.shared.connectedScenes.compactMap({$0 as? UIWindowScene})
                .filter({$0.activationState == .foregroundActive}).flatMap(\.windows)
                .first(where:{$0.isKeyWindow && $0.windowLevel == .normal}) else{return}
        let grid:[CGFloat]=[0.16,0.5,0.84]
        func padHits()->Int {
            grid.flatMap{x in grid.map{y in CGPoint(x:window.bounds.width*x,y:window.bounds.height*y)}}
                .filter{window.hitTest($0,with:nil) is TouchSurface}.count
        }
        let before=padHits()
        func surface(_ v:UIView)->PadKeyboardTouch.Surface? {
            if let found=v as? PadKeyboardTouch.Surface {return found}
            for sub in v.subviews {if let found=surface(sub){return found}}
            return nil
        }
        func sampleTransition() async -> [Int] {
            var positions=[Int]()
            for _ in 0..<15 {
                try? await Task.sleep(for:.milliseconds(34))
                guard !Task.isCancelled else {break}
                if let layer=surface(window)?.layer.presentation(),let root=window.layer.presentation() {
                    positions.append(Int(layer.convert(CGPoint.zero,to:root).y.rounded()))
                }
            }
            return positions
        }
        try? await Task.sleep(for:.milliseconds(750))
        guard !Task.isCancelled,phase == .active else{return}
        toggleKeyboard(true)
        let entering=await sampleTransition()
        try? await Task.sleep(for:.milliseconds(450))
        guard !Task.isCancelled,phase == .active else{return}
        print("INPUT_CHECK entering=\(entering)")
        func inspect(_ keyboard:PadKeyboardTouch.Surface)->Bool {
            let size=keyboard.bounds.size
            func center(_ r:CGRect)->CGPoint {
                let frame=KeyboardPhotoMap.local(r,in:size)
                return CGPoint(x:frame.midX,y:frame.midY)
            }
            func receiver(_ point:CGPoint)->UIView? {
                window.hitTest(keyboard.convert(point,to:window),with:nil)
            }
            let targets=KeyboardPhotoMap.targets
            let valid=targets.filter { key,rect in
                let point=center(rect)
                return receiver(point) === keyboard && KeyboardPhotoMap.hit(point,size:size)==key
            }.count
            let gap=CGPoint(x:2,y:2)
            let close=receiver(center(KeyboardPhotoMap.touchID)) === keyboard.hideKey
            let photo=KeyboardProductPhoto.cachedPhoto?.width ?? 0
            let frame=keyboard.convert(keyboard.bounds,to:window)
            print("INPUT_CHECK frame=\(frame) window=\(window.bounds.size) safe=\(window.safeAreaInsets)")
            print("INPUT_CHECK keys=\(valid)/\(targets.count) gapCaptured=\(receiver(gap) === keyboard) close=\(close) photo=\(photo) size=\(size)")
            let pad=window.hitTest(CGPoint(x:window.bounds.midX,y:window.bounds.maxY-26),with:nil)
            print("INPUT_CHECK below=\(pad is TouchSurface)")
            return close
        }
        if let keyboard=surface(window) {_=inspect(keyboard)}
        // Exercise a live orientation switch on a phone. Restore the starting
        // orientation before leaving InputCheck. No global settings are changed.
        var restore:UIInterfaceOrientationMask?
        let scene=window.windowScene
        if let scene,UIDevice.current.userInterfaceIdiom == .phone,
           max(window.bounds.width,window.bounds.height)>min(window.bounds.width,window.bounds.height)*1.7 {
            let orientation:UIInterfaceOrientation
            if #available(iOS 26.0,*) {orientation=scene.effectiveGeometry.interfaceOrientation}
            else {orientation=scene.interfaceOrientation}
            if orientation != .unknown {
                restore=UIInterfaceOrientationMask(rawValue:1<<orientation.rawValue)
                scene.requestGeometryUpdate(.iOS(interfaceOrientations:orientation.isPortrait ? .landscapeRight:.portrait)) {
                    print("INPUT_CHECK rotation skipped", $0.localizedDescription)
                }
            }
        }
        defer {if let restore {scene?.requestGeometryUpdate(.iOS(interfaceOrientations:restore))}}
        try? await Task.sleep(for:.milliseconds(1500))
        guard !Task.isCancelled,phase == .active else{return}
        if let current=surface(window) {_=inspect(current)}
        try? await Task.sleep(for:.seconds(9))
        guard !Task.isCancelled,phase == .active else{return}
        // A rotation, a route change or reopening can replace the UIKit view.
        // Test the live button at its current coordinates, never a stale view.
        if let current=surface(window),keyboardShown,inspect(current) {
            current.hideKey.sendActions(for:.touchUpInside)
            print("INPUT_CHECK localDismiss=\(!keyboardShown)")
        }
        let leaving=await sampleTransition()
        print("INPUT_CHECK leaving=\(leaving)")
        print("INPUT_CHECK pad=\(before)/9 afterClose=\(padHits())/9 hidden=\(surface(window)==nil)")
        if keyboardShown {toggleKeyboard(false)}
    }
    #endif
    var body:some Scene {
        WindowGroup {
            GeometryReader { geo in
                ZStack {
                    PhoneInputDeck(safe:geo.safeAreaInsets,
                        ready:finished && !showingHelp && !previewKeyboardLesson && model.allowed && phase == .active,
                        shown:finished && keyboardShown,held:Set(heldKeyboard.ordered),
                        model:model,edge:keyEdge,toggle:toggleKeyboard,release:releaseKeyboardKeys)
                    if !finished {
                        Introduction(stage:visiblePage,state:model.guideStatus,paired:model.wiredRegistered,rememberedHostID:model.rememberedHostID,connected:model.allowed,send:model.send,advance:advance,access:access,isPreview:previewOnboarding)
                            .id(visiblePage)
                            .transition(visiblePage == .support ? .opacity.animation(.easeOut(duration:reduceMotion ? 0.10:0.24)) : guideTransition(reduceMotion:reduceMotion))
                    }
                    #if DEBUG && !PAD_STORE_DISTRIBUTION
                    if finished && previewKeyboardLesson {
                        GesturePractice(connected:model.allowed,send:{_,_,_ in},done:{previewKeyboardLesson=false})
                    }
                    #endif
                    if let indicator,finished && !previewKeyboardLesson {
                        PadIndicator(kind:indicator).id(indicatorIdentity)
                    }
                }
                .onChange(of:geo.size.width>geo.size.height){ _,_ in
                    present(.orientation)
                }
            }
            .overlay(alignment:.topTrailing) {
                if offersHelp {
                    Button {showingHelp=true} label:{
                        Image(systemName:"info.circle").font(.system(size:19))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width:44,height:44).contentShape(Rectangle())
                    }.accessibilityLabel("使用帮助与隐私政策").padding(.trailing,8)
                }
            }
            .sheet(isPresented:$showingHelp) {PadHelp(access:access).preferredColorScheme(.dark)}
            .statusBarHidden(true).preferredColorScheme(.dark)
            .onAppear{
                previousRoute=route;model.start();syncScreen()
                DispatchQueue.global(qos:.userInitiated).async { _=KeyboardProductPhoto.cachedPhoto }
            }
            #if DEBUG && !PAD_STORE_DISTRIBUTION
            .task(id:phase) { if phase == .active {await checkTrialLayout()} }
            #endif
            .onDisappear{if keyboardShown {toggleKeyboard(false)};UIApplication.shared.isIdleTimerDisabled=false;indicatorTask?.cancel();routeTask?.cancel()}
            .task { if !previewOnboarding {await access.runStore()} }
            .task(id:phase) {await checkOnOpen()}
            .onChange(of:access.closeAfterUnlock) {_,close in
                if close,!showingHelp,!previewOnboarding,visiblePage == .support,!finished {
                    finishGuide()
                }
            }
            .onReceive(heartbeat){_ in
                if phase == .active {
                    model.send("heartbeat",0,0)
                    if keyboardShown && model.allowed {
                        // An idle keyboard is an explicit all-keys-up checkpoint.
                        model.send("keyboardVisible",1,heldKeyboard.ordered.isEmpty ? 1:0)
                    }
                }
            }
            .onChange(of:finished){_,value in if !value && keyboardShown {toggleKeyboard(false)};syncScreen()}
            .onChange(of:model.allowed){_,allowed in
                if !allowed && keyboardShown {toggleKeyboard(false)}
                syncScreen();routeChanged()
            }
            .onChange(of:model.info){_,_ in
                #if DEBUG && !PAD_STORE_DISTRIBUTION
                print("PAD_ROUTE transport=\(route) active=\(phase == .active) connected=\(model.allowed) inputEnabled=\(phase == .active && model.allowed && finished)")
                #endif
                routeChanged()
                if keyboardShown {
                    releaseKeyboardKeys()
                    if model.allowed {model.send("keyboardVisible",0,0);model.send("keyboardVisible",1,0)}
                }
            }
            .onChange(of:phase){_,new in
                switch new {
                case .active: model.start()
                case .inactive: model.sendContacts([]);model.send("release",0,0);if keyboardShown {toggleKeyboard(false)}
                case .background:
                    if isPhone {phoneVisit.enterBackground()} else {reminders.enterBackground(at:Date())}
                    if keyboardShown {toggleKeyboard(false)}
                    routeTask?.cancel();indicatorTask?.cancel();indicator=nil;model.stop()
                @unknown default: break
                }
                syncScreen()
            }
        }
    }
}

