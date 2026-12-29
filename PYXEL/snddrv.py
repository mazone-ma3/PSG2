import math
import os
import re
import sys
import pyxel

# =========================================================
# バイトコード定数（仕様書準拠）
# =========================================================
NOTE_MIN, NOTE_MAX = 0x00, 0x5F
NOTEL_MIN, NOTEL_MAX = 0x60, 0xBF
COM_REST = 0xC0
COM_KEYOFF = 0xC1
COM_DRUM = 0xC2      # 予約
COM_LEN = 0xC3
COM_INST = 0xC4
COM_VOL = 0xC5
COM_MOD = 0xC6       # 予約
COM_FADE = 0xC7
COM_RAW = 0xC8
COM_JUMP = 0xFE
COM_END = 0xFF

NOTE_NAMES = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
PYXEL_NOTE_NAMES = ["c", "c#", "d", "d#", "e", "f", "f#", "g", "g#", "a", "a#", "b"]

TOKEN_PATTERN = re.compile(
    r"0[xX][0-9a-fA-F]+|0[bB][01]+|0[oO][0-7]+|\d+"
)


# =========================================================
# C配列 / バイナリ ローダ
# =========================================================
def parse_c_token(tok: str) -> int:
    low = tok.lower()
    if low.startswith("0x"):
        val = int(low, 16)
    elif low.startswith("0b"):
        val = int(low, 2)
    elif low.startswith("0o"):
        val = int(low, 8)
    elif len(low) > 1 and low.startswith("0") and low.isdigit():
        # C言語の伝統的な先頭0の8進表記（例: 010 -> 8）
        val = int(low, 8)
    else:
        val = int(low, 10)
    return val & 0xFF


def load_c_array_bytes(c_text: str) -> bytes:
    """C言語の配列定義テキストからバイト列を抽出"""
    text = re.sub(r"/\*.*?\*/", " ", c_text, flags=re.DOTALL)
    text = re.sub(r"//[^\r\n]*", " ", text)

    braces = re.findall(r"\{([^{}]*)\}", text, flags=re.DOTALL)
    target = "\n".join(braces) if braces else text

    tokens = TOKEN_PATTERN.findall(target)
    if not tokens:
        raise ValueError("C配列から有効なバイト数値が見つかりませんでした")

    data = bytes(parse_c_token(t) for t in tokens)
    if len(data) < 7:
        raise ValueError(f"ヘッダ不足です（{len(data)}B / 最低7B必要）")
    return data


def load_song_file(path: str) -> bytes:
    """拡張子に応じてC配列または生バイナリを読み込む"""
    ext = os.path.splitext(path)[1].lower()
    if ext in (".c", ".h", ".inc", ".txt"):
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return load_c_array_bytes(f.read())

    with open(path, "rb") as f:
        raw = f.read()

    try:
        as_text = raw.decode("utf-8")
        if "{" in as_text and ("0x" in as_text or "," in as_text):
            return load_c_array_bytes(as_text)
    except UnicodeDecodeError:
        pass

    if len(raw) < 7:
        raise ValueError("バイナリサイズが7バイト未満です")
    return raw


# =========================================================
# 音高・Pyxel音階変換
# =========================================================
def note_id_to_freq(note_id: int, note_offset: int = 0) -> float:
    """表示のオクターブ基準（C3 = note 24 ≒ 130.81Hz）に合わせて周波数を算出"""
    n = max(0, min(127, note_id + note_offset))
    # n=24 -> C3 (MIDI 48 -> 130.81Hz) に合わせる場合: midi = n + 24? いえ、1オクターブ下げるなら n そのままか +0
    # 現行 `midi = n + 12` から1オクターブ下げるなら `midi = n`（または `n + 12 - 12`）
    midi = n
    return 440.0 * (2.0 ** ((midi - 69) / 12.0))



def note_id_to_name(note_id: int, note_offset: int = 0) -> str:
    n = max(0, min(127, note_id + note_offset))
    name = NOTE_NAMES[n % 12]
    octave = (n // 12) + 1
    return f"{name}{octave}"


def freq_to_pyxel_note_str(freq: float) -> str:
    """周波数(Hz)を Pyxel のノート文字列へ変換"""
    if freq <= 0:
        return "c2"
    midi = int(round(69.0 + 12.0 * math.log2(freq / 440.0)))
    name = PYXEL_NOTE_NAMES[midi % 12]
    octave = max(0, min(4, (midi // 12) - 1))
    return f"{name}{octave}"


# =========================================================
# 60Hz バイトコード プレイヤー
# =========================================================
class PSGPlayer:
    def __init__(self, song_bytes: bytes, note_offset: int = 0):
        self.note_offset = note_offset
        self.set_song(song_bytes, note_offset)

    def set_song(self, song_bytes: bytes, note_offset: int | None = None):
        self.data = song_bytes
        if note_offset is not None:
            self.note_offset = note_offset
        self.reset()

    def reset(self):
        self.track_count = min(3, self.data[0]) if len(self.data) >= 7 else 3
        ptrs = []
        for ch in range(3):
            lo = self.data[1 + ch * 2]
            hi = self.data[2 + ch * 2]
            ptrs.append((hi << 8) | lo)

        self.ch_ptr = ptrs
        self.ch_active = [1 if ch < self.track_count else 0 for ch in range(3)]
        self.ch_wait = [0, 0, 0]
        self.ch_len = [6, 6, 6]
        self.ch_inst = [0, 0, 0]
        self.ch_vol = [14, 14, 14]

        self.ch_note = [-1, -1, -1]
        self.ch_gate = [False, False, False]
        self.ch_freq = [0.0, 0.0, 0.0]
        self.psg_mixer = 0x3F & ~0x07

        self.fade_mode = 0  # 0=なし, 1=フェード中, 2=完了
        self.fade_speed = 1
        self.fade_timer = 0
        self.fade_att = 0
        self.fade_max = 15

        self.playing = True
        self.frame_count = 0

    def stop_force(self):
        self.playing = False
        for ch in range(3):
            self.ch_active[ch] = 0
            self.ch_gate[ch] = False

    def start_fade(self, speed: int, max_att: int):
        self.fade_mode = 1
        self.fade_speed = max(1, speed)
        self.fade_timer = 0
        self.fade_max = max(0, min(15, max_att))

    def effective_vol(self, ch: int) -> int:
        if self.fade_mode == 2:
            return 0
        v = self.ch_vol[ch] - self.fade_att
        return max(0, min(15, v))

    def update_fade(self):
        if self.fade_mode != 1:
            return
        self.fade_timer += 1
        if self.fade_timer >= self.fade_speed:
            self.fade_timer = 0
            self.fade_att += 1
            if self.fade_att >= self.fade_max:
                self.fade_att = self.fade_max
                self.fade_mode = 2
                for ch in range(3):
                    self.ch_gate[ch] = False

    def step_frame(self):
        if not self.playing:
            return

        self.frame_count += 1
        self.update_fade()

        for ch in range(3):
            if not self.ch_active[ch]:
                self.ch_gate[ch] = False
                continue

            if self.ch_wait[ch] > 0:
                self.ch_wait[ch] -= 1
                continue

            while self.ch_active[ch]:
                pc = self.ch_ptr[ch]
                if pc >= len(self.data):
                    self.ch_active[ch] = 0
                    self.ch_gate[ch] = False
                    break

                op = self.data[pc]
                pc += 1

                if NOTE_MIN <= op <= NOTE_MAX:
                    self.ch_ptr[ch] = pc
                    self.ch_note[ch] = op
                    self.ch_freq[ch] = note_id_to_freq(op, self.note_offset)
                    self.ch_gate[ch] = True
                    self.ch_wait[ch] = max(0, self.ch_len[ch] - 1)
                    break

                elif NOTEL_MIN <= op <= NOTEL_MAX:
                    frames = self.data[pc] if pc < len(self.data) else 1
                    pc += 1
                    self.ch_ptr[ch] = pc
                    note_id = op - NOTEL_MIN
                    self.ch_note[ch] = note_id
                    self.ch_freq[ch] = note_id_to_freq(note_id, self.note_offset)
                    self.ch_gate[ch] = True
                    self.ch_wait[ch] = max(0, frames - 1)
                    break

                elif op == COM_REST:
                    frames = self.data[pc] if pc < len(self.data) else 1
                    pc += 1
                    self.ch_ptr[ch] = pc
                    self.ch_gate[ch] = False
                    self.ch_wait[ch] = max(0, frames - 1)
                    break

                elif op == COM_KEYOFF:
                    self.ch_ptr[ch] = pc
                    self.ch_gate[ch] = False

                elif op == COM_LEN:
                    val = self.data[pc] if pc < len(self.data) else 6
                    pc += 1
                    self.ch_ptr[ch] = pc
                    self.ch_len[ch] = max(1, val)

                elif op == COM_INST:
                    val = self.data[pc] if pc < len(self.data) else 0
                    pc += 1
                    self.ch_ptr[ch] = pc
                    self.ch_inst[ch] = val

                elif op == COM_VOL:
                    val = self.data[pc] if pc < len(self.data) else 14
                    pc += 1
                    self.ch_ptr[ch] = pc
                    self.ch_vol[ch] = max(0, min(15, val))

                elif op == COM_FADE:
                    spd = self.data[pc] if pc < len(self.data) else 1
                    max_att = self.data[pc + 1] if pc + 1 < len(self.data) else 15
                    pc += 2
                    self.ch_ptr[ch] = pc
                    self.start_fade(spd, max_att)

                elif op == COM_RAW:
                    chip = self.data[pc] if pc < len(self.data) else 0
                    reg = self.data[pc + 1] if pc + 1 < len(self.data) else 0
                    val = self.data[pc + 2] if pc + 2 < len(self.data) else 0
                    pc += 3
                    self.ch_ptr[ch] = pc
                    if chip == 0 and reg == 7:
                        self.psg_mixer = val

                elif op == COM_JUMP:
                    lo = self.data[pc] if pc < len(self.data) else 0
                    hi = self.data[pc + 1] if pc + 1 < len(self.data) else 0
                    self.ch_ptr[ch] = (hi << 8) | lo

                elif op == COM_END:
                    self.ch_ptr[ch] = pc
                    self.ch_active[ch] = 0
                    self.ch_gate[ch] = False
                    break

                else:
                    # 0xC2, 0xC6 などの未実装/予約バイトは安全に1B進める
                    self.ch_ptr[ch] = pc


# =========================================================
# デモ用C配列データ
# =========================================================
def build_demo_song() -> bytes:
    sample_c = """
    const uint8_t song_demo[] = {
        0x03,
        0x07, 0x00, /* ch0 */
        0x15, 0x00, /* ch1 */
        0x23, 0x00, /* ch2 */

        /* ch0 */
        0xC3, 0x08, 0xC5, 0x0D,
        0x24, 0x28, 0x2B, 0x30,
        0x90, 0x10,
        0xC0, 0x08,
        0xFE, 0x07, 0x00,

        /* ch1 */
        0xC3, 0x04, 0xC5, 0x0A,
        0x30, 0x33, 0x37, 0x3C,
        0x37, 0x33, 0x30, 0xC1,
        0xFE, 0x15, 0x00,

        /* ch2 */
        0xC3, 0x10, 0xC5, 0x0C,
        0x18, 0x18, 0x1F, 0x18,
        0xFE, 0x23, 0x00
    };
    """
    return load_c_array_bytes(sample_c)


# =========================================================
# Pyxel アプリケーション
# =========================================================

BLACK_KEY_SEMITONES = {1, 3, 6, 8, 10}
CH_KEY_COLORS = [10, 11, 12]  # CH0:黄, CH1:水色, CH2:薄紫/緑系（Pyxelパレット）


def midi_note_from_player(note_id: int, note_offset: int) -> int:
    """仕様書 note_id + NOTE_OFFSET を MIDI番号相当へ変換"""
    return max(0, min(127, note_id + note_offset + 12))


class App:
    def __init__(self, initial_path: str | None = None):
        pyxel.init(320, 240, title="Z80 3ch PSG Player", fps=60)
        self.source_label = "DEMO C-ARRAY"
        self.status_msg = "READY"
        self._last_sound_state = [None, None, None]

        song_bytes = build_demo_song()
        if initial_path:
            try:
                song_bytes = load_song_file(initial_path)
                self.source_label = os.path.basename(initial_path)
                self.status_msg = f"LOADED: {len(song_bytes)}B"
            except Exception as exc:
                self.status_msg = f"ERR: {str(exc)[:30]}"

        self.player = PSGPlayer(song_bytes, note_offset=0)
        for ch in range(3):
            pyxel.sounds[ch].set_volumes("0")
            pyxel.sounds[ch].set_tones("s")
            pyxel.sounds[ch].set_notes("c2")

        pyxel.run(self.update, self.draw)

    def _active_midi_by_ch(self) -> dict[int, list[int]]:
        """現在発音中のMIDIノート番号をチャンネルごとに返す"""
        p = self.player
        active_map: dict[int, list[int]] = {0: [], 1: [], 2: []}
        if not p.playing:
            return active_map
        for ch in range(3):
            if p.ch_active[ch] and p.ch_gate[ch] and p.effective_vol(ch) > 0 and p.ch_note[ch] >= 0:
                active_map[ch].append(midi_note_from_player(p.ch_note[ch], p.note_offset))
        return active_map

    def draw_keyboard(self, x: int = 8, y: int = 176, w: int = 304, h: int = 56,
                      start_midi: int = 36, octaves: int = 3):
        """画面最下部にピアノ鍵盤を描画（start_midi=36 -> C2 から 3オクターブ=36鍵）"""
        total_semitones = octaves * 12
        white_midis = [m for m in range(start_midi, start_midi + total_semitones) if (m % 12) not in BLACK_KEY_SEMITONES]
        white_count = len(white_midis)
        white_w = w / white_count
        black_w = white_w * 0.62
        black_h = int(h * 0.60)

        active_map = self._active_midi_by_ch()

        def pressed_color(midi_val: int) -> int | None:
            for ch in range(3):
                if midi_val in active_map[ch]:
                    return CH_KEY_COLORS[ch]
            return None

        # 白鍵を描画
        white_x_map: dict[int, tuple[int, int]] = {}
        for idx, m in enumerate(white_midis):
            wx0 = int(round(x + idx * white_w))
            wx1 = int(round(x + (idx + 1) * white_w))
            kw = max(2, wx1 - wx0)
            col = pressed_color(m)
            fill = col if col is not None else 7
            pyxel.rect(wx0, y, kw, h, fill)
            pyxel.rectb(wx0, y, kw, h, 0)
            white_x_map[m] = (wx0, kw)
            if m % 12 == 0:  # C音にオクターブラベル
                pyxel.text(wx0 + 2, y + h - 8, f"C{(m // 12) - 0}", 1)

        # 黒鍵を前面に描画
        for m in range(start_midi, start_midi + total_semitones):
            if (m % 12) not in BLACK_KEY_SEMITONES:
                continue
            prev_white = m - 1
            if prev_white not in white_x_map:
                continue
            pw_x, pw_w = white_x_map[prev_white]
            bx = int(round(pw_x + pw_w - black_w / 2))
            bw = max(2, int(round(black_w)))
            col = pressed_color(m)
            fill = col if col is not None else 1
            pyxel.rect(bx, y, bw, black_h, fill)
            pyxel.rectb(bx, y, bw, black_h, 0)


    def prompt_load_c_file(self):
        for ch in range(3):
            pyxel.stop(ch)
        self._last_sound_state = [None, None, None]
        try:
            path = input("\nC配列ファイルパス（空Enterで ./song.c）: ").strip()
        except EOFError:
            path = ""
        if not path:
            path = "song.c"

        try:
            data = load_song_file(path)
            self.player.set_song(data)
            self.source_label = os.path.basename(path)
            self.status_msg = f"LOADED ({len(data)}B): {self.source_label}"
        except Exception as exc:
            self.status_msg = f"ERR: {str(exc)[:30]}"

    def sync_pyxel_audio(self):
        p = self.player
        playing = p.playing

        for ch in range(3):
            active_gate = playing and p.ch_active[ch] and p.ch_gate[ch]
            if not active_gate:
                if self._last_sound_state[ch] is not None:
                    pyxel.stop(ch)
                    self._last_sound_state[ch] = None
                continue

            vol_15 = p.effective_vol(ch)
            p_vol = (vol_15 + 1) >> 1  # 0..15 -> 0..8
            if p_vol > 7:
                p_vol = 7

            if p_vol <= 0:
                if self._last_sound_state[ch] is not None:
                    pyxel.stop(ch)
                    self._last_sound_state[ch] = None
                continue

            inst = p.ch_inst[ch]
            note_key = (p.ch_note[ch], p.note_offset, inst, p_vol)
            prev = self._last_sound_state[ch]

            if prev is not None and prev[0] == note_key:
                continue

            # 状態が変わったときだけ音階文字列を生成して反映
            note_str = freq_to_pyxel_note_str(p.ch_freq[ch])
            tone_str = "t" if inst == 1 else "s"
            vol_str = str(p_vol)

            snd = pyxel.sounds[ch]
            if prev is None or prev[1] != tone_str:
                snd.set_tones(tone_str)
            if prev is None or prev[2] != note_str:
                snd.set_notes(note_str)
            if prev is None or prev[3] != vol_str:
                snd.set_volumes(vol_str)

            # すでに同じチャンネルで再生中なら音色/音階/音量の更新のみにとどめ、
            # ノートが変わったときだけ play() で再トリガする
            if prev is None or prev[0][:2] != note_key[:2]:
                pyxel.play(ch, ch, loop=True)

            self._last_sound_state[ch] = (note_key, tone_str, note_str, vol_str)
    def update(self):
        if pyxel.btnp(pyxel.KEY_SPACE):
            self.player.playing = not self.player.playing
        if pyxel.btnp(pyxel.KEY_R):
            self.player.reset()
            self.player.playing = True
            self._last_sound_state = [None, None, None]
        if pyxel.btnp(pyxel.KEY_S):
            self.player.stop_force()
        if pyxel.btnp(pyxel.KEY_F):
            self.player.start_fade(speed=2, max_att=15)
        if pyxel.btnp(pyxel.KEY_L):
            self.prompt_load_c_file()

        self.player.step_frame()
        self.sync_pyxel_audio()

    def draw(self):
        pyxel.cls(1)
        p = self.player
        pyxel.text(8, 6, f"SRC:{self.source_label[:16]:16s} FRM:{p.frame_count:05d}", 7)
        pyxel.text(8, 15, f"MIX:0x{p.psg_mixer:02X} FADE:{p.fade_mode} ATT:{p.fade_att:2d} | {self.status_msg[:26]}", 10)
        pyxel.text(8, 24, "[L]LoadC [SPC]Pause [R]Rst [S]Stop [F]Fade", 6)

        for ch in range(3):
            y = 38 + ch * 44
            active = p.ch_active[ch]
            gate = p.ch_gate[ch]
            vol = p.effective_vol(ch)
            note_str = note_id_to_name(p.ch_note[ch], p.note_offset) if p.ch_note[ch] >= 0 else "---"

            pyxel.rectb(8, y, 304, 38, 11 if gate else 5)
            pyxel.text(14, y + 5, f"CH{ch} ACT:{active} GATE:{int(gate)} NOTE:{note_str:4s} VOL:{vol:2d}/15", 7)
            pyxel.text(14, y + 15, f"PTR:0x{p.ch_ptr[ch]:04X} WAIT:{p.ch_wait[ch]:2d} LEN:{p.ch_len[ch]:2d} INST:{p.ch_inst[ch]:2d}", 13)
            pyxel.text(14, y + 25, f"FREQ:{p.ch_freq[ch]:6.1f}Hz", 6)

            bar_w = int((vol / 15.0) * 90)
            pyxel.rect(210, y + 14, 90, 8, 2)
            pyxel.rect(210, y + 14, bar_w, 8, 9)

# draw() の最後
        pyxel.text(8, 168, "KEY: CH0=YEL  CH1=CYAN  CH2=LILAC", 6)
        self.draw_keyboard(x=8, y=176, w=304, h=56, start_midi=36, octaves=3)

if __name__ == "__main__":
    arg_file = sys.argv[1] if len(sys.argv) > 1 else None
    App(arg_file)