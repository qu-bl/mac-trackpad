import Foundation

// Validate all mobile frames at the app boundary even if a transport already checked them.
enum MobileFrames {
    static let offline=Data(repeating:0,count:9)
    static func valid(_ frame:Data)->Bool {
        if frame.first==DictationWire.tag {return DictationWire.valid(frame)}
        if frame.first==TouchSnapshot.tag {return TouchSnapshot.unpack(frame) != nil}
        guard let (kind,x,y)=Wire.unpack(frame) else{return false}
        switch kind {
        case 9:return false // reserved for a trusted Apple USB connection
        case 21:return PadKey.decode(x,y) != nil
        case 22:return (x==0 && y==0) || (x==1 && (y==0 || y==1))
        case 24,25:return y==0 && PadKey.decode(x,y) != nil
        default:return true
        }
    }
}
