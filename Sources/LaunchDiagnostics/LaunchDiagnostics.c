#include "LaunchDiagnostics.h"
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/ucontext.h>
#include <mach/arm/thread_status.h>
#include <mach-o/dyld.h>
#include <stdio.h>

// No allocation, stdio, unwinding, or Swift runtime calls in the signal handler.
static unsigned char signalStack[64 * 1024];
static char fatalPrefix[128] = "App unattended fatal signal (hex): ";
static size_t fatalPrefixLength = sizeof("App unattended fatal signal (hex): ") - 1;

static void writeHex(uintptr_t value) {
    static const char digits[] = "0123456789abcdef";
    char buffer[2 + sizeof(value) * 2 + 1];
    size_t count = sizeof(buffer);
    buffer[--count] = '\n';
    do { buffer[--count] = digits[value & 15]; value >>= 4; } while (value);
    buffer[--count] = 'x';
    buffer[--count] = '0';
    (void)write(STDERR_FILENO, buffer + count, sizeof(buffer) - count);
}

static void handleFatalSignal(int sig, siginfo_t *info, void *context) {
    (void)info;
    (void)write(STDERR_FILENO, fatalPrefix, fatalPrefixLength);
    writeHex((uintptr_t)sig);
#if defined(__aarch64__)
    ucontext_t *state = (ucontext_t *)context;
    static const char pc[] = "program counter: ";
    static const char lr[] = "link register: ";
    (void)write(STDERR_FILENO, pc, sizeof(pc) - 1);
    writeHex(arm_thread_state64_get_pc(state->uc_mcontext->__ss));
    (void)write(STDERR_FILENO, lr, sizeof(lr) - 1);
    writeHex(arm_thread_state64_get_lr(state->uc_mcontext->__ss));
#endif
    // A handled signal followed by _exit is a normal process exit to ReportCrash.
    // Keep the failure visible to callers without re-raising the fatal signal.
    _exit(128 + sig);
}

void installLaunchDiagnostics(const char *envVar, const char *appName) {
    const char *varName = (envVar && envVar[0] != '\0') ? envVar : "AD_UNATTENDED";
    const char *name = (appName && appName[0] != '\0') ? appName : "App";
    const char *enabled = getenv(varName);
    if (!enabled) enabled = getenv("AD_UNATTENDED");
    if (!enabled || strcmp(enabled, "1")) return;
    int written = snprintf(fatalPrefix, sizeof(fatalPrefix), "%s unattended fatal signal (hex): ", name);
    if (written > 0) {
        fatalPrefixLength = (size_t)written < sizeof(fatalPrefix) ? (size_t)written : sizeof(fatalPrefix) - 1;
    }
    fprintf(stderr, "%s image base: %p\n", name, (void *)_dyld_get_image_header(0));
    // Keep diagnostics usable even when a stack overflow caused the signal.
    stack_t stack = {.ss_sp = signalStack, .ss_size = sizeof(signalStack), .ss_flags = 0};
    if (sigaltstack(&stack, NULL)) _exit(125);
    struct sigaction action = {0};
    action.sa_sigaction = handleFatalSignal;
    action.sa_flags = SA_SIGINFO | SA_RESETHAND | SA_ONSTACK;
    sigemptyset(&action.sa_mask);
    const int signals[] = {SIGABRT, SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP};
    for (size_t i = 0; i < sizeof(signals) / sizeof(signals[0]); i++) {
        if (sigaction(signals[i], &action, NULL)) _exit(125);
    }
}
