# --- 設定 ---
TARGET   = main

BINPATH=C:/WINAP/LLVM-Z80-23.1.5-r1-Windows-X64/bin/

CC       = $(BINPATH)clang
AS       = $(BINPATH)llvm-mc
LD       = $(BINPATH)ld.lld
OBJCOPY  = $(BINPATH)llvm-objcopy

# コンパイルオプション
CFLAGS   =  --target=z80 -Os

ASFLAGS  =  -filetype=obj -triple=z80

LIBPATH= C:/WINAP/LLVM-Z80-23.1.5-r1-Windows-X64/lib/z80/

# 中間ファイル
OBJS     = rom.o $(TARGET).o snddrv.o song_test.o


# --- ルール ---

all: $(TARGET).rom

# 1. パターンルール（.c から .o を作成）
%.o: %.c
	$(CC) $(CFLAGS) $< -o $@ -c
	$(CC) $(CFLAGS) $< -o $*.asm -S

%.o: %.s
	$(AS) $(ASFLAGS)  $< -o $@

# 2. ROM生成ルール
$(TARGET).rom: $(OBJS)
	$(LD) -T rom.ld $(LIBPATH)z80_rt.a $(OBJS) -o $(TARGET).elf -Map=output.map
	$(OBJCOPY) -O binary $(TARGET).elf $(TARGET).rom
	truncate -s 16384 $(TARGET).rom

# 依存関係
$(TARGET).o: $(TARGET).c
snddrv.o: snddrv.s PSGTONE.INC com.inc
#test.o: test.s PSGTONE.INC com.inc
song_test.o: song_test.c
rom.o : rom.s

clean:
	rm -f *.o *.rom *.com *.bin *.map *.ihx *.cas
