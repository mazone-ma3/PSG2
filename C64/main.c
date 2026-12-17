#include <stdint.h>

extern uint8_t detect_pal_ntsc(void);
extern void snd_init_rel(const uint8_t *song_data);
extern void raster_irq_init(void);

extern const uint8_t *sid_freq_lo;
extern const uint8_t *sid_freq_hi;
extern const uint8_t sid_freq_lo_pal[];
extern const uint8_t sid_freq_hi_pal[];
extern const uint8_t sid_freq_lo_ntsc[];
extern const uint8_t sid_freq_hi_ntsc[];
extern const uint8_t song_test[];

__attribute__((optnone)) int main(void)
{
    if (detect_pal_ntsc()) {
        sid_freq_lo = sid_freq_lo_pal;
        sid_freq_hi = sid_freq_hi_pal;
    } else {
        sid_freq_lo = sid_freq_lo_ntsc;
        sid_freq_hi = sid_freq_hi_ntsc;
    }

    snd_init_rel(song_test);
    raster_irq_init();

    for (;;) {
    }

    return 0;
}