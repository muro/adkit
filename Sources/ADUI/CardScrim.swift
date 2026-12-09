import AppKit

/// A dimmer behind a card that intercepts clicks on the covered content.
public final class CardScrim: NSView {
    public var onDismiss: (() -> Void)?

    public override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.20).setFill()
        dirtyRect.intersection(bounds).fill()
    }

    public override func mouseDown(with event: NSEvent) { onDismiss?() }
    public override func scrollWheel(with event: NSEvent) {}
}
