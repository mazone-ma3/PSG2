; =====================================================================
; 3ch サウンドドライバ（実用完成ベースライン / llvm-mc / Z80 / PC-8801 SSG）
; - IX/IY 不使用
; - SoA（項目別配列）+ チャンネルループは BC = 0x00cc 維持
; - 自前 WRTSSG（0xA0/0xA1 直叩き・BC/DE/HL 非破壊）
; - ミキサ（R#7）変化なしスキップ維持
; - 絶対アドレス（_snd_init）と曲先頭相対オフセット（_snd_init_rel）両対応
; =====================================================================

        .equ    MAX_CH,     3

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
CH_VOL:         .byte   14, 14, 14      ; 現在音量 (3B)
SSG_MIXER:      .byte   0x3F            ; R#7 シャドウ（bit0..2: tone A..C 0=有効）
FADE_MODE:      .byte   0               ; 0=なし, 1=フェード中, 2=完了
FADE_SPEED:     .byte   1
FADE_TIMER:     .byte   0
FADE_ATT:       .byte   0
FADE_MAX:       .byte   15
SONG_BASE:      .short  0               ; 相対モード時の曲データ先頭アドレス
SONG_REL:       .byte   0               ; 0=絶対アドレス, 1=曲先頭相対オフセット
_fm_io_base:			.byte	0x44

; =====================================================================
; コードセクション
; =====================================================================
        .section .text

        .include "SSGTONE.INC"
        .globl  _snd_init
        .globl  _snd_init_rel
        .globl  _snd_update
        .globl  _snd_fade
        .globl  _hw_mute_all
		.globl	WRTSSG
		.globl	_fm_io_base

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
        ; CH_ACTIVE[C] チェック
        ld      hl, CH_ACTIVE
        add     hl, bc
        ld      a, (hl)
        or      a
        jr      z, .Lnext

        ; CH_WAIT[C] チェック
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
; フェードアウト更新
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
        jp      apply_vol_bc            ; 末尾 JP で RET 兼用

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
        jr      c, .Lnote               ; note_on

        cp      NOTEL_MAX+1
        jr      c, .Lnotel              ; note_on length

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
        call    save_ptr                ; 次の seq_ptr を保存（A = note_id は保持）
        call    hw_set_note
        call    apply_vol_bc
        call    hw_key_on

        ld      hl, CH_LEN
        add     hl, bc
        ld      a, (hl)
        dec     a

        jr      .Lset_wait

; --- note_on length ---
.Lnotel:
        sub     a,NOTEL_MIN
        ld      e,a

        ld      a, (hl)
        dec     a
        inc     hl

        push    af
        ld      a,e
        call    save_ptr                ; 次の seq_ptr を保存（A = note_id は保持）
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
        call    hw_key_off              ; 自前WRTSSGはHLを壊さないのでpush/pop hl不要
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
        call    resolve_addr_de         ; 相対モード時のみ SONG_BASE + DE
        ex      de, hl                  ; HL = ジャンプ先実アドレス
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

; --- raw ---
.Lraw:
        push    bc
        ld      b, (hl)
        inc     hl
        ld      c, (hl)
        inc     hl
        ld      a, (hl)
        inc     hl
        call    hw_raw_write            ; HL非破壊なのでpush/pop hl不要
        pop     bc
        jr      .Lnext_byte

; 入力: HL = 保存する seq_ptr, BC = 0x00cc / 保持: A, BC / 破壊: DE, HL
save_ptr:
        ex      de, hl
        ld      hl, CH_PTR
        add     hl, bc
        add     hl, bc
        ld      (hl), e
        inc     hl
        ld      (hl), d
        ret

; =====================================================================
; 音量反映（保持: BC, DE / 破壊: AF, HL）
; =====================================================================
apply_vol_bc:
        push    de
        ld      hl, CH_VOL
        add     hl, bc
        ld      a, (hl)
        ld      hl, FADE_ATT
        sub     (hl)
        jr      nc, .Lok
        xor     a
.Lok:
        and     0x0F
        ld      e, a
        ld      a, c
        add     a, 8                    ; R#8, R#9, R#10
        call    WRTSSG
        pop     de
        ret

; =====================================================================
; PC-8801 SSG 出力層（すべて BC 保持）
; =====================================================================
_hw_mute_all:
        ld      a, 8
        ld      e, 0
        call    WRTSSG
        ld      a, 9
        ld      e, 0
        call    WRTSSG
        ld      a, 10
        ld      e, 0
        jp      WRTSSG

hw_key_on:
        ld      hl, mixer_on_mask
        add     hl, bc
        ld      a, (SSG_MIXER)
        ld      e, a
        and     (hl)
        cp      e
        ret     z                       ; すでに有効なら書き込みスキップ

        ld      (SSG_MIXER), a
        ld      e, a
        ld      a, 7
        jp      WRTSSG

hw_key_off:
        ld      a, c
        add     a, 8
        ld      e, 0
        jp      WRTSSG

hw_set_note:
        ; 入力: A = note_id, BC = ch (0..2)
        ; ※ SSGTONE.INC はリトルエンディアン（下位バイト先・上位バイト後）
;        sub     a,NOTE_MIN
;        add     a,NOTE_OFFSET

        add     a, a
        ld      e, a
        ld      d, 0
        ld      hl, psg_period_lut
        add     hl, de

        ld      e, (hl)                 ; fine（下位バイト）
        inc     hl
        ld      d, (hl)                 ; coarse（上位バイト）

        push    bc                      ; ch番号退避
        push    de

        ld      a, c
        add     a, a                    ; fine reg (0, 2, 4)
        ld      c, a
        call    WRTSSG                  ; A = reg, E = fine

        pop     de                      ; D = coarse, E = fine
        inc     c                       ; coarse reg (1, 3, 5)
        ld      a, d
        and     0x0F
        ld      e, a
        ld      a, c
        call    WRTSSG

        pop     bc                      ; ch番号復帰
        ret

hw_set_inst:
        ret

hw_raw_write:
        ; 入力: B = chip (0 = SSG), C = reg, A = val / 保持: HL
        ld      d, a
        ld      a, b
        or      a
        ret     nz
        ld      e, d
        ld      a, c
        jp      WRTSSG

; =====================================================================
; 自前 WRTSSG（PC-8801 SSG I/O 0x44 / 0x45 直叩き）
; 入力: A = reg (0..15), E = value / 保存: BC, DE, HL（破壊: AF のみ）
; =====================================================================
WRTSSG:
;        di
        out     (0x44), a
        ld      a, e
        out     (0x45), a
;        ei
        ret

; =====================================================================
; FMレジスタ設定 OPNA/OPN
; set_fm2 拡張音源 set_fm 基本音源
; 入力: _fm_io_base , D = reg, E = value 破壊:A,C
; =====================================================================

set_fm2:
	ld	a,(_fm_io_base)
	cp	0x0A8
	jr	nz,set_fm11
	add	a,2
set_fm11:
	add	a,2
	ld	c,a
	jr	set_fm1

set_fm:	; d = no, e = data
	ld	a,(_fm_io_base)
	ld	c,a

set_fm1:
	in	a,(c)
	and	0x80
	jr	nz,set_fm1

	ld	a,d
	out	(c),a		; reg

	ld	a,(ix+0)	; WAIT

	ld	a,e
	inc	c
	out	(c),a		; data

	ret

; =====================================================================
; テーブル・初期値テンプレート・テスト曲データ
; =====================================================================
;        .section .rodata

mixer_on_mask:
        .byte   0xFE, 0xFD, 0xFB

work_init_template:
        .short  0, 0, 0                 ; CH_PTR
        .byte   0, 0, 0                 ; CH_ACTIVE
        .byte   0, 0, 0                 ; CH_WAIT
        .byte   6, 6, 6                 ; CH_LEN
        .byte   0, 0, 0                 ; CH_INST
        .byte   14, 14, 14              ; CH_VOL
        .byte   0x3F                    ; SSG_MIXER
        .byte   0                       ; FADE_MODE
        .byte   1                       ; FADE_SPEED
        .byte   0                       ; FADE_TIMER
        .byte   0                       ; FADE_ATT
        .byte   15                      ; FADE_MAX
work_init_end:
        .short  0                       ; SONG_BASE
        .byte   0                       ; SONG_REL(初期化しない)
