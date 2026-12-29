import Foundation
import CoreMedia
import Darwin

// Connect only to the selected phone through the local adb service. No adb
// forward, public listening port, adb restart or change to Android settings.
private final class MirrorChannel: @unchecked Sendable {
    enum Failure: Error { case unavailable, closed, timeout }
    private let fd: Int32
    init(serial: String, socketName: String) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure.unavailable }
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0 else { throw Failure.unavailable }
        var one: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, 4) == 0 else { throw Failure.unavailable }
        var limit = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        timeout(2)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        a.sin_port = UInt16(5037).bigEndian
        let connected = withUnsafePointer(to: &a) { addr in
            addr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard connected == 0 else { throw Failure.unavailable }
        for req in ["host:transport:" + serial, "localabstract:" + socketName] {
            try send(Data((String(format: "%04x", req.utf8.count) + req).utf8))
            guard try read(4) == Data("OKAY".utf8) else { throw Failure.unavailable }
        }
    }
    func timeout(_ seconds: Int) {
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    }
    func send(_ data: Data) throws {
        try data.withUnsafeBytes { ptr in
            var done = 0
            while done < ptr.count {
                let n = Darwin.send(fd, ptr.baseAddress!.advanced(by: done), ptr.count - done, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.closed }
                done += n
            }
        }
    }
    func read(_ count: Int) throws -> Data {
        guard (1...32*1024*1024).contains(count) else { throw Failure.unavailable }
        var buffer = Data(count: count)
        try buffer.withUnsafeMutableBytes { ptr in
            var done = 0
            while done < count {
                let n = recv(fd, ptr.baseAddress!.advanced(by: done), count - done, 0)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw Failure.closed }
                done += n
            }
        }
        return buffer
    }
    func interrupt() { _ = shutdown(fd, SHUT_RDWR) }
    deinit { if fd >= 0 { close(fd) } }
}

final class MirrorSession: @unchecked Sendable {
    private let endpoint: MirrorEndpoint
    private let adb: URL
    private let jar: URL
    private let sendQueue = DispatchQueue(label: "io.bolin.mirror.control", qos: .userInteractive)
    private let lock = NSLock()
    private var video: MirrorChannel?
    private var control: MirrorChannel?
    private var process: Process?
    private var stopped = false
    private var active: Bool { lock.withLock { !stopped } }
    init(endpoint: MirrorEndpoint, adb: URL, jar: URL) {
        self.endpoint = endpoint
        self.adb = adb
        self.jar = jar
    }
    func stop() {
        let (v, c, p) = lock.withLock {
            stopped = true
            return (video, control, process)
        }
        v?.interrupt()
        c?.interrupt()
        if let p, p.isRunning { p.terminate() }
    }
    func send(_ data: Data) {
        guard !data.isEmpty else { return }
        sendQueue.async { [weak self] in
            guard let self, let channel = self.lock.withLock({ self.stopped ? nil : self.control }) else { return }
            do { try channel.send(data) } catch { channel.interrupt(); self.lock.withLock { self.video }?.interrupt() }
        }
    }
    func start(displayChanged: @escaping @Sendable (CGSize) -> Void,
               frame: @escaping @Sendable (CMSampleBuffer, CGSize) -> Void, failed: @escaping @Sendable () -> Void) {
        DispatchQueue.global(qos: .userInteractive).async { [self] in
            defer { stop() }
            do { try stream(displayChanged: displayChanged, frame: frame) } catch { if active { failed() } }
        }
    }
    private func spawn(_ arguments: [String], cleanup: Bool = false) throws -> Process {
        let p = Process()
        p.executableURL = adb
        p.arguments = ["-s", endpoint.serial] + arguments
        var env = ProcessInfo.processInfo.environment
        for k in ["ANDROID_SERIAL","ANDROID_ADB_SERVER_ADDRESS","ANDROID_ADB_SERVER_PORT","ADB_SERVER_SOCKET"] { env[k] = nil }
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if cleanup { try p.run() } else {
            try lock.withLock {
                guard !stopped else { throw MirrorChannel.Failure.closed }
                try p.run()
                process = p
            }
        }
        return p
    }
    private func stream(displayChanged: @escaping @Sendable (CGSize) -> Void,
                        frame: @escaping @Sendable (CMSampleBuffer, CGSize) -> Void) throws {
        let session = String(format: "%08x", UInt32.random(in: 1...0x7ffffffe))
        let remote = "/data/local/tmp/minimal-trackpad-\(session).jar"
        let upload = try spawn(["push", jar.path, remote])
        defer {
            // Only this session's random file can be removed, never another client's.
            if let p = try? spawn(["shell", "rm", "-f", remote], cleanup: true) {
                DispatchQueue.global().asyncAfter(deadline: .now()+3) { if p.isRunning { p.terminate() } }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now()+12) { if upload.isRunning { upload.terminate() } }
        upload.waitUntilExit()
        guard upload.terminationStatus == 0, active else { throw MirrorChannel.Failure.unavailable }
        let server = try spawn(["shell", "CLASSPATH=" + remote, "app_process", "/", "com.genymobile.scrcpy.Server", "5.2",
                                "scid=" + session, "tunnel_forward=true", "send_device_meta=false", "send_dummy_byte=true",
                                "send_stream_meta=true", "send_frame_meta=true", "video_codec=h264", "audio=false",
                                "control=true", "power_on=false", "clipboard_autosync=false"])
        let socketName = "scrcpy_" + session
        var connection: MirrorChannel?
        for _ in 0..<100 {
            guard active, server.isRunning else { throw MirrorChannel.Failure.closed }
            if let channel = try? MirrorChannel(serial: endpoint.serial, socketName: socketName),
               (try? channel.read(1)) == Data([0]) {
                connection = channel
                break
            }
            Thread.sleep(forTimeInterval: 0.07)
        }
        guard let connection, active else { throw MirrorChannel.Failure.timeout }
        let commands = try MirrorChannel(serial: endpoint.serial, socketName: socketName)
        try lock.withLock {
            guard !stopped else { throw MirrorChannel.Failure.closed }
            video = connection
            control = commands
        }
        connection.timeout(9)
        commands.timeout(0)
        DispatchQueue.global(qos: .utility).async {
            // No clipboard synchronization. Drain asynchronous device replies.
            do { while true { _ = try commands.read(1) } } catch { connection.interrupt() }
        }
        var waitingForPicture = true
        let stream = MirrorStream(onSession: displayChanged, onFrame: frame)
        try stream.read { n in
            let bytes = try connection.read(n)
            if waitingForPicture && n > 16 { connection.timeout(0); waitingForPicture = false }
            return bytes
        }
    }
}
