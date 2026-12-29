import Foundation
import CoreGraphics

/// Android logical display pixels, in the current orientation. WindowManager
/// has already rotated both the dimensions and the corner positions.
struct MirrorDisplay: Equatable, Sendable {
    let size: CGSize
    let topLeft, topRight, bottomRight, bottomLeft: CGFloat

    static func parse(_ text: String, video: CGSize) -> MirrorDisplay? {
        guard text.utf8.count <= 65_536, (1...16384).contains(video.width),
              (1...16384).contains(video.height) else { return nil }
        var primary = false
        var dimensions: CGSize?
        var fallback: MirrorDisplay?
        let hasController = text.contains("WindowInsetsStateController")
        var inController = false
        for line in text.components(separatedBy: .newlines) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.hasPrefix("Display:") {
                primary = matches(#"^Display:\s*mDisplayId\s*=\s*0\b"#, row).first != nil
                dimensions = nil
                inController = false
                continue
            }
            // Some OEM versions include the corners in the current DisplayInfo.
            // Never use a physical display, base mode or stale override record.
            if row.hasPrefix("DisplayInfo{") || row.hasPrefix("mDisplayInfo=DisplayInfo{")
                || row.hasPrefix("mCurrentDisplayInfo=DisplayInfo{") {
                if fallback == nil, matches(#"\bdisplayId[ =]+0\b"#, row).first != nil,
                   let size = sizeFrom(#"\breal\s+(\d+)\s*x\s*(\d+)\b"#, row) {
                    fallback = corners(row, size: size, video: video)
                }
                continue
            }
            guard primary else { continue }
            if row.hasPrefix("DisplayFrames ") {
                dimensions = sizeFrom(#"\bw=(\d+)\s+h=(\d+)\b"#, row)
            } else if row.hasPrefix("WindowInsetsStateController") {
                inController = true
            } else if inController || !hasController {
                if row.hasPrefix("mDisplayFrame=") {
                    // e.g. Rect(0, 0 - 1116, 2480) or [0,0][1116,2480]
                    dimensions = sizeFrom(#"^mDisplayFrame=(?:Rect\(|\[)0,\s*0(?:\s*-\s*|\]\[)(\d+),\s*(\d+)"#, row) ?? dimensions
                } else if row.hasPrefix("mRoundedCorners="), let size = dimensions,
                          let report = corners(row, size: size, video: video) {
                    return report
                }
            }
        }
        return fallback
    }

    private static func sizeFrom(_ pattern: String, _ row: String) -> CGSize? {
        guard let pair = matches(pattern, row).first, let w = Int(pair[0]), let h = Int(pair[1]),
              (1...16384).contains(w), (1...16384).contains(h) else { return nil }
        return CGSize(width: w, height: h)
    }

    private static func corners(_ row: String, size: CGSize, video: CGSize) -> MirrorDisplay? {
        // Allow encoder alignment and downscaling, reject results racing a rotation.
        let x = size.width * video.height, y = size.height * video.width
        guard abs(x - y) <= 0.035 * max(x, y) else { return nil }
        let names = ["topleft", "topright", "bottomright", "bottomleft"]
        var values = [CGFloat?](repeating: nil, count: 4)
        let pattern = #"RoundedCorner\s*\{\s*position\s*=\s*(\w+)\s*,\s*radius\s*=\s*([^,}\s]+)"#
        for pair in matches(pattern, row) {
            let name = pair[0].lowercased().replacingOccurrences(of: "_", with: "")
            guard let i = names.firstIndex(of: name) ?? Int(name), values.indices.contains(i),
                  values[i] == nil, let r = Int(pair[1]), r >= 0,
                  CGFloat(r) <= min(size.width, size.height) / 2 else { return nil }
            values[i] = CGFloat(r)
        }
        // Keep missing and square corners at zero. Only the Mac view applies
        // a visual minimum, after scaling into points.
        guard values.contains(where: { $0 != nil }) else { return nil }
        let r = values.map { $0 ?? 0 }
        return MirrorDisplay(size: size, topLeft: r[0], topRight: r[1], bottomRight: r[2], bottomLeft: r[3])
    }

    private static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let s = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: s.length)).map { match in
            (1..<match.numberOfRanges).map { s.substring(with: match.range(at: $0)) }
        }
    }
}
