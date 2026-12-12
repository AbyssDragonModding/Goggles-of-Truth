# goggles::generator::great_fairy_rewards (row 48, src/generator/great_fairy_rewards.zig): notes for patches and gamedata

`import goggles::generator::great_fairy_rewards;` Every seed: each Great Fairy fountain's "already rewarded" check
reads a saved flag of its own (set as its reward scene starts) instead of the vanilla reward's owned flag, and the
Triforce mark (TriForcePoint) lets every Great Fairy appear without Din's Fire. Tests:
`test/generator/great_fairy_rewards_test.c3` (the Zig tests) and `test/generator/flow_rewards_parity_test.c3` (game
flows, shared with ocarina_handover and rewardmenu).

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `GreatFairyFountain{flow_name, vanilla_reward, reward_given_flag}` | same |
| `fountains` (6) | `great_fairy_rewards::FOUNTAINS` (`GreatFairyFountain[6]` constant, same order) |
| `flowPath(a, fountain) error{OutOfMemory}![]const u8` | `flow_path(Allocator, GreatFairyFountain) -> String` (caller frees) |
| `rememberRewardPerFountain(a, data, fountain, progress) PatchError![]u8` | `remember_reward_per_fountain(Allocator, char[] data, GreatFairyFountain, Progress*) -> char[]?` |
| `openEveryFountainWithoutDinsFire(a, data, progress)` | `open_every_fountain_without_dins_fire(Allocator, char[] data, Progress*) -> char[]?` |
| `triforce_mark_flow_name`, `triforce_mark_flow_path` | `TRIFORCE_MARK_FLOW_NAME`, `TRIFORCE_MARK_FLOW_PATH` |
| `recover_entry_point`, `case_true`, `dins_fire_owned_flag` (private) | `RECOVER_ENTRY_POINT`, `CASE_TRUE`, `DINS_FIRE_OWNED_FLAG` (public, for the tests) |
| `leadsToRecoverWhenTrue`, `dinsFireCheckTrueTarget` (`?u16`) | `@local`; the second returns `ushort?` (`evfl::NOT_FOUND`) |

Both patch functions return the new flow's bytes (allocated with the allocator given, as `flows::write_back`), or
`patchset::NOT_AS_EXPECTED` with Zig's failure message on the `Progress`:

- `<flow> is not a readable event flow` / `<flow> has no flowchart`
- `<flow>: reward name too long` (`"IsGet." + vanilla_reward` past Zig's 96-byte buffer)
- `<flow>: expected 1 check of IsGet.<reward> before the healing scene, found <n>`
- `actor GameDataActor not in <flow>`, `<flow> has no reward scene entry`, `<flow>: the reward scene entry is empty`
- `TriForcePoint: expected 1 branch on the fountain leading to a Din's Fire check, found <n> branches and <m> checks`

The patches.zig caller turns a refusal into a warning and leaves the file alone (that caller is not translated yet).

## Differences from Zig

- **None in the bytes.** A throwaway Zig program built from the frozen evfl.zig, flows.zig, Progress.zig and the
  three flow patch modules (stub patchset.zig: a map of decompressed flows) ran the patches on all 914 game flows of
  the extracted romfs (each with its own fountain or fountain `index % 6`, then again on its output), every fountain
  flow with every fountain's reward (6 x 6), plus the ocarina_handover and rewardmenu scenarios: 1116 lines of
  FNV-1a 64 fingerprints and failure messages. `same_results_as_zig_on_the_game_flows` reproduces them exactly
  (skipped without the romfs). In the game, the patch changes exactly the six fountain flows and TriForcePoint.
- The "reward name too long" check is a length test (`6 + len > 96`), where Zig formats into a 96-byte buffer and
  fails when it is full: same cut-off, same message.
- `FOUNTAINS` is a constant array (Zig `pub const fountains`); copy an entry to change it.
