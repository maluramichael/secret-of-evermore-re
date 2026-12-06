-- title_dump.lua with a given SRAM: fills SRAM from the file SOE_SRAM at the game's first instruction ($008020,
-- where title_dump.lua would clear it) and then runs title_dump.lua unchanged (needs SOE_KEEP_SRAM=1 and
-- SOE_TITLE_DUMP, the path of title_dump.lua). Used for the title with a valid save (load menu).
local h = assert(io.open(os.getenv("SOE_SRAM"), "rb"))
local data = h:read("a"); h:close()
local SR = emu.memType.snesSaveRam
local filled = false
emu.addMemoryCallback(function()
  if filled then return end
  filled = true
  for i = 0, emu.getMemorySize(SR) - 1 do emu.write(i, data:byte(i + 1) or 0, SR) end
end, emu.callbackType.exec, 0x008020, 0x008020)
dofile(os.getenv("SOE_TITLE_DUMP"))
