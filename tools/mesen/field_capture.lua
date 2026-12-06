-- Field capture for the re-evermore map scene (engine/scene/field): runs the slice oracle
-- (tools/mesen/slice_oracle.lua, same inputs, same frame numbers) and records on top of it
--   events.txt   one line per event: "load <frame> <map>" at the map loader entry $908F68,
--                "anim <frame>" at the tile-animation tick $90A1B9, "pal <frame>" at the palette-cycle
--                drain $90D582 after its pause check ($90D58C, skipped while $7E22EB bit 0 is set), "fill <frame> h0 v0 h1 v1" at the
--                full tilemap fill $90937E and "stream <frame> h0 v0 h1 v1" at the tilemap streaming $9098FF
--                (scroll shadows $010E/$0110/$0112/$0114 at that moment), "objs <frame> x a" at the object stamp loader $90A37C,
--                "oset <frame> x a inidisp", "otick <frame>", "ostamp <frame>" (Section 3 objects, see below),
--                "nmi <frame>" at the NMI handler $00823A; at every fill also bank7f_<frame>.bin (WRAM $7F0000-$7FFFFF)
--   frames.bin   for every frame inside FIELD_RANGES one record (little-endian):
--                frame u32, map u16, cam_x u16, cam_y u16, hofs[0..3] u16, vofs[0..3] u16,
--                tm, ts, cgwsel, cgadsub, inidisp (u8 each, from emu.getState), pad u8 x3,
--                CGRAM 512 bytes, VRAM $0000-$17FF (BG1/BG2/BG3 tilemaps), VRAM $4000-$BFFF (BG characters),
--                WRAM $0000-$1FFF and $4FE0-$507F (field state: camera, shadows, stream buffers, cycles, animation)
-- "<frame>" is ppu.frameCount of the frame that is being drawn when the event happens (its endFrame number).
--
-- Env: FIELD_OUT (dir, trailing slash), FIELD_RANGES ("2600-2700,12700-13500"), FIELD_ORACLE_LUA (path of
-- slice_oracle.lua), plus the oracle's own variables (SOE_ORACLE_OUT, SOE_UNTIL, ...).
local OUT = os.getenv("FIELD_OUT") or "./"
local ranges = {}
for a, b in string.gmatch(os.getenv("FIELD_RANGES") or "", "(%d+)-(%d+)") do
  ranges[#ranges + 1] = { tonumber(a), tonumber(b) }
end
local function wanted(f)
  for _, r in ipairs(ranges) do if f >= r[1] and f <= r[2] then return true end end
  return false
end

dofile(os.getenv("FIELD_ORACLE_LUA"))

local WR = emu.memType.snesWorkRam
local VR = emu.memType.snesVideoRam
local CG = emu.memType.snesCgRam
local current = 0       -- frameCount of the frame being drawn
local ev = io.open(OUT .. "events.txt", "w")
local bin = io.open(OUT .. "frames.bin", "wb")

local function event(name, extra)
  ev:write(name .. " " .. current .. (extra and (" " .. extra) or "") .. "\n")
  ev:flush()
end
emu.addMemoryCallback(function() event("load", tostring(emu.read(0x0ADB, WR))) end, emu.callbackType.exec, 0x908F68, 0x908F68)
emu.addMemoryCallback(function() event("anim") end, emu.callbackType.exec, 0x90A1B9, 0x90A1B9)
emu.addMemoryCallback(function() event("pal") end, emu.callbackType.exec, 0x90D58C, 0x90D58C)
local function shadows()
  local function w(a) return emu.read(a, WR) | emu.read(a + 1, WR) << 8 end
  return string.format("%d %d %d %d", w(0x010E), w(0x0110), w(0x0112), w(0x0114))
end
emu.addMemoryCallback(function()
  local ok, st = pcall(emu.getState)
  event("objs", ok and string.format("%d %d", st["cpu.x"], st["cpu.a"]) or "?")
end, emu.callbackType.exec, 0x90A37C, 0x90A37C)
emu.addMemoryCallback(function()
  event("fill", shadows())
  -- bank $7F as the fill reads it (grid, stamps and whatever lies behind them)
  local h = io.open(OUT .. "bank7f_" .. current .. ".bin", "wb")
  local t = {}
  for i = 0x10000, 0x1FFFF do t[#t + 1] = string.char(emu.read(i, WR)) end
  h:write(table.concat(t)); h:close()
end, emu.callbackType.exec, 0x90937E, 0x90937E)
emu.addMemoryCallback(function() event("stream", shadows()) end, emu.callbackType.exec, 0x9098FF, 0x9098FF)
emu.addMemoryCallback(function() event("nmi") end, emu.callbackType.exec, 0x00823A, 0x00823A)
-- Section 3 objects: set at $90A372 (X object, A target with bit 15 = immediate, INIDISP shadow $0106), the
-- per-frame tick call at $909842 and the stamp continuation call at $90988F (after streaming).
emu.addMemoryCallback(function()
  local ok, st = pcall(emu.getState)
  event("oset", ok and string.format("%d %d %d", st["cpu.x"], st["cpu.a"], emu.read(0x0106, WR)) or "?")
end, emu.callbackType.exec, 0x90A372, 0x90A372)
emu.addMemoryCallback(function() event("otick") end, emu.callbackType.exec, 0x909842, 0x909842)
emu.addMemoryCallback(function() event("ostamp") end, emu.callbackType.exec, 0x90988F, 0x90988F)

local function u16(v) return string.char(v & 0xFF, (v >> 8) & 0xFF) end
local function block(mt, from, to)
  local t = {}
  for i = from, to - 1 do t[#t + 1] = string.char(emu.read(i, mt)) end
  return table.concat(t)
end

emu.addEventCallback(function()
  local st = emu.getState()
  local f = st["ppu.frameCount"]
  current = f + 1
  if not wanted(f) then return end
  local rec = { string.char(f & 0xFF, (f >> 8) & 0xFF, (f >> 16) & 0xFF, (f >> 24) & 0xFF),
    u16(emu.read(0x0ADB, WR)), u16(emu.read(0x59, WR) | emu.read(0x5A, WR) << 8),
    u16(emu.read(0x5B, WR) | emu.read(0x5C, WR) << 8) }
  for i = 0, 3 do rec[#rec + 1] = u16(st["ppu.layers[" .. i .. "].hscroll"]) end
  for i = 0, 3 do rec[#rec + 1] = u16(st["ppu.layers[" .. i .. "].vscroll"]) end
  local b = st["ppu.screenBrightness"] | (st["ppu.forcedBlank"] and 0x80 or 0)
  rec[#rec + 1] = string.char(st["ppu.mainScreenLayers"], st["ppu.subScreenLayers"], 0, st["ppu.colorMathEnabled"], b, 0, 0, 0)
  rec[#rec + 1] = block(CG, 0, 0x200)
  rec[#rec + 1] = block(VR, 0, 0x1800)
  rec[#rec + 1] = block(VR, 0x4000, 0xC000)
  rec[#rec + 1] = block(WR, 0, 0x2000)
  rec[#rec + 1] = block(WR, 0x4FE0, 0x5080)
  bin:write(table.concat(rec))
  bin:flush()
end, emu.eventType.endFrame)

emu.addEventCallback(function() ev:close(); bin:close() end, emu.eventType.scriptEnded)
