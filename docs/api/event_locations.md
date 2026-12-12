# goggles::game::event_locations (row 43, src/game/event_locations.zig): notes for world, fill, great_fairy_rewards, seedchecklist, qol, gamedata

`import goggles::game::event_locations;` The curated reward events (songs, medallions, NPC gifts, minigames, scrubs,
Gold Skulltula rewards) and Dampé's dig spots. The types (`EventLocation`, `NamedEvent`, `Category`, `Special`) are
world's and logic's, as in Zig. Tests: `test/game/event_locations_test.c3`.

## Zig -> C3

| Zig | C3 |
| :-- | :-- |
| `event_locations` (`[_]EventLocation`, 67 entries) | `event_locations::event_locations` (`EventLocation[67]` global; same entries, same order) |
| `DampeDigSpot{name, soil, dug_flag}` | same |
| `dampe_dig_spots` (10) | `event_locations::dampe_dig_spots` (`DampeDigSpot[10]` global) |
| `dampe_tour_location` | `event_locations::DAMPE_TOUR_LOCATION` |
| `dampe_dig_spot_vanilla` | `event_locations::DAMPE_DIG_SPOT_VANILLA` |
| `dampeDigSpotNamed(name) ?*const DampeDigSpot` | `dampe_dig_spot_named(name) -> DampeDigSpot*` (null when none) |
| entry fields `.events = &.{ .{ .event, .actor, .price = 40 } }` | `.events = { { .event, .actor, .has_price = true, .price = 40 } }` |
| `.via = "..."` / absent (`null`) | `.via = "..."` / null String |
| `.events` absent (`null`) | empty slice; test with `spec.has_named_events()` |

## Differences from Zig

- None in the data: the C3 table was generated from the Zig source text (names, flows, vanilla actors, categories,
  rules, upgrade flags, `via`, named events and prices, done flags), and the world read with it matches Zig's
  byte for byte (docs/api/world.md).
- The tables are globals, not constants, so callers can take pointers into them (Zig's `&event_locations[i]`); nothing
  writes to them.
- "No named events" is an empty list instead of Zig's null; no entry names an empty list, so nothing changes.
