-- Idle loop $8F97C8 and its random draws, per frame (docs/rng.md). Runs on top of the slice oracle
-- (tools/mesen/slice_oracle.lua); driven by tools/field/idle_rng.py. Output INTRO_OUT/idle.txt, one event per line,
-- "mc" is Mesen's master clock, "line" the scanline:
--   P <frame> <line> <mc> <tick>                      main-loop pass starts ($8EE41F)
--   N <frame> <line> <mc>                             NMI
--   R <frame> <line> <mc> <caller> <carry> <idle>     call of the generator $80859B (idle = 1 inside $8F97C8)
--   E <frame> <line> <mc> <caller> <$0100> <actors> <sprites> <ops> <dma> <blocks> <state> <$3BC3> <$3BC5>
--                                                     idle loop entry; sprites = OAM entries of the pass ($D3/4 before
--                                                     $808FED), ops = script opcodes since the last entry, dma = bytes
--                                                     of the DMAs started since the last entry, state = hash of the
--                                                     random words, pass counter, control and actor blocks
--   X <frame> <line> <mc> <$0100> <dispatches> <draws> <hungry> <blocks> <$3BC3> <$3BC5>
--                                                     idle loop exit; hungry = blocks that would draw if the search
--                                                     phase $8FA47B ran on them again
--   blocks: six control blocks "holder:flags:points:cursor:count" joined with "," (holder 0 = unused)
local OUT = os.getenv("INTRO_OUT") or "./"
local FROM = tonumber(os.getenv("INTRO_FROM") or "0")
local TO = tonumber(os.getenv("INTRO_TO") or "99999")
dofile(os.getenv("INTRO_ORACLE_LUA"))

local W = emu.memType.snesWorkRam
local BUS = emu.memType.snesDebug
local function r8(a) return emu.read(a, W) end
local function r16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end

local log = io.open(OUT .. "idle.txt", "w")
local active, idle = false, false
local ops, dma, sprites, disp, draws = 0, 0, 0, 0, 0
local keysDumped = false

local function now()
  local st = emu.getState()
  return st["ppu.frameCount"], st["ppu.scanline"], st["memoryManager.masterClock"], st
end

local function blocks()
  local t = {}
  for i = 0, 5 do
    local x = i * 0x59
    local len = r16(0x3BFF + x) - x
    t[#t + 1] = string.format("%04X:%04X:%d:%d:%d", r16(0x3C14 + x), r16(0x3C12 + x), len // 3,
      (r16(0x3C01 + x) - x) // 3, r16(0x3C16 + x))
  end
  return table.concat(t, ",")
end

-- Would $8FA47B draw for this block? Mirrors its early returns ($8FA47D-$8FA4C7).
local function hungry()
  local n = 0
  for i = 0, 5 do
    local x = i * 0x59
    local holder, flags = r16(0x3C14 + x), r16(0x3C12 + x)
    local last, cursor, count = r16(0x3BFF + x), r16(0x3C01 + x), r16(0x3C16 + x)
    if holder ~= 0 and flags & 0x0200 == 0 and flags & 0x0010 == 0 and last ~= x
       and not (count + 1 == 0x03E8 and r16(holder + 0x6C) == x)
       and not (last == x + 0x30 and cursor <= x + 0x1B) then
      n = n + 1
    end
  end
  return n
end

-- FNV-1a over what the loop reads and writes: random words, pass counter, control blocks and actor blocks.
local function state()
  local h = 0x811C9DC5
  local function add(from, to)
    for a = from, to do h = ((h ~ r8(a)) * 0x01000193) & 0xFFFFFFFF end
  end
  add(0x0133, 0x013A)
  add(0x0B19, 0x0B1A)
  add(0x3BC3, 0x4FE4)
  return string.format("%08X", h)
end

local shots = {}
emu.addEventCallback(function()
  local f, _, _, st = now()
  if not keysDumped then
    keysDumped = true
    local k = io.open(OUT .. "keys.txt", "w")
    for key, v in pairs(st) do
      if key:find("lock") or key:find("scanline") or key:find("ycle") then k:write(key, " ", tostring(v), "\n") end
    end
    k:close()
  end
  active = f >= FROM - 1
  if (f == FROM or f == TO) and not shots[f] then
    shots[f] = true
    local png = io.open(OUT .. string.format("f%06d.png", f), "wb")
    png:write(emu.takeScreenshot())
    png:close()
  end
  if f > TO then log:close(); emu.stop(0) end
end, emu.eventType.endFrame)

emu.addEventCallback(function()
  if not active then return end
  local f, line, mc = now()
  log:write(string.format("N %d %d %d\n", f, line, mc))
end, emu.eventType.nmi)

local function exec(addr, fn)
  emu.addMemoryCallback(function() if active then fn() end end, emu.callbackType.exec, addr, addr)
end

exec(0x8EE41F, function()
  local f, line, mc = now()
  log:write(string.format("P %d %d %d %d\n", f, line, mc, r16(0x0B19)))
end)
exec(0x8CD48B, function() ops = ops + 1 end)
exec(0x808FED, function() sprites = r16(0x00D3) // 4 end)

emu.addMemoryCallback(function(_, value)
  if not active then return end
  for ch = 0, 7 do
    if value & (1 << ch) ~= 0 then
      local base = 0x004305 + ch * 16
      local n = emu.read(base, BUS) | (emu.read(base + 1, BUS) << 8)
      dma = dma + (n == 0 and 0x10000 or n)
    end
  end
end, emu.callbackType.write, 0x00420B, 0x00420B)
emu.addMemoryCallback(function(_, value)
  if not active then return end
  for ch = 0, 7 do
    if value & (1 << ch) ~= 0 then
      local base = 0x004305 + ch * 16
      local n = emu.read(base, BUS) | (emu.read(base + 1, BUS) << 8)
      dma = dma + (n == 0 and 0x10000 or n)
    end
  end
end, emu.callbackType.write, 0x80420B, 0x80420B)

exec(0x8F97C8, function()
  local f, line, mc, st = now()
  local sp = st["cpu.sp"]
  local ret = emu.read(sp + 1, W) | (emu.read(sp + 2, W) << 8) | (emu.read(sp + 3, W) << 16)
  idle, disp, draws = true, 0, 0
  log:write(string.format("E %d %d %d %06X %d %d %d %d %d %s %s %d %d\n", f, line, mc, (ret - 3) & 0xFFFFFF, r16(0x0100),
    r16(0x1072), sprites, ops, dma, blocks(), state(), r16(0x3BC3), r16(0x3BC5)))
  ops, dma = 0, 0
end)
exec(0x8F980F, function() disp = disp + 1 end)
exec(0x8F9812, function()
  if not idle then return end
  local f, line, mc = now()
  idle = false
  log:write(string.format("X %d %d %d %d %d %d %d %s %d %d\n", f, line, mc, r16(0x0100), disp, draws, hungry(),
    blocks(), r16(0x3BC3), r16(0x3BC5)))
end)
exec(0x80859B, function()
  local f, line, mc, st = now()
  local sp = st["cpu.sp"]
  local ret = emu.read(sp + 1, W) | (emu.read(sp + 2, W) << 8) | (emu.read(sp + 3, W) << 16)
  if idle then draws = draws + 1 end
  log:write(string.format("R %d %d %d %06X %d %d\n", f, line, mc, (ret - 3) & 0xFFFFFF, st["cpu.ps"] & 1,
    idle and 1 or 0))
end)
