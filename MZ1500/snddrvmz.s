; =====================================================================
; 3ch サウンドドライバ（MZ-1500 / SN76489 ベースライン / llvm-mc / Z80）
; - IX/IY 不使用
; - SoA（項目別配列）+ チャンネルループは BC = 0x00cc 維持
; - 自前 SN76489 出力（BC/DE/HL 非破壊）
; - 音量は減衰値（0=最大, 15=消音）として SN76489 へ出力
; - 絶対アドレス（_snd_init）と曲先頭相対オフセット（_snd_init_rel）両対応
; =====================================================================

        .equ    MAX_CH,         3
        .equ    MZ1500_PSG_PORT, 0xE9   ; MZ-1500 PSG I/O ポート（環境に合わせて要確認）
        .equ    PSG_VOL_MAX,    0       ; SN76489: 0 = 最大音量
        .equ    PSG_VOL_MUTE,   15      ; SN76489: 15 = 消音

        .include "com.inc"

; =====================================================================
; ワークエリア（SoA：項目別連続配列）
; =====================================================================
        .section .data

CH_PTR:         .short  0, 0, 0         ; 各chの seq_ptr (6B)
CH_ACTIVE:      .byte   0, 0, 0         ; 0=停止, 1=再生中 (3B)
CH_WAIT:        .byte   0, 0, 0         ; 残り待ちフレーム数 (3B)
CH_LEN:         .byte   6, 6, 6         ; デフォルト音長 (3B)
CH_INST:        .byte   0, 0, 0         ; 現在音色 (3B)
CH_VOL:         .byte   14, 14, 14      ; 論理音量（0..15, 大きいほど大音量） (3B)
CH_ATT_SHADOW:  .byte   15, 15, 15      ; 各chの現在減衰値シャドウ（0..15） (3B)
FADE_MODE:      .byte   0               ; 0=なし, 1=フェード中, 2=完了
FADE_SPEED:     .byte   1
FADE_TIMER:     .byte   0
FADE_ATT:       .byte   0               ; フェードによる追加減衰量（0..15）
FADE_MAX:       .byte   15
SONG_BASE:      .short  0               ; 相対モード時の曲データ先頭アドレス
SONG_REL:       .byte   0               ; 0=絶対アドレス, 1=曲先頭相対オフセット

; =====================================================================
; コードセクション
; =====================================================================
        .section .text

        .include "PSGTONE.INC"          ; SN76489 用 10bit 分周値テーブル（下位/上位順想定）
        .globl  _snd_init
        .globl  _snd_init_rel
        .globl  _snd_update
        .globl  _snd_fade
        .globl  _hw_mute_all

        .extern _song_test

; =====================================================================
; 曲初期化（LDIR 一括初期化 + ストレート展開）
; _snd_init     : 入力 HL = 曲データ先頭アドレス（絶対アドレス版: .s / --base）
; _snd_init_rel : 入力 HL = 曲データ先頭アドレス（相対オフセット版: --rel）
; =====================================================================
_snd_init:
        push    af
        xor     a
        ld      (SONG_REL), a
        pop     af
        jr      snd_init_common

_snd_init_rel:
        push    af
        ld      (SONG_BASE), hl
        ld      a, 1
        ld      (SONG_REL), a
        pop     af

snd_init_common:
        push    hl
        push    de
        push    bc

        push    hl
        ld      hl, work_init_template
        ld      de, CH_PTR
        ld      bc, work_init_end - work_init_template
        ldir
        pop     hl

        ld      b, (hl)                 ; B = track_count
        inc     hl
        ld      a, b
        or      a
        jr      z, .Linit_mute

        ; Ch.0
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        inc     hl
        call    resolve_addr_de
        ld      (CH_PTR), de
        ld      a, 1
        ld      (CH_ACTIVE), a
        dec     b
        jr      z, .Linit_mute

        ; Ch.1
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        inc     hl
        call    resolve_addr_de
        ld      (CH_PTR + 2), de
        ld      a, 1
        ld      (CH_ACTIVE + 1), a
        dec     b
        jr      z, .Linit_mute

        ; Ch.2
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        inc     hl
        call    resolve_addr_de
        ld      (CH_PTR + 4), de
        ld      a, 1
        ld      (CH_ACTIVE + 2), a

.Linit_mute:
        call    _hw_mute_all

        pop     bc
        pop     de
        pop     hl
        ret

; =====================================================================
; 相対オフセット -> 実アドレス変換（SONG_REL=1 のときのみ SONG_BASE を加算）
; 入力: DE = アドレスまたは相対オフセット
; 出力: DE = 実アドレス / 破壊: AF, HL / 保持: BC
; =====================================================================
resolve_addr_de:
        push    hl
        ld      a, (SONG_REL)
        or      a
        ret     z

        push    bc
        ld      hl, (SONG_BASE)
        add     hl, de
        ex      de, hl
        pop     bc

        pop     hl
        ret

; =====================================================================
; 60Hz 毎フレーム更新（ループ中は BC = 0x00cc を維持）
; =====================================================================
_snd_update:
        push    hl
        push    de
        push    bc

        ld      a, (FADE_MODE)
        dec     a
        call    z, update_fade

        ld      bc, 0x0000              ; B = 0, C = 0 (Ch.0)

.Lupd_loop:
        ld      hl, CH_ACTIVE
        add     hl, bc
        ld      a, (hl)
        or      a
        jr      z, .Lnext

        ld      hl, CH_WAIT
        add     hl, bc
        ld      a, (hl)
        or      a
        jr      z, .Ldo_decode

        dec     (hl)
        jr      .Lnext

.Ldo_decode:
        call    decode_channel          ; BC 保持

.Lnext:
        inc     c
        ld      a, c
        cp      MAX_CH
        jr      c, .Lupd_loop

        pop     bc
        pop     de
        pop     hl
        ret

; =====================================================================
; フェードアウト更新（FADE_ATT を 0 -> FADE_MAX へ増やして減衰）
; =====================================================================
update_fade:
        ld      hl, FADE_TIMER
        inc     (hl)
        ld      a, (FADE_SPEED)
        cp      (hl)
        ret     nc

        ld      (hl), 0

        ld      a, (FADE_ATT)
        ld      hl, FADE_MAX
        cp      (hl)
        jr      nc, .Lfade_done

        inc     a
        ld      (FADE_ATT), a

        ld      bc, 0x0000
        call    apply_vol_bc
        inc     c
        call    apply_vol_bc
        inc     c
        jp      apply_vol_bc

.Lfade_done:
        ld      a, 2
        ld      (FADE_MODE), a
        jp      _hw_mute_all

; =====================================================================
; 1チャンネル分のデコード（入口: BC = 0x00cc / 出口でも BC 保持）
; =====================================================================
decode_channel:
        ld      hl, CH_PTR
        add     hl, bc
        add     hl, bc
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        ex      de, hl                  ; HL = seq_ptr

.Lnext_byte:
        ld      a, (hl)
        inc     hl

        cp      NOTE_MAX+1
        jr      c, .Lnote

        cp      NOTEL_MAX+1
        jr      c, .Lnotel

        cp      COM_REST
        jr      z, .Lrest
        cp      COM_KEYOFF
        jr      z, .Lkeyoff
        cp      COM_LEN
        jr      z, .Llen
        cp      COM_VOL
        jr      z, .Lvol
        cp      COM_INST
        jr      z, .Linst
        cp      COM_JUMP
        jr      z, .Ljump
        cp      COM_END
        jr      z, .Lend
        cp      COM_FADE
        jr      z, .Lfade
        cp      COM_RAW
        jr      z, .Lraw
        jr      .Lnext_byte

; --- note_on ---
.Lnote:
        call    save_ptr
        call    hw_set_note
        call    apply_vol_bc
        call    hw_key_on

        ld      hl, CH_LEN
        add     hl, bc
        ld      a, (hl)
        dec     a
        jr      .Lset_wait

; --- note_on length ---
; 想定:
;   1バイト目 : NOTEL_MIN + note_id
;   2バイト目 : 音長（1..255 フレーム; 0 指定時は 1 フレーム扱い）
.Lnotel:
        sub     a, NOTEL_MIN            ; A = note_id (0始まり想定)
        ld      e, a

        ld      a, (hl)                 ; A = 長さ（フレーム数）
        inc     hl
        or      a
        jr      nz, .Lnotel_nz
        inc     a                       ; 0 指定時は 1 に補正（dec a で 0 になるように）
.Lnotel_nz:
        dec     a                       ; CH_WAIT へ入れる待ちフレーム数

        push    af                      ; 待ちフレーム数（A）を退避
        ld      a, e                    ; A = note_id
        call    save_ptr                ; 更新後の HL（seq_ptr）を保存
        call    hw_set_note
        call    apply_vol_bc
        call    hw_key_on
        pop     af

        jr      .Lset_wait

; --- rest ---
.Lrest:
        ld      a, (hl)
        dec     a
        inc     hl

        push    af
        call    save_ptr
        call    hw_key_off
        pop     af

.Lset_wait:
        ld      hl, CH_WAIT
        add     hl, bc
        ld      (hl), a
        ret

; --- keyoff ---
.Lkeyoff:
        call    hw_key_off
        jr      .Lnext_byte

; --- len ---
.Llen:
        ld      a, (hl)
        inc     hl
        push    hl
        ld      hl, CH_LEN
        add     hl, bc
        ld      (hl), a
        pop     hl
        jr      .Lnext_byte

; --- vol ---
.Lvol:
        ld      a, (hl)
        inc     hl
        push    hl
        ld      hl, CH_VOL
        add     hl, bc
        ld      (hl), a
        call    apply_vol_bc
        pop     hl
        jr      .Lnext_byte

; --- inst ---
.Linst:
        ld      a, (hl)
        inc     hl
        push    hl
        ld      hl, CH_INST
        add     hl, bc
        ld      (hl), a
        call    hw_set_inst
        pop     hl
        jr      .Lnext_byte

; --- jump ---
.Ljump:
        ld      e, (hl)
        inc     hl
        ld      d, (hl)
        call    resolve_addr_de
        ex      de, hl
        jr      .Lnext_byte

; --- end ---
.Lend:
        dec     hl
        call    save_ptr
        ld      hl, CH_ACTIVE
        add     hl, bc
        ld      (hl), 0
        jp      hw_key_off

; --- fade ---
.Lfade:
        ld      a, (hl)
        inc     hl
        ld      (FADE_SPEED), a
        ld      a, (hl)
        inc     hl
        ld      (FADE_MAX), a
        call    snd_fade2
        jr      .Lnext_byte

_snd_fade:
        ld      (FADE_SPEED), a
        ld      a, b
        ld      (FADE_MAX), a

snd_fade2:
        xor     a
        ld      (FADE_TIMER), a
        ld      (FADE_ATT), a
        inc     a
        ld      (FADE_MODE), a
        ret

; --- raw（SN76489 へ 1バイト直接送信: 入力 A = byte） ---
.Lraw:
        ld      a, (hl)
        inc     hl
        call    hw_raw_write
        jr      .Lnext_byte

; 入力: HL = 保存する seq_ptr, BC = 0x00cc / 保持: A, BC, DE / 破壊: HL
save_ptr:
        push    de
        ex      de, hl
        ld      hl, CH_PTR
        add     hl, bc
        add     hl, bc
        ld      (hl), e
        inc     hl
        ld      (hl), d
        pop     de
        ret

; =====================================================================
; 音量反映（論理音量 0..15 と FADE_ATT から SN76489 減衰値 0..15 へ変換）
; 保持: BC, DE / 破壊: AF, HL
; =====================================================================
apply_vol_bc:
        push    de
        ld      hl, CH_VOL
        add     hl, bc
        ld      a, (hl)                 ; 0..15（大きいほど大音量）
        ld      hl, FADE_ATT
        sub     (hl)
        jr      nc, .Lhas_vol
        xor     a                       ; 下限 0（無音側）
.Lhas_vol:
        and     0x0F
        ld      e, a
        ld      a, PSG_VOL_MUTE
        sub     e                       ; 減衰値に変換: 0=最大, 15=消音
        ld      (CH_ATT_SHADOW), a      ; ※必要なら配列化（下表参照）
        call    write_ch_att_bc
        pop     de
        ret

; チャンネル BC (0..2) の減衰値 A (0..15) を SN76489 音量コマンドへ変換して出力
; 音量コマンド: Ch0=0x90, Ch1=0xB0, Ch2=0xD0 に下位4bit（減衰値）を合成
write_ch_att_bc:
        and     0x0F
        ld      e, a
        ld      hl, sn76489_vol_cmd
        add     hl, bc
        ld      a, (hl)                 ; 0x90, 0xB0, 0xD0
        or      e
        jp      WRTPSG

; =====================================================================
; SN76489 出力層（すべて BC 保持）
; =====================================================================
_hw_mute_all:
        ld      a, 0x9F                 ; Ch.0 消音 (0x90 | 0x0F)
        call    WRTPSG
        ld      a, 0xBF                 ; Ch.1 消音 (0xB0 | 0x0F)
        call    WRTPSG
        ld      a, 0xDF                 ; Ch.2 消音 (0xD0 | 0x0F)
        jp      WRTPSG

hw_key_on:
        ; SN76489 は音量レジスタで発音制御するため、現在の論理音量から再反映
        jp      apply_vol_bc

hw_key_off:
        ld      a, PSG_VOL_MUTE         ; 15 = 消音
        jp      write_ch_att_bc

hw_set_note:
        ; 入力: A = note_id, BC = ch (0..2)
        add     a, a
        ld      e, a
        ld      d, 0
        ld      hl, psg_period_lut
        add     hl, de

        ld      e, (hl)                 ; 下位バイト（f7..f0）
        inc     hl
        ld      d, (hl)                 ; 上位バイト（f9..f8）

        push    bc                      ; ch 退避
        push    de                      ; 分周値退避

        ; 1バイト目: 1 [ch1 ch0] 0 [f3 f2 f1 f0]
        ld      hl, sn76489_tone_cmd
        add     hl, bc
        ld      a, (hl)
        ld      c, a
        ld      a, e
        and     0x0F
        or      c
        call    WRTPSG

        ; 2バイト目: 0 0 [f9 f8 f7 f6 f5 f4]
        pop     de                      ; E = 下位, D = 上位
        ld      a, e
        and     0xF0
        rrca
        rrca
        rrca
        rrca                            ; A = 0000_f7f6f5f4
        ld      e, a

        ld      a, d
        and     0x03                    ; A = 0000_00f9f8
        rlca
        rlca
        rlca
        rlca                            ; A = 00f9f8_0000
        or      e                       ; A = 00f9f8_f7f6f5f4
        call    WRTPSG

        pop     bc                      ; ch 復帰
        ret

hw_set_inst:
        ret

hw_raw_write:
        ; 入力: A = 生コマンドバイト / 保持: BC, DE, HL
        jp      WRTPSG

; =====================================================================
; 自前 SN76489 出力（MZ-1500 PSG I/O 直叩き）
; 入力: A = 送信バイト / 保存: BC, DE, HL（破壊: AF のみ）
; =====================================================================
WRTPSG:
        out     (MZ1500_PSG_PORT), a
        ret

; =====================================================================
; テーブル・初期値テンプレート
; =====================================================================
sn76489_tone_cmd:
        .byte   0x80, 0xA0, 0xC0        ; Ch.0, Ch.1, Ch.2 周波数ラッチコマンド

sn76489_vol_cmd:
        .byte   0x90, 0xB0, 0xD0        ; Ch.0, Ch.1, Ch.2 音量コマンドベース

work_init_template:
        .short  0, 0, 0                 ; CH_PTR
        .byte   0, 0, 0                 ; CH_ACTIVE
        .byte   0, 0, 0                 ; CH_WAIT
        .byte   6, 6, 6                 ; CH_LEN
        .byte   0, 0, 0                 ; CH_INST
        .byte   14, 14, 14              ; CH_VOL
        .byte   15, 15, 15              ; CH_ATT_SHADOW
        .byte   0                       ; FADE_MODE
        .byte   1                       ; FADE_SPEED
        .byte   0                       ; FADE_TIMER
        .byte   0                       ; FADE_ATT
        .byte   15                      ; FADE_MAX
work_init_end:
        .short  0                       ; SONG_BASE
        .byte   0                       ; SONG_REL（初期化しない）