# ADKit: Rules for Coding Agents

ADKit holds shared Swift 6 modules and build, performance, and release scripts used by `yowah` and `twopane`.

## Environment

- This Mac has Command Line Tools selected, not Xcode. `xcodebuild`, `.xcodeproj` files, XCTest, and XCUITest are unavailable. Everything builds with SwiftPM.
- Tests use Swift Testing (`import Testing`), not XCTest.
- Deployment target is macOS 14 on Apple silicon; newer APIs require `#available` checks with a macOS 14 fallback.
- No `sudo`, no Homebrew installs, and only edit the `adkit`, `yowah`, and `twopane` repositories (plus temp sandboxes under `TMPDIR`).
- SwiftPM inside sandboxed runners needs `--disable-sandbox` and local module caches inside `.build/`. Always use `scripts/check.sh`.

## Package Layout and Coupling Rules

- `Sources/DiskGuardAtomic`: lock-free C atomic counter backing `DiskAccessGuard`.
- `Sources/LaunchDiagnostics`: async-signal-safe fatal signal handler for unattended test and benchmark runs.
- `Sources/ADCore`: UI-free core primitives. **Must never import AppKit, SwiftUI, Quartz, or QuartzCore.**
- `Sources/ADUI`: reusable AppKit views and helpers. Depends only on `ADCore`.
- `Sources/ADTestSupport`: `TestSandbox`, child process runner, and async test helpers.
- `scripts/`: shared build, import-check, performance, signing, and release scripts.
- Keep ADKit app-agnostic. Never add `Yowah`- or `TwoPane`-specific logic here.

## Verification

- `scripts/check.sh`: runs `scripts/check-imports.sh`, debug and release builds, and `ADCoreTests`. Every commit must pass `scripts/check.sh`.
- When changing shared APIs or scripts, check `yowah` and `twopane` as well so both consumers stay green.

## Safety and Git Hygiene

- All file-writing tests must operate strictly inside `TestSandbox`.
- Never run `rm -rf` on an unchecked variable path.
- Never push or rewrite history unless explicitly asked, never change git remotes, and never modify repositories other than `adkit`, `yowah`, and `twopane`.
- Swift 6 strict concurrency: no `@unchecked Sendable` or `nonisolated(unsafe)` without a comment proving safety.
- Write plain, direct English in comments, docs, and commit messages.
