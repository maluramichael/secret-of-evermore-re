-- Exploration for re-evermore's intro scene: whole WRAM (128 KiB) at chosen moments, to diff the engine's state
-- against the original. Runs the slice oracle (tools/mesen/slice_oracle.lua, usually resumed from checkpoint 20).
--
--   pass_<frame>_<tick>.bin  WRAM at $8EE41F (start of a main-loop pass, the moment intro_trace.lua records) for the
--                            first INTRO_PASSES passes from INTRO_FROM on
--   end_<frame>.bin          WRAM at the end of each frame listed in INTRO_ENDS (comma separated)
--
-- Stops after INTRO_TO. Env: INTRO_OUT (dir, trailing slash), INTRO_FROM, INTRO_TO, INTRO_PASSES (default 3),
-- INTRO_ENDS, INTRO_ORACLE_LUA. Run it with tools/field/intro_cost.py <out> <oracle> <from-cp> <until> <first>
-- <last> intro_wram_dump.lua INTRO_PASSES=3 INTRO_ENDS=2619,2646.
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "0")
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
local PASSES = tonumber(os.getenv("INTRO_PASSES") or "3")
local ENDS = {}
for f in string.gmatch(os.getenv("INTRO_ENDS") or "", "%d+") do ENDS[tonumber(f)] = true end
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local function dump(name)
  local f = io.open(OUT .. name, "wb")
  local chunk = {}
  for a = 0, 0x1FFFF do
    chunk[#chunk + 1] = string.char(emu.read(a, W))
    if #chunk == 4096 then f:write(table.concat(chunk)); chunk = {} end
  end
  f:write(table.concat(chunk))
  f:close()
end
local function w16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end

local frame = 0
local done = 0
emu.addEventCallback(function()
  local f = emu.getState()["ppu.frameCount"]
  if ENDS[f] then dump(string.format("end_%d.bin", f)) end
  frame = f + 1
  if f > TO then emu.stop(0) end
end, emu.eventType.endFrame)

emu.addMemoryCallback(function()
  if frame < FROM or done >= PASSES then return end
  done = done + 1
  dump(string.format("pass_%d_%04X.bin", frame, w16(0x0B19)))
end, emu.callbackType.exec, 0x8EE41F, 0x8EE41F)
