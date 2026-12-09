import Foundation

public struct KeyBinding<Action: Hashable & Sendable>: Equatable, Hashable, Sendable {
    public let action: Action
    public let chords: [KeyChord]

    public init(action: Action, chords: [KeyChord]) {
        self.action = action
        self.chords = chords
    }
}

public struct KeymapConflict<Action: Hashable & Sendable>: Equatable, Sendable {
    public let chord: KeyChord
    public let actions: [Action]

    public init(chord: KeyChord, actions: [Action]) {
        self.chord = chord
        self.actions = actions
    }
}

public struct ResolvedKeymap<Action: Hashable & Sendable>: Sendable {
    public let conflicts: [KeymapConflict<Action>]
    private let actionByChord: [KeyChord: Action]
    private let chordsByAction: [Action: [KeyChord]]

    /// Resolves default bindings with optional user overrides (an empty array unbinds the action).
    public init(
        defaults: [KeyBinding<Action>],
        overrides: [Action: [KeyChord]] = [:]
    ) {
        var resolvedChordsByAction: [Action: [KeyChord]] = [:]
        var orderedActions: [Action] = []
        var seenActions: Set<Action> = []

        for binding in defaults {
            guard seenActions.insert(binding.action).inserted else { continue }
            let chords = overrides[binding.action] ?? binding.chords
            resolvedChordsByAction[binding.action] = chords
            orderedActions.append(binding.action)
        }

        // Sort extra override-only actions so resolution order stays deterministic across runs.
        let extraActions = overrides.keys
            .filter { !seenActions.contains($0) }
            .sorted { String(reflecting: $0) < String(reflecting: $1) }
        for action in extraActions {
            let chords = overrides[action] ?? []
            resolvedChordsByAction[action] = chords
            orderedActions.append(action)
        }

        var actionsByChord: [KeyChord: [Action]] = [:]
        var orderedChords: [KeyChord] = []
        for action in orderedActions {
            for chord in resolvedChordsByAction[action] ?? [] {
                if actionsByChord[chord] == nil {
                    orderedChords.append(chord)
                    actionsByChord[chord] = [action]
                } else if actionsByChord[chord]?.contains(action) == false {
                    actionsByChord[chord]?.append(action)
                }
            }
        }

        var lookup: [KeyChord: Action] = [:]
        var detectedConflicts: [KeymapConflict<Action>] = []
        for chord in orderedChords {
            guard let actions = actionsByChord[chord], let first = actions.first else { continue }
            lookup[chord] = first
            if actions.count > 1 {
                detectedConflicts.append(KeymapConflict(chord: chord, actions: actions))
            }
        }

        self.chordsByAction = resolvedChordsByAction
        self.actionByChord = lookup
        self.conflicts = detectedConflicts
    }

    public func action(for chord: KeyChord) -> Action? {
        actionByChord[chord]
    }

    public func chords(for action: Action) -> [KeyChord] {
        chordsByAction[action] ?? []
    }

    public func primaryChord(for action: Action) -> KeyChord? {
        chordsByAction[action]?.first
    }

    public func primaryGlyphString(for action: Action) -> String {
        primaryChord(for: action)?.glyphString ?? ""
    }
}
