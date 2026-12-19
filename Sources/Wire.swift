import Foundation
enum Wire {
 static let keys:[String:UInt8]=["move":1,"scroll":2,"leftDown":3,"leftUp":4,"click":5,"rightClick":6,"release":7,"heartbeat":8,"enrolled":9]
 static func pack(_ key:String,_ x:Double,_ y:Double)->Data? {
    guard let k=keys[key], x.isFinite, y.isFinite, abs(x)<=4096, abs(y)<=4096 else { return nil }
    var bytes=[k]
    for v in [x,y] { let u=Float(v).bitPattern; for i in 0..<4 { bytes.append(UInt8(truncatingIfNeeded:u >> (i*8))) } }
    return Data(bytes)
 }
 static func unpack(_ data:Data)->(UInt8,Double,Double)? {
    guard data.count==9 else { return nil }
    let a=Array(data); guard (1...9).contains(a[0]) else { return nil }
    func f(_ s:Int)->Double { let bits=(0..<4).reduce(UInt32(0)){ $0 | (UInt32(a[s+$1]) << ($1*8)) }; return Double(Float(bitPattern:bits)) }
    let x=f(1),y=f(5)
    guard x.isFinite,y.isFinite,abs(x)<=4096,abs(y)<=4096 else { return nil }
    return (a[0],x,y)
 }
}
