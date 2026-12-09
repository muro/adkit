# ADKit

Shared Swift 6 modules and release scripts for macOS 14+ desktop apps.

## Modules

- `ADCore` — UI-free core primitives (`AppUpdater`, `UpdateManifest`, `UpdateVerifier`, `TOMLPatcher`, `KeyChord`, `ResolvedKeymap`, `BoundedLRU`, `MotionLimits`, `MotionCurve`, `DiskAccessGuard`, `ThemeMode`, `ThemePalette`).
- `ADUI` — Reusable AppKit views and helpers (`OverlayCard`, `UpdateCard`, `SettingsForm`, `SettingsShortcutsList`, `PaneTabBar`, `PanePathBar`, `FilterTokenStrip`, `RowScroller`, `Keycap`, `CardScrim`, `PaneMotion`, `ThemeColor`, `KeyChordEvent`).
- `ADLicense` — Offline Ed25519 license verification (`LIC1.<payload>.<signature>`) and UI-free `StartupGate` state machine. Never contains signing code.
- `ADLicenseSigner` + `license-tool` — Offline Ed25519 keygen, license signing, verification, and revocation hash CLI (`keygen`, `sign`, `verify`, `revoke-hash`). Never linked into shipping apps.
- `ADTestSupport` — Isolated test sandboxes (`TestSandbox`), child process runner (`runChild`), and async semaphore waits (`waitForTestSignal`).
- `LaunchDiagnostics` — Async-signal-safe fatal signal handler (`installLaunchDiagnostics(envVar, appName)`) for unattended test and benchmark runs.
- `DiskGuardAtomic` — Lock-free C counter backing `DiskAccessGuard`.

## Scripts

- `scripts/bundle-common.sh` — Shared `.app` bundler (release build, `Info.plist` + git version stamping, ad-hoc signing, input-hash skip check, and `app_stage_extras` hook).
- `scripts/sign-and-notarize.sh` — Inside-out Developer ID + Hardened Runtime signing (frameworks, dylibs, XPC services, nested helpers, bundled CLI binaries, and outer `.app`), `notarytool` submission, stapling, verification, and zipping.
- `scripts/release-common.sh` — Shared release driver supporting both `notarize-zip` and versioned `github-release` modes (with optional `sign-update.swift` manifest generation and Homebrew tap updates).
- `scripts/sign-update.swift` — Generates Ed25519 signing keys (optionally stored in macOS Keychain) and signs `update.json` manifests verified by `ADCore`'s `UpdateVerifier`:
  ```sh
  swift scripts/sign-update.swift keygen --keychain <service>
  swift scripts/sign-update.swift sign --zip App.zip --version 1.2.0 --build 42 \
      --url https://downloads.example/App-1.2.0.zip --key keychain:<service> --out update.json
  ```
- `scripts/perf-monitor.py` and `scripts/perf-check.py` — Performance benchmark runner and threshold checker.
- `scripts/check-imports.sh` — Verifies `ADCore` and `ADCoreTests` never import AppKit, SwiftUI, Quartz, or QuartzCore.
- `scripts/check.sh` — Runs import checks, debug and release builds, and the test suite.

## License

MIT. See `LICENSE`.
