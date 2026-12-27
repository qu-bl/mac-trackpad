import Foundation
enum Wire {
 static let keys:[String:UInt8]=["move":1,"scroll":2,"leftDown":3,"leftUp":4,"click":5,"rightClick":6,"release":7,"heartbeat":8,"enrolled":9,"zoom":10,"rotate":11,"smartZoom":12,"page":13,"notifications":14,"lookup":15,"desktop":16,"apps":17,"mission":18,"appExpose":19,"spaces":20,"keyboardTap":21,"keyboardVisible":22,"keyboardDown":24,"keyboardUp":25]
 static func pack(_ key:String,_ x:Double,_ y:Double)->Data? {
    guard let k=keys[key], x.isFinite, y.isFinite, abs(x)<=4096, abs(y)<=4096 else { return nil }
    var bytes=[k]
    for v in [x,y] { let u=Float(v).bitPattern; for i in 0..<4 { bytes.append(UInt8(truncatingIfNeeded:u >> (i*8))) } }
    return Data(bytes)
 }
 // The radio carries the same validated application frames as USB.
 static func isFrame(_ data:Data)->Bool {
    if data.first==DictationWire.tag {return DictationWire.valid(data)}
    if data.first==TouchSnapshot.tag {return TouchSnapshot.unpack(data) != nil}
    return unpack(data) != nil
 }
 static func unpack(_ data:Data)->(UInt8,Double,Double)? {
    guard data.count==9 else { return nil }
    let a=Array(data); guard ((1...22).contains(a[0]) || a[0]==24 || a[0]==25) else { return nil }
    func f(_ s:Int)->Double { let bits=(0..<4).reduce(UInt32(0)){ $0 | (UInt32(a[s+$1]) << ($1*8)) }; return Double(Float(bitPattern:bits)) }
    let x=f(1),y=f(5)
    guard x.isFinite,y.isFinite,abs(x)<=4096,abs(y)<=4096 else { return nil }
    return (a[0],x,y)
 }
}

// Visual feedback snapshot only. A whole set stays in the existing 9-byte
// application frame and cannot be mistaken for a pointer or keyboard action.
enum TouchSnapshot {
 static let tag:UInt8=23
 static let capacity=5
 static func pack(_ points:[CGPoint])->Data? {
    guard points.count<=capacity,points.allSatisfy({$0.x.isFinite && $0.y.isFinite &&
           (0...1).contains($0.x) && (0...1).contains($0.y)}) else{return nil}
    var word=UInt64(points.count)
    for (index,p) in points.enumerated() {
        let x=UInt64((p.x*63).rounded()),y=UInt64((p.y*63).rounded())
        word |= (x | (y<<6)) << (3+index*12)
    }
    return Data([tag]+(0..<8).map{UInt8(truncatingIfNeeded:word >> ($0*8))})
 }
 static func unpack(_ data:Data)->[CGPoint]? {
    guard data.count==9,data.first==tag else{return nil}
    let word=Array(data.dropFirst()).enumerated().reduce(UInt64(0)){$0 | (UInt64($1.element) << ($1.offset*8))}
    let count=Int(word&7)
    guard count<=capacity,word >> (3+count*12)==0 else{return nil}
    return (0..<count).map{ i in
        let offset=3+12*i
        return CGPoint(x:Double((word>>offset)&63)/63,y:Double((word>>(offset+6))&63)/63)
    }
 }
}

// Text is a single transaction, never a stream of key presses. The first and
// last flags share a byte with the fragment index. Only the last may be padded.
enum DictationWire {
    static let tag:UInt8=26
    static let limit=48
    static func encode(_ text:String)->[Data]? {
        let raw=Array(text.utf8)
        guard !raw.isEmpty,raw.count<=limit*7,allowed(text) else{return nil}
        return stride(from:0,to:raw.count,by:7).map { offset in
            let count=min(7,raw.count-offset)
            var part=Data([tag,UInt8(offset/7) | (offset==0 ? 128:0) | (offset+count==raw.count ? 64:0)])
            part.append(contentsOf:raw[offset..<(offset+count)])
            part.append(Data(count:7-count))
            return part
        }
    }
    static func allowed(_ text:String)->Bool {
        !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty &&
        !text.unicodeScalars.contains{ $0.value<32 || (127...159).contains($0.value) || (8232...8233).contains($0.value) }
    }
    static func valid(_ frame:Data)->Bool {
        guard frame.count==9,frame.first==tag else{return false}
        let header=frame[frame.startIndex+1],index=header & 63
        guard index<limit,(index==0)==(header & 128 != 0) else{return false}
        let payload=frame.dropFirst(2)
        if header & 64 == 0 {return !payload.contains(0) && index+1<limit}
        return payload.first != 0 && payload.drop(while:{$0 != 0}).allSatisfy{$0==0}
    }
    struct Decoder {
        private var buffer=Data()
        private var started=0.0
        mutating func take(_ frame:Data,now:Double=ProcessInfo.processInfo.systemUptime)->String? {
            guard DictationWire.valid(frame) else{self=Self();return nil}
            let flags=frame[frame.startIndex+1]
            if flags & 128 != 0 {buffer.removeAll();started=now}
            guard now-started<=5,buffer.count==Int(flags & 63)*7 else{self=Self();return nil}
            buffer.append(contentsOf:frame.dropFirst(2).prefix(while:{$0 != 0}))
            guard flags & 64 != 0 else{return nil}
            defer{self=Self()}
            guard let text=String(data:buffer,encoding:.utf8),DictationWire.allowed(text) else{return nil}
            return text
        }
    }
}
