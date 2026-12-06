-- Second power-on probe (no input): per-frame WRAM variables of the title scene and the
-- subroutine entries (JSL/JSR targets) that run in chosen frame windows, split NMI/main.
-- Also dumps WRAM at a few frames. Output into SOE_OUT.
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local FRAMES = tonumber(os.getenv("SOE_FRAMES") or "2400")
local WR = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory
local OAM = emu.memType.snesSpriteRam

local WINDOWS = { {300, 330}, {395, 420}, {600, 630}, {1300, 1330}, {1660, 1690}, {1900, 1930}, {2200, 2230} }
local WDUMP = { [600] = true, [1400] = true, [1700] = true, [2200] = true }

local frame = 0
local rows = {}
local calls = {}
local prev = -1
local inNmi = false
local scriptHits = 0

local function rd(a) return emu.read(a, WR) end
local function rd16(a) return rd(a) + rd(a + 1) * 256 end
local function win(f)
  for i, w in ipairs(WINDOWS) do if f >= w[1] and f <= w[2] then return i end end
  return nil
end

local function onExec(addr)
  local w = win(frame)
  if w and prev >= 0 then
    local op = emu.read(prev, CPU)
    if op == 0x22 or op == 0x20 or op == 0xFC then
      local k = string.format("%d %s %06X", w, inNmi and "nmi" or "main", addr)
      calls[k] = (calls[k] or 0) + 1
    end
  end
  prev = addr
end

local function dumpMem(mt, start, len, path)
  local h, b = io.open(path, "wb"), {}
  for i = 0, len - 1 do
    b[#b + 1] = string.char(emu.read(start + i, mt))
    if #b >= 8192 then h:write(table.concat(b)); b = {} end
  end
  if #b > 0 then h:write(table.concat(b)) end
  h:close()
end

local function onStart()
  inNmi = false
  local st = emu.getState()
  local fc = st["ppu.frameCount"] or (st.ppu and st.ppu.frameCount) or -1
  local n = 0
  for i = 0, 127 do
    local y = emu.read(i * 4 + 1, OAM)
    if y < 0xE0 then n = n + 1 end
  end
  rows[#rows + 1] = string.format(
    "%d fc=%s map=%d cam=%d,%d ini=%02X bg1=%d,%d bg2=%d,%d bg3=%d,%d cb=%02X:%04X d9=%04X f3c=%04X oam=%d scr=%d",
    frame, tostring(fc), rd(0x0ADB), rd16(0x59), rd16(0x5B), rd(0x0106), rd16(0x010E), rd16(0x0110), rd16(0x0112),
    rd16(0x0114), rd16(0x0116), rd16(0x0118), rd(0x0127), rd16(0x0125), rd16(0xD9), rd16(0x0F3C), n, scriptHits)
  scriptHits = 0
  if WDUMP[frame] then dumpMem(WR, 0, 0x20000, OUT .. string.format("wram_%d.bin", frame)) end
  frame = frame + 1
  if frame > FRAMES then
    local h = io.open(OUT .. "rows.txt", "w"); h:write(table.concat(rows, "\n") .. "\n"); h:close()
    local ks = {}
    for k, v in pairs(calls) do ks[#ks + 1] = k .. " " .. v end
    table.sort(ks)
    h = io.open(OUT .. "calls.txt", "w"); h:write(table.concat(ks, "\n") .. "\n"); h:close()
    emu.stop(0)
  end
end

emu.addMemoryCallback(onExec, emu.callbackType.exec, 0x000000, 0xFFFFFF)
emu.addMemoryCallback(function() inNmi = true end, emu.callbackType.exec, 0x80823A, 0x80823A)
emu.addMemoryCallback(function() inNmi = true end, emu.callbackType.exec, 0x00823A, 0x00823A)
emu.addMemoryCallback(function() scriptHits = scriptHits + 1 end, emu.callbackType.exec, 0x8CEE44, 0x8CEE44)
emu.addEventCallback(onStart, emu.eventType.startFrame)
