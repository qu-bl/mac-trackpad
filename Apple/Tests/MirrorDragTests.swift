import AppKit
import CoreGraphics

private extension MirrorDragGesture {
    func canDrop(_ point: CGPoint, desktop: Bool) -> Bool {
        destination(at: point) { _ in desktop ? URL(fileURLWithPath: "/tmp") : nil } != nil
    }
}

@main struct MirrorDragTests {
    @MainActor static func main() throws {
        let frame = CGRect(x: 30, y: 30, width: 350, height: 680)
        let start = CGPoint(x: 143, y: 325), end = CGPoint(x: 550, y: 160)
        let input = MirrorDragGesture(origin: start, start: 1, window: frame)
        var swipe = input, held = input, drag = input
        swipe.update(CGPoint(x: 168, y: 327), at: 1.14)
        swipe.update(end, at: 2)
        precondition(swipe.cancelled && !swipe.canDrop(end, desktop: true))
        held.update(start, at: 3.5)
        precondition(!held.moved && !held.canDrop(start, desktop: true))
        drag.update(CGPoint(x: 145, y: 326), at: 1.06)
        drag.update(CGPoint(x: 180, y: 325), at: 1.7)
        precondition(drag.moved && !drag.canDrop(start, desktop: true))
        precondition(!drag.canDrop(end, desktop: false) && drag.canDrop(end, desktop: true))
        precondition(!drag.canDrop(CGPoint(x: 383, y: 130), desktop: true))

        var selected = MirrorDragGesture(origin:start,start:1,window:frame,selectedPress:true)
        selected.update(CGPoint(x:148,y:325),at:1.01)
        precondition(!selected.moved && !selected.cancelled)
        selected.update(end,at:1.04)
        precondition(selected.moved && !selected.cancelled && selected.canDrop(end,desktop:true))

        var direct = input
        direct.update(CGPoint(x: 149, y: 325), at: 1.47)
        precondition(direct.moved && !direct.cancelled)
        precondition(!direct.canDrop(start, desktop: true))
        var minimal = input
        minimal.update(CGPoint(x: 148, y: 325), at: 1.47)
        precondition(!minimal.moved && !minimal.cancelled)

        let full = CGRect(x: -500, y: -500, width: 2500, height: 2000)
        func window(_ id: Int, _ level: CGWindowLevelKey, _ rect: CGRect) -> [String: Any] {
            [kCGWindowLayer as String: NSNumber(value: CGWindowLevelForKey(level)),
             kCGWindowOwnerPID as String: NSNumber(value: 721),
             kCGWindowNumber as String: NSNumber(value: id),
             kCGWindowBounds as String: rect.dictionaryRepresentation]
        }
        let background = window(1, .desktopIconWindow, full)
        let app = window(2, .normalWindow, frame)
        let overlay = window(3, .statusWindow, full)
        let order = [overlay, app, background]
        precondition(MirrorHit.classify(end, windows: order, ignoring: 3) == .desktop)
        precondition(MirrorHit.classify(start, windows: order, ignoring: 3) == .window(721, frame))
        precondition(MirrorHit.classify(end, windows: order, ignoring: nil) == .blocked)
        precondition(MirrorHit.classify(end, windows: [], ignoring: nil) == .blocked)
        precondition(MirrorHit.classify(end, windows: [window(5, .normalWindow, full), background],
                                         ignoring: nil) != .desktop)
        let nativeImage = window(6, .draggingWindow, full)
        precondition(MirrorHit.classify(end, windows: [nativeImage, background], ignoring: nil) == .desktop)
        precondition(MirrorHit.classify(start, windows: [nativeImage, app, background], ignoring: nil) == .window(721, frame))

        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory:true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let item = root.appendingPathComponent("note.txt")
        let endpoint = MirrorEndpoint(Data("live\t12\tfixture\n".utf8))!
        let selection = MirrorSelection(paths: ["/sdcard/note.txt"], bounds: .zero)
        let queue = DispatchQueue(label: "test.drop")
        func source() -> MirrorPromise {
            let job = MirrorTransfer(adb: root.appendingPathComponent("unused"), endpoint: endpoint)
            return MirrorPromise(selection, transfer: job, queue: queue)
        }
        for receiverFirst in [true, false] {
            let drag = source()
            var authorized = 0, replies = 0
            drag.onAccepted = { authorized += 1 }
            func request() {
                drag.request(0, at: item) { error in
                    precondition(error != nil)
                    replies += 1
                }
            }
            if receiverFirst { request() } else { drag.endDrop(accepted: true) }
            precondition(!drag.accepted && authorized == 0 && replies == 0)
            if receiverFirst { drag.endDrop(accepted: true) } else { request() }
            precondition(drag.accepted && authorized == 1 && replies == 0)
            drag.endDrop(accepted: true)
            request()
            precondition(authorized == 1 && replies == 1)
            drag.cancel()
            precondition(replies == 2)
        }
        let rejected = source()
        rejected.onAccepted = { preconditionFailure("cancelled drop started a copy") }
        var denied = false
        rejected.request(0, at: item) { denied = $0 != nil }
        rejected.endDrop(accepted: false)
        precondition(denied && !rejected.accepted)
        let invalid = source()
        invalid.onAccepted = { preconditionFailure("remote target started a copy") }
        invalid.endDrop(accepted: true)
        invalid.request(0, at: URL(string:"https://example.invalid/note.txt")!) { precondition($0 != nil) }
        precondition(!invalid.accepted)
        precondition(!FileManager.default.fileExists(atPath: item.path))
        print("PASS Finder drop and URL required in either order, one-shot, rejection, cancellation")
        print("PASS long press, swipe cancellation, inside/outside drops, overlay, Finder and blocked targets")
    }
}
