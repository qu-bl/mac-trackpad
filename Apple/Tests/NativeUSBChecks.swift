import Foundation
@main struct USBChecks {
    static func main() throws {
        let items:[[String:Any]]=[
          ["DeviceID":1,"Properties":["ConnectionType":"Network","SerialNumber":"B"]],
          ["DeviceID":2,"Properties":["ConnectionType":"USB","SerialNumber":"B"]],
          ["DeviceID":3,"Properties":["ConnectionType":"USB","SerialNumber":"C"]],
          ["DeviceID":4,"Properties":["ConnectionType":"USB","SerialNumber":""]]]
        let list=PadUSBMux.parseUSB(items)
        precondition(list.count==2)
        let id=try PadUSBMux.select(list,trusted:"B")
        precondition(id==2)
        precondition((try? PadUSBMux.select(list,trusted:"b"))==nil)
        precondition((try? PadUSBMux.select(list+list,trusted:"B"))==nil)
        precondition((try? PadUSBMux.select(list,trusted:""))==nil)
        print("PASS: native USB filter, unique trusted serial, no network device or ambiguous matches")
        if CommandLine.arguments.contains("--connected") {
            do {
                let devices=try PadUSBMux.devices()
                print("Live USB device count: \(devices.count)")
            } catch {print("USB service unavailable: \(error)");exit(1)}
        }
    }
}
