"""Run tools/mesen/ppu/renderer_dump.lua through soe.mesen.run with the Mesen switches the renderer dumps need.

    uv run python tools/mesen/ppu/renderer_dump_run.py <out-dir> <frames, e.g. 150,300> [none|mash] [pokes]

Creates <out-dir>/f<frame>/ for every frame (and every poke frame) before the run. Switches:
  --snes.disableFrameSkipping=true  Mesen otherwise skips drawing frames at unlimited speed in the test runner, and
                                    getScreenBuffer() then still holds an older frame than VRAM and registers.
  --snes.port1.type=SnesController  without it emu.setInput has no effect (the mash input).
  --snes.ramPowerOnState=AllZeros   deterministic power-on, like the slice oracle (docs/slice.md).
SOE_EXTRA_ARGS=none drops all switches (used once to measure the effect of frame skipping: none on screen.bin).
"""
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[3]))
from soe.mesen import run  # noqa: E402

out = Path(sys.argv[1])
frames = sys.argv[2] if len(sys.argv) > 2 else ""
mode = sys.argv[3] if len(sys.argv) > 3 else "none"
pokes = sys.argv[4] if len(sys.argv) > 4 else ""
extra = os.environ.get("SOE_EXTRA_ARGS", "")
numbers = [int(n) for n in frames.split(",") if n.strip()]
numbers += [int(p.split(":")[0]) for p in pokes.split(";") if ":" in p]
for n in numbers:
    (out / f"f{n}").mkdir(parents=True, exist_ok=True)
args = ["--snes.disableFrameSkipping=true", "--snes.port1.type=SnesController", "--snes.ramPowerOnState=AllZeros"]
if extra == "none":
    args = []
p = run(Path(__file__).with_name("renderer_dump.lua"), timeout=900, args=args,
        env={"SOE_OUT": str(out).replace("\\", "/") + "/", "SOE_FRAMES": frames, "SOE_INPUT": mode,
             "SOE_POKES": pokes})
sys.stdout.write(p.stdout.decode("utf-8", "replace"))
sys.stderr.write(p.stderr.decode("utf-8", "replace"))
sys.exit(p.returncode)
