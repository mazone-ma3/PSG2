.arch i8086
	.code16
	.text

	.equ MAX_CH, 3

	.equ NOTE_MIN, 0x00
	.equ NOTE_MAX, 0x5F
	.equ NOTEL_MIN, 0x60
	.equ NOTEL_MAX, 0xBF

	.equ COM_REST,   0xC0
	.equ COM_KEYOFF, 0xC1
	.equ COM_DRUM,   0xC2
	.equ COM_LEN,    0xC3
	.equ COM_INST,   0xC4
	.equ COM_VOL,    0xC5
	.equ COM_PITCH,  0xC6
	.equ COM_FADE,   0xC7
	.equ COM_RAW,    0xC8
	.equ COM_JUMP,   0xFE
	.equ COM_END,    0xFF

	.equ PORT_FM0_ADDR, 0x0188
	.equ PORT_FM1_ADDR, 0x018C
	.equ PORT_WAIT_05F, 0x005F
	.equ FM_WAIT_COUNT, 20

	.equ SSG_PORT_ADDR, 0x0188
	.equ SSG_PORT_DATA, 0x018A
	.equ SSG_WAIT_COUNT, 8

	.equ SSG_REG_MIXER, 0x07
	.equ SSG_REG_VOL_A, 0x08

	.ifndef NOTE_OFFSET
	.equ NOTE_OFFSET, 0
	.endif

	.global snd_init
	.global snd_init_rel
	.global snd_stop
	.global snd_fade
	.global snd_update
	.global hw_mute_all
	.global set_fm

/* ------------------------------------------------------------------
 * 音階テーブル（12音 x 8オクターブ = 96エントリ、Lo, Hi 順）
 * ------------------------------------------------------------------ */
ssg_period_lut:
	.byte 0xe8,0x0e, 0x12,0x0e, 0x48,0x0d, 0x88,0x0c, 0xd4,0x0b, 0x2a,0x0b, 0x8a,0x0a, 0xf2,0x09, 0x64,0x09, 0xdc,0x08, 0x5e,0x08, 0xe6,0x07
	.byte 0x74,0x07, 0x09,0x07, 0xa4,0x06, 0x44,0x06, 0xea,0x05, 0x95,0x05, 0x45,0x05, 0xf9,0x04, 0xb2,0x04, 0x6e,0x04, 0x2f,0x04, 0xf3,0x03
	.byte 0xba,0x03, 0x84,0x03, 0x52,0x03, 0x22,0x03, 0xf5,0x02, 0xca,0x02, 0xa2,0x02, 0x7c,0x02, 0x59,0x02, 0x37,0x02, 0x17,0x02, 0xf9,0x01
	.byte 0xdd,0x01, 0xc2,0x01, 0xa9,0x01, 0x91,0x01, 0x7a,0x01, 0x65,0x01, 0x51,0x01, 0x3e,0x01, 0x2c,0x01, 0x1b,0x01, 0x0b,0x01, 0xfc,0x00
	.byte 0xee,0x00, 0xe1,0x00, 0xd4,0x00, 0xc8,0x00, 0xbd,0x00, 0xb2,0x00, 0xa8,0x00, 0x9f,0x00, 0x96,0x00, 0x8d,0x00, 0x85,0x00, 0x7e,0x00
	.byte 0x77,0x00, 0x70,0x00, 0x6a,0x00, 0x64,0x00, 0x5e,0x00, 0x59,0x00, 0x54,0x00, 0x4f,0x00, 0x4b,0x00, 0x46,0x00, 0x42,0x00, 0x3f,0x00
	.byte 0x1d,0x00, 0x1c,0x00, 0x1a,0x00, 0x19,0x00, 0x17,0x00, 0x16,0x00, 0x15,0x00, 0x13,0x00, 0x12,0x00, 0x11,0x00, 0x10,0x00, 0x0f,0x00
	.byte 0x0e,0x00, 0x0e,0x00, 0x0d,0x00, 0x0c,0x00, 0x0b,0x00, 0x0b,0x00, 0x0a,0x00, 0x09,0x00, 0x09,0x00, 0x08,0x00, 0x08,0x00, 0x07,0x00

/* ------------------------------------------------------------------
 * SoA ワークエリア
 * ------------------------------------------------------------------ */
	.section .data
ch_ptr:
	.word	0, 0, 0
ch_active:
	.byte	0, 0, 0
ch_wait:
	.byte	0, 0, 0
ch_len:
	.byte	6, 6, 6
ch_inst:
	.byte	0, 0, 0
ch_vol:
	.byte	14, 14, 14
ch_tone_on:
	.byte	0, 0, 0

ssg_mixer:
	.byte	0x3F

fade_mode:
	.byte	0
fade_speed:
	.byte	1
fade_timer:
	.byte	0
fade_att:
	.byte	0
fade_max:
	.byte	15

song_base:
	.word	0
song_rel:
	.byte	1

	.text

/* ------------------------------------------------------------------
 * set_fm:
 *   入力: AL = bank (0 or 1), AH = reg, DL = data
 *   破壊: AX, CX, DX（BX, SI, DI は保持）
 * ------------------------------------------------------------------ */
set_fm:
	pushw	%bx
	pushw	%si

	movb	%dl, %bh        /* BH = 出力データ（data） */

	cmpb	$1, %al
	je	.Lfm_bank1
	movw	$PORT_FM0_ADDR, %si
	jmp	.Lfm_busy1

.Lfm_bank1:
	movw	$PORT_FM1_ADDR, %si

.Lfm_busy1:
	movw	%si, %dx
.Lfm_busy1_loop:
	in	%dx, %al
	testb	$0x80, %al
	jnz	.Lfm_busy1_loop

	movb	%ah, %al        /* AL = reg */
	out	%al, %dx

.Lfm_busy2_loop:
	in	%dx, %al
	testb	$0x80, %al
	jnz	.Lfm_busy2_loop

	movw	$PORT_WAIT_05F, %dx
	movw	$FM_WAIT_COUNT, %cx
	xorb	%al, %al
.Lfm_wait_loop:
	out	%al, %dx
	loop	.Lfm_wait_loop

	leaw	2(%si), %dx     /* DX = データポート（0x18A / 0x18E） */
	movb	%bh, %al        /* AL = data */
	out	%al, %dx

	popw	%si
	popw	%bx
	ret

/* ------------------------------------------------------------------
 * SSG 内部ヘルパ: AL = レジスタ番号, AH = データ値
 * AX, DX を破壊（BX, CX, SI, DI は保持）
 * ------------------------------------------------------------------ */
ssg_write_reg:
	pushw	%cx
	pushw	%ax

	movw	$SSG_PORT_ADDR, %dx
	out	%al, %dx

	movw	$PORT_WAIT_05F, %dx
	movw	$SSG_WAIT_COUNT, %cx
	xorb	%al, %al
.Lssg_wait_addr:
	out	%al, %dx
	loop	.Lssg_wait_addr

	popw	%ax
	movb	%ah, %al
	movw	$SSG_PORT_DATA, %dx
	out	%al, %dx

	movw	$PORT_WAIT_05F, %dx
	movw	$SSG_WAIT_COUNT, %cx
	xorb	%al, %al
.Lssg_wait_data:
	out	%al, %dx
	loop	.Lssg_wait_data

	popw	%cx
	ret

/* AL = 次のミキサー値（AX, DX 破壊） */
ssg_write_mixer:
	cmpb	ssg_mixer, %al
	je	.Lmix_done
	movb	%al, ssg_mixer
	movb	%al, %ah
	movb	$SSG_REG_MIXER, %al
	callw	ssg_write_reg
.Lmix_done:
	ret

/* BX = ch (0..2) に対して音量を計算し AL に返す（他レジスタ保持） */
calc_ch_vol:
	pushw	%cx
	movb	ch_vol(%bx), %al
	andb	$0x0F, %al
	xorb	%ah, %ah
	movb	fade_att, %cl
	xorb	%ch, %ch
	subw	%cx, %ax
	jns	.Lvol_nonneg
	xorw	%ax, %ax
.Lvol_nonneg:
	cmpw	$15, %ax
	jbe	.Lvol_ok
	movw	$15, %ax
.Lvol_ok:
	popw	%cx
	ret

/* BX = ch (0..2) の音量を反映（AX, DX 保持） */
apply_vol_ch:
	pushw	%ax
	pushw	%dx
	cmpb	$2, fade_mode
	je	.Lvol_muted
	cmpb	$0, ch_tone_on(%bx)
	jne	.Lvol_tone_active
.Lvol_muted:
	xorb	%ah, %ah
	jmp	.Lvol_write
.Lvol_tone_active:
	callw	calc_ch_vol
	movb	%al, %ah
.Lvol_write:
	movb	$SSG_REG_VOL_A, %al
	addb	%bl, %al
	callw	ssg_write_reg
	popw	%dx
	popw	%ax
	ret

apply_all_vols:
	pushw	%bx
	xorw	%bx, %bx
.Lall_vols_loop:
	callw	apply_vol_ch
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Lall_vols_loop
	popw	%bx
	ret

/* BX = ch (0..2) キーオン */
hw_key_on:
	pushw	%ax
	pushw	%cx
	pushw	%dx
	movb	$1, ch_tone_on(%bx)
	movb	$1, %al
	movb	%bl, %cl
	shlb	%cl, %al
	notb	%al
	andb	ssg_mixer, %al
	callw	ssg_write_mixer
	callw	apply_vol_ch
	popw	%dx
	popw	%cx
	popw	%ax
	ret

/* BX = ch (0..2) キーオフ */
hw_key_off:
	pushw	%ax
	pushw	%cx
	pushw	%dx
	movb	$0, ch_tone_on(%bx)
	movb	$1, %al
	movb	%bl, %cl
	shlb	%cl, %al
	orb	ssg_mixer, %al
	callw	ssg_write_mixer
	movb	$SSG_REG_VOL_A, %al
	addb	%bl, %al
	xorb	%ah, %ah
	callw	ssg_write_reg
	popw	%dx
	popw	%cx
	popw	%ax
	ret

/* AL = note_id, BX = ch (0..2) */
hw_set_note:
	pushw	%ax
	pushw	%cx
	pushw	%dx
	pushw	%si

	cbw
	addw	$NOTE_OFFSET, %ax
	cmpw	$0, %ax
	jge	.Lnote_low_ok
	xorw	%ax, %ax
.Lnote_low_ok:
	cmpw	$95, %ax
	jle	.Lnote_high_ok
	movw	$95, %ax
.Lnote_high_ok:
	shlw	$1, %ax
	movw	%ax, %si

	movb	ssg_period_lut(%si), %ah     /* AH = Lo */
	movb	%bl, %al
	shlb	$1, %al                       /* AL = ch * 2 (Tonex Lo) */
	callw	ssg_write_reg

	movb	ssg_period_lut+1(%si), %ah    /* AH = Hi */
	andb	$0x0F, %ah
	movb	%bl, %al
	shlb	$1, %al
	incb	%al                           /* AL = ch * 2 + 1 (Tonex Hi) */
	callw	ssg_write_reg

	popw	%si
	popw	%dx
	popw	%cx
	popw	%ax
	ret

/* 全消音（外部からも呼べる） */
hw_mute_all:
	pushw	%ax
	pushw	%bx
	pushw	%dx
	xorw	%bx, %bx
.Lmute_loop:
	movb	$0, ch_tone_on(%bx)
	movb	$SSG_REG_VOL_A, %al
	addb	%bl, %al
	xorb	%ah, %ah
	callw	ssg_write_reg
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Lmute_loop

	movb	$0x3F, %al
	callw	ssg_write_mixer

	popw	%dx
	popw	%bx
	popw	%ax
	ret

/* AX = raw_addr -> AX = 解決後アドレス */
resolve_addr:
	cmpb	$0, song_rel
	je	.Lres_done
	addw	song_base, %ax
.Lres_done:
	ret

/* ------------------------------------------------------------------
 * 公開 API: snd_init(song_data), snd_init_rel(song_data) [Cスタック引数]
 * ------------------------------------------------------------------ */
snd_init:
	pushw	%bx
	pushw	%cx
	pushw	%dx
	pushw	%si
	pushw	%bp
	movw	%sp, %bp
	movw	12(%bp), %ax
	popw	%bp
	movb	$0, song_rel
	jmp	.Lsnd_init_common

snd_init_rel:
	pushw	%bx
	pushw	%cx
	pushw	%dx
	pushw	%si
	pushw	%bp
	movw	%sp, %bp
	movw	12(%bp), %ax
	popw	%bp
	movw	%ax, song_base
	movb	$1, song_rel

.Lsnd_init_common:
	movw	%ax, %si                      /* SI = start_ptr */
	xorw	%bx, %bx
.Linit_ch_loop:
	movw	%bx, %di
	shlw	$1, %di
	movw	$0, ch_ptr(%di)
	movb	$0, ch_active(%bx)
	movb	$0, ch_wait(%bx)
	movb	$6, ch_len(%bx)
	movb	$0, ch_inst(%bx)
	movb	$14, ch_vol(%bx)
	movb	$0, ch_tone_on(%bx)
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Linit_ch_loop

	movb	$0, fade_mode
	movb	$1, fade_speed
	movb	$0, fade_timer
	movb	$0, fade_att
	movb	$15, fade_max

	callw	hw_mute_all

	lodsb                                 /* AL = track_count, SI++ */
	cmpb	$0, %al
	je	.Linit_exit

	movb	%al, %cl
	xorb	%ch, %ch
	cmpw	$MAX_CH, %cx
	jbe	.Ltrk_cnt_ok
	movw	$MAX_CH, %cx
.Ltrk_cnt_ok:
	xorw	%bx, %bx
.Ltrk_loop:
	cmpw	%cx, %bx
	jae	.Linit_exit
	lodsw                                 /* AX = raw_addr (LE 16bit), SI += 2 */
	callw	resolve_addr
	movw	%bx, %di
	shlw	$1, %di
	movw	%ax, ch_ptr(%di)
	movb	$1, ch_active(%bx)
	movb	$0, ch_wait(%bx)
	incw	%bx
	jmp	.Ltrk_loop

.Linit_exit:
	popw	%si
	popw	%dx
	popw	%cx
	popw	%bx
	ret

/* ------------------------------------------------------------------
 * 公開 API: snd_stop()
 * ------------------------------------------------------------------ */
snd_stop:
	pushw	%bx
	xorw	%bx, %bx
.Lstop_loop:
	movb	$0, ch_active(%bx)
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Lstop_loop
	callw	hw_mute_all
	popw	%bx
	ret

/* ------------------------------------------------------------------
 * 公開 API: snd_fade(AL = speed, DL = max_att)
 * ------------------------------------------------------------------ */
snd_fade:
	pushw	%ax
	cmpb	$0, %al
	jne	.Lspd_ok
	movb	$1, %al
.Lspd_ok:
	movb	%al, fade_speed
	movb	%dl, fade_max
	movb	$0, fade_timer
	movb	$0, fade_att
	movb	$1, fade_mode
	popw	%ax
	ret

/* ------------------------------------------------------------------
 * フェード更新
 * ------------------------------------------------------------------ */
update_fade:
	pushw	%ax
	pushw	%bx
	pushw	%dx
	cmpb	$1, fade_mode
	jne	.Lfade_ret

	incb	fade_timer
	movb	fade_speed, %al
	cmpb	%al, fade_timer
	jb	.Lfade_ret

	movb	$0, fade_timer
	movb	fade_max, %al
	cmpb	%al, fade_att
	jb	.Lfade_step

	movb	$2, fade_mode
	xorw	%bx, %bx
.Lfade_stop_ch_loop:
	movb	$0, ch_active(%bx)
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Lfade_stop_ch_loop
	callw	hw_mute_all
	jmp	.Lfade_ret

.Lfade_step:
	incb	fade_att
	callw	apply_all_vols

.Lfade_ret:
	popw	%dx
	popw	%bx
	popw	%ax
	ret

/* ------------------------------------------------------------------
 * チャンネルデコード: BX = ch (0..2)
 * ------------------------------------------------------------------ */
decode_channel:
	pushw	%ax
	pushw	%cx
	pushw	%dx
	pushw	%si
	pushw	%di

	movw	%bx, %di
	shlw	$1, %di
	movw	ch_ptr(%di), %si

.Ldecode_loop:
	lodsb                                 /* AL = op, SI++ */

	cmpb	$NOTE_MAX, %al
	ja	.Lcheck_notel

	/* 0x00..0x5F: ノートオン（デフォルト音長） */
	movw	%bx, %di
	shlw	$1, %di
	movw	%si, ch_ptr(%di)
	callw	hw_set_note
	callw	hw_key_on
	movb	ch_len(%bx), %al
	cmpb	$0, %al
	je	.Lset_wait_zero
	decb	%al
.Lset_wait_zero:
	movb	%al, ch_wait(%bx)
	jmp	.Ldecode_done

.Lcheck_notel:
	cmpb	$NOTEL_MAX, %al
	ja	.Lcheck_cmd

	/* 0x60..0xBF: 音長付きノートオン */
	subb	$NOTEL_MIN, %al               /* AL = note_id */
	movb	(%si), %dl                    /* DL = frames */
	incw	%si
	movw	%bx, %di
	shlw	$1, %di
	movw	%si, ch_ptr(%di)
	callw	hw_set_note
	callw	hw_key_on
	cmpb	$0, %dl
	je	.Lset_wait_notel_zero
	decb	%dl
.Lset_wait_notel_zero:
	movb	%dl, ch_wait(%bx)
	jmp	.Ldecode_done

.Lcheck_cmd:
	cmpb	$COM_REST, %al
	je	.Lcmd_rest
	cmpb	$COM_KEYOFF, %al
	je	.Lcmd_keyoff
	cmpb	$COM_DRUM, %al
	je	.Lcmd_skip1
	cmpb	$COM_LEN, %al
	je	.Lcmd_len
	cmpb	$COM_INST, %al
	je	.Lcmd_inst
	cmpb	$COM_VOL, %al
	je	.Lcmd_vol
	cmpb	$COM_PITCH, %al
	je	.Lcmd_skip1
	cmpb	$COM_FADE, %al
	je	.Lcmd_fade
	cmpb	$COM_RAW, %al
	je	.Lcmd_raw
	cmpb	$COM_JUMP, %al
	je	.Lcmd_jump
	cmpb	$COM_END, %al
	je	.Lcmd_end
	jmp	.Ldecode_loop

.Lcmd_rest:
	movb	(%si), %dl                    /* DL = frames */
	incw	%si
	movw	%bx, %di
	shlw	$1, %di
	movw	%si, ch_ptr(%di)
	callw	hw_key_off
	cmpb	$0, %dl
	je	.Lset_wait_rest_zero
	decb	%dl
.Lset_wait_rest_zero:
	movb	%dl, ch_wait(%bx)
	jmp	.Ldecode_done

.Lcmd_keyoff:
	callw	hw_key_off
	jmp	.Ldecode_loop

.Lcmd_skip1:
	incw	%si
	jmp	.Ldecode_loop

.Lcmd_len:
	lodsb
	movb	%al, ch_len(%bx)
	jmp	.Ldecode_loop

.Lcmd_inst:
	lodsb
	movb	%al, ch_inst(%bx)
	jmp	.Ldecode_loop

.Lcmd_vol:
	lodsb
	movb	%al, ch_vol(%bx)
	callw	apply_vol_ch
	jmp	.Ldecode_loop

.Lcmd_fade:
	lodsb                                 /* AL = speed */
	movb	(%si), %dl                    /* DL = max_att */
	incw	%si
	callw	snd_fade
	jmp	.Ldecode_loop

.Lcmd_raw:
	lodsb                                 /* AL = chip */
	movb	(%si), %dl                    /* DL = reg */
	movb	1(%si), %dh                   /* DH = val */
	addw	$2, %si
	cmpb	$0, %al
	jne	.Ldecode_loop
	movb	%dh, %ah
	movb	%dl, %al
	cmpb	$SSG_REG_MIXER, %al
	jne	.Lraw_write_normal
	movb	%ah, %al
	callw	ssg_write_mixer
	jmp	.Ldecode_loop
.Lraw_write_normal:
	callw	ssg_write_reg
	jmp	.Ldecode_loop

.Lcmd_jump:
	lodsw                                 /* AX = raw_addr */
	callw	resolve_addr
	movw	%ax, %si
	jmp	.Ldecode_loop

.Lcmd_end:
	decw	%si
	movw	%bx, %di
	shlw	$1, %di
	movw	%si, ch_ptr(%di)
	movb	$0, ch_active(%bx)
	callw	hw_key_off

.Ldecode_done:
	popw	%di
	popw	%si
	popw	%dx
	popw	%cx
	popw	%ax
	ret

/* ------------------------------------------------------------------
 * 公開 API: snd_update()
 * ------------------------------------------------------------------ */
snd_update:
	pushw	%bx
	cmpb	$1, fade_mode
	jne	.Lupd_ch_start
	callw	update_fade

.Lupd_ch_start:
	xorw	%bx, %bx
.Lupd_ch_loop:
	cmpb	$0, ch_active(%bx)
	je	.Lupd_next_ch

	cmpb	$0, ch_wait(%bx)
	je	.Lupd_decode
	decb	ch_wait(%bx)
	jmp	.Lupd_next_ch

.Lupd_decode:
	callw	decode_channel

.Lupd_next_ch:
	incw	%bx
	cmpw	$MAX_CH, %bx
	jb	.Lupd_ch_loop

	popw	%bx
	ret