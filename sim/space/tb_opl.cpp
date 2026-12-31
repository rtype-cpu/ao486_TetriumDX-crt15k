// Plays the same random register writes into the FM chip and prints every sample (run.sh compares two versions)
#include "Vopl3.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
static Vopl3 *t; static long n = 0, ns = 0; static bool late;
static unsigned long long s = 1;
static unsigned rnd() { s = s * 6364136223846793005ULL + 1442695040888963407ULL; return s >> 33; }
static void tick() {
    t->clk = 1; t->clk_host = 1; t->eval(); t->clk = 0; t->clk_host = 0; t->eval(); n++;
    if (t->sample_valid) { ns++; printf("%ld %d %d\n", n, (short)t->sample_l, (short)t->sample_r); }
}
static void wr(int a, int d) { t->address = a; t->din = d; t->cs_n = 0; t->wr_n = 0; tick(); tick(); tick(); t->wr_n = 1; t->cs_n = 1; for (int i = 0; i < 12; i++) tick(); }
static void reg(int b, int r, int d) { wr(b * 2, r); wr(b * 2 + 1, d); }
int main(int c, char **v) {
    t = new Vopl3; s = atoi(v[1]) * 77771ULL + 5; int mode = atoi(v[2]); long N = atol(v[3]);   // mode: 0 OPL2, 1 OPL3, 2 OPL3 4-op, 3 rhythm
    t->clk = 0; t->cs_n = t->wr_n = t->rd_n = 1; t->ic_n = 0; for (int i = 0; i < 40; i++) tick(); t->ic_n = 1; for (int i = 0; i < 3000; i++) tick();
    if (mode == 1 || mode == 2) reg(1, 5, 1);
    if (mode == 2) { int k = rnd() & 63; k = (k & 31) | ((k & 4) << 3); reg(1, 4, k); }        // bits 5 and 2 alike: the old chip mixed them up
    int banks = (mode == 1 || mode == 2) ? 2 : 1;
    while (ns < N) {
        int b = rnd() % banks, k = rnd() % 12, o = rnd() % 22, ch = rnd() % 9, d = rnd() & 255;
        if (k < 2) reg(b, 0x20 + o, d); else if (k < 3) reg(b, 0x40 + o, d & 0xDF); else if (k < 5) reg(b, 0x60 + o, d | 0x40);
        else if (k < 6) reg(b, 0x80 + o, d); else if (k < 7) reg(b, 0xE0 + o, d); else if (k < 8) reg(b, 0xA0 + ch, d);
        else if (k < 10) reg(b, 0xB0 + ch, d | ((rnd() & 3) ? 0x20 : 0)); else if (k < 11) reg(b, 0xC0 + ch, d | 0x30);
        else if (mode == 3) reg(0, 0xBD, d | 0x20); else reg(0, 0xBD, d & 0xDF);
        if (mode == 2 && !(rnd() & 31)) { int q = rnd() & 63; q = (q & 31) | ((q & 4) << 3); reg(1, 4, q); }
        for (int w = (rnd() & 7) ? rnd() % 40 : rnd() % 9000; w > 0; w--) tick();
    }
}
