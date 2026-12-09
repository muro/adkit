import Foundation
import ADCore
import ADTestSupport
import Testing

@Suite("ADCore")
struct ADCoreTests {
    @Test("KeyChord parses and renders Mac glyphs")
    func keyChordParsingAndGlyphs() {
        let chord = KeyChord.parse("Cmd+Shift+P")
        #expect(chord == KeyChord("p", modifiers: [.command, .shift]))
        #expect(chord?.displayString == "Cmd+Shift+P")
        #expect(chord?.glyphString == "⇧⌘P")

        let astChord = KeyChord.parse("Cmd+Opt+A")
        #expect(astChord?.glyphString == "⌥⌘A")

        let ret = KeyChord.parse("Shift+Return")
        #expect(ret?.glyphString == "⇧↩")

        #expect(KeyChord.parse("") == nil)
        #expect(KeyChord.parse("Cmd+Cmd+A") == nil)
    }

    @Test("MotionGate respects Reduce Motion and key repeat hold")
    func motionGateRules() {
        var gate = MotionGate(settingEnabled: true, reduceMotion: false)
        #expect(gate.allows(at: 1.0))

        gate.noteKey(isRepeat: true, at: 1.0)
        #expect(!gate.allows(at: 1.1))
        #expect(gate.allows(at: 1.3))

        gate.reduceMotion = true
        #expect(!gate.allows(at: 2.0))
    }

    @Test("TestSandbox blocks escaping root")
    func sandboxContainment() throws {
        let sandbox = try TestSandbox(prefix: "ADCoreUnit")
        defer { try? sandbox.cleanup() }
        let file = try sandbox.writeText("sub/test.txt", text: "hello")
        #expect(try String(contentsOf: file, encoding: .utf8) == "hello")

        let outside = sandbox.root.deletingLastPathComponent().appendingPathComponent("escape.txt")
        #expect(throws: SandboxError.self) {
            _ = try sandbox.checked(outside)
        }
    }

    @Test("BoundedLRU evicts least recently used entry and tracks stats")
    func boundedLRU() {
        var cache = BoundedLRU<String, Int>(capacity: 3)
        #expect(cache.capacity == 3)
        #expect(cache.count == 0)
        #expect(cache.peek("a") == nil)
        #expect(cache.hitCount == 0 && cache.missCount == 0)

        cache.insert(1, forKey: "a")
        cache.insert(2, forKey: "b")
        cache.insert(3, forKey: "c")
        #expect(cache.count == 3)

        // `peek` is non-mutating: does not update stats or recency.
        #expect(cache.peek("a") == 1)
        #expect(cache.hitCount == 0 && cache.missCount == 0)

        // `get` promotes `"a"` to MRU and increments `hitCount`.
        #expect(cache.get("a") == 1)
        #expect(cache.hitCount == 1 && cache.missCount == 0)

        // Peeking `"b"` must not stop `"b"` from being evicted next.
        #expect(cache.peek("b") == 2)
        #expect(cache.hitCount == 1 && cache.missCount == 0)

        // Inserting `"d"` at capacity 3 evicts `"b"` (the LRU entry).
        cache.insert(4, forKey: "d")
        #expect(cache.count == 3)
        #expect(cache.peek("b") == nil)
        #expect(cache.get("b") == nil)
        #expect(cache.hitCount == 1 && cache.missCount == 1)
        #expect(cache.peek("a") == 1)
        #expect(cache.peek("c") == 3)
        #expect(cache.peek("d") == 4)

        // Overwriting `"c"` updates its value and promotes it to MRU (making `"a"` LRU).
        cache.insert(30, forKey: "c")
        #expect(cache.count == 3)
        #expect(cache.peek("c") == 30)

        cache.insert(5, forKey: "e")
        #expect(cache.count == 3)
        #expect(cache.peek("a") == nil)
        #expect(cache.get("c") == 30)
        #expect(cache.hitCount == 2 && cache.missCount == 1)

        // `removeAll` clears entries and resets counters.
        cache.removeAll()
        #expect(cache.count == 0)
        #expect(cache.hitCount == 0 && cache.missCount == 0)
        #expect(cache.peek("c") == nil)
        #expect(cache.peek("d") == nil)
        #expect(cache.peek("e") == nil)

        cache.insert(99, forKey: "z")
        #expect(cache.count == 1)
        #expect(cache.get("z") == 99)
        #expect(cache.hitCount == 1 && cache.missCount == 0)

        // Zero and negative capacities clamp to 0; inserts are no-ops and gets record misses.
        var zero = BoundedLRU<String, Int>(capacity: 0)
        #expect(zero.capacity == 0)
        zero.insert(1, forKey: "a")
        #expect(zero.count == 0)
        #expect(zero.peek("a") == nil)
        #expect(zero.get("a") == nil)
        #expect(zero.hitCount == 0 && zero.missCount == 1)

        var negative = BoundedLRU<String, Int>(capacity: -4)
        #expect(negative.capacity == 0)
        negative.insert(1, forKey: "a")
        #expect(negative.count == 0)
        #expect(negative.get("a") == nil)
        #expect(negative.missCount == 1)
    }

    @Test("ResolvedKeymap resolves defaults, overrides, unbinds, glyphs, and conflicts")
    func resolvedKeymapRules() {
        enum TestAction: String, Hashable, Sendable {
            case nextHunk
            case prevHunk
            case find
            case reload
            case extra
            case unbound
        }

        let nextDefault = KeyChord("n")
        let nextAlt = KeyChord("Down", modifiers: [.option])
        let prevDefault = KeyChord("p")
        let findDefault = KeyChord("f", modifiers: [.command])
        let reloadDefault = KeyChord("r", modifiers: [.command])
        let sharedChord = KeyChord("k", modifiers: [.command])

        let defaults: [KeyBinding<TestAction>] = [
            KeyBinding(action: .nextHunk, chords: [nextDefault, nextAlt]),
            KeyBinding(action: .prevHunk, chords: [prevDefault]),
            KeyBinding(action: .find, chords: [findDefault]),
            KeyBinding(action: .reload, chords: [reloadDefault]),
        ]

        let overrides: [TestAction: [KeyChord]] = [
            .prevHunk: [sharedChord],
            .find: [sharedChord, findDefault],
            .reload: [],
            .extra: [KeyChord("e", modifiers: [.command, .shift])],
        ]

        let keymap = ResolvedKeymap(defaults: defaults, overrides: overrides)

        // Defaults preserved when not overridden.
        #expect(keymap.action(for: nextDefault) == .nextHunk)
        #expect(keymap.action(for: nextAlt) == .nextHunk)
        #expect(keymap.chords(for: .nextHunk) == [nextDefault, nextAlt])
        #expect(keymap.primaryChord(for: .nextHunk) == nextDefault)
        #expect(keymap.primaryGlyphString(for: .nextHunk) == "N")

        // Override replaces default chord; old default is no longer bound.
        #expect(keymap.action(for: prevDefault) == nil)
        #expect(keymap.chords(for: .prevHunk) == [sharedChord])
        #expect(keymap.primaryChord(for: .prevHunk) == sharedChord)
        #expect(keymap.primaryGlyphString(for: .prevHunk) == "⌘K")

        // Unbound via empty override array.
        #expect(keymap.action(for: reloadDefault) == nil)
        #expect(keymap.chords(for: .reload).isEmpty)
        #expect(keymap.primaryChord(for: .reload) == nil)
        #expect(keymap.primaryGlyphString(for: .reload) == "")

        // Extra override-only action is included.
        let extraChord = KeyChord("e", modifiers: [.command, .shift])
        #expect(keymap.action(for: extraChord) == .extra)
        #expect(keymap.chords(for: .extra) == [extraChord])
        #expect(keymap.primaryGlyphString(for: .extra) == "⇧⌘E")

        // Action missing from both defaults and overrides.
        #expect(keymap.chords(for: .unbound).isEmpty)
        #expect(keymap.primaryChord(for: .unbound) == nil)
        #expect(keymap.primaryGlyphString(for: .unbound) == "")

        // Conflicts keep deterministic order and first action wins lookup.
        #expect(keymap.conflicts == [
            KeymapConflict(chord: sharedChord, actions: [.prevHunk, .find]),
        ])
        #expect(keymap.action(for: sharedChord) == .prevHunk)
        #expect(keymap.action(for: findDefault) == .find)
    }
}
