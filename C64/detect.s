.text
.global detect_pal_ntsc

.set VIC_CTRL1,  0xD011
.set VIC_RASTER, 0xD012

; 戻り値: A = 1 (PAL), A = 0 (NTSC)
detect_pal_ntsc:
        sei
.Lwait_zero:
        lda VIC_RASTER
        bne .Lwait_zero
        lda VIC_CTRL1
        and #0x80
        bne .Lwait_zero

        ; まずライン 256 以上（bit7 == 1）になるまで待つ
.Lwait_256:
        lda VIC_CTRL1
        and #0x80
        beq .Lwait_256

        ; ライン >= 265 (0x0109) に到達するか監視する
        ; NTSC は約 262-263 で折り返すため、265 に届く前に VIC_CTRL1 bit7 が 0 に戻ったら NTSC
.Lcheck_pal_line:
        lda VIC_RASTER
        cmp #0x09
        bcs .Lis_pal

        lda VIC_CTRL1
        and #0x80
        bne .Lcheck_pal_line

        lda #0               ; NTSC
        rts

.Lis_pal:
        lda #1               ; PAL
        rts