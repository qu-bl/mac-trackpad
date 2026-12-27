import Foundation
import IOKit

enum ControllerPlatform:String, Codable, Sendable, CaseIterable {
    case apple, android, harmony
    var display:String {self == .apple ? "iPhone / iPad":(self == .harmony ? "鸿蒙":"安卓")}
}
struct ControllerUSBDevice:Sendable {
    let platform:ControllerPlatform
    let serial:String
    let name:String
    let ready:Bool
    // An IOKit entry lasts only for the current physical attachment.
    var attachment:String
    var key:String {ControllerUSBRegistry.key(platform,serial)}
}
enum ControllerUSBRegistry {
    // Older releases stored synthetic IDs for devices never seen on USB.
    static func isUSBSerial(_ serial:String)->Bool {
        !serial.isEmpty && serial.utf8.count < 256 && !serial.hasPrefix("Wi-Fi:")
    }

    static func key(_ platform:ControllerPlatform,_ serial:String)->String {
        platform == .apple ? "apple:"+normalize(serial) : "mobile:"+serial
    }
    // A USB vendor is only a label for an unregistered candidate. A remembered
    // serial remains in its original slot, even after accessory mode changes VID.
    static func mobilePlatform(vendor:Int,serial:String,known:[String:ControllerPlatform])->ControllerPlatform {
        if let existing=known[serial] {return existing}
        return vendor==0x12d1 ? .harmony:.android
    }
    private static func prop(_ device:io_service_t,_ name:String)->Any? {
        IORegistryEntryCreateCFProperty(device,name as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
    }
    private static func ioDevices(known:[String:ControllerPlatform])->[ControllerUSBDevice]? {
        var iter:io_iterator_t=0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOUSBHostDevice"),&iter)==KERN_SUCCESS else {return nil}
        defer{IOObjectRelease(iter)}
        var candidates=[ControllerUSBDevice]()
        let androidVendors:Set<Int>=[0x18d1,0x19d2,0x12d1,0x2717,0x04e8,0x22b8,0x2a70,0x2d95,0x0e8d,0x0bb4,0x2a45,0x0fce,0x17ef]
        while true{
            let d=IOIteratorNext(iter);if d==0{break}
            defer{IOObjectRelease(d)}
            guard let serial=prop(d,"USB Serial Number") as? String,isUSBSerial(serial) else{continue}
            var entry:UInt64=0
            guard IORegistryEntryGetRegistryEntryID(d,&entry)==KERN_SUCCESS else{continue}
            let attachment="usb:"+String(entry)
            let vendor=(prop(d,"idVendor") as? NSNumber)?.intValue ?? 0
            let name=(prop(d,"USB Product Name") as? String) ?? ""
            // IOKit discovery is read-only. A physical candidate is not an authorized input source.
            if vendor==0x05ac && ["iphone","ipad","ipod"].contains(where:{name.lowercased().contains($0)}) {
                candidates.append(.init(platform:.apple,serial:serial,name:name,ready:false,attachment:attachment))
            }else if known[serial] != nil || androidVendors.contains(vendor)||name.localizedCaseInsensitiveContains("android") {
                // Never switch a hub, disk, or input peripheral into accessory mode.
                let deviceClass=(prop(d,"bDeviceClass") as? NSNumber)?.intValue ?? 0
                guard [0,2,6,0xef,0xff].contains(deviceClass),
                      !["hub","disk","ssd","storage","mouse","keyboard","printer","fastboot","bootloader","webcam","reader","monitor","dock","audio"].contains(where:name.localizedCaseInsensitiveContains)
                else {continue}
                let platform=mobilePlatform(vendor:vendor,serial:serial,known:known)
                let displayName=name.trimmingCharacters(in:CharacterSet(charactersIn:"\""))
                let generic=displayName.isEmpty || ["HDC Device","Android Accessory"].contains(displayName)
                candidates.append(.init(platform:platform,serial:serial,name:generic ? platform.display+"设备":displayName,ready:true,attachment:attachment))
            }
        }
        return candidates
    }
    static func currentAttachment(_ record:TrustedController)->String? {
        ioDevices(known:[:])?.first(where:{$0.key==record.id})?.attachment
    }
    static func discover(known:[String:ControllerPlatform])->[ControllerUSBDevice]? {
        guard let devices=ioDevices(known:known) else{return nil}
        let mux=devices.contains(where:{$0.platform == .apple}) ? ((try? PadUSBMux.devices()) ?? []):[]
        // Match by physical serial, never by name, Wi-Fi discovery, or list position.
        let grouped=Dictionary(grouping:devices,by:{$0.key})
        return grouped.values.compactMap { group -> ControllerUSBDevice? in
            guard group.count==1,let device=group.first else{return nil}
            if device.platform == .apple {
                let matches=mux.filter{normalize($0.serial)==normalize(device.serial)}
                guard matches.count==1,let item=matches.first else{return device}
                return .init(platform:.apple,serial:item.serial,name:device.name,ready:true,attachment:device.attachment)
            }
            #if PAD_APPLE_COMPANION
            return nil
            #else
            return device
            #endif
        }
    }
    private static func normalize(_ s:String)->String{s.replacingOccurrences(of:"-",with:"").lowercased()}
}

struct TrustedController:Identifiable,Codable,Equatable {
    let platform:ControllerPlatform
    let serial:String
    let name:String
    // Empty only for credentials migrated from the old per-platform store.
    let account:String
    var id:String {ControllerUSBRegistry.key(platform,serial)}
    var credential:CredentialRef {CredentialRef(platform:platform,account:account)}
    func confirmsUSB(_ frame:Data)->Bool {
        frame == Wire.pack(platform == .apple ? "enrolled":"heartbeat",0,0)
    }
}

// Suppression contains no serials or credentials. A fresh plug gets a new entry ID.
struct USBRemovalGate {
    private(set) var blocked:Set<String>
    init(_ ids:[String]=[]) {blocked=Set(ids)}
    mutating func remove(_ attachment:String?) {
        if let attachment,!attachment.isEmpty {blocked.insert(attachment)}
    }
    // Remove obsolete IDs only when their registry entries actually disappear.
    mutating func prune(connected:Set<String>) {
        blocked=blocked.filter { id in
            if connected.contains(id) {return true}
            guard id.hasPrefix("usb:"),let number=UInt64(id.dropFirst(4)) else{return false}
            let entry=IOServiceGetMatchingService(kIOMainPortDefault,IORegistryEntryIDMatching(number))
            guard entry != 0 else{return false}
            IOObjectRelease(entry)
            return true
        }
    }
    func allows(_ device:ControllerUSBDevice)->Bool {
        device.ready && !device.attachment.isEmpty && !blocked.contains(device.attachment)
    }
}

struct CredentialRef:Codable,Hashable {
    let platform:ControllerPlatform
    let account:String
    var keychainAccount:String {account.isEmpty ? "host":account}
    var valid:Bool {account.isEmpty || UUID(uuidString:account) != nil}
}
struct ControllerStore:Codable {
    var records=[TrustedController]()
    var cleanup=Set<CredentialRef>()
    var blocked=[String]()
    private static let key="MacTrustedControllers.v2"
    func save(_ defaults:UserDefaults = .standard) {
        if let data=try? JSONEncoder().encode(self) {defaults.set(data,forKey:Self.key)}
    }
    static func load(_ defaults:UserDefaults = .standard)->Self {
        if let data=defaults.data(forKey:key) {
            guard var store=try? JSONDecoder().decode(Self.self,from:data) else{return Self()}
            var ids=Set<String>(),credentials=Set<CredentialRef>()
            store.cleanup=store.cleanup.filter{$0.valid}
            store.records=store.records.filter { record in
                record.credential.valid && ControllerUSBRegistry.isUSBSerial(record.serial)
                    && !store.cleanup.contains(record.credential)
                    && ids.insert(record.id).inserted && credentials.insert(record.credential).inserted
            }
            return store
        }
        var store=Self()
        let old=defaults.dictionary(forKey:"MacTrustedControllers.v1") as? [String:String] ?? [:]
        for platform in ControllerPlatform.allCases {
            let pending="controllerAwaitingUSB."+platform.rawValue
            let revoke="controllerRevokePending."+platform.rawValue
            let confirmed=platform == .apple ? defaults.bool(forKey:"wiredPhoneEnrolled"):!defaults.bool(forKey:pending)
            if let serial=old[platform.rawValue],ControllerUSBRegistry.isUSBSerial(serial),
               confirmed,!defaults.bool(forKey:revoke),!store.records.contains(where:{$0.id==ControllerUSBRegistry.key(platform,serial)}) {
                store.records.append(.init(platform:platform,serial:serial,name:platform.display,account:""))
            } else if old[platform.rawValue] != nil || defaults.bool(forKey:revoke) {
                store.cleanup.insert(.init(platform:platform,account:""))
            }
        }
        store.save(defaults)
        for platform in ControllerPlatform.allCases {
            defaults.removeObject(forKey:"controllerAwaitingUSB."+platform.rawValue)
            defaults.removeObject(forKey:"controllerRevokePending."+platform.rawValue)
        }
        defaults.removeObject(forKey:"wiredPhoneEnrolled")
        defaults.removeObject(forKey:"MacTrustedControllers.v1")
        return store
    }
}
