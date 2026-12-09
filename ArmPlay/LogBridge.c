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
