-- Exploration for re-evermore's intro scene: where in the frame (scanline) each main-loop pass starts ($8EE41F),
-- each script opcode is dispatched ($8CD48B) and each NMI fires, between INTRO_FROM and INTRO_TO. Measures the
-- CPU time of the colour fades ($97) that make some passes take two frames. Runs the slice oracle (resumed from a
-- checkpoint); output INTRO_OUT/cost.txt: "<frame> <scanline> pass <tick>" / "op <pc> <op>" / "nmi".
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "7360")
local TO = tonumber(os.getenv("INTRO_TO") or "7600")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local log = io.open(OUT .. "cost.txt", "w")
local function where()
  local st = emu.getState()
  return st["ppu.frameCount"], st["ppu.scanline"], st
end
emu.addEventCallback(function()
  local f = emu.getState()["ppu.frameCount"]
  if f > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
emu.addEventCallback(function()
  local f, line = where()
  if f >= FROM then log:write(string.format("%d %d nmi\n", f, line)) end
end, emu.eventType.nmi)
emu.addMemoryCallback(function()
  local f, line = where()
  if f < FROM then return end
  log:write(string.format("%d %d pass %04X\n", f, line, emu.read(0x0B19, W) | (emu.read(0x0B1A, W) << 8)))
end, emu.callbackType.exec, 0x8EE41F, 0x8EE41F)
emu.addMemoryCallback(function()
  local f, line, st = where()
  if f < FROM then return end
  local pc = emu.read(0x82, W) | (emu.read(0x83, W) << 8) | (emu.read(0x84, W) << 16)
  log:write(string.format("%d %d op %06X %02X\n", f, line, pc, st["cpu.a"] & 0xFF))
end, emu.callbackType.exec, 0x8CD48B, 0x8CD48B)
