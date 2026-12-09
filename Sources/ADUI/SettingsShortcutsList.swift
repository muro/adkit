import AppKit
import ADCore

/// Displays and records shortcuts for an app's action catalog.
@MainActor
public final class SettingsShortcutsList<Action: Hashable & Sendable>: NSView {
    public struct Row {
        public let action: Action
        public let title: String
        public let category: String

        public init(action: Action, title: String, category: String) {
            self.action = action
            self.title = title
            self.category = category
        }
    }

    private var buttons: [Action: ShortcutRecorder] = [:]
    public var onChange: ((Action, [KeyChord]) -> Void)?
    public var onReset: (() -> Void)?

    public init(rows: [Row]) {
        super.init(frame: .zero)
        let form = SettingsForm()
        let reset = NSButton(title: "Reset to Defaults", target: self, action: #selector(resetShortcuts))
        let footer = NSView()
        reset.translatesAutoresizingMaskIntoConstraints = false
        footer.addSubview(reset)
        let stack = NSStackView(views: [form, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            form.widthAnchor.constraint(equalTo: stack.widthAnchor),
            footer.widthAnchor.constraint(equalTo: stack.widthAnchor),
            reset.trailingAnchor.constraint(equalTo: footer.trailingAnchor, constant: -20),
            reset.topAnchor.constraint(equalTo: footer.topAnchor, constant: 8),
            reset.bottomAnchor.constraint(equalTo: footer.bottomAnchor, constant: -14),
        ])
        var sections: [String: SettingsForm.Section] = [:]
        for row in rows {
            let section: SettingsForm.Section
            if let existing = sections[row.category] {
                section = existing
            } else {
                section = form.section(row.category)
                sections[row.category] = section
            }
            let button = ShortcutRecorder()
            button.onRecord = { [weak self] chords in self?.onChange?(row.action, chords) }
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 108).isActive = true
            section.row(row.title, control: button)
            buttons[row.action] = button
        }
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public func apply(_ keymap: ResolvedKeymap<Action>) {
        let conflicts = Set(keymap.conflicts.flatMap(\.actions))
        for (action, button) in buttons {
            button.show(chords: keymap.chords(for: action), conflict: conflicts.contains(action))
        }
    }

    @objc private func resetShortcuts() { onReset?() }
}

@MainActor
private final class ShortcutRecorder: NSButton {
    var onRecord: (([KeyChord]) -> Void)?
    private var recording = false
    private var display = "Unassigned"

    init() {
        super.init(frame: .zero)
        title = display
        bezelStyle = .rounded
        controlSize = .small
        wantsLayer = true
        target = self
        action = #selector(record)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func show(chords: [KeyChord], conflict: Bool) {
        display = chords.isEmpty ? "Unassigned" : chords.map(\.glyphString).joined(separator: "   ")
        if !recording { title = display }
        layer?.borderWidth = conflict ? 1.5 : 0
        layer?.cornerRadius = 6
        layer?.borderColor = NSColor.systemRed.cgColor
        toolTip = conflict ? "This shortcut is also assigned to another action." : "Click to record a shortcut."
    }

    @objc private func record() {
        window?.makeFirstResponder(self)
        recording = true
        title = "Press shortcut"
        toolTip = "Press Escape to cancel or Delete to clear."
    }

    override func resignFirstResponder() -> Bool {
        stopRecording()
        return super.resignFirstResponder()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        guard !event.isARepeat, let chord = KeyChord(event: event) else { return }
        stopRecording()
        if chord.modifiers.isEmpty, chord.key == "escape" { return }
        let cleared = chord.modifiers.isEmpty && chord.key == "backspace"
        onRecord?(cleared ? [] : [chord])
    }

    private func stopRecording() {
        recording = false
        title = display
    }
}
