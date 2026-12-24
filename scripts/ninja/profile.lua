-- profile.lua <stamp> <profile directory> <program> [args ...]
local fs = require "bee.filesystem"
local sp = require "bee.subprocess"

local stamp, dir = arg[1], arg[2]
local function is_profile(path)
    local ext = path:extension()
    return ext == ".gcda" or ext == ".profraw"
end

-- Both runtimes merge counters left by earlier runs.
fs.remove(stamp)
fs.create_directories(dir)
for path in fs.pairs(dir) do
    if is_profile(path) then
        fs.remove(path)
    end
end
local process = assert(sp.spawn {
    stdout = io.stdout, stderr = io.stderr,
    fs.absolute(arg[3]), table.unpack(arg, 4),
})
local code = process:wait()
if code ~= 0 then
    os.exit(code)
end
for path in fs.pairs(dir) do
    if is_profile(path) and fs.file_size(path) > 0 then
        assert(io.open(stamp, "wb")):close()
        return
    end
end
error("No profile data in "..dir)
