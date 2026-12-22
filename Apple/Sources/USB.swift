import Foundation
import Network

final class USBLink {
    private let host: Bool
    private let q=DispatchQueue(label:"pad.usb")
    private let status:(String)->Void
    private let receive:(Data)->Void
    private let enrolled:((PadPairRecord)->Void)?
    private let approve:((String,@escaping(Bool)->Void)->Void)?
    private var listener:NWListener?
    private var connection:NWConnection?
    private var ready=false
    private var pending=0
    private let forwardedPort:NWEndpoint.Port
    init(host:Bool,status:@escaping(String)->Void,receive:@escaping(Data)->Void,approve:((String,@escaping(Bool)->Void)->Void)?=nil,forwardedPort:NWEndpoint.Port=49372,enrolled:((PadPairRecord)->Void)?=nil) {
        self.host=host; self.status=status; self.receive=receive; self.approve=approve;self.forwardedPort=forwardedPort; self.enrolled=enrolled
    }
    func start(){ q.async { [weak self] in self?.begin() } }
    func stop(){ q.async { [self] in close() } }
    private func close(){ ready=false; listener?.cancel();listener=nil;connection?.cancel();connection=nil }
    private func begin() {
        close()
        if host {
            let c=NWConnection(host:"127.0.0.1",port:forwardedPort,using:.tcp)
            bind(c)
        } else {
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
                    case .ready: self.status("等待 USB 连线")
                    case .failed: self.status("无法开启 USB 入口")
                    default: break
                    }
                }
                l.newConnectionHandler={ [weak self] c in
                    guard let self, self.connection == nil else { c.cancel(); return }
                    self.bind(c)
                }
                l.start(queue:q)
            } catch { status("无法开启 USB 入口") }
        }
    }
    private func ended(_ c:NWConnection) {
        guard connection === c else { return }
        connection=nil;ready=false;c.cancel()
        status(host ? "USB 已断开（请检查转发与手机连接）":"等待 USB 连线")
    }
    private func bind(_ c:NWConnection) {
        connection=c
        c.stateUpdateHandler={ [weak self,weak c] state in
            guard let self,let c,self.connection === c else { return }
            switch state {
            case .ready:
                if self.host {
                    guard let approve=self.approve else { self.ended(c);return }
                    approve("通过 USB 连线的 iPhone/iPad"){[weak self,weak c] ok in
                        guard let self,let c else {return}
                        self.q.async {
                            guard self.connection === c else {return}
                            guard ok else {self.ended(c);return}
                            c.send(content:Data([0x50]),completion:.contentProcessed{[weak self,weak c] error in
                                guard let self,let c,self.connection === c else {return}
                                guard error == nil else {self.ended(c);return}
                                self.ready=true;self.status("USB 已连接");self.read(c)
                            })
                        }
                    }
                } else {
                    self.status("正在连接")
                    c.receive(minimumIncompleteLength:1,maximumLength:1){[weak self,weak c] data,_,done,error in
                        guard let self,let c,self.connection === c else {return}
                        guard !done,error == nil else{self.ended(c);return}
                        if data == Data([0x50]){
                            self.ready=true;self.status("USB 已连接");self.read(c)
                        } else if data == Data([0x51]){
                            c.receive(minimumIncompleteLength:48,maximumLength:48){[weak self,weak c] data,_,done,error in
                                guard let self,let c,self.connection === c else{return}
                                guard !done,error == nil,let data,let record=PadPairRecord(wired:data) else{self.ended(c);return}
                                self.enrolled?(record)
                                self.ready=true;self.status("USB 已连接");self.read(c)
                            }
                        } else {self.ended(c)}
                    }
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
            if self.host {self.receive(data)}
            if done {self.ended(c)} else {self.read(c)}
        }
    }
    func send(_ data:Data) {
        guard data.count==9 else {return}
        q.async { [weak self] in
            guard let self,!self.host,self.ready,let c=self.connection else {return}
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

