import AppKit
import ApplicationServices

@MainActor enum MirrorDestination {
    private static func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(e,key as CFString,&result) == .success else { return nil }
        return result
    }

    static func local(_ raw: Any?) -> URL? {
        let url = (raw as? URL) ?? (raw as? String).flatMap { URL(string:$0) }
        guard let url, url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { return nil }
        guard let attrs = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]),
              attrs.isDirectory == true, attrs.isPackage != true, attrs.isSymbolicLink != true else { return nil }
        return url.standardizedFileURL
    }
    // AppKit may accept .copy on a chat client too. Limit deliveries to the
    // desktop or Finder. Finder itself supplies the final URL for promises.
    static func acceptsPromise(at point: CGPoint) -> Bool {
        switch MirrorHit.test(point, ignoring: nil) {
        case .desktop: return true
        case .window(let pid, _):
            return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.apple.finder"
        case .blocked:
            // A native drag image can still cover the mouse on the last frame.
            return folder(at: point, desktop: false) != nil
        }
    }

    static func dropFolder(at point: CGPoint) -> URL? {
        folder(at: point, desktop: MirrorHit.test(point, ignoring: nil) == .desktop)
    }

    private static func folder(at point: CGPoint, desktop: Bool) -> URL? {
        let fallback = desktop ? FileManager.default.urls(for:.desktopDirectory,in:.userDomainMask).first : nil
        guard AXIsProcessTrusted() else { return fallback }
        var hit: AXUIElement?
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              var cursor = hit else { return fallback }
        var pid: pid_t = 0
        guard AXUIElementGetPid(cursor,&pid) == .success,
              NSRunningApplication(processIdentifier:pid)?.bundleIdentifier == "com.apple.finder" else { return fallback }
        for _ in 0..<13 {
            let role = value(cursor, kAXRoleAttribute) as? String
            if let path = value(cursor,kAXURLAttribute) { return local(path) }
            if role == kAXWindowRole { return local(value(cursor,kAXDocumentAttribute)) ?? fallback }
            if let role, ["AXToolbar","AXButton","AXMenuItem","AXScrollBar","AXOutline","AXTextField"].contains(role) { return nil }
            guard let next = value(cursor,kAXParentAttribute),CFGetTypeID(next) == AXUIElementGetTypeID() else { break }
            cursor = next as! AXUIElement
        }
        return fallback
    }
}
