import Foundation
import Darwin

// Only the local macOS USB service is contacted. No listening socket or subprocess.
final class PadUSBMux {
    enum Failure:Error {case socket, protocolError, noMatchingDevice, ended}
    private let fd:Int32
    init() throws {
        var address=sockaddr_un()
        address.sun_family=sa_family_t(AF_UNIX)
        address.sun_len=UInt8(MemoryLayout<sockaddr_un>.size)
        let path=Array("/var/run/usbmuxd".utf8)+[UInt8(0)]
        withUnsafeMutableBytes(of:&address.sun_path){$0.copyBytes(from:path)}
        let s=Darwin.socket(AF_UNIX,SOCK_STREAM,0)
        guard s>=0 else{throw Failure.socket}
        var timeout=timeval(tv_sec:3,tv_usec:0),one:Int32=1
        let limit=socklen_t(MemoryLayout<timeval>.size)
        guard setsockopt(s,SOL_SOCKET,SO_NOSIGPIPE,&one,4)==0,
              setsockopt(s,SOL_SOCKET,SO_RCVTIMEO,&timeout,limit)==0,
              setsockopt(s,SOL_SOCKET,SO_SNDTIMEO,&timeout,limit)==0,
              withUnsafePointer(to:&address,{ptr in
                ptr.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.connect(s,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}
              })==0 else{Darwin.close(s);throw Failure.socket}
        fd=s
    }
    deinit {Darwin.close(fd)}
    func interrupt(){Darwin.shutdown(fd,SHUT_RDWR)}
    func send(_ bytes:Data)throws {
        try bytes.withUnsafeBytes { buf in
            var i=0
            while i<buf.count {
                let n=Darwin.send(fd,buf.baseAddress!.advanced(by:i),buf.count-i,0)
                if n<0,errno==EINTR {continue}
                guard n>0 else{throw Failure.ended}
                i+=n
            }
        }
    }
    func receive(_ size:Int)throws -> Data {
        var data=Data(count:size)
        try data.withUnsafeMutableBytes { buf in
            var i=0
            while i<size {
                let n=Darwin.recv(fd,buf.baseAddress!.advanced(by:i),size-i,0)
                if n<0,errno==EINTR {continue}
                guard n>0 else{throw Failure.ended}
                i+=n
            }
        }
        return data
    }
    private func request(_ kind:String,_ params:[String:Any]=[:])throws -> [String:Any] {
        var dict=params
        dict["MessageType"]=kind
        dict["ProgramName"]="TouchMac"
        let payload=try PropertyListSerialization.data(fromPropertyList:dict,format:.xml,options:0)
        let header:[UInt32]=[UInt32(payload.count+16),1,8,1]
        try send(header.map{$0.littleEndian}.withUnsafeBytes{Data($0)}+payload)
        let h=try receive(16)
        let fields=h.withUnsafeBytes { buf in (0..<4).map{UInt32(littleEndian:buf.loadUnaligned(fromByteOffset:$0*4,as:UInt32.self))} }
        guard (17..<524288).contains(fields[0]),fields.dropFirst().elementsEqual([1,8,1]),
              let reply=try PropertyListSerialization.propertyList(from:receive(Int(fields[0])-16),options:[],format:nil) as? [String:Any]
        else{throw Failure.protocolError}
        return reply
    }
    static func parseUSB(_ entries:[[String:Any]]) -> [(id:Int,serial:String)] {
        entries.compactMap { item in
            guard let p=item["Properties"] as? [String:Any],p["ConnectionType"] as? String == "USB",
                  let serial=p["SerialNumber"] as? String,!serial.isEmpty,serial.utf8.count<256,
                  let id=item["DeviceID"] as? Int,id>0 else{return nil}
            return (id,serial)
        }
    }
    static func devices()throws -> [(id:Int,serial:String)] {
        let answer=try PadUSBMux().request("ListDevices")
        guard let items=answer["DeviceList"] as? [[String:Any]] else{throw Failure.protocolError}
        return parseUSB(items)
    }
    static func select(_ devices:[(id:Int,serial:String)],trusted:String)throws -> Int {
        let ids=devices.filter{$0.serial==trusted}
        guard !trusted.isEmpty,ids.count==1 else{throw Failure.noMatchingDevice}
        return ids[0].id
    }
    static func connection(trusted:String)throws -> PadUSBMux {
        let id=try select(devices(),trusted:trusted)
        let stream=try PadUSBMux()
        let result=try stream.request("Connect",["DeviceID":id,"PortNumber":Int(UInt16(49371).bigEndian)])
        guard result["Number"] as? Int == 0 else{throw Failure.noMatchingDevice}
        return stream
    }
}

// The worker owns the socket. Cancellation interrupts reads without closing an fd
// that might meanwhile have been recycled. Callbacks are serialized on main.
private final class PadUSBWorker:@unchecked Sendable {
    private let lock=NSLock()
    private var cancelled=false
    private var stream:PadUSBMux?
    private var running:Bool {lock.withLock{!cancelled}}
    func stop(){lock.withLock{cancelled=true;stream?.interrupt()}}
    func pump(serial:String,enrollment:Data?,emit:@escaping (UInt8,Data)->Void) {
        let hello=enrollment.map{Data([0x51])+$0} ?? Data([0x50])
        while running {
            var connected=false
            do {
                let s=try PadUSBMux.connection(trusted:serial)
                guard lock.withLock({if cancelled{return false};stream=s;return true}) else{return}
                try s.send(hello)
                emit(1,Data());connected=true
                while running {emit(2,try s.receive(9))}
            } catch {
                if connected && running {emit(0,Data())}
            }
            lock.withLock{stream=nil}
            if running {Thread.sleep(forTimeInterval:0.55)}
        }
    }
}

@MainActor final class DirectUSB {
    private var worker:PadUSBWorker?
    func start(_ enrollment:PadPairRecord?,udid:String,_ callback:@escaping (UInt8,Data)->Void)throws {
        guard worker==nil,!udid.isEmpty,enrollment == nil || enrollment?.wired.count==48 else{throw PadUSBMux.Failure.noMatchingDevice}
        let current=PadUSBWorker(),bytes=enrollment?.wired
        worker=current
        let deliver:(UInt8,Data)->Void = { [weak self,weak current] tag,data in
            DispatchQueue.main.async { [weak self,weak current] in
                guard let self,let current,self.worker === current else{return}
                callback(tag,data)
            }
        }
        DispatchQueue.global(qos:.userInitiated).async {current.pump(serial:udid,enrollment:bytes,emit:deliver)}
    }
    func stop(){worker?.stop();worker=nil}
    deinit {worker?.stop()}
}
