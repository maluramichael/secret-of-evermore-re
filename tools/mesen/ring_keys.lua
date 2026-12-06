-- Free input driver for the ring probes: resumes SOE_RESUME_MSS and presses the keys of RING_KEYS
-- ("frame:button[+button]:frames,..."; frames as Mesen's ppu.frameCount), then stops after frame RING_END.
-- A key given for frame F is held while the frame counter is F .. F+frames-1 (same numbering as trace.csv "held").
local KEYS = {}
for f, b, n in (os.getenv("RING_KEYS") or ""):gmatch("(%d+):([%a+]+):(%d+)") do
  for i = 0, tonumber(n) - 1 do
    local t = KEYS[tonumber(f) + i] or {}
    for k in b:gmatch("%a+") do t[k] = true end
    KEYS[tonumber(f) + i] = t
  end
end
local END = tonumber(os.getenv("RING_END"))
local RESET_VEC = emu.read16(0xFFFC, emu.memType.snesDebug)
local loaded, held = false, {}
emu.addMemoryCallback(function()
  if loaded then return end
  loaded = true
  local f = io.open(os.getenv("SOE_RESUME_MSS"), "rb"); local d = f:read("a"); f:close()
  emu.loadSavestate(d)
end, emu.callbackType.exec, RESET_VEC, RESET_VEC)
emu.addEventCallback(function() emu.setInput(held, 0) end, emu.eventType.inputPolled)
emu.addEventCallback(function()
  local f = emu.getState()["ppu.frameCount"]
  local t = KEYS[f + 1] or {}
  held = {}
  for _, k in ipairs({ "a", "b", "x", "y", "l", "r", "select", "start", "up", "down", "left", "right" }) do
    held[k] = t[k] == true
  end
  if f >= END then
    local h = io.open((os.getenv("SOE_ORACLE_OUT") or "./") .. "run.txt", "w"); h:write("done " .. f .. "\n"); h:close()
    emu.stop(0)
  end
end, emu.eventType.endFrame)
