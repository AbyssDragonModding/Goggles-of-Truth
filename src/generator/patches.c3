// Writing a seed: every item placement and setting becomes edits of the game's files, written to the mod folder.
// (rando/generator.py write_patches.) Translated from src/generator/patches.zig (frozen Zig reference 0.8.9).
//
// write_patches runs every patch step in Zig's order, with the same log lines and failure messages; the files it
// writes are Zig's byte for byte (docs/api/patches.md says how that was checked).
//
// Faults are Zig's WriteError: patchset's (NOT_AS_EXPECTED, bytes::INVALID_DATA, world::GAME_FILES) plus
// SETTING_FAILED and WRITE_FAILED below, each with its message on the Progress. Zig's OutOfMemory is a panic in C3.
//
// Memory, as in Zig: `allocator` (the generation arena) holds what spans the whole run (the edit lists, the emitted
// files, the size table) and is never freed piece by piece; each step works in the patch set's scratch arena, cleared
// when the step is done (patches.end_step).
module goggles::generator::patches;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::evfl, goggles::formats::evfl_view;
import goggles::formats::restbl, goggles::formats::zstd;
import goggles::core::fs, goggles::core::progress, goggles::core::bytes;
import goggles::game::world, goggles::game::event_locations;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::settings::settings, goggles::settings::cosmetics;
import goggles::generator::patchset, goggles::generator::fill, goggles::generator::gamedata, goggles::generator::ammo_drops;
import goggles::generator::faststart, goggles::generator::qol, goggles::generator::storyskip;
import goggles::generator::hints, goggles::generator::npcrewards, goggles::generator::rewardmenu;
import goggles::generator::textpatches, goggles::generator::ocarina_handover, goggles::generator::teststart;
import goggles::generator::npcdialogs, goggles::generator::door, goggles::generator::pedestal;
import goggles::generator::titlelogo, goggles::generator::navi_colors, goggles::generator::tunic_colors;
import goggles::generator::hud_colors, goggles::generator::pickups, goggles::generator::flows;
// the Archipelago mailbox: Debug builds only (the module is empty in every other build)
import goggles::archipelago::mailbox, goggles::archipelago::archipelago_item;
import goggles::generator::filecache, goggles::generator::compressor, goggles::generator::keyitems;
import goggles::generator::progressive_pickups, goggles::generator::basebags;
import goggles::generator::great_fairy_rewards, goggles::generator::longshot_vines;
import goggles::generator::bronze_scale;
import goggles::generator::ladder;
import goggles::generator::basic_pickups;
import goggles::generator::basic_item_scenes;
import goggles::generator::ice_traps;
import goggles::generator::enemies, goggles::generator::hardcore, goggles::generator::progressive_flows;
import goggles::launcher_splash_model;
import std::collections::list, std::collections::map, std::sort, std::math;

// ----------------------------------------------------------------------------------------------------- faults

<* A setting can't be applied to this romfs (the Progress failure message says which and why). Zig: error.SettingFailed. *>
excuse SETTING_FAILED;
<* The mod folder couldn't be written. Zig: error.WriteFailed. *>
excuse WRITE_FAILED;

<* Zig's @errorName of a fault write_patches returns, for messages that print it. *>
fn String write_fault_name(fault failure)
{
	if (failure == SETTING_FAILED) return "SettingFailed";
	if (failure == WRITE_FAILED) return "WriteFailed";
	return patchset::patch_fault_name(failure);
}

// ---------------------------------------------------------------------------------------------------- tables

const String BOMB_LIFT_PARAM @local = "Component/LiftableParam/Item_Bomb.game__component__LiftableParam.bgyml";
const String[5] BOMB_PACKS @local = {
	"Pack/Actor/Item_Bomb.pack.zs",
	"Pack/Actor/Npc_Hylia_ImperialSoldier_Bomb.pack.zs",
	"Pack/Actor/Obj_BombFlower_A_01.pack.zs",
	"Pack/Actor/Obj_BombFlower_A_04.pack.zs",
	"Pack/Actor/Obj_BombFlower_Fruit_For_Break_Obj_DeathMtTrail_BrokenRock_A_01.pack.zs",
};
<* LiftableGrade granted by the Goron Bracelet *>
const uint BRACELET_GRADE @local = 3655598229;
<* grade of pots, small rocks, Bombchus (no bracelet needed) *>
const uint DEFAULT_GRADE @local = 3069107721;
const String SKIP_SETTING @local = "Event/EventSetting/EventSettingComponent/SkipSetting/DisableSkip.engine__event__SkipSetting.bgyml";

<*
 Chest "get" events that act out the vanilla item. Get_StoneOfForest_GetSword (the Kokiri Sword chest) plays a scene
 where Link swings the sword: he ends up holding a Kokiri Sword that isn't in the save. A randomized chest uses the
 normal chest event instead, and so does the vanilla sword chest with Skip Cutscenes (skip_story_scenes).
*>
const String[1] ITEM_GET_EVENTS @local = { "Get_StoneOfForest_GetSword" };

<* No compression job for a file (written as it is). *>
const usz NO_JOB @local = ~(usz)0;

// ------------------------------------------------------------------------------------------------- edit lists

struct StageEdit @local
{
	ulong hash;
	usz loc;
	ItemId item;
	<* Chest Size Matches Contents: only the chest's size changes (its item stays the game's) *>
	bool resize_only;
}

<* What an event flow edit writes (Zig: EventEdit.value's tag). *>
enum EventEditKind : char @local
{
	ACTOR,
	<*
	 an Ocarina handed over by a hand-over call: written as its held-up display actor (built by the pickup builder,
	 so resolved when the edits are applied), or `fallback` if that can't be built
	*>
	HELD_UP_OCARINA,
	<* a progressive item: the hand-over branches on the tiers owned (progressive_flows) *>
	PROGRESSIVE,
	PRICE,
}

struct ProgressiveHandOver @local
{
	Chain* chain;
	<* handed over by a hand-over call (world EventRef.held_up): a held-up Ocarina gets its display actor *>
	bool held_up;
	bool shows_item_only;
}

<* Zig's EventEdit, its tagged union flattened: `kind` says which fields are set. *>
struct EventEdit @local
{
	sz offset;
	EventEditKind kind;
	<* ACTOR *>
	String actor;
	<* HELD_UP_OCARINA *>
	String item_base;
	String fallback;
	<* PROGRESSIVE *>
	ProgressiveHandOver progressive;
	<* PRICE *>
	long price;
}

alias StageEditList @local = List{StageEdit};
alias EventEditList @local = List{EventEdit};
alias StageEditMap @local = HashMap{String, StageEditList};
alias EventEditMap @local = HashMap{String, EventEditList};
alias StringList @local = List{String};
alias UlongList @local = List{ulong};

<* Appends `value` to the list of `key` in `*map` (a new list in `allocator` when the key is new). Zig: appendTo. *>
macro void append_to(map, Allocator allocator, String key, value) @local
{
	// why `map` is a pointer: a HashMap copy that grows would leave the original with its old table
	if (try list = map.get_ref(key))
	{
		list.push(value);
		return;
	}
	List{$Typeof(value)} list;
	list.init(allocator);
	list.push(value);
	map.set(key, list);
}

fn int compare_strings(String first, String second) @local => fill::compare_bytes(first, second);

<* The map's keys sorted by bytes (in `allocator`). Zig: sortedKeys. *>
macro String[] sorted_keys(map, Allocator allocator) @local
{
	String[] keys = map.keys(allocator);
	sort::quicksort(keys, &compare_strings);
	return keys;
}

<* `first` unless it is fill::NO_ITEM, then `second`, then `third` (Zig's `a orelse b orelse c`). *>
fn ItemId item_or(ItemId first, ItemId second, ItemId third) @local
{
	if (first != fill::NO_ITEM) return first;
	if (second != fill::NO_ITEM) return second;
	return third;
}

<* Zig's @tagName of a World.Context. *>
fn String context_name(ActorContext context) @local
{
	switch (context)
	{
		case CHEST: return "chest";
		case EVENT: return "event";
		case WORLD: return "world";
	}
}

<* `names` joined by ", " (Zig std.mem.join). *>
fn String join_names(Allocator allocator, String[] names) @local
{
	DString text;
	text.init(allocator);
	foreach (index, name : names)
	{
		if (index > 0) text.append(", ");
		text.append(name);
	}
	return text.str_view();
}

<* Zig's mapFill: a fill fault as a patch fault. *>
fn fault map_fill(fault failure) @local
{
	if (failure == mem::OUT_OF_MEMORY || failure == world::GAME_FILES || failure == bytes::INVALID_DATA) return failure;
	return patchset::NOT_AS_EXPECTED;
}

<* True for the faults a patch step reports when a file isn't as expected (Zig: NotAsExpected, InvalidData). *>
fn bool is_not_as_expected(fault failure) @local
{
	return failure == patchset::NOT_AS_EXPECTED || failure == bytes::INVALID_DATA;
}

<*
 The Ocarinas some chest holds, as their display actor (pickups chest_display_actor, already built for the chest) and
 the real Ocarina. Zig: ocarinasInChests.
*>
fn ocarina_handover::Ocarina[]? ocarinas_in_chests(Allocator allocator, World* game_world, Plan* plan, PickupCloner* cloner, Location[] locs, ItemId[] placed) @local
{
	ocarina_handover::OcarinaList out;
	out.init(allocator);
	foreach (index, item : placed)
	{
		if (item == fill::NO_ITEM) continue;
		if (locs[index].kind != CHEST) continue;
		// a progressive Ocarina's chest holds the line's stand-in item, which the item get turns into the Ocarina
		// (progressive_pickups): no display actor to swap
		if (fill::progressive_chain_of(plan, item) != null) continue;
		String key = game_world.items.name(item);
		String base = world::worn_equipment_base(key);
		if (base.ptr == null) continue;
		String display_actor = cloner.chest_display_actor(base)!;
		if (display_actor.ptr == null) continue;
		String real_actor = game_world.actor_for(allocator, key, EVENT);
		if (real_actor.ptr == null) continue;
		ocarina_handover::append_once(allocator, &out, { .display_actor = display_actor, .real_actor = real_actor });
	}
	return out.array_view();
}

<*
 The event-item edit putting `actor` (the item's event actor) in the hand-over whose item parameter is at `offset`:
 its progressive chain's (`chain`, null for none), or for a held-up Ocarina (`worn_base`, else a null String) the
 display actor chests use, or the actor itself.
*>
fn EventEdit event_item_edit(sz offset, bool held_up, bool shows_item_only, Chain* chain, String worn_base, String actor) @local
{
	EventEdit edit = { .offset = offset };
	if (chain)
	{
		edit.kind = PROGRESSIVE;
		edit.progressive = { .chain = chain, .held_up = held_up, .shows_item_only = shows_item_only };
	}
	else if (held_up && worn_base.ptr != null)
	{
		edit.kind = HELD_UP_OCARINA;
		edit.item_base = worn_base;
		edit.fallback = actor;
	}
	else
	{
		edit.kind = ACTOR;
		edit.actor = actor;
	}
	return edit;
}

<*
 Adds flow `rel` (now `data`) to `list` for storyskip::update_event_info, by its flow name
 ("Event/EventFlow/X.bfevfl.zs" -> X). Zig: rememberChangedFlow.
*>
fn void? remember_changed_flow(Allocator allocator, List{storyskip::ChangedFlow}* list, String rel, char[] data) @local
{
	String base = fs::basename(rel);
	String name = base;
	if (try dot = base.index_of_char('.')) name = base[:dot];
	evfl::Document? doc = evfl::read(allocator, data);
	if (catch failure = doc)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return patchset::NOT_AS_EXPECTED~;
	}
	if (doc.flowchart == null) return patchset::NOT_AS_EXPECTED~;
	foreach (&known : list)
	{
		if (known.name == name)
		{
			known.flowchart = doc.flowchart;
			return;
		}
	}
	list.push({ .name = name, .flowchart = doc.flowchart });
}

<*
 True when location `index` gets an item of the fill's choosing or a test placement: a shuffled location, or one a
 test placement took off the shuffled list (Plan.apply_test_placements). Unshuffled vanilla locations are false.
 Zig: locationGetsPlacedItem.
*>
fn bool location_gets_placed_item(Plan* plan, usz index) @local
{
	return plan.is_shuffled[index] || plan.forced[index] != fill::NO_ITEM;
}

<* The actor `item` is handed out as in `context`; NOT_AS_EXPECTED (with a message) when there is none. Zig: requireActor. *>
fn String? require_actor(Allocator allocator, World* game_world, ItemId item, ActorContext context, Progress* progress) @local
{
	String actor = game_world.handed_out_actor_for_id(allocator, item, context);
	if (actor.ptr == null)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "no actor for item %s in %s context", game_world.items.name(item), context_name(context))~;
	}
	return actor;
}

// --------------------------------------------------------------------------------------------------- inputs

struct Inputs
{
	World* world;
	Plan* plan;
	<* per location: the item placed there (shuffled placements and forced ones), fill::NO_ITEM for none *>
	ItemId[] placed;
	Hint[] hint_list;
	String out_romfs;
	<* the file cache: where compressed files are reused from, or null to compress every file *>
	FileCache* cache;
	<* a test seed's start (teststart::resolve), or null *>
	teststart::Resolved* test_start;
	<* how things look (settings/cosmetics): never part of the settings string, never changes placements *>
	Cosmetics cosmetics;
	<* an Archipelago slot's seed: the items other players can send it (archipelago/mailbox; Debug builds only) *>
	RemoteItem[] remote_items;
	<* an Archipelago slot's seed: it gets the mailbox even with no `remote_items` (a room where no other world holds
	   this slot's items), so the window knows the running game is this slot's seed and sees the goal *>
	bool is_archipelago_slot;
}

<* An item another Archipelago player can send this seed: its record key (archipelago/mailbox) and the item. *>
struct RemoteItem
{
	String key;
	ItemId item;
}

<* The kinds of the flow edits that add events (Zig: FlowEdit.kind). *>
enum FlowEditKind : char @local
{
	STONES_WITHOUT_MASK,
	OPENING_WITHOUT_MOVIE,
	START_OUTSIDE,
	MEMORY_GAME,
	DAMPE_PRIZE_SPOT,
	BRIDGE_GUARD,
	DEKU_MEETING,
	QUICK_CHEST,
	EPONA,
	MALON_VISITS,
	QUICK_BASIC_GET,
	QUICK_BASIC_GET_WITHOUT_PLAYER,
}

struct FlowEdit @local
{
	String what;
	String rel;
	FlowEditKind kind;
}

<* Runs one flow edit of write_patches' list. *>
fn char[]? run_flow_edit(Allocator s, FlowEdit edit, char[] data, qol::DigSpotGift[] dig_spot_gifts, Progress* progress) @local
{
	switch (edit.kind)
	{
		case STONES_WITHOUT_MASK: return hints::stones_without_mask(s, data, progress);
		case OPENING_WITHOUT_MOVIE: return faststart::opening_without_movie(s, data, progress);
		case START_OUTSIDE: return faststart::start_outside(s, data, progress);
		case MEMORY_GAME: return qol::memory_game_all_rewards(s, data, progress);
		case DAMPE_PRIZE_SPOT: return qol::dampe_prize_at_shield_grave(s, data, dig_spot_gifts, progress);
		case BRIDGE_GUARD: return qol::bridge_quest_guard(s, data, progress);
		case DEKU_MEETING: return faststart::complete_deku_meeting(s, data, progress);
		case QUICK_CHEST: return faststart::quick_chest(s, data, progress);
		case EPONA: return faststart::epona_without_race(s, data, progress);
		case MALON_VISITS: return qol::malon_later_visits_guard(s, data, progress);
		case QUICK_BASIC_GET: return basic_pickups::add_quick_get(s, data, progress);
		case QUICK_BASIC_GET_WITHOUT_PLAYER: return basic_pickups::add_quick_get_without_player(s, data, progress);
	}
}

// ------------------------------------------------------------------------------------------------ write_patches

<*
 Every changed file goes to `inputs.out_romfs`. Returns the written romfs-relative paths (in `allocator`).

 `allocator` (the generation arena) holds what spans the whole run: the edit lists, the emitted files, the size
 table. Each patch step works in a scratch arena on `gpa` that is cleared when the step is done (patches.end_step):
 the decompressed originals and parse trees of one step are never all in memory together with the next step's.
 `gpa` must be thread-safe (the files are compressed on several threads). Zig: writePatches.
*>
fn String[]? write_patches(Allocator gpa, Allocator allocator, Inputs inputs, Progress* progress)
{
	World* game_world = inputs.world;
	Plan* plan = inputs.plan;
	Settings* st = plan.st;
	ItemId[] placed = inputs.placed;
	Allocator a = allocator;
	Location[] locs = game_world.locations.array_view();
	ItemTable* items = &game_world.items;

	ScratchArena scratch;
	scratch.init(gpa);
	defer scratch.free();
	PatchSet patches;
	patches.init(a, &scratch, game_world);
	defer patches.free();
	// the current step's scratch memory (cleared by patches.end_step)
	Allocator s = patches.allocator;
	StageEditMap stage_edits;
	stage_edits.init(a);
	EventEditMap event_edits;
	event_edits.init(a);
	List{gamedata::ShopPresence} shop_presences;
	shop_presences.init(a);
	bool refills = st.flag(REFILL_NEEDS_ITEM);

	// Skip Cutscenes: the Kokiri Sword chest uses the normal chest opening even with the sword in it; its sword scene
	// only puts the sword in Link's hand and sets no save flags
	bool[] quick_vanilla = alloc::new_array(a, bool, locs.len);
	if (st.flag(SKIP_STORY_SCENES))
	{
		foreach (index, &l : locs)
		{
			if (l.kind == CHEST && items.is(l.vanilla, "Sword_Kokiri")) quick_vanilla[index] = true;
		}
	}
	// locations whose stage actors are edited below (Chest Size Matches Contents resizes the others)
	bool[] stage_edited = alloc::new_array(a, bool, locs.len);
	foreach (index, &l : locs)
	{
		if (!quick_vanilla[index] || placed[index] != fill::NO_ITEM) continue;
		ItemId item = item_or(plan.fixed[index], l.vanilla, l.vanilla);
		foreach (r : l.stage_refs) append_to(&stage_edits, a, r.rel, (StageEdit){ .hash = r.hash, .loc = (usz)index, .item = item });
		stage_edited[index] = true;
	}
	// Cowsanity: the cows holding an item (patches_cows)
	List{usz} cow_locations;
	cow_locations.init(a);
	foreach (index, item : placed)
	{
		if (item == fill::NO_ITEM) continue;
		Location* loc = &locs[index];
		String needs = (refills && world::chest_can_check_owned(loc, st.flag(CHEST_SIZE_MATCHES))
			&& !basebags::brings_its_bag(items.name(item))) ? fill::refill_container(items.name(item)) : pickups::NO_NAME;
		// a fountain fairy is always changed, its own Recovery Heart included: the fairy's heart becomes a flying
		// heart that stays gone once taken and is saved (a fairy left as it is would come back, untracked); so is a
		// shuffled rock (Rock Shuffle), so every check of it is brown and saved once its item is taken;
		// and a tree (Tree Shuffle), which turns autumn until its item is taken
		// a cow (Cowsanity) is changed by its flow, its own Recovery Heart included (so its first song is still a
		// check, saved as the others are): patch_cowsanity below
		if (loc.kind == COW)
		{
			cow_locations.push((usz)index);
			continue;
		}
		if (item == loc.vanilla && !loc.conditional && needs.ptr == null && !quick_vanilla[index] && loc.kind != FAIRY
			&& loc.kind != ROCK && loc.kind != TREE) continue;
		if (loc.kind == SHOP && items.is_junk(item)) continue; // junk on a shelf: the shelf keeps its normal goods
		foreach (r : loc.stage_refs) append_to(&stage_edits, a, r.rel, (StageEdit){ .hash = r.hash, .loc = (usz)index, .item = item });
		if (loc.stage_refs.len > 0) stage_edited[index] = true;
		if (loc.event_refs.len > 0)
		{
			String actor = require_actor(a, game_world, item, EVENT, progress)!;
			// Why: a hand-over call creates the named actor in Link's hands, and an Ocarina's Item_ actor is the
			// equipment Link wears: the game crashed when a Business Scrub sold the Ocarina of Time (issue #5, seed
			// LZ9S6JU9BS). The game's own scenes only ever add an Ocarina silently. Such a call gets the display actor
			// chests already use (pickups chest_display_actor), which gives the real Ocarina; silent adds keep it.
			String worn_base = world::worn_equipment_base(items.name(item));
			Chain* chain = fill::progressive_chain_of(plan, item);
			foreach (r : loc.event_refs)
			{
				append_to(&event_edits, a, r.rel, event_item_edit(r.offset, r.held_up, r.shows_item_only, chain, worn_base, actor));
			}
		}
	}
	// Chest Size Matches Contents: every other small or big chest (its own item kept, the unshuffled ones too)
	// takes the size its item asks for
	if (st.flag(CHEST_SIZE_MATCHES))
	{
		foreach (index, &l : locs)
		{
			if (l.kind != CHEST || l.chest_size == NONE || stage_edited[index]) continue;
			ItemId item = item_or(placed[index], plan.fixed[index], l.vanilla);
			if (chest_size_for(plan, item) == l.chest_size) continue;
			foreach (r : l.stage_refs) append_to(&stage_edits, a, r.rel, (StageEdit){ .hash = r.hash, .loc = (usz)index, .item = item, .resize_only = true });
		}
	}

	String rt_rel = game_world.find(a, "System/Resource", "ResourceSizeTable")!;
	Latest rt_original = patches.read(rt_rel)!;
	// only the table's dictionary name (owned by the zstd context) is used after this: its bytes are scratch
	String rt_dictionary = rt_original.dictionary;
	Restbl? parsed_table = restbl::parse(a, rt_original.data);
	if (catch failure = parsed_table)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(patchset::NOT_AS_EXPECTED, "the resource size table is not as expected")~;
	}
	Restbl size_table = parsed_table;
	defer size_table.free();
	patches.end_step();

	// items lying in the world need a real pickup actor (pickups)
	PickupCloner cloner;
	cloner.init(game_world, &patches, &size_table, progress);
	defer cloner.free();
	// the Red, Purple and Gold Rupees and the Gold Skulltula token picked up with the plain rupee chime (pickups says
	// why), first: every copy of them made below (pot drops, Gold Skulltula drops, token copies) starts from their packs
	usz quiet_rupees = cloner.quiet_pickup_jingles()!;
	if (quiet_rupees > 0) progress.log("Big rupees and the token picked up with the plain rupee chime: %d", quiet_rupees);
	patches.end_step();
	// key rings and dungeon boss keys first: the chests, drops and gifts below place them
	usz key_items = keyitems::build(game_world, &patches, &cloner, &plan.options, progress)!;
	patches.end_step();
	if (key_items > 0) progress.log("Dungeon keys: %d key rings / boss keys made", key_items);
	// Swimming Requires Bronze Scale: the Bronze Scale item (bronze_scale), before the progressive pickups below, whose
	// Progressive Scale lying in the world shows its model
	if (st.flag(HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE))
	{
		bronze_scale::build(game_world, &patches, &cloner, progress)!;
		patches.end_step();
		progress.log("Swimming Requires Bronze Scale: Bronze Scale made");
	}
	// Climbing Requires the Ladder: the Ladder item and the climb check (ladder), before anything clones items into
	// pickups or shelves
	if (st.flag(HARDCORE_CLIMBING_REQUIRES_LADDER))
	{
		ladder::build(game_world, &patches, &cloner, progress)!;
		patches.end_step();
		progress.log("Climbing Requires the Ladder: Ladder made");
	}
	// an Archipelago slot's seed: the item standing in for other players' items (Debug builds only), before anything
	// clones items into pickups or shelves
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (archipelago_item::is_placed(game_world, placed))
		{
			archipelago_item::build(game_world, &patches, &cloner, progress)!;
			patches.end_step();
		}
	$endif
	// the progressive items lying in the world and on shop shelves: their stand-in items (after the key items: both
	// add to ActionGuide), before the pickups and shelves below are cloned from them
	progressive_pickups::Needs stand_in_needs = progressive_pickups::needs_of(a, game_world, placed)!;
	usz stand_ins = progressive_pickups::build(game_world, &patches, &cloner, stand_in_needs, progress)!;
	patches.end_step();
	if (stand_ins > 0)
	{
		progress.log("Progressive items: %d stand-in items for copies on the ground, in chests and on shop shelves (%d shelves)",
			stand_ins, stand_in_needs.shelves.len);
	}
	// Ice Traps: each placed trap's item, the freezing sensor and the ActionGuide checks (after the stand-ins: both add
	// to ActionGuide), before the pickups and shelves below are cloned from the trap items
	ice_traps::Needs ice_trap_needs = ice_traps::needs_of(a, plan, placed);
	usz trap_count = ice_traps::build(game_world, &patches, &cloner, plan, ice_trap_needs, progress)!;
	patches.end_step();
	if (trap_count > 0) progress.log("Ice Traps: %d trap items, each freezing Link once it is got", trap_count);
	// every seed: the Slingshot and the Bow bring their base seed bag and quiver (basebags), checked at the end of
	// every item get, as the key items and progressive pickups are
	{
		Latest orig = patches.read(basebags::ACTION_GUIDE_FLOW_PATH)!;
		char[]? hooked = basebags::add_hook(a, orig.data, progress);
		if (catch failure = hooked)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "the Slingshot's and Bow's base bags: %s is not as expected (%s)",
					basebags::ACTION_GUIDE_FLOW_PATH, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(basebags::ACTION_GUIDE_FLOW_PATH, orig, hooked)!;
		// the String64 the hook keeps the got item's name in (Deku Sticks and Nuts)
		String save_data_rel = game_world.find(a, "GameData", "GameDataList")!;
		Latest save_data_orig = patches.read(save_data_rel)!;
		gamedata::GameDataPatcher save_data = gamedata::patcher_init(a, save_data_rel, save_data_orig.data,
			save_data_orig.dictionary, progress)!;
		bool? added = save_data.add_temp_string64(basebags::GOT_ACTOR_NAME);
		if (catch failure = added)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "Deku Sticks' and Nuts' base bags: the save data is not as expected (no unsaved %s)",
					"Shop_SelectItemName")~;
			}
			return failure~;
		}
		save_data.finish(&patches)!;
		patches.end_step();
	}
	// an Archipelago slot's seed: how the items other players send reach the game (Debug builds only)
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (inputs.is_archipelago_slot || inputs.remote_items.len > 0)
		{
			mailbox::build(game_world, &patches, &cloner, plan, inputs.remote_items, progress)!;
		}
	$endif
	// Cowsanity: each cow holding an item gives it the first time Epona's Song is played to it (patches_cows); its
	// hand-over gets its item with the event-item edits below
	CowsanityEdits cowsanity = patch_cowsanity(a, game_world, &patches, &cloner, cow_locations.array_view(), progress)!;
	foreach (hand_over : cowsanity.hand_overs)
	{
		ItemId item = placed[hand_over.loc];
		String actor = require_actor(a, game_world, item, EVENT, progress)!;
		append_to(&event_edits, a, hand_over.rel, event_item_edit(hand_over.offset, true, false,
			fill::progressive_chain_of(plan, item), world::worn_equipment_base(items.name(item)), actor));
	}
	if (cow_locations.len() > 0)
	{
		progress.log("Cowsanity: %d of %d cows give their item the first time Epona's Song is played to them",
			cowsanity.gifts.len(), cow_locations.len());
	}
	patches.end_step();

	// Chest Size Matches Contents: where each chest of the patched stage files is and its size, for its keep-away
	// area (match_keep_away_areas_to_chests)
	List{ChestSpot} chest_spots;
	chest_spots.init(a);
	// Potsanity: the save keys of the pots holding a random item (patch_actor's POT case)
	PotSaveKeys pot_keys;
	pot_keys.init(a);
	foreach (rel : sorted_keys(&stage_edits, a))
	{
		StageEdit[] edits = stage_edits.get_ref(rel)!!.array_view();
		// one stage file at a time: its tree (often tens of MB) is freed before the next one is parsed
		Latest orig = patches.read(rel)!;
		byml::Document doc = byml::load(s, orig.data)!;
		if (!doc.has_root) return bytes::INVALID_DATA~;
		byml::Dict*? maybe_root = doc.root.as_dict();
		if (catch maybe_root) return bytes::INVALID_DATA~;
		byml::Dict* root = maybe_root;
		usz hits = 0;
		// this stage file's pots replaced by their item, and its pots kept for good once their item is taken, start
		// here in pot_keys
		usz first_replaced_pot = (usz)pot_keys.replaced_by_item.len();
		usz first_saving_pot = (usz)pot_keys.saved_when_item_taken.len();
		// Tree Shuffle: the green trees that take the shuffled trees' places once their item is taken (patches_trees)
		List{byml::Value} green_tree_twins;
		green_tree_twins.init(s);
		if (try actors = root.get_array("Actors"))
		{
			foreach (av : actors.items)
			{
				byml::Dict*? maybe_actor = av.as_dict();
				if (catch maybe_actor) continue;
				byml::Dict* actor = maybe_actor;
				ulong h = (ulong)(actor.get_int("Hash") ?? 0);
				foreach (edit : edits)
				{
					if (edit.hash != h) continue;
					hits++;
					// copied before patch_actor makes it the autumn tree
					if (locs[edit.loc].kind == TREE && !quick_vanilla[edit.loc]) green_tree_twins.push(green_tree_twin(s, actor, h));
					patch_actor(s, a, game_world, plan, &cloner, &shop_presences, &stand_in_needs, &ice_trap_needs, &pot_keys, actor, edit,
						quick_vanilla[edit.loc], refills, progress)!;
					if (st.flag(CHEST_SIZE_MATCHES) && locs[edit.loc].kind == CHEST) match_chest_opening_to_size(actor);
				}
			}
			hide_boards_of_sold_shelves(s, actors, edits, game_world, shop_presences.array_view());
			usz twins = append_green_tree_twins(actors, green_tree_twins.array_view(), rel, progress)!;
			if (twins > 0) progress.log("Tree Shuffle: %s: %d trees hold an item, each turning green for good once it is taken", rel, twins);
			usz unlinked = unlink_item_spots_from_pot_resets(actors, pot_keys.replaced_by_item.array_view()[first_replaced_pot..]);
			if (unlinked > 0) progress.log("Potsanity: %s: %d items lying in a pot's place taken off its pot reset", rel, unlinked);
			usz unlinked_pots = unlink_item_spots_from_pot_resets(actors, pot_keys.saved_when_item_taken.array_view()[first_saving_pot..]);
			if (unlinked_pots > 0) progress.log("Potsanity: %s: %d pots holding an item taken off its pot reset", rel, unlinked_pots);
			if (st.flag(CHEST_SIZE_MATCHES)) remember_chest_spots(a, &chest_spots, rel, actors);
		}
		if (hits != edits.len) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected %d actors, patched %d", rel, edits.len, hits)~;
		patches.emit_zs(rel, orig, byml::dump_default(s, byml::dict_value(root))!)!;
		patches.end_step();
	}
	// Potsanity: the pots holding items come back each time their area is entered again; the pickups lying in a pot's
	// place stay gone for good once taken (gamedata::change_pot_key_resets says why)
	if (pot_keys.coming_back.len() > 0 || pot_keys.replaced_by_item.len() > 0 || pot_keys.saved_when_item_taken.len() > 0)
	{
		// kept for good once set: the pots saved when their item is taken, and the items lying in a pot's place
		UlongList permanent_keys;
		permanent_keys.init(a);
		permanent_keys.push_all(pot_keys.saved_when_item_taken.array_view());
		permanent_keys.push_all(pot_keys.replaced_by_item.array_view());
		gamedata::PotKeyResets changed = gamedata::change_pot_key_resets(game_world, &patches,
			permanent_keys.array_view(), pot_keys.coming_back.array_view(), progress)!;
		if (pot_keys.brown_rocks > 0) progress.log("Rock Shuffle: %d brown rocks come back until their item is taken", pot_keys.brown_rocks);
		progress.log("Potsanity: %d pots come back until their item is taken, %d pots come back on every visit (%d of them only until their item is owned), %d items lie in a pot's place (%d save keys kept for good)",
			(usz)pot_keys.saved_when_item_taken.len() - pot_keys.brown_rocks, changed.made_area_entry, pot_keys.until_owned, pot_keys.replaced_by_item.len(), changed.made_permanent);
		patches.end_step();
	}
	// Tree Shuffle: each tree holding an item has a saved flag of its own, set once its item is taken (patches_trees)
	if (pot_keys.shuffled_trees.len() > 0)
	{
		usz flags = patch_tree_taken_flags(a, game_world, &patches, pot_keys.shuffled_trees.array_view(), progress)!;
		progress.log("Tree Shuffle: %d trees hold an item (%d saved flags added)", pot_keys.shuffled_trees.len(), flags);
		patches.end_step();
	}
	// Shuffle Fountain Fairies: every fairy's item stays gone once taken, and its taking is saved (Track save)
	if (pot_keys.fountain_fairies.len() > 0)
	{
		gamedata::FountainFairyKeys fairy_keys = gamedata::fountain_fairy_keys_kept_for_good(game_world, &patches,
			pot_keys.fountain_fairies.array_view(), progress)!;
		progress.log("Fountain fairies: %d flying items, stay gone once taken (%d save keys kept for good, %d added)",
			pot_keys.fountain_fairies.len(), fairy_keys.made_permanent, fairy_keys.added);
		patches.end_step();
	}
	if (chest_spots.len() > 0)
	{
		usz moved = match_keep_away_areas_to_chests(a, &patches, game_world, chest_spots.array_view())!;
		if (moved > 0) progress.log("Chest Size Matches Contents: %d keep-away areas follow their chest's size", moved);
		patches.end_step();
	}

	// Dampé's gravedigging tour: the prize his dig brings up out of the hole shows the placed item (qol says why it
	// stays his own Piece of Heart actor)
	foreach (index, &l : locs)
	{
		if (l.name != qol::DAMPE_TOUR_LOCATION) continue;
		ItemId item = placed[index];
		if (item == fill::NO_ITEM) continue;
		if (item == l.vanilla) continue;
		String model_actor = require_actor(a, game_world, item, WORLD, progress)!;
		// why: the game's own map, compass and keys credit the dungeon Link is in, so at the Graveyard they would
		// count for nothing (the fill and test plans keep them in their dungeon: fill::own_dungeon_item_fits_location)
		if (model_actor.starts_with("Item_Dungeon_"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "Dampé's gravedigging tour can't give %s: it only counts inside its dungeon", model_actor)~;
		}
		if (cloner.dress_in_model_of(qol::DAMPE_DIG_PRIZE_ACTOR, model_actor)!)
		{
			progress.log("Dampé's gravedigging tour: the prize he digs up looks like %s", model_actor);
		}
		patches.end_step();
	}

	if (cloner.heights_moved > 0)
	{
		DString largest;
		largest.init(a);
		launcher_splash_model::append_zig_f64_decimal(&largest, cloner.largest_height_move, 2);
		progress.log("Item heights: %d placements raised or lowered to rest like the item they replace (largest move %s)",
			cloner.heights_moved, largest.str_view());
	}

	if (st.flag(GS_ANY_TIME))
	{
		// after the item edits: a Skulltula copied for child Link carries its shuffled drop
		qol::patch_gs_any_time(game_world, &patches, progress)!;
		patches.end_step();
	}
	// the Lake Hylia tree's vines: their Longshot wall goes with the Longshot owned, not the Water Temple chest opened
	// (after the item and Skulltula edits of the same stage files)
	if (longshot_vines::patch(game_world, &patches, progress)! > 0) progress.log("Lake Hylia tree: the vines take the Longshot once it is owned");
	// the Water Temple gate's hookshot switch: its wall goes with the Iron Boots owned, not the Ice Cavern reached
	if (longshot_vines::open_water_temple_gate_switch(game_world, &patches, progress)! > 0)
	{
		progress.log("Water Temple gate: its hookshot switch works once the Iron Boots are owned");
	}
	patches.end_step();
	// Randomize Enemies (and Enemy Size): after every other edit of the stage files, so it reads their latest versions.
	// Its own random streams: no item moves (enemies' comment has the safety rules).
	if (st.flag(RANDOMIZE_ENEMIES))
	{
		enemies::Totals enemy_totals = enemies::patch(game_world, &patches, plan.seed_key, true, st.flag(RANDOMIZE_ENEMY_SIZE), progress)!;
		progress.log("Enemies: %d of %d free-standing enemies changed, %d resized, in %d stage files",
			enemy_totals.swapped, enemy_totals.free_standing, enemy_totals.resized, enemy_totals.stage_files);
	}
	if (st.is(MAPS_COMPASSES, "own") || st.is(BOSS_KEYS, "own"))
	{
		// a map, compass or boss key can end up in a small chest, whose opening didn't credit the dungeon
		(void)qol::patch_small_chest_dungeon_items(&patches, progress)!;
		patches.end_step();
	}

	// Business Scrubs: the price of each shuffled scrub's purchase calls. A test placement takes its location off
	// the shuffled list, so test-placed scrubs are included too (they kept the vanilla price and sale line before).
	for (usz index = 0; index < locs.len; index++)
	{
		if (!location_gets_placed_item(plan, index)) continue;
		long price = plan.scrub_prices[index];
		if (price == fill::NO_PRICE) continue;
		foreach (r : locs[index].price_refs) append_to(&event_edits, a, r.rel, (EventEdit){ .offset = r.offset, .kind = PRICE, .price = price });
	}
	// flows given an Ocarina's swap and tutorial (ocarina_handover): their event info must list what they call
	List{storyskip::ChangedFlow} ocarina_changed_flows;
	ocarina_changed_flows.init(a);
	foreach (rel : sorted_keys(&event_edits, a))
	{
		Latest orig = patches.read(rel)!;
		evfl_view::View view;
		if (catch failure = view.init(s, orig.data))
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s is not a readable event flow", rel)~;
		}
		List{progressive_flows::HandOver} hand_overs;
		hand_overs.init(s);
		// Ocarina display actors this flow now hands over (plain or as a progressive tier), for ocarina_handover
		ocarina_handover::OcarinaList ocarinas_handed_over;
		ocarinas_handed_over.init(a);
		foreach (e : event_edits.get_ref(rel)!!)
		{
			switch (e.kind)
			{
				case PRICE:
					view.set_int_param(e.offset, (int)e.price);
				case ACTOR:
					view.set_string_param(e.offset, e.actor);
				case HELD_UP_OCARINA:
					String display_actor = cloner.chest_display_actor(e.item_base)!;
					if (display_actor.ptr == null) display_actor = e.fallback;
					view.set_string_param(e.offset, display_actor);
					// the display actor gives no tutorial or button: swapped for the real Ocarina after (ocarina_handover)
					if (display_actor != e.fallback)
					{
						ocarina_handover::append_once(a, &ocarinas_handed_over, { .display_actor = display_actor, .real_actor = e.fallback });
					}
				case PROGRESSIVE:
					String[] tier_actors = progressive_tier_actors(s, game_world, &cloner, e.progressive, progress)!;
					// the node itself keeps tier 1; the branch adds the others after the plain edits
					view.set_string_param(e.offset, tier_actors[0]);
					hand_overs.push({ .item_offset = (usz)e.offset, .chain = e.progressive.chain, .tier_actors = tier_actors,
						.shows_item_only = e.progressive.shows_item_only });
					// a held-up Ocarina tier is its display actor (progressive_tier_actors)
					foreach (tier_index, tier : e.progressive.chain.tiers)
					{
						String tier_actor = tier_actors[tier_index];
						String real_actor = game_world.actor_for(a, tier.key, EVENT);
						if (real_actor.ptr == null) continue;
						if (world::worn_equipment_base(tier.key).ptr != null && tier_actor != real_actor)
						{
							ocarina_handover::append_once(a, &ocarinas_handed_over, { .display_actor = tier_actor, .real_actor = real_actor });
						}
					}
			}
		}
		if (catch view.check(s)) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: the patched flow doesn't parse", rel)~;
		// progressive branches first: their tier copies are hand-overs too, found by the display actor they name
		char[] flow_data = view.bytes_view();
		if (hand_overs.len() > 0)
		{
			flow_data = progressive_flows::branch_hand_overs(s, flow_data, &view, hand_overs.array_view(), rel, progress)!;
			progress.log("Progressive items: %d hand-overs in %s give the next tier", hand_overs.len(), fs::basename(rel));
		}
		if (ocarinas_handed_over.len() > 0)
		{
			flow_data = ocarina_handover::finish_hand_overs(a, flow_data, ocarinas_handed_over.array_view(), rel, progress)!;
			remember_changed_flow(a, &ocarina_changed_flows, rel, flow_data)!;
		}
		patches.emit_zs(rel, orig, flow_data)!; // emit keeps its own copy
		// the view lives in the step's scratch memory: released before end_step clears it
		view.free();
		patches.end_step();
	}

	// Cowsanity: the flows each cow's event now calls go into its event info (patches_cows)
	if (cowsanity.gifts.len() > 0)
	{
		usz cow_rows = finish_cowsanity_event_info(game_world, &patches, cowsanity.gifts.array_view(), progress)!;
		progress.log("Cowsanity: event info updated for %d cow events", cow_rows);
		patches.end_step();
	}

	if (inputs.hint_list.len > 0)
	{
		hints::write_text(game_world, &patches, inputs.hint_list, progress)!;
		patches.end_step();
	}

	// Business Scrubs: a sale line of its own for each shuffled scrub, naming the item it sells
	List{textpatches::Scrub} scrubs;
	scrubs.init(a);
	for (usz index = 0; index < locs.len; index++)
	{
		if (!location_gets_placed_item(plan, index)) continue;
		Location* loc = &locs[index];
		if (loc.category != SCRUB) continue;
		ItemId item = placed[index];
		if (item == fill::NO_ITEM) continue;
		foreach (&spec : event_locations::event_locations)
		{
			if (spec.name != loc.name || spec.category != SCRUB) continue;
			if (!spec.has_named_events()) continue;
			String[] names = alloc::alloc_array(a, String, spec.events.len);
			foreach (k, n : spec.events) names[k] = n.event;
			scrubs.push({ .events = names, .item_name = game_world.item_name_by_id(a, item), .item_key = game_world.items.name(item) });
		}
	}
	if (scrubs.len() > 0)
	{
		if (catch failure = textpatches::write_scrub_text(game_world, &patches, scrubs.array_view(), progress))
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: Business Scrub text not changed (%s); the scrubs still sell their random items", progress.failure_message());
		}
		patches.end_step();
	}

	// flow edits that add events (faststart); after the item edits above, on the latest version
	List{FlowEdit} flow_edits;
	flow_edits.init(a);
	if (st.is(GOSSIP_STONES, "no_mask")) flow_edits.push({ .what = "Gossip Stones: No Mask of Truth", .rel = hints::GOSSIP_FLOW, .kind = STONES_WITHOUT_MASK });
	// Starting Age: Adult loads the Temple of Time itself (teststart): the Kokiri movie never plays then
	bool adult_in_place = plan.options.start_adult && !(inputs.test_start != null && inputs.test_start.has_warp);
	if (st.flag(SKIP_OPENING) || adult_in_place) flow_edits.push({ .what = "Skip Opening Movie", .rel = faststart::OPENING_FLOW, .kind = OPENING_WITHOUT_MOVIE });
	// every seed: a new game starts outside the Kokiri Shop, without Navi's flight and wake-up scene
	flow_edits.push({ .what = "New game start", .rel = faststart::OPENING_FLOW, .kind = START_OUTSIDE });
	// every seed: the Lost Woods ocarina game gives its three rewards for one won song
	flow_edits.push({ .what = "Lost Woods ocarina game", .rel = qol::MEMORY_GAME_FLOW, .kind = MEMORY_GAME });
	// every seed: Dampé's gravedigging tour prize always comes out of the spot in front of the Hylian Shield grave
	// (the game's update has a copy of the flow of its own)
	foreach (rel : (String[2]){ qol::DAMPE_FLOW, qol::DAMPE_FLOW_UPDATE })
	{
		if (game_world.files.exists(rel)) flow_edits.push({ .what = "Dampé's gravedigging tour", .rel = rel, .kind = DAMPE_PRIZE_SPOT });
	}
	if (!st.is(RAINBOW_BRIDGE, "vanilla")) flow_edits.push({ .what = "Rainbow Bridge", .rel = qol::ALLSAGE_FLOW, .kind = BRIDGE_GUARD });
	// every seed: Malon's later visits wait until her first one at Hyrule Castle is over (no double Malon and Talon)
	flow_edits.push({ .what = "Malon and Talon", .rel = qol::MALON_STEP_FLOW, .kind = MALON_VISITS });
	if (st.flag(SKIP_DEKU_TALK) && !st.is(OPEN_FOREST, "open")) flow_edits.push({ .what = "Skip the Great Deku Tree's Talk", .rel = faststart::MIDO_FLOW, .kind = DEKU_MEETING });
	if (st.flag(QUICK_CHESTS)) flow_edits.push({ .what = "Chests Without Cutscene", .rel = faststart::CHEST_FLOW, .kind = QUICK_CHEST });
	if (st.flag(SKIP_EPONA_RACE)) flow_edits.push({ .what = "Skip Epona Race", .rel = faststart::EPONA_SONG_FLOW, .kind = EPONA });
	// every seed: rupees, ammo, hearts and Gold Skulltula tokens picked up without the item-get scene (basic_pickups)
	flow_edits.push({ .what = "Basic pickups without the item-get scene", .rel = basic_pickups::GET_FLOW_PATH, .kind = QUICK_BASIC_GET });
	// and the same in the get the game plays when Link can't take his pose (in the air, in the water, no room)
	flow_edits.push({ .what = "Basic pickups without the item-get scene", .rel = basic_pickups::WITHOUT_PLAYER_FLOW_PATH, .kind = QUICK_BASIC_GET_WITHOUT_PLAYER });
	qol::DigSpotGift[] dig_spot_gifts = dampe_dig_spot_gifts(a, game_world, plan, locs, placed, progress)!;
	patches.end_step();
	if (dig_spot_gifts.len > 0) progress.log("Shuffle Dampe's Dig Spots: %d dig spots give their items on the first dig", dig_spot_gifts.len);
	foreach (fe : flow_edits)
	{
		Latest orig = patches.read(fe.rel)!;
		char[]? new_flow = run_flow_edit(s, fe, orig.data, dig_spot_gifts, progress);
		if (catch failure = new_flow)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "%s: %s is not as expected in this romfs (%s); turn the setting off",
					fe.what, fe.rel, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(fe.rel, orig, new_flow)!;
		progress.log("%s: %s changed", fe.what, fs::basename(fe.rel));
		patches.end_step();
	}

	// every seed: a Great Fairy's "already rewarded" check reads her own reward flag, not her vanilla reward owned
	// (great_fairy_rewards; after the item edits of the same flows, on their latest versions)
	foreach (fountain : great_fairy_rewards::FOUNTAINS)
	{
		String rel = great_fairy_rewards::flow_path(a, fountain);
		Latest orig = patches.read(rel)!;
		char[]? new_flow = great_fairy_rewards::remember_reward_per_fountain(s, orig.data, fountain, progress);
		if (catch failure = new_flow)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "Great Fairy rewards: %s is not as expected in this romfs (%s)", rel, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(rel, orig, new_flow)!;
		patches.end_step();
	}
	progress.log("Great Fairies: each fountain gives its reward until her own reward scene has played");

	// every seed: each Great Fairy appears whether or not Link owns Din's Fire (great_fairy_rewards)
	{
		String rel = great_fairy_rewards::TRIFORCE_MARK_FLOW_PATH;
		Latest orig = patches.read(rel)!;
		char[]? new_flow = great_fairy_rewards::open_every_fountain_without_dins_fire(s, orig.data, progress);
		if (catch failure = new_flow)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "Great Fairies: %s is not as expected in this romfs (%s)", rel, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(rel, orig, new_flow)!;
		patches.end_step();
	}
	progress.log("Great Fairies: every fountain opens without Din's Fire");

	// every seed: the windmill man teaches until his own song scene has played, not until Link owns the Song of
	// Storms (qol says why)
	{
		Latest windmill_flow = patches.read(qol::WINDMILL_MAN_FLOW)!;
		char[]? new_flow = qol::windmill_teaches_until_its_song_is_given(s, windmill_flow.data, progress);
		if (catch failure = new_flow)
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: Song from Windmill: %s not changed (%s); owning the Song of Storms shuts the check",
				fs::basename(qol::WINDMILL_MAN_FLOW), progress.failure_message());
		}
		else
		{
			patches.emit_zs(qol::WINDMILL_MAN_FLOW, windmill_flow, new_flow)!;
			progress.log("Song from Windmill: the windmill man teaches until his song scene has played");
		}
		patches.end_step();
	}

	// every seed: the adult Rolling Goron can still be stopped and talked to after the Fire quest moved past him
	// (qol says why); its computed flags are added with the save data (gamedata add_rolling_goron_flags)
	if (gamedata::rolling_goron_fix_possible(game_world)!)
	{
		Latest fire_quest = patches.read(qol::FIRE_QUEST_FLOW)!;
		char[]? guarded = qol::rolling_goron_quest_guards(s, fire_quest.data, progress);
		if (catch failure = guarded)
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: Rolling Goron: %s not changed (%s); he can't be stopped after the Fire quest moves on",
				fs::basename(qol::FIRE_QUEST_FLOW), progress.failure_message());
		}
		else
		{
			if (qol::patch_rolling_goron_schedule(game_world, &patches, progress)!)
			{
				patches.emit_zs(qol::FIRE_QUEST_FLOW, fire_quest, guarded)!;
				progress.log("Rolling Goron: he can be stopped and talked to after the Fire quest moves on");
			}
		}
		patches.end_step();
	}
	else
	{
		progress.log("warning: Rolling Goron: Fire quest flags not as expected; he can't be stopped after the quest moves on");
	}

	// Ocarinas found in chests: after the chest scenes' item guide, the display actor is swapped for the real Ocarina
	// and its tutorial shown (ocarina_handover). After the flow edits, so Chests Without Cutscene is in place.
	ocarina_handover::Ocarina[] chest_ocarinas = ocarinas_in_chests(a, game_world, plan, &cloner, locs, placed)!;
	if (chest_ocarinas.len > 0)
	{
		foreach (rel : ocarina_handover::CHEST_FLOWS)
		{
			if (!game_world.files.exists(rel)) continue;
			Latest orig = patches.read(rel)!;
			char[]? finished = ocarina_handover::finish_chest_openings(a, orig.data, chest_ocarinas, rel, progress);
			if (catch failure = finished)
			{
				if (!is_not_as_expected(failure)) return failure~;
				progress.log("warning: %s not changed (%s); an Ocarina from a chest comes without its tutorial", fs::basename(rel), progress.failure_message());
				continue;
			}
			patches.emit_zs(rel, orig, finished)!;
			remember_changed_flow(a, &ocarina_changed_flows, rel, finished)!;
		}
		patches.end_step();
	}
	if (ocarina_changed_flows.len() > 0)
	{
		String[] events = storyskip::update_event_info(a, game_world, &patches, ocarina_changed_flows.array_view(), progress)!;
		progress.log("Ocarinas: swap and tutorial added to %d flows (event info updated for %d events)", ocarina_changed_flows.len(), events.len);
		patches.end_step();
	}

	if (st.flag(SKIP_STORY_SCENES))
	{
		// after the item edits: a skipped scene's item (read from the patched scene) is the randomized one
		storyskip::patch_story_scenes(game_world, &patches, progress, storyskip::SKIPS, "Skip Cutscenes", false)!;
		patches.end_step();
		// the song scenes a stage trigger starts itself (Sheik's Requiem of Spirit)
		storyskip::patch_standalone_song_scenes(game_world, &patches, progress)!;
		patches.end_step();
		// after the DoorOfTime skips: the first pull no longer stops in the Chamber of Sages as child
		storyskip::patch_first_trip_to_adult(game_world, &patches, progress)!;
		patches.end_step();
	}
	if (st.flag(SKIP_STORY_SCENES))
	{
		// the intros whose arrival also advances a quest (the others count as played in the save data)
		storyskip::patch_area_intros(game_world, &patches, progress)!;
		patches.end_step();
	}
	if (st.flag(SKIP_GANON_TRIALS))
	{
		// after the story / area skips, which change the same flow
		if (catch failure = qol::patch_ganon_trials(&patches, progress))
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "Skip Ganon's Trials: Defeat_Ganon is not as expected (%s); turn the setting off", progress.failure_message())~;
			}
			return failure~;
		}
		patches.end_step();
	}

	if (st.is(SHUFFLE_SONGS, "anywhere"))
	{
		usz songs = pickups::patch_song_models(game_world, &patches, &size_table, progress)!;
		progress.log("Songs Anywhere: %d songs show Sheik's harp in chests, gifts and shops", songs);
		patches.end_step();
	}
	// character gifts holding an Ocarina show its chest display actor (npcrewards built_prop_item_base says why);
	// built here so cloner.finish writes its table rows. The list of changed gifts is used again below, so it is in
	// the generation arena.
	npcrewards::Changed[] changed_gifts = npcrewards::changed_locations(a, plan, placed);
	List{npcrewards::BuiltProp} gift_built_props;
	gift_built_props.init(a);
	foreach (gift : changed_gifts)
	{
		String item_base = npcrewards::built_prop_item_base_in(game_world.progressive_lines(), game_world.items.name(gift.item));
		if (item_base.ptr == null) continue;
		String prop_actor = cloner.chest_display_actor(item_base)!;
		if (prop_actor.ptr == null) continue;
		gift_built_props.push({ .item = gift.item, .actor = prop_actor });
	}

	// world pickups and shelves: RSDB rows and size-table entries
	cloner.finish()!;
	patches.end_step();

	if (st.flag(BAG_BOMBS_NO_BRACELET))
	{
		// Bag bombs share one LiftableParam resource path; every pack that carries a copy must agree, otherwise
		// whichever pack loads first decides. Bomb flowers keep their own (bracelet) grade.
		foreach (rel : BOMB_PACKS)
		{
			if (!game_world.files.exists(rel)) continue;
			// the scratch memory is cleared after every pack (also the ones skipped below)
			defer patches.end_step();
			Latest orig = patches.read(rel)!;
			sarc::Entry entry;
			bool? found = sarc::find_file(s, orig.data, BOMB_LIFT_PARAM, &entry);
			if (catch failure = found)
			{
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				return bytes::INVALID_DATA~;
			}
			if (!found) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", rel, BOMB_LIFT_PARAM)~;
			char[] sub = entry.data;
			int128? grade = byml::load_dict(s, sub)!.get_int("LiftGrade");
			if (catch grade) continue;
			if (grade != BRACELET_GRADE) continue;
			char[] new_sub = byml::patch_root_u32(s, sub, "LiftGrade", DEFAULT_GRADE)!;
			List{char} out;
			out.init(s);
			out.push_all(orig.data[:entry.start]);
			out.push_all(new_sub);
			out.push_all(orig.data[entry.end..]);
			patches.emit_zs(rel, orig, out.array_view())!;
		}
	}

	bool bridge_ok = st.flag(SHUFFLE_OCARINAS) && qol::patch_ocarina_bridge(game_world, &patches, progress)!;
	patches.end_step();

	// three ways to own a start item: a save-data default (IsGet + pouch count: songs, single items), the game's own
	// pouch action for ocarinas (it records which ocarina Link holds), or, for anything else (bags, ammo, rupees,
	// hearts, medallions, tokens...), the gift call at the end of the opening (faststart give_at_start)
	StringList start_by_event;
	start_by_event.init(a);
	StringList start_gifts;
	start_gifts.init(a);
	StringList start_items;
	start_items.init(a);
	List{usz} start_ids;
	start_ids.init(a);
	// the Spiritual Stones and medallions a new game starts with, in hand-over order (the medallions menu names them)
	StringList start_rewards;
	start_rewards.init(a);
	foreach (index, is_start : plan.start_locs)
	{
		if (is_start) start_ids.push((usz)index);
	}
	usz[] start_id_order = start_ids.array_view();
	sort::quicksort(start_id_order, &compare_location_ids, locs);
	// a progressive item handed over at the start can't branch: the first copy of a line is its first tier, the
	// next copy the second, and so on (nothing of the line is owned before the start)
	HashMap{String, usz} start_copies;
	start_copies.init(a);
	List{ItemId} all_start_items;
	all_start_items.init(a);
	foreach (index : start_id_order)
	{
		ItemId check_item = item_or(placed[index], plan.fixed[index], fill::NO_ITEM);
		if (check_item == fill::NO_ITEM) continue;
		all_start_items.push(check_item);
	}
	// the Starting Inventory and a test plan's start items, handed over the same ways, after the start checks' (a
	// progressive one gives the next tier after theirs)
	all_start_items.push_all(plan.start_inventory);
	// (Start With One Heart: a test plan's heart items are left out too, as the Starting Inventory's are in fill)
	if (inputs.test_start)
	{
		foreach (test_item : inputs.test_start.items)
		{
			if (st.flag(HARDCORE_ONE_HEART_START) && fill::is_heart_item(plan.item_name(test_item))) continue;
			all_start_items.push(test_item);
		}
	}
	foreach (placed_item : all_start_items)
	{
		ItemId item = placed_item;
		Chain* chain = fill::progressive_chain_of(plan, placed_item);
		if (chain)
		{
			usz copies_before = start_copies.get(chain.key) ?? 0;
			progressive::Tier tier = chain.tiers[min(copies_before, (usz)chain.tiers.len - 1)];
			start_copies.set(chain.key, copies_before + 1);
			item = items.intern(tier.key);
		}
		String actor = require_actor(a, game_world, item, EVENT, progress)!;
		if (textpatches::is_dungeon_reward(actor) && !flows::contains(start_rewards.array_view(), actor)) start_rewards.push(actor);
		if (flows::contains(&faststart::START_BY_EVENT, actor))
		{
			start_by_event.push(actor);
			continue;
		}
		bool? grantable = plan.grantable(item);
		if (catch failure = grantable) return map_fill(failure)~;
		if (grantable)
		{
			start_items.push(actor);
		}
		else
		{
			start_gifts.push(actor);
		}
	}
	// a Slingshot or Bow in the start items brings its base bag at the start, added silently like an ocarina (found
	// in the game, the ActionGuide hook adds it: basebags)
	StringList start_weapons;
	start_weapons.init(a);
	start_weapons.push_all(start_items.array_view());
	start_weapons.push_all(start_gifts.array_view());
	start_weapons.push_all(start_by_event.array_view());
	foreach (actor : start_weapons)
	{
		String bag = basebags::base_bag_of(actor);
		if (bag.ptr == null) continue;
		if (game_world.actor_exists(bag) && !flows::contains(start_by_event.array_view(), bag)) start_by_event.push(bag);
	}
	// the shelves' computed flags, each once, sorted
	gamedata::ShopPresence[] presences = shop_presences.array_view();
	sort::quicksort(presences, &compare_presences);
	List{gamedata::ShopPresence} unique;
	unique.init(a);
	foreach (p : presences)
	{
		if (unique.len() > 0 && presence_equals(unique[unique.len() - 1], p)) continue;
		unique.push(p);
	}
	// Starting Age: Adult's save data, then a test plan's (applied last, after the settings' own)
	bool start_adult = plan.options.start_adult;
	List{gamedata::Change} age_changes;
	age_changes.init(a);
	if (start_adult)
	{
		foreach (change : teststart::ADULT_START_CHANGES) age_changes.push(change);
		// the opened door (door) opens from quest step Ready on, as with Door of Time: Open; Skip Child Zelda
		// already moves the quest further
		if (!st.flag(SKIP_CHILD_ZELDA)) age_changes.push(gamedata::enum_change(gamedata::DOOR_QUEST_ENUM, gamedata::DOOR_QUEST_STEP));
	}
	if (st.flag(SKIP_NPC_DIALOGS))
	{
		// the long story talks that only talk count as heard (npcdialogs)
		String[] heard = npcdialogs::heard_flags(a, game_world)!;
		gamedata::Change[] heard_changes = npcdialogs::changes(a, game_world, heard)!;
		age_changes.push_all(heard_changes);
		progress.log("Skip NPC Dialogs: %d story talks count as heard", heard_changes.len);
	}
	if (inputs.test_start) age_changes.push_all(inputs.test_start.changes);
	gamedata::Change[] test_changes = age_changes.array_view();
	bool? gamedata_applied = gamedata::apply(s, game_world, &patches, st, progress, bridge_ok, start_items.array_view(),
		unique.array_view(), test_changes);
	if (catch failure = gamedata_applied)
	{
		if (failure == patchset::NOT_AS_EXPECTED)
		{
			return progress.fail(SETTING_FAILED, "Items Shuffled Per Shop: %s; turn the setting off", progress.failure_message())~;
		}
		return failure~;
	}
	bool gd_ok = gamedata_applied;
	patches.end_step();
	String[] opening_gifts = start_gifts.array_view();
	if (start_by_event.len() > 0 || opening_gifts.len > 0)
	{
		defer patches.end_step();
		String rel = faststart::START_ITEM_FLOW;
		// after Skip Opening Movie's edit of the same flow, if any
		Latest orig = patches.read(rel)!;
		char[]? new_flow = faststart::give_at_start(s, orig.data, start_by_event.array_view(), opening_gifts, progress);
		if (catch failure = new_flow)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "Start items: %s is not as expected in this romfs (%s)", rel, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(rel, orig, new_flow)!;
		if (opening_gifts.len > 0)
		{
			evfl::Document doc = evfl::read(s, new_flow)!;
			storyskip::ChangedFlow[1] opening = { { .name = "OpeningEvent", .flowchart = doc.flowchart } };
			String[]? updated = storyskip::update_event_info(s, game_world, &patches, &opening, progress);
			if (catch failure = updated)
			{
				if (is_not_as_expected(failure))
				{
					return progress.fail(SETTING_FAILED, "Start items: the opening's event info could not be updated (%s)", progress.failure_message())~;
				}
				return failure~;
			}
		}
		StringList all;
		all.init(a);
		all.push_all(start_by_event.array_view());
		all.push_all(opening_gifts);
		progress.log("Start items handed over when a new game starts: %s", join_names(a, all.array_view()));
	}
	// the new game's start: the medallions menu, Starting Age: Adult and a test plan's start (a test plan's spawn wins
	// over the adult start's place; the adult start's quests, flags and Master Sword stay)
	// the medallions menu only opens when the start hands over a Spiritual Stone or a medallion: without one its
	// "added to Key Items" line would be empty (test report: the menu played with an empty text box)
	teststart::OpeningStart opening_start = { .open_important_menu = start_rewards.len() > 0 };
	if (start_adult)
	{
		opening_start.quest_steps = &teststart::ADULT_START_QUESTS;
		opening_start.flags = &teststart::ADULT_START_FLAGS;
		opening_start.equip = &teststart::ADULT_START_EQUIP;
		if (adult_in_place)
		{
			opening_start.has_in_place = true;
			opening_start.in_place = teststart::ADULT_START_PLACE;
		}
	}
	if (inputs.test_start)
	{
		// a test plan's own spawn: the normal opening, with the change at its end
		if (inputs.test_start.has_warp)
		{
			opening_start.has_warp = true;
			opening_start.warp = inputs.test_start.warp;
		}
		opening_start.has_time_hour = inputs.test_start.has_time_hour;
		opening_start.time_hour = inputs.test_start.time_hour;
	}
	// nothing to add (a child start without a Stone or medallion at the start, no test plan start): the opening
	// stays the game's (start_at_spawn refuses an empty start)
	if (!opening_start.is_empty())
	{
		// after the start items' edit of the same flow, so the scene change comes after the items are handed over
		defer patches.end_step();
		Latest orig = patches.read(teststart::OPENING_FLOW)!;
		teststart::SpawnResult? spawned = teststart::start_at_spawn(s, orig.data, opening_start, progress);
		if (catch failure = spawned)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "New game start: %s is not as expected (%s)", teststart::OPENING_FLOW, progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit_zs(teststart::OPENING_FLOW, orig, spawned.data)!;
		if (opening_start.open_important_menu && !opening_start.has_warp) progress.log("New game: the medallions menu opens once at the start");
	}
	// the event checks that hand over a Spiritual Stone or a medallion: the medallions menu opens after them too
	// (rewardmenu); a check handed over at the start is the start's
	List{rewardmenu::RewardHandOver} reward_hand_overs;
	reward_hand_overs.init(a);
	foreach (index, &l : locs)
	{
		if (l.event_refs.len == 0 || plan.start_locs[index]) continue;
		ItemId item = item_or(placed[index], plan.fixed[index], l.vanilla);
		String actor = game_world.handed_out_actor_for_id(a, item, EVENT);
		if (actor.ptr == null) continue;
		if (!textpatches::is_dungeon_reward(actor)) continue;
		StringList rels;
		rels.init(a);
		foreach (r : l.event_refs)
		{
			if (!flows::contains(rels.array_view(), r.rel)) rels.push(r.rel);
		}
		reward_hand_overs.push({ .location = l.name, .rels = rels.array_view(), .actor = actor });
	}
	bool start_menu = opening_start.open_important_menu && !opening_start.has_warp;
	// the menu's line: the start's rewards when only the start opens it; "Added to Key Items" when rewards found
	// later open it too (textpatches write_start_reward_text)
	bool menu_line_names_start = start_menu && reward_hand_overs.len() == 0;
	bool menu_line_changed = start_menu || reward_hand_overs.len() > 0;
	if (menu_line_changed)
	{
		defer patches.end_step();
		String[] named = menu_line_names_start ? start_rewards.array_view() : (String[]){};
		if (catch failure = textpatches::write_start_reward_text(game_world, &patches, named, progress))
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "The medallions menu's text: %s", progress.failure_message())~;
			}
			return failure~;
		}
		if (menu_line_names_start)
		{
			progress.log("New game: the medallions menu names %s", join_names(a, start_rewards.array_view()));
		}
		else
		{
			progress.log("The medallions menu says \"Added to Key Items\" (it opens after Spiritual Stones and medallions from event checks)");
		}
	}
	if (adult_in_place)
	{
		// the new game loads adult Castle Town instead of Kokiri Forest (teststart first_area_adult)
		defer patches.end_step();
		String rel = teststart::FIRST_AREA_SEQUENCE;
		Latest? read_sequence = patches.read(rel);
		if (catch failure = read_sequence)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return progress.fail(SETTING_FAILED, "Starting Age: Adult: %s couldn't be read; start as child", rel)~;
		}
		Latest orig = read_sequence;
		char[]? new_sequence = teststart::first_area_adult(s, orig.data, progress);
		if (catch failure = new_sequence)
		{
			if (failure == patchset::NOT_AS_EXPECTED)
			{
				return progress.fail(SETTING_FAILED, "Starting Age: Adult: %s; start as child", progress.failure_message())~;
			}
			return failure~;
		}
		patches.emit(rel, orig.data, new_sequence, zstd::NO_DICTIONARY, false)!;
		progress.log("Starting Age: Adult (a new game loads the Temple of Time as adult, at the Prelude of Light spot, with the Master Sword)");
	}

	if (st.flag(SARIA_SONG_OCARINA))
	{
		if (gd_ok)
		{
			qol::patch_saria_song(game_world, &patches, progress, gamedata::SARIA_GATE_OLD, gamedata::SARIA_GATE_NEW)!;
		}
		else
		{
			progress.log("warning: could not add the ocarina save flag; Saria's Song still needs Zelda");
		}
	}
	if (st.is(OPEN_FOREST, "open")) (void)qol::patch_open_forest_mido(&patches, progress)!;
	if (st.flag(SKIP_CHILD_ZELDA)) (void)qol::patch_kokiri_schedules(game_world, &patches, progress)!;
	if (st.is(OPEN_ZORA, "open")) (void)qol::patch_open_zora_arrival(&patches, progress, gamedata::ZORA_OPEN_QUEST_STEP)!;
	// an adult start needs the door open (OotrR forces Door of Time: Open with it): child Link walks out through it
	if ((st.is(OPEN_DOOR, "open") || start_adult) && !door::patch_open_door(&patches, progress)!)
	{
		if (start_adult)
		{
			return progress.fail(SETTING_FAILED, "Starting Age: Adult needs the Door of Time open, which could not be applied to this romfs; start as child")~;
		}
		return progress.fail(SETTING_FAILED, "Door of Time: Open could not be applied to this romfs; set the Door of Time to Closed")~;
	}
	// every seed: the logic counts on changing age whenever Link has been adult (pedestal)
	if (!pedestal::patch_adult_pedestal(game_world, &patches, progress)!)
	{
		progress.log("warning: the adult Master Sword pedestal may only work after the Forest Temple in this seed");
	}
	patches.end_step();
	// Title Screen Subtitle: the randomizer's name under the title screen's logo (titlelogo)
	if (st.flag(TITLE_SUBTITLE))
	{
		titlelogo::patch_title_subtitle(game_world, &patches, inputs.cache, progress)!;
		patches.end_step();
	}
	// Cosmetics: Navi's colors (navi_colors); left out when every color is the game's own
	if (inputs.cosmetics.changes_navi_colors())
	{
		navi_colors::patch_navi_colors(&patches, &inputs.cosmetics, progress)!;
		patches.end_step();
	}
	// Cosmetics: the tunics' colors (tunic_colors); left out when every tunic keeps the game's color
	if (inputs.cosmetics.changes_tunic_colors())
	{
		tunic_colors::patch_tunic_colors(&patches, &size_table, &inputs.cosmetics, progress)!;
		patches.end_step();
	}
	// Cosmetics: the hearts' and magic meter's colors (hud_colors), after the title screen's subtitle: both are in
	// the Common texture archive, and this step recolors the subtitled one
	if (inputs.cosmetics.changes_hud_colors())
	{
		hud_colors::patch_hud_colors(&patches, &inputs.cosmetics, progress)!;
		patches.end_step();
	}
	if (!st.is(SHUFFLE_SONGS, "vanilla")) qol::patch_song_teaching(game_world, &patches, progress)!;
	if (st.flag(SHUFFLE_WEIRD_EGG)) qol::patch_egg_hatch_guard(&patches, progress)!;
	if (st.flag(DODONGO_BAG_BOMBS) && !qol::patch_dodongo_bag_bombs(game_world, &patches, &size_table, progress)!)
	{
		// the logic already counted bag bombs for the entrance, so the seed would not be safe
		return progress.fail(SETTING_FAILED, "Dodongo's Cavern boulder not recognised in this romfs; turn off 'Bag Bombs Open Dodongo's Cavern'")~;
	}
	if (st.flag(ANJU_ONE_CUCCO)) qol::patch_anju(game_world, &patches, progress, 1)!;
	if (st.flag(BIG_POE_ONE)) (void)qol::patch_big_poe_one(&patches, progress)!;
	// the small flow edits above each touch one or two files, so they share one step
	patches.end_step();

	// every seed: bombs, Bombchus, arrows, Deku Seeds and Nuts dropped by pots, grass and enemies give three times as much
	// (ammo_drops: the pickups' own amounts, not the drop tables)
	ammo_drops::triple_ammo_drops(game_world, &patches, &size_table, progress)!;
	patches.end_step();

	// Hardcore: Scarce Heart Drops (hardcore); after the pots and enemies have their own changes, which it keeps
	if (st.flag(HARDCORE_SCARCE_HEART_DROPS))
	{
		hardcore::make_heart_drops_scarce(game_world, &patches, &size_table, progress)!;
		patches.end_step();
	}
	// Hardcore: Start With One Heart (hardcore): the new game's own Life and MaxLife; the save defaults are set too
	if (st.flag(HARDCORE_ONE_HEART_START))
	{
		hardcore::patch_one_heart_new_game(&patches, progress)!;
		patches.end_step();
	}
	// Hardcore: Death Erases the Save (hardcore); its saved flag is added with the save data (gamedata apply)
	if (st.flag(HARDCORE_DELETE_SAVE_ON_DEATH))
	{
		hardcore::patch_death_erases_save(&patches, progress)!;
		patches.end_step();
	}

	if (st.flag(SKIP_CUTSCENES))
	{
		defer patches.end_step();
		// One shared component blocks skipping (opening, credits, title demos); switch it off.
		if (game_world.files.exists(SKIP_SETTING))
		{
			Latest orig = patches.read(SKIP_SETTING)!;
			byml::Dict* root = byml::load_dict(s, orig.data)!;
			if (try skip_value = root.get("IsDisableSkip"))
			{
				if (skip_value.is_truthy())
				{
					root.put("IsDisableSkip", byml::bool_value(false));
					patches.emit(SKIP_SETTING, orig.data, byml::dump_default(s, byml::dict_value(root))!, zstd::NO_DICTIONARY, false)!;
				}
			}
		}
		else
		{
			progress.log("warning: cutscene skip setting not found in this romfs; skipped");
		}
	}

	// character gifts and minigames: the model they show and the lines that name the reward follow the shuffled item
	// (the list is used by both steps, so it is in the generation arena)
	npcrewards::Changed[] changed = changed_gifts;
	if (menu_line_names_start)
	{
		// the Deku Tree's display shares the medallions menu's line, which then names the start's rewards
		if (catch failure = npcrewards::use_item_window_for_kept_important_displays(game_world, &patches, changed, progress))
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "The Deku Tree's reward window: %s", progress.failure_message())~;
			}
			return failure~;
		}
		patches.end_step();
	}
	if (changed.len > 0)
	{
		if (catch failure = npcrewards::swap_models(game_world, &patches, changed, gift_built_props.array_view(), progress))
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: reward models left as they are (%s)", progress.failure_message());
		}
		patches.end_step();
		if (catch failure = npcrewards::write_text(game_world, &patches, changed, progress))
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: reward text left as it is (%s)", progress.failure_message());
		}
		patches.end_step();
	}
	// after the reward displays above: the medallions menu after each Stone and medallion an event check hands over
	if (reward_hand_overs.len() > 0)
	{
		usz? with_menu = rewardmenu::add_menu_after_reward_hand_overs(&patches, reward_hand_overs.array_view(), progress);
		if (catch failure = with_menu)
		{
			if (is_not_as_expected(failure))
			{
				return progress.fail(SETTING_FAILED, "The medallions menu after rewards: %s", progress.failure_message())~;
			}
			return failure~;
		}
		patches.end_step();
		progress.log("Medallions menu: opens after %d Spiritual Stone / medallion hand-overs", with_menu);
	}

	// every seed: basic items from chests and gifts skip the item-get scene as world pickups do (basic_item_scenes).
	// After every other edit of these flows: their steps are found by what they do, the added ones too.
	foreach (scene_flow : basic_item_scenes::SCENE_FLOWS)
	{
		if (!game_world.files.exists(scene_flow.rel)) continue;
		Latest orig = patches.read(scene_flow.rel)!;
		char[]? without_scene = basic_item_scenes::skip_item_get_steps(s, orig.data, scene_flow, progress);
		if (catch failure = without_scene)
		{
			if (!is_not_as_expected(failure)) return failure~;
			progress.log("warning: %s not changed (%s); basic items there keep the item-get scene",
				fs::basename(scene_flow.rel), progress.failure_message());
			continue;
		}
		patches.emit_zs(scene_flow.rel, orig, without_scene)!;
		progress.log("Basic items from chests and gifts without the item-get scene: %s changed", fs::basename(scene_flow.rel));
		patches.end_step();
	}

	// last of the flow edits, so every other change to DoorOfTime is in: the altar tells the bridge requirement
	if (catch failure = textpatches::write_bridge_text(game_world, &patches, st, plan.barren_dungeons, progress))
	{
		if (!is_not_as_expected(failure)) return failure~;
		progress.log("warning: the Temple of Time altar couldn't show the bridge requirement (%s)", progress.failure_message());
	}
	patches.end_step();

	return write_files(gpa, a, game_world, &patches, &size_table, rt_rel, rt_dictionary, inputs.out_romfs, inputs.cache, progress);
}

<* Start locations by their id's bytes (Zig sorted start_ids with std.mem.order on the ids). *>
fn int compare_location_ids(usz first, usz second, Location[] locs) @local
{
	return fill::compare_bytes(locs[first].id, locs[second].id);
}

<* The order Python sorted the (name, condition, negated, owned) tuples in. Zig: lessPresence. *>
fn int compare_presences(gamedata::ShopPresence first, gamedata::ShopPresence second) @local
{
	int order = fill::compare_bytes(first.name, second.name);
	if (order != 0) return order;
	order = fill::compare_bytes(first.condition, second.condition);
	if (order != 0) return order;
	if (first.negated != second.negated) return first.negated ? 1 : -1;
	return fill::compare_bytes(first.owned, second.owned);
}

fn bool presence_equals(gamedata::ShopPresence first, gamedata::ShopPresence second) @local
{
	return first.name == second.name && first.condition == second.condition && first.negated == second.negated && first.owned == second.owned;
}

// ------------------------------------------------------------------------- Chest Size Matches Contents: keep-away areas

<* A chest of a patched stage file: its stage folder, where it stands and its size now. *>
struct ChestSpot @local
{
	String folder;
	double[3] spot;
	ChestSize size;
}

<* Adds the chests of stage file `rel` (patched, `actors`) to `spots`. `allocator` outlives the file's tree. *>
fn void remember_chest_spots(Allocator allocator, List{ChestSpot}* spots, String rel, byml::Array* actors) @local
{
	String folder = stage_folder_of(rel);
	if (folder.ptr == null) return;
	foreach (chest_value : actors.items)
	{
		byml::Dict*? chest = chest_value.as_dict();
		if (catch chest) continue;
		String? chest_actor = chest.get_string("Gyaml");
		if (catch chest_actor) continue;
		ChestSize size = chest_actor.ends_with(pickups::BIG_TIER_CHEST_SUFFIX) ? ChestSize.BIG : world::chest_size_of(chest_actor);
		if (size == NONE) continue;
		double[3]? spot = spot_of(chest);
		if (catch spot) continue;
		// the folder is a piece of `rel`, a key of the edit map, which lives in the generation arena
		spots.push({ .folder = folder, .spot = spot, .size = size });
	}
	(void)allocator;
}

<*
 Chest Size Matches Contents: each chest's keep-away area (DropKeepAwayArea_TBox_A_01 / _A_02, at the same spot as its
 chest, dump: Banc/KokiriForest) takes the size of the chest now there, so the space a big chest needs is kept clear
 as it is for the game's own big chests. Why every file of the chest's stage folder: the area can be in another of
 its files than the chest (Kokiri Forest's Deku Shield chest is in _Child_Static, its area in _Child_Dynamic).
 Returns how many areas changed. `keep` outlives the steps (each folder is one, its files' trees freed after it).
 Zig: matchKeepAwayAreasToChests.
*>
fn usz? match_keep_away_areas_to_chests(Allocator keep, PatchSet* patches, World* game_world, ChestSpot[] spots) @local
{
	Allocator a = patches.allocator;
	StringList folders;
	folders.init(keep);
	foreach (sp : spots)
	{
		if (!flows::contains(folders.array_view(), sp.folder)) folders.push(sp.folder);
	}
	usz moved = 0;
	foreach (folder : folders)
	{
		String dir = string::format(a, "Banc/%s", folder);
		String[]? names = game_world.files.list_dir(a, dir);
		if (catch names) continue;
		foreach (name : names)
		{
			if (!name.ends_with(".bcett.byml.zs") || name.starts_with("Demo_")) continue;
			String rel = string::format(a, "%s/%s", dir, name);
			Latest orig = patches.read(rel)!;
			byml::Document doc = byml::load(a, orig.data)!;
			if (!doc.has_root) continue;
			byml::Dict*? root = doc.root.as_dict();
			if (catch root) continue;
			byml::Array*? actors = root.get_array("Actors");
			if (catch actors) continue;
			usz changed = 0;
			foreach (area_value : actors.items)
			{
				byml::Dict*? area = area_value.as_dict();
				if (catch area) continue;
				String? current = area.get_string("Gyaml");
				if (catch current) continue;
				if (current != KEEP_AWAY_SMALL && current != KEEP_AWAY_BIG) continue;
				double[3]? area_spot = spot_of(area);
				if (catch area_spot) continue;
				foreach (sp : spots)
				{
					if (sp.folder != folder || !same_spot(sp.spot, area_spot)) continue;
					String wanted = sp.size == BIG ? KEEP_AWAY_BIG : KEEP_AWAY_SMALL;
					if (current != wanted)
					{
						area.put("Gyaml", byml::string_value(wanted));
						changed++;
					}
					break;
				}
			}
			if (changed > 0) patches.emit_zs(rel, orig, byml::dump_default(a, byml::dict_value(root))!)!;
			moved += changed;
		}
		patches.end_step();
	}
	return moved;
}

<* "Banc/KokiriForest/KokiriForest_Child_Dynamic.bcett.byml.zs" -> "KokiriForest" (a null String for none). *>
fn String stage_folder_of(String rel) @local
{
	if (!rel.starts_with("Banc/")) return pickups::NO_NAME;
	String rest = rel["Banc/".len..];
	sz? slash = rest.index_of_char('/');
	if (catch slash) return pickups::NO_NAME;
	return rest[:slash];
}

<* A placement's Translate (NOT_FOUND unless it is three numbers). Zig: spotOf / placementPosition. *>
fn double[3]? spot_of(byml::Dict* actor) @local
{
	byml::Array* translate = actor.get_array("Translate")!;
	if (translate.items.len() != 3) return NOT_FOUND~;
	double[3] out;
	foreach (index, value : translate.items) out[index] = value.as_float()!;
	return out;
}

const String KEEP_AWAY_SMALL @local = "DropKeepAwayArea_TBox_A_01";
const String KEEP_AWAY_BIG @local = "DropKeepAwayArea_TBox_A_02";

fn bool same_spot(double[3] first, double[3] second) @local
{
	for (usz axis = 0; axis < 3; axis++)
	{
		if (math::abs(first[axis] - second[axis]) > 0.01) return false;
	}
	return true;
}

<* Chest Size Matches Contents: big for a key item (is_chest_key_item), small for anything else. *>
fn ChestSize chest_size_for(Plan* plan, ItemId item) @local
{
	return is_chest_key_item(plan, item) ? ChestSize.BIG : ChestSize.SMALL;
}

<*
 A key item for Chest Size Matches Contents, as the classic randomizer's chest sizes: what the logic can need
 (logic::is_progression: weapons, tools, songs, Spiritual Stones, bottles, progressive upgrades, key rings and boss
 keys of their own) but the Gold Skulltula Tokens, the Medallions, and every Small Key and Boss Key.
*>
fn bool is_chest_key_item(Plan* plan, ItemId item) @local
{
	String name = plan.item_name(item);
	if (name == "Token_Gold") return false;
	if (logic::is_progression(item)) return true;
	if (fill::is_reward(name)) return true;
	if (try kind = fill::dungeon_item_type(name)) return kind == SMALL_KEYS || kind == BOSS_KEYS;
	return false;
}

// ------------------------------------------------------------------------- Chest Size Matches Contents: the opening
// A chest plays its opening from its GetEventName: the actor's default (blackboard GetEventName: Obj_TBox_A_02 and
// the big chests built from it play Dm_SY_Treasurebox, the long opening; Obj_TBox_A_01 and Obj_TBox_A_06 play
// Dm_SY_TreasureboxSmall, the short one), or the stage's own (Dynamic GetEventName). The stage's own events add a Navi
// comment or a camera move and then play one of the two (dump: every EventTransition to them). Most play the long
// opening, as the dungeon maps, compasses and boss keys were in big chests; Mido's house chests play the short one.
// Moved into a chest of the other size, the opening didn't match it (0.8.3 test report): such a chest gets the
// opening of its size instead, losing the Navi comment.
const String BIG_CHEST_OPENING @local = "Dm_SY_Treasurebox";
const String SMALL_CHEST_OPENING @local = "Dm_SY_TreasureboxSmall";
<* the stage's own chest events that play the short opening (Dm_SY_TreasureboxSmall:Success_MidoHouse) *>
const String[1] OWN_EVENTS_WITH_SMALL_OPENING @local = { "KokiriForest_TreasureBox_NaviChatOff" };
<*
 the stage's own chest events left as they are: they do more than show the opening (a story flag: the Serenade of
 Water's SageOfWater_GetWaterSerenade; Nabooru taken away), or belong to a minigame's chests, which keep their sizes
*>
const String[2] OWN_EVENTS_KEPT @local = { "SageOfWater_MelodyGet_Water", "SageOfSpirit_NaboorIsTakenAway" };
const String MINIGAME_EVENT_PREFIX @local = "MiniGame_";

<* The size of the opening a chest's GetEventName (`event`, a null String: the actor's default) plays. *>
fn ChestSize opening_size_of(String event, ChestSize chest_size) @local
{
	if (event.ptr == null) return chest_size;
	if (event == SMALL_CHEST_OPENING || flows::contains(&OWN_EVENTS_WITH_SMALL_OPENING, event)) return SMALL;
	return BIG;
}

<* The size of chest actor `chest_actor`, the big chests built to check what the player owns included. *>
fn ChestSize final_chest_size(String chest_actor) @local
{
	if (chest_actor.ends_with(pickups::BIG_TIER_CHEST_SUFFIX))
	{
		return world::chest_size_of(chest_actor[:chest_actor.len - pickups::BIG_TIER_CHEST_SUFFIX.len]);
	}
	return world::chest_size_of(chest_actor);
}

<* Chest Size Matches Contents: the chest plays the opening of its (final) size. Zig: matchChestOpeningToSize. *>
fn void match_chest_opening_to_size(byml::Dict* chest)
{
	ChestSize chest_size = final_chest_size(chest.get_string("Gyaml") ?? "");
	if (chest_size == NONE) return;
	String own_event = pickups::NO_NAME;
	if (try dynamic = chest.get_dict("Dynamic"))
	{
		if (try name = dynamic.get_string("GetEventName")) own_event = name;
	}
	if (own_event.ptr != null)
	{
		if (flows::contains(&OWN_EVENTS_KEPT, own_event) || own_event.starts_with(MINIGAME_EVENT_PREFIX)) return;
	}
	if (opening_size_of(own_event, chest_size) == chest_size) return;
	byml::Dict* dynamic = chest.ensure_dict("Dynamic");
	dynamic.put("GetEventName", byml::string_value(chest_size == BIG ? BIG_CHEST_OPENING : SMALL_CHEST_OPENING));
}

<*
 The chest of size `size` that checks what the player owns, in place of `original_chest`, or a null String when there
 is none: the game's small one (world::conditional_chest_actor); a big one only with Chest Size Matches Contents
 (pickups big_tier_chest), and the small one when that can't be made. A chest without sizes (an invisible chest) keeps
 its own answer. Zig: checkingChestOf.
*>
fn String? checking_chest_of(PickupCloner* cloner, String original_chest, ChestSize size, bool size_matches, Progress* progress) @local
{
	switch (size)
	{
		case NONE:
			return world::conditional_chest_actor(original_chest);
		case SMALL:
			return world::conditional_chest_actor(pickups::or_else(world::chest_of_size(original_chest, SMALL), original_chest));
		case BIG:
			if (!size_matches) return pickups::NO_NAME;
			String big_chest = world::chest_of_size(original_chest, BIG);
			if (big_chest.ptr == null) return pickups::NO_NAME;
			String made = cloner.big_tier_chest(big_chest)!;
			if (made.ptr != null) return made;
			progress.log("warning: no big chest that checks what you own; %s stays small for a progressive item", original_chest);
			return world::conditional_chest_actor(pickups::or_else(world::chest_of_size(original_chest, SMALL), original_chest));
	}
}

// --------------------------------------------------------------------------------------------- one placement

<*
 The edit of one placement: a chest's drop, a shelf's actor, a Skulltula's drop or a world pickup. `a` is the stage
 file's scratch memory (the actor tree's edits); `keep` holds the shop flag names, which outlive the stage file.
 `stand_in_needs`: the stand-in items of the progressive copies on shelves (progressive_pickups). `pot_keys`
 (Potsanity): the save keys of the pots holding items, changed after the stage files. `ice_trap_needs`: the trap
 items (ice_traps): a trap's spot is built from its trap item, which looks like another item, as a progressive copy's
 is from its stand-in. Zig: patchActor.
*>
fn void? patch_actor(Allocator a, Allocator keep, World* game_world, Plan* plan, PickupCloner* cloner,
	List{gamedata::ShopPresence}* shop_presences, progressive_pickups::Needs* stand_in_needs, ice_traps::Needs* ice_trap_needs,
	PotSaveKeys* pot_keys, byml::Dict* actor, StageEdit edit, bool quick_vanilla, bool refills, Progress* progress) @local
{
	Location* loc = &game_world.locations[(sz)edit.loc];
	ItemId item = edit.item;
	String name = game_world.items.name(item);
	// an Ice Trap: its own trap item (a null String for any other item)
	String trap_actor = ice_trap_needs.actor_at(edit.loc);
	switch (loc.kind)
	{
		case CHEST:
			String original_chest = actor.get_string("Gyaml") ?? "";
			// Chest Size Matches Contents: the size the item asks for; otherwise the chest's own
			ChestSize own_size = world::chest_size_of(original_chest);
			bool size_matches = plan.st.flag(CHEST_SIZE_MATCHES);
			// (an Ice Trap's chest is sized for the item it looks like)
			ItemId sized_for = trap_actor.ptr != null ? ice_trap_needs.look_at(edit.loc) : item;
			ChestSize wanted_size = (size_matches && own_size != NONE) ? chest_size_for(plan, sized_for) : own_size;
			if (edit.resize_only)
			{
				String sized = world::chest_of_size(original_chest, wanted_size);
				if (sized.ptr != null) actor.put("Gyaml", byml::string_value(sized));
				return;
			}
			byml::Dict* dynamic = actor.ensure_dict("Dynamic");
			if (try event = dynamic.get_string("GetEventName"))
			{
				if (flows::contains(&ITEM_GET_EVENTS, event) && (item != loc.vanilla || quick_vanilla))
				{
					// the chest's own event hands out its vanilla item again (unsaved), so drop it; with Skip Cutscenes
					// the vanilla sword also comes from the normal chest opening
					(void)dynamic.remove("GetEventName");
				}
			}
			// A progressive item: its line's stand-in item, as on the ground, which the item get turns into the next
			// tier (progressive_pickups). Why not the game's conditional chest (owns Drop__CheckActor ->
			// Drop__DropActor_Substitute) as before 0.8.5: with the Fairy Ocarina bought from a shelf, the Mido's
			// House chest gave the Fairy Ocarina again (0.8.5 test report, seed XYYQ7WMQZV), and it could only
			// choose between two tiers. The stand-in is exact for every tier.
			Chain* chain = fill::progressive_chain_of(plan, item);
			if (chain || trap_actor.ptr != null)
			{
				// (an Ice Trap: its trap item, dropped as a stand-in is)
				String sized = world::chest_of_size(original_chest, wanted_size);
				if (sized.ptr != null && sized != original_chest) actor.put("Gyaml", byml::string_value(sized));
				dynamic.put("Drop__DropActor", byml::string_value(chain ? chain.ground_pickup_item : trap_actor));
				(void)dynamic.remove("Drop__CheckActor");
				(void)dynamic.remove("Drop__DropActor_Substitute");
				return;
			}
			// the chest that checks what the player owns, of the wanted size, in this chest's place: the other chests
			// ignore Drop__CheckActor (world::conditional_chest_actor, pickups big_tier_chest)
			String conditional_actor = pickups::NO_NAME;
			// Deku Sticks and Nuts bring their base bag (basebags), so their chest gives them whatever is owned
			if (refills && fill::refill_container(name).ptr != null && !basebags::brings_its_bag(name))
			{
				conditional_actor = checking_chest_of(cloner, original_chest, wanted_size, size_matches, progress)!;
			}
			String container = conditional_actor.ptr != null ? fill::refill_container(name) : pickups::NO_NAME;
			if (container.ptr != null && game_world.actor_exists(container))
			{
				actor.put("Gyaml", byml::string_value(conditional_actor));
				// the game's own conditional chest: owns CheckActor -> Substitute, else DropActor
				String fallback = game_world.actor_for(a, fill::REFILL_FALLBACK, CHEST);
				if (fallback.ptr == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no chest actor for %s", fill::REFILL_FALLBACK)~;
				dynamic.put("Drop__DropActor", byml::string_value(fallback));
				dynamic.put("Drop__CheckActor", byml::string_value(container));
				dynamic.put("Drop__DropActor_Substitute", byml::string_value(require_actor(a, game_world, item, CHEST, progress)!));
				return;
			}
			String sized = world::chest_of_size(original_chest, wanted_size);
			if (sized.ptr != null && sized != original_chest) actor.put("Gyaml", byml::string_value(sized));
			dynamic.put("Drop__DropActor", byml::string_value(chest_shown_actor_of(a, game_world, plan, cloner, name, progress)!));
			(void)dynamic.remove("Drop__CheckActor");
			(void)dynamic.remove("Drop__DropActor_Substitute");
		case SHOP:
			// a new shelf actor that sells the item once, at its price (pickups, OotrR)
			// a progressive item: the shelf's own stand-in item, whose purchase hands over the next tier and whose
			// IsGet flag hides the shelf once bought (progressive_pickups)
			String event_actor = stand_in_needs.shelf_item_at(edit.loc);
			if (event_actor.ptr == null) event_actor = trap_actor;
			if (event_actor.ptr == null) event_actor = require_actor(a, game_world, item, EVENT, progress)!;
			String shelf_actor = cloner.shop_actor(event_actor, plan.shop_prices[edit.loc])!;
			// a big item (a Heart Container, a permanent upgrade) at half size on the shelf (pickups shop_shelf_scale)
			double shelf_scale = cloner.shop_shelf_scale(shelf_actor)!;
			rest_on_original_model_bottom(cloner, actor, shelf_actor, shelf_scale, true, loc.name)!;
			if (shelf_scale != 1.0)
			{
				byml::Array* scale = byml::array_create(a);
				for (usz axis = 0; axis < 3; axis++) scale.append(byml::float_value((float)shelf_scale));
				actor.put("Scale", byml::array_value(scale));
			}
			// an item whose model faces sideways (Sheik's harp for a song) turned to face the front (shop_shelf_turn)
			// (a song is only on a shelf with Songs Anywhere; the check names the setting it belongs to)
			double shelf_turn = plan.st.is(SHUFFLE_SONGS, "anywhere") ? cloner.shop_shelf_turn(shelf_actor) : 0.0;
			if (shelf_turn != 0.0)
			{
				byml::Array* rotation = byml::array_create(a);
				byml::Array*? old_rotation = actor.get_array("Rotate");
				for (usz axis = 0; axis < 3; axis++)
				{
					double angle = 0.0;
					if (try old = old_rotation)
					{
						if ((sz)axis < old.items.len()) angle = old.items[(sz)axis].as_float() ?? 0.0;
					}
					if (axis == 1) angle += shelf_turn;
					rotation.append(byml::float_value((float)angle));
				}
				actor.put("Rotate", byml::array_value(rotation));
			}
			actor.put("Gyaml", byml::string_value(shelf_actor));
			// sold once: the shelf is gone once the item is owned (its IsGet flag; Plan.sold_once)
			String owned = string::format(keep, "IsGet.%s", event_actor);
			byml::Dict* presence = byml::dict_create(a);
			String story_flag = "";
			bool story_negated = false;
			if (try story = actor.get_dict("Presence"))
			{
				story_flag = story.get_string("FlagName") ?? "";
				if (try negation = story.get("IsNegation")) story_negated = negation.is_truthy();
			}
			if (story_flag.len > 0)
			{
				// a shelf shown under a story condition of its own (the Kokiri Shop's two copies of each shelf, before /
				// after the Deku Tree): a new computed flag keeps that condition AND not owned
				String flag = string::format(keep, "Rando_Shop_%s_%s%s", event_actor, story_negated ? "Not_" : "", story_flag);
				// story_flag is a string of the stage tree, which is freed after this stage file
				String condition = story_flag.copy(keep);
				shop_presences.push({ .name = flag, .condition = condition, .negated = story_negated, .owned = owned });
				presence.put("FlagName", byml::string_value(flag));
				presence.put("IsCheckLazy", byml::bool_value(false));
				presence.put("IsNegation", byml::bool_value(false));
			}
			else
			{
				presence.put("FlagName", byml::string_value(owned));
				presence.put("IsCheckLazy", byml::bool_value(false));
				presence.put("IsNegation", byml::bool_value(true));
			}
			actor.put("Presence", byml::dict_value(presence));
		case POT:
			// Potsanity (0.9.2): every item stays in its pot, a gold copy of it that comes back each time its area
			// loads until its item is picked up, as a Gold Skulltula comes back until its token is
			// (pickups_pot_saves). The pot drops the item as a world pickup that falls to the ground like a rupee
			// and is collected by walking into it (pickups pot_drop_actor); the pickup saves the pot's key at the end
			// of its item get, and the key is made permanent and taken off the area's pot resets (after the stage
			// files: gamedata::change_pot_key_resets, unlink_item_spots_from_pot_resets), so the pot stays gone once
			// its item is taken. A progressive item is its line's pickup, which gives the next tier
			// (progressive_pickups). The Checklist tab follows the pot's key.
			byml::Dict* dynamic = actor.ensure_dict("Dynamic");
			Chain* line = fill::progressive_chain_of(plan, item);
			String world_actor = trap_actor.ptr != null ? trap_actor
				: line ? line.ground_pickup_item : require_actor(a, game_world, item, WORLD, progress)!;
			// the pot's drop table goes: it would drop its hearts or rupees next to the item
			(void)dynamic.remove("Drop__DropTable");
			String saving_pot = cloner.saving_gold_pot_actor(actor.get_string("Gyaml") ?? "")!;
			if (saving_pot.ptr != null)
			{
				actor.put("Gyaml", byml::string_value(saving_pot));
				dynamic.put("Drop__DropActor", byml::string_value(cloner.pot_drop_actor(world_actor)!));
				pot_keys.saved_when_item_taken.push(edit.hash);
				return;
			}
			// No such gold copy (the pot's files aren't as expected: logged): by item, as before 0.9.2 (0.8.7, the
			// player's choice after a pot thrown into water, lava or off the map took its item with it): an item
			// there is one of stays in its pot, which comes back until the item is owned; junk stays in its pot,
			// which comes back on every visit as a plain pot does; any other item (a Piece of Heart, a token, a key, a
			// bottle) lies in the pot's place instead of the pot. Why not those in a pot: the game pot saves its own
			// key when it breaks, and owning a Piece of Heart, a token or a key doesn't say which copy was picked up,
			// so a pot that came back would hand those out again on every visit.
			String owned_flag = pot_owned_once_flag(a, plan, actor, item)!;
			if (owned_flag.ptr != null || plan.is_junk(item))
			{
				// The pot drops the item as a world pickup, which falls to the ground like a rupee and is collected by
				// walking into it (pickups pot_drop_actor, which also rests its model on the floor; a token-based pickup
				// floated where the pot broke, test report FEAT086POTK). The pot stays the game's own and comes back
				// each time its area is entered again (its save key resets as an enemy's,
				// gamedata::change_pot_key_resets), dropping its item again; one holding an item there is one of is
				// gone once the item is owned (its Presence), so it can't be had twice.
				dynamic.put("Drop__DropActor", byml::string_value(cloner.pot_drop_actor(world_actor)!));
				if (owned_flag.ptr != null)
				{
					byml::Dict* presence = byml::dict_create(a);
					presence.put("FlagName", byml::string_value(owned_flag));
					presence.put("IsCheckLazy", byml::bool_value(false));
					presence.put("IsNegation", byml::bool_value(true));
					actor.put("Presence", byml::dict_value(presence));
					pot_keys.until_owned++;
				}
				mark_pot_holding_random_item(a, cloner, actor)!;
				pot_keys.coming_back.push(edit.hash);
			}
			else
			{
				// The item lies in the pot's place, as a freestanding item does: a walk-over pickup (pickups
				// world_actor) resting on the floor where the pot's bottom was, saved under the pot's own save key,
				// made permanent (gamedata::change_pot_key_resets), so it stays gone once taken. The Checklist tab
				// follows that key as it did the pot's.
				(void)dynamic.remove("Drop__DropActor");
				String placed_actor = cloner.world_actor(world_actor, true)!;
				rest_on_original_model_bottom(cloner, actor, placed_actor, 1.0, false, "")!;
				actor.put("Gyaml", byml::string_value(placed_actor));
				pot_keys.replaced_by_item.push(edit.hash);
			}
		case ROCK:
		case GRASS:
			// Rock Shuffle (0.9.2): the rock becomes a dark brown copy of itself (pickups brown_rock_actor) that comes
			// back each time its area loads until its item is picked up, as a Potsanity pot does (pickups_rocks,
			// pickups_pot_saves): thrown or broken, it drops the item as a world pickup that falls to the ground
			// (pickups pot_drop_actor), which saves the rock's key at the end of its item get; the key is made
			// permanent and taken off the area's resets with the pots' (after the stage files:
			// gamedata::change_pot_key_resets). Not tested in-game yet.
			//
			// Grass Patch Shuffle (0.9.2): the bush becomes a dry, yellow-brown copy of itself (pickups_dead_grass) that
			// comes back each time its area loads until its item is picked up, as a gold pot does: cut (or lifted,
			// burnt, blown up) it drops the item as a world pickup that falls to the ground (pickups pot_drop_actor),
			// which saves the bush's key at the end of its item get; the key is made permanent and taken off the
			// area's resets after the stage files (gamedata::change_pot_key_resets, unlink_item_spots_from_pot_resets),
			// so the bush stays cut once its item is taken. The Checklist tab follows the bush's key. Not tested
			// in-game yet.
			byml::Dict* dynamic = actor.ensure_dict("Dynamic");
			Chain* line = fill::progressive_chain_of(plan, item);
			String world_actor = trap_actor.ptr != null ? trap_actor
				: line ? line.ground_pickup_item : require_actor(a, game_world, item, WORLD, progress)!;
			// the rock's drop table, or the bush's own drop (its bug, Animal_Insect, or a drop table), goes: it would
			// come out next to the item
			(void)dynamic.remove("Drop__DropTable");
			bool is_rock = loc.kind == ROCK;
			String original_gyaml = actor.get_string("Gyaml") ?? "";
			String saving_copy = is_rock ? cloner.saving_brown_rock_actor(original_gyaml)! : cloner.saving_dead_grass_actor(original_gyaml)!;
			if (saving_copy.ptr != null)
			{
				actor.put("Gyaml", byml::string_value(saving_copy));
				dynamic.put("Drop__DropActor", byml::string_value(cloner.pot_drop_actor(world_actor)!));
				pot_keys.saved_when_item_taken.push(edit.hash);
				if (is_rock) pot_keys.brown_rocks++;
				return;
			}
			// No brown or dry copy (the rock's or bush's files aren't as expected: logged): the item lies in its place
			// as a walk-over pickup, saved for good under the rock's or bush's own key, as a pot's item did before 0.9.2
			(void)dynamic.remove("Drop__DropActor");
			String placed_actor = cloner.world_actor(world_actor, true)!;
			rest_on_original_model_bottom(cloner, actor, placed_actor, 1.0, false, "")!;
			actor.put("Gyaml", byml::string_value(placed_actor));
			pot_keys.replaced_by_item.push(edit.hash);
		case FAIRY:
			// Shuffle Fountain Fairies: the fairy becomes its item flying about as the fairy did (pickups fairy_actor:
			// a copy of the fairy that shows the item and gives it when touched), where the fairy was. The fountain's
			// logic module creates and deletes its fairies by placement (ActorLogicSimpleActor Logic_Create /
			// Logic_Delete), whatever actor the placement holds, so the item appears when the fairies would (the
			// Colossus oasis after the Song of Storms, a grotto on entering it). A progressive item is its line's own
			// pickup item, whose item get hands over the next tier (progressive_pickups). Not tested in-game yet.
			Chain* line = fill::progressive_chain_of(plan, item);
			String event_actor = line ? line.ground_pickup_item : require_actor(a, game_world, item, EVENT, progress)!;
			actor.put("Gyaml", byml::string_value(cloner.fairy_actor(event_actor)!));
			// its save key, kept for good once set (or added: the grottos' fairies had none), so the item stays gone
			// once taken and the save shows it taken (gamedata::fountain_fairy_keys_kept_for_good)
			pot_keys.fountain_fairies.push(edit.hash);
		case TREE:
			// Tree Shuffle: the autumn tree dropping its item, green for good once the item is taken (patches_trees)
			Chain* line = fill::progressive_chain_of(plan, item);
			String world_actor = trap_actor.ptr != null ? trap_actor
				: line ? line.ground_pickup_item : require_actor(a, game_world, item, WORLD, progress)!;
			patch_shuffled_tree(a, cloner, &pot_keys.shuffled_trees, actor, edit.hash, world_actor)!;
		case GS:
			// a token-based pickup: floats like a token, is collected by touch, and sets the Skulltula's save flag when
			// collected (pickups), consumables included
			byml::Dict* dynamic = actor.ensure_dict("Dynamic");
			// a progressive item: its line's own pickup item, whose item get hands over the next tier
			// (progressive_pickups)
			Chain* line = fill::progressive_chain_of(plan, item);
			String event_actor = trap_actor.ptr != null ? trap_actor
				: line ? line.ground_pickup_item : require_actor(a, game_world, item, EVENT, progress)!;
			dynamic.put("Drop__DropActor", byml::string_value(cloner.token_actor(event_actor)!));
		default:
			// an unchanged vanilla pickup keeps its own actor (and its own A/walk-over behaviour); a progressive item
			// is its line's own pickup item, whose item get hands over the next tier (progressive_pickups)
			Chain* line = fill::progressive_chain_of(plan, item);
			String world_actor = trap_actor.ptr != null ? trap_actor
				: line ? line.ground_pickup_item : require_actor(a, game_world, item, WORLD, progress)!;
			String placed_actor = cloner.world_actor(world_actor, item != loc.vanilla)!;
			rest_on_original_model_bottom(cloner, actor, placed_actor, 1.0, false, "")!;
			actor.put("Gyaml", byml::string_value(placed_actor));
	}
}

<* Potsanity: the save keys (placement hashes) of the pots holding a random item. Zig: PotSaveKeys. *>
struct PotSaveKeys @local
{
	<* gold pots that come back until their item is taken, whose key is then kept for good (pickups_pot_saves) *>
	UlongList saved_when_item_taken;
	<* pots that come back on entering their area again (junk on every visit, an item there is one of until owned) *>
	UlongList coming_back;
	<* how many of those are gone once their item is owned (pot_owned_once_flag) *>
	usz until_owned;
	<* Rock Shuffle: how many of saved_when_item_taken are brown rocks, not gold pots *>
	usz brown_rocks;
	<* pots replaced by their item, which stays gone for good once taken *>
	UlongList replaced_by_item;
	<*
	 Shuffle Fountain Fairies (the same kind of save key edit): every fairy replaced by its item, whose save key is
	 kept for good (or added, for the fairies that had none)
	*>
	UlongList fountain_fairies;
	<* Tree Shuffle: the trees holding a random item, whose taken flags are added to the save data (patches_trees) *>
	UlongList shuffled_trees;
}

fn void PotSaveKeys.init(&self, Allocator allocator)
{
	self.saved_when_item_taken.init(allocator);
	self.coming_back.init(allocator);
	self.replaced_by_item.init(allocator);
	self.fountain_fairies.init(allocator);
	self.shuffled_trees.init(allocator);
}

<*
 The actor that brings an area's pots back: when one of the pots its Links name is broken it is set off, and later
 it clears the save keys of all of them, whatever their ResetTypeValue.
*>
const String POT_RESET_ACTOR_NAME = "SupplyItemResetSystemActor";

<*
 Potsanity: takes the items lying in a pot's place (`replaced_pot_hashes`) off their stage's pot resets
 (POT_RESET_ACTOR_NAME), so no pot reset counts them as its pots. 0.8.9 report: the tokens and Pieces of Heart in the
 Castle Town gate room came back long after they were taken and counted again. The main cause was the save key's
 area reset group (gamedata::change_pot_key_resets takes the key out of it); this keeps the pot resets from naming
 spots that are no pots any more. Every pot reset of the game names only pots of its own stage file (checked over
 all 160 stage files), so one file at a time is enough. How many links were taken off.
 Zig: unlinkItemSpotsFromPotResets.
*>
fn usz unlink_item_spots_from_pot_resets(byml::Array* actors, ulong[] replaced_pot_hashes)
{
	if (replaced_pot_hashes.len == 0) return 0;
	usz unlinked = 0;
	foreach (actor_value : actors.items)
	{
		byml::Dict*? reset_actor = actor_value.as_dict();
		if (catch reset_actor) continue;
		if ((reset_actor.get_string("Gyaml") ?? "") != POT_RESET_ACTOR_NAME) continue;
		byml::Array*? links = reset_actor.get_array("Links");
		if (catch links) continue;
		sz link_index = 0;
		while (link_index < links.items.len())
		{
			bool is_item_spot = false;
			if (try link = links.items[link_index].as_dict())
			{
				if (try destination = link.get_int("Dst"))
				{
					ulong linked_pot = (ulong)destination;
					foreach (hash : replaced_pot_hashes)
					{
						if (hash == linked_pot)
						{
							is_item_spot = true;
							break;
						}
					}
				}
			}
			if (is_item_spot)
			{
				links.items.remove_at(link_index);
				unlinked++;
			}
			else
			{
				link_index++;
			}
		}
	}
	return unlinked;
}

<*
 Potsanity: the flag ("IsGet.<actor>") that hides a pot holding `item` once the item is owned (Plan.owned_once_actor);
 a null String for any other item. A pot shown under a story condition of its own (its placement's Presence; two in
 the game) keeps that condition. Zig: potOwnedOnceFlag.
*>
fn String? pot_owned_once_flag(Allocator allocator, Plan* plan, byml::Dict* actor, ItemId item) @local
{
	if (@ok(actor.get("Presence"))) return pickups::NO_NAME;
	String? owned_once_actor = plan.owned_once_actor(item);
	if (catch failure = owned_once_actor)
	{
		// why: owned_once_actor only reads the finished plan, which places nothing, so a failed placement can't come
		// from it; reported as unexpected should that ever change
		if (failure == fill::PLACEMENT_FAILED) return patchset::NOT_AS_EXPECTED~;
		return failure~;
	}
	if (owned_once_actor.ptr == null) return pickups::NO_NAME;
	return string::format(allocator, "IsGet.%s", owned_once_actor);
}

<*
 Marks a pot holding a random item (Potsanity's tell): it becomes a gold copy of its pot (pickups gold_pot_actor, set up
 as the game sets up its Forest Temple pot). Should the copy not be made, the pot is made bigger instead
 (POT_WITH_ITEM_SCALE: a placement's Scale is a parameter of the placement alone, so only this pot changes), which was
 the tell before 0.9.2.
*>
fn void? mark_pot_holding_random_item(Allocator allocator, PickupCloner* cloner, byml::Dict* actor) @local
{
	String? pot = actor.get_string("Gyaml");
	if (try pot)
	{
		String gold = cloner.gold_pot_actor(pot)!;
		if (gold.ptr != null)
		{
			actor.put("Gyaml", byml::string_value(gold));
			return;
		}
	}
	byml::Array* scale = byml::array_create(allocator);
	for (usz axis = 0; axis < 3; axis++) scale.append(byml::float_value(POT_WITH_ITEM_SCALE));
	actor.put("Scale", byml::array_value(scale));
}

<* How much bigger a pot holding a random item is when it gets no gold copy (mark_pot_holding_random_item). *>
const float POT_WITH_ITEM_SCALE = 1.15f;

<*
 Shuffle Dampe's Dig Spots: each dig spot check's item, as the tour's flow edit hands it over
 (qol::dampe_prize_at_shield_grave); none when the setting is off.
 The spots bring nothing up out of the hole: the dig is the game's "nothing found" dig, then the item is handed over.
 Why: giving Dampe an actor in each spot's item's model to bring up (a copy of his Piece of Heart prize, listed among
 the actors he holds) kept Dampe himself from appearing in the Graveyard at all, even with his AI left as the game's
 (test reports 0.8.7: FIX087DAMPEHEART and DIAG087DAMPENOAI without him, FIX087DAMPEPOH with his held actors unchanged
 and him there). The Piece of Heart spot's prize still rises in its item's model (its own actor, dressed in place:
 write_patches). Zig: dampeDigSpotGifts.
*>
fn qol::DigSpotGift[]? dampe_dig_spot_gifts(Allocator allocator, World* game_world, Plan* plan, Location[] locs, ItemId[] placed, Progress* progress) @local
{
	List{qol::DigSpotGift} gifts;
	gifts.init(allocator);
	if (!plan.st.flag(SHUFFLE_DAMPE_DIG_SPOTS)) return gifts.array_view();
	foreach (index, &l : locs)
	{
		if (l.category != DIG) continue;
		event_locations::DampeDigSpot* spot = event_locations::dampe_dig_spot_named(l.name);
		if (spot == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s is not one of Dampe's dig spots", l.name)~;
		// every spot gives its item on the first dig, even its own Blue Rupee, so each one is a check the save marks
		ItemId item = item_or(placed[index], plan.fixed[index], l.vanilla);
		String actor = require_actor(allocator, game_world, item, EVENT, progress)!;
		// the game's own map, compass and keys credit the dungeon Link is in (fill::own_dungeon_item_fits_location
		// keeps them off these spots, as off the tour's prize)
		if (actor.starts_with("Item_Dungeon_"))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s can't give %s: it only counts inside its dungeon", l.name, actor)~;
		}
		gifts.push({ .soil = spot.soil, .dug_flag = spot.dug_flag, .actor = actor });
	}
	return gifts.array_view();
}

<*
 A shuffled shop shelf links to its board (Shop_Board_Bundle_*, the "x 10" sign under it: a Links entry of the shelf,
 Name "Reference"). The shelf is hidden once its item is owned (its Presence, set in patch_actor), but the board is an
 actor of its own and stayed (test report, 0.7.5: the Echo Gem bought, its board left). Each such board gets the
 shelf's Presence, so it goes with it.
 A shelf without a link (the Kokiri Shop's before-the-Deku-Tree copies) has its board standing at the same spot as an
 actor of its own, with the same story condition as the shelf had: the nearest such board within 0.75 m is taken.
 `shop_presences` gives each computed shelf flag's story condition. Zig: hideBoardsOfSoldShelves.
*>
fn void hide_boards_of_sold_shelves(Allocator allocator, byml::Array* actors, StageEdit[] edits, World* game_world, gamedata::ShopPresence[] shop_presences) @local
{
	foreach (shelf_value : actors.items)
	{
		byml::Dict*? shelf = shelf_value.as_dict();
		if (catch shelf) continue;
		ulong hash = (ulong)(shelf.get_int("Hash") ?? 0);
		bool is_shuffled_shelf = false;
		foreach (edit : edits)
		{
			if (edit.hash == hash && game_world.locations[(sz)edit.loc].kind == SHOP) is_shuffled_shelf = true;
		}
		if (!is_shuffled_shelf) continue;
		byml::Dict*? presence = shelf.get_dict("Presence");
		if (catch presence) continue;
		bool board_found = false;
		if (try links = shelf.get_array("Links"))
		{
			foreach (link_value : links.items)
			{
				byml::Dict*? link = link_value.as_dict();
				if (catch link) continue;
				if ((link.get_string("Name") ?? "") != "Reference") continue;
				int128? destination = link.get_int("Dst");
				if (catch destination) continue;
				ulong target = (ulong)destination;
				foreach (board_value : actors.items)
				{
					byml::Dict*? board = board_value.as_dict();
					if (catch board) continue;
					ulong board_hash = (ulong)(board.get_int("Hash") ?? 0);
					if (board_hash != target) continue;
					if (!(board.get_string("Gyaml") ?? "").starts_with("Shop_Board_")) continue;
					board.put("Presence", byml::dict_value(presence).clone(allocator));
					board_found = true;
				}
			}
		}
		if (board_found) continue;

		// the story condition the shelf had before its sold-once flag (none: a shelf shown at all times)
		String shelf_flag = presence.get_string("FlagName") ?? "";
		String story_condition = "";
		bool story_negated = false;
		foreach (p : shop_presences)
		{
			if (p.name == shelf_flag)
			{
				story_condition = p.condition;
				story_negated = p.negated;
			}
		}
		double[3]? shelf_pos = spot_of(shelf);
		if (catch shelf_pos) continue;
		byml::Dict* nearest = null;
		double nearest_distance = 0.75;
		foreach (board_value : actors.items)
		{
			byml::Dict*? board = board_value.as_dict();
			if (catch board) continue;
			if (!(board.get_string("Gyaml") ?? "").starts_with("Shop_Board_Bundle")) continue;
			String board_flag = "";
			bool board_negated = false;
			if (try board_story = board.get_dict("Presence"))
			{
				board_flag = board_story.get_string("FlagName") ?? "";
				if (try negation = board_story.get("IsNegation")) board_negated = negation.is_truthy();
			}
			if (board_flag != story_condition || board_negated != story_negated) continue;
			double[3]? board_pos = spot_of(board);
			if (catch board_pos) continue;
			double distance = math::sqrt((board_pos[0] - shelf_pos[0]) * (board_pos[0] - shelf_pos[0]) +
				(board_pos[1] - shelf_pos[1]) * (board_pos[1] - shelf_pos[1]) +
				(board_pos[2] - shelf_pos[2]) * (board_pos[2] - shelf_pos[2]));
			if (distance < nearest_distance)
			{
				nearest_distance = distance;
				nearest = board;
			}
		}
		if (nearest) nearest.put("Presence", byml::dict_value(presence).clone(allocator));
	}
}

<*
 Moves a placement up or down so `new_actor`'s model rests where the placed actor's model did: by the difference of
 their model bottoms (pickups model_bottom), times the placement's height scale. A placement that keeps its actor, or a
 model without a known box, is left as it is. Only the height changes, along the world's up axis (Translate's second
 value; the scenes stand items upright, turned only about that axis).
 `new_scale`: the scale the new item gets on top of the placement's own (shop shelves: shop_shelf_scale).
 `on_shelf`: a shop shelf, which adds the shelf-only corrections (pickups shelf_measured_lift); `shelf_location` is then
 its check's name, which says where the shelf top is (pickups::shelf_top_above_origin). Zig: restOnOriginalModelBottom.
*>
fn void? rest_on_original_model_bottom(PickupCloner* cloner, byml::Dict* actor, String new_actor, double new_scale, bool on_shelf, String shelf_location) @local
{
	String? old_actor = actor.get_string("Gyaml");
	if (catch old_actor) return;
	if (old_actor == new_actor) return;
	float old_bottom;
	bool has_old_bottom = false;
	if (on_shelf)
	{
		if (try top = pickups::shelf_top_above_origin(shelf_location))
		{
			old_bottom = top;
			has_old_bottom = true;
		}
	}
	if (!has_old_bottom)
	{
		float? bottom = cloner.model_bottom(old_actor);
		if (catch failure = bottom)
		{
			if (failure == pickups::NO_MODEL_BOX) return;
			return failure~;
		}
		old_bottom = bottom;
	}
	float? maybe_new_bottom = cloner.model_bottom(new_actor);
	if (catch failure = maybe_new_bottom)
	{
		if (failure == pickups::NO_MODEL_BOX) return;
		return failure~;
	}
	float new_bottom = maybe_new_bottom;
	double height_scale = 1.0;
	if (try scale = actor.get("Scale"))
	{
		if (scale.kind == ARRAY)
		{
			height_scale = scale.array.items.len() == 3 ? (scale.array.items[1].as_float() ?? 1.0) : 1.0;
		}
		else
		{
			height_scale = scale.as_float() ?? 1.0;
		}
	}
	// why the floor: a pickup is collected at its origin. The worn-armour models (Lens of Truth 0.92 m, Gauntlets
	// 1.17 m above their origin) would need their origin a metre under the surface, where Link can't reach it
	// (HEIGHTTEST1: the Lens in the Kokiri Forest stream couldn't be picked up). Lowered at most 0.35 m, such an item
	// floats a little instead.
	double max_lowering = 0.35;
	// plus, after that floor, the corrections measured in test seeds (pickups measured_extra_lift)
	double box_lift = ((double)old_bottom - (double)new_bottom * new_scale) * height_scale;
	double measured = cloner.measured_extra_lift(new_actor) + (on_shelf ? cloner.shelf_measured_lift(new_actor) : 0.0);
	double lift = max(-max_lowering, box_lift) + measured * height_scale * new_scale;
	// why: a few millimetres are rounding between two models made to rest the same way; leave those placements alone
	if (math::abs(lift) < 0.005) return;
	byml::Array*? translate = actor.get_array("Translate");
	if (catch translate) return;
	if (translate.items.len() != 3) return;
	double? height = translate.items[1].as_float();
	if (catch height) return;
	translate.items[1] = byml::float_value((float)(height + lift));
	cloner.heights_moved++;
	if (math::abs(lift) > math::abs(cloner.largest_height_move)) cloner.largest_height_move = lift;
}

// ------------------------------------------------------------------------------------------------- writing

<* `data` compressed with `dictionary`: through the file cache when there is one (the bytes are the same). Zig: compressFile. *>
fn char[]? compress_file(Allocator allocator, World* game_world, FileCache* cache, char[] data, String dictionary) @local
{
	if (cache) return cache.compress(allocator, &game_world.zs, data, dictionary, null);
	return game_world.zs.compress(allocator, data, dictionary);
}

<* Zig's @errorName of a compressing or fs fault, for the write messages. *>
fn String write_step_fault_name(fault failure) @local
{
	switch (failure)
	{
		case zstd::UNKNOWN_DICTIONARY: return "UnknownDictionary";
		case zstd::COMPRESS_FAILED: return "CompressFailed";
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		case mem::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "IoFailed";
	}
}

<*
 Writes every changed file (compressed again with its dictionary) and the grown size table.

 The files are compressed first, on several threads (compressor; `gpa` must be thread-safe), then written one by one
 in path order on this thread, with the size table updated as before. Compressing is most of a seed's time and each
 file is compressed on its own, so the mod comes out the same as on one thread. Zig: writeFiles.
*>
fn String[]? write_files(Allocator gpa, Allocator a, World* game_world, PatchSet* patches, Restbl* size_table, String rt_rel,
	String rt_dictionary, String out_romfs, FileCache* cache, Progress* progress) @local
{
	StringList written;
	written.init(a);
	Allocator s = patches.allocator;
	String[] paths = patches.sorted_paths(a);

	// one job per compressed file, in path order (job_of[i]: the job of paths[i], or NO_JOB for a file written as it
	// is: uncompressed, or finished from the file cache)
	List{compressor::Job} jobs;
	jobs.init(a);
	usz[] job_of = alloc::alloc_array(a, usz, paths.len);
	foreach (index, rel : paths)
	{
		Patched p = patches.current.get(rel)!!;
		job_of[index] = NO_JOB;
		if (!p.compressed || p.has_finished) continue;
		job_of[index] = (usz)jobs.len();
		jobs.push({ .data = p.data, .dictionary = p.dictionary });
	}
	compressor::Job[] job_list = jobs.array_view();
	// the compressed bytes are on `gpa`: each is freed once written, the rest here if writing stops early
	defer foreach (job : job_list) if (job.output.ptr) alloc::free(gpa, job.output.ptr);
	if (catch failure = compressor::run(gpa, &game_world.zs, cache, job_list))
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(WRITE_FAILED, "the mod's files could not be compressed (%s)", write_step_fault_name(failure))~;
	}

	foreach (index, rel : paths)
	{
		defer patches.end_step();
		Patched p = patches.current.get(rel)!!;
		char[] bytes_out = p.has_finished ? p.finished.compressed : p.data;
		usz job_index = job_of[index];
		if (job_index != NO_JOB)
		{
			compressor::Job* job = &job_list[job_index];
			if (job.failure)
			{
				if (job.failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
				return progress.fail(WRITE_FAILED, "%s could not be compressed", rel)~;
			}
			bytes_out = job.output;
		}
		write_one(s, out_romfs, rel, bytes_out, progress)!;
		if (job_index != NO_JOB)
		{
			// a file a patch asked to keep whole (patchset store_when_finished): stored before its bytes are freed
			if (p.has_store_finished_as && cache)
			{
				cache.store_finished(gpa, p.store_finished_as, {
					.compressed = bytes_out,
					.unpacked_length = (ulong)p.data.len,
					.original_unpacked_length = (ulong)patches.original_length.get(rel)!!,
				});
			}
			alloc::free(gpa, job_list[job_index].output.ptr);
			job_list[job_index].output = {};
		}
		String key = rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;
		if (try old = size_table.get_size(key))
		{
			ulong before = (ulong)patches.original_length.get(rel)!!;
			ulong unpacked_length = p.unpacked_length();
			if (unpacked_length > before) size_table.set_size(key, old + (uint)(unpacked_length - before));
		}
		written.push(rel.copy(a));
	}
	defer patches.end_step();
	char[]? table = size_table.serialize(s);
	if (catch failure = table)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(WRITE_FAILED, "the size table could not be written")~;
	}
	char[]? packed_table = compress_file(s, game_world, cache, table, rt_dictionary);
	if (catch failure = packed_table)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(WRITE_FAILED, "the size table could not be compressed")~;
	}
	write_one(s, out_romfs, rt_rel, packed_table, progress)!;
	written.push(rt_rel);
	return written.array_view();
}

<* Writes `data` to `out_romfs`/`rel` (making its folders). Zig: writeOne. *>
fn void? write_one(Allocator allocator, String out_romfs, String rel, char[] data, Progress* progress) @local
{
	StringList parts;
	parts.init(allocator);
	parts.push(out_romfs);
	foreach (part : rel.split(allocator, "/")) parts.push(part);
	String path = fs::join(allocator, ...parts.array_view());
	if (catch failure = fs::make_path(fs::dirname(path)))
	{
		return progress.fail(WRITE_FAILED, "couldn't create the folder for %s (%s)", path, write_step_fault_name(failure))~;
	}
	if (catch failure = fs::write_all(path, data))
	{
		return progress.fail(WRITE_FAILED, "couldn't write %s (%s)", path, write_step_fault_name(failure))~;
	}
}

<*
 The actor a chest drops for item key `item_key`. An item not drawn held up out of a chest gets a display actor of its
 own (pickups chest_display_actor): an Ocarina (only in a chest with Shuffle Ocarinas; the check names the setting it
 belongs to), or a song with Songs Anywhere (the harp, turning: pickups song_chest_actor). Zig: chestShownActorOf.
*>
fn String? chest_shown_actor_of(Allocator allocator, World* game_world, Plan* plan, PickupCloner* cloner, String item_key, Progress* progress) @local
{
	// what the item is handed out as: a Weird Egg in a chest gave the egg itself, not the Cucco every other spot
	// hands out (World handed_out_key says why the Cucco)
	String key = world::handed_out_key(item_key);
	String chest_actor = game_world.actor_for(allocator, key, CHEST);
	if (chest_actor.ptr == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no actor for item %s in chest context", key)~;
	if (chest_actor.starts_with("Pouch_") && plan.st.flag(SHUFFLE_OCARINAS))
	{
		return pickups::or_else(cloner.chest_display_actor(chest_actor["Pouch_".len..])!, chest_actor);
	}
	if (chest_actor.starts_with("Item_Melody_") && plan.st.is(SHUFFLE_SONGS, "anywhere"))
	{
		return pickups::or_else(cloner.song_chest_actor(chest_actor)!, chest_actor);
	}
	return chest_actor;
}

<*
 The actor each tier of a progressive hand-over is given as, lowest first. A hand-over call creates the actor in
 Link's hands: an Ocarina there gets the display actor chests use (issue #5: the worn Item_Ocarina_* actor crashed the
 game when held up); a silent pouch add keeps the Item_ actor. Zig: progressiveTierActors.
*>
fn String[]? progressive_tier_actors(Allocator allocator, World* game_world, PickupCloner* cloner, ProgressiveHandOver hand_over, Progress* progress) @local
{
	progressive::Tier[] tiers = hand_over.chain.tiers;
	String[] actors = alloc::alloc_array(allocator, String, tiers.len);
	foreach (t, tier : tiers)
	{
		String event_actor = game_world.actor_for(allocator, tier.key, EVENT);
		if (event_actor.ptr == null)
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "no actor for %s (a tier of %s)", tier.key, hand_over.chain.display_name)~;
		}
		actors[t] = event_actor;
		if (hand_over.held_up)
		{
			String worn_base = world::worn_equipment_base(tier.key);
			if (worn_base.ptr != null) actors[t] = pickups::or_else(cloner.chest_display_actor(worn_base)!, event_actor);
		}
	}
	return actors;
}
