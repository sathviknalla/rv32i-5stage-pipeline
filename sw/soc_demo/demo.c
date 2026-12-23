#include <stdint.h>

#define CONSOLE_ADDR (*(volatile uint32_t *)0x10000000u)
#define CYCLE_LO     (*(volatile uint32_t *)0x10001000u)
#define CYCLE_HI     (*(volatile uint32_t *)0x10001004u)

#define SA_BASE      0x20000000u
#define SA_CTRL      (*(volatile uint32_t *)(SA_BASE + 0x00u))
#define SA_STATUS    (*(volatile uint32_t *)(SA_BASE + 0x04u))
#define SA_SHIFT     (*(volatile uint32_t *)(SA_BASE + 0x08u))
#define SA_SKIP      (*(volatile uint32_t *)(SA_BASE + 0x0Cu))
#define SA_CYCLES    (*(volatile uint32_t *)(SA_BASE + 0x10u))
#define SA_A(i)      (*(volatile uint32_t *)(SA_BASE + 0x40u + (uint32_t)(i) * 4u))
#define SA_B(i)      (*(volatile uint32_t *)(SA_BASE + 0x50u + (uint32_t)(i) * 4u))
#define SA_C(i)      (*(volatile uint32_t *)(SA_BASE + 0x80u + (uint32_t)(i) * 4u))

static inline void putc_hw(char c) { CONSOLE_ADDR = (uint32_t)(uint8_t)c; }

static void puts_hw(const char *s) {
    while (*s) putc_hw(*s++);
}

static void putu32_hw(uint32_t v) {
    char buf[12];
    int n = 0;
    if (v == 0) { putc_hw('0'); return; }
    while (v > 0) {
        buf[n++] = (char)('0' + (v % 10u));
        v /= 10u;
    }
    while (n > 0) putc_hw(buf[--n]);
}

static uint32_t read_cycles32(void) {
    return CYCLE_LO;
}

static uint32_t rng_state = 0x12345678u;
static uint32_t xorshift32(void) {
    uint32_t x = rng_state;
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    rng_state = x;
    return x;
}

/* RV32I has NO M extension, so software multiply uses shift-and-add */
static int32_t sw_mul(int32_t a, int32_t b) {
    int neg = 0;
    uint32_t ua, ub, res = 0;
    if (a < 0) { neg = !neg; ua = (uint32_t)(-a); } else { ua = (uint32_t)a; }
    if (b < 0) { neg = !neg; ub = (uint32_t)(-b); } else { ub = (uint32_t)b; }
    while (ub) {
        if (ub & 1u) res += ua;
        ua <<= 1;
        ub >>= 1;
    }
    return neg ? -(int32_t)res : (int32_t)res;
}

static int8_t requant_i8(int32_t acc, uint32_t sh) {
    int32_t s = acc >> sh;
    if (s > 127)  return 127;
    if (s < -128) return -128;
    return (int8_t)s;
}

static void sw_matmul(const int8_t A[4][4], const int8_t B[4][4], int8_t C[4][4], uint32_t sh) {
    for (int r = 0; r < 4; r++) {
        for (int c = 0; c < 4; c++) {
            int32_t acc = 0;
            for (int k = 0; k < 4; k++) {
                acc += sw_mul((int32_t)A[r][k], (int32_t)B[k][c]);
            }
            C[r][c] = requant_i8(acc, sh);
        }
    }
}

static void hw_matmul(const int8_t A[4][4], const int8_t B[4][4], int8_t C[4][4], uint32_t sh) {
    SA_SHIFT = sh;
    for (int r = 0; r < 4; r++) {
        uint32_t w = ((uint32_t)(uint8_t)A[r][0])
                   | ((uint32_t)(uint8_t)A[r][1] << 8)
                   | ((uint32_t)(uint8_t)A[r][2] << 16)
                   | ((uint32_t)(uint8_t)A[r][3] << 24);
        SA_A(r) = w;
    }
    for (int c = 0; c < 4; c++) {
        uint32_t w = ((uint32_t)(uint8_t)B[0][c])
                   | ((uint32_t)(uint8_t)B[1][c] << 8)
                   | ((uint32_t)(uint8_t)B[2][c] << 16)
                   | ((uint32_t)(uint8_t)B[3][c] << 24);
        SA_B(c) = w;
    }
    SA_CTRL = 1u;
    while ((SA_STATUS & 2u) == 0u) { }
    for (int r = 0; r < 4; r++) {
        uint32_t w = SA_C(r);
        C[r][0] = (int8_t)(w & 0xFFu);
        C[r][1] = (int8_t)((w >> 8) & 0xFFu);
        C[r][2] = (int8_t)((w >> 16) & 0xFFu);
        C[r][3] = (int8_t)((w >> 24) & 0xFFu);
    }
    SA_STATUS = 2u; /* W1C done */
}

int main(void) {
    const int NUM_MATS = 1000;
    int8_t A[4][4], B[4][4], Csw[4][4], Chw[4][4];
    int mismatches = 0;
    uint32_t sw_cycles = 0, hw_cycles = 0;

    for (int t = 0; t < NUM_MATS; t++) {
        uint32_t sh = xorshift32() & 0xFu;
        for (int r = 0; r < 4; r++) {
            for (int c = 0; c < 4; c++) {
                A[r][c] = (int8_t)(xorshift32() & 0xFFu);
                B[r][c] = (int8_t)(xorshift32() & 0xFFu);
            }
        }
        uint32_t t0 = read_cycles32();
        sw_matmul(A, B, Csw, sh);
        uint32_t t1 = read_cycles32();
        sw_cycles += (t1 - t0);

        uint32_t t2 = read_cycles32();
        hw_matmul(A, B, Chw, sh);
        uint32_t t3 = read_cycles32();
        hw_cycles += (t3 - t2);

        for (int r = 0; r < 4; r++)
            for (int c = 0; c < 4; c++)
                if (Csw[r][c] != Chw[r][c]) mismatches++;
    }

    puts_hw("SOC_DEMO mats="); putu32_hw((uint32_t)NUM_MATS);
    puts_hw(" mismatches="); putu32_hw((uint32_t)mismatches);
    puts_hw(" sw_cyc="); putu32_hw(sw_cycles);
    puts_hw(" hw_cyc="); putu32_hw(hw_cycles);
    puts_hw(" sa_run_cyc="); putu32_hw(SA_CYCLES);
    puts_hw(" speedup_x100=");
    putu32_hw((sw_cycles * 100u) / (hw_cycles ? hw_cycles : 1u));
    puts_hw("\n");
    if (mismatches == 0) puts_hw("PASS\n");
    else                 puts_hw("FAIL\n");
    return mismatches ? 2 : 1;
}
