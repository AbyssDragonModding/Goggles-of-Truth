# goggles::overlay::platform::windows::winmm_proxy (row 126): src/overlay/platform/windows/winmm_proxy.zig -> src/overlay/platform/windows/winmm_proxy.c3

winmm.dll, the overlay's loader. "Install to game" puts it next to the game. It passes every winmm call to Windows' own
winmm.dll (System32) with a jump through `goggles_winmm_forwarded_function_addresses`. When the goggles_overlay folder
with the layer manifest is next to it, it also sets VK_ADD_LAYER_PATH and VK_INSTANCE_LAYERS for the game's process,
so the Vulkan loader loads the overlay layer.

## Building it

A separate DLL, as in Zig (`build.zig`: `addLibrary(.{ .name = "winmm", .linkage = .dynamic })`). Its target is in
`project.json`:

- `c3c build winmm` writes `build/overlay/winmm.dll` (and `winmm.lib`, sent there with `/IMPLIB`; without that the
  linker drops it in the folder c3c runs in).
- `sources-override`: only this file. No Raven and no zstd. `target` is `windows-x64`, built at `O3` with no debug info.
- The feature `GOGGLES_WINMM_PROXY_DLL` turns on the file's second module section (`@feat(GOGGLES_WINMM_PROXY_DLL)`).
  That section holds the exported marker and address table, `DllMain` and the 180 naked jump stubs. It also has a
  `$assert` for Windows x64.
- The first section (`@feat(WIN32)`) holds the names and the helpers. It is also in the randomizer's program and its
  tests. That program exports no winmm names (checked with llvm-readobj).
- `windef: winmm_proxy.def` lists every export at the ordinal it has in the Zig-built winmm.dll. The Zig DLL also
  exported Zig's start-up and TLS symbols (`DllMainCRTStartup` at 3, `__xl_a`, `__xl_z`, `_tls_*` at 13-18). Those
  are not part of the proxy, so their ordinals stay unused. With a .def file, `DllMain` (`@export` so the CRT's DLL
  entry finds it) is not exported.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `forwarded_function_names` | `FORWARDED_FUNCTION_NAMES` (`ZString[180]`, same order) |
| `goggles_overlay_loader_marker` (`[27:0]u8`, exported) | the same exported symbol, `char[28]` with the closing 0; its text is `LOADER_MARKER` |
| `goggles_winmm_forwarded_function_addresses` | the same exported symbol, `usz[180]` |
| `ForwardingStub(index).jumpToWindowsFunction`, `@export`ed as the name | `forward_<Name>()`, `@naked @export("<Name>")`, body `asm("jmpq *goggles_winmm_forwarded_function_addresses+<8*index>(%rip)")` (the same AT&T text Zig gives LLVM) |
| `DllMain` | `dll_main`, `@export("DllMain")` |
| `loadWindowsFunctions()` | `load_windows_functions(usz[] addresses)` |
| `enableOverlayLayer(lib)` | `enable_overlay_layer(void*)`, which calls `enable_overlay_layer_beside(Char16[] module_path)` |
| `environmentListHolds`, `addToEnvironmentList`, `appendUtf16` | `environment_list_holds`, `add_to_environment_list`, `append_utf16(Utf16Buffer*, usz*, Char16[])` |
| `splitScalar` + `eql` | `list_holds_entry(Char16[] list, Char16[] entry)`. Empty entries count, as in Zig |
| `max_path_units`, `overlay_folder_name`, `layer_manifest_name`, `layer_name` | `MAX_PATH_UNITS` (4096), `OVERLAY_FOLDER_NAME`, `LAYER_MANIFEST_NAME`, `LAYER_NAME` (`@char16`) |

## Differences from Zig

- None in behaviour. `enable_overlay_layer` is split in two so the tests can run the second half on a folder of their
  own. The calls happen in the same order.
- Both DLLs were checked from a throwaway program, never a game (the scripts are in the side-session notes folder):
  - `winmm_proxy-compare-dlls.py`: the 182 exports are at the same ordinals in both, and the 180 stubs are the same
    6-byte `jmp` through the same table slot.
  - `winmm_proxy-load-check.c3`: loading either DLL gives the same VK_ADD_LAYER_PATH and VK_INSTANCE_LAYERS, with and
    without the layer already named. `mmsystemGetVersion` and `timeGetTime` reach Windows' winmm, and the marker is
    found.
- The C3 DLL is 95 KB (the C3 runtime); Zig's is 224 KB.

## Tests

`test/overlay/platform/windows/winmm_proxy_test.c3` (Windows only):

- the names: 180 of them, none twice;
- each stub in the source (read with `$embed`) has the right name and table slot, and there are no other stubs;
- winmm_proxy.def against the names and Zig's ordinals;
- `list_holds_entry` against Zig's `splitScalar` cases;
- `append_utf16` at its limit;
- `environment_list_holds` and `add_to_environment_list` on a variable of the test's own;
- `enable_overlay_layer_beside` on a temporary game folder, with and without the manifest, and with `/` separators.
  The test puts VK_* back afterwards.

The DLL is never loaded by the tests. Zig has no tests for this file.

## Gotchas

- `@if` on a module line is deprecated in C3 0.8.6: use `@feat(NAME)`. It takes feature names only, no `&&`; put any
  other condition in a `$assert`.
- `module` is a keyword: it cannot be a parameter name.
- One file can hold two sections of the same module with different `@feat`. `@local` declarations are shared by both.
- `$embed` paths are relative to the file that embeds.
- Functions with mixed-case names (`forward_PlaySound`) are allowed.
