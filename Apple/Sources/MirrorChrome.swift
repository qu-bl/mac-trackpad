import AppKit
import SwiftUI
import QuartzCore

/// All coordinates are AppKit points, measured from the lower left. The video
/// occupies the same rectangle even while the outline is changing shape.
enum MirrorGeometry {
    static let controls: CGFloat = 38
    static let margin: CGFloat = 6
    // Apply the visual minimum in Mac points after scaling each Android corner.
    // This also keeps the first frame rounded while display metadata is in flight.
    static let minimumScreenRadius: CGFloat = 6

    // Android radius values are pixels in the logical display, not the encoded
    // video resolution. Use the same local path for drawing and hit testing.
    static func screenPath(in rect: CGRect, display: MirrorDisplay?) -> CGPath {
        let scale = display.map { min(rect.width / $0.size.width, rect.height / $0.size.height) } ?? 0
        let limit = min(rect.width, rect.height) / 2
        func radius(_ pixels: CGFloat?) -> CGFloat {
            min(limit, max(minimumScreenRadius, (pixels ?? 0) * scale))
        }
        // AppKit's nonflipped video coordinates have their origin at bottom left.
        let radii = RectangleCornerRadii(topLeading: radius(display?.bottomLeft), bottomLeading: radius(display?.topLeft),
                                         bottomTrailing: radius(display?.topRight), topTrailing: radius(display?.bottomRight))
        return UnevenRoundedRectangle(cornerRadii: radii, style: .circular).path(in: rect).cgPath
    }

    static func frame(pixels: CGSize, visible: CGRect, previous: CGRect?, scale: CGFloat) -> CGRect {
        let width = max(1, pixels.width), height = max(1, pixels.height)
        let maxH = max(1, floor(visible.height - controls - margin - 26))
        let maxW = max(1, floor(visible.width - 2 * margin - 32))
        let factor = min(maxW / width, maxH / height, min(maxW,maxH) * scale / max(width,height))
        let w = (width * factor).rounded() + margin * 2
        let h = (height * factor).rounded() + controls + margin
        let center = previous.map { content(in: $0) } ?? visible
        let x = min(visible.maxX - w, max(visible.minX, (center.midX - w/2).rounded()))
        let y = min(visible.maxY - h, max(visible.minY, (center.midY - (h - controls + margin)/2).rounded()))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    static func content(in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + margin, y: frame.minY + margin,
               width: max(0, frame.width - 2 * margin), height: max(0, frame.height - controls - margin))
    }

    static func contour(in frame: CGRect, progress: CGFloat) -> CGRect {
        let screen = content(in: frame)
        let p = min(1, max(0, progress))
        return CGRect(x: screen.minX - p * margin, y: screen.minY - p * margin,
                      width: screen.width + p * 2 * margin, height: screen.height + p * (controls + margin))
    }

    // Keep each animated edge on a physical pixel. Rounding the width and
    // origin separately can shift one side by a pixel during the spring.
    static func glassFrame(in frame: CGRect, progress: CGFloat, backingScale: CGFloat) -> CGRect {
        let rect = contour(in: frame, progress: progress)
        let scale = max(1, backingScale)
        func align(_ edge: CGFloat) -> CGFloat { (edge * scale).rounded() / scale }
        let x = align(rect.minX), y = align(rect.minY)
        return CGRect(x: x, y: y, width: align(rect.maxX) - x, height: align(rect.maxY) - y)
    }

    static func hover(_ point: CGPoint, in frame: CGRect, expanded: Bool) -> Bool {
        guard frame.contains(point) else { return false }
        let screen = content(in: frame)
        if screen.contains(point) { return point.y >= screen.maxY - 10 }
        return expanded
    }

    static func pixels(_ p: CGPoint, in bounds: CGRect, size: CGSize) -> CGPoint {
        CGPoint(x: (p.x - bounds.minX) * size.width / max(1,bounds.width),
                y: (bounds.maxY - p.y) * size.height / max(1,bounds.height))
    }
}

/// Analytic critically damped spring. Reversing direction conserves the current
/// position and velocity, even if the pointer crosses the trigger several times.
struct MirrorSpring {
    private(set) var value: CGFloat = 0
    private var velocity: CGFloat = 0

    mutating func advance(to target: CGFloat, response: CGFloat, elapsed: CGFloat) {
        let omega = 2 * CGFloat.pi / response
        let dt = max(0, elapsed)
        let decay = exp(-omega * dt)
        let error = value - target
        let c = velocity + omega * error
        value = target + (error + c * dt) * decay
        velocity = (velocity - omega * c * dt) * decay
        if abs(value - target) < 0.0005 && abs(velocity) < 0.01 { finish(at: target) }
    }

    mutating func finish(at target: CGFloat) {
        value = target
        velocity = 0
    }
}

#if compiler(>=6.4)
// The video must stay borderless when collapsed. Resolve the platform's actual
// window corners in an offscreen AppKit container, without displaying a window.
@available(macOS 27.0, *)
@MainActor private final class MirrorCornerReader: NSView {
    override var cornerConfiguration: NSViewCornerConfiguration? { .corners(radius: .containerConcentric) }

    static func windowRadius(in rect: CGRect, appearance: NSAppearance) -> CGFloat? {
        let sample = NSWindow(contentRect: rect, styleMask: [.titled, .fullSizeContentView],
                              backing: .buffered, defer: true)
        sample.isReleasedWhenClosed = false
        sample.isRestorable = false
        sample.appearance = appearance
        let reader = MirrorCornerReader(frame: rect)
        sample.contentView = reader
        reader.layoutSubtreeIfNeeded()
        reader.invalidateCornerConfiguration()
        guard let radii = reader.effectiveCornerRadii, radii.topLeft > 0 else { return nil }
        return radii.topLeft
    }
}

#endif

// Adapted from Samport v1.2.1, PhoneMirrorHoverRootView and its header.
// Copyright (c) 2026 Le Chau Kha (lechaukha12). See Samport-LICENSE.txt.
// The backdrop wraps the whole screen and shares one outline with the toolbar.
@MainActor final class PhoneMirrorHoverRootView: NSView {
    private let backdrop = NSGlassEffectView()
    // One full-size glass content view. Position buttons relative to its top,
    // without an independently composited strip ending at the video edge.
    private final class Controls: NSView {
        override var isFlipped: Bool { true }
    }
    private let videoMask = CAShapeLayer()
    private var systemRadius: CGFloat?
    private var glassHitArea: CGPath?
    var display: MirrorDisplay? {
        didSet {
            guard oldValue != display else { return }
            if let display {
                let pixels = [display.topLeft, display.topRight, display.bottomRight, display.bottomLeft]
                let radii = pixels.map { String(Int($0)) }.joined(separator: "、")
                phoneView.setAccessibilityHelp("安卓屏幕圆角半径从左上角起顺时针依次为" + radii + "像素。镜像画面最小圆角为\(Int(MirrorGeometry.minimumScreenRadius))点。")
            } else {
                phoneView.setAccessibilityHelp(nil)
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
            window?.invalidateShadow()
        }
    }
    private let toolbar = Controls()
    private let phoneView: NSView
    private var screenPath: CGPath?
    private var lastPointer: CGPoint?
    private var lastOutline: CGRect?
    private var buttons: [NSButton] = []
    private var trackingArea: NSTrackingArea?
    private var displayTimer: CADisplayLink?
    private var lastFrame: CFTimeInterval = 0
    private var expanded = false
    private var shape = MirrorSpring()
    private var opacity = MirrorSpring()
    private var initial: (CGPoint, CGRect)?
    var command: ((Int) -> Void)?
    var moveWindow: ((CGRect) -> Void)?

    init(phoneView: NSView) {
        self.phoneView = phoneView
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        backdrop.isHidden = true
        backdrop.style = .regular
        toolbar.autoresizingMask = [.width, .height]
        backdrop.contentView = toolbar
        phoneView.setAccessibilityElement(true)
        phoneView.setAccessibilityRole(.group)
        phoneView.setAccessibilityLabel("安卓镜像画面")
        phoneView.wantsLayer = true
        phoneView.layer?.mask = videoMask
        addSubview(backdrop)
        addSubview(phoneView)
        configureButtons()
    }

    required init?(coder: NSCoder) { fatalError() }

    // A borderless window has no titlebar superview. Ask AppKit to build its
    // standard buttons and give them the same actions as our keyboard commands.
    private func configureButtons() {
        let lights: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let icons = ["chevron.backward", "circle.grid.3x3.fill", "rectangle.portrait.on.rectangle.portrait"]
        let fallback = ["chevron.left", "house", "rectangle.on.rectangle"]
        for (index, title) in ["关闭镜像","最小化","切换大小","返回","主屏幕","最近任务"].enumerated() {
            let button: NSButton
            if index < 3, let native = NSWindow.standardWindowButton(lights[index],
                for: [.titled, .closable, .miniaturizable, .resizable]) {
                button = native
                button.sizeToFit()
                button.isEnabled = true
            } else {
                let symbol = index < 3 ? ["xmark.circle", "minus.circle", "plus.circle"][index] : icons[index-3]
                let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
                    ?? NSImage(systemSymbolName: fallback[max(0, index-3)], accessibilityDescription: title)
                button = NSButton(frame: .zero)
                button.title = ""
                button.isBordered = false
                button.imagePosition = .imageOnly
                button.image = icon?.withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
                button.contentTintColor = .secondaryLabelColor
                button.setButtonType(.momentaryChange)
            }
            button.tag = index
            button.target = self
            button.action = #selector(performAction(_:))
            button.toolTip = title
            button.setAccessibilityLabel(title)
            button.focusRingType = .none
            toolbar.addSubview(button)
            buttons.append(button)
        }
    }

    @objc private func performAction(_ sender: NSButton) { command?(sender.tag) }

    override func layout() {
        super.layout()
        guard bounds.width > 2 * MirrorGeometry.margin, bounds.height > MirrorGeometry.controls + MirrorGeometry.margin else { return }
        let screen = MirrorGeometry.content(in: bounds)
        phoneView.frame = screen
        let clip = MirrorGeometry.screenPath(in: phoneView.bounds, display: display)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        videoMask.frame = phoneView.bounds
        videoMask.contentsScale = window?.backingScaleFactor ?? 1
        videoMask.path = clip
        CATransaction.commit()
        var translation = CGAffineTransform(translationX: screen.minX, y: screen.minY)
        screenPath = clip.copy(using: &translation)
        #if compiler(>=6.4)
        if #available(macOS 27.0, *), systemRadius == nil {
            systemRadius = MirrorCornerReader.windowRadius(in: bounds, appearance: effectiveAppearance)
            if let systemRadius { backdrop.cornerRadius = systemRadius }
        }
        #endif
        let spacing = min(36, max(19, (bounds.width - 75) / 3))
        let compact = bounds.width < 180
        for (index, button) in buttons.enumerated() {
            let size: NSSize
            let x: CGFloat
            if index < 3 {
                size = button.frame.width > 0 ? button.frame.size : NSSize(width: 14, height: 14)
                x = (compact ? 12 : 15) + CGFloat(index) * (compact ? 17 : 20)
            } else {
                size = NSSize(width: spacing, height: 30)
                x = bounds.width - 6 - spacing * (CGFloat(5 - index) + 0.5)
            }
            button.frame = NSRect(x: (x - size.width/2).rounded(), y: ((MirrorGeometry.controls - size.height)/2).rounded(),
                                  width: size.width, height: size.height)
        }
        render()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        systemRadius = nil
        lastOutline = nil
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseMoved(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }
    override func mouseUp(with event: NSEvent) {
        initial = nil
        updateHover()
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard expanded, let window else { return }
        if event.clickCount == 2 { command?(2); return }
        initial = (NSEvent.mouseLocation, window.frame)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let (origin, frame) = initial else { return }
        let m = NSEvent.mouseLocation
        moveWindow?(frame.offsetBy(dx: m.x - origin.x, dy: m.y - origin.y))
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let local = convert(point, from: superview)
        if screenPath?.contains(local) == true { return hit }
        guard expanded, glassHitArea?.contains(local) == true else { return nil }
        // Native glass can report its backdrop as the hit even over a control.
        // Resolve the visible buttons in their own coordinates during animation.
        if toolbar.alphaValue > 0.05, let button = buttons.first(where: {
            !$0.isHidden && $0.bounds.contains($0.convert(local, from: self))
        }) { return button }
        return self
    }

    func updateHover() {
        guard let window, window.isVisible, !window.isMiniaturized, NSEvent.pressedMouseButtons == 0 else { return }
        let p = NSEvent.mouseLocation, frame = window.frame
        let local = window.convertPoint(fromScreen: p)
        let inside = screenPath?.contains(local) == true
        let wasInside = lastPointer.map { screenPath?.contains($0) == true } ?? false
        lastPointer = local
        let overBar = frame.contains(p) && local.y >= phoneView.frame.maxY
        // A fast upward motion can skip the 10pt band in a single event. While
        // the bar unfolds, the transparent part still belongs to the window below.
        if overBar && (wasInside || (expanded && shape.value < 0.99)) {
            setPresented(true)
            return
        }
        let active = inside ? MirrorGeometry.hover(p, in: frame, expanded: expanded)
                            : expanded && glassHitArea?.contains(local) == true
        setPresented(active && NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0) == window.windowNumber)
    }

    func setPresented(_ show: Bool, animated: Bool = true) {
        guard expanded != show || !animated else { return }
        expanded = show
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true else {
            let target: CGFloat = show ? 1 : 0
            shape.finish(at: target)
            opacity.finish(at: target)
            endAnimation()
            render()
            return
        }
        if displayTimer == nil {
            lastFrame = CACurrentMediaTime()
            let link = displayLink(target: self, selector: #selector(tick))
            link.add(to: .main, forMode: .common)
            displayTimer = link
        }
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        let elapsed = now - lastFrame
        lastFrame = now
        let target: CGFloat = expanded ? 1 : 0
        shape.advance(to: target, response: 0.28, elapsed: elapsed)
        opacity.advance(to: target, response: expanded ? 0.70 : 0.14, elapsed: elapsed)
        render()
        if shape.value == target && opacity.value == target { endAnimation() }
    }

    private func endAnimation() {
        displayTimer?.invalidate()
        displayTimer = nil
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endAnimation() }
        super.viewWillMove(toWindow: newWindow)
    }

    private func render() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let progress = max(0, min(1, shape.value))
        let hidden = progress == 0
        if backdrop.isHidden != hidden {
            // A transparent NSWindow casts its own shadow around the entire
            // composited alpha mask. Let the native glass draw the exposed rim
            // alone, and restore the phone's shadow once the glass is gone.
            backdrop.isHidden = hidden
            window?.hasShadow = hidden
        }
        if hidden {
            if lastOutline != nil { window?.invalidateShadow() }
            lastOutline = nil
        } else {
            toolbar.alphaValue = max(0, min(1, opacity.value))
            backdrop.alphaValue = progress
            let rect = MirrorGeometry.glassFrame(in: bounds, progress: progress,
                                                 backingScale: window?.backingScaleFactor ?? 1)
            guard lastOutline != rect else { return }
            lastOutline = rect
            // AppKit renders the material, highlights, continuous corners and
            // contrast adjustments. Only hit testing needs a matching path.
            backdrop.frame = rect
            toolbar.frame = backdrop.bounds
            glassHitArea = RoundedRectangle(cornerRadius: backdrop.cornerRadius, style: .continuous)
                .path(in: rect).cgPath
        }
    }
}
