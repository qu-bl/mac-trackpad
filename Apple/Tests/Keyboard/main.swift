import Foundation
import CoreGraphics

precondition(PadKey.allowed.count == PadKey.rows.flatMap({$0}).count)
precondition(PadKey.decode(0,9)?.0 == 0)
precondition(PadKey.decode(36,0)?.0 == 36)
precondition(PadKey.decode(0,16) == nil && PadKey.decode(127,0) == nil && PadKey.decode(0.5,0) == nil)
precondition(Wire.unpack(Wire.pack("keyboardTap",0,9)!)?.0==21)
precondition(Wire.unpack(Wire.pack("keyboardVisible",1,0)!)?.0==22)
precondition(PadHold.accepts(peak:5,active:5,overlap:0.42,travel:4))
precondition(!PadHold.accepts(peak:5,active:5,overlap:0.41,travel:4))
precondition(!PadHold.accepts(peak:5,active:4,overlap:0.52,travel:4))
precondition(!PadHold.accepts(peak:5,active:5,overlap:0.52,travel:19))
precondition(!PadHold.accepts(peak:6,active:5,overlap:0.52,travel:4))
precondition(PadHold.keyboard==10 && PadHold.voice==5)
precondition(PadHold.accepts(peak:10,active:10,overlap:0.42,travel:18))
precondition(!PadHold.accepts(peak:6,active:6,overlap:0.52,travel:0))
precondition(!PadHold.accepts(peak:10,active:5,overlap:0.52,travel:0))
let keyRects=PadKey.allowed.compactMap(KeyboardPhotoMap.key)
precondition(keyRects.count==PadKey.allowed.count)
let physicalRects=keyRects+[KeyboardPhotoMap.globe,KeyboardPhotoMap.touchID]
precondition(physicalRects.allSatisfy(KeyboardPhotoMap.crop.contains))
for (index,rect) in physicalRects.enumerated() {
    for other in physicalRects.dropFirst(index+1) {
        let intersection=rect.intersection(other)
        precondition(intersection.isNull || intersection.width<0.15 || intersection.height<0.15)
    }
}
let up=KeyboardPhotoMap.key(126)!, down=KeyboardPhotoMap.key(125)!, left=KeyboardPhotoMap.key(123)!
precondition(up.minX==down.minX && up.maxY==down.minY && up.height+down.height==left.height)
precondition(KeyboardPhotoMap.globe.maxX<KeyboardPhotoMap.key(59)!.minX)
precondition((0.89...0.91).contains(DeskDeviceViewAngle.keyboardProjection))
precondition(abs(DeskDeviceViewAngle.keyboardProjection-DeskDeviceViewAngle.verticalScale(forDeckSlope:0.30/5.745))<0.007)
precondition(MacSectionMetrics.height(true,true)==320)
precondition(MacSectionMetrics.height(true,false)==MacSectionMetrics.height(false,false))
precondition(MacSectionMetrics.width(0)==296 && MacSectionMetrics.width(1)==564)
precondition(MacSectionMetrics.boardScale(1)<MacSectionMetrics.boardScale(0))
precondition(MacSectionMetrics.boardCenter(1)<MacSectionMetrics.boardCenter(0))
precondition(MacSectionMetrics.keyboardCenter(0)-MacSectionMetrics.keyboardWidth/2==MacSectionMetrics.width(0))
precondition(MacSectionMetrics.keyboardCenter(1)+MacSectionMetrics.keyboardWidth/2<MacSectionMetrics.width(1))
print("PASS: unique ANSI key mapping, allowed flags, keyboard wire packets, five and ten-finger hold bounds, combined panel sizing and physical ANSI key geometry")

let springSamples=(0...100).map{MacSectionMetrics.keyboardTravel(from:0,to:1,at:CGFloat($0)/100)}
precondition(springSamples.first==0 && springSamples.last==1)
precondition(springSamples.max()!>1.07 && springSamples.max()!<1.09)
let closeSamples=(0...100).map{MacSectionMetrics.keyboardTravel(from:1,to:0,at:CGFloat($0)/100)}
precondition(closeSamples.first==1 && closeSamples.last==0 && closeSamples.max()!>1.05 && closeSamples.max()!<1.07)
precondition(MacSectionMetrics.keyboardTravel(from:0.62,to:0,at:0)==0.62)
let boardRelease=(0...100).map{MacSectionMetrics.trackpadTravel(from:1,to:0,at:CGFloat($0)/100)}
precondition(boardRelease.first==1 && boardRelease.last==0)
precondition(boardRelease.min()! < -0.04)
precondition(MacSectionMetrics.trackpadCenter(boardRelease.min()!)>MacSectionMetrics.trackpadCenter(0))
precondition(MacSectionMetrics.trackpadTravel(from:0.62,to:0,at:0)==0.62)
for i in 0...100 {
    let t=CGFloat(i)/100
    let layout=MacSectionMetrics.smooth(t)
    for (keyboard,board,p) in [(springSamples[i],springSamples[i],layout),(closeSamples[i],boardRelease[i],1-layout)] {
        let left=MacSectionMetrics.slidingKeyboardCenter(motion:keyboard,board:board,layout:p)-MacSectionMetrics.keyboardWidth/2
        let right=MacSectionMetrics.trackpadCenter(board)+229*MacSectionMetrics.boardScale(p)/2
        precondition(left>right)
    }
}
print("PASS: positional spring in both directions, uniform sizing, and no overlap")

for width in [MacSectionMetrics.compactWidth,MacSectionMetrics.wideWidth] {
    for bottom in [CGFloat(0),CGFloat(480)] {
        let top:CGFloat=702
        let available=MacSectionMetrics.listHeight(true,top:top,screenBottom:bottom)
        let closed=MacSectionMetrics.frameBelow(top:top,x:100,width:width,extra:0)
        let open=MacSectionMetrics.frameBelow(top:top,x:100,width:width,extra:available)
        precondition(open.maxY==closed.maxY && open.minX==closed.minX && open.minY>=bottom)
        precondition(open.height-closed.height==available)
    }
}
print("PASS: device list grows exclusively below an anchored header")

precondition(MacSectionMetrics.controllerHeight(2,hasMessage:false)==98)
precondition(MacSectionMetrics.controllerHeight(10,hasMessage:false)==MacSectionMetrics.controllerHeight(4,hasMessage:false))
precondition(MacSectionMetrics.listHeight(true,top:702,screenBottom:0,preferred:98)==98)
print("PASS: device list fits row count and footer rather than allocating spare height")

let pairedTrackpadHeight=MacSectionMetrics.trackpadPhotoHeight*MacSectionMetrics.boardScale(1)
let pairedKeyboardHeight=MacSectionMetrics.keyboardPhotoHeight
precondition(abs(pairedTrackpadHeight-pairedKeyboardHeight)<0.01)
precondition(abs((MacSectionMetrics.deviceCenterY-pairedTrackpadHeight/2)-(MacSectionMetrics.deviceCenterY-pairedKeyboardHeight/2))<0.01)
print("PASS: original photo proportions and common top/bottom edges")

precondition(MacSectionMetrics.connectionLine(route:"USB",device:"iPhone")=="已通过 USB 连接到 iPhone")
precondition(MacSectionMetrics.connectionLine(route:"Wi‑Fi",device:"安卓")=="已通过 Wi-Fi 连接到 安卓")
let fingers=[CGPoint(x:0.12,y:0.82),CGPoint(x:0.85,y:0.11),CGPoint(x:0.51,y:0.29),CGPoint(x:0.20,y:0.31),CGPoint(x:1,y:0)]
let sample=TouchSnapshot.pack(fingers)!
precondition(sample.count==9 && Wire.unpack(sample)==nil)
let decoded=TouchSnapshot.unpack(sample)!
precondition(decoded.count==5)
for (a,b) in zip(fingers,decoded){precondition(abs(a.x-b.x)<=0.008 && abs(a.y-b.y)<=0.008)}
precondition(TouchSnapshot.unpack(TouchSnapshot.pack([])!)==[])
precondition(TouchSnapshot.pack([CGPoint(x:1.2,y:0)])==nil)
precondition(TouchSnapshot.unpack(Data([23,7,0,0,0,0,0,0,0]))==nil)
print("PASS: five independent asymmetric touch locations and release snapshot")

let inherited:CGEventFlags=[.maskControl,.maskCommand,.maskShift]
for event:CGEventType in [.leftMouseDown,.leftMouseUp,.leftMouseDragged] {
    precondition(RemotePointerModifierPolicy.flags(for:event,with:inherited) == .maskShift)
    precondition(RemotePointerModifierPolicy.flags(for:event,with:inherited,remoteCommandHeld:true) == [.maskCommand,.maskShift])
}
precondition(RemotePointerModifierPolicy.flags(for:.rightMouseDown,with:inherited)==inherited)
print("PASS: remote clicks do not inherit lookup modifiers; explicit remote Command works")

precondition(Wire.unpack(Wire.pack("keyboardDown",51,0)!)?.0==24)
precondition(Wire.unpack(Wire.pack("keyboardUp",51,0)!)?.0==25)
var held=PadHeldKeys()
precondition(held.press(56) && held.press(60))
precondition(held.modifiers==1 && held.repeatKey==nil)
precondition(held.press(51) && !held.press(51) && held.repeatKey==51)
precondition(held.release(56) && held.modifiers==1 && held.repeatKey==51)
precondition(held.press(123) && held.repeatKey==123)
precondition(held.release(123) && held.repeatKey==51)
precondition(held.press(53) && held.repeatKey==nil)
precondition(held.release(53) && held.repeatKey==51)
precondition(held.release(51) && held.repeatKey==nil && !held.release(51))
precondition(held.release(60) && held.modifiers==0 && held.ordered.isEmpty)
print("PASS: independent key edges, simultaneous modifiers, repeat selection and cleanup")

func mapped(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat)->PadKey? {
    let r=KeyboardPhotoMap.crop,scale=width/r.width
    return KeyboardPhotoMap.hit(CGPoint(x:(x-r.minX)*scale,y:(y-r.minY)*scale),
                                size:CGSize(width:width,height:r.height*scale))
}
for w in [CGFloat(304),386,656,844,1018] {
    for code in PadKey.allowed {
        let r=KeyboardPhotoMap.key(code)!
        precondition(mapped(r.midX,r.midY,w)?.code==code)
    }
    precondition(mapped(KeyboardPhotoMap.globe.midX,KeyboardPhotoMap.globe.midY,w) == .globe)
    precondition(mapped(KeyboardPhotoMap.touchID.midX,KeyboardPhotoMap.touchID.midY,w)==nil)
    precondition(mapped(249,632,w)?.code==0 && mapped(256,632,w)?.code==1)
    precondition(mapped(29,362,w)==nil)
}
var contacts=PadKeyContacts<Int>()
let cmd=PadKey.byCode[55]!, letter=PadKey.byCode[8]!, alt=PadKey.byCode[61]!
precondition(contacts.begin([(0,letter),(1,cmd),(2,alt)]) == [cmd,alt,letter])
precondition(contacts.begin([(3,letter)]).isEmpty)
precondition(contacts.end([0]).isEmpty)
precondition(contacts.end([1,3]) == [letter,cmd])
precondition(contacts.clear()==[alt] && contacts.end([2]).isEmpty)
precondition(held.press(55) && held.press(13) && held.repeatKey==nil)
precondition(held.release(13) && held.press(124) && held.repeatKey==124)
precondition(RemotePointerModifierPolicy.flags(for:.leftMouseDown,with:[],remoteMods:15) == [.maskShift,.maskControl,.maskAlternate,.maskCommand])
precondition(Wire.isFrame(sample) && !Wire.isFrame(Data([23,7,0,0,0,0,0,0,0])))
print("PASS: all key centers at 5 widths, globe, gaps, overlapping same key, ordered chords and wireless contact frames")

for w:CGFloat in [304,359,386,656,732,844,1018] {
    let size=CGSize(width:w,height:w*KeyboardPhotoMap.crop.height/KeyboardPhotoMap.crop.width)
    let close=KeyboardPhotoMap.local(KeyboardPhotoMap.dismissTarget,in:size)
    let face=KeyboardPhotoMap.local(KeyboardPhotoMap.touchID,in:size)
    precondition(close.contains(face))
    precondition(close.minY==0 && abs(close.maxX-w)<0.001)
    for (key,rect) in KeyboardPhotoMap.targets {
        let local=KeyboardPhotoMap.local(rect,in:size)
        precondition(!close.intersects(local))
        let center=CGPoint(x:local.midX,y:local.midY)
        precondition(KeyboardPhotoMap.hit(center,size:size)==key)
    }
    for offset:CGFloat in [1,0.5,0.01] {
        let p=CGPoint(x:close.minX+offset,y:close.maxY-offset)
        precondition(KeyboardPhotoMap.hit(p,size:size)==nil)
    }
}
print("PASS: local dismiss key stays separate from the 77 remote keys at 7 sizes")
