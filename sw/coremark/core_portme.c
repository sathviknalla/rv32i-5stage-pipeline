#include <stdarg.h>
#include "coremark.h"

#define MMIO_CONSOLE ((volatile ee_u32 *)0x10000000u)
#define MMIO_TIMER_L ((volatile ee_u32 *)0x10001000u)
#define MMIO_TIMER_H ((volatile ee_u32 *)0x10001004u)

#ifndef COREMARK_SEED1
#define COREMARK_SEED1 0x0
#endif
#ifndef COREMARK_SEED2
#define COREMARK_SEED2 0x0
#endif
#ifndef COREMARK_SEED3
#define COREMARK_SEED3 0x66
#endif

volatile ee_s32 seed1_volatile = COREMARK_SEED1;
volatile ee_s32 seed2_volatile = COREMARK_SEED2;
volatile ee_s32 seed3_volatile = COREMARK_SEED3;
volatile ee_s32 seed4_volatile = ITERATIONS;
volatile ee_s32 seed5_volatile = 0;

ee_u32 default_num_contexts = 1;

static CORE_TICKS start_time_val, stop_time_val;

ee_u64 barebones_clock(void) {
    ee_u32 hi1, lo, hi2;
    do {
        hi1 = *MMIO_TIMER_H;
        lo  = *MMIO_TIMER_L;
        hi2 = *MMIO_TIMER_H;
    } while (hi1 != hi2);
    return (((ee_u64)hi1) << 32) | (ee_u64)lo;
}

void start_time(void) { GETMYTIME(&start_time_val); }
void stop_time(void)  { GETMYTIME(&stop_time_val); }

CORE_TICKS get_time(void) {
    return MYTIMEDIFF(stop_time_val, start_time_val);
}

secs_ret time_in_secs(CORE_TICKS ticks) {
    /* Return integer milliseconds or scaled ticks without FPU */
    return (secs_ret)(ticks / (EE_TICKS_PER_SEC / 1000ULL));
}

void portable_init(core_portable *p, int *argc, char *argv[]) {
    (void)argc; (void)argv;
    p->portable_id = 1;
}

void portable_fini(core_portable *p) {
    p->portable_id = 0;
}

/* Minimal bare-metal ee_printf to MMIO UART */
static void putc_mmio(char c) {
    *MMIO_CONSOLE = (ee_u32)(ee_u8)c;
}

static void puts_mmio(const char *s) {
    while (*s) putc_mmio(*s++);
}

static void print_uint(ee_u32 v, int base, int width, char pad) {
    static const char digits[] = "0123456789abcdef";
    char buf[16];
    int n = 0;
    if (v == 0) buf[n++] = '0';
    while (v) { buf[n++] = digits[v % base]; v /= base; }
    while (n < width) buf[n++] = pad;
    while (n > 0) putc_mmio(buf[--n]);
}

static void print_uint64(ee_u64 v) {
    char buf[24];
    int n = 0;
    if (v == 0) buf[n++] = '0';
    while (v) { buf[n++] = (char)('0' + (v % 10)); v /= 10; }
    while (n > 0) putc_mmio(buf[--n]);
}

int ee_printf(const char *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    for (const char *p = fmt; *p; ++p) {
        if (*p != '%') { putc_mmio(*p); continue; }
        ++p;
        char pad = ' ';
        int width = 0;
        if (*p == '0') { pad = '0'; ++p; }
        while (*p >= '0' && *p <= '9') { width = width * 10 + (*p - '0'); ++p; }
        if (*p == '.') { ++p; while (*p >= '0' && *p <= '9') ++p; }
        int is_long = 0;
        while (*p == 'l') { is_long++; ++p; }
        switch (*p) {
            case 's': puts_mmio(va_arg(ap, const char *)); break;
            case 'c': putc_mmio((char)va_arg(ap, int)); break;
            case 'd': case 'i': {
                ee_s32 v = va_arg(ap, ee_s32);
                if (v < 0) { putc_mmio('-'); v = -v; }
                print_uint((ee_u32)v, 10, width, pad);
                break;
            }
            case 'u':
                if (is_long >= 2) print_uint64(va_arg(ap, ee_u64));
                else print_uint(va_arg(ap, ee_u32), 10, width, pad);
                break;
            case 'x': case 'X':
                print_uint(va_arg(ap, ee_u32), 16, width, pad);
                break;
            case '%': putc_mmio('%'); break;
            default: putc_mmio('?'); break;
        }
    }
    va_end(ap);
    return 0;
}

/* Bare-metal byte ops needed by GCC -O2 without libc */
void *memcpy(void *dst, const void *src, size_t n) {
    ee_u8 *d = (ee_u8 *)dst;
    const ee_u8 *s = (const ee_u8 *)src;
    while (n--) *d++ = *s++;
    return dst;
}
void *memset(void *dst, int c, size_t n) {
    ee_u8 *d = (ee_u8 *)dst;
    while (n--) *d++ = (ee_u8)c;
    return dst;
}
