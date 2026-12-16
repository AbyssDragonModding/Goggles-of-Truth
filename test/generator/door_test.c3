// Tests for goggles::generator::door (src/generator/door.c3), with the romfs scenario that also runs
// goggles::generator::longshot_vines.
//
// door.zig has no tests of its own. The first tests check the two edits on small BYML trees built here (no game
// needed). The last one runs fixed scenarios against the extracted romfs (skipped when it is missing, so the suite
// runs on any computer): the clean patch of both modules, the same patches again on their own output, and one
// changed game file per way the door patch (or the vines patch) can refuse a file. It compares every progress line,
// result and emitted file (length, SHA-256, dictionary, compression, original length) with what a throwaway program
// built from the frozen door.zig and longshot_vines.zig (release 0.8.9) printed for the same scenarios.
module goggles::tests::generator::door;
import goggles::generator::door;
import goggles::generator::longshot_vines;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::byml;
import goggles::formats::zstd;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::progress;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String PEDESTAL_PLACEMENT = "Banc/Market/Market_Child_Static.bcett.byml.zs";
const String DOOR_LOGIC = "Logic/Market_Common_f252.logic.module.ainb";
const String ADULT_FIELD = "Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs";
const ulong DRAW_GROUP_HASH = 11738513547087641325;
const ulong FIRST_PULL_ACTOR_HASH = 17385100471140562353;
const ulong SECOND_REQUEST_ACTOR_HASH = 2548516804884289836;
const ulong SWORD_ACTOR_HASH = 1016238122178870176;

<* Every line a Progress reports goes here (as "LOG <line>"); initialised with `mem` before use. *>
List{String} reported_lines @local;

fn void keep_reported_line(void* context, String line) @local
{
	reported_lines.push(string::format(mem, "LOG %s", line));
}

fn Progress collecting_progress() @local => { .context = null, .write_fn = &keep_reported_line };

fn void free_reported_lines() @local
{
	foreach (line : reported_lines) alloc::free(mem, line.ptr);
	reported_lines.free();
}

// --------------------------------------------------------------------------------------- without the game

<* A dictionary entry list built in `allocator`. *>
fn Dict* reference_to(Allocator allocator, String id, ulong actor_hash) @local
{
	Dict* reference = byml::dict_create(allocator);
	reference.put("Id", byml::string_value(id));
	reference.put("Path", byml::string_value(id));
	reference.put("Reference", byml::uint64_value(actor_hash));
	return reference;
}

fn Dict* actor_with(Allocator allocator, ulong actor_hash, String actor_type) @local
{
	Dict* actor = byml::dict_create(allocator);
	actor.put("Gyaml", byml::string_value(actor_type));
	actor.put("Hash", byml::uint64_value(actor_hash));
	return actor;
}

<* A small stage file laid out like the game's Market_Child_Static where the patch looks. *>
fn Dict* pedestal_stage(Allocator allocator) @local
{
	Dict* root = byml::dict_create(allocator);
	Array* groups = root.ensure_array("AiGroups");
	Dict* other_group = byml::dict_create(allocator);
	other_group.put("Hash", byml::uint64_value(5));
	other_group.put("Logic", byml::string_value("Logic/Other.logic.module.ain"));
	groups.append(byml::dict_value(other_group));
	Dict* group = byml::dict_create(allocator);
	group.put("Hash", byml::uint64_value(DRAW_GROUP_HASH));
	group.put("Logic", byml::string_value("Logic/Module/Market_Child_Prefab/Market_Child_Prefab_e700.logic.module.ain"));
	Array* references = group.ensure_array("References");
	references.append(byml::dict_value(reference_to(allocator, "EventRequestActor_7fe2", FIRST_PULL_ACTOR_HASH)));
	references.append(byml::dict_value(reference_to(allocator, "EventRequestActor_0b2e", SECOND_REQUEST_ACTOR_HASH)));
	references.append(byml::dict_value(reference_to(allocator, "Obj_TimeTemple_MasterSword_A_01_e482", SWORD_ACTOR_HASH)));
	groups.append(byml::dict_value(group));
	Array* actors = root.ensure_array("Actors");
	Dict* first_pull = actor_with(allocator, FIRST_PULL_ACTOR_HASH, "EventRequestActor");
	first_pull.ensure_dict("Dynamic").put("RequestEventName", byml::string_value("Market_Child_DoorOfTime_Draw"));
	actors.append(byml::dict_value(first_pull));
	actors.append(byml::dict_value(actor_with(allocator, SECOND_REQUEST_ACTOR_HASH, "EventRequestActor")));
	actors.append(byml::dict_value(actor_with(allocator, SWORD_ACTOR_HASH, "Obj_TimeTemple_MasterSword_A_01")));
	return root;
}

fn Dict* draw_group_of(Dict* root) @local
{
	foreach (group_value : root.get_array("AiGroups")!!.items)
	{
		if (group_value.dict.get_int("Hash")!! == DRAW_GROUP_HASH) return group_value.dict;
	}
	unreachable("no draw group");
}

fn void the_pedestal_group_gets_the_ungated_module() @test => @pool()
{
	Progress quiet = progress::silent();
	char[] stage_bytes = byml::dump_default(tmem, byml::dict_value(pedestal_stage(tmem)))!!;
	char[] opened = door::open_pedestal(tmem, stage_bytes, &quiet)!!;
	Dict* group = draw_group_of(byml::load_dict(tmem, opened)!!);
	assert(group.get_string("Logic")!! == "Logic/Module/SpiritTemple_Prefab/SpiritTemple_Prefab_5299.logic.module.ain");
	Array* references = group.get_array("References")!!;
	assert(references.len() == 2);
	// the first-pull request and the sword, under the ungated module's ids; their paths and targets are kept
	Dict* first_pull = references.items[0].dict;
	assert(first_pull.get_string("Id")!! == "EventRequestActor_7a32");
	assert(first_pull.get_string("Path")!! == "EventRequestActor_7fe2");
	assert((ulong)first_pull.get_int("Reference")!! == FIRST_PULL_ACTOR_HASH);
	Dict* sword = references.items[1].dict;
	assert(sword.get_string("Id")!! == "CheckAttentionActor_8348");
	assert(sword.get_string("Path")!! == "Obj_TimeTemple_MasterSword_A_01_e482");
	assert((ulong)sword.get_int("Reference")!! == SWORD_ACTOR_HASH);
	// the other group is untouched
	Dict* other_group = byml::load_dict(tmem, opened)!!.get_array("AiGroups")!!.items[0].dict;
	assert(other_group.get_string("Logic")!! == "Logic/Other.logic.module.ain");
}

fn void an_unexpected_pedestal_is_refused_with_a_reason() @test => @pool()
{
	Progress quiet = progress::silent();

	Dict* root = pedestal_stage(tmem);
	draw_group_of(root).put("Logic", byml::string_value("Logic/Other.logic.module.ain"));
	char[] stage_bytes = byml::dump_default(tmem, byml::dict_value(root))!!;
	assert(@catch(door::open_pedestal(tmem, stage_bytes, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the child pedestal group is not as expected");

	root = pedestal_stage(tmem);
	(void)draw_group_of(root).get_array("References")!!.items.pop();
	stage_bytes = byml::dump_default(tmem, byml::dict_value(root))!!;
	assert(@catch(door::open_pedestal(tmem, stage_bytes, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the child pedestal references are not as expected");

	root = pedestal_stage(tmem);
	root.get_array("Actors")!!.items[2].dict.put("Gyaml", byml::string_value("Obj_Other"));
	stage_bytes = byml::dump_default(tmem, byml::dict_value(root))!!;
	assert(@catch(door::open_pedestal(tmem, stage_bytes, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the child pedestal actor Obj_TimeTemple_MasterSword_A_01_e482 is not as expected");

	root = pedestal_stage(tmem);
	root.get_array("Actors")!!.items[0].dict.get_dict("Dynamic")!!.put("RequestEventName", byml::string_value("Other"));
	stage_bytes = byml::dump_default(tmem, byml::dict_value(root))!!;
	assert(@catch(door::open_pedestal(tmem, stage_bytes, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the first-pull request is not as expected");

	// not BYML at all: Zig's InvalidData, not a refusal
	assert(@catch(door::open_pedestal(tmem, "not a stage file", &quiet)) == bytes::INVALID_DATA);
}

fn void a_logic_module_that_is_not_the_games_is_refused() @test => @pool()
{
	Progress quiet = progress::silent();
	// it has the one quest step, but not the game module's SHA-256
	char[] logic_module = "....Step06\0....";
	assert(@catch(door::open_door_logic(tmem, logic_module, &quiet)) == patchset::NOT_AS_EXPECTED);
	assert(quiet.failure_message() == "the door's logic module is not the expected one");
}

// --------------------------------------------------------------------------------------- against the Zig harness

<* What the Zig harness (door-parity-harness.zig in the thread's notes) printed for the romfs. *>
const String[] ZIG_SCENARIO_LINES = {
	"SCENARIO clean",
	"LOG Door of Time: Open (door logic and Master Sword pedestal changed)",
	"RESULT door=true",
	"RESULT vines=2",
	"STATE clean count=4",
	" P Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs len=591144 sha=ed0c44f4b571bf4b1e016fdf53d5bf7140ab068ebbadd0d93ebb006baf4fbdab dict=bcett.byml.zsdic compressed=true original=591144",
	" P Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs len=594872 sha=4837042afd2679ef45cd15dbb62a8e1e6e901886d9ea952b330bf60db8e481f7 dict=bcett.byml.zsdic compressed=true original=594868",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259184 sha=5c8d45a61fc176d8a4b291c5ccec8cc07a518c1e192f9ed2abb924c1478d84ac dict=bcett.byml.zsdic compressed=true original=259184",
	" P Logic/Market_Common_f252.logic.module.ainb len=7651 sha=5c8339f62c5aca4422985244307685c6d2447300ab3ada49ef7e23dce6516431 dict=-null- compressed=false original=7651",
	"SCENARIO again",
	"LOG warning: Door of Time not opened (the door's logic module is not the expected one)",
	"RESULT door=false",
	"LOG note: no Longshot wall at the Lake Hylia tree in Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs; left as it is",
	"LOG note: no Longshot wall at the Lake Hylia tree in Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs; left as it is",
	"RESULT vines=0",
	"STATE again count=4",
	" P Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs len=591144 sha=ed0c44f4b571bf4b1e016fdf53d5bf7140ab068ebbadd0d93ebb006baf4fbdab dict=bcett.byml.zsdic compressed=true original=591144",
	" P Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs len=594872 sha=4837042afd2679ef45cd15dbb62a8e1e6e901886d9ea952b330bf60db8e481f7 dict=bcett.byml.zsdic compressed=true original=594868",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259184 sha=5c8d45a61fc176d8a4b291c5ccec8cc07a518c1e192f9ed2abb924c1478d84ac dict=bcett.byml.zsdic compressed=true original=259184",
	" P Logic/Market_Common_f252.logic.module.ainb len=7651 sha=5c8339f62c5aca4422985244307685c6d2447300ab3ada49ef7e23dce6516431 dict=-null- compressed=false original=7651",
	"SCENARIO group_logic",
	"LOG warning: Door of Time not opened (the child pedestal group is not as expected)",
	"RESULT door=false",
	"STATE group_logic count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259144 sha=7f046f84ab2995703222a3db543ae8c23c97d6c5807a46bd4bf160f9fbc5b930 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO group_twice",
	"LOG warning: Door of Time not opened (the child pedestal group is not as expected)",
	"RESULT door=false",
	"STATE group_twice count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259192 sha=ab58807abada8d87760953b3b97c79a274838c15fe93090868be5c5715edd6e8 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO refs_short",
	"LOG warning: Door of Time not opened (the child pedestal references are not as expected)",
	"RESULT door=false",
	"STATE refs_short count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259112 sha=da653dbf6b27580f6f2fb596d0be9a3685c4ba6fac57f4ce1901a7ba632978d9 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO ref_id",
	"LOG warning: Door of Time not opened (the child pedestal references are not as expected)",
	"RESULT door=false",
	"STATE ref_id count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259208 sha=b05eedfe4519f6eabd23f26819635904be5f2d886e88c2af24eba5c0851df65c dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO actor_gyaml",
	"LOG warning: Door of Time not opened (the child pedestal actor Obj_TimeTemple_MasterSword_A_01_e482 is not as expected)",
	"RESULT door=false",
	"STATE actor_gyaml count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259168 sha=d7c5b268376d92e769bf839f6b02d0f69f38d8558a58383ad991ea91093b2491 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO ref_path",
	"LOG warning: Door of Time not opened (the child pedestal actor EventRequestActor_7fe2 is not as expected)",
	"RESULT door=false",
	"STATE ref_path count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259200 sha=e79284a1ba0026b125d14b84c7e65d988d664c36a618769b7d803cb81143e793 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO ref_target",
	"LOG warning: Door of Time not opened (the child pedestal actor Obj_TimeTemple_MasterSword_A_01_e482 is not as expected)",
	"RESULT door=false",
	"STATE ref_target count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259192 sha=eb2d7338ffbcac2d905f1ca00b7ad04f343368fe8ebc30dbfaa15d611808e529 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO request_event",
	"LOG warning: Door of Time not opened (the first-pull request is not as expected)",
	"RESULT door=false",
	"STATE request_event count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259168 sha=b077428cd79735a7d8c31cd4f96d933bee24a0ca2eb2cad916b5b85f08b866bf dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO no_dynamic",
	"LOG warning: Door of Time not opened (the first-pull request is not as expected)",
	"RESULT door=false",
	"STATE no_dynamic count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259136 sha=af2e258063ad6c172199adaba2ca3180782885372657b753bce40bf654630aa5 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO no_actors",
	"LOG warning: Door of Time not opened (the child pedestal group is not as expected)",
	"RESULT door=false",
	"STATE no_actors count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=100616 sha=1484691f4f73d77e4cdc2553c2a8b3d43e80a90bae6ca727b743f3dea6226f91 dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO actor_twice",
	"LOG warning: Door of Time not opened (the child pedestal actor EventRequestActor_0b2e is not as expected)",
	"RESULT door=false",
	"STATE actor_twice count=1",
	" P Banc/Market/Market_Child_Static.bcett.byml.zs len=259192 sha=5a100bdbf9add03225c3492c33c2d53c09b54a24f8ec231f9ba7c6ab769a464e dict=bcett.byml.zsdic compressed=true original=259184",
	"SCENARIO logic_byte",
	"LOG warning: Door of Time not opened (the door's logic module is not the expected one)",
	"RESULT door=false",
	"STATE logic_byte count=1",
	" P Logic/Market_Common_f252.logic.module.ainb len=7651 sha=6b456327123fdb5ed84c7d08a57758de7a3594a3d799612fa4a40085c4a94955 dict=-null- compressed=false original=7651",
	"SCENARIO vines_no_actors",
	"RESULT vines error=InvalidData",
	"STATE vines_no_actors count=2",
	" P Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs len=124 sha=251a363d88a744549c33e069bfe6d60fa8c487f3560a82b2075e7990042066fa dict=bcett.byml.zsdic compressed=true original=591144",
	" P Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs len=594872 sha=4837042afd2679ef45cd15dbb62a8e1e6e901886d9ea952b330bf60db8e481f7 dict=bcett.byml.zsdic compressed=true original=594868",
	"SCENARIO vines_no_wall",
	"LOG note: no Longshot wall at the Lake Hylia tree in Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs; left as it is",
	"RESULT vines=1",
	"STATE vines_no_wall count=2",
	" P Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs len=591128 sha=3809777b297bd320e07a65101b2c98b5c4fc81ec9739ec7eb81215cb75dd4ab3 dict=bcett.byml.zsdic compressed=true original=591144",
	" P Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs len=594872 sha=4837042afd2679ef45cd15dbb62a8e1e6e901886d9ea952b330bf60db8e481f7 dict=bcett.byml.zsdic compressed=true original=594868",
};

fn String text_or_null(String text) @local => text.ptr == null ? "-null-" : text;

fn void show_all(List{String}* lines, PatchSet* patches, String label) @local => @pool()
{
	String[] paths = patches.sorted_paths(tmem);
	lines.push(string::format(mem, "STATE %s count=%d", label, paths.len));
	foreach (rel : paths)
	{
		Patched patched = patches.current.get(rel)!!;
		char[64] digest = hash::hex_lower(hash::sha256_digest(patched.data));
		lines.push(string::format(mem, " P %s len=%d sha=%s dict=%s compressed=%s original=%d", rel, patched.data.len,
			(String)digest[..], text_or_null(patched.dictionary), patched.compressed, patches.original_length.get(rel)!!));
	}
}

<* The reported lines so far moved into `lines`. *>
fn void take_reported_lines(List{String}* lines) @local
{
	foreach (line : reported_lines) lines.push(line);
	reported_lines.clear();
}

fn void run_door(List{String}* lines, PatchSet* patches, Progress* reporter) @local
{
	bool? opened = door::patch_open_door(patches, reporter);
	take_reported_lines(lines);
	if (catch failure = opened)
	{
		lines.push(string::format(mem, "RESULT door error=%s", patchset::patch_fault_name(failure)));
	}
	else
	{
		lines.push(string::format(mem, "RESULT door=%s", opened));
	}
	patches.end_step();
}

fn void run_vines(List{String}* lines, PatchSet* patches, Progress* reporter) @local
{
	usz? walls_changed = longshot_vines::patch(patches.world, patches, reporter);
	take_reported_lines(lines);
	if (catch failure = walls_changed)
	{
		lines.push(string::format(mem, "RESULT vines error=%s", patchset::patch_fault_name(failure)));
	}
	else
	{
		lines.push(string::format(mem, "RESULT vines=%d", walls_changed));
	}
	patches.end_step();
}

fn Dict* find_by_hash(Array* entries, ulong wanted_hash) @local
{
	foreach (value : entries.items)
	{
		if (try entry = value.as_dict())
		{
			if (try entry_hash = entry.get_int("Hash"))
			{
				if ((ulong)entry_hash == wanted_hash) return entry;
			}
		}
	}
	unreachable("no entry with that hash");
}

<* One changed game file per way a patch can refuse it (the harness's Mutation, in its order). *>
enum ScenarioChange
{
	GROUP_LOGIC,
	GROUP_TWICE,
	REFS_SHORT,
	REF_ID,
	ACTOR_GYAML,
	REF_PATH,
	REF_TARGET,
	REQUEST_EVENT,
	NO_DYNAMIC,
	NO_ACTORS,
	ACTOR_TWICE,
	LOGIC_BYTE,
	VINES_NO_ACTORS,
	VINES_NO_WALL,
}

const String[*] SCENARIO_CHANGE_NAMES = {
	"group_logic", "group_twice", "refs_short", "ref_id", "actor_gyaml", "ref_path", "ref_target", "request_event",
	"no_dynamic", "no_actors", "actor_twice", "logic_byte", "vines_no_actors", "vines_no_wall",
};

<* Emits the changed game file of `change` (in the step's scratch memory, as the harness did). *>
fn void emit_changed_file(PatchSet* patches, ScenarioChange change) @local
{
	Allocator allocator = patches.allocator;
	if (change == LOGIC_BYTE)
	{
		Latest logic = patches.read(DOOR_LOGIC)!!;
		char[] changed_logic = alloc::new_array(allocator, char, logic.data.len);
		changed_logic[..] = logic.data[..];
		changed_logic[100] += 1;
		patches.emit(DOOR_LOGIC, logic.data, changed_logic, zstd::NO_DICTIONARY, false)!!;
		return;
	}
	if (change == VINES_NO_ACTORS || change == VINES_NO_WALL)
	{
		Latest original = patches.read(ADULT_FIELD)!!;
		Dict* root = byml::load_dict(allocator, original.data)!!;
		if (change == VINES_NO_ACTORS)
		{
			(void)root.remove("Actors");
		}
		else
		{
			foreach (value : root.get_array("Actors")!!.items)
			{
				if (try actor = value.as_dict())
				{
					if ((actor.get_string("Gyaml") ?? "") == "FldObj_AirWall_Hookshot") actor.put("Gyaml", byml::string_value("Gone"));
				}
			}
		}
		patches.emit_zs(ADULT_FIELD, original, byml::dump_default(allocator, byml::dict_value(root))!!)!!;
		return;
	}
	Latest original = patches.read(PEDESTAL_PLACEMENT)!!;
	Dict* root = byml::load_dict(allocator, original.data)!!;
	Array* groups = root.get_array("AiGroups")!!;
	Dict* group = find_by_hash(groups, DRAW_GROUP_HASH);
	Array* references = group.get_array("References")!!;
	Array* actors = root.get_array("Actors")!!;
	switch (change)
	{
		case GROUP_LOGIC: group.put("Logic", byml::string_value("Logic/Other.logic.module.ain"));
		case GROUP_TWICE: groups.append(byml::dict_value(group).clone(allocator));
		case REFS_SHORT: (void)references.items.pop();
		case REF_ID: references.items[1].dict.put("Id", byml::string_value("Something_1234"));
		case ACTOR_GYAML: find_by_hash(actors, SWORD_ACTOR_HASH).put("Gyaml", byml::string_value("Obj_Other"));
		case REF_PATH: references.items[0].dict.put("Path", byml::string_value("Wrong"));
		case REF_TARGET: references.items[2].dict.put("Reference", byml::uint64_value(5));
		case REQUEST_EVENT:
			find_by_hash(actors, FIRST_PULL_ACTOR_HASH).get_dict("Dynamic")!!.put("RequestEventName", byml::string_value("Other_Event"));
		case NO_DYNAMIC: (void)find_by_hash(actors, FIRST_PULL_ACTOR_HASH).remove("Dynamic");
		case NO_ACTORS: (void)root.remove("Actors");
		case ACTOR_TWICE: actors.append(byml::dict_value(find_by_hash(actors, SECOND_REQUEST_ACTOR_HASH)).clone(allocator));
		default: unreachable();
	}
	patches.emit_zs(PEDESTAL_PLACEMENT, original, byml::dump_default(allocator, byml::dict_value(root))!!)!!;
}

fn void same_scenarios_as_the_zig_door_and_vines() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("door_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 1024 * 1024);
	defer keep_arena.free();
	reported_lines.init(mem);
	defer free_reported_lines();
	Progress reporter = collecting_progress();
	List{String} lines;
	lines.init(mem);
	defer
	{
		foreach (line : lines) alloc::free(mem, line.ptr);
		lines.free();
	}

	{
		lines.push(string::format(mem, "SCENARIO clean"));
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(&keep_arena, &scratch, game_world);
		defer patches.free();
		run_door(&lines, &patches, &reporter);
		run_vines(&lines, &patches, &reporter);
		show_all(&lines, &patches, "clean");
		lines.push(string::format(mem, "SCENARIO again"));
		run_door(&lines, &patches, &reporter);
		run_vines(&lines, &patches, &reporter);
		show_all(&lines, &patches, "again");
	}
	foreach (change : ScenarioChange::values)
	{
		String name = SCENARIO_CHANGE_NAMES[change.ordinal];
		lines.push(string::format(mem, "SCENARIO %s", name));
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(&keep_arena, &scratch, game_world);
		defer patches.free();
		emit_changed_file(&patches, change);
		patches.end_step();
		if (change == VINES_NO_ACTORS || change == VINES_NO_WALL)
		{
			run_vines(&lines, &patches, &reporter);
		}
		else
		{
			run_door(&lines, &patches, &reporter);
		}
		show_all(&lines, &patches, name);
	}

	sz compared = min(lines.len(), (sz)ZIG_SCENARIO_LINES.len);
	for (sz index = 0; index < compared; index++)
	{
		if (lines[index] != ZIG_SCENARIO_LINES[index])
		{
			io::printfn("line %d differs:\n  zig: %s\n  c3:  %s", index + 1, ZIG_SCENARIO_LINES[index], lines[index]);
		}
		assert(lines[index] == ZIG_SCENARIO_LINES[index]);
	}
	assert(lines.len() == (sz)ZIG_SCENARIO_LINES.len);
}
