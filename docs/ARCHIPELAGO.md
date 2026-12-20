# Archipelago multiworld (experimental)

[Archipelago](https://archipelago.gg) (AP) runs one multiworld game across many players' games: each player's items
can be anywhere in anyone's world. This is how the C3 randomizer takes part. The window's **Debug** and **Release** builds
have it, as a tab of its own marked Experimental (project.json's `debug` and `release` targets: the
`GOGGLES_ARCHIPELAGO` feature and the `archipelago` library; Debug-only until the first in-game multiworld tests
passed). The launchers and `goggles_cli` contain none of it.

## The parts

| Part | Where | What it does |
| --- | --- | --- |
| APCpp | `vendor/apcpp` (LGPL-2.1, unmodified) | The AP network client in C++: WebSocket (ws/wss), the protocol, the data package. Built into its own `APCpp.dll` / `libAPCpp.so`. |
| C wrapper | `src/platform/archipelago/goggles_archipelago.{h,cpp}` | Turns APCpp's C++ API (std::string, std::function) into a small C API with queues; built into `goggles_archipelago.dll` / `libgoggles_archipelago.so`. |
| C3 binding | `vendor/archipelago.c3l` | `extern fn` for the C API (module `archipelago::c`) and the prebuilt libraries (`linked-libs/windows-x64`, `linked-libs/linux-x64`). |
| Platform module | `src/platform/archipelago.c3` | The only C3 code that calls the binding: connect, status, queues, checks, goal, chat. |
| Archipelago tab | `src/ui/archipelago_tab.c3`, `src/ui/pages/archipelago.xml` | ELM model, update and view, as three steps (see "Playing" below): Make Player File and Install Into Archipelago; Join Room, which gets the slot's seed ready by itself; and the Server, Seed and Game lights. Also the counts, the log and chat, and Export World Data for developers. |
| apworld package | `src/archipelago/apworld_package.c3` | Packs the apworld's Python files (built into the program) and a world data file into `goggles_of_truth.apworld`, a stored zip. |
| Archipelago install | `src/platform/archipelago_install.c3` | Finds the Archipelago on this computer (`%ProgramData%\Archipelago`, `~/.local/share/Archipelago` (the Linux AppImage), `~/Archipelago`, or `$ARCHIPELAGO_FOLDER`) and puts the .apworld into its `custom_worlds` and a player file into its `Players`. |
| Rules as data | `src/archipelago/rules.c3` | The rules of `src/logic/logic.c3` written once more as expression trees, function by function. |
| World data | `src/archipelago/world_data.c3` | Writes the items, locations (with their rule), options and named rules as `world_data.json`. |
| Slot plan | `src/archipelago/slot_plan.c3` | A player's Plan (generator/fill.c3) as data: shuffled and excluded locations, pool, starting items, the logic's options, the spots the logic never reaches, and what each spot may not hold. |
| Game memory | `src/platform/game_memory.c3`, `game_memory_windows.c3` | The running game's GameData Bools, read and written in Longshot's memory (Windows). |
| Save checks | `src/archipelago/save_checks.c3` | The slot's locations a game save shows done (the Checklist's Track save test), for sending to the room. |
| Mailbox | `src/archipelago/mailbox.c3` | A slot seed's side of receiving items: flags, hand-over events, the dispatcher's event rows, the MainUpdate watcher, the goal flag (`Request.remote_items`). |
| Delivery | `src/archipelago/delivery.c3` | Which mailbox records the room has sent, and the courier that hands them to the running game through its flags. |
| Slot seed | `src/archipelago/slot_seed.c3` | The room's scouted items as every shuffled location's item, for the generator (`Request.given_placements`). |
| Archipelago item | `src/archipelago/archipelago_item.c3`, `item_model.c3`, `src/formats/{fbx,bfres_mesh,bc4}.c3` | The item lying where another player's item is: the artist's model (`models/`), made once into `assets/archipelago_item.bin` by `scripts/import_archipelago_model.c3`, put into a copy of the Ocarina of Time's model by each slot seed. |
| apworld | `apworld/goggles_of_truth` | The thin Python world: reads the world data and the slot plan, evaluates the rule trees. No rules or settings of its own. |
| apworld packer | `scripts/build_apworld.c3` | For developers: packs the apworld files on disk and a world data file into `build/archipelago/goggles_of_truth.apworld` (with `apworld_package.c3`). |
| Build script | `scripts/build_archipelago.c3` | Rebuilds both libraries from source for the platform it runs on. Windows: CMake + Ninja + clang-cl for APCpp, clang++ for the wrapper. Linux: gcc and g++ only (APCpp's sources and its bundled zlib, jsoncpp, IXWebSocket and mbedTLS compiled directly, libstdc++ linked in), so the libraries need nothing but glibc 2.38 or newer. |

The libraries are kept prebuilt in git (as Raven's are), so `c3c build` needs no CMake or C++ compiler. They must sit
next to the window and the test runner. On Windows those copy them there from the project when they start
(`src/platform/runtime_libraries.c3`); on Linux the programs find them next to themselves or, run from the project, in
`vendor/archipelago.c3l/linked-libs/linux-x64` (rpath, as Raven's). `scripts/build_all.c3`,
`scripts/copy_raven_libs.c3` and `scripts/build_release.sh` / `.ps1` put them in the debug and release folders, so a
release download has them next to the program.
Windows x64 and Linux x64 for now; on other platforms the tab says Archipelago isn't available. On Linux the tab joins
the room, but handing items to the running game is Windows only (it reads the emulator's memory).

The game's name on the AP server is `OoT Remake Goggles of Truth` (`archipelago::GAME_NAME`), not OotrR's
`OoT Remake`, so both worlds can be installed in one Archipelago.

## Playing (the tab's three steps, then the overlay)

1. **Your player file.** Type your slot name and choose your settings on the main tab, then press **Make Player
   File**: it writes `<slot name>.yaml` and `goggles_of_truth.apworld` into the `archipelago` folder next to the
   program. Joining someone else's room: send the host both files. Hosting it yourself: press **Install Into
   Archipelago**, which puts them into the Archipelago on this computer (its `custom_worlds` and `Players` folders),
   then generate and host the room with Archipelago.
2. **Join the room.** Paste the room's address (its `/connect` line works too), give the password if it has one, and
   press **Join Room**. The first time, the tab makes your seed from the room by itself (it asks the room what is at
   each of your locations, then the window makes the seed, a few seconds); after that it uses that seed again. The
   seed goes into the game chosen on the main tab (its output folder, which Auto Detect sets: Longshot, a Longshot
   Nightly profile, Triforce, Fritchii or Lichii) and is switched on there, the other seeds switched off. **Install
   Seed to Game** copies it into another game chosen there after joining. The server and slot name are remembered in
   `archipelago/last_room.toml`; the password is not.
3. **Play.** Start the game. The Server, Seed and Game lights say where each stands. While the window is open and
   joined, checks go to the room when the game saves (every game), and items other players find arrive in the game
   (Longshot and the other PC ports only, for now: the courier reads the game's memory). The in-game overlay's
   **Archipelago** window shows the server log: the tab writes its last 100 lines to `archipelago_log.txt` in the
   seed's folder, one per line as `<kind><TAB><text>` (`src/core/archipelago_log.c3`), which the overlay reads when it
   changes (`src/overlay/overlay_model.c3`) and colours by kind: items others found for you (gold), items you found
   for others (blue), your own (green), chat, hints, the server, errors (red). Its switches hide items, other
   players' items, chat or the server's lines; errors always show. The kinds come from the C wrapper (API version 3:
   `goggles_ap_next_log_line` gives each line's `goggles_ap_log_kind`).
4. **Playing without the window.** The in-game overlay can join the room itself (the bar's **Connect**, F9;
   `src/overlay/overlay_archipelago.c3`), so the window can be closed while playing. It needs step 2 done once in
   the window first, for that room: the seed made and switched on in the game, with the slot's locations in its
   folder (`archipelago_locations.tsv`, written when the window makes the slot's seed: the overlay can't work them
   out from the game), and `archipelago/last_room.toml` with the server and slot name (written when the window
   joins). The overlay may change the server address (and saves it), never the slot name. With a seed that isn't a
   slot seed (no locations file) the bar shows no Connect at all; with no room remembered it says to join the room
   once in the window's Archipelago tab. The window and the overlay never join as the same slot at once
   (`src/platform/archipelago_slot_lock.c3`).

## The tracker in a slot seed

The Checklist tab and the in-game overlay track a slot seed like any other (`src/core/seedchecklist_archipelago.c3`):

- **Whose items are at your checks.** When the tab makes the seed, the scouts' answers (the C wrapper gives each
  answer's owner name too) go into `archipelago_items.tsv` in the seed's folder: for each location holding another
  player's item, that player and the item's name; and each record of your items other players hold, with the item's
  name in this game. A done check shows "→ Master Sword (for Malon)" (blue in the overlay) instead of the
  Archipelago item. The seed itself keeps the stand-in, so another player's item never counts on your tracker. A
  dungeon's keys or Pieces of Heart in other worlds still count toward the tracker's highest level.
- **What the room says.** Once a second while joined, the tab sends the Checklist (`ARCHIPELAGO_ROOM_CHANGED`) this
  slot's locations the room has as checked (and those sent from the saves) and the records other players have sent
  (`delivery::sent_records`). Checks are marked done (never unmarked; this player's own item steps the tracker as
  Track save does), and each record sent steps its item's tracker button up once. The records counted are kept in
  `checklist.toml`'s `[archipelago] received`, so each counts once whoever writes the file next (the window or the
  overlay); a seed that isn't a slot seed never gets the section. When the Checklist tab shows another seed, the
  slot seed's `checklist.toml` is read, marked and written, so the overlay follows it all the same.
- **Known gap:** a slot seed made before this (no `archipelago_items.tsv`) still shows the Archipelago item at other
  players' checks and counts no received items; make the room's seed again (a new room) for the tracker.

## The plan (chosen 2026-12-13: option A)

AP generates a multiworld by running each game's world, written in Python (an `.apworld`), and places every
item itself. So the randomizer's own fill doesn't place items in an AP seed; AP does, with our logic:

1. **Connection (done):** the tab connects a slot, shows the server's log and counts what it sends.
2. **Export (done):** the tab's Export World Data writes `archipelago/world_data.json` next to the program: the items
   and locations with stable AP ids, the options the logic reads, and the access rules in a small rule format (the
   format is at the top of `src/archipelago/world_data.c3`). It is in the window, not in `goggles_cli`. See "The rules as data" below.
3. **apworld (done; generates with Archipelago 0.6.7):** a thin Python world (`apworld/goggles_of_truth`) that reads
   that data (packed inside the `.apworld`) and the player's slot plan, and evaluates the rules. Our logic stays the
   only source of truth: the Python side has no rules or settings of its own. See "The apworld" below.
4. **Player settings (done):** the tab's Make Player File writes `archipelago/<slot name>.yaml` next to the
   program: the slot name, and the window's current settings as the slot plan (`slot_plan::slot_plan_json`, with a
   new random seed name each time) in its `slot_plan` option. The room's host puts it in Archipelago's Players folder.
5. **Seed from the slot (done; tested against a local Archipelago 0.6.7 server):** joined, the tab (once by itself,
   when the slot's seed folder isn't there yet) reads the slot data (seed, settings string, locations hash), makes the slot's plan, scouts every location
   (the wrapper's `goggles_ap_scout_locations`, API version 2) and, once every answer is in, has the worker make the
   seed with exactly those items (`Request.given_placements`: the fill doesn't run). Another player's item is
   the Archipelago item (its own model; a rupee where it can't go); it doesn't yet say whose it is. The spots Archipelago
   doesn't have get the plan's set-aside junk.
6. **Checks (done for checks; the goal is not):** while connected, the tab looks at the slot seed's saves once a
   second (its folder is `GoT_AP_<seed>_<room code>`: six letters of the FNV-1a hash of the room's seed name, which
   the apworld sends as `room`, so a new room made from the same player file gets a seed of its own; a room made
   before that has `GoT_AP_<seed>`, or a legacy `GogglesOfTruth_AP_<seed>` one already there, which the seed step
   always uses) and sends every location of the
   slot a save shows done that the room doesn't have yet. The goal isn't sent: the game goes from the credits to the
   title screen, and nothing found in the Ganon event shows a save then; it moves to step 7 (game memory).
7. **Items into the game (started):** a "mailbox" of GameData flags, as OotrR's client does for Longshot (below).
   Done: reading and writing the running game's flags (`platform/game_memory`), and the tab's read-only Check
   Running Game. Still to do: the seed's side (the flags, the watcher, the item-get events, the goal flag) and the
   tab's delivery loop.

Normal seeds never change: `logic_version` stays, and every step is checked with a seed made before and after.

## The rules as data (step 2)

`src/logic/logic.c3` stays as it is: it is the fill's hot path and every seed depends on it. `src/archipelago/rules.c3`
writes the same rules again as trees (all, any, item counts, option tests, named rules), with the same names:
`derived.<name>`, `region.<Region>.<age>`, `region_extra.<Region>.<age>`, `special.<name>` and `fountain.<name>.<age>`.
Option tests (`not`, `if`) only ever read options, so more items never lose a location, as AP's fill expects.

Two tests keep the copy honest. `test/archipelago/rules_test.c3` evaluates every named rule and every kind of
location rule both ways on thousands of random item sets and options. `test/archipelago/world_data_test.c3` writes
them as JSON, parses that back and evaluates it the way the apworld will (a C3 copy of the Python), and does the same
for every location of the real game's file. **A rule changed in `logic.c3` must be changed in `rules.c3` too**, or
those tests fail.

Ids: an item's AP id is `0x47_0000_0000` plus 32 bits of its key's FNV-1a hash, a location's `0x48_0000_0000` plus its
stable id's. They stay the same from one export to the next; two the same is an export error. Names that two items
share (two dungeons' small keys, say) get their item key added in brackets.

The generator's own items (key rings, boss keys, maps and compasses, progressive lines, the Bronze Scale, the Ladder)
are in the file too: the export first makes the plans of the default settings and of every preset, which add them to
the scanned game's item table, and adds the maps, compasses and the Bronze Scale by name.

## The apworld (step 3)

Which locations a seed shuffles, its item pool, what the player starts with and how the Random options came out are
the randomizer's decisions (`fill::plan_init` and the Random rolls before it), and there are many settings behind
them. So the apworld doesn't work them out: the window does, in C3, and hands the result over as the player's **slot
plan** (`src/archipelago/slot_plan.c3`, its format at the top). The world data carries the plan of the default
settings, for a player whose settings file has none.

`slot_plan::make_plan` takes the same steps as `generator.c3` up to `plan_init` (the seed key, the Random options, an
adult start opening the forest), so the seed step 5 makes from the plan's seed and settings string is the seed the
plan describes. **If those steps change in `generator.c3`, change `make_plan` too.**

What the apworld makes of a plan:
- an Archipelago location for every shuffled location the logic can reach, with its rule (excluded ones, and a
  barren dungeon's spots, as excluded locations: nothing that matters goes there). The spots the logic can never
  reach, even with every item (child-only pots in places only adult Link visits, with Potsanity), are left out, as
  Archipelago wants every location reachable; the plan sets aside as many junk items for them
  (`unreachable_junk`), which step 5 puts there, as the randomizer's own fill would;
- an event for every unshuffled location whose item the logic reads, holding "<item> (fixed)", which the rules count
  with the item itself;
- the pool, one item per location (the C3 tests check the counts match for the default settings and every preset),
  and the starting items as precollected items;
- the goal: the `derived.win` rule.
- slot data: the plan's seed and settings string, for step 5.

Not yet: the randomizer's per-location limits (`Plan.allowed`: what shop shelves, Gold Skulltulas and the like may
hold; Item Restrictions; the first Bomb Bag never behind a bombable rock), the hints, and caching the named rules
across calls (each access check works them out again: correct, but slower than it could be).

Tests: `apworld/tests/test_rules.py` (run it with `python apworld/tests/test_rules.py`) reads the world data and the
item sets the C3 tests leave in `build/archipelago` (`world_data.json`, `rule_cases.json`, written by
`test/archipelago/world_data_test.c3`): for 60 random item sets and options, the Python must give logic.c3's answer
for every location. It needs no Archipelago. The world class itself was tried in Archipelago 0.6.7 (2026-12-13): two players with
the default plan generated in about 2 seconds (418 locations), with items crossing between them and a full
playthrough to the goal. Then seven players: the plans of the default settings and of every preset (the C3 tests
leave them as player files in `build/archipelago/players`) and an A Short Hike player, in about 22 seconds, with
items crossing between all of them and no accessibility warning.

Packing: the window's Make Player File and Install Into Archipelago pack it themselves. For developers,
`c3c compile-run -D GOGGLES_ARCHIPELAGO --output-dir build scripts/build_apworld.c3 src/archipelago/apworld_package.c3`
(after `c3c test`, or with the tab's exported file after `--`) writes `build/archipelago/goggles_of_truth.apworld`, for Archipelago's `custom_worlds` folder. The
world data file is not in git: it holds the game's own text (location and item names), made from the player's game.

## The slot's seed (step 5)

`slot_seed::placements_for_scouts` turns the server's answers into an item for every shuffled location: this player's
own item as it is, another player's as a stand-in (`FOREIGN_STAND_INS`, the first the spot may hold), and the
set-aside junk on the spots the logic never reaches. A refill where nothing checks for its container becomes a Blue
Rupee, as the randomizer's own fill does. It refuses a room that isn't this slot's plan (an unknown location or item,
more copies of an item than the pool has, a location without an answer), saying why.

The apworld now also keeps the randomizer's limits (`forbidden` in the slot plan, from `Plan.allowed`): this player's
keys stay in their dungeon, progressive items out of big chests, and so on, so the room's placements are ones the
randomizer would make. A seven-player generation checked all 664 same-player placements against them: none broke one.
Items that only a few of the player's locations may hold (under half: a dungeon's keys, map and compass with those in
their dungeon, songs at song spots) are placed first, in `pre_fill`, fewest spots first, as Archipelago's own worlds
place dungeon items; left to the shared fill they could find all their spots taken ("No more spots to place 1 items":
a one-player room failed so on the Water Temple map). Eleven one-player generations then all succeeded.

`pre_fill` counts as found only the items still to be placed: the pool and the later groups. An earlier group's items
sit at their spots by then, and count once the sweep reaches those spots. (It used to count them as found too, so
two groups could each lean on the other: a player's report (2026-12-15) had the Slingshot locked in a Kokiri Forest
chest only a song reached, and the songs where only the Slingshot reached. With another game in the room, the fill
went on and progression balancing stopped: "Not all required items reachable".)

Every option of every setting: `test/archipelago/every_option_test.c3` (`c3c test`) makes the slot plan of each
option of each setting, on the defaults and on that report's busy settings, plus 12 random mixes (285 plans). For
each one it checks that the items Archipelago collects (start inventory, pool, fixed spots, only the progression
ones) reach the goal and every location the plan keeps, and it leaves the player file in
`build/archipelago/every_option`. `python apworld/tests/generate_every_option.py` then makes an Archipelago seed of
each, on every core, with the installed Archipelago (`--archipelago`, default `C:/ProgramData/Archipelago`). The
apworld it packs from `apworld/goggles_of_truth` and `build/archipelago/world_data.json` goes in `custom_worlds` for
the run, and the one there is put back afterwards. `--with <player file>` adds another game's player to every seed,
`--seeds n` tries n seeds of each, and `--logs <folder>` keeps the output of the seeds that fail. With the fix
(2026-12-15, Archipelago 0.6.8): 570 of 570 seeds with a Bloodborne player, and 850 of 855 alone. Before the fix, 10
of 285 failed with the Bloodborne player, defaults among them.

The 5 that failed alone were all on the busy settings: Archipelago's main fill stopped with "No more spots to place".
The fill places items in reverse, each where the items still to place reach, so the last ones get the fewest spots.
The tokens came among the last, and a key item sat at the 50-token Skulltula House reward (the Forest Temple's Boss
Key, which most of the world waited on). Short of the one token being placed, the fill found 49: the reward and
everything after it fell away, and the 5 spots left open refused tokens. So the apworld's `fill_hook` has the shared
fill place this player's tokens before its other progression items, while every other item still counts as found
(other players' items keep their order). Since then (2026-12-15): 822 of 822 busy seeds alone (`--seeds 6 --only
busy`), 855 of 855 alone over every plan (`--seeds 3`), and 570 of 570 with the Bloodborne player.

The live test (`a_live_rooms_slot_makes_its_seed` in `test/archipelago/slot_seed_test.c3`) runs only when
`GOGGLES_AP_TEST_ROOM` is `address|slot name`: host a room with `ArchipelagoServer.exe --host 127.0.0.1 --port 38999
<the generated .zip>`, then run the test program with `GOGGLES_AP_TEST_ROOM="127.0.0.1:38999|Preset2"` (no `ws://`:
APCpp adds the scheme). Against the seven-player room it scouted all 915 of Preset2's locations, matched the room's
spoiler (296 own items, 619 other players'), and made the seed.

Known gaps: the seed folder can't be rebuilt (its settings.txt names the room in place of test placements, so a
rebuild refuses it); the server also sends this slot's own items (APCpp asks for every item), which step 7 must skip
for items the seed already holds; a shop shelf given junk or a stand-in sells its normal goods. Making the seed on Join Room has been built but not yet tried in the window.

## Checks from the save (step 6)

`save_checks::add_checks_in_save` uses the Checklist's own test (`seedchecklist::save_shows_check_done`): a placed
object gone for good, a chest's opened flag, an event's done flag. The chests and ground items need the scan's placed
objects (the Checklist tab's, from Scan Game); without a scan only the checks with a done flag show. What the room
already has, and what was sent since connecting, is never sent again.

Tested: the save check test (the Checklist's test save: one chest done, found once, nothing without the scan), and
the live test now also sends three checks and waits for the room to say they are checked (the server's log showed
the three items going out, one to another player).

Known gaps: the save loop itself hasn't run against a real save of a slot seed (that needs one played); a Potsanity
pot that comes back is shown only through its item in the Checklist, which this doesn't read; the goal (step 7).

## Items into the game (step 7)

How OotrR does it (MIT; `src/oot_rando/patching/ap_mailbox.py`, `archipelago/receive.py`,
`tracker/live_memory.py`), the plan here too (Clawshot has no Archipelago client; it has an unused receive event):

- **The game's memory:** Longshot keeps the game's memory at host address `0x1000_0000_0000` plus the guest address.
  `GAMEDATA_SLOT` (`0x84C9E180`) leads to the GameDataMgr and its Bool table (`platform/game_memory.c3` has the
  layout). The client only ever writes one Bool's bit. Taken from Hookshot v2.1.0's cheat menu, for the game update
  OotrR targets; `locate` refuses a table without `Sequence_IsChildhood`, so another layout is never written to.
- **The slot data:** the apworld's `fill_slot_data` adds `incoming` (this slot's items in other worlds, as [finder's
  player, finder's location, item id]) and `own_items` (those in its own world, as [location, item id]). The seed step
  turns `incoming` into one mailbox record per item (`Request.remote_items`); the record's key is 12 hex digits of the
  FNV-1a hash of "player|location" (`mailbox::record_key`). Every slot seed gets the mailbox, records or not
  (`Request.is_archipelago_slot`): in a room where nothing of this slot is in another world, the courier would
  otherwise take the game for another seed, and a player's own items given back by `/release` or `!getitem` still
  find the goal flag and the watcher. Received ammo follows the game's own bags: Bombchus with no Bomb Bag add none,
  as a chest's do (**Refills Need Their Item** turns found refills into rupees, not received ones).
- **The seed's side (`mailbox.c3`, done):** per record two saved Bools `RandoAP.Recv.<key>` and `RandoAP.Got.<key>`,
  plus `RandoAP.Pending` and `RandoAP.Goal`. In `Dm_SY_GetInEvent`: an entry `RandoAP_<key>` per record (the ordinary
  item get with the chest's held-up actor; junk added silently with the pick-up window; ocarinas and songs added and
  their get text shown, never held up; progressive items through their tier chain), each ending with `Got = true`, and
  `RandoAP_Dispatch`, which for the record whose `Recv` is set clears it and, if `Got` is false, calls its entry. Its
  `EventSetting` row is copied from `CrumblingGanonCastle_Arrive` and its `GameAnalyzedEventInfo` row from
  `NaviLockOnHint`, with every flow the dispatcher can reach in `SubFlowList`. `Sequence/MainUpdate.module.ainb` gets
  OotrR's seven-node watcher (while `Pending` is set: request `RandoAP_Dispatch` and clear `Pending`). OotrR hangs it
  under the root; here the root's first child is wrapped in a new Simultaneous that runs it and the watcher.
  `Defeat_Ganon`'s Event37 (Ganon's death) is followed by `RandoAP.Goal = true`.
- **The tab's side (`delivery.c3`, done):** APCpp tells only the id of each received item, and the room sends this
  slot's own-world items too. So for each item id, the copies received minus those at checked own locations
  (`own_items`) came from other players, and that many of its records are due. Every 0.5 s the courier takes the
  first due record whose `Got` is false: it sets `Recv`, then `Pending`, and waits for `Got`. After 8 s it signals
  again; after 5 tries it sets the record aside until the next connection. It reads `RandoAP.Goal` and sends the goal
  once. A game without the mailbox flags (another seed) is never written to. An item the server gives with no record
  left (`!getitem`) is not handed over.

Tested: the flag layout on a test memory; the courier against that memory (signal, retry, arrive, set aside, goal,
another seed left alone); the watcher on the game's own MainUpdate; a seed that can receive one of every item kind its
pool holds (every entry, the dispatcher, the rows, the flags, the goal event, all read back from the written files);
a live local room whose slot data makes the seed. **Not tried in the game yet:** whether the watcher, the dispatcher
and each style of hand-over work, and whether the memory layout matches the user's game version. Try Check Running
Game first, then receive an item.

## The Archipelago item

Another player's item lies in a slot seed as the Archipelago item (`Item_Archipelago`, key `Archipelago_Item`), the
first of `FOREIGN_STAND_INS`; a spot that can't hold it gets a rupee as before. Picking it up gives nothing in this
game. It is a key item like the Ladder: the Silver Scale's resting height and animations, a saved IsGet flag, its own
name and get message, no pause-menu button.

Its model is the artist's (`models/ArchipelagoItem.fbx` and its texture maps), turned once into the game's forms by
the importer, and kept in the repo as `assets/archipelago_item.bin`, which the window embeds. Run it again after
changing the model or a map (from the repo's folder, one line):

    c3c compile-run -D GOGGLES_ARCHIPELAGO --output-dir build/import scripts/import_archipelago_model.c3
        src/archipelago/item_model.c3 src/formats/fbx.c3 src/formats/png.c3 src/formats/flate.c3 src/formats/bc1.c3
        src/formats/bc4.c3 src/formats/bntx.c3 src/formats/bfres.c3 src/core/bytes.c3

The importer reads the FBX's first mesh (binary FBX; its own coordinates, Z up, with the logo drawn in the XY plane
facing +Z: in the game it stands upright facing the camera, on y = 0) and resamples the maps to the Ocarina's texture
sizes: albedo BC1 sRGB 768x768, the DirectX-style normal map BC5 512x512, metalness, roughness and AO BC4 512x512,
10 mip levels each. `the_asset_holds_the_artists_mesh` fails when the asset is older than the FBX.

A seed copies the Ocarina of Time's model (one rigid mesh, one material with the same five maps) as model project
`Item_Archipelago` with the artist's mesh in place of the Ocarina's (`bfres_mesh`: a new GPU buffer, the file after it
moved, the relocation table and bounds updated), and the Ocarina's five textures as `Mt_Item_APMultiworld_*` with the
artist's pictures. **In the game** (test plan `test_plans/feature_090_archipelago_item.test.toml`, seed FEAT090APITEM):
it loads and lies on the ground with the artist's model and textures, and picking it up shows "You found an
Archipelago item!" with the logo held up over Link's head, upright and a good size; from a chest too. Not checked
yet: its RSDB model box, which is still the Ocarina's.
