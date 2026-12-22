"""Run Mac receiver and real long-press scheduler with an in-memory event sink."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
src=root/'Sources'
mac=(src/'MacApp.swift').read_text()
logic=mac[mac.index('    @Published fileprivate var keyboardVisible'):mac.index('    @Published fileprivate var controllerConfirmationVisible')]
logic=logic.replace('CGPreflightPostEventAccess()', 'permitted').replace('event.post(tap:.cghidEventTap)','events.append(event)')
logic=logic.replace('NSEvent.keyRepeatInterval','Double(0.025)').replace('NSEvent.keyRepeatDelay','Double(0.10)')
assert '.post(' not in logic
test="""
import AppKit
import Combine
struct TestPointer {var remoteKeyboardMods=0;func finishLookup(){}}
struct TestLog {func notice(_ value:String){}}
@main @MainActor final class Receiver {
    var pointer=TestPointer(),log=TestLog()
    var permitted=true,ready=true,events=[CGEvent]()
    func recv(_ kind:UInt8,_ code:Int,_ flags:Int=0,_ source:HostInputSource = .appleCable){
        acceptKeyboard(kind,Double(code),Double(flags),from:source)
    }
    static func main() async {
        let r=Receiver()
        r.recv(22,1);r.recv(24,51);r.recv(24,51)
        precondition(r.events.count==1)
        try? await Task.sleep(for:.milliseconds(240))
        let repeats=r.events.count-1
        precondition(repeats>0 && r.events.last!.getIntegerValueField(.keyboardEventAutorepeat)==1)
        r.recv(25,51);r.recv(25,51)
        let stopped=r.events.count
        try? await Task.sleep(for:.milliseconds(120))
        precondition(r.events.count==stopped && r.events.last!.type == .keyUp)
        r.recv(24,55);r.recv(24,13)
        precondition(r.events.last!.flags.contains(.maskCommand) && r.repeatTask==nil)
        r.recv(25,13);r.recv(25,55)
        precondition(r.pointer.remoteKeyboardMods==0)
        r.recv(24,56);r.recv(24,0)
        precondition(r.events.last!.flags.contains(.maskShift))
        r.recv(22,1,1)
        precondition(r.heldKeys.ordered.isEmpty && r.repeatTask==nil)
        r.recv(21,49,2)
        precondition(r.events.dropLast().last!.flags.contains(.maskControl) && !r.events.last!.flags.contains(.maskControl))
        r.recv(24,57);r.recv(25,57);r.recv(24,0)
        precondition(r.events.last!.flags.contains(.maskAlphaShift))
        r.recv(25,0);r.recv(24,51)
        r.recv(22,1,0,.appleWireless)
        let switched=r.events.count
        try? await Task.sleep(for:.milliseconds(200))
        precondition(r.heldKeys.ordered.isEmpty && r.repeatTask==nil && r.events.count==switched && !r.remoteCapsLock)
        r.recv(24,51,0,.appleCable)
        precondition(r.events.count==switched)
        r.recv(24,126,0,.appleWireless);r.recv(22,0,0,.appleWireless)
        precondition(r.heldKeys.ordered.isEmpty && r.repeatTask==nil && !r.keyboardVisible)
        precondition(r.litKeyCodes.isEmpty && r.keyLights.isEmpty)
        r.recv(22,1)
        for key in [55,56,8] {r.recv(24,key)}
        precondition(r.litKeyCodes==[55,56,8])
        try? await Task.sleep(for:.milliseconds(135))
        precondition(r.litKeyCodes==[55,56,8])
        r.recv(25,8)
        precondition(r.litKeyCodes==[55,56])
        r.recv(25,55)
        precondition(r.litKeyCodes==[56])
        r.recv(25,56)
        precondition(r.litKeyCodes.isEmpty)
        // Two back-to-back taps must not collapse into a single light.
        r.recv(24,0);r.recv(25,0);r.recv(24,1);r.recv(25,1)
        precondition(r.litKeyCodes==[0,1] && r.heldKeys.ordered.isEmpty)
        r.recv(24,0)
        try? await Task.sleep(for:.milliseconds(140))
        precondition(r.litKeyCodes==[0])
        r.recv(25,0);r.recv(21,49,2)
        precondition(r.litKeyCodes==[PadKey.globe.code])
        r.recv(21,36);r.recv(21,51)
        precondition(r.litKeyCodes==[PadKey.globe.code,36,51])
        r.recv(22,0)
        precondition(r.litKeyCodes.isEmpty && r.keyLights.isEmpty)
        r.recv(22,1)
        r.recv(24,55);r.recv(24,54);r.recv(24,56);r.recv(24,60)
        precondition(r.litKeyCodes==[54,55,56,60])
        r.recv(22,1,1)
        precondition(r.litKeyCodes.isEmpty && r.keyLights.isEmpty)
        r.recv(24,55);r.recv(24,8)
        r.recv(22,1,0,.appleWireless)
        precondition(r.litKeyCodes.isEmpty)
        r.recv(24,8,0,.appleWireless)
        try? await Task.sleep(for:.milliseconds(170))
        precondition(r.litKeyCodes==[8])
        r.recv(25,8,0,.appleWireless)
        precondition(r.litKeyCodes.isEmpty)
        r.recv(22,1,0,.harmonyWireless)
        r.recv(24,55,0,.harmonyWireless)
        r.recv(24,8,0,.harmonyWireless)
        precondition(r.litKeyCodes==[55,8] && r.pointer.remoteKeyboardMods==8)
        r.recv(22,1,1,.harmonyCable)
        precondition(r.heldKeys.ordered.isEmpty && r.pointer.remoteKeyboardMods==0)
        r.recv(24,0,0,.harmonyCable)
        r.resetKeyboard(.harmonyWireless)
        precondition(r.litKeyCodes==[0] && r.keyboardVisible)
        r.resetKeyboard(.harmonyCable)
        precondition(!r.keyboardVisible && r.heldKeys.ordered.isEmpty && r.repeatTask==nil)
        print("PASS: Harmony wireless → USB keyboard focus, stale disconnect, key release")
        print("PASS: simultaneous, independent, same-frame, re-press and reset keyboard masks")
        print("PASS: Mac event sink, long press repeats",repeats,"lift, duplicate edges, shortcut, caps, switch input, idle checkpoint, route change and close")
    }
""" +logic+"}"
with tempfile.TemporaryDirectory() as d:
    p=Path(d)/'Receiver.swift';p.write_text(test)
    subprocess.run(['swiftc','-parse-as-library',str(src/'RemoteKeyboard.swift'),str(src/'InputArbiter.swift'),str(p),'-o',d+'/test'],check=True)
    subprocess.run([d+'/test'],check=True)
