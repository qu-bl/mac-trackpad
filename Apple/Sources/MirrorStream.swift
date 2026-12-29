import Foundation
import CoreMedia
import CoreGraphics

/// The caller consumes the connection probe. scrcpy 5.2 then sends one codec ID
/// and a sequence of 12-byte session or frame headers, all in network byte order.
/// Only the display layer decodes the compressed samples, on its own queue.
final class MirrorStream: @unchecked Sendable {
    enum Failure: Error { case truncated, codec, session, frame, parameterSets, sample }

    private static let session: UInt64 = 1 << 63
    private static let config: UInt64 = 1 << 62
    private static let key: UInt64 = 1 << 61
    private let onSession: @Sendable (CGSize) -> Void
    private let onFrame: @Sendable (CMSampleBuffer, CGSize) -> Void

    init(onSession: @escaping @Sendable (CGSize) -> Void,
         onFrame: @escaping @Sendable (CMSampleBuffer, CGSize) -> Void) {
        self.onSession = onSession
        self.onFrame = onFrame
    }

    func read(_ receive: (Int) throws -> Data) throws {
        func exact(_ count: Int) throws -> Data {
            let bytes = try receive(count)
            guard bytes.count == count else { throw Failure.truncated }
            return bytes
        }
        guard try exact(4) == Data("h264".utf8) else { throw Failure.codec }
        var size: CGSize?
        var video = AVC()
        while true {
            let header = try exact(12)
            let (flags, length) = header.withUnsafeBytes { bytes in
                (bytes.loadUnaligned(as: UInt64.self).bigEndian,
                 Int(bytes.loadUnaligned(fromByteOffset: 8, as: UInt32.self).bigEndian))
            }
            if flags & Self.session != 0 {
                // A session header carries a flag, width and height, with no payload.
                let marker = flags >> 32
                let width = Int(flags & 0xffff_ffff)
                guard marker == 0x8000_0000 || marker == 0x8000_0001,
                      (1...8192).contains(width), (1...8192).contains(length) else { throw Failure.session }
                let dimensions = CGSize(width: width, height: length)
                size = dimensions
                onSession(dimensions)
                video = AVC()
                continue
            }
            guard let size else { throw Failure.session }
            guard (1...16_777_216).contains(length) else { throw Failure.frame }
            let packet = try exact(length)
            let time = CMTime(value: Int64(flags & (Self.key - 1)), timescale: 1_000_000)
            if let sample = try video.accept(packet, config: flags & Self.config != 0,
                                             key: flags & Self.key != 0, time: time) {
                onFrame(sample, size)
            }
        }
    }

    private struct AVC {
        private static let prefix = Data([0, 0, 1])
        private var sps = Data()
        private var pps = Data()
        private var format: CMVideoFormatDescription?

        /// MediaCodec supplies Annex B. Core Media expects four-byte NAL lengths
        /// and the sequence and picture parameter sets in the format description.
        mutating func accept(_ packet: Data, config: Bool, key: Bool, time: CMTime) throws -> CMSampleBuffer? {
            guard var prefix = packet.range(of: Self.prefix),
                  packet[..<prefix.lowerBound].allSatisfy({ $0 == 0 }) else { throw Failure.frame }
            var payload = Data()
            payload.reserveCapacity(packet.count)
            var sync = key
            var hasSlice = false
            var count = 0
            while true {
                let start = prefix.upperBound
                let next = packet.range(of: Self.prefix, in: start..<packet.endIndex)
                var end = next?.lowerBound ?? packet.endIndex
                // A 4-byte prefix has one extra zero before the 3-byte delimiter.
                while end > start && packet[end - 1] == 0 { end -= 1 }
                count += 1
                guard count <= 4096, end > start, packet[start] & 0x80 == 0 else { throw Failure.frame }
                let kind = packet[start] & 31
                let unit = packet[start..<end]
                if kind == 7 || kind == 8 {
                    guard unit.count <= 65_535 else { throw Failure.parameterSets }
                    // Copy only these small sets, never retain a whole key frame.
                    if kind == 7, unit != sps { sps = Data(unit); format = nil }
                    if kind == 8, unit != pps { pps = Data(unit); format = nil }
                } else if !config {
                    if kind == 5 { sync = true }
                    if (1...5).contains(kind) { hasSlice = true }
                    var length = UInt32(unit.count).bigEndian
                    withUnsafeBytes(of: &length) { payload.append(contentsOf: $0) }
                    payload.append(unit)
                }
                guard let next else { break }
                prefix = next
            }
            guard hasSlice else { return nil }
            // Never feed predicted frames that refer to a previous orientation.
            if format == nil {
                guard sync, !sps.isEmpty, !pps.isEmpty else { return nil }
                format = try makeFormat()
            }
            guard let format else { throw Failure.parameterSets }
            return try Self.sample(payload, format: format, sync: sync, time: time)
        }

        private func makeFormat() throws -> CMVideoFormatDescription {
            var result: CMVideoFormatDescription?
            let status = sps.withUnsafeBytes { a in
                pps.withUnsafeBytes { b in
                    CMVideoFormatDescriptionCreateFromH264ParameterSets(
                        allocator: kCFAllocatorDefault, parameterSetCount: 2,
                        parameterSetPointers: [a.bindMemory(to: UInt8.self).baseAddress!,
                                               b.bindMemory(to: UInt8.self).baseAddress!],
                        parameterSetSizes: [a.count, b.count], nalUnitHeaderLength: 4,
                        formatDescriptionOut: &result)
                }
            }
            guard status == noErr, let result else { throw Failure.parameterSets }
            let dimensions = CMVideoFormatDescriptionGetDimensions(result)
            guard (1...8192).contains(dimensions.width), (1...8192).contains(dimensions.height)
            else { throw Failure.parameterSets }
            return result
        }

        private static func sample(_ bytes: Data, format: CMVideoFormatDescription,
                                   sync: Bool, time: CMTime) throws -> CMSampleBuffer {
            var storage: CMBlockBuffer?
            var length = bytes.count
            guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                blockLength: length, blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                offsetToData: 0, dataLength: length, flags: 0, blockBufferOut: &storage) == noErr,
                  let storage else { throw Failure.sample }
            let status = bytes.withUnsafeBytes {
                CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: storage,
                                              offsetIntoDestination: 0, dataLength: length)
            }
            guard status == noErr else { throw Failure.sample }
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: storage,
                formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &length,
                sampleBufferOut: &sample) == noErr, let sample else { throw Failure.sample }
            sample.sampleAttachments[0][.displayImmediately] = true
            if !sync { sample.sampleAttachments[0][.notSync] = true }
            return sample
        }
    }
}
