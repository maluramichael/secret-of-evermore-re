-- Exploration for re-evermore's intro scene: every executed instruction of the script opcodes listed in WATCH_OPS
-- (comma-separated handler addresses, e.g. "0x8CE0DA") from handler entry until the dispatcher runs again ($8CD48B),
-- between INTRO_FROM and INTRO_TO, at most WATCH_MAX opcode runs. Output INTRO_OUT/exec.txt in the format of
-- tools/exec_listing.py: "F <frame>" lines, then "<pc> <p> <a> <x> <y> <d> <dbr> <sp>" (hex).
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "0")
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
local MAX = tonumber(os.getenv("WATCH_MAX") or "8")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local log = io.open(OUT .. "exec.txt", "w")
local on, runs, last_frame = false, 0, -1
emu.addEventCallback(function()
  if emu.getState()["ppu.frameCount"] > TO or runs > MAX then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
local function start()
  local f = emu.getState()["ppu.frameCount"]
  if f < FROM or runs >= MAX then return end
  on = true
  runs = runs + 1
end
for a in string.gmatch(os.getenv("WATCH_OPS") or "", "[^,]+") do
  local addr = tonumber(a)
  emu.addMemoryCallback(start, emu.callbackType.exec, addr, addr)
end
emu.addMemoryCallback(function() on = false end, emu.callbackType.exec, 0x8CD48B, 0x8CD48B)
emu.addMemoryCallback(function(addr)
  if not on then return end
  local st = emu.getState()
  local f = st["ppu.frameCount"]
  if f ~= last_frame then log:write(string.format("F %d\n", f)); last_frame = f end
  log:write(string.format("%06X %02X %04X %04X %04X %04X %02X %04X\n", addr, st["cpu.ps"], st["cpu.a"], st["cpu.x"],
    st["cpu.y"], st["cpu.d"], st["cpu.dbr"], st["cpu.sp"]))
end, emu.callbackType.exec, 0x800000, 0xFFFFFF)
