-- Logs every key-on (S-DSP KON, register $4C, non-zero value) the sound driver writes, with frame number and the
-- current song ($7E0E4D), from power-on for SOE_FRAMES frames (default 600, no input). Answers "what sounds before
-- the title song".
-- Env: SOE_OUT output file, SOE_FRAMES frames.
local OUT=os.getenv("SOE_OUT") or "apu_kon.txt"
local FRAMES=tonumber(os.getenv("SOE_FRAMES") or "600")
local f=io.open(OUT,"w")
local frame=0
emu.addMemoryCallback(function(addr,value)
  local reg=emu.read(0xF2,emu.memType.spcMemory)
  if reg==0x4C and value~=0 then
    f:write(string.format("frame=%d kon=%02X song=%d\n",frame,value,emu.read(0x0E4D,emu.memType.snesWorkRam)))
  end
end, emu.callbackType.write, 0xF3, 0xF3, emu.cpuType.spc, emu.memType.spcMemory)
emu.addEventCallback(function()
  frame=frame+1
  if frame>=FRAMES then f:close(); emu.stop(0) end
end, emu.eventType.startFrame)
