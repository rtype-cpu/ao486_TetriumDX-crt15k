// SPDX-License-Identifier: GPL-3.0-or-later
// The BIOS enables the mouse again and again (INT 15h C200, as mouse drivers do at a reset) while the HPS
// polls the port: counts the times its answer never comes.  args: runs, poll interval, I/O interval, seed
#include "Vtop.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
Vtop*t; long cyc=0; int pi=1500; long nextp=1000; long wet=-1; int cmds=0,lastc=0; int hpsd=2000; bool pg=false; 
void tick(){ t->poll=0; t->we=0; if(cyc>=nextp){t->poll=1; nextp=cyc+pi/2+rand()%pi; pg=true;} if(wet>=0&&cyc>=wet){t->we=1;t->mw=0xFA;wet=-1;}
 bool p=t->poll; t->clk=0;t->eval();t->clk=1;t->eval();cyc++; if(p&&(t->pd&0x100)){cmds++;lastc=t->pd&255;wet=cyc+hpsd/2+rand()%hpsd;} }
int gap=60; void idle(int n){while(n-->0)tick();}
int in(int a){idle(gap/2+rand()%gap);t->a=a;t->rd=1;tick();t->rd=0;int v=t->q;return v;}
void out(int a,int v){idle(gap/2+rand()%gap);t->a=a;t->wr=1;t->wd=v;tick();t->wr=0;}
const char*where="";
bool wt(int m,int v,const char*w){where=w;long c0=cyc;while((in(4)&m)!=v)if(cyc-c0>400000)return false;return true;}
bool inh(){ if(!wt(2,0,"inh1"))return 0;out(4,0x20);if(!wt(1,1,"inh2"))return 0;int c=in(0);if(!wt(2,0,"inh3"))return 0;out(4,0x60);out(0,(c&0xfd)|0x20);return 1;}
bool enab(){ if(!wt(2,0,"en1"))return 0;out(4,0x20);if(!wt(1,1,"en2"))return 0;int c=in(0);if(!wt(2,0,"en3"))return 0;out(4,0x60);out(0,(c|2)&0xdf);return 1;}
int main(int c,char**v){Verilated::commandArgs(c,v);int N=atoi(v[1]);pi=atoi(v[2]);gap=atoi(v[3]);srand(atoi(v[4]));t=new Vtop;t->rst_n=0;idle(20);t->rst_n=1;out(4,0x60);out(0,0x47);idle(30000);
 int bad=0;for(int i=0;i<N;i++){int c0=cmds;bool ok=inh();idle(rand()%3000);ok=ok&&inh();idle(rand()%3000);ok=ok&&inh();if(ok){ok=wt(2,0,"snd");out(4,0xD4);out(0,0xF4);if(ok)ok=wt(0x21,0x21,"ack");int d=in(0);if(ok&&d!=0xFA)printf("got %x\n",d);if(ok)ok=enab();}
  if(!ok){bad++;if(bad<6)printf("stuck in %s at run %d, commands HPS saw %d last %02x, fsm %d hd %d\n",where,i,cmds-c0,lastc,t->st,t->hd);t->rst_n=0;idle(5);t->rst_n=1;out(4,0x60);out(0,0x47);idle(300000);}
  idle(rand()%40000);}
 printf("poll %d gap %d: %d of %d stuck, cycles %ld\n",pi,gap,bad,N,cyc);return bad!=0;}
