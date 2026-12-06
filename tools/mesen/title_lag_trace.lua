-- Lag check: for every NMI in frames SOE_FROM..SOE_LAST, the PC the NMI interrupted. If it is not the
-- frame wait $80858F-$808594, the main loop was still busy (a lag frame). Also counts completed
-- animation ticks ($90A1B9) per frame. Output SOE_OUT/lag.txt: "F <frame> nmi_pc=<pc> ticks=<n>".
local OUT = os.getenv("SOE_OUT") or "assets/dumps/title/"
local FROM = tonumber(os.getenv("SOE_FROM") or "1600")
local LAST = tonumber(os.getenv("SOE_LAST") or "1800")
local frame, prev, ticks, log = 0, 0, 0, {}
local on = false
local function onExec(a) prev = a end
local ref = nil
emu.addMemoryCallback(function()
  if on then log[#log + 1] = string.format("F %d nmi_pc=%06X ticks=%d", frame, prev, ticks); ticks = 0 end
end, emu.callbackType.exec, 0x00823A, 0x00823A)
emu.addMemoryCallback(function() if on then ticks = ticks + 1 end end, emu.callbackType.exec, 0x90A1B9, 0x90A1B9)
emu.addEventCallback(function()
  local st = emu.getState()
  frame = st["ppu.frameCount"] or st.ppu.frameCount
  if frame >= FROM and not on then
    on = true
    ref = emu.addMemoryCallback(onExec, emu.callbackType.exec, 0x800000, 0xFFFFFF)
  end
  if frame > LAST then
    local h = io.open(OUT .. "lag.txt", "w"); h:write(table.concat(log, "\n") .. "\n"); h:close()
    emu.stop(0)
  end
end, emu.eventType.startFrame)
