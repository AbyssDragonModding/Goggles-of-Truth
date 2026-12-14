# archipelago.c3l

The Archipelago client for the randomizer window's Debug build: `extern fn` declarations (`src/archipelago_c.c3`,
module `archipelago::c`) for the small C API of `src/platform/archipelago/goggles_archipelago.h`, and the prebuilt
libraries it calls (`linked-libs/<platform>/`).

- `goggles_archipelago.dll` (+ `.lib`): the C wrapper, from `src/platform/archipelago/goggles_archipelago.cpp`.
- `APCpp.dll`: APCpp (vendor/apcpp, LGPL-2.1), unmodified, as its own DLL so it can be replaced. It carries
  IXWebSocket, jsoncpp, zlib and mbedTLS (THIRD_PARTY.md).

Rebuild both from source with `c3c compile-run --output-dir build scripts/build_archipelago.c3` (needs CMake, Ninja
and LLVM's clang-cl / clang++ / lld-link, with Visual Studio's C++ tools). Windows x64 only for now: the other
platforms list no libraries, and the window leaves the Archipelago tab out there.

Only project.json's `debug` target depends on this library (with the GOGGLES_ARCHIPELAGO feature); release builds,
the launchers and the command line never include it.
