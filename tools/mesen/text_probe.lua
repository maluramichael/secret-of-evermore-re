-- Text probe (Europe ROM): power on with empty SRAM, log every text the game builds and dump the PPU state
-- whenever a text box is complete.
--
--   MESEN=... TP_OUT=<dir>/ TP_N=<frames> TP_PRESS="2200:start:6,2400:a:4" TP_AUTO=1 \
--     uv run python -m soe.mesen tools/mesen/text_probe.lua 600
--
-- texts.txt   "id <frame> <text id>" for $8CD0B8/$8CD0F6, "exp <frame> <src> <dst> <hex>" for every run of the
--             decompressor $8CD147 (bytes it wrote, including the terminator), "box <frame> <what> <window>"
--             when the line renderer reaches code 0x85 ($8CA605, wait), 0x86 ($8CA66A, wait + new page),
--             0x87 ($8CA6B5, new page), a full box ($8CA72B) or the end of the text ($8CA75E)
--             "win <frame> ptr=<$22-$24> y=<window>" when a text starts in a window ($8CA198)
-- dNN_*       dump NN, taken TP_DELAY frames after a box event or at a frame listed in TP_DUMPAT: vram.bin (64 KiB), cgram.bin (512),
--             oam.bin (544), wram.bin (128 KiB), ppu.txt (emu.getState ppu.*), cpu.txt, shot.png
-- shots/      a screenshot every TP_SHOT frames
-- With TP_AUTO=1 the probe presses A a few frames after each dump, so the text goes on.
local OUT = os.getenv("TP_OUT") or "./"
local N = tonumber(os.getenv("TP_N") or "4000")
local SHOT = tonumber(os.getenv("TP_SHOT") or "60")
local DELAY = tonumber(os.getenv("TP_DELAY") or "4")
local MAXD = tonumber(os.getenv("TP_MAXDUMPS") or "16")
local AUTO = os.getenv("TP_AUTO") == "1"
local WR = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory

local log = io.open(OUT .. "texts.txt", "w")
local frame = 0

-- Empty SRAM at reset: the run always takes the "no save file" path.
local RV = emu.read(0xFFFC, CPU) | (emu.read(0xFFFD, CPU) << 8)
local srDone = false
emu.addMemoryCallback(function()
  if srDone then return end
  srDone = true
  local sr = emu.memType.snesSaveRam
  for i = 0, emu.getMemorySize(sr) - 1 do emu.write(i, 0, sr) end
end, emu.callbackType.exec, RV, RV)

-- Fixed dump frames: TP_DUMPAT="2400,2600"
local dumpat = {}
for f in string.gmatch(os.getenv("TP_DUMPAT") or "", "(%d+)") do dumpat[tonumber(f)] = true end

-- Scheduled presses: "frame:button:count,..."
local press = {}
for f, b, n in string.gmatch(os.getenv("TP_PRESS") or "", "(%d+):(%a+):(%d+)") do
  for k = 0, tonumber(n) - 1 do press[tonumber(f) + k] = b end
end

local function st() return emu.getState() end
local function dp16(a) return emu.read(a, WR) | (emu.read(a + 1, WR) << 8) end

local function cpu_read(addr)
  local bank = addr >> 16
  if bank == 0x7E or bank == 0x7F then return emu.read((bank - 0x7E) * 0x10000 + (addr & 0xFFFF), WR) end
  return emu.read(addr, CPU)
end

for _, a in ipairs({0x8CD0B8, 0x8CD0F6}) do
  emu.addMemoryCallback(function()
    local s = st()
    log:write(string.format("id %d %d\n", frame, (s["cpu.a"] or 0) // 3))
  end, emu.callbackType.exec, a, a)
end

local exp_src, exp_dst = 0, 0
emu.addMemoryCallback(function()
  local s = st()
  exp_src = dp16(0x22) | (emu.read(0x24, WR) << 16)
  exp_dst = 0x7F0000 | ((s["cpu.y"] or 0) & 0xFFFF)   -- $8CD147 starts with DEY, then INY before each store
end, emu.callbackType.exec, 0x8CD147, 0x8CD147)
emu.addMemoryCallback(function()
  local s = st()
  local last = 0x7F0000 | ((s["cpu.y"] or 0) & 0xFFFF)
  local t = {}
  local a = exp_dst
  while a <= last and #t < 1024 do t[#t + 1] = string.format("%02x", cpu_read(a)); a = a + 1 end
  log:write(string.format("exp %d %06X %06X %s\n", frame, exp_src, exp_dst, table.concat(t)))
end, emu.callbackType.exec, 0x8CD20E, 0x8CD20E)

local function dumpmem(name, mt, n)
  local h = io.open(name, "wb")
  local i = 0
  while i < n do
    local c = {}
    local m = math.min(4096, n - i)
    for k = 0, m - 1 do c[k + 1] = string.char(emu.read(i + k, mt)) end
    h:write(table.concat(c))
    i = i + m
  end
  h:close()
end

local ndump = 0
local pending = {}   -- frame -> tag
local presses = {}   -- frame -> button (from TP_AUTO)

local function dump(tag)
  if ndump >= MAXD then return end
  ndump = ndump + 1
  local p = string.format("%sd%02d_", OUT, ndump)
  dumpmem(p .. "vram.bin", emu.memType.snesVideoRam, 0x10000)
  dumpmem(p .. "cgram.bin", emu.memType.snesCgRam, 0x200)
  dumpmem(p .. "oam.bin", emu.memType.snesSpriteRam, 0x220)
  dumpmem(p .. "wram.bin", WR, 0x20000)
  local s = st()
  local keys = {}
  for k, v in pairs(s) do
    if string.sub(k, 1, 4) == "ppu." or string.sub(k, 1, 4) == "cpu." then keys[#keys + 1] = k .. "=" .. tostring(v) end
  end
  table.sort(keys)
  local h = io.open(p .. "state.txt", "w"); h:write(table.concat(keys, "\n")); h:close()
  local ok, png = pcall(emu.takeScreenshot)
  if ok then local f = io.open(p .. "shot.png", "wb"); f:write(png); f:close() end
  log:write(string.format("dump %d %d %s\n", frame, ndump, tag))
end

-- Text start with a window ($8CA198): pointer $22-$24 and window $8E.
emu.addMemoryCallback(function()
  local s = st()
  log:write(string.format("win %d ptr=%06X y=%04X\n", frame, dp16(0x22) | (emu.read(0x24, WR) << 16), (s["cpu.y"] or 0) & 0xFFFF))
end, emu.callbackType.exec, 0x8CA198, 0x8CA198)

local BOX = {[0x8CA605] = "wait85", [0x8CA66A] = "page86", [0x8CA6B5] = "clear87", [0x8CA72B] = "full", [0x8CA75E] = "end"}
for a, tag in pairs(BOX) do
  emu.addMemoryCallback(function()
    log:write(string.format("box %d %s win=%04X\n", frame, tag, dp16(0x8E)))
    if tag == "end" then
      if not pending[frame + DELAY] then pending[frame + DELAY] = tag end
    else
      -- The renderer is about to wait or clear: everything drawn so far is in VRAM (earlier glyphs
      -- were queued at least one NMI ago, the last one too if a pause came before). Dump now:
      -- 0x86, 0x87 and a full box clear the window right after this.
      dump(tag)
      if AUTO then for k = 3, 6 do presses[frame + k] = "a" end end
    end
  end, emu.callbackType.exec, a, a)
end

emu.addEventCallback(function()
  local b = {}
  local name = press[frame + 1] or presses[frame + 1]
  if name then b[name] = true end
  emu.setInput(b, 0)
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
  frame = frame + 1
  if dumpat[frame] then dump("at") end
  if pending[frame] then
    dump(pending[frame])
    if AUTO then for k = 3, 6 do presses[frame + k] = "a" end end
    pending[frame] = nil
  end
  if SHOT > 0 and frame % SHOT == 0 then
    local ok, png = pcall(emu.takeScreenshot)
    if ok then local f = io.open(string.format("%sshots/f%05d.png", OUT, frame), "wb"); if f then f:write(png); f:close() end end
  end
  if frame >= N then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
