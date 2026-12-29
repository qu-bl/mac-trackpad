import AppKit
import Carbon.HIToolbox

private extension Data {
    mutating func appendNetwork<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}

/// Wire format read by scrcpy-server 5.2 ControlMessageReader.
enum MirrorControl {
    static func key(_ code: Int, down: Bool, meta: Int = 0, repeatCount: Int = 0) -> Data {
        guard code >= 0, let keyCode = Int32(exactly: code) else { return Data() }
        var data = Data([0, down ? 0 : 1])
        data.appendNetwork(keyCode)
        data.appendNetwork(down ? Int32(clamping: max(0, repeatCount)) : 0)
        data.appendNetwork(UInt32(truncatingIfNeeded: meta))
        return data
    }

    /// One write may contain multiple complete packets. Never split a UTF-8
    /// scalar across the server's 300-byte text message boundary.
    static func text(_ value: String) -> Data {
        let bytes = Array(value.utf8)
        var data = Data()
        var start = 0
        while start < bytes.count {
            var end = min(start + 300, bytes.count)
            while end < bytes.count && bytes[end] & 0xc0 == 0x80 { end -= 1 }
            data.append(1)
            data.appendNetwork(UInt32(end - start))
            data.append(contentsOf: bytes[start..<end])
            start = end
        }
        return data
    }

    /// Pixel coordinates relative to the top left of the current video frame.
    /// Dragging past an edge must still deliver an in-bounds finger release.
    private static func position(_ point: CGPoint, _ size: CGSize, into data: inout Data) -> Bool {
        guard let width = UInt16(exactly: size.width), let height = UInt16(exactly: size.height),
              width > 0, height > 0, point.x.isFinite, point.y.isFinite else { return false }
        data.appendNetwork(Int32(max(0, min(CGFloat(width - 1), point.x))))
        data.appendNetwork(Int32(max(0, min(CGFloat(height - 1), point.y))))
        data.appendNetwork(width)
        data.appendNetwork(height)
        return true
    }

    static func touch(_ action: Int, at point: CGPoint, size: CGSize) -> Data {
        guard (0...3).contains(action) else { return Data() }
        var data = Data([2, UInt8(action)])
        data.appendNetwork(Int64(-2)) // Stable virtual finger, distinct from the mouse (-1).
        guard position(point, size, into: &data) else { return Data() }
        data.appendNetwork(action == 0 || action == 2 ? UInt16.max : 0)
        data.appendNetwork(UInt32(0)) // No mouse action button.
        data.appendNetwork(UInt32(0)) // No held mouse buttons.
        return data
    }

    /// The server scales each signed fixed-point axis by 16 scroll units.
    static func scroll(_ delta: CGPoint, at point: CGPoint, size: CGSize) -> Data {
        guard delta.x.isFinite, delta.y.isFinite else { return Data() }
        func fixed(_ value: CGFloat) -> Int16 {
            Int16(clamping: Int((max(-1, min(1, value)) * 32768).rounded()))
        }
        var data = Data([3])
        guard position(point, size, into: &data) else { return Data() }
        data.appendNetwork(fixed(delta.x))
        data.appendNetwork(fixed(delta.y))
        data.appendNetwork(UInt32(0))
        return data
    }

    // Android KeyEvent flags. AppKit also sets .function and .numericPad on
    // ordinary navigation keys, so neither bit indicates a held modifier.
    static func meta(_ flags: NSEvent.ModifierFlags) -> Int {
        var bits = 0
        if flags.contains(.shift) { bits |= 0x000001 }
        if flags.contains(.option) { bits |= 0x000002 }
        if flags.contains(.control) { bits |= 0x001000 }
        if flags.contains(.command) { bits |= 0x010000 }
        if flags.contains(.capsLock) { bits |= 0x100000 }
        return bits
    }

    static func androidKey(_ keyCode: UInt16) -> Int? { keyCodes[Int(keyCode)] }

    // Physical key positions for shortcuts and key-up symmetry. Committed
    // text from a different keyboard layout can be sent via text(_:) instead.
    private static let keyCodes: [Int: Int] = [
        kVK_ANSI_A: 29, kVK_ANSI_B: 30, kVK_ANSI_C: 31, kVK_ANSI_D: 32,
        kVK_ANSI_E: 33, kVK_ANSI_F: 34, kVK_ANSI_G: 35, kVK_ANSI_H: 36,
        kVK_ANSI_I: 37, kVK_ANSI_J: 38, kVK_ANSI_K: 39, kVK_ANSI_L: 40,
        kVK_ANSI_M: 41, kVK_ANSI_N: 42, kVK_ANSI_O: 43, kVK_ANSI_P: 44,
        kVK_ANSI_Q: 45, kVK_ANSI_R: 46, kVK_ANSI_S: 47, kVK_ANSI_T: 48,
        kVK_ANSI_U: 49, kVK_ANSI_V: 50, kVK_ANSI_W: 51, kVK_ANSI_X: 52,
        kVK_ANSI_Y: 53, kVK_ANSI_Z: 54,
        kVK_ANSI_0: 7, kVK_ANSI_1: 8, kVK_ANSI_2: 9, kVK_ANSI_3: 10,
        kVK_ANSI_4: 11, kVK_ANSI_5: 12, kVK_ANSI_6: 13, kVK_ANSI_7: 14,
        kVK_ANSI_8: 15, kVK_ANSI_9: 16,
        kVK_ANSI_Grave: 68, kVK_ANSI_Minus: 69, kVK_ANSI_Equal: 70,
        kVK_ANSI_LeftBracket: 71, kVK_ANSI_RightBracket: 72, kVK_ANSI_Backslash: 73,
        kVK_ANSI_Semicolon: 74, kVK_ANSI_Quote: 75, kVK_ANSI_Slash: 76,
        kVK_ANSI_Comma: 55, kVK_ANSI_Period: 56,
        kVK_Tab: 61, kVK_Space: 62, kVK_Return: 66, kVK_Delete: 67,
        kVK_Escape: 111, kVK_ForwardDelete: 112, kVK_Help: 124,
        kVK_UpArrow: 19, kVK_DownArrow: 20, kVK_LeftArrow: 21, kVK_RightArrow: 22,
        kVK_PageUp: 92, kVK_PageDown: 93, kVK_Home: 122, kVK_End: 123,
        kVK_Shift: 59, kVK_RightShift: 60, kVK_Option: 57, kVK_RightOption: 58,
        kVK_Control: 113, kVK_RightControl: 114, kVK_Command: 117,
        kVK_RightCommand: 118, kVK_CapsLock: 115,
        kVK_F1: 131, kVK_F2: 132, kVK_F3: 133, kVK_F4: 134, kVK_F5: 135,
        kVK_F6: 136, kVK_F7: 137, kVK_F8: 138, kVK_F9: 139, kVK_F10: 140,
        kVK_F11: 141, kVK_F12: 142,
        kVK_ANSI_KeypadClear: 143, kVK_ANSI_Keypad0: 144, kVK_ANSI_Keypad1: 145,
        kVK_ANSI_Keypad2: 146, kVK_ANSI_Keypad3: 147, kVK_ANSI_Keypad4: 148,
        kVK_ANSI_Keypad5: 149, kVK_ANSI_Keypad6: 150, kVK_ANSI_Keypad7: 151,
        kVK_ANSI_Keypad8: 152, kVK_ANSI_Keypad9: 153, kVK_ANSI_KeypadDivide: 154,
        kVK_ANSI_KeypadMultiply: 155, kVK_ANSI_KeypadMinus: 156, kVK_ANSI_KeypadPlus: 157,
        kVK_ANSI_KeypadDecimal: 158, kVK_ANSI_KeypadEnter: 160, kVK_ANSI_KeypadEquals: 161,
        kVK_JIS_Yen: 216, kVK_JIS_Underscore: 217, kVK_JIS_KeypadComma: 159,
        kVK_JIS_Eisu: 212, kVK_JIS_Kana: 218
    ]
}
