# archipelago.c3l

The Archipelago client for the randomizer window (Debug and Release builds): `extern fn` declarations (`src/archipelago_c.c3`,
module `archipelago::c`) for the small C API of `src/platform/archipelago/goggles_archipelago.h`, and the prebuilt
libraries it calls (`linked-libs/<platform>/`).

- `windows-x64/goggles_archipelago.dll` (+ `.lib`), `linux-x64/libgoggles_archipelago.so`: the C wrapper, from
  `src/platform/archipelago/goggles_archipelago.cpp`.
- `windows-x64/APCpp.dll`, `linux-x64/libAPCpp.so`: APCpp (vendor/apcpp, LGPL-2.1), unmodified, as its own library
  so it can be replaced. It carries IXWebSocket, jsoncpp, zlib and mbedTLS (THIRD_PARTY.md).

Rebuild both from source with `c3c compile-run --output-dir build scripts/build_archipelago.c3`, on the platform to
build for. Windows x64 needs CMake, Ninja and LLVM's clang-cl / clang++ / lld-link, with Visual Studio's C++ tools.
Linux x64 (or WSL) needs only gcc, g++ and tar; its libraries need only glibc 2.38 or newer (libstdc++ is linked in)
and find each other, and the programs find them, next to the program (rpath `$ORIGIN`). The other platforms list no
libraries yet, and the tab says Archipelago isn't available there.

project.json's `debug` and `release` targets (the window, with the GOGGLES_ARCHIPELAGO feature) and the Windows
in-game overlay depend on this library; the launchers and the command line never include it.
