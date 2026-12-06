-- Title sprite probe for re-evermore (engine/scene/boot, tests/test_title.cpp): replays a cold boot (switches and SRAM
-- reset as in title_dump.lua / slice_oracle.lua) and logs, frame by frame from SOE_FROM, what the title scene does
-- outside the event-script VM: calls into the sprite engine (docs/oam.md), every RNG draw $80859B with its return
-- addresses, CGRAM writes, palette loads, and at every NMI the pass counter $0B19, $D9/$0F3C (sprite upload done or
-- skipped) and the CGRAM/BG queue indices. tools/title_passes.py turns the log into nmi.txt and passes.txt for the
-- dump folder (docs/title.md, "Lost ticks"). Mesen only through soe.mesen.run, in this folder:
--
--   uv run python -c "import os; from soe.mesen import run; p = run('tools/mesen/title_sprite_probe.lua', timeout=960,
--     env={'SOE_OUT': 'probe.txt', 'SOE_FROM': '1500', 'SOE_LAST': '2750', 'SOE_EXEC': '8EE417:loop'},
--     args=['--snes.ramPowerOnState=AllZeros', '--snes.port1.type=SnesController',
--           '--snes.disableFrameSkipping=true', '--timeout=900']); print(p.returncode)"
--
-- F = ppu.frameCount at startFrame (title_dump numbering); "f F" starts frame F, the events after it happen while F
-- is drawn (the NMI at its end included).
-- Env: SOE_OUT file, SOE_FROM, SOE_LAST, SOE_EXEC "ADDR:name,..." (logs A X Y and stack at exec),
--      SOE_EXECDP "ADDR:name,..." (logs A and DP words $02 $04 $12 $14 $3E $40 $46 $48),
--      SOE_INPUT "F:start" (held 2 frames like title_dump.lua), SOE_WRAM "F,F" (WRAM to SOE_OUT.F.wram)
local OUT = os.getenv("SOE_OUT") or "probe.txt"
local FROM = tonumber(os.getenv("SOE_FROM") or "1500")
local LAST = tonumber(os.getenv("SOE_LAST") or "2750")
local WR = emu.memType.snesWorkRam
local DBG = emu.memType.snesDebug
local SR = emu.memType.snesSaveRam
local OAMT = emu.memType.snesSpriteRam
local RESET_VEC = emu.read16(0xFFFC, DBG)
local out = io.open(OUT, "w")
local frame = -1
local on = false
local inputs = {}
for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end
local wramAt = {}
for f in string.gmatch(os.getenv("SOE_WRAM") or "", "%d+") do wramAt[tonumber(f)] = true end

local function rd(a) return emu.read(a, WR) end
local function rd16(a) return emu.read(a, WR) | (emu.read(a + 1, WR) << 8) end
local function rd24(a) return rd16(a) | (rd(a + 2) << 16) end
local stopped = false
local function finish(code) if stopped then return end stopped = true out:close() emu.stop(code) end
local function guard(fn)
  return function(...)
    local ok, err = pcall(fn, ...)
    if not ok then out:write("E ", tostring(err), "\n"); finish(4) end
  end
end
local resetDone = false
emu.addMemoryCallback(guard(function()
  if resetDone then return end
  resetDone = true
  for i = 0, emu.getMemorySize(SR) - 1 do emu.write(i, 0, SR) end
end), emu.callbackType.exec, RESET_VEC, RESET_VEC)

local held = {}
emu.addEventCallback(function() emu.setInput(held, 0) end, emu.eventType.inputPolled)

local function exec(addr, fn) emu.addMemoryCallback(guard(function() if on then fn() end end), emu.callbackType.exec, addr, addr) end
local function stackBytes(n)
  local sp = emu.getState()["cpu.sp"]
  local t = {}
  for i = 1, n do t[#t + 1] = string.format("%02X", emu.read(sp + i, DBG)) end
  return table.concat(t)
end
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
exec(0x90A288, function() out:write(string.format("B %d\n", rd16(0x02))) end)
exec(0x808FED, function() out:write("Z\n") end)
exec(0x80825C, function() out:write(string.format("N %d %d %d t=%04X b=%04X q=%04X/%04X bg=%04X/%04X cq=%04X/%04X\n",
  rd16(0x0F3C) & 0xFF, rd(0xD9), rd(0x0F3E), rd16(0x0B19), rd16(0x1170), rd16(0x1172), rd16(0x1174), rd16(0x013B),
  rd16(0x013D), rd16(0x1290), rd16(0x1292))) end)
exec(0x90CF5D, function()
  local st = emu.getState()
  out:write(string.format("P %04X %d %d\n", st["cpu.a"] & 0xFFFF, st["cpu.x"] & 0xFFFF, rd(0x0106) >> 7))
end)
exec(0x80859B, function()
  out:write(string.format("r %s %s\n", stackBytes(9), string.format("%04X%04X%04X%04X", rd16(0x133), rd16(0x135), rd16(0x137), rd16(0x139))))
end)
for a, name in string.gmatch(os.getenv("SOE_EXEC") or "", "(%x+):(%w+)") do
  local addr = tonumber(a, 16)
  exec(addr, function()
    local st = emu.getState()
    out:write(string.format("X %s A=%04X X=%04X Y=%04X S=%s\n", name, st["cpu.a"] & 0xFFFF, st["cpu.x"] & 0xFFFF,
      st["cpu.y"] & 0xFFFF, stackBytes(6)))
  end)
end

for a, name in string.gmatch(os.getenv("SOE_EXECDP") or "", "(%x+):(%w+)") do
  local addr = tonumber(a, 16)
  exec(addr, function()
    local st = emu.getState()
    out:write(string.format("D %s A=%04X 02=%04X 04=%04X 12=%04X 14=%04X 3E=%04X 40=%04X 46=%04X 48=%04X\n", name,
      st["cpu.a"] & 0xFFFF, rd16(0x02), rd16(0x04), rd16(0x12), rd16(0x14), rd16(0x3E), rd16(0x40), rd16(0x46), rd16(0x48)))
  end)
end

-- CGRAM writes (all), VRAM writes outside NMI sprite upload
local cgadd, cgLow = 0, nil
local grun = nil
local function flushG()
  if grun then out:write(string.format("G %d %s\n", grun.index, table.concat(grun.colours))); grun = nil end
end
local function onPpu(addr, v)
  if not on then return end
  local r = addr & 0xFF
  if r == 0x21 then cgadd = v; cgLow = nil
  elseif r == 0x22 then
    if cgLow == nil then cgLow = v; return end
    if not (grun and grun.index + #grun.colours == cgadd) then flushG(); grun = { index = cgadd, colours = {} } end
    grun.colours[#grun.colours + 1] = string.format("%02X%02X", cgLow, v)
    cgadd = (cgadd + 1) & 0xFF
    cgLow = nil
  end
end
for b = 0, 0xFF do
  if b <= 0x3F or (b >= 0x80 and b <= 0xBF) then
    emu.addMemoryCallback(guard(onPpu), emu.callbackType.write, (b << 16) | 0x2121, (b << 16) | 0x2122)
  end
end

local function readMem(mt, len)
  local b = {}
  for i = 0, len - 1 do b[#b + 1] = string.char(emu.read(i, mt)) end
  return table.concat(b)
end

emu.addEventCallback(guard(function()
  if stopped then return end
  flushG()
  local st = emu.getState()
  frame = st["ppu.frameCount"]
  on = frame >= FROM
  local b = inputs[frame] or inputs[frame - 1]
  held = {}
  if b then for k in string.gmatch(b, "%a+") do held[k] = true end end
  if wramAt[frame] then
    local h = io.open(OUT .. "." .. frame .. ".wram", "wb"); h:write(readMem(WR, 0x20000)); h:close()
  end
  if on then out:write(string.format("f %d\n", frame)) end
  if frame >= LAST then finish(0) end
end), emu.eventType.startFrame)
