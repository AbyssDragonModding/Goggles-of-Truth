# goggles::platform::env (row 22, src/platform/Env.zig): notes for longshot, modsfolders, saves, launcher, overlayinstall, manager, gamesave, generator, usersettings, custompresets, cli, main, overlay

File: `src/platform/env.c3`. `import goggles::platform::env;`

## Names
Zig's `Env` is **`ProgramEnvironment`**: `env` is also C3's builtin compile-time module (`env::WIN32`), and a struct
called `Env` next to it reads badly. Zig's `std.process.Environ.Map` is **`EnvironmentVariables`**.

| Zig | C3 |
|---|---|
| `Env{ .environ = &map, .fs = fs, .app_dir = d }` | `ProgramEnvironment{ .variables = &variables, .app_dir = d }` (both borrowed) |
| `env.fs.x(...)` | `fs::x(...)` (the `fs` field is gone, see docs/api/fs.md) |
| `env.get(name) ?[]const u8` | `env.get(name) -> String?` (fault `env::NOT_SET` when missing **or empty**): `env.get("X") ?? "default"`, `if (try v = env.get("X"))` |
| `env.home()` | `env.home()` (borrowed from the variables; "." when no home) |
| `localAppData/roamingAppData/xdgData/xdgConfig(alloc) ![]const u8` | `local_app_data/roaming_app_data/xdg_data/xdg_config(alloc) -> String` (cannot fail; the caller frees) |
| `std.process.Environ.Map.init(a)` / `.put(k, v)` / `.get(k)` / `.deinit()` | `EnvironmentVariables v; v.init(a);` / `v.set(k, v)` / `v.get(k) -> String?` (empty values returned as "") / `v.free()` |
| `Environ.createMap(init.environ, a)` (main, overlay) | `env::process_environment_variables(a)` (returns the set by value; `free()` it) |

Extra: `env::wtf16_to_wtf8(alloc, Char16[])` (Zig's `wtf16LeToWtf8Alloc`: unpaired surrogates kept as 3 bytes).

## Differences from Zig
- Windows variable names ignore case for A-Z/a-z only. Zig's map folded case with Windows' full UTF-16 upper-case
  table; names whose only case difference is in a non-ASCII letter (never seen in practice: every name the program
  asks for is ASCII) are told apart here.
- `EnvironmentVariables` is a hash map, so it has no insertion order (Zig's was an array hash map; the program never
  iterates it).
- Running out of memory panics (C3 allocators), so the folder functions return a plain `String`.

## Gotchas
- **Inside a file that imports both `goggles::platform::env` and `std::os::env`, `env::` is ambiguous only for names
  both define;** the test file (test/platform/env_test.c3) imports both and uses `env::NOT_SET`, `env::tget_var` and
  `std::core::env::WIN32` without trouble. Inside env.c3 itself OS checks go through `goggles::platform::host`
  (`host::HOST_SYSTEM`) and `@feat(WIN32)`.
- Tests build their own `EnvironmentVariables` (as Zig's tests built a Map) and put a `ProgramEnvironment` over it.
- Methods cannot be `@private`/`@local` in C3 0.8.6 (warning "modifiers are ignored"): private helpers are plain
  `@local` functions taking the struct pointer.
