"""Run tools/mesen/intro_cost_watch.lua (slice oracle plus scanline of every pass, opcode and NMI) via soe.mesen.run.

    uv run python tools/field/intro_cost.py <out-dir> <oracle-dir> <from-checkpoint> <until> <first-frame> <last-frame>
        [watch.lua [lo hi] [KEY=VALUE ...]]

Writes <out-dir>/cost.txt (format in intro_cost_watch.lua) and the oracle files into <out-dir>/oracle/.
"""
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from soe.mesen import run  # noqa: E402
from soe.slice import MESEN_SWITCHES  # noqa: E402

out, oracle, start, until, first, last = Path(sys.argv[1]), Path(sys.argv[2]), *sys.argv[3:7]
# Optional: another watch script on top of the oracle, e.g. intro_write_watch.lua WATCH_LO WATCH_HI (hex).
lua = sys.argv[7] if len(sys.argv) > 7 else "intro_cost_watch.lua"
(out / "oracle").mkdir(parents=True, exist_ok=True)
env = {"INTRO_OUT": out.as_posix() + "/", "INTRO_FROM": first, "INTRO_TO": last,
       "INTRO_ORACLE_LUA": (ROOT / "tools" / "mesen" / "slice_oracle.lua").as_posix(),
       "SOE_ORACLE_OUT": (out / "oracle").as_posix() + "/", "SOE_UNTIL": until,
       "SOE_RESUME_MSS": (oracle / start / "savestate.mss").as_posix(),
       "SOE_RESUME_TXT": (oracle / start / "resume.txt").as_posix()}
extra = sys.argv[8:]
if len(extra) >= 2 and "=" not in extra[0]:
    env |= {"WATCH_LO": str(int(extra[0], 16)), "WATCH_HI": str(int(extra[1], 16))}
    extra = extra[2:]
env |= dict(e.split("=", 1) for e in extra)  # further KEY=VALUE pairs for the watch script
p = run(ROOT / "tools" / "mesen" / lua, env=env, timeout=900,
        args=MESEN_SWITCHES + ["--enableStdout", "--timeout=800"])
(out / "mesen.log").write_bytes(p.stdout + p.stderr)
print("exit", p.returncode)
