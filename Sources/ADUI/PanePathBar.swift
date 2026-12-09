import AppKit
import CoreText

public final class PanePathBar: NSView {
    public struct Item: Equatable {
        public var title: String
        public var path: [String]
        public var badges: [String]
        public var mismatch: Bool
        public var dirty: Bool
        public var readOnly: Bool

        public init(title: String, path: [String] = [], badges: [String] = [],
                    mismatch: Bool = false, dirty: Bool = false, readOnly: Bool = false) {
            self.title = title
            self.path = path
            self.badges = badges
            self.mismatch = mismatch
            self.dirty = dirty
            self.readOnly = readOnly
        }
    }

    public var items: [Item] = [] { didSet { needsDisplay = true } }
    public var columns: [NSRect] = [] { didSet { updateFocus(); needsDisplay = true } }
    public var activeIndex: Int? { didSet { updateFocus(animate: oldValue != activeIndex && oldValue != nil) } }
    public var motion: PaneMotion?
    public var onSelect: ((Int) -> Void)?
    private let focus = CALayer()
    private lazy var fileIcon: NSImage? = {
        let size = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        let color = NSImage.SymbolConfiguration(paletteColors: [.secondaryLabelColor])
        return NSImage(systemSymbolName: "doc", accessibilityDescription: nil)?
            .withSymbolConfiguration(size.applying(color))
    }()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
        wantsLayer = true
        layer?.addSublayer(focus)
        focus.isHidden = true
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let index = columns.firstIndex(where: { $0.contains(point) }) { onSelect?(index) }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateFocus()
        needsDisplay = true
    }

    private func updateFocus(animate: Bool = false) {
        let previous = focus.position
        let column = activeIndex.flatMap { columns.indices.contains($0) ? columns[$0] : nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        focus.isHidden = column == nil
        if let column { focus.frame = CGRect(x: column.minX, y: 0, width: column.width, height: 2) }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            focus.backgroundColor = NSColor.controlAccentColor.cgColor
        }
        CATransaction.commit()
        if animate, column != nil, previous != focus.position {
            motion?.animate(focus, effects: [PaneMotion.effect("position", from: previous, to: focus.position)],
                            duration: 0.10)
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.intersection(bounds).fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
        for (item, column) in zip(items, columns) { draw(item, in: column, context: ctx) }
    }

    private func draw(_ item: Item, in column: NSRect, context: CGContext) {
        guard column.width > 36 else { return }
        context.saveGState()
        context.clip(to: column)
        context.textMatrix = .identity
        defer { context.restoreGState() }
        let y = column.midY
        var x = column.minX + 11
        var end = column.maxX - 10
        if let icon = fileIcon {
            icon.draw(in: NSRect(x: x, y: y - 7, width: 13, height: 14))
            x += 19
        }
        if item.dirty {
            NSColor.controlAccentColor.setFill()
            NSBezierPath(ovalIn: NSRect(x: x, y: y - 3, width: 6, height: 6)).fill()
            x += 11
        }
        let badges = item.readOnly ? ["RO"] + item.badges : item.badges
        for badge in badges.reversed() {
            let color: NSColor = item.mismatch && badge != "RO" ? .systemOrange : .secondaryLabelColor
            let text = line(badge, font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), color: color)
            let width = CGFloat(CTLineGetTypographicBounds(text, nil, nil, nil)) + 12
            guard end - width > x + 24 else { continue }
            color.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: NSRect(x: end - width, y: y - 8, width: width, height: 16),
                         xRadius: 4, yRadius: 4).fill()
            context.textPosition = CGPoint(x: end - width + 6, y: y - 4)
            CTLineDraw(text, context)
            end -= width + 6
        }
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let breadcrumb = NSMutableAttributedString()
        if !item.path.isEmpty {
            breadcrumb.append(NSAttributedString(string: item.path.joined(separator: " › ") + " › ",
                                                 attributes: [.font: NSFont.systemFont(ofSize: 12),
                                                              .foregroundColor: NSColor.secondaryLabelColor]))
        }
        breadcrumb.append(NSAttributedString(string: item.title, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        guard end > x else { return }
        let title = CTLineCreateWithAttributedString(breadcrumb)
        let token = line("…", font: font, color: .secondaryLabelColor)
        let visible = CTLineCreateTruncatedLine(title, Double(end - x), .middle, token) ?? title
        context.clip(to: NSRect(x: x, y: 0, width: end - x, height: bounds.height))
        context.textPosition = CGPoint(x: x, y: y - 4)
        CTLineDraw(visible, context)
    }

    private func line(_ text: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color]))
    }
}
