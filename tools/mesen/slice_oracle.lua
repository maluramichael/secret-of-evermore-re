-- Slice oracle for Secret of Evermore (Europe) in Mesen2 headless (--testRunner).
--
-- Plays the game from power-on with fixed, frame-exact inputs (the STEPS list at the end of this
-- file) and dumps the complete machine state at named checkpoints: screen, VRAM, CGRAM, OAM, WRAM,
-- raw PPU registers (as the game wrote them), APU (ARAM, DSP, SPC700 registers), SRAM and a Mesen
-- savestate to resume from. Driven by soe/slice.py, which sets the Mesen switches that make the run
-- deterministic (RAM power-on state all zeros, a controller in port 1) and sorts the flat output
-- files into one folder per checkpoint. The output format is described in re-evermore docs/slice.md.
--
-- Environment:
--   SOE_ORACLE_OUT   output directory, trailing slash, must exist (flat files "<nn>-<name>__<file>")
--   SOE_UNTIL        stop after this checkpoint (number "07" or name), empty = run all steps
--   SOE_RESUME_MSS   resume: savestate written by an earlier run ...
--   SOE_RESUME_TXT   ... and its tracker file (step index, frame, register trackers)
--   SOE_SRAM         optional file injected into SRAM at power-on (default: SRAM cleared to zeros)
--   SOE_TRACE_SHOTS  exploration: write the screen every N frames to trace_fNNNNNN.rgb (0 = off)
--   SOE_TRACE_WRAM   exploration: write WRAM every N frames to trace_fNNNNNN.wram (0 = off)
--   SOE_MAXFRAMES    hard frame limit (default 200000)
--
-- Frame numbers are Mesen's ppu.frameCount at the endFrame event of the frame that was just drawn
-- (the first frame after power-on is frame 0). Everything is captured at endFrame (start of vblank),
-- so screen, VRAM, CGRAM and OAM belong to the same drawn frame; "ppu_regs" is the register state at
-- the start of that frame (snapshot at startFrame), "ppu_regs_end" the state at its end.
--
-- Mesen notes (2.1.1, verified on this machine): emu.setInput(input, port) is the working argument
-- order; emu.takeScreenshot reads the asynchronous video decoder, so the screen comes from
-- emu.getScreenBuffer (256x239, visible rows 7..230), which is the PPU's own buffer. It is only
-- exact with --snes.disableFrameSkipping=true: at maximum speed the PPU otherwise skips rendering
-- frames on a wall-clock timer and the buffer keeps an older picture. emu.createSavestate and
-- emu.loadSavestate only work inside exec callbacks; emu.getState errors inside memory callbacks.
-- DMA writes to $21xx reach write callbacks as bank $00 writes (kept: they are what the PPU sees).

local OUT     = os.getenv("SOE_ORACLE_OUT") or "./"
local UNTIL   = os.getenv("SOE_UNTIL") or ""
local RES_MSS = os.getenv("SOE_RESUME_MSS") or ""
local RES_TXT = os.getenv("SOE_RESUME_TXT") or ""
local SRAM_IN = os.getenv("SOE_SRAM") or ""
local SHOTS   = tonumber(os.getenv("SOE_TRACE_SHOTS") or "0") or 0
local TWRAM   = tonumber(os.getenv("SOE_TRACE_WRAM") or "0") or 0
local MAXF    = tonumber(os.getenv("SOE_MAXFRAMES") or "200000")

local WR   = emu.memType.snesWorkRam
local VRAM = emu.memType.snesVideoRam
local CG   = emu.memType.snesCgRam
local OAM  = emu.memType.snesSpriteRam
local SR   = emu.memType.snesSaveRam
local DBG  = emu.memType.snesDebug
local ARAM = emu.memType.spcRam
local DSP  = emu.memType.spcDspRegisters
local IPL  = emu.memType.spcRom

local NMI_VEC   = emu.read16(0xFFEA, DBG)     -- native NMI vector ($823A)
local RESET_VEC = emu.read16(0xFFFC, DBG)     -- reset vector ($8020)

local function rd(a) return emu.read(a, WR) end
local function rd16(a) return emu.read(a, WR) | (emu.read(a + 1, WR) << 8) end

---------------------------------------------------------------------------------------------------
-- PPU register tracker: mirrors what the PPU latches from every write to $2100-$2133 (CPU or DMA),
-- with the scroll and mode-7 write-twice latches modelled after Mesen2's SnesPpu::Write.
---------------------------------------------------------------------------------------------------
local T = {}
local function trackerReset()
  T = { inidisp = 0x80, obsel = 0, bgmode = 0, mosaic = 0, bgsc = {0, 0, 0, 0}, bg12nba = 0, bg34nba = 0,
        hofs = {0, 0, 0, 0}, vofs = {0, 0, 0, 0}, m7sel = 0, m7a = 0, m7b = 0, m7c = 0, m7d = 0, m7x = 0, m7y = 0,
        m7hofs = 0, m7vofs = 0, w12sel = 0, w34sel = 0, wobjsel = 0, wh0 = 0, wh1 = 0, wh2 = 0, wh3 = 0,
        wbglog = 0, wobjlog = 0, tm = 0, ts = 0, tmw = 0, tsw = 0, cgwsel = 0, cgadsub = 0, fixed_color = 0,
        setini = 0, oamaddl = 0, oamaddh = 0,
        hvLatch = 0, hLatch = 0, m7Latch = 0,
        hdmaen = 0, nmitimen = 0, htime = 0, vtime = 0 }
  T.written = {}
  for i = 0, 0x33 do T.written[i] = -1 end
end
trackerReset()

-- Order of PpuRegs in re-evermore engine/gfx/ppu.h (arrays expand to name[i]).
local REG_ORDER = { "inidisp", "obsel", "bgmode", "mosaic", "bgsc", "bg12nba", "bg34nba", "hofs", "vofs",
  "m7sel", "m7a", "m7b", "m7c", "m7d", "m7x", "m7y", "m7hofs", "m7vofs", "w12sel", "w34sel", "wobjsel",
  "wh0", "wh1", "wh2", "wh3", "wbglog", "wobjlog", "tm", "ts", "tmw", "tsw", "cgwsel", "cgadsub",
  "fixed_color", "setini" }
local TRACK_EXTRA = { "oamaddl", "oamaddh", "hvLatch", "hLatch", "m7Latch", "hdmaen", "nmitimen", "htime", "vtime" }

local function s16(v) v = v & 0xFFFF; if v >= 0x8000 then return v - 0x10000 end return v end

local SIMPLE = { [0x00] = "inidisp", [0x01] = "obsel", [0x02] = "oamaddl", [0x03] = "oamaddh", [0x05] = "bgmode",
  [0x06] = "mosaic", [0x0B] = "bg12nba", [0x0C] = "bg34nba", [0x1A] = "m7sel", [0x23] = "w12sel", [0x24] = "w34sel",
  [0x25] = "wobjsel", [0x26] = "wh0", [0x27] = "wh1", [0x28] = "wh2", [0x29] = "wh3", [0x2A] = "wbglog",
  [0x2B] = "wobjlog", [0x2C] = "tm", [0x2D] = "ts", [0x2E] = "tmw", [0x2F] = "tsw", [0x30] = "cgwsel",
  [0x31] = "cgadsub", [0x33] = "setini" }
local M7 = { [0x1B] = "m7a", [0x1C] = "m7b", [0x1D] = "m7c", [0x1E] = "m7d", [0x1F] = "m7x", [0x20] = "m7y" }
-- data ports and address registers: memory transfers, not display state
local PORT = { [0x02] = true, [0x03] = true, [0x04] = true, [0x15] = true, [0x16] = true, [0x17] = true,
  [0x18] = true, [0x19] = true, [0x21] = true, [0x22] = true }

local inFrame, midWrites = false, {}

local function onPpuWrite(addr, v)
  local r = addr & 0xFF
  T.written[r] = v
  if inFrame and not PORT[r] and #midWrites < 256 then midWrites[#midWrites + 1] = { r, v } end
  local n = SIMPLE[r]
  if n then T[n] = v; return end
  if r >= 0x07 and r <= 0x0A then T.bgsc[r - 0x06] = v; return end
  if r >= 0x0D and r <= 0x14 then
    local bg = ((r - 0x0D) >> 1) + 1
    if r == 0x0D then T.m7hofs = s16((v << 8) | T.m7Latch); T.m7Latch = v end
    if r == 0x0E then T.m7vofs = s16((v << 8) | T.m7Latch); T.m7Latch = v end
    if (r - 0x0D) % 2 == 0 then
      T.hofs[bg] = ((v << 8) | (T.hvLatch & ~7) | (T.hLatch & 7)) & 0x3FF
      T.hvLatch = v; T.hLatch = v
    else
      T.vofs[bg] = ((v << 8) | T.hvLatch) & 0x3FF
      T.hvLatch = v
    end
    return
  end
  local m = M7[r]
  if m then T[m] = s16((v << 8) | T.m7Latch); T.m7Latch = v; return end
  if r == 0x32 then
    local c = T.fixed_color
    if v & 0x80 ~= 0 then c = (c & ~0x7C00) | ((v & 0x1F) << 10) end
    if v & 0x40 ~= 0 then c = (c & ~0x03E0) | ((v & 0x1F) << 5) end
    if v & 0x20 ~= 0 then c = (c & ~0x001F) | (v & 0x1F) end
    T.fixed_color = c
  end
end

-- Asset log: every decompressor call and every DMA whose source is ROM (graphics, tilemaps,
-- palettes straight from the cartridge), so the slice's data needs can be listed per frame.
local assets = io.open(OUT .. "assets.csv", "w")              -- like trace.csv: starts at the resume frame
assets:write("frame,kind,source,dest,size,info\n")
local frame                                     -- forward declaration, set in the run state below
local dmaRegs = {}
for i = 0, 0x7F do dmaRegs[i] = 0 end
local function isRom(bank, a)
  local b = bank & 0x7F
  if b == 0x7E or b == 0x7F then return false end
  return b >= 0x40 or a >= 0x8000
end
local function onDmaStart(v)
  for ch = 0, 7 do
    if v & (1 << ch) ~= 0 then
      local o = ch * 16
      local src = dmaRegs[o + 2] | (dmaRegs[o + 3] << 8)
      local bank = dmaRegs[o + 4]
      if isRom(bank, src) then
        local size = dmaRegs[o + 5] | (dmaRegs[o + 6] << 8)
        if size == 0 then size = 0x10000 end
        local bb = dmaRegs[o + 1]
        local info = ""
        if bb == 0x18 or bb == 0x19 then
          info = string.format("vram_word=%04X", (T.written[0x16] & 0xFF) | ((T.written[0x17] & 0xFF) << 8))
        elseif bb == 0x22 then
          info = string.format("cgram=%02X", T.written[0x21] & 0xFF)
        end
        assets:write(string.format("%d,dma,%06X,21%02X,%d,%s\n", (frame or -1) + 1, (bank << 16) | src, bb, size, info))
      end
    end
  end
end

local frameHdma = 0
local function onCpuIoWrite(addr, v)
  local r = addr & 0xFFFF
  if r == 0x420B then onDmaStart(v); return end
  if r == 0x420C then T.hdmaen = v; frameHdma = frameHdma | v
  elseif r == 0x4200 then T.nmitimen = v
  elseif r == 0x4207 then T.htime = (T.htime & 0x100) | v
  elseif r == 0x4208 then T.htime = (T.htime & 0xFF) | ((v & 1) << 8)
  elseif r == 0x4209 then T.vtime = (T.vtime & 0x100) | v
  elseif r == 0x420A then T.vtime = (T.vtime & 0xFF) | ((v & 1) << 8) end
end

for b = 0, 0xFF do
  if b <= 0x3F or (b >= 0x80 and b <= 0xBF) then
    emu.addMemoryCallback(onPpuWrite, emu.callbackType.write, (b << 16) | 0x2100, (b << 16) | 0x2133)
    emu.addMemoryCallback(onCpuIoWrite, emu.callbackType.write, (b << 16) | 0x4200, (b << 16) | 0x420C)
    emu.addMemoryCallback(function(a, v) dmaRegs[a & 0x7F] = v end, emu.callbackType.write, (b << 16) | 0x4300, (b << 16) | 0x437F)
  end
end

emu.addMemoryCallback(function()
  local src = rd16(0x36) | (rd(0x38) << 16)
  local dst = rd16(0x3A) | (rd(0x3C) << 16)
  local op = emu.read(src, DBG)
  local par = emu.read((src & 0xFF0000) | ((src + 1) & 0xFFFF), DBG) | (emu.read((src & 0xFF0000) | ((src + 2) & 0xFFFF), DBG) << 8)
  assets:write(string.format("%d,decomp,%06X,%06X,%d,op=%02X\n", (frame or -1) + 1, src, dst, par, op))
end, emu.callbackType.exec, 0x8C9C22, 0x8C9C22)

local function regsCopy()
  local c = {}
  for _, k in ipairs(REG_ORDER) do
    local v = T[k]
    if type(v) == "table" then c[k] = { v[1], v[2], v[3], v[4] } else c[k] = v end
  end
  return c
end

local function trackerSerialize()
  local t = {}
  for _, k in ipairs(REG_ORDER) do
    local v = T[k]
    if type(v) == "table" then for i = 1, 4 do t[#t + 1] = v[i] end else t[#t + 1] = v end
  end
  for _, k in ipairs(TRACK_EXTRA) do t[#t + 1] = T[k] end
  for i = 0, 0x33 do t[#t + 1] = T.written[i] end
  return table.concat(t, " ")
end

local function trackerLoad(line)
  local vals = {}
  for w in line:gmatch("%S+") do vals[#vals + 1] = tonumber(w) end
  local p = 1
  local function nx() local v = vals[p]; p = p + 1; return v end
  for _, k in ipairs(REG_ORDER) do
    if type(T[k]) == "table" then for i = 1, 4 do T[k][i] = nx() end else T[k] = nx() end
  end
  for _, k in ipairs(TRACK_EXTRA) do T[k] = nx() end
  for i = 0, 0x33 do T.written[i] = nx() end
end

---------------------------------------------------------------------------------------------------
-- Minimal JSON writer (ordered objects are lists of {key, value} pairs marked with .__o)
---------------------------------------------------------------------------------------------------
local function O(t) t.__o = true; return t end
local function J(v)
  local tv = type(v)
  if v == nil then return "null"
  elseif tv == "boolean" then return v and "true" or "false"
  elseif tv == "number" then
    if v ~= v then return "null" end
    if math.type(v) == "integer" then return tostring(v) end
    return string.format("%.17g", v)
  elseif tv == "string" then
    return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
  elseif tv == "table" then
    local parts = {}
    if v.__o then
      for _, kv in ipairs(v) do parts[#parts + 1] = J(kv[1]) .. ":" .. J(kv[2]) end
      return "{" .. table.concat(parts, ",") .. "}"
    end
    if #v > 0 or next(v) == nil then
      for _, x in ipairs(v) do parts[#parts + 1] = J(x) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local ks = {}
    for k in pairs(v) do ks[#ks + 1] = tostring(k) end
    table.sort(ks)
    for _, k in ipairs(ks) do parts[#parts + 1] = J(k) .. ":" .. J(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  return "null"
end

local function regsJson(c)
  local o = {}
  for _, k in ipairs(REG_ORDER) do o[#o + 1] = { k, c[k] } end
  return O(o)
end

---------------------------------------------------------------------------------------------------
-- Dumps
---------------------------------------------------------------------------------------------------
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

-- Visible 256x224 picture as raw RGB (rows 7..230 of Mesen's 256x239 buffer); returns border check.
local function dumpScreen(path)
  local buf = emu.getScreenBuffer()
  local sz = emu.getScreenSize()
  local w, hgt = sz.width, sz.height
  local h = io.open(path, "wb")
  local t = {}
  local borderBlack = true
  for y = 0, hgt - 1 do
    local base = y * w
    if y >= 7 and y < 231 then
      for x = 1, w do
        local c = buf[base + x]
        t[#t + 1] = string.char((c >> 16) & 255, (c >> 8) & 255, c & 255)
      end
      h:write(table.concat(t)); t = {}
    else
      for x = 1, w do if buf[base + x] ~= 0 then borderBlack = false end end
    end
  end
  h:close()
  return w, hgt, borderBlack
end

local function flatState(st, prefix, skip)
  local o = {}
  for k, v in pairs(st) do
    if k:sub(1, #prefix) == prefix and not (skip and k:sub(1, #skip) == skip) then o[k:sub(#prefix + 1)] = v end
  end
  return o
end

---------------------------------------------------------------------------------------------------
-- Run state
---------------------------------------------------------------------------------------------------
frame = -1                  -- Mesen frameCount of the last finished frame
local si = 1                -- current step
local sc = 0                -- frames spent in the current step
local held = {}             -- buttons applied at the next input poll
local startRegs = regsCopy()
local startSnap = trackerSerialize()       -- full tracker (latches included) at the start of the frame
local irqCount, irqFrame = 0, 0
local pendingSave, stopAfterSave = nil, false
local lastCpFrame = nil
local trace = nil
local STEPS, CPNUM = {}, {}

local function prefixOf(step) return string.format("%02d-%s", CPNUM[step], step.name) end

local stopped = false
local function finish(status, code)
  if stopped then return end
  stopped = true
  local h = io.open(OUT .. "run.txt", "w")
  h:write(string.format("status=%s\nframe=%d\nstep=%d\n", status, frame, si))
  h:close()
  if trace then trace:close(); trace = nil end
  assets:close()
  emu.stop(code)
end

-- Game state logged every frame in trace.csv and stored per checkpoint ("vars").
local function palSum() local a = 0; for i = 0x6187, 0x6386 do a = a + rd(i) end; return a end
local function cgSum() local a = 0; for i = 0, 0x1FF do a = a + emu.read(i, CG) end; return a end
local function oamVisible()                   -- sprites in the OAM shadow $7EAC42 with Y on screen
  local n = 0
  for i = 0, 127 do if rd(0xAC43 + i * 4) < 224 then n = n + 1 end end
  return n
end
-- Lua errors stop only the script, not Mesen: catch them, write run.txt and stop the emulator.
local function guard(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then
      local h = io.open(OUT .. "error.txt", "w"); h:write(tostring(err), "\n"); h:close()
      finish("error " .. (tostring(err):gsub("%s+", " ")), 4)
    end
  end
end

local GAMEVARS = {
  { "map",    function() return rd(0x0ADB) end },             -- current map id
  { "song",   function() return rd(0x0E4D) end },             -- current song id
  { "cam_x",  function() return rd16(0x0059) end },           -- camera, map pixels
  { "cam_y",  function() return rd16(0x005B) end },
  { "script", function() return rd16(0x0082) | (rd(0x0084) << 16) end },  -- event script cursor (DP $82)
  { "pal",    palSum },
  { "cg",     cgSum },                                        -- byte sum of CGRAM (PPU palette)                                       -- byte sum of the palette buffer $7E6187
  { "oam",    oamVisible },
  { "pad",    function() return rd16(0x0EC8) end },           -- joypad held, as the game sees it
  { "boy_x",  function() return rd16(0x4EA3) end },           -- boy position, map pixels
  { "boy_y",  function() return rd16(0x4EA5) end },
}
local function gameVars()
  local o = {}
  for _, g in ipairs(GAMEVARS) do o[#o + 1] = { g[1], g[2]() } end
  return O(o)
end

-- HDMA: walk the tables of the enabled channels (registers from emu.getState, table bytes through the
-- side-effect free debug bus) and replay the transfers on the tracker from the start of the frame.
-- Transfer k (k = 0 at scanline 0) takes effect on visible row k of the 224-line picture.
local HDMA_LEN = { [0] = 1, 2, 2, 4, 4, 4, 2, 4 }
local HDMA_OFS = { [0] = { 0 }, { 0, 1 }, { 0, 0 }, { 0, 0, 1, 1 }, { 0, 1, 2, 3 }, { 0, 1, 0, 1 }, { 0, 0 }, { 0, 0, 1, 1 } }
local function decodeHdma(st, mask)
  local chans, writes = {}, {}
  for ch = 0, 7 do
    if mask & (1 << ch) ~= 0 then
      local p = string.format("dmaController.channel[%d].", ch)
      local bbad, mode = st[p .. "destAddress"], st[p .. "transferMode"]
      local bank, addr = st[p .. "srcBank"], st[p .. "srcAddress"]
      local ind, ibank = st[p .. "hdmaIndirectAddressing"], st[p .. "hdmaBank"]
      local function rb(b, a) return emu.read(((b & 0xFF) << 16) | (a & 0xFFFF), DBG) end
      local entries, line = {}, 0
      while line < 225 and #entries < 256 do
        local hdr = rb(bank, addr); addr = addr + 1
        if hdr == 0 then break end
        local rep = hdr & 0x80 ~= 0
        local count = hdr & 0x7F
        if count == 0 then count = 128 end
        local dbank, daddr = bank, addr
        if ind then daddr = rb(bank, addr) | (rb(bank, addr + 1) << 8); dbank = ibank; addr = addr + 2 end
        local n = HDMA_LEN[mode]
        local e = { line, count, rep, {} }
        for l = 0, count - 1 do
          if l == 0 or rep then
            for i = 1, n do
              local v = rb(dbank, daddr); daddr = daddr + 1
              if line + l < 224 then writes[#writes + 1] = { line + l, ch, bbad + HDMA_OFS[mode][i], v } end
              if l == 0 then e[4][#e[4] + 1] = v end
            end
          end
        end
        if not ind then addr = daddr end
        entries[#entries + 1] = O({ { "line", e[1] }, { "lines", e[2] }, { "repeat", e[3] }, { "first_data", e[4] } })
        line = line + count
      end
      chans[#chans + 1] = O({ { "channel", ch }, { "bbad", 0x2100 + bbad }, { "mode", mode }, { "indirect", ind },
        { "table", (bank << 16) | st[p .. "srcAddress"] }, { "indirect_bank", ibank }, { "entries", entries } })
    end
  end
  table.sort(writes, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end return a[2] < b[2] end)
  -- replay on the frame-start tracker, one PpuRegs snapshot per row that changes
  local endSnap = trackerSerialize()
  trackerLoad(startSnap)
  local lines, i = {}, 1
  while i <= #writes do
    local row = writes[i][1]
    while i <= #writes and writes[i][1] == row do
      if writes[i][3] <= 0x33 then onPpuWrite(writes[i][3], writes[i][4]) end
      i = i + 1
    end
    lines[#lines + 1] = O({ { "line", row }, { "regs", regsJson(regsCopy()) } })
  end
  trackerLoad(endSnap)
  return chans, lines
end

local function checkpoint(step)
  local px = OUT .. prefixOf(step) .. "__"
  local st = emu.getState()
  local w, hgt, borderBlack = dumpScreen(px .. "screen.rgb")
  dumpMem(VRAM, 0x10000, px .. "vram.bin")
  dumpMem(CG, 0x200, px .. "cgram.bin")
  dumpMem(OAM, 0x220, px .. "oam.bin")
  dumpMem(WR, 0x20000, px .. "wram.bin")
  dumpMem(ARAM, 0x10000, px .. "aram.bin")
  dumpMem(DSP, 0x80, px .. "dsp.bin")
  dumpMem(IPL, 0x40, px .. "iplrom.bin")
  local srSize = emu.getMemorySize(SR)
  dumpMem(SR, srSize, px .. "sram.bin")
  local written = {}
  for i = 0, 0x33 do written[i + 1] = T.written[i] end      -- -1 = never written
  local hdmaChans, hdmaLines = {}, {}
  if frameHdma ~= 0 then
    local savedIn = inFrame; inFrame = false
    hdmaChans, hdmaLines = decodeHdma(st, frameHdma)
    inFrame = savedIn
  end
  local mids = {}
  for _, m in ipairs(midWrites) do mids[#mids + 1] = { 0x2100 + m[1], m[2] } end
  local doc = O({
    { "format", 1 },
    { "checkpoint", prefixOf(step) },
    { "index", CPNUM[step] },
    { "name", step.name },
    { "note", step.note or "" },
    { "frame", frame },
    { "mesen_frame_count", st["ppu.frameCount"] },
    { "frames_since_previous_checkpoint", lastCpFrame and (frame - lastCpFrame) or false },
    { "step", si },
    { "vars", gameVars() },
    { "ppu_regs", regsJson(startRegs) },
    { "ppu_regs_end", regsJson(regsCopy()) },
    { "ppu_regs_extra", O({ { "oamaddl", T.oamaddl }, { "oamaddh", T.oamaddh } }) },
    { "ppu_written", written },
    { "midframe_writes", mids },
    { "hdmaen", T.hdmaen },
    { "hdmaen_frame", frameHdma },
    { "hdma", hdmaChans },
    { "lines", hdmaLines },
    { "nmitimen", T.nmitimen }, { "htime", T.htime }, { "vtime", T.vtime },
    { "irq_count_frame", irqFrame },
    { "screen", O({ { "width", 256 }, { "height", 224 }, { "buffer_width", w }, { "buffer_height", hgt },
                    { "buffer_rows", { 7, 230 } }, { "border_black", borderBlack } }) },
    { "sram_size", srSize },
    { "spc", flatState(st, "spc.", "spc.dsp.") },
    { "ppu_state", flatState(st, "ppu.") },
    { "dma_state", flatState(st, "dmaController.") },
    { "cpu_state", flatState(st, "cpu.") },
  })
  local h = io.open(px .. "state.json", "w")
  h:write(J(doc)); h:close()
  lastCpFrame = frame
  pendingSave = step
  emu.log(string.format("checkpoint %s frame %d", prefixOf(step), frame))
end

local function untilMatches(step)
  if UNTIL == "" then return false end
  return UNTIL == step.name or tonumber(UNTIL) == CPNUM[step] or UNTIL == prefixOf(step)
end

-- Savestate at the NMI that follows the checkpoint (createSavestate only works in exec callbacks).
emu.addMemoryCallback(guard(function()
  if stopped or not pendingSave then return end
  local step = pendingSave
  pendingSave = nil
  local px = OUT .. prefixOf(step) .. "__"
  local s = emu.createSavestate()
  local h = io.open(px .. "savestate.mss", "wb"); h:write(s); h:close()
  h = io.open(px .. "resume.txt", "w")
  h:write(string.format("%d %d %d\n", frame, si, lastCpFrame or -1))
  h:write(trackerSerialize(), "\n")
  h:close()
  if stopAfterSave then finish("until " .. prefixOf(step), 0) end
end), emu.callbackType.exec, NMI_VEC, NMI_VEC)

-- Power-on: SRAM baseline, or resume from a savestate.
local resetDone = false
emu.addMemoryCallback(guard(function()
  if resetDone then return end
  resetDone = true
  if RES_MSS ~= "" then
    local f = io.open(RES_MSS, "rb"); local d = f:read("a"); f:close()
    emu.loadSavestate(d)
    f = io.open(RES_TXT, "r")
    local l1 = f:read("l"); local l2 = f:read("l"); f:close()
    local a, b, c = l1:match("(%-?%d+) (%-?%d+) (%-?%d+)")
    frame, si, sc = tonumber(a), tonumber(b), 0
    lastCpFrame = tonumber(c) >= 0 and tonumber(c) or nil
    trackerLoad(l2)
    startRegs = regsCopy()
    emu.log(string.format("resumed at frame %d step %d", frame, si))
    return
  end
  local n = emu.getMemorySize(SR)
  local data = nil
  if SRAM_IN ~= "" then local f = io.open(SRAM_IN, "rb"); data = f:read("a"); f:close() end
  for i = 0, n - 1 do emu.write(i, data and (data:byte(i + 1) or 0) or 0, SR) end
end), emu.callbackType.exec, RESET_VEC, RESET_VEC)

emu.addEventCallback(function() irqCount = irqCount + 1 end, emu.eventType.irq)

emu.addEventCallback(guard(function()
  startRegs = regsCopy()
  startSnap = trackerSerialize()
  inFrame = true
  midWrites = {}
  irqCount = 0
  frameHdma = T.hdmaen
end), emu.eventType.startFrame)

emu.addEventCallback(guard(function()
  emu.setInput(held, 0)
end), emu.eventType.inputPolled)

local BTN = { "a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right" }
local function heldMask()
  local m = 0
  for i, k in ipairs(BTN) do if held[k] then m = m | (1 << (i - 1)) end end
  return m
end

local function setHeld(list)
  held = {}
  for _, k in ipairs(BTN) do held[k] = false end
  for _, k in ipairs(list or {}) do held[k] = true end
end

-- Runs the step list for one finished frame. Returns false when the run is over.
local function runSteps()
  if pendingSave then setHeld({}); return true end          -- hold still until the savestate exists
  while true do
    local s = STEPS[si]
    if not s then finish("done", 0); return false end
    if s.k == "wait" then
      if s.cond() then si = si + 1; sc = 0
      else
        sc = sc + 1
        setHeld(s.btn)
        if sc > s.max then finish("timeout " .. s.name, 2); return false end
        return true
      end
    elseif s.k == "hold" then
      sc = sc + 1
      setHeld(s.btn)
      if sc >= s.n then si = si + 1; sc = 0 end
      return true
    elseif s.k == "press" then                                -- tap until cond, bounded
      if s.cond() then si = si + 1; sc = 0
      else
        sc = sc + 1
        local p = (sc - 1) % (s.on + s.off)
        if p < s.on then setHeld(type(s.btn) == "function" and s.btn() or s.btn) else setHeld({}) end
        if sc > s.max then finish("timeout " .. s.name, 2); return false end
        return true
      end
    elseif s.k == "cp" then
      checkpoint(s)
      si = si + 1; sc = 0
      setHeld({})
      if untilMatches(s) then stopAfterSave = true end
      return true
    elseif s.k == "do" then
      s.fn(); si = si + 1; sc = 0
    end
  end
end

emu.addEventCallback(guard(function()
  if stopped then return end
  inFrame = false
  irqFrame = irqCount
  frame = frame + 1
  if not trace then
    trace = io.open(OUT .. "trace.csv", "w")
    trace:write("frame,step,inidisp,bgmode,tm,ts,hdmaen,held,midwrites,irqs")
    for _, g in ipairs(GAMEVARS) do trace:write(",", g[1]) end
    trace:write("\n")
  end
  local line = string.format("%d,%d,%d,%d,%d,%d,%d,%d,%d,%d", frame, si,
    T.inidisp, T.bgmode, T.tm, T.ts, frameHdma, heldMask(), #midWrites, irqFrame)
  trace:write(line)
  for _, g in ipairs(GAMEVARS) do trace:write(",", g[2]()) end
  trace:write("\n")
  if SHOTS > 0 and frame % SHOTS == 0 then dumpScreen(OUT .. string.format("trace_f%06d.rgb", frame)) end
  if TWRAM > 0 and frame % TWRAM == 0 then dumpMem(WR, 0x20000, OUT .. string.format("trace_f%06d.wram", frame)) end
  if frame >= MAXF then finish("maxframes", 3); return end
  runSteps()
end), emu.eventType.endFrame)

---------------------------------------------------------------------------------------------------
-- STEPS: the slice in play order. Conditions read RAM (and the register tracker); every wait has a
-- frame bound and fails the run with "timeout <name>" in run.txt.
---------------------------------------------------------------------------------------------------
local function wait(name, cond, max, btn) STEPS[#STEPS + 1] = { k = "wait", name = name, cond = cond, max = max or 3000, btn = btn } end
local function hold(btn, n) STEPS[#STEPS + 1] = { k = "hold", btn = btn, n = n } end
local function idle(n) hold({}, n) end
local function press(name, btn, cond, max, on, off) STEPS[#STEPS + 1] = { k = "press", name = name, btn = btn, cond = cond, max = max or 600, on = on or 2, off = off or 10 } end
local function cp(name, note) local s = { k = "cp", name = name, note = note }; STEPS[#STEPS + 1] = s end

local function bright() return T.inidisp & 0x0F end
local function blank() return T.inidisp & 0x80 ~= 0 end
local function map() return rd(0x0ADB) end
local function song() return rd(0x0E4D) end

local function scr() return rd16(0x0082) | (rd(0x0084) << 16) end

-- Name entry grid: cursor index $7E03DB = row * 18 + column; the name is ASCII from $7E2210.
local NAME_GRID = "ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890abcdefghijklmnopqrstuvwxyz.,'!-&#"
local NAME_CURSOR = 0x03DB
local function dirTo(idx)
  local cur = rd(NAME_CURSOR)
  local r, c, tr, tc = cur // 18, cur % 18, idx // 18, idx % 18
  if r ~= tr then return { r > tr and "up" or "down" } end
  if c ~= tc then return { c > tc and "left" or "right" } end
  return {}
end
local function typeName(buf, text)
  for i = 1, #text do
    local ch = text:sub(i, i)
    local idx = NAME_GRID:find(ch, 1, true) - 1
    press("cursor " .. ch, function() return dirTo(idx) end, function() return rd(NAME_CURSOR) == idx end, 600, 2, 6)
    press("letter " .. ch, { "b" }, function() return rd(buf + i - 1) == ch:byte() end, 200, 2, 10)
  end
end

-- ==== steps begin ====
-- Squaresoft logo: palette fade, measured as the CGRAM byte sum against its black baseline.
local CG_BASE = 29696
wait("squaresoft_in", function() return not blank() and cgSum() > CG_BASE end, 400)
cp("squaresoft-einblenden-1", "first frame of the logo fade-in")
wait("squaresoft_mid", function() return cgSum() >= CG_BASE + 15 end, 300)
cp("squaresoft-einblenden-mitte")
wait("squaresoft_full", function() return cgSum() >= CG_BASE + 30 end, 300)
cp("squaresoft-voll", "palette peak (baseline + 30, measured): logo fully shown")
wait("squaresoft_outmid", function() return cgSum() <= CG_BASE + 15 end, 300)
cp("squaresoft-ausblenden-mitte")
wait("squaresoft_out", function() return cgSum() == CG_BASE end, 300)
cp("squaresoft-schwarz", "palette back to black")
-- Omnitopia title scene (map 97), event script in bank $93 (cursor DP $82)
wait("omni_in", function() return map() == 97 and not blank() and bright() >= 1 end, 600)
cp("titel-einblenden-1", "map 97, brightness fade-in starts")
wait("omni_mid", function() return bright() >= 8 end, 100)
cp("titel-einblenden-mitte")
wait("omni_full", function() return bright() == 15 end, 100)
cp("titel-schwenk-start", "full brightness, camera pans up")
wait("omni_pan", function() return rd16(0x005B) <= 264 end, 1200)
cp("titel-schwenk-mitte")
wait("omni_top", function() return rd16(0x005B) == 0 end, 1200)
cp("titel-schwenk-ende", "camera at the top of the map")
wait("lightning", function() return scr() == 0x93E42B end, 600)
cp("titel-blitz-1", "script $93E42B: lightning and logo sprites start")
idle(40)
cp("titel-blitz-mitte", "anchor titel-blitz-1 + 40 frames")
wait("logo", function() return scr() == 0x93E475 end, 600)
cp("titel-logo", "script $93E475: logo complete")
wait("copyright", function() return scr() == 0x93E6D1 end, 600)
cp("titel-copyright", "script $93E6D1: copyright lines shown")
wait("copyright_out", function() return scr() == 0x93E6EC or scr() == 0x93E6ED end, 600)
cp("titel-copyright-weg", "script $93E6EC: copyright lines fade")
wait("press_start", function() return scr() == 0x93E753 end, 600)
cp("titel-press-start", "script $93E753: waiting for START")
idle(30)
hold({"start"}, 2)
wait("title_out_mid", function() return bright() <= 8 end, 100)
cp("titel-ausblenden-mitte")
-- Name entry (BG mode 4), boy
wait("name_in", function() return not blank() and T.bgmode == 4 and bright() >= 1 end, 600)
cp("name-junge-einblenden-1")
wait("name_full", function() return not blank() and T.bgmode == 4 and bright() == 15 end, 100)
cp("name-junge", "name entry, empty, cursor on Ok")
typeName(0x2210, "Boy")
idle(8)
cp("name-junge-eingegeben", "name Boy typed, screen updated")
press("name_done", {"start"}, function() return bright() < 15 end, 300, 2, 30)
-- Intro (Podunk 1965 and later). Anchors are plateaus of the event script cursor; a checkpoint inside
-- a text box sits a measured number of frames after the plateau starts, when the text is complete.
wait("vorspann-podunk-usa", function() return scr() == 0x93E8F5 end, 3000)
idle(90)
cp("vorspann-podunk-usa", "script $93E8F5: text Podunk, U.S.A.")
wait("vorspann-herbst-1965", function() return scr() == 0x93E91B end, 3000)
idle(90)
cp("vorspann-herbst-1965", "script $93E91B: text Fall, 1965")
wait("vorspann-podunk-einblenden", function() return scr() == 0x93E938 end, 3000)
idle(20)
cp("vorspann-podunk-einblenden", "script $93E938: map 49 fades in")
wait("vorspann-podunk-strasse", function() return scr() == 0x93E7E3 end, 3000)
cp("vorspann-podunk-strasse", "script $93E7E3: street, full brightness")
wait("vorspann-podunk-schwenk", function() return scr() == 0x93E7D5 end, 3000)
idle(250)
cp("vorspann-podunk-schwenk", "script $93E7D5: camera pans right")
wait("vorspann-experiment", function() return scr() == 0x93E975 end, 3000)
idle(60)
cp("vorspann-experiment", "script $93E975: text An experiment is about to conclude...")
wait("vorspann-villa-schwenk", function() return scr() == 0x93E9AE end, 3000)
cp("vorspann-villa-schwenk", "script $93E9AE: map 2, camera pans up to the mansion")
idle(500)
cp("vorspann-villa-schwenk-mitte", "anchor previous + 500")
wait("vorspann-professor-rede", function() return scr() == 0x93E9BF end, 3000)
idle(200)
cp("vorspann-professor-rede", "script $93E9BF: My friends, prepare to be a part of history!")
wait("vorspann-professor-knopf", function() return scr() == 0x93E9C7 end, 3000)
idle(140)
cp("vorspann-professor-knopf", "script $93E9C7: With a twist of a knob here...")
wait("vorspann-professor-panne", function() return scr() == 0x93E9CC end, 3000)
idle(200)
cp("vorspann-professor-panne", "script $93E9CC: Wait a minute... that's not right.")
wait("vorspann-explosion", function() return scr() == 0x93E9DB end, 3000)
cp("vorspann-explosion", "script $93E9DB: song 40")
wait("vorspann-blitz-weiss", function() return scr() == 0x93E9E7 end, 3000)
idle(50)
cp("vorspann-blitz-weiss", "script $93E9E7: white flash")
wait("vorspann-dreissig-jahre", function() return scr() == 0x93EA1C end, 3000)
idle(100)
cp("vorspann-dreissig-jahre", "script $93EA1C: text Thirty years later...")
wait("vorspann-kino-einblenden", function() return scr() == 0x93EAD3 end, 3000)
idle(30)
cp("vorspann-kino-einblenden", "script $93EAD3: map 50 fades in")
wait("vorspann-kino", function() return scr() == 0x93EC13 end, 3000)
cp("vorspann-kino", "script $93EC13: cinema, full brightness")
wait("vorspann-kino-klassiker", function() return scr() == 0x93EC38 end, 3000)
idle(90)
cp("vorspann-kino-klassiker", "script $93EC38: What a classic!")
wait("vorspann-kino-lieblingsszene", function() return scr() == 0x93EC49 end, 3000)
idle(150)
cp("vorspann-kino-lieblingsszene", "script $93EC49: battle of the slime beast")
wait("vorspann-kino-gartenschlauch", function() return scr() == 0x93EC4C end, 3000)
idle(210)
cp("vorspann-kino-gartenschlauch", "script $93EC4C: old tires and a garden hose")
wait("vorspann-wohin-kumpel", function() return scr() == 0x93EC86 end, 3000)
idle(120)
cp("vorspann-wohin-kumpel", "script $93EC86: Where are you going, buddy?")
wait("vorspann-hund-jagt-katze", function() return scr() == 0x93EA77 end, 3000)
idle(70)
cp("vorspann-hund-jagt-katze", "script $93EA77: camera follows the dog")
wait("vorspann-warte-auf-mich", function() return map() == 50 and rd16(0x0059) >= 352 end, 600)
idle(20)
cp("vorspann-warte-auf-mich", "Wait for me!")
wait("vorspann-villa-garten", function() return scr() == 0x948342 end, 3000)
cp("vorspann-villa-garten", "script $948342: map 3")
wait("vorspann-wo-ist-er-hin", function() return scr() == 0x948365 end, 3000)
idle(170)
cp("vorspann-wo-ist-er-hin", "script $948365: Now, where'd he go?")
wait("vorspann-tuer-offen", function() return scr() == 0x948393 end, 3000)
idle(160)
cp("vorspann-tuer-offen", "script $948393: the door is open")
wait("vorspann-mal-nachsehen", function() return scr() == 0x94839C end, 3000)
idle(160)
cp("vorspann-mal-nachsehen", "script $94839C: take a look inside")
wait("vorspann-da-bist-du", function() return scr() == 0x9483AE end, 3000)
idle(270)
cp("vorspann-da-bist-du", "script $9483AE: There you are!")
wait("vorspann-wohin-gehst-du", function() return scr() == 0x9483BA end, 3000)
idle(120)
cp("vorspann-wohin-gehst-du", "script $9483BA: Where are you going?")
wait("vorspann-mumie", function() return scr() == 0x9483DA end, 3000)
idle(300)
cp("vorspann-mumie", "script $9483DA: a mummy, a chainsaw and a balloon animal")
wait("vorspann-wandpaneel", function() return scr() == 0x9483E6 end, 3000)
idle(210)
cp("vorspann-wandpaneel", "script $9483E6: this wall panel is kind of loose")
wait("vorspann-geheimeingang", function() return scr() == 0x9483ED end, 3000)
idle(220)
cp("vorspann-geheimeingang", "script $9483ED: secret entrance")
wait("vorspann-labor", function() return scr() == 0x9CC22B end, 3000)
cp("vorspann-labor", "script $9CC22B: map 70, the laboratory")
wait("vorspann-plasma-antrieb", function() return scr() == 0x9CC260 end, 3000)
idle(240)
cp("vorspann-plasma-antrieb", "script $9CC260: P25 Plasma Drive")
wait("vorspann-ob-er-geht", function() return scr() == 0x9CC283 end, 3000)
idle(120)
cp("vorspann-ob-er-geht", "script $9CC283: I wonder if it works")
wait("raus_anchor", function() return scr() == 0x9CC311 end, 3000)
wait("vorspann-raus-hier", function() return scr() == 0x9CC1A7 end, 3000)
idle(300)
cp("vorspann-raus-hier", "script $9CC1A7: get out of here before something goes terribly wrong")
wait("vorspann-teleport", function() return scr() == 0x9CC56F end, 3000)
cp("vorspann-teleport", "script $9CC56F: song 40")
wait("vorspann-teleport-weiss", function() return scr() == 0x9CC587 end, 3000)
idle(30)
cp("vorspann-teleport-weiss", "script $9CC587: white flash")
wait("vorspann-ankunft-weiss", function() return scr() == 0x9CC5C4 end, 3000)
idle(40)
cp("vorspann-ankunft-weiss", "script $9CC5C4: song 29")
wait("vorspann-was-haben-wir-hier", function() return scr() == 0x9CC68E end, 3000)
idle(120)
cp("vorspann-was-haben-wir-hier", "script $9CC68E: What have we here?")
wait("vorspann-eindringling", function() return scr() == 0x9CC697 end, 3000)
idle(210)
cp("vorspann-eindringling", "script $9CC697: An intruder")
wait("vorspann-wer-bist-du", function() return scr() == 0x9CC731 end, 3000)
idle(140)
cp("vorspann-wer-bist-du", "script $9CC731: Who... who are you?")
wait("vorspann-nicht-wichtig", function() return scr() == 0x9CC744 end, 3000)
idle(320)
cp("vorspann-nicht-wichtig", "script $9CC744: That's not important!")
wait("vorspann-roboter-einmischen", function() return scr() == 0x9CC76D end, 3000)
idle(260)
cp("vorspann-roboter-einmischen", "script $9CC76D: meddling with the experiments")
wait("vorspann-komm-mit", function() return scr() == 0x9CC77E end, 3000)
idle(60)
cp("vorspann-komm-mit", "script $9CC77E: Come along.")
wait("vorspann-carltron", function() return scr() == 0x9CC7D3 end, 3000)
idle(190)
cp("vorspann-carltron", "script $9CC7D3: Who's that, Carltron?")
wait("vorspann-niemand", function() return scr() == 0x9CC7DF end, 3000)
idle(185)
cp("vorspann-niemand", "script $9CC7DF: no one at all")
wait("vorspann-weiterarbeiten", function() return scr() == 0x9CC7EE end, 3000)
idle(130)
cp("vorspann-weiterarbeiten", "script $9CC7EE: Continue with your work")
wait("vorspann-nach-ihnen", function() return scr() == 0x9CC892 end, 3000)
idle(90)
cp("vorspann-nach-ihnen", "script $9CC892: After you")
wait("vorspann-korridor", function() return scr() == 0x9CC8DE end, 3000)
cp("vorspann-korridor", "script $9CC8DE: camera moves up the corridor")
wait("vorspann-allein", function() return scr() == 0x9CC8FA end, 3000)
cp("vorspann-allein", "script $9CC8FA: song 23")
wait("vorspann-und-jetzt", function() return scr() == 0x9CC907 end, 3000)
idle(115)
cp("vorspann-und-jetzt", "script $9CC907: Now what?")
wait("erste-spielbare-karte", function() return map() == 70 and scr() == 0x000078 end, 600)
cp("erste-spielbare-karte", "event script finished, the player has control")
idle(50)
cp("erste-spielbare-karte-ruhe", "anchor + 50 frames without input")
-- exploration
-- ==== steps end ====

local n = 0
for _, s in ipairs(STEPS) do if s.k == "cp" then n = n + 1; CPNUM[s] = n end end
emu.log(string.format("slice_oracle: %d steps, %d checkpoints, NMI $%04X, RESET $%04X", #STEPS, n, NMI_VEC, RESET_VEC))
