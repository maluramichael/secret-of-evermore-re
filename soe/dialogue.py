"""Story dialogue (compressed text) -> JSON/TXT.

Secret of Evermore keeps its story text behind a pointer table and a
decompressor. The US and the Europe ROM use DIFFERENT codecs. Both are ported
here; see ``docs/text.md`` for the full description with the routine addresses.

===============================================================================
1. EUROPE (primary target, verified against the game's own code)
===============================================================================
Found by reading the code, not by searching for data: the US routine that turns
a text id into a string pointer (``$8CCCF5``: ``LDA #$0091 / STA $28 /
LDY #$D000 / LDA [$26],Y / AND #$7FFF ...``) has a byte-identical Europe twin at
``$8CD0B8`` (and ``$8CD0F6``) with only the operands changed:
``LDA #$0092 / LDY #$8000``. Its decompressor (``$8CD147``) is a different
algorithm from the US one.

Pointer table: ``$92:8000`` (file ``0x128000``), 3080 entries of 3 bytes; it
ends where the follower table starts (``(0x12A418 - 0x128000) / 3 = 3080``).
Event scripts give the text id as a byte offset into this table (``id =
word / 3``). For an entry ``[b0 b1 b2]``:

    addr  = b0 | (b1 & 0x7F) << 8                 (16-bit, bit 15 dropped)
    bank  = 0xC0 + ((b2 << 1 | b1 >> 7) & 0xFF)
    compressed = b2 & 0x80
    file offset = (bank & 0x3F) << 16 | addr

Uncompressed entries are read in place up to ``0x00``. Compressed entries are
expanded into WRAM (``$7F:D81E`` for ``$8CD0B8``, a ring of ``0x50``-byte slots
at ``$7F:DC1E`` for ``$8CD0F6``).

Decompressor ``$8CD147``: an order-1 context model with 4-bit codes.
``follow = $92:A418`` (file ``0x12A418``) holds 14 bytes per previous output
byte ``prev`` (256 x 14 = 3584 bytes). ``prev`` starts at 0. The input is read
as nibbles, LOW nibble of each byte first, then the HIGH nibble:

    nibble 1..13  emit follow[14*prev + nibble]
    nibble 14     emit follow[14*prev + 0]                 (once)
    nibble 15     emit follow[14*prev + 0], then again with the new prev
    nibble 0      literal byte:
                  - if it was a HIGH nibble: the next whole input byte
                  - if it was a LOW nibble: (high nibble of this byte) |
                    (low nibble of the next byte) << 4; decoding then goes on
                    with the high nibble of that next byte
    every emitted byte becomes the new prev

Decoding stops after emitting ``0x00`` from the follower table or from a
byte-aligned literal. A split (low-nibble) literal is written without the zero
check, so the WRAM buffer can contain ``0x00`` followed by more bytes; the text
renderer stops at the first ``0x00`` anyway. ``EuropeText.raw`` returns exactly
the bytes the game writes, including that terminator.

Stage B, the expanded bytes (text renderer ``$8CA198`` -> ``$8CA761``):

    0x00        end                    0x09  tab (stops from $7E:2000)
    0x0A        line break             0x20  space (width from the window)
    0x21-0x7F   glyph (code - 0x20)    0xC0-0xF3  glyph (code - 0x59), accents
    0x80 nn tt  pause: ((tt << 8 | nn) >> 1) & 0x3FFF frames ($8CA5D1), a button ends it
                early; tt is 0x80 in most texts, 0x81 or 0x82 for longer pauses (73 texts)
    0x81 / 0x82 boy / dog name ($7E:2210 / $7E:2234)
    0x83 / 0x84 literal "player 3" / "player 4"
    0x85        wait for a button, then go on in the same box ($8CA605)
    0x86        wait for a button, then clear the box ($8CA66A)
    0x87        clear the box without waiting ($8CA6B5)
    0x8A / 0x8B choice option marker   0x8E / 0x8F  shadow on / off
    0x90 / 0x91 bold on / off          0x92 / 0x93 / 0x94  center / left / right
    0x96 / 0x97 slow / fast typing     0x98 / 0x99  inverted on / off
    0xA1-0xA8   insert value n from the table at $7E:2535
    0x88 / 0x89 / 0x95  restart the word measurement without advancing (would hang; unused)

``CONTROL_TOKENS`` gives the readable form used in dialogue.json/txt. The names
are ours, taken from what the handler does; the r-bin/everscript compiler (MIT,
github.com/r-bin/everscript, US ROM) uses the same byte values for BOY, DOG,
P3, P4, LF, END, PAUSE (80 xx 80), PAGE (0x87), CHOICE (0x8B), CHOICE_RIGHT (0x8A),
BOLD/UNBOLD, CENTER/LEFT/RIGHT, SLOW (0x96), UNSLOW (0x97), INVERTED (0x98).

===============================================================================
2. USA (kept for comparison)
===============================================================================
Source: SecretOfEverhack (github.com/Gemini-Loboto3/SecretOfEverhack),
``source/common/Encoding.cpp`` and ``hack/dec.s`` (the original decompressor
``Message_parse``), cross-checked in the US ROM at ``$8CCD84``.

Pointer table ``$91:D000`` (file ``0x11D000``), 3002 entries, same 3-byte
pointer format. Tokens: ``$00-$3F`` character via ``tbl_eng`` (0 ends),
``$40-$7F`` literal copy of ``code & 0x3F`` bytes, ``$80-$BF`` digram
``dte[code-0x80]``, ``$C0 xx`` word ``dic1[xx]``, ``$C1-$FF`` word
``dic2[code-0xC1]`` (pointer slot 0 of dic2 is skipped). Table offsets in
``US_OFFSETS``. None of these tables exists in the Europe ROM (no 8-byte run of
any of them matches), which is why every earlier attempt to find "the Europe
tables" failed: the Europe text was recompressed with the nibble codec above.

The US and Europe text ids do NOT line up (Europe has 3080 entries and a
different order), so a Europe script must never be resolved against the US
table.
"""
from __future__ import annotations
import json
import struct
from pathlib import Path

from .rom import Rom

# =============================================================================
# Europe
# =============================================================================
EU_PTR_TABLE = 0x128000        # $92:8000, read by $8CD0B8 / $8CD0F6
EU_PTR_COUNT = 3080            # ends at the follower table
EU_FOLLOW = 0x12A418           # $92:A418, read by $8CD147 (14 bytes per prev byte)
EU_FOLLOW_STRIDE = 14
EU_LIMIT = 0x50 * 64           # guard against broken pointers, far above the longest text

# Glyphs that are not plain ASCII (font 0 at $C4:0000, see soe/fonts.py).
GLYPH_TEXT = {
    0x5E: "→", 0x5F: "…", 0x60: "‘", 0x7B: "“", 0x7D: "”", 0x7E: "{OK}", 0x7F: "←",
}
_ACCENTS = "¡¿ªº«»ß☺ÀÁÂÄÈÉÊËÌÍÎÏÇçÑñÒÓÔÖÙÚÛÜàáâäèéêëìíîïòóôöùúûü"   # 0xC0..0xF3
for _i, _ch in enumerate(_ACCENTS):
    GLYPH_TEXT[0xC0 + _i] = _ch

# Control bytes (stage B), readable form. Names describe the handler in $8CA198/$8CA761.
CONTROL_TOKENS = {
    0x00: "{END}", 0x09: "{TAB}", 0x0A: "{BR}",
    0x81: "{NAME:Boy}", 0x82: "{NAME:Dog}", 0x83: "{NAME:Player3}", 0x84: "{NAME:Player4}",
    0x85: "{WAIT}", 0x86: "{PAGE}", 0x87: "{CLEAR}",
    0x8A: "{CHOICE2}", 0x8B: "{CHOICE}",
    0x8E: "{SHADOW}", 0x8F: "{NOSHADOW}", 0x90: "{BOLD}", 0x91: "{UNBOLD}",
    0x92: "{CENTER}", 0x93: "{LEFT}", 0x94: "{RIGHT}",
    0x96: "{SLOW}", 0x97: "{FAST}", 0x98: "{INVERT}", 0x99: "{UNINVERT}",
}
for _n in range(1, 9):
    CONTROL_TOKENS[0xA0 + _n] = f"{{VALUE:{_n}}}"


def eu_pointer(data: bytes, index: int) -> tuple[int, bool]:
    """Text id -> (file offset, compressed?), as $8CD0B8 computes it."""
    o = EU_PTR_TABLE + 3 * index
    b0, b1, b2 = data[o], data[o + 1], data[o + 2]
    addr = (b0 | b1 << 8) & 0x7FFF
    bank = (0xC0 + ((b2 << 1 | b1 >> 7) & 0xFF)) & 0xFF
    return (bank & 0x3F) << 16 | addr, bool(b2 & 0x80)


def eu_expand(data: bytes, start: int) -> bytes:
    """Decompressor $8CD147: nibble stream at file offset `start` -> bytes incl. the final 0x00."""
    out = bytearray()
    prev = 0
    o = start
    cur = data[o]
    high = False                  # False: the nibble just taken was the low one
    nib = cur & 0x0F
    while len(out) < EU_LIMIT:
        if nib == 0:
            if high:              # byte-aligned literal, checked for 0
                o += 1
                ch = data[o]
                out.append(ch)
                if ch == 0:
                    break
                prev = ch
            else:                 # split literal, not checked for 0
                ch = ((data[o] | data[o + 1] << 8) >> 4) & 0xFF
                out.append(ch)
                prev = ch
                o += 1
                cur = data[o]
        elif nib < 14:
            ch = data[EU_FOLLOW + EU_FOLLOW_STRIDE * prev + nib]
            out.append(ch)
            if ch == 0:
                break
            prev = ch
        else:
            stop = False
            for _ in range(nib - 13):
                ch = data[EU_FOLLOW + EU_FOLLOW_STRIDE * prev]
                out.append(ch)
                if ch == 0:
                    stop = True
                    break
                prev = ch
            if stop:
                break
        if not high:
            high = True
            nib = cur >> 4
        else:
            o += 1
            cur = data[o]
            high = False
            nib = cur & 0x0F
    return bytes(out)


class EuropeText:
    """Europe story text: raw bytes as the game builds them, and a readable form."""

    def __init__(self, data: bytes):
        self.data = data

    def raw(self, index: int) -> bytes:
        """Bytes the renderer reads for text id `index`, up to and including the first 0x00
        (compressed: everything the decompressor writes, which can go past a split-literal 0x00)."""
        off, compressed = eu_pointer(self.data, index)
        if compressed:
            return eu_expand(self.data, off)
        end = self.data.index(0, off)
        return self.data[off:end + 1]

    @staticmethod
    def tokens(raw: bytes) -> list[tuple[str, int | str]]:
        """Stage B: structured tokens. ("text", str) for printable runs, ("ctrl", byte),
        ("pause", (nn, tt)), ("byte", b) for bytes without a known meaning. Stops at the first 0x00."""
        toks: list[tuple[str, int | str]] = []
        run: list[str] = []

        def flush():
            if run:
                toks.append(("text", "".join(run)))
                run.clear()

        i = 0
        n = len(raw)
        while i < n:
            b = raw[i]
            i += 1
            if b == 0x20 or 0x21 <= b <= 0x7F or 0xC0 <= b <= 0xF3:
                run.append(GLYPH_TEXT.get(b, chr(b)))
                continue
            flush()
            if b == 0x80:          # 0x80 nn tt: the layout pass copies exactly three bytes
                toks.append(("pause", (raw[i] if i < n else 0, raw[i + 1] if i + 1 < n else 0)))
                i += 2
            elif b in CONTROL_TOKENS:
                toks.append(("ctrl", b))
                if b == 0x00:
                    break
            else:
                toks.append(("byte", b))
        flush()
        return toks

    @staticmethod
    def readable(raw: bytes) -> str:
        parts = []
        for kind, v in EuropeText.tokens(raw):
            if kind == "text":
                parts.append(v)
            elif kind == "pause":
                nn, tt = v
                parts.append(f"{{PAUSE:{nn:02X}}}" if tt == 0x80 else f"{{PAUSE:{nn:02X}:{tt:02X}}}")
            elif kind == "ctrl":
                parts.append(CONTROL_TOKENS[v])
            else:
                parts.append(f"{{${v:02X}}}")
        return "".join(parts)

    @staticmethod
    def pause_frames(nn: int, tt: int) -> int:
        """Frames of a 0x80 nn tt pause ($8CA5D1)."""
        return ((tt << 8 | nn) >> 1) & 0x3FFF

    def text(self, index: int) -> str:
        return self.readable(self.raw(index))


# =============================================================================
# USA (token codec, Encoding.cpp port)
# =============================================================================
US_OFFSETS = {
    "ptr_table": 0x11D000,
    "ptr_count": 3002,
    "dte":       0x11F32E,
    "tbl_eng":   0x11F3AE,
    "dic2_ptr":  0x11F3EC,
    "dic2_data": 0x11F66C,
    "dic1_ptr":  0x11F46C,
    "dic1_data": 0x11F7D5,
}

# Readable names of the US stage B control bytes (Encoding.cpp::DecodeString).
US_CONTROL_TOKENS = {
    0x81: "{NAME:Boy}", 0x82: "{NAME:Dog}", 0x83: "{Player3}", 0x84: "{Player4}",
    0x8B: "{CHOICE}", 0xA1: "{COUNT}", 0xA2: "{ITEM}",
}

# Known SoE lines for a hard check of a full decode.
KNOWN_LINES = ("gain item", "Nothing", "Chocobo", "Podunk", "exchange", "Jewel")


class Codec:
    """US codec: the six tables, expand (stage A) and decode (stage B)."""

    def __init__(self, data: bytes, off: dict):
        self.data = data
        self.off = off
        self._build()

    def _u16(self, o: int) -> int:
        return struct.unpack_from("<H", self.data, o)[0]

    def _cstr(self, o: int) -> bytes:
        e = self.data.index(0, o)
        return self.data[o:e]

    def _build(self):
        d = self.off["dte"]
        self.dte = [(self.data[d + i * 2], self.data[d + i * 2 + 1]) for i in range(64)]
        t = self.off["tbl_eng"]
        self.tbl_eng = [self.data[t + i] for i in range(64)]
        p2, b2 = self.off["dic2_ptr"], self.off["dic2_data"]
        self.dic2 = [self._cstr(b2 + self._u16(p2 + i * 2)) for i in range(1, 64)]
        p1, b1 = self.off["dic1_ptr"], self.off["dic1_data"]
        self.dic1 = [self._cstr(b1 + self._u16(p1 + i * 2)) for i in range(256)]

    def expand(self, start: int, limit: int = 8192) -> bytes:
        data = self.data
        out = bytearray()
        i = start
        n = len(data)
        while i < n and len(out) < limit:
            c = data[i]
            i += 1
            if c < 0x40:
                ch = self.tbl_eng[c]
                out.append(ch)
                if ch == 0:
                    break
            elif c < 0x80:
                size = c & 0x3F
                out += data[i:i + size]
                i += size
            elif c < 0xC0:
                a, b = self.dte[c - 0x80]
                out.append(a)
                out.append(b)
            elif c == 0xC0:
                out += self.dic1[data[i]]
                i += 1
            else:
                out += self.dic2[c - 0xC1]
        return bytes(out)

    def decode(self, start: int) -> str:
        stream = self.expand(start)
        s = []
        i = 0
        n = len(stream)
        while i < n:
            b = stream[i]
            i += 1
            if b < 0x80:
                if b == 0x00:
                    s.append("{END}")
                    break
                elif b == 0x0A:
                    s.append("{BR}")
                elif b == 0x0B:
                    s.append("{VTAB}")
                elif b == 0x5F:
                    s.append("...")
                else:
                    s.append(chr(b))
            elif b == 0x80:
                raw = []
                while i < n and stream[i] not in (0x80, 0x81, 0x82):
                    raw.append(f"{stream[i]:02X}")
                    i += 1
                if i < n:
                    raw.append(f"{stream[i]:02X}")
                    i += 1
                s.append("{S:" + " ".join(raw) + "}")
            else:
                s.append(US_CONTROL_TOKENS.get(b, f"{{${b:02X}}}"))
        return "".join(s)


def _us_pointer(data: bytes, o: int) -> tuple[int, bool]:
    b0, b1, b2 = data[o], data[o + 1], data[o + 2]
    lo = (b0 | (b1 << 8)) & 0x7FFF
    hi = ((b1 | (b2 << 8)) & 0x7F80) << 9
    return lo | hi, bool(b2 & 0x80)


# =============================================================================
# Public API
# =============================================================================
def all_dialogues(rom: Rom) -> dict[int, str]:
    """All story strings of the ROM's own pointer table, key = text id."""
    if rom.region == "usa":
        codec = Codec(rom.data, US_OFFSETS)
        result = {}
        for i in range(US_OFFSETS["ptr_count"]):
            p, _ = _us_pointer(rom.data, US_OFFSETS["ptr_table"] + i * 3)
            if 0 <= p < len(rom.data):
                result[i] = codec.decode(p)
        return result
    eu = EuropeText(rom.data)
    return {i: eu.text(i) for i in range(EU_PTR_COUNT)}


def decode_string(rom: Rom, index: int) -> str:
    """One story string by text id (Europe) or by file offset (USA, kept for old callers)."""
    if rom.region == "usa":
        return Codec(rom.data, US_OFFSETS).decode(index)
    return EuropeText(rom.data).text(index)


def extract(rom: Rom, out: Path) -> dict:
    """Story dialogue -> <out>/dialogue.{json,txt}, decoded from the ROM itself.

    dialogue.json maps text id -> readable string (control bytes as {TOKENS}). A hard
    check (known lines must appear) guards against a wrong table.
    """
    out.mkdir(parents=True, exist_ok=True)
    dialogues = all_dialogues(rom)
    joined = "\n".join(dialogues.values())
    missing = [k for k in KNOWN_LINES if k not in joined]
    if missing:
        raise AssertionError(f"dialogue check failed, missing {missing}")
    (out / "dialogue.json").write_text(
        json.dumps({str(k): v for k, v in sorted(dialogues.items())}, indent=2, ensure_ascii=False),
        encoding="utf-8")
    (out / "dialogue.txt").write_text(
        "\n".join(f"{k}\t{v}" for k, v in sorted(dialogues.items())), encoding="utf-8")
    return {"dialogues": len(dialogues), "region": rom.region}


if __name__ == "__main__":
    # Self-check of the Europe nibble codec on a synthetic table (no ROM needed).
    data = bytearray(EU_FOLLOW + 256 * EU_FOLLOW_STRIDE + 0x100)
    f = EU_FOLLOW
    data[f + 0 * 14 + 1] = ord("H")         # prev 0, nibble 1 -> 'H'
    data[f + ord("H") * 14 + 0] = ord("e")  # prev 'H', slot 0 -> 'e'
    data[f + ord("e") * 14 + 0] = ord("l")
    data[f + ord("l") * 14 + 0] = ord("l")
    data[f + ord("l") * 14 + 2] = 0         # prev 'l', nibble 2 -> end
    data[f + ord("o") * 14 + 3] = ord("!")
    # Nibbles: 1 ('H'), 14 ('e'), 15 ('l','l'), 0 split literal 'o' = 0x6F, 3 ('!'), ...
    # byte0 = lo 1, hi 14 -> 0xE1; byte1 = lo 15, hi 0 -> 0x0F; split literal takes hi of
    # byte1 (0) ... so use an aligned literal instead: hi nibble 0 -> next byte is the literal.
    msg = 0x10
    data[msg:msg + 5] = bytes([0xE1, 0x0F, 0x6F, 0x03, 0x00])
    # byte2 0x6F is the aligned literal 'o'; byte3: lo 3 -> '!', hi 0 -> aligned literal byte4 = 0
    got = eu_expand(bytes(data), msg)
    assert got == b"Hello!\x00", got
    print("dialogue.py self-check OK:", got)
