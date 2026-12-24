local globals = require "globals"
local fsutil = require "fsutil"
local log = require "log"

local function format_path(path)
    if path:match " " then
        return '"'..path..'"'
    end
    return path
end

local gcc = {
    flags = {
    },
    ldflags = {
    },
    optimize = {
        off      = "",
        size     = "-Os",
        speed    = "-O2",
        maxspeed = "-O3",
    },
    warnings = {
        off    = "-w",
        on     = "-Wall",
        all    = "-Wall -Wextra",
        error  = "-Wall -Werror",
        strict = "-Wall -Wextra -Werror",
    },
    define = function (macro)
        if macro == "" then
            return
        end
        return "-D"..macro
    end,
    undef = function (macro)
        return "-U"..macro
    end,
    includedir = function (dir)
        return "-I"..format_path(dir)
    end,
    sysincludedir = function (dir)
        return "-isystem "..format_path(dir)
    end,
    link = function (lib)
        return "-l"..lib
    end,
    linkdir = function (dir)
        return "-L"..format_path(dir)
    end,
}

function gcc.get_c(name, v)
    if v == "" then
        return
    end
    local Known = {
        ["clatest"] = "-std=c2x",
        ["gnulatest"] = "-std=gnu2x",
    }
    if Known[v] then
        return Known[v]
    end
    do
        local what = v:match "^c(.*)$"
        if what then
            return "-std=c"..what
        end
    end
    do
        local what = v:match "^gnu(.*)$"
        if what then
            return "-std=gnu"..what
        end
    end
    log.fatal("`%s`: unknown std c: `%s`", name, v)
end

function gcc.get_cxx(name, v)
    if v == "" then
        return
    end
    local Known = {
        ["c++latest"] = "-std=c++2b",
        ["gnu++latest"] = "-std=gnu++2b",
    }
    if Known[v] then
        return Known[v]
    end
    do
        local what = v:match "^c%+%+(.*)$"
        if what then
            return "-std=c++"..what
        end
    end
    do
        local what = v:match "^gnu%+%+(.*)$"
        if what then
            return "-std=gnu++"..what
        end
    end
    log.fatal("`%s`: unknown std c++: `%s`", name, v)
end

function gcc.rule_asm(w, name, flags)
    w:rule("asm_"..name, ([[$cc -MMD -MT $out -MF $out.d %s -o $out -c $in]])
        :format(flags),
        {
            description = "Compile ASM $out",
            deps = "gcc",
            depfile = "$out.d"
        })
end

function gcc.rule_c(w, name, flags, cflags)
    w:rule("c_"..name, ([[$cc -MMD -MT $out -MF $out.d %s %s -o $out -c $in]])
        :format(cflags, flags),
        {
            description = "Compile C   $out",
            deps = "gcc",
            depfile = "$out.d"
        })
end

function gcc.rule_cxx(w, name, flags, cxxflags)
    w:rule("cxx_"..name, ([[$cc -MMD -MT $out -MF $out.d %s %s -o $out -c $in]])
        :format(cxxflags, flags),
        {
            description = "Compile C++ $out",
            deps = "gcc",
            depfile = "$out.d"
        })
end

function gcc.rule_lib(w, name)
    if globals.os == "windows" and globals.hostshell == "sh" then
        -- mingw
        w:rule("link_"..name, [[sh -c "rm -f $out && $ar rcs $out @$out.rsp"]],
            {
                description = "Link    Lib $out",
                rspfile = "$out.rsp",
                rspfile_content = "$in",
            })
    elseif globals.hostshell == "cmd" then
        w:rule("link_"..name, [[cmd /c $ar rcs $out @$out.rsp]],
            {
                description = "Link    Lib $out",
                rspfile = "$out.rsp",
                rspfile_content = "$in_newline",
            })
    else
        w:rule("link_"..name, [[rm -f $out && $ar rcs $out $in]],
            {
                description = "Link    Lib $out"
            })
    end
end

-- Recompile only the objects and archives reachable from this executable.
-- Assembly, resources and external libraries keep their original paths.
local function pgo_inputs(w, name, inputs, dir, flags, profile)
    local built = {}
    local function convert(files, archive)
        local result = {}
        for i, file in ipairs(files) do
            local recipe = gcc.pgo_inputs[file]
            if recipe and not built[file] then
                local out = fsutil.join(dir, recipe.name, fsutil.filename(file))
                if recipe.inputs then
                    local members = convert(recipe.inputs, true)
                    gcc.rule_lib(w, name)
                    w:build(out, members, { implicit_inputs = recipe.deps })
                else
                    local opts = recipe.flags.." "..flags
                    if globals.compiler == "gcc" then
                        -- GCC uses the dump name for both .gcda files and
                        -- local function IDs. It must match across stages.
                        opts = opts..' -dumpdir "$builddir/pgo/'..name..'/raw/'..recipe.name..'#"'
                        if profile then
                            -- Unlinked archive members have no counters.
                            opts = opts..(archive and " -Wno-missing-profile" or " -Werror=missing-profile")
                        end
                    end
                    recipe.compile(w, name, opts, recipe.langflags)
                    w:build(out, recipe.source, {
                        implicit_inputs = { recipe.deps or {}, profile },
                    })
                end
                built[file] = out
            end
            result[i] = built[file] or file
        end
        return result
    end
    return convert(inputs)
end

function gcc.build_pgo(w, name, link, options)
    local dir = options.dir
    local raw = dir.."/raw"
    local stamp = dir.."/trained"
    local clang = globals.compiler == "clang"
    local profile = clang and dir.."/trained.profdata" or stamp
    local generate = clang and '-fprofile-generate="'..raw..'"' or "-fprofile-generate"
    local use = clang and '-fprofile-use="'..profile..'"' or "-fprofile-use"

    local function build(stage, output, flags, dependency)
        local compile = dependency and flags or flags.." -fprofile-update=atomic"
        local inputs = pgo_inputs(w, name, link.inputs, dir.."/"..stage, compile, dependency)
        gcc.rule_exe(w, "pgo-"..stage.."-"..name, link.flags.." "..flags)
        w:build(output, inputs, { implicit_inputs = { link.implicit_inputs, dependency } })
    end
    build("generate", options.image, generate)

    local script = package.procdir.."/scripts/ninja/profile.lua"
    w:rule("pgo_train", options.runner..[[ "$script" $out "$raw" $in $args]], {
        description = "Train PGO $out",
    })
    w:build(stamp, options.image, {
        implicit_inputs = { script, options.inputs, options.deps },
        variables = { script = script, raw = raw, args = options.args, pool = options.pool },
    })
    if clang then
        local tool = globals.hostos == "macos" and "xcrun llvm-profdata" or "llvm-profdata"
        w:rule("pgo_merge", tool..[[ merge -o $out "$raw"]], {
            description = "Merge PGO $out",
        })
        w:build(profile, stamp, { variables = { raw = raw } })
    end
    build("use", options.output, use, profile)
    return profile
end

return gcc
