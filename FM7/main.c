extern void _snd_init(void);
extern void snd_init_rel(void);
//extern void snd_init_rel_safe(void);
extern void _snd_update(void);
extern unsigned short song_test;

#define disable() __asm__ volatile("orcc	#0x10\n");
#define enable() __asm__ volatile("andcc	#0xef\n");

#define submode (unsigned char *)0xfd12

static unsigned char timer_count = 0;

void _snd_timer(void)
{
	if(timer_count++ >= 8){
		_snd_update();
		timer_count = 0;
	}
}

__attribute__((noinline)) void set_irq(void)
{
__asm__ volatile(

"_TINIT:\n"
	"orcc	#0x10\n"
	"ldx		0xFFF8\n"
	";cmpx	#_IRQET\n"
	";beq		_TCLOSE\n"
	"stx		_IRQJP\n"
	"ldx		#_IRQET\n"
	"stx		0x0FFF8\n"

	"lda		0xFD03\n"
	"anda	#0x04\n"
	"ora	#4\n"
	"sta		0xFD02\n"

"_TCLOSE:\n"
	"bra	_ENDIRQ\n"
);
}

__attribute__((noinline)) void reset_irq(void)
{
__asm__ volatile(
	"orcc	#0x10\n"
	"ldx		_IRQJP\n"
	"stx		0xFFF8\n"
	"bra	_ENDIRQ\n"

"_IRQET:\n"
	";rti\n"
	";jmp		[_IRQJP]\n"

	"pshs	D,X\n"
	"lda		0xFD03\n"
	"anda	#4\n"
	"bne		_IRQRT\n"

	"jsr	_snd_timer\n"

"_IRQRT:\n"
	"puls	D,X\n"
	"rti\n"
	"jmp		[_IRQJP]\n"

"_IRQJP:	.space	2\n"
"_TCOUNT:	.space	1\n"
"_ENDIRQ:\n"
	"andcc	#0xEF\n"
);

}

__attribute__((noinline)) void timer_on(void)
{
__asm__ volatile(
	"jmp	_SCAN\n"
"_SUBOUT:\n"
	".byte	16\n"
	".space	1\n"
	".word	_TMRCON\n"
	".word	6\n"
	".byte	2\n"
"_TMRCON:\n"
	".space	2\n"
	".byte	0x3d\n"
	".byte	0x89\n"	//RS 00011001
	".byte	0x03\n"	//TC
	".space	4\n"
	".space	4\n"

	".byte  0\n"
	".byte  0\n"
	".byte  0\n"
	".byte  0\n"

	".byte  0\n"
	".byte  0\n"
	".byte  0\n"
	".byte  0\n"
"_SCAN:\n"
	"ldx	#_SUBOUT\n"
	"jsr [0xFBFA]\n"
);
}

__attribute__((optnone)) int main(void)
{
	unsigned char old_jiffy;
//	register unsigned short rhl __asm("hl");

	disable();
//	rhl = *(volatile unsigned short *)(song_test);
//	snd_init();
__asm__ volatile(
	"ldx #song_test\n\t"
	"lbsr _snd_init_rel\n\t"
	:
	:
	: "x"
);

	set_irq();
	timer_on();

	enable();

	for(;;){
//		while((*submode & 0x01)); /* WAIT VSYNC */
//		while(!(*submode & 0x01));
//		_snd_update();
	}

	reset_irq();

	return 0;
}
