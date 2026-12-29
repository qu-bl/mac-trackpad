import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A complete, visible selection in Android's system Files app. Coordinates are
/// Android display pixels, with the origin at the top left of the display.
struct MirrorSelection: Equatable {
    let paths: [String]
    // A row with no size/date line is shown as a folder in DocumentsUI.
    // This is a type hint for Finder only, never used to resolve a path.
    var folderHints: Set<String> = []
    let bounds: CGRect
    /// The shortcut exposes provider entries, not absolute paths. The caller
    /// must verify its one candidate directly in Download before transferring.
    let isDownloadsShortcut: Bool
    let downloadMetadata: String?

    init(paths: [String], bounds: CGRect, isDownloadsShortcut: Bool = false, downloadMetadata: String? = nil) {
        self.paths = paths
        self.bounds = bounds
        self.isDownloadsShortcut = isDownloadsShortcut
        self.downloadMetadata = downloadMetadata
    }

    enum Failure: Error {
        case invalidHierarchy, ambiguousLocation, incompleteSelection, missedRow
    }

    static func parse(_ data: Data, at point: CGPoint, model: String = "NX721J",
                      allowDownloadsShortcut: Bool = false) throws -> MirrorSelection {
        // 'uiautomator dump /dev/tty' prints a status line after the document.
        guard data.count <= 4 * 1024 * 1024, point.x.isFinite, point.y.isFinite,
              let start = data.range(of: Data("<hierarchy".utf8)),
              let end = data.range(of: Data("</hierarchy>".utf8), options: .backwards),
              start.lowerBound < end.upperBound,
              data.range(of: Data("<!".utf8)) == nil else { throw Failure.invalidHierarchy }
        let parser = XMLParser(data: data[start.lowerBound..<end.upperBound])
        let reader = DocumentsReader(point: point)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil else { throw Failure.invalidHierarchy }
        return try reader.result(model: model, allowDownloadsShortcut: allowDownloadsShortcut)
    }
}

private final class DocumentsReader: NSObject, XMLParserDelegate {
    private struct Row {
        let depth: Int
        let bounds: CGRect
        let selected: Bool
        var title: String?
        var metadata: String?
    }
    private let point: CGPoint
    private var depth = 0
    private var app = ""
    private var screen = CGRect.zero
    private var crumbs: [String] = []
    private var total: Int?
    private var row: Row?
    private var names: [String] = []
    private var folders = Set<String>()
    private var visibleNames: [String: Int] = [:]
    private var metadata: String?
    private var aggregate = false
    private var hits = 0
    private var target: CGRect?

    init(point: CGPoint) { self.point = point }

    func result(model: String, allowDownloadsShortcut: Bool) throws -> MirrorSelection {
        // Only a complete breadcrumb rooted in primary storage resolves a path.
        // Never search for an item by name or infer its directory from a title.
        let local = ["Internal shared storage", "Internal storage", "内部共享存储空间", "内部存储空间", "内部存储"]
        guard !aggregate, let root = crumbs.first, crumbs.allSatisfy(Self.validComponent) else {
            throw MirrorSelection.Failure.ambiguousLocation
        }
        // A single "Download" (singular) can be the literal leaf of a scrolled
        // path. Only recognize the system shortcut labels, never nested paths.
        let shortcut = ["Downloads", "下载内容", "下载"].contains(root)
        let directory: String
        if shortcut {
            guard allowDownloadsShortcut, crumbs.count == 1, names.count == 1,
                  let name = names.first, visibleNames[name.lowercased()] == 1 else {
                throw MirrorSelection.Failure.ambiguousLocation
            }
            directory = "/sdcard/Download"
        } else {
            // Z60 Ultra Files displays the product name while adb reports its SKU.
            let productRoot = model.caseInsensitiveCompare("NX721J") == .orderedSame &&
                root.caseInsensitiveCompare("nubia Z60 Ultra") == .orderedSame
            guard local.contains(root) || (!model.isEmpty && root == model) || productRoot else {
                throw MirrorSelection.Failure.ambiguousLocation
            }
            directory = (["/sdcard"] + crumbs.dropFirst()).joined(separator: "/")
        }
        guard !names.isEmpty, total == names.count, Set(names).count == names.count,
              names.allSatisfy(Self.validComponent) else { throw MirrorSelection.Failure.incompleteSelection }
        guard hits == 1, let target else { throw MirrorSelection.Failure.missedRow }
        let paths = names.sorted().map { directory + "/" + $0 }
        guard paths.allSatisfy({ $0.utf8.count < 4096 }) else { throw MirrorSelection.Failure.ambiguousLocation }
        var result = MirrorSelection(paths: paths, bounds: target, isDownloadsShortcut: shortcut,
                                     downloadMetadata: shortcut ? metadata : nil)
        result.folderHints = folders
        return result
    }

    private static func validComponent(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name != "." && name != ".." && name.utf8.count <= 255 &&
        name.rangeOfCharacter(from: .controlCharacters) == nil &&
        name.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\:…")) == nil &&
        !name.contains("...")
    }

    private static func rectangle(_ value: String?, allowEmpty: Bool = false) -> CGRect? {
        guard let value, value.utf8.count <= 26 else { return nil }
        let numbers = value.split(whereSeparator: { "[],".contains($0) }).compactMap { Int($0) }
        guard numbers.count == 4, numbers.allSatisfy({ (0...32768).contains($0) }) else { return nil }
        let (x, y, right, bottom) = (numbers[0], numbers[1], numbers[2], numbers[3])
        guard value == "[\(x),\(y)][\(right),\(bottom)]", right >= x, bottom >= y,
              allowEmpty || (right > x && bottom > y) else { return nil }
        return CGRect(x: x, y: y, width: right - x, height: bottom - y)
    }

    private static func selectionCount(_ label: String) -> Int? {
        guard label.utf8.count < 100,
              label.range(of: #"(?i)^\s*(?:(?:已选[择中]?|选择了)\s*[0-9]+\s*(?:项|个(?:项目|文件)?)|[0-9]+\s+(?:(?:item|file)s?\s+)?selected)\s*$"#,
                          options: .regularExpression) != nil else { return nil }
        return Int(label.filter(\.isNumber))
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        depth += 1
        if depth == 1 && element == "hierarchy" { return }
        guard element == "node", (2...96).contains(depth), let package = a["package"] else {
            return parser.abortParsing()
        }
        if depth == 2 {
            guard app.isEmpty, ["com.android.documentsui", "com.google.android.documentsui"].contains(package),
                  let rect = Self.rectangle(a["bounds"]), rect.contains(point) else { return parser.abortParsing() }
            app = package
            screen = rect
        }
        guard package == app else { return parser.abortParsing() }
        let id = a["resource-id"]?.split(separator: "/").last.map(String.init) ?? ""
        let text = a["text"] ?? ""
        let label = text.isEmpty ? a["content-desc"] ?? "" : text
        switch id {
        case "search_src_text", "search_edit_text", "search_plate", "search_results":
            parser.abortParsing()
        case "group_header", "section_header", "date_header", "recent_root", "breadcrumb_ellipsis":
            if row == nil, a["visible-to-user"] != "false" { aggregate = true }
        case "breadcrumb_text":
            guard row == nil, crumbs.count < 128, a["visible-to-user"] != "false" else { return parser.abortParsing() }
            if let bounds = a["bounds"] {
                guard let rect = Self.rectangle(bounds), screen.contains(rect) else { return parser.abortParsing() }
            }
            crumbs.append(label)
        case "item_root":
            // DocumentsUI may retain an empty or clipped recycler row at either
            // end of the list. Never silently skip a selected row.
            let selected = a["selected"] == "true"
            guard row == nil, let bounds = Self.rectangle(a["bounds"], allowEmpty: !selected) else {
                return parser.abortParsing()
            }
            let visible = a["visible-to-user"] != "false"
            if selected && (!visible || !screen.contains(bounds)) { return parser.abortParsing() }
            let rect = visible ? screen.intersection(bounds) : .null
            if rect.contains(point) { hits += 1 }
            row = Row(depth: depth, bounds: rect, selected: selected)
        case "title" where row != nil:
            if row?.selected == true {
                guard row?.title == nil, a["visible-to-user"] != "false" else { return parser.abortParsing() }
                if let bounds = a["bounds"] {
                    guard let rect = Self.rectangle(bounds), row?.bounds.intersects(rect) == true else {
                        return parser.abortParsing()
                    }
                }
            }
            row?.title = text
        case "metadata" where row?.selected == true:
            if !label.isEmpty, label.utf8.count <= 512, a["visible-to-user"] != "false" {
                row?.metadata = label
            }
        default:
            if row == nil, a["visible-to-user"] != "false" {
                let counts = [text, a["content-desc"] ?? ""].compactMap(Self.selectionCount)
                if let count = counts.first {
                    guard total == nil, counts.last == count else { return parser.abortParsing() }
                    total = count
                }
            }
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        defer { depth -= 1 }
        guard let item = row, item.depth == depth else { return }
        row = nil
        if !item.bounds.isEmpty, let title = item.title {
            visibleNames[title.lowercased(), default: 0] += 1
        }
        guard item.selected else { return }
        guard let title = item.title else { return parser.abortParsing() }
        names.append(title)
        if item.metadata == nil, (title as NSString).pathExtension.isEmpty { folders.insert(title) }
        if item.bounds.contains(point) {
            target = item.bounds
            metadata = item.metadata
        }
    }
}
