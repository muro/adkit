import AppKit

public final class PaneTabBar<ID: Hashable>: NSView {
    public struct Item: Equatable {
        public let id: ID
        public let title: String
        public let dirty: Bool

        public init(id: ID, title: String, dirty: Bool = false) {
            self.id = id
            self.title = title
            self.dirty = dirty
        }
    }

    public var onSelect: ((ID) -> Void)?
    public var onClose: ((ID) -> Void)?
    public var motion: PaneMotion?
    private var items: [Item] = []
    private var selected: ID?
    private var buttons: [(title: NSButton, close: NSButton)] = []
    private let selection = CAShapeLayer()
    public override var isFlipped: Bool { true }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        wantsLayer = true
        layer?.addSublayer(selection)
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(items: [Item], selected: ID?) {
        guard self.items != items || self.selected != selected else { return }
        let animate = self.selected != selected || self.items.count != items.count
        if self.items.map(\.id) != items.map(\.id) {
            for (title, close) in buttons { title.removeFromSuperview(); close.removeFromSuperview() }
            buttons = items.map { _ in
                let title = NSButton(title: "", target: self, action: #selector(selectTab(_:)))
                title.isBordered = false
                title.alignment = .left
                title.lineBreakMode = .byTruncatingMiddle
                let close = NSButton(title: "×", target: self, action: #selector(closeTab(_:)))
                close.isBordered = false
                close.font = .systemFont(ofSize: 15)
                addSubview(title)
                addSubview(close)
                return (title, close)
            }
        }
        self.items = items
        self.selected = selected
        for (index, item) in items.enumerated() {
            let (title, close) = buttons[index]
            title.tag = index
            title.title = item.dirty ? "●  \(item.title)" : item.title
            title.font = .systemFont(ofSize: 12, weight: item.id == selected ? .semibold : .regular)
            title.setAccessibilityRole(.radioButton)
            title.setAccessibilityValue(item.id == selected ? 1 : 0)
            close.tag = index
            close.setAccessibilityLabel("Close \(item.title)")
        }
        positionTabs()
        if animate {
            motion?.animate(selection, effects: [PaneMotion.effect("opacity", from: 0.5, to: 1)], duration: 0.09)
        }
        needsDisplay = true
    }

    public override func layout() {
        super.layout()
        positionTabs()
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        positionTabs()
        needsDisplay = true
    }

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1).fill()
    }

    private func positionTabs() {
        let width = max(1, min(240, (bounds.width - 16) / CGFloat(max(1, items.count))))
        for (index, controls) in buttons.enumerated() {
            let x = 8 + CGFloat(index) * width
            let closeWidth: CGFloat = width >= 48 ? 26 : 0
            controls.title.frame = NSRect(x: x + 10, y: 3, width: max(0, width - 10 - closeWidth), height: 25)
            controls.close.frame = NSRect(x: x + width - closeWidth, y: 3, width: closeWidth, height: 25)
            controls.close.isHidden = closeWidth == 0
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let index = items.firstIndex(where: { $0.id == selected }) {
            let x = 8 + CGFloat(index) * width
            let y = bounds.height
            let path = CGMutablePath()
            path.move(to: CGPoint(x: x - 7, y: y))
            path.addQuadCurve(to: CGPoint(x: x, y: y - 8), control: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x, y: 9))
            path.addQuadCurve(to: CGPoint(x: x + 7, y: 2), control: CGPoint(x: x, y: 2))
            path.addLine(to: CGPoint(x: x + width - 7, y: 2))
            path.addQuadCurve(to: CGPoint(x: x + width, y: 9), control: CGPoint(x: x + width, y: 2))
            path.addLine(to: CGPoint(x: x + width, y: y - 8))
            path.addQuadCurve(to: CGPoint(x: x + width + 7, y: y), control: CGPoint(x: x + width, y: y))
            path.closeSubpath()
            selection.frame = bounds
            selection.path = path
            effectiveAppearance.performAsCurrentDrawingAppearance {
                selection.fillColor = NSColor.controlBackgroundColor.cgColor
                selection.strokeColor = NSColor.separatorColor.cgColor
            }
        } else {
            selection.path = nil
        }
        CATransaction.commit()
    }

    @objc private func selectTab(_ button: NSButton) { onSelect?(items[button.tag].id) }
    @objc private func closeTab(_ button: NSButton) { onClose?(items[button.tag].id) }
}
