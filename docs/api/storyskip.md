# goggles::generator::storyskip (row 89, src/generator/storyskip.zig): notes for patches and generator

`import goggles::generator::storyskip;` Skip Cutscenes (setting key `skip_story_scenes`): the story scenes a quest
flow plays (EventTransition) are replaced by what they leave behind (their flags, a fade-in, their one item), the
first trip to adult goes straight from the Master Sword to Rauru, the area intros whose arrival advances a quest are
skipped the same way, and Sheik's Requiem of Spirit scene is cut down to its effects. Tests:
`test/generator/storyskip_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `PatchError!T` | `T?` with `patchset::NOT_AS_EXPECTED` (message on the `Progress`), `bytes::INVALID_DATA`, `world::GAME_FILES` |
| `SkipList{flow, scenes, song_lessons = false}` | `SkipList{String flow; String[] scenes; bool song_lessons}` (zeroed `song_lessons` = Zig's default) |
| `skips`, `area_skips`, `area_standalone`, `standalone_song_scenes` | `SKIPS`, `AREA_SKIPS`, `AREA_STANDALONE`, `STANDALONE_SONG_SCENES` (same lists, same order) |
| `flowRel(a, name)` | `flow_rel(a, name)` -> `String` ("Event/EventFlow/<name>.bfevfl.zs") |
| `ChangedFlow{name, flowchart}` | same |
| `updateEventInfo(a, world, patches, changed, progress)` | `update_event_info(Allocator, World*, PatchSet*, ChangedFlow[], Progress*)` -> `String[]?` (the row ids changed) |
| `patchStoryScenes(world, patches, progress, list, label, area_intro)` | `patch_story_scenes(World*, PatchSet*, Progress*, SkipList[], String, bool)` -> `void?` |
| `patchFirstTripToAdult(world, patches, progress)` | `patch_first_trip_to_adult(...)` -> `void?` |
| `patchStandaloneSongScenes(world, patches, progress)` | `patch_standalone_song_scenes(...)` -> `void?` |
| `patchAreaIntros(world, patches, progress)` | `patch_area_intros(...)` -> `void?` |
| private helpers the Zig tests use (`isPresentation`, `isDroppedLineOnlyCall`, `withoutOtherSongsOwnedFlags`, `sendSceneActorsOffstage`, `firstPullStraightToAdult`, `isBancChangeTo`, `setFlagParams`) | public: `is_presentation`, `is_dropped_line_only_call`, `without_other_songs_owned_flags`, `send_scene_actors_offstage`, `first_pull_straight_to_adult`, `is_banc_change_to`, `set_flag_params`; constants `FIRST_PULL_DRAW_ENTRY`, `MEET_GANONDORF_BOOT`, `MEET_RAURU_BOOT`, `GO_OFFSTAGE_ACTION` |

The order patches.zig uses (each followed by `patches.end_step()`): `patch_story_scenes(world, &patches, progress,
storyskip::SKIPS, "Skip Cutscenes", false)`, `patch_standalone_song_scenes`, `patch_first_trip_to_adult`, then
`patch_area_intros`. The Ocarina hand-overs (ocarina_handover) call `update_event_info` with their changed flows.

Zig's `catch |err| switch (err) { error.NotAsExpected, error.InvalidData => warn, else => return err }` is kept inside
the `patch_*` functions: a refused flow only logs a warning (with `progress.failure_message()`); `GAME_FILES` and the
gamedata probe's faults pass through.

## Memory

Everything lives in `patches.allocator` (the step's scratch arena) and is never freed piece by piece, as in Zig.
Strings handed to `update_event_info` (`ChangedFlow`) and the scene names in the lists are stored in the RSDB tree and
the flows as given: they must outlive the step.

## Differences from Zig

- **None in the bytes or the log.** A throwaway Zig program built from the frozen sources
  (`storyskip-parity-harness.zig` in the thread's notes) ran on the extracted romfs: the four steps in patches.zig's
  order, all four again on the same patch set (every scene "kept: not played", the Requiem and first trip refused),
  the first trip, the area intros and the Requiem alone, and every scene every game flow plays (EventTransition, 94
  flows, half with song lessons allowed) skipped as story scenes and as area intros, which reaches nearly every
  refusal of `scene_effects`. 466 lines, 61290 bytes, FNV-1a 0x98e62d64f084cd3a; the C3 test
  `the_romfs_scenarios_come_out_as_zigs` makes the same output.
- Optionals: `first_fade`'s null is `evfl::NOT_FOUND`, `read_table`'s null is `evfl::NOT_FOUND`, the standalone
  scene's null gift is a null String, and a gift call without an `ActorName` is kept as an empty String (Zig kept
  null; both are refused as "hands over more than one item").
