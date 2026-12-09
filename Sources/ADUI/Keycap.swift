import AppKit

public final class Keycap: NSTextField {
    public init(_ glyphs: String) {
        super.init(frame: .zero)
        stringValue = glyphs
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .center
        font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        textColor = .secondaryLabelColor
        wantsLayer = true
        layer?.cornerRadius = 4
        layer?.borderWidth = 1
        updateBorder()
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override var intrinsicContentSize: NSSize {
        NSSize(width: max(20, super.intrinsicContentSize.width + 10), height: 20)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
}
