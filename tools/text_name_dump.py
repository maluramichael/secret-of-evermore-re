"""Per-frame dump of the name entry (and the title before it) with the Slice-1 oracle's own inputs.

    uv run python tools/text_name_dump.py <out dir> [--last F] [--dump F,F,...] [--trace trace.csv]
        [--extra F:buttons,...]

Replays the buttons the oracle applied (INPUTS_BOY, or column `held` of a trace.csv, one entry per frame) through
tools/mesen/title_dump.lua with SOE_HOLD=1, so frame numbers and game state line up with the oracle
checkpoints (18-name-junge-einblenden-1 ... 20-name-junge-eingegeben). The output is what
title_dump.lua writes: regs.txt, cgram.bin, oam.bin, vram.txt per frame, full dumps at --dump frames.
--extra adds or replaces inputs (e.g. other names, delete, the dog's entry). --probe runs
tools/mesen/text_name_probe.lua instead (sprite_compose, VRAM/CGRAM DMA and entity calls per frame).
--sram FILE starts with that SRAM instead of zeros (tools/mesen/save_title_dump.lua) and with no inputs but
--extra: with a valid save, START on the title opens the load menu.
"""
from __future__ import annotations

import argparse
import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from soe import title  # noqa: E402

BTN = ["a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right"]   # slice_oracle.lua
ORACLE = Path(__file__).resolve().parents[2] / "re-evermore/.local/oracle/trace.csv"  # checkout next to this one
# The oracle's inputs from power-on to the end of the boy's name entry ("Boy", then START), one frame each, frozen
# from its run of 06.12.2026 (the oracle rewrites trace.csv on every run). Default unless --trace is given.
INPUTS_BOY = "2153:start,2154:start,2289:up,2290:up,2297:up,2298:up,2305:up,2306:left,2313:left,2314:left,2321:left,2322:left,2329:left,2330:left,2337:left,2338:left,2345:left,2346:left,2353:left,2354:left,2361:left,2362:left,2369:left,2370:left,2377:left,2378:left,2385:left,2386:left,2393:left,2394:left,2401:left,2402:left,2409:left,2410:left,2417:left,2418:left,2425:left,2426:b,2427:down,2428:down,2435:down,2436:right,2443:right,2444:right,2451:right,2452:right,2459:right,2460:right,2467:right,2468:right,2475:right,2476:right,2483:right,2484:right,2491:right,2492:right,2499:right,2500:right,2507:right,2508:right,2515:right,2516:right,2523:right,2524:right,2531:right,2532:b,2533:down,2534:left,2541:left,2542:left,2549:left,2550:left,2557:left,2558:left,2565:left,2566:left,2573:left,2574:left,2581:left,2582:left,2589:left,2590:b,2600:start,2601:start"


def oracle_inputs(trace: Path, last: int) -> dict[int, str]:
    out = {}
    with trace.open(newline="") as f:
        for row in csv.DictReader(f):
            fr, held = int(row["frame"]), int(row["held"])
            if fr > last:
                break
            if held:
                out[fr] = "+".join(b for i, b in enumerate(BTN) if held >> i & 1)
    return out


def main(argv=None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("out")
    ap.add_argument("--last", type=int, default=2660)
    ap.add_argument("--dump", default="2200,2272,2273,2280,2287,2288,2300,2598,2603,2620,2650")
    ap.add_argument("--trace", default="", help="take the inputs from an oracle trace.csv instead of INPUTS_BOY")
    ap.add_argument("--extra", default="")
    ap.add_argument("--probe", action="store_true",
                    help="run tools/mesen/text_name_probe.lua (sprite, DMA and entity log) instead of title_dump.lua")
    ap.add_argument("--from", dest="first", type=int, default=2150)
    ap.add_argument("--sram", default="",
                    help="start with this SRAM (tools/mesen/save_title_dump.lua); inputs then only from --extra")
    a = ap.parse_args(argv)
    if a.sram:
        inputs = {}
    elif a.trace:
        inputs = oracle_inputs(Path(a.trace), a.last)
    else:
        inputs = {int(f): b for f, _, b in (x.partition(":") for x in INPUTS_BOY.split(",")) if int(f) <= a.last}
    for item in filter(None, a.extra.split(",")):
        fr, _, b = item.partition(":")
        if b:
            inputs[int(fr)] = b
        else:
            inputs.pop(int(fr), None)
    out = Path(a.out)
    out.mkdir(parents=True, exist_ok=True)
    env = {"SOE_OUT": str(out).replace("\\", "/").rstrip("/") + "/", "SOE_LAST": str(a.last),
           "SOE_DUMP": a.dump, "SOE_HOLD": "1",
           "SOE_INPUT": ",".join(f"{k}:{v}" for k, v in sorted(inputs.items()))}
    env["SOE_FROM"] = str(a.first)
    lua = ROOT / "tools" / "mesen" / "text_name_probe.lua" if a.probe else title.DUMP_LUA
    if a.sram:
        env.update(SOE_SRAM=str(Path(a.sram)), SOE_KEEP_SRAM="1",
                   SOE_TITLE_DUMP=str(title.DUMP_LUA).replace("\\", "/"))
        lua = ROOT / "tools" / "mesen" / "save_title_dump.lua"
    p = title.run_mesen(lua, env, timeout=1500)
    sys.stderr.write(p.stderr.decode("utf-8", "replace"))
    return p.returncode


if __name__ == "__main__":
    sys.exit(main())
