// Random walls through the step engine (step/dukewall.py) against a C model of Build's wallscan
// and maskwallscan.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <algorithm>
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


#include "step/hwdstep.h"
template <class T> static T &M(u32 a) { return *(T *)&mem[a]; }
typedef int32_t s32; typedef int16_t s16;
int main(int argc, char **argv) {
    int seed = argc > 1 ? atoi(argv[1]) : 1; traffic = argc > 2 ? atoi(argv[2]) : 0; vgabusy = argc > 3 ? atoi(argv[3]) : 0; lat = argc > 4 ? atoi(argv[4]) : 25;
    srand(seed); t = new Vtb_top; for (auto &b : mem) b = rand() % 5 ? rand() >> 7 : 255;
    t->snp_rdy = 1; t->reset = 1; for (int i = 0; i < 8; i++) step(); t->reset = 0; t->en = 1; step();
    const u32 CM = 0x123400, A = 0x200002, TEX = 0x400000; wr(10, CM); wr(28, 0); for (u32 w : hwdstep_prog) wr(27, w);
    wr(HWDR_ZERO, 0); wr(HWDK_C320, 320); wr(HWDK_C512, 512); wr(18, 0); idle();
    long cols = 0, drawn = 0, px = 0; uint64_t c0 = cyc; ebusy = 0;
    for (int w = 0; w < 1200; w++) {
        idle(); u32 um = A, dm = A + 700, uw = A + 1400, dw = A + 2100, sw = A + 2802, lw = A + 4202;
        int x1 = rand() % 320, x2 = x1 + rand() % 60; if (x2 > 319) x2 = 319;
        int wy = rand() % 3 ? 0 : rand() % 20, xb = rand() % 9, yb = rand() % 9, tx = rand() % 2 ? 1 << xb : 1 + rand() % (1 << xb), ty = 1 << yb, page = rand() & 3, masked = rand() & 1;
        if (rand() & 1) ty = 1 + rand() % ty;
        for (int x = x1; x <= x2; x++) { M<s16>(um + 2 * x) = rand() % 120 + wy; M<s16>(dm + 2 * x) = 80 + wy + rand() % 121; M<s16>(uw + 2 * x) = rand() % 240 - 40; M<s16>(dw + 2 * x) = rand() % 240 - 20; M<s32>(sw + 4 * x) = rand() % 200000; M<s32>(lw + 4 * x) = rand() % 2000; }
        s32 shade = rand() % 40 - 8, vis = rand() % 8192, xp = rand() % 256, ys = rand() * 3, zd = rand() * 3, hz = rand() % 200, p = 0; u32 src = TEX + rand() % 0x100000; u32 go = 1u << 30 | (u32)masked << 31;
        wr(16, (32 - 32) | yb << 4 | page << 8); wr(HWDR_X, x1); wr(HWDR_X2, 2 * x1); wr(HWDK_STOP, x2 + 1); wr(HWDK_UM, um); wr(HWDK_DM, dm); wr(HWDK_UWAL, uw); wr(HWDK_DWAL, dw); wr(HWDK_SWAL, sw); wr(HWDK_LWAL, lw);
        wr(HWDK_WY, wy); wr(HWDR_XPAN, xp); wr(HWDR_SHADE, shade); wr(HWDK_VIS, vis << 8); wr(HWDK_MAXSHADE, 31); wr(HWDK_TSIZX, tx); wr(HWDK_TSIZY, ty); wr(HWDK_YSCALE, ys); wr(HWDR_ZD, zd); wr(HWDK_HORIZ, hz - 1); wr(HWDR_SRC, src); wr(HWDR_ROW0, p); wr(HWDK_GO, go >> 16);
        wr(26, HWDP_WALL);
        for (int x = x1; x <= x2; x++, cols++) {
            int y1 = std::max(M<s16>(um + 2 * x) - wy, (int)M<s16>(uw + 2 * x)), y2 = std::min(M<s16>(dm + 2 * x) - wy, (int)M<s16>(dw + 2 * x)); if (y2 <= y1) continue;
            s32 swl = M<s32>(sw + 4 * x); int sh = shade + ((s32)(((int64_t)swl * vis) >> 16) >> 8); sh = sh < 0 ? 0 : sh > 31 ? 31 : sh;
            u32 i = (u32)(M<s32>(lw + 4 * x) + xp) % tx * ty, vi = (u32)swl * (u32)ys, v = zd + vi * (u32)(y1 - hz + 1); drawn++;
            for (int y = y1; y < y2; y++, v += vi, px++) { uint8_t c = mem[src + i + (yb ? v >> (32 - yb) : 0)]; u32 L = y * 320 + x; if (!masked || c != 255) ref[L & 3][(L & 0xFFFC) | page] = mem[CM + 256 * sh + c]; }
        }
    }
    idle(); long d = 0; for (int p = 0; p < 4; p++) for (int a = 0; a < 65536; a++) d += vga[p][a] != ref[p][a];
    printf("Build walls: seed %d traffic %d vgabusy %d lat %d: %ld columns, %ld drawn, %ld px, engine %.1f clk per column, CPU beats bad %ld, wrong pixels %ld%s\n", seed, traffic, vgabusy, lat, cols, drawn, px, double(ebusy) / cols, bad, d, d || bad ? "  FAIL" : "  ok");
    return d || bad;
}
