// Quality-of-life patches that are not tied to item placement. Translated from src/generator/qol.zig (frozen Zig
// reference 0.8.9).
//
// Every emitted file, log line and failure message is Zig's byte for byte (test/generator/qol_test.c3).
//
// Faults are Zig's PatchError: patchset::NOT_AS_EXPECTED (with the message on the Progress), bytes::INVALID_DATA,
// world::GAME_FILES; Zig's OutOfMemory is a panic in C3.
//
// Memory: as in Zig, nothing is freed piece by piece: everything goes into the step's scratch memory
// (patches.allocator) or the allocator passed in (an arena). The parsed views of evfl_view own an arena of their own
// and are freed at the end of each function.
module goggles::generator::qol;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl, goggles::formats::evfl;
import goggles::formats::evfl_view, goggles::formats::ainb, goggles::formats::zstd;
import goggles::game::world, goggles::game::event_locations;
import goggles::generator::patchset, goggles::generator::flows, goggles::generator::pickups;
import goggles::generator::progressive_flows, goggles::generator::gamedata;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::sort;

alias CaseList = evfl::CaseList;
alias EventIndexList = evfl::EventIndexList;
alias StringList @local = List{String};
alias OffsetList @local = List{sz};

const ushort NONE @local = evfl::NONE;

<* `data` read as an event flow view; NOT_AS_EXPECTED (with a message) when it isn't one. Free the view. Zig: view. *>
fn evfl_view::View? read_view(Allocator allocator, char[] data, String rel, Progress* progress) @local
{
	evfl_view::View view;
	if (catch view.init(allocator, data)) return progress.fail(patchset::NOT_AS_EXPECTED, "%s is not a readable event flow", rel)~;
	return view;
}

<* Emits a view-patched flow after checking it still parses. Zig: emitView. *>
fn void? emit_view(PatchSet* patches, String rel, Latest original, evfl_view::View* view, Progress* progress) @local
{
	if (catch view.check(patches.allocator)) return progress.fail(patchset::NOT_AS_EXPECTED, "%s: the patched flow doesn't parse", rel)~;
	// emit keeps its own copy of the bytes (Zig duped them into patches.allocator first)
	patches.emit_zs(rel, original, view.bytes_view())!;
}

// --- Anju's cucco minigame -------------------------------------------------------------
// The fence count is compared against a constant 7 in the minigame's logic module (compare node: Int_A = 7, Int_B =
// live fence count). Anju's event flow also keeps a "cuccos remaining" counter that starts at 7 and is compared with
// 7 for her dialogue.
const String ANJU_AINB @local = "Logic/MiniGame_CatchCucco_c69b.logic.module.ainb";
const String ANJU_FLOW @local = "Event/EventFlow/Minigame_CatchCucco.bfevfl.zs";
const String ANJU_FLOW_110 @local = "Event/EventFlow/Minigame_CatchCucco.110.bfevfl.zs";
const String ANJU_COUNTER @local = "Npc_Hylia_049_Child_HowManyCuccos";

<* Anju wants `cuccos` cuccos instead of 7. Zig: patchAnju. *>
fn void? patch_anju(World* game_world, PatchSet* patches, Progress* progress, int cuccos)
{
	Allocator a = patches.allocator;
	if (!game_world.files.exists(ANJU_AINB))
	{
		progress.log("warning: Anju minigame logic not found; skipped");
		return;
	}
	Latest original = patches.read(ANJU_AINB)!;
	sz[] hits = ainb::find_constant_int_input_offsets(a, original.data, "Int_A", 7)!;
	if (hits.len != 1)
	{
		progress.log("warning: Anju minigame check not recognised (%d matches); skipped", hits.len);
		return;
	}
	char[] new_bytes = ((String)original.data).copy(a);
	bytes::put_i32(new_bytes, hits[0], cuccos);
	patches.emit(ANJU_AINB, original.data, new_bytes, zstd::NO_DICTIONARY, false)!;

	foreach (rel : (String[]){ ANJU_FLOW, ANJU_FLOW_110 })
	{
		if (!game_world.files.exists(rel)) continue;
		Latest data = patches.read(rel)!;
		evfl_view::View view = read_view(a, data.data, rel, progress)!;
		defer view.free();
		usz changed = 0;
		foreach (flowchart : view.flowcharts)
		{
			foreach (&event : flowchart.events)
			{
				evfl_view::Params* params = event.params;
				if (params == null) continue;
				if (!params.is_string("GameDataName", ANJU_COUNTER) || (params.get_int("Value") ?? -1) != 7) continue;
				bool is_set = event.action == "EventTriggerSetGameDataInt";
				bool is_query = event.query == "EventQueryIsGameDataInt";
				if (!is_set && !is_query) continue;
				sz? offset = params.int_offset("Value");
				if (catch offset) continue;
				view.set_int_param(offset, cuccos);
				changed++;
			}
		}
		if (changed > 0) emit_view(patches, rel, data, &view, progress)!;
	}
}

// --- Saria's Song ------------------------------------------------------------------------
// Two child-meadow logic modules start the song scene (and move Saria for it) only when DoorOfTime_IsAfter_Step01_Exp
// (met Zelda) is true; they are re-pointed to "owns an ocarina".
const String[2] SARIA_AINBS @local = {
	"Logic/SacredForestMeadow_Child_Prefab_3265.logic.module.ainb",
	"Logic/SacredForestMeadow_Child_Prefab_bbc3.logic.module.ainb",
};

<* Saria's Song scene checks `new_flag` instead of `old_flag` (gamedata::SARIA_GATE_OLD / NEW). Zig: patchSariaSong. *>
fn void? patch_saria_song(World* game_world, PatchSet* patches, Progress* progress, String old_flag, String new_flag)
{
	foreach (rel : SARIA_AINBS)
	{
		if (!game_world.files.exists(rel))
		{
			progress.log("warning: %s not found; Saria's Song still needs Zelda", rel);
			continue;
		}
		Latest original = patches.read(rel)!;
		ainb::Repointed repointed = ainb::repoint_string_constant(patches.allocator, original.data, "GameDataNameBoolExp", old_flag, new_flag)!;
		if (repointed.count != 1)
		{
			progress.log("warning: Saria's Song check in %s not recognised (%d matches); skipped", rel, repointed.count);
			continue;
		}
		patches.emit(rel, original.data, repointed.data, zstd::NO_DICTIONARY, false)!;
	}
}

// --- Dodongo's Cavern boulder and bag bombs ------------------------------------------------------
// Read with the decrypted dump (Pack/Actor/*.pack.txt, Logic/DeathMountainTrail_Child_Prefab_ffa7.ainb.txt):
// - The boulder (Obj_DeathMtTrail_BrokenRock_A_01) is a cracked rock without a life: it has the cracked rocks'
//   attack target shape ("Tgt"), death procedure (CrackObjectCommon) and fracture, but explosions don't hurt it. Only
//   its cutscene (Dm_DeathMtTrail_0010, started by the bomb flower's fruit) breaks it, with EventTriggerRequestDeath.
// - Every bombable rock in the game is a child of WallCrack: its ActorParam's "$parent" is
//   Work/Actor/WallCrack.engine__actor__ActorParam.gyml, it overrides a few components (Obj_Goron_BrokenRock_A_01:
//   model, physics, destruction and links only) and inherits the rest, among them the life (LifeParam WallCrack:
//   MaxLife 6, hurt only by bomb-type and hammer attacks), the blackboard, the drops and the perception emitter. Its
//   pack holds the WallCrack files those use, and WallCrack's ActorParam itself.
// Patch: the boulder becomes a WallCrack child the same way. Its ActorParam gets that "$parent" (every component it
// has stays its own; it inherits only the ones it lacks), and every file of the WallCrack pack its pack lacks is
// copied in unchanged. A bag bomb's explosion then breaks it like any cracked rock, when it explodes. The boulder's
// own logic (node 7, ActorLogicDeathProcComplete, Dead -> nodes 12, 11, 8) moves Get_StoneOfFire to DungeonStart,
// as after the cutscene, and its NoRespawn save flag keeps it broken. The bomb flower's cutscene is unchanged: it
// switches the boulder's death during events off first and breaks it itself.
//
// History (0.7.4): a graph patch first removed the boulder as soon as a bag bomb was next to it, before the bomb
// went off. Then the boulder got only WallCrack's LifeRef and GameParameterTableRef: the game crashed creating it
// when Death Mountain Trail loaded (Longshot: an access violation in BaseProcCreateAndDeleteThread), as the life
// needs the components it comes with. Before 0.7.4, a bag bomb started the bomb flower's cutscene, which softlocked.
const String DODONGO_BOULDER @local = "Obj_DeathMtTrail_BrokenRock_A_01";
const String DODONGO_BOULDER_PACK @local = "Pack/Actor/Obj_DeathMtTrail_BrokenRock_A_01.pack.zs";
const String DODONGO_BOULDER_PARAM @local = "Actor/Obj_DeathMtTrail_BrokenRock_A_01.engine__actor__ActorParam.bgyml";
const String BOMBABLE_ROCK_PACK @local = "Pack/Actor/WallCrack.pack.zs";
const String BOMBABLE_ROCK_PARAM @local = "Actor/WallCrack.engine__actor__ActorParam.bgyml";
const String BOMBABLE_ROCK_PARENT @local = "Work/Actor/WallCrack.engine__actor__ActorParam.gyml";

<* The bytes of file `name` in archive `pack`; a null slice when it isn't there. INVALID_DATA for a bad archive.
   Zig: findInPack (null for missing). *>
fn char[]? find_in_pack(Allocator allocator, char[] pack, String name) @local
{
	sarc::Entry entry;
	bool? found = sarc::find_file(allocator, pack, name, &entry);
	if (catch found) return bytes::INVALID_DATA~;
	char[] missing;
	if (!found) return missing;
	return entry.data;
}

<* A bag bomb's explosion breaks the boulder in front of Dodongo's Cavern (see above). False (with a warning) when the
   files aren't as expected. Zig: patchDodongoBagBombs. *>
fn bool? patch_dodongo_bag_bombs(World* game_world, PatchSet* patches, Restbl* resource_sizes, Progress* progress)
{
	if (!game_world.files.exists(DODONGO_BOULDER_PACK) || !game_world.files.exists(BOMBABLE_ROCK_PACK))
	{
		progress.log("warning: Dodongo's Cavern boulder or the cracked-rock actor not found; bag bombs still can't open it");
		return false;
	}
	Allocator a = patches.allocator;
	Latest boulder_raw = patches.read(DODONGO_BOULDER_PACK)!;
	Latest rock_raw = patches.read(BOMBABLE_ROCK_PACK)!;

	char[] param_bytes = find_in_pack(a, boulder_raw.data, DODONGO_BOULDER_PARAM)!;
	if (param_bytes.ptr == null)
	{
		progress.log("warning: %s has no ActorParam; bag-bomb patch skipped", DODONGO_BOULDER);
		return false;
	}
	byml::Dict* param = byml::load_dict(a, param_bytes)!;
	byml::Dict*? components = param.get_dict("Components");
	if (catch components)
	{
		progress.log("warning: %s's ActorParam has no Components; bag-bomb patch skipped", DODONGO_BOULDER);
		return false;
	}
	// why: only the boulder as the dump shows it: a cracked rock's death, no parent and no life of its own
	String death = components.get_string("DeathRef") ?? "";
	bool is_expected_boulder = death.contains("CrackObjectCommon") && !param.contains("$parent") && !components.contains("LifeRef");
	if (!is_expected_boulder)
	{
		progress.log("warning: %s isn't as expected (no cracked-rock death, or a parent or life already); bag-bomb patch skipped", DODONGO_BOULDER);
		return false;
	}
	if (find_in_pack(a, rock_raw.data, BOMBABLE_ROCK_PARAM)!.ptr == null)
	{
		progress.log("warning: the cracked-rock pack has no %s; bag-bomb patch skipped", BOMBABLE_ROCK_PARAM);
		return false;
	}
	param.put("$parent", byml::string_value(BOMBABLE_ROCK_PARENT));
	ushort version = pickups::version_of(param_bytes);
	byml::Value param_root = byml::dict_value(param);
	char[] new_param = byml::dump(a, &param_root, version, false)!;

	// every WallCrack file the boulder's pack lacks (what its inherited components read, and the parent itself)
	sarc::EntryList? rock_files = sarc::list_files(a, rock_raw.data);
	if (catch rock_files) return bytes::INVALID_DATA~;
	List{sarc::NewFile} added;
	added.init(a);
	foreach (file : rock_files)
	{
		if (find_in_pack(a, boulder_raw.data, (String)file.name)!.ptr != null) continue;
		added.push({ .name = file.name, .data = file.data });
	}
	char[]? new_pack = sarc::rebuild(a, boulder_raw.data, { { .name = DODONGO_BOULDER_PARAM, .data = new_param } }, added.array_view());
	if (catch new_pack) return bytes::INVALID_DATA~;
	patches.emit_zs(DODONGO_BOULDER_PACK, boulder_raw, new_pack)!;

	// why: a WallCrack child needs WallCrack's memory (its ActorInfo InstanceHeapSize: 130,080 bytes, the Goron City
	// rocks 114,624; the boulder had 97,640). Without it the game overran the boulder's memory creating it, a crash
	// loading Death Mountain Trail (an access violation in BaseProcCreateAndDeleteThread)
	if (!pickups::raise_actor_memory_to_fit(game_world, patches, DODONGO_BOULDER, "WallCrack")!)
	{
		progress.log("warning: no ActorInfo row for %s or WallCrack; bag-bomb patch skipped", DODONGO_BOULDER);
		return false;
	}

	// the resource size table lists files inside packs too: the bigger ActorParam needs a bigger entry (the copied
	// files are the WallCrack pack's own, already listed with their sizes)
	if (try listed_size = resource_sizes.get_size(DODONGO_BOULDER_PARAM))
	{
		if (new_param.len > param_bytes.len)
		{
			// Zig's u32 addition of an @intCast length (a parameter file is far below 4 GiB)
			uint grown = listed_size + (uint)(new_param.len - param_bytes.len);
			resource_sizes.set_size(DODONGO_BOULDER_PARAM, grown);
		}
	}
	return true;
}

// --- Songs: the teaching sub-flow also hands out the vanilla song -------------------------------
// Dm_SY_Ocarina's LearningOcarinaPlayAuto / ...ForSeek entries add the song being taught (by MelodyType) with
// EventTriggerAddOrRemovePouchContent, on top of each song event's own give node. With songs shuffled, those adds are
// set to 0 so a song location only gives its randomized item.
const String SONG_TEACH_FLOW @local = "Event/EventFlow/Dm_SY_Ocarina.bfevfl.zs";
const String SONG_TEACH_FLOW_110 @local = "Event/EventFlow/Dm_SY_Ocarina.110.bfevfl.zs";
const String[12] TAUGHT_SONGS @local = {
	"Item_Melody_ZeldaLullaby",  "Item_Melody_EponaSong",     "Item_Melody_SariaSong",      "Item_Melody_SunSong",
	"Item_Melody_TimeSong",      "Item_Melody_StormSong",     "Item_Melody_ForestMinuet",   "Item_Melody_FireBolero",
	"Item_Melody_WaterSerenade", "Item_Melody_SpiritRequiem", "Item_Melody_ShadowNocturne", "Item_Melody_LightPrelude",
};

<* The song lessons no longer hand out the vanilla song (see above). Zig: patchSongTeaching. *>
fn void? patch_song_teaching(World* game_world, PatchSet* patches, Progress* progress)
{
	usz changed = 0;
	foreach (rel : (String[]){ SONG_TEACH_FLOW, SONG_TEACH_FLOW_110 })
	{
		if (!game_world.files.exists(rel)) continue;
		Latest data = patches.read(rel)!;
		evfl_view::View view = read_view(patches.allocator, data.data, rel, progress)!;
		defer view.free();
		foreach (flowchart : view.flowcharts)
		{
			foreach (&event : flowchart.events)
			{
				evfl_view::Params* params = event.params;
				if (params == null) continue;
				if (event.action != "EventTriggerAddOrRemovePouchContent") continue;
				String? actor = params.get_string("Actor");
				if (catch actor) continue;
				if (!flows::contains(&TAUGHT_SONGS, actor) || (params.get_int("Num") ?? -1) != 1) continue;
				sz? offset = params.int_offset("Num");
				if (catch offset) continue;
				if (!event.reached_from("LearningOcarina")) continue;
				view.set_int_param(offset, 0);
				changed++;
			}
		}
		// (as in the Python version, the count is shared by both files)
		if (changed > 0) emit_view(patches, rel, data, &view, progress)!;
	}
	if (changed < TAUGHT_SONGS.len)
	{
		progress.log("warning: only %d of %d song-teaching gifts found; some songs may also be given vanilla", changed, TAUGHT_SONGS.len);
	}
}

// --- Open Zora's Fountain: the first arrival keeps King Zora moved -------------------------------
// Open Zora starts the Zora quest at Step07 (gamedata::ZORA_OPEN_QUEST_STEP). But the first arrival in Zora's Domain
// (Dm_SY_BancChangeArrive:Goto_ZoraDomain) sets the quest to Step03 (Step03_Impa if Impa told you about it), and
// ProgressChallengeStep also moves backwards: King Zora was back in front of Jabu-Jabu's door after leaving the
// dungeon (0.4.3 report), a softlock. Those two steps become Step07.
const String ZORA_ARRIVE_FLOW @local = "Event/EventFlow/Dm_SY_BancChangeArrive.bfevfl.zs";
const String ZORA_ARRIVE_ENTRY @local = "Goto_ZoraDomain";
const String[2] ZORA_ARRIVE_STEPS @local = { "Step03", "Step03_Impa" };

<* The first arrival in Zora's Domain sets the Zora quest to `step`. False (with a warning) when the flow isn't as
   expected. Zig: patchOpenZoraArrival. *>
fn bool? patch_open_zora_arrival(PatchSet* patches, Progress* progress, String step)
{
	Latest data = patches.read(ZORA_ARRIVE_FLOW)!;
	evfl_view::View view = read_view(patches.allocator, data.data, ZORA_ARRIVE_FLOW, progress)!;
	defer view.free();
	OffsetList offsets;
	offsets.init(patches.allocator);
	foreach (flowchart : view.flowcharts)
	{
		foreach (&event : flowchart.events)
		{
			if (event.action != "EventExecuteProgressChallengeStep") continue;
			if (!event.reached_from_exactly(ZORA_ARRIVE_ENTRY)) continue;
			evfl_view::Params* params = event.params;
			if (params == null) continue;
			if (!params.is_string("ChallengeName", "Get_StoneOfWater")) continue;
			String? step_name = params.get_string("StepName");
			if (catch step_name) continue;
			if (!flows::contains(&ZORA_ARRIVE_STEPS, step_name)) continue;
			// a string parameter always has its offset (Zig .?)
			offsets.push(params.string_offset("StepName")!!);
		}
	}
	if (offsets.len() != ZORA_ARRIVE_STEPS.len)
	{
		progress.log("warning: Zora's Domain arrival not recognised (%d matches); King Zora may move back in front of Jabu-Jabu", offsets.len());
		return false;
	}
	foreach (offset : offsets) view.set_string_param(offset, step);
	emit_view(patches, ZORA_ARRIVE_FLOW, data, &view, progress)!;
	return true;
}

// --- Open forest: Mido has already let you pass -------------------------------------------------
// Clearing Mido's blocker flag only removes his invisible wall. Where he stands comes from his AI schedule: he guards
// the path until Meet_DekuTree reaches Step02, which his own flow does after the sword-and-shield check (then
// Step03). The opening cutscene starts that quest at Step01; with Open forest it starts it at Step03 instead, the
// state right after Mido steps aside. The Deku Tree scene (Dm_Kokiri_0075) still completes it.
const String OPENING_FLOW @local = "Event/EventFlow/OpeningEvent.bfevfl.zs";

<* The opening starts Meet_DekuTree at Step03 (see above). False (with a warning) when not as expected.
   Zig: patchOpenForestMido. *>
fn bool? patch_open_forest_mido(PatchSet* patches, Progress* progress)
{
	Latest data = patches.read(OPENING_FLOW)!;
	evfl_view::View view = read_view(patches.allocator, data.data, OPENING_FLOW, progress)!;
	defer view.free();
	sz hit = evfl_view::NO_OFFSET;
	usz count = 0;
	foreach (flowchart : view.flowcharts)
	{
		foreach (&event : flowchart.events)
		{
			if (event.action != "EventExecuteProgressChallengeStep") continue;
			evfl_view::Params* params = event.params;
			if (params == null) continue;
			if (params.is_string("ChallengeName", "Meet_DekuTree") && params.is_string("StepName", "Step01"))
			{
				hit = params.string_offset("StepName") ?? evfl_view::NO_OFFSET;
				count++;
			}
		}
	}
	if (count != 1)
	{
		progress.log("warning: opening quest step not recognised (%d matches); Mido may still block the Deku Tree", count);
		return false;
	}
	view.set_string_param(hit, "Step03");
	emit_view(patches, OPENING_FLOW, data, &view, progress)!;
	return true;
}

// --- Shuffle Ocarinas: no goodbye on the forest bridge ---------------------------------------------
// Saria's goodbye (which gives the Fairy Ocarina) is requested by the bridge area trigger only while Dm_Kokiri_0150
// hasn't been played. That check now reads Dm_Kokiri_0045 instead, the greeting outside Link's house that always
// plays first, so the trigger never fires. (Marking 0150 as seen also made Saria's schedule treat her as gone.)
// The trigger area is also moved out of reach (move_ocarina_bridge_trigger): the check alone wasn't enough in-game.
const String OCARINA_BRIDGE_AINB @local = "Logic/KokiriForest_Child_Level_All_02_ddcd.logic.module.ainb";

// The bridge trigger itself (Area_aaaa of that module, on the bridge out of the forest): moved deep under the forest
// too, so nothing can touch it. Why both: a player's seed (DRRM5M4L2E, 0.8.0) still had the goodbye play every time
// they crossed the bridge, an invisible Saria handing over a Fairy Ocarina and sending Link back to Hyrule Field, so
// Kokiri Forest couldn't be entered that way. The played check alone left the trigger in place.
const String OCARINA_BRIDGE_STAGE @local = "Banc/KokiriForest/KokiriForest_Child_Static.bcett.byml.zs";
const ulong OCARINA_BRIDGE_AREA_HASH @local = 0x24BAF051D146E617;
<* how far down the trigger is moved: well below the forest floor (about 114 m up), out of reach of anything *>
const double OCARINA_BRIDGE_AREA_DROP @local = 300.0;

<* Saria's goodbye on the forest bridge never plays (see above). True when either edit was made.
   Zig: patchOcarinaBridge. *>
fn bool? patch_ocarina_bridge(World* game_world, PatchSet* patches, Progress* progress)
{
	bool trigger_moved = move_ocarina_bridge_trigger(game_world, patches, progress)!;
	bool check_repointed = repoint_ocarina_bridge_check(game_world, patches, progress)!;
	return trigger_moved || check_repointed;
}

fn bool? move_ocarina_bridge_trigger(World* game_world, PatchSet* patches, Progress* progress) @local
{
	if (!game_world.files.exists(OCARINA_BRIDGE_STAGE)) return false;
	Allocator a = patches.allocator;
	Latest original = patches.read(OCARINA_BRIDGE_STAGE)!;
	byml::Dict*? loaded = byml::load_dict(a, original.data);
	if (catch loaded) return bytes::INVALID_DATA~;
	byml::Dict* root = loaded;
	byml::Array*? actors = root.get_array("Actors");
	if (catch actors) return bytes::INVALID_DATA~;
	usz moved = 0;
	foreach (value : actors.items)
	{
		byml::Dict*? actor = value.as_dict();
		if (catch actor) continue;
		int128? raw_hash = actor.get_int("Hash");
		if (catch raw_hash) continue;
		// Zig: @truncate(@as(u128, @bitCast(hash)))
		ulong hash = (ulong)raw_hash;
		if (hash != OCARINA_BRIDGE_AREA_HASH) continue;
		if ((actor.get_string("Gyaml") ?? "") != "Area") continue;
		byml::Array*? translate = actor.get_array("Translate");
		if (catch translate) continue;
		if (translate.items.len() != 3) continue;
		double? height = translate.items[1].as_float();
		if (catch height) continue;
		translate.items[1] = byml::float_value((float)(height - OCARINA_BRIDGE_AREA_DROP));
		moved++;
	}
	if (moved != 1)
	{
		progress.log("note: forest bridge trigger area not found (%d matches); left where it is", moved);
		return false;
	}
	patches.emit_zs(OCARINA_BRIDGE_STAGE, original, byml::dump_default(a, byml::dict_value(root))!)!;
	return true;
}

fn bool? repoint_ocarina_bridge_check(World* game_world, PatchSet* patches, Progress* progress) @local
{
	if (!game_world.files.exists(OCARINA_BRIDGE_AINB)) return false;
	Latest original = patches.read(OCARINA_BRIDGE_AINB)!;
	ainb::Repointed repointed = ainb::repoint_string_constant(patches.allocator, original.data, "EventName", "Dm_Kokiri_0150", "Dm_Kokiri_0045")!;
	if (repointed.count != 1)
	{
		progress.log("note: forest bridge trigger not recognised (%d matches); marking Saria's goodbye as seen instead", repointed.count);
		return false;
	}
	patches.emit(OCARINA_BRIDGE_AINB, original.data, repointed.data, zstd::NO_DICTIONARY, false)!;
	return true;
}

// --- Weird Egg: only hatch when you have it -----------------------------------------------------
// Goto_HyruleCastle "Step03_01_Npc_Navi_StepStart" (query 129) always runs :EggHatch, which removes the egg and gives
// the Wake-Up Cucco. The flow's unreachable pouch query (event 41, "IsExistInPouch Item_AlarmCucco") is re-used as
// "has the Weird Egg?": yes -> the normal hatch (35), no -> skip the hatch but still advance the quest step (38).
const String EGG_FLOW @local = "Event/EventFlow/Goto_HyruleCastle.bfevfl.zs";

<* True when the egg hatch events are as expected (see above). Zig: patchEggHatchGuard's `ok` block. *>
fn bool egg_hatch_is_as_expected(evfl_view::View* view) @local
{
	if (view.flowcharts.len == 0) return false;
	evfl_view::Event[] events = view.flowcharts[0].events;
	if (events.len <= 129) return false;
	evfl_view::Event* query = &events[41];
	evfl_view::Event* selected = &events[129];
	evfl_view::Event* hatch = &events[35];
	evfl_view::Event* step = &events[38];
	evfl_view::Params* query_params = query.params;
	if (query_params == null) return false;
	if (query.query != "EventQueryIsExistInPouch" || !query_params.is_string("Actor", "Item_AlarmCucco")) return false;
	if (query.entry_points.len() != 0) return false;
	if (selected.query != "EventQueryPlayerCheckSelectedItem") return false;
	if (hatch.entry != "EggHatch") return false;
	if (step.action != "EventExecuteProgressChallengeStep") return false;
	if (query.cases.len != 2) return false;
	uint low = min(query.cases[0].value, query.cases[1].value);
	uint high = max(query.cases[0].value, query.cases[1].value);
	if (low != 0 || high != 1) return false;
	// only unreachable events (leftover Malon dialogue) may point at it
	foreach (&event : events)
	{
		bool points = event.has_next && event.next == 41;
		foreach (event_case : event.cases)
		{
			if (event_case.target == 41) points = true;
		}
		if (points && event.entry_points.len() > 0) return false;
	}
	return true;
}

<* The Wake-Up Cucco hatches only when Link has the Weird Egg (see above). Zig: patchEggHatchGuard. *>
fn void? patch_egg_hatch_guard(PatchSet* patches, Progress* progress)
{
	Latest data = patches.read(EGG_FLOW)!;
	evfl_view::View view = read_view(patches.allocator, data.data, EGG_FLOW, progress)!;
	defer view.free();
	if (!egg_hatch_is_as_expected(&view))
	{
		progress.log("warning: egg hatch event not recognised; the Cucco may hatch without the Weird Egg");
		return;
	}
	evfl_view::Event[] events = view.flowcharts[0].events;
	// checked above: event 41 has an Actor string parameter
	view.set_string_param(events[41].params.string_offset("Actor")!!, "Item_WeirdEgg");
	view.set_case_targets(&events[41], { 0, 1 }, { 38, 35 })!;
	List{uint} values;
	values.init(patches.allocator);
	List{uint} targets;
	targets.init(patches.allocator);
	foreach (event_case : events[129].cases)
	{
		values.push(event_case.value);
		targets.push(41);
	}
	view.set_case_targets(&events[129], values.array_view(), targets.array_view())!;
	emit_view(patches, EGG_FLOW, data, &view, progress)!;
}

// --- Dungeon items in small chests -------------------------------------------------------------------------
// Only the big chest's opening credits a dungeon's map, compass or boss key. Dm_SY_Treasurebox's entry
// Success_AddContent asks EventQueryTreasureBoxIsDungeonCommonItemInside (by the item's actor name) what the chest
// holds: 0 map, 1 compass, 2 boss key, 3 small key, 4 anything else. For 0-2 it shows the item's get text, runs
// EventGetDungeonMap / Compass / BossKey and opens the pick-up window. Dm_SY_TreasureboxSmall's own item step only adds
// to the pouch: a boss key from a small chest left the boss door shut, a map or compass left the pause map blank.
//
// The same question and steps are added inside the small chest's flow, in front of its own "can it go in the pouch"
// check (EventQueryCanAddToPorch): maps, compasses and boss keys take the new steps; small keys and every other item
// go on exactly as before. Nothing calls into another flow file.
//
// NOTE: in the Python version (0.6.2, local) this step raised an AttributeError: the module defines _flow_targets
// twice with swapped arguments, so its _reach() failed. This port walks the flow as the code meant to.
const String SMALL_TBOX_FLOW @local = "Event/EventFlow/Dm_SY_TreasureboxSmall.bfevfl.zs";
const String BIG_TBOX_FLOW @local = "Event/EventFlow/Dm_SY_Treasurebox.bfevfl.zs";
const String[2] SMALL_TBOX_ENTRIES @local = { "ItemDisplay", "ItemDisplayNoSpace" };
const String BIG_TBOX_ENTRY @local = "Success_AddContent";
const String DUNGEON_ITEM_QUERY @local = "EventQueryTreasureBoxIsDungeonCommonItemInside";
const String[3] DUNGEON_ITEM_ACTIONS @local = { "EventGetDungeonMap", "EventGetDungeonCompass", "EventGetDungeonBossKey" };

struct ChainStep @local
{
	String actor;
	String action;
	evfl::Container* params;
}

struct BigChestSteps @local
{
	evfl::Container* query_params;
	evfl::SubFlowEvent text;
	ChainStep[][3] chains;
}

<* The target of the last case with `value` (Zig: caseTarget, null when none: NOT_FOUND). *>
fn ushort? case_target(evfl::Case[] cases, uint value) @local
{
	bool found = false;
	ushort target;
	foreach (event_case : cases)
	{
		if (event_case.value != value) continue;
		target = event_case.event;
		found = true;
	}
	if (!found) return evfl::NOT_FOUND~;
	return target;
}

<* The question, the get-text call and the steps per case from the big chest's Success_AddContent.
   Zig: bigChestSteps. *>
fn BigChestSteps? big_chest_steps(Allocator allocator, evfl::Flowchart* big, Progress* progress) @local
{
	evfl::EntryPoint*? entry = big.entry_point(BIG_TBOX_ENTRY);
	if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest has no %s", BIG_TBOX_ENTRY)~;
	evfl::Event*? first_query = big.event(entry.main_event);
	if (catch first_query) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's item step is missing")~;
	if ((big.query_name(first_query) ?? "") != DUNGEON_ITEM_QUERY)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's item step does not start with %s", DUNGEON_ITEM_QUERY)~;
	}
	ushort? text_index = case_target(first_query.switch_event.cases.array_view(), 0);
	if (catch text_index) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's dungeon item steps are not as expected")~;
	evfl::Event*? text = big.event(text_index);
	if (catch text) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's dungeon item steps are not as expected")~;
	if (text.kind != SUB_FLOW) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's dungeon item steps are not as expected")~;
	evfl::Event*? second_query = big.event(text.sub_flow.next);
	if (catch second_query) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's dungeon item steps are not as expected")~;
	if ((big.query_name(second_query) ?? "") != DUNGEON_ITEM_QUERY) return progress.fail(patchset::NOT_AS_EXPECTED, "the big chest's dungeon item steps are not as expected")~;

	BigChestSteps out = { .query_params = evfl::clone_params(allocator, first_query.switch_event.params), .text = text.sub_flow };
	foreach (case_value, action : DUNGEON_ITEM_ACTIONS)
	{
		List{ChainStep} steps;
		steps.init(allocator);
		ushort? start = case_target(second_query.switch_event.cases.array_view(), (uint)case_value);
		if (catch start) return progress.fail(patchset::NOT_AS_EXPECTED, "the %s steps are not as expected", action)~;
		ushort index = start;
		while (index < big.events.len())
		{
			evfl::Event* event = big.events.get_ref(index);
			if (event.kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, "unexpected step %s after the %s", event.name, action)~;
			evfl::Actor* actor = big.actors.get_ref(event.action.actor);
			steps.push({
				.actor = actor.name,
				.action = actor.actions[event.action.action],
				.params = evfl::clone_params(allocator, event.action.params),
			});
			index = event.action.next;
		}
		if (steps.len() == 0 || steps[0].action != action || steps[steps.len() - 1].action != "EventTriggerRequestOpenPickUpWindow")
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the %s steps are not as expected", action)~;
		}
		out.chains[case_value] = steps.array_view();
	}
	return out;
}

struct SmallChestResult @local
{
	char[] data;
	usz checks;
}

fn int compare_event_indices(ushort first, ushort second) @local => first < second ? -1 : (first > second ? 1 : 0);

<* Replaces a switch event's cases with (value, target) `pairs`. Zig: setCases. *>
fn void set_cases(Allocator allocator, evfl::Event* event, ushort[2][] pairs) @local
{
	CaseList* cases = &event.switch_event.cases;
	if (!cases.is_initialized()) cases.init(allocator);
	cases.clear();
	foreach (pair : pairs) cases.push({ .value = pair[0], .event = pair[1] });
}

<* Dm_SY_TreasureboxSmall with the dungeon item steps added in front of its pouch check.
   Zig: smallChestDungeonItems. *>
fn SmallChestResult? small_chest_dungeon_items(Allocator allocator, char[] data, char[] big_data, Progress* progress) @local
{
	evfl::Document document = flows::read_flow(allocator, data, "Dm_SY_TreasureboxSmall", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no small chest flowchart")~;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoDungeonItem")) return progress.fail(patchset::NOT_AS_EXPECTED, "small chest flow already changed")~;
	}
	evfl::Document big_document = flows::read_flow(allocator, big_data, "Dm_SY_Treasurebox", progress)!;
	evfl::Flowchart* big = big_document.flowchart;
	if (big == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no big chest flowchart")~;
	BigChestSteps steps = big_chest_steps(allocator, big, progress)!;

	ushort? starter = flowchart.find_actor("TreasureBox_EventStarter");
	if (catch starter) return progress.fail(patchset::NOT_AS_EXPECTED, "actor TreasureBox_EventStarter not in the small chest flow")~;
	// the actor was just found (Zig .?)
	ushort query = flowchart.query_index(allocator, "TreasureBox_EventStarter", DUNGEON_ITEM_QUERY)!![1];

	// the pouch checks the item steps reach
	EventIndexList checks;
	checks.init(allocator);
	foreach (name : SMALL_TBOX_ENTRIES)
	{
		evfl::EntryPoint*? entry = flowchart.entry_point(name);
		if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "the small chest has no %s entry", name)~;
		bool[] reached = flowchart.reach(allocator, entry.main_event);
		foreach (index, is_reached : reached)
		{
			if (!is_reached) continue;
			evfl::Event* event = flowchart.events.get_ref(index);
			if (event.kind == SWITCH && (flowchart.query_name(event) ?? "") == "EventQueryCanAddToPorch")
			{
				if (!checks.contains((ushort)index)) checks.push((ushort)index);
			}
		}
	}
	if (checks.len() == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "the small chest's pouch check was not found")~;
	sort::quicksort(checks.array_view(), &compare_event_indices);

	EventIndexList added;
	added.init(allocator);
	EventIndexList calls;
	calls.init(allocator);
	foreach (n, check : checks)
	{
		CaseList no_cases;
		ushort first_query = flowchart.add_event(allocator, {
			.name = string::format(allocator, "RandoDungeonItem%d_Is", n),
			.kind = SWITCH,
			.switch_event = { .actor = starter, .query = query, .cases = no_cases, .params = evfl::clone_params(allocator, steps.query_params) },
		});
		added.push(first_query);
		ushort say = flowchart.add_event(allocator, evfl::make_sub_flow(string::format(allocator, "RandoDungeonItem%d_Text", n),
			steps.text.flowchart, steps.text.entry_point, NONE, evfl::clone_params(allocator, steps.text.params)));
		added.push(say);
		calls.push(say);
		ushort second_query = flowchart.add_event(allocator, {
			.name = string::format(allocator, "RandoDungeonItem%d_Which", n),
			.kind = SWITCH,
			.switch_event = { .actor = starter, .query = query, .cases = no_cases, .params = evfl::clone_params(allocator, steps.query_params) },
		});
		added.push(second_query);

		ushort[3] firsts;
		foreach (case_value, chain : steps.chains)
		{
			bool has_previous = false;
			ushort previous;
			foreach (k, step : chain)
			{
				ushort[2]? actor_action = flowchart.action_index(allocator, step.actor, step.action);
				if (catch actor_action) return progress.fail(patchset::NOT_AS_EXPECTED, "actor %s not in the small chest flow", step.actor)~;
				String name = string::format(allocator, "RandoDungeonItem%d_%d_%d", n, case_value, k);
				ushort index = flowchart.add_event(allocator, evfl::make_action(name, actor_action, NONE, evfl::clone_params(allocator, step.params)));
				added.push(index);
				if (has_previous)
				{
					flowchart.events.get_ref(previous).action.next = index;
				}
				else
				{
					firsts[case_value] = index;
				}
				previous = index;
				has_previous = true;
			}
		}
		set_cases(allocator, flowchart.events.get_ref(first_query), { { 0, say }, { 1, say }, { 2, say }, { 3, check }, { 4, check } });
		flowchart.events.get_ref(say).sub_flow.next = second_query;
		set_cases(allocator, flowchart.events.get_ref(second_query), { { 0, firsts[0] }, { 1, firsts[1] }, { 2, firsts[2] }, { 3, check }, { 4, check } });

		// everything that led to the pouch check now asks the question first
		foreach (index, &event : flowchart.events)
		{
			if (added.contains((ushort)index)) continue;
			switch (event.kind)
			{
				case SWITCH:
					foreach (&event_case : event.switch_event.cases)
					{
						if (event_case.event == check) event_case.event = first_query;
					}
				case SUB_FLOW_SWITCH:
					foreach (&event_case : event.sub_flow_switch.cases)
					{
						if (event_case.event == check) event_case.event = first_query;
					}
				case FORK:
					foreach (&fork_target : event.fork.forks)
					{
						if (*fork_target == check) *fork_target = first_query;
					}
					if (event.fork.join == check) return progress.fail(patchset::NOT_AS_EXPECTED, "a join leads to the pouch check")~;
				case ACTION:
					if (event.action.next == check) event.action.next = first_query;
				case JOIN:
					if (event.join.next == check) event.join.next = first_query;
				case SUB_FLOW:
					if (event.sub_flow.next == check) event.sub_flow.next = first_query;
				case RETURN:
					break;
			}
		}
		foreach (&entry : flowchart.entry_points)
		{
			if (entry.main_event == check) entry.main_event = first_query;
		}
	}
	flows::list_reached_calls(allocator, flowchart, calls.array_view());
	char[] out = flows::write_back(allocator, &document, "Dm_SY_TreasureboxSmall", progress)!;
	return { .data = out, .checks = (usz)checks.len() };
}

<* Maps, compasses and boss keys from small chests count for their dungeon (see above). Returns the number of item
   steps changed; 0 (with a warning) when the flows aren't as expected. Zig: patchSmallChestDungeonItems. *>
fn usz? patch_small_chest_dungeon_items(PatchSet* patches, Progress* progress)
{
	Latest original = patches.read(SMALL_TBOX_FLOW)!;
	Latest big = patches.read(BIG_TBOX_FLOW)!;
	SmallChestResult? result = small_chest_dungeon_items(patches.allocator, original.data, big.data, progress);
	if (catch failure = result)
	{
		if (failure == patchset::NOT_AS_EXPECTED || failure == bytes::INVALID_DATA)
		{
			progress.log("warning: dungeon items in small chests stay uncredited (%s)", progress.failure_message());
			return 0;
		}
		return failure~;
	}
	patches.emit_zs(SMALL_TBOX_FLOW, original, result.data)!;
	progress.log("Small chests: maps, compasses and boss keys now count for their dungeon (%d item steps)", result.checks);
	return result.checks;
}

// --- Skip Child Zelda: the Kokiri stay where they are before the Hyrule Castle trip ---------------------------
// Every child Kokiri's AI schedule ends with a condition on Goto_HyruleCastle_IsCompleted_Exp: their spots after
// you've met Zelda. Skip Child Zelda completes that quest on a new save, so Mido walked off his post while his
// invisible wall stayed: the Deku Tree couldn't be reached (0.4.0 report). Dropping that condition keeps the Kokiri on
// their Deku Tree quest schedules.
const String KOKIRI_SCHEDULES @local = "Component/AIScheduleParam";
const String CASTLE_DONE_EXP @local = "Goto_HyruleCastle_IsCompleted_Exp";

<* The child Kokiri keep their before-the-castle schedules (see above). Returns the schedules changed.
   Zig: patchKokiriSchedules. *>
fn usz? patch_kokiri_schedules(World* game_world, PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	String[]? names = game_world.files.list_dir(a, KOKIRI_SCHEDULES);
	if (catch names) return world::GAME_FILES~;
	usz changed = 0;
	bool mido = false;
	foreach (file_name : names)
	{
		if (file_name.starts_with("Npc_Kokiri_Mido_Child")) mido = true;
		if (!file_name.starts_with("Npc_Kokiri_") || !file_name.contains("_Child.")) continue;
		String rel = string::format(a, "%s/%s", KOKIRI_SCHEDULES, file_name);
		Latest original = patches.read(rel)!;
		byml::Dict* root = byml::load_dict(a, original.data)!;
		byml::Array*? conditions = root.get_array("ConditionalSchedule");
		if (catch conditions) continue;
		byml::Array* keep = byml::array_create(a);
		foreach (condition : conditions.items)
		{
			String flag = "";
			if (try dict = condition.as_dict()) flag = dict.get_string("ConditionFlag") ?? "";
			if (flag != CASTLE_DONE_EXP) keep.append(condition);
		}
		if (keep.len() != conditions.len())
		{
			root.put("ConditionalSchedule", byml::array_value(keep));
			patches.emit(rel, original.data, byml::dump_default(a, byml::dict_value(root))!, zstd::NO_DICTIONARY, false)!;
			changed++;
		}
	}
	if (!mido) progress.log("warning: Mido's schedule not found; he may leave his post with Skip Child Zelda");
	progress.log("Skip Child Zelda: %d Kokiri schedules keep their before-the-castle spots", changed);
	return changed;
}

// --- Big Poe buyer needs only 1 Big Poe ---------------------------------------------------------------------
// The adult Market ghost shop gives 100 points per Big Poe. His reward (the check, Event329's Bottle) comes with the
// sale that brings the points to 500: before each sale the flow compares GhostShop_CouponNum with 400, and "equal"
// leads to the reward sale (seven such checks, one per way into a sale and its messages). Comparing them with 0
// makes the first sale the reward sale. Why not the 900 check (0.7.5 and before): that is the later 1000-point
// step, which gives no item, so one sale gave nothing and he still asked for 500 points (EPONAPOE1).
const String GHOST_SHOP_FLOW @local = "Event/EventFlow/Npc_Hylia_048_BottleShop.bfevfl.zs";
const long GHOST_SHOP_REWARD_POINTS_BEFORE_SALE @local = 400;
const usz GHOST_SHOP_REWARD_CHECKS_EXPECTED @local = 7;

<* The Big Poe buyer gives his reward for the first Big Poe (see above). False (with a warning) when not as expected.
   Zig: patchBigPoeOne. *>
fn bool? patch_big_poe_one(PatchSet* patches, Progress* progress)
{
	Latest data = patches.read(GHOST_SHOP_FLOW)!;
	evfl_view::View view = read_view(patches.allocator, data.data, GHOST_SHOP_FLOW, progress)!;
	defer view.free();
	OffsetList hits;
	hits.init(patches.allocator);
	foreach (flowchart : view.flowcharts)
	{
		foreach (&event : flowchart.events)
		{
			if (event.query != "EventQueryIsGameDataInt") continue;
			evfl_view::Params* params = event.params;
			if (params == null) continue;
			if (!params.is_string("GameDataName", "GhostShop_CouponNum") || (params.get_int("Value") ?? -1) != GHOST_SHOP_REWARD_POINTS_BEFORE_SALE) continue;
			sz? offset = params.int_offset("Value");
			if (catch offset) continue;
			hits.push(offset);
		}
	}
	if ((usz)hits.len() != GHOST_SHOP_REWARD_CHECKS_EXPECTED)
	{
		progress.log("warning: Big Poe buyer's 400-point checks not as expected (%d of %d); he still wants five", hits.len(), GHOST_SHOP_REWARD_CHECKS_EXPECTED);
		return false;
	}
	foreach (offset : hits) view.set_int_param(offset, 0);
	emit_view(patches, GHOST_SHOP_FLOW, data, &view, progress)!;
	progress.log("Big Poe buyer: one Big Poe is enough for his reward");
	return true;
}

// --- Gold Skulltulas day and night, any age ----------------------------------------------------------
// A night-only Gold Skulltula is an ordinary Enemy_Skulltula_Gold placement with Enemy_Skulltula_Gold_Nocturnal =
// true; without it the Skulltula is always there. Every night-only Skulltula is also in an AiGroup running
// Gimmick_Nighttime_Skulltula_Gold_Appear (it reads the time of day); those groups are dropped too. An adult-only one
// is placed only in the area's Adult stage file(s); a copy with the same instance hash (its save flag) in the area's
// Child_Static file is the same Skulltula for child Link. Copied only when the placement has no Links and the area
// has a child stage file.
const String GS_NOCTURNAL @local = "Enemy_Skulltula_Gold_Nocturnal";
const String GS_NIGHT_MODULE @local = "Gimmick_Nighttime_Skulltula_Gold_Appear";

struct SkulltulaCopy @local
{
	String rel;
	byml::Value actor;
}

fn int compare_paths(String first, String second) @local => first.compare_to(second);

<* Gold Skulltulas are there day and night, adult-only ones for child Link too (see above). Run after the item edits:
   the copies carry the shuffled drops. Zig: patchGsAnyTime. *>
fn void? patch_gs_any_time(World* game_world, PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	List{SkulltulaCopy} copies;
	copies.init(a);
	DString skipped;
	skipped.init(a);
	// Zig: a StringHashMap used as a set, then sorted
	StringList rels;
	rels.init(a);
	foreach (&location : game_world.locations)
	{
		if (location.kind != GS) continue;
		foreach (stage_ref : location.stage_refs)
		{
			if (!flows::contains(rels.array_view(), stage_ref.rel)) rels.push(stage_ref.rel);
		}
		if (location.has_dungeon() || !location.ages.only(false, true)) continue;
		world::StageRef first = location.stage_refs[0];
		String region = location.region;
		String child = string::format(a, "Banc/%s/%s_Child_Static.bcett.byml.zs", region, region);
		byml::Dict* root = byml::load_dict(a, patches.read(first.rel)!.data)!;
		byml::Dict* actor = null;
		if (try actors = root.get_array("Actors"))
		{
			foreach (value : actors.items)
			{
				byml::Dict*? dict = value.as_dict();
				if (catch dict) continue;
				// Zig: @truncate(@as(u128, @bitCast(hash orelse 0)))
				if ((ulong)(dict.get_int("Hash") ?? 0) == first.hash)
				{
					actor = dict;
					break;
				}
			}
		}
		bool links = false;
		if (actor != null)
		{
			if (try links_value = actor.get("Links")) links = links_value.is_truthy();
		}
		if (actor == null || links || !game_world.files.exists(child))
		{
			if (skipped.len() > 0) skipped.append(", ");
			skipped.append(location.name);
			continue;
		}
		// after the item edits: the copy carries the shuffled drop
		copies.push({ .rel = child, .actor = byml::dict_value(actor).clone(a) });
		if (!flows::contains(rels.array_view(), child)) rels.push(child);
	}

	// Zig's std.mem.sort (stable) on distinct keys
	sort::quicksort(rels.array_view(), &compare_paths);

	usz night = 0;
	usz added = 0;
	usz groups_dropped = 0;
	foreach (rel : rels)
	{
		Latest original = patches.read(rel)!;
		byml::Document document = byml::load(a, original.data)!;
		if (!document.has_root) return bytes::INVALID_DATA~;
		byml::Dict*? root_dict = document.root.as_dict();
		if (catch root_dict) return bytes::INVALID_DATA~;
		byml::Dict* root = root_dict;
		byml::Array* actors = root.ensure_array("Actors");
		bool changed = false;
		foreach (copy : copies)
		{
			if (copy.rel != rel) continue;
			changed = true;
			int128 hash = copy.actor.dict.get_int("Hash") ?? 0;
			bool have = false;
			foreach (value : actors.items)
			{
				if (try dict = value.as_dict())
				{
					if ((dict.get_int("Hash") ?? -1) == hash) have = true;
				}
			}
			if (!have)
			{
				actors.append(copy.actor);
				added++;
			}
		}
		if (try groups = root.get_array("AiGroups"))
		{
			byml::Array* keep = byml::array_create(a);
			foreach (group : groups.items)
			{
				String logic_name = "";
				if (try dict = group.as_dict()) logic_name = dict.get_string("Logic") ?? "";
				if (!logic_name.contains(GS_NIGHT_MODULE)) keep.append(group);
			}
			if (keep.len() != groups.len())
			{
				groups_dropped += (usz)(groups.len() - keep.len());
				root.put("AiGroups", byml::array_value(keep));
				changed = true;
			}
		}
		foreach (value : actors.items)
		{
			byml::Dict*? dict = value.as_dict();
			if (catch dict) continue;
			if ((dict.get_string("Gyaml") ?? "") != "Enemy_Skulltula_Gold") continue;
			byml::Dict*? dynamic = dict.get_dict("Dynamic");
			if (catch dynamic) continue;
			byml::Value? nocturnal = dynamic.get(GS_NOCTURNAL);
			if (catch nocturnal) continue;
			if (!nocturnal.is_truthy()) continue;
			dynamic.remove(GS_NOCTURNAL);
			night++;
			changed = true;
		}
		if (changed)
		{
			byml::Value root_value = byml::dict_value(root);
			patches.emit_zs(rel, original, byml::dump(a, &root_value, document.version, false)!)!;
		}
	}
	if (skipped.len() > 0)
	{
		progress.log("Gold Skulltulas any time: %d night-only placements now always there, %d adult-only Skulltulas copied for child Link, %d night-time logic groups removed; not copied: %s", night, added, groups_dropped, skipped.str_view());
	}
	else
	{
		progress.log("Gold Skulltulas any time: %d night-only placements now always there, %d adult-only Skulltulas copied for child Link, %d night-time logic groups removed", night, added, groups_dropped);
	}
}

// --- Dampé's gravedigging tour: the prize always at one dig spot ----------------------------------------------
// Npc_Hylia_Dampe_001 (dump): each tour dig ends in a lottery (Event219, EventQueryMiniGameDiggingHoleLottery). Its
// "something hard is buried here" results (cases 6 and 7) lead, while the prize isn't dug up yet
// (GraveYard_DiggingHoleTour_Drop_HeartPiece false), to Dampé asking for extra rupees and digging the prize ("Graveyard
// Dampe Gravedigging Tour") out at the nearest of three "big hit" spots; once it is dug up they give rupees. The roll
// is rare (95% rupees at a hit spot), so a player could dig every spot and never see the check (test report,
// DIGREWARD1). Now the spot in front of the Hylian Shield grave (Soil_BigHit_B: the soil 5.3 m in front of the
// tombstone above the Hylian Shield chest, the 2nd of the lower five in the right column on the pause map) always
// leads to the prize while it isn't dug up, and the other spots' "something hard" results give rupees, so the check
// is always at that one spot. The spot is read from the dig's own preparation switch (Event433,
// EventQueryMiniGameDiggingHoleFindNearPoint), whose case for Soil_BigHit_B is the dug spot's number.
const String DAMPE_FLOW = "Event/EventFlow/Npc_Hylia_Dampe_001.bfevfl.zs";
const String DAMPE_TOUR_LOCATION = event_locations::DAMPE_TOUR_LOCATION;
// The prize the dig brings up out of the hole (EventMiniGameDiggingHoleAdventActor, asked for as Obj_Heart_Piece) can
// only be an actor Dampé holds (his ActorHolderParam: the rupees, a rock and this one), and it plays its own rise out
// of the hole (ASInfo AutoPlayASName Act_Dig). Two tries with the placed item's own actors there showed nothing until
// the item was handed over (test reports, DIGREWARD1), so this actor stays and takes the placed item's model
// (pickups' PickupCloner.dress_in_model_of; confirmed in-game with the Megaton Hammer and the Hookshot, DIGTEST2/3).
// Only Dampé's dig uses it (dump: no other pack or flow names it).
const String DAMPE_DIG_PRIZE_ACTOR = "Obj_Heart_Piece_Digging_Hole";
const String DAMPE_FLOW_UPDATE = "Event/EventFlow/Npc_Hylia_Dampe_001.110.bfevfl.zs";
const String DAMPE_ACTOR = "Npc_Hylia_Dampe_001";
const String DAMPE_PRIZE_SPOT_SOIL @local = "Soil_BigHit_B";
const String DAMPE_DIG_LOTTERY_EVENT @local = "Event219";
const String DAMPE_DIG_SPOT_SWITCH_EVENT @local = "Event433";
const uint[2] DAMPE_LOTTERY_PRIZE_RESULTS @local = { 6, 7 };
const String DAMPE_FIND_DUG_SPOT_QUERY @local = "EventQueryMiniGameDiggingHoleFindNearPoint";

// Shuffle Dampe's Dig Spots: each other spot (world's Dampé dig spots) is a check of its own. The first dig at a spot
// (its new saved flag, gamedata::apply, not set yet) plays the dig with no rupee (the lottery's "nothing" result: dig,
// soil dug, wait), sets the flag and hands the spot's item over with a copy of the tour's own hand-over call (Event628,
// Dm_SY_GetInEvent GetInEvent_NotTurn_NotNpc_Dampe), then ends the dig as a rupee dig does (the rupee display closed,
// the tour marked played). Later digs there go to the lottery as before. Why checks and not random rewards: the tour's
// rewards come out of a lottery per dig with no memory of the spot, and its prize actor can only be one Dampe holds
// (the rupees, the rock, the Piece of Heart: DAMPE_DIG_PRIZE_ACTOR), so a spot's own item can only be handed over.

<* A dig spot's item: the soil it is buried under, its dug flag and the actor its hand-over names. Zig: DigSpotGift. *>
struct DigSpotGift
{
	String soil;
	String dug_flag;
	String actor;
}

const String DAMPE_HAND_OVER_EVENT @local = "Event628";
const String DAMPE_CLOSE_RUPEE_DISPLAY_EVENT @local = "Event68";
<* the lottery's "nothing found" result: its dig animation chain is what a dig spot's first dig plays *>
const uint DAMPE_LOTTERY_NOTHING_RESULT @local = 0;
const String[4] DAMPE_NOTHING_DIG_ACTIONS @local = {
	"EventMiniGameDiggingHoleDigOut",
	"EventMiniGameDiggingHoleWaitASTriggerDig",
	"EventMiniGameDiggingHoleChangeSoilState",
	"EventMiniGameDiggingHoleWaitASDig",
};

<*
 The events of a dig spot's first dig (DigSpotGift), returning the first one: a copy of the "nothing" dig animation,
 the dug flag set, then the hand-over of `gift.actor`, then `after` (the dig's end). Nothing comes up out of the hole
 (patches' dampeDigSpotGifts says why). Zig: addDigSpotGift.
*>
fn ushort? add_dig_spot_gift(Allocator allocator, evfl::Flowchart* flowchart, ushort lottery, ushort hand_over, ushort after,
	DigSpotGift gift, Progress* progress) @local
{
	ushort[2] set_bool = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	evfl::Event given = flowchart.events[hand_over].clone(allocator);
	given.name = string::format(allocator, "RandoDampe_Give_%s", gift.soil);
	given.sub_flow.next = after;
	evfl::Container* given_params = given.sub_flow.params;
	if (given_params == null) return progress.fail(patchset::NOT_AS_EXPECTED, "the tour's hand-over has no item")~;
	given_params.put(allocator, "ActorName", evfl::string_param(gift.actor));
	ushort give = flowchart.add_event(allocator, given);
	ushort mark = flowchart.add_event(allocator, evfl::make_action(
		string::format(allocator, "RandoDampe_Dug_%s", gift.soil),
		set_bool,
		give,
		evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(gift.dug_flag) },
			{ "Value", evfl::bool_param(true) },
			{ "Index", evfl::int_param(-1) },
		})));

	// the "nothing" result's dig, step by step (DigOut, wait for the dig, soil dug, wait for the animation's end)
	ushort[DAMPE_NOTHING_DIG_ACTIONS.len] chain;
	ushort? start = case_target(flowchart.events[lottery].switch_event.cases.array_view(), DAMPE_LOTTERY_NOTHING_RESULT);
	if (catch start) return progress.fail(patchset::NOT_AS_EXPECTED, "dig lottery has no result %d", DAMPE_LOTTERY_NOTHING_RESULT)~;
	ushort at = start;
	foreach (k, action : DAMPE_NOTHING_DIG_ACTIONS)
	{
		evfl::Event* event = flowchart.events.get_ref(at);
		if (!flowchart.is_action(event, DAMPE_ACTOR, action)) return progress.fail(patchset::NOT_AS_EXPECTED, "the dig's step %d is not %s", k, action)~;
		chain[k] = at;
		if (k + 1 < DAMPE_NOTHING_DIG_ACTIONS.len)
		{
			ushort? next_event = event.next();
			if (catch next_event) return progress.fail(patchset::NOT_AS_EXPECTED, "the dig ends after step %d", k)~;
			at = next_event;
		}
	}
	ushort following = mark;
	usz k = chain.len;
	while (k > 0)
	{
		k--;
		evfl::Event step = flowchart.events[chain[k]].clone(allocator);
		step.name = string::format(allocator, "RandoDampe_Dig%d_%s", k, gift.soil);
		step.action.next = following;
		following = flowchart.add_event(allocator, step);
	}
	return following;
}

<* The soil a case of the dig preparation's spot switch prepares (its sub-flow's SoilInstanceName), or a null String.
   Zig: soilOfDigCase. *>
fn String soil_of_dig_case(evfl::Flowchart* flowchart, evfl::Case dig_case) @local
{
	evfl::Event* event = flowchart.events.get_ref(dig_case.event);
	if (event.kind != SUB_FLOW || event.sub_flow.params == null) return {};
	return event.sub_flow.params.get_string("SoilInstanceName") ?? (String){};
}

<*
 Dampé's tour flow `data` with the prize always at the Hylian Shield grave's spot (see above), and with
 `dig_spot_gifts` (Shuffle Dampe's Dig Spots' items; empty when it is off) handed over at their spots' first digs.
 The bytes are allocated with `allocator`. Zig: dampePrizeAtShieldGrave.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? dampe_prize_at_shield_grave(Allocator allocator, char[] data, DigSpotGift[] dig_spot_gifts, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, DAMPE_ACTOR, progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	if (@ok(flowchart.event_by_name("RandoDampe_PrizeSpot"))) return progress.fail(patchset::NOT_AS_EXPECTED, "Dampé's tour already changed")~;

	ushort? lottery_found = flowchart.event_by_name(DAMPE_DIG_LOTTERY_EVENT);
	if (catch lottery_found) return progress.fail(patchset::NOT_AS_EXPECTED, "no dig lottery")~;
	ushort lottery = lottery_found;
	if (!flowchart.is_query(flowchart.events.get_ref(lottery), DAMPE_ACTOR, "EventQueryMiniGameDiggingHoleLottery")) return progress.fail(patchset::NOT_AS_EXPECTED, "dig lottery not as expected")~;

	// the prize result: a switch on the prize flag, prize when not yet dug up (case 1), rupees when it is (case 0)
	bool has_prize_check = false;
	ushort prize_check;
	ushort[2] rupees_for_prize_result = { NONE, NONE };
	foreach (k, result : DAMPE_LOTTERY_PRIZE_RESULTS)
	{
		ushort? target = case_target(flowchart.events[lottery].switch_event.cases.array_view(), result);
		if (catch target) return progress.fail(patchset::NOT_AS_EXPECTED, "dig lottery has no result %d", result)~;
		evfl::Event* check = flowchart.events.get_ref(target);
		if (!flowchart.is_query(check, "GameDataActor", "EventQueryIsGameDataBool")) return progress.fail(patchset::NOT_AS_EXPECTED, "prize result %d not as expected", result)~;
		evfl::Container* params = check.switch_event.params;
		if (params == null) return progress.fail(patchset::NOT_AS_EXPECTED, "prize result %d not as expected", result)~;
		if (!params.is_string("GameDataName", "GraveYard_DiggingHoleTour_Drop_HeartPiece")) return progress.fail(patchset::NOT_AS_EXPECTED, "prize result %d not as expected", result)~;
		ushort? rupees = case_target(check.switch_event.cases.array_view(), 0);
		if (catch rupees) return progress.fail(patchset::NOT_AS_EXPECTED, "prize result %d not as expected", result)~;
		rupees_for_prize_result[k] = rupees;
		if (!has_prize_check)
		{
			prize_check = target;
			has_prize_check = true;
		}
	}

	// the dug spot's number for the prize spot, and every spot number the dig knows
	ushort? spot_switch = flowchart.event_by_name(DAMPE_DIG_SPOT_SWITCH_EVENT);
	if (catch spot_switch) return progress.fail(patchset::NOT_AS_EXPECTED, "no dig spot switch")~;
	if (!flowchart.is_query(flowchart.events.get_ref(spot_switch), DAMPE_ACTOR, DAMPE_FIND_DUG_SPOT_QUERY)) return progress.fail(patchset::NOT_AS_EXPECTED, "dig spot switch not as expected")~;
	// the switch's own case list: adding events below moves the events, not this list (Zig kept a pointer to the event)
	evfl::Case[] spot_cases = flowchart.events[spot_switch].switch_event.cases.array_view();
	bool has_prize_spot = false;
	uint prize_spot_number;
	foreach (spot_case : spot_cases)
	{
		evfl::Event* event = flowchart.events.get_ref(spot_case.event);
		if (event.kind != SUB_FLOW || event.sub_flow.params == null) continue;
		if (event.sub_flow.params.is_string("SoilInstanceName", DAMPE_PRIZE_SPOT_SOIL))
		{
			prize_spot_number = spot_case.value;
			has_prize_spot = true;
		}
	}
	if (!has_prize_spot) return progress.fail(patchset::NOT_AS_EXPECTED, "no %s dig spot", DAMPE_PRIZE_SPOT_SOIL)~;

	// only one event leads to the lottery (a short wait after the dig's preparation)
	sz before;
	usz leading = 0;
	foreach (k, &event : flowchart.events)
	{
		if (!event.leads_to(lottery)) continue;
		before = k;
		leading++;
	}
	// Zig reads `before.?` here even with none (a panic); a fault instead
	if (leading != 1 || flowchart.events[before].kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, "dig lottery reached from %d events", leading)~;

	// Shuffle Dampe's Dig Spots: where a dig ends (the rupee display closed, the tour marked played) and the tour's
	// hand-over call, which each spot's first dig copies
	ushort dig_end = NONE;
	ushort hand_over = NONE;
	if (dig_spot_gifts.len > 0)
	{
		ushort? end_found = flowchart.event_by_name(DAMPE_CLOSE_RUPEE_DISPLAY_EVENT);
		if (catch end_found) return progress.fail(patchset::NOT_AS_EXPECTED, "no end of the dig")~;
		dig_end = end_found;
		if (!flowchart.is_action(flowchart.events.get_ref(dig_end), "UISystemActor", "EventCloseRupeeDisplay")) return progress.fail(patchset::NOT_AS_EXPECTED, "the dig's end is not as expected")~;
		ushort? hand_over_found = flowchart.event_by_name(DAMPE_HAND_OVER_EVENT);
		if (catch hand_over_found) return progress.fail(patchset::NOT_AS_EXPECTED, "no hand-over of the tour's prize")~;
		hand_over = hand_over_found;
		evfl::Event* hand_over_event = flowchart.events.get_ref(hand_over);
		if (hand_over_event.kind != SUB_FLOW || hand_over_event.sub_flow.flowchart != "Dm_SY_GetInEvent") return progress.fail(patchset::NOT_AS_EXPECTED, "the tour's hand-over is not as expected")~;
	}
	usz gifts_given = 0;

	// a new switch on the dug spot: the prize spot goes to the prize check, a dig spot check to its first dig while
	// it isn't dug yet, every other spot to the lottery
	ushort[2] query = flows::require_query(flowchart, allocator, DAMPE_ACTOR, DAMPE_FIND_DUG_SPOT_QUERY, progress)!;
	CaseList cases;
	cases.init(allocator);
	foreach (spot_case : spot_cases)
	{
		ushort target = spot_case.value == prize_spot_number ? prize_check : lottery;
		String soil = soil_of_dig_case(flowchart, spot_case);
		foreach (gift : dig_spot_gifts)
		{
			if (spot_case.value == prize_spot_number || gift.soil != soil) continue;
			ushort first_dig = add_dig_spot_gift(allocator, flowchart, lottery, hand_over, dig_end, gift, progress)!;
			ushort[2] is_bool = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBool", progress)!;
			// EventQueryIsGameDataBool: case 0 when the flag is set (dug before: the lottery), 1 when not
			CaseList flag_cases;
			flag_cases.init(allocator);
			flag_cases.push({ .value = 0, .event = lottery });
			flag_cases.push({ .value = 1, .event = first_dig });
			target = flowchart.add_event(allocator, {
				.name = string::format(allocator, "RandoDampe_IsDug_%s", gift.soil),
				.kind = SWITCH,
				.switch_event = {
					.actor = is_bool[0],
					.query = is_bool[1],
					.cases = flag_cases,
					.params = evfl::container_from(allocator, {
						{ "GameDataName", evfl::string_param(gift.dug_flag) },
						{ "Index", evfl::int_param(-1) },
					}),
				},
			});
			gifts_given++;
		}
		cases.push({ .value = spot_case.value, .event = target });
	}
	if (gifts_given != dig_spot_gifts.len) return progress.fail(patchset::NOT_AS_EXPECTED, "%d of %d dig spots found", gifts_given, dig_spot_gifts.len)~;
	ushort spot_check = flowchart.add_event(allocator, {
		.name = "RandoDampe_PrizeSpot",
		.kind = SWITCH,
		.switch_event = { .actor = query[0], .query = query[1], .cases = cases },
	});
	flowchart.events.get_ref(before).action.next = spot_check;

	// the lottery's "something hard" results give rupees, as they do once the prize is dug up
	foreach (&lottery_case : flowchart.events.get_ref(lottery).switch_event.cases)
	{
		foreach (k, result : DAMPE_LOTTERY_PRIZE_RESULTS)
		{
			if (lottery_case.value == result) lottery_case.event = rupees_for_prize_result[k];
		}
	}
	return flows::write_back(allocator, &document, DAMPE_ACTOR, progress);
}

// --- Lost Woods ocarina game: every reward in one round ------------------------------------------------------
// Npc_SkullKid_Child_02: each won round raises the song length kept in
// Minigame_SkullKidSession_CurrentGradeSoundNumForSession and pays one reward. Below 6 (the first round): set it to 6,
// a Blue Rupee, its rupee display closed. At 6: set it to 8, a Red Rupee. At 8: Minigame_SkullKidSession_IsGetHeartPiece
// decides between the Piece of Heart (the check, "LW Ocarina Memory Game") and a Blue Rupee. Now the first won round
// sets 8 and goes on from its Blue Rupee to a copy of the Red Rupee and then to that check, so one song gives all
// three; a round won later is the third one.
const String MEMORY_GAME_FLOW = "Event/EventFlow/Npc_SkullKid_Child_02.bfevfl.zs";
const String MEMORY_GRADE @local = "Minigame_SkullKidSession_CurrentGradeSoundNumForSession";
const String MEMORY_GOT @local = "Minigame_SkullKidSession_IsGetHeartPiece";

<* A reward hand-over of the game; of `actor` unless `actor` is a null String (any actor). Zig: isMemoryReward. *>
fn bool is_memory_reward(evfl::Event* event, String actor) @local
{
	if (event.kind != SUB_FLOW) return false;
	evfl::SubFlowEvent call = event.sub_flow;
	if (call.flowchart != "Dm_SY_GetInEvent" || call.entry_point != "GetInEvent_NotTurn_NotNpc") return false;
	if (actor.ptr == null) return true;
	if (call.params == null) return false;
	return call.params.is_string("ActorName", actor);
}

<* The first event from `start` on (along plain next links, at most 6) that is a reward of `actor`, or NOT_FOUND.
   Zig: followToReward. *>
fn ushort? follow_to_reward(evfl::Flowchart* flowchart, ushort start, String actor) @local
{
	ushort index = start;
	for (usz steps = 0; steps < 6; steps++)
	{
		if (index >= flowchart.events.len()) return evfl::NOT_FOUND~;
		evfl::Event* event = flowchart.events.get_ref(index);
		if (is_memory_reward(event, actor)) return index;
		index = event.next()!;
	}
	return evfl::NOT_FOUND~;
}

<* The ocarina game flow `data` with every reward in the first won round (see above), allocated with `allocator`.
   Zig: memoryGameAllRewards.

   @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? memory_game_all_rewards(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "Npc_SkullKid_Child_02", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with("RandoMemory")) return progress.fail(patchset::NOT_AS_EXPECTED, "ocarina game flow already changed")~;
	}

	EventIndexList at6;
	at6.init(allocator);
	EventIndexList at8;
	at8.init(allocator);
	foreach (index, &event : flowchart.events)
	{
		if (!flowchart.is_action(event, "GameDataActor", "EventTriggerSetGameDataInt")) continue;
		evfl::Container* params = event.action.params;
		if (params == null) continue;
		if (!params.is_string("GameDataName", MEMORY_GRADE)) continue;
		if (params.is("Value", evfl::int_param(6))) at6.push((ushort)index);
		if (params.is("Value", evfl::int_param(8))) at8.push((ushort)index);
	}
	if (at6.len() != 1 || at8.len() != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "song-length steps not as expected (%d at 6, %d at 8)", at6.len(), at8.len())~;
	}
	ushort first = at6[0];
	ushort? blue = follow_to_reward(flowchart, first, "Obj_Rupee_Blue");
	if (catch blue) return progress.fail(patchset::NOT_AS_EXPECTED, "round rewards not as expected")~;
	ushort? red = follow_to_reward(flowchart, at8[0], "Obj_Rupee_Red");
	if (catch red) return progress.fail(patchset::NOT_AS_EXPECTED, "round rewards not as expected")~;
	// both are sub flow calls, which always have a next link (Zig .?)
	ushort blue_close = flowchart.events.get_ref(blue).next()!!;
	ushort red_close = flowchart.events.get_ref(red).next()!!;
	evfl::Event*? blue_close_event = flowchart.event(blue_close);
	if (catch blue_close_event) return progress.fail(patchset::NOT_AS_EXPECTED, "rupee displays not as expected")~;
	evfl::Event*? red_close_event = flowchart.event(red_close);
	if (catch red_close_event) return progress.fail(patchset::NOT_AS_EXPECTED, "rupee displays not as expected")~;
	if (!flowchart.is_action(blue_close_event, "UISystemActor", "EventCloseRupeeDisplay") || !flowchart.is_action(red_close_event, "UISystemActor", "EventCloseRupeeDisplay"))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "rupee displays not as expected")~;
	}
	// the third round's choice: already given -> Blue Rupee, else the check
	ushort last;
	usz last_count = 0;
	foreach (index, &event : flowchart.events)
	{
		if (event.kind != SWITCH) continue;
		if ((flowchart.query_name(event) ?? "") != "EventQueryIsGameDataBool") continue;
		evfl::Container* params = event.switch_event.params;
		if (params == null) continue;
		if (!params.is_string("GameDataName", MEMORY_GOT)) continue;
		evfl::Case[] cases = event.switch_event.cases.array_view();
		if (cases.len != 2) continue;
		bool all_rewards = true;
		foreach (event_case : cases)
		{
			evfl::Event*? target = flowchart.event(event_case.event);
			if (catch target)
			{
				all_rewards = false;
				continue;
			}
			// the check's hand-over may be a progressive item's tier checks (progressive_flows)
			if (!is_memory_reward(target, (String){}) && !progressive_flows::is_owns_check(target.name)) all_rewards = false;
		}
		if (!all_rewards) continue;
		last = (ushort)index;
		last_count++;
	}
	if (last_count != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "Piece of Heart choice not as expected (%d)", last_count)~;
	ushort[] predecessors = flowchart.predecessors(allocator, blue_close);
	if (predecessors.len != 1 || predecessors[0] != blue) return progress.fail(patchset::NOT_AS_EXPECTED, "the first round's rupee display is reached from elsewhere")~;

	// matched above with its parameters
	flowchart.events.get_ref(first).action.params.put(allocator, "Value", evfl::int_param(8));
	evfl::Event red_copy = flowchart.events[red].clone(allocator);
	red_copy.name = "RandoMemoryRedRupee";
	ushort new_red = flowchart.add_event(allocator, red_copy);
	evfl::Event close_copy = flowchart.events[red_close].clone(allocator);
	close_copy.name = "RandoMemoryRedRupeeClose";
	ushort new_close = flowchart.add_event(allocator, close_copy);
	*flowchart.events.get_ref(new_close).next_ref() = last;
	*flowchart.events.get_ref(new_red).next_ref() = new_close;
	*flowchart.events.get_ref(blue_close).next_ref() = new_red;
	flows::list_reached_calls(allocator, flowchart, { new_red });
	return flows::write_back(allocator, &document, "Npc_SkullKid_Child_02", progress);
}

// --- Skip Ganon's Trials: the quest step the last barrier gives ---------------------------------------------
// With every trial done in the save data (gamedata's Ganon trials), the barrier-removal entries never run, and the
// last one is also what moves the Defeat_Ganon quest from Step03 to Step04. The quest can't start at Step04 in the
// save: Step01 and up is what makes the rainbow bridge appear. So the two entries that give Step03 when you first see
// the tower barrier go on to Step04 right after it.
const String DEFEAT_GANON_FLOW @local = "Event/EventFlow/Defeat_Ganon.bfevfl.zs";

<* The Defeat_Ganon quest goes on to Step04 when the tower barrier is first seen (see above). Zig: patchGanonTrials.

   @return? patchset::NOT_AS_EXPECTED
*>
fn void? patch_ganon_trials(PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	Latest original = patches.read(DEFEAT_GANON_FLOW)!;
	evfl::Document document = flows::read_flow(a, original.data, "Defeat_Ganon", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	EventIndexList hits;
	hits.init(a);
	foreach (index, &event : flowchart.events)
	{
		if (!flowchart.is_action(event, "ChallengeSystemActor", "EventExecuteProgressChallengeStep")) continue;
		evfl::Container* params = event.action.params;
		if (params == null) continue;
		if (params.is_string("ChallengeName", "Defeat_Ganon") && params.is_string("StepName", "Step03")) hits.push((ushort)index);
	}
	if (hits.len() != 2) return progress.fail(patchset::NOT_AS_EXPECTED, "expected 2 Defeat_Ganon Step03 events, found %d", hits.len())~;
	foreach (k, index : hits)
	{
		evfl::ActionEvent old = flowchart.events[index].action;
		evfl::Container* params = old.params.clone(a);
		params.put(a, "StepName", evfl::string_param("Step04"));
		String name = string::format(a, "RandoTrials_Step04_%d", k);
		ushort new_event = flowchart.add_event(a, evfl::make_action(name, { old.actor, old.action }, old.next, params));
		flowchart.events.get_ref(index).action.next = new_event;
	}
	char[] data = flows::write_back(a, &document, "Defeat_Ganon", progress)!;
	patches.emit_zs(DEFEAT_GANON_FLOW, original, data)!;
	progress.log("Skip Ganon's Trials: the Defeat_Ganon quest goes on to Step04 when you first see the tower barrier");
}

// --- Malon and Talon: their later visits wait until the first one is over --------------------------------
// Child Malon first waits at Hyrule Castle (her placement shows until Goto_HyruleCastle is past Step03_02, the talk
// with Zelda), with Talon asleep by the castle wall. After each dungeon, SubEvent_GetEponaSong:GetEponaSong_StepCheck
// (called from Dm_SY_BancChange_EscapeDungeon) sends her on: with the Goron Ruby she is back at the castle, sitting
// with Talon by the crates (IsMalonAppear_HyruleCastleSecondTime); with the Zora Sapphire too, in the Market
// (IsMalonAppear_Market). The game takes for granted that Zelda was met long before the Ruby; in a seed the Ruby can
// come first, and then the first visit and the later one both showed: two Malons and two Talons at the castle (test
// report, seed FBRZU9NLY4). So the step check now sets either flag only once the castle quest is past Step03_02: a
// switch on Malon's own first-visit flag takes the set's place. Before that she stays at her first visit, and the
// next dungeon's step check moves her on as the game would.
const String MALON_STEP_FLOW = "Event/EventFlow/SubEvent_GetEponaSong.bfevfl.zs";
<* the condition of Malon's first castle placement (HyruleCastle_Static, IsNegation): past it, the first visit is over *>
const String MALON_FIRST_VISIT_OVER_EXP @local = "Goto_HyruleCastle_IsAfter_Step03_02_Exp";
<* the flags the step check sets for Malon's later visits *>
const String[2] MALON_LATER_VISIT_FLAGS @local = { "IsMalonAppear_HyruleCastleSecondTime", "IsMalonAppear_Market" };

<* SubEvent_GetEponaSong `data` with Malon's later visits set only after her first one (see above), allocated with
   `allocator`. Zig: malonLaterVisitsGuard.

   @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? malon_later_visits_guard(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "SubEvent_GetEponaSong", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	if (!@ok(flowchart.find_actor("GameDataActor"))) return progress.fail(patchset::NOT_AS_EXPECTED, "SubEvent_GetEponaSong has no GameDataActor")~;
	ushort[2]? query = flowchart.query_index(allocator, "GameDataActor", "EventQueryIsGameDataBoolExp");
	if (catch query) return progress.fail(patchset::NOT_AS_EXPECTED, "SubEvent_GetEponaSong has no flag check to model the switch on")~;
	foreach (flag : MALON_LATER_VISIT_FLAGS)
	{
		// the one event that turns the visit on (Value true; the others clear it)
		EventIndexList hits;
		hits.init(allocator);
		foreach (index, &event : flowchart.events)
		{
			if (!flowchart.is_action(event, "GameDataActor", "EventTriggerSetGameDataBool")) continue;
			evfl::Container* params = event.action.params;
			if (params == null) continue;
			if (!params.is_string("GameDataName", flag)) continue;
			evfl::Param? value = params.get("Value");
			if (catch value) continue;
			if (value.kind != BOOL || !value.boolean) continue;
			hits.push((ushort)index);
		}
		if (hits.len() != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "expected 1 event turning %s on, found %d", flag, hits.len())~;
		ushort index = hits[0];
		// the set moves to the end; the switch takes its place. A bool check answers 0 for true; false goes nowhere,
		// so the flow ends there as it would after the set.
		evfl::Event set_event = flowchart.events[index];
		ushort moved = flowchart.add_event(allocator, set_event);
		CaseList cases;
		cases.init(allocator);
		cases.push({ .value = 0, .event = moved });
		*flowchart.events.get_ref(index) = {
			.name = string::format(allocator, "RandoMalon_FirstVisitOver_%s", flag),
			.kind = SWITCH,
			.switch_event = {
				.actor = query[0],
				.query = query[1],
				.cases = cases,
				.params = evfl::container_from(allocator, { { "GameDataName", evfl::string_param(MALON_FIRST_VISIT_OVER_EXP) } }),
			},
		};
	}
	return flows::write_back(allocator, &document, "SubEvent_GetEponaSong", progress);
}

// --- Rainbow Bridge Requirement: keep the castle quest from going back -------------------------------------
// The bridge's own event moves the castle quest to Step02, and the quest goes on inside the castle. With a bridge
// requirement other than vanilla, the bridge can appear before Zelda's Light Arrows scene, and that scene (AllSage)
// then sets the quest to Step01, behind where it already is. So AllSage now sets Step01 only while the quest is still
// before it: a switch on the quest's own Step01 check (gamedata::BRIDGE_QUEST_EXP).
const String ALLSAGE_FLOW = "Event/EventFlow/AllSage.bfevfl.zs";

<* AllSage `data` with its Step01 set only while the quest is before it (see above), allocated with `allocator`.
   Zig: bridgeQuestGuard.

   @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? bridge_quest_guard(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "AllSage", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	EventIndexList hits;
	hits.init(allocator);
	foreach (index, &event : flowchart.events)
	{
		if (!flowchart.is_action(event, "ChallengeSystemActor", "EventExecuteProgressChallengeStep")) continue;
		evfl::Container* params = event.action.params;
		if (params == null) continue;
		if (params.is_string("ChallengeName", "Defeat_Ganon") && params.is_string("StepName", "Step01")) hits.push((ushort)index);
	}
	if (hits.len() != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "expected 1 Defeat_Ganon Step01 event in AllSage, found %d", hits.len())~;
	ushort index = hits[0];
	if (!@ok(flowchart.find_actor("GameDataActor"))) return progress.fail(patchset::NOT_AS_EXPECTED, "AllSage has no GameDataActor")~;
	// the actor was just found (Zig .?)
	ushort[2] query = flowchart.query_index(allocator, "GameDataActor", "EventQueryIsGameDataBoolExp")!!;
	// the step moves to the end; the switch takes its place
	evfl::Event step = flowchart.events[index];
	ushort moved = flowchart.add_event(allocator, step);
	CaseList cases;
	cases.init(allocator);
	cases.push({ .value = 0, .event = moved });
	cases.push({ .value = 1, .event = step.action.next });
	*flowchart.events.get_ref(index) = {
		.name = "RandoBridge_QuestPastStep01",
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, { { "GameDataName", evfl::string_param(gamedata::BRIDGE_QUEST_EXP) } }),
		},
	};
	return flows::write_back(allocator, &document, "AllSage", progress);
}

// --- Adult Rolling Goron (Darunia Jr.): he can still be stopped after the Fire quest has moved on -----------------
// 0.8.6 report: adult Link couldn't talk to the rolling Goron. He appears once the adult Goron City arrival scene
// (SageOfFire_CityIn) sets SageOfFire_GenerateDaruniaJr, and his stop-and-talk exists only while the Fire quest
// (Challenge SageOfFire) is at its steps StopDaruniaJr / TalkDaruniaJr, whose participant schedules point his talk at
// SageOfFire:Step01_Npc_Goron_DaruniaJr_Adult_Talk (bomb him, talk, BombHit, the Goron Tunic). Reaching the crater or
// the Fire Temple first (Bolero, the summit; easy in a randomizer) moves the quest to MeetSheik and beyond
// (Logic/DeathMountainCrater_Adult_Prefab_a0e2 and _e63c, FireTemple_Level_Room_00_Prefab_1ae5); he then falls back
// to his own schedule, which has no stop or talk, and keeps rolling for good. So:
//  - his own schedule gets a last entry, while gamedata::ROLLING_GORON_PENDING_EXP holds (he exists, hasn't given
//    the Goron Tunic yet, and the quest is already past his talk step), copied from the quest's StopDaruniaJr schedule: the
//    same rolling and the same Near / Talk events;
//  - his talk moves the quest forward only from where it belongs (BombHit's TalkDaruniaJr step only while the quest
//    is not past StopDaruniaJr, AfterTalk's MoveStatue step only while it is not past TalkDaruniaJr), so a late talk
//    never sets the quest back.
// Normal play doesn't change: the new entry is off until the quest has skipped past him.
const String ROLLING_GORON_SCHEDULE = "Component/AIScheduleParam/Npc_Goron_DaruniaJr_Adult.game__component__AIScheduleParam.bgyml";
const String QUEST_SCHEDULES_PACK @local = "Pack/AIScheduleParam.pack.zs";
const String STOP_ROLLING_GORON_SCHEDULE @local = "Component/AIScheduleParam/SageOfFire_StopDaruniaJr_Npc_Goron_DaruniaJr_Adult.game__component__AIScheduleParam.bgyml";
const String FIRE_QUEST_FLOW = "Event/EventFlow/SageOfFire.bfevfl.zs";

<* Adds the StopDaruniaJr rolling-and-talk entry to Darunia Jr.'s own schedule while
   gamedata::ROLLING_GORON_PENDING_EXP holds. Returns false (and logs) when the game's files are not as expected; the
   seed is still fine without it. Zig: patchRollingGoronSchedule.

   @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn bool? patch_rolling_goron_schedule(World* game_world, PatchSet* patches, Progress* progress)
{
	Allocator a = patches.allocator;
	if (!game_world.files.exists(ROLLING_GORON_SCHEDULE) || !game_world.files.exists(QUEST_SCHEDULES_PACK))
	{
		progress.log("warning: Rolling Goron: schedule files not found; he can't be stopped after the Fire quest moves on");
		return false;
	}
	Latest pack = patches.read(QUEST_SCHEDULES_PACK)!;
	sarc::Entry stop_file;
	bool? found = sarc::find_file(a, pack.data, STOP_ROLLING_GORON_SCHEDULE, &stop_file);
	if (catch found) return bytes::INVALID_DATA~;
	if (!found)
	{
		progress.log("warning: Rolling Goron: the quest's StopDaruniaJr schedule not found; left as it is");
		return false;
	}
	byml::Dict* stop_root = byml::load_dict(a, stop_file.data)!;
	byml::Dict*? stop_default = stop_root.get_dict("DefaultSchedule");
	if (catch stop_default) return progress.fail(patchset::NOT_AS_EXPECTED, "StopDaruniaJr schedule has no DefaultSchedule")~;
	byml::Array*? stop_actions = stop_default.get_array("ActionSchedule");
	if (catch stop_actions) return progress.fail(patchset::NOT_AS_EXPECTED, "StopDaruniaJr schedule has no ActionSchedule")~;
	byml::Array*? stop_events = stop_default.get_array("EventEntry");
	if (catch stop_events) return progress.fail(patchset::NOT_AS_EXPECTED, "StopDaruniaJr schedule has no EventEntry")~;

	Latest original = patches.read(ROLLING_GORON_SCHEDULE)!;
	byml::Dict* root = byml::load_dict(a, original.data)!;
	byml::Array*? conditions = root.get_array("ConditionalSchedule");
	if (catch conditions) return progress.fail(patchset::NOT_AS_EXPECTED, "Darunia Jr.'s schedule has no ConditionalSchedule")~;
	byml::Dict* pending_entry = byml::dict_create(a);
	pending_entry.put("ActionSchedule", byml::array_value(stop_actions).clone(a));
	pending_entry.put("ConditionFlag", byml::string_value(gamedata::ROLLING_GORON_PENDING_EXP));
	pending_entry.put("EventEntry", byml::array_value(stop_events).clone(a));
	pending_entry.put("IsReverseCondition", byml::bool_value(false));
	// last: of the entries whose condition holds, the last one is used. Why: his first vanilla entry ("not hit by a
	// bomb", a flag that isn't saved) holds nearly always, yet his later entries (after the Fire Temple) do play. Put
	// first, this entry lost to it (0.8.6 test seed FIX086GORON: he stood still and gave his after-the-tunic talk).
	conditions.append(byml::dict_value(pending_entry));
	patches.emit(ROLLING_GORON_SCHEDULE, original.data, byml::dump_default(a, byml::dict_value(root))!, zstd::NO_DICTIONARY, false)!;
	return true;
}

<* One Fire-quest step move of the Darunia Jr. talks, and the computed flag that says it's already behind the quest.
   Zig: FireQuestStepGuard. *>
struct FireQuestStepGuard @local
{
	String step;
	String already_past_exp;
}

const FireQuestStepGuard[2] FIRE_QUEST_STEP_GUARDS @local = {
	{ .step = "TalkDaruniaJr", .already_past_exp = gamedata::FIRE_QUEST_PAST_STOP_EXP },
	{ .step = "MoveStatue", .already_past_exp = gamedata::FIRE_QUEST_PAST_TALK_EXP },
};

<* SageOfFire `data` with each Darunia Jr. step move run only while the quest isn't already past it (see above),
   allocated with `allocator`. Zig: rollingGoronQuestGuards.

   @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? rolling_goron_quest_guards(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, "SageOfFire", progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no flowchart")~;
	if (!@ok(flowchart.find_actor("GameDataActor"))) return progress.fail(patchset::NOT_AS_EXPECTED, "SageOfFire has no GameDataActor")~;
	// the actor was just found (Zig .?)
	ushort[2] exp_query = flowchart.query_index(allocator, "GameDataActor", "EventQueryIsGameDataBoolExp")!!;
	foreach (guard : FIRE_QUEST_STEP_GUARDS)
	{
		EventIndexList hits;
		hits.init(allocator);
		foreach (index, &event : flowchart.events)
		{
			if (!flowchart.is_action(event, "ChallengeSystemActor", "EventExecuteProgressChallengeStep")) continue;
			evfl::Container* params = event.action.params;
			if (params == null) continue;
			if (params.is_string("ChallengeName", "SageOfFire") && params.is_string("StepName", guard.step)) hits.push((ushort)index);
		}
		if (hits.len() != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "expected 1 SageOfFire %s step in SageOfFire, found %d", guard.step, hits.len())~;
		ushort step_index = hits[0];
		// the step moves to the end; the switch takes its place. A computed-flag query answers 0 when the flag is true
		// (Npc_Goron_011_Shop_Adult Event1: case 0 is the after-the-Fire-Temple talk).
		evfl::Event step = flowchart.events[step_index];
		ushort moved_step = flowchart.add_event(allocator, step);
		CaseList cases;
		cases.init(allocator);
		cases.push({ .value = 0, .event = step.action.next }); // already past: skip
		cases.push({ .value = 1, .event = moved_step }); // not yet: move on
		*flowchart.events.get_ref(step_index) = {
			.name = string::format(allocator, "RandoRollingGoron_Guard_%s", guard.step),
			.kind = SWITCH,
			.switch_event = {
				.actor = exp_query[0],
				.query = exp_query[1],
				.cases = cases,
				.params = evfl::container_from(allocator, { { "GameDataName", evfl::string_param(guard.already_past_exp) } }),
			},
		};
	}
	return flows::write_back(allocator, &document, "SageOfFire", progress);
}

// --- Song from Windmill: the windmill man teaches until his own song scene has played ------------------------------
// Bug report (0.9.0, two seeds): the adult windmill man in Kakariko never gave his check. In both seeds Link already
// had the Song of Storms from another song spot (Malon, Impa) before he went in as an adult.
//
// His flow (Npc_Hylia_009_Adult) asks "does Link own the Song of Storms?" (IsGet.Item_Melody_StormSong) before he
// plays the song for Link (the ocarina entries PlayStormSong_Adult / _Back_Adult), and in the talk and nearby lines.
// In the base game only he gives that song, so owning it means he has taught it; in a seed the song can come from
// anywhere, and owning it shut his check (he just chats).
//
// Every seed: those checks read "has his song scene (Dm_MelodyGet_Storm, the check) played?" instead, the flag the
// Checklist tab already reads for this check. Before the check both flags are false and after it both are true in the
// base game, so nothing changes there. The windmill's own stage logic (playing the song inside to speed it up) still
// asks whether Link owns the song. Placements don't change.
const String WINDMILL_MAN_FLOW_NAME = "Npc_Hylia_009_Adult";
const String WINDMILL_MAN_FLOW = "Event/EventFlow/Npc_Hylia_009_Adult.bfevfl.zs";
const String STORMS_OWNED_FLAG = "IsGet.Item_Melody_StormSong";
<* set by the game when the windmill's song scene (the check, its give node is the shuffled item) has played *>
const String WINDMILL_SONG_GIVEN_FLAG = "HavePlayedEvent.Dm_MelodyGet_Storm";

<*
 `data` (the windmill man's flow) with each check of the Song of Storms' owned flag reading WINDMILL_SONG_GIVEN_FLAG
 instead (see above); the new flow's bytes are allocated with `allocator`. NOT_AS_EXPECTED (with a Progress failure
 message) when the flow has no such check.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? windmill_teaches_until_its_song_is_given(Allocator allocator, char[] data, Progress* progress)
{
	evfl::Document document = flows::read_flow(allocator, data, WINDMILL_MAN_FLOW_NAME, progress)!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", WINDMILL_MAN_FLOW_NAME)~;
	usz checks_changed = 0;
	foreach (&event : flowchart.events)
	{
		if (!flowchart.is_query(event, "GameDataActor", "EventQueryIsGameDataBool")) continue;
		evfl::Container* params = event.switch_event.params;
		if (params == null || !params.is_string("GameDataName", STORMS_OWNED_FLAG)) continue;
		params.put(allocator, "GameDataName", evfl::string_param(WINDMILL_SONG_GIVEN_FLAG));
		checks_changed++;
	}
	if (checks_changed == 0)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: no check of %s found", WINDMILL_MAN_FLOW_NAME, STORMS_OWNED_FLAG)~;
	}
	return flows::write_back(allocator, &document, WINDMILL_MAN_FLOW_NAME, progress);
}
