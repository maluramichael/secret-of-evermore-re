"""Start Mesen2 headless (--testRunner) with a Lua script, one instance at a time on this machine.

Every emulator run goes through run(): it holds a machine-wide lock (a locked file next to the Mesen
executable), so parallel tools or agents queue instead of starting several emulators at once, and it
runs Mesen without a window and at below-normal priority, because the machine is used for other
things at the same time. Each run sits in a Windows job object with a hard memory cap (default 3 GB,
SOE_MESEN_MEM_MB), so a runaway script cannot fill RAM and the page file.

    uv run python -m soe.mesen <script.lua> [timeout_s]      # ROM from SOE_ROM or the repo root
"""
from __future__ import annotations

import ctypes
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


def _memory_job():
    """Job object with a per-process memory cap that kills its processes when the handle closes."""
    from ctypes import wintypes as w

    class Basic(ctypes.Structure):
        _fields_ = [("PerProcessUserTimeLimit", ctypes.c_int64), ("PerJobUserTimeLimit", ctypes.c_int64),
                    ("LimitFlags", w.DWORD), ("MinimumWorkingSetSize", ctypes.c_size_t),
                    ("MaximumWorkingSetSize", ctypes.c_size_t), ("ActiveProcessLimit", w.DWORD),
                    ("Affinity", ctypes.c_size_t), ("PriorityClass", w.DWORD), ("SchedulingClass", w.DWORD)]

    class Io(ctypes.Structure):
        _fields_ = [(n, ctypes.c_uint64) for n in ("r", "w", "o", "rt", "wt", "ot")]

    class Extended(ctypes.Structure):
        _fields_ = [("Basic", Basic), ("Io", Io), ("ProcessMemoryLimit", ctypes.c_size_t),
                    ("JobMemoryLimit", ctypes.c_size_t), ("PeakProcessMemoryUsed", ctypes.c_size_t),
                    ("PeakJobMemoryUsed", ctypes.c_size_t)]

    k32 = ctypes.WinDLL("kernel32", use_last_error=True)
    k32.CreateJobObjectW.restype = w.HANDLE
    job = k32.CreateJobObjectW(None, None)
    info = Extended()
    info.Basic.LimitFlags = 0x100 | 0x2000          # PROCESS_MEMORY | KILL_ON_JOB_CLOSE
    info.ProcessMemoryLimit = int(os.environ.get("SOE_MESEN_MEM_MB", "3072")) * 1024 * 1024
    if not job or not k32.SetInformationJobObject(w.HANDLE(job), 9, ctypes.byref(info), ctypes.sizeof(info)):
        raise OSError(ctypes.get_last_error(), "could not create the Mesen memory job")
    return k32, job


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
        k32, job = _memory_job()
        try:
            cmd = [str(mesen), "--testRunner", "--noAudio", *(args or []), str(rom), str(lua)]
            proc = subprocess.Popen(cmd, env=dict(os.environ, **(env or {})), stdout=subprocess.PIPE,
                                    stderr=subprocess.PIPE,
                                    creationflags=subprocess.CREATE_NO_WINDOW | subprocess.BELOW_NORMAL_PRIORITY_CLASS)
            if not k32.AssignProcessToJobObject(ctypes.c_void_p(job), ctypes.c_void_p(int(proc._handle))):
                proc.kill()
                raise OSError(ctypes.get_last_error(), "could not put Mesen into the memory job")
            try:
                out, err = proc.communicate(timeout=timeout)
            except subprocess.TimeoutExpired:
                proc.kill()
                proc.communicate()
                raise
            return subprocess.CompletedProcess(cmd, proc.returncode, out, err)
        finally:
            k32.CloseHandle(ctypes.c_void_p(job))
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK, 1)


if __name__ == "__main__":
    p = run(sys.argv[1], timeout=int(sys.argv[2]) if len(sys.argv) > 2 else 240)
    sys.stdout.write(p.stdout.decode("utf-8", "replace"))
    sys.stderr.write(p.stderr.decode("utf-8", "replace"))
    sys.exit(p.returncode)
