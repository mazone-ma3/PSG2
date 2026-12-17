.text
.global raster_irq_init
.global raster_irq_handler

.extern snd_update
.extern zp_u
.extern zp_ptr
.extern zp_freq_lo
.extern zp_freq_hi
.extern zp_ch
.extern zp_tmp

.set RASTER_LINE, 249
.set VIC_CTRL1,   0xD011
.set VIC_RASTER,  0xD012
.set VIC_IRR,     0xD019
.set VIC_IMR,     0xD01A
.set CIA1_ICR,    0xDC0D
.set IRQ_VEC_LO,  0x0314
.set IRQ_VEC_HI,  0x0315
.set KERNAL_EXIT, 0xEA81

.bss
irq_save_zp_u:        .ds.b 2
irq_save_zp_ptr:      .ds.b 2
irq_save_zp_freq_lo:  .ds.b 2
irq_save_zp_freq_hi:  .ds.b 2
irq_save_zp_ch:       .ds.b 1
irq_save_zp_tmp:      .ds.b 1

.text
raster_irq_init:
        sei
        lda #0x7F
        sta CIA1_ICR
        lda CIA1_ICR

        lda VIC_CTRL1
        and #0x7F
        sta VIC_CTRL1

        lda #RASTER_LINE
        sta VIC_RASTER

        lda #<raster_irq_handler
        sta IRQ_VEC_LO
        lda #>raster_irq_handler
        sta IRQ_VEC_HI

        lda #0x01
        sta VIC_IMR

        lda #0x01
        sta VIC_IRR
        cli
        rts

raster_irq_handler:
        sei
        lda #0x01
        sta VIC_IRR

        ; ZP ‘Þ”ð
        lda zp_u
        sta irq_save_zp_u
        lda zp_u+1
        sta irq_save_zp_u+1

        lda zp_ptr
        sta irq_save_zp_ptr
        lda zp_ptr+1
        sta irq_save_zp_ptr+1

        lda zp_freq_lo
        sta irq_save_zp_freq_lo
        lda zp_freq_lo+1
        sta irq_save_zp_freq_lo+1

        lda zp_freq_hi
        sta irq_save_zp_freq_hi
        lda zp_freq_hi+1
        sta irq_save_zp_freq_hi+1

        lda zp_ch
        sta irq_save_zp_ch

        lda zp_tmp
        sta irq_save_zp_tmp

        jsr snd_update

        ; ZP •œŒ³
        lda irq_save_zp_u
        sta zp_u
        lda irq_save_zp_u+1
        sta zp_u+1

        lda irq_save_zp_ptr
        sta zp_ptr
        lda irq_save_zp_ptr+1
        sta zp_ptr+1

        lda irq_save_zp_freq_lo
        sta zp_freq_lo
        lda irq_save_zp_freq_lo+1
        sta zp_freq_lo+1

        lda irq_save_zp_freq_hi
        sta zp_freq_hi
        lda irq_save_zp_freq_hi+1
        sta zp_freq_hi+1

        lda irq_save_zp_ch
        sta zp_ch

        lda irq_save_zp_tmp
        sta zp_tmp

        jmp KERNAL_EXIT