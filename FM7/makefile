# --- 設定 ---
TARGET  = main

BINPATH=C:/WINAP/mc6809-toolchain-SNAPSHOT-20261213-windows-x86_64/bin
#mc6809-toolchain-1.1.0-rc3-windows-x86_64/bin

CC      = $(BINPATH)/mc6809-clang
AS      = $(BINPATH)/mc6809-clang

#AS      = C:\MSYS64\USR\LOCAL\BIN\as6809


LD      = $(BINPATH)/mc6809-ld
OBJCOPY = $(BINPATH)/llvm-objcopy

CFLAGS  = -Os -c -fno-builtin-memcpy
LIBPATH=C:/WINAP/mc6809-toolchain-1.1.0-rc3-windows-x86_64/lib/clang/24/lib\mc6809-unknown-unknown/

# 生成される中間ファイルなどをまとめて定義
OBJFILES = crt0.rel $(TARGET).rel fm7psg.rel song_test.rel

# --- ルール ---

all: $(TARGET).d77

# 1. パターンルールによる簡略化
%.rel: %.c
	$(CC) $(CFLAGS) $< -o $@

%.rel: %.s
	$(AS) -c -v -o $@ $<
#	$(AS) -l -o $@ $<

# 2. ホストPC（gcc）用ビルドのルール
%.exe: %.c
	gcc $< -o $@

# 3. ipl.bin の生成ルール
ipl.bin: ipl.s
	$(AS) -c -o ipl.rel $<
	$(LD)  --image-base=0 -Ttext=0x100 -o ipl.o ipl.rel
	$(OBJCOPY) -I elf -O binary ipl.o $@

# 4. メインターゲット
$(TARGET).d77: $(OBJFILES) ipl.bin create.exe
	$(LD) -T link.ld  -L $(LIBPATH) -lclang_rt.builtins -o $(TARGET).o $(OBJFILES) -Map=output.map
	$(OBJCOPY) -I elf -O binary $(TARGET).o $(TARGET).bin
	./create.exe $(TARGET).d77 ipl.bin 1 $(TARGET).bin 2

# 依存関係
$(TARGET).rel: $(TARGET).c
# common.h inkey.h ds1_grp.h font.h
crt0.rel: crt0.s
fm7psg.rel : fm7psg.s
song_test.rel : song_test.c

clean:
	rm -f *.rel *.bin *.d77 *.map *.s19 *.exe
