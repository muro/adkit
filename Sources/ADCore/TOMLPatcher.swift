import Foundation

/// Reads the settings types understood by ADCore and edits their value spans in place.
/// Unsupported values remain in the source, along with comments and whitespace.
public struct TOMLPatcher: Sendable {
    public struct Key: Hashable, Sendable {
        public let section: String?
        public let name: String

        public init(_ name: String, section: String? = nil) {
            self.section = section
            self.name = name
        }
    }

    public enum Value: Equatable, Sendable {
        case string(String)
        case integer(Int)
        case double(Double)
        case bool(Bool)
        case strings([String])

        fileprivate var encoded: String {
            switch self {
            case .string(let value): TOMLPatcher.quote(value)
            case .integer(let value): String(value)
            case .double(let value): String(value)
            case .bool(let value): String(value)
            case .strings(let values): "[" + values.map(TOMLPatcher.quote).joined(separator: ", ") + "]"
            }
        }
    }

    private struct Entry {
        let range: Range<String.Index>
        let value: Value?
        let arrayTokens: [Range<String.Index>]
    }

    private struct Insertion {
        let index: String.Index
        let keyPrefix: String
    }

    public let source: String
    private let entries: [Key: Entry]
    private let insertions: [String: Insertion]
    private let newline: String

    public init(_ source: String = "") {
        self.source = source
        var reader = Reader(source)
        let document = reader.document()
        entries = document.entries
        insertions = document.insertions
        newline = source.utf8.firstIndex(of: 10).map {
            $0 != source.utf8.startIndex && source.utf8[source.utf8.index(before: $0)] == 13
        } == true ? "\r\n" : "\n"
    }

    public subscript(_ key: Key) -> Value? { entries[key]?.value }

    public var values: [Key: Value] { entries.compactMapValues(\.value) }

    public func contains(_ key: Key) -> Bool { entries[key] != nil }

    public func patching(_ changes: [Key: Value]) -> String {
        let keys = changes.keys.sorted { ($0.section ?? "", $0.name) < ($1.section ?? "", $1.name) }
        var edits: [(Range<String.Index>, String)] = []
        var additions: [String: [String]] = [:]
        var inserted: [String.Index: String] = [:]
        for key in keys {
            let value = changes[key]!
            guard let entry = entries[key] else {
                let section = key.section ?? ""
                let prefix = insertions[section]?.keyPrefix ?? ""
                additions[section, default: []].append("\(prefix)\(Self.keyName(key.name)) = \(value.encoded)")
                continue
            }
            guard entry.value != value else { continue }
            if case .strings = entry.value, source[entry.range].contains(where: \.isNewline) {
                if case .strings(let strings) = value {
                    edits += arrayEdits(entry, strings: strings)
                } else {
                    var trivia = ""
                    var start = source.unicodeScalars.index(after: entry.range.lowerBound)
                    for token in entry.arrayTokens {
                        trivia += source[start..<token.lowerBound]
                        start = token.upperBound
                    }
                    let close = source.unicodeScalars.index(before: entry.range.upperBound)
                    trivia += source[start..<close]
                    if trivia.contains("#") {
                        let afterLine = source.unicodeScalars[entry.range.upperBound...].firstIndex(of: "\n")
                            .map { source.unicodeScalars.index(after: $0) } ?? source.endIndex
                        let lineBreak = afterLine == source.endIndex && source.last?.isNewline != true ? newline : ""
                        inserted[afterLine, default: lineBreak] += trivia + (trivia.last?.isNewline == true ? "" : newline)
                    }
                    edits.append((entry.range, value.encoded))
                }
            } else {
                edits.append((entry.range, value.encoded))
            }
        }

        for section in additions.keys.sorted() {
            let lines = additions[section]!.joined(separator: newline) + newline
            if let insertion = insertions[section] {
                let index = insertion.index
                let needsBreak = index > source.startIndex && !source[source.index(before: index)].isNewline
                inserted[index, default: needsBreak ? newline : ""] += lines
            } else {
                let end = source.endIndex
                if inserted[end] == nil { inserted[end] = source.isEmpty || source.last?.isNewline == true ? "" : newline }
                if !source.isEmpty || !inserted[end]!.isEmpty { inserted[end]! += newline }
                inserted[end]! += "[\(section)]" + newline + lines
            }
        }
        edits += inserted.map { ($0.key..<$0.key, $0.value) }
        var output = ""
        var cursor = source.startIndex
        for (range, replacement) in edits.sorted(by: { ($0.0.lowerBound, $0.0.upperBound) < ($1.0.lowerBound, $1.0.upperBound) }) {
            output += source[cursor..<range.lowerBound]
            output += replacement
            cursor = range.upperBound
        }
        output += source[cursor...]
        return output
    }

    private func arrayEdits(_ entry: Entry, strings: [String]) -> [(Range<String.Index>, String)] {
        let values = strings.map(Self.quote)
        let count = (entry.arrayTokens.count + 1) / 2
        var edits: [(Range<String.Index>, String)] = []
        for (index, range) in entry.arrayTokens.enumerated() {
            let element = index / 2
            if index.isMultiple(of: 2) {
                var replacement = element < values.count ? values[element] : ""
                if element == count - 1, values.count > count {
                    replacement += ", " + values[count...].joined(separator: ", ")
                }
                edits.append((range, replacement))
            } else if element >= values.count {
                edits.append((range, ""))
            }
        }
        if count == 0, !values.isEmpty {
            let start = source.unicodeScalars.index(after: entry.range.lowerBound)
            edits.append((start..<start, values.joined(separator: ", ")))
        }
        return edits
    }

    private static func keyName(_ name: String) -> String {
        let bare = !name.isEmpty && name.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
        return bare ? name : quote(name)
    }

    private static func quote(_ value: String) -> String {
        var output = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": output += "\\\""
            case "\\": output += "\\\\"
            case "\n": output += "\\n"
            case "\r": output += "\\r"
            case "\t": output += "\\t"
            case "\u{0}"..."\u{1f}", "\u{7f}": output += String(format: "\\u%04X", scalar.value)
            default: output.unicodeScalars.append(scalar)
            }
        }
        return output + "\""
    }

    private struct Reader {
        let source: String
        var index: String.Index
        var scalar: Unicode.Scalar? { index == source.endIndex ? nil : source.unicodeScalars[index] }

        init(_ source: String) {
            self.source = source
            index = source.startIndex
            if scalar == "\u{feff}" { advance() }
        }

        mutating func advance() { source.unicodeScalars.formIndex(after: &index) }

        mutating func eat(_ character: Unicode.Scalar) -> Bool {
            guard scalar == character else { return false }
            advance()
            return true
        }

        mutating func horizontalSpace() {
            while scalar == " " || scalar == "\t" { advance() }
        }

        mutating func endOfLine() {
            while let scalar, scalar != "\n" { advance() }
        }

        mutating func arraySpace() {
            while let scalar {
                if scalar == "#" { endOfLine() }
                else if scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r" { advance() }
                else { break }
            }
        }

        mutating func document() -> (entries: [Key: Entry], insertions: [String: Insertion]) {
            var entries: [Key: Entry] = [:]
            var insertions = ["": Insertion(index: index, keyPrefix: "")]
            var section: String? = ""
            while scalar != nil {
                horizontalSpace()
                if eat("[") {
                    let isArrayTable = eat("[")
                    let name = keyPath()
                    if eat("]"), let name, !isArrayTable {
                        section = name.map(TOMLPatcher.keyName).joined(separator: ".")
                    } else {
                        section = nil
                    }
                    endOfLine()
                    _ = eat("\n")
                    if let section { insertions[section] = Insertion(index: index, keyPrefix: "") }
                    continue
                }
                if let path = keyPath(), eat("=") {
                    horizontalSpace()
                    let start = index
                    let (value, tokens) = readValue()
                    let end = index
                    horizontalSpace()
                    let trailingIsValid = scalar == nil || scalar == "#" || scalar == "\r" || scalar == "\n"
                    endOfLine()
                    _ = eat("\n")
                    if let section, start < end {
                        let prefixes = path.dropLast().map(TOMLPatcher.keyName)
                        let prefix = prefixes.joined(separator: ".")
                        let table = [section, prefix].filter { !$0.isEmpty }.joined(separator: ".")
                        let key = Key(path.last!, section: table.isEmpty ? nil : table)
                        entries[key] = Entry(range: start..<end, value: trailingIsValid ? value : nil, arrayTokens: tokens)
                        insertions[section] = Insertion(index: index, keyPrefix: "")
                        for length in 1..<(prefixes.count + 1) {
                            let dotted = prefixes.prefix(length).joined(separator: ".")
                            let nested = section.isEmpty ? dotted : section + "." + dotted
                            insertions[nested] = Insertion(index: index, keyPrefix: dotted + ".")
                        }
                    }
                } else {
                    endOfLine()
                    _ = eat("\n")
                }
            }
            return (entries, insertions)
        }

        mutating func keyPath() -> [String]? {
            var parts: [String] = []
            repeat {
                horizontalSpace()
                if scalar == "\"" || scalar == "'" {
                    guard let part = quotedString() else { return nil }
                    parts.append(part)
                } else {
                    let start = index
                    while let value = scalar?.value, (48...57).contains(value) || (65...90).contains(value)
                        || (97...122).contains(value) || value == 45 || value == 95 { advance() }
                    guard start != index else { return nil }
                    parts.append(String(source[start..<index]))
                }
                horizontalSpace()
            } while eat(".")
            return parts
        }

        mutating func readValue() -> (Value?, [Range<String.Index>]) {
            if scalar == "\"" || scalar == "'" {
                return (quotedString().map(Value.string), [])
            }
            if eat("[") { return stringArray() }
            if eat("{") {
                skipContainer(closing: "}")
                return (nil, [])
            }
            let start = index
            var end = index
            while let scalar, scalar != "#", scalar != "\r", scalar != "\n" {
                advance()
                if scalar != " " && scalar != "\t" { end = index }
            }
            index = end
            let token = String(source[start..<end])
            switch token {
            case "true": return (.bool(true), [])
            case "false": return (.bool(false), [])
            default: return (Self.number(token), [])
            }
        }

        static func number(_ token: String) -> Value? {
            let compact = token.replacingOccurrences(of: "_", with: "")
            for (prefix, radix) in [("0x", 16), ("0o", 8), ("0b", 2)] where compact.hasPrefix(prefix) {
                return Int(compact.dropFirst(2), radix: radix).map(Value.integer)
            }
            if let integer = Int(compact) { return .integer(integer) }
            if let double = Double(compact), double.isFinite, compact.contains(where: { ".eE".contains($0) }) {
                return .double(double)
            }
            return nil
        }

        mutating func stringArray() -> (Value?, [Range<String.Index>]) {
            var values: [String] = []
            var ranges: [Range<String.Index>] = []
            arraySpace()
            while !eat("]") {
                let start = index
                guard scalar == "\"" || scalar == "'", let value = quotedString() else {
                    skipContainer(closing: "]")
                    return (nil, [])
                }
                values.append(value)
                ranges.append(start..<index)
                arraySpace()
                let comma = index
                if eat(",") {
                    ranges.append(comma..<index)
                    arraySpace()
                } else {
                    if eat("]") { break }
                    skipContainer(closing: "]")
                    return (nil, [])
                }
            }
            return (.strings(values), ranges)
        }

        mutating func skipContainer(closing: Unicode.Scalar) {
            var closings = [closing]
            while let scalar, let last = closings.last {
                switch scalar {
                case "\"", "'": _ = quotedString()
                case "#": endOfLine()
                case "[": closings.append("]"); advance()
                case "{": closings.append("}"); advance()
                case last: closings.removeLast(); advance()
                default: advance()
                }
            }
        }

        mutating func quotedString() -> String? {
            guard let quote = scalar else { return nil }
            advance()
            var multiline = false
            if eat(quote) {
                if !eat(quote) { return "" }
                multiline = true
                if eat("\r") { _ = eat("\n") } else { _ = eat("\n") }
            }
            var output = ""
            var valid = true
            while let scalar, multiline || (scalar != "\n" && scalar != "\r") {
                advance()
                if scalar == quote {
                    if !multiline { return valid ? output : nil }
                    let afterQuote = index
                    if eat(quote), eat(quote) {
                        for _ in 0..<2 where eat(quote) { output.unicodeScalars.append(quote) }
                        return valid ? output : nil
                    }
                    index = afterQuote
                } else if scalar == "\\", quote == "\"" {
                    if multiline, self.scalar == "\n" || self.scalar == "\r" || self.scalar == " " || self.scalar == "\t" {
                        horizontalSpace()
                        if eat("\r") { _ = eat("\n") }
                        else if !eat("\n") { valid = false }
                        while let next = self.scalar, next == "\r" || next == "\n" || next == " " || next == "\t" {
                            advance()
                        }
                        continue
                    }
                    if let escaped = escapeScalar() { output.unicodeScalars.append(escaped) }
                    else { valid = false }
                    continue
                }
                output.unicodeScalars.append(scalar)
            }
            return nil
        }

        mutating func escapeScalar() -> Unicode.Scalar? {
            guard let escaped = scalar, escaped != "\n", escaped != "\r" else { return nil }
            advance()
            switch escaped {
            case "b": return "\u{8}"
            case "t": return "\t"
            case "n": return "\n"
            case "f": return "\u{c}"
            case "r": return "\r"
            case "\"", "\\": return escaped
            case "u", "U":
                var value: UInt32 = 0
                for _ in 0..<(escaped == "u" ? 4 : 8) {
                    guard let scalar, let digit = UInt32(String(scalar), radix: 16) else { return nil }
                    advance()
                    value = value * 16 + digit
                }
                return Unicode.Scalar(value)
            default: return nil
            }
        }
    }
}
