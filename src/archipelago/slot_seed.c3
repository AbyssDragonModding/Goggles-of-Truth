// An Archipelago slot's seed (docs/ARCHIPELAGO.md, step 5): the randomizer makes the very plan the slot was generated
// from (its seed and settings string, from the room's slot data), and the items the room placed at the slot's
// locations (scouted from the server, platform/archipelago) become the seed's placements, given to the generator
// (generator.Request.given_placements) in place of its own fill.
//
// What each shuffled location gets:
//   - one of this player's own items: that item;
//   - another player's item: a stand-in item of this game (FOREIGN_STAND_INS, the first the spot may hold: the
//     Archipelago item, archipelago/archipelago_item, which gives nothing here), so the check is there to find; the
//     real item goes to its owner when the check is reported (step 6);
//   - a spot the logic never reaches (slot_plan "unreachable", not in Archipelago): the plan's set-aside junk, in
//     location order.
// A refill (arrows, seeds, bombs...) where nothing checks for its container becomes REFILL_FALLBACK, as the
// randomizer's own fill does (Filler.run).
//
// Known gap: a shop shelf given junk or a stand-in sells its normal goods.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::slot_seed @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::slot_plan, goggles::archipelago::world_data, goggles::archipelago::archipelago_item;
import goggles::logic::logic, goggles::game::world, goggles::generator::fill;
import goggles::settings::settings, goggles::settings::table, goggles::platform::longshot;
import std::collections::list, std::collections::map, std::hash::fnv64a;

<* What the server says is at one of this slot's locations. *>
struct Scout
{
	long location_id;
	<* the item's id in its owner's game *>
	long item_id;
	<* the item is this player's own (its owner is this slot) *>
	bool own;
}

<*
 The items that stand in for another player's item, the first one a spot may hold (Plan.allowed): the Archipelago
 item (archipelago/archipelago_item), or a rupee where it can't go.
*>
const String[] FOREIGN_STAND_INS = { archipelago_item::ITEM_KEY, "Rupee_Blue", "Rupee_Green", "Rupee_Red" };

<* The slot's seed, as the room's slot data gives it. *>
struct SlotSeed
{
	String seed;
	String settings_string;
	String locations_hash;
}

<* What `placements_for_scouts` made. *>
struct SlotPlacements
{
	<* per location index: the item, fill::NO_ITEM on unshuffled spots *>
	ItemId[] items_at;
	usz own_items;
	usz stand_ins;
	usz set_aside_junk;
}

<*
 The seed folder's name for the slot's seed `seed` in the room `room` (the room's seed name, from the slot data; ""
 for a room made before the apworld sent it), in mods folder `mods_folder`, in `allocator`: one folder per slot seed
 and room, so the tab finds the slot's saves again (step 6) and never makes a second copy of it, and a new room made
 from the same player file (same seed, other placements) gets a seed of its own. GoT_AP_<seed>_<room code>
 (GoT_AP_<seed> without a room), or the slot's legacy GogglesOfTruth_AP_... folder when only that one is there
 (longshot::seed_folder_name_in).
*>
fn String slot_mod_name(Allocator allocator, String mods_folder, String seed, String room = "") => @pool()
{
	if (room.len == 0) return longshot::seed_folder_name_in(allocator, mods_folder, string::tformat("AP_%s", seed));
	return longshot::seed_folder_name_in(allocator, mods_folder, string::tformat("AP_%s_%s", seed, room_code(tmem, room)));
}

const String ROOM_CODE_LETTERS @local = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const usz ROOM_CODE_LENGTH = 6;

<* A short code for the room `room` (six letters and digits of its name's FNV-1a hash), in `allocator`. *>
fn String room_code(Allocator allocator, String room)
{
	ulong hash = fnv64a::hash(room);
	char[] code = alloc::alloc_array(allocator, char, ROOM_CODE_LENGTH);
	foreach (&letter : code)
	{
		*letter = ROOM_CODE_LETTERS[(usz)(hash % ROOM_CODE_LETTERS.len)];
		hash /= ROOM_CODE_LETTERS.len;
	}
	return (String)code;
}

<* The room's slot isn't this plan: another scan of the game, another release's locations, or missing answers. *>
excuse SLOT_MISMATCH;

<*
 The items at every location of the slot whose plan is `plan` (slot_plan.make_plan of the slot's seed and settings),
 from the server's answers `scouts`, in `allocator`. Faults: SLOT_MISMATCH, with `problem` (in `problem_allocator`)
 saying why: a scouted location or own item the world data doesn't have, an own item the pool has no copy left of, or a
 location of the slot without an answer.
*>
fn SlotPlacements? placements_for_scouts(Allocator allocator, Plan* plan, Scout[] scouts, Allocator problem_allocator,
	String* problem)
{
	World* game_world = plan.world;
	ItemTable* items = &game_world.items;
	usz location_count = (usz)game_world.locations.len();
	SlotPlacements placements = { .items_at = alloc::new_array(allocator, ItemId, (sz)location_count) };
	placements.items_at[..] = fill::NO_ITEM;
	@pool()
	{
		// the world data's ids, back to location indexes and item ids
		HashMap{long, usz} location_by_id;
		location_by_id.tinit();
		foreach (usz index, &location : game_world.locations)
		{
			location_by_id.set(world_data::stable_id(world_data::LOCATION_ID_BASE, location.id), index);
		}
		HashMap{long, ItemId} item_by_id;
		item_by_id.tinit();
		for (usz item = 0; item < (usz)items.count(); item++)
		{
			item_by_id.set(world_data::stable_id(world_data::ITEM_ID_BASE, items.name((ItemId)item)), (ItemId)item);
		}

		bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
		ushort[] copies = alloc::new_array(tmem, ushort, (sz)items.count());
		foreach (item : plan.pool) copies[item]++;
		ushort[] set_aside = slot_plan::set_aside_unreachable_junk(tmem, plan, unreachable, copies);

		foreach (scout : scouts)
		{
			usz? index = location_by_id.get(scout.location_id);
			if (catch index)
			{
				*problem = string::format(problem_allocator, "the room has a location this game doesn't (id %d)",
					scout.location_id);
				return SLOT_MISMATCH~;
			}
			if (!plan.is_shuffled[index] || unreachable[index])
			{
				*problem = string::format(problem_allocator, "the room has \"%s\" as a location, these settings don't",
					plan.location(index).name);
				return SLOT_MISMATCH~;
			}
			ItemId item = fill::NO_ITEM;
			if (scout.own)
			{
				ItemId? own = item_by_id.get(scout.item_id);
				if (catch own)
				{
					*problem = string::format(problem_allocator, "the room placed an item this game doesn't have (id %d)",
						scout.item_id);
					return SLOT_MISMATCH~;
				}
				if (copies[own] == 0)
				{
					*problem = string::format(problem_allocator, "the room placed more of \"%s\" than these settings have",
						items.name(own));
					return SLOT_MISMATCH~;
				}
				copies[own]--;
				item = own;
				placements.own_items++;
			}
			else
			{
				item = stand_in_for(plan, index);
				placements.stand_ins++;
			}
			placements.items_at[index] = refill_or_fallback(plan, index, item);
		}

		// the spots Archipelago doesn't have: the set-aside junk, in location order
		usz next_junk = 0;
		foreach (index : plan.shuffled)
		{
			if (!unreachable[index]) continue;
			while (next_junk < set_aside.len && set_aside[next_junk] == 0) next_junk++;
			if (next_junk == set_aside.len) break;
			set_aside[next_junk]--;
			placements.items_at[index] = refill_or_fallback(plan, index, (ItemId)next_junk);
			placements.set_aside_junk++;
		}

		foreach (index : plan.shuffled)
		{
			if (placements.items_at[index] != fill::NO_ITEM) continue;
			*problem = string::format(problem_allocator, "the room said nothing about \"%s\"",
				plan.location(index).name);
			return SLOT_MISMATCH~;
		}
	};
	return placements;
}

<* The item that stands in for another player's item at shuffled location `index`. *>
fn ItemId stand_in_for(Plan* plan, usz index) @local
{
	ItemTable* items = &plan.world.items;
	foreach (name : FOREIGN_STAND_INS)
	{
		ItemId item = items.intern(name);
		if (plan.allowed(index, item) ?? false) return item;
	}
	// none fits (no spot refuses all three): the first, as the fill would have to
	return items.intern(FOREIGN_STAND_INS[0]);
}

<*
 `item`, or REFILL_FALLBACK when it is a refill and location `index` can't check for its container (Refills Need
 Their Item): the same as the randomizer's own fill.
*>
fn ItemId refill_or_fallback(Plan* plan, usz index, ItemId item) @local
{
	if (!plan.st.flag(REFILL_NEEDS_ITEM)) return item;
	if (fill::refill_container(plan.item_name(item)).ptr == null) return item;
	if (world::chest_can_check_owned(plan.location(index), plan.st.flag(CHEST_SIZE_MATCHES))) return item;
	return plan.world.items.intern(fill::REFILL_FALLBACK);
}
