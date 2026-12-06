-- Probe for the re-evermore renderer: lists the Lua API (emu.*, event and callback types) and dumps the
-- complete emu.getState() as key=value lines at a given frame, so the renderer can see which PPU fields
-- Mesen2 exposes. Output: $PROBE_OUT (text file). Frame: $PROBE_FRAME (default 600).
local OUT = os.getenv("PROBE_OUT") or "probe.txt"
local AT = tonumber(os.getenv("PROBE_FRAME") or "600")
local f = io.open(OUT, "w")
local names = {}
for k, v in pairs(emu) do names[#names + 1] = "emu." .. k .. " (" .. type(v) .. ")" end
table.sort(names)
for _, n in ipairs(names) do f:write(n .. "\n") end
for k, v in pairs(emu.eventType) do f:write("eventType." .. k .. "=" .. tostring(v) .. "\n") end
for k, v in pairs(emu.callbackType) do f:write("callbackType." .. k .. "=" .. tostring(v) .. "\n") end
for k, v in pairs(emu.memType) do f:write("memType." .. k .. "=" .. tostring(v) .. "\n") end
f:close()

local frame = 0
local function serialize(t, prefix, out, depth)
  if depth > 6 then return end
  for k, v in pairs(t) do
    local key = prefix .. tostring(k)
    if type(v) == "table" then serialize(v, key .. ".", out, depth + 1)
    else out[#out + 1] = key .. "=" .. tostring(v) end
  end
end

emu.addEventCallback(function()
  local b = {}
  local p = frame % 16
  if frame > 60 then
    if p < 4 then b.start = true elseif p < 8 then b.a = true elseif p < 10 then b.b = true end
  end
  emu.setInput(0, b)
end, emu.eventType.inputPolled)

emu.addEventCallback(function()
  frame = frame + 1
  if frame == AT then
    local st = emu.getState()
    local out = {}
    serialize(st, "", out, 0)
    table.sort(out)
    local g = io.open(OUT, "a")
    g:write(table.concat(out, "\n") .. "\n")
    local ok, buf = pcall(emu.getScreenBuffer)
    if ok and type(buf) == "table" then g:write("screenBuffer.len=" .. #buf .. "\n") end
    g:close()
    emu.stop(0)
  end
end, emu.eventType.endFrame)
