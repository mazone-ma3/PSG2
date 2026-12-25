#include <stdint.h>

#define DI() __asm__ volatile("di\n")
#define EI() __asm__ volatile("ei\n")

// 8ビットポートに出力する例
static inline void outp(unsigned char port, unsigned char val) {
    __asm__ volatile (
        "ld c, %0\n\t"
        "ld a, %1\n\t"
        "out (c), a"
        : // 出力オペランドなし
        : "r" (port), "r" (val) // 入力オペランド (%0: port, %1: val)
        : "c", "a", "cc"        // 破壊されるレジスタ・フラグ
    );
}


// 8ビットポートから値を読み込む関数
static inline unsigned char inp(unsigned char port) {
    unsigned char val;
    __asm__ volatile (
        "ld c, %1\n\t"       // Cレジスタにポート番号をセット
        "in a, (c)\n\t"      // ポートからAレジスタに読み込み
        "ld %0, a"           // 読み込んだ値をC側の変数（val）に渡す
        : "=r" (val)         // 出力オペランド (%0)
        : "r" (port)         // 入力オペランド (%1)
        : "c", "a", "cc"     // 破壊されるレジスタ・フラグ
    );
    return val;
}

extern void snd_update(void);
extern void snd_init_rel(void);
extern void snd_stop(void);
extern const uint8_t song_test[];

void wait_vsync(void)
{
	while((inp(0x40) & 0x20)); /* WAIT VSYNC */
	while(!(inp(0x40) & 0x20));
}

__attribute__((optnone)) int main(void)
{
	int i;
//	snd_init_rel(song_test);
__asm__ volatile(
	"ld	hl,_song_test\n\t"
	"call _snd_init_rel\n\t"
	:
	:
	: "hl"
);
	for(i = 0; i < 500; ++i){
		wait_vsync();
		snd_update();
	}
//	snd_fade(4, 15);
	for(i = 0; i < 500; ++i){
		wait_vsync();
		snd_update();
	}

//	snd_init_rel(song_test);
	for(i = 0; i < 500; ++i){
		wait_vsync();
		snd_update();
	}
//	snd_stop();
	for(i = 0; i < 500; ++i){
		wait_vsync();
		snd_update();
	}

	return 0;
}
