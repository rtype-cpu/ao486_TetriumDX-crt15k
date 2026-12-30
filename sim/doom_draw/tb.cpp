// Random columns, spans and Build runs against a C model of FastDoom's R_DrawColumn / R_DrawSpan
// (planar.asm, planar2.asm), with CPU reads / writes on the same DDR3 and VGA ports.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <set>
#include <vector>
typedef uint32_t u32;
static Vtb_top *t; static std::vector<uint8_t> mem(1 << 25);
static uint8_t vga[4][65536], ref[4][65536];
struct Rd { u32 a; int n; uint64_t at; };
static std::deque<Rd> q; static uint64_t cyc; static int lat = 25, traffic = 0, vgabusy = 0;
static std::deque<std::pair<u32,int>> cexp; static long cbeats, bad, holds;
static bool vr; static uint64_t ebusy; static std::set<u32> wrote; static long snoops;
static void step() {
    t->sys_ce = cyc & 1;
    if (!(cyc & 1)) vr = !(vgabusy && rand() % 100 < vgabusy);
    t->vga_ready = vr;
    t->eval();
    bool acc = t->m_rd && !t->m_busy, cacc = t->c_rd && !t->c_busy, cw = t->c_we && !t->c_busy;
    if (acc) q.push_back({(u32)t->m_addr, (int)t->m_burst, cyc + lat});
    if (t->c_valid) { cbeats++; auto &e = cexp.front(); uint64_t d; memcpy(&d, &mem[e.first * 8], 8);
        if (cexp.empty() || d != t->m_data) { if (bad++ < 4) printf("bad beat at %lu: left %d of cexp %zu, q %zu, expected word %x\n", cyc, e.second, cexp.size(), q.size(), e.first); } e.first++; if (!--e.second) cexp.pop_front(); }
    if (cacc) cexp.push_back({(u32)t->c_addr, (int)t->c_burst});
    if (t->vga_we && t->sys_ce && t->vga_ready)
        for (int p = 0; p < 4; p++) if (t->vga_mask >> p & 1) vga[p][t->vga_addr] = t->vga_data >> (8 * p);
    if (t->hold) holds++;
    if (t->e_busy) ebusy++;
    if (t->m_we && !t->m_busy && !cw) { for (int b = 0; b < 8; b++) if (t->m_be >> b & 1) mem[(size_t)t->m_addr * 8 + b] = t->m_din >> (8 * b); wrote.insert(t->m_addr >> 4); }
    if (t->snp_v && t->snp_rdy) { wrote.erase(t->snp_a); snoops++; }
    t->clk = 1; t->eval(); cyc++;
    t->m_valid = 0;
    if (!q.empty() && cyc >= q.front().at) { Rd &r = q.front(); t->m_valid = 1; uint64_t d; memcpy(&d, &mem[r.a * 8], 8); t->m_data = d;
        r.a++; if (!--r.n) { q.pop_front(); if (!q.empty() && q.front().at <= cyc) q.front().at = cyc + 1; } }
    t->m_busy = q.size() >= 3 || rand() % 8 == 0;
    if (cacc) t->c_rd = 0;
    if (cw) t->c_we = 0;
    if (!t->c_rd && !t->c_we && cexp.size() < 2 && !t->reset && rand() % 100 < traffic) {
        if (rand() & 1) { t->c_rd = 1; t->c_addr = rand() & 0x3FFFF0; t->c_burst = 16; }
        else t->c_we = 1;
    }
    t->snp_rdy = rand() % 4 != 0;
    t->clk = 0; t->eval();
}
static void wr(int r, u32 v) {
    while (t->hold) step();
    u32 a = 0xCD000 + 4 * r;
    t->cpu_we = 1; t->cpu_addr = a >> 3; t->cpu_be = a & 4 ? 0xF0 : 0x0F; t->cpu_data = a & 4 ? (uint64_t)v << 32 : v;
    step(); t->cpu_we = 0;
}
static void idle() { for (int i = 0; i < 3; i++) step(); long n = 0; while (t->busy) { step(); if (++n > 2000000) { printf("HANG\n"); exit(1); } } }
int main(int argc, char **argv) {
    int seed = argc > 1 ? atoi(argv[1]) : 1; traffic = argc > 2 ? atoi(argv[2]) : 0; vgabusy = argc > 3 ? atoi(argv[3]) : 0; lat = argc > 4 ? atoi(argv[4]) : 25;
    srand(seed); t = new Vtb_top;
    for (auto &b : mem) b = rand() % 5 ? rand() >> 7 : 255;
    t->reset = 1; for (int i = 0; i < 8; i++) step(); t->reset = 0;
    const u32 CM = 0x123400;
    wr(3, 1); idle();                          // off: ignored
    t->en = 1; step();
    wr(10, CM); long px = 0, cols = 0, spans = 0, builds = 0, slopes = 0; const u32 cm0 = CM; uint64_t c0 = 0;
    int cy = 84; u32 base = 0x4000; wr(8, base); wr(9, cy); idle(); c0 = cyc;
    for (int k = 0; k < 4000; k++) {
        u32 cm = CM + 256 * (rand() & 31), src = rand() & 0x1FFFFFF & ~(rand() & 1 ? 0xFFF : 0);
        if (src > (1 << 25) - 8192) src -= 8192;
        if (k % 500 == 499) { idle(); int tr = traffic; traffic = 0; for (int i = 0; i < 200; i++) step(); traffic = tr; for (int i = 0; i < 100000; i++) mem[(1 << 20) * 2 + (rand() & 0xFFFFF)] = rand(); wr(11, 0); }
        if (k % 700 == 699) { base = (rand() % 3) * 0x4000 + rand() % 200; cy = rand() % 100; wr(8, base); wr(9, cy); }
        if (rand() % 6 == 0) {                 // sloped floors: slopevlin, its reciprocal table and rounding
            static u32 tab[512]; static bool init;
            for (int i = 0; i < (init ? rand() % 60 : 512); i++) { int n = init ? rand() & 511 : i; tab[n] = rand() & 31; wr(20, n | tab[n] << 16); }
            init = true;
            int xb = rand() % 9, yb = rand() % 9, page = rand() & 3, x = rand() % 320, n = 1 + rand() % 200, y = n - 1 + rand() % (201 - n), si = rand() & 511;
            int32_t z = (rand() & 0x3FFFFFF) >> (rand() % 16), dz = (rand() & 0x3FFFFF) >> (rand() % 16);
            if (z < 8) z = 8; if (rand() & 1) { z = -z; dz = -dz; }
            int32_t gx = (int32_t)(rand() * 3u) >> (rand() % 12), gy = (int32_t)(rand() * 5u) >> (rand() % 12);
            u32 u = rand() * 7u, v = rand() * 5u, L = y * 320 + x;
            if (src > (1 << 25) - 65536) src -= 65536;
            wr(16, xb | yb << 4 | page << 8); wr(1, src); wr(17, u); wr(5, v); wr(24, dz);
            wr(21, (gx & ~1023) | si); wr(22, gy & ~1023); wr(23, z); wr(25, L | (n - 1) << 16);
            gx >>= 10; gy >>= 10;
            auto rec = [](int32_t z) { u32 m = z < 0 ? -(u32)z : z; int e = 31 - __builtin_clz(m); u32 k = e >= 11 ? m >> (e - 11) : m << (11 - e);
                u32 q = (u32)((2048ull << 30) / k) >> (e - 3); return z < 0 ? ~q : q; };
            u32 r = rec(z), nr; u += gx * (r << 3); v += gy * (r << 3);
            for (; n > 0; r = nr) {
                z += dz; nr = rec(z); u32 du = gx * (nr - r), dv = gy * (nr - r);
                for (int i = 0; i < 8 && n; i++, n--, u += du, v += dv, L -= 320, si = (si - 1) & 511, px++)
                    ref[L & 3][(L & 0xFFFC) | page] = mem[cm0 + 256 * tab[si] + mem[src + ((xb ? u >> (32 - xb) : 0) << yb | (yb ? v >> (32 - yb) : 0))]];
            }
            slopes++;
        } else if (rand() % 3 == 0) {          // Build engine runs (Duke Nukem 3D)
            int xb = rand() % 9, yb = rand() % 9, page = rand() & 3, mask = rand() & 1, down = rand() & 1, sh = (cm - CM) >> 8;
            int x = rand() % 320, y = rand() % 200, n = down ? 1 + rand() % (200 - y) : 1 + rand() % (320 - x);
            u32 u = rand() * 7u, v = rand() * 5u, du = rand() * 3u >> (rand() % 12), dv = rand() * 3u >> (rand() % 12), L = y * 320 + x;
            if (rand() & 1) du = -du; if (rand() & 1) dv = -dv; if (rand() & 1) { du = 0; xb = 0; }
            if (src > (1 << 25) - 65536) src -= 65536;
            wr(16, xb | yb << 4 | page << 8); wr(1, src); wr(5, v); wr(6, dv); wr(17, u); wr(18, du);
            wr(19, L | (n - 1) << 16 | sh << 25 | (u32)down << 30 | (u32)mask << 31);
            for (; n; n--, u += du, v += dv, L += down ? 320 : 1, px++) {
                uint8_t t8 = mem[src + ((xb ? u >> (32 - xb) : 0) << yb | (yb ? v >> (32 - yb) : 0))];
                if (!mask || t8 != 255) ref[L & 3][(L & 0xFFFC) | page] = mem[cm + t8];
            }
            builds++;
        } else if (rand() & 1) {
            int x = rand() % 320, yl = rand() % 200, yh = rand() % 220 - 10; if (yh < 0) yh = 0; if (yh > 199) yh = 199;
            u32 st = rand() % 0x40000, tm = rand() * 5u;
            wr(1, src); wr(2, st); wr(3, tm); wr(4, cm); wr(0, x | yl << 16 | yh << 24);
            u32 f = tm + (u32)(yl - cy) * st;
            for (int y = yl; y <= yh; y++, f += st, px++) ref[x & 3][(base + y * 80 + (x >> 2)) & 0xFFFF] = mem[cm + mem[src + (f >> 16 & 127)]];
            cols++;
        } else {
            int y = rand() % 200, x1 = rand() % 320, x2 = rand() % 320;
            u32 f = rand() * 3u, st = (rand() % 0x4000000) * (rand() & 1 ? 1 : -1);
            wr(1, src); wr(4, cm); wr(5, f); wr(6, st); wr(7, x1 | y << 9 | x2 << 17);
            for (int x = x1; x <= x2; x++, f += st, px++) ref[x & 3][(base + y * 80 + (x >> 2)) & 0xFFFF] = mem[cm + mem[src + ((f >> 10 & 63) << 6 | f >> 26)]];
            spans++;
        }
    }
    idle();
    long d = 0; for (int p = 0; p < 4; p++) for (int a = 0; a < 65536; a++) d += vga[p][a] != ref[p][a];
    printf("seed %d traffic %d vgabusy %d lat %d: %ld columns %ld spans %ld Build runs %ld slopes %ld px, %.2f clk/px, hold %ld, CPU beats %ld bad %ld, wrong pixels %ld%s\n",
           seed, traffic, vgabusy, lat, cols, spans, builds, slopes, px, double(cyc - c0) / px, holds, cbeats, bad, d, d || bad ? "  FAIL" : "  ok");
    return d || bad;
}
