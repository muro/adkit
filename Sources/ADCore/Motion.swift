import Foundation

/// Motion math shared across native views. All effects stay at or under 120 ms,
/// decorate an already-applied state, and cancel on the next keypress.
public enum MotionLimits {
    public static let maximumDuration: Double = 0.12
}

public enum MotionCurve: String, Codable, Sendable {
    case linear, easeOut, spring, bump, shake

    public func value(at progress: Double) -> Double {
        let t = min(1, max(0, progress))
        switch self {
        case .linear: return t
        case .easeOut: return 1 - pow(1 - t, 3)
        case .spring: return t >= 1 ? 1 : 1 - exp(-6 * t) * cos(1.5 * .pi * t)
        case .bump: return t >= 1 ? 0 : sin(.pi * t)
        case .shake: return t >= 1 ? 0 : (1 - t) * sin(6 * .pi * t)
        }
    }
}

public struct MotionGate: Sendable, Equatable {
    public static let repeatHold: Double = 0.25

    public var settingEnabled: Bool
    public var reduceMotion: Bool
    public private(set) var lastRepeatTime: Double?

    public init(settingEnabled: Bool = true, reduceMotion: Bool = false) {
        self.settingEnabled = settingEnabled
        self.reduceMotion = reduceMotion
    }

    public mutating func noteKey(isRepeat: Bool, at time: Double) {
        if isRepeat { lastRepeatTime = time }
    }

    public func allows(at time: Double) -> Bool {
        guard settingEnabled, !reduceMotion else { return false }
        if let lastRepeatTime, time - lastRepeatTime < Self.repeatHold { return false }
        return true
    }
}
