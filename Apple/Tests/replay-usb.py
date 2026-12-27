"""Exercise production Mac USB and remove paths without accessing a real device or keychain."""
from pathlib import Path
import subprocess
import tempfile

sources = Path(__file__).resolve().parents[1] / 'Sources'
mac = (sources / 'MacApp.swift').read_text().split('@main enum MinimalTouchHost')[0]
# Replace only hardware, keychain and persistence boundaries of the temporary test process.
mac = mac.replace('CGPreflightPostEventAccess()', 'false')
mac = mac.replace('ControllerUSBRegistry.currentAttachment(record)', 'slot.attachment')
mac = mac.replace('store.save()', 'store.save(Self.testDefaults)')
mac = mac.replace('PadTrust.forgetMacHostRecord(account:', 'Self.eraseFakeKey(account:')
begin = mac.index('    private func refreshTransports(){')
end = mac.index('    private var clickTraceContacts:', begin)
mac = mac[:begin] + '    private func refreshTransports(){}\n' + mac[end:]
assert 'AndroidWiFiIdentity.load(' not in mac and 'store.save()' not in mac
identity = (sources / 'AndroidWiFiHost.swift').read_text()
begin = identity.index('        let base=try FileManager.default.url(')
end = identity.index('        guard platform', begin)
identity = identity[:begin]+'        let base=URL(fileURLWithPath:CommandLine.arguments[1])\n'+identity[end:]
assert '.applicationSupportDirectory' not in identity

test = r'''
extension MacModel {
    static let suite="io.bolin.test.revoke."+UUID().uuidString
    static let testDefaults=UserDefaults(suiteName:suite)!
    static var keychain=Set<String>()
    static var locked=false
    static func eraseFakeKey(account:String)->Bool {
        guard !locked else{return false}
        keychain.remove(account)
        return true
    }
    func exercise() throws {
        defer {Self.testDefaults.removePersistentDomain(forName:Self.suite)}
        running=true
        let heartbeat=Wire.pack("heartbeat",0,0)!,ack=Wire.pack("enrolled",0,0)!
        var phone=ControllerUSBDevice(platform:.apple,serial:"test-A",name:"A",ready:true,attachment:"1")
        let tablet=ControllerUSBDevice(platform:.apple,serial:"test-B",name:"B",ready:true,attachment:"2")
        applyUSB([phone,tablet])
        let a=slots[phone.key]!,b=slots[tablet.key]!
        Self.keychain=[a.record.account,b.record.account]
        receive(ack,slot:a,source:.appleWireless)
        receive(heartbeat,slot:a,source:.appleCable)
        precondition(remembered.isEmpty && mobileRoutes.isEmpty)
        receive(ack,slot:a,source:.appleCable)
        receive(ack,slot:b,source:.appleCable)
        precondition(remembered.count==2 && owners[.apple]==phone.key)
        forgetController(a.record)
        precondition(remembered==[b.record] && owners.isEmpty && freshness.isEmpty)
        precondition(Self.keychain==[b.record.account] && store.cleanup.isEmpty)
        receive(ack,slot:a,source:.appleCable)
        receive(heartbeat,slot:a,source:.appleWireless)
        applyUSB([phone,tablet])
        precondition(slots[phone.key]==nil && remembered==[b.record])
        let persisted=ControllerStore.load(Self.testDefaults)
        precondition(persisted.records==[b.record] && !USBRemovalGate(persisted.blocked).allows(phone))
        phone.attachment="3"
        applyUSB([phone,tablet])
        let c=slots[phone.key]!
        precondition(c.record.account != a.record.account)
        receive(ack,slot:c,source:.appleCable)
        forgetController(a.record)
        precondition(remembered.count==2)
        Self.locked=true
        forgetController(b.record)
        precondition(remembered==[c.record] && store.cleanup==[b.record.credential])
        precondition(owners[.apple]==phone.key)
        Self.locked=false
        cleanupCredentials()
        precondition(Self.keychain.isEmpty && store.cleanup.isEmpty)
        for platform in [ControllerPlatform.android,.harmony] {
            let mobile=ControllerUSBDevice(platform:platform,serial:"test-"+platform.rawValue,name:"m",ready:true,attachment:platform.rawValue)
            applyUSB([phone,mobile])
            let slot=slots[mobile.key]!
            let folder=try AndroidWiFiIdentity.privateFolder(for:platform,account:slot.record.account)
            for file in ["paired-token","key.pem","certificate.pem"] {
                try Data([1,2,3]).write(to:folder.appendingPathComponent(file))
            }
            receive(heartbeat,slot:slot,source:slot.radio)
            precondition(!slot.trusted)
            receive(heartbeat,slot:slot,source:slot.cable)
            drop(slot,slot.cable)
            receive(heartbeat,slot:slot,source:slot.radio)
            precondition(mobileRoutes[platform]==slot.radio)
            forgetController(slot.record)
            receive(heartbeat,slot:slot,source:slot.radio)
            precondition(mobileRoutes[platform]==nil && remembered==[c.record] && store.cleanup.isEmpty)
            precondition(!FileManager.default.fileExists(atPath:folder.path))
        }
        print("PASS: Mac automatic USB trust, revoke, stale callbacks, new key, isolated cleanup, locked keychain retry, Android/Harmony credential file deletion")
    }
}
@main enum Test {
    @MainActor static func main() throws {try MacModel().exercise()}
}
'''
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    (work/'MacApp.swift').write_text(mac + test)
    (work/'AndroidWiFiHost.swift').write_text(identity)
    compile_files = ['Wire','Wireless','RemoteKeyboard','ControllerUSBRegistry','NativeUSB',
                     'MobileFrames','MobilePairing','InputArbiter','AndroidHostUSB']
    subprocess.run(['swiftc','-j','2','-parse-as-library','-suppress-warnings',
                    *(str(sources/(n+'.swift')) for n in compile_files),
                    work/'MacApp.swift',work/'AndroidWiFiHost.swift','-o',work/'test'],check=True)
    subprocess.run([work/'test',work],check=True,timeout=15)
