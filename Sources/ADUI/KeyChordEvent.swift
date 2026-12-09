import AppKit
import ADCore

public extension KeyChord {
    /// Converts an AppKit key-down `NSEvent` into a `KeyChord`, returning `nil` if unmappable.
    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }

        let modifiers = KeyModifiers(nsModifierFlags: event.modifierFlags)

        if let specialKey = event.specialKey {
            if let keyName = Self.keyName(for: specialKey) {
                self.init(keyName, modifiers: modifiers)
                return
            }
            if (0xF700...0xF8FF).contains(specialKey.rawValue) {
                return nil
            }
        }

        guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else {
            return nil
        }

        switch chars {
        case "\t":
            self.init("Tab", modifiers: modifiers)
        case "\r", "\n":
            self.init("Return", modifiers: modifiers)
        case "\u{1b}":
            self.init("Escape", modifiers: modifiers)
        case "\u{7f}", "\u{08}":
            self.init("Backspace", modifiers: modifiers)
        case " ":
            self.init(" ", modifiers: modifiers)
        default:
            let scalars = chars.unicodeScalars
            guard scalars.count == 1, let scalar = scalars.first else { return nil }
            // Skip non-printable control scalars and AppKit function-key PUA range.
            if scalar.value < 0x20 || scalar.value == 0x7F || (0xF700...0xF8FF).contains(scalar.value) {
                return nil
            }
            self.init(String(scalar).lowercased(), modifiers: modifiers)
        }
    }

    /// Creates a synthetic AppKit `.keyDown` `NSEvent` for headless UI testing and scripts.
    func makeSyntheticKeyEvent(windowNumber: Int = 0, isARepeat: Bool = false) -> NSEvent? {
        let spec: (characters: String, charactersIgnoringModifiers: String, keyCode: UInt16)
        if let special = Self.syntheticSpecialSpec(for: key) {
            spec = special
        } else {
            let scalars = key.unicodeScalars
            guard scalars.count == 1 else { return nil }
            let base = key
            let shifted = modifiers.contains(.shift) ? base.uppercased() : base
            spec = (shifted, base, Self.ansiKeyCode(for: base) ?? 0)
        }

        return NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers.nsModifierFlags,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            characters: spec.characters,
            charactersIgnoringModifiers: spec.charactersIgnoringModifiers,
            isARepeat: isARepeat,
            keyCode: spec.keyCode
        )
    }

    private static func keyName(for specialKey: NSEvent.SpecialKey) -> String? {
        switch specialKey {
        case .upArrow: return "Up"
        case .downArrow: return "Down"
        case .leftArrow: return "Left"
        case .rightArrow: return "Right"
        case .pageUp: return "PageUp"
        case .pageDown: return "PageDown"
        case .home: return "Home"
        case .end: return "End"
        case .tab, .backTab: return "Tab"
        case .carriageReturn, .newline, .enter: return "Return"
        case .delete, .backspace: return "Backspace"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .f5: return "F5"
        case .f6: return "F6"
        case .f7: return "F7"
        case .f8: return "F8"
        case .f9: return "F9"
        case .f10: return "F10"
        case .f11: return "F11"
        case .f12: return "F12"
        default: return nil
        }
    }

    private static func syntheticSpecialSpec(
        for key: String
    ) -> (characters: String, charactersIgnoringModifiers: String, keyCode: UInt16)? {
        switch key.lowercased() {
        case "up":
            let s = String(NSEvent.SpecialKey.upArrow.unicodeScalar)
            return (s, s, 126)
        case "down":
            let s = String(NSEvent.SpecialKey.downArrow.unicodeScalar)
            return (s, s, 125)
        case "left":
            let s = String(NSEvent.SpecialKey.leftArrow.unicodeScalar)
            return (s, s, 123)
        case "right":
            let s = String(NSEvent.SpecialKey.rightArrow.unicodeScalar)
            return (s, s, 124)
        case "pageup":
            let s = String(NSEvent.SpecialKey.pageUp.unicodeScalar)
            return (s, s, 116)
        case "pagedown":
            let s = String(NSEvent.SpecialKey.pageDown.unicodeScalar)
            return (s, s, 121)
        case "home":
            let s = String(NSEvent.SpecialKey.home.unicodeScalar)
            return (s, s, 115)
        case "end":
            let s = String(NSEvent.SpecialKey.end.unicodeScalar)
            return (s, s, 119)
        case "tab":
            return ("\t", "\t", 48)
        case "return", "enter":
            return ("\r", "\r", 36)
        case "escape", "esc":
            return ("\u{1b}", "\u{1b}", 53)
        case "backspace":
            return ("\u{7f}", "\u{7f}", 51)
        case " ", "space":
            return (" ", " ", 49)
        case "f1":
            let s = String(NSEvent.SpecialKey.f1.unicodeScalar)
            return (s, s, 122)
        case "f2":
            let s = String(NSEvent.SpecialKey.f2.unicodeScalar)
            return (s, s, 120)
        case "f3":
            let s = String(NSEvent.SpecialKey.f3.unicodeScalar)
            return (s, s, 99)
        case "f4":
            let s = String(NSEvent.SpecialKey.f4.unicodeScalar)
            return (s, s, 118)
        case "f5":
            let s = String(NSEvent.SpecialKey.f5.unicodeScalar)
            return (s, s, 96)
        case "f6":
            let s = String(NSEvent.SpecialKey.f6.unicodeScalar)
            return (s, s, 97)
        case "f7":
            let s = String(NSEvent.SpecialKey.f7.unicodeScalar)
            return (s, s, 98)
        case "f8":
            let s = String(NSEvent.SpecialKey.f8.unicodeScalar)
            return (s, s, 100)
        case "f9":
            let s = String(NSEvent.SpecialKey.f9.unicodeScalar)
            return (s, s, 101)
        case "f10":
            let s = String(NSEvent.SpecialKey.f10.unicodeScalar)
            return (s, s, 109)
        case "f11":
            let s = String(NSEvent.SpecialKey.f11.unicodeScalar)
            return (s, s, 103)
        case "f12":
            let s = String(NSEvent.SpecialKey.f12.unicodeScalar)
            return (s, s, 111)
        default:
            return nil
        }
    }

    private static func ansiKeyCode(for key: String) -> UInt16? {
        Self.ansiKeyCodes[key]
    }

    private static let ansiKeyCodes: [String: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05,
        "z": 0x06, "x": 0x07, "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C,
        "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11,
        "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17,
        "=": 0x18, "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D,
        "]": 0x1E, "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23,
        "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29, "\\": 0x2A,
        ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
    ]
}

private extension KeyModifiers {
    init(nsModifierFlags flags: NSEvent.ModifierFlags) {
        let relevant = flags.intersection([.command, .shift, .option, .control])
        var result: KeyModifiers = []
        if relevant.contains(.command) { result.insert(.command) }
        if relevant.contains(.shift) { result.insert(.shift) }
        if relevant.contains(.option) { result.insert(.option) }
        if relevant.contains(.control) { result.insert(.control) }
        self = result
    }

    var nsModifierFlags: NSEvent.ModifierFlags {
        var result: NSEvent.ModifierFlags = []
        if contains(.command) { result.insert(.command) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.option) { result.insert(.option) }
        if contains(.control) { result.insert(.control) }
        return result
    }
}
