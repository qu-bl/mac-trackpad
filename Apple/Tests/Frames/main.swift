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

let phrase="你好，Mac 和 Linux！🌐"
let segments=DictationWire.encode(phrase)!
let expected=["1a80e4bda0e5a5bdef","1a01bc8c4d616320e5","1a02928c204c696e75","1a0378efbc81f09f8c","1a4490000000000000"]
precondition(segments.map{$0.map{String(format:"%02x",$0)}.joined()} == expected)
precondition(segments.allSatisfy{Wire.isFrame($0) && MobileFrames.valid($0) && Wire.unpack($0)==nil})
var decoder=DictationWire.Decoder()
precondition(segments.compactMap{decoder.take($0)} == [phrase])
precondition(segments.dropFirst().compactMap{decoder.take($0)}.isEmpty)
precondition([segments[0],segments[2],segments[3],segments[4]].compactMap{decoder.take($0)}.isEmpty)
precondition(decoder.take(segments[0],now:0)==nil)
precondition(segments.dropFirst().compactMap{decoder.take($0,now:7)}.isEmpty)
precondition(decoder.take(Data([26,192,0xff,0,0,0,0,0,0]))==nil)
precondition(decoder.take(Data([26,192,65,10,0,0,0,0,0]))==nil)
precondition(!MobileFrames.valid(Data([26,192,65,0,66,0,0,0,0])))
precondition(DictationWire.encode(" \n")==nil && DictationWire.encode("a\rB")==nil)
precondition(DictationWire.encode(String(repeating:"好",count:113))==nil)
let longest=String(repeating:"好",count:112)
precondition(DictationWire.encode(longest)!.compactMap{decoder.take($0)} == [longest])
print("PASS: UTF-8 dictation, ordered assembly, bounds, expiry and control rejection")
