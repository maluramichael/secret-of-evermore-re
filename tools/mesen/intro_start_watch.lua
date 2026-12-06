-- Exploration for re-evermore's intro scene: who writes the script state between the name entry (checkpoint 20) and
-- the first main-loop pass of map 49 (frame 2647). Runs the slice oracle (resumed from checkpoint 20) and logs every
-- write to the watched WRAM bytes with frame and CPU PC to INTRO_OUT/start_writes.txt, until frame 2648.
-- Env: INTRO_OUT, INTRO_ORACLE_LUA, plus the oracle's variables (SOE_ORACLE_OUT, SOE_RESUME_MSS, ...).
local OUT = os.getenv("INTRO_OUT") or "./"
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local log = io.open(OUT .. "start_writes.txt", "w")
local frame = 0
emu.addEventCallback(function()
  frame = emu.getState()["ppu.frameCount"] + 1
  if frame > 2648 then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)

local watched = { 0x22EA, 0x22FA, 0x22FB, 0x2834, 0x0377, 0x294E, 0x4EA3, 0x4EA5, 0x0106, 0x242B, 0x242F }
for _, a in ipairs(watched) do
  emu.addMemoryCallback(function(addr, value)
    if frame < 2598 then return end
    local ok, st = pcall(emu.getState)
    if not ok then st = {} end
    log:write(string.format("%d %06X=%02X pc=%02X%04X\n", frame, addr, value, st["cpu.k"] or 0, st["cpu.pc"] or 0))
  end, emu.callbackType.write, 0x7E0000 + a, 0x7E0000 + a)
end
