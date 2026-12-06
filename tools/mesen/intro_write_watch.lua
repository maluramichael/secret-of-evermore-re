-- Exploration for re-evermore's intro scene: who writes a WRAM range (WATCH_LO..WATCH_HI, CPU addresses like
-- 0x7E6267) between INTRO_FROM and INTRO_TO. Runs the slice oracle (resumed from a checkpoint); output
-- INTRO_OUT/writes.txt: CPU writes "<frame> <scanline> <pc> <addr> <value>" (at most 400 lines) and, because DMA
-- into WRAM does not reach the write callback, "<frame> changed <hex of the range>" whenever the range differs at
-- the end of a frame.
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "0")
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
local LO = tonumber(os.getenv("WATCH_LO"))
local HI = tonumber(os.getenv("WATCH_HI"))
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local log = io.open(OUT .. "writes.txt", "w")
local lines = 0
local last = ""
emu.addEventCallback(function()
  local f = emu.getState()["ppu.frameCount"]
  if f > TO then log:close(); emu.stop(0); return end
  local t = {}
  for a = LO, HI do t[#t + 1] = string.format("%02X", emu.read(a & 0x1FFFF, W)) end
  local now = table.concat(t)
  if now ~= last and f >= FROM then log:write(string.format("%d changed %s\n", f, now)) end
  last = now
end, emu.eventType.endFrame)
emu.addMemoryCallback(function(addr, value)
  local st = emu.getState()
  local f = st["ppu.frameCount"]
  if f < FROM or lines >= 400 then return end
  lines = lines + 1
  log:write(string.format("%d %d %02X%04X %06X %02X\n", f, st["ppu.scanline"], st["cpu.k"], st["cpu.pc"], addr, value))
end, emu.callbackType.write, LO, HI)
