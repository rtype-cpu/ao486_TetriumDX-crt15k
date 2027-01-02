// tbg.cpp: runs a QEMU snapshot (registers + 64 MB RAM) on the RTL core with ao486's memory timing; logs EIP and clock of every retired instruction
#include "Vtetrium_core.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <vector>
#include <string>
#include <map>
static uint8_t *M; static const uint32_t MB=64u<<20, STB=0xFF800000u; static uint8_t stub[0x4000];
static uint32_t rd32(uint32_t p){uint32_t v;memcpy(&v,M+(p&(MB-1)),4);return v;} static void wr32(uint32_t p,uint32_t v){memcpy(M+(p&(MB-1)),&v,4);}
static uint8_t mrd(uint32_t a){ if(a>=STB&&a<STB+sizeof stub)return stub[a-STB]; return a<MB?M[a]:0xFF;}
static void mwr(uint32_t a,uint8_t v){ if(a>=STB&&a<STB+sizeof stub)stub[a-STB]=v; else if(a<MB&&!(a>=0xC0000&&a<0x100000))M[a]=v;}
struct R{uint32_t gpr[8],eip,efl,cr0,cr3,gb,gl,ib,il;struct{uint32_t sel,base,lim,at;}s[8];int cpl;}; // s: ES CS SS DS FS GS LDT TR
double sc_time_stamp(){return 0;}
#ifndef DBG
#define DBG
#endif
int main(int c,char**v){
  const char*pre=v[1]; long n=atol(v[2]); uint32_t E1=strtoul(v[5],0,16),E2=strtoul(v[6],0,16),H=strtoul(v[7],0,16); int irqp=c>8?atoi(v[8]):0; srand(irqp); int lat=c>3?atoi(v[3]):14; std::string P=pre; M=(uint8_t*)calloc(MB,1);
  FILE*f=fopen((P+".mem").c_str(),"rb"); if(!f||fread(M,1,MB,f)!=MB){puts("mem?");return 1;} fclose(f);
  R r; f=fopen((P+".reg").c_str(),"rb"); if(!f||fread(&r,sizeof r,1,f)!=1){puts("reg?");return 1;} fclose(f);
  // stub: real mode at STB: load flat GDT, protected mode, paging, the game's tables and registers, iretd
  uint8_t*q=stub; auto b=[&](std::initializer_list<int>x){for(int i:x)*q++=i;}; auto d=[&](uint32_t x){memcpy(q,&x,4);q+=4;}; auto w=[&](uint32_t x){memcpy(q,&x,2);q+=2;};
  const uint32_t G=0x800,PT=0x1000; uint64_t gd[4]={0,0x00CF9B000000FFFFull,0x00CF93000000FFFFull,0}; memcpy(stub+G,gd,32);
  auto pdesc=[&](int o,uint32_t base,uint32_t lim){uint16_t l=lim;memcpy(stub+o,&l,2);memcpy(stub+o+2,&base,4);};
  pdesc(0x7F0,STB+G,31); pdesc(0x7E0,r.gb,r.gl); pdesc(0x7D0,r.ib,r.il);
  auto lin=[&](uint32_t a)->uint32_t{ if(!(r.cr0>>31))return a; uint32_t e=rd32((r.cr3&~0xFFFu)+(a>>22)*4); if(!(e&1))return ~0u; e=rd32((e&~0xFFFu)+((a>>12)&1023)*4); return e&1?(e&~0xFFFu)|(a&0xFFF):~0u;};
  if(r.s[7].sel&~3u){uint32_t p=lin(r.gb+(r.s[7].sel&~7u)+4); if(p!=~0u)wr32(p,rd32(p)&~0x200u);}
  if(r.cr0>>31){ uint32_t pd=(r.cr3&~0xFFFu)+(STB>>22)*4; if(rd32(pd)&1)puts("PDE in use"); 
    for(int i=0;i<4;i++){uint32_t e=(STB+i*4096)|7|0x60;memcpy(stub+PT+i*4,&e,4);} wr32(pd,(STB+PT)|0x27);}
  // 16 bit: 66 0F 01 16 lgdt [cs:7F0]
  b({0x2E,0x66,0x0F,0x01,0x16});w(0x7F0); b({0x66,0xB8});d(0x11); b({0x0F,0x22,0xC0}); b({0x66,0xEA});d(STB+(q-stub)+6);w(8);
  b({0x66,0xB8});w(0x10); b({0x8E,0xD8,0x8E,0xC0,0x8E,0xD0,0xBC});d(STB+0x3000);
  if(r.cr0>>31){b({0xB8});d(r.cr3);b({0x0F,0x22,0xD8});} b({0xB8});d((r.cr0&~0x60000008u)|0x10);b({0x0F,0x22,0xC0}); b({0xEB,0x00}); b({0xDB,0xE3});
  b({0x0F,0x01,0x15});d(STB+0x7E0); b({0x0F,0x01,0x1D});d(STB+0x7D0);
  b({0x66,0xB8});w(r.s[6].sel);b({0x0F,0x00,0xD0}); if(r.s[7].sel&~3u){b({0x66,0xB8});w(r.s[7].sel);b({0x0F,0x00,0xD8});}
  int so[4]={3,0,4,5}; int mr[4]={0xD8,0xC0,0xE0,0xE8}; for(int i=0;i<4;i++){b({0x66,0xB8});w(r.s[so[i]].sel);b({0x8E,mr[i]});}
  auto push=[&](uint32_t x){b({0x68});d(x);};
  if(r.cpl){push(r.s[2].sel);push(r.gpr[4]);} else {b({0x66,0xB8});w(r.s[2].sel);b({0x8E,0xD0,0xBC});d(r.gpr[4]);}
  push(r.efl&~0x100u);push(r.s[1].sel);push(r.eip); for(int i=0;i<8;i++)if(i!=4){b({0xB8+i});d(r.gpr[i]);} b({0xCF});
  Verilated::commandArgs(c,v); auto*t=new Vtetrium_core; for(int i=0;i<8;i++)t->init_gpr[i]=0; for(int i=0;i<6;i++)t->init_seg[i]=0; t->init_csbase=STB; t->init_cr0=0x10; t->init_ip=0; t->init_flags=2;
  t->intr=t->nmi=t->snoop_v=t->flush=t->a20m=t->sstep=t->stop_req=t->ignne=0; t->wb_ack=t->wb_stall=0; t->rst=1; for(int i=0;i<4;i++){t->clk=0;t->eval();t->clk=1;t->eval();} t->rst=0;
  struct Q{uint32_t a;uint8_t be;bool we;uint64_t d;int tga;long t;}; std::deque<Q> pend; long cyc=0,busy=0,ret=0,last=0,c0=0; bool on=false; 
  FILE*o=fopen((P+".rtl").c_str(),"wb"); long ev[32]={0}; uint64_t cat[12]={0}; int fl=0; bool y=c>4&&atoi(v[4]);
  long nint=0,nexti=900;
  while(ret<n&&cyc<5*n+100000){ if(irqp&&on)t->intr=cyc>=nexti; if(t->wb_cyc&&t->wb_tga==2)nexti=cyc+2000; t->clk=0;t->eval(); t->wb_ack=0;
    if(!pend.empty()&&pend.front().t<=cyc){Q x=pend.front();pend.pop_front();t->wb_ack=1;uint64_t D=0; if(x.tga==0){for(int i=0;i<8;i++){if(x.we){if(x.be>>i&1)mwr(x.a+i,x.d>>(8*i));}else D|=(uint64_t)mrd(x.a+i)<<(8*i);}}else if(x.tga==2){D=0x0808080808080808ull;nint++;nexti=cyc+60+rand()%irqp;}else{D=~0ull; if((x.a&~7u)==0x3D8&&!x.we){long l=cyc/2381;int st=((l%449)>=400&&(l%449)<435?9:0)|((cyc%2381)>1900?1:0);D=(D&~0xFF0000ull)|((uint64_t)st<<16);}} t->wb_dati=D;}
    { static int sn=getenv("SNOOP")?atoi(getenv("SNOOP")):0; static long ns=1000; t->snoop_v=sn&&on&&cyc>=ns; t->snoop_line=0; if(t->snoop_v)ns=cyc+1+rand()%sn; }   // memory written from outside: the unit forgets its loops
    t->wb_stall=cyc<busy; t->eval();
    if(t->wb_cyc&&t->wb_stb&&!t->wb_stall){ static uint32_t la=0; static long lt=0; static int left=0; uint32_t a=(uint32_t)t->wb_adr<<3; long T; bool vga=t->wb_tga==0&&a>=0xA0000&&a<0xC0000;
      if(t->wb_tga){T=cyc+10;busy=T;}
      else if(t->wb_we){T=cyc+1; if(vga){int nb=__builtin_popcount(t->wb_sel); busy=cyc+(y?2+2*nb:3);} }
      else { // a line fill: beats in one line back to back
        if(vga){T=cyc+9;busy=T;} else { if(left&&(a>>7)==la&&!pend.empty()){T=std::max(lt+1,cyc+1);left--;} else {T=cyc+lat;la=a>>7;left=15;} lt=T; } }
      if(!pend.empty()&&T<=pend.back().t)T=pend.back().t+1;
      pend.push_back({a,(uint8_t)t->wb_sel,(bool)t->wb_we,t->wb_dato,(int)t->wb_tga,T}); }
    t->clk=1;t->eval();cyc++;
    uint32_t p=t->dbg_perf;
    if(on){for(int i=0;i<25;i++)ev[i]+=p>>i&1; int k; bool e=p>>2&1; if(p>>10&1)fl=12;else if(fl)fl--; if(p&1)k=0;else if(p>>4&1)k=1;else if(e&&(p>>17&1))k=2;else if(e)k=3;else if(fl)k=4;else if(p>>6&1)k=5;else if(p>>16&1)k=6;else k=7;cat[k]++;}
    if(getenv("TR")&&on){printf("%ld",cyc-c0);if(t->retire)printf(" ret %x",t->dbg_ip);DBG;puts("");}
    if(t->retire){ if(on){ static long hc=-1; static uint32_t pv=0; if((t->dbg_ip==H||t->dbg_ip==H+2)&&!(pv>=H&&pv<E1)&&hc<0)hc=cyc; if(t->dbg_ip==E1&&pv!=E1){printf("E");for(int i=0;i<8;i++)printf(" %x",t->dbg_gpr[i]);printf(" f%x c%ld\n",t->dbg_flags&0x8d5,cyc-hc);hc=-1;} if(t->dbg_ip<0x180000)pv=t->dbg_ip; if(t->dbg_ip==E2&&ret>5){static int z=0;if(++z>40)break;}uint32_t x[2]={t->dbg_ip,(uint32_t)(cyc-c0)};fwrite(x,4,2,o);ret++;last=cyc;} else if(t->dbg_ip==r.eip&&(t->dbg_seg[0]>>16)==(r.s[1].sel&0xFFFF)){on=true;c0=cyc;last=cyc;} }
    if(t->shutdown||cyc-last>200000){printf("stopped: shutdown %d ret %ld ip %08x cyc %ld\n",t->shutdown,ret,t->dbg_ip,cyc);break;} }
  t->final(); fclose(o); {FILE*g=fopen((P+".out").c_str(),"wb");fwrite(M,1,0x180000,g);fclose(g);} const char*N[]={"done","hold_w","load wait","busy","after wrong branch","address wait","queue empty","other"}; printf("ints %ld faults %u\n",nint,rd32(0x184000)); printf("%s: ret %ld cyc %ld CPI %.3f |",pre,ret,cyc-c0,double(cyc-c0)/ret); for(int i=0;i<8;i++)printf(" %s %.1f%%",N[i],100.*cat[i]/(cyc-c0)); printf(" | per insn: Eredir br %.4f ret %.4f oth %.4f Aredir %.4f dfill %.4f ifill %.4f\n",ev[20]/(double)ret,ev[19]/(double)ret,ev[21]/(double)ret,ev[22]/(double)ret,ev[14]/(double)ret,ev[13]/(double)ret);
}
