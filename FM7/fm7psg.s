; =====================================================================
; 3ch サウンドドライバ（MC6809 / llvm-mc6809 / FM-7 PSG）
; - SoA（項目別連続配列）+ チャンネル番号 B (0..2) 維持
; - D (= A:B) はペアとして扱い、A または B を書き換えたら D も変化する前提
; - U をシーケンスポインタ (,U+) として活用
; - PSG 直叩き: $FD0D = コマンド, $FD0E = データ
; - MSXバイナリ互換（ヘッダ / JUMP の 16bit は Little-Endian）
; - 曲先頭相対オフセット（SONG_BASE + rel16_le）前提
; =====================================================================

        .equ    MAX_CH,         3
        .equ    OPN_COM,        0xFD15
        .equ    OPN_DAT,        0xFD16
        .equ    PSG_COM,        0xFD0D
        .equ    PSG_DAT,        0xFD0E

        ; コマンド定数（com.inc 未定義時のフォールバック）
        .equ    NOTE_MIN,       0x00
        .equ    NOTE_MAX,       0x5F
        .equ    NOTEL_MIN,      0x60
        .equ    NOTEL_MAX,      0xBF
        .equ    COM_REST,       0xC0
        .equ    COM_KEYOFF,     0xC1
        .equ    COM_DRUM,       0xC2
        .equ    COM_LEN,        0xC3
        .equ    COM_INST,       0xC4
        .equ    COM_VOL,        0xC5
        .equ    COM_PITCH,      0xC6
        .equ    COM_FADE,       0xC7
        .equ    COM_RAW,        0xC8
        .equ    COM_JUMP,       0xFE
        .equ    COM_END,        0xFF

        .include "com.inc"

; =====================================================================
; ワークエリア（SoA：項目別連続配列）
; =====================================================================
        .section .data

CH_PTR:         .word   0, 0, 0         ; 各chの現在 seq_ptr (6B)
CH_ACTIVE:      .byte   0, 0, 0         ; 0=停止, 1=再生中 (3B)
CH_WAIT:        .byte   0, 0, 0         ; 残り待ちフレーム数 (3B)
CH_LEN:         .byte   6, 6, 6         ; デフォルト音長 (3B)
CH_INST:        .byte   0, 0, 0         ; 現在音色 (3B)
CH_VOL:         .byte   14, 14, 14      ; 現在音量 (3B)
PSG_MIXER:      .byte   0x3F            ; R#7 シャドウ（bit0..2: tone A..C 0=有効）
FADE_MODE:      .byte   0               ; 0=なし, 1=フェード中, 2=完了
FADE_SPEED:     .byte   1
FADE_TIMER:     .byte   0
FADE_ATT:       .byte   0
FADE_MAX:       .byte   15
SONG_BASE:      .word   0               ; 相対モード時の曲データ先頭アドレス
SONG_REL:       .byte   1               ; 1=曲先頭相対オフセット, 0=絶対アドレス

; =====================================================================
; コードセクション
; =====================================================================
        .section .text

        .include "PSGTONE.INC"
        .globl  _snd_init
        .globl  _snd_init_rel
        .globl  _snd_update
        .globl  _snd_fade
        .globl  _snd_stop
        .globl  _hw_mute_all

; =====================================================================
; 曲初期化
; 入力: X = 曲データ先頭アドレス
; =====================================================================
; =====================================================================
; 曲初期化
; 入力: X = 曲データ先頭アドレス
; =====================================================================
_snd_init:
        pshs    a,x
        leax    SONG_REL,pcr
        clra
        sta     ,x
        puls    a,x
        lbra    snd_init_common

_snd_init_rel:
        pshs    a,x,y
        leay    SONG_BASE,pcr
        stx     ,y                      ; 入力 X（曲データ先頭）を SONG_BASE に保存
        leay    SONG_REL,pcr
        lda     #1
        sta     ,y
        puls    a,x,y

snd_init_common:
        pshs    a,b,x,y,u

        ; ヘッダ読込開始位置を U に確保しておく
        ; SONG_REL=1 なら SONG_BASE、SONG_REL=0 なら入力 X を U に入れる
        leax    SONG_REL,pcr
        tst     ,x
        beq     .Linit_use_x
        leax    SONG_BASE,pcr
        ldu     ,x
        bra     .Linit_clear_work
.Linit_use_x:
        tfr     x,u

.Linit_clear_work:
        ; ワーク配列初期化（CH_PTR ? FADE_MAX）
        leax    work_init_template,pcr
        leay    CH_PTR,pcr
        ldb     #(work_init_end - work_init_template)
.Linit_clr_loop:
        lda     ,x+
        sta     ,y+
        decb
        bne     .Linit_clr_loop

        ; U はすでに曲データ先頭を指している
        ldb     ,u+                     ; B = track_count
        lbeq    .Linit_mute

        clra                            ; A = ch (0, 1, 2)
.Linit_trk_loop:
        cmpb    #0
        lbeq    .Linit_mute
        cmpa    #MAX_CH
        lbcc    .Linit_mute

        pshs    a,b                     ; [0,s]=ch, [1,s]=残track数

        ; LE 16bit（先頭=lo, 次=hi）を読み、D = (hi<<8) | lo にする
        ldb     ,u+                     ; B = lo
        lda     ,u+                     ; A = hi -> D = LE 16bit 値
        lbsr    resolve_addr_d          ; D = 実アドレス（SONG_REL=1 なら +SONG_BASE）

        ; CH_PTR[ch*2] に 16bit ストア
        pshs    d                       ; [0,s..1,s] = 実アドレス D, [2,s] = ch
        ldb     2,s                     ; B = ch
        lslb                            ; B = ch * 2 (0, 2, 4)
        leay    CH_PTR,pcr
        leay    b,y
        puls    d                       ; D = 実アドレス復帰
        std     ,y

        ; CH_ACTIVE[ch] = 1
        ldb     ,s                      ; B = ch
        leay    CH_ACTIVE,pcr
        lda     #1
        sta     b,y

        puls    a,b
        inca
        decb
        lbra    .Linit_trk_loop

.Linit_mute:
        lbsr    _hw_mute_all
        puls    a,b,x,y,u,pc

; =====================================================================
; 外部強制停止
; =====================================================================
_snd_stop:
        pshs    a,x
        leax    CH_ACTIVE,pcr
        clra
        sta     ,x+
        sta     ,x+
        sta     ,x+
        lbsr    _hw_mute_all
        puls    a,x,pc

; =====================================================================
; 外部フェード開始
; 入力: A = speed, B = max_att
; =====================================================================
_snd_fade:
        pshs    a,b,x
        leax    FADE_SPEED,pcr
        sta     ,x
        leax    FADE_MAX,pcr
        stb     ,x
        leax    FADE_TIMER,pcr
        clr     ,x
        leax    FADE_ATT,pcr
        clr     ,x
        leax    FADE_MODE,pcr
        lda     #1
        sta     ,x
        puls    a,b,x,pc

; =====================================================================
; 相対オフセット -> 実アドレス変換
; 入力: D = オフセット（またはアドレス）
; 出力: D = 実アドレス / 保持: X, Y, U
; =====================================================================
resolve_addr_d:
        pshs    x
        leax    SONG_REL,pcr
        tst     ,x
        beq     .Lres_done
        leax    SONG_BASE,pcr
        addd    ,x
.Lres_done:
        puls    x,pc

; =====================================================================
; VSYNC / 60Hz 毎フレーム更新
; ループ中は B = チャンネル番号 (0..2) を維持
; =====================================================================
_snd_update:
        pshs    a,b,x,y,u

        leax    FADE_MODE,pcr
        lda     ,x
        cmpa    #1
        bne     .Lupd_ch_start
        lbsr    update_fade

.Lupd_ch_start:
        ldb     #0                      ; B = ch (0 .. MAX_CH-1)

.Lupd_loop:
        leax    CH_ACTIVE,pcr
        lda     b,x
        beq     .Lupd_next

        leax    CH_WAIT,pcr
        lda     b,x
        beq     .Lupd_decode

        deca
        sta     b,x
        lbra    .Lupd_next

.Lupd_decode:
        lbsr    decode_channel          ; B (ch) 保持

.Lupd_next:
        incb
        cmpb    #MAX_CH
        lbcs    .Lupd_loop

        puls    a,b,x,y,u,pc

; =====================================================================
; フェードアウト更新
; =====================================================================
update_fade:
        pshs    x
        leax    FADE_TIMER,pcr
        inc     ,x
        lda     ,x
        leax    FADE_SPEED,pcr
        cmpa    ,x
        lbcs    .Lfade_ret

        leax    FADE_TIMER,pcr
        clr     ,x

        leax    FADE_ATT,pcr
        lda     ,x
        leax    FADE_MAX,pcr
        cmpa    ,x
        lbcc    .Lfade_complete

        inca
        leax    FADE_ATT,pcr
        sta     ,x

        pshs    b
        ldb     #0
        lbsr    apply_vol_b
        ldb     #1
        lbsr    apply_vol_b
        ldb     #2
        lbsr    apply_vol_b
        puls    b
.Lfade_ret:
        puls    x,pc

.Lfade_complete:
        leax    FADE_MODE,pcr
        lda     #2
        sta     ,x
        puls    x
        lbra    _hw_mute_all

; =====================================================================
; 1チャンネル分のデコード
; 入力: B = チャンネル番号 (0..2) / 出力: B 保持
; 運用: U = seq_ptr
; =====================================================================
decode_channel:
        pshs    b                       ; [0,s] = ch

        ; U = CH_PTR[B*2]
        pshs    b                       ; [0,s] = ch, [1,s] = ch
        lslb                            ; B = ch * 2
        leay    CH_PTR,pcr
        leay    b,y
        ldu     ,y                      ; U = seq_ptr
        puls    b                       ; B = ch 復帰

.Lnext_byte:
        lda     ,u+                     ; A = opcode / note_id, U 進行

        cmpa    #(NOTE_MAX+1)
        lbcs    .Lnote

        cmpa    #(NOTEL_MAX+1)
        lbcs    .Lnotel

        cmpa    #COM_REST
        lbeq    .Lrest
        cmpa    #COM_KEYOFF
        lbeq    .Lkeyoff
        cmpa    #COM_DRUM
        lbeq    .Ldrum
        cmpa    #COM_LEN
        lbeq    .Llen
        cmpa    #COM_VOL
        lbeq    .Lvol
        cmpa    #COM_INST
        lbeq    .Linst
        cmpa    #COM_PITCH
        lbeq    .Lpitch
        cmpa    #COM_FADE
        lbeq    .Lfade
        cmpa    #COM_RAW
        lbeq    .Lraw
        cmpa    #COM_JUMP
        lbeq    .Ljump
        cmpa    #COM_END
        lbeq    .Lend
        lbra    .Lnext_byte

; --- ノートオン（デフォルト音長） ---
.Lnote:
        ldb     ,s                      ; B = ch
        lbsr    save_u_ptr              ; 次の U を保存、A=note_id 保持
        lbsr    hw_set_note             ; A=note_id, B=ch
        lbsr    apply_vol_b             ; B=ch
        lbsr    hw_key_on               ; B=ch

        ldb     ,s
        leay    CH_LEN,pcr
        lda     b,y
        deca                            ; 待ちフレーム数 = len - 1
        lbra    .Lset_wait

; --- 音長つきノートオン ---
.Lnotel:
        suba    #NOTEL_MIN              ; A = note_id
        pshs    a                       ; [0,s] = note_id, [1,s] = ch
        lda     ,u+                     ; A = frames
        deca                            ; 待ちフレーム数 = frames - 1
        pshs    a                       ; [0,s] = wait_frames, [1,s] = note_id, [2,s] = ch

        lda     1,s                     ; A = note_id
        ldb     2,s                     ; B = ch
        lbsr    save_u_ptr
        lbsr    hw_set_note
        lbsr    apply_vol_b
        lbsr    hw_key_on

        puls    a                       ; A = wait_frames
        leas    1,s                     ; note_id 破棄
        ldb     ,s                      ; B = ch
        lbra    .Lset_wait

; --- 休符 ---
.Lrest:
        lda     ,u+                     ; A = frames
        deca
        pshs    a                       ; [0,s] = frames, [1,s] = ch
        ldb     1,s                     ; B = ch
        lbsr    save_u_ptr
        lbsr    hw_key_off
        puls    a                       ; A = frames
        ldb     ,s                      ; B = ch
        lbra    .Lset_wait

.Lset_wait:
        leay    CH_WAIT,pcr
        sta     b,y
        puls    b,pc

; --- キーオフのみ ---
.Lkeyoff:
        ldb     ,s
        lbsr    hw_key_off
        lbra    .Lnext_byte

; --- ドラム（予約・1バイト消費） ---
.Ldrum:
        leau    1,u
        lbra    .Lnext_byte

; --- デフォルト音長 ---
.Llen:
        lda     ,u+
        ldb     ,s
        leay    CH_LEN,pcr
        sta     b,y
        lbra    .Lnext_byte

; --- 音量 ---
.Lvol:
        lda     ,u+
        ldb     ,s
        leay    CH_VOL,pcr
        sta     b,y
        lbsr    apply_vol_b
        lbra    .Lnext_byte

; --- 音色 ---
.Linst:
        lda     ,u+
        ldb     ,s
        leay    CH_INST,pcr
        sta     b,y
        lbsr    hw_set_inst
        lbra    .Lnext_byte

; --- ピッチ系（予約・1バイト消費） ---
.Lpitch:
        leau    1,u
        lbra    .Lnext_byte

; --- フェード開始 ---
.Lfade:
        lda     ,u+                     ; speed
        ldb     ,u+                     ; max_att
        lbsr    _snd_fade
        lbra    .Lnext_byte

; --- 生レジスタ書き込み (chip, reg, val) ---
.Lraw:
        lda     ,u+                     ; A = chip (0 = PSG)
        ldb     ,u+                     ; B = reg
        pshs    a,b                     ; [0,s]=chip, [1,s]=reg
        lda     ,u+                     ; A = val
        pshs    a                       ; [0,s]=val, [1,s]=chip, [2,s]=reg

        lda     1,s                     ; A = chip
        bne     .Lraw_done
        lda     2,s                     ; A = reg
        ldb     ,s                      ; B = val
        lbsr    WRTPSG

.Lraw_done:
        leas    3,s
        lbra    .Lnext_byte

; --- 無条件ジャンプ（LE 16bit 相対オフセット） ---
.Ljump:
        ldb     ,u+                     ; lo
        lda     ,u+                     ; hi -> D = (hi<<8) | lo
        lbsr    resolve_addr_d          ; D = 実アドレス
        tfr     d,u                     ; U = 新 seq_ptr
        lbra    .Lnext_byte

; --- トラック終端 ---
.Lend:
        leau    -1,u                    ; COM_END 自身を指す位置へ戻す
        ldb     ,s
        lbsr    save_u_ptr
        leay    CH_ACTIVE,pcr
        clr     b,y
        lbsr    hw_key_off
        puls    b,pc

; =====================================================================
; U (seq_ptr) を CH_PTR[B*2] に保存
; 入力: U = seq_ptr, B = ch (0..2) / 保持: A, B, U
; =====================================================================
save_u_ptr:
        pshs    a,b,y
        lslb                            ; B = ch * 2
        leay    CH_PTR,pcr
        leay    b,y
        stu     ,y
        puls    a,b,y,pc

; =====================================================================
; 音量反映（PSG R#8..R#10）
; 入力: B = ch (0..2) / 保持: B, X, Y, U
; =====================================================================
apply_vol_b:
        pshs    a,b,x
        leax    CH_VOL,pcr
        lda     b,x
        leax    FADE_ATT,pcr
        suba    ,x
        bcc     .Lvol_ok
        clra
.Lvol_ok:
        anda    #0x0F
        pshs    a                       ; [0,s] = vol (0..15)
        tfr     b,a
        adda    #8                      ; A = レジスタ番号 (8, 9, 10)
        puls    b                       ; B = vol (0..15)
        lbsr    WRTPSG
        puls    a,b,x,pc

; =====================================================================
; FM-7 PSG 出力層
; =====================================================================
_hw_mute_all:
        pshs    a,b
        lda     #8
        ldb     #0
        lbsr    WRTPSG
        lda     #9
        ldb     #0
        lbsr    WRTPSG
        lda     #10
        ldb     #0
        lbsr    WRTPSG
        puls    a,b,pc

hw_key_on:
        pshs    a,b,x
        leax    mixer_on_mask,pcr
        ldb     1,s                     ; B = ch (0..2)
        leay    PSG_MIXER,pcr
        lda     ,y
        anda    b,x
        cmpa    ,y
        beq     .Lkon_skip

        sta     ,y
        tfr     a,b                     ; B = 新ミキサ値
        lda     #7                      ; A = R#7
        lbsr    WRTPSG
.Lkon_skip:
        puls    a,b,x,pc

hw_key_off:
        pshs    a,b
        tfr     b,a
        adda    #8                      ; R#8..R#10
        ldb     #0
        lbsr    WRTPSG
        puls    a,b,pc

hw_set_note:
        ; 入力: A = note_id, B = ch (0..2)
        ; スタック配置: [0,s]=A(note_id), [1,s]=B(ch), [2,s..3,s]=X, [4,s..5,s]=Y
        pshs    a,b,x,y

        ldb     ,s                      ; B = note_id
        clra
        lslb
        rola                            ; D = note_id * 2

        leax    psg_period_lut,pcr
        leax    d,x
        ldy     ,x                      ; Y = テーブルエントリ（並び順は LUT 次第）

        pshs    y                       ; [0,s..1,s]=Y, [2,s]=note_id, [3,s]=ch

        ; fine レジスタ (0, 2, 4) と周期下位バイト（LE 前提で 1,s）
        lda     3,s                     ; A = ch
        lsla                            ; A = 0, 2, 4
        ldb     0,s                     ; B = fine (下位)
        lbsr    WRTPSG

        ; coarse レジスタ (1, 3, 5) と周期上位バイト（LE 前提で 0,s）
        lda     3,s                     ; A = ch
        lsla
        inca                            ; A = 1, 3, 5
        ldb     1,s                      ; B = coarse (上位)
        andb    #0x0F
        lbsr    WRTPSG

        leas    2,s                     ; Y 破棄
        puls    a,b,x,y,pc

hw_set_inst:
        rts

; =====================================================================
; 自前 WRTPSG（FM-7 PSG: $FD15 = reg, $FD16 = val）
; 入力: A = reg, B = val / 保持: A, B, X, Y, U
; =====================================================================
WRTPSG:
        pshs    a,b
        sta     PSG_DAT
        lda     #03
        sta     PSG_COM
        lda     #00
        sta     PSG_COM

        stb     PSG_DAT
        lda     #02
        sta     PSG_COM
        lda     #00
        sta     PSG_COM

        puls    a,b,pc

; =====================================================================
; テーブル・初期値テンプレート
; =====================================================================
mixer_on_mask:
        .byte   0xFE, 0xFD, 0xFB

work_init_template:
        .word   0, 0, 0                 ; CH_PTR
        .byte   0, 0, 0                 ; CH_ACTIVE
        .byte   0, 0, 0                 ; CH_WAIT
        .byte   6, 6, 6                 ; CH_LEN
        .byte   0, 0, 0                 ; CH_INST
        .byte   14, 14, 14              ; CH_VOL
        .byte   0x3F                    ; PSG_MIXER
        .byte   0                       ; FADE_MODE
        .byte   1                       ; FADE_SPEED
        .byte   0                       ; FADE_TIMER
        .byte   0                       ; FADE_ATT
        .byte   15                      ; FADE_MAX
work_init_end: