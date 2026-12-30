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
--   SOE_WATCH        exploration: comma-separated CPU addresses (hex); every read or execution
--                    is logged to watch.csv with frame, boy position and map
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
local LOAD    = os.getenv("SOE_LOAD") == "1"   -- with SOE_SRAM: from the title through the load menu into the game, then stop
local DOG     = os.getenv("SOE_DOG") == "1"    -- resumed on the Player Status page: R to the dog's page and back, then stop
local ACTION  = os.getenv("SOE_ACTION") == "1"  -- resumed on the Player Status page: ring to Action, open its page, then stop
local STEREO  = os.getenv("SOE_STEREO") == "1"  -- resumed on the Player Status page: ring to Control Prefs, SELECT twice (Mono, Stereo), then stop
local FLASH   = os.getenv("SOE_FLASH") == "1"   -- the lesson leaves Flash in the ring (no second B), slice parts 6 and 7 follow part 5
local DEMO    = os.getenv("SOE_DEMO") or ""   -- "1": no START on the title, the demo and back to the title, then stop; "start": START in the demo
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
local REG_ORDER = { "inidisp", "obsel", "oamaddl", "oamaddh", "bgmode", "mosaic", "bgsc", "bg12nba", "bg34nba", "hofs", "vofs",
  "m7sel", "m7a", "m7b", "m7c", "m7d", "m7x", "m7y", "m7hofs", "m7vofs", "w12sel", "w34sel", "wobjsel",
  "wh0", "wh1", "wh2", "wh3", "wbglog", "wobjlog", "tm", "ts", "tmw", "tsw", "cgwsel", "cgadsub",
  "fixed_color", "setini" }
local TRACK_EXTRA = { "hvLatch", "hLatch", "m7Latch", "hdmaen", "nmitimen", "htime", "vtime" }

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

-- Exploration: log reads/executions of given addresses (e.g. the first byte of a trigger script).
local WATCH = os.getenv("SOE_WATCH") or ""
if WATCH ~= "" then
  local wf = io.open(OUT .. "watch.csv", "w")
  wf:write("frame,addr,kind,boy_x,boy_y,map\n")
  for w in WATCH:gmatch("[^,]+") do
    local a = tonumber(w, 16)
    local function logit(kind)
      return function()
        wf:write(string.format("%d,%06X,%s,%d,%d,%d\n", (frame or -1) + 1, a, kind,
          emu.read16(0x4EA3, WR), emu.read16(0x4EA5, WR), emu.read(0x0ADB, WR)))
        wf:flush()
      end
    end
    emu.addMemoryCallback(logit("read"), emu.callbackType.read, a, a)
    emu.addMemoryCallback(logit("exec"), emu.callbackType.exec, a, a)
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

-- RNG: $80859B rotates and adds the four words $0133-$0139 (labels.md: rng_rotate?); count its calls.
local rngCalls, rngCallsFrame = 0, 0
emu.addMemoryCallback(function() rngCalls = rngCalls + 1 end, emu.callbackType.exec, 0x80859B, 0x80859B)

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

-- Shop list as "item:price" pairs: item bytes from $0B97 up to one with bit 7, a price word each from $0BC7
-- (written by the script command SHOP_ADD, $8CE6B6). Empty until the first shop: the memory is all zeros then.
local function shopList()
  if rd(0x0B97) == 0 and rd16(0x0BC7) == 0 then return "" end
  local t = {}
  for i = 0, 0x2F do
    local item = rd(0x0B97 + i)
    if item & 0x80 ~= 0 then break end
    t[#t + 1] = string.format("%02X:%d", item, rd16(0x0BC7 + 2 * i))
  end
  return table.concat(t, " ")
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
  { "boy_hp", function() return rd16(0x4EB3) end },           -- boy entity +0x2A
  { "e2_hp",  function() return rd16(0x3DE5 + 2 * 0x8E + 0x2A) end },  -- monster slots 2 and 3 ($3F01, $3F8F):
  { "e3_hp",  function() return rd16(0x3DE5 + 3 * 0x8E + 0x2A) end },  -- the two robots of the first fight
  { "rng",    function() return string.format("%04X%04X%04X%04X", rd16(0x0133), rd16(0x0135), rd16(0x0137), rd16(0x0139)) end },
  { "rng_calls", function() return rngCallsFrame end },      -- calls of the RNG step $80859B in this frame
  { "pass",   function() return rd16(0x0B19) end },           -- main loop passes; several frames can share one
  { "money",  function() return rd16(0x0AC6) | (rd(0x0AC8) << 16) end },  -- talons, 24 bits
  { "ring_request", function() return rd16(0x05A9) end },     -- 2 boy, 4 dog, $8000 a ring has run
  { "shop",   shopList },
}
-- Hits: every frame the HP of the boy (+0x2A of $4E89), the dog ($4F37) and the 30 monster slots
-- ($3DE5 + n * $8E) is compared with the previous frame; each decrease is a hit, logged with the
-- RNG words and the number of RNG steps in that frame. state.json gets the hits since the previous
-- checkpoint ("hits"); hits.csv in the output folder gets all of them.
local HP_SLOTS = { { "boy", 0x4E89 }, { "dog", 0x4F37 } }
for n = 0, 29 do HP_SLOTS[#HP_SLOTS + 1] = { string.format("monster%d", n), 0x3DE5 + n * 0x8E } end
local hpPrev, hitsSince, hitsFile = {}, {}, nil
local function scanHits()
  if not hitsFile then
    hitsFile = io.open(OUT .. "hits.csv", "w")
    hitsFile:write("frame,who,entity,hp_before,hp_after,damage,rng,rng_calls\n")
  end
  for _, e in ipairs(HP_SLOTS) do
    local hp = rd16(e[2] + 0x2A)
    local old = hpPrev[e[1]]
    if old and hp < old and old <= 9999 and T.inidisp & 0x80 == 0 then   -- not in forced blank (map loads reset slots)
      local rng = string.format("%04X%04X%04X%04X", rd16(0x0133), rd16(0x0135), rd16(0x0137), rd16(0x0139))
      hitsSince[#hitsSince + 1] = O({ { "frame", frame }, { "who", e[1] }, { "entity", e[2] }, { "hp_before", old },
        { "hp_after", hp }, { "damage", old - hp }, { "rng", rng }, { "rng_calls", rngCallsFrame } })
      hitsFile:write(string.format("%d,%s,%04X,%d,%d,%d,%s,%d\n", frame, e[1], e[2], old, hp, old - hp, rng, rngCallsFrame))
      hitsFile:flush()
    end
    hpPrev[e[1]] = hp
  end
end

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
    { "ppu_written", written },
    { "midframe_writes", mids },
    { "hits", hitsSince },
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
  hitsSince = {}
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
        setHeld(type(s.btn) == "function" and s.btn() or s.btn)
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
  rngCallsFrame = rngCalls; rngCalls = 0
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
  scanHits()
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

-- Walk the boy to (tx, ty) in map pixels: first along `first` ("x" or "y"), then the other axis.
-- When the position does not change for 6 frames (corner of an obstacle, the dog in the way), it
-- sidesteps for 10 frames perpendicular to the blocked direction, alternating sides.
local onTheWay = nil                              -- function that may take over the buttons of a walk, nil: just walk
local function walkTo(name, tx, ty, first, max, tol)
  tol = tol or 2
  local other = onTheWay                          -- the steps run later: what counts is the value when they are listed
  local function bx() return rd16(0x4EA3) end
  local function by() return rd16(0x4EA5) end
  local function dir(axis)
    if axis == "x" then
      if bx() < tx - tol then return "right" elseif bx() > tx + tol then return "left" end
    else
      if by() < ty - tol then return "down" elseif by() > ty + tol then return "up" end
    end
    return nil
  end
  local second = first == "x" and "y" or "x"
  local lx, ly, still, side, sideLeft, flip = -1, -1, 0, nil, 0, false
  local PERP = { left = { "up", "down" }, right = { "up", "down" }, up = { "left", "right" }, down = { "left", "right" } }
  wait(name, function() return dir("x") == nil and dir("y") == nil end, max or 600, function()
    local d = dir(first) or dir(second)
    if not d then return {} end
    local b = other and other()
    if b then return b end
    if bx() == lx and by() == ly then still = still + 1 else still = 0 end
    lx, ly = bx(), by()
    if sideLeft > 0 then sideLeft = sideLeft - 1; return { side } end
    if still >= 6 then
      flip = not flip
      side = PERP[d][flip and 1 or 2]
      sideLeft = 10; still = 0
      return { side }
    end
    return { d }
  end)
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
if DEMO ~= "" then
  -- Nobody presses START: the title script goes dark on its own and the demo plays (maps 24, 10, 25, 26, 16, 84, a page
  -- of names after all but 25), then a soft reset leads back to the logo and the title.
  local function lit(m, page) return map() == m and (T.tm == 4) == page and not blank() and bright() == 15 end
  local function scene(name, m, frames, note)
    wait(name, function() return lit(m, false) end, 3000)
    idle(frames)
    cp(name, note)
  end
  local function names(name, m, note)
    wait(name, function() return lit(m, true) end, 3000)
    cp(name, note)
  end
  scene("demo-start", 24, 0, "map 24, first picture at full brightness, song 37")
  names("demo-names-1", 24, "Executive producer, producers")
  scene("demo-map-10", 10, 100, "map 10, 100 frames after full brightness")
  if DEMO == "start" then                            -- START in the middle of the demo: the name entry (empty SRAM)
    hold({ "start" }, 2)
    wait("demo-left", function() return not blank() and T.bgmode == 4 and bright() == 15 end, 600)
    cp("demo-left", "START in the demo: name entry")
  else
    names("demo-names-2", 10, "Programmers")
    scene("demo-map-25", 25, 40, "map 25, 40 frames after full brightness, no names after it")
    scene("demo-map-26", 26, 100, "map 26, 100 frames after full brightness")
    names("demo-names-3", 26, "Artists")
    scene("demo-map-16", 16, 100, "map 16, 100 frames after full brightness")
    names("demo-names-4", 16, "Composer")
    scene("demo-map-84", 84, 100, "map 84, 100 frames after full brightness")
    names("demo-end", 84, "Associate producer, quality assurance: the last page, then the soft reset")
    wait("demo-logo", function() return map() == 0 and T.bgmode & 7 == 1 and not blank() and bright() == 15 end, 600)
    cp("demo-logo", "after the soft reset: first visible frame of the logo")
    wait("demo-title", function() return lit(97, false) end, 600)
    cp("demo-title", "the title is back: map 97 at full brightness, the pan runs")
  end
  STEPS[#STEPS + 1] = { k = "do", fn = function() finish("done", 0) end }
end
idle(30)
hold({"start"}, 2)
wait("title_out_mid", function() return bright() <= 8 end, 100)
cp("titel-ausblenden-mitte")
if LOAD then
  -- Title with a valid save: START leads to the load menu, B on the slot asks "Load this game?", B on Yes loads it.
  wait("laden_menue_ein", function() return not blank() and bright() == 15 end, 600)
  idle(10)
  cp("laden-menue", "load menu, cursor on the last used slot")
  hold({"b"}, 2)
  wait("laden_frage_aus", function() return bright() <= 8 end, 100)
  wait("laden_frage_ein", function() return not blank() and bright() == 15 end, 600)
  idle(10)
  cp("laden-frage", "Load this game?, pointer on Yes")
  hold({"b"}, 2)
  wait("laden_aus_mitte", function() return bright() <= 8 end, 100)
  cp("laden-ausblenden-mitte")
  wait("laden_schwarz", function() return blank() end, 100)
  cp("laden-schwarz", "forced blank, the game loads the slot")
  wait("laden_ein_1", function() return not blank() end, 600)
  cp("laden-einblenden-1", "first visible frame of the loaded map")
  wait("laden_ein_mitte", function() return not blank() and bright() >= 8 end, 100)
  cp("laden-einblenden-mitte")
  wait("laden_ein_voll", function() return not blank() and bright() == 15 end, 100)
  cp("laden-voll", "full brightness")
  idle(120)
  cp("laden-kontrolle", "120 frames later, no input")
  STEPS[#STEPS + 1] = { k = "do", fn = function() finish("done", 0) end }
end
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
wait("vorspann-podunk-totale", function() return scr() == 0x93E7E3 end, 3000)
cp("vorspann-podunk-totale", "script $93E7E3: street, full brightness")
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
wait("vorspann-blitz", function() return scr() == 0x93E9E7 end, 3000)
idle(50)
cp("vorspann-blitz", "script $93E9E7: white flash")
wait("vorspann-30-jahre", function() return scr() == 0x93EA1C end, 3000)
idle(100)
cp("vorspann-30-jahre", "script $93EA1C: text Thirty years later...")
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
wait("vorspann-eingang-offen", function() return scr() == 0x948393 end, 3000)
idle(160)
cp("vorspann-eingang-offen", "script $948393: the door is open")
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
wait("vorspann-teleport-blitz", function() return scr() == 0x9CC587 end, 3000)
idle(30)
cp("vorspann-teleport-blitz", "script $9CC587: white flash")
wait("vorspann-ankunft", function() return scr() == 0x9CC5C4 end, 3000)
idle(40)
cp("vorspann-ankunft", "script $9CC5C4: song 29")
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
-- ==== Slice part 2: bazooka, first fight, ring menu, escape pod, flight, crash, jungle ====
local function title()                         -- window title / menu text buffer $7E05B1 (ASCII)
  local t = {}
  for i = 0, 30 do local c = rd(0x05B1 + i); if c == 0 then break end; t[#t + 1] = string.char(c) end
  return table.concat(t)
end
local function ringOpen() return rd(0x0009) == 1 end   -- DP $09 = 1 while the ring itself is shown
local function onField() return T.bgmode & 7 == 1 and bright() == 15 and not blank() and not ringOpen() end
local function ehp(n) return rd16(0x3DE5 + n * 0x8E + 0x2A) end
local function ex(n) return rd16(0x3DE5 + n * 0x8E + 0x1A) end
local function ey(n) return rd16(0x3DE5 + n * 0x8E + 0x1C) end
-- Chase monster slot n: line up on one axis, face it, fire (B) at most every 40 frames.
local function chase(n)
  local lastShot = -100
  return function()
    local dx, dy = ex(n) - rd16(0x4EA3), ey(n) - rd16(0x4EA5)
    local face
    if math.abs(dy) <= 10 then face = dx > 0 and "right" or "left"
    elseif math.abs(dx) <= 10 then face = dy > 0 and "down" or "up" end
    if face then
      if frame - lastShot >= 40 then lastShot = frame; return { face, "b" } end
      if frame - lastShot < 3 then return { face, "b" } end
      return { face }
    end
    if math.abs(dy) < math.abs(dx) then return { dy > 0 and "down" or "up" } end
    return { dx > 0 and "right" or "left" }
  end
end
-- cond must hold for n consecutive frames (fades and page builds go through several states)
local function stable(cond, n)
  local c = 0
  return function() if cond() then c = c + 1 else c = 0 end; return c >= n end
end
local function ringTo(name, dirBtn)
  press("ring_open " .. name, {"y"}, ringOpen, 300, 2, 30)
  press("ring_to " .. name, {dirBtn or "right"}, function() return ringOpen() and title() == name end, 300, 2, 30)
  idle(20)
end
local function pageOpen(name)
  hold({"b"}, 2)
  wait("page " .. name, stable(function() return T.bgmode & 7 == 4 and bright() == 15 and not blank() end, 20), 300)
end
local function closeMenu(name)
  press("close " .. name, {"y"}, onField, 200, 2, 30)
  idle(10)
end

walkTo("zur-kugel", 520, 215, "y", 300)
cp("bazooka-kugel", "boy next to the container right of the pad")
hold({"b"}, 2)
wait("bazooka_song", function() return song() == 61 end, 300)
idle(180)
cp("bazooka-erhalten", "Received Bazooka (song 61)")
wait("kampf_musik", function() return song() == 45 end, 1500)
cp("kampf-musik", "song 45, the floor hatches open")
idle(150)
cp("kampf-roboter-erscheinen", "two Guardbots out of the hatches, This does not look good!")
wait("kampf_beginn", function() return scr() == 0x1E end, 600)
cp("kampf-beginn", "script done, fight starts; robots in monster slots 2 and 3")
-- ring menu, every entry and every page
ringTo("Player Status")
cp("ring-player-status")
pageOpen("Player Status")
cp("ring-seite-player-status", "Boy's Stats")
if DOG then
  -- R on the page of the boy shows the page of the dog (fade out, page, fade in); R again goes back to the boy
  hold({"r"}, 2)
  wait("hund_aus_mitte", function() return bright() <= 8 end, 200)
  cp("ring-hund-ausblenden-mitte")
  wait("hund_schwarz", function() return blank() end, 200)
  cp("ring-hund-schwarz")
  wait("hund_ein_1", function() return not blank() end, 600)
  cp("ring-hund-einblenden-1")
  wait("hund_voll", function() return not blank() and bright() == 15 end, 200)
  idle(20)
  cp("ring-seite-hund", "The Dog's Stats")
  hold({"r"}, 2)
  wait("junge_aus_mitte", function() return bright() <= 8 end, 200)
  wait("junge_schwarz", function() return blank() end, 200)
  wait("junge_ein", function() return not blank() and bright() == 15 end, 600)
  idle(20)
  cp("ring-seite-junge-zurueck", "Boy's Stats again")
  STEPS[#STEPS + 1] = { k = "do", fn = function() finish("done", 0) end }
end
closeMenu("Player Status")
if ACTION then
  ringTo("Action")
  cp("ring-action")
  pageOpen("Action")
  cp("ring-seite-action", "Action page")
  STEPS[#STEPS + 1] = { k = "do", fn = function() finish("done", 0) end }
end
if STEREO then
  -- a resumed run starts with empty battery RAM, so $306000 = 0 (Stereo), unlike the full run (1, Mono)
  ringTo("Control Prefs")
  cp("ring-control-prefs")
  pageOpen("Control Prefs")
  cp("ring-seite-control-prefs", "Configuration 1, Stereo")
  hold({"select"}, 2)
  idle(40)
  cp("ring-seite-control-prefs-mono", "SELECT: Mono")
  hold({"select"}, 2)
  idle(40)
  cp("ring-seite-control-prefs-stereo", "SELECT again: Stereo")
  STEPS[#STEPS + 1] = { k = "do", fn = function() finish("done", 0) end }
end
ringTo("Weapon Skill")
cp("ring-weapon-skill")
pageOpen("Weapon Skill")
cp("ring-seite-weapon-skill-swords")
press("ws_axes", {"r"}, function() return title() == "Axes" end, 120, 2, 30)
idle(20)
cp("ring-seite-weapon-skill-axes")
press("ws_spears", {"r"}, function() return title() == "Spears" end, 120, 2, 30)
idle(20)
cp("ring-seite-weapon-skill-spears")
closeMenu("Weapon Skill")
ringTo("Targeting")
cp("ring-targeting")
press("targeting", {"b"}, function() return title() == "Guardbot" end, 200, 2, 30)
idle(20)
cp("ring-seite-targeting", "target cursor on a Guardbot")
press("targeting_back", {"y"}, function() return ringOpen() and title() == "Targeting" end, 200, 2, 30)
closeMenu("Targeting")
ringTo("Window Edit")
cp("ring-window-edit")
pageOpen("Window Edit")
cp("ring-seite-window-edit", "Window Prefs")
closeMenu("Window Edit")
ringTo("Control Prefs")
cp("ring-control-prefs")
pageOpen("Control Prefs")
cp("ring-seite-control-prefs", "Configuration 1")
closeMenu("Control Prefs")
ringTo("Bazooka", "down")
cp("ring-waffe-bazooka", "weapon ring")
press("ammo", {"b"}, function() return title() ~= "Bazooka" end, 200, 2, 30)
idle(20)
cp("ring-seite-bazooka-munition", "Thunder Ball x100, 200 to 200")
press("ammo_back", {"y"}, function() return ringOpen() and title() == "Bazooka" end, 200, 2, 30)
closeMenu("Bazooka")
-- the fight
wait("roboter_1", function() return ehp(2) == 0 end, 900, chase(2))
cp("kampf-roboter-1-besiegt", "frame of the hit, see hits")
wait("roboter_2", function() return ehp(3) == 0 end, 900, chase(3))
cp("kampf-roboter-2-besiegt")
wait("sieg", function() return song() == 26 end, 600)
idle(100)
cp("kampf-sieg", "song 26, the boy holds up the bazooka")
wait("welle_2", function() return song() == 46 end, 1200)
cp("roboter-welle-2", "song 46, more Guardbots")
wait("weg_raus", function() return scr() == 0x9CCB1B end, 1200)
idle(120)
cp("fluchtkapsel-weg-raus", "This looks like a way out.")
wait("buddy", function() return scr() == 0x9CCB8C end, 1200)
idle(80)
cp("fluchtkapsel-buddy", "Is that you, Buddy?")
wait("dunkel", function() return scr() == 0x9CCB95 end, 600)
idle(170)
cp("fluchtkapsel-dunkel", "I can't see very well. It's dark in here!")
idle(250)
cp("fluchtkapsel-kapsel", "Hey! I think this is some sort of futuristic escape pod!")
wait("oops", function() return scr() == 0x9CCBBF end, 600)
idle(150)
cp("fluchtkapsel-steuerpad", "Oops! There goes the Control Pad!")
wait("flug", function() return T.bgmode & 7 == 7 and not blank() and bright() >= 1 end, 3000)
cp("flug-einblenden", "escape pod over the landscape, BG mode 7, song 39")
local lastB, sameB = -1, 0
wait("flug_voll", function()
  if bright() == lastB then sameB = sameB + 1 else sameB = 0; lastB = bright() end
  return sameB >= 30 and lastB >= 1 end, 400)
cp("flug", "brightness has stopped rising (30 frames unchanged)")
idle(200)
cp("flug-mitte", "anchor flug + 200 frames")
wait("absturz", function() return song() == 40 end, 1200)
cp("absturz", "song 40")
wait("dschungel_ein", function() return map() == 56 and not blank() and bright() >= 1 end, 1200)
cp("dschungel-einblenden", "map 56, song 9")
wait("dschungel", function() return map() == 56 and bright() == 15 end, 200)
cp("dschungel")
wait("landung_text", function() return scr() == 0x9487C4 end, 600)
idle(150)
cp("dschungel-landung-text", "Whoa! That was some landing! I think the pod and bazooka are shot!")
-- the dialog boxes wait for a button: B every 148 frames, a checkpoint just before each press
hold({"b"}, 2)
idle(145)
cp("dschungel-wo-bin-ich", "Wh... Where am I, anyway? And, where's my dog?")
hold({"b"}, 2)
idle(145)
cp("dschungel-hier-buddy", "Here, buddy!")
hold({"b"}, 2)
idle(145)
cp("dschungel-hier-pupster", "Here, pupster! Where are you, boy?")
hold({"b"}, 2)
idle(145)
cp("dschungel-bist-du-das", "Wow! Is that really you? (the dog as a wolf)")
hold({"b"}, 2)
idle(145)
cp("dschungel-anders", "You've changed!")
hold({"b"}, 2)
idle(145)
cp("dschungel-hmmm", "Hmmm...")
hold({"b"}, 2)
idle(145)
cp("dschungel-stock", "If you're really my dog, you'll fetch this stick.")
hold({"b"}, 2)
idle(145)
cp("dschungel-hol-es", "OK! Go get it!")
hold({"b"}, 2)
idle(145)
cp("dschungel-hund-rennt-los", "no text box: the dog runs off")
hold({"b"}, 2)
idle(145)
cp("dschungel-hund-bringt-knochen", "no text box: the dog comes back with a bone")
hold({"b"}, 2)
idle(145)
cp("dschungel-knochen", "Well, this isn't the stick. But it'll do!")
hold({"b"}, 2)
idle(145)
cp("dschungel-schauen-wir-uns-um", "C'mon buddy, let's look around.")
hold({"b"}, 2)
wait("dschungel_frei", function() return scr() == 0xF0 end, 600)
cp("dschungel-kontrolle", "script done, the player has control (Bone Crusher from the dog)")
-- first steps: the start of the BFS route towards the exit to map 92 (Raptor), cells (16-18, 64-68)
walkTo("dschungel-weg-1", 552, 1080, "x", 300, 3)
cp("dschungel-schritte-1", "boy at (552, 1080)")
walkTo("dschungel-weg-2", 552, 968, "y", 300, 3)
cp("dschungel-schritte-2", "boy at (552, 968), camera scrolled up")

-- ==== Slice part 3: sniffing dog (L/R), the way out of the southern jungle, map 92 ====
hold({ "l" }, 100)
cp("dschungel-wittern", "L held: the dog goes to the sniffing point")
hold({ "r" }, 60)
cp("dschungel-wittern-r", "R held")
idle(20)
-- way to the exit at x 752..815, y 80..111 (step trigger of map 56 that loads map 92), waypoints from a
-- search with re-evermore's movement code that keeps away from the plants
walkTo("w56-01", 544, 952, "x", 600)
walkTo("w56-02", 592, 920, "x", 600)
walkTo("w56-03", 728, 864, "x", 600)
walkTo("w56-04", 696, 840, "y", 600)
walkTo("w56-05", 632, 776, "y", 600)
walkTo("w56-06", 520, 728, "y", 600)
cp("dschungel-weg-west", "boy at (520, 728)")
walkTo("w56-07", 512, 656, "y", 600)
walkTo("w56-08", 672, 568, "y", 600)
walkTo("w56-09", 696, 432, "x", 600)
cp("dschungel-weg-mitte", "boy at (696, 432)")
walkTo("w56-10", 904, 424, "y", 600)
walkTo("w56-11", 832, 264, "y", 600)
walkTo("w56-12", 776, 192, "y", 600)
cp("dschungel-ausgang", "boy below the exit")
wait("karte92_laden", function() return map() == 92 end, 600, { "up" })
wait("karte92_ein", function() return map() == 92 and not blank() and bright() >= 1 end, 600)
cp("raptor-einblenden", "map 92 fades in")
wait("karte92_hell", function() return bright() == 15 end, 200)
cp("raptor-karte", "map 92, full brightness")
idle(60)
cp("raptor-szene", "anchor + 60 frames: the party walks in")
-- the player has control when the script list ($2F28) stays empty
wait("karte92_frei", stable(function() return rd16(0x2F28) == 0 end, 30), 1500)
cp("raptor-kontrolle", "script list empty for 30 frames, the player has control")
walkTo("w92-1", 232, 320, "y", 300)
cp("raptor-schritte", "boy at (232, 320), before the ambush trigger at y 240..255")
-- the ambush: up into the trigger, tap B through the text, then stand still until the raptors have beaten the party
wait("hinterhalt", function() return rd16(0x4EA5) <= 255 end, 300, { "up" })
cp("hinterhalt-start", "the ambush script starts")
press("hinterhalt-text", { "b" }, stable(function() return true end, 600), 700)
cp("hinterhalt-kampf", "600 frames of tapping B")
idle(900)
cp("hinterhalt-kampf-2", "900 more frames, no input")
wait("hinterhalt_ende", function() return map() == 81 end, 20000)
cp("hinterhalt-ende", "map 81 after the defeat")
-- the village (map 81): B through the texts until the choice table $061F holds the two answers, try the pointer,
-- answer "Sure", save into the first slot and play on to control
press("dorf-texte", { "b" }, function() return rd16(0x061F) == 2 end, 20000, 2, 90)
idle(20)
cp("dorf-frage", "the save question, pointer on Sure")
hold({ "down" }, 4)
idle(20)
cp("dorf-frage-nein", "pointer on No thanks")
hold({ "up" }, 4)
idle(20)
cp("dorf-frage-ja", "pointer back on Sure")
hold({ "b" }, 2)
idle(200)
cp("dorf-speichermenue", "the save menu")
hold({ "b" }, 2)
idle(200)
cp("dorf-gespeichert", "after confirming the first slot")
press("dorf-weiter", { "b" }, stable(function() return rd16(0x2F28) == 0 end, 60), 6000, 2, 90)
cp("dorf-kontrolle", "script list empty, the player has control in the village")
-- out of the hut to the man in front of Fire Eyes' hut, talk, name the dog; corners as the engine's goto finds them
walkTo("huette-1", 672, 160, "x", 600)
wait("huette_aus", function() return map() ~= 81 end, 600, { "down" })
wait("dorf37_hell", function() return not blank() and bright() == 15 end, 600)
press("dorf37_frei", { "b" }, stable(function() return rd16(0x2F28) == 0 end, 60), 6000, 2, 90)
cp("dorf37-kontrolle", "map 37, the player has control")
walkTo("mann-1", 808, 472, "y", 600)
walkTo("mann-2", 664, 472, "x", 600)
walkTo("mann-3", 664, 424, "y", 600)
walkTo("mann-4", 520, 424, "x", 600)
walkTo("mann-5", 520, 520, "y", 600)
walkTo("mann-6", 632, 520, "x", 600)
walkTo("mann-7", 632, 584, "y", 600)
walkTo("mann-8", 712, 584, "x", 600)
walkTo("mann-9", 712, 712, "y", 600)
walkTo("mann-10", 520, 712, "x", 600)
hold({ "up" }, 3)
idle(20)
cp("dorf37-mann", "in front of the man at Fire Eyes' hut")
press("mann-reden", { "b" }, function() return not blank() and T.bgmode == 4 and bright() == 15 end, 6000, 2, 40)
idle(20)
cp("hundename", "name entry for the dog, empty")
typeName(0x2234, "Rex")
idle(8)
press("hund_fertig", { "start" }, function() return bright() < 15 end, 300, 2, 30)
-- the lesson goes on to the alchemy screen (command $63 at $95DEAA)
press("unterricht", { "b" }, function() return scr() == 0x95DEAB end, 8000, 2, 40)
wait("alchemie_hell", function() return not blank() and bright() == 15 end, 300)
idle(40)
cp("alchemie", "alchemy screen, as it opens")
hold({ "down" }, 2)
idle(30)
cp("alchemie-runter", "after Down")
hold({ "b" }, 2)
idle(30)
cp("alchemie-b", "after B")
hold(FLASH and {} or { "b" }, 2)
idle(30)
cp("alchemie-b2", "after B again")
hold({ "start" }, 2)
wait("alchemie_zu", function() return bright() < 15 end, 300)
wait("alchemie_feld", function() return not blank() and bright() == 15 end, 600)
idle(20)
cp("alchemie-verlassen", "back on the map after Start")
press("unterricht_ende", { "b" }, stable(function() return rd16(0x2F28) == 0 end, 60), 8000, 2, 90)
cp("unterricht-kontrolle", "the lesson is over, the player has control")

-- ==== Slice part 4: the village: talons from a gourd, the inn, the item shop, one Petal used ====
local function free(name) wait(name, stable(function() return bright() == 15 and not blank() and rd16(0x2F28) == 0 end, 30), 900) end
local function door(name, btn, to)
  wait(name, function() return map() == to end, 600, { btn })
  free(name .. " free")
end
local function route(name, first, points)   -- corners of a way, the legs change the axis
  for i, p in ipairs(points) do
    walkTo(name .. "-" .. i, p[1], p[2], first, 600)
    first = first == "x" and "y" or "x"
  end
end
-- Walks up to a figure that wanders about (ptr: where the map script keeps its address), faces it and taps B until its
-- script runs. A blocked step is answered with 12 frames across, like walkTo.
local function talkTo(name, ptr)
  local lx, ly, still, side, sideLeft, flip = -1, -1, 0, nil, 0, false
  wait(name, function() return rd16(0x2F28) ~= 0 end, 1500, function()
    local x, y = rd16(0x4EA3), rd16(0x4EA5)
    local dx, dy = rd16(rd16(ptr) + 0x1A) - x, rd16(rd16(ptr) + 0x1C) - y
    local alongX = math.abs(dx) >= math.abs(dy)
    local far, off = math.abs(alongX and dx or dy), math.abs(alongX and dy or dx)
    local face = alongX and (dx > 0 and "right" or "left") or (dy > 0 and "down" or "up")
    if far <= 28 and off <= 8 then return frame % 16 < 2 and { "b" } or (frame % 16 < 8 and { face } or {}) end
    if x == lx and y == ly then still = still + 1 else still = 0 end
    lx, ly = x, y
    if sideLeft > 0 then sideLeft = sideLeft - 1; return { side } end
    if off > 6 and far <= 28 then face = alongX and (dy > 0 and "down" or "up") or (dx > 0 and "right" or "left") end
    if still >= 6 then
      flip = not flip; still = 0; sideLeft = 12
      side = (face == "left" or face == "right") and (flip and "up" or "down") or (flip and "left" or "right")
      return { side }
    end
    return { face }
  end)
end
route("firehut", "y", { { 152, 848 }, { 128, 848 } })
door("firehut-out", "down", 37)
route("to-hut2", "y", { { 552, 718 }, { 722, 718 }, { 722, 590 }, { 680, 590 }, { 680, 578 }, { 642, 578 }, { 642, 546 },
  { 594, 546 }, { 594, 496 }, { 510, 496 }, { 510, 432 }, { 556, 432 }, { 556, 414 }, { 664, 414 } })
door("hut2-in", "up", 81)
walkTo("hut2-gourd-1", 432, 200, "y", 600)
walkTo("hut2-gourd-2", 432, 136, "y", 600)
hold({ "up" }, 3)
hold({ "b" }, 2)
wait("hut2-talons", function() return rd16(0x0AC6) == 30 end, 120)
idle(40)
cp("village-talons", "Found 30 talons, from the right gourd of the hut")
free("hut2-free")
-- the inn: purse window, a night for 10 talons, no saving
route("hut2-leave", "y", { { 432, 200 }, { 400, 264 } })
door("hut2-out", "down", 37)
route("to-inn", "y", { { 664, 468 }, { 808, 468 } })
door("inn-in", "up", 81)
cp("inn", "map 81, the inn")
route("inn-keeper", "y", { { 672, 152 }, { 640, 152 } })
talkTo("inn-talk", 0x2837)
idle(90)
cp("inn-welcome", "Hello, friend. Welcome to my inn.")
press("inn-question", { "b" }, function() return rd16(0x061F) == 2 end, 600, 2, 90)
idle(110)
cp("inn-purse-open", "Would you like to rest for 10 talons?, pointer on Sure, purse window with 30")
hold({ "b" }, 2)
wait("inn-paid", function() return rd16(0x0AC6) == 20 end, 200)
idle(20)
cp("inn-purse-paid", "text box gone, purse window with 20")
-- the song upload right after CURR_HIDE holds the main loop for about 55 frames with half of the window still on screen
wait("inn-purse-gone", function() return scr() == 0x95D735 end, 600)
idle(10)
cp("inn-purse-closed", "script $95D735: boy and dog in bed, purse window closed")
wait("inn-rested", function() return scr() == 0x95D79A end, 1500)
idle(120)
cp("inn-rested", "I hope you had a good rest.")
hold({ "b" }, 2)
idle(150)
cp("inn-save-question", "Would you like for me to record your progress?")
hold({ "down" }, 4)
idle(20)
hold({ "b" }, 2)
press("inn-bye", { "b" }, stable(function() return rd16(0x2F28) == 0 end, 60), 900, 2, 90)
cp("inn-control", "the player has control, not saved")
route("inn-pot", "y", { { 720, 152 }, { 608, 152 } })
hold({ "up" }, 3)
hold({ "b" }, 2)
idle(60)
cp("inn-nectar", "Found some Nectar, from the pot at the left")
free("inn-free")
-- the item shop: buy a Petal, too poor for a second one, sell the Nectar
route("inn-leave", "x", { { 672, 152 }, { 672, 264 } })
door("inn-out", "down", 37)
route("to-shop", "y", { { 808, 468 }, { 654, 468 }, { 654, 418 }, { 548, 418 }, { 548, 432 }, { 498, 432 }, { 498, 478 },
  { 430, 478 }, { 430, 466 }, { 334, 466 }, { 334, 500 }, { 264, 508 } })
door("shop-in", "up", 81)
cp("shop", "map 81, the item shop")
idle(100)
talkTo("shop-talk", 0x2455)
idle(170)
cp("shop-welcome", "Hello, traveler. I'm the source for goods in this village.")
hold({ "b" }, 2)
idle(150)
cp("shop-question", "What can I do for you?")
hold({ "b" }, 2)
idle(150)
cp("shop-buy-ring", "buy ring open")
hold({ "right" }, 2)
idle(60)
cp("shop-buy-ring-turned", "after one turn to the right: Pixie Dust, 150")
hold({ "left" }, 2)
idle(60)
hold({ "b" }, 2)
idle(50)
cp("shop-buy-marked", "first B on Petals: nothing bought yet, the second B buys")
hold({ "b" }, 2)
wait("shop-paid", function() return rd16(0x0AC6) == 5 end, 200)
idle(60)
cp("shop-bought", "one Petal for 15, 5 talons left, the ring stays open")
hold({ "b" }, 2)
idle(50)
hold({ "b" }, 2)
idle(200)
cp("shop-too-poor", "I'm sorry. You don't have enough talons to purchase that item.")
hold({ "b" }, 2)
idle(150)
cp("shop-buy-ring-again", "the buy ring opens again after the refusal")
hold({ "y" }, 2)
free("shop-bye")
idle(20)
cp("shop-buy-closed", "Y closes the ring and ends the talk")
talkTo("shop-talk-2", 0x2455)
idle(170)
hold({ "b" }, 2)
idle(150)
hold({ "down" }, 4)
idle(20)
cp("shop-question-sell", "What can I do for you?, pointer on Sell items")
hold({ "b" }, 2)
idle(150)
cp("shop-sell-ring", "sell ring open")
hold({ "right" }, 2)
idle(60)
cp("shop-sell-ring-turned", "after one turn to the right: Nectar, 10")
hold({ "b" }, 2)
idle(50)
hold({ "b" }, 2)
wait("shop-sold", function() return rd16(0x0AC6) == 15 end, 200)
idle(60)
cp("shop-sold", "the Nectar for 10, 15 talons, only the Petal left in the ring")
hold({ "y" }, 2)
free("shop-bye-2")
idle(20)
cp("shop-sell-closed", "Y closes the ring and ends the talk")
-- with Flash in the ring the shopkeeper wanders another way: the boy ends right of the table, not left of it
route("shop-leave", "y", FLASH and { { 458, 540 }, { 400, 552 } } or { { 362, 524 }, { 400, 552 } })
door("shop-out", "down", 37)
cp("shop-left", "map 37, in front of the shop, 15 talons and one Petal")
-- south into the jungle: a hit for the boy
route("to-jungle", "x", { { 334, 508 }, { 334, 466 }, { 434, 466 }, { 434, 500 }, { 598, 500 }, { 598, 546 }, { 642, 546 },
  { 642, 578 }, { 680, 578 }, { 680, 590 }, { 712, 590 }, { 712, 880 } })
door("jungle-in", "down", 56)
cp("jungle", "map 56 from the north")
route("jungle-way", "y", { { 786, 198 }, { 860, 198 }, { 860, 268 } })
wait("jungle-hit", function() return rd16(0x4EB3) < 30 end, 900, { "left" })   -- into the plant until it bites
idle(100)
cp("jungle-hit", "the plant has bitten the boy, 21 of 30 HP, the dog has killed it")
-- the item ring: one Petal for the boy
route("jungle-back", "x", { { 860, 268 }, { 860, 198 }, { 786, 198 }, { 786, 150 } })
idle(30)
hold({ "y" }, 2)
idle(60)
cp("item-ring-weapon", "Y: the ring opens on the weapons, Bone Crusher")
hold({ "down" }, 2)
idle(60)
cp("item-ring", "Down: ring open on items, Petals x1")
hold({ "b" }, 2)
idle(80)
cp("item-target", "B: whom to give it to, pointer on the boy")
hold({ "b" }, 2)
idle(120)
cp("item-effect", "the Petal at work: the boy blue, a ring around him")
wait("item-healed", function() return rd16(0x4EB3) == 30 end, 300)
idle(60)
cp("item-used", "30 of 30 HP, the healing number under the boy")

-- ==== Slice part 5: east of the village: map 91 with enemies that come back (script command $C2), on to map 89 ====
wait("village-again", function() return map() == 37 end, 900, { "up" })
free("village-again free")
route("to-east", "y", { { 712, 806 }, { 976, 806 } })
wait("east-gate", function() return map() == 91 end, 600, { "right" })
free("east-gate free")
cp("east", "map 91 from the west")
-- Melee against the monster slot slotOf() names: line up on one axis within `reach` pixels, face it, swing (B) every
-- `every` frames.
local function melee(slotOf, reach, every)
  local last = -1000
  return function()
    local n = slotOf()
    local dx, dy = ex(n) - rd16(0x4EA3), ey(n) - rd16(0x4EA5)
    local adx, ady = math.abs(dx), math.abs(dy)
    local face
    if ady <= 8 and adx <= reach then face = dx > 0 and "right" or "left"
    elseif adx <= 8 and ady <= reach then face = dy > 0 and "down" or "up" end
    if face then
      if frame - last >= every then last = frame end
      return frame - last < 3 and { face, "b" } or {}
    end
    if ady <= 8 then return { dx > 0 and "right" or "left" } end
    if adx <= 8 then return { dy > 0 and "down" or "up" } end
    if adx < ady then return { dx > 0 and "right" or "left" } end
    return { dy > 0 and "down" or "up" }
  end
end
-- Spawners of script command $C2: 60 entries of $10 bytes from $5DC3 ($8FDD65). +$08 waiting time, +$0C figures
-- still to make. A figure made by one keeps the entry's address at +$8C ($8FDE37); out of sight it goes back to it
-- (+$0C up by one, $8FDEEB) and is made again at once, a defeated one is gone for this visit.
local function entry(i) return 0x5DC3 + i * 0x10 end
local function spawned(e)                         -- slot of the living figure of spawner entry e, or nil
  for n = 0, 29 do
    if rd16(0x3DE5 + n * 0x8E + 0x8C) == e and ehp(n) > 0 then return n end
  end
  return nil
end
-- the flower in slot 0 stands in the way into the clearing; the map script places it, no spawner
local target = 0
walkTo("flower-1", 120, 440, "x", 300)
walkTo("flower-2", 120, 480, "y", 300)
wait("flower-kill", function() return ehp(0) == 0 end, 2000, melee(function() return 0 end, 28, 60))
route("to-spawner", "x", { { 152, 488 }, { 152, 568 }, { 232, 568 } })
STEPS[#STEPS + 1] = { k = "do", fn = function() target = spawned(entry(6)) end }
wait("spawner-kill", function() return ehp(target) == 0 end, 3000, melee(function() return target end, 28, 60))
idle(60)
cp("east-kill", "the figure of spawner 6 defeated")

-- away until the figure of spawner 1 is out of sight and back with it, then back until it is made again
route("away", "y", { { 152, 568 }, { 152, 488 }, { 216, 488 }, { 216, 440 }, { 408, 440 }, { 408, 456 }, { 600, 456 } })
if not FLASH then                                 -- with Flash other random numbers, and one recording of this is enough
wait("east-gone", function() return rd16(entry(1) + 0x0C) == 1 end, 600, { "right" })
idle(30)
route("back", "x", { { 392, 456 } })
wait("east-again", function() return spawned(entry(1)) ~= nil end, 600, { "left" })
idle(30)
cp("east-back", "the figure of spawner 1 made again, just outside the left edge of the picture")
end
route("to-89", "x", { { FLASH and 600 or 408, 456 }, { 696, 456 }, { 696, 248 }, { 848, 248 } })
wait("east-exit", function() return map() == 89 end, 600, { "right" })
free("east-exit free")
cp("east-89", "map 89 from the west")

-- ==== Slice part 6 (SOE_FLASH=1): the bug mazes: a tar skull defeated on map 103, Flash cast once, on to the boss door ====
if FLASH then
-- slot of the living figure with character record `rec` whose place is nearest to (x, y), at most 40 pixels away
local function figureNear(rec, x, y)
  local best, slot = 41, nil
  for n = 0, 29 do
    if rd16(0x3DE5 + n * 0x8E + 0x60) == rec and ehp(n) > 0 and ehp(n) < 1000 then
      local d = math.max(math.abs(ex(n) - x), math.abs(ey(n) - y))
      if d < best then best, slot = d, n end
    end
  end
  return slot
end
-- A tar skull never leaves its tar, only its head comes over: wait for it at (x, y), swing every `every` frames.
local function holdPlace(x, y, face, every)
  local last = -1000
  return function()
    local dx, dy = x - rd16(0x4EA3), y - rd16(0x4EA5)
    if math.abs(dx) > 3 then return { dx > 0 and "right" or "left" } end
    if math.abs(dy) > 3 then return { dy > 0 and "down" or "up" } end
    if frame - last >= every then last = frame end
    return frame - last < 3 and { face, "b" } or {}
  end
end
local TAR_SKULL = 0xD4D2                          -- character record of enemy type $0A
local skull = 0
-- A poke: 30 HP do not last against the enemies here (11 to 15 per hit, a tar skull has 50 HP and the boy still the first
-- bone). Boy and dog get 250 HP and the same maximum, the boy attack 40 instead of 17. A map change and a new level work
-- the values out again from the level, so this comes again after them.
local function strong()
  STEPS[#STEPS + 1] = { k = "do", fn = function()
    for _, a in ipairs({ 0x0A35, 0x4EB3, 0x0A7F, 0x4F61 }) do emu.write(a, 250, WR); emu.write(a + 1, 0, WR) end
    emu.write(0x0A3F, 40, WR)
  end }
end
strong()
-- Quicksand: the strip around a hole opens it ($949CD8 and its like), the current then pulls for 180 passes and the hole
-- closes again. So: onto the strip, wait, then straight across; the sand itself takes the boy after 25 passes on it.
local function sand(name, x, y0, y1)
  walkTo(name .. "-strip", x, y0, "x", 600)
  idle(280)
  walkTo(name .. "-over", x, y1, "y", 300)
end
route("to-103", "y", { { 56, 344 }, { 232, 344 } })
walkTo("to-103-gap", 280, 320, "x", 600)          -- the current at (240, 336) pushes up past the sand
route("to-103-east", "x", { { 424, 320 }, { 424, 376 } })
route("to-103-down", "x", { { 456, 376 }, { 456, 416 }, { 496, 416 }, { 496, 572 }, { 416, 572 }, { 416, 616 }, { 336, 616 },
  { 336, 716 } })
sand("sand-1", 352, 744, 790)
walkTo("sand-between", 376, 794, "y", 300)
sand("sand-2", 376, 808, 872)
route("to-103-ledge", "x", { { 350, 900 } })
sand("sand-3", 338, 920, 968)
route("to-103-south", "y", { { 338, 984 } })
sand("sand-4", 408, 984, 1032)
sand("sand-5", 408, 1048, 1096)
route("to-103-end", "y", { { 408, 1136 }, { 328, 1136 }, { 328, 1224 }, { 400, 1224 } })
wait("exit-103", function() return map() == 103 end, 600, { "down" })
free("exit-103 free")
strong()
idle(2)
cp("tar-pits", "map 103 from the north west")
route("to-skull", "y", { { 120, 340 }, { 150, 400 }, { 150, 424 } })
STEPS[#STEPS + 1] = { k = "do", fn = function() skull = figureNear(TAR_SKULL, 104, 424) end }
wait("skull-kill", function() return ehp(skull) == 0 end, 3000, holdPlace(150, 424, "left", 60))
idle(60)
cp("skull-defeated", "the tar skull at (104, 424) is dead, the boy has a new level")
strong()
-- On the way: swing at an enemy that is in reach whenever the weapon is loaded again. What a maggot leaves behind lies in
-- the way (0 HP, +$68 bit 6) until B in front of it picks it up.
local function defend()
  local last = -1000
  return function()
    if frame - last < 3 then return { "b" } end
    if frame - last < 20 then return {} end
    if frame - last < 60 then return nil end
    for n = 0, 29 do
      local dx, dy = ex(n) - rd16(0x4EA3), ey(n) - rd16(0x4EA5)
      local st = 0x3DE5 + n * 0x8E
      local left = ehp(n) == 0 and rd16(st + 0x10) & 0x100 ~= 0 and rd16(st + 0x68) & 0x40 ~= 0
      if (ehp(n) > 0 and ehp(n) < 1000) or left then
        local face
        if math.abs(dy) <= 12 and math.abs(dx) <= 30 then face = dx > 0 and "right" or "left"
        elseif math.abs(dx) <= 12 and math.abs(dy) <= 30 then face = dy > 0 and "down" or "up" end
        if face then last = frame; return { face, "b" } end
      end
    end
    return nil
  end
end
onTheWay = defend()
-- Search the spot in front of the boy for ingredient n ($22FF + n: 0 wax, 4 oil). Flash takes one wax and two oil.
local function sniff(name, face, n)
  hold({ face }, 6)
  press("find " .. name, { "b" }, function() return rd(0x22FF + n) >= (name == "oil-2" and 2 or 1) end, 300, 2, 40)
  idle(60)
  free("find " .. name .. " free")
end
route("to-wax", "y", { { 152, 344 }, { 176, 344 } })
sniff("wax", "right", 0)
cp("wax")
route("to-oil", "y", { { 176, 344 }, { 152, 352 }, { 152, 464 }, { 120, 464 }, { 120, 544 }, { 88, 544 }, { 88, 592 } })
sniff("oil", "down", 4)
cp("oil")
route("to-oil-2", "x", { { 88, 544 }, { 120, 544 }, { 120, 464 }, { 152, 464 }, { 200, 464 }, { 200, 544 }, { 176, 544 },
  { 176, 656 }, { 152, 656 }, { 152, 740 }, { 248, 740 }, { 248, 824 }, { 264, 824 }, { 264, 856 }, { 328, 856 } })
sniff("oil-2", "up", 4)
cp("oil-2")
-- Flash at the tar skull at (360, 680) from a place it does not reach
route("to-cast", "x", { { 264, 856 }, { 264, 824 }, { 248, 824 }, { 248, 740 }, { 264, 728 } })
idle(60)
cp("flash-before", "one wax, two oil; a tar skull in view, out of its reach")
hold({ "y" }, 2)
idle(60)
hold({ "down" }, 2)
idle(60)
cp("flash-ring", "Down: the alchemy ring, Flash x 1")
hold({ "b" }, 2)
idle(80)
press("target", { "right" }, function() return title() == "Tar Skull" end, 600, 2, 30)
idle(30)
cp("flash-target", "B: whom to hit, Right until the pointer is on the tar skull at (360, 680)")
hold({ "b" }, 2)
idle(91)
cp("flash-bright", "the brightest picture of the cast: the white ball at the head of the tar skull")
idle(309)
cp("flash-over", "the effect is gone, wax and oil are used up")
-- on to the hive (map 22) and up to the door of the boss (map 23)
strong()
route("to-hive", "x", { { 392, 728 }, { 392, 696 }, { 440, 696 }, { 440, 664 }, { 488, 664 }, { 488, 584 }, { 536, 584 },
  { 536, 320 }, { 680, 320 }, { 680, 344 }, { 808, 344 }, { 808, 480 }, { 776, 480 }, { 776, 696 }, { 744, 696 },
  { 744, 792 }, { 712, 792 }, { 712, 992 }, { 744, 992 }, { 744, 1040 }, { 808, 1040 }, { 808, 1080 }, { 976, 1080 },
  { 976, 970 } })
wait("exit-22", function() return map() == 22 end, 600, { "up" })
free("exit-22 free")
strong()
idle(2)
cp("hive", "map 22 from the south")
-- The bridges of the hive break when the boy comes near them ($94C19C to $94C416, one zone each). This way touches one
-- zone only, (576, 224) to (640, 240): its bridge breaks behind him.
route("to-23", "y", { { 400, 1232 }, { 440, 1232 }, { 440, 1136 }, { 590, 1136 }, { 590, 862 }, { 456, 862 }, { 456, 976 },
  { 392, 976 }, { 392, 760 }, { 232, 760 }, { 232, 624 }, { 120, 624 }, { 120, 472 }, { 608, 472 }, { 608, 250 } })
wait("bridge", function() return rd16(0x4EA5) <= 218 end, 600, { "up" })
idle(120)
free("bridge free")
route("to-23-north", "y", { { 608, 180 }, { 440, 180 }, { 416, 124 } })
wait("exit-23", function() return map() == 23 end, 600, { "up" })
free("exit-23 free")
strong()
idle(2)
cp("hive-2", "map 23 from the south")
-- The way up from the lower end of map 23 to the boss goes round the hive three times, over the bone bridges outside (map
-- 103): out at the left of the upper floor, in again on the middle one, across to the right, out, and in on the lowest.
local function gate(name, btn, to)
  wait(name, function() return map() == to end, 600, { btn })
  free(name .. " free")
  strong()
  idle(2)
end
route("upper-floor", "y", { { 224, 250 }, { 40, 250 } })
gate("out-left", "left", 103)
-- stairs at the ends of the bridges move him up or down by themselves: first along x, then the rest
walkTo("left-rock-1", 640, 424, "x", 600)
walkTo("left-rock-2", 616, 440, "x", 600)
walkTo("left-rock-3", 616, 520, "y", 600)
walkTo("left-rock-4", 700, 496, "x", 600)
walkTo("left-rock-5", 880, 496, "x", 600)
gate("in-left", "right", 23)
route("middle-floor", "x", { { 424, 400 } })
gate("out-right", "right", 103)
walkTo("right-rock-1", 1290, 520, "x", 600)
walkTo("right-rock-2", 1320, 520, "x", 600)
walkTo("right-rock-3", 1320, 600, "y", 600)
walkTo("right-rock-4", 1230, 592, "x", 600)
walkTo("right-rock-5", 1096, 592, "x", 600)
gate("in-right", "left", 23)
route("lowest-floor", "x", { { 108, 544 }, { 108, 152 }, { 240, 152 }, { 232, 100 } })
idle(60)
cp("boss-door", "map 23, in front of the way out to map 24")

-- ==== Slice part 7 (SOE_FLASH=1): Thraxx on map 24, the scene after it, and the other boss of the same map ====
-- Thraxx is three figures: the arms in slots 0 and 1, the body with the heart in slot 2. B in front of the ribs counts
-- ($94D0D3), the third time they open for 120 passes and the heart can be hit; after the fourth time they stay open.
-- Script variables: $2834 bit 2 the stamp was the last attack, +$1F openings, +$29 larvae, +$2D hits on the ribs.
local function flag(n) return rd(0x2258 + (n >> 3)) & (1 << (n & 7)) ~= 0 end
local function var(n) return rd16(0x2834 + n) end
local function lit() return bright() == 15 and not blank() end
local function control() return lit() and rd16(0x2F28) == 0 end
-- Every poke of this part goes to pokes.csv, death_probe.py of re-evermore repeats them from there.
local pokes = nil
local function poke(a, v)
  if not pokes then pokes = io.open(OUT .. "pokes.csv", "w"); pokes:write("frame,address,value\n") end
  pokes:write(string.format("%d,%04X,%04X\n", frame, a, v))
  pokes:flush()
  emu.write16(a, v, WR)
end
-- Boy and dog stay alive: HP and maximum HP 999, again when one of them has less than 300 left (a new level works both
-- out anew). Attack, defence and the HP of the enemies are left alone.
local HEALTH = { 0x0A35, 0x4EB3, 0x0A7F, 0x4F61 }
local function healthy() for _, a in ipairs(HEALTH) do poke(a, 999) end end
local function careful() if rd16(0x4EB3) < 300 or rd16(0x4F61) < 300 then healthy() end end
-- Buttons of the fight: hold the place (tx, ty), swing with a full weapon at larvae in reach and what they leave behind,
-- and at the ribs or the heart from the place in front of them.
local function brawl(tx, ty)
  local last, lx, ly, still, side, left = -1000, 0, 0, 0, nil, 0
  return function()
    careful()
    local x, y, since = rd16(0x4EA3), rd16(0x4EA5), frame - last
    if since < 3 then return { "b" } end
    if since < 20 then return {} end
    if since >= 60 then
      for n = 3, 29 do
        local st = 0x3DE5 + n * 0x8E
        local hp, dx, dy = ehp(n), ex(n) - x, ey(n) - y
        if rd16(st + 0x10) & 0x300 ~= 0 and (hp > 0 or rd16(st + 0x68) & 0x40 ~= 0) and hp < 1000 then
          local face
          if math.abs(dy) <= 12 and math.abs(dx) <= 28 then face = dx > 0 and "right" or "left"
          elseif math.abs(dx) <= 12 and math.abs(dy) <= 28 then face = dy > 0 and "down" or "up" end
          if face then last = frame; return { face, "b" } end
        end
      end
      if ty < 200 and y <= 214 and math.abs(x - tx) <= 8 then last = frame; return { "up", "b" } end
    end
    if left > 0 then left = left - 1; return { side } end
    still = (x == lx and y == ly) and still + 1 or 0
    lx, ly = x, y
    local d
    if x < tx - 3 then d = "right" elseif x > tx + 3 then d = "left"
    elseif y > ty + 2 then d = "up" elseif y < ty - 2 then d = "down" end
    if not d then return {} end
    if still > 12 and y > 220 then                -- a larva or the dog in the way
      still, left = 0, 14
      side = (frame // 7) % 2 == 0 and "left" or "right"
      return { side }
    end
    return { d }
  end
end
wait("to-thraxx", function() return map() == 24 end, 600, { "up" })
wait("to-thraxx lit", stable(lit, 30), 900)
cp("thraxx-entry", "map 24 from the south")
STEPS[#STEPS + 1] = { k = "do", fn = healthy }
walkTo("thraxx-start", 192, 300, "x", 900)
wait("thraxx-begins", function() return flag(0x43) end, 1500)
cp("thraxx-fight", "the scene at the start is over, the player has control")
local fight = brawl(192, 150)
local function strikes(n) return stable(function() return rd16(0x3DE5 + n * 0x8E + 0x78) == 7 end, 8) end   -- attack
wait("thraxx-breeds", stable(function() return var(0x29) >= 4 end, 8), 1500, fight)
cp("thraxx-larvae", "Thraxx has made larvae, four at a time")
wait("thraxx-left", strikes(0), 1500, fight)
cp("thraxx-left-arm", "the arm on the left strikes")
wait("thraxx-right", strikes(1), 1500, fight)
cp("thraxx-right-arm", "the arm on the right strikes")
wait("thraxx-ribs", function() return ehp(2) <= 588 end, 1500, fight)            -- 3, 4 and 5 off its 600 HP
idle(4)
cp("thraxx-open", "third hit on the ribs, the heart is bare")
wait("thraxx-thrown", function() return var(0x09) >= 3 and var(0x09) < 6 end, 1500, fight)
cp("thraxx-throw", "after a hit on the heart Thraxx throws the boy back")
wait("thraxx-stamps", stable(function() return rd(0x2834) & 4 ~= 0 end, 12), 3000, fight)
cp("thraxx-stamp", "Thraxx stamps, 5 HP for boy and dog")
wait("thraxx-rains", stable(function() return rd(0x2834) & 4 == 0 end, 45), 3000, fight)
cp("thraxx-rain", "spell $00, Acid Rain")
wait("thraxx-kill", function() return ehp(2) == 0 end, 12000, fight)
cp("thraxx-dead", "the last hit on the heart, the body has 0 HP")
wait("thraxx-bursts", function() return var(0x47) ~= 0 end, 2000)
idle(30)
cp("thraxx-burst", "the explosions before Thraxx is gone")
wait("thraxx-claw", function() return song() == 61 end, 2000)
idle(120)
cp("thraxx-claw", "Received a Spider's Claw")
wait("thraxx-control", stable(control, 30), 3000)
cp("thraxx-over", "the scene after the fight is over, the player has control")
walkTo("cocoon", 184, 166, "x", 600, 4)
hold({ "up" }, 3)
hold({ "b" }, 2)
wait("cocoon-opens", function() return rd16(0x2F28) ~= 0 end, 60)
press("strong-heart", { "b" }, stable(control, 60), 8000, 2, 60)
cp("strong-heart", "Strong Heart is freed and gone, his gift is taken")
-- The other boss (character records of the figures $84 to $86) stands here late in the game, when flag $423 is set. One
-- poke of that flag on map 23 brings it now.
walkTo("leave-24", 184, 400, "x", 900)
wait("leave-24 door", function() return map() == 23 end, 900, { "down" })
wait("leave-24 lit", stable(lit, 60), 900)
STEPS[#STEPS + 1] = { k = "do", fn = function() poke(0x22DC, rd16(0x22DC) | 8) end }
wait("to-second", function() return map() == 24 end, 900, { "up" })
wait("to-second lit", stable(lit, 30), 900)
cp("second-entry", "map 24 again with flag $423")
STEPS[#STEPS + 1] = { k = "do", fn = healthy }
walkTo("second-start", 192, 300, "x", 900)
wait("second-begins", function() return flag(0x487) end, 1500)
cp("second-fight", "the player has control")
local stand = brawl(184, 330)
-- its attacks go round: bit 2 of $2834 spell $28, bit 3 spell $02, bit 4 a lightning ($94CF8E)
wait("second-28", stable(function() return rd(0x2834) & 8 ~= 0 end, 60), 4000, stand)
cp("second-spell-28", "spell $28")
wait("second-02", stable(function() return rd(0x2834) & 16 ~= 0 end, 60), 4000, stand)
cp("second-spell-02", "spell $02")
wait("second-lightning", stable(function() return rd(0x2834) & 28 == 4 end, 20), 4000, stand)
cp("second-lightning", "the lightning drawn by script command $B5")
wait("second-end", stable(function() return true end, 500), 1000, stand)
cp("second-over", "the lightning is over")
end

-- exploration (temporary steps for trying out a route go here)

-- ==== steps end ====

local n = 0
for _, s in ipairs(STEPS) do if s.k == "cp" then n = n + 1; CPNUM[s] = n end end
emu.log(string.format("slice_oracle: %d steps, %d checkpoints, NMI $%04X, RESET $%04X", #STEPS, n, NMI_VEC, RESET_VEC))
