-- Save probe: let the game write a save slot with its own save routine ($8DAF89) and dump the SRAM.
--
-- Loads the Mesen savestate SOE_STATE (e.g. an oracle checkpoint inside the game), runs SOE_WAIT frames, then
-- redirects the next call of the frame wait $808FED to a small stub in WRAM ($7F:F000) that does what the save
-- menu does after "Save Game" is confirmed ($8DD120): $306001 = slot * 2, $2E/$30 = slot base from $C5:0000,
-- $22/$24 = location string, JSL $8DAF89. The stub then spins; at that point SRAM and WRAM are written to
-- SOE_OUT (sram.bin 8 KiB, wram.bin 128 KiB) and Mesen stops. SOE_SLOT 0-3, SOE_LABEL the location string
-- (ASCII, default "Probe").
--
-- With SOE_SRAM (a file) instead of SOE_STATE the probe only fills SRAM from that file at reset and runs to
-- SOE_LAST with the inputs of SOE_INPUT ("F:buttons,..."), dumping at the frames of SOE_DUMP (vram/cgram/oam/wram/
-- sram, state at the start of frame F, F = ppu.frameCount at startFrame). Used to check that a save written by
-- re-evermore loads in the game.
local OUT = os.getenv("SOE_OUT") or "./"
local STATE = os.getenv("SOE_STATE")
local SRAM_IN = os.getenv("SOE_SRAM")
local WAIT = tonumber(os.getenv("SOE_WAIT") or "5")
local SLOT = tonumber(os.getenv("SOE_SLOT") or "0")
local LABEL = os.getenv("SOE_LABEL") or "Probe"
local LAST = tonumber(os.getenv("SOE_LAST") or "3000")
local CPU = emu.memType.snesMemory
local WR = emu.memType.snesWorkRam
local SR = emu.memType.snesSaveRam
local log = io.open(OUT .. "save_probe.txt", "w")

local function dumpmem(name, mt, n)
  local h = io.open(OUT .. name, "wb")
  local t = {}
  for i = 0, n - 1 do t[#t + 1] = string.char(emu.read(i, mt)) end
  h:write(table.concat(t)); h:close()
end
local function readfile(p) local h = io.open(p, "rb"); local d = h:read("a"); h:close(); return d end

local cur = -1
emu.addEventCallback(function() cur = emu.getState()["ppu.frameCount"] or 0 end, emu.eventType.startFrame)

local RV = emu.read(0xFFFC, CPU) | (emu.read(0xFFFD, CPU) << 8)
local started, loadedAt = false, nil
emu.addMemoryCallback(function()
  if started then return end
  started = true
  if STATE then
    local ok = emu.loadSavestate(readfile(STATE))
    log:write("loadSavestate " .. tostring(ok) .. "\n")
  else
    local d = SRAM_IN and readfile(SRAM_IN) or ""
    for i = 0, emu.getMemorySize(SR) - 1 do emu.write(i, i < #d and d:byte(i + 1) or 0, SR) end
    log:write(string.format("sram filled from %s (%d bytes)\n", tostring(SRAM_IN), #d))
  end
end, emu.callbackType.exec, RV, RV)

local STUB = 0x7FF000
local function stub_bytes()
  local base = emu.read(0xC50000 + 2 * SLOT, CPU) | (emu.read(0xC50001 + 2 * SLOT, CPU) << 8)
  local b = {
    0xC2, 0x30,
    0xA9, base & 0xFF, base >> 8, 0x85, 0x2E,
    0xA9, 0x30, 0x00, 0x85, 0x30,
    0xA9, 0x00, 0xF1, 0x85, 0x22,
    0xA9, 0x7F, 0x00, 0x85, 0x24,
    0xE2, 0x20, 0xA9, SLOT * 2, 0x8F, 0x01, 0x60, 0x30, 0xC2, 0x20,
    0x22, 0x89, 0xAF, 0x8D,
    0x80, 0xFE }
  return b, STUB + #b - 2
end

local armed = false
if STATE then
  local spin
  emu.addEventCallback(function()
    if not started then return end
    if loadedAt == nil then loadedAt = cur end
    if not armed and cur >= loadedAt + WAIT then
      armed = true
      local b
      b, spin = stub_bytes()
      for i, v in ipairs(b) do emu.write(0x10000 + 0xF000 + i - 1, v, WR) end
      for i = 1, #LABEL do emu.write(0x10000 + 0xF100 + i - 1, LABEL:byte(i), WR) end
      emu.write(0x10000 + 0xF100 + #LABEL, 0, WR)
      -- JML $7FF000 at $808FED (file 0x008FED)
      local patch = {0x5C, 0x00, 0xF0, 0x7F}
      for i, v in ipairs(patch) do emu.write(0x008FED + i - 1, v, emu.memType.snesPrgRom) end
      log:write(string.format("armed at frame %d, spin at %06X\n", cur, spin))
      emu.addMemoryCallback(function()
        dumpmem("sram.bin", SR, emu.getMemorySize(SR))
        dumpmem("wram.bin", WR, 0x20000)
        log:write(string.format("saved, frame %d\n", cur))
        log:close()
        emu.stop(0)
      end, emu.callbackType.exec, spin, spin)
    end
    if cur > (loadedAt or 0) + 600 then log:write("timeout\n"); log:close(); emu.stop(2) end
  end, emu.eventType.endFrame)
else
  local inputs, dumpAt = {}, {}
  for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end
  for f in string.gmatch(os.getenv("SOE_DUMP") or "", "%d+") do dumpAt[tonumber(f)] = true end
  emu.addEventCallback(function()
    local btn = {}
    local b = inputs[cur]
    if b then for x in string.gmatch(b, "[^%+]+") do btn[x] = true end end
    emu.setInput(btn, 0)
  end, emu.eventType.inputPolled)
  emu.addEventCallback(function()
    if dumpAt[cur] then
      local p = string.format("f%05d_", cur)
      dumpmem(p .. "vram.bin", emu.memType.snesVideoRam, 0x10000)
      dumpmem(p .. "cgram.bin", emu.memType.snesCgRam, 0x200)
      dumpmem(p .. "oam.bin", emu.memType.snesSpriteRam, 0x220)
      dumpmem(p .. "wram.bin", WR, 0x20000)
      dumpmem(p .. "sram.bin", SR, emu.getMemorySize(SR))
      local ok, png = pcall(emu.takeScreenshot)
      if ok then local h = io.open(OUT .. p .. "shot.png", "wb"); h:write(png); h:close() end
    end
    if cur >= LAST then log:close(); emu.stop(0) end
  end, emu.eventType.startFrame)
end
