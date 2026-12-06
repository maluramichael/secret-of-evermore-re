-- APU probe: what plays from power-on through the title screen (no input).
-- Logs every change of the current song ($7E0E4D), every SNES write to the APU ports
-- ($2140-$2143) with frame number, and the Mesen state keys of the SPC/DSP side once.
-- Env: SOE_OUT output file, SOE_FRAMES frames to run (default 3000).
local OUT=os.getenv("SOE_OUT") or "apu_probe.txt"
local FRAMES=tonumber(os.getenv("SOE_FRAMES") or "3000")
local WR=emu.memType.snesWorkRam
local f=io.open(OUT,"w")
local frame=0
local last=-1
local buf={}
local function log(s) buf[#buf+1]=s; if #buf>=256 then f:write(table.concat(buf,"\n").."\n"); buf={} end end

local st=emu.getState()
local keys={}
for k,v in pairs(st) do if string.find(k,"spc") or string.find(k,"dsp") or string.find(k,"apu") or string.find(k,"timer") then keys[#keys+1]=k.."="..tostring(v) end end
table.sort(keys)
for _,k in ipairs(keys) do log("state "..k) end
for k,v in pairs(emu.cpuType) do log("cpuType "..k.."="..tostring(v)) end
for k,v in pairs(emu.memType) do log("memType "..k.."="..tostring(v)) end

emu.addMemoryCallback(function(addr,value)
  log(string.format("f=%d w %04X=%02X", frame, addr & 0xFFFF, value))
end, emu.callbackType.write, 0x2140, 0x2143)
emu.addMemoryCallback(function(addr,value)
  log(string.format("f=%d w %06X=%02X", frame, addr, value))
end, emu.callbackType.write, 0x802140, 0x802143)
local SHOTS={[100]=1,[300]=1,[430]=1,[1000]=1,[2000]=1,[2700]=1}
local SHOTDIR=os.getenv("SOE_SHOTS")

emu.addEventCallback(function()
  frame=frame+1
  local s=emu.read(0x0E4D,WR)
  if SHOTDIR and SHOTS[frame] then local p=emu.takeScreenshot(); local h=io.open(SHOTDIR.."f"..frame..".png","wb"); h:write(p); h:close() end
  if s~=last then log(string.format("f=%d song=%d", frame, s)); last=s end
  if frame>=FRAMES then
    f:write(table.concat(buf,"\n").."\n"); f:close(); emu.stop(0)
  end
end, emu.eventType.startFrame)
