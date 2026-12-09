import AppKit

/// A search field with individually removable pills for the current query.
@MainActor
public final class FilterTokenStrip: NSView, NSSearchFieldDelegate {
    public var onQueryChange: ((String) -> Void)?
    public var onRemoveToken: ((Int) -> Void)?
    public var onAddSuggestedToken: (() -> Void)?

    private let field = NSSearchField()
    private let tokenScroll = NSScrollView()
    private let pills = NSStackView()

    public var text: String {
        get { field.stringValue }
        set { if field.stringValue != newValue { field.stringValue = newValue } }
    }

    public init(placeholder: String) {
        super.init(frame: .zero)
        field.placeholderString = placeholder
        field.delegate = self
        field.maximumRecents = 0
        field.controlSize = .small
        field.setAccessibilityLabel(placeholder)

        pills.orientation = .horizontal
        pills.spacing = 4
        tokenScroll.drawsBackground = false
        tokenScroll.documentView = pills
        tokenScroll.horizontalScrollElasticity = .allowed
        addSubview(field)
        addSubview(tokenScroll)
        tokenScroll.isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Use init(placeholder:)") }

    public var preferredHeight: CGFloat { tokenScroll.isHidden ? 24 : 49 }

    public func setTokens(_ titles: [String], suggestion: String? = nil) {
        for pill in pills.arrangedSubviews { pill.removeFromSuperview() }
        for (index, title) in titles.enumerated() {
            let button = NSButton(title: title, target: self, action: #selector(removeToken(_:)))
            button.tag = index
            button.bezelStyle = .recessed
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            button.imagePosition = .imageTrailing
            button.setAccessibilityLabel("Remove filter \(title)")
            pills.addArrangedSubview(button)
        }
        if let suggestion {
            let button = NSButton(title: suggestion, target: self, action: #selector(addSuggestedToken))
            button.bezelStyle = .recessed
            button.controlSize = .small
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.setAccessibilityLabel("Add filter \(suggestion)")
            pills.addArrangedSubview(button)
        }
        tokenScroll.isHidden = titles.isEmpty && suggestion == nil
        pills.frame.size = pills.fittingSize
        if tokenScroll.contentView.bounds.minX > max(0, pills.frame.width - bounds.width) {
            tokenScroll.contentView.scroll(to: .zero)
        }
        needsLayout = true
    }

    public override func layout() {
        super.layout()
        field.frame = CGRect(x: 0, y: max(0, bounds.height - 22), width: bounds.width, height: 22)
        tokenScroll.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 24)
    }

    public func controlTextDidChange(_ notification: Notification) {
        onQueryChange?(field.stringValue)
    }

    @objc private func removeToken(_ sender: NSButton) { onRemoveToken?(sender.tag) }
    @objc private func addSuggestedToken() { onAddSuggestedToken?() }
}
