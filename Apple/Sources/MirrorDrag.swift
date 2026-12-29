import AppKit
import UniformTypeIdentifiers
import CoreGraphics

/// A mouse-down by itself never reads the phone. Require a stationary long
/// press followed by a drag, and a release on an exposed part of the Desktop.
struct MirrorDragGesture {
    let origin: CGPoint
    let start: TimeInterval
    let window: CGRect
    static let hold: TimeInterval = 0.46
    var selectedPress = false
    private(set) var moved = false
    private(set) var cancelled = false

    mutating func update(_ point: CGPoint, at time: TimeInterval) {
        guard !moved, !cancelled else { return }
        let distance = hypot(point.x - origin.x, point.y - origin.y)
        if selectedPress || time - start >= Self.hold { moved = distance >= 6 }
        else if distance > 8 { cancelled = true }
    }
    func destination(at point: CGPoint, resolve: (CGPoint) -> URL?) -> URL? {
        guard moved, !cancelled, !window.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
        return resolve(point)
    }
}

/// Screen geometry is Quartz (top-left origin). There is no capture of the
/// user's Mac display, keyboard monitor, event injection, or clipboard transfer.
enum MirrorHit: Equatable {
    case window(pid_t, CGRect), desktop, blocked
    static func test(_ point: CGPoint, ignoring panel: Int?) -> MirrorHit {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return .blocked }
        return classify(point, windows: windows, ignoring: panel)
    }
    static func classify(_ point: CGPoint, windows: [[String: Any]], ignoring panel: Int?) -> MirrorHit {
        for entry in windows {
            guard let id = entry[kCGWindowNumber as String] as? Int, id != panel,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  layer < Int(CGWindowLevelForKey(.cursorWindow)),
                  layer != Int(CGWindowLevelForKey(.draggingWindow)),
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let coords = entry[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: coords), rect.contains(point) else { continue }
            if layer <= Int(CGWindowLevelForKey(.desktopIconWindow)) { return .desktop }
            guard layer == 0, let pid = entry[kCGWindowOwnerPID as String] as? pid_t else { return .blocked }
            return .window(pid, rect)
        }
        return .blocked
    }
}

// While Files resolves the name, the pointer itself carries a small preview.
// This adds no floating window, labels, or hit-test surface above the desktop.
@MainActor private final class MirrorDragCursor {
    private var cursor: NSCursor?

    func show(_ preview: CGImage?) {
        let copy = NSCursor.dragCopy
        guard let preview else { use(copy); return }
        let fit = min(96 / CGFloat(preview.width), 48 / CGFloat(preview.height))
        let width = (CGFloat(preview.width) * fit).rounded()
        let height = (CGFloat(preview.height) * fit).rounded()
        let icon = copy.image
        let size = NSSize(width: width + 16, height: max(height + 12, icon.size.height))
        let image = NSImage(cgImage: preview, size: .zero)
        let combined = NSImage(size: size, flipped: false) { _ in
            let rect = CGRect(x: 16, y: 0, width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).addClip()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.86)
            NSGraphicsContext.restoreGraphicsState()
            icon.draw(at: NSPoint(x: 0, y: size.height - icon.size.height),
                      from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        use(NSCursor(image: combined, hotSpot: copy.hotSpot))
    }
    private func use(_ value: NSCursor) {
        hide()
        cursor = value
        value.push()
    }
    func update() { cursor?.set() }
    func hide() {
        guard cursor != nil else { return }
        NSCursor.pop()
        cursor = nil
    }
}

// Finder can request a URL before or after the end of a drag. Neither event
// alone authorizes a pull. Never block the AppKit event loop waiting for either.
@MainActor final class MirrorPromise: NSObject, NSFilePromiseProviderDelegate, NSDraggingSource {
    typealias Reply = (Error?) -> Void
    private let transfer: MirrorTransfer
    private let queue: DispatchQueue
    private let selection: MirrorSelection
    private var prepared: MirrorTransfer.Prepared?
    private var requests: [Int: (URL, Reply)] = [:]
    private var claimed = Set<Int>()
    private var cancelled = false
    private(set) var ended = false
    private(set) var accepted = false
    var onAccepted: (() -> Void)?
    private var timeout: Task<Void, Never>?
    private var completed = 0
    private var successes = 0
    var finished: ((String?) -> Void)?

    init(_ selection: MirrorSelection, transfer: MirrorTransfer, queue: DispatchQueue) {
        self.selection = selection
        self.transfer = transfer
        self.queue = queue
    }

    func begin(in view: NSView, event: NSEvent, preview: CGImage?) {
        let cursor = view.convert(event.locationInWindow, from: nil)
        let items = selection.paths.enumerated().map { i, path in
            let name = (path as NSString).lastPathComponent
            let ext = (name as NSString).pathExtension
            let candidate = ext.isEmpty ? nil : UTType(filenameExtension: ext)
            let type: UTType
            if selection.folderHints.contains(name) { type = .folder }
            else if let candidate, candidate.conforms(to: .data) { type = candidate }
            else { type = .data }
            let provider = NSFilePromiseProvider(fileType: type.identifier, delegate: self)
            provider.userInfo = i
            let item = NSDraggingItem(pasteboardWriter: provider)
            let image = preview.map { NSImage(cgImage: $0, size: .zero) } ?? NSWorkspace.shared.icon(for: type)
            let ratio = max(0.25, image.size.width / max(1, image.size.height))
            let width = min(96, ratio * 48)
            let size = NSSize(width: width, height: width / ratio)
            let offset = min(10, CGFloat(i) * 3)
            item.setDraggingFrame(CGRect(x: cursor.x + 12 + offset, y: cursor.y - size.height - 8 - offset,
                                         width: size.width, height: size.height), contents: image)
            return item
        }
        let session = view.beginDraggingSession(with: items, event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        let point = CGPoint(x: screenPoint.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - screenPoint.y)
        endDrop(accepted: operation.contains(.copy) && MirrorDestination.acceptsPromise(at: point))
    }
    func endDrop(accepted allowed: Bool) {
        guard !ended, !cancelled else { return }
        guard allowed else { finish(nil); return }
        ended = true
        acceptIfReady()
        waitForReceiver()
    }
    private func acceptIfReady() {
        guard ended, !cancelled, !accepted, !requests.isEmpty else { return }
        accepted = true
        timeout?.cancel()
        onAccepted?()
        flush()
    }
    private func waitForReceiver() {
        // Finder may request the next item only after the preceding one finishes.
        // Never count an active copy against the idle receiver timeout.
        guard ended, !cancelled, claimed.count == completed, completed < selection.paths.count else { return }
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, !self.cancelled, self.claimed.count == self.completed else { return }
            self.finish("接收已超时")
        }
    }

    func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        guard let index = provider.userInfo as? Int, selection.paths.indices.contains(index) else { return "" }
        return (selection.paths[index] as NSString).lastPathComponent
    }
    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping (Error?) -> Void) {
        let index = provider.userInfo as? Int ?? -1
        DispatchQueue.main.async { [self] in request(index, at: url, reply: completionHandler) }
    }
    func request(_ index: Int, at url: URL, reply: @escaping Reply) {
        guard !cancelled, selection.paths.indices.contains(index), claimed.insert(index).inserted else {
            reply(CocoaError(.userCancelled)); return
        }
        guard url.isFileURL, !url.lastPathComponent.isEmpty, url.path != "/",
              MirrorDestination.local(url.deletingLastPathComponent()) != nil else {
            reply(CocoaError(.userCancelled))
            finish(nil)
            return
        }
        timeout?.cancel()
        requests[index] = (url,reply)
        acceptIfReady()
        flush()
    }
    func supply(_ items: MirrorTransfer.Prepared) {
        guard !cancelled else { return }
        prepared = items
        flush()
    }
    private func flush() {
        guard accepted, let prepared, !cancelled else { return }
        let pending = requests
        requests.removeAll()
        for (index, request) in pending {
            queue.async { [self,transfer] in
                let result = Result { try transfer.fulfill(prepared, index: index, at: request.0) }
                DispatchQueue.main.async { [self] in
                    completed += 1
                    switch result {
                    case .success: successes += 1; request.1(nil)
                    case .failure(let error): request.1(error)
                    }
                    completeIfReady()
                }
            }
        }
    }
    private func completeIfReady() {
        guard ended, !cancelled, completed == selection.paths.count else { waitForReceiver(); return }
        finish(successes == completed ? "已复制 \(successes) 项" : "已复制 \(successes) 项，其余未完成")
    }
    private func finish(_ text: String?) {
        let callback = finished
        cancel()
        callback?(text)
    }
    func cancel() {
        finished = nil
        onAccepted = nil
        timeout?.cancel()
        cancelled = true
        transfer.cancel()
        prepared = nil
        let pending = requests
        requests.removeAll()
        for (_,reply) in pending.values { reply(CocoaError(.userCancelled)) }
    }
}

@MainActor final class MirrorDrag {
    private let endpoint: MirrorEndpoint
    private let adb: URL
    private var monitor: Any?
    private var gesture: MirrorDragGesture?
    private var job: MirrorTransfer?
    private var thumbnail: CGImage?
    private var selection: MirrorSelection?
    private var failure: String?
    private var destination: URL?
    private var promise: MirrorPromise?
    private var hint: MirrorSelection?
    private var released: Bool { destination != nil || promise?.ended == true }
    private var committing = false
    private var probe: MirrorTransfer?
    private var probing: Task<Void, Never>?
    private var files: Bool?
    private var owned = false
    // A recent press only arms a gesture. A fresh Files query must still prove
    // the current folder, count and exact selected row before any adb pull.
    private var recent: (input: MirrorDragGesture, expires: TimeInterval)?
    private let native: Bool
    var status: ((String?) -> Void)?
    var previewAt: ((CGPoint) -> CGImage?)?
    private let cursor = MirrorDragCursor()
    private var dismiss: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    private let queue = DispatchQueue(label: "io.bolin.mirror.files", qos: .userInitiated)

    init(endpoint: MirrorEndpoint, adb: URL, native: Bool = false) {
        self.endpoint = endpoint
        self.adb = adb
        self.native = native
        guard !native else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { _ = self?.mouse(event, video: nil) }
        }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        clear()
    }
    private func clear(status message: String? = nil) {
        recent = nil
        hint = nil
        promise?.cancel()
        promise = nil
        dismiss?.cancel()
        watchdog?.cancel()
        watchdog = nil
        gesture = nil
        job?.cancel()
        job = nil
        thumbnail = nil
        selection = nil
        failure = nil
        destination = nil
        committing = false
        probing?.cancel()
        probing = nil
        probe?.cancel()
        probe = nil
        files = nil
        owned = false
        cursor.hide()
        status?(message)
    }
    func cancelGesture() { if !released { clear() } }
    func cancelPendingDrop() -> Bool {
        guard !released, gesture?.moved == true else { return false }
        clear()
        return true
    }
    func local(_ event: NSEvent, video: CGRect) -> Bool {
        guard native else { return false }
        return mouse(event, video: video)
    }
    private func preview(_ input: MirrorDragGesture) {
        guard native, files == true, !released, promise == nil, let previewAt else { return }
        let relative = CGPoint(x: (input.origin.x-input.window.minX)/input.window.width,
                               y: (input.origin.y-input.window.minY)/input.window.height)
        thumbnail = previewAt(relative)
        cursor.show(thumbnail)
    }
    private func probeFiles() {
        let probe = MirrorTransfer(adb: adb, endpoint: endpoint)
        self.probe = probe
        // A short tap or a swipe never queries Android's task information.
        probing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 310_000_000)
            guard !Task.isCancelled, let self, self.probe === probe else { return }
            self.queue.async { [weak self] in
                let isFiles = probe.isFiles()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.probe === probe else { return }
                    self.files = isFiles
                    if isFiles, let input = self.gesture, input.moved {
                        self.preview(input)
                    }
                }
            }
        }
    }
    private func mouse(_ event: NSEvent, video: CGRect?) -> Bool {
        guard let position = event.cgEvent?.location else { return false }
        let consume = handle(event.type, position: position, timestamp: event.timestamp,
                             clicks: event.clickCount, video: video, folderAt: MirrorDestination.dropFolder)
        if event.type == .leftMouseDragged, job != nil, !released, promise == nil, watchdog == nil {
            monitorRelease()
        }
        return consume
    }
    // Keep the release position from this event even if the user moves on while
    // Android is still resolving the selected row.
    func handle(_ type: NSEvent.EventType, position: CGPoint, timestamp: TimeInterval,
                clicks: Int, video: CGRect?, folderAt: (CGPoint) -> URL?) -> Bool {
        if promise != nil {
            if type == .leftMouseDown {
                owned = false
                if selection == nil { finish("选择已更改") }
            }
            return owned
        }
        if released {
            if selection == nil && type == .leftMouseDown {
                if !native {
                    guard case let .window(pid, _) = MirrorHit.test(position, ignoring: nil),
                          pid == endpoint.pid else { return false }
                }
                finish("选择已更改")
            }
            return false
        }
        if type == .leftMouseDown {
            let prior = recent, priorHint = hint
            clear()
            guard clicks == 1 else { return false }
            let frame: CGRect
            if let video {
                guard video.contains(position) else { return false }
                frame = video
                if let prior, prior.expires > ProcessInfo.processInfo.systemUptime,
                   prior.input.window == frame, abs(prior.input.origin.y - position.y) <= 16,
                   abs(prior.input.origin.x - position.x) <= max(42, frame.width * 0.40) {
                    gesture = MirrorDragGesture(origin: position, start: timestamp, window: frame, selectedPress: true)
                    hint = priorHint
                    files = true
                    owned = true
                    return true
                }
                probeFiles()
            } else {
                guard case let .window(pid, rect) = MirrorHit.test(position, ignoring: nil),
                      pid == endpoint.pid else { return false }
                frame = rect
            }
            gesture = MirrorDragGesture(origin: position, start: timestamp, window: frame)
            return false
        }
        guard var input = gesture else { return false }
        let point = position
        input.update(point, at: timestamp)
        guard !input.cancelled, video == nil || video == input.window else { clear(); return false }
        gesture = input
        // End the virtual finger at the selected item, before Android can scroll
        // or start its own cross-app drag. Native AppKit keeps the real mouse-up.
        if native, files == true, timestamp - input.start >= MirrorDragGesture.hold,
           type == .leftMouseDragged { owned = true }
        if input.moved && job == nil {
            if native {
                guard files != false else { clear(); return false }
                owned = true
            } else {
                guard case let .window(pid, frame) = MirrorHit.test(input.origin, ignoring: nil),
                      pid == endpoint.pid, frame == input.window else { clear(); return false }
            }
            if type == .leftMouseDragged { preview(input) }
            inspect(input)
        }
        let consume = owned
        if type == .leftMouseUp {
            watchdog?.cancel()
            cursor.hide()
            if native, !input.moved, !input.selectedPress, files == true,
               timestamp - input.start >= MirrorDragGesture.hold {
                clear()
                recent = (input,ProcessInfo.processInfo.systemUptime + 30)
                // Cache names only. Every drop still requires a fresh inspection.
                let reader = MirrorTransfer(adb: adb, endpoint: endpoint)
                probe = reader
                queue.async { [weak self] in
                    let result = try? reader.inspect(at: input.origin, window: input.window, titleBar: 0) { _ in }
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.probe === reader else { return }
                        self.hint = result
                    }
                }
                return consume
            }
            if input.selectedPress && !input.moved { clear(); return false }
            guard let folder = input.destination(at: point, resolve: folderAt) else {
                clear()
                return consume
            }
            destination = folder
            resolve()
        } else if input.moved { cursor.update() }
        return consume
    }

    // Promote a confirmed selection to an AppKit file promise. On a fast
    // release before names arrive, the original desktop hit test still works.
    func offer(in view: NSView, event: NSEvent) {
        guard native, promise == nil, !released, gesture?.moved == true, failure == nil,
              let job, let items = selection ?? hint, !items.paths.isEmpty else { return }
        watchdog?.cancel()
        cursor.hide()
        let source = MirrorPromise(items, transfer: job, queue: queue)
        promise = source
        source.finished = { [weak self, weak source] message in
            guard let self, let source, self.promise === source else { return }
            if let message { self.finish(message) } else { self.clear() }
        }
        source.onAccepted = { [weak self, weak source] in
            guard let self, let source, self.promise === source else { return }
            self.resolve()
        }
        source.begin(in: view, event: event, preview: thumbnail)
    }

    private func monitorRelease() {
        // A space change can swallow mouseUp.
        // Missing the release always cancels; never infer a destination.
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard !Task.isCancelled, let self, !self.released else { return }
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    try? await Task.sleep(nanoseconds: 120_000_000)
                    if !Task.isCancelled, !self.released { self.clear() }
                    return
                }
            }
        }
    }

    private func inspect(_ input: MirrorDragGesture) {
        let transfer = MirrorTransfer(adb: adb, endpoint: endpoint)
        job = transfer
        let title = native ? 0 : NSWindow.frameRect(forContentRect: .zero, styleMask: [.titled]).height
        queue.async { [weak self] in
            let result = Result {
                try transfer.inspect(at: input.origin, window: input.window, titleBar: title) { crop in
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.job === transfer else { return }
                        self.thumbnail = crop
                        if self.promise == nil && !self.released && self.owned && self.previewAt != nil {
                            self.cursor.show(crop)
                        }
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.job === transfer else { return }
                switch result {
                case .success(let selected):
                    if let hint = self.hint, hint.paths != selected.paths {
                        self.failure = "选择已更改"
                    } else {
                        self.selection = selected
                    }
                case .failure(let error):
                    if case MirrorSelection.Failure.ambiguousLocation = error {
                        self.failure = "目录不明确"
                    } else if error is MirrorSelection.Failure {
                        self.failure = "请选中文件"
                    } else {
                        self.failure = "无法识别文件"
                    }
                }
                self.resolve()
            }
        }
    }

    private func finish(_ message: String) {
        clear(status: message)
        dismiss = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.status?(nil) }
        }
    }

    // Sole entry point for reading file contents. A drag preview, a selection,
    // or an early request from a receiver must never create a staging directory.
    private func resolve() {
        guard let job, !committing, destination != nil || promise?.accepted == true else { return }
        if let failure { finish(failure); return }
        guard let selection else { status?("核对文件"); return }
        committing = true
        status?("正在复制")
        let folder = destination
        let progress: @Sendable (String) -> Void = { [weak self] text in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.job === job, self.committing else { return }
                self.status?(text)
            }
        }
        queue.async { [weak self] in
            do {
                let items = try job.prepare(selection, progress: progress)
                if let folder {
                    let count = try job.commit(items, to: folder).count
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.job === job else { return }
                        self.finish("已复制 \(count) 项")
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.job === job else { return }
                        self.promise?.supply(items)
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.job === job else { return }
                    if case MirrorTransferError.partial(let count) = error {
                        self.finish("已复制 \(count) 项，其余未完成")
                    } else {
                        self.finish("复制失败")
                    }
                }
            }
        }
    }
}
