-- Name entry probe: replays the inputs of SOE_INPUT ("F:buttons,..." one frame each, buttons joined with '+')
-- from power-on (RAM zeros, empty SRAM, controller switch from tools/text_probe.py) and logs, for frames
-- SOE_FROM..SOE_LAST:
--   spr <F> <pc> x=<$02> y=<$04> attr=<$06> ms=<$26-$28>   every sprite_compose call ($809032 / $80903F)
--   vdma <F> src=<$26-$28> dst=<$2E> n=<X>                   every VRAM DMA request ($808650)
--   cdma <F> src=<$26-$28> dst=<$2E> n=<X>                   every CGRAM DMA request ($8085FA)
--   ent <F> <pc> X=<x> Y=<y> A=<a>                           entity creation calls ($9080CE, $9080D2, $90CFDB)
-- Frame F = ppu.frameCount at startFrame (as in title_dump.lua). Output: <SOE_OUT>name_probe.txt
local OUT = os.getenv("SOE_OUT") or "./"
local FROM = tonumber(os.getenv("SOE_FROM") or "2150")
local LAST = tonumber(os.getenv("SOE_LAST") or "2660")
local WR = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory
local log = io.open(OUT .. "name_probe.txt", "w")

local inputs = {}
for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end

-- Frame number as in title_dump.lua: ppu.frameCount taken at startFrame (the input poll in the vertical blank
-- already sees the next count).
local cur = -1
emu.addEventCallback(function() cur = emu.getState()["ppu.frameCount"] or 0 end, emu.eventType.startFrame)
local function frame() return cur end
local function dp16(a) return emu.read(a, WR) | (emu.read(a + 1, WR) << 8) end
local function on() local f = frame(); return f >= FROM and f <= LAST, f end

local RV = emu.read(0xFFFC, CPU) | (emu.read(0xFFFD, CPU) << 8)
local cleared = false
emu.addMemoryCallback(function()
  if cleared then return end
  cleared = true
  local sr = emu.memType.snesSaveRam
  for i = 0, emu.getMemorySize(sr) - 1 do emu.write(i, 0, sr) end
end, emu.callbackType.exec, RV, RV)

for _, a in ipairs({0x809032, 0x80903F}) do
  emu.addMemoryCallback(function()
    local ok, f = on(); if not ok then return end
    log:write(string.format("spr %d %06X x=%04X y=%04X attr=%04X ms=%06X\n", f, a, dp16(0x02), dp16(0x04), dp16(0x06),
      dp16(0x26) | (emu.read(0x28, WR) << 16)))
  end, emu.callbackType.exec, a, a)
end
emu.addMemoryCallback(function()
  local ok, f = on(); if not ok then return end
  local s = emu.getState()
  log:write(string.format("vdma %d src=%06X dst=%04X n=%04X\n", f, dp16(0x26) | (emu.read(0x28, WR) << 16), dp16(0x2E), s["cpu.x"] or 0))
end, emu.callbackType.exec, 0x808650, 0x808650)
emu.addMemoryCallback(function()
  local ok, f = on(); if not ok then return end
  local s = emu.getState()
  log:write(string.format("cdma %d src=%06X dst=%04X n=%04X\n", f, dp16(0x26) | (emu.read(0x28, WR) << 16), dp16(0x2E), s["cpu.x"] or 0))
end, emu.callbackType.exec, 0x8085FA, 0x8085FA)
for _, a in ipairs({0x9080CE, 0x9080D2, 0x90CFDB, 0x908115, 0x9081BD}) do
  emu.addMemoryCallback(function()
    local ok, f = on(); if not ok then return end
    local s = emu.getState()
    log:write(string.format("ent %d %06X X=%04X Y=%04X A=%04X d02=%04X d04=%04X d06=%04X\n", f, a, s["cpu.x"] or 0,
      s["cpu.y"] or 0, s["cpu.a"] or 0, dp16(0x02), dp16(0x04), dp16(0x06)))
  end, emu.callbackType.exec, a, a)
end

emu.addEventCallback(function()
  local f = frame()
  local btn = {}
  local b = inputs[f]
  if b then
    for x in string.gmatch(b, "[^%+]+") do btn[x] = true end
    log:write(string.format("inp %d %s pad=%04X\n", f, b, dp16(0x0EC8)))
  end
  emu.setInput(btn, 0)
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
  if frame() >= LAST then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)
