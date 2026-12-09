import AppKit

public final class OverlayCard: NSView {
    public let body = NSView()
    private let surface = NSView()
    private let usesOpaqueBackground: Bool
    private let titleLabel: NSTextField
    private let footer: NSStackView
    public override var isFlipped: Bool { true }
    public override var acceptsFirstResponder: Bool { true }

    public init(title: String, size: NSSize, shortcuts: [(String, String)], opaque: Bool = false) {
        usesOpaqueBackground = opaque
        titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        let hints = shortcuts.map { glyph, title in
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            let pair = NSStackView(views: [Keycap(glyph), label])
            pair.spacing = 5
            return pair
        }
        footer = NSStackView(views: hints)
        footer.spacing = 14
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true

        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        if opaque {
            surface.wantsLayer = true
            addSubview(surface)
            updateOpaqueColor()
        } else if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: bounds)
            glass.cornerRadius = 16
            glass.contentView = surface
            addSubview(glass)
        } else {
            let material = NSVisualEffectView(frame: bounds)
            material.material = .popover
            material.blendingMode = .withinWindow
            material.state = .active
            material.addSubview(surface)
            addSubview(material)
        }
        subviews.first?.frame = bounds
        subviews.first?.autoresizingMask = [.width, .height]
        surface.addSubview(titleLabel)
        surface.addSubview(body)
        surface.addSubview(footer)
        titleLabel.frame = NSRect(x: 18, y: size.height - 42, width: size.width - 36, height: 24)
        let bodyBottom: CGFloat = shortcuts.isEmpty ? 16 : 45
        body.frame = NSRect(x: 18, y: bodyBottom, width: size.width - 36, height: size.height - 51 - bodyBottom)
        footer.frame = NSRect(x: 18, y: 14, width: size.width - 36, height: 22)
        footer.distribution = .gravityAreas
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateOpaqueColor()
    }

    private func updateOpaqueColor() {
        guard usesOpaqueBackground else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            surface.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        }
    }

    public override func mouseDown(with event: NSEvent) {}

    public func animateOpen(using motion: PaneMotion) {
        guard let layer else { return }
        motion.animate(layer, effects: [
            PaneMotion.effect("opacity", from: 0.6, to: 1),
            PaneMotion.effect("transform.scale", from: 0.96, to: 1),
        ], duration: 0.09)
    }
}
