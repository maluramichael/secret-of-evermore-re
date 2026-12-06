-- Exploration for re-evermore (docs/plan.md, lost ticks): does the map loader $908E95 wait for frames, or is it only
-- CPU time? Runs the slice oracle (tools/mesen/slice_oracle.lua, resumed from checkpoint 20) and logs to
-- INTRO_OUT/loader_waits.txt, from each loader entry until the next main-loop pass ($8EE41F):
--   "load <frame> <map>"  loader entry $908E95 ($0ADB at entry; the new map is set before the call)
--   "wait <frame>"        frame wait $80858C entered
--   "off <frame>"         screen off $8085D8 entered
--   "nmi <frame>"         read of the NMI counter $0100 (any polling loop)
--   "pass <frame>"        first main-loop pass after the loader
-- Stops after INTRO_TO (default 12700, after the load of map 70 in frame 12552).
local OUT = os.getenv("INTRO_OUT") or "./"
local TO = tonumber(os.getenv("INTRO_TO") or "12700")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local log = io.open(OUT .. "loader_waits.txt", "w")
local inside = false
local reads = 0
local function frame() return emu.getState()["ppu.frameCount"] end
emu.addEventCallback(function()
  if frame() > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
emu.addMemoryCallback(function()
  inside = true
  reads = 0
  log:write(string.format("load %d %d\n", frame(), emu.read16(0x0ADB, emu.memType.snesWorkRam)))
end, emu.callbackType.exec, 0x908E95, 0x908E95)
-- Caller of a JSL: return address on the stack (PCL, PCH, PB at SP+1..3), minus 2 (JSL pushes its last byte).
local function caller()
  local sp = emu.getState()["cpu.sp"]
  local lo = emu.read(sp + 1, emu.memType.snesMemory)
  local hi = emu.read(sp + 2, emu.memType.snesMemory)
  local pb = emu.read(sp + 3, emu.memType.snesMemory)
  return pb * 65536 + hi * 256 + lo - 3
end
emu.addMemoryCallback(function()
  if inside then log:write(string.format("wait %d from %06X\n", frame(), caller())) end
end, emu.callbackType.exec, 0x80858C, 0x80858C)
emu.addMemoryCallback(function()
  if inside then log:write(string.format("off %d from %06X\n", frame(), caller())) end
end, emu.callbackType.exec, 0x8085D8, 0x8085D8)
local function nmi_read()
  if inside and reads < 50 then
    reads = reads + 1
    log:write(string.format("nmi %d\n", frame()))
  end
end
emu.addMemoryCallback(nmi_read, emu.callbackType.read, 0x000100, 0x000100)
emu.addMemoryCallback(nmi_read, emu.callbackType.read, 0x7E0100, 0x7E0100)
emu.addMemoryCallback(function()
  if inside then
    log:write(string.format("pass %d\n", frame()))
    inside = false
  end
end, emu.callbackType.exec, 0x8EE41F, 0x8EE41F)
