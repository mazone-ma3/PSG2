extern void snd_init(void);
extern void snd_init_rel(void);
extern void snd_update(void);
extern unsigned short song_test;

#define jiffy ((volatile unsigned char *)0xfc9e)

#define DI() asm volatile("di\n")
#define EI() asm volatile("ei\n")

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

	EI();

	for(;;){
		while(old_jiffy == *jiffy);
		old_jiffy = *jiffy;
		snd_update();
	}

	return 0;
}
