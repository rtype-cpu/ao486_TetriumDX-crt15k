// Random floors, ceilings, skies and column lists through the step engine (step/doomwall.py) against a C
// model of FastDoom's R_DrawPlanes, R_DrawSky and R_DrawColumn: every pixel.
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
#include <map>
static const u32 MARK = 0x3F0000; static uint16_t mseq; static uint64_t markc; static long fences, fbad; static std::map<u32, uint64_t> firstw;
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
    if (t->m_we && !t->m_busy && !cw) { for (int b = 0; b < 8; b++) if (t->m_be >> b & 1) mem[(size_t)t->m_addr * 8 + b] = t->m_din >> (8 * b); wrote.insert(t->m_addr >> 4); firstw.emplace(t->m_addr >> 4, cyc); if (t->m_addr == MARK >> 3 && !markc) markc = cyc; }
    if (t->snp_v && t->snp_rdy) { if (t->snp_a == MARK >> 7 && markc) { fences++; for (auto &f : firstw) if (f.second < markc && f.first >> 1 != MARK >> 8) fbad++; markc = 0; } firstw.erase(t->snp_a); wrote.erase(t->snp_a); snoops++; }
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


#include "step/hwstep.h"
#include <cmath>
template <class T> static T &M(u32 a) { return *(T *)&mem[a]; }
typedef int32_t s32; typedef int16_t s16; typedef uint16_t u16;
static s32 fmul(s32 a, s32 b) { return (s32)(((int64_t)a * b) >> 16); }
int main(int argc, char **argv) {
    int seed = argc > 1 ? atoi(argv[1]) : 1; traffic = argc > 2 ? atoi(argv[2]) : 0; vgabusy = argc > 3 ? atoi(argv[3]) : 0; lat = argc > 4 ? atoi(argv[4]) : 25;
    srand(seed); t = new Vtb_top; for (auto &b : mem) b = rand() >> 7;
    t->snp_rdy = 1; t->reset = 1; for (int i = 0; i < 8; i++) step(); t->reset = 0; t->en = 1; step();
    const u32 CM = 0x123400, SIN = 0x200000, XTOV = 0x210004, LIGHT = 0x213002, PL = 0x214000, START = 0x218006, YS = 0x219004, DS = 0x21A008, TAB = 0x21C000, LIST = 0x220010, FLAT = 0x300000, SKY = 0x380000;
    for (int i = 0; i < 10240; i++) M<s32>(SIN + 4 * i) = (s32)(sin((i + .5) * M_PI / 4096) * 65536);
    for (int x = 0; x <= 320; x++) { double a = atan((160.0 - x) / 160); M<u32>(XTOV + 4 * x) = (u32)(s32)(a / M_PI * 2147483648.0); M<s32>(DS + 4 * x) = 65536 / cos(a); }
    for (int y = 0; y < 168; y++) M<s32>(YS + 4 * y) = (s32)(160 * 65536.0 / fabs(y - 84 + .5));
    for (int i = 0; i < 16 * 128; i++) M<s16>(LIGHT + 2 * i) = (rand() & 31) << 11;
    wr(10, CM); wr(8, 0x4000); wr(9, 84); wr(28, 0); for (u32 w : hwstep_prog) wr(27, w);
    wr(HWR_ZERO, 0); wr(HWR_ONE, 1); wr(HWR_M1, -1); wr(HWK_XTOV, XTOV); wr(HWK_SH15, 32768);
    idle(); long planes = 0, spans = 0, skies = 0, colsn = 0, px = 0; uint64_t c0 = cyc; ebusy = 0;
    for (int n = 0; n < 500; n++) {
        idle(); u32 top = PL + rand() % 64 + 1, bot = top + 322; bool sky = n % 5 == 4;
        int x1 = rand() % 320, x2 = x1 + rand() % 320; if (x2 > 319) x2 = 319; if (n < 3) x2 = x1;
        for (int i = 0; i < 700; i++) mem[top - 1 + i] = i < 322 ? 255 : rand() % 168;
        int a = rand() % 168, b = rand() % 168, jump = 1 + rand() % 20;
        for (int x = x1; x <= x2; x++) { if (rand() % jump == 0) { a = rand() % 168; b = rand() % 168; } a += rand() % 3 - 1; b += rand() % 4 - 2; a = std::min(std::max(a, 0), 167); b = std::min(std::max(b, 0), 167); if (a <= b) { mem[top + x] = a; mem[bot + x] = b; } }
        u32 va = rand() * 2u; s32 h = rand() % (400 << 16), vx = rand() * 3, vy = rand() * 3, bx = rand() % 820 - 410, by = rand() % 820 - 410; u32 li = LIGHT + 256 * (rand() % 16), flat = FLAT + 4096 * (rand() % 64);
        static s32 vx_, vy_, bx_, by_; static u32 va_;
        if (n % 25 == 0) { va_ = va; vx_ = vx; vy_ = vy; bx_ = bx; by_ = by; wr(HWR_VA, va); for (int x = 0; x < 320; x++) { u32 an = (va + M<u32>(XTOV + 4 * x)) >> 19; M<s32>(TAB + 16 * x) = M<s32>(DS + 4 * x); M<s32>(TAB + 16 * x + 4) = M<s32>(SIN + 8192 + 4 * an); M<s32>(TAB + 16 * x + 8) = M<s32>(SIN + 4 * an); } wr(HWR_VX, vx); wr(HWR_VY, vy);
            wr(HWK_START, START); wr(HWK_YSLOPE, YS); wr(HWK_TDIST, TAB); wr(HWK_TCOS, TAB + 4); wr(HWK_TSIN, TAB + 8); wr(HWK_BXS, bx * 1024); wr(HWK_BYS, by * 1024); }   // once per picture, as the game does
        va = va_; vx = vx_; vy = vy_; bx = bx_; by = by_;
        wr(HWR_X, x1); wr(HWK_CTOP, top); wr(HWK_CBOT, bot);
        if (sky) {
            int cm = rand() & 31, w = 255, hg = 128; u32 is = 0x8000 + rand() % 0x10000, tm = 100 << 16; skies++;
            wr(HWK_STOP, x2 + 1); wr(2, is); wr(3, tm); wr(29, cm); wr(HWR_SRC2, SKY); wr(HWK_MASK2, w); wr(HWK_HGT2, hg); wr(26, HWP_SKY); wr(HWR_VY, vy);
            for (int x = x1; x <= x2; x++, colsn++) { int yl = mem[top + x], yh = mem[bot + x]; u32 s = SKY + ((va + M<u32>(XTOV + 4 * x)) >> 22 & w) * hg, f = tm + (u32)(yl - 84) * is;
                for (int y = yl; y <= yh; y++, f += is, px++) ref[x & 3][(0x4000 + y * 80 + (x >> 2)) & 0xFFFF] = mem[CM + 256 * cm + mem[s + (f >> 16 & 127)]]; }
            continue;
        }
        if (n % 10 == 3) {                       // sprite columns from a list
            static u32 lp; int k = 1 + rand() % 90; u32 a0 = LIST + 16 * (lp = (lp + 90) % 900), a = a0; int x = rand() % 230;
            for (int c = 0; c < k; c++, a += 16, colsn++, x += rand() % 5 == 0 ? 2 : 1) {
                int yl = rand() % 168, yh = rand() % 168, cm = rand() & 31; u32 is = 0x2000 + rand() % 0x20000, tm = rand() & 0x7FFFFF, src = SKY + rand() % 30000;
                M<u32>(a) = src; M<u32>(a + 4) = cm << 27 | is; M<u32>(a + 8) = tm; M<u32>(a + 12) = x | yl << 16 | yh << 24;
                u32 f = tm + (u32)(yl - 84) * is; for (int y = yl; y <= yh; y++, f += is, px++) ref[x & 3][(0x4000 + y * 80 + (x >> 2)) & 0xFFFF] = mem[CM + 256 * cm + mem[src + (f >> 16 & 127)]];
            }
            wr(HWR_X, a0); wr(HWK_STOP, a); wr(26, HWP_LIST); skies++; continue;
        }
        planes++; wr(1, flat); wr(HWK_STOP, x2 + 2); wr(HWR_T1, 255); wr(HWR_B1, 0); 
        wr(HWK_HEIGHT, h); wr(HWK_LIGHTS, li); wr(26, HWP_PLANE);
        static int st[256]; auto map = [&](int y, int xe) {
            int xs = st[y]; s32 d = fmul(h, M<s32>(YS + 4 * y)); u32 stp = ((u32)((int64_t)d * bx >> 6) & 0xFFFF0000) | ((u32)((int64_t)d * by >> 22) & 0xFFFF);
            u32 an = (va + M<u32>(XTOV + 4 * xs)) >> 19; s32 len = fmul(d, M<s32>(DS + 4 * xs));
            u32 f = (((u32)vx + (u32)fmul(M<s32>(SIN + 8192 + 4 * an), len)) << 10 & 0xFFFF0000) | ((u32)((s32)((u32)vy - (u32)fmul(M<s32>(SIN + 4 * an), len)) >> 6) & 0xFFFF);
            int cm = M<u16>(li + 2 * (d >= 128 << 20 ? 127 : d >> 20)) >> 11; spans++;
            for (int x = xs; x <= xe; x++, f += stp, px++) ref[x & 3][(0x4000 + y * 80 + (x >> 2)) & 0xFFFF] = mem[CM + 256 * cm + mem[flat + ((f >> 10 & 63) << 6 | f >> 26)]]; };
        for (int x = x1; x <= x2 + 1; x++, colsn++) {
            int t1 = mem[top + x - 1], b1 = mem[bot + x - 1], t2 = mem[top + x], b2 = mem[bot + x];
            if (x == x1) t1 = 255; if (x == x2 + 1) t2 = 255;
            while (t1 < t2 && t1 <= b1) map(t1++, x - 1);
            while (b1 > b2 && b1 >= t1) map(b1--, x - 1);
            while (t2 < t1 && t2 <= b2) st[t2++] = x;
            while (b2 > b1 && b2 >= t2) st[b2--] = x;
        }
    }
    idle(); long d = 0; for (int p = 0; p < 4; p++) for (int a = 0; a < 65536; a++) d += vga[p][a] != ref[p][a];
    printf("Floors: seed %d traffic %d vgabusy %d lat %d: %ld planes, %ld spans, %ld skies and lists, %ld columns, %ld px, engine %.1f clk per span, CPU beats bad %ld, wrong pixels %ld%s\n", seed, traffic, vgabusy, lat, planes, spans, skies, colsn, px, double(ebusy) / spans, bad, d, d || bad ? "  FAIL" : "  ok");
    return d || bad;
}
