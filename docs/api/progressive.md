# goggles::logic::progressive (row 41): src/logic/progressive.zig -> src/logic/progressive.c3

Progressive item lines ("Progressive Hookshot"): their item-pool keys, spoiler-log names, tiers (lowest first) and the
ground-pickup item each line uses. No project imports.

## Zig -> C3 names

| Zig | C3 |
| :-- | :-- |
| `Tier { key, pouch_actor }` | `Tier { String key; String pouch_actor; }` |
| `Chain { key, display_name, tiers, ground_pickup_item, ground_pickup_model }` | `Chain` (same fields; `tiers` is `Tier[]`) |
| `chain.chestFallbackTier()` | `chain.chest_fallback_tier() -> Tier*` |
| `chain.chestNeedsOneCopy()` | `chain.chest_needs_one_copy() -> bool` |
| `chains` (`[_]Chain`, 8 lines) | `progressive::chains` (`Chain[8]` global) |
| `chainOfGroundPickupItem(actor) ?*const Chain` | `chain_of_ground_pickup_item(String) -> Chain*` (null if none) |
| `chainOfProgressiveItem(key)` | `chain_of_progressive_item(String) -> Chain*` (null if none) |
| `chainOfTierItem(key)` | `chain_of_tier_item(String) -> Chain*` (null if none) |

Order of `chains` (same as Zig): Ocarina, Hookshot, Strength, Scale, Wallet, BombBag, BulletBag, Quiver.

## Differences from Zig

- None in data or behavior. `test/logic/progressive_test.c3` ports both Zig tests and pins every line's key, display
  name, pickup item and model, and every tier key and pouch actor, in order.
- `chains` and the tier arrays are mutable globals, not constants: C3 constants can't be addressed, and the lookups
  return pointers into the table as Zig's `*const Chain` does. Nothing writes to them; don't.
- The lookups return a nullable `Chain*` instead of an optional, matching Zig's `?*const Chain`.
- `chest_fallback_tier` has a `@require tiers.len >= 2` contract (Zig would index out of bounds instead).

## Gotchas for later threads

- Lookups compare text (`String ==`), so keys read at run time work (tested with temp copies).
- `display_name` is what the spoiler log prints ("Progressive Strength Upgrade", "Progressive Deku Seed Bag");
  `key` is the item-pool key ("Progressive_Strength", "Progressive_BulletBag").
- The gauntlet tiers' `pouch_actor` is the `Armor_` actor, not `Item_`; the Ocarina's `ground_pickup_model` is
  `Pouch_Ocarina_Fairy`.
