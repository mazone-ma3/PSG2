extern void snd_init(void);
extern void snd_init_rel(void);
extern void snd_update(void);
extern unsigned short song_test;

#define ioport  ((volatile unsigned char *)0xe002)


#define DI() __asm__ volatile("di\n\t")
#define EI() __asm__ volatile("ei\n\t")

// 8ビットポートに出力する例
static inline void outp(unsigned short port, unsigned char val) {
	register unsigned short rbc __asm("bc") = port;
	register unsigned char ra __asm("a") = val;

    __asm__ volatile (
//        "ld bc, %0\n\t"
//        "ld a, %1\n\t"
        "out (c), %1"
        : // 出力オペランドなし
        : "r"(rbc),"r"(ra)//"r" (port), "r" (val) // 入力オペランド (%0: port, %1: val)
        : "cc"        // 破壊されるレジスタ・フラグ
    );
}


// 8ビットポートから値を読み込む関数
//static inline 
__attribute((noinline)) unsigned char inp(unsigned short port) {
	register unsigned short rbc __asm("bc") = port;
    unsigned char val;
    __asm__ volatile (
//        "ld bc, %1\n\t"       // BCレジスタにポート番号をセット
        "in a, (c)\n\t"      // ポートからAレジスタに読み込み
        "ld %0, a"           // 読み込んだ値をC側の変数（val）に渡す
        : "=r" (val)         // 出力オペランド (%0)
        : "r"(rbc)// "r" (port)         // 入力オペランド (%1)
        : "a", "cc"     // 破壊されるレジスタ・フラグ
    );
    return val;
}

#define vram ((volatile unsigned char *)0xd000)
#define atr ((volatile unsigned char *)0xd800)

enum {
	COLOR_BLACK,
	COLOR_BLUE,
	COLOR_RED,
	COLOR_MAGENTA,
	COLOR_GREEN,
	COLOR_CYAN,
	COLOR_YELLOW,
	COLOR_WHITE
};

// VRAM直書き
void print_at(int x, int y, char *str) {
	char chr;
	while ((chr = *(str++)) != '\0') {
		if(chr >= 'a')
			chr -= ('a'-'A');

		if (chr == 0x20) chr = 0x0;
		else if(chr >= 'A' && chr <= 'Z')
			chr -= 0x40;
		else if(chr >= '0' && chr <= '9')
			chr -= 0x10;

		vram[x + y * 40] = chr;
		atr[x + y * 40] = COLOR_BLUE | (COLOR_WHITE * 16);

		x++;
	}
}

__attribute((optnone)) void wait_vsync(void)
{
	int i;
//__asm__ volatile("halt\n\t");
	while(!((*ioport) & 0x80)); /* WAIT VSYNC */
	while((*ioport) & 0x80);
}

extern void SETVECTOR(void);
extern void RESETVECTOR(void);
extern void snd_fade(void);
extern void hw_mute_all(void);

/* フェードアウト */
void fade(unsigned char speed, unsigned char max)
{
	DI();

	register unsigned char ra __asm("a") = speed;
	register unsigned char rb __asm("b") = max;

__asm__ volatile(
//	";ld	a,4\n\t"
//	";ld	b,15\n\t"
	"call _snd_fade\n\t"
	:
	:"r"(ra),"r"(rb)
	:
);
	EI();
}

__attribute__((optnone)) int main(void)
{
//	register unsigned short rhl __asm("hl");
	int i;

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

	SETVECTOR();

//	set_int();

//	EI();


	print_at(0, 10, "START");
	for(i = 0; i < 1000; ++i){
		wait_vsync();
//		snd_update();
	}

//	reset_int();

	print_at(0, 11, "FADE");
	fade(10,15);
	for(i = 0; i < 500; ++i){
		wait_vsync();
//		snd_update();
	}

	print_at(0, 12, "STOP");
	RESETVECTOR();
	hw_mute_all();
	for(i = 0; i < 500; ++i){
		wait_vsync();
//		snd_update();
	}

	print_at(0, 13, "START");
__asm__ volatile(
	"ld	hl,_song_test\n\t"
	"call _snd_init_rel\n\t"
	:
	:
	: "hl"
);
	SETVECTOR();
	for(;;);

	return 0;
}

