import UIKit
import OSLog

final class TouchSurface: UIView {
    var send: ((String, Double, Double) -> Void)?

    var contactBoundary:CGRect?
    var contactCorner:CGFloat=0
    // UIKit keeps sending moves to the original view after leaving its bounds.
    // A bounded trackpad must also ignore movement in the palm rests/other panel.
    private func accepts(_ point:CGPoint)->Bool {
        guard contactBoundary != nil else{return true}
        guard bounds.contains(point) else{return false}
        guard contactCorner>0 else{return true}
        let inner=bounds.insetBy(dx:contactCorner,dy:contactCorner)
        let dx=max(inner.minX-point.x,0,point.x-inner.maxX)
        let dy=max(inner.minY-point.y,0,point.y-inner.maxY)
        return dx*dx+dy*dy<=contactCorner*contactCorner
    }
    #if os(iOS)
    override func point(inside point:CGPoint,with event:UIEvent?)->Bool {
        super.point(inside:point,with:event) && accepts(point)
    }
    #endif
    private var active = Set<UITouch>()
    private var fingers = 0
    private var origin = CGPoint.zero
    private var previous = CGPoint.zero
    private var started = 0.0
    private var previousTime = 0.0
    private var didMove = false
    private var dragging = false
    private var feel = TrackFeel()
    private var everMoved = false
    private var scrolling = false
    private var momentumSent = false
    private var scrollTime = 0.0
    private var lastClickTime = -10.0
    private var clickCount = 0
    private var inertiaLink: CADisplayLink?
    private var lastFrame = 0.0
    private let feedback = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .black
        layer.cornerRadius = 0
    }

    required init?(coder: NSCoder) { nil }

    private var centroid: CGPoint {
        guard !active.isEmpty else { return .zero }
        let sum = active.reduce(CGPoint.zero) { sum, touch in
            let point = touch.location(in: self)
            return CGPoint(x: sum.x + point.x, y: sum.y + point.y)
        }
        let count = CGFloat(active.count)
        return CGPoint(x: sum.x / count, y: sum.y / count)
    }

    private func emit(_ action: String, _ x: CGFloat = 0, _ y: CGFloat = 0) {
        if TwoFingerTapRule.interruptsPending(action) {cancelPendingSecondary()}
        send?(action, Double(x), Double(y))
    }


    private enum CombinedMode {case undecided, scroll, zoom, rotate, fired}
    private enum TwoFingerTapRule {
        static func accepts(peak:Int,downGap:Double,upGap:Double,duration:Double,travel:CGFloat)->Bool {
            let overlap=duration-downGap-upGap
            return peak==2 && downGap<=0.085 && upGap<=0.080 && duration<=0.225 && travel<=7 && overlap>=0.032
        }
        static func interruptsPending(_ action:String)->Bool {
            // Right click waits for a possible two-finger double-tap.
            // Any different confirmed operation supersedes that pending click.
            action != "rightClick" && action != "smartZoom"
        }
    }
    private var touchOrigins=[ObjectIdentifier:CGPoint]()
    private var furthestTouch:CGFloat=0
    private var secondFingerDelay=Double.infinity
    private var firstPairLift:Double?
    private var hasLifted=false
    private var changedContacts=false

    // UITouch timestamps stay on the sample clock even if the main thread is busy.
    private func sampleTime(_ touches:Set<UITouch>,_ event:UIEvent?)->Double {
        event?.timestamp ?? touches.map{$0.timestamp}.max() ?? CACurrentMediaTime()
    }
    private var tapSlop:CGFloat { fingers==1 ? 4.5 : 7 }
    private var tapDuration:Double { fingers==1 ? 0.31 : 0.38 }

    private func measureTouchMovement(_ touches:Set<UITouch>) {
        for touch in touches {
            guard let initial=touchOrigins[ObjectIdentifier(touch)] else{continue}
            let point=touch.location(in:self)
            furthestTouch=max(furthestTouch,hypot(point.x-initial.x,point.y-initial.y))
        }
        if furthestTouch>7 {cancelPendingSecondary()}
    }

    private func cancelPendingSecondary(){
        secondaryTap?.cancel()
        secondaryTap=nil
    }
    private struct FourFingerResult {
        let key:String
        let direction:CGFloat
        static func classify(dx:CGFloat,dy:CGFloat,spanChange:CGFloat,fraction:CGFloat,settling:Bool=false)->Self? {
            let threshold:CGFloat=settling ? 0.80:1
            let travel=hypot(dx,dy)
            let deformation=abs(spanChange)
            if abs(fraction)>=0.18*threshold && deformation>=10*threshold && deformation>=travel*0.82 {
                return Self(key:fraction>0 ? "desktop":"apps",direction:0)
            }
            guard deformation<=max(8,travel*0.37) else{return nil}
            if abs(dy)>=39*threshold && abs(dy)>=abs(dx)*1.5 {
                return Self(key:dy<0 ? "mission":"appExpose",direction:0)
            }
            if abs(dx)>=42*threshold && abs(dx)>=abs(dy)*1.5 {
                return Self(key:"spaces",direction:dx>0 ? 1:-1)
            }
            return nil
        }
    }
    private var fourFingerCandidate:FourFingerResult?
    private var combinedMode=CombinedMode.undecided
    private var referenceSpan:CGFloat=1
    private var referenceAngle:CGFloat=0
    private var shapeStep:CGFloat=0
    private var groupStart=0.0
    private var startsAtNotificationEdge=false
    private var secondaryTap:Task<Void,Never>?

    private enum NotificationEdge {
        static func starts(rightmost:CGFloat,width:CGFloat)->Bool {
            width>0 && width-rightmost<=max(44,width*0.12)
        }
        static func reserves(dx:CGFloat,dy:CGFloat)->Bool {
            dx<=3 && abs(dy)<=max(13,-dx*0.95)
        }
        static func opens(dx:CGFloat,dy:CGFloat)->Bool {
            dx<=(-24) && abs(dy)<=(-dx)*0.64
        }
    }

    private func contactShape(_ center:CGPoint)->(CGFloat,CGFloat) {
        let points=active.sorted{$0.hash < $1.hash}.map{$0.location(in:self)}
        guard points.count>=2 else{return (1,0)}
        let d=CGPoint(x:points[1].x-points[0].x,y:points[1].y-points[0].y)
        if points.count==2 {return (max(1,hypot(d.x,d.y)),atan2(d.y,d.x))}
        let r=points.reduce(CGFloat.zero){$0+hypot($1.x-center.x,$1.y-center.y)} / CGFloat(points.count)
        return (max(1,r),0)
    }

    private func secondaryClick() {
        if let pending=secondaryTap {
            pending.cancel();secondaryTap=nil
            emit("smartZoom")
            feedback.impactOccurred()
            return
        }
        secondaryTap=Task{ @MainActor [weak self] in
            try? await Task.sleep(for:.milliseconds(275))
            guard !Task.isCancelled,let self else{return}
            self.secondaryTap=nil
            guard self.active.isEmpty else{return}
            self.emit("rightClick")
            self.feedback.impactOccurred()
        }
    }
    private func fire(_ key:String,_ dir:CGFloat=0) {
        combinedMode = .fired
        everMoved=true
        emit(key,dir)
        feedback.impactOccurred()
    }
    private func consumeMulti(_ p:CGPoint,dx:CGFloat,dy:CGFloat,dt:Double,now:Double) {
        guard combinedMode != .fired else{return}
        let tx=p.x-origin.x,ty=p.y-origin.y
        let travel=hypot(tx,ty)
        let (span,angle)=contactShape(p)
        let scale=log(span/referenceSpan)
        let difference=angle-referenceAngle
        let twist=atan2(sin(difference),cos(difference))
        let duration=max(0,now-groupStart)
        if fingers==4 {
            let match=FourFingerResult.classify(dx:tx,dy:ty,spanChange:span-referenceSpan,fraction:scale)
            if let match {fourFingerCandidate=match}
            return
        }
        if combinedMode == .undecided && startsAtNotificationEdge && NotificationEdge.reserves(dx:tx,dy:ty) {
            if NotificationEdge.opens(dx:tx,dy:ty) {fire("notifications")}
            else if travel>7 {everMoved=true}
            return
        }
        if combinedMode == .undecided {
            let shapeTravel=abs(span-referenceSpan)
            let rotating=abs(twist)*referenceSpan*0.5
            let horizontal=abs(tx)>abs(ty)*1.6
            if abs(scale)>0.105 && shapeTravel>max(5,travel*0.70) && shapeTravel>rotating {
                combinedMode = .zoom;everMoved=true
            } else if abs(twist)>0.16 && rotating>max(5,travel*0.70) {
                combinedMode = .rotate;everMoved=true
            } else if horizontal && abs(tx)>38 && duration<0.22 && abs(tx)/max(0.03,duration)>325 {
                fire("page",tx>0 ? 1:-1)
                return
            } else if travel>(duration<0.085 ? 6.0:3.2) && (!horizontal || duration>=0.22) {
                combinedMode = .scroll
                scrolling=true;everMoved=true
                feel.chooseAxis(tx,ty)
            } else {
                if travel>7 {everMoved=true}
                return
            }
        }
        switch combinedMode {
        case .zoom:
            if abs(scale-shapeStep)>0.16 {
                emit("zoom",scale>shapeStep ? 1:-1)
                shapeStep=scale
            }
        case .rotate:
            if abs(twist-shapeStep)>0.55 {
                emit("rotate",twist>shapeStep ? 1:-1)
                shapeStep=twist
            }
        case .scroll:
            let (sx,sy)=feel.scroll(dx,dy,dt)
            if sx != 0 || sy != 0 {emit("scroll",sx,sy)}
            scrollTime=now
        default:break
        }
    }


    var onKeyboardGesture:(()->Void)?
    var onContacts:(([CGPoint])->Void)?
    private var lastContactReport=0.0
    private func reportContacts(force:Bool=false) {
        guard let onContacts,bounds.width>0,bounds.height>0 else{return}
        let now=CACurrentMediaTime()
        guard force || now-lastContactReport>=1.0/30.0 else{return}
        lastContactReport=now
        func normalize(_ value:CGFloat,_ size:CGFloat)->CGFloat {min(1,max(0,value/size))}
        let points=active.sorted{$0.timestamp < $1.timestamp}.prefix(TouchSnapshot.capacity).map { touch in
            let p=touch.location(in:self)
            return CGPoint(x:normalize(p.x,bounds.width),y:normalize(p.y,bounds.height))
        }
        onContacts(points)
    }
    private var keyboardHold:Task<Void,Never>?
    private var keyboardStart:Double?
    private var keyboardOrigins=[ObjectIdentifier:CGPoint]()
    private var keyboardFired=false
    private var keyboardMaxTravel=0.0
    #if PAD_DEVICE_TEST_NO_SUPPORT
    private let keyboardLog=Logger(subsystem:"io.bolin.minimaltrackpad.phone",category:"KeyboardGesture")
    #endif

    private func keyboardTravel() -> Double {
        active.reduce(0.0) { travel,touch in
            guard let start=keyboardOrigins[ObjectIdentifier(touch)] else{return travel}
            let current=touch.location(in:self)
            return max(travel,Double(hypot(current.x-start.x,current.y-start.y)))
        }
    }
    private func recognizeKeyboard(at now:Double) {
        guard !keyboardFired,let keyboardStart,let onKeyboardGesture,
              FiveFingerKeyboard.accepts(peak:fingers,active:active.count,overlap:now-keyboardStart,
                                         travel:max(keyboardTravel(),keyboardMaxTravel)) else{return}
        keyboardFired=true
        keyboardHold?.cancel()
        keyboardHold=nil
        cancelPendingSecondary()
        onKeyboardGesture()
        feedback.impactOccurred()
        #if PAD_DEVICE_TEST_NO_SUPPORT
        keyboardLog.notice("Five-finger hold recognized")
        #endif
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopInertia()
        let now=sampleTime(touches,event)
        if active.isEmpty {
            keyboardHold?.cancel()
            keyboardHold=nil
            keyboardStart=nil
            keyboardOrigins.removeAll(keepingCapacity:true)
            keyboardFired=false
            fingers = 0
            started = touches.map{$0.timestamp}.min() ?? now
            hasLifted=false
            changedContacts=false
            didMove = false
            scrollTime = 0
            everMoved = false
            touchOrigins.removeAll(keepingCapacity:true)
            furthestTouch=0
            secondFingerDelay = .infinity
            firstPairLift=nil
            feedback.prepare()
        }
        if hasLifted { changedContacts=true }
        for touch in touches {touchOrigins[ObjectIdentifier(touch)]=touch.location(in:self)}
        active.formUnion(touches)
        reportContacts(force:true)
        if active.count == 2 && fingers<2 {secondFingerDelay=now-started}
        if active.count>=3 {cancelPendingSecondary()}
        if active.count > fingers {
            if scrolling { scrolling = false }
            if active.count > 1 { didMove = false }
            feel = TrackFeel()
            if dragging { emit("leftUp"); dragging = false }
            fingers = active.count
            origin = centroid
            previous = origin
            previousTime = now
            groupStart=previousTime
            combinedMode = .undecided
            fourFingerCandidate=nil
            (referenceSpan,referenceAngle)=contactShape(origin)
            let rightmost=active.map{$0.location(in:self).x}.max() ?? 0
            startsAtNotificationEdge=fingers==2 && NotificationEdge.starts(rightmost:rightmost,width:bounds.width)
            shapeStep=0
            if !changedContacts && onKeyboardGesture != nil && fingers==FiveFingerKeyboard.count {
                keyboardMaxTravel=0
                keyboardStart=previousTime
                keyboardOrigins=Dictionary(uniqueKeysWithValues:active.map{(ObjectIdentifier($0),$0.location(in:self))})
                keyboardHold?.cancel()
                keyboardHold=Task{ @MainActor [weak self] in
                    try? await Task.sleep(for:.seconds(FiveFingerKeyboard.holdDelay))
                    guard !Task.isCancelled else{return}
                    self?.recognizeKeyboard(at:CACurrentMediaTime())
                }
            } else if fingers>FiveFingerKeyboard.count {
                keyboardHold?.cancel()
                keyboardHold=nil
                keyboardStart=nil
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard !active.isDisjoint(with:touches) else{return}
        if contactBoundary != nil && active.contains(where:{!accepts($0.location(in:self))}) {
            cancelInput(releaseRemote:false);return
        }
        reportContacts()
        measureTouchMovement(touches.intersection(active))
        if keyboardStart != nil && active.count==FiveFingerKeyboard.count {
            keyboardMaxTravel=max(keyboardMaxTravel,keyboardTravel())
            if keyboardMaxTravel>FiveFingerKeyboard.maxTravel {
                keyboardStart=nil
                keyboardHold?.cancel()
                keyboardHold=nil
            }
        }
        guard !hasLifted, active.count == fingers, (1...4).contains(fingers) else { return }
        let p = centroid
        if fingers == 1, let t=active.first,
           let samples=event?.coalescedTouches(for:t), !samples.isEmpty {
            for sample in samples where sample.timestamp > previousTime {
                consume(sample.location(in:self), at:sample.timestamp)
            }
            return
        }
        consume(p, at:sampleTime(touches,event))
    }

    private func consume(_ p: CGPoint, at now: TimeInterval) {
        let dx = p.x - previous.x, dy = p.y - previous.y
        let dt = max(1.0 / 240, now - previousTime)
        if fingers==2 || fingers==4 {
            consumeMulti(p,dx:dx,dy:dy,dt:dt,now:now)
            previous=p;previousTime=now
            return
        }
        let distance = hypot(p.x - origin.x, p.y - origin.y)
        // A tap may wobble while the finger pad settles. Once the tap window
        // expires, preserve the original sub-key precision for slow motion.
        furthestTouch=max(furthestTouch,distance)
        let threshold:CGFloat = now-started<=tapDuration ? tapSlop : (fingers==1 ? 1.15:4)
        if !didMove && distance > threshold {
            didMove = true
            everMoved = true
        }
        if fingers == 1 && didMove {
            pointer(dx,dy,dt)
        } else if fingers == 3 && didMove {
            if !dragging { dragging = true; emit("leftDown"); feedback.impactOccurred() }
            pointer(dx,dy,dt)
        }
        previous = p
        previousTime = now
    }

    private func pointer(_ dx: CGFloat, _ dy: CGFloat, _ dt: Double) {
        let (x,y)=feel.pointer(dx,dy,dt)
        if x != 0 || y != 0 {emit("move",x,y)}
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let ended=touches.intersection(active)
        guard !ended.isEmpty else {return}
        if contactBoundary != nil && ended.contains(where:{!accepts($0.location(in:self))}) {
            cancelInput(releaseRemote:false);return
        }
        let now=sampleTime(ended,event)
        measureTouchMovement(active)
        hasLifted=true
        // A delivered lift can race the delayed hold task during layout.
        recognizeKeyboard(at:now)
        keyboardStart=nil
        if fingers==2 && firstPairLift==nil {firstPairLift=now}
        if fingers==4,active.count==4,combinedMode != .fired {
            let point=centroid
            let (span,_)=contactShape(point)
            let dx=point.x-origin.x,dy=point.y-origin.y
            let change=span-referenceSpan,fraction=log(span/referenceSpan)
            let terminal=FourFingerResult.classify(dx:dx,dy:dy,spanChange:change,fraction:fraction)
            let settled=FourFingerResult.classify(dx:dx,dy:dy,spanChange:change,fraction:fraction,settling:true)
            if let result=terminal {fire(result.key,result.direction)}
            else if let settled,let candidate=fourFingerCandidate,candidate.key==settled.key,candidate.direction==settled.direction {
                fire(settled.key,settled.direction)
            }
            fourFingerCandidate=nil
        }
        keyboardHold?.cancel()
        keyboardHold=nil
        active.subtract(ended)
        reportContacts(force:true)
        if dragging && active.count != fingers {
            emit("leftUp"); dragging = false
        }
        if scrolling && active.count < 2 { scrolling=false }
        guard active.isEmpty else { return }
        #if PAD_DEVICE_TEST_NO_SUPPORT
        if onKeyboardGesture != nil && fingers>=4 {
            keyboardLog.notice("Touch sequence peak=\(self.fingers,privacy:.public) recognized=\(self.keyboardFired,privacy:.public)")
        }
        #endif
        if keyboardFired {return}
        if !everMoved && !changedContacts && furthestTouch<=tapSlop && now-started<=tapDuration {
            if fingers == 1 {
                if now - lastClickTime < 0.32 && clickCount<3 { clickCount += 1 }
                else { clickCount = 1 }
                lastClickTime = now
                emit("click", CGFloat(min(clickCount, 3)))
                feedback.impactOccurred()
            } else if fingers == 2 {
                if let firstPairLift,TwoFingerTapRule.accepts(peak:fingers,downGap:secondFingerDelay,
                    upGap:now-firstPairLift,duration:now-started,travel:furthestTouch) {
                    secondaryClick()
                } else {
                    cancelPendingSecondary()
                }
            } else if fingers == 3 {
                emit("lookup");feedback.impactOccurred()
            }
        } else if fingers == 2 && combinedMode == .scroll && now - scrollTime < 0.09 {
            startInertia()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelInput() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelInput() }
    }

    func cancelInput(releaseRemote:Bool=true) {
        #if PAD_DEVICE_TEST_NO_SUPPORT
        if onKeyboardGesture != nil && fingers>=4 && !active.isEmpty {
            keyboardLog.notice("Touch sequence cancelled, peak=\(self.fingers,privacy:.public)")
        }
        #endif
        keyboardHold?.cancel();keyboardHold=nil
        keyboardStart=nil
        keyboardOrigins.removeAll(keepingCapacity:true)
        keyboardFired=false
        cancelPendingSecondary()
        stopInertia()
        if scrolling { scrolling=false }
        if dragging { emit("leftUp") }
        if releaseRemote && !active.isEmpty { emit("release") }
        dragging = false
        let hadContacts = !active.isEmpty
        active.removeAll()
        if hadContacts {reportContacts(force:true)}
        lastClickTime = -10
        fingers = 0
    }

    private func startInertia() {
        guard inertiaLink == nil, feel.beginMomentum() else { return }
        lastFrame = CACurrentMediaTime()
        let link = CADisplayLink(target:self,selector:#selector(inertiaFrame))
        link.add(to:.main,forMode:.common)
        inertiaLink=link
    }

    private func stopInertia() {
        inertiaLink?.invalidate()
        inertiaLink=nil
        if momentumSent { momentumSent=false }
        feel.momentumX=0;feel.momentumY=0
    }

    @objc private func inertiaFrame() {
        let now=CACurrentMediaTime()
        let dt=now-lastFrame
        lastFrame=now
        guard let (x,y)=feel.nextMomentum(dt) else {stopInertia();return}
        momentumSent=true
        emit("scroll",x,y)
    }
}
// TRACKFEEL_START
struct TrackFeel {
    var speed: Double = 0
    var px: Double = 0
    var py: Double = 0
    var carryX: Double = 0
    var carryY: Double = 0
    var axis: Int = 0
    var momentumX: Double = 0
    var momentumY: Double = 0
    var elapsed: Double = 0
    static func gain(_ speed: Double) -> Double {
        let v = max(0,speed)
        let eased = v*v/(v+45)
        return 0.46 + 4.75*eased/(eased+240)
    }
    mutating func pointer(_ x: Double,_ y: Double,_ dt: Double) -> (Double,Double) {
        let t = max(1.0/240,min(dt,0.05))
        let s = hypot(x,y)/t
        speed += (s-speed)*(1-exp(-t/(s > speed ? 0.022 : 0.027)))
        let micro = max(0,min(1,(155-speed)/125))
        let alpha = 1-exp(-t/(0.006+0.015*micro))
        let vx=x/t,vy=y/t
        func filtered(_ previous:Double,_ next:Double)->Double {
            // Drop stale velocity on a deliberate reversal rather than towing the cursor.
            if previous*next < 0 && abs(next)>120 {return next}
            return previous+(next-previous)*alpha
        }
        px=filtered(px,vx);py=filtered(py,vy)
        let g = Self.gain(speed)
        carryX += px*t*g;carryY += py*t*g
        let sx=carryX.rounded(.towardZero),sy=carryY.rounded(.towardZero)
        carryX-=sx;carryY-=sy
        return (sx,sy)
    }
    mutating func chooseAxis(_ x: Double,_ y: Double) {
        if abs(x)>2.8*abs(y) {axis=1} else if abs(y)>2.8*abs(x) {axis=2} else {axis=0}
    }
    mutating func scroll(_ x:Double,_ y:Double,_ dt:Double)->(Double,Double) {
        let t=max(1.0/240,min(dt,0.05))
        let ax=axis==2 ? 0 : x, ay=axis==1 ? 0 : y
        let input=hypot(ax,ay)/t
        let eased=input*input/(input+55)
        let gain=0.48+3.3*eased/(eased+235)
        let dx=ax*gain,dy=ay*gain
        let w=1-exp(-t/0.036)
        momentumX+=(dx/t-momentumX)*w;momentumY+=(dy/t-momentumY)*w
        return (dx,dy)
    }
    mutating func beginMomentum()->Bool {
        elapsed=0
        let v=hypot(momentumX,momentumY)
        guard v>56 else {return false}
        if v>2800 {momentumX *= 2800/v;momentumY *= 2800/v}
        return true
    }
    mutating func nextMomentum(_ dt:Double)->(Double,Double)? {
        let t=min(0.035,max(0,dt))
        guard elapsed<1.15,hypot(momentumX,momentumY)>14 else {return nil}
        let f=exp(-6.2*t), area=(1-f)/6.2
        let result=(momentumX*area,momentumY*area)
        momentumX*=f;momentumY*=f;elapsed+=t
        return result
    }
}
// TRACKFEEL_END

