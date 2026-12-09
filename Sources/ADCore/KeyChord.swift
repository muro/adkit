import Foundation

public struct KeyModifiers: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    public static let command = KeyModifiers(rawValue: 1 << 0)
    public static let shift = KeyModifiers(rawValue: 1 << 1)
    public static let option = KeyModifiers(rawValue: 1 << 2)
    public static let control = KeyModifiers(rawValue: 1 << 3)
}

public struct KeyChord: Hashable, Codable, Sendable {
    public let key: String
    public let modifiers: KeyModifiers

    public init(_ key: String, modifiers: KeyModifiers = []) {
        self.key = key.lowercased()
        self.modifiers = modifiers
    }

    private static let specialKeys: [String: String] = [
        "return": "Return", "enter": "Return",
        "tab": "Tab",
        "escape": "Escape", "esc": "Escape",
        "backspace": "Backspace",
        "space": " ", " ": " ",
        "up": "Up", "down": "Down", "left": "Left", "right": "Right",
        "pageup": "PageUp", "pagedown": "PageDown",
        "home": "Home", "end": "End",
        "f1": "F1", "f2": "F2", "f3": "F3", "f4": "F4",
        "f5": "F5", "f6": "F6", "f7": "F7", "f8": "F8",
        "f9": "F9", "f10": "F10", "f11": "F11", "f12": "F12",
    ]

    private static let glyphKeys: [String: String] = [
        "Return": "↩", "Tab": "⇥", "Escape": "esc", "Backspace": "⌫", " ": "Space",
        "Up": "↑", "Down": "↓", "Left": "←", "Right": "→",
        "PageUp": "⇞", "PageDown": "⇟", "Home": "↖", "End": "↘",
    ]

    /// Parses chords such as `Cmd+Shift+P`, `Cmd+Opt+A`, `Shift+Space`, or `F5`.
    public static func parse(_ raw: String) -> KeyChord? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        var tokens: [String] = []
        var current = ""
        let chars = Array(trimmed)
        for (i, ch) in chars.enumerated() {
            if ch == "+" {
                if current.isEmpty && i == chars.count - 1 {
                    tokens.append("+")
                } else if !current.isEmpty {
                    tokens.append(current)
                    current = ""
                } else {
                    return nil
                }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        guard let rawKey = tokens.popLast(), !rawKey.isEmpty else { return nil }

        var modifiers: KeyModifiers = []
        for mod in tokens {
            let flag: KeyModifiers
            switch mod.lowercased() {
            case "cmd", "command": flag = .command
            case "shift": flag = .shift
            case "opt", "option", "alt": flag = .option
            case "ctrl", "control": flag = .control
            default: return nil
            }
            if modifiers.contains(flag) { return nil }
            modifiers.insert(flag)
        }

        if let special = specialKeys[rawKey.lowercased()] {
            return KeyChord(special, modifiers: modifiers)
        }
        guard rawKey.count == 1 else { return nil }
        return KeyChord(rawKey, modifiers: modifiers)
    }

    /// Readable text form stored in TOML settings files.
    public var displayString: String {
        var parts: [String] = []
        if modifiers.contains(.command) { parts.append("Cmd") }
        if modifiers.contains(.control) { parts.append("Ctrl") }
        if modifiers.contains(.option) { parts.append("Opt") }
        if modifiers.contains(.shift) { parts.append("Shift") }
        let keyLabel: String
        if key == " " {
            keyLabel = "Space"
        } else if let special = Self.specialKeys[key.lowercased()] {
            keyLabel = special
        } else if key.count == 1 {
            keyLabel = key.uppercased()
        } else {
            keyLabel = key
        }
        parts.append(keyLabel)
        return parts.joined(separator: "+")
    }

    /// Mac menu glyph order (⌃⌥⇧⌘) for display in UI chrome.
    public var glyphString: String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        let standard = Self.specialKeys[key.lowercased()] ?? key
        if let glyph = Self.glyphKeys[standard] {
            result += glyph
        } else {
            result += standard.count == 1 ? standard.uppercased() : standard
        }
        return result
    }
}
