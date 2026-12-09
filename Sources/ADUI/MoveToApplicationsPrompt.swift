import AppKit
import ADCore

@MainActor
public enum MoveToApplicationsPrompt {
    private static let suppressionKey = "ADKit.SuppressMoveToApplicationsPrompt"

    /// Checks off the main thread whether the app is running from Downloads, a read-only disk image,
    /// or macOS App Translocation. If so, prompts once to copy it to `/Applications` and relaunch.
    public static func promptIfNeeded(appName: String, allowed: Bool) {
        guard allowed, !UserDefaults.standard.bool(forKey: suppressionKey) else { return }
        let bundleURL = Bundle.main.bundleURL
        Task {
            let location = await Task.detached(priority: .utility) {
                AppRelocator.location(of: bundleURL)
            }.value
            guard location.needsMoveToApplications else { return }
            await presentPrompt(appName: appName, bundleURL: bundleURL, location: location)
        }
    }

    private static func presentPrompt(appName: String, bundleURL: URL, location: AppInstallLocation) async {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Move \(appName) to Applications?"
        switch location {
        case .translocated, .readOnlyVolume:
            alert.informativeText = "\(appName) is running from a temporary or read-only location. Moving it to Applications lets it stay installed and receive automatic updates."
        case .downloads:
            alert.informativeText = "\(appName) is running from your Downloads folder. Moving it to Applications keeps your Downloads folder tidy and lets automatic updates work smoothly."
        case .installed:
            return
        }
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Do not ask again"

        let response = alert.runModal()
        if alert.suppressionButton?.state == .on {
            UserDefaults.standard.set(true, forKey: suppressionKey)
        }
        guard response == .alertFirstButtonReturn else { return }

        do {
            let outcome = try await Task.detached(priority: .userInitiated) {
                try AppRelocator.moveToApplicationsAndRelaunch(bundleURL: bundleURL)
            }.value
            switch outcome {
            case .relaunching:
                NSApp.terminate(nil)
            case .revealInFinder(let url):
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } catch {
            let errorAlert = NSAlert()
            errorAlert.alertStyle = .warning
            errorAlert.messageText = "Could not move \(appName) to Applications"
            errorAlert.informativeText = error.localizedDescription
            errorAlert.runModal()
        }
    }
}
