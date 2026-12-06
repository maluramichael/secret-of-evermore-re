"""Start Mesen2 headless (--testRunner) with a Lua script, one instance at a time on this machine.

Every emulator run goes through run(): it holds a machine-wide lock (a locked file next to the Mesen
executable), so parallel tools or agents queue instead of starting several emulators at once, and it
runs Mesen without a window and at below-normal priority, because the machine is used for other
things at the same time.

    uv run python -m soe.mesen <script.lua> [timeout_s]      # ROM from SOE_ROM or the repo root
"""
from __future__ import annotations

import msvcrt
import os
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_ROM = ROOT / "Secret of Evermore (Europe).sfc"


def exe() -> Path:
    e = os.environ.get("MESEN")
    if not e:
        raise RuntimeError("MESEN is not set: set it to the path of the Mesen2 executable")
    return Path(e)


def run(lua: Path | str, env: dict | None = None, timeout: int = 240, rom: Path | str | None = None,
        args: list[str] | None = None):
    """Run Mesen with `lua` until the script calls emu.stop. Returns the CompletedProcess.

    `args` are extra Mesen switches, e.g. ["--snes.ramPowerOnState=AllZeros"] for a deterministic
    power-on (Mesen's default fills WRAM with random values). The test runner never saves settings,
    so switches only apply to this run."""
    mesen = exe()
    rom = Path(rom or os.environ.get("SOE_ROM") or DEFAULT_ROM)
    lock_path = mesen.with_name("mesen.lock")
    with open(lock_path, "a+b") as lock:
        while True:                       # blocking wait, one Mesen per machine
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                break
            except OSError:
                time.sleep(0.5)
        try:
            return subprocess.run([str(mesen), "--testRunner", "--noAudio", *(args or []), str(rom), str(lua)],
                                  env=dict(os.environ, **(env or {})), capture_output=True, timeout=timeout,
                                  creationflags=subprocess.CREATE_NO_WINDOW | subprocess.BELOW_NORMAL_PRIORITY_CLASS)
        finally:
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)


if __name__ == "__main__":
    p = run(sys.argv[1], timeout=int(sys.argv[2]) if len(sys.argv) > 2 else 240)
    sys.stdout.write(p.stdout.decode("utf-8", "replace"))
    sys.stderr.write(p.stderr.decode("utf-8", "replace"))
    sys.exit(p.returncode)
