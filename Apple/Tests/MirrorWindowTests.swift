import AppKit

@main struct MirrorWindowTests {
    private static func checkContour(frame: CGRect, screen: CGRect) {
        var previous = MirrorGeometry.contour(in: frame, progress: 0)
        precondition(previous == screen)
        for progress: CGFloat in [0.25, 0.5, 0.75, 1] {
            let next = MirrorGeometry.contour(in: frame, progress: progress)
            precondition(next.minX < previous.minX && next.maxX > previous.maxX)
            precondition(next.minY < previous.minY && next.maxY > previous.maxY)
            previous = next
        }
        precondition(previous == frame)
        for scale: CGFloat in [1, 2] {
            var prior = screen
            for step in 0...120 {
                let rect = MirrorGeometry.glassFrame(in: frame, progress: CGFloat(step)/120, backingScale: scale)
                for edge in [rect.minX, rect.minY, rect.maxX, rect.maxY] {
                    precondition((edge * scale).rounded() == edge * scale)
                }
                precondition(rect.contains(prior) && frame.contains(rect))
                prior = rect
            }
            precondition(prior == frame)
        }
    }

    private static func checkScreenMask() {
        let report = MirrorDisplay(size: CGSize(width: 1200,height: 2400),
                                   topLeft: 0, topRight: 120, bottomRight: 60, bottomLeft: 12)
        let square = MirrorDisplay(size: report.size, topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0)
        let small = MirrorDisplay(size: report.size, topLeft: 1, topRight: 3, bottomRight: 5, bottomLeft: 6)
        for scale: CGFloat in [0.2, 0.5, 1] {
            let rect = CGRect(x: 3, y: 7, width: 1200*scale, height: 2400*scale)
            // A quarter circle intersects its diagonal at r * (1 - 1/√2).
            func check(_ display: MirrorDisplay?, _ expected: [CGFloat]) {
                let path = MirrorGeometry.screenPath(in: rect, display: display)
                for (index, radius) in expected.enumerated() {
                    func contains(_ inset: CGFloat) -> Bool {
                        let x = (index == 0 || index == 3) ? rect.minX + inset : rect.maxX - inset
                        let y = index < 2 ? rect.maxY - inset : rect.minY + inset
                        return path.contains(CGPoint(x: x, y: y))
                    }
                    let edge = radius * (1 - 1 / CGFloat(2).squareRoot())
                    precondition(!contains(edge - 0.2) && contains(edge + 0.2))
                }
            }
            check(report, [6, 120*scale, 60*scale, max(6, 12*scale)])
            for display in [nil, square, small] { check(display, [6, 6, 6, 6]) }
        }
        let tiny = CGRect(x: 0, y: 0, width: 8, height: 12)
        let mask = MirrorGeometry.screenPath(in: tiny, display: nil)
        precondition(mask.contains(CGPoint(x: 4, y: 0.1)) && !mask.contains(CGPoint(x: 0.2, y: 0.2)))
        print("PASS 6 pt minimum for zero, small and missing radii, independent larger corners at three scales")
    }

    private static func checkHover(frame: CGRect, screen: CGRect) {
        let top = CGPoint(x: screen.midX, y: screen.maxY - 9.5)
        let below = CGPoint(x: screen.midX, y: screen.maxY - 10.5)
        let controls = CGPoint(x: screen.midX, y: frame.maxY - MirrorGeometry.controls / 2)
        precondition(!MirrorGeometry.hover(below, in: frame, expanded: false))
        precondition(MirrorGeometry.hover(controls, in: frame, expanded: true))
        for expanded in [false, true] {
            precondition(MirrorGeometry.hover(top, in: frame, expanded: expanded))
            precondition(!MirrorGeometry.hover(CGPoint(x: screen.midX, y: screen.midY), in: frame, expanded: expanded))
            precondition(!MirrorGeometry.hover(CGPoint(x: frame.maxX + 1, y: top.y), in: frame, expanded: expanded))
            precondition(!MirrorGeometry.hover(CGPoint(x: screen.midX, y: frame.maxY + 1), in: frame, expanded: expanded))
            for edge in [CGPoint(x: frame.minX + 3, y: screen.midY),
                         CGPoint(x: frame.maxX - 3, y: screen.midY),
                         CGPoint(x: screen.midX, y: frame.minY + 3)] {
                precondition(MirrorGeometry.hover(edge, in: frame, expanded: expanded) == expanded)
            }
        }
    }

    private static func checkReversal() {
        var spring = MirrorSpring()
        var fast = MirrorSpring()
        for _ in 0..<8 { spring.advance(to: 1, response: 0.28, elapsed: 1.0 / 60) }
        for _ in 0..<16 { fast.advance(to: 1, response: 0.28, elapsed: 1.0 / 120) }
        precondition(abs(fast.value - spring.value) < 0.0001)
        let halfway = spring.value
        precondition(halfway > 0.5 && halfway < 1)
        spring.advance(to: 0, response: 0.28, elapsed: 0)
        precondition(abs(halfway - spring.value) < 0.0001)
        for _ in 0..<12 { spring.advance(to: 0, response: 0.28, elapsed: 1.0 / 120) }
        precondition(spring.value > 0 && spring.value < halfway)
        for target: CGFloat in [1, 0] {
            for _ in 0..<120 { spring.advance(to: target, response: 0.28, elapsed: 1.0 / 120) }
            precondition(spring.value == target)
        }
        print("PASS spring continuity, interruption, settling and 60/120 Hz agreement")
    }

    // A WindowServer session is required to create native controls. No visible
    // window, process launch, phone, or synthetic system events are needed.
    @MainActor private static func checkToolbar() {
        _ = NSApplication.shared
        let content = NSView()
        let root = PhoneMirrorHoverRootView(phoneView: content)
        root.frame = CGRect(x:0,y:0,width:350,height:778)
        root.layoutSubtreeIfNeeded()
        let saved = content.frame
        precondition(saved == CGRect(x:6,y:6,width:338,height:734))
        root.display = MirrorDisplay(size: saved.size, topLeft: 48, topRight: 0, bottomRight: 0, bottomLeft: 0)
        let blank = CGPoint(x: 174,y: 760)
        precondition(root.hitTest(blank) == nil)
        let corner = CGPoint(x:11, y:735)
        precondition(root.hitTest(corner) == nil)
        root.setPresented(true, animated:false)
        precondition(root.hitTest(blank) === root)
        precondition(root.hitTest(corner) === root)
        precondition(root.hitTest(NSPoint(x:10,y:12)) === content)
        guard let glass = root.subviews.compactMap({ $0 as? NSGlassEffectView }).first,
              let toolbar = glass.contentView else { preconditionFailure("No native glass") }
        precondition(!glass.isHidden && glass.frame == root.bounds && glass.cornerRadius > 0)
        precondition(toolbar.frame == glass.bounds && toolbar.subviews.allSatisfy { $0 is NSButton })
        precondition(root.subviews.count == 2 && root.subviews.first === glass)
        print("PASS single full-size glass, no header strip, native radius", glass.cornerRadius)
        precondition(root.hitTest(CGPoint(x:120,y:734)) === content)
        var result:[Int] = []
        root.command = { result.append($0) }
        let buttons = toolbar.subviews.compactMap { $0 as? NSButton }
        precondition(buttons.count == 6)
        for b in buttons {
            let center = root.convert(NSPoint(x:b.bounds.midX,y:b.bounds.midY), from:b)
            precondition(center.y > saved.maxY && center.y < root.bounds.maxY)
            precondition(root.hitTest(center) === b)
            b.performClick(nil)
        }
        precondition(result == [0,1,2,3,4,5])
        root.display = MirrorDisplay(size: saved.size, topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 0)
        precondition(root.hitTest(corner) === content)
        root.setPresented(false, animated:false)
        precondition(glass.isHidden)
        let tip = CGPoint(x: saved.minX + 1, y: saved.minY + 1)
        let inside = CGPoint(x: saved.minX + 2, y: saved.minY + 2)
        precondition(root.hitTest(tip) == nil && root.hitTest(inside) === content)
        precondition(content.accessibilityHelp()?.contains("0、0、0、0像素") == true)
        precondition(content.accessibilityHelp()?.contains("6点") == true)
        root.display = nil
        precondition(root.hitTest(tip) == nil && root.hitTest(inside) === content)
        precondition(root.hitTest(blank) == nil && content.frame == saved)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.contentView = root
        root.layoutSubtreeIfNeeded()
        for _ in 0..<3 {
            root.setPresented(true, animated: false)
            precondition(!glass.isHidden && !window.hasShadow && content.frame == saved)
            root.setPresented(false, animated: false)
            precondition(glass.isHidden && window.hasShadow && content.frame == saved)
        }
        print("PASS native glass without duplicate window shadow, toolbar buttons, drag surface and video hit area")
    }

    @MainActor static func main() {
        if CGSessionCopyCurrentDictionary() != nil || CommandLine.arguments.contains("--appkit") { checkToolbar() }
        checkReversal()
        precondition(MirrorGeometry.margin == 6 && MirrorGeometry.controls == 38)
        checkScreenMask()
        for visible in [CGRect(x:0,y:35,width:1440,height:840),
                        CGRect(x:-1600, y:-190,width:1600,height:950)] {
            var previous: CGRect?
            for size in [CGSize(width:1116,height:2480),CGSize(width:2480,height:1116),CGSize(width:1600,height:2200)] {
                for scale in [0.55,0.91,1.0] {
                    let frame = MirrorGeometry.frame(pixels:size,visible:visible,previous:previous,scale:scale)
                    precondition(visible.contains(frame))
                    let screen = MirrorGeometry.content(in: frame)
                    precondition(screen.maxY + MirrorGeometry.controls == frame.maxY)
                    precondition(screen.minY == frame.minY + MirrorGeometry.margin)
                    precondition(screen.minX == frame.minX + MirrorGeometry.margin)
                    precondition(screen.maxX == frame.maxX - MirrorGeometry.margin)
                    let center = MirrorGeometry.pixels(CGPoint(x:screen.midX,y:screen.midY),in:screen,size:size)
                    precondition(abs(center.x-size.width/2)<0.01 && abs(center.y-size.height/2)<0.01)
                    precondition(MirrorGeometry.pixels(CGPoint(x:screen.minX,y:screen.maxY),in:screen,size:size) == .zero)
                    precondition(abs(screen.width / screen.height - size.width / size.height) < 0.012)
                    checkContour(frame: frame, screen: screen)
                    checkHover(frame: frame, screen: screen)
                    previous = frame
                }
            }
        }
        print("PASS mirror geometry, contour, hover, rotation, scaling and negative display origin")
    }
}
