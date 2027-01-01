// A player's slot plan for the Archipelago world (docs/ARCHIPELAGO.md, step 3): what the randomizer's own Plan
// (generator/fill.c3) decides for that player's settings and seed, as data the apworld reads. Archipelago places the
// items, but which locations are shuffled, which items make up the pool, what the player starts with and how the
// Random options came out stay the randomizer's decisions, worked out here in C3, so the Python side has none of
// them. The world data (world_data.c3) carries one for the default settings; step 4 writes the player's own into
// their player settings file.
//
// The JSON (FORMAT_VERSION 1):
//   { "format", "logic_version", "locations_hash", "seed", "settings_string",
//     "options":  { "<option>": true/false | "<choice>" | number | [true/false per key dungeon] },
//     "shuffled": base64 bitset, "excluded": base64 bitset, "unreachable": base64 bitset   (bit i: the world data's
//                 location i; bit i is byte i / 8's bit i % 8, the lowest first),
//     "fixed":    [ [location index, item key] ]   (the unshuffled locations whose item the logic reads: the apworld
//                 makes them events, so the logic still finds the item there),
//     "pool":     { "<item key>": copies },   "start_inventory": [ item keys ],
//     "unreachable_junk": { "<item key>": copies },
//     "forbidden": [ { "items": [item keys], "locations": base64 bitset } ] }
// "forbidden": the randomizer's limits on what a spot may hold (fill.Plan.allowed: keys outside their dungeon,
// progressive items in big chests, shop shelves, songs and rewards at their own spots with those settings, the first
// Bomb Bag behind a bombable rock...), as the pool's items each reachable shuffled spot refuses; spots that refuse the
// same items share one entry. The apworld keeps this player's items out of them; another player's items are allowed
// anywhere (the randomizer shows them with a stand-in item of its own).
// "unreachable": the shuffled spots the logic can never reach, even with every item (a child-only pot in a place only
// adult Link visits, say). The randomizer's own fill puts only junk there; Archipelago wants every location of a world
// reachable, so the apworld leaves them out, and as many junk items leave the pool for them ("unreachable_junk", the
// commonest junk first): step 5 puts those there. So "pool" holds one item per shuffled, reachable spot.
// `locations_hash` is the world data's: a plan made from another scan of the game is refused.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::slot_plan @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::rules, goggles::logic::logic;
import goggles::game::world, goggles::generator::fill;
import goggles::settings::settings, goggles::settings::randomize;
import goggles::platform::longshot, goggles::version;
import std::encoding::base64, std::hash::fnv64a, std::collections::list;

const int FORMAT_VERSION = 1;

<*
 The plan of a seed named `seed` with the settings `chosen`, in `arena` (an arena: the plan is never freed on its own).
 The same steps as generator.c3's generate up to fill::plan_init (the seed key, the Random options rolled, Starting
 Age: Adult opening the forest), so step 5 makes the very seed this plan describes from the same seed and settings.
 The world's item table gains the items the pool needs. Faults: plan_init's.
*>
fn Plan*? make_plan(Allocator arena, World* game_world, Settings* chosen, String seed)
{
	String settings_string = settings::to_string(arena, chosen);
	String seed_key = string::format(arena, "%s|%s|%s", version::LOGIC_VERSION, seed, settings_string);
	Rolled rolled = randomize::roll_random_choices(arena, chosen, seed_key);
	Settings* rolled_settings = alloc::new(arena, Settings);
	*rolled_settings = rolled.settings;
	if (fill::starts_as_adult(rolled_settings, seed_key) && !rolled_settings.is(OPEN_FOREST, "open"))
	{
		rolled_settings.set(OPEN_FOREST, settings::choice_value("open"));
	}
	// Ice Traps stay out of Archipelago slots, as in the slot's seed (generator.c3 generate)
	rolled_settings.set(ICE_TRAPS, settings::choice_value("off"));
	// so does Rock Shuffle (0.9.2): the apworld doesn't know the rocks' checks yet
	rolled_settings.set(SHUFFLE_ROCKS, settings::boolean_value(false));
	// and Cowsanity (0.9.2), for the same reason
	rolled_settings.set(SHUFFLE_COWS, settings::boolean_value(false));
	Plan* plan = fill::plan_init(arena, game_world, rolled_settings, seed_key)!;
	plan.chosen_settings = chosen;
	return plan;
}

<* A hash of every location's stable id, in the world's order: the world data and a plan must agree on it. *>
fn ulong locations_hash(World* game_world)
{
	Fnv64a hash;
	hash.init();
	foreach (&location : game_world.locations)
	{
		hash.update(location.id);
		hash.update("\n");
	}
	return (ulong)hash;
}

<* `flags` as a base64 bitset (bit i: byte i / 8, bit i % 8), in `allocator`. *>
fn String bitset_base64(Allocator allocator, bool[] flags)
{
	char[] bytes = alloc::new_array(mem, char, (sz)((flags.len + 7) / 8));
	defer alloc::free(mem, bytes.ptr);
	foreach (index, flag : flags) if (flag) bytes[index / 8] |= (char)(1 << (index % 8));
	return base64::encode(allocator, bytes);
}

fn void append_string(DString* out, String text) @local => longshot::append_json_string(out, text);

<* The logic's options of `options` as a JSON object (the world data's option names). *>
fn void append_options(DString* out, Options* options)
{
	out.append_char('{');
	foreach (index, option : LogicOption::values)
	{
		if (index > 0) out.append_char(',');
		append_string(out, option.name());
		out.append_char(':');
		switch (option)
		{
			case OPEN_FOREST:
				append_string(out, logic::OPEN_FOREST_NAMES[rules::option_choice(options, option)]);
			case RAINBOW_BRIDGE:
				append_string(out, logic::BRIDGE_NAMES[rules::option_choice(options, option)]);
			case BRIDGE_MEDALLIONS:
			case BRIDGE_TOKENS:
				out.appendf("%d", rules::option_number(options, option));
			case KEY_RING:
			case BOSS_KEY_ITEM:
				out.append_char('[');
				for (usz dungeon = 0; dungeon < logic::KEY_DUNGEON_COUNT; dungeon++)
				{
					if (dungeon > 0) out.append_char(',');
					out.append(rules::option_flag(options, option, dungeon) ? "true" : "false");
				}
				out.append_char(']');
			default:
				out.append(rules::option_flag(options, option, 0) ? "true" : "false");
		}
	}
	out.append_char('}');
}

<*
 The "forbidden" list: for each reachable shuffled spot, the distinct pool items Plan.allowed refuses there, grouped by
 the same set. Faults: Plan.allowed's (a pool item that isn't in the world: never, the plan made the pool).
*>
fn void? append_forbidden(DString* out, Plan* plan, bool[] unreachable) @local
{
	ItemTable* items = &plan.world.items;
	usz location_count = (usz)plan.world.locations.len();
	List{ItemId} distinct;
	distinct.tinit();
	foreach (item : plan.pool) if (!distinct.contains(item)) distinct.push(item);
	// each group: its refused items (one bit per distinct pool item, as text: the key) and its spots
	List{String} group_keys;
	group_keys.tinit();
	List{bool[]} group_spots;
	group_spots.tinit();
	foreach (index : plan.shuffled)
	{
		if (unreachable[index]) continue;
		DString signature;
		signature.tinit();
		foreach (usz k, item : distinct) signature.append_char(plan.allowed(index, item)! ? '0' : '1');
		if (!signature.str_view().contains_char('1')) continue;
		String key = signature.str_view();
		sz group = -1;
		foreach (usz g, existing : group_keys) if (existing == key) group = (sz)g;
		if (group < 0)
		{
			group_keys.push(key);
			group_spots.push(alloc::new_array(tmem, bool, (sz)location_count));
			group = (sz)group_keys.len() - 1;
		}
		group_spots[group][index] = true;
	}
	out.append_char('[');
	foreach (usz g, key : group_keys)
	{
		if (g > 0) out.append_char(',');
		out.append("{\"items\":[");
		bool first = true;
		foreach (usz k, bit : key)
		{
			if (bit != '1') continue;
			if (!first) out.append_char(',');
			first = false;
			append_string(out, items.name(distinct[(sz)k]));
		}
		out.append("],\"locations\":");
		append_string(out, bitset_base64(tmem, group_spots[(sz)g]));
		out.append_char('}');
	}
	out.append_char(']');
}

<* `counts` (per item id) as a JSON object of item keys and counts, without the zeros. *>
fn void append_item_counts(DString* out, ItemTable* items, ushort[] counts) @local
{
	out.append_char('{');
	bool first = true;
	foreach (usz item, count : counts)
	{
		if (count == 0) continue;
		if (!first) out.append_char(',');
		first = false;
		append_string(out, items.name((ItemId)item));
		out.appendf(":%d", count);
	}
	out.append_char('}');
}

<*
 Takes junk out of `copies` (the pool's count per item id) for the `unreachable` spots, one per spot, the commonest junk
 first (the lowest id of the commonest), and returns what it took, per item id, in `allocator`. The slot plan's
 "unreachable_junk"; the slot's seed puts the same items on those spots, in location order (slot_seed).
*>
fn ushort[] set_aside_unreachable_junk(Allocator allocator, Plan* plan, bool[] unreachable, ushort[] copies)
{
	ushort[] set_aside = alloc::new_array(allocator, ushort, copies.len);
	foreach (flag : unreachable)
	{
		if (!flag) continue;
		sz commonest = -1;
		foreach (usz item, count : copies)
		{
			if (count == 0 || !plan.is_junk((ItemId)item)) continue;
			if (commonest < 0 || count > copies[commonest]) commonest = (sz)item;
		}
		// why this can't happen: the pool's junk (rupees, refills) far outnumbers such spots; without junk the spot
		// keeps whatever item, and the pool stays one too long (the apworld then refuses the plan)
		if (commonest < 0) break;
		copies[commonest]--;
		set_aside[commonest]++;
	}
	return set_aside;
}

<*
 The shuffled spots of `plan` the logic can't reach even with every item it reads (Plan.state_with_everything_but),
 per location, in `allocator`.
*>
fn bool[] never_reachable_spots(Allocator allocator, Plan* plan)
{
	bool[] unreachable = alloc::new_array(allocator, bool, plan.world.locations.len());
	State everything = plan.state_with_everything_but({});
	defer everything.deinit(plan.allocator);
	foreach (index : plan.shuffled)
	{
		if (!logic::check(&everything, plan.rules[index])) unreachable[index] = true;
	}
	return unreachable;
}

<* `plan` (of the seed `seed`, made from the settings `chosen`) as the slot plan JSON, appended to `out`. *>
fn void append_plan(DString* out, Plan* plan, String seed)
{
	World* game_world = plan.world;
	ItemTable* items = &game_world.items;
	usz location_count = (usz)game_world.locations.len();
	@pool()
	{
		out.appendf("{\"format\":%d,\"logic_version\":", FORMAT_VERSION);
		append_string(out, version::LOGIC_VERSION);
		out.appendf(",\"locations_hash\":\"%016x\",\"seed\":", locations_hash(game_world));
		append_string(out, seed);
		out.append(",\"settings_string\":");
		append_string(out, settings::to_string(tmem, plan.chosen_settings ? plan.chosen_settings : plan.st));
		out.append(",\"options\":");
		append_options(out, &plan.options);

		// the barren dungeons' spots hold rupees only: to Archipelago, excluded spots (nothing that matters goes there)
		bool[] excluded = alloc::new_array(tmem, bool, (sz)location_count);
		for (usz index = 0; index < location_count; index++) excluded[index] = plan.excluded[index] || plan.barren[index];
		out.append(",\"shuffled\":");
		append_string(out, bitset_base64(tmem, plan.is_shuffled[:location_count]));
		out.append(",\"excluded\":");
		append_string(out, bitset_base64(tmem, excluded));
		bool[] unreachable = never_reachable_spots(tmem, plan);
		out.append(",\"unreachable\":");
		append_string(out, bitset_base64(tmem, unreachable));

		out.append(",\"fixed\":[");
		bool first = true;
		for (usz index = 0; index < location_count; index++)
		{
			ItemId item = plan.fixed[index];
			if (plan.is_shuffled[index] || item == fill::NO_ITEM || !logic::is_read_by_logic(item)) continue;
			if (!first) out.append_char(',');
			first = false;
			out.appendf("[%d,", index);
			append_string(out, items.name(item));
			out.append_char(']');
		}

		ushort[] copies = alloc::new_array(tmem, ushort, items.count());
		foreach (item : plan.pool) copies[item]++;
		ushort[] set_aside = set_aside_unreachable_junk(tmem, plan, unreachable, copies);
		out.append("],\"pool\":");
		append_item_counts(out, items, copies);

		out.append(",\"start_inventory\":[");
		foreach (index, item : plan.start_inventory)
		{
			if (index > 0) out.append_char(',');
			append_string(out, items.name(item));
		}
		out.append("],\"unreachable_junk\":");
		append_item_counts(out, items, set_aside);
		out.append(",\"forbidden\":");
		append_forbidden(out, plan, unreachable)!!;
		out.append_char('}');
	};
}

<*
 The slot plan of a seed named `seed` with the settings `chosen`, as JSON in `allocator`. The world's item table gains
 the items the pool needs. Faults: plan_init's.
*>
fn String? slot_plan_json(Allocator allocator, World* game_world, Settings* chosen, String seed)
{
	DynamicArenaAllocator arena;
	arena.init(mem, 256 * 1024);
	defer arena.free();
	Plan* plan = make_plan(&arena, game_world, chosen, seed)!;
	DString out;
	out.init(allocator, 64 * 1024);
	append_plan(&out, plan, seed);
	defer out.free();
	return out.copy_str(allocator);
}
