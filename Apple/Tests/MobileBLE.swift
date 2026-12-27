import CryptoKit
import Foundation

@main struct MobileBLETests {
    typealias Peer=MobileBLEProtocol.Peer

    static func rejected<T>(_ operation:()throws->T) {
        do {_=try operation();preconditionFailure("Expected rejection")}
        catch {}
    }
    static func main() throws {
        var host=MobileBLEProtocol()
        let token=Data(0..<32),otherToken=Data(32..<64)
        let challenge=Data(64..<80)
        let hello=Data([1])+challenge
        let central=UUID()
        let android=Peer(central:central,platform:.android)
        let harmony=Peer(central:central,platform:.harmony)
        let second=Peer(central:UUID(),platform:.android)
        let heartbeat=Wire.pack("heartbeat",0,0)!
        let move=Wire.pack("move",7,-19)!
        var now:TimeInterval=1
        func authenticate(_ peer:Peer,_ key:Data)throws->SymmetricKey {
            let empty=try host.write(hello,from:peer,now:now)
            precondition(empty.isEmpty)
            let proof=try host.read(peer,offset:0,now:now)
            let tail=try host.read(peer,offset:22,now:now)
            precondition(proof.count==32 && tail==proof.suffix(10))
            rejected{try host.read(peer,offset:33,now:now)}
            let message=challenge+proof.prefix(16)
            func derive(_ label:String)->Data {
                Data(HMAC<SHA256>.authenticationCode(for:Data(label.utf8)+message,using:SymmetricKey(data:key)))
            }
            precondition(proof.suffix(16)==derive("pad1-auth").prefix(16))
            return SymmetricKey(data:derive("pad1-data"))
        }
        func encrypt(_ frames:[Data],_ key:SymmetricKey,_ n:UInt8=0)throws->Data {
            let box=try AES.GCM.seal(frames.reduce(Data(),+),using:key,nonce:AES.GCM.Nonce(data:Data(repeating:0,count:11)+[n]))
            return box.ciphertext+box.tag
        }
        func send(_ bytes:Data,_ peer:Peer,_ expected:[Data])throws {
            let frames=try host.write(Data([3])+bytes,from:peer,now:now)
            precondition(frames==expected)
        }
        rejected{try host.write(hello,from:android,now:now)}
        host.update([.apple:token,.android:Data([1])],now:now)
        precondition(!host.enabled)
        host.update([.android:token],now:now)
        rejected{try host.write(hello,from:harmony,now:now)}
        rejected{try host.read(android,offset:0,now:now)}
        let a=try authenticate(android,token)
        rejected{try host.read(second,offset:0,now:now)}
        let b=try authenticate(second,token)
        host.update([.harmony:otherToken,.android:token],now:now)
        let h=try authenticate(harmony,otherToken)
        let packet=try encrypt([heartbeat,move],a)
        let part=try host.write(Data([2])+packet.prefix(19),from:android,now:now)
        precondition(part.isEmpty)
        try send(encrypt([heartbeat],h),harmony,[heartbeat])
        try send(encrypt([move],b),second,[move])
        try send(Data(packet.dropFirst(19)),android,[heartbeat,move])
        let batch=Array(repeating:move,count:8)
        try send(encrypt(batch,a,1),android,batch)
        rejected{try send(packet,android,[])}
        rejected{try host.read(android,offset:0,now:now)}
        let fresh=try authenticate(android,token)
        var damaged=try encrypt([heartbeat],fresh)
        damaged[damaged.startIndex] ^= 1
        rejected{try send(damaged,android,[])}
        rejected{try send(encrypt([heartbeat],fresh),android,[])}
        let wrongChannel=try encrypt([move],h,1)
        rejected{try send(wrongChannel,second,[])}
        try send(wrongChannel,harmony,[move])
        for invalid in [[move,Wire.pack("enrolled",0,0)!],[Data(repeating:1,count:4)],Array(repeating:move,count:9)] {
            let key=try authenticate(android,token)
            rejected{try send(encrypt(invalid,key),android,[])}
            rejected{try host.read(android,offset:0,now:now)}
        }
        let k=try authenticate(android,token)
        let split=try encrypt([move],k)
        _=try host.write(Data([2])+split.prefix(19),from:android,now:now)
        now+=3
        rejected{try send(Data(split.dropFirst(19)),android,[])}
        host.update([.android:token],now:now)
        rejected{try host.read(harmony,offset:0,now:now)}
        _=try authenticate(android,token)
        host.update([.android:otherToken],now:now)
        rejected{try host.read(android,offset:0,now:now)}
        _=try authenticate(android,otherToken)
        now+=9
        rejected{try host.read(android,offset:0,now:now)}
        host.updateDevices([.android:[token,otherToken]],now:now)
        let firstKey=try authenticate(android,token)
        _=try authenticate(second,token)
        let secondKey=try authenticate(second,otherToken)
        try send(encrypt([heartbeat],firstKey),android,[heartbeat])
        try send(encrypt([heartbeat],secondKey),second,[heartbeat])
        host.updateDevices([.android:[otherToken]],now:now)
        rejected{try send(encrypt([move],firstKey,1),android,[])}
        try send(encrypt([move],secondKey,1),second,[move])
        host.update([:],now:now)
        precondition(!host.enabled)
        print("PASS: USB-only BLE credentials, platform/central isolation, long reads, fragments, batch delivery, replay, invalid frame, expiry and revocation")
    }
}
