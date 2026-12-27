import Foundation
import SwiftUI
import ImageIO
#if os(iOS)
import UIKit
#endif

struct PadKey:Hashable, Identifiable {
    let code:Int, title:String, size:CGFloat
    let flag:Int
    var id:Int {code}
    init(_ code:Int,_ title:String,_ size:CGFloat=1,_ flag:Int=0){self.code=code;self.title=title;self.size=size;self.flag=flag}
    static let rows:[[Self]] = [
        [.init(53,"esc",1.36),.init(122,"F1"),.init(120,"F2"),.init(99,"F3"),.init(118,"F4"),.init(96,"F5"),.init(97,"F6"),.init(98,"F7"),.init(100,"F8"),.init(101,"F9"),.init(109,"F10"),.init(103,"F11"),.init(111,"F12")],
        [.init(50,"`"),.init(18,"1"),.init(19,"2"),.init(20,"3"),.init(21,"4"),.init(23,"5"),.init(22,"6"),.init(26,"7"),.init(28,"8"),.init(25,"9"),.init(29,"0"),.init(27,"−"),.init(24,"="),.init(51,"⌫",1.46)],
        [.init(48,"⇥",1.36),.init(12,"Q"),.init(13,"W"),.init(14,"E"),.init(15,"R"),.init(17,"T"),.init(16,"Y"),.init(32,"U"),.init(34,"I"),.init(31,"O"),.init(35,"P"),.init(33,"["),.init(30,"]"),.init(42,"\\",1.1)],
        [.init(57,"⇪",1.56),.init(0,"A"),.init(1,"S"),.init(2,"D"),.init(3,"F"),.init(5,"G"),.init(4,"H"),.init(38,"J"),.init(40,"K"),.init(37,"L"),.init(41,";"),.init(39,"'"),.init(36,"↵",1.9)],
        [.init(56,"⇧",1.85,1),.init(6,"Z"),.init(7,"X"),.init(8,"C"),.init(9,"V"),.init(11,"B"),.init(45,"N"),.init(46,"M"),.init(43,","),.init(47,"."),.init(44,"/"),.init(60,"⇧",1.7,1),.init(126,"↑",0.9)],
        [.init(59,"⌃",1.15,2),.init(58,"⌥",1.15,4),.init(55,"⌘",1.32,8),.init(49,"空格",5.14),.init(54,"⌘",1.32,8),.init(61,"⌥",1.12,4),.init(123,"←"),.init(125,"↓"),.init(124,"→")]
    ]
    // Local action only. Never emit a negative key code on the wire.
    static let globe=PadKey(-1,"切换输入法")
    var accessibleName:String {
        switch code {
        case 49:"空格";case 36:"回车";case 51:"退格";case 48:"Tab";case 56,60:"Shift"
        case 54,55:"Command";case 58,61:"Option";case 59:"Control";default:title
        }
    }
    static let byCode=Dictionary(uniqueKeysWithValues:rows.joined().map{($0.code,$0)})
    static let allowed=Set(byCode.keys)
    static func decode(_ x:Double,_ y:Double)->(Int,Int)?{
        guard x.isFinite,y.isFinite,x.rounded()==x,y.rounded()==y,
            (0...127).contains(x),(0...15).contains(y),allowed.contains(Int(x))
        else{return nil};return(Int(x),Int(y))
    }
}
struct PadHeldKeys {
    private(set) var ordered=[Int]()
    var modifiers:Int { ordered.reduce(0){ $0 | (PadKey.byCode[$1]?.flag ?? 0) } }
    var repeatKey:Int? {
        guard let key=ordered.last(where:{PadKey.byCode[$0]?.flag == 0}),
              Self.canRepeat(key) else{return nil}
        // A held shortcut such as Cmd-W must not close multiple documents.
        if modifiers & (2|8) != 0 && !(123...126).contains(key) {return nil}
        return key
    }
    static func canRepeat(_ key:Int)->Bool {
        guard PadKey.byCode[key]?.flag == 0 else{return false}
        return ![53,57,122,120,99,118,96,97,98,100,101,109,103,111].contains(key)
    }
    @discardableResult mutating func press(_ code:Int)->Bool {
        guard PadKey.allowed.contains(code),!ordered.contains(code) else{return false}
        ordered.append(code)
        return true
    }
    @discardableResult mutating func release(_ code:Int)->Bool {
        guard let at=ordered.firstIndex(of:code) else{return false}
        ordered.remove(at:at)
        return true
    }
}

// One contact keeps its original key until lift, even when a finger slides.
// Only the first press and final release for the same key cross the link.
struct PadKeyContacts<ID:Hashable> {
    private var owners=[ID:PadKey]()
    private(set) var held=[PadKey]()
    mutating func begin(_ contacts:[(ID,PadKey)])->[PadKey] {
        var pressed=[PadKey]()
        for (id,key) in contacts.sorted(by:{$0.1.flag != 0 && $1.1.flag == 0}) {
            guard owners[id]==nil else{continue}
            owners[id]=key
            if !held.contains(key) { held.append(key);pressed.append(key) }
        }
        return pressed
    }
    mutating func end(_ ids:[ID])->[PadKey] {
        for id in ids {owners.removeValue(forKey:id)}
        let released=held.reversed().filter{!owners.values.contains($0)}
        held.removeAll{released.contains($0)}
        return released.sorted{$0.flag == 0 && $1.flag != 0}
    }
    mutating func clear()->[PadKey] { end(Array(owners.keys)) }
}

#if os(iOS)
struct PhoneKeyboard:View {
    let held:Set<Int>
    let edge:(PadKey,Bool)->Void
    let dismiss:()->Void
    @State private var globeDown=false
    @State private var dismissDown=false
    var body:some View {
        KeyboardProductPhoto(pressed:globeDown ? held.union([PadKey.globe.code]):held,
                             dismissPressed:dismissDown)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .overlay {
                PadKeyboardTouch(edge:{ key,down in
                    if key == .globe {globeDown=down}
                    edge(key,down)
                },dismiss: dismiss,highlight: {dismissDown=$0})
            }
    }
}

struct PadKeyboardTouch:UIViewRepresentable {
    let edge:(PadKey,Bool)->Void
    let dismiss:()->Void
    let highlight:(Bool)->Void
    final class HideKey:UIButton {
        var highlight:((Bool)->Void)?
        override var isHighlighted:Bool {
            didSet {if oldValue != isHighlighted {highlight?(isHighlighted)}}
        }
    }
    final class KeyElement:UIAccessibilityElement {
        var activate:(()->Void)?
        override func accessibilityActivate()->Bool {
            guard let activate else{return false}
            activate()
            return true
        }
    }
    final class Surface:UIView {
        var edge:((PadKey,Bool)->Void)?
        var dismiss:(()->Void)?
        let hideKey=HideKey(frame:.zero)
        override init(frame:CGRect) {
            super.init(frame:frame)
            backgroundColor = .clear
            isMultipleTouchEnabled=true
            isAccessibilityElement=false
            hideKey.accessibilityLabel="收起键盘"
            hideKey.accessibilityIdentifier="phone.keyboard.dismiss"
            hideKey.isExclusiveTouch=false
            hideKey.addTarget(self,action:#selector(closeKeyboard),for:.touchUpInside)
            addSubview(hideKey)
        }
        required init?(coder:NSCoder) {nil}
        @objc private func closeKeyboard() {
            // This button is local. End every held key before collapsing the panel.
            cancel()
            dismiss?()
        }
        private func updateAccessibility(){
            var items=[Any]()
            for (key,rect) in KeyboardPhotoMap.targets {
                let element=KeyElement(accessibilityContainer:self)
                element.accessibilityLabel=key.accessibleName
                element.accessibilityTraits = .button
                element.accessibilityFrameInContainerSpace=KeyboardPhotoMap.local(rect,in:bounds.size)
                element.activate={ [weak self] in self?.edge?(key,true);self?.edge?(key,false) }
                items.append(element)
                if key.code==111 {items.append(hideKey)}
            }
            accessibilityElements=items
        }
        private var contacts=PadKeyContacts<ObjectIdentifier>()
        private var lastSize=CGSize.zero
        override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent?) {
            let hits=touches.sorted{$0.timestamp<$1.timestamp}.compactMap { t -> (ObjectIdentifier,PadKey)? in
                guard let key=KeyboardPhotoMap.hit(t.location(in:self),size:bounds.size) else{return nil}
                return (ObjectIdentifier(t),key)
            }
            for key in contacts.begin(hits) {edge?(key,true)}
        }
        override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent?) {}
        override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent?) {
            for key in contacts.end(touches.map(ObjectIdentifier.init)) {edge?(key,false)}
        }
        override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent?) {
            touchesEnded(touches,with:event)
        }
        func cancel(){for key in contacts.clear() {edge?(key,false)}}
        override func layoutSubviews(){
            super.layoutSubviews()
            guard lastSize != bounds.size else{return}
            cancel()
            lastSize=bounds.size
            hideKey.frame=KeyboardPhotoMap.local(KeyboardPhotoMap.dismissTarget,in:bounds.size)
            updateAccessibility()
        }
        override func didMoveToWindow(){
            super.didMoveToWindow()
            if window==nil {cancel()}
        }
    }
    func makeUIView(context:Context)->Surface {
        Surface(frame:.zero)
    }
    func updateUIView(_ view:Surface,context:Context) {
        view.edge=edge
        view.dismiss=dismiss
        view.hideKey.highlight=highlight
    }
    static func dismantleUIView(_ view:Surface,coordinator:()){view.cancel()}
}
#endif

enum PadHold {
    enum Voice {case start, finish, cancel}
    static let keyboard = 10
    static let voice = 5
    static let holdDelay = 0.42
    static let maxTravel = 18.0
    static func accepts(peak:Int,active:Int,overlap:Double,travel:Double)->Bool {
        (peak==keyboard || peak==voice) && active==peak && overlap>=holdDelay && travel<=maxTravel
    }
}
struct PadKeyboardGrid:View {
    // Draw at the display's backing scale with the same map used for touch and masks.
    let scale:CGFloat
    private static let shifted:[Int:String] = [
        50:"~",18:"!",19:"@",20:"#",21:"$",23:"%",22:"^",26:"&",28:"*",25:"(",29:")",
        27:"_",24:"+",33:"{",30:"}",42:"|",41:":",39:"\"",43:"<",47:">",44:"?"
    ]
    private static let modifiers=[59:"control",58:"option",61:"option",54:"command",55:"command"]
    @ViewBuilder private func legend(_ key:PadKey)->some View {
        if key == .globe {
            Image(systemName:"globe").font(.system(size:27*scale))
        } else if let top=Self.shifted[key.code] {
            VStack(spacing:0) {
                Text(verbatim:top)
                Text(verbatim:key.title)
            }.font(.system(size:20*scale,weight:.medium))
        } else if let modifier=Self.modifiers[key.code] {
            VStack(spacing:3*scale){
                Text(verbatim:key.title).font(.system(size:22*scale,weight:.medium))
                Text(verbatim:modifier).font(.system(size:12*scale,weight:.medium))
            }
        } else if key.code != 49 {
            Text(verbatim:key.title).font(.system(size:(key.title.count>1 ? 18:28)*scale,weight:.medium))
        }
    }
    var body:some View {
        let crop=KeyboardPhotoMap.crop
        let base=RoundedRectangle(cornerRadius:41*scale,style:.continuous)
        ZStack(alignment:.topLeading) {
            base.fill(LinearGradient(colors:[Color(white:0.94),Color(white:0.79),Color(white:0.87)],
                                     startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(base.strokeBorder(.white.opacity(0.66),lineWidth:1.6*scale))
            ForEach(KeyboardPhotoMap.targets.map{$0.0}) {key in
                let rect=key == .globe ? KeyboardPhotoMap.globe : KeyboardPhotoMap.key(key.code)!
                let small=rect.height<40
                let cap=RoundedRectangle(cornerRadius:(small ? 5:8)*scale,style:.continuous)
                cap.fill(LinearGradient(colors:[Color(white:0.998),Color(white:0.953)],startPoint:.top,endPoint:.bottom))
                    .overlay(cap.strokeBorder(.white.opacity(0.82),lineWidth:1.2*scale))
                    .shadow(color:.black.opacity(0.29),radius:1.15*scale,y:1.9*scale)
                    .overlay{legend(key).foregroundStyle(Color(white:0.26))}
                    .frame(width:rect.width*scale,height:(rect.height-(small ? 1.7:0))*scale)
                    .position(x:(rect.midX-crop.minX)*scale,y:(rect.midY-crop.minY)*scale)
            }
            let spare=KeyboardPhotoMap.touchID
            RoundedRectangle(cornerRadius:9*scale,style:.continuous)
                .fill(Color(white:0.96))
                .overlay{Circle().fill(Color(white:0.86)).frame(width:42*scale,height:42*scale)}
                .frame(width:spare.width*scale,height:spare.height*scale)
                .position(x:(spare.midX-crop.minX)*scale,y:(spare.midY-crop.minY)*scale)
        }
        .frame(width:crop.width*scale,height:crop.height*scale)
        .allowsHitTesting(false)
    }
}

#if os(macOS)
import AppKit
import SceneKit

enum DeskDeviceViewAngle {
    static let cameraY:CGFloat=5.9
    static let cameraZ:CGFloat=14
    static let aimZ:CGFloat=0.22
    static let rearInclination:CGFloat=atan2(cameraY,cameraZ-aimZ)
    static func verticalScale(forDeckSlope slope:CGFloat)->CGFloat {
        cos(rearInclination)-slope*sin(rearInclination)
    }
    // The compact keyboard is a shallow wedge; its estimated 7.5mm rise
    // across 115mm is used only for projecting the reference image.
    static let keyboardProjection=verticalScale(forDeckSlope:7.5/115)
}

enum RemotePointerModifierPolicy {
    static func flags(for event:CGEventType,with incoming:CGEventFlags,remoteCommandHeld:Bool=false,remoteMods:Int=0)->CGEventFlags {
        var flags=incoming
        switch event {
        case .leftMouseDown,.leftMouseUp,.leftMouseDragged:
            // Primary clicks must not inherit the synthetic Look Up chord.
            flags.remove(.maskControl)
            if remoteCommandHeld {flags.insert(.maskCommand)}
            else {flags.remove(.maskCommand)}
        default:break
        }
        if remoteMods&1 != 0 {flags.insert(.maskShift)}
        if remoteMods&2 != 0 {flags.insert(.maskControl)}
        if remoteMods&4 != 0 {flags.insert(.maskAlternate)}
        if remoteMods&8 != 0 {flags.insert(.maskCommand)}
        return flags
    }
}

enum MacSectionMetrics {
    static let board:CGFloat=202
    static func connectionLine(route:String,device:String)->String {
        "已通过 "+route.replacingOccurrences(of:"Wi‑Fi",with:"Wi-Fi")+" 连接到 "+device
    }
    static let devices:CGFloat=118
    static let compactWidth:CGFloat=296
    static let wideWidth:CGFloat=564
    static func width(_ progress:CGFloat)->CGFloat {compactWidth+(wideWidth-compactWidth)*progress}
    static func height(_ keys:Bool,_ list:Bool)->CGFloat {board+(list ? devices:0)}
    static func listHeight(_ shown:Bool,top:CGFloat,screenBottom:CGFloat,preferred:CGFloat=devices)->CGFloat {
        shown ? min(preferred,max(0,top-screenBottom-board)):0
    }
    static func controllerRowsHeight(_ count:Int)->CGFloat {
        let bounded=min(4,max(1,count))
        return CGFloat(bounded)*27+CGFloat(bounded-1)*3
    }
    static func controllerHeight(_ count:Int,hasMessage:Bool)->CGFloat {
        1+16+controllerRowsHeight(count)+8+16+(hasMessage ? 31:0)
    }
    static func frameBelow(top:CGFloat,x:CGFloat,width:CGFloat,extra:CGFloat)->CGRect {
        let height=board+extra
        return CGRect(x:x,y:top-height,width:width,height:height)
    }
    static let trackpadPhotoSource=CGRect(x:56,y:208,width:1089,height:784)
    static let trackpadPhotoWidth:CGFloat=220
    static let deviceCenterY:CGFloat=board/2
    static var trackpadPhotoHeight:CGFloat {trackpadPhotoWidth*trackpadPhotoSource.height/trackpadPhotoSource.width}
    static var keyboardPhotoHeight:CGFloat {keyboardWidth*KeyboardPhotoMap.crop.height/KeyboardPhotoMap.crop.width}
    static var pairedBoardScale:CGFloat {keyboardPhotoHeight/trackpadPhotoHeight}
    static func boardScale(_ progress:CGFloat)->CGFloat {1-(1-pairedBoardScale)*progress}
    static func boardCenter(_ progress:CGFloat)->CGFloat {148-35*progress}
    static let keyboardWidth:CGFloat=316
    static func keyboardCenter(_ progress:CGFloat)->CGFloat {width(progress)+keyboardWidth/2-(keyboardWidth+22)*progress}
    static func smooth(_ t:CGFloat)->CGFloat {
        let p=min(1,max(0,t))
        return p*p*(3-2*p)
    }
    static func showcaseSpring(_ fraction:CGFloat)->CGFloat {
        let p=min(1,max(0,fraction))
        let damping:CGFloat=0.77
        let w=sqrt(1-damping*damping),t:CGFloat=9*p
        let response=1-exp(-damping*t)*(cos(w*t)+(damping/w)*sin(w*t))
        return response+(1-response)*smooth((p-0.77)/0.23)
    }
    static func keyboardTravel(from source:CGFloat,to target:CGFloat,at t:CGFloat)->CGFloat {
        let p=min(1,max(0,t))
        if p==0 {return source}
        if p==1 {return target}
        if target>source {
            // Give the visible keyboard a readable arrival and keep its rebound
            // separate from the smooth native window edge.
            let damping:CGFloat=0.62
            let w=sqrt(1-damping*damping), time=8.9*p
            let response=1-exp(-damping*time)*(cos(w*time)+(damping/w)*sin(w*time))
            let tuned=response+(1-response)*smooth((p-0.77)/0.23)
            return source+(target-source)*tuned
        }
        if target<source {
            let recoil:CGFloat=source>=0.96 ? 0.058:0
            let beat:CGFloat=0.24
            if p<beat {return source+recoil*smooth(p/beat)}
            let progress=smooth((p-beat)/(1-beat))
            return target+(source+recoil-target)*(1-progress)
        }
        return target
    }
    static func trackpadTravel(from source:CGFloat,to target:CGFloat,at t:CGFloat)->CGFloat {
        let p=min(1,max(0,t))
        if p==0 {return source}
        if p==1 {return target}
        guard target<source else {return keyboardTravel(from:source,to:target,at:p)}
        // A short compression as the keyboard starts retreating, followed by a
        // damped stretch past the trackpad's original width and back to rest.
        let beat:CGFloat=0.24
        let anticipation:CGFloat=source>=0.96 ? 0.058:0
        if p<beat {return source+anticipation*smooth(p/beat)}
        let spring=keyboardTravel(from:0,to:1,at:(p-beat)/(1-beat))
        return target+(source+anticipation-target)*(1-spring)*((spring>1) ? 0.74:1)
    }
    static func trackpadCenter(_ travel:CGFloat)->CGFloat {
        boardCenter(min(1,max(0,travel)))-56*max(0,travel-1)+32*max(0,-travel)
    }
    static func slidingKeyboardCenter(motion:CGFloat,board:CGFloat?=nil,layout:CGFloat=1)->CGFloat {
        let preferred=wideWidth-22-keyboardWidth/2+(1-motion)*210
        guard let board else{return preferred}
        let clearance=trackpadCenter(board)+229*boardScale(layout)/2+8+keyboardWidth/2
        let blend=max(0,8-abs(preferred-clearance))
        return max(preferred,clearance)+blend*blend/32
    }
}

struct MacKeyboardHardware: NSViewRepresentable {
    let pressed:Set<Int>
    final class Coordinator {
        var keys=[Int:SCNMaterial]()
        var previous=Set<Int>()
    }
    func makeCoordinator()->Coordinator{Coordinator()}
    func makeNSView(context:Context)->SCNView{
        let view=SCNView(); let scene=SCNScene()
        view.scene=scene;view.backgroundColor = .clear;view.rendersContinuously=false
        view.antialiasingMode = .multisampling4X
        let camera=SCNNode();camera.camera=SCNCamera();camera.camera?.usesOrthographicProjection=true
        camera.camera?.orthographicScale=4.0
        camera.position=SCNVector3(0,16,7);camera.look(at:.init(0,0,0))
        scene.rootNode.addChildNode(camera);view.pointOfView=camera
        let ambient=SCNNode();ambient.light=SCNLight();ambient.light?.type = .ambient;ambient.light?.intensity=410
        scene.rootNode.addChildNode(ambient)
        let light=SCNNode();light.light=SCNLight();light.light?.type = .omni;light.light?.intensity=630
        light.position=SCNVector3(-4,11,6);scene.rootNode.addChildNode(light)
        func box(_ w:CGFloat,_ h:CGFloat,_ l:CGFloat,_ r:CGFloat,_ color:NSColor,_ at:SCNVector3)->(SCNNode,SCNMaterial) {
            let geometry=SCNBox(width:w,height:h,length:l,chamferRadius:r)
            let m=SCNMaterial();m.diffuse.contents=color;m.roughness.contents=0.58
            geometry.materials=[m]
            let node=SCNNode(geometry:geometry);node.position=at;scene.rootNode.addChildNode(node)
            return(node,m)
        }
        _=box(15.8,0.28,5.9,0.16,NSColor(white:0.71,alpha:1),.init(0,0,0))
        _=box(15.60,0.10,5.73,0.10,NSColor(white:0.84,alpha:1),.init(0,0.16,0))
        for (index,row) in PadKey.rows.enumerated() {
            let gap:CGFloat=0.071
            let width:CGFloat=15.09
            let units=row.reduce(CGFloat(0)){$0+$1.size}
            let unit=(width-gap*CGFloat(row.count-1))/units
            var x = -width/2
            for key in row {
                let w=unit*key.size,z = -2.42+CGFloat(index)*0.92
                let (node,m)=box(w,0.16,0.79,0.08,.init(white:0.98,alpha:1),.init(x+w/2,0.245,z))
                context.coordinator.keys[key.code]=m
                if key.code != 49 {
                    let text=SCNText(string:key.title,extrusionDepth:0)
                    text.font=NSFont.systemFont(ofSize:1,weight:.semibold)
                    text.flatness=0.18
                    let t=SCNMaterial();t.lightingModel = .constant;t.diffuse.contents=NSColor(white:0.16,alpha:1);text.materials=[t]
                    let glyph=SCNNode(geometry:text)
                    let (lo,hi)=text.boundingBox
                    glyph.pivot=SCNMatrix4MakeTranslation((lo.x+hi.x)/2,(lo.y+hi.y)/2,0)
                    glyph.eulerAngles.x = -.pi/2
                    glyph.scale=SCNVector3(0.21,0.21,0.21);glyph.position=SCNVector3(0,0.085,0)
                    node.addChildNode(glyph)
                }
                x+=w+gap
            }
        }
        return view
    }
    func updateNSView(_ view:SCNView,context:Context){
        let c=context.coordinator
        guard c.previous != pressed else{return}
        for p in c.previous.subtracting(pressed) {c.keys[p]?.emission.contents=NSColor.black}
        for k in pressed.subtracting(c.previous) {c.keys[k]?.emission.contents=NSColor(red:0.14,green:0.57,blue:0.97,alpha:1)}
        c.previous=pressed
        view.setNeedsDisplay(view.bounds)
    }
}
#endif

enum KeyboardPhotoMap {
    static let crop=CGRect(x:29,y:362,width:1142,height:477)
    static let globe=CGRect(x:44,y:757,width:67,height:65)
    static let touchID=CGRect(x:1088,y:381,width:68,height:65)
    // The local control includes the top and right bezels, stopping at the
    // half-gap to F12 and Delete. It is never part of PadKey.allowed.
    static let dismissTarget=CGRect(x:touchID.minX-5,y:crop.minY,
        width:crop.maxX-touchID.minX+5,height:touchID.maxY+5-crop.minY)
    static func local(_ rect:CGRect,in size:CGSize)->CGRect {
        let sx=size.width/crop.width,sy=size.height/crop.height
        return CGRect(x:(rect.minX-crop.minX)*sx,y:(rect.minY-crop.minY)*sy,
                      width:rect.width*sx,height:rect.height*sy)
    }
    static let targets:[(PadKey,CGRect)]=PadKey.rows.joined().compactMap { cap in
        key(cap.code).map{(cap,$0)}
    } + [(.globe,globe)]
    static func hit(_ point:CGPoint,size:CGSize)->PadKey? {
        guard size.width>0,size.height>0,CGRect(origin:.zero,size:size).contains(point) else{return nil}
        let p=CGPoint(x:crop.minX+point.x*crop.width/size.width,y:crop.minY+point.y*crop.height/size.height)
        guard !dismissTarget.contains(p) else{return nil}
        var nearest:PadKey?
        var distance:CGFloat=9
        for (cap,r) in targets {
            if r.contains(p) {return cap}
            let d=hypot(max(0,r.minX-p.x,p.x-r.maxX),max(0,r.minY-p.y,p.y-r.maxY))
            if d<distance {distance=d;nearest=cap}
        }
        return nearest
    }
    // Bounds measured on Apple's 1200px ANSI product photo, top-left coordinates.
    static func key(_ code:Int)->CGRect? {
        func uniform(_ codes:[Int],x:CGFloat,y:CGFloat,w:CGFloat=67,h:CGFloat=65)->CGRect? {
            guard let i=codes.firstIndex(of:code) else{return nil}
            return CGRect(x:x+CGFloat(i)*77.3,y:y,width:w,height:h)
        }
        switch code {
        case 53:return CGRect(x:44,y:381,width:106,height:65)
        case 51:return CGRect(x:1050,y:456,width:106,height:65)
        case 48:return CGRect(x:44,y:531,width:106,height:65)
        case 57:return CGRect(x:44,y:607,width:126,height:64)
        case 36:return CGRect(x:1031,y:607,width:125,height:64)
        case 56:return CGRect(x:44,y:682,width:164,height:65)
        case 60:return CGRect(x:992,y:682,width:164,height:65)
        case 59:return CGRect(x:122,y:757,width:67,height:65)
        case 58:return CGRect(x:199,y:757,width:67,height:65)
        case 55:return CGRect(x:276,y:757,width:87,height:65)
        case 49:return CGRect(x:373,y:757,width:377,height:65)
        case 54:return CGRect(x:760,y:757,width:86,height:65)
        case 61:return CGRect(x:856,y:757,width:67,height:65)
        case 123:return CGRect(x:934,y:757,width:67,height:65)
        case 126:return CGRect(x:1011,y:757,width:67,height:32)
        case 125:return CGRect(x:1011,y:789,width:67,height:33)
        case 124:return CGRect(x:1088,y:757,width:68,height:65)
        default:
            return uniform([122,120,99,118,96,97,98,100,101,109,103,111],x:160,y:381)
                ?? uniform([50,18,19,20,21,23,22,26,28,25,29,27,24],x:44,y:456)
                ?? uniform([12,13,14,15,17,16,32,34,31,35,33,30,42],x:160,y:531)
                ?? uniform([0,1,2,3,5,4,38,40,37,41,39],x:180,y:607)
                ?? uniform([6,7,8,9,11,45,46,43,47,44],x:218,y:682)
        }
    }
}
// Each key owns a permanent, photo-aligned layer. Only opacity changes, so
// quick changes of key never interpolate position, corner radius or width.
struct KeyboardCapMasks:View {
    let pressed:Set<Int>
    let scale:CGFloat
    private struct Cap:Identifiable {
        let id:Int
        let frame:CGRect
    }
    private static let caps=KeyboardPhotoMap.targets.map{Cap(id:$0.0.code,frame:$0.1)}

    var body:some View {
        let crop=KeyboardPhotoMap.crop
        ZStack(alignment:.topLeading) {
            ForEach(Self.caps) { cap in
                let active=pressed.contains(cap.id)
                let rect=cap.frame.insetBy(dx:1.6,dy:1.6)
                let radius:CGFloat=6.2*scale
                let outer:CGFloat=25*scale
                let corners=RectangleCornerRadii(
                    topLeading:cap.id==53 ? outer:radius,
                    bottomLeading:cap.id==PadKey.globe.code ? outer:radius,
                    bottomTrailing:cap.id==124 ? outer:radius,
                    topTrailing:radius)
                UnevenRoundedRectangle(cornerRadii:corners,style:.circular)
                    .fill(LinearGradient(colors:[Color.black.opacity(0.38),Color.black.opacity(0.27)],
                                         startPoint:.top,endPoint:.bottom))
                    .frame(width:rect.width*scale,height:rect.height*scale)
                    .opacity(active ? 1:0)
                    .animation(.easeOut(duration:active ? 0.045:0.14),value:active)
                    .position(x:(rect.midX-crop.minX)*scale,y:(rect.midY-crop.minY)*scale)
            }
        }
        .frame(width:crop.width*scale,height:crop.height*scale,alignment:.topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct DismissKeyboardCap:View {
    let scale:CGFloat
    let pressed:Bool
    var body:some View {
        let rect=KeyboardPhotoMap.touchID.insetBy(dx:1.8,dy:1.8)
        let crop=KeyboardPhotoMap.crop
        let shape=UnevenRoundedRectangle(cornerRadii:RectangleCornerRadii(
            topLeading:6*scale,bottomLeading:6*scale,bottomTrailing:6*scale,topTrailing:25*scale),
            style:.circular)
        shape.fill(Color(white:pressed ? 0.16:0.012))
            .overlay {
                // Keep the arrow above the keyboard, pointing toward its exit.
                VStack(spacing:3.5*scale) {
                    Image(systemName:"chevron.up")
                        .resizable().fontWeight(.heavy).frame(width:17*scale,height:9*scale)
                    Image(systemName:"keyboard")
                        .resizable().scaledToFit().frame(width:38*scale,height:24*scale)
                }
                .foregroundStyle(.white)
                .shadow(color:.white.opacity(0.86),radius:1.7*scale)
                .shadow(color:.white.opacity(0.60),radius:5.2*scale)
                .scaleEffect(pressed ? 0.91:1)
            }
            .clipShape(shape)
            .animation(.easeOut(duration:pressed ? 0.05:0.14),value:pressed)
            .frame(width:rect.width*scale,height:rect.height*scale)
            .position(x:(rect.midX-crop.minX)*scale,y:(rect.midY-crop.minY)*scale)
    }
}

struct KeyboardProductPhoto:View {
    let pressed:Set<Int>
    // nil keeps the Mac photo intact. Only the phone supplies a button state.
    var dismissPressed:Bool?=nil
    nonisolated static let cachedPhoto:CGImage? = {
        #if PAD_STORE_DISTRIBUTION || PAD_APPLE_COMPANION
        return nil
        #else
        #if os(iOS) || PHONE_ARTWORK
        let name="PhoneKeyboard-MXCK3-4000",pixels=4000
        #else
        let name="AppleMagicKeyboard-MXCK3",pixels=1200
        #endif
        guard let path=Bundle.main.url(forResource:name,withExtension:"png"),
              let src=CGImageSourceCreateWithURL(path as CFURL,nil),
              let full=CGImageSourceCreateImageAtIndex(src,0,nil),
              full.width==pixels,full.height==pixels else{return nil}
        let factor=CGFloat(pixels)/1200
        let frame=KeyboardPhotoMap.crop.applying(CGAffineTransform(scaleX:factor,y:factor)).integral
        guard let crop=full.cropping(to:frame) else{return nil}
        #if os(iOS) || PHONE_ARTWORK
        // Decode once outside the presentation animation. Copy just the opaque
        // deck and its transparent corners so the 4000² source can be freed.
        guard let ctx=CGContext(data:nil,width:crop.width,height:crop.height,bitsPerComponent:8,
            bytesPerRow:0,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else{return crop}
        ctx.draw(crop,in:CGRect(x:0,y:0,width:crop.width,height:crop.height))
        return ctx.makeImage()
        #else
        return crop
        #endif
        #endif
    }()
    var body:some View {
        GeometryReader { geo in
            let crop=KeyboardPhotoMap.crop
            let scale=min(geo.size.width/crop.width,geo.size.height/crop.height)
            let width=crop.width*scale,height=crop.height*scale
            ZStack(alignment:.topLeading) {
                if let photo=Self.cachedPhoto {
                    Image(decorative:photo,scale:1).resizable()
                        .interpolation(.high).frame(width:width,height:height)
                } else {
                    PadKeyboardGrid(scale:scale)
                }
                if let dismissPressed {
                    DismissKeyboardCap(scale:scale,pressed:dismissPressed)
                }
                KeyboardCapMasks(pressed:pressed,scale:scale)
            }
            .frame(width:width,height:height,alignment:.topLeading)
            .position(x:geo.size.width/2,y:geo.size.height/2)
        }
        .accessibilityElement(children:.ignore)
        .accessibilityLabel("银色键盘")
    }
}
