-- Ground truth for the boot/logo/title screens, from power-on, one record per frame.
--
-- Frame F is ppu.frameCount at the startFrame event; everything recorded for F is the state at the
-- start of that frame (scanline 0), i.e. what the PPU uses to draw it. Per frame:
--   regs.txt   one line: F and the raw PPU registers (hex), built from the CPU writes ($2100-$2133,
--              all mirror banks) with the PPU's own write-twice latches. Field order as PpuRegs in
--              re-evermore engine/gfx/ppu.h.
--   cgram.bin  512 bytes per frame, appended
--   oam.bin    544 bytes per frame, appended
--   vram.txt   F and FNV-1a 32 of the 64 KiB VRAM
--   vram_all.bin  64 KiB per frame from SOE_VRAM_FROM on (analysis only)
-- At the frames listed in SOE_DUMP (comma separated): f<F>_vram.bin, _cgram.bin, _oam.bin, _wram.bin,
-- _regs.txt, _shot.png (the image of frame F, taken at its endFrame).
-- notes.txt: HDMA enables and CPU register writes during active display (both break the
-- "state at frame start" model), input applied, and a hash of SRAM at the first frame (the title flow
-- depends on it: empty SRAM leads from "Press START" to the name entry).
-- Env: SOE_OUT (dir, trailing slash), SOE_LAST (last frame, default 2300), SOE_DUMP,
--      SOE_INPUT ("F:buttons,F:buttons", buttons from start/a/b/x/y/l/r/select/up/down/left/right
--      joined with '+', held for SOE_HOLD frames, default 2).
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local LAST = tonumber(os.getenv("SOE_LAST") or "2300")
local VRAM_FROM = tonumber(os.getenv("SOE_VRAM_FROM") or "100000")  -- vram_all.bin: full VRAM per frame from here
local HOLD = tonumber(os.getenv("SOE_HOLD") or "2")
local CPU = emu.memType.snesMemory

local dumpAt = {}
for f in string.gmatch(os.getenv("SOE_DUMP") or "", "%d+") do dumpAt[tonumber(f)] = true end
local inputs = {}
for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end

-- raw register mirror -------------------------------------------------------------------------
local R = { inidisp = 0, obsel = 0, bgmode = 0, mosaic = 0, bgsc = {0, 0, 0, 0}, bg12nba = 0, bg34nba = 0,
  hofs = {0, 0, 0, 0}, vofs = {0, 0, 0, 0}, m7sel = 0, m7a = 0, m7b = 0, m7c = 0, m7d = 0, m7x = 0, m7y = 0,
  m7hofs = 0, m7vofs = 0, w12sel = 0, w34sel = 0, wobjsel = 0, wh0 = 0, wh1 = 0, wh2 = 0, wh3 = 0,
  wbglog = 0, wobjlog = 0, tm = 0, ts = 0, tmw = 0, tsw = 0, cgwsel = 0, cgadsub = 0, fixed = 0, setini = 0 }
local bgLatch, hLatch, m7Latch = 0, 0, 0
local simple = { [0x2100] = "inidisp", [0x2101] = "obsel", [0x2105] = "bgmode", [0x2106] = "mosaic",
  [0x210B] = "bg12nba", [0x210C] = "bg34nba", [0x211A] = "m7sel", [0x2123] = "w12sel", [0x2124] = "w34sel",
  [0x2125] = "wobjsel", [0x2126] = "wh0", [0x2127] = "wh1", [0x2128] = "wh2", [0x2129] = "wh3",
  [0x212A] = "wbglog", [0x212B] = "wobjlog", [0x212C] = "tm", [0x212D] = "ts", [0x212E] = "tmw",
  [0x212F] = "tsw", [0x2130] = "cgwsel", [0x2131] = "cgadsub", [0x2133] = "setini" }
local m7names = { [0x211B] = "m7a", [0x211C] = "m7b", [0x211D] = "m7c", [0x211E] = "m7d", [0x211F] = "m7x", [0x2120] = "m7y" }

local frame = -1
local inDisplay = false
local notes = {}

local function onReg(addr, v)
  local r = addr & 0xFFFF
  if inDisplay and r ~= 0x2104 and r ~= 0x2118 and r ~= 0x2119 and r ~= 0x2122 then
    notes[#notes + 1] = string.format("display-write F=%d %04X=%02X", frame, r, v)
  end
  if simple[r] then R[simple[r]] = v
  elseif r >= 0x2107 and r <= 0x210A then R.bgsc[r - 0x2106] = v
  elseif r >= 0x210D and r <= 0x2114 then
    local n = ((r - 0x210D) >> 1) + 1
    if (r & 1) == 1 then   -- HOFS
      R.hofs[n] = ((v << 8) | (bgLatch & ~7) | (hLatch & 7)) & 0x3FF
      hLatch = v
    else                   -- VOFS
      R.vofs[n] = ((v << 8) | bgLatch) & 0x3FF
    end
    bgLatch = v
    if r == 0x210D then R.m7hofs = ((v << 8) | m7Latch) & 0xFFFF; m7Latch = v end
    if r == 0x210E then R.m7vofs = ((v << 8) | m7Latch) & 0xFFFF; m7Latch = v end
  elseif m7names[r] then
    R[m7names[r]] = ((v << 8) | m7Latch) & 0xFFFF
    m7Latch = v
  elseif r == 0x2132 then
    local c = v & 0x1F
    if (v & 0x20) ~= 0 then R.fixed = (R.fixed & ~0x001F) | c end
    if (v & 0x40) ~= 0 then R.fixed = (R.fixed & ~0x03E0) | (c << 5) end
    if (v & 0x80) ~= 0 then R.fixed = (R.fixed & ~0x7C00) | (c << 10) end
  end
end

local function regsLine()
  local t = { R.inidisp, R.obsel, R.bgmode, R.mosaic, R.bgsc[1], R.bgsc[2], R.bgsc[3], R.bgsc[4], R.bg12nba,
    R.bg34nba, R.hofs[1], R.hofs[2], R.hofs[3], R.hofs[4], R.vofs[1], R.vofs[2], R.vofs[3], R.vofs[4], R.m7sel,
    R.m7a, R.m7b, R.m7c, R.m7d, R.m7x, R.m7y, R.m7hofs, R.m7vofs, R.w12sel, R.w34sel, R.wobjsel, R.wh0, R.wh1,
    R.wh2, R.wh3, R.wbglog, R.wobjlog, R.tm, R.ts, R.tmw, R.tsw, R.cgwsel, R.cgadsub, R.fixed, R.setini }
  local s = {}
  for i, v in ipairs(t) do s[i] = string.format("%X", v) end
  return table.concat(s, " ")
end

-- memory --------------------------------------------------------------------------------------
local function readMem(mt, len)
  local b = {}
  for i = 0, len - 1 do b[#b + 1] = string.char(emu.read(i, mt)) end
  return table.concat(b)
end
local function fnv(mt, len)
  local h = 0x811C9DC5
  for i = 0, len - 1 do h = ((h ~ emu.read(i, mt)) * 0x01000193) & 0xFFFFFFFF end
  return h
end
local function writeFile(path, data)
  local h = io.open(path, "wb"); h:write(data); h:close()
end

local fRegs = io.open(OUT .. "regs.txt", "w")
local fCg = io.open(OUT .. "cgram.bin", "wb")
local fOam = io.open(OUT .. "oam.bin", "wb")
local fVram = io.open(OUT .. "vram.txt", "w")
local fVramAll = nil
-- Game-logic ticks: completed passes of the tile animation $90A1B9 (once per main-loop pass) before each frame.
-- Under CPU load the main loop misses frames; ticks.txt maps every frame to the number of ticks done.
local fTicks = io.open(OUT .. "ticks.txt", "w")
local ticks = 0
emu.addMemoryCallback(function() ticks = ticks + 1 end, emu.callbackType.exec, 0x90A1B9, 0x90A1B9)
local pendingShot = nil

local function onStart()
  inDisplay = true
  local st = emu.getState()
  local first = frame < 0
  frame = st["ppu.frameCount"] or st.ppu.frameCount
  if first then
    -- The boot path reads SRAM ($306000/$306001, save check $8DC663): record what the run started with.
    notes[#notes + 1] = string.format("sram F=%d size=%d fnv=%08X byte0=%02X", frame,
      emu.getMemorySize(emu.memType.snesSaveRam), fnv(emu.memType.snesSaveRam, emu.getMemorySize(emu.memType.snesSaveRam)),
      emu.read(0, emu.memType.snesSaveRam))
  end
  local line = regsLine()
  fRegs:write(string.format("%d %s\n", frame, line))
  local cg = readMem(emu.memType.snesCgRam, 512)
  local oam = readMem(emu.memType.snesSpriteRam, 544)
  fCg:write(cg); fOam:write(oam)
  fVram:write(string.format("%d %08X\n", frame, fnv(emu.memType.snesVideoRam, 0x10000)))
  fTicks:write(string.format("%d %d\n", frame, ticks))
  if frame >= VRAM_FROM then
    fVramAll = fVramAll or io.open(OUT .. "vram_all.bin", "wb")
    fVramAll:write(readMem(emu.memType.snesVideoRam, 0x10000))
  end
  if dumpAt[frame] then
    local d = OUT .. string.format("f%05d_", frame)
    writeFile(d .. "vram.bin", readMem(emu.memType.snesVideoRam, 0x10000))
    writeFile(d .. "cgram.bin", cg)
    writeFile(d .. "oam.bin", oam)
    writeFile(d .. "wram.bin", readMem(emu.memType.snesWorkRam, 0x20000))
    writeFile(d .. "regs.txt", string.format("%d %s\n", frame, line))
    pendingShot = d
  end
end

local function onEnd()
  inDisplay = false
  if pendingShot then writeFile(pendingShot .. "shot.png", emu.takeScreenshot()); pendingShot = nil end
  if frame >= LAST then
    fRegs:close(); fCg:close(); fOam:close(); fVram:close(); fTicks:close()
    if fVramAll then fVramAll:close() end
    writeFile(OUT .. "notes.txt", table.concat(notes, "\n") .. "\n")
    emu.stop(0)
  end
end

local held, heldUntil = nil, -1
local function onInput()
  if inputs[frame] then held = inputs[frame]; heldUntil = frame + HOLD
    notes[#notes + 1] = string.format("input F=%d %s", frame, held) end
  local btn = {}
  if held and frame < heldUntil then
    for b in string.gmatch(held, "[^%+]+") do btn[b] = true end
  end
  emu.setInput(btn, 0)
  if held and frame < heldUntil then
    notes[#notes + 1] = string.format("held F=%d $0EC8=%04X", frame, emu.read(0x0EC8, emu.memType.snesWorkRam) + 256 * emu.read(0x0EC9, emu.memType.snesWorkRam))
  end
end

local function onHdma(addr, v)
  if v ~= 0 then notes[#notes + 1] = string.format("HDMA F=%d %02X", frame, v) end
end

for _, base in ipairs({0x00, 0x80}) do
  for bank = base, base + 0x3F do
    emu.addMemoryCallback(onReg, emu.callbackType.write, bank * 0x10000 + 0x2100, bank * 0x10000 + 0x2133)
    emu.addMemoryCallback(onHdma, emu.callbackType.write, bank * 0x10000 + 0x420C, bank * 0x10000 + 0x420C)
  end
end
-- Like the Slice-1 oracle (tools/mesen/slice_oracle.lua): SRAM starts as zeros at the first instruction
-- of the game, independent of the .srm file Mesen keeps between runs. SOE_KEEP_SRAM=1 keeps the file.
local sramCleared = os.getenv("SOE_KEEP_SRAM") == "1"
emu.addMemoryCallback(function()
  if sramCleared then return end
  sramCleared = true
  for i = 0, emu.getMemorySize(emu.memType.snesSaveRam) - 1 do emu.write(i, 0, emu.memType.snesSaveRam) end
end, emu.callbackType.exec, 0x008020, 0x008020)
emu.addEventCallback(onStart, emu.eventType.startFrame)
emu.addEventCallback(onEnd, emu.eventType.endFrame)
emu.addEventCallback(onInput, emu.eventType.inputPolled)
