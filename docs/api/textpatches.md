# goggles::generator::textpatches (row 76, src/generator/textpatches.zig): notes for keyitems, progressive_pickups and patches

`import goggles::generator::textpatches;` Message edits with their flow edits: the Business Scrubs' sale lines, the
Temple of Time altar's bridge status and the medallions menu's line. Tests: `test/generator/textpatches_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `addToArchives(world, patches, messages, new_texts, what, progress) PatchError!usize` | `add_to_archives(World*, PatchSet*, String messages, msbt::NewText[], String what, Progress*) -> usz?` |
| `terminateTexts` (private) | `terminate_texts(Allocator, msbt::NewText[]) -> msbt::NewText[]` (public, for the tests) |
| `Scrub{events: []const []const u8, item_name}` | `Scrub{String[] events; String item_name}` |
| `writeScrubText(world, patches, scrubs, progress) PatchError!usize` | `write_scrub_text(World*, PatchSet*, Scrub[], Progress*) -> usz?` |
| `writeBridgeText(world, patches, st, barren_folders, progress) PatchError!void` | `write_bridge_text(World*, PatchSet*, Settings*, String[] barren_folders, Progress*) -> void?` |
| `bridgeMessage` (private) | `bridge_message(Allocator, Settings*, String[] barren) -> char[]` (public, for the tests) |
| `isDungeonReward(actor)` | `is_dungeon_reward(String) -> bool` |
| `writeStartRewardText(world, patches, start_rewards, progress) PatchError!usize` | `write_start_reward_text(World*, PatchSet*, String[], Progress*) -> usz?` |
| the other private helpers | `@local` twins (`Requirement.flags == null` is `counts_tokens`) |

What it does, as in Zig:

- `add_to_archives`: every `Mals/*.sarc.zs` (in byte order) that holds `messages` gets `new_texts` (plain UTF-8; each
  gets a zero terminator), one language at a time in a `patches.file_arena()`. A non-UTF-8 file logs
  `warning: <archive> <what> text is not UTF-8; skipped for it`. Returns how many archives changed (0 when none holds
  the file: the callers fail on that with `no message archive holds <messages>`).
- `write_scrub_text`: label `Rando_Scrub_<events[0]>`, the USen `Enemy_Scrub_Business_Heart_01` line with its Piece
  of Heart swapped for the item name (zero bytes dropped); every purchase event (the last of its name) and its
  progressive copies (`progressive_flows::is_copy_of`) get `SellerMessageId = EventFlowMsg/Enemy_Event:<label>`. The
  flow is checked first: when it fails nothing is written. Logs `Business Scrubs: <n> sale lines name their item (<k>
  languages)`.
- `write_bridge_text`: DoorOfTime's `Check_SpiritStoneBase` inscription paths go on to `RandoBridgeStatus_Talk`
  (`EventFlowMsg/SignboardWood:Rando_BridgeStatus`), with the counting (`gamedata::BRIDGE_STATUS_INTS`) in front of
  it unless the requirement is Vanilla/Open. `barren_folders` are region folders (`World.region_name`), named on a
  second page. Logs `Temple of Time altar: shows the Rainbow Bridge requirement[ and the barren dungeons] (<k>
  languages)`.
- `write_start_reward_text`: `T_Message_00` of `LayoutMsg/ImportantMenu_01.msbt` names the rewards (their
  `<actor>_Name` in `ActorMsg/PouchContent.msbt` of that language, `, ` between) in place of the Kokiri Emerald; none:
  the rest of the line, its first letter a capital. Languages without the files are skipped silently, without the
  line or the Emerald's name with a warning; a reward without a name fails the call.
- Faults: `patchset::NOT_AS_EXPECTED` (with Zig's message on `progress`), `world::GAME_FILES` (no `Mals` folder,
  a missing file), `bytes::INVALID_DATA` (an archive or message file that doesn't parse where Zig used `try`, a
  rebuild that fails). Memory: the step's scratch (`patches.allocator`) or a file arena; nothing is freed piece by
  piece.

## Differences from Zig

- **None in the bytes or the log.** A throwaway Zig program built from the frozen sources ran every public function
  on the romfs (scrubs with a progressive copy and a name with a zero byte, all ten Rainbow Bridge modes with clamped
  Medallion counts and barren dungeons, the altar patched twice, four reward sets, `add_to_archives` with a file no
  archive holds): its 5042-byte output is pinned in the romfs test.
- `message_archives` doesn't sort again: `GameFiles.list_dir` already returns names in byte order, as Zig's sort.
- The GameDataActor actions are asked for (and added to the actor when missing) one statement at a time, in Zig's
  order, since that order shows in the written flow.
