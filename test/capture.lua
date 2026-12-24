-- Run with 'luamake lua test/capture.lua'.
local fs = require "bee.filesystem"
local sp = require "bee.subprocess"
local sys = require "bee.sys"

local function write(path, text)
    local file <close> = assert(io.open(path, "wb"))
    file:write(text)
end

local mode, path, code = ...
if mode == "run" then
    assert(os.getenv("TEST_CAPTURE") == "a b")
    write(path, tostring(sp.get_id()))
    os.exit(tonumber(code))
elseif mode == "collect" then
    write(path, arg[4])
    os.exit(tonumber(code))
end

local dir = fs.absolute("build/test-capture-"..sp.get_id())
assert(fs.create_directories(dir))
local output = (dir / "output file"):string()
local program = sys.exe_path()
local function capture(target, run, collect, expected)
    write(output, "stale")
    local p = assert(sp.spawn {
        program, "lua", package.procdir.."/scripts/ninja/capture.lua", output, "TEST_CAPTURE=a b",
        program, "lua", arg[0], "collect", "{out}", tostring(collect), "{pid}",
        "--", program, "lua", arg[0], "run", target, tostring(run),
        stdout = true, stderr = "stdout",
    })
    local log = p.stdout:read "a"
    assert(p:wait() == expected, log)
    assert(not fs.exists(output..".tmp"))
end

local pid = (dir / "pid"):string()
capture(pid, 0, 0, 0)
do
    local a <close> = assert(io.open(output))
    local b <close> = assert(io.open(pid))
    assert(a:read "a" == b:read "a")
end
capture(pid, 42, 0, 42)
assert(not fs.exists(output))
capture(pid, 0, 23, 23)
assert(not fs.exists(output))
capture(output, 0, 23, 0)
assert(fs.exists(output))
fs.remove_all(dir)
print("Capture OK")
