import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// swiftc Apple/Sources/MirrorSelection.swift Apple/Tests/MirrorSelectionTests.swift -o /tmp/test-selection
@main struct MirrorSelectionTests {
    static func main() throws {
        // Only the row root indicates a file. Its descendants also report selected=true.
        let package = "com.android.documentsui"
        let hit = CGPoint(x: 111, y: 425)
        func item(_ title: String, _ y: Int, selected: Bool = true) -> String {
            """
            <node package="\(package)" resource-id="\(package):id/item_root" selected="\(selected)" bounds="[0,\(y)][1116,\(y + 120)]">
                <node package="\(package)" resource-id="\(package):id/icon_check" selected="\(selected)"/>
                <node package="\(package)" resource-id="android:id/title" selected="\(selected)" text="\(title)"/>
            </node>
            """
        }
        func xml(_ rows: String, label: String = "已选择 1 项", path: [String] = ["NX721J", "Download", "PadCheck"]) -> String {
            let crumbs = path.map { "<node package=\"\(package)\" resource-id=\"\(package):id/breadcrumb_text\" text=\"\($0)\"/>" }
            return """
            <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
            <hierarchy rotation="0"><node package="\(package)" bounds="[0,0][1116,2480]">
            <node package="\(package)" resource-id="" text="\(label)"/>
            \(rows)
            \(crumbs.joined())
            </node></hierarchy>UI hierchary dumped to: /dev/tty
            """
        }
        func parse(_ s: String, _ point: CGPoint = hit, model: String = "NX721J",
                   shortcut: Bool = false) throws -> MirrorSelection {
            try MirrorSelection.parse(Data(s.utf8), at: point, model: model, allowDownloadsShortcut: shortcut)
        }
        var rejected = 0
        func reject(_ s: String, _ point: CGPoint = hit, shortcut: Bool = false, line: Int = #line) {
            precondition((try? parse(s, point, shortcut: shortcut)) == nil, "Expected rejection at line \(line)")
            rejected += 1
        }

        let folder = item("PadFolder", 300)
        let file = item("Pad Sample-测试.txt", 420)
        let other = item("Other.txt", 540, selected: false)
        let one = xml(file + other)
        let actualDevice = xml(item("13712292015",420), path: ["nubia Z60 Ultra","Download"])
        let onPhone = try parse(actualDevice, model: "NX721J")
        precondition(onPhone.paths == ["/sdcard/Download/13712292015"])
        precondition((try? parse(actualDevice, model: "different device")) == nil)
        let first = try parse(one)
        precondition(first.bounds == CGRect(x: 0, y: 420, width: 1116, height: 120))
        precondition(first.paths == ["/sdcard/Download/PadCheck/Pad Sample-测试.txt"])
        let multi = xml(folder + file + other, label: "已选择 2 项")
        let batch = try parse(multi)
        precondition(batch.paths == first.paths + ["/sdcard/Download/PadCheck/PadFolder"])
        precondition(batch.folderHints == ["PadFolder"] && first.folderHints.isEmpty)
        let second = try parse(multi, CGPoint(x: 0, y: 300))
        precondition(second.paths == batch.paths && second.bounds.minY == 300)
        let google = xml(item("A &amp; B.txt", 420), label: "1 selected", path: ["Internal shared storage", "Pictures"])
        let escaped = try parse(google.replacingOccurrences(of: package, with: "com.google.android.documentsui"))
        precondition(escaped.paths == ["/sdcard/Pictures/A & B.txt"])
        let custom = try parse(xml(file, path: ["Tablet", "课程 A"]), model: "Tablet")
        precondition(custom.paths == ["/sdcard/课程 A/Pad Sample-测试.txt"])

        // Reproduce the NX721J's selected + focused root, selected descendants,
        // unlabelled action count and bottom breadcrumb strip.
        let selected = file.replacingOccurrences(of: "selected=\"true\" bounds", with: "selected=\"true\" focused=\"true\" bounds")
            .replacingOccurrences(of: "</node>", with: """
            <node package="\(package)" resource-id="\(package):id/line2" selected="true">
                <node package="\(package)" resource-id="\(package):id/metadata" selected="true" text="123 B · 今天"/>
            </node></node>
            """)
        let clipped = "<node package=\"\(package)\" resource-id=\"\(package):id/item_root\" selected=\"false\" bounds=\"[0,0][0,0]\"/>"
        let trailing = item("Offscreen", 2440, selected: false)
        let hidden = other.replacingOccurrences(of: "bounds=", with: "visible-to-user=\"false\" bounds=")
        let partial = xml(clipped + selected + hidden + trailing)
            .replacingOccurrences(of: "text=\"NX721J\"", with: "text=\"NX721J\" bounds=\"[0,2298][224,2386]\"")
        let complete = try parse(partial)
        precondition(complete == first && !complete.isDownloadsShortcut && complete.downloadMetadata == nil)
        reject(xml(clipped.replacingOccurrences(of: "false", with: "true") + selected))
        reject(xml(selected + item("Offscreen", 2440), label: "已选择 2 项"))
        reject(xml(selected.replacingOccurrences(of: "selected=\"true\" focused", with: "selected=\"false\" focused")))
        reject(xml(selected.replacingOccurrences(of: "android:id/title\"", with: "android:id/title\" bounds=\"[0,0][0,0]\"")))
        reject(xml(selected.replacingOccurrences(of: "android:id/title\"", with: "android:id/title\" visible-to-user=\"false\"")))
        reject(xml(selected.replacingOccurrences(of: "bounds=", with: "visible-to-user=\"false\" bounds=")))
        for label in ["已选中1项", "已选 1 个文件", " 已选择 1 个项目 ", "选择了1项", "1 item selected", "1 File Selected"] {
            let result = try parse(xml(selected, label: label))
            precondition(result == first)
        }
        let withDesc = one.replacingOccurrences(of: "text=\"已选择 1 项\"", with: "text=\"已选择 1 项\" content-desc=\"1 selected\"")
        let matching = try parse(withDesc)
        precondition(matching == first)
        reject(withDesc.replacingOccurrences(of: "1 selected", with: "2 selected"))
        reject(xml(file + other, label: "已选择 2 个项目"))
        reject(xml(file + other, label: "0 items selected"))

        // Opt-in only. The provider can aggregate files from multiple locations;
        // the transfer layer must independently confirm the candidate.
        for root in ["Downloads", "下载内容", "下载"] {
            let view = xml(selected + other, path: [root])
            reject(view)
            let candidate = try parse(view, shortcut: true)
            precondition(candidate.paths == ["/sdcard/Download/Pad Sample-测试.txt"])
            precondition(candidate.isDownloadsShortcut && candidate.downloadMetadata == "123 B · 今天")
            let plain = try parse(xml(file, path: [root]), shortcut: true)
            precondition(plain.isDownloadsShortcut && plain.downloadMetadata == nil)
            reject(xml(selected, path: [root, "Nested"]), shortcut: true)
            reject(xml(selected + folder, label: "2 selected", path: [root]), shortcut: true)
            reject(xml(selected + item("PAD SAMPLE-测试.txt", 540, selected: false), path: [root]), shortcut: true)
            reject(xml(selected + "<node package=\"\(package)\" resource-id=\"\(package):id/group_header\"/>", path: [root]), shortcut: true)
            reject(xml(selected + "<node package=\"\(package)\" resource-id=\"\(package):id/search_plate\"/>", path: [root]), shortcut: true)
            reject(xml(selected + "<node package=\"other.app\"/>", path: [root]), shortcut: true)
            reject(xml(item("Pad….txt", 420), path: [root]), shortcut: true)
            reject(xml(item("  ", 420), path: [root]), shortcut: true)
        }
        let literal = try parse(xml(selected, path: ["内部存储", "下载"]), shortcut: true)
        precondition(!literal.isDownloadsShortcut && literal.paths == ["/sdcard/下载/Pad Sample-测试.txt"])
        for root in ["最近", "Recent", "Recents", "Download", "Drive", "图片", "Videos", "SD card"] {
            reject(xml(selected, path: [root]), shortcut: true)
        }
        reject(xml(selected, path: ["最近", "下载"]), shortcut: true)
        reject(xml(selected, path: []), shortcut: true)
        reject(xml(selected + "<node package=\"\(package)\" resource-id=\"\(package):id/date_header\"/>",
                   path: ["NX721J", "Download"]), shortcut: true)

        reject(one, CGPoint(x: 100, y: 540)) // unselected neighboring row
        reject(one, CGPoint(x: 100, y: 35))
        reject(one, CGPoint(x: 1116, y: 425))
        reject(one, CGPoint(x: CGFloat.nan, y: 425))
        reject(xml(file + item("Overlap", 410, selected: false)))
        reject(xml(file + item("Pad Sample-测试.txt", 540), label: "2 items selected"))
        reject(xml(file, label: "已选择 2 项")) // one selected entry off screen
        reject(xml(file, label: ""))
        reject(xml(file + folder))
        reject(xml(other))
        reject(one.replacingOccurrences(of: "android:id/title", with: "android:id/summary"))
        reject(one.replacingOccurrences(of: "[0,420]", with: "[-1,420]"))
        reject(one.replacingOccurrences(of: "[1116,540]", with: "[1117,540]"))
        reject(one.replacingOccurrences(of: "item_root", with: "search_src_text"))
        reject(xml(file + "<node package=\"\(package)\" resource-id=\"android:id/search_plate\"/>"))
        reject(one.replacingOccurrences(of: package, with: "org.example.documentsui"))
        reject(xml(file + "<node package=\"other.app\"/>"))
        reject(xml(file + "<node package=\"\(package)\" text=\"1 selected\"/>"))
        reject(one + one)
        reject(String(one.prefix(200)))
        reject("<!DOCTYPE x>" + one)
        reject(xml(file, path: []))
        for root in ["Recent", "最近", "Download", "下载内容", "Google Drive", "SD card", "Tablet", "…"] {
            reject(xml(file, path: [root, "Download"]))
        }
        for name in [".", "..", "", "../escape", "a/b", "a\\b", "a:b", "a&#x0A;b", "…", "foo...txt", String(repeating: "字", count: 86)] {
            reject(xml(item(name, 420)))
            reject(xml(file, path: ["NX721J", name]))
        }
        print("PASS Android Files: single, multiple, hit testing, clipped rows, download candidates, XML escaping, model and \(rejected) rejections")
    }
}
