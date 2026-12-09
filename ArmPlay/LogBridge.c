// A libretro core logs through a printf-style function pointer (retro_log_printf_t). Swift can't make a variadic function,
// so this C one formats the message and hands the line to ArmPlay's own log (armplay_log_line, in Log.swift).
#include <stdarg.h>
#include <stdio.h>
#include "ArmPlay-Bridging-Header.h"

static void armplay_log_cb(int level, const char *fmt, ...) {
    char buf[1024];
    va_list ap; va_start(ap, fmt);
    vsnprintf(buf, sizeof buf, fmt, ap);
    va_end(ap);
    if (level < 1) return;          // (debug lines: too many)
    armplay_log_line(buf);
}
void *armplay_log_fn(void) { return (void *)armplay_log_cb; }

// ---- crash reports: the fault address and the registers, which the plain backtrace doesn't give ----
#include <signal.h>
#include <execinfo.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <ucontext.h>
#include <sys/ucontext.h>
#include <mach/mach.h>
static int armplay_crash_fd = -1;
static void armplay_crash_handler(int sig, siginfo_t *info, void *ctx) {
    char b[512];
    ucontext_t *uc = (ucontext_t *)ctx;
    int n = snprintf(b, sizeof b, "signal %d code %d fault address %p\n", sig, info ? info->si_code : -1, info ? info->si_addr : NULL);
    write(armplay_crash_fd, b, n);
#if defined(__arm64__) || defined(__aarch64__)
    if (uc && uc->uc_mcontext) {
        _STRUCT_ARM_THREAD_STATE64 *s = &uc->uc_mcontext->__ss;
        n = snprintf(b, sizeof b, "pc %p lr %p sp %p fp %p\nx0 %llx x1 %llx x2 %llx x3 %llx x4 %llx x5 %llx x8 %llx x19 %llx x20 %llx x21 %llx\n",
                     (void *)__darwin_arm_thread_state64_get_pc(*s), (void *)__darwin_arm_thread_state64_get_lr(*s),
                     (void *)__darwin_arm_thread_state64_get_sp(*s), (void *)__darwin_arm_thread_state64_get_fp(*s),
                     s->__x[0], s->__x[1], s->__x[2], s->__x[3], s->__x[4], s->__x[5], s->__x[8], s->__x[19], s->__x[20], s->__x[21]);
        write(armplay_crash_fd, b, n);
    }
#endif
    void *bt[64]; int c = backtrace(bt, 64);
    backtrace_symbols_fd(bt, c, armplay_crash_fd);
    signal(sig, SIG_DFL); raise(sig);
}
void armplay_install_crash_handler(int fd) {
    armplay_crash_fd = fd;
    struct sigaction sa; memset(&sa, 0, sizeof sa);
    sa.sa_sigaction = armplay_crash_handler; sa.sa_flags = SA_SIGINFO | SA_NODEFER; sigemptyset(&sa.sa_mask);
    int sigs[] = {SIGSEGV, SIGBUS, SIGABRT, SIGILL, SIGFPE, SIGTRAP};
    for (unsigned i = 0; i < sizeof sigs / sizeof sigs[0]; i++) sigaction(sigs[i], &sa, NULL);
}
