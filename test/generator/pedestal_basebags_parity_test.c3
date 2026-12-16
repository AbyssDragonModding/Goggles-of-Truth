// Romfs scenarios for goggles::generator::pedestal and goggles::generator::basebags, compared with the Zig code.
//
// Runs fixed scenarios against the extracted romfs (skipped when it is missing, so the suite runs on any computer):
// both patches on the game's own files, the same patches again on their own output, and one changed game file per
// way either patch can refuse a file. It compares every progress line, result and emitted file (length, SHA-256,
// dictionary, compression, original length) with what a throwaway program built from the frozen pedestal.zig and
// basebags.zig (release 0.8.9) printed for the same scenarios. The basebags step runs as patches.zig runs it: read
// ActionGuide, add the hook, emit it (the failure message is printed where patches.zig puts its own words).
module goggles::tests::generator::pedestal_basebags_parity;
import goggles::generator::pedestal;
import goggles::generator::basebags;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::byml;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::hash;
import goggles::core::fs;
import goggles::core::progress;
import std::io, std::collections::list;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String PEDESTAL_LOGIC = "Logic/Market_Adult_Prefab_89da.logic.module.ainb";
const String TEMPLE_PLACEMENT = "Banc/Market/Market_Adult_Static.bcett.byml.zs";
const String ERA_CHANGE_FLOW = "Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs";
const ulong SHEIK_HASH = 0x250B05BD040DD847;
const ulong SECOND_ANCHOR_HASH = 0x7DA944BD4DC71802;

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

fn void run_pedestal(List{String}* lines, PatchSet* patches, Progress* reporter) @local
{
	bool? all_made = pedestal::patch_adult_pedestal(patches.world, patches, reporter);
	take_reported_lines(lines);
	if (catch failure = all_made)
	{
		lines.push(string::format(mem, "RESULT pedestal error=%s", patchset::patch_fault_name(failure)));
	}
	else
	{
		lines.push(string::format(mem, "RESULT pedestal=%s", all_made));
	}
	patches.end_step();
}

<* As patches.zig runs it. *>
fn void run_base_bags(List{String}* lines, PatchSet* patches, Progress* reporter) @local
{
	Latest original = patches.read(basebags::ACTION_GUIDE_FLOW_PATH)!!;
	char[]? hooked = basebags::add_hook(patches.allocator, original.data, reporter);
	take_reported_lines(lines);
	if (catch failure = hooked)
	{
		lines.push(string::format(mem, "RESULT basebags error=%s failure=%s", patchset::patch_fault_name(failure),
			reporter.failure_message()));
	}
	else
	{
		patches.emit_zs(basebags::ACTION_GUIDE_FLOW_PATH, original, hooked)!!;
		lines.push(string::format(mem, "RESULT basebags=emitted"));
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

<* The event putting the Kokiri Sword in the other age's slot. *>
fn ushort find_kokiri_sword_fill(evfl::Flowchart* flowchart) @local
{
	foreach (index, &event : flowchart.events)
	{
		if (!flowchart.is_action(event, "GameDataActor", "EventTriggerSetGameDataString64")) continue;
		evfl::Container* params = event.action.params;
		if (params == null) continue;
		if (params.is_string("GameDataName", "PlayerStatus.AnotherEraEquipWeapon") && params.is_string("Value", "Weapon_Sword_Kokiri"))
		{
			return (ushort)index;
		}
	}
	unreachable("no Kokiri Sword fill");
}

fn void rename_actor(evfl::Flowchart* flowchart, String from, String to) @local
{
	foreach (&actor : flowchart.actors)
	{
		if (actor.name == from) actor.name = to;
	}
}

<* One changed game file per way a patch can refuse it (the harness's Mutation, in its order). *>
enum ScenarioChange
{
	LOGIC_FLAG_RENAMED,
	SHEIK_ANCHOR_GONE,
	SHEIK_TRANSLATE_SHORT,
	SHEIK_TWICE,
	TEMPLE_NO_ACTORS,
	ERA_NOT_FLOW,
	ERA_NO_FILL,
	ERA_FILL_TWICE,
	ERA_ENTRY_AT_FILL,
	ERA_NO_POUCH,
	GUIDE_NO_SHOP,
	GUIDE_EMPTY,
	GUIDE_NO_POUCH,
}

const String[*] SCENARIO_CHANGE_NAMES = {
	"logic_flag_renamed", "sheik_anchor_gone", "sheik_translate_short", "sheik_twice", "temple_no_actors",
	"era_not_flow", "era_no_fill", "era_fill_twice", "era_entry_at_fill", "era_no_pouch", "guide_no_shop",
	"guide_empty", "guide_no_pouch",
};

<* Emits the changed game file of `change` (in the step's scratch memory, as the harness did). *>
fn void emit_changed_file(PatchSet* patches, ScenarioChange change) @local
{
	Allocator allocator = patches.allocator;
	switch (change)
	{
		case LOGIC_FLAG_RENAMED:
			Latest logic = patches.read(PEDESTAL_LOGIC)!!;
			char[] changed_logic = alloc::new_array(allocator, char, logic.data.len);
			changed_logic[..] = logic.data[..];
			sz flag_at = ((String)changed_logic).index_of("SageOfForest_IsCompleted_Exp")!!;
			changed_logic[flag_at] = 'T';
			patches.emit(PEDESTAL_LOGIC, logic.data, changed_logic, zstd::NO_DICTIONARY, false)!!;
		case SHEIK_ANCHOR_GONE:
		case SHEIK_TRANSLATE_SHORT:
		case SHEIK_TWICE:
		case TEMPLE_NO_ACTORS:
			Latest original = patches.read(TEMPLE_PLACEMENT)!!;
			Dict* root = byml::load_dict(allocator, original.data)!!;
			Array* actors = root.get_array("Actors")!!;
			switch (change)
			{
				case SHEIK_ANCHOR_GONE: find_by_hash(actors, SECOND_ANCHOR_HASH).put("Gyaml", byml::string_value("Other"));
				case SHEIK_TRANSLATE_SHORT: (void)find_by_hash(actors, SHEIK_HASH).get_array("Translate")!!.items.pop();
				case SHEIK_TWICE: actors.append(byml::dict_value(find_by_hash(actors, SHEIK_HASH)).clone(allocator));
				case TEMPLE_NO_ACTORS: (void)root.remove("Actors");
				default: unreachable();
			}
			patches.emit_zs(TEMPLE_PLACEMENT, original, byml::dump_default(allocator, byml::dict_value(root))!!)!!;
		case ERA_NOT_FLOW:
			Latest original = patches.read(ERA_CHANGE_FLOW)!!;
			char[] not_a_flow = alloc::new_array(allocator, char, "not an event flow".len);
			not_a_flow[..] = "not an event flow"[..];
			patches.emit_zs(ERA_CHANGE_FLOW, original, not_a_flow)!!;
		case ERA_NO_FILL:
		case ERA_FILL_TWICE:
		case ERA_ENTRY_AT_FILL:
		case ERA_NO_POUCH:
			Latest original = patches.read(ERA_CHANGE_FLOW)!!;
			evfl::Document document = evfl::read(allocator, original.data)!!;
			evfl::Flowchart* flowchart = document.flowchart;
			ushort fill = find_kokiri_sword_fill(flowchart);
			switch (change)
			{
				case ERA_NO_FILL:
					flowchart.events.get_ref(fill).action.params.put(allocator, "Value", evfl::string_param("Weapon_Sword_Master"));
				case ERA_FILL_TWICE:
					evfl::Event copy = flowchart.events[fill].clone(allocator);
					copy.name = "HarnessFillCopy";
					flowchart.add_event(allocator, copy);
				case ERA_ENTRY_AT_FILL: flowchart.entry_points.get_ref(0).main_event = fill;
				case ERA_NO_POUCH: rename_actor(flowchart, "PouchSystemActor", "HarnessPouch");
				default: unreachable();
			}
			patches.emit_zs(ERA_CHANGE_FLOW, original, evfl::write(allocator, &document)!!)!!;
		case GUIDE_NO_SHOP:
		case GUIDE_EMPTY:
		case GUIDE_NO_POUCH:
			Latest original = patches.read(basebags::ACTION_GUIDE_FLOW_PATH)!!;
			evfl::Document document = evfl::read(allocator, original.data)!!;
			evfl::Flowchart* flowchart = document.flowchart;
			switch (change)
			{
				case GUIDE_NO_SHOP: flowchart.entry_point("ActionGuideForShop")!!.name = "HarnessRenamed";
				case GUIDE_EMPTY: flowchart.entry_point("ActionGuide")!!.main_event = evfl::NONE;
				case GUIDE_NO_POUCH: rename_actor(flowchart, "PouchSystemActor", "HarnessPouch");
				default: unreachable();
			}
			patches.emit_zs(basebags::ACTION_GUIDE_FLOW_PATH, original, evfl::write(allocator, &document)!!)!!;
	}
}

fn void same_scenarios_as_the_zig_pedestal_and_base_bags() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("pedestal_basebags_parity_test: extracted romfs not found, skipped");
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
		run_pedestal(&lines, &patches, &reporter);
		run_base_bags(&lines, &patches, &reporter);
		show_all(&lines, &patches, "clean");
		lines.push(string::format(mem, "SCENARIO again"));
		run_pedestal(&lines, &patches, &reporter);
		run_base_bags(&lines, &patches, &reporter);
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
		if (name.starts_with("guide_"))
		{
			run_base_bags(&lines, &patches, &reporter);
		}
		else
		{
			run_pedestal(&lines, &patches, &reporter);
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

<*
 What the Zig harness (pedestal-basebags-parity-harness.zig in the thread's notes) printed for the romfs. Except: the
 hooked ActionGuide (its two " P Event/EventFlow/ActionGuide" lines) is C3's since 0.9.0, whose hook also gives Deku
 Sticks' and Nuts' base bags (basebags AMMO_BAGS).
*>
const String[*] ZIG_SCENARIO_LINES @local = {
	"SCENARIO clean",
	"RESULT pedestal=true",
	"RESULT basebags=emitted",
	"STATE clean count=4",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=32008 sha=a7960eff3d1abe7bfa4a3222c9b69a620e692ce79c8f01b529928266d69beb5a dict=zs.zsdic compressed=true original=20160",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO again",
	"LOG warning: the adult pedestal's check in Logic/Market_Adult_Prefab_89da.logic.module.ainb not recognised (0 matches); left as it is",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: the Kokiri Sword check is already there; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"RESULT basebags error=NotAsExpected failure=ActionGuide already has the base bag checks",
	"STATE again count=4",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=32008 sha=a7960eff3d1abe7bfa4a3222c9b69a620e692ce79c8f01b529928266d69beb5a dict=zs.zsdic compressed=true original=20160",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO logic_flag_renamed",
	"LOG warning: the adult pedestal's check in Logic/Market_Adult_Prefab_89da.logic.module.ainb not recognised (0 matches); left as it is",
	"RESULT pedestal=false",
	"STATE logic_flag_renamed count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1919 sha=b32e353c1ed44da0a87b125528a1f8ceb45ac4ff807e75c29d01fdee42299daa dict=-null- compressed=false original=1919",
	"SCENARIO sheik_anchor_gone",
	"LOG warning: Sheik's place in the Temple of Time not recognised; she stays by the pedestal",
	"RESULT pedestal=false",
	"STATE sheik_anchor_gone count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30536 sha=e53bc5bcc5cad33e7bc6a9ad745a2cb19fb1340eeb0832222e7a364ce8c90d27 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO sheik_translate_short",
	"LOG warning: Sheik's place in the Temple of Time not recognised; she stays by the pedestal",
	"RESULT pedestal=false",
	"STATE sheik_translate_short count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30536 sha=5ff94cafc28341e2f90700ee5497db69ab6acd99aa11b84a75fde4ff8a2116e5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO sheik_twice",
	"LOG warning: Sheik's place in the Temple of Time not recognised; she stays by the pedestal",
	"RESULT pedestal=false",
	"STATE sheik_twice count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30544 sha=76dae31cec6f7dc25e6511a8bc6e98738eb1e4aaf202c5e1d23834b744d3a4f5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11416 sha=f25752bab4980eddf48d501cd5c68f6e0dad7e41c1461cd7749aa637da6494bc dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO temple_no_actors",
	"RESULT pedestal error=InvalidData",
	"STATE temple_no_actors count=2",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=6400 sha=4fbf5419d71b2e7b9480ae58f5f61b7b248d1c8dbbab18e68d4c28cdb50accd6 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO era_not_flow",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: ReplaceEquipmentForEraChange is not a readable event flow; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"STATE era_not_flow count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=17 sha=ea352403f38bfd129d1cd36de1f83b1829b17480ba3d3734af912cf031ec7f1a dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO era_no_fill",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: the Kokiri Sword is never put in PlayerStatus.AnotherEraEquipWeapon; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"STATE era_no_fill count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11160 sha=05f79c5bc0669c0b1fe93e2b5423d42dbd55e9a0aa5ac041cda60c6dacfdd9ab dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO era_fill_twice",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: the Kokiri Sword is put in PlayerStatus.AnotherEraEquipWeapon more than once; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"STATE era_fill_twice count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11480 sha=4f82446c3cf822b73c0e82cf6f8bac9e48a8baa1f5f3ae293091c6cb859dd67a dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO era_entry_at_fill",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: an entry starts at the Kokiri Sword's fill; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"STATE era_entry_at_fill count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11160 sha=7fbbfc1c16bc0f18b16019f2bcd30117416bff2ecb032a891c2397945a29f3e4 dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO era_no_pouch",
	"LOG warning: Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs: actor PouchSystemActor not in ReplaceEquipmentForEraChange; child Link may hold the Kokiri Sword without having it after a trip to adult",
	"RESULT pedestal=false",
	"STATE era_no_pouch count=3",
	" P Banc/Market/Market_Adult_Static.bcett.byml.zs len=30504 sha=573d3c719044d6f6b7a824a3a4cdf6b9b572c4a1eee708612d086124002f24d5 dict=bcett.byml.zsdic compressed=true original=30540",
	" P Event/EventFlow/ReplaceEquipmentForEraChange.bfevfl.zs len=11160 sha=ec9a9ce0fa160cd964bdddf625fd5ac9cfe563f7cf2bddae47ce497cd3148c59 dict=zs.zsdic compressed=true original=11160",
	" P Logic/Market_Adult_Prefab_89da.logic.module.ainb len=1945 sha=8a03941c67175e1f62c2854d583d9f6b0b408a4fee9ab1abb0f42f59c77b2f99 dict=-null- compressed=false original=1919",
	"SCENARIO guide_no_shop",
	"RESULT basebags error=NotAsExpected failure=ActionGuide has no ActionGuideForShop entry",
	"STATE guide_no_shop count=1",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=20160 sha=543d8675ebedd09f14666ac993e5019d5d7261b5afb90006ff4e16b650505b09 dict=zs.zsdic compressed=true original=20160",
	"SCENARIO guide_empty",
	"RESULT basebags error=NotAsExpected failure=ActionGuide's ActionGuide entry is empty",
	"STATE guide_empty count=1",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=20160 sha=530541ad00241b40299e8c4504564295e7ca6c2945100dbab3d77a10206d44d4 dict=zs.zsdic compressed=true original=20160",
	"SCENARIO guide_no_pouch",
	"RESULT basebags error=NotAsExpected failure=actor PouchSystemActor not in ActionGuide",
	"STATE guide_no_pouch count=1",
	" P Event/EventFlow/ActionGuide.bfevfl.zs len=20160 sha=1477eb99cde79eb5d2142bd593585ebb5baf7ef1d619465b2609b40e8fc300e3 dict=zs.zsdic compressed=true original=20160",
};
