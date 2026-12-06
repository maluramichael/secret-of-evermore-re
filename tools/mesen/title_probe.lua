-- Power-on probe for the boot/logo/title sequence (no input).
-- Logs every DMA/HDMA enable with the channel registers, every decompressor call,
-- every CPU write to the PPU registers $2100-$2133, a screenshot every SOE_SHOT
-- frames and the full emu.getState().ppu once. Output into SOE_OUT.
-- SOE_INPUT ("frame:buttons,..." with buttons joined by '+', counted in this script's endFrame
-- frames) presses buttons for SOE_HOLD frames (default 2).
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local FRAMES = tonumber(os.getenv("SOE_FRAMES") or "3000")
local SHOT = tonumber(os.getenv("SOE_SHOT") or "8")
local CPU = emu.memType.snesMemory
local WR = emu.memType.snesWorkRam

local frame = 0
local log = {}
local HOLD = tonumber(os.getenv("SOE_HOLD") or "2")
local inputs = {}
for f, b in string.gmatch(os.getenv("SOE_INPUT") or "", "(%d+):([%w%+]+)") do inputs[tonumber(f)] = b end
local held, heldUntil = nil, -1
local function onInput()
  if inputs[frame] then held = inputs[frame]; heldUntil = frame + HOLD; log[#log + 1] = "INPUT f=" .. frame .. " " .. held end
  local btn = {}
  if held and frame < heldUntil then for b in string.gmatch(held, "[^%+]+") do btn[b] = true end end
  emu.setInput(btn, 0)
end
local curPC = 0

local function cpu(a) return emu.read(a, CPU) end
local function L(s) log[#log + 1] = s end

local function serialize(t, prefix, out, depth)
  if depth > 5 then return end
  for k, v in pairs(t) do
    local key = prefix .. tostring(k)
    if type(v) == "table" then serialize(v, key .. ".", out, depth + 1)
    else out[#out + 1] = key .. "=" .. tostring(v) end
  end
end

local function onDma(addr, val)
  if val == 0 then return end
  for ch = 0, 7 do
    if (val & (1 << ch)) ~= 0 then
      local b = 0x4300 + ch * 0x10
      L(string.format("%s f=%d pc=%06X ch=%d ctrl=%02X bbus=%02X src=%02X:%02X%02X sz=%04X ind=%02X",
        (addr & 0xFFFF) == 0x420B and "DMA" or "HDMA", frame, curPC, ch, cpu(b), cpu(b + 1), cpu(b + 4), cpu(b + 3), cpu(b + 2),
        cpu(b + 5) + cpu(b + 6) * 256, cpu(b + 7)))
    end
  end
  if (addr & 0xFFFF) == 0x420C then L(string.format("HDMAEN f=%d val=%02X", frame, val)) end
end

local function onPpu(addr, val)
  -- data ports are too noisy: skip VRAM/CGRAM/OAM data writes
  local r = addr & 0xFFFF
  if r == 0x2118 or r == 0x2119 or r == 0x2122 or r == 0x2104 then return end
  L(string.format("W f=%d pc=%06X %04X=%02X", frame, curPC, addr & 0xFFFF, val))
end

local function onDispatch()
  local so = emu.read(0x36, WR) + emu.read(0x37, WR) * 256
  local sb = emu.read(0x38, WR)
  local sa = sb * 0x10000 + so
  L(string.format("DEC f=%d op=%02X src=%06X dst=%02X:%04X sz=%04X", frame, cpu(sa), sa, emu.read(0x3C, WR),
    emu.read(0x3A, WR) + emu.read(0x3B, WR) * 256, cpu(sa + 1) + cpu(sa + 2) * 256))
end

local function onFrame()
  frame = frame + 1
  if frame == 2 or frame == 400 then
    local out = {}
    serialize(emu.getState(), "", out, 0)
    table.sort(out)
    local h = io.open(OUT .. string.format("state_%d.txt", frame), "w")
    h:write(table.concat(out, "\n") .. "\n"); h:close()
  end
  if frame % SHOT == 0 then
    local png = emu.takeScreenshot()
    local h = io.open(OUT .. string.format("shot_%05d.png", frame), "wb"); h:write(png); h:close()
  end
  if frame >= FRAMES then
    local h = io.open(OUT .. "log.txt", "w"); h:write(table.concat(log, "\n") .. "\n"); h:close()
    emu.stop(0)
  end
end

emu.addMemoryCallback(function(a) curPC = a end, emu.callbackType.exec, 0x000000, 0xFFFFFF)
-- I/O registers are mirrored in banks $00-$3F and $80-$BF; the game writes through several of them.
for _, base in ipairs({0x00, 0x80}) do
  for bank = base, base + 0x3F do
    emu.addMemoryCallback(onDma, emu.callbackType.write, bank * 0x10000 + 0x420B, bank * 0x10000 + 0x420C)
    emu.addMemoryCallback(onPpu, emu.callbackType.write, bank * 0x10000 + 0x2100, bank * 0x10000 + 0x2133)
  end
end
emu.addMemoryCallback(onDispatch, emu.callbackType.exec, 0x8C9C22, 0x8C9C22)
emu.addEventCallback(onFrame, emu.eventType.endFrame)
emu.addEventCallback(onInput, emu.eventType.inputPolled)
