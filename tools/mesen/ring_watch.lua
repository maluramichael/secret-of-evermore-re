-- Ring menu probes for docs/ring-menu.md. Loaded by combat_watch.lua as its "oracle" (CMB_ORACLE_LUA=<this file>):
-- installs the probes and then runs the input driver RING_DRIVER (slice_oracle.lua, or ring_keys.lua for free inputs).
-- All of combat_watch.lua's CMB_* outputs (frames.bin, shot_*, state_*, snd.txt, exec_*) stay available.
--   ring.txt  one line per event: "<frame> <tag> ..." (window open/close/clear, text, sprite draws, CGRAM and VRAM
--             queue entries, sounds, entry points of the ring routines)
local OUT = os.getenv("CMB_OUT") or "./"
local W = emu.memType.snesWorkRam
local CPU = emu.memType.snesMemory
local log = io.open(OUT .. "ring.txt", "w")
local FROM = tonumber(os.getenv("CMB_FROM") or "0")
local TO = tonumber(os.getenv("CMB_TO") or "999999")
local function w16(a) return emu.read(a, W) | (emu.read(a + 1, W) << 8) end
-- Frame numbers as in combat_watch.lua and trace.csv: code between endFrame F-1 and endFrame F belongs to F.
-- (ppu.frameCount read outside endFrame is already one higher.)
local cur = nil
emu.addEventCallback(function() cur = emu.getState()["ppu.frameCount"] end, emu.eventType.endFrame)

local function on(addr, fn)
  emu.addMemoryCallback(function()
    local st = emu.getState()
    local f = (cur or st["ppu.frameCount"] - 1) + 1
    if f < FROM or f > TO then return end
    fn(f, st)
  end, emu.callbackType.exec, addr, addr)
end

local function caller(st)                        -- address of the JSL that entered the routine
  local sp = st["cpu.sp"]
  local ret = emu.read(sp + 1, CPU) | (emu.read(sp + 2, CPU) << 8) | (emu.read(sp + 3, CPU) << 16)
  return (ret - 3) & 0xFFFFFF
end

local function bytes(from, n, mem)
  local t = {}
  for i = 0, n - 1 do t[#t + 1] = string.format("%02X", emu.read(from + i, mem)) end
  return table.concat(t)
end

local function cstring(p)
  local t = {}
  for i = 0, 200 do
    local c = emu.read(p + i, CPU)
    if c == 0 then break end
    t[#t + 1] = (c >= 32 and c < 127) and string.char(c) or string.format("{%02X}", c)
  end
  return table.concat(t)
end

on(0x8CB051, function(f, st) log:write(string.format("%d win_open y=%04X from=%06X %s\n", f, st["cpu.y"], caller(st), bytes(st["cpu.y"], 0x2C, W))) end)
on(0x8CB3AD, function(f, st) log:write(string.format("%d box from=%06X x=%04X y=%04X w=%04X h=%04X\n", f, caller(st), w16(2), w16(4), w16(6), w16(8))) end)
on(0x8CB1AC, function(f, st) log:write(string.format("%d win_close y=%04X from=%06X\n", f, st["cpu.y"], caller(st))) end)
on(0x8CB2F2, function(f, st) log:write(string.format("%d win_clear y=%04X from=%06X\n", f, st["cpu.y"], caller(st))) end)
on(0x8CA198, function(f, st)
  local p = w16(0x22) | (emu.read(0x24, W) << 16)
  log:write(string.format("%d text y=%04X from=%06X p=%06X x=%d py=%d flags=%04X \"%s\"\n", f, st["cpu.y"], caller(st), p,
    w16(st["cpu.y"]), w16(st["cpu.y"] + 2), w16(st["cpu.y"] + 0x12), cstring(p)))
end)
on(0x8CBA0E, function(f, st) log:write(string.format("%d border from=%06X a=%04X x=%04X y=%04X dp=%s\n", f, caller(st), st["cpu.a"], st["cpu.x"], st["cpu.y"], bytes(2, 12, W))) end)
on(0x809032, function(f, st)
  log:write(string.format("%d meta from=%06X x=%d y=%d attr=%04X p=%02X%04X\n", f, caller(st), w16(2), w16(4), w16(6), emu.read(0x28, W), w16(0x26)))
end)
on(0x9081BD, function(f, st)
  local b = st["cpu.x"]
  log:write(string.format("%d draw from=%06X blk=%04X x=%d y=%d attr=%04X %s\n", f, caller(st), b, w16(2), w16(4), w16(6), bytes(b, 16, W)))
end)
on(0x9080CE, function(f, st) log:write(string.format("%d anim_set from=%06X x=%04X y=%04X\n", f, caller(st), st["cpu.x"], st["cpu.y"])) end)
on(0x8085FA, function(f, st)
  log:write(string.format("%d cgq from=%06X src=%02X%04X idx=%02X size=%d\n", f, caller(st), emu.read(0x28, W), w16(0x26), w16(0x2E) & 255, st["cpu.x"]))
end)
on(0x808650, function(f, st)
  log:write(string.format("%d vq from=%06X src=%02X%04X dst=%04X size=%d\n", f, caller(st), emu.read(0x28, W), w16(0x26), w16(0x2E), st["cpu.x"]))
end)
on(0x8C8662, function(f, st) log:write(string.format("%d sound from=%06X a=%02X\n", f, caller(st), st["cpu.a"] & 255)) end)

for _, a in ipairs({
  0x8EA091, 0x8EA0B3, 0x8EA149, 0x8EA201, 0x8EA21A, 0x8EA25E, 0x8EA29D, 0x8EA2E3, 0x8EA32E, 0x8EA39E, 0x8EAD67,
  0x8EB0CF, 0x8EB10C, 0x8EAFF4, 0x8EAF1E, 0x8EB19B, 0x8EB1DA, 0x8EB232, 0x8EADBC,
  0x8EA3EB, 0x8EA456, 0x8EA51D, 0x8EA606, 0x8EA6CD, 0x8EA7BF, 0x8EA885, 0x8EA8DC, 0x8EA9AB, 0x8EAA6A, 0x8EAB2A,
  0x8EAC0B, 0x8EACEC,
  0x8E92AE, 0x8E9325, 0x8E939C, 0x8E9450, 0x8E94C2, 0x8E9534, 0x8E9297, 0x8E917A, 0x8E95A6, 0x8E91AC, 0x8E91EF,
  0x8EE53B, 0x808CAD, 0x8CBB0A, 0x8CB2EA, 0x8CB397, 0x8D9F56, 0x8DA50F, 0x90CCD8, 0x90CC8C, 0x90D013, 0x90D043,
  0x90CF5D, 0x808838 }) do
  local seen = -10
  on(a, function(f, st)
    if f - seen > 1 or a ~= 0x8EADBC then            -- the wait loop only when it is entered again
      log:write(string.format("%d at %06X from=%06X a=%04X x=%04X y=%04X ang=%04X tgt=%04X rad=%04X sel=%04X\n", f, a,
        caller(st), st["cpu.a"], st["cpu.x"], st["cpu.y"], w16(0x061B), w16(0x061D), w16(0x0619), w16(0x0BFB)))
    end
    seen = f
  end)
end

emu.addEventCallback(function() log:flush() end, emu.eventType.endFrame)
dofile(os.getenv("RING_DRIVER"))
