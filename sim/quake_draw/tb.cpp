// Quake drawing unit test: replays a frame's command list on the unit and compares every pixel and
// depth value with WinQuake's own routine (D_DrawSpans16 / D_DrawZSpans in C).
// tb FILE.ram ring words fb z          memory image from 2 MB up (hex addresses), or
// tb random seed surfaces              made-up surfaces
// options: -lat N -busy PCT -cpu PCT -png PREFIX
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cmath>
#include <deque>
#include <string>
#include <vector>
using std::vector;
static const uint32_t MB = 80u << 20;
static vector<uint8_t> mem(MB), ref;
static Vtb_top *t; static uint64_t cyc; static int lat = 9, busyp = 0, cpup = 0;
struct R { uint32_t a; int left; uint64_t at; bool cpu; };
static std::deque<R> q; static std::deque<uint32_t> cq; static int errs = 0; static uint64_t wr, rdb, crd, snps;
static bool cpu_pend = false;
static void tick() {
    t->m_busy = q.size() >= 6 || rand() % 100 < busyp;
    if (!t->reset && !cpu_pend && cpup && rand() % 100 < cpup && cq.size() < 2) { t->c_rd = 1; t->c_addr = (0x3000000 + (rand() & 0xFFFF80)) >> 3; t->c_burst = 16; cpu_pend = true; }
    t->snp_rdy = rand() & 1;
    t->eval();
    bool rd = t->m_rd && !t->m_busy, we = t->m_we && !t->m_busy, ct = cpu_pend && !t->c_busy;
    uint32_t a = t->m_addr; int bc = t->m_burst; uint64_t d = t->m_din; uint8_t be = t->m_be;
    if (t->snp_v && t->snp_rdy) snps++;
    if (t->m_valid && t->c_valid) { if (cq.empty() || *(uint64_t *)&mem[cq.front() * 8] != t->m_data) { errs++; printf("CPU got wrong data\n"); } else if (!(++cq.front() & 15)) cq.pop_front(); }
    t->clk = 1; t->eval(); t->clk = 0;
    if (ct) { cq.push_back(t->c_addr); t->c_rd = 0; cpu_pend = false; crd++; }
    if (we) { wr++; if (a * 8 >= MB) { printf("write outside %x\n", a * 8); exit(1); } for (int b = 0; b < 8; b++) if (be >> b & 1) mem[a * 8 + b] = d >> (8 * b); }
    if (rd) q.push_back({a, bc, cyc + lat, false});
    t->m_valid = 0;
    if (!q.empty() && cyc >= q.front().at) { R &r = q.front(); if (r.a * 8 >= MB) { printf("read outside %x\n", r.a * 8); exit(1); } t->m_data = *(uint64_t *)&mem[r.a * 8]; t->m_valid = 1; r.a++; rdb++; if (!--r.left) q.pop_front(); }
    t->eval(); cyc++;
}
static void reg(int n, uint32_t v) { t->cpu_addr = (0xCD080 + 4 * n) >> 3; t->cpu_be = n & 1 ? 0xF0 : 0x0F; t->cpu_data = n & 1 ? (uint64_t)v << 32 : v; t->cpu_we = 1; tick(); t->cpu_we = 0; tick(); }
static float F(uint32_t v) { float f; memcpy(&f, &v, 4); return f; }
static const int W = 320;
static uint64_t npx, nspan, nsurf; static vector<uint8_t> hit;
static double rc_s[65536 * 2];
static void reference(const uint32_t *p, int n, uint32_t fb, uint32_t zb) {
    int i = 0; const uint32_t *k = 0; int w = 0;
    while (i < n) {
        uint32_t c = p[i];
        if (c >> 31) { if ((c >> 24 & 127) == 1) { k = p + i + 1; w = c & 511; i += 15; nsurf++; } else i++; continue; }
        i++; nspan++;
        int u = c & 1023, v = c >> 10 & 1023, count = c >> 20 & 1023; npx += count;
        float su = F(k[0]), sv = F(k[1]), so = F(k[2]), tu = F(k[3]), tv = F(k[4]), to = F(k[5]), zu = F(k[6]), zv = F(k[7]), zo = F(k[8]);
        int sadj = k[9], tadj = k[10], bs = k[11], bt = k[12]; uint32_t base = k[13];
        float sdz = so + (float)v * sv + (float)u * su, tdz = to + (float)v * tv + (float)u * tu, zi = zo + (float)v * zv + (float)u * zu;
        double zi0 = (double)zo + (double)v * zv + (double)u * zu;
        uint8_t *d = &ref[fb + v * W + u]; int16_t *z = (int16_t *)&ref[zb + (v * W + u) * 2];
        int izi = (int)(int64_t)(zi0 * 0x8000 * 0x10000), izs = (int)(zu * 0x8000 * 0x10000);
        for (int j = 0; j < count; j++) { z[j] = izi >> 16; izi += izs; hit[v * W + u + j]++; }
        auto lim = [](int x, int lo, int hi) { return x > hi ? hi : x < lo ? lo : x; };
        float zz = 65536.0f / zi; int s = lim((int)(sdz * zz) + sadj, 0, bs), q = lim((int)(tdz * zz) + tadj, 0, bt);
        while (count > 0) {
            int sc = count > 16 ? 16 : count; count -= sc; int st = 0, tt = 0;
            float m = count ? 16 : sc - 1; sdz += su * m; tdz += tu * m; zi += zu * m; zz = 65536.0f / zi;
            int sn = lim((int)(sdz * zz) + sadj, 4096, bs), tn = lim((int)(tdz * zz) + tadj, 4096, bt);
            if (count) { st = (sn - s) >> 4; tt = (tn - q) >> 4; } else if (sc > 1) { st = (sn - s) / (sc - 1); tt = (tn - q) / (sc - 1); }
            do { *d++ = ref[base + (s >> 16) + (q >> 16) * w]; s += st; q += tt; } while (--sc);
            s = sn; q = tn;
        }
    }
}
static double rnd(double a, double b) { return a + (b - a) * (rand() / (double)RAND_MAX); }
static void pgm(std::string f, const vector<uint8_t> &m, uint32_t fb) { FILE *o = fopen(f.c_str(), "wb"); fprintf(o, "P5 320 200 255\n"); fwrite(&m[fb], 1, 64000, o); fclose(o); }
int main(int argc, char **argv) {
    vector<std::string> a; std::string png;
    for (int i = 1; i < argc; i++) { std::string s = argv[i]; if (s == "-lat") lat = atoi(argv[++i]); else if (s == "-busy") busyp = atoi(argv[++i]); else if (s == "-cpu") cpup = atoi(argv[++i]); else if (s == "-png") png = argv[++i]; else a.push_back(s); }
    uint32_t ring, fb, zb; int n; bool rn = a[0] == "random";
    if (!rn) {
        FILE *f = fopen(a[0].c_str(), "rb"); if (!f) return 2; size_t g = fread(&mem[0x200000], 1, MB - 0x200000, f); (void)g; fclose(f);
        ring = strtoul(a[1].c_str(), 0, 16); n = *(uint32_t *)&mem[strtoul(a[2].c_str(), 0, 16)]; fb = strtoul(a[3].c_str(), 0, 16); zb = strtoul(a[4].c_str(), 0, 16);
    } else {
        srand(atoi(a[1].c_str())); int ns = atoi(a[2].c_str()); ring = 0x300000; fb = 0x340000; zb = 0x360000; n = 0; uint32_t *p = (uint32_t *)&mem[ring];
        for (uint32_t i = 0x400000; i < 0x800000; i++) mem[i] = rand() >> 7;
        int y = 0;
        for (int s = 0; s < ns && y < 200; s++) {
            int mip = rand() & 3, w = (16 << (rand() % 5)) >> mip, h = (16 << (rand() % 5)) >> mip; float ms = 1.0f / (1 << mip);
            // plane at distance z0 around the view's middle, tilted
            double z0 = exp(rnd(log(20), log(3000))), zu = rnd(-.8, .8) / 160 / z0, zv = rnd(-.8, .8) / 160 / z0, an = rnd(0, 6.3), sc = rnd(.5, 1.5) * ms;
            float k[9] = {(float)(cos(an) * sc / 160), (float)(sin(an) * sc / 160), 0, (float)(-sin(an) * sc / 160), (float)(cos(an) * sc / 160), 0, (float)zu, (float)zv, (float)(1 / z0 - 160 * zu - 100 * zv)};
            k[2] = -160 * k[0] - 100 * k[1]; k[5] = -160 * k[3] - 100 * k[4];
            p[n++] = 0x81000000 | w; memcpy(&p[n], k, 36); n += 9; p[n++] = w * 32768; p[n++] = h * 32768; p[n++] = (w << 16) - 1; p[n++] = (h << 16) - 1; p[n++] = 0x400000 + (rand() % 0x380000 & ~3);
            for (int l = rand() % 6 + 1; l && y < 200; l--) { int x = rand() % 60; while (x < 320) { int c = rand() % 4 ? rand() % 100 + 1 : rand() % 6 + 1; if (x + c > 320) c = 320 - x; p[n++] = x | y << 10 | c << 20; x += c + rand() % 40; } y++; }
            if (n & 1) p[n++] = 0x80000000;
        }
    }
    ref = mem; hit.assign(64000, 0);
    vector<uint8_t> before = mem;
    reference((uint32_t *)&before[ring], n, fb, zb);
    for (int i = 0; i < 64000; i++) if (hit[i]) mem[fb + i] ^= 0x55;
    t = new Vtb_top; t->clk = 0; t->reset = 1; t->en = 0; t->cpu_we = 0; t->c_rd = 0; t->c_we = 0; t->m_valid = 0; for (int i = 0; i < 20; i++) tick();
    t->reset = 0; t->en = 1; for (int i = 0; i < 200; i++) tick();
    if (t->busy) { printf("busy after reset\n"); return 1; }
    reg(0, ring); reg(2, fb); reg(3, zb); reg(4, W);
    uint64_t c0 = cyc;
    // doorbells in pieces, always after a whole surface
    vector<int> db; for (int i = 0; i < n;) { uint32_t c = ((uint32_t *)&before[ring])[i]; if ((c >> 24) == 0x81 && i) db.push_back(i); i += (c >> 24) == 0x81 ? 15 : 1; } db.push_back(n);
    for (int e : db) { reg(1, e); if (rn) for (int i = rand() % 200; i > 0; i--) tick(); }
    while (t->busy && cyc < c0 + 5000000) tick();
    if (t->busy) { printf("HANG\n"); return 1; }
    int ov = 0, bad = 0, zbad = 0, z1 = 0, un = 0;
    for (int i = 0; i < 64000; i++) {
        if (hit[i] > 1) ov++;
        if (!hit[i]) { un += mem[fb + i] != before[fb + i] || memcmp(&mem[zb + 2 * i], &before[zb + 2 * i], 2); continue; }
        if (hit[i] > 1) continue;
        bad += mem[fb + i] != ref[fb + i]; int dz = *(int16_t *)&mem[zb + 2 * i] - *(int16_t *)&ref[zb + 2 * i]; z1 += dz && abs(dz) <= 1; zbad += abs(dz) > 1;
    }
    for (uint32_t i = 0x200000; i < MB; i++) if (mem[i] != before[i] && !(i >= fb && i < fb + 64000) && !(i >= zb && i < zb + 128000)) { printf("stray write %x\n", i); errs++; break; }
    if (!rn) { int same = 0, all = 0; for (int i = 0; i < 64000; i++) if (hit[i] == 1) { all++; same += mem[fb + i] == before[fb + i]; } printf("equal to the CPU's finished picture (with monsters): %d of %d\n", same, all); }
    if (un) errs++;
    printf("surfaces %llu spans %llu pixels %llu (drawn twice %d): %llu clocks, %.2f per pixel, %llu writes, %llu words read, cpu reads %llu, snoops %llu\n", (unsigned long long)nsurf, (unsigned long long)nspan, (unsigned long long)npx, ov, (unsigned long long)(cyc - c0), double(cyc - c0) / npx, (unsigned long long)wr, (unsigned long long)rdb, (unsigned long long)crd, (unsigned long long)snps);
    printf("pixels that differ %d (%.3f%%), depth off by one %d, by more %d, outside the spans %d, errors %d\n", bad, 100.0 * bad / npx, z1, zbad, un, errs);
    if (png != "") { pgm(png + "_unit.pgm", mem, fb); pgm(png + "_ref.pgm", ref, fb); }
    return errs || zbad > 20 || bad > npx / 50;
}
