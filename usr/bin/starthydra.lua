local args = table.pack(...)
local vt = 2
local _, user = coroutine.yield("syscall", "getuser")
if user ~= "root" then error("starthydra must be run as root.") end
coroutine.yield("syscall", "fork", function()
    coroutine.yield("syscall", "stdin", vt)
    coroutine.yield("syscall", "stdout", vt)
    coroutine.yield("syscall", "stderr", vt)
    return coroutine.yield("syscall", "exec", "/usr/libexec/hydra.lua")
end)
coroutine.yield("syscall", "chvt", vt)
if args.n > 0 then return coroutine.yield("syscall", "exec", table.unpack(args, 1, args.n)) end