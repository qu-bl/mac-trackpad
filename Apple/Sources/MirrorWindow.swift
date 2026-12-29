import AppKit
import AVFoundation
import QuartzCore
import CoreImage

@MainActor private final class PhoneWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor private final class PhoneView: NSView {
    weak var phone: MirrorWindow?
    let screen = AVSampleBufferDisplayLayer()
    var videoRect: CGRect { bounds }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.055, alpha: 1).cgColor
        screen.videoGravity = .resize
        layer?.addSublayer(screen)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screen.frame = videoRect
        CATransaction.commit()
    }
    override func mouseDown(with event: NSEvent) { phone?.pointer(event, action: 0) }
    override func mouseDragged(with event: NSEvent) {
        phone?.pointer(event, action: 2)
        phone?.offerDrag(event)
    }
    override func mouseUp(with event: NSEvent) {
        phone?.pointer(event, action: 1)
        (superview as? PhoneMirrorHoverRootView)?.updateHover()
    }
    override func rightMouseDown(with event: NSEvent) { phone?.action(4) }
    override func otherMouseDown(with event: NSEvent) { if event.buttonNumber == 2 { phone?.action(3) } }
    override func scrollWheel(with event: NSEvent) { phone?.scroll(event) }
    override func keyDown(with event: NSEvent) { phone?.keyboard(event, down: true) }
    override func keyUp(with event: NSEvent) { phone?.keyboard(event, down: false) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "w": phone?.close()
        case "m": phone?.minimize()
        case "=", "+": phone?.resize(0.085)
        case "-": phone?.resize(-0.085)
        case "0": phone?.resetSize()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

@MainActor final class MirrorWindow: NSObject, NSWindowDelegate {
    fileprivate let window = PhoneWindow(contentRect: .zero, styleMask: [.borderless,.miniaturizable],
                                         backing: .buffered, defer: false)
    private lazy var chrome = PhoneMirrorHoverRootView(phoneView: view)
    private let view = PhoneView(frame: .zero)
    private let session: MirrorSession
    private let makeProbe: () -> MirrorTransfer
    private var displayProbe: MirrorTransfer?
    private let drag: MirrorDrag
    private let ended: (Bool) -> Void
    private var size = CGSize.zero
    private var scale: CGFloat = 0.91
    private var shown = false
    private var stopped = false
    private var touch: CGPoint?
    private var deferredTouch: CGPoint?
    private var held = Set<Int>()
    // The producer never mutates a sample once ownership is handed to the renderer.
    private struct ReadyFrame: @unchecked Sendable { let sample: CMSampleBuffer }

    init(endpoint: MirrorEndpoint, adb: URL, jar: URL, drag: MirrorDrag, ended: @escaping (Bool) -> Void) {
        self.makeProbe = { MirrorTransfer(adb: adb, endpoint: endpoint) }
        self.session = MirrorSession(endpoint: endpoint, adb: adb, jar: jar)
        self.drag = drag
        self.ended = ended
        super.init()
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isReleasedWhenClosed = false
        window.hasShadow = true
        window.animationBehavior = .none
        window.hidesOnDeactivate = false
        window.isRestorable = false
        window.title = "极简触控板 · Android 镜像"
        window.delegate = self
        window.contentView = chrome
        window.acceptsMouseMovedEvents = true
        window.isMovable = false
        view.phone = self
        drag.previewAt = { [weak self] point in self?.preview(point) }
        chrome.moveWindow = { [weak self] in self?.move(to: $0) }
        chrome.command = { [weak self] index in
            switch index {
            case 0: self?.close()
            case 1: self?.minimize()
            case 2: self?.zoom()
            case 3: self?.action(4)
            case 4: self?.action(3)
            case 5: self?.action(187)
            default: break
            }
        }
        session.start(displayChanged: { [weak self] pixels in
            DispatchQueue.main.async { self?.refreshDisplay(for: pixels) }
        }, frame: { [weak self] buffer, size in
            let ready = ReadyFrame(sample: buffer)
            DispatchQueue.main.async { [weak self] in self?.display(ready.sample, size) }
        }, failed: { [weak self] in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.stopped else { return }
                self.ended(true)
            }
        })
    }
    // A new stream session can also mean a 180° turn with unchanged dimensions.
    private func refreshDisplay(for pixels: CGSize) {
        guard !stopped else { return }
        displayProbe?.cancel()
        if size != pixels { chrome.display = nil }
        let probe = makeProbe()
        displayProbe = probe
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = probe.displayGeometry(video: pixels)
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.stopped, self.displayProbe === probe else { return }
                self.displayProbe = nil
                self.chrome.display = result
            }
        }
    }

    private lazy var imageContext = CIContext(options: [.cacheIntermediates: false])
    private func preview(_ point: CGPoint) -> CGImage? {
        // Read our own decoded surface just once per Files drag. No Mac screen
        // recording and no need to wait for Android's accessibility tree.
        guard let pixels = view.screen.sampleBufferRenderer.displayedPixelBuffer() else { return nil }
        let frame = CIImage(cvPixelBuffer: pixels)
        let w = min(0.60 * frame.extent.width, 680)
        let h = w * 0.314
        let x = min(max(0,point.x * frame.extent.width - w * 0.40), frame.extent.width-w)
        let y = min(max(0,(1-point.y) * frame.extent.height - h/2), frame.extent.height-h)
        let rect = CGRect(x:x,y:y,width:w,height:h).intersection(frame.extent).integral
        guard let crop = imageContext.createCGImage(frame,from:rect) else { return nil }
        return MirrorTransfer.pngPreview(crop)
    }
    private func display(_ buffer: CMSampleBuffer, _ pixels: CGSize) {
        guard !stopped else { return }
        if size != pixels {
            cancelTouch()
            drag.cancelGesture()
            view.screen.sampleBufferRenderer.flush()
            size = pixels
            arrange()
        }
        let renderer = view.screen.sampleBufferRenderer
        if renderer.requiresFlushToResumeDecoding || renderer.status == .failed { renderer.flush() }
        renderer.enqueue(buffer)
        guard !shown else { return }
        shown = true
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        chrome.updateHover()
    }
    private func arrange() {
        guard size.width > 0, let screen = window.screen ?? NSScreen.main else { return }
        let frame = MirrorGeometry.frame(pixels: size, visible: screen.visibleFrame,
                                          previous: shown ? window.frame : nil, scale: scale)
        window.setFrame(frame, display: true)
        chrome.layoutSubtreeIfNeeded()
        window.invalidateShadow()
    }
    fileprivate func move(to rect: CGRect) {
        let area = (NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? window.screen)?.visibleFrame
        var origin = rect.origin
        if let area { origin.y = max(area.minY, min(area.maxY - rect.height, origin.y)) }
        window.setFrameOrigin(origin)
    }
    fileprivate func resize(_ delta: CGFloat) { scale = max(0.55,min(1,scale+delta)); arrange() }
    fileprivate func zoom() { scale = scale > 0.95 ? 0.75 : 1; arrange() }
    fileprivate func resetSize() { scale = 0.91; arrange() }
    func bringForward() {
        guard shown, !stopped else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
    fileprivate func minimize() { chrome.setPresented(false, animated: false); window.miniaturize(nil) }
    fileprivate func close() { if !stopped { ended(false) } }
    func windowShouldClose(_ sender: NSWindow) -> Bool { close(); return false }
    func windowDidResignKey(_ notification: Notification) {
        chrome.setPresented(false, animated: false)
        for code in held { session.send(MirrorControl.key(code, down:false)) }
        held.removeAll()
        cancelTouch()
    }
    func stop() {
        stopped = true
        displayProbe?.cancel()
        displayProbe = nil
        chrome.setPresented(false, animated: false)
        cancelTouch()
        session.stop()
        window.delegate = nil
        window.orderOut(nil)
        view.screen.sampleBufferRenderer.flush()
    }
    private func cancelTouch() {
        deferredTouch = nil
        if let touch { session.send(MirrorControl.touch(3, at: touch, size: size)) }
        touch = nil
    }
    fileprivate func action(_ code: Int) {
        session.send(MirrorControl.key(code, down:true) + MirrorControl.key(code, down:false))
    }
    private func pixel(_ event: NSEvent) -> CGPoint {
        MirrorGeometry.pixels(view.convert(event.locationInWindow, from: nil), in: view.videoRect, size: size)
    }
    private var quartzFrame: CGRect {
        let rect = window.convertToScreen(view.convert(view.videoRect, to: nil))
        return CGRect(x: rect.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - rect.maxY,
                      width: rect.width, height: rect.height)
    }
    fileprivate func offerDrag(_ event: NSEvent) { drag.offer(in: view, event: event) }
    fileprivate func pointer(_ event: NSEvent, action: Int) {
        let p = pixel(event)
        if action == 0 {
            guard CGRect(origin: .zero, size: size).contains(p) else { return }
            touch = p
            window.makeFirstResponder(view)
        }
        let consumed = drag.local(event, video: quartzFrame)
        if action == 0 {
            deferredTouch = consumed ? p : nil
            if consumed { touch = nil; return }
        } else if let origin = deferredTouch {
            if action == 1 {
                deferredTouch = nil
                if !consumed {
                    session.send(MirrorControl.touch(0, at: origin, size: size) + MirrorControl.touch(1, at: origin, size: size))
                }
            }
            return
        }
        guard let last = touch else { return }
        if consumed {
            session.send(MirrorControl.touch(1, at: last, size: size))
            touch = nil
            return
        }
        session.send(MirrorControl.touch(action, at: p, size: size))
        touch = action == 1 ? nil : p
    }
    fileprivate func scroll(_ event: NSEvent) {
        let divisor: CGFloat = event.hasPreciseScrollingDeltas ? 512 : 16
        let delta = CGPoint(x:event.scrollingDeltaX/divisor, y:event.scrollingDeltaY/divisor)
        session.send(MirrorControl.scroll(delta, at: pixel(event), size: size))
    }
    fileprivate func keyboard(_ event: NSEvent, down: Bool) {
        if down && event.keyCode == 53 && drag.cancelPendingDrop() { return }
        if event.modifierFlags.contains(.command) { return }
        if let code = MirrorControl.androidKey(event.keyCode) {
            if down { held.insert(code) } else { held.remove(code) }
            session.send(MirrorControl.key(code, down: down, meta: MirrorControl.meta(event.modifierFlags),
                                          repeatCount: event.isARepeat ? 1 : 0))
        } else if down, let text = event.characters { session.send(MirrorControl.text(text)) }
    }
}
