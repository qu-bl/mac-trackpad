import UIKit

final class TouchSurface: UIView {
    var send: ((String, Double, Double) -> Void)?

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
        send?(action, Double(x), Double(y))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        stopInertia()
        if active.isEmpty {
            fingers = 0
            started = CACurrentMediaTime()
            didMove = false
            scrollTime = 0
            everMoved = false
            feedback.prepare()
        }
        active.formUnion(touches)
        if active.count > fingers {
            if scrolling { scrolling = false }
            if active.count > 1 { didMove = false }
            feel = TrackFeel()
            if dragging { emit("leftUp"); dragging = false }
            fingers = active.count
            origin = centroid
            previous = origin
            previousTime = CACurrentMediaTime()
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard active.count == fingers, (1...3).contains(fingers) else { return }
        let p = centroid
        if fingers == 1, let t=active.first,
           let samples=event?.coalescedTouches(for:t), !samples.isEmpty {
            for sample in samples where sample.timestamp > previousTime {
                consume(sample.preciseLocation(in:self), at:sample.timestamp)
            }
            return
        }
        consume(p, at:event?.timestamp ?? CACurrentMediaTime())
    }

    private func consume(_ p: CGPoint, at now: TimeInterval) {
        let dx = p.x - previous.x, dy = p.y - previous.y
        let dt = max(1.0 / 240, now - previousTime)
        let distance = hypot(p.x - origin.x, p.y - origin.y)
        let threshold: CGFloat = fingers == 1 ? 1.15 : (fingers == 2 ? 3.2 : 4.0)
        if !didMove && distance > threshold {
            didMove = true
            everMoved = true
            if fingers == 2 {
                feel.chooseAxis(p.x-origin.x,p.y-origin.y)
                scrolling = true
            }
        }
        if fingers == 1 && didMove {
            pointer(dx,dy,dt)
        } else if fingers == 2 && didMove {
            let (sx,sy)=feel.scroll(dx,dy,dt)
            if sx != 0 || sy != 0 {emit("scroll",sx,sy)}
            scrollTime = CACurrentMediaTime()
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
        active.subtract(touches)
        let now = CACurrentMediaTime()
        if dragging && active.count != fingers {
            emit("leftUp"); dragging = false
        }
        if scrolling && active.count < 2 { scrolling=false }
        guard active.isEmpty else { return }
        if !everMoved && now - started < 0.27 {
            if fingers == 1 {
                if now - lastClickTime < 0.32 { clickCount += 1 }
                else { clickCount = 1 }
                lastClickTime = now
                emit("click", CGFloat(min(clickCount, 3)))
                feedback.impactOccurred()
            } else if fingers == 2 {
                emit("rightClick")
                feedback.impactOccurred()
            }
        } else if fingers == 2 && now - scrollTime < 0.09 {
            startInertia()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelInput() }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelInput() }
    }

    func cancelInput() {
        stopInertia()
        if scrolling { scrolling=false }
        if dragging { emit("leftUp") }
        if !active.isEmpty { emit("release") }
        dragging = false
        active.removeAll()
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

