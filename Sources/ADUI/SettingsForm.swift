import AppKit

/// A native, scrollable form with grouped rows and trailing controls.
@MainActor
public final class SettingsForm: NSScrollView {
    private let groups = NSStackView()

    public init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true

        let contents = FlippedView()
        contents.translatesAutoresizingMaskIntoConstraints = false
        documentView = contents
        groups.orientation = .vertical
        groups.alignment = .leading
        groups.spacing = 18
        groups.translatesAutoresizingMaskIntoConstraints = false
        contents.addSubview(groups)
        NSLayoutConstraint.activate([
            contents.widthAnchor.constraint(equalTo: contentView.widthAnchor),
            groups.leadingAnchor.constraint(equalTo: contents.leadingAnchor, constant: 20),
            groups.trailingAnchor.constraint(equalTo: contents.trailingAnchor, constant: -20),
            groups.topAnchor.constraint(equalTo: contents.topAnchor, constant: 16),
            groups.bottomAnchor.constraint(equalTo: contents.bottomAnchor, constant: -20),
        ])
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public func section(_ title: String, footnote: String? = nil) -> Section {
        let section = Section(title, footnote: footnote)
        groups.addArrangedSubview(section)
        section.widthAnchor.constraint(equalTo: groups.widthAnchor).isActive = true
        return section
    }

    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    @MainActor
    public final class Section: NSStackView {
        private let rows = NSStackView()
        private var handlers: [ObjectIdentifier: (NSControl) -> Void] = [:]

        fileprivate init(_ title: String, footnote: String?) {
            super.init(frame: .zero)
            orientation = .vertical
            alignment = .leading
            spacing = 7

            let heading = NSTextField(labelWithString: title)
            heading.font = .systemFont(ofSize: 13, weight: .semibold)
            addArrangedSubview(heading)

            let box = NSBox()
            box.boxType = .custom
            box.cornerRadius = 8
            box.borderWidth = 1
            box.borderColor = .separatorColor
            box.fillColor = .controlBackgroundColor
            box.contentViewMargins = .zero
            addArrangedSubview(box)
            box.widthAnchor.constraint(equalTo: widthAnchor).isActive = true

            rows.orientation = .vertical
            rows.alignment = .leading
            rows.spacing = 0
            rows.translatesAutoresizingMaskIntoConstraints = false
            if let contents = box.contentView {
                contents.addSubview(rows)
                NSLayoutConstraint.activate([
                    rows.leadingAnchor.constraint(equalTo: contents.leadingAnchor, constant: 12),
                    rows.trailingAnchor.constraint(equalTo: contents.trailingAnchor, constant: -12),
                    rows.topAnchor.constraint(equalTo: contents.topAnchor),
                    rows.bottomAnchor.constraint(equalTo: contents.bottomAnchor),
                ])
            }

            if let footnote {
                let note = NSTextField(wrappingLabelWithString: footnote)
                note.font = .systemFont(ofSize: 11)
                note.textColor = .secondaryLabelColor
                addArrangedSubview(note)
                note.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            }
        }

        public required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        public func row(_ title: String, control: NSView) {
            if !rows.arrangedSubviews.isEmpty {
                let separator = NSBox()
                separator.boxType = .separator
                rows.addArrangedSubview(separator)
                separator.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
            let label = NSTextField(labelWithString: title)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            control.setAccessibilityLabel(title)
            let spacer = NSView()
            let row = NSStackView(views: [label, spacer, control])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 10
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 38).isActive = true
            rows.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        }

        public func toggle(_ title: String, changed: @escaping (Bool) -> Void) -> NSSwitch {
            let control = NSSwitch()
            control.controlSize = .mini
            row(title, control: control)
            connect(control) { changed($0.state == .on) }
            return control
        }

        public func picker(_ title: String, choices: [String], changed: @escaping (Int) -> Void) -> NSPopUpButton {
            let control = NSPopUpButton()
            control.addItems(withTitles: choices)
            row(title, control: control)
            connect(control) { changed($0.indexOfSelectedItem) }
            return control
        }

        public func button(_ title: String, buttonTitle: String, pressed: @escaping () -> Void) {
            let control = NSButton(title: buttonTitle, target: nil, action: nil)
            control.bezelStyle = .rounded
            row(title, control: control)
            control.setAccessibilityLabel(buttonTitle)
            connect(control) { _ in pressed() }
        }

        public func field(_ title: String, width: CGFloat = 84, numeric: Bool = false,
                          changed: @escaping (String) -> Void) -> NSTextField {
            let control = NSTextField()
            control.widthAnchor.constraint(equalToConstant: width).isActive = true
            control.alignment = numeric ? .right : .natural
            control.usesSingleLineMode = true
            control.cell?.sendsActionOnEndEditing = true
            row(title, control: control)
            connect(control) { changed($0.stringValue) }
            return control
        }

        private func connect<T: NSControl>(_ control: T, change: @escaping (T) -> Void) {
            control.target = self
            control.action = #selector(controlChanged(_:))
            handlers[ObjectIdentifier(control)] = { [weak control] _ in
                if let control { change(control) }
            }
        }

        @objc private func controlChanged(_ control: NSControl) { handlers[ObjectIdentifier(control)]?(control) }
    }
}
