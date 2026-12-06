-- APU capture along the slice run: loads tools/mesen/slice_oracle.lua (same inputs, same frames)
-- and adds, on top of it,
--   * a full APU dump (as tools/mesen/apu_dump.lua) at every driver entry, i.e. the first SPC700
--     instruction at $0700 after the IPL loader has finished an upload: e<n>_aram.bin, e<n>_dsp.bin,
--     e<n>_iplrom.bin, e<n>_state.txt (all "spc.*" keys, frame, song);
--   * optional further dumps at the top of the driver main loop ($071E) in the given frames
--     (f<frame>_*), to check a reference APU against Mesen2 later in a song;
--   * ports.txt: every SNES write to $2140-$2143 while the driver runs, with the SPC cycle at which
--     Mesen applies it (as apu_dump.lua), plus "entry" and "upload" lines for driver entries and
--     jumps into the loader at $0000. Upload traffic itself is not logged.
--
-- Env: SOE_APU_OUT dir with trailing slash, SOE_SLICE_LUA path of slice_oracle.lua, SOE_APU_FRAMES
--   optional comma list of frames for main-loop dumps. All slice_oracle.lua variables apply
--   (SOE_ORACLE_OUT, SOE_UNTIL, SOE_RESUME_MSS/TXT ...). SOE_APU_N0: number of driver entries before a
--   resumed run (its dumps continue at e<N0+1>, ports.txt is appended). SOE_SLICE_LUA empty: run without
--   any input until frame SOE_APU_STOP (attract mode after the title screen). Driven by soe/spc_slice.py.
--   Mesen2 2.1.1 crashed in long runs with this script after 7000 to 10000 frames (cause not found);
--   soe/spc_slice.py --from resumes from a slice checkpoint instead.
local AOUT = os.getenv("SOE_APU_OUT") or "apu/"
local MORE = {}
for v in string.gmatch(os.getenv("SOE_APU_FRAMES") or "", "%d+") do MORE[tonumber(v)] = true end
local ARAM_T = emu.memType.spcRam; local DSP_T = emu.memType.spcDspRegisters; local IPL_T = emu.memType.spcRom
local WRAM_T = emu.memType.snesWorkRam

local entries = tonumber(os.getenv("SOE_APU_N0") or "0") or 0   -- resumed runs continue the numbering
local running = false        -- driver code is running (between an entry and the next jump to $0000)
local pendingMore = nil
local ports = io.open(AOUT .. "ports.txt", entries > 0 and "a" or "w")

-- Frame number as in the slice (ppu.frameCount of the frame being drawn, the first frame is 0): counted
-- here at endFrame, because the slice script's globals live in another environment (dofile).
local drawn = 0
local resTxt = os.getenv("SOE_RESUME_TXT") or ""
if resTxt ~= "" then                     -- resumed: the savestate ends with the frame in resume.txt
  local h = io.open(resTxt, "r"); drawn = tonumber(h:read("l"):match("(%-?%d+)")) + 1; h:close()
end
local function fr() return drawn end

local function dumpMem(mt, len, path)
  local h = io.open(path, "wb"); local b = {}
  for i = 0, len - 1 do b[#b + 1] = string.char(emu.read(i, mt)); if #b >= 8192 then h:write(table.concat(b)); b = {} end end
  if #b > 0 then h:write(table.concat(b)) end; h:close()
end

local function dumpAll(prefix)
  dumpMem(ARAM_T, 0x10000, prefix .. "aram.bin"); dumpMem(DSP_T, 128, prefix .. "dsp.bin"); dumpMem(IPL_T, 64, prefix .. "iplrom.bin")
  local st = emu.getState()
  local keys = {}
  for k, v in pairs(st) do if string.sub(k, 1, 4) == "spc." then keys[#keys + 1] = k .. "=" .. tostring(v) end end
  table.sort(keys)
  local f = io.open(prefix .. "state.txt", "w")
  f:write(table.concat(keys, "\n") .. "\n")
  f:write(string.format("frame=%d\nsong=%d\n", fr(), emu.read(0x0E4D, WRAM_T)))
  f:close()
  return st["spc.cycle"] or -1
end

emu.addMemoryCallback(function()
  entries = entries + 1
  local c = dumpAll(string.format("%se%d_", AOUT, entries))
  ports:write(string.format("entry n=%d frame=%d spccycle=%d song=%d\n", entries, fr(), c, emu.read(0x0E4D, WRAM_T)))
  ports:flush()
  running = true
end, emu.callbackType.exec, 0x0700, 0x0700, emu.cpuType.spc, emu.memType.spcMemory)

emu.addMemoryCallback(function()
  if not running then return end
  running = false
  local st = emu.getState()
  ports:write(string.format("upload frame=%d spccycle=%d\n", fr(), st["spc.cycle"] or -1))
end, emu.callbackType.exec, 0x0000, 0x0000, emu.cpuType.spc, emu.memType.spcMemory)

emu.addMemoryCallback(function()
  if pendingMore then dumpAll(pendingMore); pendingMore = nil end
end, emu.callbackType.exec, 0x071E, 0x071E, emu.cpuType.spc, emu.memType.spcMemory)

local function onPort(addr, value)
  if not running then return end
  local st = emu.getState()
  local mc = st["masterClock"] or st["snes.masterClock"] or 0
  local ratio = st["spc.clockRatio"] or 0
  ports:write(string.format("frame=%d port=%d value=%d mc=%.0f target=%.3f spccycle=%d\n",
    fr(), addr & 3, value, mc, mc * ratio, st["spc.cycle"] or -1))
end
-- $2140-$2143 are mirrored in banks $00-$3F and $80-$BF; the game writes them with whatever data bank is
-- set (e.g. $8C:2140), so every mirror needs its own callback.
for bank = 0, 0x3F do
  emu.addMemoryCallback(onPort, emu.callbackType.write, bank * 0x10000 + 0x2140, bank * 0x10000 + 0x2143)
  emu.addMemoryCallback(onPort, emu.callbackType.write, (bank + 0x80) * 0x10000 + 0x2140, (bank + 0x80) * 0x10000 + 0x2143)
end

emu.addEventCallback(function()
  local f = fr()
  if MORE[f] then pendingMore = string.format("%sf%d_", AOUT, f) end
end, emu.eventType.startFrame)

emu.addEventCallback(function() drawn = drawn + 1; ports:flush() end, emu.eventType.endFrame)

local slice = os.getenv("SOE_SLICE_LUA") or ""
if slice ~= "" then
  dofile(slice)
else                                      -- no input at all (attract mode), stop at SOE_APU_STOP
  local stop = tonumber(os.getenv("SOE_APU_STOP") or "6000")
  emu.addEventCallback(function() if drawn >= stop then ports:close(); emu.stop(0) end end, emu.eventType.endFrame)
end
