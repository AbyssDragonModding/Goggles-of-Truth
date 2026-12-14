// A test plan's start (core/testplan), checked against the game and turned into patches. Translated from
// src/generator/teststart.zig (Zig reference 0.8.9).
//
// Where Link appears. A new game loads Kokiri Forest and then runs OpeningEvent:Opening_Introduction once (the
// sequence Sequence/Opening.module sets it as the boot event). Its last step is an autosave, which the start items
// already come before (faststart::give_at_start). A test start adds, just before that autosave:
//
//     [EventWorldManagerController.EventTrigger_SetTime {TimeHour}]                       the time of day
//     [GameDataActor.EventTriggerSetGameDataBool {Sequence_IsChildhood}]                  the age, see below
//     GameSystemActor.EventReserveBancChange {NextBanc, NextStartPos | NextPosition, NextStartRot, BootEventName}
//     -> the autosave
//
// The scene change is the game's own (Dm_SY_BancChangeGo:Event0 also reserves the change and then autosaves; the
// Door of Time flow uses NextPosition + NextStartRot without a start spot to put Link in the Chamber of Sages).
// BootEventName is an EventSetting row the game starts when the scene has loaded (DoorOfTime: SageRoom_MeetRauru).
//
// Age. Sequence/LoadBancImpl.module: on loading a scene whose GameBancParam has IsForceSwitchChildOrAdult, the game
// sets Sequence_IsChildhood to the scene's IsChildWhenChangeBanc (child versions: true, inherited by the adult
// versions, which set it false). Other scenes (dungeons, boss rooms) keep Sequence_IsChildhood as it is. So an age
// is given by the scene's version (KokiriForest_Adult) where the scene has one, and by setting Sequence_IsChildhood
// just before the change for the rest. Kokiri Forest's own load has already forced child by then, so the flag is
// set after it.
//
// Rotation: NextStartRot is in degrees (the game's own time travel, Market_Child_Field_ChildToAdult, passes
// [0, 90, 0]; OotrR's adult start copies it). The start spot table stores radians (StartPos.byml: Rot
// [0, 1.570796, 0]), so an unnamed spot's direction is converted.
//
// The rest is save data (gamedata::apply's test changes): quest steps (Enum Step_<quest>), flags, and cutscenes as
// seen or unseen (HavePlayedEvent.<event>). Start items are handed over like the start checks' (patches).
//
// Tested in-game (TESTKIT1-3, 2026-11-25): the warp to a start spot, the adult version of a scene, the age flag for
// a scene without one (Forest Temple), the time, start items and a cutscene marked unseen. Not tested yet: boot
// events and positions given as coordinates.
//
// Memory: as in Zig (an arena), nothing is freed piece by piece: pass an arena (patches.allocator, or tmem inside a
// @pool). Names given in are stored as they are (flows keep them) and must outlive the results.
module goggles::generator::teststart;
import goggles::formats::evfl, goggles::formats::byml, goggles::formats::ainb;
import goggles::generator::flows, goggles::generator::gamedata, goggles::generator::patchset;
import goggles::core::testplan, goggles::core::fs, goggles::core::progress, goggles::core::bytes;
import goggles::game::world, goggles::logic::logic;
import goggles::platform::overlay_settings;
import std::collections::list, std::collections::set, std::core::dstring, std::sort, std::math;
import goggles::archipelago::archipelago_item;

<* No item has that key or name (Zig: findItem's null). *>
excuse NO_SUCH_ITEM;
<* namedRun found no run (Zig: null). *>
excuse NO_RUN @local;

const String OPENING_FLOW = "Event/EventFlow/OpeningEvent.bfevfl.zs";
const String SCENE_PARAM_FOLDER @local = "Banc/GameBancParam";
const String SCENE_PARAM_SUFFIX @local = ".game__banc__GameBancParam.bgyml";
const String START_SPOT_TABLE @local = "Banc/BancBasedResource/StartPos.byml.zs";
const String CHILDHOOD_FLAG @local = "Sequence_IsChildhood";
const String PLAYED_PREFIX @local = "HavePlayedEvent.";
const String QUEST_ENUM_PREFIX @local = "Step_";
<* what the added events' names start with (so a second edit of the opening is refused) *>
const String ADDED_PREFIX = "RandoTestStart";
const ulong ULONG_MAX @local = 0xFFFF_FFFF_FFFF_FFFF;
<* the scene change's fade (Sequence_BancChangeFadePattern: 0 LoadingFade, 1 BlackFade; Dm_SY_BancChangeGo uses 1) *>
const int FADE_BLACK = 1;

<* Where the opening sends Link. Zig's `childhood: ?bool` is `has_childhood` + `childhood`; Zig's default
   `fade_pattern = fade_black` must be set by hand (resolve does). *>
struct Warp
{
	<* a GameBancParam name ("KokiriForest_Adult") *>
	String scene;
	<* a start spot of the scene, or "" for `position` *>
	String start_spot;
	float[3] position;
	<* degrees around the vertical axis (NextStartRot's middle value) *>
	float facing_degrees;
	String boot_event;
	<* set Sequence_IsChildhood to `childhood` before the change (scenes without an age version) *>
	bool has_childhood;
	bool childhood;
	<* Sequence_BancChangeFadePattern: 1 BlackFade (Dm_SY_BancChangeGo), 2 WhiteFade (the time travel) *>
	int fade_pattern;
}

<* An adult start that loads its own area (see "Starting Age: Adult"): Link is moved to `position` in it while the
   screen is still black. *>
struct InPlace
{
	float[3] position;
	float facing_degrees;
}

<* The opening as start_at_spawn left it. *>
struct SpawnResult
{
	char[] data;
}

<* A quest moved on by the game's own action (ChallengeSystemActor.EventExecuteProgressChallengeStep). *>
struct QuestProgress
{
	String quest;
	String step;
}

<* A Bool save flag set in the opening (GameDataActor.EventTriggerSetGameDataBool). *>
struct FlagSet
{
	String name;
	bool value;
}

<*
 What the opening does before its autosave, in this order: the time, quest steps, flags, equipment added and equipped
 (as the Door of Time flow adds the Master Sword), then the scene change. Zig's optionals are `has_*` flags; a zeroed
 OpeningStart is Zig's `.{}`.
*>
struct OpeningStart
{
	bool has_warp;
	Warp warp;
	bool has_time_hour;
	char time_hour;
	QuestProgress[] quest_steps;
	FlagSet[] flags;
	<* actors added to the pouch and equipped (PouchSystemActor.EventTriggerAddOrRemovePouchContent, IsEquipDIrect) *>
	String[] equip;
	<* the adult start (see "Starting Age: Adult"): the new game already loaded adult Castle Town; the introduction
	   becomes the adult start's steps, with Link moved to `in_place` *>
	bool has_in_place;
	InPlace in_place;
	<* the medallions menu opens once, as after the Deku Tree (UISystemActor.EventOpenPerformanceImportantMenu, as
	   Dm_Kokiri_0130 opens it), just before the autosave; not with `warp` (its scene change comes there) *>
	bool open_important_menu;
}

fn bool OpeningStart.is_empty(&self)
{
	return !self.has_warp && !self.has_time_hour && self.quest_steps.len == 0 && self.flags.len == 0
		&& self.equip.len == 0 && !self.has_in_place && !self.open_important_menu;
}

// ------------------------------------------------------------------------------------- Starting Age: Adult
// As OotrR does it (src/oot_rando/patching/adult_start.py, MIT License, Copyright (c) 2026 Mozencaz): the opening
// moves the Sheik and Forest quests on (AllSage Step01: the first arrival's Sheik scenes count as played), marks the
// first trip to adult as made and adds the Master Sword as the Door of Time flow does. The Door of Time is opened
// (door) and the save data has the rest (ADULT_START_CHANGES). Every seed lets the pedestal turn Link back to child
// from his first trip to adult on and moves Sheik aside (pedestal).
//
// Unlike OotrR, a new game never loads Kokiri Forest: the first area (Sequence/FormalSequence.root: Title.module's
// FirstBancParam, KokiriForest_Child) becomes adult Castle Town (first_area_adult), which makes Link adult as it loads
// (its GameBancParam: IsChildWhenInitializingScene false). Why: every version that changed scenes from Kokiri
// Forest showed child Link first (test reports: outside the Kokiri Shop, then "for a split second" during the
// fade), and those that changed while the screen was faded out stayed black. The opening then (adult_in_place):
// - Opening_LoadingKokiriForest closes the loading screen to black and ends (its fade-in and 2-second wait go;
//   Skip Opening Movie is on, so the Kokiri movie doesn't play);
// - Opening_Introduction keeps its first steps (Link takes part, the time is 6:00), then: the silent start items,
//   the adult start's quests and flags, Link (and Navi) moved to the LightPrelude spot of the Temple of Time (the
//   hall, facing the pedestal room, where the Prelude scene puts him), the Master Sword added and equipped, a
//   moment for the area, the fade-in, the start items with an item window, the medallions menu, the autosave.
// A test plan's own spawn keeps Kokiri Forest and changes scenes at the end of the opening, as for a child start.
const String FIRST_AREA_SEQUENCE = "Sequence/FormalSequence.root.ainb";
const String FIRST_AREA_PARAM @local = "FirstBancParam";
const String FIRST_AREA_CHILD @local = "Work/Banc/GameBancParam/KokiriForest_Child.game__banc__GameBancParam.gyml";
const String FIRST_AREA_ADULT @local = "Work/Banc/GameBancParam/Market_Adult.game__banc__GameBancParam.gyml";
<* the LightPrelude start spot (StartPos.byml), as `goggles_cli test-catalog` lists it *>
const InPlace ADULT_START_PLACE = { .position = { 84.751f, 104.232f, -34.0f }, .facing_degrees = 90 };
<* Navi next to Link, as faststart's start_outside places her *>
const float[3] NAVI_OFFSET @local = { 0.6f, 1.0f, 0.4f };
const QuestProgress[2] ADULT_START_QUESTS = {
	{ .quest = "AllSage", .step = "Step01" },
	{ .quest = "SageOfForest", .step = "Step02" },
};
const FlagSet[1] ADULT_START_FLAGS = { { .name = "Market_Child_Firsttime_GotoAdult", .value = true } };
const String[1] ADULT_START_EQUIP = { "Weapon_Sword_Master" };

<* The game's first area as adult Castle Town (see "Starting Age: Adult"). Zig: firstAreaAdult.
   @return? patchset::NOT_AS_EXPECTED *>
fn char[]? first_area_adult(Allocator allocator, char[] data, Progress* progress)
{
	ainb::Repointed? repointed = ainb::repoint_string_constant(allocator, data, FIRST_AREA_PARAM, FIRST_AREA_CHILD, FIRST_AREA_ADULT);
	if (catch repointed) return progress.fail(patchset::NOT_AS_EXPECTED, "%s is not as expected", FIRST_AREA_SEQUENCE)~;
	if (repointed.count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected one first area, found %d", FIRST_AREA_SEQUENCE, repointed.count)~;
	}
	return repointed.data;
}

<*
 The save data of an adult start. Not in OotrR's version:
 - the Ganondorf scene of the first pull counts as seen, so pulling the sword again as child is plain time travel
   (DoorOfTime:DoorOfTime_Draw takes the first-pull path, to Ganondorf and Rauru, until it has played); Rauru's check
   is handed over at the start instead (fill);
 - the Kokiri boy at the forest exit is gone, so child Link, who first appears in the Temple of Time, can get into
   Kokiri Forest (the logic counts on it);
 - the door's own flag (door opens the door itself).
 Zig left `bool_value` at its default (true) in the first and third: C3's Change has no defaults, so it is written.
*>
const gamedata::Change[3] ADULT_START_CHANGES = {
	{ .kind = BOOL_FLAG, .flag = "HavePlayedEvent.Dm_TimeTemple_0040", .bool_value = true },
	{ .kind = BOOL_FLAG, .flag = gamedata::FOREST_EXIT, .bool_value = false },
	{ .kind = BOOL_FLAG, .flag = gamedata::DOOR_OPENED_FLAG, .bool_value = true },
};

<* A test start ready to patch: everything in it exists in this game. Zig's optionals are `has_*` flags. *>
struct Resolved
{
	bool has_warp;
	Warp warp;
	bool has_time_hour;
	char time_hour;
	ItemId[] items;
	gamedata::Change[] changes;
	<* what the seed's log says about the start, one line each *>
	String[] summary;
}

<* resolve's answer. Zig: `union { ready: Resolved, problem: []const u8 }`: `ready` says which. *>
struct Outcome
{
	bool ready;
	Resolved resolved;
	<* why the plan can't be made with this game, for the tester *>
	String problem;
}

fn Outcome problem_outcome(String message) @local => { .ready = false, .problem = message };

<* Zig's @tagName of a testplan Age ("child", "adult"). *>
fn String age_name(testplan::Age age) => age == CHILD ? "child" : "adult";

alias StringList = List{String};

<*
 Checks `setup` against the game. Nothing is patched yet. Everything is allocated with `allocator` (an arena).
 Faults: world::GAME_FILES, bytes::INVALID_DATA, patchset::NOT_AS_EXPECTED (the save data probe). Zig: resolve.
*>
fn Outcome? resolve(Allocator allocator, World* game_world, testplan::StartSetup* setup)
{
	StringList summary;
	summary.init(allocator);
	Resolved resolved = { .has_time_hour = setup.has_time_hour, .time_hour = setup.time_hour };
	if (setup.has_time_hour) summary.push(string::format(allocator, "time of day: %d:00", setup.time_hour));

	// the age alone, without a scene: Kokiri Forest's version for that age (Link starts there anyway)
	bool has_spawn = setup.has_spawn;
	testplan::Spawn spawn = setup.spawn;
	if (!has_spawn && setup.has_age)
	{
		has_spawn = true;
		spawn = { .scene = "KokiriForest", .start_spot = "", .boot_event = "" };
	}
	if (has_spawn)
	{
		WarpOutcome warp_outcome = resolve_warp(allocator, game_world, spawn, setup.has_age, setup.age)!;
		if (!warp_outcome.ready) return problem_outcome(warp_outcome.problem);
		Warp warp = warp_outcome.warp;
		resolved.has_warp = true;
		resolved.warp = warp;
		String where;
		if (warp.start_spot.len > 0)
		{
			where = string::format(allocator, "start spot %s", warp.start_spot);
		}
		else
		{
			DString text;
			text.init(allocator);
			text.append("position (");
			overlay_settings::append_zig_f32_decimal(&text, warp.position[0], 2);
			text.append(", ");
			overlay_settings::append_zig_f32_decimal(&text, warp.position[1], 2);
			text.append(", ");
			overlay_settings::append_zig_f32_decimal(&text, warp.position[2], 2);
			text.append(")");
			where = text.str_view();
		}
		summary.push(string::format(allocator, "spawn: %s, %s%s%s", warp.scene, where,
			warp.boot_event.len > 0 ? ", then event " : "", warp.boot_event));
	}

	gamedata::GameDataPatcher* probe = gamedata::probe_of(game_world)!;
	List{gamedata::Change} changes;
	changes.init(allocator);
	foreach (quest : setup.quests)
	{
		String enum_name = quest.quest.starts_with(QUEST_ENUM_PREFIX) ? quest.quest : string::format(allocator, "%s%s", QUEST_ENUM_PREFIX, quest.quest);
		byml::Value[]? steps = probe.enum_value_names(enum_name);
		if (catch steps)
		{
			return problem_outcome(string::format(allocator, "[quests] no quest named %s (quests.txt from `goggles_cli test-catalog` lists them)", quest.quest));
		}
		String? step = value_named(steps, quest.step);
		if (catch step)
		{
			return problem_outcome(string::format(allocator, "[quests] %s has no step %s; its steps: %s", quest.quest, quest.step, join_value_names(allocator, steps)));
		}
		changes.push(gamedata::enum_change(enum_name, step));
		summary.push(string::format(allocator, "quest %s starts at %s", quest.quest, step));
	}
	foreach (flag : setup.flags)
	{
		gamedata::RowKind? kind = probe.flag_kind(flag.name);
		if (catch kind)
		{
			return problem_outcome(string::format(allocator, "[flags] the save data has no flag %s (names are case-sensitive)", flag.name));
		}
		gamedata::Change change;
		switch (flag.value.kind)
		{
			case BOOLEAN:
				if (kind != BOOL) return problem_outcome(wrong_kind(allocator, flag.name, kind, "true/false"));
				change = gamedata::bool_change(flag.name, flag.value.boolean);
			case INTEGER:
				if (kind != INT) return problem_outcome(wrong_kind(allocator, flag.name, kind, "a whole number"));
				change = gamedata::int_change(flag.name, flag.value.integer);
			case ENUM_VALUE:
				if (kind != ENUM) return problem_outcome(wrong_kind(allocator, flag.name, kind, "a quoted value name"));
				// why no check: an Enum row always has its value names (flag_kind found it as ENUM)
				byml::Value[] values = probe.enum_value_names(flag.name)!!;
				String? value = value_named(values, flag.value.enum_value);
				if (catch value)
				{
					return problem_outcome(string::format(allocator, "[flags] %s has no value %s; its values: %s", flag.name, flag.value.enum_value, join_value_names(allocator, values)));
				}
				change = gamedata::enum_change(flag.name, value);
		}
		changes.push(change);
		summary.push(string::format(allocator, "flag %s = %s", flag.name, flag_value_text(allocator, flag.value)));
	}
	for (usz group = 0; group < 2; group++)
	{
		bool seen = group == 0;
		String[] list = seen ? setup.seen_cutscenes : setup.unseen_cutscenes;
		foreach (event : list)
		{
			String flag = event.starts_with(PLAYED_PREFIX) ? event : string::format(allocator, "%s%s", PLAYED_PREFIX, event);
			if (!is_bool_flag(probe, flag))
			{
				return problem_outcome(string::format(allocator, "[cutscenes] the game keeps no \"seen\" flag for %s (cutscenes.txt from `goggles_cli test-catalog` lists the ones it keeps)", event));
			}
			changes.push(gamedata::bool_change(flag, seen));
			summary.push(string::format(allocator, "cutscene %s: %s", event, seen ? "seen" : "not seen"));
		}
	}
	resolved.changes = changes.array_view();

	List{ItemId} items;
	items.init(allocator);
	foreach (name : setup.items)
	{
		ItemId? item = find_item(allocator, game_world, name);
		if (catch failure = item)
		{
			if (failure != NO_SUCH_ITEM) return failure~;
			return problem_outcome(string::format(allocator, "[start] items: no item named \"%s\" (items.txt from `goggles_cli test-catalog` lists them)", name));
		}
		items.push(item);
	}
	resolved.items = items.array_view();
	if (items.len() > 0) summary.push(string::format(allocator, "start items: %s", join(allocator, setup.items)));
	resolved.summary = summary.array_view();
	return { .ready = true, .resolved = resolved };
}

<* The save data has a Bool row named `flag`. *>
fn bool is_bool_flag(gamedata::GameDataPatcher* probe, String flag) @local
{
	gamedata::RowKind? kind = probe.flag_kind(flag);
	if (catch kind) return false;
	return kind == BOOL;
}

struct WarpOutcome @local
{
	bool ready;
	Warp warp;
	String problem;
}

fn WarpOutcome? resolve_warp(Allocator allocator, World* game_world, testplan::Spawn spawn, bool has_age, testplan::Age age) @local
{
	String[] scenes = scene_names(allocator, game_world)!;
	// the scene as written, else its version for the age asked for (child when none)
	String age_suffix = has_age && age == ADULT ? "_Adult" : "_Child";
	String versioned = string::format(allocator, "%s%s", spawn.scene, age_suffix);
	String scene;
	if (is_listed(scenes, spawn.scene))
	{
		scene = spawn.scene;
	}
	else if (is_listed(scenes, versioned))
	{
		scene = versioned;
	}
	else
	{
		return { .problem = string::format(allocator, "[start] no scene named %s; scenes: %s", spawn.scene, join(allocator, scene_families(allocator, scenes))) };
	}

	AgeRule rule = age_rule(allocator, game_world, scene)!;
	bool has_childhood = false;
	bool childhood = false;
	if (rule.has_forced)
	{
		if (has_age && age != rule.forced)
		{
			return { .problem = string::format(allocator, "[start] %s is always %s; for %s use its %s version or leave out the _Child/_Adult ending",
				scene, age_name(rule.forced), age_name(age), age_name(age)) };
		}
	}
	else if (has_age)
	{
		has_childhood = true;
		childhood = age == CHILD;
	}

	StartSpot[] spots = start_spots(allocator, game_world, scene)!;
	Warp warp = {
		.scene = scene,
		.start_spot = "",
		.position = { 0, 0, 0 },
		.facing_degrees = spawn.facing_degrees,
		.boot_event = spawn.boot_event,
		.has_childhood = has_childhood,
		.childhood = childhood,
		.fade_pattern = FADE_BLACK,
	};
	if (spawn.has_position)
	{
		warp.position = spawn.position;
	}
	else if (spawn.start_spot.len > 0)
	{
		StartSpot? spot = find_spot(spots, spawn.start_spot);
		if (catch spot)
		{
			return { .problem = string::format(allocator, "[start] %s has no start spot %s; its spots: %s", scene, spawn.start_spot, spot_names(allocator, spots)) };
		}
		warp.start_spot = spot.name;
	}
	else
	{
		// neither: the scene's entrance spot when it has one, else its unnamed default, else its first
		StartSpot? found = find_spot(spots, "EntrancePos");
		if (catch found) found = find_spot(spots, "");
		StartSpot chosen;
		if (try found)
		{
			chosen = found;
		}
		else
		{
			if (spots.len == 0) return { .problem = string::format(allocator, "[start] %s has no start spots; give a position", scene) };
			chosen = spots[0];
		}
		if (chosen.name.len > 0)
		{
			warp.start_spot = chosen.name;
		}
		else
		{
			// an unnamed spot can't be asked for by name: its coordinates and direction instead
			warp.position = chosen.position;
			warp.facing_degrees = radians_to_degrees(chosen.facing_radians);
		}
	}

	if (spawn.boot_event.len > 0 && !boot_event_exists(allocator, game_world, spawn.boot_event)!)
	{
		return { .problem = string::format(allocator, "[start] boot_event: the game has no event %s (boot_events.txt from `goggles_cli test-catalog` lists them)", spawn.boot_event) };
	}
	return { .ready = true, .warp = warp };
}

<* Zig's std.math.radiansToDegrees on an f32: `ang * deg_per_rad`, the constant rounded to f32. *>
fn float radians_to_degrees(float radians) @local => radians * (float)(180.0 / math::PI);

// ------------------------------------------------------------------------------------------------- game tables

<* The scenes' GameBancParam names ("KokiriForest_Child", "ForestTemple"...), sorted. Zig: sceneNames.
   @return? world::GAME_FILES *>
fn String[]? scene_names(Allocator allocator, World* game_world)
{
	String[]? files = game_world.files.list_dir(allocator, SCENE_PARAM_FOLDER);
	if (catch files) return world::GAME_FILES~;
	StringList out;
	out.init(allocator);
	foreach (file : files)
	{
		if (file.ends_with(SCENE_PARAM_SUFFIX)) out.push(file[:file.len - SCENE_PARAM_SUFFIX.len]);
	}
	return out.array_view();
}

<* Scene names without their _Child/_Adult ending, each once (for messages). *>
fn String[] scene_families(Allocator allocator, String[] scenes) @local
{
	StringList out;
	out.init(allocator);
	foreach (scene : scenes)
	{
		String family = family_of(scene);
		if (!is_listed(out.array_view(), family)) out.push(family);
	}
	return out.array_view();
}

const String[2] AGE_SUFFIXES @local = { "_Child", "_Adult" };

<* The scene name without its _Child/_Adult ending. Zig: familyOf. *>
fn String family_of(String scene)
{
	foreach (suffix : AGE_SUFFIXES)
	{
		if (scene.ends_with(suffix)) return scene[:scene.len - suffix.len];
	}
	return scene;
}

<* The age the scene always gives Link (`has_forced`), or none when it keeps his age. *>
struct AgeRule
{
	bool has_forced;
	testplan::Age forced;
}

<*
 The scene's age rule (LoadBancImpl: IsForceSwitchChildOrAdult and IsChildWhenChangeBanc), with the values a param
 doesn't set taken from its "$parent" (adult versions inherit from the child ones). Zig: ageRule.
 @return? world::GAME_FILES, bytes::INVALID_DATA
*>
fn AgeRule? age_rule(Allocator allocator, World* game_world, String scene)
{
	bool has_forces = false;
	bool forces = false;
	bool has_child = false;
	bool child = false;
	String current = scene;
	// a parent chain is one or two long in the game; four stops a loop
	for (usz depth = 0; depth < 4; depth++)
	{
		String rel = string::format(allocator, "%s/%s%s", SCENE_PARAM_FOLDER, current, SCENE_PARAM_SUFFIX);
		char[]? data = game_world.files.read(allocator, rel);
		if (catch data) return world::GAME_FILES~;
		byml::Dict*? param = byml::load_dict(allocator, data);
		if (catch param) return bytes::INVALID_DATA~;
		if (!has_forces)
		{
			if (try value = param.get("IsForceSwitchChildOrAdult"))
			{
				has_forces = true;
				forces = value.is_truthy();
			}
		}
		if (!has_child)
		{
			if (try value = param.get("IsChildWhenChangeBanc"))
			{
				has_child = true;
				child = value.is_truthy();
			}
		}
		String? parent_path = param.get_string("$parent");
		if (catch parent_path) break;
		String base = fs::basename(parent_path);
		String parent_suffix = ".game__banc__GameBancParam.gyml";
		if (!base.ends_with(parent_suffix)) break;
		current = base[:base.len - parent_suffix.len];
	}
	// a scene that doesn't say is a child scene (the child versions leave IsChildWhenChangeBanc out)
	if (has_forces && forces) return { .has_forced = true, .forced = !has_child || child ? CHILD : ADULT };
	return { .has_forced = false };
}

struct StartSpot
{
	String name;
	float[3] position;
	float facing_radians;
}

<* The scene's start spots (StartPos.byml: scene -> spot -> {Trans, Rot}), in the table's order. Zig: startSpots.
   @return? world::GAME_FILES, bytes::INVALID_DATA *>
fn StartSpot[]? start_spots(Allocator allocator, World* game_world, String scene)
{
	return spots_in(allocator, start_spot_table(allocator, game_world)!, scene);
}

<* Like start_spots, from a start spot table already read (the catalog reads it once for every scene). *>
fn StartSpot[] spots_in(Allocator allocator, byml::Dict* table, String scene) @local
{
	byml::Dict*? spots = table.get_dict(scene);
	if (catch spots) return {};
	List{StartSpot} out;
	out.init(allocator);
	foreach (entry : spots.entries)
	{
		byml::Dict*? spot = entry.value.as_dict();
		if (catch spot) continue;
		out.push({
			.name = entry.key,
			.position = vector(spot.get_array("Trans") ?? null),
			.facing_radians = vector(spot.get_array("Rot") ?? null)[1],
		});
	}
	return out.array_view();
}

fn byml::Dict*? start_spot_table(Allocator allocator, World* game_world) @local
{
	char[] file = game_world.read_zs(allocator, START_SPOT_TABLE)!.data;
	byml::Dict*? table = byml::load_dict(allocator, file);
	if (catch table) return bytes::INVALID_DATA~;
	return table;
}

fn float[3] vector(byml::Array* array) @local
{
	float[3] out = { 0, 0, 0 };
	if (array == null) return out;
	foreach (k, value : array.items)
	{
		if (k >= 3) break;
		out[k] = (float)(value.as_float() ?? 0);
	}
	return out;
}

fn StartSpot? find_spot(StartSpot[] spots, String name) @local
{
	foreach (spot : spots)
	{
		if (spot.name == name) return spot;
	}
	return NO_RUN~;
}

fn String spot_names(Allocator allocator, StartSpot[] spots) @local
{
	StringList names;
	names.init(allocator);
	foreach (spot : spots) names.push(spot.name.len > 0 ? spot.name : "(unnamed)");
	return join(allocator, names.array_view());
}

<* An EventSetting row (each event the game can start by name), as (row id, flow file). *>
struct EventRow
{
	String id;
	String flow;
}

<* Zig: eventRows. @return? world::GAME_FILES, bytes::INVALID_DATA *>
fn EventRow[]? event_rows(Allocator allocator, World* game_world)
{
	byml::Value[] rows = table_rows(allocator, game_world, "EventSetting")!;
	List{EventRow} out;
	out.init(allocator);
	foreach (row_value : rows)
	{
		byml::Dict*? row = row_value.as_dict();
		if (catch row) continue;
		String? id = row.get_string("__RowId");
		if (catch id) continue;
		String flow = fs::basename(row.get_string("FlowchartFileName") ?? "");
		out.push({ .id = id, .flow = before_dot(flow) });
	}
	return out.array_view();
}

<* `text` up to its first '.' (all of it without one). *>
fn String before_dot(String text) @local
{
	if (try dot = text.index_of_char('.')) return text[:dot];
	return text;
}

fn bool? boot_event_exists(Allocator allocator, World* game_world, String name) @local
{
	foreach (row : event_rows(allocator, game_world)!)
	{
		if (row.id == name) return true;
	}
	return false;
}

<* The rows of RSDB table `prefix` (e.g. "EventSetting" for RSDB/EventSetting.Product.111.rstbl.byml.zs). *>
fn byml::Value[]? table_rows(Allocator allocator, World* game_world, String prefix) @local
{
	String dotted = string::format(allocator, "%s.", prefix);
	String rel = game_world.find(allocator, "RSDB", dotted)!;
	char[] file = game_world.read_zs(allocator, rel)!.data;
	byml::Document? document = byml::load(allocator, file);
	if (catch document) return bytes::INVALID_DATA~;
	if (!document.has_root || document.root.kind != ARRAY) return bytes::INVALID_DATA~;
	return document.root.array.items.array_view();
}

<* The quests (RSDB Challenge rows, whose ids are paths: "Work/Challenge/DoorOfTime.game__challenge__Challenge.gyml"
   is quest DoorOfTime), in the table's order. Zig: questNames. @return? world::GAME_FILES, bytes::INVALID_DATA *>
fn String[]? quest_names(Allocator allocator, World* game_world)
{
	StringList out;
	out.init(allocator);
	foreach (row_value : table_rows(allocator, game_world, "Challenge")!)
	{
		byml::Dict*? row = row_value.as_dict();
		if (catch row) continue;
		String? id = row.get_string("__RowId");
		if (catch id) continue;
		out.push(before_dot(fs::basename(id)));
	}
	return out.array_view();
}

// ----------------------------------------------------------------------------------------------- names, values

fn char ascii_lower(char c) @local => c >= 'A' && c <= 'Z' ? c + 32 : c;

<* Zig std.ascii.eqlIgnoreCase. *>
fn bool equal_ignoring_case(String first, String second)
{
	if (first.len != second.len) return false;
	foreach (i, c : first)
	{
		if (ascii_lower(c) != ascii_lower(second[i])) return false;
	}
	return true;
}

<* Zig std.ascii.orderIgnoreCase as -1 / 0 / 1. *>
fn int order_ignoring_case(String first, String second)
{
	sz shorter = min(first.len, second.len);
	for (sz i = 0; i < shorter; i++)
	{
		char x = ascii_lower(first[i]);
		char y = ascii_lower(second[i]);
		if (x != y) return x < y ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

<* The Enum value named `name` (any letter case), as the game writes it. Zig: valueNamed (null -> NO_RUN). *>
fn String? value_named(byml::Value[] values, String name)
{
	foreach (value : values)
	{
		String? text = value.as_string();
		if (catch text) continue;
		if (equal_ignoring_case(text, name)) return text;
	}
	return NO_RUN~;
}

fn String join_value_names(Allocator allocator, byml::Value[] values) @local
{
	StringList names;
	names.init(allocator);
	foreach (value : values)
	{
		String? text = value.as_string();
		if (catch text) continue;
		names.push(text);
	}
	return join(allocator, names.array_view());
}

fn String wrong_kind(Allocator allocator, String name, gamedata::RowKind kind, String wanted) @local
{
	String what;
	switch (kind)
	{
		case BOOL: what = "true/false";
		case INT: what = "a whole number";
		case ENUM: what = "a quoted value name";
		default: what = "a kind of flag a test plan can't set";
	}
	return string::format(allocator, "[flags] %s takes %s, not %s", name, what, wanted);
}

fn String flag_value_text(Allocator allocator, testplan::FlagValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: return value.boolean ? "true" : "false";
		case INTEGER: return string::format(allocator, "%d", value.integer);
		case ENUM_VALUE: return value.enum_value;
	}
}

<*
 The item with key or name `name` (as the spoiler log shows it; any letter case). An item no check holds (not in the
 item table yet) is found by its key when the game has its Item_<key> actor, and added to the table. NO_SUCH_ITEM
 when there is none (Zig: null). Zig: findItem.
 @return? NO_SUCH_ITEM
*>
fn ItemId? find_item(Allocator allocator, World* game_world, String name)
{
	if (try id = game_world.items.lookup(name)) return id;
	for (sz i = 0; i < game_world.items.count(); i++)
	{
		ItemId id = (ItemId)i;
		if (equal_ignoring_case(game_world.items.name(id), name)) return id;
		if (equal_ignoring_case(game_world.item_name_by_id(allocator, id), name)) return id;
	}
	// the Archipelago item: made by the generator, not in the game (archipelago/archipelago_item; Debug builds only)
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (equal_ignoring_case(name, archipelago_item::ITEM_KEY) || equal_ignoring_case(name, archipelago_item::ITEM_NAME))
		{
			return game_world.items.intern(archipelago_item::ITEM_KEY);
		}
	$endif
	String actor = string::format(allocator, "Item_%s", name);
	if (game_world.actor_exists(actor)) return game_world.items.intern(name);
	return NO_SUCH_ITEM~;
}

fn bool is_listed(String[] list, String name) @local
{
	foreach (entry : list)
	{
		if (entry == name) return true;
	}
	return false;
}

<* `parts` joined with ", " (Zig std.mem.join(a, ", ", parts)). *>
fn String join(Allocator allocator, String[] parts) @local
{
	DString text;
	text.init(allocator);
	foreach (i, part : parts)
	{
		if (i > 0) text.append(", ");
		text.append(part);
	}
	return text.copy_str(allocator);
}

// --------------------------------------------------------------------------------------------- the opening edit

<*
 OpeningEvent with `start` just before its autosave (see the top of the file). Refused (NOT_AS_EXPECTED, message on
 `progress`) when it is empty or the opening already has a start added; INVALID_DATA when `data` isn't a readable
 flow. Zig: startAtSpawn.
 @return? patchset::NOT_AS_EXPECTED, bytes::INVALID_DATA
*>
fn SpawnResult? start_at_spawn(Allocator allocator, char[] data, OpeningStart start, Progress* progress)
{
	if (start.is_empty()) return progress.fail(patchset::NOT_AS_EXPECTED, "nothing to add to the opening")~;
	evfl::Document document = evfl::read(allocator, data)!;
	evfl::Flowchart* flowchart = flows::expect_flowchart(&document, "OpeningEvent", progress)!;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(ADDED_PREFIX)) return progress.fail(patchset::NOT_AS_EXPECTED, "a start is already in the opening")~;
	}

	// the one autosave, reached from one event: the opening's own last step, or the last start item (an added pouch
	// action, or a gift's sub flow call)
	ushort save;
	usz saves = 0;
	foreach (k, &event : flowchart.events)
	{
		if (flowchart.is_action(event, "GameSystemActor", "EventTriggerRequestAutoSave"))
		{
			save = (ushort)k;
			saves++;
		}
	}
	if (saves != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "expected one autosave in the opening, found %d", saves)~;
	ushort[] before = flowchart.predecessors(allocator, save);
	if (before.len != 1 || flowchart.events.get_ref(before[0]).next_ref() == null)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the opening's autosave is not reached by one event")~;
	}

	String warp_boot = start.has_warp ? start.warp.boot_event : "";

	// built from the autosave backwards: each new event leads to the one added before it
	ushort next = save;
	if (start.open_important_menu && !start.has_warp)
	{
		flows::ensure_system_actor(flowchart, allocator, "UISystemActor", OPENING_FLOW, progress)!;
		ushort[2] menu_call = flows::require_action(flowchart, allocator, "UISystemActor", "EventOpenPerformanceImportantMenu", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_MedallionsMenu", menu_call, next,
			evfl::container_from(allocator, { { "IsWaitEnd", evfl::bool_param(true) } })));
	}
	// the adult start: its start items move out of the introduction's end (faststart's give_at_start put them before
	// the autosave) into its own order; the ones with an item window come after the fade-in
	Run? items_run = NO_RUN~;
	if (start.has_in_place) items_run = named_run(flowchart, "RandoStartItem");
	if (start.has_in_place)
	{
		if (try gifts = named_run(flowchart, "RandoStartGift"))
		{
			*flowchart.events.get_ref(gifts.last).next_ref() = next;
			next = gifts.first;
		}
		flows::ensure_system_actor(flowchart, allocator, "UISystemActor", OPENING_FLOW, progress)!;
		ushort[2] fade_call = flows::require_action(flowchart, allocator, "UISystemActor", "EventEventFadeIn", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_FadeIn", fade_call, next, evfl::container_from(allocator, {
			{ "Length", evfl::int_param(1) },
			{ "IsWaitEnd", evfl::bool_param(true) },
		})));
		// a moment for the area around the new spot, as faststart's start_outside waits
		ushort[2] wait_call = flows::require_action(flowchart, allocator, "EventSystemActor", "EventWait", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_Wait", wait_call, next, evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "Frames", evfl::int_param(30) },
		})));
	}
	if (start.has_warp)
	{
		Warp warp = start.warp;
		ushort[2] change_call = flows::require_action(flowchart, allocator, "GameSystemActor", "EventReserveBancChange", progress)!;
		float[] position = alloc::new_array(allocator, float, 3);
		position[..] = warp.position[..];
		float[] rotation = alloc::new_array(allocator, float, 3);
		rotation[0] = 0;
		rotation[1] = warp.facing_degrees;
		rotation[2] = 0;
		List{evfl::Item} params;
		params.init(allocator);
		params.push({ "IsWaitEnd", evfl::bool_param(true) });
		params.push({ "NextBanc", evfl::string_param(warp.scene) });
		params.push({ "NextStartPos", evfl::string_param(warp.start_spot) });
		params.push({ "NextPosition", evfl::float_array_param(position) });
		params.push({ "NextStartRot", evfl::float_array_param(rotation) });
		params.push({ "FadePattern", evfl::int_param(warp.fade_pattern) });
		if (warp_boot.len > 0) params.push({ "BootEventName", evfl::string_param(warp_boot) });
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_Warp", change_call, next,
			evfl::container_from(allocator, params.array_view())));
		if (warp.has_childhood) next = set_flag(flowchart, allocator, "Age", CHILDHOOD_FLAG, warp.childhood, next, progress)!;
	}
	usz k = start.equip.len;
	while (k > 0)
	{
		k--;
		flows::ensure_system_actor(flowchart, allocator, "PouchSystemActor", OPENING_FLOW, progress)!;
		ushort[2] pouch_call = flows::require_action(flowchart, allocator, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent", progress)!;
		String name = string::format(allocator, "%s_Equip%d", ADDED_PREFIX, k);
		// as DoorOfTime:Event115 adds the Master Sword
		next = flowchart.add_event(allocator, evfl::make_action(name, pouch_call, next, evfl::container_from(allocator, {
			{ "Num", evfl::int_param(1) },
			{ "IsSetMessageTargetActorName", evfl::bool_param(true) },
			{ "Actor", evfl::string_param(start.equip[k]) },
			{ "IsEquipDIrect", evfl::bool_param(true) },
		})));
	}
	if (start.has_in_place)
	{
		InPlace place = start.in_place;
		// Link and Navi to the adult start's spot (before the sword: it is equipped where he stands)
		float[] link_position = alloc::new_array(allocator, float, 3);
		float[] navi_position = alloc::new_array(allocator, float, 3);
		for (usz i = 0; i < 3; i++)
		{
			link_position[i] = place.position[i];
			navi_position[i] = place.position[i] + NAVI_OFFSET[i];
		}
		ushort[2] navi_call = flows::require_action(flowchart, allocator, "Npc_Navi", "EventTriggerNaviWarpToTargetPosAndRot", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_Navi", navi_call, next, evfl::container_from(allocator, {
			{ "Position", evfl::float_array_param(navi_position) },
			{ "ClothWarpMode", evfl::int_param(-1) },
			{ "YAngle", evfl::float_param(place.facing_degrees) },
		})));
		ushort[2] link_call = flows::require_action(flowchart, allocator, "Player_Event", "EventPlayerWarpToTargetPosAndRot", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_Link", link_call, next, evfl::container_from(allocator, {
			{ "IsWaitEnd", evfl::bool_param(true) },
			{ "UseDemoWait", evfl::bool_param(true) },
			{ "YAngle", evfl::float_param(place.facing_degrees) },
			{ "Position", evfl::float_array_param(link_position) },
			{ "ASCommand", evfl::string_param("EvtWait") },
		})));
	}
	k = start.flags.len;
	while (k > 0)
	{
		k--;
		String suffix = string::format(allocator, "Flag%d", k);
		next = set_flag(flowchart, allocator, suffix, start.flags[k].name, start.flags[k].value, next, progress)!;
	}
	k = start.quest_steps.len;
	while (k > 0)
	{
		k--;
		ushort[2] step_call = flows::require_action(flowchart, allocator, "ChallengeSystemActor", "EventExecuteProgressChallengeStep", progress)!;
		String name = string::format(allocator, "%s_Quest%d", ADDED_PREFIX, k);
		next = flowchart.add_event(allocator, evfl::make_action(name, step_call, next, evfl::container_from(allocator, {
			{ "ChallengeName", evfl::string_param(start.quest_steps[k].quest) },
			{ "StepName", evfl::string_param(start.quest_steps[k].step) },
			{ "IsWaitEnd", evfl::bool_param(true) },
		})));
	}
	if (start.has_time_hour)
	{
		// the opening already has this actor (Event9 sets 6:00); the added call comes later, so it wins
		ushort[2] time_call = flows::require_action(flowchart, allocator, "EventWorldManagerController", "EventTrigger_SetTime", progress)!;
		next = flowchart.add_event(allocator, evfl::make_action(ADDED_PREFIX +++ "_Time", time_call, next, evfl::container_from(allocator, {
			{ "TimeHour", evfl::int_param((int)start.time_hour) },
		})));
	}
	if (start.has_in_place)
	{
		if (try items = items_run)
		{
			*flowchart.events.get_ref(items.last).next_ref() = next;
			next = items.first;
		}
		adult_in_place(allocator, flowchart, next, progress)!;
		return { .data = flows::write_back(allocator, &document, "OpeningEvent (adult start)", progress)! };
	}
	*flowchart.events.get_ref(before[0]).next_ref() = next;
	return { .data = flows::write_back(allocator, &document, "OpeningEvent (start)", progress)! };
}

<* A run of added events named <prefix>0, <prefix>1, ... (faststart's give_at_start chains them in that order). *>
struct Run @local
{
	ushort first;
	ushort last;
}

<* Zig std.fmt.parseInt(usize, text, 10) for the plain digit strings faststart writes (an optional '+', digits with
   single '_' between them); NO_RUN when it isn't one or overflows. *>
fn ulong? parse_count(String text) @local
{
	usz start = 0;
	if (text.len > 0 && text[0] == '+') start = 1;
	if (start >= text.len) return NO_RUN~;
	ulong value = 0;
	bool previous_underscore = true;
	for (usz i = start; i < text.len; i++)
	{
		char c = text[i];
		if (c == '_')
		{
			if (previous_underscore) return NO_RUN~;
			previous_underscore = true;
			continue;
		}
		if (c < '0' || c > '9') return NO_RUN~;
		previous_underscore = false;
		ulong digit = (ulong)(c - '0');
		if (value > (ULONG_MAX - digit) / 10) return NO_RUN~;
		value = value * 10 + digit;
	}
	if (previous_underscore) return NO_RUN~;
	return value;
}

fn Run? named_run(evfl::Flowchart* flowchart, String prefix) @local
{
	bool has_first = false;
	ushort first;
	bool has_last = false;
	ushort last;
	ulong last_number = 0;
	usz count = 0;
	foreach (i, event : flowchart.events)
	{
		if (!event.name.starts_with(prefix)) continue;
		ulong? number = parse_count(event.name[prefix.len..]);
		if (catch number) continue;
		count++;
		if (number == 0)
		{
			has_first = true;
			first = (ushort)i;
		}
		if (!has_last || number > last_number)
		{
			has_last = true;
			last = (ushort)i;
			last_number = number;
		}
	}
	if (count == 0 || !has_first || !has_last) return NO_RUN~;
	return { .first = first, .last = last };
}

<* The adult start in its own area (see "Starting Age: Adult"): the loading entry ends on its black loading screen
   close, and the introduction goes from its time step to `chain` (the adult start's steps up to the autosave). The
   introduction's other events stay in the file, unreached. *>
fn void? adult_in_place(Allocator allocator, evfl::Flowchart* flowchart, ushort chain, Progress* progress) @local
{
	evfl::EntryPoint*? loading = flowchart.entry_point("Opening_LoadingKokiriForest");
	if (catch loading) return progress.fail(patchset::NOT_AS_EXPECTED, "no Opening_LoadingKokiriForest entry")~;
	ushort close = only_reached(allocator, flowchart, loading.main_event, "UISystemActor", "EventLoadingFadeOut", "the loading screen close", progress)!;
	*flowchart.events.get_ref(close).next_ref() = evfl::NONE;

	evfl::EntryPoint*? intro = flowchart.entry_point("Opening_Introduction");
	if (catch intro) return progress.fail(patchset::NOT_AS_EXPECTED, "no Opening_Introduction entry")~;
	ushort time = only_reached(allocator, flowchart, intro.main_event, "EventWorldManagerController", "EventTrigger_SetTime", "the introduction's time step", progress)!;
	*flowchart.events.get_ref(time).next_ref() = chain;
}

<* The one action `actor`.`action` reached from `start` (`what` names it in the error). *>
fn ushort? only_reached(Allocator allocator, evfl::Flowchart* flowchart, ushort start, String actor, String action, String what, Progress* progress) @local
{
	bool[] reached = flowchart.reach(allocator, start);
	ushort found;
	usz count = 0;
	foreach (i, is_reached : reached)
	{
		if (is_reached && flowchart.is_action(flowchart.events.get_ref(i), actor, action))
		{
			found = (ushort)i;
			count++;
		}
	}
	if (count != 1) return progress.fail(patchset::NOT_AS_EXPECTED, "expected one %s in the opening, found %d", what, count)~;
	return found;
}

<* GameDataActor.EventTriggerSetGameDataBool {name = value} -> `then`. Returns the new event. *>
fn ushort? set_flag(evfl::Flowchart* flowchart, Allocator allocator, String suffix, String name, bool value, ushort then, Progress* progress) @local
{
	flows::ensure_system_actor(flowchart, allocator, "GameDataActor", OPENING_FLOW, progress)!;
	ushort[2] set_call = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	String event_name = string::format(allocator, "%s_%s", ADDED_PREFIX, suffix);
	return flowchart.add_event(allocator, evfl::make_action(event_name, set_call, then, evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(name) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::bool_param(value) },
	})));
}

// ---------------------------------------------------------------------------------------------------- catalog

struct CatalogScene
{
	String name;
	<* the age Link takes in it (`has_forced_age`), or none when he keeps the plan's *>
	bool has_forced_age;
	testplan::Age forced_age;
	StartSpot[] spots;
}

struct CatalogQuest
{
	String name;
	String[] steps;
}

struct CatalogItem
{
	<* as the spoiler log names it *>
	String name;
	String key;
}

enum CatalogFlagKind : char
{
	BOOLEAN,
	INTEGER,
	ENUMERATION,
}

<* A save flag a test plan can set ([flags]): true/false, a whole number, or one of an Enum's value names. *>
struct CatalogFlag
{
	String name;
	CatalogFlagKind kind;
	<* an Enum flag's value names, in order (empty for the others) *>
	String[] values;
}

<*
 The names a test plan can use, read from this game: the window's Test Seeds tab offers them in its pickers and
 `goggles_cli test-catalog` writes them out (write_catalog). Every string is a copy in memory from the allocator, so
 the catalog outlives the scanned game. Zig: Catalog (its nested types are CatalogScene, CatalogQuest, CatalogItem,
 CatalogFlag, CatalogFlagKind).
*>
struct Catalog
{
	CatalogScene[] scenes;
	<* boot_event candidates: every EventSetting row and its flow *>
	EventRow[] events;
	CatalogQuest[] quests;
	<* the cutscenes (Dm_ events) the game remembers as played *>
	EventRow[] cutscenes;
	String[] locations;
	CatalogItem[] items;
	<* sorted by name (settable_flags) *>
	CatalogFlag[] flags;
}

<* Zig: buildCatalog. @return? world::GAME_FILES, bytes::INVALID_DATA, patchset::NOT_AS_EXPECTED *>
fn Catalog? build_catalog(Allocator allocator, World* game_world)
{
	String[] scene_list = scene_names(allocator, game_world)!;
	byml::Dict* spot_table = start_spot_table(allocator, game_world)!;
	CatalogScene[] scenes = alloc::new_array(allocator, CatalogScene, scene_list.len);
	foreach (i, scene : scene_list)
	{
		StartSpot[] found = spots_in(allocator, spot_table, scene);
		StartSpot[] spots = alloc::new_array(allocator, StartSpot, found.len);
		foreach (j, spot : found)
		{
			spots[j] = spot;
			spots[j].name = spot.name.copy(allocator);
		}
		AgeRule rule = age_rule(allocator, game_world, scene)!;
		scenes[i] = { .name = scene.copy(allocator), .has_forced_age = rule.has_forced, .forced_age = rule.forced, .spots = spots };
	}

	EventRow[] found_events = event_rows(allocator, game_world)!;
	EventRow[] events = alloc::new_array(allocator, EventRow, found_events.len);
	foreach (i, row : found_events) events[i] = { .id = row.id.copy(allocator), .flow = row.flow.copy(allocator) };
	gamedata::GameDataPatcher* probe = gamedata::probe_of(game_world)!;
	List{CatalogQuest} quests;
	quests.init(allocator);
	foreach (quest : quest_names(allocator, game_world)!)
	{
		String enum_name = string::format(allocator, "%s%s", QUEST_ENUM_PREFIX, quest);
		byml::Value[]? values = probe.enum_value_names(enum_name);
		if (catch values) continue;
		StringList steps;
		steps.init(allocator);
		foreach (value : values)
		{
			String? text = value.as_string();
			if (catch text) continue;
			steps.push(text.copy(allocator));
		}
		quests.push({ .name = quest.copy(allocator), .steps = steps.array_view() });
	}

	// the game keeps a "played" flag for nearly every event; the Dm_ ones are its cutscenes
	List{EventRow} cutscenes;
	cutscenes.init(allocator);
	HashSet{String} listed;
	listed.init(allocator);
	foreach (row : events)
	{
		if (listed.contains(row.id) || !row.id.starts_with("Dm_")) continue;
		String flag = string::format(allocator, "%s%s", PLAYED_PREFIX, row.id);
		if (!is_bool_flag(probe, flag)) continue;
		listed.add(row.id);
		cutscenes.push(row);
	}

	String[] locations = alloc::new_array(allocator, String, game_world.locations.len());
	foreach (i, location : game_world.locations) locations[i] = location.name.copy(allocator);
	CatalogItem[] items = alloc::new_array(allocator, CatalogItem, game_world.items.count());
	foreach (i, &item : items)
	{
		ItemId id = (ItemId)i;
		*item = { .name = game_world.item_name_by_id(allocator, id).copy(allocator), .key = game_world.items.name(id).copy(allocator) };
	}
	return {
		.scenes = scenes,
		.events = events,
		.quests = quests.array_view(),
		.cutscenes = cutscenes.array_view(),
		.locations = locations,
		.items = items,
		.flags = settable_flags(allocator, game_world, events)!,
	};
}

<* The folders whose files name save flags (most flags are named in event flows; the rest in logic modules,
   sequences, AI schedules and the scenes' area files). Each Banc scene folder is read too. *>
const String[4] FLAG_NAME_FOLDERS @local = { "Event/EventFlow", "Logic", "Sequence", "Component/AIScheduleParam" };

alias NameSet @local = HashSet{String};

<*
 Every save flag a test plan can set, by name. Why read so many files: the save data keeps flags only by hash
 (murmur3), so names are found by hashing every name-like string in the game's files and keeping those the save data
 has, plus the names the game builds itself ("HavePlayedEvent.<event>", "IsGet.<actor>").

 Zig iterated its StringHashMap and sorted with an unstable sort by name, letter case ignored: the order differs from
 Zig's only for two flags whose names differ only in letter case (none in the game: the parity harness counts them).
*>
fn CatalogFlag[]? settable_flags(Allocator allocator, World* game_world, EventRow[] events) @local
{
	gamedata::GameDataPatcher* probe = gamedata::probe_of(game_world)!;
	NameSet candidates;
	candidates.init(allocator);
	defer candidates.free();
	DynamicArenaAllocator scratch;
	scratch.init(game_world.gpa, 1024 * 1024);
	defer scratch.free();

	StringList folders;
	folders.init(allocator);
	foreach (folder : FLAG_NAME_FOLDERS) folders.push(folder);
	String[] scene_folders = game_world.files.list_dir(allocator, "Banc") ?? {};
	foreach (scene : scene_folders) folders.push(string::format(allocator, "Banc/%s", scene));
	// "Group.<scene>.Field" names (DungeonInfo.ForestTemple.SmallKeyNum): the game builds them for every scene, so
	// each group and field seen in a file is tried with every scene
	NameSet scene_patterns;
	scene_patterns.init(allocator);
	defer scene_patterns.free();

	foreach (folder : folders)
	{
		// the listing in `allocator`, each file's data in `scratch` (reset for every file)
		String[]? kept = game_world.files.list_dir(allocator, folder);
		if (catch kept) continue;
		foreach (name : kept)
		{
			if (!name.ends_with(".zs")) continue;
			scratch.reset();
			String rel = string::format(&scratch, "%s/%s", folder, name);
			char[]? data = game_world.read_zs(&scratch, rel).data;
			if (catch data) continue;
			collect_name_like_strings(allocator, data, &candidates, &scene_patterns, probe);
		}
	}
	// a field no file writes out in full (DungeonInfo.<scene>.SmallKeyNum) isn't found: the Test Seeds tab and
	// [flags] still take any name typed in
	char[256] buffer;
	foreach (pattern : scene_patterns.values(allocator))
	{
		sz dot = pattern.index_of_char('.')!!;
		foreach (scene : scene_folders)
		{
			String group = pattern[:dot];
			String field = pattern[dot + 1..];
			usz length = group.len + 1 + scene.len + 1 + field.len;
			if (length > buffer.len) continue;
			usz at = 0;
			buffer[at:group.len] = group[..];
			at += group.len;
			buffer[at++] = '.';
			buffer[at:scene.len] = scene[..];
			at += scene.len;
			buffer[at++] = '.';
			buffer[at:field.len] = field[..];
			add_candidate(allocator, &candidates, probe, (String)buffer[:length]);
		}
	}
	foreach (row : events) add_candidate(allocator, &candidates, probe, string::format(allocator, "%s%s", PLAYED_PREFIX, row.id));
	foreach (actor : game_world.actor_packs.values(allocator))
	{
		add_candidate(allocator, &candidates, probe, string::format(allocator, "IsGet.%s", actor));
	}

	List{CatalogFlag} flags;
	flags.init(allocator);
	foreach (name : candidates.values(allocator))
	{
		gamedata::RowKind? row_kind = probe.flag_kind(name);
		if (catch row_kind) continue;
		CatalogFlagKind kind;
		switch (row_kind)
		{
			case BOOL: kind = BOOLEAN;
			case INT: kind = INTEGER;
			case ENUM: kind = ENUMERATION;
			default: continue;
		}
		StringList values;
		values.init(allocator);
		if (kind == ENUMERATION)
		{
			foreach (value : probe.enum_value_names(name) ?? {})
			{
				String? text = value.as_string();
				if (catch text) continue;
				values.push(text.copy(allocator));
			}
		}
		flags.push({ .name = name, .kind = kind, .values = values.array_view() });
	}
	CatalogFlag[] sorted = flags.array_view();
	sort::quicksort(sorted, &compare_flags);
	return sorted;
}

fn int compare_flags(CatalogFlag first, CatalogFlag second) @local => order_ignoring_case(first.name, second.name);

fn bool is_name_character(char c) @local
{
	return (c >= '0' && c <= '9') || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c == '.' || c == '$' || c == '-';
}

<* Adds every run of name characters (letters, digits, '_', '.', '$', '-') in `data` that the save data knows as a
   settable flag. Names are copied with `allocator`. A run "Group.Middle.Field" also adds "Group.Field" to
   `scene_patterns` (see settable_flags). *>
fn void collect_name_like_strings(Allocator allocator, char[] data, NameSet* candidates, NameSet* scene_patterns, gamedata::GameDataPatcher* probe) @local
{
	usz start = 0;
	for (usz i = 0; i <= data.len; i++)
	{
		bool in_name = i < data.len && is_name_character(data[i]);
		if (in_name) continue;
		String run = (String)data[start:i - start];
		start = i + 1;
		if (run.len < 4 || run.len > 120) continue;
		sz dots = 0;
		sz first = 0;
		sz last = 0;
		foreach (k, c : run)
		{
			if (c != '.') continue;
			if (dots == 0) first = k;
			last = k;
			dots++;
		}
		if (dots == 2 && first > 0 && last + 1 < run.len)
		{
			// (Zig printed it into a 128-byte buffer; a run of at most 120 characters always fits)
			@pool()
			{
				String pattern = string::format(tmem, "%s.%s", run[:first], run[last + 1..]);
				if (!scene_patterns.contains(pattern)) scene_patterns.add(pattern.copy(allocator));
			};
		}
		if (candidates.contains(run)) continue;
		add_candidate(allocator, candidates, probe, run);
	}
}

fn void add_candidate(Allocator allocator, NameSet* candidates, gamedata::GameDataPatcher* probe, String name) @local
{
	gamedata::RowKind? kind = probe.flag_kind(name);
	if (catch kind) return;
	if (kind != BOOL && kind != INT && kind != ENUM) return;
	if (candidates.contains(name)) return;
	candidates.add(name.copy(allocator));
}

<*
 Writes the names a test plan can use into `out_folder`: scenes.txt, start_spots.txt, boot_events.txt, quests.txt,
 cutscenes.txt, locations.txt, items.txt and flags.txt. Returns the files written. Zig's `fs` parameter is gone
 (core/fs is plain functions); a folder or file that can't be written gives world::GAME_FILES. Zig: writeCatalog.
 @return? world::GAME_FILES, bytes::INVALID_DATA, patchset::NOT_AS_EXPECTED
*>
fn String[]? write_catalog(Allocator allocator, World* game_world, String out_folder)
{
	if (catch fs::make_path(out_folder)) return world::GAME_FILES~;
	StringList written;
	written.init(allocator);
	String header = "# Made by goggles_cli test-catalog from this game. Names for test plans (test_plans/TEMPLATE.test.toml).\n";
	Catalog catalog = build_catalog(allocator, game_world)!;
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# scene    age (\"either\": Link keeps the age the plan gives)    start spots\n\n");
		foreach (scene : catalog.scenes)
		{
			text.appendf("%s    %s    %d\n", scene.name, scene.has_forced_age ? age_name(scene.forced_age) : "either", scene.spots.len);
		}
		write_catalog_file(allocator, out_folder, "scenes.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# [scene]  start_spot    position [x, y, z]    facing (degrees)\n");
		foreach (scene : catalog.scenes)
		{
			if (scene.spots.len == 0) continue;
			text.appendf("\n[%s]\n", scene.name);
			foreach (spot : scene.spots)
			{
				text.append(spot.name.len > 0 ? spot.name : "(unnamed: use its position)");
				text.append("    [");
				overlay_settings::append_zig_f32_decimal(&text, spot.position[0], 3);
				text.append(", ");
				overlay_settings::append_zig_f32_decimal(&text, spot.position[1], 3);
				text.append(", ");
				overlay_settings::append_zig_f32_decimal(&text, spot.position[2], 3);
				text.append("]    ");
				overlay_settings::append_zig_f32_decimal(&text, radians_to_degrees(spot.facing_radians), 1);
				text.append("\n");
			}
		}
		write_catalog_file(allocator, out_folder, "start_spots.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# boot_event    the event flow it is in\n\n");
		foreach (row : catalog.events) text.appendf("%s    %s\n", row.id, row.flow);
		write_catalog_file(allocator, out_folder, "boot_events.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# [quests] quest = \"step\": a quest and its steps, in order\n\n");
		foreach (quest : catalog.quests) text.appendf("%s    %s\n", quest.name, join(allocator, quest.steps));
		write_catalog_file(allocator, out_folder, "quests.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# [cutscenes] seen / unseen: the cutscenes (Dm_ events) the game remembers as played\n");
		text.append("# (most other events in boot_events.txt have a played flag too and can be listed the same way)\n\n");
		foreach (row : catalog.cutscenes) text.appendf("%s    %s\n", row.id, row.flow);
		write_catalog_file(allocator, out_folder, "cutscenes.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# [place] \"location\" = \"item\": every location (whether it is shuffled depends on the settings)\n\n");
		foreach (name : catalog.locations) text.appendf("%s\n", name);
		write_catalog_file(allocator, out_folder, "locations.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# item name (for [place] and [start] items)    its key (also accepted)\n\n");
		foreach (item : catalog.items) text.appendf("%s    %s\n", item.name, item.key);
		write_catalog_file(allocator, out_folder, "items.txt", text.str_view(), &written)!;
	}
	{
		DString text;
		text.init(allocator);
		text.append(header);
		text.append("# [flags] \"flag\" = value: the save flags whose names were found in the game's files\n");
		text.append("# flag    true/false, a whole number, or one of the listed value names\n\n");
		foreach (flag : catalog.flags)
		{
			switch (flag.kind)
			{
				case BOOLEAN: text.appendf("%s    true/false\n", flag.name);
				case INTEGER: text.appendf("%s    a whole number\n", flag.name);
				case ENUMERATION: text.appendf("%s    %s\n", flag.name, join(allocator, flag.values));
			}
		}
		write_catalog_file(allocator, out_folder, "flags.txt", text.str_view(), &written)!;
	}
	return written.array_view();
}

fn void? write_catalog_file(Allocator allocator, String folder, String name, String text, StringList* written) @local
{
	String path = fs::join(allocator, folder, name);
	if (catch fs::write_all(path, text)) return world::GAME_FILES~;
	written.push(path);
}
