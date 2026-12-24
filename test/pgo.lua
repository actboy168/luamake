-- Run with 'luamake lua test/pgo.lua [msvc|gcc|clang]'.
local fs = require "bee.filesystem"
local sp = require "bee.subprocess"
local sys = require "bee.sys"

local windows = require "bee.platform".os == "windows"
local compiler = arg[1] or (windows and "msvc" or "gcc")
local msvc = compiler == "msvc"
local suffix = windows and ".exe" or ""
local dir = fs.absolute("build/test-pgo-"..sp.get_id())
assert(fs.create_directories(dir))

local function write(path, text)
    local f <close> = assert(io.open((dir / path):string(), "wb"))
    f:write(text)
end

local function build(success, ...)
    local p = assert(sp.spawn {
        cwd = dir, stdout = true, stderr = "stdout",
        sys.exe_path(), "-compiler", compiler, ...,
    })
    local log = p.stdout:read "a"
    assert((p:wait() == 0) == success, log)
    return log
end

write("main.c", [[
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#endif
int answer(void);
static int check(int v) { return v == 42; }
int main(int argc, char **argv) {
    if (!check(answer())) return 2;
    if (argc == 1) return 0;
#ifdef _WIN32
    Sleep(100);
#endif
    return argc != 6 || strcmp(argv[1], "two words") || strcmp(argv[2], "-e") || strcmp(argv[3], "ok")
        || strcmp(argv[4], "--") || strcmp(argv[5], "{pid}");
}
]])
write("main.cpp", [[extern "C" int answer() { return ANSWER; }]])
write("unused.c", [[int unused(void) { return 0; }]])
write("two words", "workload")
write("sample.txt", "a")
write("fixture.txt", "a")
write("make.lua", [[
local lm = require "luamake"
lm:src "objects" { sources = "main.cpp", defines = "ANSWER=42" }
lm:lib "lib" { deps = "objects", sources = "unused.c" }
lm:exe "base" { sources = "main.c", deps = "lib" }
lm:phony "fixture" { inputs = "fixture.txt" }
lm:pgo "app" {
    target = "base",
    script = "two words",
    args = { "-e", "ok", "--", "{pid}" },
    inputs = "sample.txt",
    deps = "fixture",
    pool = "console",
}
lm:pgo "second" { target = "base", basename = "other", bindir = "." }
lm:pgo "fail" { target = "base", args = { "fail" } }
lm:pgo "bad" { target = "base" }
lm:default "base"
]])

local function binary(name)
    return dir / "build/bin" / (name..suffix)
end

build(true)
assert(fs.exists(binary "base"))
assert(not fs.exists(dir / "build/pgo"))
local log = build(true, "app", "second")
if msvc then
    assert(not log:find("Compile ", 1, true), log)
end
for _, name in ipairs { "app", "second" } do
    local data = dir / "build/pgo" / name
    if msvc then
        assert(fs.exists(data / "trained!1.pgc"))
    else
        for _, stage in ipairs { "generate", "use" } do
            assert(fs.exists(data / stage / "base/main.obj"))
            assert(fs.exists(data / stage / "objects/main.obj"))
        end
        if compiler == "clang" then
            assert(fs.file_size(data / "trained.profdata") > 0)
        else
            assert(fs.file_size(data / "raw/base#main.gcda") > 0)
            assert(fs.file_size(data / "raw/objects#main.gcda") > 0)
        end
    end
end
assert(fs.exists(binary "app"))
assert(fs.exists(dir / ("other"..suffix)))
assert(assert(sp.spawn { binary "app" }):wait() == 0)
local noop = build(true, "app")
assert(not noop:find("Link    Exe", 1, true) and not noop:find("Train PGO", 1, true), noop)

if msvc then
    fs.remove(dir / "build/pgo/app/trained.pgd")
elseif compiler == "clang" then
    fs.remove(dir / "build/pgo/app/trained.profdata")
else
    fs.remove(dir / "build/pgo/app/use/objects/main.obj")
end
assert(not build(true, "app"):find("Train PGO", 1, true))
for _, file in ipairs { "two words", "sample.txt", "fixture.txt" } do
    write(file, "changed")
    local changed = build(true, "app", "second")
    assert(changed:find("Train PGO build/pgo/app/", 1, true), changed)
    assert(not changed:find("Train PGO build/pgo/second/", 1, true), changed)
    assert(not changed:find("pgo-generate-", 1, true), changed)
end

build(false, "fail")
assert(not fs.exists(binary "fail"))
assert(not fs.exists(dir / "build/pgo/fail" / (msvc and "trained!1.pgc" or "trained")))

build(true, "pgo-train-bad")
if msvc then
    write("build/pgo/bad/trained!1.pgc", "invalid counters")
    local bad = build(false, "bad")
    assert(bad:find("C4961", 1, true), bad)
    build(true, "base", "-lto", "off")
    build(false, "app", "-lto", "off")
else
    local file = compiler == "clang" and "trained.profdata" or "raw/base#main.gcda"
    write("build/pgo/bad/"..file, "invalid counters")
    build(false, "bad")
    if compiler == "gcc" then
        build(true, "app", "-lto", "on")
    end
end

fs.remove_all(dir)
print("PGO OK", compiler)
