#ifndef LAUNCH_DIAGNOSTICS_H
#define LAUNCH_DIAGNOSTICS_H

/// Installs async-signal-safe fatal signal handlers when `envVar` is set to "1".
/// If `envVar` is NULL or empty, defaults to "AD_UNATTENDED".
/// If `appName` is NULL or empty, defaults to "App".
void installLaunchDiagnostics(const char *envVar, const char *appName);

#endif
