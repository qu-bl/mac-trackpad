import Foundation

@main struct RoutingSmoke {
    static func complete(_ host:PadPairRecord,_ known:[PadPairRecord],_ route:String) -> (PadSecure,PadSecure)? {
        let server=PadSecure(host:true,record:host,binding:route)
        guard let invite=server.challenge(), let id=PadSecure.recordID(invite),
              let record=known.first(where:{$0.id==id}) else{return nil}
        let phone=PadSecure(host:false,record:record,binding:route)
        guard let proof=phone.answer(invite),let ok=server.acceptAnswer(proof),
              phone.acceptConfirmation(ok) else{return nil}
        return (server,phone)
    }
    static func main() {
        let a=PadPairRecord(wired:Data(repeating:11,count:16)+Data(repeating:41,count:32))!
        let b=PadPairRecord(wired:Data(repeating:12,count:16)+Data(repeating:42,count:32))!
        let wrong=PadPairRecord(wired:Data(repeating:11,count:16)+Data(repeating:43,count:32))!
        let frame=Wire.pack("move",6,-4)!
        for route in ["wifi","ble"] {
            precondition(complete(a,[],route)==nil)
            precondition(complete(a,[wrong],route)==nil)
            precondition(complete(a,[b],route)==nil)
            let (host,phone)=complete(a,[a,b],route)!
            let packet=phone.seal(frame)!
            precondition(host.open(packet)==frame && host.open(packet)==nil)
            var changed=phone.seal(frame)!;changed[changed.index(before:changed.endIndex)] ^= 1
            precondition(host.open(changed)==nil)
            let (fresh,_)=complete(a,[a,b],route)!
            precondition(fresh.open(packet)==nil)
            let (other,otherPhone)=complete(b,[a,b],route)!
            precondition(other.open(otherPhone.seal(frame)!)==frame)
            let hb=Wire.pack("heartbeat",0,0)!
            precondition(phone.open(host.seal(hb)!)==hb)
        }
        print("PASS: USB enrollment boundary, wrong credentials, two remembered Macs, Wi-Fi/BLE authentication, tamper and replay rejection")
    }
}

