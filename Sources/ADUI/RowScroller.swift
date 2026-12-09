import AppKit

/// Connects a native scrollbar to a custom-drawn view that renders rows on one surface.
@MainActor
public final class RowScroller: NSScroller {
    public override class var isCompatibleWithOverlayScrollers: Bool { true }

    private var firstRow = 0
    private var lastFirstRow = 0
    private var pageSize = 1
    public var onScroll: ((Int) -> Void)?
    public var onWheel: ((NSEvent) -> Void)?
    public var onTrackingEnded: (() -> Void)?
    public private(set) var isTrackingKnob = false

    public override init(frame: NSRect) {
        super.init(frame: frame)
        target = self
        action = #selector(scrollPart(_:))
        controlSize = .small
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    public func update(firstRow: Int, pageSize: Int, totalRows: Int) {
        self.pageSize = max(1, pageSize)
        lastFirstRow = max(0, totalRows - self.pageSize)
        self.firstRow = min(max(0, firstRow), lastFirstRow)
        isEnabled = lastFirstRow > 0
        knobProportion = totalRows == 0 ? 1 : min(1, CGFloat(self.pageSize) / CGFloat(totalRows))
        doubleValue = lastFirstRow == 0 ? 0 : Double(self.firstRow) / Double(lastFirstRow)
    }

    public var canScroll: Bool { lastFirstRow > 0 }

    public func drag(to fraction: Double) {
        guard fraction.isFinite else { return }
        move(to: Int((min(1, max(0, fraction)) * Double(lastFirstRow)).rounded()))
    }

    private func move(to row: Int) {
        onScroll?(min(max(0, row), lastFirstRow))
    }

    @objc private func scrollPart(_ sender: NSScroller) {
        switch sender.hitPart {
        case .decrementLine: move(to: firstRow - 1)
        case .incrementLine: move(to: firstRow + 1)
        case .decrementPage: move(to: firstRow - pageSize)
        case .incrementPage: move(to: firstRow + pageSize)
        case .knob, .knobSlot: drag(to: sender.doubleValue)
        default: break
        }
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        alphaValue > 0 ? super.hitTest(point) : nil
    }

    public override func mouseDown(with event: NSEvent) {
        isTrackingKnob = true
        defer {
            isTrackingKnob = false
            onTrackingEnded?()
        }
        super.mouseDown(with: event)
    }

    public override func scrollWheel(with event: NSEvent) {
        if let onWheel { onWheel(event) }
        else { super.scrollWheel(with: event) }
    }
}
