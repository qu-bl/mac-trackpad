import AppKit
import CoreMedia

// Exercise the wire protocol in memory, without a connection or any mouse events.
@main struct MirrorProtocolTests {
    static func control() {
        let size = CGSize(width: 320, height: 640)
        let release = MirrorControl.touch(1, at: CGPoint(x: 700, y: -77), size: size)
        precondition(release.count == 32 && release.prefix(2) == Data([2, 1]))
        precondition(release[10..<22] == Data([0,0,1,63, 0,0,0,0, 1,64,2,128]))
        precondition(release.suffix(10).allSatisfy { $0 == 0 })
        let down = MirrorControl.touch(0, at: .zero, size: size)
        precondition(down[2..<10] == release[2..<10] && down[22..<24] == Data([255,255]))
        precondition(MirrorControl.touch(3, at: .zero, size: size)[1] == 3)
        precondition(MirrorControl.touch(1, at: .zero, size: .zero).isEmpty)
        let key = MirrorControl.key(3, down: false, repeatCount: 5)
        precondition(key == Data([0,1,0,0,0,3,0,0,0,0,0,0,0,0]))
        let scroll = MirrorControl.scroll(CGPoint(x: -2, y: 2), at: .zero, size: size)
        precondition(scroll.count == 21 && scroll[13..<17] == Data([128,0,127,255]))
        let title = String(repeating: "a", count: 299) + "📁测试"
        let packets = MirrorControl.text(title)
        precondition(packets.prefix(5) == Data([1,0,0,1,43]))
        precondition(packets[304..<309] == Data([1,0,0,0,10]))
        precondition(String(data: packets.suffix(10), encoding: .utf8) == "📁测试")
    }

    final class Received: @unchecked Sendable {
        // Only written synchronously inside read().
        var sizes: [CGSize] = []
        var sessions: [CGSize] = []
    }

    static func replay(_ input: Data, expecting failure: MirrorStream.Failure, frames: [CGSize] = [], sessions: [CGSize]? = nil) {
        let received = Received()
        let decoder = MirrorStream(onSession: { received.sessions.append($0) }) { sample, size in
            precondition(CMSampleBufferDataIsReady(sample))
            precondition(CMSampleBufferGetTotalSampleSize(sample) == 6)
            received.sizes.append(size)
        }
        var offset = 0
        do {
            try decoder.read { requested in
                let stop = min(input.count, offset + requested)
                defer { offset = stop }
                return Data(input[offset..<stop])
            }
            preconditionFailure("No end-of-stream signal")
        } catch let error as MirrorStream.Failure {
            precondition(error == failure, "Unexpected stream error \(error)")
        } catch { preconditionFailure("\(error)") }
        precondition(received.sizes == frames)
        if let sessions { precondition(received.sessions == sessions) }
    }

    static func stream() {
        let codec = Data("h264".utf8)
        let portrait = Data([128,0,0,0, 0,0,0,32, 0,0,0,48])
        let landscape = Data([128,0,0,1, 0,0,0,48, 0,0,0,32])
        func packet(_ payload: [UInt8], flags: UInt8 = 0) -> Data {
            Data([flags,0,0,0,0,0,0,1, 0,0,0,UInt8(payload.count)] + payload)
        }
        // Annex B: 32x48 baseline SPS, PPS, and short sample payloads.
        // Only the sample packaging is tested here, not hardware decoding.
        let config = packet([0,0,0,1,103,66,0,30,244,79,32, 0,0,1,104,206,60,128], flags: 64)
        let idr = packet([0,0,0,1,101,136], flags: 32)
        let delta = packet([0,0,1,65,128])
        replay(Data("hevc".utf8), expecting: .codec)
        replay(codec + idr, expecting: .session)
        replay(codec + portrait + Data(repeating: 0, count: 12), expecting: .frame)
        replay(codec + portrait + packet([0,0,1,255]), expecting: .frame)
        replay(codec + portrait + idr.dropLast(), expecting: .truncated)
        let start = codec + portrait + config + delta + idr + delta
        let rotated = landscape + delta + idr + config + delta + idr
        let first = CGSize(width: 32, height: 48)
        let second = CGSize(width: 48, height: 32)
        replay(start + rotated, expecting: .truncated, frames: [first, first, second], sessions: [first, second])
        replay(start + portrait + config + idr, expecting: .truncated, frames: [first, first, first], sessions: [first, first])
    }

    static func main() {
        control()
        stream()
        print("PASS touch release, scroll, UTF-8, H.264 sample framing and rotation reset")
    }
}
