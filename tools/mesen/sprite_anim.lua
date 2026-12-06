-- Animation VM trace for re-evermore (engine/sprite, tests/test_sprite.cpp): every call of the per-entity
-- animation dispatcher $D080D2 with the entity block before and after and the opcodes it ran, from power-on with
-- the slice oracle's inputs (same switches and SRAM reset as sprite_trace.lua; inputs from SOE_TRACE_CSV).
--
--   uv run python -c "from soe.mesen import run; p = run('tools/mesen/sprite_anim.lua', timeout=3600,
--     args=['--snes.ramPowerOnState=AllZeros', '--snes.port1.type=SnesController',
--           '--snes.disableFrameSkipping=true', '--timeout=3500']); print(p.returncode)"
--
-- Environment: SOE_TRACE_CSV (oracle trace.csv), SOE_OUT (output file), SOE_END (last frame, default 19240).
-- Output, one line per call: "A frame entity before ops after", before/after = the entity block +$00..+$AD in
-- hex, ops = the opcodes run (hex, comma separated). A call that leaves by another way than the two RTLs
-- ($D08107, $D08114) is written with after = "-". The engine code runs from the FastROM mirror: the hooks use
-- bank $90 ($9080D2 ...), hooks on $D0xxxx never fire.
local OUT_PATH = os.getenv("SOE_OUT") or "sprite_anim.txt"
local CSV = os.getenv("SOE_TRACE_CSV") or ""
local END = tonumber(os.getenv("SOE_END") or "19240")
local WR = emu.memType.snesWorkRam
local DBG = emu.memType.snesDebug
local SR = emu.memType.snesSaveRam
local RESET_VEC = emu.read16(0xFFFC, DBG)
local out = io.open(OUT_PATH, "w")

local heldOf = {}
do
  local f = assert(io.open(CSV, "r"), "SOE_TRACE_CSV not readable: " .. CSV)
  local col, i = 0, 0
  for name in f:read("l"):gmatch("[^,]+") do i = i + 1; if name == "held" then col = i end end
  for line in f:lines() do
    local j, fr = 0, nil
    for v in line:gmatch("[^,]+") do
      j = j + 1
      if j == 1 then fr = tonumber(v) elseif j == col then heldOf[fr] = tonumber(v); break end
    end
  end
  f:close()
end
local BTN = { "a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right" }
local function inputFor(fr)
  local m, t = heldOf[fr] or 0, {}
  for i, k in ipairs(BTN) do t[k] = (m & (1 << (i - 1))) ~= 0 end
  return t
end

local frame, held, stopped = -1, inputFor(0), false
local function finish(code) if not stopped then stopped = true; out:close(); emu.stop(code) end end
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
emu.addEventCallback(function() emu.setInput(held, 0) end, emu.eventType.inputPolled)

local RANGES = { { 0x00, 0xAE } }   -- the whole entity block ($4F37 - $4E89)
local function snap(e)
  local t = {}
  for _, r in ipairs(RANGES) do
    for i = 0, r[2] - 1 do t[#t + 1] = string.format("%02X", emu.read(e + r[1] + i, WR)) end
  end
  return table.concat(t)
end

local cur = nil   -- { entity, before, ops }
local function close(after)
  if cur then
    out:write(string.format("A %d %04X %s %s %s\n", frame + 1, cur.e, cur.before,
      #cur.ops > 0 and table.concat(cur.ops, ",") or "-", after))
    cur = nil
  end
end
local function exec(addr, fn) emu.addMemoryCallback(guard(fn), emu.callbackType.exec, addr, addr) end
exec(0x9080D2, function()
  close("-")
  local e = emu.getState()["cpu.y"] & 0xFFFF
  cur = { e = e, before = snap(e), ops = {} }
end)
local function op(final)
  return function()
    if not cur then return end
    local x = emu.getState()["cpu.x"] & 0xFF
    cur.ops[#cur.ops + 1] = string.format("%02X", (x >> 1) | (final and 0x80 or 0))
  end
end
exec(0x9080EC, op(false))
exec(0x9080FC, op(true))
exec(0x908107, function() if cur then close(snap(cur.e)) end end)
exec(0x908114, function() if cur then close(snap(cur.e)) end end)

emu.addEventCallback(guard(function()
  if stopped then return end
  frame = frame + 1
  held = inputFor(frame + 1)
  if frame >= END then close("-"); finish(0) end
end), emu.eventType.endFrame)
