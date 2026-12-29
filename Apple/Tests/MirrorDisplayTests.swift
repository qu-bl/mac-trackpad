import Foundation

@main struct MirrorDisplayTests {
    static func main() {
        let video = CGSize(width: 560, height: 1240)
        let rounded = """
        mRoundedCorners=RoundedCorners{[RoundedCorner{position=TopLeft, radius=34, center=Point(34, 34)}, RoundedCorner{position=TopRight, radius=35, center=Point(1081, 35)}, RoundedCorner{position=BottomRight, radius=0, center=Point(0, 0)}, RoundedCorner{position=BottomLeft, radius=20, center=Point(20, 2460)}]}
        """
        let header = """
        Display: mDisplayId=0 (organized)
          DisplayFrames w=1116 h=2480 r=0
          WindowInsetsStateController
            mDisplayFrame=Rect(0, 0 - 1116, 2480)

        """
        let external = header.replacingOccurrences(of:"mDisplayId=0", with:"mDisplayId=10")
        func read(_ text: String) -> MirrorDisplay? { MirrorDisplay.parse(text, video: video) }
        let expected = MirrorDisplay(size: CGSize(width: 1116, height: 2480),
                                     topLeft: 34, topRight: 35, bottomRight: 0, bottomLeft: 20)
        precondition(read(external + rounded) == nil)
        precondition(read(external + rounded + "\n" + header + rounded) == expected)
        precondition(read(header + "mRoundedCorners=null") == nil)
        precondition(read(header + rounded.replacingOccurrences(of:"radius=34",with:"radius=-4")) == nil)
        precondition(read(header + rounded.replacingOccurrences(of:"radius=35",with:"radius=700")) == nil)
        precondition(read(header + rounded.replacingOccurrences(of:"TopRight",with:"TopLeft")) == nil)
        precondition(read(header + "mRoundedCorners=RoundedCorners{[RoundedCorner{position=3, radius=5}]}") ==
            MirrorDisplay(size: expected.size, topLeft: 0, topRight: 0, bottomRight: 0, bottomLeft: 5))
        let square = rounded.replacingOccurrences(of:"radius=[0-9]+",with:"radius=0",options:.regularExpression)
        precondition(read(header + square) == MirrorDisplay(size: expected.size, topLeft:0, topRight:0, bottomRight:0, bottomLeft:0))
        let rotated = "Display: mDisplayId=0\nDisplayFrames w=2480 h=1116 r=1\n" + rounded
        precondition(read(rotated) == nil)
        precondition(MirrorDisplay.parse(rotated, video: CGSize(width:2480,height:1116))?.topRight == 35)
        let info = "DisplayInfo{displayId 0, real 1116 x 2480, " + rounded + "}"
        precondition(read("mDisplayInfo=" + info) == expected && read("mBaseDisplayInfo=" + info) == nil)
        precondition(read(String(repeating:" ",count:65537) + header + rounded) == nil)
        print("PASS default Android display, rotation, zero, asymmetric and unavailable radii, bad data")
    }
}
