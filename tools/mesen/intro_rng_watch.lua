-- Exploration for re-evermore's intro scene: every call of the random generator $80859B between INTRO_FROM and
-- INTRO_TO, with the caller (return address of the JSL), the carry flag on entry and the four RNG words before the
-- call, plus the main-loop pass counter $0B19 and the next RNG_STACK bytes above the return address (default 0; to
-- find the callers further up). Output INTRO_OUT/rng.txt, one line per call:
--   <frame> <tick> <caller> c=<carry> <$0133> <$0135> <$0137> <$0139> [s=<stack bytes>]
-- Runs the slice oracle (tools/mesen/slice_oracle.lua); start it with tools/field/intro_cost.py <out> <oracle>
-- <from-cp> <until> <first> <last> intro_rng_watch.lua
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "0")
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
local STACK = tonumber(os.getenv("RNG_STACK") or "0")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory
local function w16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end
local log = io.open(OUT .. "rng.txt", "w")
emu.addEventCallback(function()
  if emu.getState()["ppu.frameCount"] > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
emu.addMemoryCallback(function()
  local st = emu.getState()
  local f = st["ppu.frameCount"]
  if f < FROM or f > TO then return end
  local sp = st["cpu.sp"]
  local ret = emu.read(sp + 1, CPU) | (emu.read(sp + 2, CPU) << 8) | (emu.read(sp + 3, CPU) << 16)
  local extra = ""
  if STACK > 0 then
    extra = " s="
    for i = 4, 3 + STACK do extra = extra .. string.format("%02X", emu.read(sp + i, CPU)) end
  end
  log:write(string.format("%d %04X %06X c=%d %04X %04X %04X %04X%s\n", f, w16(0x0B19), (ret - 3) & 0xFFFFFF,
    st["cpu.ps"] & 1, w16(0x0133), w16(0x0135), w16(0x0137), w16(0x0139), extra))
end, emu.callbackType.exec, 0x80859B, 0x80859B)
