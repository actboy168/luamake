-- capture.lua <output> [--retry-on=text] [NAME=value ...] <collector> [args with {pid} and {out}] -- <program> [args]
local fs = require "bee.filesystem"
local sp = require "bee.subprocess"

local output = assert(arg[1], "Expected an output path")
local temp = output..".tmp"
local env = {}
local tool = { searchPath = true, stdout = true, stderr = "stdout" }
local retry = arg[2] and arg[2]:match("^%-%-retry%-on=(.+)$")
local first
for i = retry and 3 or 2, #arg do
    if arg[i] == "--" then
        first = i + 1
        break
    end
    local k, v = arg[i]:match("^([%a_][%w_]*)=(.*)$")
    if not tool[1] and k then
        env[k] = v
    else
        tool[#tool+1] = arg[i]
    end
end
assert(tool[1] and first and arg[first], "Expected collector -- program")

fs.remove(output)
local process = assert(sp.spawn {
    env = env, searchPath = true, stdout = io.stdout, stderr = "stdout",
    table.unpack(arg, first),
})
local values = { pid = process:get_id(), out = temp }
for i, v in ipairs(tool) do
    tool[i] = v:gsub("{(%w+)}", values)
end
local function collect()
    fs.remove(temp)
    local collector, err = sp.spawn(tool)
    if not collector then
        return nil, err
    end
    local message = collector.stdout:read "a"
    return collector:wait(), message
end
local status, message = collect()
-- The target may still be starting up. Only retry a known attach failure.
if retry and status and status ~= 0 and message:find(retry, 1, true) and process:is_running() then
    status, message = collect()
end
local code = process:wait()
if code ~= 0 then
    fs.remove(temp)
    fs.remove(output)
    os.exit(code)
end
if status == 0 and fs.exists(temp) then
    fs.rename(temp, output)
    return
end
fs.remove(temp)
-- A short-lived program may write the output itself before the collector attaches.
if not status or not fs.exists(output) then
    fs.remove(output)
    io.stderr:write("Failed to capture ", output, "\n", message)
    os.exit(status and status ~= 0 and status or 1)
end
