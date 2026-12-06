-- Full APU dump on an SPC700 instruction boundary (no input): 64 KiB ARAM, 128 DSP registers,
-- 64 B IPL ROM and every "spc.*" key of emu.getState() (SPC700 registers, timer stages, S-DSP
-- internal state, cycle counter). Unlike tools/mesen/spc_rip.lua this keeps the internal DSP and
-- timer state, so a reference SPC700+DSP can resume exactly where Mesen stopped.
--
-- Mesen steps the SPC700 cycle by cycle, so a dump at a frame boundary can land in the middle of an
-- instruction. This script therefore waits for the frame and then dumps from an SPC exec callback at
-- SOE_PC (instruction start, nothing half done).
--
-- It also logs every SNES write to the APU ports ($2140-$2143) after the first dump with the SPC
-- cycle at which Mesen applies it (master clock * spc.clockRatio, the formula of Spc::Run), so the
-- reference can replay the commands.
--
-- Env: SOE_OUT dir with trailing slash, SOE_FRAME frame for the first dump (default 505),
--   SOE_FRAMES optional comma list of further frames (files <dir>f<frame>_*), SOE_PC exec address
--   of the first dump (hex, default 071E = top of the driver main loop), SOE_PC2 exec address of the
--   further dumps (default SOE_PC), SOE_KEYS=1 also writes all
--   non-SPC state keys once (keys.txt).
local OUT=os.getenv("SOE_OUT") or "apu/"
local FRAME=tonumber(os.getenv("SOE_FRAME") or "505")
local PC=tonumber(os.getenv("SOE_PC") or "071E",16)
local PC2=tonumber(os.getenv("SOE_PC2") or os.getenv("SOE_PC") or "071E",16)
local MORE={}
for v in string.gmatch(os.getenv("SOE_FRAMES") or "", "%d+") do MORE[tonumber(v)]=true end
local last=FRAME
for k,_ in pairs(MORE) do if k>last then last=k end end
local ARAM=emu.memType.spcRam; local DSP=emu.memType.spcDspRegisters; local IPL=emu.memType.spcRom
local WR=emu.memType.snesWorkRam
local frame=0
local pending=nil      -- prefix of the dump waiting for the next exec at PC
local done=0
local ports=nil

local function dumpMem(mt,len,path) local h=io.open(path,"wb"); local b={}
  for i=0,len-1 do b[#b+1]=string.char(emu.read(i,mt)); if #b>=8192 then h:write(table.concat(b)); b={} end end
  if #b>0 then h:write(table.concat(b)) end; h:close() end

local function dumpAll(prefix)
  dumpMem(ARAM,0x10000,prefix.."aram.bin"); dumpMem(DSP,128,prefix.."dsp.bin"); dumpMem(IPL,64,prefix.."iplrom.bin")
  local st=emu.getState()
  local keys={}
  for k,v in pairs(st) do if string.sub(k,1,4)=="spc." then keys[#keys+1]=k.."="..tostring(v) end end
  table.sort(keys)
  local f=io.open(prefix.."state.txt","w")
  f:write(table.concat(keys,"\n").."\n")
  f:write(string.format("frame=%d\nsong=%d\n", frame, emu.read(0x0E4D,WR)))
  f:close()
  if os.getenv("SOE_KEYS")=="1" and done==0 then
    local all={}
    for k,v in pairs(st) do if string.sub(k,1,4)~="spc." then all[#all+1]=k.."="..tostring(v) end end
    table.sort(all)
    local g=io.open(OUT.."keys.txt","w"); g:write(table.concat(all,"\n").."\n"); g:close()
  end
end

local function onExec()
  if pending then
    dumpAll(pending)
    if not ports then ports=io.open(OUT.."ports.txt","w") end
    pending=nil
    done=done+1
    if frame>=last then ports:close(); emu.stop(0) end
  end
end
emu.addMemoryCallback(function() if done==0 then onExec() end end, emu.callbackType.exec, PC, PC, emu.cpuType.spc, emu.memType.spcMemory)
emu.addMemoryCallback(function() if done>0 then onExec() end end, emu.callbackType.exec, PC2, PC2, emu.cpuType.spc, emu.memType.spcMemory)

local function onPort(addr,value)
  if not ports then return end
  local st=emu.getState()
  local mc=st["masterClock"] or st["snes.masterClock"] or 0
  local ratio=st["spc.clockRatio"] or 0
  ports:write(string.format("frame=%d port=%d value=%d mc=%.0f target=%.3f spccycle=%d\n",
    frame, addr & 3, value, mc, mc*ratio, st["spc.cycle"] or -1))
end
emu.addMemoryCallback(onPort, emu.callbackType.write, 0x2140, 0x2143)
emu.addMemoryCallback(onPort, emu.callbackType.write, 0x802140, 0x802143)

emu.addEventCallback(function()
  frame=frame+1
  if frame==FRAME then pending=OUT end
  if MORE[frame] then pending=OUT.."f"..frame.."_" end
  if frame>last+50 then emu.stop(1) end
end, emu.eventType.startFrame)
