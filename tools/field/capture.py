"""Run tools/mesen/field_capture.lua (slice oracle plus per-frame field records) through soe.mesen.run.

    uv run python tools/field/capture.py <out-dir> <ranges, e.g. 2600-2700,12700-13500> [until-checkpoint]

The oracle part writes its checkpoint files into <out-dir>/oracle/ (flat files), the capture writes
<out-dir>/events.txt and <out-dir>/frames.bin (format in field_capture.lua).
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out = Path(sys.argv[1])
ranges = sys.argv[2]
until = sys.argv[3] if len(sys.argv) > 3 else "72"
(out / "oracle").mkdir(parents=True, exist_ok=True)
env = {"FIELD_OUT": out.as_posix() + "/", "FIELD_RANGES": ranges,
       "FIELD_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": until}
p = run(ROOT / "tools" / "mesen" / "field_capture.lua", env=env, timeout=1500,
        args=MESEN_SWITCHES + ["--enableStdout", "--timeout=1400"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
print("exit", p.returncode)
