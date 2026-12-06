-- Exploration for re-evermore's intro scene: every frame wait ($80858C) and every main-loop pass called from
-- elsewhere ($8EE3EF) with frame and caller (return address on the stack), between INTRO_FROM and INTRO_TO.
-- Runs the slice oracle resumed from a checkpoint; output INTRO_OUT/waits.txt.
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "2600")
local TO = tonumber(os.getenv("INTRO_TO") or "5200")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local log = io.open(OUT .. "waits.txt", "w")
local frame = 0
emu.addEventCallback(function()
  frame = emu.getState()["ppu.frameCount"] + 1
  if frame > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)

local function caller(name)
  return function()
    if frame < FROM then return end
    local st = emu.getState()
    local s = st["cpu.sp"]
    local D = emu.memType.snesWorkRam
    local lo, hi, bank = emu.read(s + 1, D), emu.read(s + 2, D), emu.read(s + 3, D)
    log:write(string.format("%d %s from %02X%04X\n", frame, name, bank, (hi << 8 | lo) - 3))
  end
end
emu.addMemoryCallback(caller("wait"), emu.callbackType.exec, 0x80858C, 0x80858C)
emu.addMemoryCallback(caller("pass"), emu.callbackType.exec, 0x8EE3EF, 0x8EE3EF)
