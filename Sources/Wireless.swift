import Foundation
import MultipeerConnectivity
import CoreBluetooth

final class WiFiLink: NSObject, MCSessionDelegate, MCNearbyServiceBrowserDelegate, MCNearbyServiceAdvertiserDelegate {
    private let host: Bool
    private let status: (String) -> Void
    private let receive: (Data) -> Void
    private let approve: ((String, @escaping (Bool) -> Void) -> Void)?
    private let peer = MCPeerID(displayName: String(ProcessInfo.processInfo.hostName.prefix(45)))
    private let service = "bolin-pad"
    private var session: MCSession?
    private var browser: MCNearbyServiceBrowser?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var target: MCPeerID?

    init(host: Bool, status: @escaping (String) -> Void, receive: @escaping (Data) -> Void,
         approve: ((String, @escaping (Bool) -> Void) -> Void)? = nil) {
        self.host = host
        self.status = status
        self.receive = receive
        self.approve = approve
        super.init()
    }

    func start() {
        stop()
        let s = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session = s
        s.delegate = self
        if host {
            let a = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: nil, serviceType: service)
            advertiser = a
            a.delegate = self
            a.startAdvertisingPeer()
            status("等待 Wi‑Fi 配对")
        } else {
            let b = MCNearbyServiceBrowser(peer: peer, serviceType: service)
            browser = b
            b.delegate = self
            b.startBrowsingForPeers()
            status("查找 Mac…")
        }
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        advertiser = nil
        browser = nil
        session?.delegate = nil
        session?.disconnect()
        session = nil
        target = nil
    }

    func send(_ data: Data) {
        guard !host, data.count == 9, let s = session, let p = target, s.connectedPeers.contains(p) else { return }
        do { try s.send(data, toPeers: [p], with: .reliable) }
        catch { status("Wi‑Fi 发送失败") }
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async {
            guard browser === self.browser, self.target == nil, let s = self.session else { return }
            self.target = peerID
            self.status("等待 Mac 确认")
            browser.invitePeer(peerID, to: s, withContext: nil, timeout: 20)
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { if browser === self.browser { self.status("Wi‑Fi 查找失败") } }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { if advertiser === self.advertiser { self.status("Wi‑Fi 服务启动失败") } }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID,
                    withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async {
            guard advertiser === self.advertiser, self.target == nil,
                  let s = self.session, let approve = self.approve else { invitationHandler(false, nil); return }
            self.target = peerID
            approve(peerID.displayName) { ok in
                DispatchQueue.main.async {
                    guard self.session === s, self.target == peerID else { invitationHandler(false, nil); return }
                    if !ok { self.target = nil }
                    invitationHandler(ok, ok ? s : nil)
                }
            }
        }
    }

    func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        DispatchQueue.main.async {
            guard session === self.session, peerID == self.target else { return }
            switch state {
            case .connected: self.status("Wi‑Fi 已连接")
            case .connecting: self.status("Wi‑Fi 连接中…")
            case .notConnected:
                self.target = nil
                self.status("Wi‑Fi 已断开")
            @unknown default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard host, data.count == 9 else { return }
        DispatchQueue.main.async {
            guard session === self.session, peerID == self.target, session.connectedPeers.contains(peerID) else { return }
            self.receive(data)
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) { stream.close() }
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) { progress.cancel() }
    func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

final class BLELink: NSObject, CBCentralManagerDelegate, CBPeripheralManagerDelegate, CBPeripheralDelegate {
    private let host: Bool
    private let status: (String) -> Void
    private let receive: (Data) -> Void
    private let approve: ((String, @escaping (Bool) -> Void) -> Void)?
    private let serviceID = CBUUID(string: "3BD938D9-1E43-45C4-AC42-23E71905860E")
    private let channelID = CBUUID(string: "C29E335D-6DB6-45B7-AB48-C6C43F25D887")
    private var central: CBCentralManager?
    private var peripheralManager: CBPeripheralManager?
    private var mac: CBPeripheral?
    private var channel: CBCharacteristic?
    private var localChannel: CBMutableCharacteristic?
    private var ready = false
    private var pending: UUID?
    private var allowed: UUID?
    private var requested = Set<UUID>()
    private var pendingNotify: (CBCentral, UInt8)?

    init(host: Bool, status: @escaping (String) -> Void, receive: @escaping (Data) -> Void,
         approve: ((String, @escaping (Bool) -> Void) -> Void)? = nil) {
        self.host = host
        self.status = status
        self.receive = receive
        self.approve = approve
        super.init()
    }

    func start() {
        stop()
        status("等待蓝牙…")
        if host { peripheralManager = CBPeripheralManager(delegate: self, queue: nil) }
        else { central = CBCentralManager(delegate: self, queue: nil) }
    }

    func stop() {
        central?.stopScan()
        if let p = mac { central?.cancelPeripheralConnection(p) }
        peripheralManager?.stopAdvertising()
        peripheralManager?.removeAllServices()
        central = nil
        peripheralManager = nil
        mac = nil
        channel = nil
        localChannel = nil
        ready = false
        pending = nil
        allowed = nil
        requested.removeAll()
        pendingNotify = nil
    }

    func send(_ data: Data) {
        guard !host, ready, data.count == 9, let p = mac, let c = channel,
              p.state == .connected else { return }
        p.writeValue(data, for: c, type: .withResponse)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        if central.state == .poweredOn {
            central.scanForPeripherals(withServices: [serviceID], options: nil)
            status("通过蓝牙查找 Mac…")
        } else { status("蓝牙尚不可用") }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard central === self.central, mac == nil else { return }
        mac = peripheral
        central.stopScan()
        central.connect(peripheral)
        status("蓝牙连接中…")
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard central === self.central, peripheral === mac else { return }
        peripheral.delegate = self
        peripheral.discoverServices([serviceID])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        resetPeer(central, peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        resetPeer(central, peripheral)
    }

    private func resetPeer(_ c: CBCentralManager, _ p: CBPeripheral) {
        guard c === central, p === mac else { return }
        mac = nil
        channel = nil
        ready = false
        status("蓝牙已断开，重新选择模式可连接")
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === mac else { return }
        guard error == nil, let s = peripheral.services?.first(where: { $0.uuid == serviceID }) else {
            status("未找到触控板蓝牙服务"); return
        }
        peripheral.discoverCharacteristics([channelID], for: s)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === mac else { return }
        guard error == nil, let c = service.characteristics?.first(where: { $0.uuid == channelID }) else {
            status("未找到蓝牙数据通道"); return
        }
        channel = c
        peripheral.setNotifyValue(true, for: c)
        status("等待 Mac 确认")
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if peripheral === mac, error != nil { status("蓝牙安全配对未完成") }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === mac, characteristic.uuid == channelID, error == nil,
              let d = characteristic.value, d.count == 1 else { return }
        ready = d.first == 1
        status(ready ? "蓝牙已连接" : "Mac 未批准蓝牙控制")
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard peripheral === peripheralManager else { return }
        guard peripheral.state == .poweredOn else {
            allowed = nil; pending = nil; requested.removeAll(); pendingNotify = nil
            status("蓝牙尚不可用")
            return
        }
        let c = CBMutableCharacteristic(type: channelID, properties: [.write, .notifyEncryptionRequired],
                                        value: nil, permissions: [.writeEncryptionRequired])
        let s = CBMutableService(type: serviceID, primary: true)
        s.characteristics = [c]
        localChannel = c
        peripheral.add(s)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard peripheral === peripheralManager else { return }
        if error != nil { status("无法发布蓝牙服务"); return }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceID],
                                     CBAdvertisementDataLocalNameKey: "Touchpad Mac"])
    }

    func peripheralManagerDidStartAdvertising(_ peripheral: CBPeripheralManager, error: Error?) {
        guard peripheral === peripheralManager else { return }
        status(error == nil ? "等待蓝牙配对" : "无法广播蓝牙服务")
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        guard peripheral === peripheralManager, characteristic.uuid == channelID else { return }
        let id = central.identifier
        guard allowed == nil, pending == nil, !requested.contains(id), requested.count < 10, let approve else {
            notify(central, answer: 0); return
        }
        requested.insert(id)
        pending = id
        approve("附近蓝牙设备 · " + id.uuidString.suffix(6)) { ok in
            DispatchQueue.main.async {
                guard peripheral === self.peripheralManager, self.pending == id else { return }
                self.pending = nil
                if ok { self.allowed = id; self.status("蓝牙已连接") }
                self.notify(central, answer: ok ? 1 : 0)
            }
        }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        guard peripheral === peripheralManager, characteristic.uuid == channelID else { return }
        if pending == central.identifier { pending = nil }
        if allowed == central.identifier { allowed = nil; status("蓝牙已断开") }
        if pendingNotify?.0.identifier == central.identifier { pendingNotify = nil }
    }

    private func notify(_ central: CBCentral, answer: UInt8) {
        guard let p = peripheralManager, let c = localChannel else { return }
        if !p.updateValue(Data([answer]), for: c, onSubscribedCentrals: [central]) {
            pendingNotify = (central, answer)
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard peripheral === peripheralManager, let (c, a) = pendingNotify else { return }
        pendingNotify = nil
        notify(c, answer: a)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard peripheral === peripheralManager, let first = requests.first else { return }
        guard requests.count == 1, first.characteristic.uuid == channelID, first.offset == 0,
              first.central.identifier == allowed, let value = first.value, value.count == 9 else {
            peripheral.respond(to: first, withResult: .writeNotPermitted)
            return
        }
        peripheral.respond(to: first, withResult: .success)
        receive(value)
    }
}

// Lightweight Wi-Fi transport. An encrypted MCSession is not an identity grant;
// PadSecure above it must authenticate proof from the USB-enrolled device.
final class PadWiFiChannel:NSObject,MCSessionDelegate,MCNearbyServiceBrowserDelegate,MCNearbyServiceAdvertiserDelegate {
    private let host:Bool
    private let onOpen:(String)->Void
    private let onData:(String,Data)->Void
    private let onClose:(String)->Void
    private let service="bolin-pad2"
    private let identity=MCPeerID(displayName:UUID().uuidString)
    private var session:MCSession?
    private var advertiser:MCNearbyServiceAdvertiser?
    private var browser:MCNearbyServiceBrowser?
    private var peers:[String:MCPeerID]=[:]
    private var candidate=[MCPeerID:String]()
    init(host:Bool,onOpen:@escaping(String)->Void,onData:@escaping(String,Data)->Void,onClose:@escaping(String)->Void) {
        self.host=host;self.onOpen=onOpen;self.onData=onData;self.onClose=onClose
    }
    func start(){
        guard session==nil else{return}
        let s=MCSession(peer:identity,securityIdentity:nil,encryptionPreference:.required)
        s.delegate=self;session=s
        if host {
            let h=MCNearbyServiceAdvertiser(peer:identity,discoveryInfo:nil,serviceType:service)
            advertiser=h;h.delegate=self;h.startAdvertisingPeer()
        } else {
            let b=MCNearbyServiceBrowser(peer:identity,serviceType:service)
            browser=b;b.delegate=self;b.startBrowsingForPeers()
        }
    }
    func stop(){
        let previous=Array(peers.keys)
        advertiser?.stopAdvertisingPeer();browser?.stopBrowsingForPeers();advertiser=nil;browser=nil
        session?.delegate=nil;session?.disconnect();session=nil;peers.removeAll();candidate.removeAll()
        for key in previous {onClose(key)}
    }
    func send(_ d:Data,to peer:String){
        guard d.count<=128,!d.isEmpty,let p=peers[peer],let s=session,s.connectedPeers.contains(p) else{return}
        do {try s.send(d,toPeers:[p],with:.reliable)}
        catch {drop(peer)}
    }
    func drop(_ peer:String){
        // MCSession has no per-peer disconnect. Remove it from the application's
        // routing table and continue evaluating other peers on this session.
        if peers.removeValue(forKey:peer) != nil {onClose(peer)}
    }
    func browser(_ browser:MCNearbyServiceBrowser,foundPeer p:MCPeerID,withDiscoveryInfo info:[String:String]?){
        DispatchQueue.main.async { [weak self] in
            guard let self,self.browser===browser,let s=self.session,self.candidate[p]==nil,self.candidate.count<12 else{return}
            let key=UUID().uuidString; self.candidate[p]=key
            browser.invitePeer(p,to:s,withContext:nil,timeout:5)
        }
    }
    func browser(_ b:MCNearbyServiceBrowser,lostPeer p:MCPeerID){
        DispatchQueue.main.async { [weak self] in
            guard let self,self.browser===b,let k=self.candidate[p],self.peers[k]==nil else{return}
            self.candidate.removeValue(forKey:p)
        }
    }
    func advertiser(_ a:MCNearbyServiceAdvertiser,didReceiveInvitationFromPeer p:MCPeerID,withContext c:Data?,invitationHandler h:@escaping(Bool,MCSession?)->Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self,self.advertiser===a,let s=self.session,self.candidate[p]==nil,self.candidate.count<12 else{h(false,nil);return}
            self.candidate[p]=UUID().uuidString;h(true,s)
        }
    }
    func session(_ s:MCSession,peer p:MCPeerID,didChange state:MCSessionState){
        DispatchQueue.main.async{[weak self] in
            guard let self,self.session===s,let key=self.candidate[p] else{return}
            if state == .connected { self.peers[key]=p;self.onOpen(key) }
            else if state == .notConnected {self.drop(key);self.candidate.removeValue(forKey:p)}
        }
    }
    func session(_ s:MCSession,didReceive d:Data,fromPeer p:MCPeerID){
        guard !d.isEmpty,d.count<=128 else{return}
        DispatchQueue.main.async{[weak self] in
            guard let self,self.session===s,let key=self.candidate[p],self.peers[key] != nil else{return}
            self.onData(key,d)
        }
    }
    func session(_ s:MCSession,didReceive stream:InputStream,withName:String,fromPeer:MCPeerID){stream.close()}
    func session(_ s:MCSession,didStartReceivingResourceWithName:String,fromPeer:MCPeerID,with p:Progress){p.cancel()}
    func session(_ s:MCSession,didFinishReceivingResourceWithName:String,fromPeer:MCPeerID,at:URL?,withError:Error?){}
}

@MainActor final class PadWireless {
    private struct Candidate {
        var secure:PadSecure?
        var stage:Int=0
        var token=UUID()
    }
    private let host:Bool
    private let onState:(String?)->Void
    private let onFrame:(Data)->Void
    private var wifi:PadWiFiChannel?
    private var ble:PadBLEChannel?
    private var candidates=[String:Candidate]()
    private var active:String?
    private var latest=Date.distantPast
    private var timer:Timer?
    private var running=false
    private var idleTicks=0
    private var cycle=UUID()
    init(host:Bool,onState:@escaping(String?)->Void,onFrame:@escaping(Data)->Void){
        self.host=host;self.onState=onState;self.onFrame=onFrame
    }
    func start(){
        guard !running else{return};running=true;idleTicks=0
        let version=UUID();cycle=version
        let w=PadWiFiChannel(host:host,onOpen:{[weak self] p in self?.opened("wifi/"+p,version)},
            onData:{[weak self] p,d in self?.incoming("wifi/"+p,d,version)},
            onClose:{[weak self] p in self?.closed("wifi/"+p,version)})
        let b=PadBLEChannel(host:host,onOpen:{[weak self] p in self?.opened("ble/"+p,version)},
            onData:{[weak self] p,d in self?.incoming("ble/"+p,d,version)},
            onClose:{[weak self] p in self?.closed("ble/"+p,version)})
        wifi=w;ble=b;w.start();b.start()
        timer=Timer.scheduledTimer(withTimeInterval:1.0,repeats:true){[weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,self.cycle==version,self.running else{return}
                if let key=self.active {
                    self.idleTicks=0
                    if Date().timeIntervalSince(self.latest)>4.0 {self.reject(key)}
                    else if self.host,let heartbeat=Wire.pack("heartbeat",0,0) {self.sendFrame(heartbeat)}
                } else {
                    self.idleTicks+=1
                    if self.idleTicks>=12 {self.stop();self.start()}
                }
            }
        }
    }
    func stop(){
        cycle=UUID(); running=false; timer?.invalidate();timer=nil
        active=nil;candidates.removeAll()
        wifi?.stop();ble?.stop();wifi=nil;ble=nil
    }
    func sendFrame(_ frame:Data){
        guard let k=active,let s=candidates[k]?.secure,let packet=s.seal(frame) else{return}
        send(k,packet)
    }
    private func tag(_ key:String)->String{String(key.prefix(while:{$0 != "/"}))}
    private func address(_ key:String)->String{String(key.drop(while:{$0 != "/"}).dropFirst())}
    private func send(_ key:String,_ d:Data){
        if tag(key)=="wifi"{wifi?.send(d,to:address(key))}else{ble?.send(d,to:address(key))}
    }
    private func reject(_ key:String){
        let current=cycle;closed(key,current)
        if tag(key)=="wifi"{wifi?.drop(address(key))}else{ble?.drop(address(key))}
    }
    private func opened(_ key:String,_ c:UUID){
        guard running,cycle==c,active==nil,candidates.count<8 else {
            // A second transport must never displace a working one.
            if active != key && cycle==c {reject(key)}
            return
        }
        candidates[key]=Candidate()
        let token=candidates[key]!.token
        if !host {send(key,Data([0xB1]))}
        DispatchQueue.main.asyncAfter(deadline:.now()+4){[weak self] in
            guard let self,self.running,self.cycle==c,self.candidates[key]?.token==token,self.active != key else{return}
            self.reject(key)
        }
    }
    private func activate(_ key:String){
        guard active==nil || active==key else{reject(key);return}
        if active==key{return}
        active=key;latest=Date()
        for other in Array(candidates.keys) where other != key {reject(other)}
        onState(tag(key)=="wifi" ? "Wi‑Fi":"蓝牙")
    }
    private func incoming(_ key:String,_ d:Data,_ c:UUID){
        guard running,cycle==c,var state=candidates[key],active==nil || active==key else{return}
        if state.stage==2,let s=state.secure {
            guard let frame=s.open(d),Wire.unpack(frame) != nil else{return}
            latest=Date()
            if host {onFrame(frame)}
            return
        }
        if host && state.stage==3,let s=state.secure {
            guard let frame=s.open(d),Wire.unpack(frame) != nil else {reject(key);return}
            state.stage=2;candidates[key]=state;activate(key);onFrame(frame);return
        }
        if host {
            if state.stage==0 {
                guard d==Data([0xB1]),let record=PadTrust.host() else{reject(key);return}
                let s=PadSecure(host:true,record:record,binding:tag(key))
                guard let challenge=s.challenge() else{reject(key);return}
                state.secure=s;state.stage=1;candidates[key]=state
                send(key,challenge)
                return
            }
            guard state.stage==1,let s=state.secure,let result=s.acceptAnswer(d) else{reject(key);return}
            state.stage=3;candidates[key]=state
            send(key,result)
        } else if state.stage==0 {
            guard let id=PadSecure.recordID(d),let record=PadTrust.find(id) else{reject(key);return}
            let s=PadSecure(host:false,record:record,binding:tag(key))
            guard let answer=s.answer(d) else{reject(key);return}
            state.secure=s;state.stage=1;candidates[key]=state;send(key,answer)
        } else {
            guard state.stage==1,let s=state.secure,s.acceptConfirmation(d) else{reject(key);return}
            state.stage=2;candidates[key]=state
            activate(key)
            if let heartbeat=Wire.pack("heartbeat",0,0){sendFrame(heartbeat)}
        }
    }
    private func closed(_ key:String,_ c:UUID){
        guard running,cycle==c else{return}
        candidates.removeValue(forKey:key)
        if active==key {active=nil;onState(nil)}
    }
}

import Foundation
import CoreBluetooth

// GATT-only transport. Every caller-supplied message must be authenticated by the
// upper layer; UUIDs, UUID strings, device names and connection state are not identities.
final class PadBLEChannel: NSObject, CBCentralManagerDelegate, CBPeripheralManagerDelegate, CBPeripheralDelegate {
    private let host: Bool
    private let onOpen: (String) -> Void
    private let onData: (String, Data) -> Void
    private let onClose: (String) -> Void
    private let serviceID = CBUUID(string: "8163C3D1-158B-455D-85AF-F0B0305E37EE")
    private let channelID = CBUUID(string: "39FF7D74-2096-4543-BF6C-E0BF4A039A2A")
    private let maxPayload = 180
    private let maxPeers = 4
    private var central: CBCentralManager?
    private var peripheral: CBPeripheralManager?
    private var publishedCharacteristic: CBMutableCharacteristic?
    private var centrals: [String: CBCentral] = [:]
    private var candidates: [String: CBPeripheral] = [:]
    private var characteristics: [String: CBCharacteristic] = [:]
    private var open = Set<String>()
    private var blocked = Set<String>()
    private var retryAt: [String: Date] = [:]
    private var incoming: [String: Data] = [:]
    private var outgoing: [String: [Data]] = [:]
    private var pumping = false

    init(host: Bool, onOpen: @escaping (String) -> Void,
         onData: @escaping (String, Data) -> Void, onClose: @escaping (String) -> Void) {
        self.host = host
        self.onOpen = onOpen
        self.onData = onData
        self.onClose = onClose
        super.init()
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        stop()
        if host { peripheral = CBPeripheralManager(delegate: self, queue: .main) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        let previous = open
        let oldCentral = central
        let oldPeripheral = peripheral
        central = nil
        peripheral = nil
        oldCentral?.stopScan()
        for p in candidates.values { oldCentral?.cancelPeripheralConnection(p) }
        oldPeripheral?.stopAdvertising()
        oldPeripheral?.removeAllServices()
        open.removeAll()
        blocked.removeAll()
        retryAt.removeAll()
        incoming.removeAll()
        outgoing.removeAll()
        centrals.removeAll()
        candidates.removeAll()
        characteristics.removeAll()
        publishedCharacteristic = nil
        for id in previous { onClose(id) }
    }

    func send(_ message: Data, to peer: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard open.contains(peer), !message.isEmpty, message.count <= maxPayload else { return }
        let mtu: Int
        if host { mtu = centrals[peer]?.maximumUpdateValueLength ?? 0 }
        else { mtu = candidates[peer]?.maximumWriteValueLength(for: .withoutResponse) ?? 0 }
        guard mtu >= 2 else { drop(peer); return }
        let step = min(mtu - 1, maxPayload)
        var fragments = outgoing[peer] ?? []
        let count = (message.count + step - 1) / step
        guard fragments.count + count <= 64 else { drop(peer); return }
        for position in stride(from: 0, to: message.count, by: step) {
            let end = min(position + step, message.count)
            let flags: UInt8 = (position == 0 ? 1 : 0) | (end == message.count ? 2 : 0)
            var fragment = Data([flags])
            fragment.append(message.dropFirst(position).prefix(end - position))
            fragments.append(fragment)
        }
        outgoing[peer] = fragments
        pump()
    }

    func drop(_ peer: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        close(peer)
        if host {
            // CoreBluetooth does not expose a peripheral-side disconnect operation.
            // Keep this subscriber blocked until it actually unsubscribes.
            if centrals[peer] != nil { blocked.insert(peer) }
        } else if let p = candidates.removeValue(forKey: peer) {
            characteristics[peer] = nil
            let now = Date()
            retryAt = retryAt.filter { $0.value > now }
            if retryAt.count >= 32 { retryAt.removeAll(keepingCapacity: true) }
            retryAt[peer] = now.addingTimeInterval(2)
            central?.cancelPeripheralConnection(p)
        }
    }

    private func close(_ peer: String) {
        incoming.removeValue(forKey: peer)
        outgoing.removeValue(forKey: peer)
        if open.remove(peer) != nil { onClose(peer) }
    }

    private func process(_ fragment: Data, from peer: String) {
        guard open.contains(peer), !blocked.contains(peer) else { return }
        guard fragment.count >= 2, fragment.count <= maxPayload + 1,
              let flags = fragment.first, flags & 252 == 0 else { drop(peer); return }
        let first = flags & 1 != 0
        let last = flags & 2 != 0
        guard first == (incoming[peer] == nil) else { drop(peer); return }
        var message = incoming[peer] ?? Data()
        guard message.count + fragment.count - 1 <= maxPayload else { drop(peer); return }
        message.append(fragment.dropFirst())
        if last {
            incoming.removeValue(forKey: peer)
            onData(peer, message)
        } else { incoming[peer] = message }
    }

    private func pump() {
        guard !pumping else { return }
        pumping = true
        defer { pumping = false }
        for id in Array(outgoing.keys) {
            while open.contains(id), let fragment = outgoing[id]?.first {
                if host {
                    guard let manager = peripheral, let characteristic = publishedCharacteristic,
                          let destination = centrals[id] else { close(id); break }
                    // This queue is controller-wide: retry when it signals readiness.
                    guard manager.updateValue(fragment, for: characteristic,
                                              onSubscribedCentrals: [destination]) else { return }
                } else {
                    guard let p = candidates[id], let c = characteristics[id] else { close(id); break }
                    guard p.canSendWriteWithoutResponse else { break }
                    p.writeValue(fragment, for: c, type: .withoutResponse)
                }
                if outgoing[id]?.isEmpty == false { outgoing[id]?.removeFirst() }
            }
            if outgoing[id]?.isEmpty == true { outgoing[id] = nil }
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard self.central === central else { return }
        if central.state == .poweredOn {
            central.scanForPeripherals(withServices: [serviceID],
                                       options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else {
            candidates.removeAll()
            characteristics.removeAll()
            for id in Array(open) { close(id) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let id = device.identifier.uuidString
        guard self.central === central, candidates.count < maxPeers, candidates[id] == nil,
              (retryAt[id] ?? .distantPast) <= Date() else { return }
        retryAt[id] = nil
        candidates[id] = device
        central.connect(device)
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self, weak central, weak device] in
            guard let self, let central, let device, self.central === central,
                  self.candidates[id] === device, !self.open.contains(id) else { return }
            self.drop(id)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect device: CBPeripheral) {
        guard self.central === central, candidates[device.identifier.uuidString] === device else { return }
        device.delegate = self
        device.discoverServices([serviceID])
    }

    private func ended(_ manager: CBCentralManager, _ device: CBPeripheral) {
        let id = device.identifier.uuidString
        guard central === manager, candidates[id] === device else { return }
        drop(id)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect device: CBPeripheral, error: Error?) {
        ended(central, device)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: Error?) {
        ended(central, device)
    }

    func peripheral(_ device: CBPeripheral, didDiscoverServices error: Error?) {
        let id = device.identifier.uuidString
        guard candidates[id] === device else { return }
        guard error == nil, let service = device.services?.first(where: { $0.uuid == serviceID }) else {
            drop(id); return
        }
        device.discoverCharacteristics([channelID], for: service)
    }

    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let id = device.identifier.uuidString
        guard candidates[id] === device else { return }
        guard error == nil, let c = service.characteristics?.first(where: { $0.uuid == channelID }),
              c.properties.contains([.notify, .writeWithoutResponse]) else { drop(id); return }
        characteristics[id] = c
        device.setNotifyValue(true, for: c)
    }

    func peripheral(_ device: CBPeripheral, didUpdateNotificationStateFor channel: CBCharacteristic, error: Error?) {
        let id = device.identifier.uuidString
        guard candidates[id] === device, characteristics[id] === channel else { return }
        guard error == nil, channel.isNotifying else { drop(id); return }
        if open.insert(id).inserted { onOpen(id) }
    }

    func peripheral(_ device: CBPeripheral, didUpdateValueFor channel: CBCharacteristic, error: Error?) {
        let id = device.identifier.uuidString
        guard candidates[id] === device, characteristics[id] === channel else { return }
        guard error == nil, let fragment = channel.value else { drop(id); return }
        process(fragment, from: id)
    }

    func peripheralIsReady(toSendWriteWithoutResponse device: CBPeripheral) {
        guard candidates[device.identifier.uuidString] === device else { return }
        pump()
    }

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        guard self.peripheral === peripheral else { return }
        guard peripheral.state == .poweredOn else {
            centrals.removeAll()
            blocked.removeAll()
            publishedCharacteristic = nil
            for id in Array(open) { close(id) }
            return
        }
        let characteristic = CBMutableCharacteristic(type: channelID, properties: [.notify, .writeWithoutResponse],
                                                        value: nil, permissions: [.writeable])
        let service = CBMutableService(type: serviceID, primary: true)
        service.characteristics = [characteristic]
        publishedCharacteristic = characteristic
        peripheral.add(service)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard self.peripheral === peripheral, error == nil, service.uuid == serviceID else { return }
        peripheral.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [serviceID]])
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didSubscribeTo characteristic: CBCharacteristic) {
        let id = central.identifier.uuidString
        guard self.peripheral === peripheral, characteristic.uuid == channelID,
              centrals[id] != nil || centrals.count < maxPeers, !blocked.contains(id) else { return }
        centrals[id] = central
        if open.insert(id).inserted { onOpen(id) }
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom characteristic: CBCharacteristic) {
        let id = central.identifier.uuidString
        guard self.peripheral === peripheral, characteristic.uuid == channelID else { return }
        centrals[id] = nil
        blocked.remove(id)
        close(id)
    }

    func peripheralManager(_ peripheral: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard self.peripheral === peripheral else { return }
        // Characteristic does not permit writes with response.
        for request in requests {
            let id = request.central.identifier.uuidString
            guard request.characteristic.uuid == channelID, open.contains(id) else { continue }
            guard request.offset == 0, let data = request.value else { drop(id); continue }
            process(data, from: id)
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers peripheral: CBPeripheralManager) {
        guard self.peripheral === peripheral else { return }
        pump()
    }
}
import Foundation
import Security
import CryptoKit

private func padRandom(_ count: Int) -> Data? {
    var bytes = Data(count: count)
    let status = bytes.withUnsafeMutableBytes { raw -> OSStatus in
        guard let ptr = raw.baseAddress else { return errSecParam }
        return SecRandomCopyBytes(kSecRandomDefault, count, ptr)
    }
    return status == errSecSuccess ? bytes : nil
}

struct PadPairRecord: Codable {
    let id: Data
    let key: Data
    var wired: Data

    // Secret bootstrap: use only with explicit user approval over a trusted USB path.
    init?(wired: Data) {
        guard wired.count == 48 else { return nil }
        self.wired = wired
        self.id = Data(wired.prefix(16))
        self.key = Data(wired.suffix(32))
    }

    fileprivate var valid: Bool {
        id.count == 16 && key.count == 32 && wired == id + key
    }
}

enum PadTrust {
    private static let lock = NSLock()
    private static let service = "site.bolin.minipadtouch.pairing.v1"
    private static let maxHosts = 16

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service,
         kSecAttrAccount: account, kSecAttrSynchronizable: false]
    }

    private static func read(_ account: String) -> (OSStatus, Data?) {
        var q = query(account)
        q[kSecMatchLimit] = kSecMatchLimitOne
        q[kSecReturnData] = true
        var result: CFTypeRef?
        let code = SecItemCopyMatching(q as CFDictionary, &result)
        return (code, result as? Data)
    }

    private static func write(_ account: String, value: Data, replace: Bool) -> Bool {
        let q = query(account)
        if replace {
            return SecItemUpdate(q as CFDictionary,
                                 [kSecValueData: value] as CFDictionary) == errSecSuccess
        }
        var item = q
        item[kSecValueData] = value
        #if os(iOS)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func host() -> PadPairRecord? {
        lock.lock()
        defer { lock.unlock() }
        let account = "host"
        let (status, bytes) = read(account)
        if status == errSecSuccess {
            guard let bytes else { return nil }
            return PadPairRecord(wired: bytes)
        }
        guard status == errSecItemNotFound, let bytes = padRandom(48),
              write(account, value: bytes, replace: false) else { return nil }
        return PadPairRecord(wired: bytes)
    }

    static func remember(_ rec: PadPairRecord) -> Bool {
        guard rec.valid else { return false }
        lock.lock()
        defer { lock.unlock() }
        let account = "trusted-hosts"
        let (status, stored) = read(account)
        guard status == errSecSuccess || status == errSecItemNotFound else { return false }
        var records = [Data]()
        if status == errSecSuccess {
            guard let stored, let decoded = try? PropertyListDecoder().decode([Data].self, from: stored),
                  decoded.count <= maxHosts, decoded.allSatisfy({ $0.count == 48 }) else { return false }
            records = decoded
        }
        if let known = records.first(where: { Data($0.prefix(16)) == rec.id }) {
            return known == rec.wired   // Don't overwrite an existing identity.
        }
        guard records.count < maxHosts else { return false }
        records.append(rec.wired)
        guard let bytes = try? PropertyListEncoder().encode(records) else { return false }
        return write(account, value: bytes, replace: status == errSecSuccess)
    }

    static func find(_ id: Data) -> PadPairRecord? {
        guard id.count == 16 else { return nil }
        lock.lock()
        defer { lock.unlock() }
        let (status, stored) = read("trusted-hosts")
        guard status == errSecSuccess, let stored,
              let records = try? PropertyListDecoder().decode([Data].self, from: stored),
              records.count <= maxHosts,
              let blob = records.first(where: { $0.count == 48 && Data($0.prefix(16)) == id })
        else { return nil }
        return PadPairRecord(wired: blob)
    }
}

// Allocate one session per connection; discard it on disconnect. Safe for use by
// concurrent transport callbacks. First successful packet counter is replay floor.
final class PadSecure {
    private enum State {
        case initial, hostOffered(Data), phoneResponded(Data), ready, failed
    }

    private let host: Bool
    private let record: PadPairRecord
    private let context: Data
    private let valid: Bool
    private let lock = NSLock()
    private var state: State = .initial
    private var txKey: SymmetricKey?
    private var rxKey: SymmetricKey?
    private var sequence: UInt64 = 0
    private var lastIncoming: UInt64?

    init(host: Bool, record: PadPairRecord, binding: String) {
        self.host = host
        self.record = record
        self.context = Data("minipadtouch/v1/\(binding)/".utf8)
        self.valid = record.valid && ["wifi", "ble", "usb"].contains(binding)
    }

    private var sharedKey: SymmetricKey { SymmetricKey(data: record.key) }

    private func tag(_ message: Data, domain: UInt8) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: context + Data([domain]) + message, using: sharedKey))
    }

    private func verify(_ mac: Data, _ message: Data, domain: UInt8) -> Bool {
        HMAC<SHA256>.isValidAuthenticationCode(mac, authenticating: context + Data([domain]) + message, using: sharedKey)
    }

    func challenge() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard valid, host, case .initial = state, let nonce = padRandom(32) else { return nil }
        let offer = Data([1]) + record.id + nonce
        state = .hostOffered(offer)
        return offer + tag(offer, domain: 1)
    }

    static func recordID(_ challenge: Data) -> Data? {
        guard challenge.count == 81, challenge.first == 1 else { return nil }
        return Data(challenge.dropFirst().prefix(16))
    }

    func answer(_ challenge: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard valid, !host, case .initial = state else { return nil }
        state = .failed
        let offer = Data(challenge.prefix(49))
        guard Self.recordID(challenge) == record.id,
              verify(Data(challenge.suffix(32)), offer, domain: 1),
              let nonce = padRandom(32) else { return nil }
        let response = Data([2]) + nonce
        let transcript = offer + response
        state = .phoneResponded(transcript)
        return response + tag(transcript, domain: 2)
    }

    func acceptAnswer(_ answer: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard valid, host, case .hostOffered(let offer) = state else { return nil }
        state = .failed     // The offer is single-use, including rejected replies.
        guard answer.count == 65, answer.first == 2 else { return nil }
        let transcript = offer + Data(answer.prefix(33))
        guard verify(Data(answer.suffix(32)), transcript, domain: 2) else { return nil }
        start(transcript)
        return Data([3]) + tag(transcript, domain: 3)
    }

    func acceptConfirmation(_ confirmation: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard valid, !host, case .phoneResponded(let transcript) = state else { return false }
        state = .failed
        guard confirmation.count == 33, confirmation.first == 3,
              verify(Data(confirmation.suffix(32)), transcript, domain: 3) else { return false }
        start(transcript)
        return true
    }

    private func start(_ transcript: Data) {
        let salt = Data(SHA256.hash(data: transcript))
        let hostKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: sharedKey, salt: salt,
                                            info: context + Data("host->phone".utf8), outputByteCount: 32)
        let clientKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: sharedKey, salt: salt,
                                              info: context + Data("phone->host".utf8), outputByteCount: 32)
        txKey = host ? hostKey : clientKey
        rxKey = host ? clientKey : hostKey
        state = .ready
    }

    private func counterBytes(_ value: UInt64) -> Data {
        var big = value.bigEndian
        return withUnsafeBytes(of: &big) { Data($0) }
    }

    private func nonce(_ counter: Data) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(repeating: 0, count: 4) + counter)
    }

    func seal(_ frame: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard frame.count == 9, case .ready = state, let txKey, sequence < UInt64.max else { return nil }
        sequence += 1
        let counter = counterBytes(sequence)
        let header = Data([4]) + counter
        guard let n = try? nonce(counter),
              let box = try? ChaChaPoly.seal(frame, using: txKey, nonce: n, authenticating: context + header)
        else { return nil }
        return header + box.ciphertext + box.tag
    }

    func open(_ packet: Data) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard packet.count == 34, packet.first == 4, case .ready = state, let rxKey else { return nil }
        let counter = Data(packet.dropFirst().prefix(8))
        let incoming = counter.reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
        guard incoming > (lastIncoming ?? 0), let n = try? nonce(counter),
              let box = try? ChaChaPoly.SealedBox(nonce: n, ciphertext: Data(packet.dropFirst(9).prefix(9)),
                                                  tag: Data(packet.suffix(16))),
              let frame = try? ChaChaPoly.open(box, using: rxKey, authenticating: context + Data(packet.prefix(9)))
        else { return nil }
        lastIncoming = incoming
        return frame
    }
}
