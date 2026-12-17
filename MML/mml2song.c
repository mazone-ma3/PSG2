#include <ctype.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define MAX_TRACK_SLOTS 36      /* '0'-'9' (10) + 'A'-'Z' (26) */
#define MIN_PSG_TRACKS  3       /* 3ch PSG ベースライン用 ('0', '1', '2') */
#define MAX_LINE_LEN    4096
#define MAX_BUF_LEN     65536
#define MAX_EVENTS      8192
#define MAX_BIN_BYTES   65536
#define MAX_FRAME_BYTE  255

enum {
    BC_NOTE_MIN   = 0x00,
    BC_NOTE_MAX   = 0x5F,
    BC_NOTEL_MIN  = 0x60,
    BC_NOTEL_MAX  = 0xBF,
    BC_COM_REST   = 0xC0,
    BC_COM_KEYOFF = 0xC1,
    BC_COM_LEN    = 0xC3,
    BC_COM_INST   = 0xC4,
    BC_COM_VOL    = 0xC5,
    BC_COM_FADE   = 0xC7,
    BC_COM_RAW    = 0xC8,
    BC_COM_JUMP   = 0xFE,
    BC_COM_END    = 0xFF
};

typedef enum {
    EV_NOTE,
    EV_REST,
    EV_KEYOFF,
    EV_LEN,
    EV_VOL,
    EV_INST,
    EV_FADE,
    EV_RAW,
    EV_LOOP_START,
    EV_LOOP_END,
    EV_END
} EventKind;

typedef struct {
    EventKind kind;
    int note_id;        /* 0..95 */
    int frames;         /* 音長 / 休符 / デフォルト音長 */
    int explicit_len;   /* 1=音長明示(NOTEL_*), 0=デフォルト音長(NOTE_*) */
    int arg1;           /* vol / inst / fade_speed / raw_chip / loop_id */
    int arg2;           /* fade_max_att / raw_reg */
    int arg3;           /* raw_val */
} Event;

typedef struct {
    int used;
    char id_char;
    char buf[MAX_BUF_LEN];
    size_t len;
} TrackBuf;

typedef struct {
    int mode_c_array;   /* 0 = .s 出力, 1 = C配列出力 */
    int use_rel;        /* 1 = 曲先頭相対オフセット, 0 = base_addr 絶対アドレス */
    uint32_t base_addr; /* --base で指定されたベースアドレス */
    const char *sym_name;
    const char *input_path;
    const char *output_path;
} Options;

static int track_id_to_index(char ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    char u = (char)toupper((unsigned char)ch);
    if (u >= 'A' && u <= 'Z') return 10 + (u - 'A');
    return -1;
}

static void append_track_mml(TrackBuf *tb, const char *seg) {
    size_t add_len = strlen(seg);
    if (add_len == 0) return;
    if (tb->len + add_len + 2 >= MAX_BUF_LEN) {
        fprintf(stderr, "Error: track buffer overflow on '%c'\n", tb->id_char);
        fflush(stderr);
        exit(1);
    }
    if (tb->len > 0 && tb->buf[tb->len - 1] != ' ') {
        tb->buf[tb->len++] = ' ';
    }
    memcpy(tb->buf + tb->len, seg, add_len);
    tb->len += add_len;
    tb->buf[tb->len] = '\0';
    tb->used = 1;
}

static int note_denom_to_frames(int bpm, int denom, int dots) {
    if (bpm <= 0 || denom <= 0) return -1;
    int num = 14400; /* 3600 * 4 (60Hz基準) */
    int den = bpm * denom;
    if (num % den != 0) {
        fprintf(stderr, "Warning: non-exact frame division bpm=%d denom=%d -> %d/%d\n",
                bpm, denom, num, den);
    }
    int frames = num / den;
    int add = frames;
    for (int i = 0; i < dots; i++) {
        add /= 2;
        frames += add;
    }
    return frames;
}

static int parse_duration_frames(const char **pp, int bpm, int *out_explicit) {
    const char *p = *pp;
    *out_explicit = 0;

    if (*p == '[') {
        p++;
        int frames = (int)strtol(p, (char **)&p, 10);
        if (*p == ']') p++;
        *pp = p;
        *out_explicit = 1;
        return frames;
    }

    if (isdigit((unsigned char)*p)) {
        int denom = (int)strtol(p, (char **)&p, 10);
        int dots = 0;
        while (*p == '.') {
            dots++;
            p++;
        }
        *pp = p;
        *out_explicit = 1;
        return note_denom_to_frames(bpm, denom, dots);
    }

    return 0;
}

static int calc_note_id(char base, int sharp, int oct) {
    int semi = 0;
    switch (toupper((unsigned char)base)) {
        case 'C': semi = 0;  break;
        case 'D': semi = 2;  break;
        case 'E': semi = 4;  break;
        case 'F': semi = 5;  break;
        case 'G': semi = 7;  break;
        case 'A': semi = 9;  break;
        case 'B': semi = 11; break;
        default:  return -1;
    }
    semi += sharp;
    while (semi < 0)  { semi += 12; oct--; }
    while (semi >= 12){ semi -= 12; oct++; }
    if (oct < 1 || oct > 8) return -1;
    return (oct - 1) * 12 + semi;
}

static void emit_note_symbol(FILE *out, int note_id, int with_len) {
    int oct = (note_id / 12) + 1;
    int semi = note_id % 12;
    const char *prefix = with_len ? "NOTEL_" : "NOTE_";

    switch (semi) {
        case 1:  fprintf(out, "%sC%dP", prefix, oct); break;
        case 3:  fprintf(out, "%sD%dP", prefix, oct); break;
        case 6:  fprintf(out, "%sF%dP", prefix, oct); break;
        case 8:  fprintf(out, "%sG%dP", prefix, oct); break;
        case 10: fprintf(out, "%sA%dP", prefix, oct); break;
        default: fprintf(out, "%s%s%d", prefix,
                         (semi == 0) ? "C" : (semi == 2) ? "D" : (semi == 4) ? "E" :
                         (semi == 5) ? "F" : (semi == 7) ? "G" : (semi == 9) ? "A" : "B",
                         oct); break;
    }
}

static void skip_ws_and_sjis(const char **pp) {
    const char *p = *pp;
    while (*p) {
        unsigned char uc = (unsigned char)*p;
        if (isspace(uc)) {
            p++;
            continue;
        }
        if (uc >= 0x80) {
            p += (*(p + 1) != '\0') ? 2 : 1;
            continue;
        }
        break;
    }
    *pp = p;
}

static int parse_int_arg(const char **pp, int default_val) {
    const char *p = *pp;
    if (!isdigit((unsigned char)*p) && *p != '-' && *p != '+') {
        return default_val;
    }
    int v = (int)strtol(p, (char **)&p, 10);
    *pp = p;
    return v;
}

static int build_track_events(const TrackBuf *tb, Event *evs, int max_evs) {
    int n_ev = 0;
    int bpm = 120;
    int oct = 4;
    int def_frames = 30;
    int loop_stack[16];
    int sp = 0;
    int next_loop_id = 0;
    const char *p = tb->buf;

    while (*p) {
        skip_ws_and_sjis(&p);
        if (!*p) break;

        if (n_ev >= max_evs - 2) {
            fprintf(stderr, "Error: too many events in track '%c'\n", tb->id_char);
            fflush(stderr);
            exit(1);
        }

        char c = (char)tolower((unsigned char)*p);

        if (c == 't') {
            p++;
            bpm = parse_int_arg(&p, bpm);
            continue;
        }
        if (c == 'o') {
            p++;
            oct = parse_int_arg(&p, oct);
            continue;
        }
        if (c == '<') { p++; oct--; continue; }
        if (c == '>') { p++; oct++; continue; }

        if (c == 'l') {
            p++;
            int exp = 0;
            int f = parse_duration_frames(&p, bpm, &exp);
            if (exp && f > 0) {
                def_frames = f;
                Event e = {0};
                e.kind = EV_LEN;
                e.frames = def_frames;
                evs[n_ev++] = e;
            }
            continue;
        }
        if (c == 'v') {
            p++;
            Event e = {0};
            e.kind = EV_VOL;
            e.arg1 = parse_int_arg(&p, 14);
            evs[n_ev++] = e;
            continue;
        }
        if (c == '@') {
            p++;
            Event e = {0};
            e.kind = EV_INST;
            e.arg1 = parse_int_arg(&p, 0);
            evs[n_ev++] = e;
            continue;
        }
        if (c == 'k') {
            p++;
            Event e = {0};
            e.kind = EV_KEYOFF;
            evs[n_ev++] = e;
            continue;
        }
        if (*p == '*') {
            p++;
            int spd = parse_int_arg(&p, 1);
            if (*p == ',') p++;
            int max_att = parse_int_arg(&p, 15);
            Event e = {0};
            e.kind = EV_FADE;
            e.arg1 = spd;
            e.arg2 = max_att;
            evs[n_ev++] = e;
            continue;
        }
        if (c == 'w') {
            p++;
            int chip = parse_int_arg(&p, 0);
            if (*p == ',') p++;
            int reg = parse_int_arg(&p, 0);
            if (*p == ',') p++;
            int val = parse_int_arg(&p, 0);
            Event e = {0};
            e.kind = EV_RAW;
            e.arg1 = chip;
            e.arg2 = reg;
            e.arg3 = val;
            evs[n_ev++] = e;
            continue;
        }
        if (c == '[') {
            p++;
            if (sp >= 16) {
                fprintf(stderr, "Error: loop nesting too deep in track '%c'\n", tb->id_char);
                fflush(stderr);
                exit(1);
            }
            int id = next_loop_id++;
            loop_stack[sp++] = id;
            Event e = {0};
            e.kind = EV_LOOP_START;
            e.arg1 = id;
            evs[n_ev++] = e;
            continue;
        }
        if (c == ']') {
            p++;
            if (sp <= 0) {
                fprintf(stderr, "Error: unmatched ']' in track '%c'\n", tb->id_char);
                fflush(stderr);
                exit(1);
            }
            int id = loop_stack[--sp];
            Event e = {0};
            e.kind = EV_LOOP_END;
            e.arg1 = id;
            evs[n_ev++] = e;
            continue;
        }
        if (c == 'r') {
            p++;
            int exp = 0;
            int f = parse_duration_frames(&p, bpm, &exp);
            int total_frames = exp ? f : def_frames;
            int tied = 0;

            while (1) {
                skip_ws_and_sjis(&p);
                if (*p != '&') break;
                p++;
                int t_exp = 0;
                int tf = parse_duration_frames(&p, bpm, &t_exp);
                total_frames += t_exp ? tf : def_frames;
                tied = 1;
            }

            if (tied && total_frames > MAX_FRAME_BYTE) {
                fprintf(stderr, "Warning: tied rest frames (%d) exceeds %d in track '%c'\n",
                        total_frames, MAX_FRAME_BYTE, tb->id_char);
            }

            Event e = {0};
            e.kind = EV_REST;
            e.frames = total_frames;
            evs[n_ev++] = e;
            continue;
        }
        if (c >= 'a' && c <= 'g') {
            p++;
            int sharp = 0;
            if (*p == '#' || *p == '+') { sharp = 1; p++; }
            else if (*p == '-')         { sharp = -1; p++; }

            int note_id = calc_note_id(c, sharp, oct);
            if (note_id < 0) {
                fprintf(stderr, "Error: note out of range in track '%c'\n", tb->id_char);
                fflush(stderr);
                exit(1);
            }

            int exp = 0;
            int f = parse_duration_frames(&p, bpm, &exp);
            int total_frames = exp ? f : def_frames;
            int tied = 0;

            while (1) {
                skip_ws_and_sjis(&p);
                if (*p != '&') break;
                p++;
                int t_exp = 0;
                int tf = parse_duration_frames(&p, bpm, &t_exp);
                total_frames += t_exp ? tf : def_frames;
                tied = 1;
            }

            if (tied && total_frames > MAX_FRAME_BYTE) {
                fprintf(stderr, "Warning: tied note frames (%d) exceeds %d in track '%c'\n",
                        total_frames, MAX_FRAME_BYTE, tb->id_char);
            }

            Event e = {0};
            e.kind = EV_NOTE;
            e.note_id = note_id;
            e.frames = total_frames;
            e.explicit_len = (exp || tied) ? 1 : 0;
            evs[n_ev++] = e;
            continue;
        }

        p++;
    }

    if (sp != 0) {
        fprintf(stderr, "Error: unclosed '[' in track '%c'\n", tb->id_char);
        fflush(stderr);
        exit(1);
    }

    if (n_ev == 0 || evs[n_ev - 1].kind != EV_LOOP_END) {
        Event e = {0};
        e.kind = EV_END;
        evs[n_ev++] = e;
    }

    return n_ev;
}

static void emit_track_asm(FILE *out, const TrackBuf *tb) {
    static Event evs[MAX_EVENTS];
    int n_ev = build_track_events(tb, evs, MAX_EVENTS);

    fprintf(out, ".Ltrk_%c:\n", tb->id_char);

    for (int i = 0; i < n_ev; i++) {
        const Event *e = &evs[i];
        switch (e->kind) {
            case EV_NOTE:
                if (e->explicit_len) {
                    fprintf(out, "        .byte   ");
                    emit_note_symbol(out, e->note_id, 1);
                    fprintf(out, ", %d\n", e->frames);
                } else {
                    fprintf(out, "        .byte   ");
                    emit_note_symbol(out, e->note_id, 0);
                    fprintf(out, "\n");
                }
                break;
            case EV_REST:
                fprintf(out, "        .byte   COM_REST, %d\n", e->frames);
                break;
            case EV_KEYOFF:
                fprintf(out, "        .byte   COM_KEYOFF\n");
                break;
            case EV_LEN:
                fprintf(out, "        .byte   COM_LEN, %d\n", e->frames);
                break;
            case EV_VOL:
                fprintf(out, "        .byte   COM_VOL, %d\n", e->arg1);
                break;
            case EV_INST:
                fprintf(out, "        .byte   COM_INST, %d\n", e->arg1);
                break;
            case EV_FADE:
                fprintf(out, "        .byte   COM_FADE, %d, %d\n", e->arg1, e->arg2);
                break;
            case EV_RAW:
                fprintf(out, "        .byte   COM_RAW, %d, %d, %d\n", e->arg1, e->arg2, e->arg3);
                break;
            case EV_LOOP_START:
                fprintf(out, ".Ltrk_%c_loop%d:\n", tb->id_char, e->arg1);
                break;
            case EV_LOOP_END:
                fprintf(out, "        .byte   COM_JUMP\n");
                fprintf(out, "        .short  .Ltrk_%c_loop%d\n", tb->id_char, e->arg1);
                break;
            case EV_END:
                fprintf(out, "        .byte   COM_END\n");
                break;
        }
    }
}

static void write_asm_output(FILE *out, const Options *opt,
                             const TrackBuf *tracks, int track_count) {
    fprintf(out, "        .section .text\n");
    fprintf(out, "        .include \"com.inc\"\n");
    fprintf(out, "        .globl  %s\n\n", opt->sym_name);
    fprintf(out, "%s:\n", opt->sym_name);
    fprintf(out, "        .byte   %d\n", track_count);
    fprintf(out, "        .short  ");
    for (int i = 0; i < track_count; i++) {
        fprintf(out, ".Ltrk_%c%s", tracks[i].id_char, (i + 1 < track_count) ? ", " : "\n\n");
    }

    for (int i = 0; i < track_count; i++) {
        emit_track_asm(out, &tracks[i]);
        fprintf(out, "\n");
    }
}

typedef struct {
    size_t patch_pos;
    int loop_id;
} JumpPatch;

static void push_byte(uint8_t *bin, size_t *pos, uint8_t v) {
    if (*pos >= MAX_BIN_BYTES) {
        fprintf(stderr, "Error: binary buffer overflow\n");
        fflush(stderr);
        exit(1);
    }
    bin[(*pos)++] = v;
}

static void push_u16le(uint8_t *bin, size_t *pos, uint16_t v) {
    push_byte(bin, pos, (uint8_t)(v & 0xFFu));
    push_byte(bin, pos, (uint8_t)((v >> 8) & 0xFFu));
}

static void write_c_array_output(FILE *out, const Options *opt,
                                 const TrackBuf *tracks, int track_count) {
    static uint8_t bin[MAX_BIN_BYTES];
    static Event evs[MAX_EVENTS];
    size_t track_offsets[MAX_TRACK_SLOTS];
    size_t pos = 0;

    size_t header_size = 1 + (size_t)track_count * 2;
    if (header_size >= MAX_BIN_BYTES) {
        fprintf(stderr, "Error: header exceeds binary buffer\n");
        fflush(stderr);
        exit(1);
    }
    bin[0] = (uint8_t)track_count;
    pos = header_size;

    for (int t = 0; t < track_count; t++) {
        track_offsets[t] = pos;
        int n_ev = build_track_events(&tracks[t], evs, MAX_EVENTS);

        size_t loop_offsets[16] = {0};
        JumpPatch patches[256];
        int patch_count = 0;

        for (int i = 0; i < n_ev; i++) {
            const Event *e = &evs[i];
            switch (e->kind) {
                case EV_NOTE:
                    if (e->explicit_len) {
                        push_byte(bin, &pos, (uint8_t)(BC_NOTEL_MIN + e->note_id));
                        push_byte(bin, &pos, (uint8_t)(e->frames & 0xFF));
                    } else {
                        push_byte(bin, &pos, (uint8_t)(BC_NOTE_MIN + e->note_id));
                    }
                    break;
                case EV_REST:
                    push_byte(bin, &pos, BC_COM_REST);
                    push_byte(bin, &pos, (uint8_t)(e->frames & 0xFF));
                    break;
                case EV_KEYOFF:
                    push_byte(bin, &pos, BC_COM_KEYOFF);
                    break;
                case EV_LEN:
                    push_byte(bin, &pos, BC_COM_LEN);
                    push_byte(bin, &pos, (uint8_t)(e->frames & 0xFF));
                    break;
                case EV_VOL:
                    push_byte(bin, &pos, BC_COM_VOL);
                    push_byte(bin, &pos, (uint8_t)(e->arg1 & 0xFF));
                    break;
                case EV_INST:
                    push_byte(bin, &pos, BC_COM_INST);
                    push_byte(bin, &pos, (uint8_t)(e->arg1 & 0xFF));
                    break;
                case EV_FADE:
                    push_byte(bin, &pos, BC_COM_FADE);
                    push_byte(bin, &pos, (uint8_t)(e->arg1 & 0xFF));
                    push_byte(bin, &pos, (uint8_t)(e->arg2 & 0xFF));
                    break;
                case EV_RAW:
                    push_byte(bin, &pos, BC_COM_RAW);
                    push_byte(bin, &pos, (uint8_t)(e->arg1 & 0xFF));
                    push_byte(bin, &pos, (uint8_t)(e->arg2 & 0xFF));
                    push_byte(bin, &pos, (uint8_t)(e->arg3 & 0xFF));
                    break;
                case EV_LOOP_START:
                    if (e->arg1 >= 0 && e->arg1 < 16) {
                        loop_offsets[e->arg1] = pos;
                    }
                    break;
                case EV_LOOP_END:
                    push_byte(bin, &pos, BC_COM_JUMP);
                    if (patch_count < 256) {
                        patches[patch_count].patch_pos = pos;
                        patches[patch_count].loop_id = e->arg1;
                        patch_count++;
                    }
                    push_u16le(bin, &pos, 0);
                    break;
                case EV_END:
                    push_byte(bin, &pos, BC_COM_END);
                    break;
            }
        }

        for (int k = 0; k < patch_count; k++) {
            int lid = patches[k].loop_id;
            size_t target_off = (lid >= 0 && lid < 16) ? loop_offsets[lid] : 0;
            uint32_t addr_val = opt->use_rel
                ? (uint32_t)target_off
                : (opt->base_addr + (uint32_t)target_off);
            size_t p_pos = patches[k].patch_pos;
            bin[p_pos]     = (uint8_t)(addr_val & 0xFFu);
            bin[p_pos + 1] = (uint8_t)((addr_val >> 8) & 0xFFu);
        }
    }

    for (int t = 0; t < track_count; t++) {
        uint32_t val = opt->use_rel
            ? (uint32_t)track_offsets[t]
            : (opt->base_addr + (uint32_t)track_offsets[t]);
        size_t h_pos = 1 + (size_t)t * 2;
        bin[h_pos]     = (uint8_t)(val & 0xFFu);
        bin[h_pos + 1] = (uint8_t)((val >> 8) & 0xFFu);
    }

    fprintf(out, "/* generated by mml2song: mode=%s",
            opt->use_rel ? "relative-offset" : "absolute-base");
    if (!opt->use_rel) {
        fprintf(out, " (base=0x%04X)", (unsigned)(opt->base_addr & 0xFFFFu));
    }
    fprintf(out, " */\n");
    fprintf(out, "#include <stddef.h>\n");
    fprintf(out, "#include <stdint.h>\n\n");
    fprintf(out, "const uint8_t %s[] = {\n", opt->sym_name);

    for (size_t i = 0; i < pos; i++) {
        if (i % 12 == 0) fprintf(out, "    ");
        fprintf(out, "0x%02Xu%s", (unsigned)bin[i],
                (i + 1 < pos) ? ((i % 12 == 11) ? ",\n" : ", ") : "\n");
    }

    fprintf(out, "};\n");
    fprintf(out, "const size_t %s_len = sizeof(%s);\n", opt->sym_name, opt->sym_name);
}

static void print_usage(const char *prog) {
    fprintf(stderr,
            "Usage: %s <input.mml> [output] [options]\n"
            "Options:\n"
            "  --c-array         Output C uint8_t[] array instead of .s assembly\n"
            "  --rel             Use offsets relative to song start (default for binary/C)\n"
            "  --base <addr>     Use absolute 16-bit LE addresses starting at <addr> (e.g. 0x8000)\n"
            "  --name <symbol>   Output symbol name (default: _song_test for .s, song_test for C)\n",
            prog);
    fflush(stderr);
}

int main(int argc, char **argv) {
    Options opt;
    opt.mode_c_array = 0;
    opt.use_rel = 1;
    opt.base_addr = 0;
    opt.sym_name = NULL;
    opt.input_path = NULL;
    opt.output_path = NULL;

    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--c-array") == 0) {
            opt.mode_c_array = 1;
        } else if (strcmp(argv[i], "--rel") == 0) {
            opt.use_rel = 1;
        } else if (strcmp(argv[i], "--base") == 0 && i + 1 < argc) {
            opt.base_addr = (uint32_t)strtoul(argv[++i], NULL, 0);
            opt.use_rel = 0;
        } else if (strcmp(argv[i], "--name") == 0 && i + 1 < argc) {
            opt.sym_name = argv[++i];
        } else if (argv[i][0] == '-') {
            fprintf(stderr, "Unknown option: %s\n", argv[i]);
            print_usage(argv[0]);
            return 1;
        } else if (!opt.input_path) {
            opt.input_path = argv[i];
        } else if (!opt.output_path) {
            opt.output_path = argv[i];
        }
    }

    if (!opt.input_path) {
        print_usage(argv[0]);
        return 1;
    }

    if (!opt.sym_name) {
        opt.sym_name = opt.mode_c_array ? "song_test" : "_song_test";
    }

    FILE *fp = fopen(opt.input_path, "rb");
    if (!fp) {
        perror("fopen input");
        return 1;
    }

    static TrackBuf tracks[MAX_TRACK_SLOTS];
    memset(tracks, 0, sizeof(tracks));
    for (int i = 0; i < MAX_TRACK_SLOTS; i++) {
        tracks[i].id_char = (i < 10) ? (char)('0' + i) : (char)('A' + (i - 10));
    }

    int max_used_idx = MIN_PSG_TRACKS - 1;
    char line[MAX_LINE_LEN];
    while (fgets(line, sizeof(line), fp) != NULL) {
        size_t n = strlen(line);
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) {
            line[--n] = '\0';
        }
        if (n >= 2 && line[1] == ' ') {
            int idx = track_id_to_index(line[0]);
            if (idx >= 0) {
                append_track_mml(&tracks[idx], line + 2);
                if (idx > max_used_idx) {
                    max_used_idx = idx;
                }
            }
        }
    }
    fclose(fp);

    int track_count = max_used_idx + 1;

    FILE *out = stdout;
    if (opt.output_path) {
        out = fopen(opt.output_path, "wb");
        if (!out) {
            perror("fopen output");
            return 1;
        }
    }

    if (opt.mode_c_array) {
        write_c_array_output(out, &opt, tracks, track_count);
    } else {
        write_asm_output(out, &opt, tracks, track_count);
    }

    if (out != stdout) fclose(out);
    return 0;
}