#include <stdint.h>
#include <stddef.h>
#include <stdio.h>

#define MAX_CH        3

#define NOTE_MIN      0x00u
#define NOTE_MAX      0x5Fu
#define NOTEL_MIN     0x60u
#define NOTEL_MAX     0xBFu

#define COM_REST      0xC0u
#define COM_KEYOFF    0xC1u
#define COM_DRUM      0xC2u
#define COM_LEN       0xC3u
#define COM_INST      0xC4u
#define COM_VOL       0xC5u
#define COM_PITCH     0xC6u
#define COM_FADE      0xC7u
#define COM_RAW       0xC8u
#define COM_JUMP      0xFEu
#define COM_END       0xFFu

#define SID_BASE_ADDR 0xD400u
#define SID_CH_STRIDE 0x07u

#define SID_WAVE_GATE 0x01u
#define SID_WAVE_TRI  0x10u
#define SID_WAVE_SAW  0x20u
#define SID_WAVE_PUL  0x40u
#define SID_WAVE_NOI  0x80u

// ---------------------------------------------------------------------
// 音階テーブル（開始音階 C1 = index 0, A4 = 440Hz = index 57, 96音階）
// ---------------------------------------------------------------------
const uint8_t sid_freq_lo_ntsc[96] = {
    /* oct 1 */ 0x19, 0x38, 0x59, 0x7C, 0xA1, 0xC8, 0xF1, 0x1D, 0x4B, 0x7C, 0xB0, 0xE7,
    /* oct 2 */ 0x21, 0x5F, 0xA1, 0xE7, 0x31, 0x80, 0xD3, 0x2B, 0x88, 0xEB, 0x53, 0xC2,
    /* oct 3 */ 0x37, 0xB3, 0x37, 0xC2, 0x56, 0xF2, 0x98, 0x48, 0x02, 0xC8, 0x99, 0x78,
    /* oct 4 */ 0x63, 0x5D, 0x65, 0x7D, 0xA6, 0xE0, 0x2D, 0x8E, 0x05, 0x92, 0x37, 0xEF,
    /* oct 5 */ 0xC2, 0xB1, 0xBD, 0xE7, 0x32, 0xA0, 0x32, 0xEC, 0xCA, 0xD0, 0x04, 0x6A,
    /* oct 6 */ 0x04, 0xD4, 0xDF, 0x27, 0xB0, 0x7E, 0x94, 0xF8, 0xAF, 0xBE, 0x2A, 0xF7,
    /* oct 7 */ 0x2B, 0xCA, 0xDC, 0x66, 0x70, 0x01, 0x20, 0xDF, 0x45, 0x5B, 0x2B, 0xBE,
    /* oct 8 */ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
};

const uint8_t sid_freq_hi_ntsc[96] = {
    /* oct 1 */ 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x03, 0x03, 0x03, 0x03,
    /* oct 2 */ 0x04, 0x04, 0x04, 0x04, 0x05, 0x05, 0x05, 0x06, 0x06, 0x06, 0x07, 0x07,
    /* oct 3 */ 0x08, 0x08, 0x09, 0x09, 0x0A, 0x0A, 0x0B, 0x0C, 0x0D, 0x0D, 0x0E, 0x0F,
    /* oct 4 */ 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x17, 0x18, 0x1A, 0x1B, 0x1D, 0x1E,
    /* oct 5 */ 0x20, 0x22, 0x24, 0x26, 0x29, 0x2B, 0x2E, 0x30, 0x33, 0x36, 0x3A, 0x3D,
    /* oct 6 */ 0x41, 0x44, 0x48, 0x4D, 0x51, 0x56, 0x5B, 0x60, 0x66, 0x6C, 0x73, 0x79,
    /* oct 7 */ 0x81, 0x88, 0x90, 0x99, 0xA2, 0xAC, 0xB6, 0xC0, 0xCC, 0xD8, 0xE5, 0xF2,
    /* oct 8 */ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
};

const uint8_t sid_freq_lo_pal[96] = {
    /* oct 1 */ 0x2C, 0x4D, 0x70, 0x94, 0xBB, 0xE3, 0x0E, 0x3B, 0x6B, 0x9E, 0xD3, 0x0C,
    /* oct 2 */ 0x48, 0x88, 0xCC, 0x14, 0x60, 0xB1, 0x07, 0x62, 0xC3, 0x29, 0x95, 0x08,
    /* oct 3 */ 0x81, 0x02, 0x8A, 0x1B, 0xB4, 0x56, 0x02, 0xB9, 0x7A, 0x47, 0x20, 0x07,
    /* oct 4 */ 0xFB, 0xFE, 0x10, 0x33, 0x67, 0xAE, 0x08, 0x77, 0xFB, 0x96, 0x49, 0x15,
    /* oct 5 */ 0xFC, 0xFF, 0x21, 0x67, 0xCE, 0x5C, 0x10, 0xEE, 0xF5, 0x2C, 0x93, 0x2F,
    /* oct 6 */ 0x03, 0x10, 0x5B, 0xE8, 0xB9, 0xD3, 0x38, 0xF0, 0xFE, 0x68, 0x34, 0x67,
    /* oct 7 */ 0x06, 0x18, 0xA2, 0xAC, 0x3A, 0x55, 0x04, 0x4D, 0x38, 0xCE, 0x18, 0xFF,
    /* oct 8 */ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
};

const uint8_t sid_freq_hi_pal[96] = {
    /* oct 1 */ 0x02, 0x02, 0x02, 0x02, 0x02, 0x02, 0x03, 0x03, 0x03, 0x03, 0x03, 0x04,
    /* oct 2 */ 0x04, 0x04, 0x04, 0x05, 0x05, 0x05, 0x06, 0x06, 0x06, 0x07, 0x07, 0x08,
    /* oct 3 */ 0x08, 0x09, 0x09, 0x0A, 0x0A, 0x0B, 0x0C, 0x0C, 0x0D, 0x0E, 0x0F, 0x10,
    /* oct 4 */ 0x10, 0x11, 0x13, 0x14, 0x15, 0x16, 0x18, 0x19, 0x1A, 0x1C, 0x1E, 0x20,
    /* oct 5 */ 0x21, 0x23, 0x26, 0x28, 0x2A, 0x2D, 0x30, 0x32, 0x35, 0x39, 0x3C, 0x40,
    /* oct 6 */ 0x44, 0x48, 0x4C, 0x50, 0x55, 0x5A, 0x60, 0x65, 0x6B, 0x72, 0x79, 0x80,
    /* oct 7 */ 0x88, 0x90, 0x98, 0xA1, 0xAB, 0xB5, 0xC0, 0xCB, 0xD7, 0xE3, 0xF1, 0xFF,
    /* oct 8 */ 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF
};

#if defined(C64_PAL)
const uint8_t *const sid_freq_lo = sid_freq_lo_pal;
const uint8_t *const sid_freq_hi = sid_freq_hi_pal;
#else
const uint8_t *const sid_freq_lo = sid_freq_lo_ntsc;
const uint8_t *const sid_freq_hi = sid_freq_hi_ntsc;
#endif

// ---------------------------------------------------------------------
// 音色テーブル（パディング回避のため uint8_t 配列で定義）
// まずは音が出切れやすいよう Attack=0, Decay=0, Sustainはch_vol反映, Release=短め
// ---------------------------------------------------------------------
// 音色テーブル（@0?@3 の4音色）
#define SID_INST_COUNT 4

const uint8_t sid_inst_wave[SID_INST_COUNT]  = { SID_WAVE_PUL, SID_WAVE_SAW, SID_WAVE_TRI, SID_WAVE_PUL };
const uint8_t sid_inst_pw_lo[SID_INST_COUNT] = { 0x00,         0x00,         0x00,         0x00 };
const uint8_t sid_inst_pw_hi[SID_INST_COUNT] = { 0x08,         0x00,         0x00,         0x04 };
const uint8_t sid_inst_ad[SID_INST_COUNT]    = { 0x00,         0x00,         0x00,         0x00 };
const uint8_t sid_inst_sr[SID_INST_COUNT]    = { 0xF2,         0xF3,         0xF2,         0xE2 }; // 上位=Sustain, 下位=Release

// ---------------------------------------------------------------------
// ワークエリア（SoA / ASM からも直接参照）
// ---------------------------------------------------------------------
const uint8_t *ch_ptr[MAX_CH];
uint8_t ch_active[MAX_CH];
uint8_t ch_wait[MAX_CH];
uint8_t ch_len[MAX_CH];
uint8_t ch_inst[MAX_CH];
uint8_t ch_vol[MAX_CH];
uint8_t ch_wave[MAX_CH];      // Gate bit (0x01) を除いた波形ビット
uint8_t ch_gate_on[MAX_CH];    // 1=Gate ON, 0=Gate OFF

uint8_t cur_ch;                // 現在デコード中のチャンネル (0..2)
uint8_t fade_mode;             // 0=なし, 1=フェード中, 2=完了
uint8_t fade_speed;
uint8_t fade_timer;
uint8_t fade_att;
uint8_t fade_max;
uint8_t master_vol_base = 15;  // $D418 下位4bit 基準値 (0..15)

const uint8_t *song_base;
uint8_t song_rel = 1;          // 1=曲先頭相対オフセット, 0=絶対アドレス

// ---------------------------------------------------------------------
// ASM 側関数宣言
// ---------------------------------------------------------------------
extern void snd_update(void);
extern void hw_mute_all(void);
extern void hw_key_on_ch(uint8_t ch);
extern void hw_key_off_ch(uint8_t ch);
extern void hw_apply_vol_ch(uint8_t ch);

void snd_init(const uint8_t *song_data);
void snd_init_rel(const uint8_t *song_data);
void snd_stop(void);
void snd_fade(uint8_t speed, uint8_t max_att);

// ---------------------------------------------------------------------
// 内部ヘルパー
// ---------------------------------------------------------------------
static inline void sid_write_u8(uint16_t addr, uint8_t val) {
    *(volatile uint8_t *)(uintptr_t)addr = val;
}

static inline uint16_t sid_ch_base(uint8_t ch) {
    return (uint16_t)(SID_BASE_ADDR + (uint16_t)ch * SID_CH_STRIDE);
}

static inline uint16_t read_le16(const uint8_t *p) {
    return (uint16_t)p[0] | ((uint16_t)p[1] << 8);
}

static const uint8_t *resolve_addr(uint16_t raw_val) {
    if (song_rel) {
        return song_base + raw_val;
    }
    return (const uint8_t *)(uintptr_t)raw_val;
}
/*
static void hw_set_note_c(uint8_t note_id, uint8_t ch) {
    uint16_t base;
    if (note_id > NOTE_MAX) {
        note_id = NOTE_MAX;
    }
    base = sid_ch_base(ch);
    sid_write_u8((uint16_t)(base + 0u), sid_freq_lo[note_id]);
    sid_write_u8((uint16_t)(base + 1u), sid_freq_hi[note_id]);
}
*/
static void hw_set_inst_c(uint8_t ch) {
    uint8_t inst = ch_inst[ch];
    uint16_t base;
    if (inst >= SID_INST_COUNT) {
        inst = 0;
    }
    ch_inst[ch] = inst;
    ch_wave[ch] = sid_inst_wave[inst];

    base = sid_ch_base(ch);
    sid_write_u8((uint16_t)(base + 2u), sid_inst_pw_lo[inst]);
    sid_write_u8((uint16_t)(base + 3u), sid_inst_pw_hi[inst]);
    sid_write_u8((uint16_t)(base + 5u), sid_inst_ad[inst]);
    sid_write_u8((uint16_t)(base + 6u), sid_inst_sr[inst]);

    if (ch_gate_on[ch]) {
        sid_write_u8((uint16_t)(base + 4u), (uint8_t)(ch_wave[ch] | SID_WAVE_GATE));
    }
}

// ---------------------------------------------------------------------
// 公開 API
// ---------------------------------------------------------------------
static void snd_init_common(const uint8_t *start_ptr) {
    const uint8_t *p = start_ptr;
    uint8_t track_count;

    for (uint8_t ch = 0; ch < MAX_CH; ch++) {
        ch_ptr[ch]     = (const uint8_t *)0;
        ch_active[ch]  = 0;
        ch_wait[ch]    = 0;
        ch_len[ch]     = 6;
        ch_inst[ch]    = 0;
        ch_vol[ch]     = 14;
        ch_wave[ch]    = SID_WAVE_PUL;
        ch_gate_on[ch] = 0;
    }

    fade_mode  = 0;
    fade_speed = 1;
    fade_timer = 0;
    fade_att   = 0;
    fade_max   = 15;

    track_count = *p++;
    if (track_count == 0) {
        hw_mute_all();
        return;
    }

    for (uint8_t ch = 0; ch < MAX_CH && ch < track_count; ch++) {
        uint16_t raw_addr = read_le16(p);
        p += 2;
        ch_ptr[ch]    = resolve_addr(raw_addr);
        ch_active[ch] = 1;
        ch_wait[ch]   = 0;
        hw_set_inst_c(ch);
    }

    sid_write_u8(0xD418u, master_vol_base & 0x0Fu);
}

void snd_init(const uint8_t *song_data) {
    song_rel = 0;
    snd_init_common(song_data);
}

void snd_init_rel(const uint8_t *song_data) {
    song_base = song_data;
    song_rel  = 1;
    snd_init_common(song_base);
}

void snd_stop(void) {
    for (uint8_t ch = 0; ch < MAX_CH; ch++) {
        ch_active[ch] = 0;
    }
    hw_mute_all();
}

void snd_fade(uint8_t speed, uint8_t max_att) {
    fade_speed = (speed == 0) ? 1 : speed;
    fade_max   = max_att;
    fade_timer = 0;
    fade_att   = 0;
    fade_mode  = 1;
}

// ASM (snd_update) から呼ばれる 1ch デコード処理
/*void decode_channel(void) {
    uint8_t ch = cur_ch;
    const uint8_t *u = ch_ptr[ch];

    for (;;) {
        uint8_t op = *u++;

if (op <= NOTE_MAX) {
            uint8_t frames = ch_len[ch];
            ch_ptr[ch] = u;
            hw_set_note_c(op, ch);
            hw_key_on_ch(ch);
            ch_wait[ch] = (frames > 0) ? (uint8_t)(frames - 1u) : 0u;
            return;
        }

        if (op <= NOTEL_MAX) {
            uint8_t note_id = (uint8_t)(op - NOTEL_MIN);
            uint8_t frames  = *u++;
            ch_ptr[ch] = u;
            hw_set_note_c(note_id, ch);
            hw_key_on_ch(ch);
            ch_wait[ch] = (frames > 0) ? (uint8_t)(frames - 1u) : 0u;
            return;
        }

        switch (op) {
        case COM_REST: {
            uint8_t frames = *u++;
            ch_ptr[ch] = u;
            hw_key_off_ch(ch);
            ch_wait[ch] = (frames > 0) ? (uint8_t)(frames - 1u) : 0u;
            return;
        }
        case COM_KEYOFF:
            hw_key_off_ch(ch);
            break;

        case COM_DRUM:
            u += 1;
            break;

        case COM_LEN:
            ch_len[ch] = *u++;
            break;

        case COM_INST:
            ch_inst[ch] = *u++;
//            hw_set_inst_c(ch);
            break;

        case COM_VOL:
            ch_vol[ch] = *u++;
//			printf("[%d %d]",ch,ch_vol[ch]);
//            hw_apply_vol_ch(ch);
//			u++;
            break;

        case COM_PITCH:
            u += 1;
            break;

        case COM_FADE: {
            uint8_t spd = *u++;
            uint8_t max = *u++;
            snd_fade(spd, max);
            break;
        }

        case COM_RAW: {
            uint8_t chip = *u++;
            uint8_t reg  = *u++;
            uint8_t val  = *u++;
            if (chip == 0) {
                sid_write_u8((uint16_t)(SID_BASE_ADDR + reg), val);
            }
            break;
        }

        case COM_JUMP: {
            uint16_t raw_addr = read_le16(u);
            u = resolve_addr(raw_addr);
            break;
        }

        case COM_END:
            ch_ptr[ch]    = u - 1;
            ch_active[ch] = 0;
            hw_key_off_ch(ch);
            return;

        default:
            break;
        }
    }
}*/