// Tests for goggles::generator::pickups (src/generator/pickups.c3 and pickups_rows.c3).
//
// The first three are pickups.zig's own tests, with tests of the fountain items' flight and the saved pickups. (The
// romfs scenario compared with a Zig program's output was dropped in 0.9.2: the pickups had changed on purpose since,
// and whole seeds are compared with release 0.9.1's placements instead.)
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

<* A pouch parameter file `parent` inherits from, with or without its own GetType, as dumped BYML (scratch memory). *>
fn char[] pouch_file_bytes(String parent, bool with_get_type) @local
{
	Dict* document = byml::dict_create(tmem);
	if (parent.len > 0) document.put("$parent", byml::string_value(parent));
	if (with_get_type) document.put("GetType", byml::uint_value(pickups::GET_TYPE_LARGE));
	return byml::dump_default(tmem, byml::dict_value(document))!!;
}

fn void an_item_got_the_small_way_is_one_whose_pouch_chain_names_no_get_type() @test => @pool()
{
	String key_item_default = "Component/PouchContentParam/KeyItemDefault.game__component__PouchContentParam.bgyml";
	String melody = "Component/PouchContentParam/KeyItemMelody.game__component__PouchContentParam.bgyml";
	String default_file = "Component/PouchContentParam/Default.game__component__PouchContentParam.bgyml";
	String default_work = "Work/Component/PouchContentParam/Default.game__component__PouchContentParam.gyml";
	sarc::Entry[3] entries = {
		// the bigger bags: GetType through KeyItemDefault
		{ .name = key_item_default, .data = pouch_file_bytes(default_work, true) },
		// the songs: none anywhere, so the quick get would take a song lying in the world
		{ .name = melody, .data = pouch_file_bytes(default_work, false) },
		{ .name = default_file, .data = pouch_file_bytes("", false) },
	};
	PackFiles files = { .entries = entries[..] };
	assert(pickups::pouch_names_get_type(tmem, files, key_item_default));
	assert(!pickups::pouch_names_get_type(tmem, files, melody));
	assert(!pickups::pouch_names_get_type(tmem, files, "Component/PouchContentParam/Missing.game__component__PouchContentParam.bgyml"));
}
