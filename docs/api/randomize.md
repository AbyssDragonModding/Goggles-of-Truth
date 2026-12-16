# goggles::settings::randomize (row 39): src/settings/randomize.zig -> src/settings/randomize.c3

The Random options a seed rolls (each from its own `rng::from_text("random|<what>|<seed key>")` stream) and the
window's Randomize buttons.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Roll` / `Rolled` | `Roll` / `Rolled` (same fields; `rolls` is `Roll[]`) |
| `rollRandomChoices(alloc, *st, seed_key)` | `roll_random_choices(Allocator, Settings*, String seed_key) -> Rolled` |
| `max_random_start_items` | `MAX_RANDOM_START_ITEMS` |
| `Scope` (`.all`, `.tab`, `.group`) | `RandomizeScope` { `kind` (`ALL`, `TAB`, `GROUP`), `tab`, `group` }; build with `scope_all()`, `scope_tab(tab)`, `scope_group(tab, group)` |
| `isRandomizable(*spec)` | `is_randomizable(SettingSpec*)` |
| `randomizeSettings(*st, *rng, scope)` | `randomize_settings(Settings*, Rng*, RandomizeScope) -> usz` |
| `hasRandomizable(scope)` | `has_randomizable(RandomizeScope)` |

## Differences from Zig

- None in behavior: a Zig harness (the reference's own randomize.zig) and the C3 one gave the same rolls, roll texts,
  Randomize-button results and change counts for 600 random settings combinations
  (`test/settings/settings_zig_parity_test.c3` pins them).
- Everything `roll_random_choices` returns (roll texts, the new starting-inventory list) is allocated with the given
  allocator and not freed one by one (use `tmem` or an arena), as in Zig.
- Zig's `std.fmt.parseInt(usize, mode, 10) catch 0` for the "1"–"5" options is `parse_count` (accepts what Zig's
  parseInt accepts: an optional `+`, `_` between digits).
