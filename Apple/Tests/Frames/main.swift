import Foundation
for (name,tag) in Wire.keys {
    guard let source=Wire.pack(name,0,0) else{fatalError(name)}
    precondition(MobileFrames.valid(source) == (tag != 9))
}
for count in 0...5 {
    let points=(0..<count).map{CGPoint(x:CGFloat($0)/6,y:0.3)}
    let data=TouchSnapshot.pack(points)!
    precondition(MobileFrames.valid(data))
    precondition(TouchSnapshot.unpack(data)?.count==count)
}
for code in PadKey.allowed {
    for action in ["keyboardTap","keyboardDown","keyboardUp"] {
        precondition(MobileFrames.valid(Wire.pack(action,Double(code),0)!))
    }
}
// The previous QR enrollment marker must never be interpreted as input.
let legacyEnrollment = Data([0xF0] + [UInt8](repeating:0,count:8))
for invalid in [legacyEnrollment,MobileFrames.offline,
     Data([23,6,0,0,0,0,0,0,0]),Data([23,1,0,0,0,0,0,0,128]),Data([1,0,0,128,127,0,0,0,0]),
     Wire.pack("keyboardDown",55,1)!,Wire.pack("keyboardVisible",0,1)!,Wire.pack("keyboardTap",127,0)!,
     Wire.pack("keyboardUp",1.5,0)!,Data([1,2,3])] {
    precondition(!MobileFrames.valid(invalid))
}
print("PASS: all 24 mobile frame types including 5-point snapshots, key whitelist, nonfinite values, size and reserved tags")
