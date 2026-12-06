"""Turn the shot_<F>.rgb frames of a ring probe run into PNGs and labelled contact sheets.

    uv run --with pillow python tools/field/ring_shots.py <run-dir> <copy-dir> <name>=<from>-<to>[/step] ...

PNGs go to <run-dir>/png/, the sheets to <run-dir>/ and <copy-dir>/. Nothing is deleted.
"""
import shutil
import sys
from pathlib import Path

from PIL import Image, ImageDraw

run, copy = Path(sys.argv[1]), Path(sys.argv[2])
(run / "png").mkdir(exist_ok=True)
copy.mkdir(parents=True, exist_ok=True)
frames = {}
for raw in sorted(run.glob("shot_*.rgb")):
    f = int(raw.stem.split("_")[1])
    frames[f] = Image.frombytes("RGB", (256, 224), raw.read_bytes())
    frames[f].save(run / "png" / f"shot_{f}.png")
for spec in sys.argv[3:]:
    name, rng = spec.split("=")
    rng, _, step = rng.partition("/")
    lo, hi = map(int, rng.split("-"))
    picked = [f for f in range(lo, hi + 1, int(step or 1)) if f in frames]
    cols = 6
    sheet = Image.new("RGB", (256 * cols, 238 * ((len(picked) + cols - 1) // cols)), (40, 40, 40))
    draw = ImageDraw.Draw(sheet)
    for i, f in enumerate(picked):
        x, y = i % cols * 256, i // cols * 238
        sheet.paste(frames[f], (x, y + 14))
        draw.text((x + 2, y + 2), str(f), fill=(255, 255, 0))
    sheet.save(run / f"sheet-{name}.png")
    shutil.copy(run / f"sheet-{name}.png", copy / f"{run.name}-{name}.png")
