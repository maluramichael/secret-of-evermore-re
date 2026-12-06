-- Combat probe for re-evermore's first fight (docs/combat.md): runs the slice oracle (resumed from a checkpoint,
-- same inputs) and records, between CMB_FROM and CMB_TO:
--   writes.txt  "<frame> <scanline> <pc> <addr> <value>"  CPU writes to the ranges in CMB_WATCH ("lo-hi,lo-hi", hex)
--   rng.txt     "<frame> <caller> c=<carry> <$0133> <$0135> <$0137> <$0139> s=<12 stack bytes>"  calls of $80859B
--   snd.txt     "<frame> <pc> <cmd> <p0> <p1>"  every write of $2143 (sound command, docs/audio.md)
--   frames.bin  per frame: u32 frame, then the WRAM ranges in CMB_DUMP ("lo-hi,...", offsets into WRAM)
--   exec_<F>.txt for every frame F in CMB_TRACE: every instruction executed from the endFrame before F to the
--                endFrame of F, "pc p a x y d dbr sp" (format of tools/exec_listing.py)
-- CMB_POKE ("frame:addr:value16,...", WRAM offsets, hex except frame) writes a word at the endFrame of that frame.
--   events.txt  CMB_EXEC ("addr,addr", CPU addresses): "<frame> <pc> a= x= y= c= $4C $02 $12 $3E $40 $42 $44 $46 $48 $4A
--               $0EA2" every time one of them is executed
--   anim.txt    CMB_ANIM=1: first execution of every animation opcode: "<frame> <entity> <opcode address> <opcode>
--               <stats record> <bytes after the opcode>"
-- CMB_SHOTS ("frame,frame"): the visible picture of these frames as shot_<F>.rgb (256x224, as the oracle's dumps).
-- CMB_STATE ("frame,frame"): WRAM, VRAM, CGRAM and OAM at the end of these frames as state_<F>_<name>.bin (the
-- file names of an oracle checkpoint), to start an engine test in the middle of the fight.
-- Driver: tools/field/combat_probe.py
local OUT = os.getenv("CMB_OUT") or "./"
local FROM = tonumber(os.getenv("CMB_FROM") or "0")
local TO = tonumber(os.getenv("CMB_TO") or "999999")
dofile(os.getenv("CMB_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory
local function w16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end

local function ranges(s)
  local t = {}
  for lo, hi in (s or ""):gmatch("(%x+)%-(%x+)") do t[#t + 1] = { tonumber(lo, 16), tonumber(hi, 16) } end
  return t
end

local wlog = io.open(OUT .. "writes.txt", "w")
local rlog = io.open(OUT .. "rng.txt", "w")
local slog = io.open(OUT .. "snd.txt", "w")
local bin = io.open(OUT .. "frames.bin", "wb")
local cur = 0                                   -- last finished frame (ppu.frameCount at endFrame)

local function onWrite(addr, value)
  if cur + 1 < FROM or cur + 1 > TO then return end
  local st = emu.getState()
  wlog:write(string.format("%d %d %02X%04X %06X %02X\n", cur + 1, st["ppu.scanline"], st["cpu.k"], st["cpu.pc"],
    addr, value))
end
-- WRAM offsets below $2000 are also written through the low mirrors of banks $00-$3F and $80-$BF.
for _, r in ipairs(ranges(os.getenv("CMB_WATCH"))) do
  emu.addMemoryCallback(onWrite, emu.callbackType.write, 0x7E0000 + r[1], 0x7E0000 + r[2])
  if r[2] < 0x2000 then
    for b = 0, 0xBF do
      if b <= 0x3F or b >= 0x80 then
        emu.addMemoryCallback(onWrite, emu.callbackType.write, (b << 16) | r[1], (b << 16) | r[2])
      end
    end
  end
end

emu.addMemoryCallback(function()
  if cur + 1 < FROM or cur + 1 > TO then return end
  local st = emu.getState()
  local sp = st["cpu.sp"]
  local ret = emu.read(sp + 1, CPU) | (emu.read(sp + 2, CPU) << 8) | (emu.read(sp + 3, CPU) << 16)
  local s = {}
  for i = 4, 15 do s[#s + 1] = string.format("%02X", emu.read(sp + i, CPU)) end
  rlog:write(string.format("%d %06X c=%d %04X %04X %04X %04X s=%s\n", cur + 1, (ret - 3) & 0xFFFFFF,
    st["cpu.ps"] & 1, w16(0x0133), w16(0x0135), w16(0x0137), w16(0x0139), table.concat(s)))
end, emu.callbackType.exec, 0x80859B, 0x80859B)

local port = { [0] = 0, 0, 0 }
local function onPort(addr, value)
  local r = addr & 3
  if r < 3 then port[r] = value; return end
  if cur + 1 < FROM or cur + 1 > TO then return end
  local st = emu.getState()
  slog:write(string.format("%d %02X%04X %02X %02X %02X\n", cur + 1, st["cpu.k"], st["cpu.pc"], value, port[0], port[1]))
end
for b = 0, 0xBF do
  if b <= 0x3F or b >= 0x80 then
    emu.addMemoryCallback(onPort, emu.callbackType.write, (b << 16) | 0x2140, (b << 16) | 0x2143)
  end
end

local TRACE = {}
for f in (os.getenv("CMB_TRACE") or ""):gmatch("%d+") do TRACE[tonumber(f)] = true end
local tlog, tref = nil, nil
local function onExec(addr)
  local st = emu.getState()
  tlog:write(string.format("%02X%04X %02X %04X %04X %04X %04X %02X %04X\n", st["cpu.k"], st["cpu.pc"], st["cpu.ps"],
    st["cpu.a"], st["cpu.x"], st["cpu.y"], st["cpu.d"], st["cpu.dbr"], st["cpu.sp"]))
end

local POKE = {}
for f, a, v in (os.getenv("CMB_POKE") or ""):gmatch("(%d+):(%x+):(%x+)") do
  f = tonumber(f)
  POKE[f] = POKE[f] or {}
  table.insert(POKE[f], { tonumber(a, 16), tonumber(v, 16) })
end

local elog = io.open(OUT .. "events.txt", "w")
for h in (os.getenv("CMB_EXEC") or ""):gmatch("%x+") do
  local a = tonumber(h, 16)
  emu.addMemoryCallback(function()
    if cur + 1 < FROM or cur + 1 > TO then return end
    local st = emu.getState()
    elog:write(string.format("%d %06X a=%04X x=%04X y=%04X c=%d %04X %04X %04X %04X %04X %04X %04X %04X %04X %04X %04X\n",
      cur + 1, a, st["cpu.a"], st["cpu.x"], st["cpu.y"], st["cpu.ps"] & 1, w16(0x4C), w16(0x02), w16(0x12), w16(0x3E),
      w16(0x40), w16(0x42), w16(0x44), w16(0x46), w16(0x48), w16(0x4A), w16(0x0EA2)))
  end, emu.callbackType.exec, a, a)
end

if os.getenv("CMB_ANIM") == "1" then
  local alog = io.open(OUT .. "anim.txt", "w")
  local seen = {}
  local function onOp()
    if cur + 1 < FROM or cur + 1 > TO then return end
    local at = (emu.read(0x5F, W) << 16) | ((w16(0x5D) - 1) & 0xFFFF)
    if seen[at] then return end
    seen[at] = true
    local st = emu.getState()
    local y = st["cpu.y"]
    local t = {}
    for i = 1, 8 do t[#t + 1] = string.format("%02X", emu.read(at + i, CPU)) end
    alog:write(string.format("%d %04X %06X %02X %04X %s\n", cur + 1, y, at, emu.read(at, CPU), w16(y + 0x60),
      table.concat(t, " ")))
    alog:flush()
  end
  emu.addMemoryCallback(onOp, emu.callbackType.exec, 0x9080EC, 0x9080EC)
  emu.addMemoryCallback(onOp, emu.callbackType.exec, 0x9080FC, 0x9080FC)
end

local SHOTS_AT = {}
for f in (os.getenv("CMB_SHOTS") or ""):gmatch("%d+") do SHOTS_AT[tonumber(f)] = true end
local function shot(path)
  local buf, w = emu.getScreenBuffer(), emu.getScreenSize().width
  local h = io.open(path, "wb")
  for y = 7, 230 do
    local t = {}
    for x = 1, w do
      local c = buf[y * w + x]
      t[#t + 1] = string.char((c >> 16) & 255, (c >> 8) & 255, c & 255)
    end
    h:write(table.concat(t))
  end
  h:close()
end

local STATE_AT = {}
for f in (os.getenv("CMB_STATE") or ""):gmatch("%d+") do STATE_AT[tonumber(f)] = true end
local function state(frame)
  for name, m in pairs({ wram = { W, 0x20000 }, vram = { emu.memType.snesVideoRam, 0x10000 },
                         cgram = { emu.memType.snesCgRam, 0x200 }, oam = { emu.memType.snesSpriteRam, 0x220 } }) do
    local h = io.open(OUT .. "state_" .. frame .. "_" .. name .. ".bin", "wb")
    for from = 0, m[2] - 1, 4096 do
      local t = {}
      for a = from, math.min(from + 4095, m[2] - 1) do t[#t + 1] = string.char(emu.read(a, m[1])) end
      h:write(table.concat(t))
    end
    h:close()
  end
end

local DUMP = ranges(os.getenv("CMB_DUMP"))
emu.addEventCallback(function()
  cur = emu.getState()["ppu.frameCount"]
  if STATE_AT[cur] then state(cur) end
  if SHOTS_AT[cur] then shot(OUT .. "shot_" .. cur .. ".rgb") end
  if tlog then
    emu.removeMemoryCallback(tref, emu.callbackType.exec, 0x000000, 0xFFFFFF)
    tlog:close(); tlog = nil
  end
  if cur >= FROM and cur <= TO then
    local t = { string.pack("<I4", cur) }
    for _, r in ipairs(DUMP) do
      for a = r[1], r[2] do t[#t + 1] = string.char(emu.read(a, W)) end
    end
    bin:write(table.concat(t))
  end
  for _, p in ipairs(POKE[cur] or {}) do emu.write16(p[1], p[2], W) end
  if TRACE[cur + 1] then
    tlog = io.open(OUT .. "exec_" .. (cur + 1) .. ".txt", "w")
    tlog:write("F " .. (cur + 1) .. "\n")
    tref = emu.addMemoryCallback(onExec, emu.callbackType.exec, 0x000000, 0xFFFFFF)
  end
  if cur % 200 == 0 or cur >= TO then wlog:flush(); rlog:flush(); slog:flush(); bin:flush(); elog:flush() end
end, emu.eventType.endFrame)
