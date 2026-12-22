import Foundation

@MainActor final class AndroidHostUSB {
    private var process:Process?
    private var pipe:Pipe?
    private var bytes=Data()
    private let opened:()->Void
    private let frames:(Data)->Void
    private let closed:()->Void
    private let offline:()->Void
    init(opened:@escaping()->Void, frames:@escaping(Data)->Void, offline:@escaping()->Void, closed:@escaping()->Void){ self.opened=opened;self.frames=frames;self.offline=offline;self.closed=closed }
    func start(serial:String, enroll:Data) throws {
        guard process==nil,
              let bin=Bundle.main.url(forAuxiliaryExecutable:"aoa-transport")
        else {throw CocoaError(.fileNoSuchFile)}
        let p=Process(), output=Pipe(), input=Pipe()
        guard enroll.count==64 else {throw CocoaError(.fileReadCorruptFile)}
        p.executableURL=bin;p.arguments=["connect",serial]
        p.standardOutput=output; p.standardInput=input
        // Don't flood the log while no Android accessory is plugged.
        p.standardError=FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler={ [weak self,weak p] h in
            let d=h.availableData
            if d.isEmpty{h.readabilityHandler=nil}
            DispatchQueue.main.async { [weak self,weak p] in
                guard let self,let p,self.process===p else{return}
                if d.isEmpty{self.stop();self.closed();return}
                self.bytes.append(d)
                while self.bytes.count>=9 {
                    let f=Data(self.bytes.prefix(9));self.bytes.removeFirst(9)
                    if f==Data([0xf1,0,0,0,0,0,0,0,0]) {self.opened();continue}
                    if f==MobileFrames.offline{self.offline();continue}
                    guard MobileFrames.valid(f) else {
                        self.stop();self.closed();return
                    }
                    self.frames(f)
                }
            }
        }
        do { try p.run();process=p;pipe=output;
            try input.fileHandleForWriting.write(contentsOf:enroll);try input.fileHandleForWriting.close() }
        catch {output.fileHandleForReading.readabilityHandler=nil;stop();throw error}
    }
    func stop(){
        pipe?.fileHandleForReading.readabilityHandler=nil;pipe=nil
        if let process, process.isRunning {process.terminate()}
        process=nil;bytes.removeAll()
    }
}
