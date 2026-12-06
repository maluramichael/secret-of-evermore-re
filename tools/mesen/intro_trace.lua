-- Script trace of the intro (Podunk 1965 to "Now what?", maps 49, 2, 50, 3, 70) for re-evermore's intro scene
-- (engine/scene/intro, tests/test_intro.cpp). Runs the slice oracle (tools/mesen/slice_oracle.lua, same inputs and
-- frame numbers, usually resumed from the savestate of checkpoint 20) and records on top of it:
--
--   passes.txt  one line per main-loop pass, taken at $8EE41F (tick counter $0B19 already incremented, before the
--               $143E check and the script runner $8CD3E2), i.e. the state the previous pass left behind:
--               "<frame> <tick> k=v ..." (hex): g = runner guard $1438 (non-zero inside a text, the runner is
--               skipped), m = map $0ADB, b = INIDISP shadow $0106, fd = fade request $0B83, tx/ty/sp = camera
--               target and speed $242B/$242D/$242F, bf/c1 = camera $BF/$C1, cx/cy = view $59/$5B, fr = $0F3A,
--               so = song $0E4D, sh = screen shake on $C3 (SCREEN_SHAKE $8D), fl = flag bytes $22E9-$2300, vb = words $2834-$2873, tw = text window struct
--               $034D-$0378, list = slot list (slot:pc/state/arg32/parent/entity), ent = entity chain from $3DDF
--               (next at +$5E): addr:x/y/+$3C/+$06-+$0B/+$10/+$12/+$22.
--   ops.txt     one line per script opcode dispatched ($8CD48B): "<frame> <tick> <pc> <op> <slot>".
--   events.txt  "load <frame> <map>" at the map loader $908F68.
--
-- Env: INTRO_OUT (dir, trailing slash), INTRO_FIRST (first frame to record, default 2600), INTRO_ORACLE_LUA (path
-- of slice_oracle.lua), plus the oracle's own variables (SOE_ORACLE_OUT, SOE_UNTIL, SOE_RESUME_MSS, ...).
local OUT = os.getenv("INTRO_OUT") or "./"
local FIRST = tonumber(os.getenv("INTRO_FIRST") or "2600")

dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local function b8(a) return emu.read(a, W) end
local function w16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end
local function hex(from, to)
  local t = {}
  for a = from, to do t[#t + 1] = string.format("%02X", emu.read(a, W)) end
  return table.concat(t)
end

local passes = io.open(OUT .. "passes.txt", "w")
local ops = io.open(OUT .. "ops.txt", "w")
local events = io.open(OUT .. "events.txt", "w")
local frame = 0

emu.addEventCallback(function()
  local st = emu.getState()
  frame = st["ppu.frameCount"] + 1
end, emu.eventType.endFrame)

emu.addMemoryCallback(function()
  if frame < FIRST then return end
  local s = string.format(
    "%d %04X%04X g=%04X m=%04X b=%02X fd=%04X tx=%04X ty=%04X sp=%04X bf=%04X c1=%04X cx=%04X cy=%04X fr=%04X so=%04X"
    .. " sh=%04X",
    frame, w16(0x0B1B), w16(0x0B19), w16(0x1438), w16(0x0ADB), b8(0x0106), w16(0x0B83), w16(0x242B), w16(0x242D),
    w16(0x242F), w16(0xBF), w16(0xC1), w16(0x59), w16(0x5B), w16(0x0F3A), w16(0x0E4D), w16(0xC3))
  local list, i = {}, 0
  while i < 40 do
    local sl = w16(0x2F28 + 2 * i)
    if sl == 0 then break end
    list[#list + 1] = string.format("%04X:%02X%04X/%X/%04X%04X/%X/%X", sl, b8(sl + 2), w16(sl), w16(sl + 3),
      w16(sl + 7), w16(sl + 5), w16(sl + 11), w16(sl + 13))
    i = i + 1
  end
  local ent, e, n = {}, w16(0x3DDF), 0
  while e ~= 0 and e ~= 0xFFFF and n < 40 do
    ent[#ent + 1] = string.format("%04X:%04X/%04X/%04X/%02X%04X/%02X%04X/%04X/%04X/%04X", e, w16(e + 0x1A),
      w16(e + 0x1C), w16(e + 0x3C), b8(e + 8), w16(e + 6), b8(e + 11), w16(e + 9), w16(e + 0x10), w16(e + 0x12),
      w16(e + 0x22))
    e = w16(e + 0x5E)
    n = n + 1
  end
  passes:write(s, " fl=", hex(0x22E9, 0x2300), " vb=", hex(0x2834, 0x2873), " tw=", hex(0x034D, 0x0378),
    " list=", table.concat(list, ","), " ent=", table.concat(ent, ","), "\n")
end, emu.callbackType.exec, 0x8EE41F, 0x8EE41F)

emu.addMemoryCallback(function()
  if frame < FIRST then return end
  local pc = w16(0x82) | (b8(0x84) << 16)
  ops:write(string.format("%d %04X %06X %02X %04X\n", frame, w16(0x0B19), pc,
    emu.read(pc, emu.memType.snesDebug), w16(0x7E)))
end, emu.callbackType.exec, 0x8CD48B, 0x8CD48B)

emu.addMemoryCallback(function()
  events:write(string.format("load %d %d\n", frame, w16(0x0ADB)))
end, emu.callbackType.exec, 0x908F68, 0x908F68)

emu.addEventCallback(function() passes:close(); ops:close(); events:close() end, emu.eventType.scriptEnded)
