# luamake

## Install Instructions

### 1. Clone repo and submodules

```bash
git clone https://github.com/actboy168/luamake
cd luamake
git submodule update --init
```

### 2. Install:

#### Windows (msvc):

* Install Visual Studio

```
compile/install.bat
```

#### Linux / MacOS / Android / NetBSD / FreeBSD / OpenBSD / Windows (mingw)

* Install gcc, g++, ninja

```
compile/install.sh
```
or
```
sudo -s compile/install.sh
```

### 3. Useful Build Commands

compile
```
msvc > compile/build.bat
other> compile/build.sh
```

compile and skip test
```
msvc > compile/build.bat notest
other> compile/build.sh notest
```

clean
```
msvc > compile/build.bat -t clean
other> compile/build.sh -t clean
```

compile lua2c (single binary with embedded scripts)
```
msvc > compile/build.bat lua2c
other> compile/build.sh lua2c
```

## Quick Start

Create file `make.lua`. For example, this is a `make.lua` to compile lua:
``` lua
local lm = require "luamake"
lm:exe "lua" {
    sources = {
        "src/*.c",
        "!src/luac.c" -- ignore luac.c
    }
}
```

Build
``` bash
$ luamake
```

Run
``` bash
$ ./build/bin/lua
```

[`lm:pgo`](skills/references/core/advanced_api.md#lmpgo--配置文件引导优化)
builds a profile-guided variant of an existing executable with MSVC, GCC or
Clang. Ninja builds the instrumented program, runs the workload and uses
the resulting profile to build the optimized executable.

## Commands

> luamake

Build your project. The Ninja build file is only regenerated when `make.lua`,
an imported script, a globbed source directory, or a generation argument
changes; otherwise `luamake` goes straight to Ninja. Use `luamake init`
(or delete `<builddir>/sig.lua`) to force a full regeneration.

> luamake clean

Clean build output.

> luamake rebuild

Equivalent to `luamake clean && luamake`

> luamake lua [lua filename]

Run lua file.

> luamake test

Equivalent to `luamake lua test.lua`

## Documentation

See [`skills/SKILL.md`](skills/SKILL.md) for the full guide on writing `make.lua`.
