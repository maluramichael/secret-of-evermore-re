-- PPU dumps for the re-evermore renderer test (engine/gfx/ppu_render, tests/test_gfx_dump.cpp).
--
-- Runs the game from power-on (optionally with the START/A/B mashing of map_hijack.lua) and, at the end of every
-- frame listed in SOE_FRAMES, writes into the folder SOE_OUT/f<frame>/ (the caller creates it; os.execute would
-- open a console window):
--   vram.bin (64 KB), cgram.bin (512 B), oam.bin (544 B)  memory at the end of the frame
--   regs.txt   raw PPU registers at the end of the frame, field names of evermore::PpuRegs (key=value, decimal)
--   writes.txt every write to a PPU register ($2100-$2133 without the VRAM/CGRAM/OAM data ports) during that
--              frame: "scanline hclock register value" (register as hex offset from $2100)
--   screen.bin Mesen's output buffer from emu.getScreenBuffer(), 256 x 239 little-endian ARGB words; rows 7..230
--              are the 224 visible lines (the same crop as emu.takeScreenshot)
--   shot.png   emu.takeScreenshot() (may already show the next frame on animated screens; screen.bin is exact)
--   info.txt   frame, map id, HDMA/IRQ state, cross-check of decoded getState fields against the raw shadow
--
-- Raw registers come from a write callback on $2100-$2133 (all mirror banks; DMA writes trigger it too), because
-- emu.getState() does not expose every register (window logic $212A/$212B, the clip/prevent bits of $2130).
-- Registers written twice through a latch (scroll, Mode 7, $2132) are taken from emu.getState(), which has the
-- decoded values. emu.getState() returns a flat table ("ppu.layers[0].hscroll") and works inside callbacks.
--
-- Env: SOE_OUT (dir with trailing slash), SOE_FRAMES ("450,600"), SOE_INPUT ("mash" default, "none"),
--      SOE_MAPID (pin the map loader like map_hijack.lua), SOE_MINFRAME (300).
local OUT = os.getenv("SOE_OUT") or "renderer_dump/"
local MAPID = tonumber(os.getenv("SOE_MAPID") or "")
local MINFRAME = tonumber(os.getenv("SOE_MINFRAME") or "300")
local INPUT = os.getenv("SOE_INPUT") or "mash"
local frames = {}
local last = 0
for n in string.gmatch(os.getenv("SOE_FRAMES") or "600", "%d+") do
  frames[tonumber(n)] = true
  if tonumber(n) > last then last = tonumber(n) end
end

local WR = emu.memType.snesWorkRam
local frame = 0            -- frames completed; the frame being drawn ends with frame + 1
local shadow = {}          -- last raw value written to $2100 + i
local log = {}             -- register writes during a frame that will be dumped
local data_writes_visible = 0

-- Data ports: OAM $2102-$2104, VRAM $2115-$2119, CGRAM $2121-$2122. Not logged per write.
local data_port = { [0x02] = true, [0x03] = true, [0x04] = true, [0x15] = true, [0x16] = true, [0x17] = true,
                    [0x18] = true, [0x19] = true, [0x21] = true, [0x22] = true }

local function onWrite(addr, value)
  local r = (addr & 0xFFFF) - 0x2100
  shadow[r] = value
  if frames[frame + 1] then
    local st = emu.getState()
    local line = st["ppu.scanline"]
    if not data_port[r] then
      log[#log + 1] = string.format("%d %d %02X %d", line, st["memoryManager.hClock"], r, value)
    elseif line >= 1 and line <= 224 and (r == 0x04 or r == 0x18 or r == 0x19 or r == 0x22) then
      data_writes_visible = data_writes_visible + 1   -- OAM/VRAM/CGRAM data while the PPU draws
    end
  end
end
-- The registers are mirrored in banks $00-$3F and $80-$BF; the game also writes through other banks than $00/$80.
for bank = 0x00, 0x3F do
  emu.addMemoryCallback(onWrite, emu.callbackType.write, (bank << 16) | 0x2100, (bank << 16) | 0x2133)
  emu.addMemoryCallback(onWrite, emu.callbackType.write, ((bank + 0x80) << 16) | 0x2100, ((bank + 0x80) << 16) | 0x2133)
end

if MAPID then
  emu.addMemoryCallback(function()
    if frame < MINFRAME then return end
    emu.write(0x0ADB, MAPID & 0xFF, WR)
    emu.write(0x0ADC, 0, WR)
  end, emu.callbackType.exec, 0x908F68, 0x908F68)
end

local function dumpMem(mt, len, path)
  local h = io.open(path, "wb")
  local b = {}
  for i = 0, len - 1 do
    b[#b + 1] = string.char(emu.read(i, mt))
    if #b >= 8192 then h:write(table.concat(b)); b = {} end
  end
  if #b > 0 then h:write(table.concat(b)) end
  h:close()
end

local function sh(r, default) return shadow[r] or default end

local function writeRegs(path, S)
  local f = io.open(path, "w")
  local function kv(k, v) f:write(k .. "=" .. tostring(v) .. "\n") end
  kv("inidisp", sh(0x00, 0x80))
  kv("obsel", sh(0x01, 0))
  kv("oamaddl", sh(0x02, 0))
  kv("oamaddh", sh(0x03, 0))
  kv("bgmode", sh(0x05, 0))
  kv("mosaic", sh(0x06, 0))
  for i = 0, 3 do kv("bgsc" .. i, sh(0x07 + i, 0)) end
  kv("bg12nba", sh(0x0B, 0))
  kv("bg34nba", sh(0x0C, 0))
  for i = 0, 3 do
    kv("hofs" .. i, S("ppu.layers[" .. i .. "].hscroll"))
    kv("vofs" .. i, S("ppu.layers[" .. i .. "].vscroll"))
  end
  kv("m7sel", sh(0x1A, 0))
  kv("m7a", S("ppu.mode7.matrix[0]")); kv("m7b", S("ppu.mode7.matrix[1]"))
  kv("m7c", S("ppu.mode7.matrix[2]")); kv("m7d", S("ppu.mode7.matrix[3]"))
  kv("m7x", S("ppu.mode7.centerX")); kv("m7y", S("ppu.mode7.centerY"))
  kv("m7hofs", S("ppu.mode7.hscroll")); kv("m7vofs", S("ppu.mode7.vscroll"))
  kv("w12sel", sh(0x23, 0)); kv("w34sel", sh(0x24, 0)); kv("wobjsel", sh(0x25, 0))
  kv("wh0", sh(0x26, 0)); kv("wh1", sh(0x27, 0)); kv("wh2", sh(0x28, 0)); kv("wh3", sh(0x29, 0))
  kv("wbglog", sh(0x2A, 0)); kv("wobjlog", sh(0x2B, 0))
  kv("tm", sh(0x2C, 0)); kv("ts", sh(0x2D, 0)); kv("tmw", sh(0x2E, 0)); kv("tsw", sh(0x2F, 0))
  kv("cgwsel", sh(0x30, 0)); kv("cgadsub", sh(0x31, 0))
  kv("fixed_color", S("ppu.fixedColor"))
  kv("setini", sh(0x33, 0))
  f:close()
end

local function writeScreen(path)
  local buf = emu.getScreenBuffer()
  local h = io.open(path, "wb")
  local b = {}
  for i = 1, #buf do
    local v = buf[i]
    b[#b + 1] = string.char(v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF)
    if #b >= 8192 then h:write(table.concat(b)); b = {} end
  end
  if #b > 0 then h:write(table.concat(b)) end
  h:close()
  return #buf
end

local function dump()
  local dir = OUT .. "f" .. frame .. "/"
  local st = emu.getState()
  local function S(k)
    local v = st[k]
    if v == nil then error("getState has no " .. k) end
    if v == true then return 1 elseif v == false then return 0 end
    return v
  end
  dumpMem(emu.memType.snesVideoRam, 0x10000, dir .. "vram.bin")
  dumpMem(emu.memType.snesCgRam, 0x200, dir .. "cgram.bin")
  dumpMem(emu.memType.snesSpriteRam, 0x220, dir .. "oam.bin")
  writeRegs(dir .. "regs.txt", S)
  local w = io.open(dir .. "writes.txt", "w")
  w:write(table.concat(log, "\n") .. "\n")
  w:close()
  local n = writeScreen(dir .. "screen.bin")
  local ok, s = pcall(emu.takeScreenshot)
  if ok and type(s) == "string" then
    local f = io.open(dir .. "shot.png", "wb"); f:write(s); f:close()
  end
  local f = io.open(dir .. "info.txt", "w")
  local function line(fmt, ...) f:write(string.format(fmt, ...) .. "\n") end
  local hdma = S("dmaController.hdmaChannels")
  line("frame=%d map=%d scanline=%d screen_pixels=%d register_writes=%d data_writes_visible=%d", frame,
    emu.read(0x0ADB, WR),
    S("ppu.scanline"), n, #log, data_writes_visible)
  line("hdma_channels=%d vertical_irq=%d horizontal_irq=%d", hdma, S("internalRegisters.enableVerticalIrq"),
    S("internalRegisters.enableHorizontalIrq"))
  line("check bgMode=%d raw=%d brightness=%d forcedBlank=%d raw_inidisp=%d main=%d raw_tm=%d sub=%d raw_ts=%d",
    S("ppu.bgMode"), sh(0x05, 0) & 7, S("ppu.screenBrightness"), S("ppu.forcedBlank"), sh(0x00, 0x80),
    S("ppu.mainScreenLayers"), sh(0x2C, 0), S("ppu.subScreenLayers"), sh(0x2D, 0))
  line("check overscan=%d raw_setini=%d oamMode=%d oamBase=%d raw_obsel=%d", S("ppu.overscanMode"), sh(0x33, 0),
    S("ppu.oamMode"), S("ppu.oamBaseAddress"), sh(0x01, 0))
  line("check colorMathEnabled=%d raw_cgadsub=%d mosaicEnabled=%d mosaicSize=%d raw_mosaic=%d",
    S("ppu.colorMathEnabled"), sh(0x31, 0), S("ppu.mosaicEnabled"), S("ppu.mosaicSize"), sh(0x06, 0))
  line("check halve=%d subtract=%d addSubscreen=%d directColor=%d raw_cgwsel=%d mode1Bg3Priority=%d extBg=%d",
    S("ppu.colorMathHalveResult"), S("ppu.colorMathSubtractMode"), S("ppu.colorMathAddSubscreen"),
    S("ppu.directColorMode"), sh(0x30, 0), S("ppu.mode1Bg3Priority"), S("ppu.extBgEnabled"))
  for i = 0, 3 do
    local L = "ppu.layers[" .. i .. "]."
    line("check bg%d tilemap=%d chr=%d large=%d", i + 1, S(L .. "tilemapAddress"), S(L .. "chrAddress"),
      S(L .. "largeTiles"))
  end
  for i = 0, 7 do
    if (hdma >> i) & 1 == 1 then
      local c = "dmaController.channel[" .. i .. "]."
      line("hdma%d dest=$21%02X mode=%d indirect=%d src=$%02X%04X", i, S(c .. "destAddress"), S(c .. "transferMode"),
        S(c .. "hdmaIndirectAddressing"), S(c .. "srcBank"), S(c .. "srcAddress"))
    end
  end
  f:close()
end

emu.addEventCallback(function()
  local b = {}
  local p = frame % 16
  if INPUT == "mash" and frame > 60 then
    if p < 4 then b.start = true elseif p < 8 then b.a = true elseif p < 10 then b.b = true end
  end
  emu.setInput(0, b)
end, emu.eventType.inputPolled)

-- Register pokes (SOE_POKES): "frame:RR=VV,RR=VV;frame:..." in hex, RR as offset from $2100, applied in order at
-- the start of that frame (after the game's vblank writes, before line 1), so features the game does not use on
-- that screen (windows, mosaic, other BG modes, Mode 7) can be checked against Mesen. Frames with pokes are dumped.
local pokes = {}
for entry in string.gmatch(os.getenv("SOE_POKES") or "", "[^;]+") do
  local f, list = string.match(entry, "^%s*(%d+):(.*)$")
  if f then
    local seq = {}
    for r, v in string.gmatch(list, "(%x+)=(%x+)") do seq[#seq + 1] = { tonumber(r, 16), tonumber(v, 16) } end
    pokes[tonumber(f)] = seq
    frames[tonumber(f)] = true
    if tonumber(f) > last then last = tonumber(f) end
  end
end

-- Applied twice: at the end of the previous frame (vblank; registers the game does not rewrite are then already set
-- when scanline 0 starts evaluating sprites) and again at the start of the frame (after the game's NMI writes).
local function applyPokes()
  local seq = pokes[frame + 1]
  if not seq then return end
  for _, p in ipairs(seq) do
    emu.write(0x2100 + p[1], p[2], emu.memType.snesMemory)
    shadow[p[1]] = p[2]   -- in case the debugger write does not reach the write callback
  end
end
emu.addEventCallback(applyPokes, emu.eventType.startFrame)

emu.addEventCallback(function()
  frame = frame + 1
  if frames[frame] then
    local ok, err = pcall(dump)
    if not ok then
      local f = io.open(OUT .. "error.txt", "a"); f:write("frame " .. frame .. ": " .. tostring(err) .. "\n"); f:close()
    end
    log = {}
    data_writes_visible = 0
  end
  if frame >= last then emu.stop(0) end
  applyPokes()
end, emu.eventType.endFrame)
emu.log("renderer_dump.lua loaded")
