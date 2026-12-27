import Foundation
import Network

final class USBLink {
    enum State {case waiting,connecting,connected,linux,unavailable}
    private let q=DispatchQueue(label:"pad.usb")
    private let status:(State)->Void
    private var listener:NWListener?
    private var connection:NWConnection?
    private var ready=false
    private var pending=0
    init(status:@escaping(State)->Void) {self.status=status}
    func start(){ q.async { [weak self] in self?.begin() } }
    func stop(){ q.async { [self] in close() } }
    private func close(){ ready=false; listener?.cancel();listener=nil;connection?.cancel();connection=nil }
    private func begin() {
        close()
        do {
            let tcp=NWProtocolTCP.Options()
            tcp.noDelay=true
            let p=NWParameters(tls:nil,tcp:tcp)
            p.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:49371)
            let l=try NWListener(using:p)
            listener=l
            l.stateUpdateHandler={ [weak self,weak l] state in
                guard let self, self.listener === l else { return }
                switch state {
                case .ready: self.status(.waiting)
                case .failed: self.status(.unavailable)
                default: break
                }
            }
            l.newConnectionHandler={ [weak self] c in
                guard let self, self.connection == nil else { c.cancel(); return }
                self.bind(c)
            }
            l.start(queue:q)
        } catch { status(.unavailable) }
    }
    private func ended(_ c:NWConnection) {
        guard connection === c else { return }
        connection=nil;ready=false;c.cancel()
        status(.waiting)
    }
    private func bind(_ c:NWConnection) {
        connection=c
        c.stateUpdateHandler={ [weak self,weak c] state in
            guard let self,let c,self.connection === c else { return }
            switch state {
            case .ready:
                self.status(.connecting)
                // Only the local USB forwarder supplies the 0x51 greeting and
                // complete 48-byte record. A socket opening alone grants nothing.
                c.receive(minimumIncompleteLength:49,maximumLength:49){[weak self,weak c] data,_,done,error in
                    guard let self,let c,self.connection === c else{return}
                    guard !done,error==nil,let data,let ack=Wire.pack("enrolled",0,0)
                    else{self.ended(c);return}
                    // A Linux USB session is temporary. It never enrolls wireless credentials.
                    let linux=data == Data([0x52])+Data("QJLX".utf8)+Data(count:44)
                    if !linux {
                        guard data.first==0x51,let record=PadPairRecord(wired:Data(data.dropFirst())),
                              PadTrust.remember(record) else{self.ended(c);return}
                    }
                    c.send(content:ack,completion:.contentProcessed{[weak self,weak c] error in
                        guard let self,let c,self.connection === c else{return}
                        guard error==nil else {self.ended(c);return}
                        self.ready=true;self.status(linux ? .linux:.connected);self.read(c)
                    })
                }
                self.q.asyncAfter(deadline:.now()+5){[weak self,weak c] in
                    guard let self,let c,self.connection===c,!self.ready else{return}
                    self.ended(c)
                }
            case .failed,.cancelled: self.ended(c)
            default: break
            }
        }
        c.start(queue:q)
    }
    private func read(_ c:NWConnection) {
        c.receive(minimumIncompleteLength:9,maximumLength:9){[weak self,weak c] data,_,done,error in
            guard let self,let c,self.connection === c else {return}
            guard let data,data.count==9,error == nil else {self.ended(c);return}
            if done {self.ended(c)} else {self.read(c)}
        }
    }
    func send(_ data:Data) {
        guard data.count==9 else {return}
        q.async { [weak self] in
            guard let self,self.ready,let c=self.connection else {return}
            if self.pending>=64 { self.ended(c);return }
            self.pending+=1
            c.send(content:data,completion:.contentProcessed{[weak self,weak c] error in
                guard let self else {return}
                self.pending-=1
                if let c,error != nil {self.ended(c)}
            })
        }
    }
}

