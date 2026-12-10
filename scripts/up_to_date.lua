local fs = require "bee.filesystem"
local sys = require "bee.sys"
local globals = require "globals"
local arguments = require "arguments"
local fsutil = require "fsutil"

-- Records the generation-affecting state that Ninja cannot track as files.
-- Everything else (make.lua, imported scripts, globbed directories) is tracked
-- by the `configure` edge in build.ninja.
--
-- Stored as a Lua table (`return { ... }`) in <builddir>/sig.lua, the same
-- format and loading style as <builddir>/env.lua.

local m = {}

local SCHEMA <const> = 2

local derived_keys <const> = {
    "hostos", "hostshell", "os", "compiler", "arch",
    "builddir", "bindir", "objdir", "mode", "prebuilt",
    "cc", "ar", "ninja", "compile_commands", "winsdk", "toolset",
}

local function builddir_path()
    return fsutil.join(WORKDIR, globals.builddir)
end

local function signature_path()
    return fsutil.join(builddir_path(), "sig.lua")
end

local function build_ninja_path()
    return fsutil.join(builddir_path(), "build.ninja")
end

local function q(v)
    return string.format("%q", tostring(v))
end

local function sorted_keys(t)
    local keys = {}
    for k in pairs(t) do
        keys[#keys+1] = k
    end
    table.sort(keys)
    return keys
end

local function exe_identity()
    local exe = sys.exe_path():string()
    local mtime, size = "?", "?"
    pcall(function()
        mtime = tostring(fs.last_write_time(exe))
        size = tostring(fs.file_size(exe))
    end)
    return exe, mtime, size
end

local function compute()
    if globals.compiler == "msvc" and not globals.prebuilt then
        -- Make sure env.msvc has validated the cache before we read the
        -- derived globals below.
        require "env.msvc"
    end

    local args = {}
    for k, v in pairs(arguments.args) do
        args[k] = v
    end

    local derived = {}
    for _, k in ipairs(derived_keys) do
        local v = globals[k]
        if v ~= nil then
            derived[k] = v
        end
    end

    local exe, mtime, size = exe_identity()

    local lines = {
        "return {",
        ("  schema = %d,"):format(SCHEMA),
        ("  workdir = %s,"):format(q(globals.workdir or WORKDIR)),
        ("  file = %s,"):format(q(arguments.f or "make.lua")),
        ("  exe = { path = %s, mtime = %s, size = %s },"):format(q(exe), mtime, size),
        "  args = {",
    }
    for _, k in ipairs(sorted_keys(args)) do
        lines[#lines+1] = ("    [%s] = %s,"):format(q(k), q(args[k]))
    end
    lines[#lines+1] = "  },"
    lines[#lines+1] = "  globals = {"
    for _, k in ipairs(sorted_keys(derived)) do
        lines[#lines+1] = ("    [%s] = %s,"):format(q(k), q(derived[k]))
    end
    lines[#lines+1] = "  },"
    lines[#lines+1] = "}"
    lines[#lines+1] = ""
    return table.concat(lines, "\n")
end

local function read_signature()
    local f = io.open(signature_path(), "r")
    if not f then
        return nil
    end
    local data = f:read "a"
    f:close()
    return data
end

local function is_dir(path)
    return fs.exists(path) and fs.is_directory(path)
end

function m.is_up_to_date()
    if globals.prebuilt then
        return false
    end
    if arguments.e then
        -- Arbitrary side effects cannot be tracked.
        return false
    end
    if arguments.t or arguments.n then
        -- Keep the old generate-first behavior for Ninja tools and dry runs.
        return false
    end
    if not fs.exists(build_ninja_path()) then
        return false
    end
    if globals.compiler == "msvc" then
        -- env.msvc re-detects the VS environment when its cache is stale
        -- (toolset/sdk/codepage changed); the manifest may need updating.
        local msvc = require "env.msvc"
        if msvc.refreshed then
            return false
        end
        if not is_dir(fsutil.join(builddir_path(), "tmp")) then
            return false
        end
    end
    local compile_commands = fsutil.compile_commands_path()
    if compile_commands then
        local json = fsutil.join(fsutil.absolute(WORKDIR, compile_commands), "compile_commands.json")
        if not fs.exists(json) then
            return false
        end
    end
    local old = read_signature()
    if not old then
        return false
    end
    local chunk = load(old, "sig", nil)
    if not chunk then
        return false
    end
    local ok, data = pcall(chunk)
    if not ok or type(data) ~= "table" or data.schema ~= SCHEMA then
        return false
    end
    return old == compute()
end

function m.save()
    if globals.prebuilt then
        return
    end
    local content = compute()
    local path = signature_path()
    if read_signature() == content then
        return
    end
    fs.create_directories(builddir_path())
    local tmp = path..".tmp"
    local f = assert(io.open(tmp, "w"))
    f:write(content)
    f:close()
    os.remove(path)
    os.rename(tmp, path)
end

return m
