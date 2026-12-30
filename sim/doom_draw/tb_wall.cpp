// Random walls through the step engine (step/doomwall.py) against a C model of FastDoom's
// R_RenderSegLoop: every pixel and every byte of the memory.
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
#define W(T, a) (*(T *)&model[a])
int main(int argc, char **argv) {
    int seed = argc > 1 ? atoi(argv[1]) : 1; traffic = argc > 2 ? atoi(argv[2]) : 0; vgabusy = argc > 3 ? atoi(argv[3]) : 0; lat = argc > 4 ? atoi(argv[4]) : 25;
    int draw = argc > 5 ? atoi(argv[5]) : 1;
    srand(seed); t = new Vtb_top; for (auto &b : mem) b = rand() >> 7;
    t->snp_rdy = 1; t->reset = 1; for (int i = 0; i < 8; i++) step(); t->reset = 0; t->en = 1; step();
    const u32 CM = 0x123400, TAN = 0x200000, XTOV = 0x210004, CC = 0x211002, FC = 0x212006, LIGHT = 0x213002, PL = 0x214000, OP = 0x240002, TEX = 0x300000;
    std::vector<uint8_t> model;
    for (int i = 0; i < 4096; i++) M<s32>(TAN + 4 * i) = (s32)(tan((i - 2048 + .5) * M_PI / 4096) * 65536);
    for (int x = 0; x <= 320; x++) M<u32>(XTOV + 4 * x) = (u32)(s32)(atan((160.0 - x) / 160) / M_PI * 2147483648.0);
    for (int i = 0; i < 16 * 48; i++) M<s16>(LIGHT + 2 * i) = (rand() & 31) << 11;
    wr(10, CM); wr(8, 0x4000); wr(9, 84);
    wr(28, 0); for (u32 w : hwstep_prog) wr(27, w);
    wr(HWR_ZERO, 0); wr(HWR_ONE, 1); wr(HWR_M1, -1); wr(HWR_TAN, TAN); wr(HWK_XTOV, XTOV); wr(HWK_CC, CC); wr(HWK_FC, FC); wr(HWK_SH15, 32768); wr(HWK_VH, 168);
    long lines = 0; idle(); long cols = 0, drawn = 0, px = 0; uint64_t c0 = cyc; ebusy = 0; long badm = 0;
    for (int fr = 0; fr < 60; fr++) {
        idle(); for (int x = 0; x < 320; x++) { M<s16>(CC + 2 * x) = -1; M<s16>(FC + 2 * x) = 168; }
        for (int i = 0; i < 0x1000; i++) mem[PL + i] = 0xFF;
        wr(11, 0); model = mem; int nw = 25; u32 op = OP;
        for (int w = 0; w < nw; w++) {
            // a random wall: what R_StoreWallRange sets up
            int x1 = rand() % 320, x2 = x1 + rand() % 60; if (x2 > 319) x2 = 319; if (w == nw - 1) { x1 = 0; x2 = 319; }
            s32 sc = 0x1000 + rand() % (rand() % 4 ? 0x20000 : 0x400000), sc2 = 0x1000 + rand() % 0x40000, sst = x2 > x1 ? (sc2 - sc) / (x2 - x1) : 0;
            s32 wt = (rand() % 200 - 40) << 12, wb = wt - (rand() % 250 << 12), wh = wt - (rand() % 100 << 12), wl = wb + (rand() % 100 << 12), cy = 84 << 12;
            s32 tf = cy - fmul(wt, sc), ts = fmul(sst, wt), bf = cy - fmul(wb, sc), bs = fmul(sst, wb), ph = cy - fmul(wh, sc), phs = fmul(sst, wh), pl = cy - fmul(wl, sc), pls = fmul(sst, wl);
            bool solid = w % 4 == 3, mc = rand() & 1, mf = rand() & 1, top = !solid && rand() & 1, bot = !solid && rand() & 1, msk = !solid && rand() % 4 == 0, tex = solid || top || bot || msk;
            s32 off = rand() * 3, dist = rand() & 0xFFFFFFF; u32 ca = rand() * 2u + 7; s32 tm[2] = {(s32)rand(), (s32)rand()};
            u32 src[2], mask[2], hgt[2]; for (int i = 0; i < 2; i++) { mask[i] = (16 << rand() % 5) - 1; hgt[i] = rand() % 3 ? 128 : 1 + rand() % 128; src[i] = TEX + (rand() % 8) * 65536 + rand() % 64; }
            u32 cp = PL + 700 * (rand() % 2) + 8, fp = PL + 1400 + 700 * (rand() % 2) + 8, dummy = PL + 0x1000, mc_t = op - 2 * x1; if (msk) op += 2 * (x2 - x1 + 1);
            u32 li = LIGHT + 96 * (rand() % 16); 
            // commands
            wr(HWR_X, x1); wr(HWR_X2, 2 * x1); wr(HWK_STOP, x2 + 1); wr(HWR_TOPFRAC, tf); wr(HWK_TOPSTEP, ts); wr(HWR_BOTFRAC, bf); wr(HWK_BOTSTEP, bs); wr(HWR_SCALE, sc); wr(HWK_SCALESTEP, sst);
            wr(HWR_CANG, ca); wr(HWR_DIST, dist); wr(HWR_OFF, off); wr(HWK_LIGHTS, li);
            wr(HWK_CTOP, mc ? cp : dummy); wr(HWK_CBOT, mc ? cp + 330 : dummy); wr(HWK_FTOP, mf ? fp : dummy); wr(HWK_FBOT, mf ? fp + 330 : dummy);
            wr(HWR_SRC1, src[0]); wr(HWK_MASK1, mask[0]); wr(HWK_HGT1, hgt[0]); wr(HWK_MID1, tm[0]); wr(HWR_SRC2, src[1]); wr(HWK_MASK2, mask[1]); wr(HWK_HGT2, hgt[1]); wr(HWK_MID2, tm[1]);
            wr(HWR_PIXHIGH, top ? ph : -(1 << 30)); wr(HWK_HIGHSTEP, top ? phs : 0); wr(HWR_PIXLOW, bot ? pl : 1 << 30); wr(HWK_LOWSTEP, bot ? pls : 0);
            wr(HWK_CKEEP, top || mc ? 32767 : -32768); wr(HWK_FKEEP, bot || mf ? -32768 : 32767); wr(HWK_MSK, msk ? mc_t : dummy);
            if (solid) wr(3, tm[0]);
            if (tex && !bot && !solid) wr(3, tm[0]);
            wr(26, solid ? HWP_SOLID : !tex ? HWP_PLAIN : bot ? HWP_TWO : HWP_TOP); if (rand() % 3 == 0) { wr(HWR_X2, MARK + 254); wr(HWR_A, MARK); wr(HWR_I, ++mseq); wr(26, HWP_MARK); }
            // the same by R_RenderSegLoop, on a copy of the memory
            auto column = [&](int x, int yl, int yh, int i, s32 tcol, u32 is, int cm) {
                u32 s = src[i] + (tcol & mask[i]) * hgt[i], f = tm[i] + (u32)(yl - 84) * is; drawn++;
                for (int y = yl; y <= yh; y++, f += is, px++) ref[x & 3][(0x4000 + y * 80 + (x >> 2)) & 0xFFFF] = mem[CM + 256 * cm + mem[s + (f >> 16 & 127)]]; };
            for (int x = x1; x <= x2; x++, cols++) {
                int cc = W(s16, CC + 2 * x), fc = W(s16, FC + 2 * x), yl = (tf + 4095) >> 12, yh, a, b, mid; if (yl < cc + 1) yl = cc + 1;
                if (mc) { a = cc + 1; b = yl - 1; if (b >= fc) b = fc - 1; if (a <= b) { model[cp + x] = a; model[cp + 330 + x] = b; } }
                yh = bf >> 12; if (yh >= fc) yh = fc - 1;
                if (mf) { a = yh + 1; b = fc - 1; if (a <= cc) a = cc + 1; if (a <= b) { model[fp + x] = a; model[fp + 330 + x] = b; } }
                s32 tcol = 0; u32 is = 0; int cm = 0;
                if (tex) { u32 an = (ca + W(u32, XTOV + 4 * x)) >> 19; tcol = (s32)((u32)off - (u32)fmul(W(s32, TAN + 4 * an), dist)) >> 16; int ix = (u32)sc >> 12; if (ix > 47) ix = 47; cm = M<u16>(li + 2 * ix) >> 11; is = 0xFFFFFFFFu / (u32)sc; }
                if (solid) { if (yl <= yh) column(x, yl, yh, 0, tcol, is, cm); cc = 168; fc = -1; }
                else {
                    if (top) { mid = ph >> 12; ph -= phs; if (mid >= fc) mid = fc - 1; if (mid < yl) cc = yl - 1; else { column(x, yl, mid, 0, tcol, is, cm); cc = mid; } } else if (mc) cc = yl - 1;
                    if (bot) { mid = (pl + 4095) >> 12; pl -= pls; if (mid <= cc) mid = cc + 1; if (mid > yh) fc = yh + 1; else { column(x, mid, yh, 1, tcol, is, cm); fc = mid; } } else if (mf) fc = yh + 1;
                    if (msk) W(s16, mc_t + 2 * x) = tcol; }
                sc += sst; tf -= ts; bf -= bs; W(s16, CC + 2 * x) = cc; W(s16, FC + 2 * x) = fc;
            }
            if (rand() % 3 == 0) {                 // openings
                wr(HWR_X, x1); wr(HWR_X2, 2 * x1); wr(HWK_SRC, CC); wr(HWK_DST, op - 2 * x1); wr(26, HWP_COPY);
                for (int x = x1; x <= x2; x++, op += 2) W(s16, op) = W(s16, CC + 2 * x);
            }
        }
        idle(); memcpy(&model[MARK], &mem[MARK], 256); lines += wrote.size(); *(u32 *)&model[PL + 0x1000] = M<u32>(PL + 0x1000);
        for (int i = 0; i < 700; i++) model[PL + 0x1000 + i] = mem[PL + 0x1000 + i];       // the unused marks' place
        for (size_t i = 0; i < mem.size(); i++) if (mem[i] != model[i]) { if (badm++ < 5) printf("memory %zx: %02x, should be %02x (frame %d)\n", i, mem[i], model[i], fr); }
    }
    long d = 0; for (int p = 0; p < 4; p++) for (int a = 0; a < 65536; a++) d += vga[p][a] != ref[p][a];
    long ns = 0; ns = lines;
    printf("seed %d traffic %d vgabusy %d lat %d: %ld wall columns, %ld drawn, %ld px, %.1f clk per column, engine %.1f, %.2f lines dropped per column, CPU beats %ld bad %ld, wrong pixels %ld, wrong memory %ld, lines not dropped at the end %ld%s\n",
        seed, traffic, vgabusy, lat, cols, drawn, px, double(cyc - c0) / cols, double(ebusy) / cols, double(snoops) / cols, cbeats, bad, d, badm, ns, d || bad || badm || ns ? "  FAIL" : "  ok");
    printf("fences %ld, lines not told in time %ld\n", fences, fbad);
    return d || bad || badm || ns || fbad || !fences;
}
