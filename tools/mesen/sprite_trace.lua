-- Sprite trace for re-evermore (engine/sprite, tests/test_sprite.cpp): replays the slice oracle's inputs from
-- power-on and logs, frame by frame, every call into the sprite engine of the game, so that a rebuild of the
-- OAM/VRAM/CGRAM side can be checked byte for byte at every oracle checkpoint. Layout of the engine: docs/oam.md.
--
-- Inputs come from the oracle's trace.csv (column "held", the buttons the game polls in that frame), with the
-- same Mesen switches and the same SRAM reset as tools/mesen/slice_oracle.lua, so the run is the oracle run.
-- Mesen only through soe.mesen.run (one emulator per machine), in the folder secret-of-evermore-re:
--
--   uv run python -c "from soe.mesen import run; import os; p = run('tools/mesen/sprite_trace.lua', timeout=3600,
--     args=['--snes.ramPowerOnState=AllZeros', '--snes.port1.type=SnesController',
--           '--snes.disableFrameSkipping=true', '--timeout=3500']); print(p.returncode)"
--
-- Environment:
--   SOE_TRACE_CSV   the oracle's trace.csv (inputs)
--   SOE_OUT         output file (sprite trace, text)
--   SOE_END         last frame to log (default 19240)
--   SOE_CP_FRAMES   comma-separated frames at which the PPU OAM is written as an "O" line (to detect a trace
--                   that no longer matches the oracle)
--
-- Output: one event per line, in execution order. "f N" closes frame N (endFrame, frame numbers as in the
-- oracle: Mesen frameCount, first frame 0); the events before it happened during frame N.
--   I                       full init $808E99
--   R d9                    reset $808F84 (D9 at entry; returns at once when 0)
--   C x y a m ptr ret b d3  sprite_compose $809032 (DP $02, $04, $06, $07 at entry, [$26] 24 bit, return address,
--                           load budget $D8 and OAM offset $D3 at entry, for checking)
--   W x y a m ptr ret       re-entry $80903F (display-list walker); m is $07 before the TRB, the mask is m & $FE
--   Z                       finalize $808FED
--   N f3c d9 f3e            NMI at $80825C: $0F3C, $D9, $0F3E (sprite upload and OAM DMA only if $0F3C = 0 and
--                           $D9 != 0, CGRAM queue only if $0F3E = 0)
--   S a b                   reserve $808DB4 (DP $2E, $30)
--   U                       unreserve $808E51
--   B n                     tile animation $90A288 (DP $02 = 10 - BG tile uploads; takes 12 * uploads from $D8)
--   P ptr x blank           OBJ palette loader $90CF5D (A = pointer in bank $90, X = 2 * row, $0106 bit 7)
--   G idx hex               CGRAM write at colour idx >= 128 that does not come from a palette-loader call
--   V word vmain hex        VRAM DMA at word >= $6000 outside the NMI sprite upload (data as transferred)
--   v word lo|hi val        CPU write to $2118/$2119 at word >= $6000
--   Q n / q val             OAM DMA (n bytes) / CPU write to $2104 outside the NMI and the full init
--   H hex                   the OAM shadow $7EAC42 (544 bytes) after a finalize, when it changed
--   O hex                   PPU OAM at a frame of SOE_CP_FRAMES (endFrame)
local OUT_PATH = os.getenv("SOE_OUT") or "sprite_trace.txt"
local CSV = os.getenv("SOE_TRACE_CSV") or ""
local END = tonumber(os.getenv("SOE_END") or "19240")
local WR = emu.memType.snesWorkRam
local DBG = emu.memType.snesDebug
local OAM = emu.memType.snesSpriteRam
local SR = emu.memType.snesSaveRam
local RESET_VEC = emu.read16(0xFFFC, DBG)

local out = io.open(OUT_PATH, "w")
local function rd(a) return emu.read(a, WR) end
local function rd16(a) return emu.read(a, WR) | (emu.read(a + 1, WR) << 8) end
local function rd24(a) return rd16(a) | (rd(a + 2) << 16) end
local function hex(read, base, n)
  local t = {}
  for i = 0, n - 1 do t[#t + 1] = string.format("%02X", read(base + i)) end
  return table.concat(t)
end

-- Inputs: held mask per frame from trace.csv (bits a, b, x, y, l, r, select, start, up, down, left, right).
local heldOf = {}
do
  local f = assert(io.open(CSV, "r"), "SOE_TRACE_CSV not readable: " .. CSV)
  local header = f:read("l")
  local col = 0
  local i = 0
  for name in header:gmatch("[^,]+") do i = i + 1; if name == "held" then col = i end end
  assert(col > 0, "trace.csv without column held")
  for line in f:lines() do
    local j, fr, h = 0, nil, nil
    for v in line:gmatch("[^,]+") do
      j = j + 1
      if j == 1 then fr = tonumber(v) elseif j == col then h = tonumber(v); break end
    end
    if fr then heldOf[fr] = h or 0 end
  end
  f:close()
end
local BTN = { "a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right" }
local function inputFor(fr)
  local m, t = heldOf[fr] or 0, {}
  for i, k in ipairs(BTN) do t[k] = (m & (1 << (i - 1))) ~= 0 end
  return t
end

local cpFrames = {}
for v in (os.getenv("SOE_CP_FRAMES") or ""):gmatch("[^,]+") do cpFrames[tonumber(v)] = true end

local frame = -1
local held = inputFor(0)
local stopped = false
local function finish(code)
  if stopped then return end
  stopped = true
  out:close()
  emu.stop(code)
end
local function guard(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then out:write("E ", tostring(err), "\n"); finish(4) end
  end
end

-- Power-on: SRAM cleared at the reset vector, as in slice_oracle.lua.
local resetDone = false
emu.addMemoryCallback(guard(function()
  if resetDone then return end
  resetDone = true
  for i = 0, emu.getMemorySize(SR) - 1 do emu.write(i, 0, SR) end
end), emu.callbackType.exec, RESET_VEC, RESET_VEC)

emu.addEventCallback(function() emu.setInput(held, 0) end, emu.eventType.inputPolled)

local function exec(addr, fn) emu.addMemoryCallback(guard(fn), emu.callbackType.exec, addr, addr) end
local function returnAddr()
  local sp = emu.getState()["cpu.sp"]
  return (emu.read(sp + 1, DBG) | (emu.read(sp + 2, DBG) << 8) | (emu.read(sp + 3, DBG) << 16)) + 1
end
local function compose(tag)
  return function()
    out:write(string.format("%s %04X %04X %02X %02X %06X %06X %02X %04X\n", tag, rd16(0x02), rd16(0x04), rd(0x06),
      rd(0x07), rd24(0x26), returnAddr(), rd(0xD8), rd16(0xD3)))
  end
end

exec(0x808E99, function() out:write("I\n") end)
exec(0x808F84, function() out:write(string.format("R %d\n", rd(0xD9))) end)
exec(0x809032, compose("C"))
exec(0x80903F, compose("W"))
exec(0x808DB4, function() out:write(string.format("S %04X %04X\n", rd16(0x2E), rd16(0x30))) end)
exec(0x808E51, function() out:write("U\n") end)
-- Tile animation $90A288: each BG tile upload of this frame takes 12 budget points from the sprites; "B" logs
-- DP $02 there (10 minus the number of uploads).
exec(0x90A288, function() out:write(string.format("B %d\n", rd16(0x02))) end)

local lastShadow = ""
exec(0x808FED, function() out:write("Z\n") end)
exec(0x809030, function()           -- RTL of the finalize: shadow complete
  local s = hex(function(a) return rd(a) end, 0xAC42, 544)
  if s ~= lastShadow then out:write("H ", s, "\n"); lastShadow = s end
end)

-- NMI: flags, and the windows in which the game itself uploads sprite tiles and OAM.
local inSpriteUpload, inOamDma = false, false
exec(0x80825C, function()
  out:write(string.format("N %d %d %d\n", rd16(0x0F3C) & 0xFF, rd(0xD9), rd(0x0F3E)))
end)
exec(0x808268, function() inSpriteUpload = true end)
exec(0x8082E9, function() inSpriteUpload = false; inOamDma = true end)
exec(0x808314, function() inOamDma = false end)   -- a few instructions after the DMA: its bytes arrive after the next exec
exec(0x808F11, function() inOamDma = true end)
exec(0x808F29, function() inOamDma = false end)

-- OBJ palette loader: its CGRAM upload (direct DMA in forced blank, or a queue entry the NMI sends later) is
-- rebuilt by the engine, every other CGRAM write to the OBJ rows is logged with its data.
local inPalette = false
local minePending = {}              -- queue offsets ($1290) of entries made by the palette loader
local mineDma = false
exec(0x90CF5D, function()
  local st = emu.getState()
  out:write(string.format("P %04X %d %d\n", st["cpu.a"] & 0xFFFF, st["cpu.x"] & 0xFFFF, rd(0x0106) >> 7))
  inPalette = true
end)
exec(0x90CFD8, function() inPalette = false end)
exec(0x8085FA, function() if inPalette then minePending[rd16(0x1290)] = true end end)
exec(0x80839B, function()           -- NMI CGRAM queue, X = entry offset
  local x = emu.getState()["cpu.x"] & 0xFFFF
  mineDma = minePending[x] or false
  minePending[x] = nil
end)
exec(0x8083D5, function() mineDma = false end)

-- PPU ports. CPU and DMA writes both reach these callbacks byte by byte (DMA as bank $00 writes), so the port
-- addresses advance here exactly as in the PPU. Consecutive bytes are logged as one run.
local vmadd, vmain, cgadd, cgLow = 0, 0, 0, nil
local VINC = { 1, 32, 128, 128 }
local vrun, vnext = nil, nil       -- current VRAM run {word, half, vmain, bytes} and the next expected (word, half)
local grun = nil                    -- current CGRAM run {index, colours}
local oamWrites = 0
local function flushV()
  if vrun then
    out:write(string.format("V %04X %d %02X %s\n", vrun.word, vrun.half, vrun.vmain, table.concat(vrun.bytes)))
    vrun = nil
  end
end
local function flushG()
  if grun then out:write(string.format("G %d %s\n", grun.index, table.concat(grun.colours))); grun = nil end
end
local function flushQ()
  if oamWrites > 0 then out:write(string.format("Q %d\n", oamWrites)); oamWrites = 0 end
end
local function vramWrite(half, v)
  if vmadd >= 0x6000 and not inSpriteUpload then
    if not (vrun and vnext == vmadd * 2 + half and vrun.vmain == vmain) then
      flushV()
      vrun = { word = vmadd, half = half, vmain = vmain, bytes = {} }
    end
    vrun.bytes[#vrun.bytes + 1] = string.format("%02X", v)
  end
  local step = (half == 1) == ((vmain & 0x80) ~= 0)
  if (vmain & 0x0C) ~= 0 then out:write(string.format("X vmain %02X\n", vmain)) end
  if step then vmadd = (vmadd + VINC[(vmain & 3) + 1]) & 0x7FFF end
  if vrun then
    if half == 0 and not step then vnext = vmadd * 2 + 1 else vnext = vmadd * 2 end
  end
end
local function cgramWrite(v)
  if cgLow == nil then cgLow = v; return end
  if cgadd >= 128 and not mineDma and not inPalette then
    if not (grun and grun.index + #grun.colours == cgadd) then
      flushG()
      grun = { index = cgadd, colours = {} }
    end
    grun.colours[#grun.colours + 1] = string.format("%02X%02X", cgLow, v)
  end
  cgadd = (cgadd + 1) & 0xFF
  cgLow = nil
end
local function onPpu(addr, v)
  local r = addr & 0xFF
  if r == 0x15 then vmain = v
  elseif r == 0x16 then vmadd = (vmadd & 0xFF00) | v
  elseif r == 0x17 then vmadd = (vmadd & 0x00FF) | ((v & 0x7F) << 8)
  elseif r == 0x18 then vramWrite(0, v)
  elseif r == 0x19 then vramWrite(1, v)
  elseif r == 0x21 then cgadd = v; cgLow = nil
  elseif r == 0x22 then cgramWrite(v)
  elseif r == 0x04 and not inOamDma then oamWrites = oamWrites + 1 end
end
for b = 0, 0xFF do
  if b <= 0x3F or (b >= 0x80 and b <= 0xBF) then
    emu.addMemoryCallback(guard(onPpu), emu.callbackType.write, (b << 16) | 0x2104, (b << 16) | 0x2122)
  end
end

emu.addEventCallback(guard(function()
  if stopped then return end
  frame = frame + 1
  flushV(); flushG(); flushQ()
  if cpFrames[frame] then out:write("O ", hex(function(a) return emu.read(a, OAM) end, 0, 544), "\n") end
  out:write(string.format("f %d\n", frame))
  held = inputFor(frame + 1)
  if frame >= END then finish(0) end
end), emu.eventType.endFrame)
