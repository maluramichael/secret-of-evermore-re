-- Write log of VRAM, CGRAM and OAM during the title scene (power-on, no input).
-- Tracks VMADD/VMAIN/CGADD from the CPU writes and logs every DMA to the PPU data ports with its
-- destination, plus single CPU writes to $2118/$2119/$2122, with the PC of the writing code.
-- One line per event: "F <frame> <kind> ..." into SOE_OUT/vtrace.txt, frames SOE_FROM..SOE_LAST.
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local FROM = tonumber(os.getenv("SOE_FROM") or "386")
local LAST = tonumber(os.getenv("SOE_LAST") or "530")
local CPU = emu.memType.snesMemory

local frame, curPC = 0, 0
local vmadd, vmain, cgadd = 0, 0x80, 0
local log = {}
local function on() return frame >= FROM and frame <= LAST end
local function cpu(a) return emu.read(a, CPU) end
local inDisplay = false
-- "F <n> D" = during the display of frame n (visible from n+1), "F <n> V" = in the vblank after frame n.
local function L(s) if on() then log[#log + 1] = string.format("F %d %s ", frame, inDisplay and "D" or "V") .. s end end

local function onReg(addr, v)
  local r = addr & 0xFFFF
  if r == 0x2115 then vmain = v
  elseif r == 0x2116 then vmadd = (vmadd & 0xFF00) | v
  elseif r == 0x2117 then vmadd = (vmadd & 0x00FF) | (v << 8)
  elseif r == 0x2121 then cgadd = v * 2
  elseif r == 0x2118 or r == 0x2119 then
    L(string.format("vw pc=%06X %04X%s=%02X", curPC, vmadd, r == 0x2118 and "L" or "H", v))
    local incOnHigh = (vmain & 0x80) ~= 0
    if (r == 0x2119) == incOnHigh then
      local step = ({1, 32, 128, 128})[(vmain & 3) + 1]
      vmadd = (vmadd + step) & 0xFFFF
    end
  elseif r == 0x2122 then
    L(string.format("cw pc=%06X %03X=%02X", curPC, cgadd, v)); cgadd = (cgadd + 1) & 0x1FF
  end
end

local function onDma(addr, val)
  for ch = 0, 7 do
    if (val & (1 << ch)) ~= 0 then
      local b = 0x4300 + ch * 0x10
      local ctrl, bbus = cpu(b), cpu(b + 1)
      local src = cpu(b + 4) * 0x10000 + cpu(b + 3) * 0x100 + cpu(b + 2)
      local sz = cpu(b + 5) + cpu(b + 6) * 256
      if sz == 0 then sz = 0x10000 end
      local fixed = (ctrl & 0x08) ~= 0
      if (ctrl & 0x80) == 0 and (bbus == 0x18 or bbus == 0x19) then
        L(string.format("vdma pc=%06X src=%06X%s dst=%04X sz=%04X vmain=%02X mode=%d", curPC, src,
          fixed and "F" or "", vmadd, sz, vmain, ctrl & 7))
        local words = (bbus == 0x18 and (ctrl & 7) == 1) and sz // 2 or sz
        local step = ({1, 32, 128, 128})[(vmain & 3) + 1]
        vmadd = (vmadd + words * step) & 0xFFFF
      elseif (ctrl & 0x80) == 0 and bbus == 0x22 then
        L(string.format("cdma pc=%06X src=%06X%s dst=%03X sz=%04X", curPC, src, fixed and "F" or "", cgadd, sz))
        cgadd = (cgadd + sz) & 0x1FF
      elseif (ctrl & 0x80) == 0 and bbus == 0x04 then
        L(string.format("odma pc=%06X src=%06X%s sz=%04X", curPC, src, fixed and "F" or "", sz))
      else
        L(string.format("dma pc=%06X ctrl=%02X bbus=%02X src=%06X sz=%04X", curPC, ctrl, bbus, src, sz))
      end
    end
  end
end

local function onStart()
  inDisplay = true
  local st = emu.getState()
  frame = st["ppu.frameCount"] or st.ppu.frameCount
  if frame > LAST then
    local h = io.open(OUT .. "vtrace.txt", "w"); h:write(table.concat(log, "\n") .. "\n"); h:close()
    emu.stop(0)
  end
end

emu.addMemoryCallback(function(a) curPC = a end, emu.callbackType.exec, 0x000000, 0xFFFFFF)
for _, base in ipairs({0x00, 0x80}) do
  for bank = base, base + 0x3F do
    emu.addMemoryCallback(onReg, emu.callbackType.write, bank * 0x10000 + 0x2115, bank * 0x10000 + 0x2122)
    emu.addMemoryCallback(onDma, emu.callbackType.write, bank * 0x10000 + 0x420B, bank * 0x10000 + 0x420B)
  end
end
emu.addEventCallback(onStart, emu.eventType.startFrame)
emu.addEventCallback(function() inDisplay = false end, emu.eventType.endFrame)
