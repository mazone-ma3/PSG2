.text
.global snd_update
.global decode_channel
.global hw_mute_all
.global hw_key_on_ch
.global hw_key_off_ch
.global hw_apply_vol_ch

.global zp_tmp
.global zp_u
.global zp_ptr
.global zp_freq_lo
.global zp_freq_hi
.global zp_ch
.global zp_tmp

; 外部 C シンボル（配列・変数）
.extern ch_ptr
.extern ch_active
.extern ch_wait
.extern ch_len
.extern ch_inst
.extern ch_vol
.extern ch_wave
.extern ch_gate_on
.extern cur_ch
.extern fade_mode
.extern fade_speed
.extern fade_timer
.extern fade_att
.extern fade_max
.extern master_vol_base
.extern song_base
.extern song_rel

.extern sid_freq_lo
.extern sid_freq_hi
.extern sid_inst_wave
.extern sid_inst_pw_lo
.extern sid_inst_pw_hi
.extern sid_inst_ad
.extern sid_inst_sr

.set SID_BASE,      0xD400
.set SID_VOL_REG,   0xD418
.set SID_INST_CNT,  4
.set NOTE_MAX,      0x5F
.set NOTEL_MIN,     0x60
.set NOTEL_MAX,     0xBF

.set COM_REST,      0xC0
.set COM_KEYOFF,    0xC1
.set COM_DRUM,      0xC2
.set COM_LEN,       0xC3
.set COM_INST,      0xC4
.set COM_VOL,       0xC5
.set COM_PITCH,     0xC6
.set COM_FADE,      0xC7
.set COM_RAW,       0xC8
.set COM_JUMP,      0xFE
.set COM_END,       0xFF

.section .zp.bss,"aw",@nobits
zp_u:        .ds.b 2
zp_ptr:      .ds.b 2
zp_freq_lo:  .ds.b 2
zp_freq_hi:  .ds.b 2
zp_ch:       .ds.b 1
zp_tmp:      .ds.b 1

.text

; ---------------------------------------------------------------------
; void snd_update(void)
; ---------------------------------------------------------------------
snd_update:
        lda sid_freq_lo
        sta zp_freq_lo
        lda sid_freq_lo+1
        sta zp_freq_lo+1

        lda sid_freq_hi
        sta zp_freq_hi
        lda sid_freq_hi+1
        sta zp_freq_hi+1

        lda fade_mode
        cmp #1
        bne .Lchannels

        inc fade_timer
        lda fade_timer
        cmp fade_speed
        bcc .Lapply_master_vol

        lda #0
        sta fade_timer
        lda fade_att
        cmp fade_max
        bcs .Lfade_done

        inc fade_att
        jmp .Lapply_master_vol

.Lfade_done:
        lda #2
        sta fade_mode

.Lapply_master_vol:
        lda master_vol_base
        and #0x0F
        sec
        sbc fade_att
        bcs .Lvol_ok
        lda #0
.Lvol_ok:
        and #0x0F
        sta SID_VOL_REG

.Lchannels:
        lda #0
        sta zp_ch
.Lch_loop:
        ldx zp_ch
        stx cur_ch

        lda ch_active,x
        beq .Lnext_ch

        lda ch_wait,x
        beq .Ldo_decode

        dec ch_wait,x
        jmp .Lnext_ch

.Ldo_decode:
        jsr decode_channel

.Lnext_ch:
        inc zp_ch
        lda zp_ch
        cmp #3
        bcc .Lch_loop
        rts

; ---------------------------------------------------------------------
; void decode_channel(void)  (zp_ch = 0..2)
; ---------------------------------------------------------------------
decode_channel:
        ldx zp_ch
        txa
        asl a
        tay
        lda ch_ptr,y
        sta zp_u
        lda ch_ptr+1,y
        sta zp_u+1

.Lparse_loop:
        ldy #0
        lda (zp_u),y
        inc zp_u
        bne .Linc_u_1
        inc zp_u+1
.Linc_u_1:
        tax                  ; X = op

        cpx #NOTE_MAX+1
        bcc .Lnote_short

        cpx #NOTEL_MAX+1
        bcc .Lnote_long

        cpx #COM_REST
        bne .Lnot_rest
        jmp .Lcom_rest
.Lnot_rest:
        cpx #COM_KEYOFF
        bne .Lnot_keyoff
        jmp .Lcom_keyoff
.Lnot_keyoff:
        cpx #COM_DRUM
        bne .Lnot_drum
        jmp .Lcom_drum
.Lnot_drum:
        cpx #COM_LEN
        bne .Lnot_len
        jmp .Lcom_len
.Lnot_len:
        cpx #COM_INST
        bne .Lnot_inst
        jmp .Lcom_inst
.Lnot_inst:
        cpx #COM_VOL
        bne .Lnot_vol
        jmp .Lcom_vol
.Lnot_vol:
        cpx #COM_PITCH
        bne .Lnot_pitch
        jmp .Lcom_pitch
.Lnot_pitch:
        cpx #COM_FADE
        bne .Lnot_fade
        jmp .Lcom_fade
.Lnot_fade:
        cpx #COM_RAW
        bne .Lnot_raw
        jmp .Lcom_raw
.Lnot_raw:
        cpx #COM_JUMP
        bne .Lnot_jump
        jmp .Lcom_jump
.Lnot_jump:
        cpx #COM_END
        bne .Lnot_end
        jmp .Lcom_end
.Lnot_end:
        jmp .Lparse_loop

.Lnote_short:
        txa                  ; note_id
        jsr hw_set_note_a
        ldx zp_ch
        jsr hw_key_on_ch

        ldx zp_ch
        lda ch_len,x
        beq .Lset_wait_zero
        sec
        sbc #1
        sta ch_wait,x
        jmp .Lstore_ptr_rts

.Lnote_long:
        txa
        sec
        sbc #NOTEL_MIN
        sta zp_tmp           ; note_id を一時保存

        ldy #0
        lda (zp_u),y         ; frames を取得
        pha                  ; frames をスタックへ退避
        inc zp_u
        bne .Linc_u_2
        inc zp_u+1
.Linc_u_2:
        lda zp_tmp           ; note_id を復帰
        jsr hw_set_note_a
        ldx zp_ch
        jsr hw_key_on_ch

        pla                  ; frames を復帰
        beq .Lset_wait_zero
        sec
        sbc #1
        ldx zp_ch
        sta ch_wait,x
        jmp .Lstore_ptr_rts

.Lset_wait_zero:
        ldx zp_ch
        lda #0
        sta ch_wait,x
        jmp .Lstore_ptr_rts

.Lcom_rest:
        ldy #0
        lda (zp_u),y
        sta zp_tmp
        inc zp_u
        bne .Linc_u_3
        inc zp_u+1
.Linc_u_3:
        ldx zp_ch
        jsr hw_key_off_ch

        lda zp_tmp
        beq .Lset_wait_zero
        sec
        sbc #1
        ldx zp_ch
        sta ch_wait,x
        jmp .Lstore_ptr_rts

.Lcom_keyoff:
        ldx zp_ch
        jsr hw_key_off_ch
        jmp .Lparse_loop

.Lcom_drum:
.Lcom_pitch:
        inc zp_u
        bne .Linc_u_4
        inc zp_u+1
.Linc_u_4:
        jmp .Lparse_loop

.Lcom_len:
        ldy #0
        lda (zp_u),y
        inc zp_u
        bne .Linc_u_5
        inc zp_u+1
.Linc_u_5:
        ldx zp_ch
        sta ch_len,x
        jmp .Lparse_loop

.Lcom_inst:
        ldy #0
        lda (zp_u),y
        inc zp_u
        bne .Linc_u_6
        inc zp_u+1
.Linc_u_6:
        cmp #SID_INST_CNT
        bcc .Linst_ok
        lda #0
.Linst_ok:
        ldx zp_ch
        sta ch_inst,x
        jsr hw_set_inst_ch
        jmp .Lparse_loop

.Lcom_vol:
        ldy #0
        lda (zp_u),y
        inc zp_u
        bne .Linc_u_7
        inc zp_u+1
.Linc_u_7:
        ldx zp_ch
        sta ch_vol,x
        jmp .Lparse_loop

.Lcom_fade:
        ldy #0
        lda (zp_u),y
        bne .Lspd_ok
        lda #1
.Lspd_ok:
        sta fade_speed
        iny
        lda (zp_u),y
        sta fade_max
        lda #0
        sta fade_timer
        sta fade_att
        lda #1
        sta fade_mode

        lda zp_u
        clc
        adc #2
        sta zp_u
        bcc .Linc_u_8
        inc zp_u+1
.Linc_u_8:
        jmp .Lparse_loop

.Lcom_raw:
        ldy #0
        lda (zp_u),y         ; chip
        pha
        iny
        lda (zp_u),y         ; reg
        sta zp_tmp
        iny
        lda (zp_u),y         ; val
        tax

        lda zp_u
        clc
        adc #3
        sta zp_u
        bcc .Linc_u_9
        inc zp_u+1
.Linc_u_9:
        pla
        beq .Lraw_write_sid
        jmp .Lparse_loop

.Lraw_write_sid:
        lda #<SID_BASE
        clc
        adc zp_tmp
        sta zp_ptr
        lda #>SID_BASE
        adc #0
        sta zp_ptr+1

        txa
        ldy #0
        sta (zp_ptr),y
        jmp .Lparse_loop

.Lcom_jump:
        ldy #0
        lda (zp_u),y
        sta zp_ptr
        iny
        lda (zp_u),y
        sta zp_ptr+1

        lda song_rel
        beq .Ljump_abs

        lda song_base
        clc
        adc zp_ptr
        sta zp_u
        lda song_base+1
        adc zp_ptr+1
        sta zp_u+1
        jmp .Lparse_loop

.Ljump_abs:
        lda zp_ptr
        sta zp_u
        lda zp_ptr+1
        sta zp_u+1
        jmp .Lparse_loop

.Lcom_end:
        lda zp_u
        sec
        sbc #1
        sta zp_tmp
        lda zp_u+1
        sbc #0
        sta zp_ptr+1

        ldx zp_ch
        lda #0
        sta ch_active,x
        jsr hw_key_off_ch

        ldx zp_ch
        txa
        asl a
        tay
        lda zp_tmp
        sta ch_ptr,y
        lda zp_ptr+1
        sta ch_ptr+1,y
        rts

.Lstore_ptr_rts:
        ldx zp_ch
        txa
        asl a
        tay
        lda zp_u
        sta ch_ptr,y
        lda zp_u+1
        sta ch_ptr+1,y
        rts

; ---------------------------------------------------------------------
; ハードウェア制御（A = note_id, zp_ch = 0..2）
; ---------------------------------------------------------------------
hw_set_note_a:
        cmp #96
        bcc .Lnote_range_ok
        lda #95
.Lnote_range_ok:
        sta zp_tmp

        ldx zp_ch
        lda ch_offset_tab,x
        clc
        adc #<SID_BASE
        sta zp_ptr
        lda #>SID_BASE
        adc #0
        sta zp_ptr+1

        ldy zp_tmp
        lda (zp_freq_lo),y
        pha

        lda (zp_freq_hi),y
        ldy #1
        sta (zp_ptr),y

        pla
        ldy #0
        sta (zp_ptr),y
        rts

ch_to_sid_base:
        tax
        lda ch_offset_tab,x
        clc
        adc #<SID_BASE
        sta zp_ptr
        lda #>SID_BASE
        adc #0
        sta zp_ptr+1
        rts

ch_offset_tab:
        .byte 0, 7, 14

hw_set_inst_ch:
        ldx zp_ch
        lda ch_inst,x
        cmp #SID_INST_CNT
        bcc .Linst_idx_ok
        lda #0
        sta ch_inst,x
.Linst_idx_ok:
        tay
        lda sid_inst_wave,y
        sta ch_wave,x

        txa
        jsr ch_to_sid_base

        ldx zp_ch
        ldy ch_inst,x
        lda sid_inst_pw_lo,y
        ldy #2
        sta (zp_ptr),y

        ldx zp_ch
        ldy ch_inst,x
        lda sid_inst_pw_hi,y
        ldy #3
        sta (zp_ptr),y

        ldx zp_ch
        ldy ch_inst,x
        lda sid_inst_ad,y
        ldy #5
        sta (zp_ptr),y

        ldx zp_ch
        ldy ch_inst,x
        lda sid_inst_sr,y
        ldy #6
        sta (zp_ptr),y

        ldx zp_ch
        lda ch_gate_on,x
        beq .Linst_done
        lda ch_wave,x
        ora #1
        ldy #4
        sta (zp_ptr),y
.Linst_done:
        rts

hw_key_on_ch:
        ldx zp_ch
        lda #1
        sta ch_gate_on,x
        txa
        jsr ch_to_sid_base
        ldx zp_ch
        lda ch_wave,x
        ora #1
        ldy #4
        sta (zp_ptr),y
        rts

hw_key_off_ch:
        ldx zp_ch
        lda #0
        sta ch_gate_on,x
        txa
        jsr ch_to_sid_base
        ldx zp_ch
        lda ch_wave,x
        and #0xFE
        ldy #4
        sta (zp_ptr),y
        rts

hw_apply_vol_ch:
        rts

hw_mute_all:
        ldx #0
.Lmute_loop:
        stx zp_ch
        lda #0
        sta ch_gate_on,x
        txa
        jsr ch_to_sid_base
        lda #0
        ldy #4
        sta (zp_ptr),y
        ldy #5
        sta (zp_ptr),y
        ldy #6
        sta (zp_ptr),y
        ldx zp_ch
        inx
        cpx #3
        bcc .Lmute_loop
        lda #0
        sta SID_VOL_REG
        rts