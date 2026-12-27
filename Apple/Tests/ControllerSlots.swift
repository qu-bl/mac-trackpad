import Foundation
@main struct Tests {
    static func main() throws {
        precondition(!ControllerUSBRegistry.isUSBSerial("Wi-Fi:"+UUID().uuidString))
        precondition(!ControllerUSBRegistry.isUSBSerial(""))
        precondition(ControllerUSBRegistry.isUSBSerial("wired-device"))
        let vendor=0x12d1
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:vendor,serial:"hua",known:["nub":.android]) == .harmony)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:0x18d1,serial:"hua",known:["nub":.android,"hua":.harmony]) == .harmony)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:vendor,serial:"nub",known:["nub":.android]) == .android)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:0x19d2,serial:"nub",known:["hua":.harmony]) == .android)
        let phone=TrustedController(platform:.apple,serial:"ABC-123",name:"iPhone",account:UUID().uuidString)
        let tablet=TrustedController(platform:.apple,serial:"abc-124",name:"iPad",account:UUID().uuidString)
        let huawei=TrustedController(platform:.harmony,serial:"hua",name:"MatePad",account:UUID().uuidString)
        let heartbeat=Wire.pack("heartbeat",0,0)!,ack=Wire.pack("enrolled",0,0)!
        precondition(phone.confirmsUSB(ack) && !phone.confirmsUSB(heartbeat))
        precondition(huawei.confirmsUSB(heartbeat) && !huawei.confirmsUSB(ack))
        for input in [Data(),Wire.pack("move",1,1)!,Wire.pack("heartbeat",1,0)!] {
            precondition(!phone.confirmsUSB(input) && !huawei.confirmsUSB(input))
        }
        var cable=ControllerUSBDevice(platform:.apple,serial:"abc123",name:"iPhone",ready:true,attachment:"USB-7")
        let waiting=ControllerUSBDevice(platform:.apple,serial:"DEF",name:"iPhone",ready:false,attachment:"USB-8")
        precondition(cable.key==phone.id && phone.credential != tablet.credential)
        var gate=USBRemovalGate()
        precondition(gate.allows(cable) && !gate.allows(waiting))
        gate.remove(cable.attachment)
        precondition(!gate.allows(cable))
        let suite="io.bolin.test."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer {defaults.removePersistentDomain(forName:suite)}
        defaults.set(["android":"nub","apple":"ABC-123","harmony":"hua"],forKey:"MacTrustedControllers.v1")
        defaults.set(true,forKey:"controllerAwaitingUSB.harmony")
        var store=ControllerStore.load(defaults)
        precondition(store.records.map{$0.serial}==["nub"])
        precondition(defaults.object(forKey:"MacTrustedControllers.v1")==nil)
        store.records=[phone,tablet,huawei]
        store.records.removeAll{$0.id==phone.id}
        store.blocked=Array(gate.blocked)
        store.save(defaults)
        let reopened=ControllerStore.load(defaults)
        precondition(reopened.records==[tablet,huawei])
        let reopenedGate=USBRemovalGate(reopened.blocked)
        precondition(!reopenedGate.allows(cable))
        cable.attachment="USB-9"
        precondition(reopenedGate.allows(cable))
        print("PASS: matching, USB-only acknowledgement, migration, isolated removal, restart with cable, physical replug")
    }
}
