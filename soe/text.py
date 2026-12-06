"""Text -> JSON/TXT.

Europe layout (verified): item/weapon/armor/alchemy/monster names, all
descriptions and menu/UI text are stored as **plain null-terminated ASCII** in
one block (0x50700-0x52260). No dictionary needed. Map names are in a separate
table at 0x2D8000.

Pointer tables into that block, found at the code that reads them (16-bit pointers,
bank $C5, see docs/text.md):

    alchemy_names         $C5:036F  35  LDA $C5036F,X at $8DBC81 -> $8CA198
    alchemy_descriptions  $C5:03B7  35  LDA $C503B7,X at $8DB84B -> $8CA198
    alchemy_by_formula    $C5:062B  45  LDA $C5062B,X at $8CD511 (with $C5:05FD)

Weapon and armor records hold their name pointer at +2 (weapons, 36-byte records)
and +4 (armor, 10-byte records); found from the record layout, the reading code is
not traced yet.

The story dialogue is in soe/dialogue.py.
"""
from __future__ import annotations
import json
from pathlib import Path

from .rom import Rom

_MIN_LEN = 2                       # 1-character "strings" are mostly random
_PRINTABLE = set(range(0x20, 0x7F))


def _ascii_strings(block: bytes, base: int) -> dict[int, str]:
    """All null-terminated printable ASCII strings in the block, key = file offset."""
    result = {}
    i = 0
    n = len(block)
    while i < n:
        if block[i] in _PRINTABLE:
            j = i
            while j < n and block[j] in _PRINTABLE:
                j += 1
            if j < n and block[j] == 0 and (j - i) >= _MIN_LEN:
                result[base + i] = block[i:j].decode("ascii")
            i = j + 1
        else:
            i += 1
    return result


def _map_names(rom: Rom) -> list[str]:
    """Records [flag 'M'/'m'][0x2E][name\\0], until the table ends."""
    start, _ = rom.span("map_names")
    names = []
    pos = start
    data = rom.data
    while pos + 2 < len(data) and data[pos] in (0x4D, 0x6D) and data[pos + 1] == 0x2E:
        j = pos + 2
        while j < len(data) and data[j] != 0:
            j += 1
        name = data[pos + 2:j].decode("ascii", "replace")
        if not name:
            break
        names.append(name)
        pos = j + 1
    return names


NAME_TABLES = {
    # key: (file offset of the pointer table, entries)
    "alchemy_names": (0x5036F, 35),
    "alchemy_descriptions": (0x503B7, 35),
    "alchemy_by_formula": (0x5062B, 45),
}


def _cstr(data: bytes, off: int) -> str:
    return data[off:data.index(0, off)].decode("latin-1")


def name_table(data: bytes, key: str) -> list[str]:
    """Strings of one pointer table (16-bit pointers into bank $C5)."""
    base, count = NAME_TABLES[key]
    return [_cstr(data, 0x50000 + (data[base + 2 * i] | data[base + 2 * i + 1] << 8)) for i in range(count)]


def record_names(rom: Rom, key: str, field: int) -> list[str]:
    """Names from data records: pointer table rom.span(key) (2-byte pointers into bank $C4),
    16-bit name pointer at +field into bank $C5."""
    a, b = rom.span(key)
    out = []
    for o in range(a, b + 1, 2):
        rec = 0x40000 + rom.u16(o)
        out.append(_cstr(rom.data, 0x50000 + rom.u16(rec + field)))
    return out


def extract(rom: Rom, out: Path) -> dict:
    out.mkdir(parents=True, exist_ok=True)
    start, end = rom.span("text_plain")
    strings = _ascii_strings(rom.read(start, end - start), start)
    (out / "strings.json").write_text(
        json.dumps({f"0x{k:X}": v for k, v in sorted(strings.items())},
                   indent=2, ensure_ascii=False))
    (out / "strings.txt").write_text(
        "\n".join(f"0x{k:X}\t{v}" for k, v in sorted(strings.items())))

    names = _map_names(rom)
    maps_dir = out.parent / "maps"
    maps_dir.mkdir(parents=True, exist_ok=True)
    (maps_dir / "map_names.txt").write_text("\n".join(names))
    (maps_dir / "map_names.json").write_text(
        json.dumps({i: n for i, n in enumerate(names)}, indent=2, ensure_ascii=False))

    tables = {k: name_table(rom.data, k) for k in NAME_TABLES}
    tables["weapon_names"] = record_names(rom, "weapon_ptr", 2)
    tables["armor_names"] = record_names(rom, "armor_ptr", 4)
    (out / "names.json").write_text(json.dumps(tables, indent=1, ensure_ascii=False))
    assert tables["alchemy_names"][0] == "Acid Rain" and tables["weapon_names"][0] == "Bone Crusher", \
        "name tables moved?"

    # Verification: known strings must appear.
    joined = "\n".join(strings.values())
    for known in ("Bone Crusher", "Neutron Blade"):
        assert known in joined, f"Expected string missing: {known!r} (wrong offset?)"

    return {"strings": len(strings), "map_names": len(names)}
