// Draws pictures with the menu on top, random commands in between, and prints a hash of every picture
#include "Vosd.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
static Vosd *t; static unsigned long long s, h; static int st = 0; static long n = 0; static int lit;
static unsigned rnd() { s = s * 6364136223846793005ULL + 1442695040888963407ULL; return s >> 33; }
static int q[600], qh = 0, qt = 0, ph = 0;                                  // command words: -1 ends a command
static void tick(int de, int hs, int vs) {
    if (qh != qt) { if (ph == 0) { if (q[qh] < 0) t->io_osd = 0; else { t->io_osd = 1; t->io_din = q[qh]; } } t->io_strobe = ph == 2 && q[qh] >= 0; if (++ph == 5) { ph = 0; qh = (qh + 1) % 600; } }
    t->de_in = de; t->hs_in = hs; t->vs_in = vs; t->din = (n * 0x10307) & 0xFFFFFF;
    t->clk_sys = t->clk_video = 1; t->eval(); t->clk_sys = t->clk_video = 0; t->eval(); n++;
    static int d[4]; int now = t->dout; lit += now != d[2] && t->de_out; d[3] = d[2]; d[2] = d[1]; d[1] = d[0]; d[0] = t->din;     // dots the menu changed
    h = (h ^ (t->dout | (unsigned long long)t->de_out << 24 | (unsigned long long)t->hs_out << 25 | (unsigned long long)t->vs_out << 26 | (unsigned long long)t->osd_status << 27)) * 1099511628211ULL;
}
static void put(int w) { q[qt] = w; qt = (qt + 1) % 600; }
int main(int c, char **v) {
    t = new Vosd; s = atoi(v[1]) * 991 + 3; int W = atoi(v[2]), HT = atoi(v[3]), V = atoi(v[4]), VT = atoi(v[5]), P = atoi(v[6]), turn = atoi(v[7]);
    put(0x20); for (int i = 0; i < 40; i++) put(rnd() & 255); put(-1);
    for (int f = 0; f < P; f++) {
        h = 1469598103934665603ULL; bool ev = (f % 4) == 3;
        for (int y = 0; y < VT; y++) for (int x = 0; x < HT; x++) {
            // commands arrive in the first lines of a picture, well before its end (a command in the last pixels may count a picture later)
            if (ev && y == 5 && x == 0) {
                int k = rnd() % 5;
                if (f == 3 || k == 0) { put(0x20); for (int i = 0; i < 256; i++) put(rnd() & 255); put(-1); put(rnd() & 1 ? 0x41 : 0x49); put(-1); } else if (k == 1 && (rnd() & 1)) { put(0x40); put(-1); }
                else if (k == 2) { put(0x45); put(rnd() % 200); put(rnd() % 100); put((rnd() % 16 + 1) * 8 / 8); put(rnd() % 8 + 1); put(turn ? rnd() & 3 : 0); put(-1); }
                else if (k == 3) { put(0x49); put(-1); } else { put(0x20 | (rnd() & 7)); for (int i = 0; i < 256; i++) put(rnd() & 255); put(-1); }
            }
            tick(y < V && x < W, x > W + 20 && x < W + 60, y > V + 3 && y < V + 6);
        }
        printf("%d %016llx %d\n", f, h, lit); lit = 0;
    }
}
