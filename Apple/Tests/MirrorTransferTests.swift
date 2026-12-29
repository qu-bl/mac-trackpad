import Foundation
import AppKit
import CoreGraphics
import ImageIO

// Run from the repository root with zsh Apple/Tests/mirror-drag.zsh.
// Every command and destination is confined to a temporary fixture. No device is required.
@main struct MirrorTransferTests {
    static let window = CGRect(x: 100, y: 25, width: 150, height: 328)
    static let point = CGPoint(x: 175, y: 153)
    static let endpoint = MirrorEndpoint(Data("live\t987\t[::1]:5555\n".utf8))!

    static func check(_ condition: @autoclosure () throws -> Bool, line: UInt = #line) rethrows {
        let passed = try condition()
        precondition(passed, "Transfer test failed at line \(line)")
    }

    static func rejected<T>(_ expected: MirrorTransferError? = nil, line: UInt = #line,
                            _ work: () throws -> T) {
        do {
            _ = try work()
            preconditionFailure("Expected rejection at line \(line)")
        } catch {
            if let expected { check((error as? MirrorTransferError) == expected, line: line) }
        }
    }

    static func checkEndpointAndMapping() throws {
        check(endpoint.pid == 987 && endpoint.serial == "[::1]:5555")
        for line in ["live\n", "live\t987\t\n", "live\t1\tusb\n", "live\t999999999999\tusb\n",
                     "live\t22\t-s\n", "live\t22\tab c\n", "live\t22\t127.0.0.1:1234", "live\t22\ta\tb\n",
                     "live\t22\tx\nlive\t22\ty\n", "ping\t22\tusb\n", "live\t22\t" + String(repeating: "a", count: 256) + "\n"] {
            check(MirrorEndpoint(Data(line.utf8)) == nil)
        }
        func map(_ p: CGPoint, _ frame: CGRect = window) throws -> CGPoint {
            try MirrorTransfer.map(p, window: frame, pixels: CGSize(width: 300, height: 600), titleBar: 28)
        }
        try check(map(point) == CGPoint(x: 150, y: 200))
        try check(map(.zero, CGRect(x: -150, y: -300, width: 300, height: 600)) == CGPoint(x: 150, y: 300))
        let wide = CGRect(x: 0, y: 0, width: 700, height: 628)
        let tall = CGRect(x: 0, y: 0, width: 300, height: 828)
        try check(map(CGPoint(x: 210, y: 48), wide) == CGPoint(x: 10, y: 20))
        try check(map(CGPoint(x: 10, y: 148), tall) == CGPoint(x: 10, y: 20))
        rejected(.moved) { try map(CGPoint(x: 175, y: 30)) }
        rejected(.moved) { try map(CGPoint(x: 199, y: 48), wide) }
        rejected(.moved) { try map(CGPoint(x: 10, y: 127), tall) }
        rejected(.moved) { try map(.zero, .zero) }
        try check(MirrorTransfer.map(CGPoint(x: 150, y: 310),
            window: CGRect(x: 0,y: 0,width: 300,height: 620),
            pixels: CGSize(width: 300,height: 600),titleBar: 0) == CGPoint(x: 150,y: 300))
    }

    static func makeScreen(_ url: URL) {
        let ctx = CGContext(data: nil, width: 300, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: 0.25, green: 0.5, blue: 0.75, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
        let writer = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(writer, ctx.makeImage()!, nil)
        check(CGImageDestinationFinalize(writer))
    }

    static let files = """
    <hierarchy><node package="com.android.documentsui" bounds="[0,0][300,600]">
      <node package="com.android.documentsui" text="已选择 2 项"/>
      <node package="com.android.documentsui" resource-id="com.android.documentsui:id/item_root" selected="true" bounds="[0,180][300,220]">
        <node package="com.android.documentsui" resource-id="android:id/title" text="A 测试.txt"/>
      </node>
      <node package="com.android.documentsui" resource-id="com.android.documentsui:id/item_root" selected="true" bounds="[0,220][300,260]">
        <node package="com.android.documentsui" resource-id="android:id/title" text="B 文件夹"/>
      </node>
      <node package="com.android.documentsui" resource-id="com.android.documentsui:id/breadcrumb_text" text="Test Model"/>
      <node package="com.android.documentsui" resource-id="com.android.documentsui:id/breadcrumb_text" text="Download"/>
    </node></hierarchy>
    """

    static let fakeADB = #"""
    #!/bin/sh
    set -eu
    cd "$(dirname "$0")"
    test "$1" = -s && test "$2" = '[::1]:5555' || exit 9
    test -z "${ANDROID_SERIAL-}${ANDROID_ADB_SERVER_ADDRESS-}${ANDROID_ADB_SERVER_PORT-}${ADB_SERVER_SOCKET-}"
    shift 2
    echo "$1 $2" >> log
    mode=$(cat mode)
    case "$1" in
      exec-out)
        case "$2" in
          "dumpsys window displays | grep -E "*)
            echo "Display: mDisplayId=0"
            echo "  DisplayFrames w=300 h=600 r=0"
            echo "  WindowInsetsStateController"
            echo "    mRoundedCorners=RoundedCorners{[RoundedCorner{position=TopLeft, radius=10}, RoundedCorner{position=TopRight, radius=8}, RoundedCorner{position=BottomRight, radius=0}, RoundedCorner{position=BottomLeft, radius=0}]}" ;;
          "dumpsys activity activities | grep -m 1 'topResumedActivity='")
            if [ "$mode" = other ]; then
              echo 'topResumedActivity=ActivityRecord{1 u0 other.app/.Main t9}'
            elif { [ "$mode" = changed ] && [ -e captured ]; } || { [ "$mode" = switched ] && [ -e dumped ]; }; then
              echo 'topResumedActivity=ActivityRecord{1 u0 com.android.documentsui/.files.FilesActivity t8}'
            else
              echo 'topResumedActivity=ActivityRecord{1 u0 com.android.documentsui/.files.FilesActivity t9}'
            fi ;;
          "find /sdcard/Download -mindepth 1 -maxdepth 1 ! -type l -print0")
            if [ "$mode" = exact ]; then printf '/sdcard/Download/A 测试.txt\0'; else printf '/sdcard/Download/Different.txt\0'; fi ;;
          getprop) test "$3" = ro.product.model; echo 'Test Model' ;;
          screencap)
            test "$3" = -p; touch captured
            if [ "$mode" = corrupt ]; then printf 'invalid'; else cat screen.png; fi ;;
          uiautomator)
            test "$3" = dump; test "$4" = /dev/tty; touch dumped
            if [ "$mode" = oversized ]; then dd if=/dev/zero bs=65536 count=65; else cat files.xml; fi ;;
          *) exit 10 ;;
        esac ;;
      pull)
        test "$#" = 3
        if [ "$mode" = progress ]; then
          printf '\r[  8%%] private name\r[  3%%] older\r'
          printf '[ 6' >&2
          printf '2%%] next\r[100%%] done\r' >&2
        fi
        case "$2" in
          '/sdcard/Download/A 测试.txt') cp original "$3" ;;
          '/sdcard/Download/B 文件夹')
            mkdir "$3"
            cp original "$3/Inside.txt"
            case "$mode" in
              fail) exit 17 ;;
              symlink) ln -s Inside.txt "$3/link" ;;
              interrupt) touch waiting; exec /bin/sleep 5 ;;
            esac ;;
          *) exit 11 ;;
        esac ;;
      *) exit 12 ;;
    esac
    """#

    @MainActor static func main() async throws {
        try checkEndpointAndMapping()
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        func file(_ name: String) -> URL { root.appendingPathComponent(name) }
        let target = file("测试 folder")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        func transfer() -> MirrorTransfer { MirrorTransfer(adb: file("adb"), endpoint: endpoint) }
        func inspect(_ job: MirrorTransfer) throws -> MirrorSelection {
            var previews = 0
            let selection = try job.inspect(at: point, window: window, titleBar: 28) { crop in
                check(previews == 0 ? (crop.width == 352 && crop.height == 110) : (crop.width == 300 && crop.height == 40))
                previews += 1
            }
            check(previews == 2)
            return selection
        }
        func mode(_ name: String) throws {
            try Data(name.utf8).write(to: file("mode"))
            try Data().write(to: file("log"))
            try? fm.removeItem(at: file("captured"))
            try? fm.removeItem(at: file("dumped"))
        }
        func names() throws -> [String] { try fm.contentsOfDirectory(atPath: target.path).sorted() }
        let bytes = Data([0, 1, 2, 10, 13, 255]) + Data("原文件".utf8)
        try bytes.write(to: file("original"))
        try Data(fakeADB.utf8).write(to: file("adb"))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file("adb").path)
        try mode("display")
        let geometry = transfer().displayGeometry(video: CGSize(width: 300,height: 600))
        check(geometry?.topLeft == 10 && geometry?.topRight == 8 && geometry?.bottomLeft == 0)
        try check(String(contentsOf: file("log"), encoding: .utf8).split(separator: "\n").count == 1)
        makeScreen(file("screen.png"))
        try Data(files.utf8).write(to: file("files.xml"))
        let shortcut = files.replacingOccurrences(of: "已选择 2 项", with: "已选择 1 项")
            .replacingOccurrences(of: "selected=\"true\" bounds=\"[0,220]", with: "selected=\"false\" bounds=\"[0,220]")
            .replacingOccurrences(of: #"<node package="com.android.documentsui" resource-id="com.android.documentsui:id/breadcrumb_text" text="Test Model"/>"#, with: "")
            .replacingOccurrences(of: "Download", with: "下载")
        try Data(shortcut.utf8).write(to: file("files.xml"))
        try mode("missing")
        rejected { try inspect(transfer()) }
        try mode("exact")
        let quick = try inspect(transfer())
        check(quick.isDownloadsShortcut && quick.paths == ["/sdcard/Download/A 测试.txt"])
        let early = transfer()
        let pending = try early.prepare(quick)
        try check(names().isEmpty)
        early.cancel()
        rejected(.cancelled) { try early.commit(pending, to: target) }
        try check(names().isEmpty)
        let folder = file("Finder destination")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let delivered = try transfer().copy(quick, to: folder)
        try check(delivered.count == 1 && Data(contentsOf: delivered[0]) == bytes)
        try Data(files.utf8).write(to: file("files.xml"))
        try mode("other")
        rejected(.unavailable) { try inspect(transfer()) }
        try check(String(contentsOf: file("log"), encoding: .utf8).split(separator: "\n").count == 1)
        try mode("changed")
        rejected(.moved) { try inspect(transfer()) }
        try check(!String(contentsOf: file("log"), encoding: .utf8).contains("uiautomator"))
        try mode("switched")
        rejected(.moved) { try inspect(transfer()) }
        try mode("corrupt")
        rejected(.moved) { try inspect(transfer()) }
        try mode("oversized")
        rejected(.unavailable) { try inspect(transfer()) }
        try mode("ok")
        let job = transfer()
        let selection = try inspect(job)
        check(selection.paths == ["/sdcard/Download/A 测试.txt", "/sdcard/Download/B 文件夹"])
        try Data(files.replacingOccurrences(of: "selected=\"true\"", with: "selected=\"false\"").utf8).write(to: file("files.xml"))
        rejected { try inspect(transfer()) }
        try check(!String(contentsOf: file("log"), encoding: .utf8).contains("pull"))
        for (modeName, expected) in [("fail", MirrorTransferError.transfer), ("symlink", .unsafe)] {
            try mode(modeName)
            rejected(expected) { try transfer().copy(selection, to: target) }
            try check(names().isEmpty)
        }
        let cancelled = transfer()
        cancelled.cancel()
        rejected(.cancelled) { try cancelled.copy(selection, to: target) }
        try mode("interrupt")
        let interrupted = transfer()
        let wait = file("waiting")
        DispatchQueue.global().async {
            for _ in 0..<300 {
                if FileManager.default.fileExists(atPath: wait.path) { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            interrupted.cancel()
        }
        let began = Date()
        rejected(.cancelled) { try interrupted.copy(selection, to: target) }
        check(Date().timeIntervalSince(began) < 4 && fm.fileExists(atPath: wait.path))
        try check(names().isEmpty)
        try mode("ok")
        for path in ["/sdcard/../x", "/sdcard/Download//x", "/data/one", "/sdcard/./x"] {
            rejected(.unsafe) { try transfer().copy(MirrorSelection(paths: [path], bounds: .zero), to: target) }
        }
        try check(Data(contentsOf: file("log")).isEmpty)
        let original = try job.copy(selection, to: target)
        check(original.map(\.lastPathComponent) == ["A 测试.txt", "B 文件夹"])
        try check(Data(contentsOf: original[0]) == bytes)
        try check(Data(contentsOf: original[1].appendingPathComponent("Inside.txt")) == bytes)
        let keep = Data("保留".utf8)
        try keep.write(to: original[0])
        let copies = try transfer().copy(selection, to: target)
        check(copies.map(\.lastPathComponent) == ["A 测试 2.txt", "B 文件夹 2"])
        try check(Data(contentsOf: original[0]) == keep)
        try check(Data(contentsOf: copies[0]) == bytes)
        try check(Data(contentsOf: copies[1].appendingPathComponent("Inside.txt")) == bytes)
        try check(names().count == 4)
        // Finder can ask for a promised file before adb finishes, and
        // choose a different destination name after resolving a collision.
        let queue = DispatchQueue(label: "test.promises")
        let providerJob = transfer()
        let provider = MirrorPromise(selection, transfer: providerJob, queue: queue)
        let first = folder.appendingPathComponent("A 测试 2.txt")
        let second = folder.appendingPathComponent("B 文件夹")
        let writer = NSFilePromiseProvider(fileType: "public.data", delegate: provider)
        writer.userInfo = 0
        check(provider.filePromiseProvider(writer, fileNameForType: "public.data") == "A 测试.txt")
        let prepared = try providerJob.prepare(selection)
        let firstOK = await withCheckedContinuation { continuation in
            provider.request(0, at: first) { continuation.resume(returning: $0 == nil) }
            check(!fm.fileExists(atPath: first.path))
            provider.endDrop(accepted: true)
            provider.supply(prepared)
        }
        try check(firstOK && Data(contentsOf: first) == bytes)
        let folderWriter = NSFilePromiseProvider(fileType: "public.directory", delegate: provider)
        folderWriter.userInfo = 1
        check(folderWriter.delegate?.filePromiseProvider(folderWriter, fileNameForType: folderWriter.fileType) == "B 文件夹")
        let secondOK = await withCheckedContinuation { continuation in
            folderWriter.delegate!.filePromiseProvider(folderWriter, writePromiseTo: second) { error in
                continuation.resume(returning: error == nil)
            }
        }
        try check(secondOK && Data(contentsOf: second.appendingPathComponent("Inside.txt")) == bytes)
        let duplicateFailed = await withCheckedContinuation { continuation in
            provider.request(0, at: second) { continuation.resume(returning: $0 != nil) }
        }
        check(duplicateFailed)
        let abort = MirrorPromise(selection, transfer: transfer(), queue: queue)
        let aborted = await withCheckedContinuation { continuation in
            abort.request(0, at: first) { continuation.resume(returning: $0 != nil) }
            abort.cancel()
        }
        check(aborted)
        let conflict = transfer()
        let other = try conflict.prepare(selection)
        rejected(.unsafe) { try conflict.fulfill(other, index: 2, at: first) }
        rejected(.unsafe) { try conflict.fulfill(other, index: 0, at: URL(string:"https://example.invalid/item")!) }
        rejected(.transfer) { try conflict.fulfill(other, index: 0, at: original[0]) }
        try check(Data(contentsOf: original[0]) == keep)
        print("PASS Finder file and directory promises, early receiver, renamed path, collision, duplicate and cancellation")
        for long in [String(repeating: "x", count: 251) + ".txt", String(repeating: "测", count: 83) + "ab.txt"] {
            let old = target.appendingPathComponent(long)
            try keep.write(to: old)
            let new = file("staged")
            try bytes.write(to: new)
            let renamed = try MirrorTransfer.publish(new, to: target, name: long)
            check(renamed.lastPathComponent.utf8.count <= 255 && renamed.lastPathComponent.hasSuffix(" 2.txt"))
            try check(Data(contentsOf: old) == keep && Data(contentsOf: renamed) == bytes)
        }
        // Exercise the real event state machine with the fixture phone. No UI,
        // no synthetic mouse events, no actual desktop, no ADB server.
        try Data(files.utf8).write(to: file("files.xml"))
        let releaseFolder = file("released")
        try fm.createDirectory(at: releaseFolder, withIntermediateDirectories: false)
        let frame = CGRect(x: 100, y: 53, width: 150, height: 300)
        let outside = CGPoint(x: 360, y: 152)
        let drag = MirrorDrag(endpoint: endpoint, adb: file("adb"), native: true)
        var statuses = [String]()
        drag.status = { if let message = $0 { statuses.append(message) } }
        var destinations = 0
        func move(_ type: NSEvent.EventType, _ location: CGPoint, allow: Bool = false) {
            _ = drag.handle(type, position: location, timestamp: type == .leftMouseDown ? 1 : 1.7,
                            clicks: 1, video: frame) { whereReleased in
                check(type == .leftMouseUp && whereReleased == outside)
                destinations += 1
                return allow ? releaseFolder : nil
            }
        }
        func pullCount() throws -> Int {
            try String(contentsOf: file("log"), encoding: .utf8).split(separator: "\n")
                .filter { $0.hasPrefix("pull ") }.count
        }
        for outcome in ["escape", "inside", "blocked", "fast"] {
            try mode("progress")
            move(.leftMouseDown, point)
            move(.leftMouseDragged, outside)
            if outcome != "fast" {
                for _ in 0..<400 {
                    if fm.fileExists(atPath: file("dumped").path) { break }
                    try await Task.sleep(nanoseconds: 5_000_000)
                }
                check(fm.fileExists(atPath: file("dumped").path))
                try await Task.sleep(nanoseconds: 70_000_000)
            }
            try check(pullCount() == 0 && statuses.isEmpty)
            if outcome == "escape" { check(drag.cancelPendingDrop()) }
            move(.leftMouseUp, outcome == "inside" ? point : outside, allow: outcome != "blocked")
            if outcome != "fast" {
                try check(pullCount() == 0 && statuses.isEmpty)
                try check(fm.contentsOfDirectory(atPath: releaseFolder.path).isEmpty)
            }
        }
        for _ in 0..<500 {
            if statuses.last == "已复制 2 项" { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try check(destinations == 2 && pullCount() == 2)
        check(statuses.contains("正在复制") && statuses.last == "已复制 2 项")
        check(statuses.contains("1/2 · 8%") && statuses.contains("2/2 · 62%"))
        check(!statuses.contains { $0.contains("3%") || $0.contains("100%") || $0.contains("private") })
        try check(Data(contentsOf: releaseFolder.appendingPathComponent("A 测试.txt")) == bytes)
        try check(Data(contentsOf: releaseFolder.appendingPathComponent("B 文件夹/Inside.txt")) == bytes)
        drag.stop()
        print("PASS zero pulls before release, Esc, inside and blocked drops, fast release files and status")
        print("PASS mirror endpoint, map, foreground, crop, Files selection, file and directory, collisions, symlinks, cancellation and cleanup")
    }
}
