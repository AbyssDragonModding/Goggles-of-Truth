# goggles::generator::faststart (row 69, src/generator/faststart.zig): notes for patches, teststart and fill

`import goggles::generator::faststart;` Event-flow edits that shorten the start of the game and chest openings: skip
the opening movie, start a new game outside the Kokiri Shop, give start items through the opening, count the Great
Deku Tree's talk as done after Mido's clear, chests without cutscene, and Epona's Song without the race. Tests:
`test/generator/faststart_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `openingWithoutMovie(a, data, progress)` | `opening_without_movie(Allocator, char[] data, Progress*) -> char[]?` |
| `startOutside(a, data, progress)` | `start_outside(Allocator, char[] data, Progress*) -> char[]?` |
| `giveAtStart(a, data, actors, gifts, progress)` | `give_at_start(Allocator, char[] data, String[] actors, String[] gifts, Progress*) -> char[]?` |
| `completeDekuMeeting(a, data, progress)` | `complete_deku_meeting(Allocator, char[] data, Progress*) -> char[]?` |
| `quickChest(a, data, progress)` | `quick_chest(Allocator, char[] data, Progress*) -> char[]?` |
| `eponaWithoutRace(a, data, progress)` | `epona_without_race(Allocator, char[] data, Progress*) -> char[]?` |
| `opening_flow`, `start_item_flow` | `OPENING_FLOW`, `START_ITEM_FLOW` (the same path) |
| `gift_flow`, `gift_entry` | `GIFT_FLOW`, `GIFT_ENTRY` |
| `start_by_event` | `START_BY_EVENT` (`String[*]`: the two ocarinas) |
| `mido_flow`, `chest_flow`, `epona_song_flow` | `MIDO_FLOW`, `CHEST_FLOW`, `EPONA_SONG_FLOW` |

`data` is the decompressed flow (`patches.read(rel).data`); the result is the new decompressed flow, for
`patches.emit_zs(rel, original, new_bytes)`.

Faults, as Zig's `PatchError`:

- `bytes::INVALID_DATA`: `data` is not an event flow (from `evfl::read`, with no Progress message, as in Zig).
- `patchset::NOT_AS_EXPECTED`: the flow is not the one the edit knows, with Zig's message on the Progress
  (`progress.failure_message()`), for example `the opening's start is not the expected movie + load check`,
  `start items already added`, `unexpected big chest steps`. Running an edit again on its own result is refused
  (except `give_at_start` with no items and no gifts, which changes nothing and can run again).

patches.zig turns both into SettingFailed with `<what>: <rel> is not as expected in this romfs (<message>)`.

## Behavior worth knowing

- Order of the opening's edits (patches.zig): `opening_without_movie` (Skip Opening Movie, or an adult start in
  place), then `start_outside` (every seed), both in the flow-edit step; `give_at_start` later, on the latest version.
- `give_at_start` chains, before the opening's autosave: `RandoStartItem0..` (pouch adds of `actors`, in order),
  then `RandoStartGift0..` (sub flow calls `GetPouchContent:GetPouchContentByActorName`, one per `gifts` entry, in
  order), then the autosave. It adds PouchSystemActor (modelled on GameSystemActor's parameters) when the flow has
  none, and lists the new calls in every entry point that reaches them (`flows::list_reached_calls`). teststart finds
  these runs by their names.
- The names in `actors` and `gifts` are stored in the flow as given (not copied): they must outlive the document.
- `start_outside` positions are the `float` of the `double` sums (spawn + Navi's offset), as Zig's `@floatCast`.

## Memory

Nothing is freed piece by piece (as in Zig): pass the step's scratch allocator (`patches.allocator`) or a
`patches.file_arena()`. The document, the new events and parameters, and the written bytes all come from it.

## Differences from Zig

- **None in the bytes or messages.** A throwaway Zig program built from the frozen faststart.zig, flows.zig,
  evfl.zig, bytes.zig and Progress.zig (with a stub `PatchError` for patchset.zig) ran every edit (`give_at_start`
  with four item/gift lists) on each of the 914 game flows, each successful edit again on its result, the opening's
  chain as patches.zig runs it, and 726 mutated copies of the four target flows (an event's next cut, parameters
  dropped, a switch's first case dropped, an entry point moved): 1640 lines of output (length and FNV-1a 64 of each
  written flow, or the fault and message). `same_results_as_zig_on_every_game_flow` reads the extracted romfs,
  matches all 1640 lines (count and fingerprint) and the successful results on the game's own flows one by one; it
  is skipped when the romfs is missing. Set `GOGGLES_FASTSTART_DUMP=<file>` to write its lines.
- Zig's `.?` unwraps that cannot fail (the EventWait index after the check that the actor has it, an action event's
  next, PouchSystemActor's action index after adding the actor, case 0 of the check just found) are `!!`, each with
  a comment saying why it holds.
- Zig compares an optional `next()` with an index in `start_outside`; C3 compares `next() ?? NONE`, which is the
  same since the compared indices are never NONE.
