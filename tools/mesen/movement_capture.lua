-- Movement capture for re-evermore step S6 (first playable map, docs/movement.md): loads a slice-oracle
-- savestate at the reset vector, drives the pad with a fixed input script and streams one record per frame.
-- Optionally it also writes an instruction trace of chosen frames (exploration).
--
-- Env:
--   MOVE_MSS     savestate (e.g. <oracle>/72-erste-spielbare-karte/savestate.mss)
--   MOVE_OUT     output directory, trailing slash, must exist
--   MOVE_INPUTS  input script, segments "<buttons>:<frames>" separated by commas, buttons joined with "+"
--                ("none", a b x y l r select start up down left right), e.g. "none:52,up:26,right+up:10"
--   MOVE_TRACE   optional "a-b": instruction trace of frames a..b to exec.txt ("pc p a x y d dbr s" per line,
--                "F n" before the instructions of frame n+1)
--   MOVE_POKE    optional "x,y": put the boy ($4EA3/$4EA5) there right after loading, before init_wram.bin is
--                written (cell fields +$3A/+$3C stay as they were, on both sides of a comparison)
--
-- Frame numbering: frame 1 is the first frame drawn after the savestate; its buttons are MOVE_INPUTS frame 1.
-- The pad state set at inputPolled of frame n is what the game reads in frame n, so a step in frame n shows
-- in the record of frame n.
--
-- Output:
--   init_wram.bin  WRAM (128 KiB) right after loading the savestate
--   frames.bin     per frame (little-endian): magic "MV02", frame u32 (relative), ppu frame u32, held u16,
--                  pad u16, then
--                    WRAM $0000-$2FFF   (12288)  direct page, pad, camera, $0F38, $0F44, camera window $23E9-$242F
--                    WRAM $3DDF-$50FF   (4897)   actor chain head, monster slots, boy, dog, display list
--                    WRAM $7D51-$AE61   (12561)  sprite tables and OAM shadow (engine/sprite/sprite_snes.h)
--                    OAM                (544)
--                    VRAM $C000-$FFFF   (16384)  sprite characters
--                    VRAM $0000-$0FFF   (4096)   BG1 and BG2 tilemaps
--                    CGRAM              (512)
--                    BG1 hofs, vofs, BG2 hofs, vofs (u16 each, emu.getState)
--                  = 51290 bytes per record after the 16-byte head
local OUT = os.getenv("MOVE_OUT") or "./"
local MSS = os.getenv("MOVE_MSS")
local inputs, total = {}, 0
for b, n in string.gmatch(os.getenv("MOVE_INPUTS") or "", "([%a%+]+):(%d+)") do
  inputs[#inputs + 1] = { b, tonumber(n) }
  total = total + tonumber(n)
end
local px, py = string.match(os.getenv("MOVE_POKE") or "", "(%d+),(%d+)")
local t0, t1 = string.match(os.getenv("MOVE_TRACE") or "", "(%d+)-(%d+)")
t0, t1 = tonumber(t0 or "0"), tonumber(t1 or "-1")

local WR = emu.memType.snesWorkRam
local VR = emu.memType.snesVideoRam
local OAM = emu.memType.snesSpriteRam
local CG = emu.memType.snesCgRam
local DBG = emu.memType.snesDebug
local RESET_VEC = emu.read16(0xFFFC, DBG)
local BTN = { "a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right" }

local rel = 0
local loaded = false
local bin = io.open(OUT .. "frames.bin", "wb")
local exec = t1 >= t0 and io.open(OUT .. "exec.txt", "w") or nil
local tracing = false

local function buttonsAt(f)
  local acc = 0
  for _, s in ipairs(inputs) do
    acc = acc + s[2]
    if f <= acc then
      local h = {}
      for k in string.gmatch(s[1], "[^%+]+") do if k ~= "none" then h[k] = true end end
      return h
    end
  end
  return {}
end
local function mask(h)
  local m = 0
  for i, k in ipairs(BTN) do if h[k] then m = m | (1 << (i - 1)) end end
  return m
end
local function block(mt, from, to)
  local t = {}
  for i = from, to - 1 do t[#t + 1] = string.char(emu.read(i, mt)) end
  return table.concat(t)
end
local function u16(v) return string.char(v & 0xFF, (v >> 8) & 0xFF) end
local function u32(v) return string.char(v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF) end

emu.addMemoryCallback(function()
  if loaded then return end
  loaded = true
  local f = io.open(MSS, "rb"); local d = f:read("a"); f:close()
  emu.loadSavestate(d)
  if px then
    local x, y = tonumber(px), tonumber(py)
    emu.write(0x4EA3, x & 0xFF, WR); emu.write(0x4EA4, x >> 8, WR)
    emu.write(0x4EA5, y & 0xFF, WR); emu.write(0x4EA6, y >> 8, WR)
  end
  local h = io.open(OUT .. "init_wram.bin", "wb"); h:write(block(WR, 0, 0x20000)); h:close()
end, emu.callbackType.exec, RESET_VEC, RESET_VEC)

emu.addEventCallback(function()
  if loaded then emu.setInput(buttonsAt(rel + 1), 0) end
end, emu.eventType.inputPolled)

if exec then
  emu.addMemoryCallback(function(addr)
    if not tracing then return end
    local s = emu.getState()
    exec:write(string.format("%06X %02X %04X %04X %04X %04X %02X %04X\n", addr, s["cpu.ps"], s["cpu.a"], s["cpu.x"],
      s["cpu.y"], s["cpu.d"], s["cpu.dbr"], s["cpu.sp"]))
  end, emu.callbackType.exec, 0x000000, 0xFFFFFF)
end

emu.addEventCallback(function()
  if not loaded then return end
  rel = rel + 1
  local st = emu.getState()
  local rec = { "MV02", u32(rel), u32(st["ppu.frameCount"]), u16(mask(buttonsAt(rel))),
    u16(emu.read(0x0EC8, WR) | emu.read(0x0EC9, WR) << 8),
    block(WR, 0x0000, 0x3000), block(WR, 0x3DDF, 0x5100), block(WR, 0x7D51, 0xAE62), block(OAM, 0, 544),
    block(VR, 0xC000, 0x10000), block(VR, 0, 0x1000), block(CG, 0, 0x200),
    u16(st["ppu.layers[0].hscroll"]), u16(st["ppu.layers[0].vscroll"]), u16(st["ppu.layers[1].hscroll"]),
    u16(st["ppu.layers[1].vscroll"]) }
  bin:write(table.concat(rec))
  if exec then
    exec:write(string.format("F %d\n", rel))
    tracing = rel + 1 >= t0 and rel + 1 <= t1
  end
  if rel >= total then
    bin:close()
    if exec then exec:close() end
    emu.stop(0)
  end
end, emu.eventType.endFrame)
