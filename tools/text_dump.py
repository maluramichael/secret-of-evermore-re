"""Dump all Europe story texts in readable form (and optionally the raw bytes as a test reference).

    uv run python tools/text_dump.py [--rom ROM.sfc] [--out assets/text] [--ref FILE]

<out>/dialogue_eu.txt  one line per text id: "<id>\t<readable text>" (control bytes as {TOKENS})
--ref FILE            one line per text id: "<id>\t<hex of the raw bytes>\t<readable text>", the raw
                      bytes exactly as the game builds them (soe.dialogue.EuropeText.raw), UTF-8;
                      re-evermore's test_text.cpp compares its own decoder against this file.

Output contains game text: keep it out of every repository (assets/ is ignored).
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe.dialogue import EU_PTR_COUNT, EuropeText, eu_pointer  # noqa: E402
from soe.rom import Rom  # noqa: E402


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--rom", default=str(ROOT / "Secret of Evermore (Europe).sfc"))
    ap.add_argument("--out", default=str(ROOT / "assets" / "text"))
    ap.add_argument("--ref", default=None)
    a = ap.parse_args(argv)
    rom = Rom(a.rom)
    if rom.region != "europe":
        print(f"not the Europe ROM (region {rom.region})", file=sys.stderr)
        return 2
    eu = EuropeText(rom.data)
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    lines, ref = [], []
    readable = 0
    for i in range(EU_PTR_COUNT):
        raw = eu.raw(i)
        text = eu.readable(raw)
        off, comp = eu_pointer(rom.data, i)
        lines.append(f"{i}\t{text}")
        ref.append(f"{i}\t{raw.hex()}\t{text}")
        if raw[:1] != b"\x00":
            readable += 1
    (out / "dialogue_eu.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    if a.ref:
        Path(a.ref).parent.mkdir(parents=True, exist_ok=True)
        Path(a.ref).write_text("\n".join(ref) + "\n", encoding="utf-8")
    print(f"{EU_PTR_COUNT} text ids, {readable} non-empty -> {out / 'dialogue_eu.txt'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
