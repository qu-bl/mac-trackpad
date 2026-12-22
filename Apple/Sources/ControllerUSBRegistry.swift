import Foundation
import IOKit

enum ControllerPlatform:String, Codable, Sendable, CaseIterable {
    case apple, android, harmony
    var display:String {self == .apple ? "iPhone / iPad":(self == .harmony ? "鸿蒙":"安卓")}
}
struct ControllerUSBDevice:Identifiable, Equatable, Sendable {
    let platform:ControllerPlatform
    let serial:String
    let name:String
    let detection:String
    var id:String {platform.rawValue+":"+serial}
    var shortID:String {String(serial.suffix(5))}
}
enum ControllerUSBRegistry {
    // Older releases stored synthetic IDs for devices never seen on USB.
    static func isUSBSerial(_ serial:String)->Bool {
        !serial.isEmpty && serial.utf8.count < 256 && !serial.hasPrefix("Wi-Fi:")
    }

    // A USB vendor is only a label for an unregistered candidate. A remembered
    // serial remains in its original slot, even after accessory mode changes VID.
    static func mobilePlatform(vendor:Int,serial:String,android:String?,harmony:String?)->ControllerPlatform {
        if serial==android {return .android}
        if serial==harmony {return .harmony}
        return vendor==0x12d1 ? .harmony:.android
    }
    private static func prop(_ device:io_service_t,_ name:String)->Any? {
        IORegistryEntryCreateCFProperty(device,name as CFString,kCFAllocatorDefault,0)?.takeRetainedValue()
    }
    private static func ioDevices(enrolledAndroid:String?,enrolledHarmony:String?)->[ControllerUSBDevice] {
        var iter:io_iterator_t=0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOUSBHostDevice"),&iter)==KERN_SUCCESS else {return []}
        defer{IOObjectRelease(iter)}
        var candidates=[ControllerUSBDevice]()
        let androidVendors:Set<Int>=[0x18d1,0x19d2,0x12d1,0x2717,0x04e8,0x22b8,0x2a70,0x2d95,0x0e8d,0x0bb4,0x2a45,0x0fce,0x17ef]
        while true{
            let d=IOIteratorNext(iter);if d==0{break}
            defer{IOObjectRelease(d)}
            guard let serial=prop(d,"USB Serial Number") as? String,isUSBSerial(serial) else{continue}
            let vendor=(prop(d,"idVendor") as? NSNumber)?.intValue ?? 0
            let pid=(prop(d,"idProduct") as? NSNumber)?.intValue ?? 0
            let name=(prop(d,"USB Product Name") as? String) ?? ""
            // IOKit discovery is read-only. A physical candidate is not an authorized input source.
            if vendor==0x05ac && ["iphone","ipad","ipod"].contains(where:{name.lowercased().contains($0)}) {
                candidates.append(.init(platform:.apple,serial:serial,name:name,detection:"USB 已识别；等待 Apple 信任"))
            }else if serial==enrolledAndroid || serial==enrolledHarmony || androidVendors.contains(vendor)||name.localizedCaseInsensitiveContains("android") {
                let method=(vendor==0x18d1&&(pid==0x2d00||pid==0x2d01)) ? "USB 配件接口":"USB 设备"
                let platform=mobilePlatform(vendor:vendor,serial:serial,android:enrolledAndroid,harmony:enrolledHarmony)
                let displayName=name.trimmingCharacters(in:CharacterSet(charactersIn:"\""))
                let generic=displayName.isEmpty || ["HDC Device","Android Accessory"].contains(displayName)
                candidates.append(.init(platform:platform,serial:serial,name:generic ? platform.display+"设备":displayName,detection:method))
            }
        }
        return candidates
    }
    static func discover(enrolledAndroid:String?,enrolledHarmony:String?=nil)->[ControllerUSBDevice] {
        var devices=[String:ControllerUSBDevice]()
        for d in ioDevices(enrolledAndroid:enrolledAndroid,enrolledHarmony:enrolledHarmony){devices[d.id]=d}
        for item in (try? PadUSBMux.devices()) ?? [] {
            let serial=item.serial
            let match=devices.values.first{ $0.platform == .apple && normalize($0.serial)==normalize(serial)}
            if let match{devices.removeValue(forKey:match.id)}
            let d=ControllerUSBDevice(platform:.apple,serial:serial,name:match?.name ?? "iPhone / iPad",detection:"Apple USB")
            devices[d.id]=d
        }
        #if PAD_APPLE_COMPANION
        devices=devices.filter{$0.value.platform == .apple}
        #endif
        return devices.values.sorted{ $0.name == $1.name ? $0.id<$1.id : $0.name.localizedCompare($1.name) == .orderedAscending }
    }
    private static func normalize(_ s:String)->String{s.replacingOccurrences(of:"-",with:"").lowercased()}
}
