import CoreBluetooth
import CryptoKit
import Foundation

// The advertised IDs identify a transport only. Neither discovery nor a GATT
// connection establishes trust. Each platform uses its own USB-issued key.
struct MobileBLEProtocol {
    static let serviceID=CBUUID(string:"533DCA70-F64B-4E22-9B69-0E2F7CB91C30")
    static let channels:[ControllerPlatform:CBUUID]=[
        .android:CBUUID(string:"533DCA71-F64B-4E22-9B69-0E2F7CB91C30"),
        .harmony:CBUUID(string:"533DCA72-F64B-4E22-9B69-0E2F7CB91C30")
    ]
    struct Peer:Hashable {
        let central:UUID
        let platform:ControllerPlatform
    }
    enum Failure:Error {case unauthorized, malformed, offset}
    private struct Session {
        let response:Data
        let key:SymmetricKey
        var sequence:UInt32=0
        var packet=Data()
        var expires:TimeInterval

        init(token:Data,challenge:Data,now:TimeInterval) {
            let server=SymmetricKey(size:.bits128).withUnsafeBytes { Data($0) }
            let root=SymmetricKey(data:token)
            func derive(_ label:String)->Data {
                Data(HMAC<SHA256>.authenticationCode(for:Data(label.utf8)+challenge+server,using:root))
            }
            response=server+derive("pad1-auth").prefix(16)
            key=SymmetricKey(data:derive("pad1-data"))
            expires=now+8
        }

        mutating func receive(_ data:Data,now:TimeInterval) throws ->[Data] {
            let maximum=8*9+16
            guard data.count>1,data.first==2 || data.first==3,
                  packet.count+data.count-1<=maximum else{throw Failure.malformed}
            // Start a single deadline for the entire packet, independent of MTU.
            if packet.isEmpty {expires=now+2}
            packet.append(contentsOf:data.dropFirst())
            if data.first==2 {
                guard packet.count<maximum else{throw Failure.malformed}
                return []
            }
            guard packet.count>=25,(packet.count-16)%9==0,sequence<UInt32.max else{throw Failure.malformed}
            let nonce=Data(repeating:0,count:8)+withUnsafeBytes(of:sequence.bigEndian){Data($0)}
            let box=try AES.GCM.SealedBox(nonce:AES.GCM.Nonce(data:nonce),
                                          ciphertext:packet.dropLast(16),tag:packet.suffix(16))
            let clear=try AES.GCM.open(box,using:key)
            var frames=[Data]()
            for i in stride(from:0,to:clear.count,by:9) {
                let frame=clear.subdata(in:i..<i+9)
                guard MobileFrames.valid(frame) else{throw Failure.malformed}
                frames.append(frame)
            }
            sequence+=1
            packet.removeAll(keepingCapacity:true)
            expires=now+8
            return frames
        }
    }

    private var credentials=[ControllerPlatform:Data]()
    private var sessions=[Peer:Session]()
    var enabled:Bool {!credentials.isEmpty}

    mutating func update(_ keys:[ControllerPlatform:Data],now:TimeInterval) {
        let valid=keys.filter {Self.channels[$0.key] != nil && $0.value.count==32}
        sessions=sessions.filter {peer,session in
            session.expires>now && valid[peer.platform] != nil && valid[peer.platform]==credentials[peer.platform]
        }
        credentials=valid
    }
    mutating func resetSessions(){sessions.removeAll()}
    func read(_ peer:Peer,offset:Int,now:TimeInterval)throws ->Data {
        guard let session=sessions[peer],session.expires>now else{throw Failure.unauthorized}
        guard (0...session.response.count).contains(offset) else{throw Failure.offset}
        return Data(session.response.dropFirst(offset))
    }
    mutating func write(_ data:Data,from peer:Peer,now:TimeInterval)throws ->[Data] {
        guard let token=credentials[peer.platform] else{throw Failure.unauthorized}
        // Take ownership while parsing. A malformed, expired or unauthenticated
        // packet destroys this session, including its partial ciphertext.
        let previous=sessions.removeValue(forKey:peer)
        if data.first==1 {
            guard data.count==17,sessions.count<8 else{throw Failure.malformed}
            sessions[peer]=Session(token:token,challenge:Data(data.dropFirst()),now:now)
            return []
        }
        guard var session=previous,session.expires>now else{throw Failure.unauthorized}
        let frames=try session.receive(data,now:now)
        sessions[peer]=session
        return frames
    }
}

// Called from MacModel's regular status tick and from trust changes. CoreBluetooth
// dispatches all callbacks on the same main queue as input ownership changes.
@MainActor final class MobileBluetoothHost:NSObject,@preconcurrency CBPeripheralManagerDelegate {
    private let onFrame:(ControllerPlatform,Data)->Void
    private var manager:CBPeripheralManager?
    private var protocolState=MobileBLEProtocol()
    private enum Publication {case idle, adding, published, advertising}
    private var publication:Publication = .idle
    private var retryAfter:TimeInterval=0
    private var now:TimeInterval {ProcessInfo.processInfo.systemUptime}

    init(onFrame:@escaping(ControllerPlatform,Data)->Void){
        self.onFrame=onFrame
        super.init()
    }
    func update(_ credentials:[ControllerPlatform:Data]) {
        protocolState.update(credentials,now:now)
        guard protocolState.enabled else {
            if let manager {
                manager.delegate=nil
                if manager.state == .poweredOn {
                    manager.stopAdvertising()
                    manager.removeAllServices()
                }
                self.manager=nil
            }
            publication = .idle
            return
        }
        if manager==nil {manager=CBPeripheralManager(delegate:self,queue:.main)}
        else {publishIfNeeded()}
    }
    private func publishIfNeeded(){
        guard let manager,manager.state == .poweredOn,protocolState.enabled,now>=retryAfter else{return}
        switch publication {
        case .idle:
            let service=CBMutableService(type:MobileBLEProtocol.serviceID,primary:true)
            service.characteristics=MobileBLEProtocol.channels.values.map {
                CBMutableCharacteristic(type:$0,properties:[.read,.write],value:nil,permissions:[.readable,.writeable])
            }
            publication = .adding
            manager.add(service)
        case .published:
            publication = .advertising
            manager.startAdvertising([CBAdvertisementDataServiceUUIDsKey:[MobileBLEProtocol.serviceID]])
        case .adding,.advertising:break
        }
    }
    func peripheralManagerDidUpdateState(_ peripheral:CBPeripheralManager) {
        guard peripheral===manager else{return}
        if peripheral.state == .poweredOn {publishIfNeeded()}
        else {
            protocolState.resetSessions()
            publication = .idle
        }
    }
    func peripheralManager(_ peripheral:CBPeripheralManager,didAdd service:CBService,error:Error?) {
        guard peripheral===manager,publication == .adding,service.uuid==MobileBLEProtocol.serviceID else{return}
        guard error==nil else{publication = .idle;retryAfter=now+5;return}
        publication = .published
        publishIfNeeded()
    }
    func peripheralManagerDidStartAdvertising(_ peripheral:CBPeripheralManager,error:Error?) {
        guard peripheral===manager,publication == .advertising else{return}
        if error != nil {publication = .published;retryAfter=now+5}
    }
    private func peer(_ request:CBATTRequest)->MobileBLEProtocol.Peer? {
        guard let platform=MobileBLEProtocol.channels.first(where:{$0.value==request.characteristic.uuid})?.key else{return nil}
        return .init(central:request.central.identifier,platform:platform)
    }
    func peripheralManager(_ peripheral:CBPeripheralManager,didReceiveRead request:CBATTRequest) {
        guard peripheral===manager,let peer=peer(request) else{
            peripheral.respond(to:request,withResult:.readNotPermitted);return
        }
        do {
            request.value=try protocolState.read(peer,offset:request.offset,now:now)
            peripheral.respond(to:request,withResult:.success)
        } catch MobileBLEProtocol.Failure.offset {peripheral.respond(to:request,withResult:.invalidOffset)}
        catch {peripheral.respond(to:request,withResult:.insufficientAuthorization)}
    }
    func peripheralManager(_ peripheral:CBPeripheralManager,didReceiveWrite requests:[CBATTRequest]) {
        guard let request=requests.first else{return}
        // Clients fragment at the application layer and await a response per write.
        guard peripheral===manager,requests.count==1,let peer=peer(request),let data=request.value else{
            peripheral.respond(to:request,withResult:.writeNotPermitted);return
        }
        guard request.offset==0 else{peripheral.respond(to:request,withResult:.invalidOffset);return}
        do {
            let frames=try protocolState.write(data,from:peer,now:now)
            peripheral.respond(to:request,withResult:.success)
            for frame in frames {onFrame(peer.platform,frame)}
        } catch MobileBLEProtocol.Failure.malformed {
            peripheral.respond(to:request,withResult:.invalidAttributeValueLength)
        } catch {peripheral.respond(to:request,withResult:.insufficientAuthorization)}
    }
}
