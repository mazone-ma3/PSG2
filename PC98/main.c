#include <stddef.h>
#include <stdint.h>

void outp(int adr, char data)
{
	register unsigned char  ral __asm ("ax") = data;
	register unsigned short rdx __asm ("dx") = adr;

__asm volatile(
//	"xchg %dx,%ax\n\t"
//	"out	%ax,%dx\n\t"
	"outb	%0,%1\n\t"
	:
	: "r"(ral),"r"(rdx)
	:
);
}
// ポートへ1バイト出力
/*static inline void outp(uint16_t port, uint8_t data) {
__asm__ volatile ("out %0, %1" : : "a"(data), "Nd"(port));
}*/

/*void outpw(int adr, int data)
{
__asm volatile(
	"xchg %dx,%ax\n\t"
	"out	%ax,%dx\n\t"
);
}*/
// ポートへ2バイト出力
static void  inline  outpw(uint16_t port, uint16_t val) {
	__asm__ volatile ("outw %0, %1" : : "a"(val), "Nd"(port));
}

/*int inp(int adr)
{
__asm volatile(
	"mov	%ax,%dx\n\t"
	"in	%dx,%ax\n\t"
);
}*/
// ポートから1バイト入力
static uint8_t  inline inp(uint16_t port) {
	uint8_t ret;
	__asm__ volatile ("inb %1, %0" : "=a"(ret) : "Nd"(port));
	return ret;
}



void snd_init_rel(const uint8_t *song_data);
void snd_update();
void snd_stop();
void snd_fade(uint8_t speed, uint8_t max_att);
extern const uint8_t song_test[];

__attribute((noinline)) void main_c(void)
{
	int i;
	snd_init_rel(song_test);
/*
	for(i = 0; i < 500; ++i){
		while((inp(0xa0) & 0x20));
		while(!(inp(0xa0) & 0x20));
		snd_update();
	}
	snd_fade(4, 15);
	for(i = 0; i < 500; ++i){
		while((inp(0xa0) & 0x20));
		while(!(inp(0xa0) & 0x20));
		snd_update();
	}

	snd_init_rel(song_test);
	for(i = 0; i < 500; ++i){
		while((inp(0xa0) & 0x20));
		while(!(inp(0xa0) & 0x20));
		snd_update();
	}
	snd_stop();
	for(i = 0; i < 500; ++i){
		while((inp(0xa0) & 0x20));
		while(!(inp(0xa0) & 0x20));
		snd_update();
	}
	snd_init_rel(song_test);*/
	for(;;){
		while((inp(0xa0) & 0x20));
		while(!(inp(0xa0) & 0x20));
		snd_update();
	}

}
