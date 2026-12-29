"""Slice oracle driver: play Secret of Evermore from power-on in Mesen2 and dump every checkpoint.

The Lua side (tools/mesen/slice_oracle.lua) holds the fixed input script and writes flat files; this
module starts it through soe.mesen.run with the switches that make the run deterministic, sorts the
files into one folder per checkpoint, converts screens to PNG, cross-checks the tracked raw PPU
registers against Mesen's decoded PPU state and writes index.json and timeline.csv.

    uv run python -m soe.slice [until]            # run from power-on, stop after checkpoint `until`
    uv run python -m soe.slice 12 --from 05       # resume from checkpoint 05's savestate
    uv run python -m soe.slice --shots 10 --wram 50 [until]   # exploration: trace screens / WRAM

Output directory: --out, else SOE_ORACLE_OUT, else ../re-evermore/.local/oracle when that project
sits next to this repository, else assets/dumps/oracle. Format: re-evermore docs/slice.md.
"""
from __future__ import annotations

import argparse
import csv
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

from PIL import Image

from soe.mesen import run as run_mesen

ROOT = Path(__file__).resolve().parents[1]
LUA = ROOT / "tools" / "mesen" / "slice_oracle.lua"

# Deterministic power-on: Mesen's default fills WRAM/VRAM/ARAM/SRAM with random bytes, which shifts
# the boot sequence by a frame from run to run. The portable Mesen config has no controller in
# port 1 unless one is set, and then emu.setInput does nothing. At maximum speed the PPU skips
# rendering frames on a wall-clock timer (SnesPpu: _frameSkipTimer), which leaves the previous
# picture in the screen buffer at random frames; DisableFrameSkipping renders every frame.
MESEN_SWITCHES = ["--snes.ramPowerOnState=AllZeros", "--snes.port1.type=SnesController",
                  "--snes.disableFrameSkipping=true"]
# --enableStdout copies Mesen's log (Lua errors, emu.log) to stdout; saved as mesen.log
LOG_SWITCHES = ["--enableStdout"]


def default_out() -> Path:
    env = os.environ.get("SOE_ORACLE_OUT")
    if env:
        return Path(env)
    sibling = ROOT.parent / "re-evermore"
    if sibling.is_dir():
        return sibling / ".local" / "oracle"
    return ROOT / "assets" / "dumps" / "oracle"


def _rgb_to_png(src: Path, dst: Path) -> None:
    raw = src.read_bytes()
    Image.frombytes("RGB", (256, len(raw) // (256 * 3)), raw).save(dst)
    src.unlink()


def check_regs(state: dict) -> list[str]:
    """Compare the tracked raw registers at the end of the frame with Mesen's decoded PPU state."""
    r, p = state["ppu_regs_end"], state["ppu_state"]
    bad = []

    def eq(name, mine, theirs):
        if theirs is None:
            return
        if isinstance(theirs, bool):
            mine = bool(mine)
        if mine != theirs:
            bad.append(f"{name}: tracked {mine} != mesen {theirs}")

    eq("bgMode", r["bgmode"] & 7, p.get("bgMode"))
    eq("mode1Bg3Priority", r["bgmode"] & 8, p.get("mode1Bg3Priority"))
    eq("screenBrightness", r["inidisp"] & 15, p.get("screenBrightness"))
    eq("forcedBlank", r["inidisp"] & 0x80, p.get("forcedBlank"))
    eq("mainScreenLayers", r["tm"] & 0x1F, p.get("mainScreenLayers"))
    eq("subScreenLayers", r["ts"] & 0x1F, p.get("subScreenLayers"))
    for i in range(4):
        eq(f"layers[{i}].hscroll", r["hofs"][i], p.get(f"layers[{i}].hscroll"))
        eq(f"layers[{i}].vscroll", r["vofs"][i], p.get(f"layers[{i}].vscroll"))
        eq(f"layers[{i}].tilemapAddress", (r["bgsc"][i] & 0xFC) << 8, p.get(f"layers[{i}].tilemapAddress"))
        eq(f"layers[{i}].doubleWidth", r["bgsc"][i] & 1, p.get(f"layers[{i}].doubleWidth"))
        eq(f"layers[{i}].doubleHeight", r["bgsc"][i] & 2, p.get(f"layers[{i}].doubleHeight"))
        nba = r["bg12nba"] if i < 2 else r["bg34nba"]
        eq(f"layers[{i}].chrAddress", ((nba >> (4 * (i & 1))) & 0xF) << 12, p.get(f"layers[{i}].chrAddress"))
        eq(f"layers[{i}].largeTiles", r["bgmode"] & (0x10 << i), p.get(f"layers[{i}].largeTiles"))
    eq("mode7.hscroll", r["m7hofs"] & 0x1FFF, p.get("mode7.hscroll"))
    eq("mode7.vscroll", r["m7vofs"] & 0x1FFF, p.get("mode7.vscroll"))
    for i, k in enumerate(("m7a", "m7b", "m7c", "m7d")):
        t = p.get(f"mode7.matrix[{i}]")
        eq(f"mode7.matrix[{i}]", r[k] & 0xFFFF, None if t is None else t & 0xFFFF)
    for k, n in (("m7x", "centerX"), ("m7y", "centerY")):
        t = p.get(f"mode7.{n}")
        eq(f"mode7.{n}", r[k] & 0xFFFF, None if t is None else t & 0xFFFF)
    eq("fixedColor", r["fixed_color"], p.get("fixedColor"))
    eq("window[0].left", r["wh0"], p.get("window[0].left"))
    eq("window[0].right", r["wh1"], p.get("window[0].right"))
    eq("window[1].left", r["wh2"], p.get("window[1].left"))
    eq("window[1].right", r["wh3"], p.get("window[1].right"))
    eq("oamBaseAddress", (r["obsel"] & 7) << 13, p.get("oamBaseAddress"))
    eq("oamAddressOffset", (((r["obsel"] >> 3) & 3) + 1) << 12, p.get("oamAddressOffset"))
    eq("oamMode", r["obsel"] >> 5, p.get("oamMode"))
    eq("mosaicSize", (r["mosaic"] >> 4) + 1, p.get("mosaicSize"))
    eq("mosaicEnabled", r["mosaic"] & 15, p.get("mosaicEnabled"))
    eq("colorMathEnabled", r["cgadsub"] & 0x3F, p.get("colorMathEnabled"))
    eq("colorMathSubtractMode", r["cgadsub"] & 0x80, p.get("colorMathSubtractMode"))
    eq("colorMathHalveResult", r["cgadsub"] & 0x40, p.get("colorMathHalveResult"))
    eq("colorMathAddSubscreen", r["cgwsel"] & 2, p.get("colorMathAddSubscreen"))
    eq("directColorMode", r["cgwsel"] & 1, p.get("directColorMode"))
    eq("screenInterlace", r["setini"] & 1, p.get("screenInterlace"))
    eq("objInterlace", r["setini"] & 2, p.get("objInterlace"))
    eq("overscanMode", r["setini"] & 4, p.get("overscanMode"))
    eq("hiResMode", r["setini"] & 8, p.get("hiResMode"))
    eq("extBgEnabled", r["setini"] & 0x40, p.get("extBgEnabled"))
    return bad


def _timeline(trace: Path, out: Path) -> list[dict]:
    """Contiguous runs of identical (map, song, bgmode, tm, forced blank, brightness 0) in the trace."""
    segs: list[dict] = []
    with trace.open(newline="") as f:
        for row in csv.DictReader(f):
            ini = int(row["inidisp"])
            key = (int(row["map"]), int(row["song"]), int(row["bgmode"]), int(row["tm"]),
                   bool(ini & 0x80), (ini & 15) == 0)
            fr = int(row["frame"])
            if segs and segs[-1]["key"] == key and segs[-1]["last"] == fr - 1:
                segs[-1]["last"] = fr
            else:
                segs.append({"key": key, "first": fr, "last": fr})
    with out.open("w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["first_frame", "last_frame", "frames", "map", "song", "bgmode", "tm", "forced_blank", "black"])
        for s in segs:
            m, so, bg, tm, fb, blk = s["key"]
            w.writerow([s["first"], s["last"], s["last"] - s["first"] + 1, m, so, bg, tm, int(fb), int(blk)])
    return segs


def _cp_key(name: str):
    """Checkpoints sort by their number (01 ... 99, 100 ...), not as strings."""
    head = name.split("-", 1)[0]
    return (int(head) if head.isdigit() else 10**9, name)


def collect(out: Path, fresh: bool) -> list[dict]:
    """Sort the flat Lua output into checkpoint folders and post-process them."""
    flat = sorted(p for p in out.iterdir() if p.is_file() and "__" in p.name)
    names = sorted({p.name.split("__", 1)[0] for p in flat}, key=_cp_key)
    for n in names:
        d = out / n
        if d.exists():
            shutil.rmtree(d)
        d.mkdir()
    for p in flat:
        n, f = p.name.split("__", 1)
        p.replace(out / n / f)
    trace_dir = out / "trace"
    tr = sorted(p for p in out.iterdir() if p.is_file() and p.name.startswith("trace_f"))
    if tr:
        if fresh and trace_dir.exists():
            shutil.rmtree(trace_dir)
        trace_dir.mkdir(exist_ok=True)
        for p in tr:
            if p.suffix == ".rgb":
                _rgb_to_png(p, trace_dir / (p.stem[6:] + ".png"))
            else:
                p.replace(trace_dir / p.name[6:])
    done = []
    for n in names:
        d = out / n
        if (d / "screen.rgb").exists():
            _rgb_to_png(d / "screen.rgb", d / "screen.png")
        st_path = d / "state.json"
        state = json.loads(st_path.read_text())
        state["mesen_switches"] = MESEN_SWITCHES
        state["emulator"] = "Mesen 2.1.1"
        state["region"] = "PAL"
        if (d / "resume.txt").exists():
            fr = int((d / "resume.txt").read_text().split()[0])
            state["savestate"] = {"file": "savestate.mss", "frame": fr}
        state["regs_check"] = check_regs(state)
        st_path.write_text(json.dumps(state, indent=1))
        done.append(state)
    return done


def run(until: str | None = None, resume: str | None = None, shots: int = 0, wram: int = 0,
        sram: Path | None = None, out: Path | None = None, timeout: int = 1800, watch: str = "") -> dict:
    out = Path(out or default_out()).resolve()  # the Lua script needs an absolute path
    out.mkdir(parents=True, exist_ok=True)
    for p in out.iterdir():          # leftovers of an aborted run
        if p.is_file() and ("__" in p.name or p.name.startswith("trace_f")
                            or p.name in ("run.txt", "error.txt", "watch.csv")):
            p.unlink()
    env = {"SOE_ORACLE_OUT": out.as_posix() + "/", "SOE_UNTIL": until or ""}
    if resume:
        cand = [d for d in out.iterdir() if d.is_dir() and (d.name == resume or d.name.split("-", 1)[0] == resume
                                                              or d.name.split("-", 1)[-1] == resume)]
        if len(cand) != 1:
            raise SystemExit(f"resume checkpoint {resume!r} not found in {out}")
        env["SOE_RESUME_MSS"] = (cand[0] / "savestate.mss").as_posix()
        env["SOE_RESUME_TXT"] = (cand[0] / "resume.txt").as_posix()
    if shots:
        env["SOE_TRACE_SHOTS"] = str(shots)
    if wram:
        env["SOE_TRACE_WRAM"] = str(wram)
    if watch:
        env["SOE_WATCH"] = watch
    if sram:
        env["SOE_SRAM"] = Path(sram).resolve().as_posix()
    if not resume and not until:      # full run from power-on replaces every checkpoint folder
        for d in out.iterdir():
            if d.is_dir() and d.name.split("-", 1)[0].isdigit() and "-" in d.name:
                shutil.rmtree(d)
    # A syntax error in the Lua file would leave Mesen idle (holding the machine-wide lock) until
    # --timeout; check it first when a Lua compiler is installed.
    luac = shutil.which("luac")
    if luac:
        chk = subprocess.run([luac, "-p", str(LUA)], capture_output=True, text=True)
        if chk.returncode:
            raise SystemExit(f"Lua syntax error: {chk.stderr.strip()}")
    # Mesen's test runner stops by itself after --timeout seconds (default 100)
    p = run_mesen(LUA, env=env, timeout=timeout + 60, args=MESEN_SWITCHES + LOG_SWITCHES + [f"--timeout={timeout}"])
    (out / "mesen.log").write_bytes(p.stdout + p.stderr)
    status = (out / "run.txt").read_text() if (out / "run.txt").exists() else f"no run.txt, exit {p.returncode}"
    states = collect(out, fresh=not resume)
    if (out / "trace.csv").exists():
        _timeline(out / "trace.csv", out / "timeline.csv")
    index_path = out / "index.json"
    index = {}
    if index_path.exists() and (resume or until):
        index = {c["checkpoint"]: c for c in json.loads(index_path.read_text()).get("checkpoints", [])}
    for s in states:
        index[s["checkpoint"]] = {
            "checkpoint": s["checkpoint"], "frame": s["frame"], "map": s["vars"]["map"], "song": s["vars"]["song"],
            "bgmode": s["ppu_regs"]["bgmode"] & 7, "inidisp": s["ppu_regs"]["inidisp"],
            "frames_since_previous_checkpoint": s["frames_since_previous_checkpoint"],
            "hdmaen": s["hdmaen_frame"], "midframe_writes": len(s["midframe_writes"]),
            "regs_check": len(s["regs_check"]), "note": s["note"]}
    index_path.write_text(json.dumps({"status": status.strip().splitlines(),
                                      "checkpoints": [index[k] for k in sorted(index, key=_cp_key)]}, indent=1))
    return {"status": status, "returncode": p.returncode, "states": states, "out": out}


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="python -m soe.slice", description=__doc__.splitlines()[0])
    ap.add_argument("until", nargs="?", help="stop after this checkpoint (number or name)")
    ap.add_argument("--from", dest="resume", help="resume from this checkpoint's savestate")
    ap.add_argument("--shots", type=int, default=0, help="exploration: screen every N frames")
    ap.add_argument("--wram", type=int, default=0, help="exploration: WRAM every N frames")
    ap.add_argument("--sram", type=Path, help="SRAM image injected at power-on (default zeros)")
    ap.add_argument("--out", type=Path, help="output directory")
    ap.add_argument("--watch", default="", help="exploration: hex CPU addresses to log to watch.csv")
    ap.add_argument("--timeout", type=int, default=1800, help="seconds before Mesen stops by itself")
    a = ap.parse_args(argv)
    r = run(a.until, a.resume, a.shots, a.wram, a.sram, a.out, a.timeout, a.watch)
    print(r["status"].strip())
    for s in r["states"]:
        flag = f"  REGS: {'; '.join(s['regs_check'])}" if s["regs_check"] else ""
        print(f"{s['checkpoint']:<28} frame {s['frame']:>6}  map {s['vars']['map']:>3}  song {s['vars']['song']:>3}"
              f"  mode {s['ppu_regs']['bgmode'] & 7}  inidisp {s['ppu_regs']['inidisp']:02X}{flag}")
    print(f"output: {r['out']}")
    return 0 if "status=done" in r["status"] or "status=until" in r["status"] else 1


if __name__ == "__main__":
    sys.exit(main())
