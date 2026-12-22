import Foundation
@main struct Tests {
    static func main() throws {
        precondition(!ControllerUSBRegistry.isUSBSerial("Wi-Fi:"+UUID().uuidString))
        precondition(!ControllerUSBRegistry.isUSBSerial(""))
        precondition(ControllerUSBRegistry.isUSBSerial("wired-device"))
        let vendor=0x12d1
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:vendor,serial:"hua",android:"nub",harmony:nil) == .harmony)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:0x18d1,serial:"hua",android:"nub",harmony:"hua") == .harmony)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:vendor,serial:"nub",android:"nub",harmony:nil) == .android)
        precondition(ControllerUSBRegistry.mobilePlatform(vendor:0x19d2,serial:"nub",android:nil,harmony:"hua") == .android)
        print("PASS: legacy Android kept, Huawei in separate slot, identity maintained on USB mode switch")
    }
}
