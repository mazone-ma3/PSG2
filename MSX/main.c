extern void snd_init(void);
extern void snd_init_rel(void);
extern void snd_update(void);
extern unsigned short song_test;

#define jiffy ((volatile unsigned char *)0xfc9e)

#define DI() __asm__ volatile("di\n\t")
#define EI() __asm__ volatile("ei\n\t")

unsigned char INTWORK[5] = {0,0,0,0,0};
unsigned char vdps0;

void intvsync(void)
{
__asm__ volatile(
	";intvsync:\n\t"
	"ld	(_vdps0),a\n\t"
	"push	af\n\t"
	";	push	ix\n\t"

	"push	bc\n\t"
	"push	de\n\t"
	"push	hl\n\t"
);

	snd_update();

/*	if(spr_flag == 1){
		spr_flag = 0;
//		set_spr_atr_adr(spr_next); 
//		write_VDP(11, ((spr_next << 1) & 0x02));

//		if(spr_page)
//			set_vdp(5, 0x36);
//		else
//			set_vdp(5, 0x37);


__asm__ volatile(
	"ld	a,(_VDP_writeadr)\n\t"
	"inc	a\n\t"
	"ld	c,a\n\t"
	"ld	a,(_spr_page)\n\t"
	"or	a\n\t"
	"jr	nz,intvsyncskip\n\t"
	"ld	a,36h\n\t"
	"jr	intvsyncend\n\t"
	"intvsyncskip:\n\t"
	"ld	a,37h\n\t"
	"intvsyncend:\n\t"
	"out	(c),a\n\t"
	"ld	a,5 | 0x80\n\t"
	"out	(c),a\n\t"
);*/

/*
	ld	a,(_spr_next)
	add	a,a
	and	a,#0x02
	out	(c),a
	ld	a,11 | 0x80
	out	(c),a
__endasm;*/
//	}
__asm__ volatile(
//	";	pop	ix\n\t"
	"pop	hl\n\t"
	"pop	de\n\t"
	"pop	bc\n\t"

	"pop	af\n\t"
	"jp	_INTWORK\n\t"
);
}

void set_int(void)
{
__asm__ volatile(
	"DI\n\t"
	"LD	IY,-609\n\t"
	"PUSH	IY\n\t"
	"POP	HL\n\t"
	"LD	DE,_INTWORK\n\t"
	"LD	BC,5\n\t"
	"LDIR\n\t"
	"LD	HL,_intvsync\n\t"
	"LD	(IY+1),L\n\t"
	"LD	(IY+2),H\n\t"
	"LD	(IY+0),0x0C3\n\t"
	"EI\n\t"
);
}

void reset_int(void)
{
	EI();
	if(INTWORK[0] != 0){
//		while(spr_flag != 0);
	}
__asm__ volatile(
	"DI\n\t"
	"LD	HL,_INTWORK\n\t"
	"LD	A,(HL)\n\t"
	"OR	A\n\t"
	"JR	Z,reset_intend\n\t"
	"LD	DE,-609\n\t"
	"LD	BC,5\n\t"
	"PUSH	HL\n\t"
	"LDIR\n\t"
	"POP	HL\n\t"
	"XOR	A\n\t"
	"LD	(HL),A\n\t"
	"reset_intend:\n\t"
	"EI\n\t"
);
}

__attribute__((optnone)) int main(void)
{
	unsigned char old_jiffy;
//	register unsigned short rhl __asm("hl");

	DI();
//	rhl = *(volatile unsigned short *)(song_test);
//	snd_init();
__asm__ volatile(
	"ld	hl,_song_test\n\t"
	"call _snd_init_rel\n\t"
	:
	:
	: "hl"
);

	set_int();

	EI();

	for(;;){
/*		while(old_jiffy == *jiffy);
		old_jiffy = *jiffy;
		snd_update();*/
	}

	reset_int();

	return 0;
}

