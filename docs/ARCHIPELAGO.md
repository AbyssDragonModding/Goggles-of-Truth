# Archipelago multiworld (Debug builds only, work in progress)

[Archipelago](https://archipelago.gg) (AP) runs one multiworld game across many players' games: each player's items
can be anywhere in anyone's world. This is how the C3 randomizer takes part. Only the window's **Debug** build has it
for now (project.json's `debug` target: the `GOGGLES_ARCHIPELAGO` feature and the `archipelago` library); release
builds, the launchers and `goggles_cli` contain none of it.

## The parts

| Part | Where | What it does |
| --- | --- | --- |
| APCpp | `vendor/apcpp` (LGPL-2.1, unmodified) | The AP network client in C++: WebSocket (ws/wss), the protocol, the data package. Built into its own `APCpp.dll`. |
| C wrapper | `src/platform/archipelago/goggles_archipelago.{h,cpp}` | Turns APCpp's C++ API (std::string, std::function) into a small C API with queues; built into `goggles_archipelago.dll`. |
| C3 binding | `vendor/archipelago.c3l` | `extern fn` for the C API (module `archipelago::c`) and the prebuilt DLLs (`linked-libs/windows-x64`). |
| Platform module | `src/platform/archipelago.c3` | The only C3 code that calls the binding: connect, status, queues, checks, goal, chat. |
| Archipelago tab | `src/ui/archipelago_tab.c3`, `src/ui/pages/archipelago.xml` | ELM model, update and view: server, slot, password, Connect/Disconnect, status, counts, log and chat. |
| Build script | `scripts/build_archipelago.c3` | Rebuilds both DLLs from source (CMake + Ninja + clang-cl for APCpp, clang++ for the wrapper). |

The DLLs are kept prebuilt in git (as Raven's are), so `c3c build` needs no CMake. They must sit next to the Debug
program and the test runner: `scripts/copy_raven_libs.c3` (and `scripts/build_all.c3`) copy them into debug folders.
Windows x64 only for now; on other platforms the tab says Archipelago isn't available.

The game's name on the AP server is `OoT Remake Goggles of Truth` (`archipelago::GAME_NAME`), not OotrR's
`OoT Remake`, so both worlds can be installed in one Archipelago.

## The plan (chosen 2026-12-13: option A)

AP generates a multiworld by running each game's world, written in Python (an `.apworld`), and places every
item itself. So the randomizer's own fill doesn't place items in an AP seed; AP does, with our logic:

1. **Connection (done):** the tab connects a slot, shows the server's log and counts what it sends.
2. **Export:** `goggles_cli ap-export` writes the world as data: the items and locations with stable AP ids, the
   settings as AP options, and the access rules of `src/logic/logic.c3` in a small rule format.
3. **apworld:** a thin Python world (`apworld/`) that reads that data (packed inside the `.apworld`) and evaluates the
   rules. Our logic stays the only source of truth: the Python side has no rules of its own.
4. **Player settings:** the tab exports the window's current settings as the player's AP options file (.yaml).
5. **Seed from the slot:** after AP generates, the window reads the slot's placements (slot data and location
   scouts) and makes the seed with them, as a test plan's `[place]` does. Another player's item becomes an
   "Archipelago item" that says whose it is.
6. **Checks:** read from the game's save when it writes it (the Checklist tab's Track save code) and sent as
   LocationChecks; the goal is sent when Ganon falls.
7. **Items into the game:** written into the running game's memory, as OotrR's client does for Longshot (Windows
   process memory); this needs its own research. The fallback is writing them into the save between sessions.

Normal seeds never change: `logic_version` stays, and every step is checked with a seed made before and after.
