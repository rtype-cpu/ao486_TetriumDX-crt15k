/* Quake drawing unit (rtl/soc/quake_draw.sv): commands for walls, floors and their depth values */
#ifndef HWDRAW_H
#define HWDRAW_H
#define HW_RING 16384			/* 32-bit words */
extern unsigned	*hw_ring;		/* 64 KB, 64 KB aligned, physically contiguous */
extern int		hw_on;			/* unit present and enabled */
extern int		hw_pend;		/* commands not yet known to be done */
extern int		hw_frame;
extern int		hw_soft;		/* also draw with the CPU (checking) */
extern unsigned	hw_physofs;		/* physical - linear address of ring, picture, depth, surface cache */
void HW_Wait (void);
void HW_BeginFrame (void);
void HW_Spans (espan_t *pspan);
#define HW_SYNC() do { if (hw_pend) HW_Wait (); } while (0)
/* a surface cache block the unit may still be reading is about to be overwritten */
#define HW_USED(c) do { if (hw_pend && (c)->height == hw_frame) HW_Wait (); } while (0)
extern int hw_use;
#endif
