-- Every call of the decompressor dispatcher $8C9C22 (opcode, source, destination, size) and every
-- exec of a list of addresses from SOE_PCS (comma separated hex), frames SOE_FROM..SOE_LAST,
-- into SOE_OUT/dec.txt. Frame = ppu.frameCount at the last startFrame.
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local FROM = tonumber(os.getenv("SOE_FROM") or "0")
local LAST = tonumber(os.getenv("SOE_LAST") or "600")
local WR, CPU = emu.memType.snesWorkRam, emu.memType.snesMemory
local frame, log = 0, {}
local function rd16(a) return emu.read(a, WR) + 256 * emu.read(a + 1, WR) end
emu.addMemoryCallback(function()
  if frame < FROM then return end
  local sa = emu.read(0x38, WR) * 0x10000 + rd16(0x36)
  log[#log + 1] = string.format("F %d DEC op=%02X src=%06X dst=%02X:%04X size=%04X", frame, emu.read(sa, CPU), sa,
    emu.read(0x3C, WR), rd16(0x3A), emu.read(sa + 1, CPU) + 256 * emu.read(sa + 2, CPU))
end, emu.callbackType.exec, 0x8C9C22, 0x8C9C22)
for pc in string.gmatch(os.getenv("SOE_PCS") or "", "%x+") do
  local a = tonumber(pc, 16)
  emu.addMemoryCallback(function()
    if frame >= FROM then log[#log + 1] = string.format("F %d PC %06X A? X=%04X", frame, a, 0) end
  end, emu.callbackType.exec, a, a)
end
emu.addEventCallback(function()
  local st = emu.getState()
  frame = st["ppu.frameCount"] or st.ppu.frameCount
  if frame > LAST then
    local h = io.open(OUT .. "dec.txt", "w"); h:write(table.concat(log, "\n") .. "\n"); h:close()
    emu.stop(0)
  end
end, emu.eventType.startFrame)
