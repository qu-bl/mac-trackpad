import SwiftUI
import StoreKit
import UIKit
import Combine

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
    func send(_ kind:String,_ x:Double,_ y:Double) {
        if allowed,let d=Wire.pack(kind,x,y) { if usbActive {link?.send(d)} else {radio?.sendFrame(d)} }
    }
}
struct PadView:UIViewRepresentable {
    let enabled:Bool
    let send:(String,Double,Double)->Void
    func makeUIView(context:Context)->TouchSurface {TouchSurface(frame:.zero)}
    func updateUIView(_ v:TouchSurface,context:Context) {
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
    private(set) var step:Step = .searching
    private var minimumElapsed=false
    var dwellMilliseconds:Int {
        switch step {
        case .searching,.connecting:2400
        case .established:2300
        case .remembered:5400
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
    var weight:Font.Weight = .black
    @ScaledMetric(relativeTo:.largeTitle) private var defaultSize:CGFloat=52
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start:Date?
    @State private var finished=false
    private var heading:some View {
        Text(text)
            .font(.system(size:min(104,defaultSize*size/52),weight:weight))
            .foregroundStyle(.white.opacity(isStrong ? 1:0.68))
            .shadow(color:.white.opacity(isStrong ? 0.65:0.22),radius:isStrong ? 11:5)
            .shadow(color:.white.opacity(isStrong ? 0.32:0),radius:24)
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

private enum CableCue:Equatable {
    case insert, seated, remove

    private func ease(_ value:Double)->Double {
        let x=min(1,max(0,value))
        return x*x*(3-2*x)
    }
    func insertion(at elapsed:Double,reducedMotion:Bool)->Double {
        if reducedMotion {return self == .seated ? 1:0}
        switch self {
        case .insert:
            let t=max(0,elapsed).truncatingRemainder(dividingBy:3.6)
            return ease((t-0.30)/1.10)*(1-ease((t-2.56)/0.78))
        case .seated:
            return 1
        case .remove:
            return 1-ease((elapsed-0.40)/0.85)
        }
    }
}

private struct ConnectionCableIllustration:View {
    let cue:CableCue
    var compact=false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start=Date()
    @State private var finished=false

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
        if reduceMotion || cue == .seated || finished {
            drawing(progress:cue.insertion(at:2,reducedMotion:reduceMotion))
        } else {
            TimelineView(.animation(minimumInterval:1.0/30)){clock in
                drawing(progress:cue.insertion(at:clock.date.timeIntervalSince(start),reducedMotion:false))
            }
            .task{
                guard cue == .remove else{return}
                try? await Task.sleep(for:.milliseconds(1340))
                guard !Task.isCancelled else{return}
                finished=true
            }
        }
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

private enum GuideCompletion {
    static func finished(persisted:Bool,preview:Bool,completedThisLaunch:Bool)->Bool {
        completedThisLaunch || (!preview && persisted)
    }
    static func tapAllowed(stage:Int,connectionReady:Bool,hasReadTime:Bool)->Bool {
        hasReadTime && (stage<2 || connectionReady)
    }
    static func manualDwellMilliseconds(stage:Int,reduceMotion:Bool)->Int {
        // The privacy page is manual: allow continuation as soon as its fade completes.
        stage==0 ? 1500:(reduceMotion ? 360:780)
    }
}

struct Introduction:View {
    let stage:Int
    let state:String
    let paired:Bool
    let rememberedHostID:String?
    let advance:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.scenePhase) private var scenePhase
    @State private var connection=ConnectionGuideSequence()
    @State private var hasReadTime=false
    @State private var welcomeVisible=false
    private struct DwellKey:Equatable{
        let step:ConnectionGuideSequence.Step
        let active:Bool
    }
    private var canAdvance:Bool{
        GuideCompletion.tapAllowed(stage:stage,connectionReady:connection.step == .ready,hasReadTime:hasReadTime)
    }
    private var repository:URL?{configuredURL("TouchPadSourceURL")}
    // This argument is only supplied by the local Xcode/USB preview launch.
    private var previewSourceCopy:Bool {
        ProcessInfo.processInfo.arguments.contains("--preview-published-source-copy")
    }
    private var sourceBlue:Color {Color(red:0.42,green:0.72,blue:1)}
    private var sourcePublished:Bool {
        repository != nil && (Bundle.main.object(forInfoDictionaryKey:"TouchPadSourcePublished") as? Bool == true)
    }
    private var sourceHeader:some View {
        HStack(alignment:.center,spacing:12){
            if let url=Bundle.main.url(forResource:"GitHub_Invertocat_White",withExtension:"png"),
               let githubMark=UIImage(contentsOfFile:url.path) {
                Image(uiImage:githubMark).renderingMode(.original).resizable()
                    .scaledToFit().frame(width:38,height:38)
                    .accessibilityLabel(Text("GitHub"))
            }
            GuideHeading(text:sourcePublished || previewSourceCopy ? "源代码已公开":"源代码待公开",size:49)
        }
    }
    private var freeCopy:some View {
        var copy=AttributedString("你可前往 GitHub 开源仓库自行构建安装。但你需每七天更新一次签名且手动维护版本，或你拥有（99美元/年）付费开发者账户自行发布到商店继续使用。")
        if let range=copy.range(of:"前往 GitHub 开源仓库"),repository != nil || previewSourceCopy {
            copy[range].foregroundColor=sourceBlue
            copy[range].font=Font.subheadline.bold()
            copy[range].underlineStyle = .single
            if let repository {copy[range].link=repository}
        }
        return Text(copy).font(.subheadline).tint(sourceBlue)
            .foregroundStyle(.white.opacity(0.67))
            .fixedSize(horizontal:false,vertical:true)
    }
    @State private var buyoutPrice:String?
    @State private var loadingBuyoutPrice=false
    @MainActor private func loadBuyoutPrice() async {
        guard stage==1,
              let id=Bundle.main.object(forInfoDictionaryKey:"TouchPadBuyoutProductID") as? String,
              !id.isEmpty else{return}
        buyoutPrice=nil
        loadingBuyoutPrice=true
        defer{loadingBuyoutPrice=false}
        do {
            let products=try await Product.products(for:[id])
            guard !Task.isCancelled,
                  let item=products.first(where:{$0.id==id && $0.type == .nonConsumable})
            else{return}
            buyoutPrice=item.displayPrice
        } catch {
            // Never substitute a static, guessed, or foreign-store price.
        }
    }
    private var support:URL? {
        guard let url=configuredURL("TouchPadSupportURL"),url.host?.lowercased()=="apps.apple.com" else{return nil}
        return url
    }
    private func configuredURL(_ name:String)->URL? {
        guard let value=Bundle.main.object(forInfoDictionaryKey:name) as? String,
              let url=URL(string:value),url.scheme=="https",let host=url.host,!host.isEmpty
        else{return nil}
        return url
    }
    private func updateConnection(elapsed:Bool=false) {
        guard stage==2,scenePhase == .active else{return}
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
    private var free:some View {
        VStack(spacing:9){
            GuideHeading(text:"免费",isStrong:false,size:33)
            freeCopy
        }.frame(maxWidth:.infinity,alignment:.top)
    }
    private var paid:some View {
        VStack(spacing:9){
            GuideHeading(text:"付费",size:33)
            detail("一劳永逸")
            Text("计划免费试用 1 天")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color(red:1,green:0.37,blue:0.41))
            Button{
                if let support {openURL(support)}
            } label:{
                VStack(spacing:5){
                    Text("一次性买断")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .shadow(color:.white.opacity(0.48),radius:7)
                    if let buyoutPrice{
                        Text(verbatim:buyoutPrice)
                            .font(.title2.weight(.black))
                            .foregroundStyle(.white)
                            .shadow(color:.white.opacity(0.56),radius:8)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Text(loadingBuyoutPrice ? "正在读取价格…":"暂未获取价格")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.54))
                    }
                }
                .padding(.horizontal,10).padding(.vertical,10)
                .frame(maxWidth:.infinity,minHeight:65)
                .background(RoundedRectangle(cornerRadius:17).fill(.white.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius:17).strokeBorder(.white.opacity(0.24),lineWidth:1))
                .shadow(color:.white.opacity(0.19),radius:10)
            }
            .buttonStyle(.plain)
            .disabled(support == nil)
            .accessibilityHint(Text(support == nil ? "付费入口尚未开放":"前往 App Store"))
        }.frame(maxWidth:.infinity,alignment:.top)
    }
    @ViewBuilder private func words(horizontal:Bool)->some View {
        if stage==0 {
            VStack(spacing:2){
                GuideHeading(text:"欢迎使用",size:70,glyphByGlyph:true)
                GuideHeading(text:"Mac触摸板",isStrong:false,size:50)
            }
        } else if stage==1 {
            VStack(spacing:22) {
                sourceHeader
                if dynamicType.isAccessibilitySize {
                    VStack(spacing:22){free;paid}
                } else {
                    HStack(alignment:.top,spacing:18){free;paid}
                }
            }
        } else {
            ZStack {
                let arrangement=horizontal
                    ? AnyLayout(HStackLayout(alignment:.center,spacing:25))
                    : AnyLayout(VStackLayout(alignment:.center,spacing:13))
                let connectionTitleSize:CGFloat=horizontal ? 30:35
                let cue:CableCue=connection.step == .searching ? .insert : (connection.step == .ready ? .remove : .seated)
                arrangement{
                    ConnectionCableIllustration(cue:cue,compact:horizontal)
                    VStack(spacing:13){
                        switch connection.step {
                        case .searching:
                            GuideHeading(text:"请先使用数据线连接到电脑",size:connectionTitleSize,weight:.semibold)
                        case .connecting:
                            GuideHeading(text:"正在连接",size:connectionTitleSize,weight:.semibold)
                            ConnectingDots()
                        case .established:
                            GuideHeading(text:"已建立连接",size:connectionTitleSize,weight:.semibold)
                        case .remembered:
                            GuideHeading(text:"已记住该设备",size:connectionTitleSize,weight:.semibold)
                            VStack(spacing:6){
                                detail("Mac 配对标识")
                                if let rememberedHostID {
                                    Text(verbatim:rememberedHostID)
                                        .font(.footnote.monospaced().weight(.medium))
                                        .foregroundStyle(.white.opacity(0.92))
                                        .fixedSize(horizontal:false,vertical:true)
                                }
                                detail("配对凭据：32 字节随机密钥，已存入此设备的钥匙串，用于自动重连。")
                            }
                        case .ready:
                            GuideHeading(text:"现在可以拔出数据线了",size:connectionTitleSize,weight:.semibold)
                            detail("可通过 Wi‑Fi 或蓝牙继续使用，也可以保留有线连接。推荐有线：更稳定、响应更快。")
                        }
                    }
                    .frame(maxWidth:horizontal ? 365:.infinity)
                }
                .id(connection.step)
                .transition(guideTransition(reduceMotion:reduceMotion))
            }
        }
    }
    var body:some View {
        GeometryReader { geo in
            let compact=geo.size.height<480
            let horizontal=geo.size.width>geo.size.height && !dynamicType.isAccessibilitySize
            ScrollView {
                VStack(spacing:compact ? 16:30){
                    words(horizontal:horizontal)
                    Text("点击任意位置继续")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.52))
                        .opacity(canAdvance ? 1:0)
                        .allowsHitTesting(canAdvance)
                        .accessibilityHidden(!canAdvance)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction{if canAdvance{advance()}}
                }
                .opacity(stage==0 && !welcomeVisible ? 0:1)
                .multilineTextAlignment(.center)
                .frame(maxWidth:stage==2 && horizontal ? 660:540)
                .frame(minHeight:max(1,geo.size.height-(compact ? 30:48)),alignment:.center)
                .padding(.horizontal,20).padding(.vertical,compact ? 15:24)
                .frame(maxWidth:.infinity)
                .contentShape(Rectangle())
                .onTapGesture{if canAdvance{advance()}}
            }
            .scrollIndicators(.hidden)
        }
        .task { await loadBuyoutPrice() }
        .onChange(of:state){_,_ in updateConnection()}
        .onChange(of:paired){_,_ in updateConnection()}
        .task(id:DwellKey(step:connection.step,active:scenePhase == .active)){
            guard scenePhase == .active else{return}
            if stage<2 {
                if stage==0 && !welcomeVisible {
                    try? await Task.sleep(for:.milliseconds(50))
                    guard !Task.isCancelled else{return}
                    withAnimation(.easeInOut(duration:reduceMotion ? 0.36:0.78)){welcomeVisible=true}
                }
                guard !hasReadTime else{return}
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

private enum PadIndicatorKind:Equatable {
    case orientation(horizontal:Bool)
    case route(connected:Bool,icon:String)
}

private struct PadIndicator:View {
    let kind:PadIndicatorKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown=false
    private var symbol:String {
        switch kind {
        case .orientation: "arrow.right"
        case .route(let connected,let icon): connected ? icon:"xmark.circle"
        }
    }
    private var degrees:Double {
        switch kind {
        case .orientation(let horizontal): (shown || reduceMotion) ? (horizontal ? 0:90):(horizontal ? 90:0)
        default:0
        }
    }
    var body:some View {
        Image(systemName:symbol)
            .font(.system(size:116,weight:.heavy))
            .foregroundStyle(.white)
            .shadow(color:.white.opacity(0.55),radius:18)
            .rotationEffect(.degrees(degrees))
            .scaleEffect(reduceMotion || shown ? 1:0.84)
            .opacity(shown ? 0.93:0)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task{
                try? await Task.sleep(for:.milliseconds(40))
                guard !Task.isCancelled else{return}
                withAnimation(.easeInOut(duration:reduceMotion ? 0.24:0.50)){shown=true}
                try? await Task.sleep(for:.milliseconds(850))
                guard !Task.isCancelled else{return}
                withAnimation(.easeInOut(duration:0.54)){shown=false}
            }
    }
}

@main struct MinimalTouchPhone:App {
    @StateObject var model=PhoneModel()
    @Environment(\.scenePhase) var phase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @AppStorage("didFinishPhoneOnboarding_v1") private var savedCompletion=false
    @State private var completedThisLaunch=false
    private let previewOnboarding=ProcessInfo.processInfo.arguments.contains("--preview-onboarding")
    private var finished:Bool{
        GuideCompletion.finished(persisted:savedCompletion,preview:previewOnboarding,completedThisLaunch:completedThisLaunch)
    }
    @State private var step=0
    @State private var lastAdvance=Date.distantPast
    @State private var indicator:PadIndicatorKind?
    @State private var indicatorIdentity=UUID()
    @State private var indicatorTask:Task<Void,Never>?
    @State private var routeTask:Task<Void,Never>?
    @State private var previousRoute:String?
    private let heartbeat=Timer.publish(every:0.4,on:.main,in:.common).autoconnect()
    private func advance() {
        if Date().timeIntervalSince(lastAdvance)<0.22{return}
        lastAdvance=Date()
        withAnimation(.easeInOut(duration:reduceMotion ? 0.36 : 0.78)) {
            if step<2 {step+=1}
            else {
                previousRoute=route
                completedThisLaunch=true
                if !previewOnboarding {savedCompletion=true}
            }
        }
    }
    @MainActor private func syncScreen() {
        UIApplication.shared.isIdleTimerDisabled = phase == .active && model.allowed
    }
    private var route:String {
        guard model.allowed else{return "offline"}
        if model.info.contains("USB"){return "usb"}
        if model.info.localizedCaseInsensitiveContains("Wi-Fi") ||
            model.info.localizedCaseInsensitiveContains("WiFi"){return "wifi"}
        if model.info.contains("蓝牙") ||
            model.info.localizedCaseInsensitiveContains("Bluetooth"){return "bluetooth"}
        return "radio"
    }
    private func present(_ kind:PadIndicatorKind) {
        guard finished,phase == .active else{return}
        indicatorTask?.cancel()
        indicatorIdentity=UUID()
        indicator=kind
        indicatorTask=Task{ @MainActor in
            try? await Task.sleep(for:.milliseconds(1550))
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
    var body:some Scene {
        WindowGroup {
            GeometryReader { geo in
                ZStack {
                    PadView(enabled:finished && model.allowed && phase == .active,send:model.send)
                        .ignoresSafeArea(.all)
                        .background(Color.black.ignoresSafeArea(.all))
                    if !finished {
                        Introduction(stage:step,state:model.guideStatus,paired:model.wiredRegistered,rememberedHostID:model.rememberedHostID,advance:advance)
                            .id(step)
                            .transition(guideTransition(reduceMotion:reduceMotion))
                    }
                    if let indicator,finished {
                        PadIndicator(kind:indicator).id(indicatorIdentity)
                    }
                }
                .onChange(of:geo.size.width>geo.size.height){ _,horizontal in present(.orientation(horizontal:horizontal))}
            }
            .statusBarHidden(true).preferredColorScheme(.dark)
            .onAppear{previousRoute=route;model.start();syncScreen()}
            .onDisappear{UIApplication.shared.isIdleTimerDisabled=false;indicatorTask?.cancel();routeTask?.cancel()}
            .onReceive(heartbeat){_ in if phase == .active {model.send("heartbeat",0,0)}}
            .onChange(of:model.allowed){_,_ in syncScreen();routeChanged()}
            .onChange(of:model.info){_,_ in routeChanged()}
            .onChange(of:phase){_,new in
                switch new {
                case .active: model.start()
                case .inactive: model.send("release",0,0)
                case .background: routeTask?.cancel();indicatorTask?.cancel();indicator=nil;model.stop()
                @unknown default: break
                }
                syncScreen()
            }
        }
    }
}

