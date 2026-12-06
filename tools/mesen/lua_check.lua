-- Compile check for a Lua script inside Mesen (CHK_FILE, result into CHK_OUT): a syntax error would otherwise leave
-- the test runner idle, holding the machine-wide lock, until its timeout.
local f = io.open(os.getenv("CHK_OUT"), "w")
local fn, err = loadfile(os.getenv("CHK_FILE"))
f:write(fn and "ok\n" or (tostring(err) .. "\n"))
f:close()
emu.stop(0)
