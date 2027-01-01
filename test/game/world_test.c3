// Tests for goggles::game::world (src/game/world.c3).
//
// The first four tests are the Zig module's own (src/game/world.zig, release 0.8.9). The others check the rest of the
// module against the Zig behavior, and the last two load the world from the real game (the .nup package and the
// extracted romfs, each skipped when missing, so the suite runs on any computer) and compare a full dump of it with
// the SHA-256 of the same dump at release 0.9.1, leaving out what came since.
module goggles::tests::game::world;
import goggles::game::world;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::progress;
import goggles::logic::logic;
import goggles::tests::zig_release_text;
import std::io, std::sort, std::collections::list;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------- the Zig tests

fn void breakable_pots_and_their_vanilla_drops() @test
{
	assert(world::is_breakable_pot("Obj_Pot_A_01"));
	assert(world::is_breakable_pot("Obj_Pot_A_08"));
	assert(!world::is_breakable_pot("Obj_Pot_A_06_Dream"));
	assert(!world::is_breakable_pot("Obj_Pot_A_07_Respawn"));
	assert(!world::is_breakable_pot("Obj_Pot_A_09"));
	assert(!world::is_breakable_pot("Obj_ShadowTemple_SkullPot_A_01"));
	assert(world::pot_vanilla_item("Obj_Rupee_Blue", "") == "Rupee_Blue");
	assert(world::pot_vanilla_item("", "DropTable_Obj_Heart") == "Heart");
	assert(world::pot_vanilla_item("", "DropTable_Obj_MagicJar_Small") == "MagicJar_Small");
	assert(world::pot_vanilla_item("", "None") == "Rupee_Green");
}

fn void the_cuttable_grass_bushes() @test
{
	assert(world::is_cuttable_grass("Obj_Plant_Grass_A_01"));
	assert(world::is_cuttable_grass("Obj_Plant_Grass_A_03"));
	// the stump left behind, the respawning copies and the gold pot are not grass patches
	assert(!world::is_cuttable_grass("Obj_Plant_Grass_A_04"));
	assert(!world::is_cuttable_grass("Obj_Plant_Grass_A_01_Respawn"));
	assert(!world::is_cuttable_grass("Obj_Pot_A_01"));
}

fn void chest_sizes() @test
{
	assert(world::chest_size_of("Obj_TBox_A_06_NoBake") == SMALL);
	assert(world::chest_size_of("Obj_TBox_A_02") == BIG);
	assert(world::chest_size_of("Obj_TBox_GlassTruth_A_01") == NONE);
	assert(world::chest_of_size("Obj_TBox_A_01_NoBake", BIG) == "Obj_TBox_A_02_NoBake");
	assert(world::chest_of_size("Obj_TBox_A_06", SMALL) == "Obj_TBox_A_06");
	assert(world::chest_of_size("Obj_TBox_A_02", SMALL) == "Obj_TBox_A_01");
	assert(world::chest_of_size("Obj_TBox_A_03", BIG).ptr == null);
}

fn void canon_takes_the_item_prefix_off() @test
{
	assert(world::canon("TBox_Rupee_Red") == "Rupee_Red");
	assert(world::canon("Obj_GerudoValley_Heart_Piece") == "Heart_Piece");
	assert(world::round_half_even(2.5) == 2);
	assert(world::round_half_even(3.5) == 4);
}

fn void the_weird_egg_is_handed_out_as_the_cucco() @test
{
	assert(world::handed_out_key("WeirdEgg") == "AlarmCucco");
	assert(world::handed_out_key("Hookshot") == "Hookshot");
}

// ------------------------------------------------------------------------------------- more of the module

fn void folders_have_the_ages_zig_gives_them() @test
{
	assert(world::DUNGEONS.len == 13);
	assert(world::dungeon_ages("SpiritTemple")!!.only(true, true));
	assert(world::dungeon_ages("InsideTheDekuTree")!!.only(true, false));
	assert(world::dungeon_ages("GanonCastle")!!.only(false, true));
	assert(@catch(world::dungeon_ages("HyruleCastle")) == world::NOT_LISTED);
	assert(world::overworld_folder_ages("HyruleCastle")!!.only(true, false));
	assert(@catch(world::overworld_folder_ages("KokiriForest")) == world::NOT_LISTED);
	assert(world::is_dungeon("IceCavern"));
	assert(!world::is_dungeon("Market"));
}

fn void small_lookups_match_zig() @test
{
	assert(world::is_unreachable_spot(18012345028628492631));
	assert(!world::is_unreachable_spot(0));
	assert(world::is_junk_name("Shield_Hylian"));
	assert(!world::is_junk_name("Heart_Piece"));
	assert(world::canon("Item_Hookshot") == "Hookshot");
	// only the first matching prefix is taken off
	assert(world::canon("Shop_Item_Bomb") == "Item_Bomb");
	assert(world::conditional_chest_actor("Obj_TBox_A_01") == "Obj_TBox_A_06");
	assert(world::conditional_chest_actor("Obj_TBox_A_06_NoBake") == "Obj_TBox_A_06_NoBake");
	assert(world::conditional_chest_actor("Obj_TBox_A_02").ptr == null);
	assert(world::is_fountain_fairy("Obj_Fairy_HidingHole_FairyFountain"));
	assert(!world::is_fountain_fairy("Obj_FairySpirit"));
	assert(world::worn_equipment_base("Ocarina_Time@Market") == "Ocarina_Time");
	assert(world::worn_equipment_base("Hookshot").ptr == null);
	assert(world::pot_vanilla_item("Obj_Fairy", "DropTable_Bomb") == "Heart");
	assert(world::pot_vanilla_item("", "DropTable_RangeWeapon_01") == "ArrowBundle_Small");
}

fn void chests_can_check_what_the_player_owns() @test
{
	Location chest = { .kind = CHEST, .can_check_owned = true, .chest_size = SMALL };
	assert(world::chest_can_check_owned(&chest, false));
	chest = { .kind = CHEST, .chest_size = BIG };
	assert(!world::chest_can_check_owned(&chest, false));
	assert(world::chest_can_check_owned(&chest, true));
	Location event = { .kind = EVENT, .can_check_owned = true, .chest_size = BIG };
	assert(!world::chest_can_check_owned(&event, true));
}

fn void rounding_is_pythons_including_the_sign_of_zero() @test
{
	assert(world::round_half_even(0.5) == 0);
	assert(world::round_half_even(1.5) == 2);
	assert(world::round_half_even(-2.5) == -2);
	assert(world::round_half_even(-1.5) == -2);
	assert(world::round_half_even(2.4999) == 2);
	assert(world::round_half_even(-2.6) == -3);
	// Zig takes the even neighbour of -0.5 as lower + 1: positive zero (std's roundeven would give -0.0)
	assert(bitcast(world::round_half_even(-0.5), ulong) == 0);
	assert(bitcast(world::round_half_even(-0.4), ulong) == 0x8000000000000000);
}

fn void the_item_table_starts_with_the_logic_items() @test
{
	ItemTable table;
	table.init(mem);
	defer table.free();
	assert(table.count() == (sz)logic::ITEM_COUNT);
	foreach (index, key : logic::ITEM_KEYS)
	{
		assert(table.lookup(key)!! == (ItemId)index);
		assert(table.name((ItemId)index) == key);
	}
	ItemId added = table.intern("Rupee_Green");
	assert(added == (ItemId)logic::ITEM_COUNT);
	assert(table.intern("Rupee_Green") == added);
	assert(table.count() == (sz)logic::ITEM_COUNT + 1);
	assert(table.is(added, "Rupee_Green"));
	assert(table.is_junk(added));
	assert(@catch(table.lookup("Nothing")) == world::NOT_LISTED);
}

fn void a_missing_game_fails_with_gamefiles_message() @test
{
	Progress quiet = progress::silent();
	assert(@catch(world::init(mem, "", &quiet)) == world::GAME_FILES);
	assert(quiet.failure_message() == "Choose your game: an extracted romfs folder or a .nup file.");
}

// --------------------------------------------------------------------------------------------- the real game

<* SHA-256 of world_dump_text for the real game (.nup and extracted romfs give the same world) at release 0.9.1 (the
   Zig program's too): the locations added since (Rock, Grass Patch and Tree Shuffle's, after every other location) and
   the items are left out of the dump. *>
const String RELEASE_0_9_1_WORLD_DUMP_SHA256 = "a2fe8f15d6430b67087d96cdb962097a6a2feb38291f6e15d70af5f061c289b5";
const sz RELEASE_0_9_1_WORLD_DUMP_LINES = 11775;

alias ProgressLines = List{String};

<* A Progress line writer keeping every line in the ProgressLines its context points at (heap copies). *>
fn void capture_progress_line(void* context, String line) @local
{
	((ProgressLines*)context).push(line.copy(mem));
}

fn String text_or_null(String text) @local => text.ptr == null ? "-null-" : text;

fn int compare_names(String first, String second) @local
{
	sz shorter = min(first.len, second.len);
	for (sz index = 0; index < shorter; index++)
	{
		if (first[index] != second[index]) return first[index] < second[index] ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

fn String[] sorted_names(String[] names) @local
{
	mergesort(names, &compare_names);
	return names;
}

<*
 Everything the world read, one fact a line, in the format of the Zig program (floats as their bits): the progress
 lines, the item table with every item's name and actors, the actor, pouch and text tables, every location with its
 references, the conditional shop slots, the shelves, and a few item names the game doesn't list. Built in tmem.
*>
fn String world_dump_text(World* loaded, String[] progress_lines) @local
{
	DString dump;
	dump.tinit(1 << 20);
	foreach (line : progress_lines) dump.appendf("LOG %s\n", line);
	ItemTable* items = &loaded.items;
	ActorContext[3] contexts = { CHEST, EVENT, WORLD };
	// the items as Zig numbered them: the ones added since (the Ladder) left out
	usz new_items = logic::ITEM_COUNT - zig_release_text::ZIG_ITEM_COUNT;
	dump.appendf("items %d\n", items.count() - (sz)new_items);
	for (sz id = 0; id < items.count(); id++)
	{
		if (zig_release_text::is_item_new_since_zig((usz)id)) continue;
		ItemId item = (ItemId)id;
		String key = items.name(item);
		dump.appendf("I %d %s|%s|%s", zig_release_text::zig_item_id((usz)id), key, loaded.item_name_by_id(tmem, item), items.is_junk(item));
		foreach (context : contexts)
		{
			dump.appendf("|%s|%s", text_or_null(loaded.actor_for(tmem, key, context)),
				text_or_null(loaded.handed_out_actor_for_id(tmem, item, context)));
		}
		dump.appendf("|%s\n", text_or_null(world::worn_equipment_base(key)));
		if (items.lookup(key)!! != item) dump.appendf("BADLOOKUP %d\n", id);
	}
	String[] actors = sorted_names(loaded.actor_packs.tvalues());
	dump.appendf("actors %d\n", actors.len);
	foreach (actor : actors) dump.appendf("A %s\n", actor);
	String[] pouch_rows = sorted_names(loaded.pouch_rows.tvalues());
	dump.appendf("pouch %d\n", pouch_rows.len);
	foreach (row : pouch_rows) dump.appendf("P %s\n", row);
	String[] item_labels = sorted_names(loaded.item_text.tkeys());
	dump.appendf("itemtext %d\n", item_labels.len);
	foreach (label : item_labels) dump.appendf("T %s\t%s\n", label, loaded.item_text.get(label)!!);
	String[] region_labels = sorted_names(loaded.region_text.tkeys());
	dump.appendf("regiontext %d\n", region_labels.len);
	foreach (label : region_labels) dump.appendf("R %s\t%s\t%s\n", label, loaded.region_text.get(label)!!, loaded.region_name(label));

	// the small rocks and grass patches (Rock and Grass Patch Shuffle, 0.9.2) are C3-only locations, after every location the Zig reference had: left out
	dump.appendf("locations %d\n", zig_location_count(loaded));
	foreach (index, &location : loaded.locations)
	{
		if (location.kind == ROCK || location.kind == GRASS || location.kind == TREE || location.kind == COW) continue;
		dump.appendf("L %d %s|%s|%s|%s|%s|%s|%s%s|%d|%s|%s|%s|%s|%s|%s|", index, location.id, location.name,
			text_or_null(location.region), text_or_null(location.dungeon), location.kind.tag_name(),
			location.category.tag_name(), location.ages.child, location.ages.adult, zig_release_text::zig_item_id((usz)location.vanilla),
			location.vanilla_actor, location.presence, location.get_event, location.conditional,
			location.can_check_owned, location.chest_size.tag_name());
		if (location.has_room)
		{
			dump.appendf("%d", location.room);
		}
		else
		{
			dump.append("-null-");
		}
		dump.appendf("|%x,%x,%x|", bitcast(location.pos[0], ulong), bitcast(location.pos[1], ulong), bitcast(location.pos[2], ulong));
		dump.append(location.has_rule_key ? logic::SPECIAL_NAMES[location.rule_key.ordinal] : "-null-");
		dump.appendf("|%s|%s|%s|%s|%s\n", location.upgrade_ok, text_or_null(location.shop), location.has_save_key,
			world::chest_can_check_owned(location, false), world::chest_can_check_owned(location, true));
		foreach (ref : location.stage_refs) dump.appendf(" S %s %d\n", ref.rel, ref.hash);
		foreach (ref : location.event_refs) dump.appendf(" E %s %d %s %s\n", ref.rel, ref.offset, ref.held_up, ref.shows_item_only);
		foreach (ref : location.price_refs) dump.appendf(" $ %s %d %d\n", ref.rel, ref.offset, ref.price);
		if (loaded.location(location.id) != location) dump.appendf("BADLOCATION %d\n", index);
	}
	String[] conditional_slots = sorted_names(loaded.shop_conditional.tvalues());
	dump.appendf("shopconditional %d\n", conditional_slots.len);
	foreach (slot : conditional_slots) dump.appendf("C %s\n", slot);
	dump.appendf("shelves %d\n", loaded.shelves.len());
	foreach (shelf : loaded.shelves)
	{
		dump.appendf("H %s|%s|%s|%d|%d|", shelf.folder, shelf.actor, shelf.rel, shelf.hash, shelf.index);
		if (shelf.has_condition)
		{
			dump.appendf("%s,%s", shelf.condition.flag, shelf.condition.negated);
		}
		else
		{
			dump.append("-null-");
		}
		dump.appendf("|%x,%x,%x\n", bitcast(shelf.pos[0], ulong), bitcast(shelf.pos[1], ulong), bitcast(shelf.pos[2], ulong));
	}
	dump.appendf("pending %d\n", loaded.pending_fountain_fairies.len());
	String[6] unlisted_keys = {
		"Dungeon_SmallKey@ForestTemple", "Dungeon_BossKey@FireTemple", "KeyRing_ForestTemple", "Progressive_Hookshot",
		"Nonexistent_Thing@Nowhere", "Rupee_Red@HyruleField",
	};
	foreach (key : unlisted_keys)
	{
		dump.appendf("N %s|%s", key, loaded.item_name(tmem, key));
		foreach (context : contexts) dump.appendf("|%s", text_or_null(loaded.actor_for(tmem, key, context)));
		dump.append('\n');
	}
	return dump.str_view();
}

<* How many of `loaded`'s locations the Zig reference had: all but the small rocks and grass patches
   (Rock and Grass Patch Shuffle: C3-only, last). *>
fn usz zig_location_count(World* loaded) @local
{
	usz count = 0;
	foreach (&location : loaded.locations) if (location.kind != ROCK && location.kind != GRASS && location.kind != TREE && location.kind != COW) count++;
	return count;
}

<* How many locations are cuttable grass patches (Grass Patch Shuffle, added after the Zig release). *>
fn sz grass_patch_count(World* loaded) @local
{
	sz count = 0;
	foreach (&location : loaded.locations)
	{
		if (location.kind == GRASS) count++;
	}
	return count;
}

fn void check_world_of(String game_path) @local => @pool()
{
	if (!fs::exists(game_path))
	{
		io::printfn("skipped: %s is not on this computer", game_path);
		return;
	}
	ProgressLines progress_lines;
	progress_lines.init(mem);
	defer
	{
		foreach (line : progress_lines) free(line.ptr);
		progress_lines.free();
	}
	Progress capturing = { .context = &progress_lines, .write_fn = &capture_progress_line };
	World* loaded = world::init(mem, game_path, &capturing)!!;
	defer loaded.free();
	String dump = world_dump_text(loaded, progress_lines.array_view());
	sz line_count = 0;
	foreach (character : dump)
	{
		if (character == '\n') line_count++;
	}
	assert(line_count == RELEASE_0_9_1_WORLD_DUMP_LINES, "%d dump lines", line_count);
	String digest = ((String)hash::hex_lower(hash::sha256_digest(dump))[..]).copy(tmem);
	assert(digest == RELEASE_0_9_1_WORLD_DUMP_SHA256, "world dump SHA-256 %s", digest);

	// spot checks, readable when the digest moves
	// Zig's 141, and the Ladder
	assert(loaded.items.count() == 142);
	assert(zig_location_count(loaded) == 1107);
	assert(loaded.locations.len() == 1107 + 154 + 121 + 50 + 12, "%d locations", loaded.locations.len());
	// the grass patches: last (after the rocks), named by their area and a number like the pots
	assert(grass_patch_count(loaded) == 121, "%d grass patches", grass_patch_count(loaded));
	assert(loaded.locations[1107 + 154].kind == GRASS);
	usz named_grass = 0;
	foreach (&location : loaded.locations)
	{
		if (location.kind != GRASS) continue;
		assert(location.category == Category.GRASS);
		assert(location.name.contains(" Grass "), "%s", location.name);
		if (location.name == "Kokiri Forest Child Grass 1") named_grass++;
	}
	assert(named_grass == 1);
	// and Tree Shuffle's trees (0.9.2)
	assert(loaded.location("stage:KokiriForest:8081385000376875395").name == "Kokiri Forest Child Tree 1");
	assert(loaded.location("stage:Market:15208331741259317796").name == "Hyrule Castle Town Child Tree 1");
	assert(loaded.location("event:Song from Impa") != null);
	assert(loaded.location("dig:Soil_A").name == "Graveyard Dampe Dig Spot A");
	assert(loaded.item_name(tmem, "Dungeon_SmallKey@ForestTemple") == "Small Key (Forest Temple)");
	assert(loaded.location("nothing") == null);
}

fn void the_world_of_the_real_game_package_is_0_9_1s() @test
{
	check_world_of(GAME_PACKAGE);
}

fn void the_world_of_the_extracted_romfs_is_0_9_1s() @test
{
	check_world_of(GAME_ROMFS);
}
