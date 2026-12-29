"""soe.mesen.run outside Windows against a stand-in for Mesen, and the trigger keys of soe.maps.

Needs neither an emulator nor a ROM:  uv run python -m unittest discover -s tests
"""
from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from soe import maps, mesen


@unittest.skipIf(sys.platform == "win32", "the stand-in is a shell script, Windows uses the job object")
class RunTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = Path(folder.name) / "Mesen.app"

    def run_stand_in(self, script: str, env: dict | None = None, **kwargs):
        exe = self.app / "Contents" / "MacOS" / "Mesen"
        exe.parent.mkdir(parents=True)
        exe.write_text("#!/bin/sh\n" + script + "\n")
        exe.chmod(0o755)
        with mock.patch.dict(os.environ, {"MESEN": str(self.app), **(env or {})}):
            return mesen.run("script.lua", rom="game.sfc", **kwargs)

    def test_app_folder_switches_and_result(self):
        p = self.run_stand_in('echo "$@" "$SOE_PROBE"; exit 3', env={"SOE_PROBE": "seen"}, args=["--extra"])
        self.assertEqual(p.stdout.decode().split(), ["--testRunner", "--noAudio", "--extra", "game.sfc",
                                                     "script.lua", "seen"])
        self.assertEqual(p.returncode, 3)

    def test_time_limit(self):
        with self.assertRaises(subprocess.TimeoutExpired):
            self.run_stand_in("exec sleep 30", timeout=1)

    def test_memory_cap(self):
        with self.assertRaises(MemoryError):
            self.run_stand_in("exec sleep 30", env={"SOE_MESEN_MEM_MB": "0"})


class TriggerTest(unittest.TestCase):
    def test_entries_are_y_first(self):
        zone = maps._triggers(bytes([11, 22, 33, 44, 0x34, 0x12]), 0, 6)[0]
        self.assertEqual(zone, {"x1": 22, "y1": 11, "x2": 44, "y2": 33, "script_ptr": "0x1234"})


if __name__ == "__main__":
    unittest.main()
