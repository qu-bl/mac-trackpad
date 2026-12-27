import Foundation
import CryptoKit
import Security
import Darwin

struct AndroidWiFiIdentity {
    let folder:URL
    let token:Data
    let enroll:Data
    private static func randomSecret() throws ->Data {
        var d=Data(count:32)
        let status=d.withUnsafeMutableBytes{ SecRandomCopyBytes(kSecRandomDefault,32,$0.baseAddress!) }
        guard status==errSecSuccess else{throw CocoaError(.fileWriteUnknown)}
        return d
    }
    static func privateFolder(for platform:ControllerPlatform,account:String="") throws ->URL {
        let base=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        guard platform != .apple else{throw CocoaError(.fileNoSuchFile)}
        guard account.isEmpty || UUID(uuidString:account) != nil else{throw CocoaError(.fileReadCorruptFile)}
        let root=account.isEmpty ? "BolinTrackpad":"BolinTrackpad/Peers/"+account
        let dir=base.appendingPathComponent(root,isDirectory:true)
            .appendingPathComponent(platform == .harmony ? "HarmonyWiFi":"AndroidWiFi",isDirectory:true)
        let fm=FileManager.default
        try fm.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let attrs=try fm.attributesOfItem(atPath:dir.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
              (attrs[.ownerAccountID] as? NSNumber)?.uint32Value==getuid() else{throw CocoaError(.fileWriteNoPermission)}
        if (attrs[.posixPermissions] as? NSNumber)?.intValue != 0o700 {
            try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:dir.path)
        }
        return dir
    }
    static func forgetPairingToken(for platform:ControllerPlatform,account:String="") throws {
        let folder=try privateFolder(for:platform,account:account)
        for file in ["paired-token","key.pem","certificate.pem","server.cnf"] {
            do {try FileManager.default.removeItem(at:folder.appendingPathComponent(file))}
            catch CocoaError.fileNoSuchFile {}
        }
        // rmdir only removes empty directories.
        if !account.isEmpty { _=rmdir(folder.path);_=rmdir(folder.deletingLastPathComponent().path) }
    }
    // Include only on-device private IPv4 addresses for stacks that verify an IP as the TLS peer.
    static func privateAddresses()->[String] {
        var first:UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first)==0,let start=first else{return []}
        defer{freeifaddrs(start)}
        var result=Set<String>()
        for p in sequence(first:start,next:{$0.pointee.ifa_next}) {
            let i=p.pointee
            guard let addr=i.ifa_addr,addr.pointee.sa_family==AF_INET,
                  i.ifa_flags & UInt32(IFF_UP) != 0, String(cString:i.ifa_name).hasPrefix("en") else{continue}
            var host=[CChar](repeating:0,count:Int(NI_MAXHOST))
            guard getnameinfo(addr,socklen_t(addr.pointee.sa_len),&host,socklen_t(host.count),nil,0,NI_NUMERICHOST)==0 else{continue}
            let ip=String(cString:host)
            let parts=ip.split(separator:".").compactMap{Int($0)}
            guard parts.count==4 else{continue}
            if parts[0]==10 || (parts[0]==192 && parts[1]==168) || (parts[0]==172 && (16...31).contains(parts[1])) {
                result.insert(ip)
            }
        }
        return Array(result.sorted().prefix(6))
    }
    static func load(for platform:ControllerPlatform,account:String="") throws -> Self {
        let folder=try privateFolder(for:platform,account:account)
        let cert=folder.appendingPathComponent("certificate.pem"),key=folder.appendingPathComponent("key.pem")
        let tokenFile=folder.appendingPathComponent("paired-token")
        let fm=FileManager.default
        if !fm.fileExists(atPath:cert.path) || !fm.fileExists(atPath:key.path) {
            // Do not replace the pinned certificate of a paired device if a file went missing.
            guard !fm.fileExists(atPath:tokenFile.path) else {throw CocoaError(.fileReadCorruptFile)}
            guard let resource=Bundle.main.url(forResource:"mobile",withExtension:"cnf") else {throw CocoaError(.fileNoSuchFile)}
            let config=folder.appendingPathComponent("server.cnf")
            let alt=privateAddresses().map{",IP:"+$0}.joined()
            let conf=try String(contentsOf:resource,encoding:.utf8)
            try conf.replacingOccurrences(of:"DNS:bolinpad.local",with:"DNS:bolinpad.local"+alt)
                .write(to:config,atomically:true,encoding:.utf8)
            defer {try? fm.removeItem(at:config)}
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/bin/openssl")
            p.arguments=["req","-new","-newkey","ec","-pkeyopt","ec_paramgen_curve:prime256v1","-pkeyopt","ec_param_enc:named_curve",
                         "-nodes","-x509","-sha256","-days","1825","-config",config.path,
                         "-keyout",key.path,"-out",cert.path]
            p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice;try p.run();p.waitUntilExit()
            guard p.terminationStatus==0 else{throw CocoaError(.fileWriteUnknown)}
        }
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:key.path)
        let token:Data
        if fm.fileExists(atPath:tokenFile.path){token=try Data(contentsOf:tokenFile)}
        else {
            token=try randomSecret()
            try token.write(to:tokenFile,options:.atomic)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:tokenFile.path)
        }
        let pem=try String(contentsOf:cert,encoding:.utf8)
        let base64=pem.split(whereSeparator:{$0.isNewline}).filter{!$0.hasPrefix("-----")}.joined()
        guard token.count==32,let der=Data(base64Encoded:base64) else {throw CocoaError(.fileReadCorruptFile)}
        return Self(folder:folder,token:token,enroll:Data(SHA256.hash(data:der))+token)
    }
}

@MainActor final class AndroidWiFiHost {
    private var process:Process?
    private var pipe:Pipe?
    private var buf=Data()
    func start(identity:AndroidWiFiIdentity,
               frames:@escaping(Data)->Void,disconnected:@escaping()->Void,closed:@escaping()->Void) throws {
        guard process == nil, identity.token.count==32,
              let script=Bundle.main.url(forResource:"android_wifi",withExtension:"py") else{throw CocoaError(.fileNoSuchFile)}
        let p=Process(), output=Pipe(),input=Pipe()
        p.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
        p.arguments=["-I","-B",script.path,identity.folder.path]
        p.standardInput=input;p.standardOutput=output;p.standardError=FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler={ [weak self,weak p] f in
            let d=f.availableData
            if d.isEmpty{f.readabilityHandler=nil}
            DispatchQueue.main.async{
                guard let self,let p,self.process===p else{return}
                if d.isEmpty{self.stop();closed();return}
                self.buf.append(d)
                while self.buf.count>=9 {
                    let f=Data(self.buf.prefix(9));self.buf.removeFirst(9)
                    if f==MobileFrames.offline {disconnected()}
                    else if MobileFrames.valid(f) {frames(f)}
                    else {self.stop();closed();return}
                }
            }
        }
        do {
            try p.run();process=p;pipe=output
            try input.fileHandleForWriting.write(contentsOf:identity.token)
            try input.fileHandleForWriting.close()
        } catch {stop();throw error}
    }
    func stop(){
        pipe?.fileHandleForReading.readabilityHandler=nil;pipe=nil;buf.removeAll()
        if let process,process.isRunning{process.terminate()}
        process=nil
    }
}
