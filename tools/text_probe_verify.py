"""Check the Python text decoder against what the game itself decompressed in a probe run.

    uv run python tools/text_probe_verify.py <probe dir> [--offset 1]

Reads texts.txt from tools/mesen/text_probe.lua: every "exp" line holds the bytes the game's
decompressor $8CD147 wrote for the text id of the "id" line before it. Each is compared with
soe.dialogue.EuropeText.raw. --offset 1 is for runs made before the probe logged the first byte
(the destination was taken one byte too late, so the game bytes start at raw[1]).
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe.dialogue import EuropeText, eu_pointer  # noqa: E402

ROM = ROOT / "Secret of Evermore (Europe).sfc"


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("probe")
    ap.add_argument("--offset", type=int, default=0)
    a = ap.parse_args(argv)
    rom = ROM.read_bytes()
    eu = EuropeText(rom)
    last_id = None
    same = total = 0
    for line in (Path(a.probe) / "texts.txt").read_text().splitlines():
        parts = line.split()
        if parts[0] == "id":
            last_id = int(parts[2])
        elif parts[0] == "exp" and last_id is not None:
            game = bytes.fromhex(parts[4]) if len(parts) > 4 else b""
            off, _ = eu_pointer(rom, last_id)
            src = int(parts[2], 16) & 0x3FFFFF
            ours = eu.raw(last_id)[a.offset:]
            total += 1
            ok = game == ours and src == off
            same += ok
            if not ok:
                print(f"id {last_id}: game {game.hex()} src {src:06X}\n      ours {ours.hex()} src {off:06X}")
            last_id = None
    print(f"{same}/{total} decompressor runs equal to soe.dialogue")
    return 0 if same == total else 1


if __name__ == "__main__":
    sys.exit(main())
