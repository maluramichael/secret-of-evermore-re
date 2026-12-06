-- Random state at the entry of the bolt pass ($90DE81, end of the figure pass $8FAF5F), one line per pass:
-- INTRO_OUT/rng.txt "<frame> <tick $0B19, hex> <four words $0133-$013A, hex>".
--
-- The game keeps stirring the random state in its idle loop ($8F97C8) as often as CPU time allows, so the shape of the
-- lightning bolts of the intro (map 70), and with it the sprite slot allocation, cannot be rebuilt from the inputs.
-- re-evermore feeds this log into its test seam (IntroScene::set_bolt_rng, tests/test_intro.cpp).
-- Driven by tools/field/intro_bolt_rng.py (runs the slice oracle, resumed from a checkpoint, up to INTRO_TO).
local OUT = os.getenv("INTRO_OUT") or "./"
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local log = io.open(OUT .. "rng.txt", "w")
local W = emu.memType.snesWorkRam
local function r16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end
emu.addMemoryCallback(function()
  local f = emu.getState()["ppu.frameCount"]
  log:write(string.format("%d %08X %04X %04X %04X %04X\n", f, r16(0x0B19) | (r16(0x0B1B) << 16), r16(0x0133),
    r16(0x0135), r16(0x0137), r16(0x0139)))
end, emu.callbackType.exec, 0x90DE81, 0x90DE81)
emu.addEventCallback(function()
  if emu.getState()["ppu.frameCount"] > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
