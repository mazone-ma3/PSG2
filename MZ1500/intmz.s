.global _SETVECTOR
.global _RESETVECTOR
.extern _snd_update

; I/O Address
.EQU	PIT_CH1		,	0xE005	; 8253 Counter 0 (Frequency)
.EQU	PIT_CH2		,	0xE006
.EQU	PIT_CTRL	,	0xE007	; 8253 Control Word
.EQU	PPI_PORTC	,	0xE003

.EQU	VECTOR		,	0x1038

;.EQU	TEMPO		,	23

	.text

_SETVECTOR:
	DI

	PUSH	HL
	PUSH	IX

	LD	IX,VECTOR
	LD	HL,HANDLER
	LD	(IX+1),L
	LD	(IX+2),H
	LD	(IX),0xC3

	IM 1

	PUSH	AF

	LD	A,0x74
	LD	(PIT_CTRL),A
	LD	A,0x2; 0x55
	LD	(PIT_CH1),A
	LD	A,0x0
	LD	(PIT_CH1),A

	LD	A,0xB0
	LD	(PIT_CTRL),A
	LD	A,130 ;1
	LD	(PIT_CH2),A
	LD	A,0
	LD	(PIT_CH2),A

	LD	A,5
	LD	(PPI_PORTC),A

	POP	AF

	POP	IX
	POP	HL

;	LD	HL,TEMPO
;	LD	(COUNTER),HL

	EI

	RET

_RESETVECTOR:
	DI

	PUSH	IX

	LD	IX,VECTOR
	LD	(IX),0xC9

	POP	IX

	EI

	RET

HANDLER:
	di
    push    af
    push    bc
    push    de
    push    hl
    exx
    ex      af, af'
    push    af
    push    bc
    push    de
    push    hl
    push    ix
    push    iy

	call	_snd_update

	; 8253 CH2 リロード（モード1の場合、必要なら）
	LD		A, 130
	LD		(PIT_CH2), A
	XOR		A
	LD		(PIT_CH2), A

    pop     iy
    pop     ix
    pop     hl
    pop     de
    pop     bc
    pop     af
    ex      af, af'
    exx
    pop     hl
    pop     de
    pop     bc
    pop     af
    ei
	RET

;COUNTER:
;	.SHORT	0

