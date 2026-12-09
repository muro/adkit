import AppKit
import ADCore

/// Tracks decoration layers for one window so the next key cancels them together.
@MainActor
public final class PaneMotion {
    private var gate = MotionGate()
    private let layers = NSHashTable<CALayer>.weakObjects()

    public var reduceMotion = false {
        didSet {
            gate.settingEnabled = !reduceMotion
            if reduceMotion { cancel() }
        }
    }

    public init() {}

    public func noteKey(_ event: NSEvent) {
        gate.noteKey(isRepeat: event.isARepeat, at: ProcessInfo.processInfo.systemUptime)
        cancel()
    }

    public func cancel() {
        for layer in layers.allObjects { layer.removeAnimation(forKey: "PaneMotion") }
        layers.removeAllObjects()
    }

    public var allowsAnimation: Bool {
        gate.reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        return gate.allows(at: ProcessInfo.processInfo.systemUptime)
    }

    public func animate(_ layer: CALayer, effects: [CAPropertyAnimation], duration: Double) {
        guard allowsAnimation else { return }
        let group = CAAnimationGroup()
        group.duration = min(duration, MotionLimits.maximumDuration)
        for effect in effects { effect.duration = group.duration }
        group.animations = effects
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layers.add(layer)
        layer.add(group, forKey: "PaneMotion")
    }

    public func shake(_ layer: CALayer) {
        let effect = CAKeyframeAnimation(keyPath: "transform.translation.x")
        effect.values = [0, -5, 4, -2, 0]
        animate(layer, effects: [effect], duration: MotionLimits.maximumDuration)
    }

    public static func effect(_ keyPath: String, from: Any, to: Any) -> CABasicAnimation {
        let effect = CABasicAnimation(keyPath: keyPath)
        effect.fromValue = from
        effect.toValue = to
        return effect
    }
}
