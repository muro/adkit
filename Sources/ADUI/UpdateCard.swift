import AppKit
import ADCore

/// An update prompt whose host owns the check, download, and installation.
@MainActor
public final class UpdateCard: NSView {
    public enum State: Equatable, Sendable {
        case checking
        case upToDate(currentVersion: String)
        case available(currentVersion: String, manifest: UpdateManifest)
        case downloading(version: String, progress: Double)
        case installing(version: String)
        case revealInFinder(version: String, appURL: URL)
        case error(String)
    }

    public var onInstall: (() -> Void)?
    public var onSkip: (() -> Void)?
    public var onCancel: (() -> Void)?
    public var onReveal: ((URL) -> Void)?
    public var onRetry: (() -> Void)?
    public var onDismiss: (() -> Void)?

    public var state: State {
        didSet {
            guard oldValue != state else { return }
            if case .downloading(let oldVersion, _) = oldValue,
               case .downloading(let version, let progress) = state, version == oldVersion {
                indicator?.doubleValue = min(1, max(0, progress))
            } else {
                render()
            }
        }
    }

    public var preferredSize: NSSize {
        let height: CGFloat = switch state {
        case .available(_, let manifest): manifest.releaseNotes?.isEmpty == false ? 324 : 156
        case .error: 218
        default: 156
        }
        return NSSize(width: 496, height: height)
    }

    private enum Action: Int { case install, skip, cancel, reveal, retry, dismiss }

    private let usesOpaqueBackground: Bool
    private var indicator: NSProgressIndicator?

    public init(state: State = .checking, opaque: Bool = false) {
        self.state = state
        usesOpaqueBackground = opaque
        super.init(frame: .zero)
        render()
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func render() {
        let title: String
        let message: String
        var details: (text: String, accessibilityLabel: String)?
        var progress: Double?
        var installsUpdate = false
        var left: NSButton?
        let right: [NSButton]
        switch state {
        case .checking:
            title = "Checking for Updates…"
            message = "Looking for the latest version."
            right = [button("Cancel", .cancel, key: "\u{1b}")]
        case .upToDate(let version):
            title = "You’re Up to Date"
            message = "Version \(version) is the latest available for this Mac."
            right = [button("Done", .dismiss, key: "\r")]
        case .available(let currentVersion, let manifest):
            title = "Version \(manifest.version) Is Available"
            message = "Installed version: \(currentVersion)"
            if let notes = manifest.releaseNotes, !notes.isEmpty { details = (notes, "Release notes") }
            left = button("Skip This Version", .skip)
            right = [button("Later", .dismiss, key: "\u{1b}"), button("Download & Install", .install, key: "\r")]
        case .downloading(let version, let fraction):
            title = "Downloading Version \(version)…"
            message = "Verifying and preparing the update."
            progress = fraction
            right = [button("Cancel", .cancel, key: "\u{1b}")]
        case .installing(let version):
            title = "Installing Version \(version)…"
            message = "Preparing to reopen the app."
            installsUpdate = true
            right = []
        case .revealInFinder(let version, _):
            title = "Version \(version) Is Ready"
            message = "Open Finder to install the downloaded app manually."
            right = [button("Done", .dismiss, key: "\u{1b}"), button("Show in Finder", .reveal, key: "\r")]
        case .error(let error):
            title = "Couldn’t Complete the Update"
            message = ""
            details = (error, "Update error")
            right = [button("Close", .dismiss, key: "\u{1b}"), button("Try Again", .retry, key: "\r")]
        }

        indicator?.stopAnimation(nil)
        indicator = nil
        subviews.first?.removeFromSuperview()
        setFrameSize(preferredSize)
        let card = OverlayCard(title: title, size: preferredSize, shortcuts: [], opaque: usesOpaqueBackground)
        addSubview(card)
        let body = card.body
        let width = body.bounds.width
        let height = body.bounds.height

        if !message.isEmpty {
            let label = NSTextField(labelWithString: message)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 0, y: height - 19, width: width, height: 19)
            body.addSubview(label)
        }
        if let details {
            let top = height - (message.isEmpty ? 0 : 30)
            let scroll = scrollingText(details.text, accessibilityLabel: details.accessibilityLabel,
                                       frame: NSRect(x: 0, y: 40, width: width, height: top - 40))
            body.addSubview(scroll)
        }
        if progress != nil || installsUpdate {
            let bar = NSProgressIndicator(frame: NSRect(x: 0, y: 37, width: width, height: 12))
            bar.style = .bar
            bar.isIndeterminate = progress == nil
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = min(1, max(0, progress ?? 0))
            bar.setAccessibilityLabel(progress == nil ? "Installation progress" : "Download progress")
            body.addSubview(bar)
            if progress == nil { bar.startAnimation(nil) }
            indicator = bar
        }
        if let left {
            left.setFrameOrigin(.zero)
            body.addSubview(left)
        }
        if !right.isEmpty {
            let row = NSStackView(views: right)
            row.spacing = 8
            let size = row.fittingSize
            row.frame = NSRect(x: width - size.width, y: 0, width: size.width, height: size.height)
            body.addSubview(row)
        }
    }

    private func scrollingText(_ value: String, accessibilityLabel: String, frame: NSRect) -> NSScrollView {
        let scroll = NSScrollView(frame: frame)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder
        let text = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        text.isRichText = false
        text.isEditable = false
        text.isVerticallyResizable = true
        text.isHorizontallyResizable = false
        text.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 6, height: 7)
        text.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: .greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = true
        text.string = value
        text.font = .systemFont(ofSize: 13)
        text.textColor = .labelColor
        text.backgroundColor = .textBackgroundColor
        text.setAccessibilityLabel(accessibilityLabel)
        scroll.documentView = text
        return scroll
    }

    private func button(_ title: String, _ action: Action, key: String = "") -> NSButton {
        let control = NSButton(title: title, target: self, action: #selector(pressed(_:)))
        control.bezelStyle = .rounded
        control.keyEquivalent = key
        control.tag = action.rawValue
        control.sizeToFit()
        return control
    }

    @objc private func pressed(_ sender: NSButton) {
        switch Action(rawValue: sender.tag) {
        case .install: onInstall?()
        case .skip: onSkip?()
        case .cancel: onCancel?()
        case .reveal:
            if case .revealInFinder(_, let url) = state { onReveal?(url) }
        case .retry: onRetry?()
        case .dismiss: onDismiss?()
        case nil: break
        }
    }
}
