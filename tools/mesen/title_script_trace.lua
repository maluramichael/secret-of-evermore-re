-- Script trace of the title scene: one line per main-loop pass, taken at $8EE42D (after the tick
-- counter $0B19 was incremented, before the script runner $8CD3E2). Shows the state the previous
-- pass left behind: camera script variables $242B/$242D/$242F, camera $59/$5B, mover state
-- $BF/$C1/$C5/$C7/$0F3A, the first script slot ($2F28), the flag bytes $22E9-$22F3, the RNG $0133-$013A and
-- the whole slot list (slot:pc/state).
-- Env: SOE_OUT (directory), SOE_LAST (last frame, default 2750), SOE_INPUT ("F:buttons,..." held
-- for SOE_HOLD frames, default 2). SRAM is cleared at $008020 like title_dump.lua.
-- Output SOE_OUT/script.txt: "<frame> <tick> k=v ..." in hex.
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local LAST = tonumber(os.getenv("SOE_LAST") or "2750")
local HOLD = tonumber(os.getenv("SOE_HOLD") or "2")
local WR = emu.memType.snesWorkRam
local inputs = {}
for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end

local function w(a) return emu.read(a, WR) + 256 * emu.read(a + 1, WR) end
local frame, log = 0, {}

emu.addMemoryCallback(function()
  local slot = w(0x2F28)
  local s = string.format("%d %04X%04X tx=%04X ty=%04X sp=%04X cx=%04X cy=%04X bf=%04X c1=%04X c5=%04X c7=%04X fr=%04X",
    frame, w(0x0B1B), w(0x0B19), w(0x242B), w(0x242D), w(0x242F), w(0x59), w(0x5B), w(0xBF), w(0xC1),
    w(0xC5), w(0xC7), w(0x0F3A))
  if slot ~= 0 then
    s = s .. string.format(" slot=%04X pc=%02X%04X st=%04X a5=%04X a7=%04X a9=%04X",
      slot, emu.read(slot + 2, WR), w(slot), w(slot + 3), w(slot + 5), w(slot + 7), w(slot + 9))
  end
  local fl = {}
  for a = 0x22E9, 0x22F3 do fl[#fl + 1] = string.format("%02X", emu.read(a, WR)) end
  local list, i = {}, 0
  while i < 40 do
    local sl = w(0x2F28 + 2 * i)
    if sl == 0 then break end
    list[#list + 1] = string.format("%04X:%02X%04X/%X", sl, emu.read(sl + 2, WR), w(sl), w(sl + 3))
    i = i + 1
  end
  local rng = {}
  for a = 0x0133, 0x013A do rng[#rng + 1] = string.format("%02X", emu.read(a, WR)) end
  log[#log + 1] = s .. " fl=" .. table.concat(fl) .. " rng=" .. table.concat(rng) .. " list=" .. table.concat(list, ",")
end, emu.callbackType.exec, 0x8EE42D, 0x8EE42D)

-- SOE_WATCH=1: every write to the flag byte $22EA (Start flag $495 = bit 5) with the writing PC.
local writes = {}
if os.getenv("SOE_WATCH") == "1" then
  emu.addMemoryCallback(function(addr, value)
    local st = emu.getState()
    writes[#writes + 1] = string.format("%d %02X pc=%02X%04X", frame, value, st["cpu.k"] or 0, st["cpu.pc"] or 0)
  end, emu.callbackType.write, 0x7E22EA, 0x7E22EA)
end

local held, heldUntil = nil, -1
emu.addEventCallback(function()
  if inputs[frame] then held = inputs[frame]; heldUntil = frame + HOLD end
  local btn = {}
  if held and frame < heldUntil then
    for b in string.gmatch(held, "[^%+]+") do btn[b] = true end
  end
  emu.setInput(btn, 0)
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
  local st = emu.getState()
  frame = st["ppu.frameCount"] or st.ppu.frameCount
  if frame >= LAST then
    local h = io.open(OUT .. "script.txt", "w"); h:write(table.concat(log, "\n") .. "\n"); h:close()
    if #writes > 0 then
      h = io.open(OUT .. "writes.txt", "w"); h:write(table.concat(writes, "\n") .. "\n"); h:close()
    end
    emu.stop(0)
  end
end, emu.eventType.startFrame)

local sramCleared = false
emu.addMemoryCallback(function()
  if sramCleared then return end
  sramCleared = true
  for i = 0, emu.getMemorySize(emu.memType.snesSaveRam) - 1 do emu.write(i, 0, emu.memType.snesSaveRam) end
end, emu.callbackType.exec, 0x008020, 0x008020)
