/* Quake drawing unit (rtl/soc/quake_draw.sv): commands for walls, floors and their depth values */
#include "quakedef.h"
#include "d_local.h"
#include "hwdraw.h"

unsigned	*hw_ring;
int			hw_use, hw_on, hw_pend, hw_frame, hw_soft;
unsigned	hw_physofs;
static int	hw_wp;

#define REG(n)	(((volatile unsigned *)0xCD080)[n])
#define PHYS(p)	((unsigned)(p) + hw_physofs)

static __inline int in8 (int port) { unsigned char v; __asm__ __volatile__ ("inb %w1,%0" : "=a" (v) : "d" (port)); return v; }

void HW_Wait (void)
{
	if (hw_on)
		while (in8 (0xD0D4) & 1)
			;
	hw_pend = 0;
}

void HW_BeginFrame (void)
{
	HW_SYNC ();
	hw_wp = 0;
	hw_frame++;
	if (hw_on)
	{
		REG(0) = PHYS(hw_ring);
		REG(2) = PHYS(d_viewbuffer);
		REG(3) = PHYS(d_pzbuffer);
		REG(4) = screenwidth;
	}
}

void HW_Spans (espan_t *s)
{
	unsigned	*p, *e;

	if (hw_wp > HW_RING - 4096)
	{	/* list full: start again (the longest surface is far below 4096 words) */
		HW_BeginFrame ();
	}
	p = hw_ring + hw_wp;
	e = hw_ring + HW_RING - 2;
	p[0] = 0x81000000 | cachewidth;
	((float *)p)[1] = d_sdivzstepu;
	((float *)p)[2] = d_sdivzstepv;
	((float *)p)[3] = d_sdivzorigin;
	((float *)p)[4] = d_tdivzstepu;
	((float *)p)[5] = d_tdivzstepv;
	((float *)p)[6] = d_tdivzorigin;
	((float *)p)[7] = d_zistepu;
	((float *)p)[8] = d_zistepv;
	((float *)p)[9] = d_ziorigin;
	p[10] = sadjust;
	p[11] = tadjust;
	p[12] = bbextents;
	p[13] = bbextentt;
	p[14] = PHYS(cacheblock);
	p += 15;
	do
	{
		*p++ = s->u | (s->v << 10) | (s->count << 20);
		s = s->pnext;
	} while (s && p < e);
	if ((p - hw_ring) & 1)
		*p++ = 0x80000000;
	hw_wp = p - hw_ring;
	hw_pend = 1;
	if (hw_on)
		REG(1) = hw_wp;
}
