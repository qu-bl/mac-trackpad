import AppKit
import CoreImage
import SwiftUI

@MainActor final class PairingSheet:NSObject,NSWindowDelegate {
    private var window:NSWindow?
    private var cancelled:(()->Void)?
    func present(platform:ControllerPlatform,pin:Data,ticket:Data,cancel:@escaping()->Void)throws {
        guard pin.count==32,ticket.count==32,let filter=CIFilter(name:"CIQRCodeGenerator") else {
            throw CocoaError(.fileWriteUnknown)
        }
        let hex:(Data)->String={$0.map{String(format:"%02x",$0)}.joined()}
        let code="BP1:"+hex(pin)+":"+hex(ticket)
        filter.setValue(Data(code.utf8),forKey:"inputMessage")
        filter.setValue("M",forKey:"inputCorrectionLevel")
        guard let source=filter.outputImage?.transformed(by:.init(scaleX:8,y:8)),
              let pixels=CIContext().createCGImage(source,from:source.extent) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let content = VStack(spacing:14){
            Text("扫码连接这台 Mac").font(.title2.bold())
            Image(decorative:pixels,scale:1).resizable().interpolation(.none)
                .frame(width:260,height:260).padding(22).background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius:12))
            Text("在同一局域网内，用极简触控板扫码。\n仅向你信任的设备展示，扫码成功后可控制这台 Mac。")
                .multilineTextAlignment(.center).font(.system(size:13))
            Text("两分钟内有效，仅限一次。关闭窗口即可取消。")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(width:420)
        let panel=NSWindow(contentViewController:NSHostingController(rootView:content))
        panel.styleMask=[.titled,.closable]
        panel.title="极简触控板 · "+platform.display
        panel.sharingType = .none
        panel.isRestorable=false
        panel.isReleasedWhenClosed=false
        panel.delegate=self
        window=panel;cancelled=cancel
        panel.level = .floating
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }
    func dismiss(){
        cancelled=nil
        window?.delegate=nil
        window?.close()
        window=nil
    }
    func windowWillClose(_ notification:Notification) {
        let action=cancelled
        window=nil;cancelled=nil
        action?()
    }
}
