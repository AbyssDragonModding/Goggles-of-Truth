// Skip NPC Dialogs (0.8.0 feature, temporary until it joins Skip Cutscenes): characters' long story talks that only
// talk count as already heard on a new save, so the character goes straight to the short line. Translated from
// src/generator/npcdialogs.zig (frozen Zig reference 0.8.9).
//
// How the game does it: a character's flow asks GameDataActor.EventQueryIsGameDataBool
// {GameDataName = HaveTalked_Special.<flow>_<event>} before a long talk. Case 0 (heard; the game's bool queries
// answer 0 for true, DoorOfTime:Event41) goes to the short line; case 1 plays the long talk, which ends by setting
// that flag (DoorOfTime:Event40). Saria in Kokiri Forest, for example, has one for each stage of the Deku Tree quest.
//
// Which flags are set: every one whose long-talk branches (all the switches that read it, in every Npc_ flow) only
// talk. Each branch is followed from its case 1 until it sets the flag (or ends); it may talk, animate, turn, move
// the camera, wait, set other HaveTalked flags and call the shared talk helpers (SAFE_SUB_FLOWS) or another entry
// of its own flow (followed too). Anything else in it makes the flag unsafe and it keeps playing: an item or pouch
// change, a quest step, any other save flag, a scene change or a cutscene, or a call to another flow.
//
// The flags are found from the game's own flows on every seed with the setting, so they follow the game's files.
//
// Memory: pass an arena (or `tmem` inside a `@pool()`): the flows read and the lists made are never freed piece by
// piece, and the returned flag names point into that memory.
module goggles::generator::npcdialogs;
import goggles::formats::evfl, goggles::formats::zstd;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::gamedata;
import std::collections::list, std::collections::map, std::sort;

const String FLOW_FOLDER @local = "Event/EventFlow";
const String NPC_FLOW_PREFIX @local = "Npc_";
const String FLOW_SUFFIX @local = ".bfevfl.zs";
const String HEARD_PREFIX @local = "HaveTalked_Special.";
const String HEARD_QUERY @local = "EventQueryIsGameDataBool";
const String SET_BOOL_ACTION @local = "EventTriggerSetGameDataBool";
const String GAME_DATA_ACTOR @local = "GameDataActor";
<* the long talk's "not heard yet" case *>
const uint CASE_NOT_HEARD = 1;
<* shared helpers a talk calls that only set up the talk (camera, Navi, the character turning to Link) *>
const String[4] SAFE_SUB_FLOWS @local = { "NaviEventCommon", "InitTalk", "Common_Camera_Pln", "NpcCommon_Camera" };
<* actors whose every action changes what the player owns or where the story is *>
const String[2] UNSAFE_ACTORS @local = { "PouchSystemActor", "ChallengeSystemActor" };
<* actions that change the scene or play a cutscene *>
const String[2] UNSAFE_ACTIONS @local = { "EventReserveBancChange", "EventTransition" };
<* a long branch that long is not a talk (and stops a broken flow from running on) *>
const usz MAX_BRANCH_EVENTS @local = 400;

<* heard flag -> still safe (false once any of its branches isn't only a talk). Zig: StringHashMap(bool). *>
alias Verdicts = HashMap{String, bool};

<*
 The HaveTalked_Special flags a new save sets with Skip NPC Dialogs, sorted by their bytes, each once. A flow this
 reader can't read has no flags for us. GAME_FILES when the flow folder can't be listed. Zig: heardFlags.

 @return? world::GAME_FILES
*>
fn String[]? heard_flags(Allocator allocator, World* game_world)
{
	Verdicts verdicts;
	verdicts.init(allocator);
	String[]? names = game_world.files.list_dir(allocator, FLOW_FOLDER);
	if (catch failure = names)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return world::GAME_FILES~;
	}
	foreach (name : names)
	{
		if (!name.starts_with(NPC_FLOW_PREFIX) || !name.ends_with(FLOW_SUFFIX)) continue;
		String rel = string::format(allocator, "%s/%s", FLOW_FOLDER, name);
		zstd::Decompressed file = game_world.read_zs(allocator, rel)!;
		evfl::Document? document = evfl::read(allocator, file.data);
		if (catch document) continue; // a flow this reader can't read has no flags for us
		if (document.flowchart == null) continue;
		judge_flow(allocator, document.flowchart, &verdicts);
	}
	List{String} out;
	out.init(allocator);
	verdicts.@each(; String flag, bool safe)
	{
		if (safe) out.push(flag);
	};
	String[] flags = out.array_view();
	sort::quicksort(flags, &compare_bytes);
	return flags;
}

fn int compare_bytes(String first, String second) @local
{
	usz shorter = first.len < second.len ? first.len : second.len;
	for (usz i = 0; i < shorter; i++)
	{
		if (first[i] != second[i]) return first[i] < second[i] ? -1 : 1;
	}
	if (first.len == second.len) return 0;
	return first.len < second.len ? -1 : 1;
}

<* Records in `verdicts`, for each heard-flag switch in `flowchart`, whether its long talk only talks. Zig: judgeFlow. *>
fn void judge_flow(Allocator allocator, Flowchart* flowchart, Verdicts* verdicts)
{
	foreach (&event : flowchart.events)
	{
		if (event.kind != SWITCH) continue;
		String? query = flowchart.query_name(event);
		if (catch query) continue;
		if (query != HEARD_QUERY) continue;
		Container* params = event.switch_event.params;
		if (params == null) continue;
		String? flag = params.get_string("GameDataName");
		if (catch flag) continue;
		if (!flag.starts_with(HEARD_PREFIX)) continue;
		bool has_long_talk = false;
		ushort long_talk;
		foreach (switch_case : event.switch_event.cases)
		{
			if (switch_case.value == CASE_NOT_HEARD)
			{
				has_long_talk = true;
				long_talk = switch_case.event;
			}
		}
		bool safe = has_long_talk ? only_talks(allocator, flowchart, long_talk, flag) : false;
		if (try earlier = verdicts.get(flag))
		{
			verdicts.set(flag, earlier && safe);
		}
		else
		{
			verdicts.set(flag, safe);
		}
	}
}

<* True when `name` is one of `names`. *>
fn bool is_one_of(String[] names, String name) @local
{
	foreach (entry : names) if (entry == name) return true;
	return false;
}

<* Does everything reached from `start` until `flag` is set only talk (see the top of the file)? Zig: onlyTalks. *>
fn bool only_talks(Allocator allocator, Flowchart* flowchart, ushort start, String flag) @local
{
	bool[] seen = alloc::new_array(allocator, bool, flowchart.events.len());
	evfl::EventIndexList stack;
	stack.init(allocator);
	stack.push(start);
	usz visited = 0;
	String[4] safe_sub_flows = SAFE_SUB_FLOWS;
	String[2] unsafe_actors = UNSAFE_ACTORS;
	String[2] unsafe_actions = UNSAFE_ACTIONS;
	while (try ushort index = stack.pop())
	{
		if (index == evfl::NONE) continue;
		if (index >= flowchart.events.len()) return false;
		if (seen[index]) continue;
		seen[index] = true;
		visited++;
		if (visited > MAX_BRANCH_EVENTS) return false;
		Event* event = flowchart.events.get_ref(index);
		switch (event.kind)
		{
			case ACTION:
				evfl::ActionEvent action = event.action;
				String actor = flowchart.actors[action.actor].name;
				String? name = flowchart.action_name(event);
				if (catch name) return false;
				String target = action.params ? action.params.get_string("GameDataName") ?? "" : "";
				if (actor == GAME_DATA_ACTOR)
				{
					// the talk's own end, or another heard flag: fine; any other save flag changes the game
					if (target == flag) continue;
					if (!target.starts_with(HEARD_PREFIX) || !name.starts_with(SET_BOOL_ACTION)) return false;
				}
				if (is_one_of(&unsafe_actors, actor)) return false;
				if (is_one_of(&unsafe_actions, name)) return false;
				stack.push(action.next);
			case SWITCH:
				foreach (switch_case : event.switch_event.cases) stack.push(switch_case.event);
			case FORK:
				foreach (branch : event.fork.forks) stack.push(branch);
				stack.push(event.fork.join);
			case JOIN:
				stack.push(event.join.next);
			case SUB_FLOW:
				evfl::SubFlowEvent call = event.sub_flow;
				if (call.flowchart.len == 0 || call.flowchart == flowchart.name)
				{
					// another entry of this flow: it is part of the talk
					EntryPoint*? entry = flowchart.entry_point(call.entry_point);
					if (catch entry) return false;
					stack.push(entry.main_event);
				}
				else if (!is_one_of(&safe_sub_flows, call.flowchart))
				{
					return false;
				}
				stack.push(call.next);
			case SUB_FLOW_SWITCH:
			case RETURN:
				// a call that branches on what it returns, or a return: not a plain talk
				return false;
		}
	}
	return true;
}

<*
 The save-data changes: each heard flag the save data has as a Bool, set. Allocated with `allocator`. The faults are
 the save-data probe's (reading GameData/GameDataList). Zig: changes.
*>
fn Change[]? changes(Allocator allocator, World* game_world, String[] flags)
{
	GameDataPatcher* probe = gamedata::probe_of(game_world)!;
	List{Change} out;
	out.init(allocator);
	foreach (flag : flags)
	{
		if (try kind = probe.flag_kind(flag))
		{
			if (kind == BOOL) out.push(gamedata::bool_change(flag));
		}
	}
	return out.array_view();
}
