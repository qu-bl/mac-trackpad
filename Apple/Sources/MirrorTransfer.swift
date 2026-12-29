import Foundation
import ImageIO
import CoreGraphics
import Darwin

/// This comes only from the guard which matched the live phone's one-use ticket.
/// Neither the focused application nor the first device returned by adb is trusted.
struct MirrorEndpoint {
    let pid: pid_t
    let serial: String
    init?(_ message: Data) {
        guard message.count <= 300, message.last == 10, let line = String(data: message.dropLast(), encoding: .ascii) else { return nil }
        let fields = line.components(separatedBy: "\t")
        guard fields.count == 3, fields[0] == "live", let pid = pid_t(fields[1]), pid > 1,
              !fields[2].isEmpty, fields[2].count <= 255, fields[2].first != "-",
              fields[2].allSatisfy({ $0.isLetter || $0.isNumber || "_.:-[]%".contains($0) }) else { return nil }
        self.pid = pid
        self.serial = fields[2]
    }
}

enum MirrorTransferError: Error, Equatable {
    case cancelled, unavailable, moved, unsafe, transfer, partial(Int)
}

/// One gesture owns one cancellable job. All blocking work is off the UI thread.
final class MirrorTransfer: @unchecked Sendable {
    typealias Failure = MirrorTransferError
    private let adb: URL
    private let endpoint: MirrorEndpoint
    private let lock = NSLock()
    private var running: Process?
    private var cancelled = false
    init(adb: URL, endpoint: MirrorEndpoint) {
        self.adb = adb
        self.endpoint = endpoint
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let p = running
        lock.unlock()
        if let p, p.isRunning { p.terminate() }
    }

    private func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw Failure.cancelled }
    }

    // Capture adb's live progress locally, even for builds that only report
    // percentages on a terminal. No shell, input or visible terminal window.
    private static func progressChannel() -> (reader: FileHandle, writer: FileHandle)? {
        var master: Int32 = -1, slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { return nil }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(slave, F_SETFD, FD_CLOEXEC)
        return (FileHandle(fileDescriptor: master, closeOnDealloc: true),
                FileHandle(fileDescriptor: slave, closeOnDealloc: true))
    }

    // Only accept adb's six-byte "[ 37%]" prefix, even across reads. Filenames
    // and diagnostic text never reach the menu bar or accumulate in memory.
    private func readProgress(_ reader: FileHandle, report: (Int) -> Void) throws {
        var buffer = [UInt8](repeating: 0, count: 4096)
        var prefix = [UInt8]()
        var highest = -1
        while true {
            try check()
            let n = buffer.withUnsafeMutableBytes { Darwin.read(reader.fileDescriptor, $0.baseAddress, $0.count) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { break } // A closed PTY may return EIO instead of EOF.
            for byte in buffer.prefix(n) {
                if byte == 13 || byte == 10 { prefix.removeAll(keepingCapacity: true); continue }
                guard prefix.count < 6 else { continue }
                prefix.append(byte)
                guard prefix.count == 6, prefix[0] == 91, prefix[4] == 37, prefix[5] == 93 else { continue }
                let digits = prefix[1...3].drop(while: { $0 == 32 })
                guard digits.allSatisfy({ (48...57).contains($0) }),
                      let value = Int(String(decoding: digits, as: UTF8.self)),
                      value > highest, value < 100 else { continue }
                highest = value
                report(value)
            }
        }
    }

    // Never interpolate a filename into a shell command. The only shell scripts
    // sent to Android are fixed strings. Pull accepts a separate literal argument.
    private func run(_ args: [String], limit: Int, seconds: Double, percent: ((Int) -> Void)? = nil) throws -> Data {
        let p = Process(), pipe = Pipe()
        p.executableURL = adb
        p.arguments = ["-s", endpoint.serial] + args
        var env = ProcessInfo.processInfo.environment
        for key in ["ANDROID_SERIAL", "ANDROID_ADB_SERVER_ADDRESS", "ANDROID_ADB_SERVER_PORT", "ADB_SERVER_SOCKET"] { env[key] = nil }
        let channel = percent == nil ? nil : Self.progressChannel()
        if channel != nil { env["TERM"] = "xterm" }
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        if percent != nil {
            // Some adb builds print the progress line to stdout, others to stderr.
            let output: Any = channel.map { $0.writer as Any } ?? pipe
            p.standardOutput = output
            p.standardError = output
        } else {
            p.standardOutput = limit > 0 ? pipe as Any : FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
        }
        try check()
        try p.run()
        try? channel?.writer.close()
        lock.lock()
        running = p
        let stop = cancelled
        lock.unlock()
        if stop && p.isRunning { p.terminate() }
        let timeout = DispatchWorkItem { [weak p] in
            if let p, p.isRunning { p.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: timeout)
        defer {
            timeout.cancel()
            if p.isRunning { p.terminate() }
            lock.lock()
            running = nil
            lock.unlock()
        }
        var output = Data()
        if let percent {
            let reader = channel?.reader ?? pipe.fileHandleForReading
            defer { try? reader.close() }
            try readProgress(reader, report: percent)
        } else if limit > 0 {
            let reader = pipe.fileHandleForReading
            defer { try? reader.close() }
            while let bytes = try reader.read(upToCount: 65536), !bytes.isEmpty {
                try check()
                guard output.count + bytes.count <= limit else { throw Failure.unavailable }
                output.append(bytes)
            }
        }
        p.waitUntilExit()
        try check()
        guard p.terminationStatus == 0 else { throw Failure.transfer }
        return output
    }

    // Only the matched phone's display geometry crosses the USB/Wi-Fi link.
    // Use a separate, cancellable worker so this never blocks Files or video.
    func displayGeometry(video: CGSize) -> MirrorDisplay? {
        let query = #"dumpsys window displays | grep -E '^[[:space:]]*(Display: mDisplayId=|DisplayFrames w=|WindowInsetsStateController|mDisplayFrame=|mRoundedCorners=)'"#
        let alternate = #"dumpsys display | grep -E '^[[:space:]]*((mDisplayInfo|mCurrentDisplayInfo)=)?DisplayInfo\{.*displayId[ =]+0[, ].*[Rr]oundedCorners'"#
        for command in [query, alternate] {
            guard let data = try? run(["exec-out", command], limit: 32768, seconds: 2) else { return nil }
            if let display = MirrorDisplay.parse(String(decoding: data, as: UTF8.self), video: video) {
                return display
            }
        }
        return nil
    }

    // Refuse to inspect other applications. Do not dump the task list, screen
    // image or hierarchy to files. The Mac receives only the matched task line.
    private func filesActivity() throws -> String {
        let data = try run(["exec-out", "dumpsys activity activities | grep -m 1 'topResumedActivity='"], limit: 2048, seconds: 3)
        let line = String(decoding: data, as: UTF8.self)
        guard ["com.android.documentsui", "com.google.android.documentsui"].contains(where: {
            line.contains(" " + $0 + "/.files.FilesActivity ") || line.contains(" " + $0 + "/com.android.documentsui.files.FilesActivity ")
        }) else { throw Failure.unavailable }
        return line
    }

    func isFiles() -> Bool { (try? filesActivity()) != nil }

    /// Convert Quartz points (top left origin) to Android pixels. Account for
    /// the title bar and possible black bands when resizing an SDL window.
    static func map(_ point: CGPoint, window: CGRect, pixels: CGSize, titleBar: CGFloat) throws -> CGPoint {
        guard window.width > 0, window.height > titleBar, pixels.width > 0, pixels.height > 0 else { throw Failure.moved }
        let slack = window.height - window.width * pixels.height / pixels.width
        let chrome = titleBar <= 0 || abs(slack) < 2 ? 0 : (slack > 0 && slack < 60 ? slack : titleBar)
        let size = CGSize(width: window.width, height: window.height - chrome)
        let scale = min(size.width / pixels.width, size.height / pixels.height)
        let x = (point.x - window.midX) / scale + pixels.width / 2
        let y = (point.y - window.midY - chrome / 2) / scale + pixels.height / 2
        guard x >= 0, x < pixels.width, y >= 0, y < pixels.height else { throw Failure.moved }
        return CGPoint(x: x, y: y)
    }

    func inspect(at point: CGPoint, window: CGRect, titleBar: CGFloat,
                 preview: (CGImage) -> Void) throws -> MirrorSelection {
        let task = try filesActivity()
        let model = try run(["exec-out", "getprop", "ro.product.model"], limit: 256, seconds: 2)
        let png = try run(["exec-out", "screencap", "-p"], limit: 32 << 20, seconds: 5)
        guard try filesActivity() == task,
              let source = CGImageSourceCreateWithData(png as CFData, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(w), (1...8192).contains(h), w*h <= 24000000,
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Failure.moved }
        let size = CGSize(width: w, height: h)
        let hit = try Self.map(point, window: window, pixels: size, titleBar: titleBar)
        let width = min(size.width, max(170, min(size.width, size.height) * 0.60))
        let rect = CGRect(x: min(size.width - width, max(0, hit.x - width * 0.4)),
                          y: max(0, hit.y - width * 0.157), width: width, height: width * 0.314)
        // Redraw a small crop so a floating preview cannot retain the full frame.
        if let crop = frame.cropping(to: rect), let ctx = CGContext(data: nil, width: 352, height: 110,
            bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
            ctx.interpolationQuality = .high
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 352, height: 110))
            if let image = ctx.makeImage(), let png = Self.pngPreview(image) { preview(png) }
        }
        let xml = try run(["exec-out", "uiautomator", "dump", "/dev/tty"], limit: 4 << 20, seconds: 7)
        guard try filesActivity() == task else { throw Failure.moved }
        let selection = try MirrorSelection.parse(xml, at: hit,
            model: String(decoding: model, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
            allowDownloadsShortcut: true)
        guard CGRect(origin: .zero, size: size).contains(selection.bounds) else { throw Failure.moved }
        if selection.isDownloadsShortcut {
            // The shortcut is a provider view. Only an exact, unique direct child
            // of Download is eligible. Never scan other folders or guess by suffix.
            let names = try run(["exec-out", "find /sdcard/Download -mindepth 1 -maxdepth 1 ! -type l -print0"],
                                limit: 2 << 20, seconds: 4)
            guard let path = selection.paths.first, names.last == 0,
                  names.split(separator: 0).filter({ $0.elementsEqual(path.utf8) }).count == 1 else {
                throw MirrorSelection.Failure.ambiguousLocation
            }
        }
        // Refine the preview to the actual row or tile. PNG is held only on Mac.
        if let crop = frame.cropping(to: selection.bounds.integral),
           let decoded = Self.pngPreview(crop) { preview(decoded) }
        return selection
    }

    static func pngPreview(_ frame: CGImage) -> CGImage? {
        let bytes = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, frame, nil)
        guard CGImageDestinationFinalize(dst), let source = CGImageSourceCreateWithData(bytes, nil) else { return nil }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceThumbnailMaxPixelSize: 468] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    private static func verify(_ url: URL) throws {
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .isDirectoryKey]
        let attrs = try url.resourceValues(forKeys: keys)
        guard attrs.isSymbolicLink == false else { throw Failure.unsafe }
        if attrs.isDirectory == true {
            for child in try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: Array(keys)) {
                try verify(child)
            }
        } else if attrs.isRegularFile != true { throw Failure.unsafe }
    }

    // Rename is exclusive even when two drops or another app race for a name.
    static func publish(_ item: URL, to folder: URL, name: String) throws -> URL {
        let isDirectory = try item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        let suffix = isDirectory ? "" : (name as NSString).pathExtension
        let stem = suffix.isEmpty ? name : (name as NSString).deletingPathExtension
        for i in 1...1000 {
            var copy = name
            if i > 1 {
                let number = " \(i)"
                let ext = suffix.isEmpty ? "" : "." + suffix
                let ending = number.utf8.count + ext.utf8.count < 255 ? number + ext : number
                var prefix = ending == number ? name : stem
                while prefix.utf8.count + ending.utf8.count > 255 { prefix.removeLast() }
                copy = prefix + ending
            }
            let url = folder.appendingPathComponent(copy)
            if renamex_np(item.path, url.path, UInt32(RENAME_EXCL)) == 0 { return url }
            if errno != EEXIST { throw Failure.transfer }
        }
        throw Failure.transfer
    }

    final class Prepared: @unchecked Sendable {
        fileprivate let folder: URL
        fileprivate var items = [(URL, String)]()
        fileprivate init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("TrackpadDrop-" + UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    // Call only after an accepted drop. Selection inspection never pulls file
    // contents. Only publication at the destination counts as completion.
    func prepare(_ selection: MirrorSelection, progress: (@Sendable (String) -> Void)? = nil) throws -> Prepared {
        try check()
        let prepared = try Prepared()
        for path in selection.paths {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard path.hasPrefix("/sdcard/"), parts.count >= 3,
                  parts.dropFirst().allSatisfy({ !$0.isEmpty && $0 != ".." && $0 != "." && !$0.contains(":") }),
                  let name = parts.last else { throw Failure.unsafe }
            let item = prepared.folder.appendingPathComponent(String(prepared.items.count))
            let count = selection.paths.count
            let index = prepared.items.count + 1
            progress?(count > 1 ? "复制 \(index)/\(count)" : "正在复制")
            let report: ((Int) -> Void)? = progress.map { send in
                { value in
                    send(count > 1 ? "\(index)/\(count) · \(value)%" : "复制 \(value)%")
                }
            }
            _ = try run(["pull", path, item.path], limit: 0, seconds: 1800, percent: report)
            try Self.verify(item)
            prepared.items.append((item, String(name)))
        }
        try check()
        return prepared
    }

    func copy(_ selection: MirrorSelection, to folder: URL) throws -> [URL] {
        try commit(prepare(selection), to: folder)
    }

    /// Finder has already resolved the final name, including any conflict
    /// suffix. Publish at that exact URL without ever replacing a raced item.
    func fulfill(_ prepared: Prepared, index: Int, at url: URL) throws {
        try check()
        guard prepared.items.indices.contains(index), url.isFileURL,
              url.host == nil || url.host == "" || url.host == "localhost",
              url.path != "/", !["", ".", ".."].contains(url.lastPathComponent) else { throw Failure.unsafe }
        let folder = url.deletingLastPathComponent()
        let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attributes.isDirectory == true, attributes.isSymbolicLink == false else { throw Failure.unsafe }
        let stage = folder.appendingPathComponent(".trackpad-" + UUID().uuidString, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        let item = stage.appendingPathComponent("item")
        try fm.moveItem(at: prepared.items[index].0, to: item)
        try check()
        guard renamex_np(item.path, url.path, UInt32(RENAME_EXCL)) == 0 else { throw Failure.transfer }
    }

    func commit(_ prepared: Prepared, to folder: URL) throws -> [URL] {
        try check()
        let fm = FileManager.default
        let stage = folder.appendingPathComponent(".trackpad-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        var saved = [URL]()
        for (source, name) in prepared.items {
            do {
                try check()
                let item = stage.appendingPathComponent(String(saved.count))
                // moveItem transparently handles drops on a different volume.
                try fm.moveItem(at: source, to: item)
                try check()
                saved.append(try Self.publish(item, to: folder, name: name))
            } catch {
                // Published files already belong to the user. Never delete a file
                // that another process may have edited after it appeared.
                if !saved.isEmpty { throw Failure.partial(saved.count) }
                throw error
            }
        }
        return saved
    }
}
