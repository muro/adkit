import Foundation

public enum ChallengeTheme: String, CaseIterable, Equatable, Sendable {
    case unixPermissions
    case httpStatus
    case binary
    case hex

    public var labels: [String] {
        switch self {
        case .unixPermissions: ["644", "755", "777"]
        case .httpStatus: ["200", "404", "418"]
        case .binary: ["001", "010", "011"]
        case .hex: ["0x10", "0x2A", "0xFF"]
        }
    }

    public var title: String {
        switch self {
        case .unixPermissions: "chmod"
        case .httpStatus: "HTTP"
        case .binary: "Binary"
        case .hex: "Hex"
        }
    }
}

public struct ChallengeOption: Equatable, Sendable {
    /// 1-based slot number (1, 2, or 3) matching keyboard shortcuts `1`, `2`, `3`.
    public let slot: Int
    public let label: String

    public init(slot: Int, label: String) {
        self.slot = slot
        self.label = label
    }
}

public enum TrialPromptActionResult: Equatable, Sendable {
    case dismissed
    case blockedLocked
    case wrongChoice
}

public enum TrialPromptCadence: Equatable, Sendable {
    /// Show the trial prompt on every unlicensed interactive launch.
    case everyLaunch
    /// Show the trial prompt at most once per `interval` seconds.
    case interval(TimeInterval)

    public static let oncePerDay: TrialPromptCadence = .interval(24 * 60 * 60)

    /// Returns whether the trial prompt should be shown at `now`, given `lastShown`.
    /// If `lastShown` is in the future (clock moved backwards), returns `true`.
    public func shouldShow(lastShown: Date?, now: Date = Date()) -> Bool {
        switch self {
        case .everyLaunch:
            return true
        case .interval(let seconds):
            guard let lastShown else { return true }
            let elapsed = now.timeIntervalSince(lastShown)
            return elapsed < 0 || elapsed >= max(0, seconds)
        }
    }
}

/// Pure, UI-free Total Commander-style startup trial prompt state machine.
/// Uses caller-supplied monotonic timestamps (`Duration`) so system clock changes
/// cannot skip the countdown and unit tests require no real sleeps.
public struct TrialPrompt: Equatable, Sendable {
    public static let defaultDelay: Duration = .milliseconds(500)

    public let theme: ChallengeTheme
    public let options: [ChallengeOption]
    /// 1-based target slot (1, 2, or 3).
    public let targetSlot: Int
    public let startedAt: Duration
    public let delay: Duration
    public private(set) var isDismissed: Bool = false
    public private(set) var verifiedLicense: VerifiedLicense?

    public var targetLabel: String {
        options.first(where: { $0.slot == targetSlot })?.label ?? ""
    }

    public init(
        theme: ChallengeTheme,
        shuffledLabels: [String],
        targetSlot: Int,
        startedAt: Duration,
        delay: Duration = TrialPrompt.defaultDelay
    ) {
        precondition(shuffledLabels.count == 3, "TrialPrompt requires exactly 3 challenge labels")
        precondition((1...3).contains(targetSlot), "targetSlot must be 1, 2, or 3")
        self.theme = theme
        self.options = shuffledLabels.enumerated().map { ChallengeOption(slot: $0.offset + 1, label: $0.element) }
        self.targetSlot = targetSlot
        self.startedAt = startedAt
        self.delay = delay < .zero ? .zero : delay
    }

    public init(
        startedAt: Duration,
        delay: Duration = TrialPrompt.defaultDelay,
        using generator: inout some RandomNumberGenerator
    ) {
        let theme = ChallengeTheme.allCases.randomElement(using: &generator) ?? .unixPermissions
        let labels = theme.labels.shuffled(using: &generator)
        let targetSlot = Int.random(in: 1...3, using: &generator)
        self.init(theme: theme, shuffledLabels: labels, targetSlot: targetSlot, startedAt: startedAt, delay: delay)
    }

    public init(startedAt: Duration, delay: Duration = TrialPrompt.defaultDelay) {
        var rng = SystemRandomNumberGenerator()
        self.init(startedAt: startedAt, delay: delay, using: &rng)
    }

    /// Remaining monotonic countdown at `now` (clamped at zero; immune to backwards jumps).
    public func remaining(at now: Duration) -> Duration {
        guard !isDismissed else { return .zero }
        let elapsed = now > startedAt ? (now - startedAt) : .zero
        return elapsed >= delay ? .zero : (delay - elapsed)
    }

    public func isLocked(at now: Duration) -> Bool {
        !isDismissed && remaining(at: now) > .zero
    }

    public func remainingSecondsText(at now: Duration) -> String {
        let rem = remaining(at: now)
        let seconds = Double(rem.components.seconds) + Double(rem.components.attoseconds) / 1e18
        return String(format: "%.1fs", max(0, seconds))
    }

    public func promptText(at now: Duration) -> String {
        "Click \(targetLabel) to continue"
    }

    /// Handles clicking one of the 3 challenge buttons.
    public mutating func selectSlot(_ slot: Int, at now: Duration) -> TrialPromptActionResult {
        guard !isDismissed else { return .dismissed }
        if isLocked(at: now) {
            return .blockedLocked
        }
        guard slot == targetSlot else {
            return .wrongChoice
        }
        isDismissed = true
        return .dismissed
    }

    /// Verifies and applies a license key immediately, even while the countdown is still locked.
    public mutating func submitLicense(
        _ rawKey: String,
        policy: LicensePolicy,
        now: Date = Date()
    ) -> Result<VerifiedLicense, LicenseError> {
        let result = LicenseVerifier.verify(rawKey: rawKey, policy: policy, now: now)
        if case .success(let license) = result {
            verifiedLicense = license
            isDismissed = true
        }
        return result
    }
}
