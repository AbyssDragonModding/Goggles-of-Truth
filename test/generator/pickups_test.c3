// Tests for goggles::generator::pickups (src/generator/pickups.c3 and pickups_rows.c3).
//
// The first three are pickups.zig's own tests. The last runs one fixed scenario against the extracted romfs (skipped
// when it is missing, so the suite runs on any computer): key items, world pickups (walk-over and not), Gold
// Skulltula drops and pot drops for 69 actors, flying fairy items, shop shelves, chest display actors, song chests,
// big tier chests, restyled actors, the height answers, the song models, `finish` and the memory raise. It compares
// every result, progress line, emitted file (length, SHA-256, dictionary, compression, original length) and the
// written size table with what a throwaway program built from the frozen pickups.zig (release 0.8.9) printed for the
// same scenario (pickups_zig_lines.c3).
module goggles::tests::generator::pickups;
import goggles::generator::pickups;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::byml;
import goggles::formats::restbl;
import goggles::formats::sarc;
import goggles::core::hash;
import goggles::core::fs;
import goggles::core::progress;
import std::io, std::collections::list, std::sort, std::os::env;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String ROAM = "Work/Game/BSA/ActionSeqContainer/Obj_Fairy_RoamFreeMove.game__bsa__ActionSeqContainer.gyml";
const String ESCAPE = "Work/Game/BSA/ActionSeqContainer/Insect_EscapeFreeMove.game__bsa__ActionSeqContainer.gyml";

// ------------------------------------------------------------------------------------------ pickups.zig's tests

fn void a_flying_fountain_item_roams_where_the_fairy_would_fly_away() @test => @pool()
{
	Dict* scheduler = byml::dict_create(tmem);
	Array* brain_verbs = byml::array_create(tmem);
	Dict* roam_verb = byml::dict_create(tmem);
	roam_verb.put("BrainVerb", byml::uint_value(3229853217));
	roam_verb.put("ActionSeqContainer", byml::string_value(ROAM));
	Dict* escape_verb = byml::dict_create(tmem);
	escape_verb.put("BrainVerb", byml::uint_value(846051313));
	escape_verb.put("ActionSeqContainer", byml::string_value(ESCAPE));
	brain_verbs.append(byml::dict_value(roam_verb));
	brain_verbs.append(byml::dict_value(escape_verb));
	scheduler.put("BrainVerbs", byml::array_value(brain_verbs));

	assert(pickups::keep_flying_item_roaming_instead_of_escaping(scheduler) == 1);
	assert(escape_verb.get_string("ActionSeqContainer")!! == ROAM);
	assert(roam_verb.get_string("ActionSeqContainer")!! == ROAM);
	// the escape verb itself stays, only what it runs changes
	assert(escape_verb.get_int("BrainVerb")!! == 846051313);

	// a scheduler without the fairy's roaming is refused (nothing changed)
	Dict* other = byml::dict_create(tmem);
	Array* other_verbs = byml::array_create(tmem);
	Dict* lone_escape = byml::dict_create(tmem);
	lone_escape.put("ActionSeqContainer", byml::string_value(ESCAPE));
	other_verbs.append(byml::dict_value(lone_escape));
	other.put("BrainVerbs", byml::array_value(other_verbs));
	assert(pickups::keep_flying_item_roaming_instead_of_escaping(other) == 0);
	assert(lone_escape.get_string("ActionSeqContainer")!! == ESCAPE);
}

fn void rutos_letter_and_the_skulltula_token_are_built_as_saved_pickups_off_their_own_spot_only() @test
{
	assert(pickups::is_placed_as_built_pickup("Obj_Bottle_Letter", true));
	assert(!pickups::is_placed_as_built_pickup("Obj_Bottle_Letter", false));
	// the Skulltula token too: off a Skulltula it is built as a pickup its spot's save key keeps gone
	assert(pickups::is_placed_as_built_pickup("Obj_Token_Gold", true));
	assert(!pickups::is_placed_as_built_pickup("Obj_Token_Gold", false));
	// the game's own pickups that save themselves stay as they are
	assert(!pickups::is_placed_as_built_pickup("Obj_Arrow_Fire", true));
	assert(!pickups::is_placed_as_built_pickup("Obj_Dungeon_SmallKey", true));
	// items without a pickup of their own, and the solid Ocarina of Time pickup, are always built
	assert(pickups::is_placed_as_built_pickup("Item_Hookshot", false));
	assert(pickups::is_placed_as_built_pickup("Obj_Ocarina_Time", false));
}

fn void a_grown_parameter_files_size_entry_grows_in_proportion() @test
{
	assert(pickups::scaled_param_size(8040, 1344, 1344) == 8040);
	// Dampe's held actors, 1344 -> 2808 bytes: about twice the entry, and a quarter more
	assert(pickups::scaled_param_size(8040, 2808, 1344) >= 8040 * 2808 / 1344);
	assert(pickups::scaled_param_size(100, 50, 100) == 100);
	// capped at the largest entry, as Zig's @min with maxInt(u32)
	assert(pickups::scaled_param_size(4000000000, 300, 100) == 0xFFFF_FFFF);
}

fn void reference_paths_are_turned_into_pack_paths_and_back() @test => @pool()
{
	assert(pickups::ref_file("?Component/X/Y.bgyml") == "Component/X/Y.bgyml");
	assert(pickups::ref_file("??A") == "A");
	assert(pickups::work_path(tmem, "Component/X/Y.game__x.bgyml") == "Work/Component/X/Y.game__x.gyml");
	assert(pickups::work_path(tmem, "AI/X.root.ainb") == "AI/X.root.ainb");
	assert(pickups::pack_path_of_work(tmem, "?Component/X/Y.bgyml") == "Component/X/Y.bgyml");
	assert(pickups::pack_path_of_work(tmem, "Work/Component/X/Y.game__x.gyml") == "Component/X/Y.game__x.bgyml");
	assert(pickups::pack_path_of_work(tmem, "Component/X/Y.bgyml").ptr == null);
	assert(pickups::version_of(x"5942 0700") == 7);
	assert(pickups::version_of(x"4259 0003") == 3);
	assert(pickups::version_of("Y") == 7);
}

// --------------------------------------------------------------------------------------- against the Zig harness

<* Every line of the scenario (results and "LOG <line>" progress lines, in order); initialised with `mem`. *>
List{String} scenario_lines @local;

fn void keep_reported_line(void* context, String line) @local
{
	scenario_lines.push(string::format(mem, "LOG %s", line));
}

fn void add_line(String format, args...) @local
{
	scenario_lines.push(string::format(mem, format, ...args));
}

fn String or_null_text(String text) @local => text.ptr == null ? "-null-" : text;

macro void @show_name(#outcome, String label, String argument, Progress* reporter) @local
{
	String? result = #outcome;
	if (catch failure = result)
	{
		add_line("R %s %s error=%s msg=%s", label, argument, patchset::patch_fault_name(failure), reporter.failure_message());
		return;
	}
	add_line("R %s %s -> %s", label, argument, or_null_text(result));
}

macro void @show_void(#outcome, String label, String argument, Progress* reporter) @local
{
	if (catch failure = #outcome)
	{
		add_line("R %s %s error=%s msg=%s", label, argument, patchset::patch_fault_name(failure), reporter.failure_message());
		return;
	}
	add_line("R %s %s -> ok", label, argument);
}

macro void @show_bool(#outcome, String label, String argument, Progress* reporter) @local
{
	bool? result = #outcome;
	if (catch failure = result)
	{
		add_line("R %s %s error=%s msg=%s", label, argument, patchset::patch_fault_name(failure), reporter.failure_message());
		return;
	}
	add_line("R %s %s -> %s", label, argument, result);
}

macro void @show_count(#outcome, String label, String argument, Progress* reporter) @local
{
	usz? result = #outcome;
	if (catch failure = result)
	{
		add_line("R %s %s error=%s msg=%s", label, argument, patchset::patch_fault_name(failure), reporter.failure_message());
		return;
	}
	add_line("R %s %s -> %d", label, argument, result);
}

fn void show_heights(PickupCloner* cloner, String actor) @local => @pool()
{
	DString line;
	line.init(tmem);
	float? bottom = cloner.model_bottom(actor);
	if (catch failure = bottom)
	{
		if (failure == pickups::NO_MODEL_BOX)
		{
			line.appendf("H %s bottom=-null-", actor);
		}
		else
		{
			line.appendf("H %s bottom error=%s", actor, patchset::patch_fault_name(failure));
		}
	}
	else
	{
		line.appendf("H %s bottom=%x", actor, bitcast(bottom, uint));
	}
	double scale = cloner.shop_shelf_scale(actor) ?? -1.0;
	line.appendf(" extra=%x shelf=%x scale=%x turn=%x", bitcast(cloner.measured_extra_lift(actor), ulong),
		bitcast(cloner.shelf_measured_lift(actor), ulong), bitcast(scale, ulong), bitcast(cloner.shop_shelf_turn(actor), ulong));
	add_line("%s", line.str_view());
}

const String[*] ITEMS = {
	"Item_AgonyStone",        "Item_Arrow_Fire",        "Item_Arrow_Ice",         "Item_Arrow_Light",       "Item_Bomb",
	"Item_BombBag_Large",     "Item_BombBag_Medium",    "Item_BombBag_Small",     "Item_BombchuBundle_Small", "Item_Boomerang",
	"Item_Bottle",            "Item_Bottle_Letter",     "Item_Bottle_Milk",       "Item_ClaimCheck",        "Item_DekuNut",
	"Item_DinFire",           "Item_Dungeon_BossKey",   "Item_Dungeon_Compass",   "Item_Dungeon_Map",       "Item_Dungeon_SmallKey",
	"Item_EyeDrop",           "Item_FaroreWind",        "Item_Gauntlet_Gold",     "Item_Gauntlet_Goron",    "Item_Gauntlet_Silver",
	"Item_GlassTruth",        "Item_Hammer",            "Item_HeavyBoot",         "Item_Hookshot",          "Item_HoverBoot",
	"Item_Longshot",          "Item_MagicBean",         "Item_Mask_Bunny",        "Item_Medal_Forest",      "Item_Medal_Light",
	"Item_Melody_SariaSong",  "Item_Melody_ZeldaLullaby", "Item_NayruLove",       "Item_NutBag_Medium",     "Item_Ocarina_Fairy",
	"Item_Ocarina_Time",      "Item_Quiver_Large",      "Item_Quiver_Medium",     "Item_Range_Bow",         "Item_Range_SlingShot",
	"Item_Scale_Gold",        "Item_Scale_Silver",      "Item_Shield_Mirror",     "Item_StickBag_Medium",   "Item_Stone_Fire",
	"Item_Sword_Biggoron",    "Item_Sword_Kokiri",      "Item_Token_Gold",        "Item_Wallet_Large",      "Item_WeirdEgg",
	"Item_BulletBag_Medium",  "Obj_Heart_Piece",        "Obj_Heart_Container",    "Obj_Token_Gold",         "Obj_Ocarina_Time",
	"Obj_Bottle_Letter",      "Obj_Arrow_Fire",         "Obj_Heart",              "Obj_ArrowBundle_Small",  "Pouch_Ocarina_Fairy",
	"Item_KeyRing_Forest",    "Item_ProgOcarina",       "Item_DoesNotExist",      "NoUnderscore",
};

const String[*] FAIRY_ITEMS = { "Item_Hookshot", "Item_StickBag_Medium", "Item_Melody_SunSong", "Item_Medal_Water", "Item_Gauntlet_Silver", "Item_BombBag_Large", "Obj_Heart_Piece", "Item_DoesNotExist" };
const String[*] SHOP_ITEMS = { "Item_Hookshot", "Item_StickBag_Medium", "Item_Melody_SunSong", "Item_Medal_Water", "Item_Gauntlet_Silver", "Item_BombBag_Large", "Item_Sword_Biggoron", "Item_Arrow_Fire", "Item_Scale_Silver", "Item_Quiver_Medium", "Obj_Heart_Container", "Item_KeyRing_Forest" };
const String[*] CHEST_DISPLAY_BASES = { "Ocarina_Fairy", "Ocarina_Time", "Gauntlet_Silver", "Nothing", "Ocarina_Fairy" };
const String[*] SONG_CHEST_ACTORS = { "Item_Melody_ZeldaLullaby", "Item_Melody_ScarecrowSong", "Item_Melody_LightPrelude", "Item_Hookshot", "Item_Melody_ZeldaLullaby", "Item_Melody_Nothing" };
const String[*] BIG_CHESTS = { "Obj_TBox_A_02", "Obj_TBox_A_02_NoBake", "Obj_TBox_A_02", "Obj_TBox_A_03_NoBake_Longer", "Obj_TBox_A_99" };
const String[*] HEIGHT_ACTORS = {
	"Obj_RandoAuto_Hookshot", "Obj_Rando_GlassTruth", "Obj_RandoAuto_Gauntlet_Gold", "Obj_RandoAuto_Melody_SariaSong",
	"Shop_Rando_Melody_SunSong", "Shop_Rando_Gauntlet_Silver", "Shop_Rando_Arrow_Fire", "Shop_Rando_Quiver_Medium",
	"Shop_Rando_KeyRing_Forest", "Obj_RandoAuto_ProgOcarina", "Obj_RandoDrop_HeavyBoot", "Obj_Rupee_Green",
	"Item_GlassTruth", "Item_Gauntlet_Goron", "Obj_Heart_Container", "Item_HoverBoot", "Nothing_Here",
	"Shop_Rando_Sword_Biggoron", "Shop_Rando_Heart_Container", "Obj_RandoGS_Hookshot", "Obj_RandoFly_Hookshot",
};
<* What the harness printed for the second scenario (1786 lines, kept out of pickups_zig_lines.c3 for size): the
   SHA-256 of its lines, each followed by a newline. *>
const String ZIG_EVERY_ITEM_SHA256 = "b6ded55ed8d45a044a3ddb044cbfda5bca97da8470856f3fedbe3a0766870877";
const sz ZIG_EVERY_ITEM_LINES = 1786;
const String[*] SHELF_LOCATIONS = { "Goron Shop Item 3", "Zora Shop Item 8", "Kokiri Shop Item 1", "Bombchu Shop Item 1" };

<* The harness's scenario, step for step (pickups-parity-harness.zig in the thread's notes). *>
fn void run_scenario(World* game_world, Allocator keep) @local
{
	Progress reporter = { .context = null, .write_fn = &keep_reported_line };
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(keep, &scratch, game_world);
	defer patches.free();
	String size_table_rel = game_world.find(keep, "System/Resource", "ResourceSizeTable")!!;
	Latest size_table_original = patches.read(size_table_rel)!!;
	Restbl size_table = restbl::parse(keep, size_table_original.data)!!;
	defer size_table.free();
	patches.end_step();

	PickupCloner cloner;
	cloner.init(game_world, &patches, &size_table, &reporter);
	// the Zig reference's pot drops (no faster fall, since 0.9.2): this scenario compares with its output
	cloner.zig_pot_drops = true;
	defer cloner.free();

	@show_void(cloner.key_item("Item_KeyRing_Forest", "Item_Dungeon_SmallKey"), "key", "Item_KeyRing_Forest", &reporter);
	patches.end_step();
	@show_void(cloner.key_item("Item_BossKey_Fire", "Item_Dungeon_BossKey"), "key", "Item_BossKey_Fire", &reporter);
	patches.end_step();
	@show_void(cloner.key_item("Item_ProgOcarina", "Pouch_Ocarina_Fairy"), "key", "Item_ProgOcarina", &reporter);
	patches.end_step();
	@show_void(cloner.key_item("Item_KeyRing_ShadowTempleTooLong", "Item_Dungeon_SmallKey"), "key", "too long", &reporter);
	patches.end_step();
	@show_void(cloner.key_item("Item_KeyRing_Nope", "Item_DoesNotExist"), "key", "no model", &reporter);
	patches.end_step();
	cloner.rest_like("Item_ProgOcarina", "Item_Ocarina_Fairy");
	add_line("R restLike Item_ProgOcarina -> ok");

	foreach (item : ITEMS)
	{
		@show_name(cloner.world_actor(item, true), "world_auto", item, &reporter);
		patches.end_step();
		@show_name(cloner.world_actor(item, false), "world_own", item, &reporter);
		patches.end_step();
		@show_name(cloner.token_actor(item), "token", item, &reporter);
		patches.end_step();
		@show_name(cloner.pot_drop_actor(item), "pot", item, &reporter);
		patches.end_step();
	}
	foreach (item : FAIRY_ITEMS)
	{
		@show_name(cloner.fairy_actor(item), "fairy", item, &reporter);
		patches.end_step();
	}
	foreach (n, item : SHOP_ITEMS)
	{
		long price = 10 + 35 * (long)n;
		@show_name(cloner.shop_actor(item, price), "shop", item, &reporter);
		patches.end_step();
		@show_name(cloner.shop_actor(item, 999), "shop999", item, &reporter);
		patches.end_step();
	}
	@show_name(cloner.shop_actor("Item_DoesNotExist", 5), "shop", "Item_DoesNotExist", &reporter);
	patches.end_step();

	foreach (base : CHEST_DISPLAY_BASES)
	{
		@show_name(cloner.chest_display_actor(base), "chest_display", base, &reporter);
		patches.end_step();
	}
	foreach (song : SONG_CHEST_ACTORS)
	{
		@show_name(cloner.song_chest_actor(song), "song_chest", song, &reporter);
		patches.end_step();
	}
	foreach (chest : BIG_CHESTS)
	{
		@show_name(cloner.big_tier_chest(chest), "big_tier", chest, &reporter);
		patches.end_step();
	}
	@show_bool(cloner.dress_in_model_of("Obj_Heart_Piece_Digging_Hole", "Item_Hookshot"), "dress", "Item_Hookshot", &reporter);
	patches.end_step();
	@show_bool(cloner.dress_in_model_of("Obj_Heart_Piece_Digging_Hole", "Item_Melody_SunSong"), "dress", "Item_Melody_SunSong", &reporter);
	patches.end_step();
	@show_bool(cloner.dress_in_model_of("Obj_Heart_Piece_MiniGame", "Item_DoesNotExist"), "dress", "Item_DoesNotExist", &reporter);
	patches.end_step();
	@show_bool(cloner.dress_in_model_of("Obj_Heart_Piece_MiniGame", "Item_Gauntlet_Gold"), "dress", "Item_Gauntlet_Gold", &reporter);
	patches.end_step();

	foreach (actor : HEIGHT_ACTORS) show_heights(&cloner, actor);
	foreach (location : SHELF_LOCATIONS)
	{
		if (try top = pickups::shelf_top_above_origin(location))
		{
			add_line("T %s %x", location, bitcast(top, uint));
		}
		else
		{
			add_line("T %s -null-", location);
		}
	}

	@show_count(pickups::patch_song_models(game_world, &patches, &size_table, &reporter), "songs", "all", &reporter);
	patches.end_step();
	@show_void(cloner.finish(), "finish", "all", &reporter);
	patches.end_step();
	@show_bool(pickups::raise_actor_memory_to_fit(game_world, &patches, "Obj_Heart_Piece_Digging_Hole", "Obj_RandoAuto_Hookshot"), "raise", "dig", &reporter);
	patches.end_step();
	@show_bool(pickups::raise_actor_memory_to_fit(game_world, &patches, "Obj_Heart_Piece_Digging_Hole", "Nothing_Here"), "raise", "missing", &reporter);
	patches.end_step();
	add_line("SCALED %d %d %d", pickups::scaled_param_size(8040, 2808, 1344), pickups::scaled_param_size(100, 50, 100),
		pickups::scaled_param_size(4000000000, 300, 100));

	show_state(&patches, &size_table);
}

<* Every emitted file and the size table written back. *>
fn void show_state(PatchSet* patches, Restbl* size_table) @local => @pool()
{
	String[] paths = patches.sorted_paths(tmem);
	add_line("STATE count=%d", paths.len);
	foreach (rel : paths)
	{
		Patched patched = patches.current.get(rel)!!;
		char[64] digest = hash::hex_lower(hash::sha256_digest(patched.data));
		add_line("P %s len=%d sha=%s dict=%s compressed=%s original=%d", rel, patched.data.len, (String)digest[..],
			or_null_text(patched.dictionary), patched.compressed, patches.original_length.get(rel)!!);
	}
	char[] table = size_table.serialize(tmem)!!;
	char[64] table_digest = hash::hex_lower(hash::sha256_digest(table));
	add_line("RESTBL len=%d sha=%s", table.len, (String)table_digest[..]);
}

<* One game pack changed for the refusals of the second scenario (the harness's Change, in its order). *>
enum PackChange
{
	FAIRY_SCHEDULER,
	SHELF_TABLE,
	TOKEN_TABLE,
	CHEST_SENSOR,
	HARP_COMPONENTS,
}

const String[*] CHANGED_ACTORS = { "Obj_Fairy", "Shop_ArrowBundle_01", "Obj_Token_Gold", "Obj_TBox_A_06", "Dm_Item_Sheik_Harp" };

<* `data` with every "Sensor\0" written "Sensoz\0" (Zig: std.mem.replace, same length). *>
fn char[] renamed_sensor(Allocator allocator, char[] data) @local
{
	char[] copy = alloc::new_array(allocator, char, data.len);
	copy[..] = data[..];
	String old_text = "Sensor\0";
	usz position = 0;
	while (position + old_text.len <= data.len)
	{
		if ((String)data[position:old_text.len] == old_text)
		{
			copy[position + 5] = 'z';
			position += old_text.len;
			continue;
		}
		position++;
	}
	return copy;
}

<* Emits a changed copy of one pack of the game (in the step's scratch, as a patch would). *>
fn void emit_changed_pack(PatchSet* patches, PackChange change) @local
{
	Allocator a = patches.allocator;
	String actor = CHANGED_ACTORS[change.ordinal];
	String rel = string::format(a, "Pack/Actor/%s.pack.zs", actor);
	Latest raw = patches.read(rel)!!;
	sarc::EntryList files = sarc::list_files(a, raw.data)!!;
	List{sarc::NewFile} replace;
	replace.init(a);
	foreach (file : files)
	{
		String name = (String)file.name;
		switch (change)
		{
			case FAIRY_SCHEDULER:
				if (!name.starts_with("BSA/SchedulerParam/")) continue;
				Dict* scheduler = byml::load_dict(a, file.data)!!;
				scheduler.put("BrainVerbs", byml::array_value(byml::array_create(a)));
				replace.push({ .name = file.name, .data = byml::dump_default(a, byml::dict_value(scheduler))!! });
			case SHELF_TABLE:
			case HARP_COMPONENTS:
				if (!name.starts_with("Actor/")) continue;
				Dict* param = byml::load_dict(a, file.data)!!;
				if (change == HARP_COMPONENTS)
				{
					(void)param.remove("Components");
				}
				else if (try components = param.get_dict("Components"))
				{
					(void)components.remove("GameParameterTableRef");
				}
				replace.push({ .name = file.name, .data = byml::dump_default(a, byml::dict_value(param))!! });
			case TOKEN_TABLE:
				if (name != "GameParameter/GameParameterTable/Obj_Item_Base.engine__actor__GameParameterTable.bgyml") continue;
				// not a table any more: reading it fails
				replace.push({ .name = file.name, .data = "not a table" });
			case CHEST_SENSOR:
				if (!name.starts_with("AI/") || !name.ends_with(".root.ainb")) continue;
				replace.push({ .name = file.name, .data = renamed_sensor(a, file.data) });
		}
	}
	char[] data = sarc::rebuild(a, raw.data, replace.array_view(), {})!!;
	patches.emit_zs(rel, raw, data)!!;
	add_line("CHANGED %s files=%d", actor, replace.len());
}

fn int compare_by_bytes(String first, String second) @local => first.compare_to(second);

<* The harness's second scenario: every Item_ and Pouch_ actor of the game, pot drops first, then refusals. *>
fn void run_every_item_scenario(World* game_world, Allocator keep) @local
{
	add_line("SCENARIO every item");
	Progress reporter = { .context = null, .write_fn = &keep_reported_line };
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(keep, &scratch, game_world);
	defer patches.free();
	String size_table_rel = game_world.find(keep, "System/Resource", "ResourceSizeTable")!!;
	Latest size_table_original = patches.read(size_table_rel)!!;
	Restbl size_table = restbl::parse(keep, size_table_original.data)!!;
	defer size_table.free();
	patches.end_step();
	PickupCloner cloner;
	cloner.init(game_world, &patches, &size_table, &reporter);
	// the Zig reference's pot drops (no faster fall, since 0.9.2): this scenario compares with its output
	cloner.zig_pot_drops = true;
	defer cloner.free();
	@show_void(cloner.finish(), "finish", "nothing", &reporter);
	patches.end_step();
	@show_count(pickups::patch_song_models(game_world, &patches, &size_table, &reporter), "songs", "first", &reporter);
	patches.end_step();
	@show_count(pickups::patch_song_models(game_world, &patches, &size_table, &reporter), "songs", "again", &reporter);
	patches.end_step();

	List{String} names;
	names.init(keep);
	defer names.free();
	foreach (actor : game_world.actor_packs.values(keep))
	{
		if (actor.starts_with("Item_") || actor.starts_with("Pouch_")) names.push(actor);
	}
	String[] sorted_names = names.array_view();
	quicksort(sorted_names, &compare_by_bytes);
	add_line("ITEMS %d", sorted_names.len);
	foreach (n, item : sorted_names)
	{
		@show_name(cloner.pot_drop_actor(item), "pot", item, &reporter);
		patches.end_step();
		@show_name(cloner.world_actor(item, true), "world_auto", item, &reporter);
		patches.end_step();
		@show_name(cloner.token_actor(item), "token", item, &reporter);
		patches.end_step();
		@show_name(cloner.shop_actor(item, (long)n), "shop", item, &reporter);
		patches.end_step();
		if (n % 3 == 0)
		{
			@show_name(cloner.fairy_actor(item), "fairy", item, &reporter);
			patches.end_step();
		}
	}
	foreach (item : (String[]){ "Obj_Heart_Piece", "Obj_Heart_Container", "Obj_Token_Gold", "Obj_Rupee_Blue", "Obj_Heart" })
	{
		@show_name(cloner.pot_drop_actor(item), "pot", item, &reporter);
		patches.end_step();
		@show_name(cloner.world_actor(item, false), "world_own", item, &reporter);
		patches.end_step();
	}
	@show_void(cloner.finish(), "finish", "all", &reporter);
	patches.end_step();

	foreach (change : PackChange::values)
	{
		emit_changed_pack(&patches, change);
		patches.end_step();
	}
	@show_name(cloner.fairy_actor("Obj_Heart"), "fairy", "Obj_Heart", &reporter);
	patches.end_step();
	@show_name(cloner.shop_actor("Obj_Heart", 7), "shop", "Obj_Heart", &reporter);
	patches.end_step();
	@show_name(cloner.token_actor("Obj_Heart"), "token", "Obj_Heart", &reporter);
	patches.end_step();
	@show_name(cloner.big_tier_chest("Obj_TBox_A_03"), "big_tier", "Obj_TBox_A_03", &reporter);
	patches.end_step();
	@show_count(pickups::patch_song_models(game_world, &patches, &size_table, &reporter), "songs", "no harp", &reporter);
	patches.end_step();
	foreach (actor : (String[]){ "Obj_RandoAuto_Hookshot", "Shop_Rando_Gauntlet_Gold", "Obj_RandoFly_Bomb", "Item_Rando_Ocarina_Fairy" })
	{
		show_heights(&cloner, actor);
	}
	show_state(&patches, &size_table);
}

fn void same_scenario_as_the_zig_pickups() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("pickups_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 1024 * 1024);
	defer keep_arena.free();
	scenario_lines.init(mem);
	defer
	{
		foreach (line : scenario_lines) alloc::free(mem, line.ptr);
		scenario_lines.free();
	}

	run_scenario(game_world, &keep_arena);
	sz first_scenario_lines = scenario_lines.len();
	run_every_item_scenario(game_world, &keep_arena);
	@pool()
	{
		// the second scenario's lines, as the harness printed them (one per line, each ending in a newline)
		DString second;
		second.init(tmem);
		for (sz index = first_scenario_lines; index < scenario_lines.len(); index++)
		{
			second.append(scenario_lines[index]);
			second.append('\n');
		}
		char[64] digest = hash::hex_lower(hash::sha256_digest(second.str_view()));
		if ((String)digest[..] != ZIG_EVERY_ITEM_SHA256 || scenario_lines.len() - first_scenario_lines != ZIG_EVERY_ITEM_LINES)
		{
			io::printfn("every-item scenario: %d lines, sha %s (Zig: %d lines, sha %s)", scenario_lines.len() - first_scenario_lines,
				(String)digest[..], ZIG_EVERY_ITEM_LINES, ZIG_EVERY_ITEM_SHA256);
			// to compare by hand with the harness's output: GOGGLES_PICKUPS_DUMP=<file>
			if (try dump_path = env::get_var(tmem, "GOGGLES_PICKUPS_DUMP")) (void)fs::write_all(dump_path, second.str_view());
		}
		assert((String)digest[..] == ZIG_EVERY_ITEM_SHA256);
		assert(scenario_lines.len() - first_scenario_lines == ZIG_EVERY_ITEM_LINES);
	};
	while (scenario_lines.len() > first_scenario_lines) alloc::free(mem, scenario_lines.pop()!!.ptr);

	sz compared = min(scenario_lines.len(), (sz)ZIG_SCENARIO_LINES.len);
	usz differing = 0;
	for (sz index = 0; index < compared; index++)
	{
		if (scenario_lines[index] != ZIG_SCENARIO_LINES[index] && differing++ < 10)
		{
			io::printfn("line %d differs:\n  zig: %s\n  c3:  %s", index + 1, ZIG_SCENARIO_LINES[index], scenario_lines[index]);
		}
	}
	if (scenario_lines.len() != (sz)ZIG_SCENARIO_LINES.len)
	{
		io::printfn("%d lines, Zig printed %d", scenario_lines.len(), ZIG_SCENARIO_LINES.len);
	}
	assert(differing == 0);
	assert(scenario_lines.len() == (sz)ZIG_SCENARIO_LINES.len);
}
