// The Archipelago "mailbox" of a slot's seed (docs/ARCHIPELAGO.md, step 7): how an item another player sends reaches
// the running game. OotrR's design (src/oot_rando/patching/ap_mailbox.py, MIT; tested in-game there), written here in
// C3 on this generator's own flow, GameData and AINB code.
//
// The game reads none of its files again while it runs, so the only signal from outside is a GameData Bool the
// window writes in the game's memory (platform/game_memory). For each item other players can send this slot (known
// when the seed is made: the room's slot data lists them), a *record* with a key of its own:
//   - RandoAP.Recv.<key>: the window's signal for this item;
//   - RandoAP.Got.<key>: saved, set once the game has handed the item over. The window reads it to know what the game
//     already has: a save loaded from before gets again only what it lacks;
// and one shared RandoAP.Pending, set by the window after a Recv. The seed adds:
//   - the flags (all saved Bools, false at the start);
//   - in Event/EventFlow/Dm_SY_GetInEvent: an entry point RandoAP_<key> per record, handing the item over as the
//     game's own item gets do, then setting its Got; and RandoAP_Dispatch, which goes through the records, and for the
//     one whose Recv is set clears it and, if its Got is still false, calls its entry;
//   - an EventSetting row for RandoAP_Dispatch (so it can be requested by name) and its GameAnalyzedEventInfo row (the
//     flows it calls);
//   - in Sequence/MainUpdate.module.ainb (run every frame): a watcher that, while RandoAP.Pending is set, requests
//     RandoAP_Dispatch and clears Pending. Seven nodes, whatever the number of records. OotrR hangs them under the
//     root; this code can't add a child to a node, so the root's first child is wrapped in a new Simultaneous that
//     runs it and the watcher (the Bronze Scale's way of adding a check, generator/bronze_scale);
//   - the goal: RandoAP.Goal, set in Defeat_Ganon right after its "Complete" challenge step (Ganon's death, before the
//     ending), read from memory by the window (no save follows the ending).
//
// How each item is handed over (OotrR's styles): the game's item get with Link's pose
// (Dm_SY_GetInEvent:GetInEvent_NotTurn_NotNpc with the item's chest actor, the one shown held up); junk (rupees,
// ammo, hearts) added silently with the pick-up window, as a pickup lying in the world; an Ocarina or a song added and
// its get text shown (GetPouchContent:DisplayGetByActorName), never held up (OotrR: an ocarina held up crashed); a
// progressive item the tier above the highest owned (progressive_flows.branch_event).
//
// Not tested in-game yet.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::mailbox @feat(GOGGLES_ARCHIPELAGO);
import goggles::formats::evfl, goggles::formats::byml, goggles::formats::ainb;
import goggles::game::world, goggles::logic::logic, goggles::logic::progressive;
import goggles::generator::patchset, goggles::generator::flows, goggles::generator::gamedata;
import goggles::generator::progressive_flows, goggles::generator::pickups, goggles::generator::fill;
import goggles::generator::patches;
import goggles::core::progress, goggles::core::bytes;
import std::hash::fnv64a, std::collections::list, std::collections::map;

const String SIGNAL_FLAG = "RandoAP.Pending";
const String RECEIVED_PREFIX = "RandoAP.Recv.";
const String GOT_PREFIX = "RandoAP.Got.";
const String GOAL_FLAG = "RandoAP.Goal";
const String ENTRY_PREFIX = "RandoAP_";
const String DISPATCH_ENTRY = "RandoAP_Dispatch";

const String GET_FLOW = "Dm_SY_GetInEvent";
const String GET_FLOW_PATH = "Event/EventFlow/Dm_SY_GetInEvent.bfevfl.zs";
const String GET_ENTRY = "GetInEvent_NotTurn_NotNpc";
const String DISPLAY_FLOW = "GetPouchContent";
const String DISPLAY_ENTRY = "DisplayGetByActorName";
const String MAIN_UPDATE_PATH = "Sequence/MainUpdate.module.ainb";
const String MAIN_UPDATE_COMMAND = "Root";
const String GOAL_FLOW = "Defeat_Ganon";
const String GOAL_FLOW_PATH = "Event/EventFlow/Defeat_Ganon.bfevfl.zs";
<* Defeat_Ganon's "Complete" step of the Defeat_Ganon challenge: Ganon's death, before the ending. *>
const String GOAL_EVENT = "Event37";
<* An EventSetting row of an event the game starts without an actor (OotrR's template). *>
const String TEMPLATE_SETTING_ROW = "CrumblingGanonCastle_Arrive";
<* A GameAnalyzedEventInfo row of an event the sequence requests, with no recorded camera (OotrR's template). *>
const String TEMPLATE_INFO_ROW = "NaviLockOnHint";

<* The cases of the game's Bool query (dump: Npc_Pierre_CallOcarina): 0 true, 1 false. *>
const uint CASE_TRUE = 0;
const uint CASE_FALSE = 1;

<* The key of the item found by player `player` at location `location_id` of theirs: 12 hex digits. *>
fn String record_key(Allocator allocator, int player, long location_id)
{
	ulong hash = (ulong)fnv64a::hash(string::tformat("%d|%d", player, location_id));
	return string::format(allocator, "%012x", hash & 0xFFFF_FFFF_FFFF);
}

fn String received_flag(Allocator allocator, String key) => string::format(allocator, "%s%s", RECEIVED_PREFIX, key);
fn String got_flag(Allocator allocator, String key) => string::format(allocator, "%s%s", GOT_PREFIX, key);
fn String entry_name(Allocator allocator, String key) => string::format(allocator, "%s%s", ENTRY_PREFIX, key);

<*
 Adds the mailbox for `records` (the items other players can send this slot) to the seed. Faults: NOT_AS_EXPECTED (a
 game file not laid out as expected; the message says which), and the patch set's.
*>
fn void? build(World* game_world, PatchSet* patches, PickupCloner* cloner, Plan* plan, patches::RemoteItem[] records,
	Progress* progress)
{
	add_flags(game_world, patches, records, progress)!;
	patches.end_step();
	add_hand_overs(game_world, patches, cloner, plan, records, progress)!;
	patches.end_step();
	add_event_rows(game_world, patches, progress)!;
	patches.end_step();
	add_watcher(patches, progress)!;
	patches.end_step();
	add_goal_flag(patches, progress)!;
	patches.end_step();
	progress.log("Archipelago: the game can receive %d items from other players, and marks the goal", records.len);
}

<* The flags: Pending, the goal, and each record's Recv and Got (saved Bools, false at the start). *>
fn void? add_flags(World* game_world, PatchSet* patches, patches::RemoteItem[] records, Progress* progress) @local
{
	Allocator a = patches.allocator;
	String rel = game_world.find(a, "GameData", "GameDataList")!;
	patchset::Latest original = patches.read(rel)!;
	GameDataPatcher save_data = gamedata::patcher_init(a, rel, original.data, original.dictionary, progress)!;
	String[] shared = { SIGNAL_FLAG, GOAL_FLAG };
	foreach (name : shared) add_flag(&save_data, name, progress)!;
	foreach (record : records)
	{
		add_flag(&save_data, received_flag(a, record.key), progress)!;
		add_flag(&save_data, got_flag(a, record.key), progress)!;
	}
	save_data.finish(patches)!;
}

fn void? add_flag(GameDataPatcher* save_data, String name, Progress* progress) @local
{
	if (!save_data.add_saved_bool(name, false)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: the save data already has %s", name)~;
	}
}

<* How a record's item is handed over (module comment). *>
enum HandOverStyle : char
{
	GET,
	PICKUP,
	DISPLAY,
	PROGRESSIVE,
}

<* The calls the hand-overs use, found (or added) in the flow. *>
struct FlowCalls @local
{
	ushort[2] is_bool;
	ushort[2] set_bool;
	ushort[2] add_to_pouch;
	ushort[2] pick_up_window;
}

<* Every record's entry point and RandoAP_Dispatch, in Dm_SY_GetInEvent. *>
fn void? add_hand_overs(World* game_world, PatchSet* patches, PickupCloner* cloner, Plan* plan,
	patches::RemoteItem[] records, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest original = patches.read(GET_FLOW_PATH)!;
	evfl::Document document = flows::read_flow(a, original.data, GET_FLOW, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, GET_FLOW, progress)!;
	if (catch flowchart.entry_point(GET_ENTRY))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: %s has no %s entry", GET_FLOW, GET_ENTRY)~;
	}
	if (@ok(flowchart.entry_point(DISPATCH_ENTRY)))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: %s already has the mailbox", GET_FLOW)~;
	}
	FlowCalls calls = {
		.is_bool = flows::require_query(flowchart, a, "GameDataActor", "EventQueryIsGameDataBool", progress)!,
		.set_bool = flows::require_action(flowchart, a, "GameDataActor", "EventTriggerSetGameDataBool", progress)!,
		.add_to_pouch = flows::require_action(flowchart, a, "PouchSystemActor", "EventTriggerAddOrRemovePouchContent", progress)!,
		.pick_up_window = flows::require_action(flowchart, a, "UISystemActor", "EventTriggerRequestOpenPickUpWindow", progress)!,
	};
	foreach (record : records) add_hand_over(a, game_world, cloner, plan, flowchart, calls, record, progress)!;

	// the dispatcher: the first record's check comes first; each leads to the next record's when its Recv is false
	ushort following = evfl::NONE;
	for (usz place = records.len; place > 0; place--)
	{
		patches::RemoteItem record = records[place - 1];
		String name = entry_name(a, record.key);
		ushort give = flowchart.add_event(a, evfl::make_sub_flow(string::format(a, "%s_DispatchGive", name), "", name,
			evfl::NONE, null));
		ushort held = bool_switch(a, flowchart, calls.is_bool, string::format(a, "%s_DispatchGot", name),
			got_flag(a, record.key), evfl::NONE, give);
		ushort clear = flowchart.add_event(a, evfl::make_action(string::format(a, "%s_DispatchClear", name), calls.set_bool,
			held, set_bool_params(a, received_flag(a, record.key), false)));
		following = bool_switch(a, flowchart, calls.is_bool, string::format(a, "%s_DispatchRecv", name),
			received_flag(a, record.key), clear, following);
	}
	EntryPoint dispatch = evfl::new_entry_point(DISPATCH_ENTRY);
	dispatch.main_event = following;
	flowchart.entry_points.push(dispatch);
	// every entry's sub-flow call list, as the game's files keep them
	flows::list_all_reached_calls(a, flowchart);
	char[] written = flows::write_back(a, &document, "Archipelago mailbox", progress)!;
	patches.emit_zs(GET_FLOW_PATH, original, written)!;
}

<* One record's entry point RandoAP_<key>: the hand-over, then Got = true. *>
fn void? add_hand_over(Allocator a, World* game_world, PickupCloner* cloner, Plan* plan, Flowchart* flowchart,
	FlowCalls calls, patches::RemoteItem record, Progress* progress) @local
{
	String name = entry_name(a, record.key);
	String item_key = game_world.items.name(record.item);
	ushort got = flowchart.add_event(a, evfl::make_action(string::format(a, "%s_Got", name), calls.set_bool, evfl::NONE,
		set_bool_params(a, got_flag(a, record.key), true)));
	ushort first;
	Chain* chain = game_world.chain_of_progressive_item(item_key);
	switch (style_of(game_world, a, item_key))
	{
		case PROGRESSIVE:
			String[] tier_actors = alloc::alloc_array(a, String, chain.tiers.len);
			foreach (t, tier : chain.tiers)
			{
				String actor = game_world.actor_for(a, tier.key, EVENT);
				if (!actor.ptr) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: no actor for %s", tier.key)~;
				// held up: an Ocarina gets the display actor chests use (a worn one crashed: patches progressive_tier_actors)
				String worn_base = world::worn_equipment_base(tier.key);
				if (worn_base.ptr) actor = pickups::or_else(cloner.chest_display_actor(worn_base)!, actor);
				tier_actors[t] = actor;
			}
			first = flowchart.add_event(a, evfl::make_sub_flow(name, "", GET_ENTRY, got, get_params(a, tier_actors[0])));
			progressive_flows::branch_event(a, flowchart, first, "ActorName", { .chain = chain, .tier_actors = tier_actors },
				GET_FLOW_PATH, progress)!;
		case PICKUP:
			String actor = game_world.actor_for(a, item_key, CHEST);
			if (!actor.ptr) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: no actor for %s", item_key)~;
			ushort window = flowchart.add_event(a, evfl::make_action(string::format(a, "%s_Show", name), calls.pick_up_window,
				got, evfl::container_from(a, { { "ActorName", evfl::string_param(actor) } })));
			first = flowchart.add_event(a, evfl::make_action(name, calls.add_to_pouch, window, pouch_add_params(a, actor, false)));
		case DISPLAY:
			String actor = game_world.actor_for(a, item_key, EVENT);
			if (!actor.ptr) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: no actor for %s", item_key)~;
			ushort show = flowchart.add_event(a, evfl::make_sub_flow(string::format(a, "%s_Show", name), DISPLAY_FLOW,
				DISPLAY_ENTRY, got, evfl::container_from(a, { { "ActorName", evfl::string_param(actor) } })));
			first = flowchart.add_event(a, evfl::make_action(name, calls.add_to_pouch, show, pouch_add_params(a, actor, true)));
		case GET:
			String actor = held_up_actor(a, game_world, plan, cloner, item_key, progress)!;
			first = flowchart.add_event(a, evfl::make_sub_flow(name, "", GET_ENTRY, got, get_params(a, actor)));
	}
	EntryPoint entry = evfl::new_entry_point(name);
	entry.main_event = first;
	flowchart.entry_points.push(entry);
}

<*
 The actor item `item_key` is held up as: the one a chest drops (patches chest_shown_actor_of: a Weird Egg is the egg,
 not the Cucco; a song with Songs Anywhere its chest copy).
*>
fn String? held_up_actor(Allocator a, World* game_world, Plan* plan, PickupCloner* cloner, String item_key,
	Progress* progress) @local
{
	String key = world::handed_out_key(item_key);
	String chest_actor = game_world.actor_for(a, key, CHEST);
	if (!chest_actor.ptr) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: no actor for %s", key)~;
	if (chest_actor.starts_with("Item_Melody_") && plan.st.is(SHUFFLE_SONGS, "anywhere"))
	{
		return pickups::or_else(cloner.song_chest_actor(chest_actor)!, chest_actor);
	}
	return chest_actor;
}

<* How item `item_key` is handed over (module comment). *>
fn HandOverStyle style_of(World* game_world, Allocator allocator, String item_key)
{
	if (game_world.chain_of_progressive_item(item_key) != null) return PROGRESSIVE;
	if (world::is_junk_name(item_key)) return PICKUP;
	String event_actor = game_world.actor_for(allocator, item_key, EVENT);
	if (event_actor.starts_with("Item_Melody_") || event_actor.starts_with("Item_Ocarina")
		|| event_actor.starts_with("Pouch_Ocarina")) return DISPLAY;
	return GET;
}

<* The item get's parameters (OotrR: the Deku Tree's gift calls it so). *>
fn evfl::Container* get_params(Allocator allocator, String actor) @local
{
	return evfl::container_from(allocator, {
		{ "ActorName", evfl::string_param(actor) },
		{ "IsNpcEventStarter", evfl::bool_param(false) },
	});
}

<* A silent pouch add of one `actor` (as a chest adds; `name_in_text`: the get text that follows names it). *>
fn evfl::Container* pouch_add_params(Allocator allocator, String actor, bool name_in_text) @local
{
	return evfl::container_from(allocator, {
		{ "Num", evfl::int_param(1) },
		{ "IsEquipDIrect", evfl::bool_param(false) },
		{ "IsSetMessageTargetActorName", evfl::bool_param(name_in_text) },
		{ "Actor", evfl::string_param(actor) },
		{ "IsGetEvent", evfl::bool_param(false) },
	});
}

fn evfl::Container* set_bool_params(Allocator allocator, String flag, bool value) @local
{
	return evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(flag) },
		{ "Index", evfl::int_param(-1) },
		{ "Value", evfl::bool_param(value) },
	});
}

<* A switch on Bool `flag`: `when_true` or `when_false`. *>
fn ushort bool_switch(Allocator allocator, Flowchart* flowchart, ushort[2] query, String name, String flag,
	ushort when_true, ushort when_false) @local
{
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = CASE_TRUE, .event = when_true });
	cases.push({ .value = CASE_FALSE, .event = when_false });
	return flowchart.add_event(allocator, {
		.name = name,
		.kind = SWITCH,
		.switch_event = {
			.actor = query[0],
			.query = query[1],
			.cases = cases,
			.params = evfl::container_from(allocator, {
				{ "GameDataName", evfl::string_param(flag) },
				{ "Index", evfl::int_param(-1) },
			}),
		},
	});
}

// ------------------------------------------------------------------------------------------- the event rows

<* An RSDB table's rows (the file's first array), as read and parsed. *>
struct Rows @local
{
	String rel;
	patchset::Latest original;
	byml::Document document;
	byml::Array* rows;
}

fn Rows? read_rows(Allocator a, World* game_world, PatchSet* patches, String prefix, Progress* progress) @local
{
	String[]? names = game_world.files.list_dir(a, "RSDB");
	if (catch names) return world::GAME_FILES~;
	foreach (name : names)
	{
		if (!name.starts_with(prefix) || name.len <= prefix.len || name[prefix.len] != '.') continue;
		Rows table = { .rel = string::format(a, "RSDB/%s", name) };
		table.original = patches.read(table.rel)!;
		table.document = byml::load(a, table.original.data)!;
		if (!table.document.has_root) return bytes::INVALID_DATA~;
		switch (table.document.root.kind)
		{
			case ARRAY:
				table.rows = table.document.root.array;
			case DICT:
				foreach (e : table.document.root.dict.entries)
				{
					if (e.value.kind == ARRAY)
					{
						table.rows = e.value.array;
						break;
					}
				}
			default:
				break;
		}
		if (!table.rows) return bytes::INVALID_DATA~;
		return table;
	}
	return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: the game has no %s table", prefix)~;
}

fn byml::Dict* row_with_id(byml::Array* rows, String id) @local
{
	foreach (row_value : rows.items)
	{
		if (try row = row_value.as_dict())
		{
			if ((row.get_string("__RowId") ?? "") == id) return row;
		}
	}
	return null;
}

<* Inserts `row`, keeping the rows sorted by __RowId (as the game's are; pickups_rows insert_sorted). *>
fn void insert_sorted(byml::Array* rows, byml::Dict* row, String id) @local
{
	sz insert_at = rows.items.len();
	foreach (index, row_value : rows.items)
	{
		String row_id = "";
		if (try existing = row_value.as_dict()) row_id = existing.get_string("__RowId") ?? "";
		if (row_id.compare_to(id) >= 0)
		{
			insert_at = index;
			break;
		}
	}
	rows.items.insert_at(insert_at, byml::dict_value(row));
}

fn void? write_rows(Allocator a, PatchSet* patches, Rows* table) @local
{
	char[] out = byml::dump(a, &table.document.root, table.document.version, table.document.big_endian)!;
	patches.emit_zs(table.rel, table.original, out)!;
}

<*
 RandoAP_Dispatch's EventSetting row (a copy of the template's, playing Dm_SY_GetInEvent:RandoAP_Dispatch, without
 the template's effects) and its GameAnalyzedEventInfo row: the template's, listing every flow the dispatcher can end
 up calling (the game loads them before the event starts).
*>
fn void? add_event_rows(World* game_world, PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	Rows settings = read_rows(a, game_world, patches, "EventSetting", progress)!;
	byml::Dict* setting_template = row_with_id(settings.rows, TEMPLATE_SETTING_ROW);
	if (!setting_template || row_with_id(settings.rows, DISPATCH_ENTRY))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: the EventSetting table is not as expected")~;
	}
	byml::Dict* setting = byml::dict_value(setting_template).clone(a).dict;
	setting.remove("EventEffectSetting");
	setting.put("__RowId", byml::string_value(DISPATCH_ENTRY));
	setting.put("FlowchartFileName", byml::string_value(string::format(a, "Work/Event/EventFlow/%s.evfc", GET_FLOW)));
	setting.put("EntryPointName", byml::string_value(DISPATCH_ENTRY));
	insert_sorted(settings.rows, setting, DISPATCH_ENTRY);
	write_rows(a, patches, &settings)!;

	Rows info = read_rows(a, game_world, patches, "GameAnalyzedEventInfo", progress)!;
	byml::Dict* info_template = row_with_id(info.rows, TEMPLATE_INFO_ROW);
	if (!info_template || row_with_id(info.rows, DISPATCH_ENTRY))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: the GameAnalyzedEventInfo table is not as expected")~;
	}
	byml::Dict* analyzed = byml::dict_value(info_template).clone(a).dict;
	analyzed.put("__RowId", byml::string_value(DISPATCH_ENTRY));
	analyzed.remove("SubFlowList");
	analyzed.remove("ChildEventList");
	String[] called = flows_called_from(a, patches, GET_FLOW, DISPATCH_ENTRY, progress)!;
	if (called.len > 0)
	{
		byml::Array* listed = analyzed.ensure_array("SubFlowList");
		foreach (flow : called) listed.append(byml::string_value(flow));
	}
	insert_sorted(info.rows, analyzed, DISPATCH_ENTRY);
	write_rows(a, patches, &info)!;
}

<* A flow file's path from its name. *>
fn String flow_path(Allocator a, String flow) => string::format(a, "Event/EventFlow/%s.bfevfl.zs", flow);

struct Call @local
{
	String flow;
	String entry;
}

<*
 Every other flow entry `flow`:`entry` can end up calling, through any number of calls, each flow once (sorted as the
 game's lists are, by name ignoring case). The seed's versions of the flows are read (the mailbox's own flow
 included). OotrR's event_info closure.
*>
fn String[]? flows_called_from(Allocator a, PatchSet* patches, String flow, String entry, Progress* progress) @local
{
	List{Call} to_visit;
	to_visit.init(a);
	List{Call} visited;
	visited.init(a);
	List{String} found;
	found.init(a);
	HashMap{String, evfl::Flowchart*} charts;
	charts.init(a);
	to_visit.push({ flow, entry });
	while (to_visit.len() > 0)
	{
		Call call = to_visit.pop()!!;
		bool seen = false;
		foreach (earlier : visited)
		{
			if (earlier.flow == call.flow && earlier.entry == call.entry) seen = true;
		}
		if (seen) continue;
		visited.push(call);
		evfl::Flowchart* chart;
		if (try known = charts.get(call.flow))
		{
			chart = known;
		}
		else
		{
			patchset::Latest file = patches.read(flow_path(a, call.flow))!;
			evfl::Document document = flows::read_flow(a, file.data, call.flow, progress)!;
			chart = flows::expect_flowchart(&document, call.flow, progress)!;
			charts.set(call.flow, chart);
		}
		evfl::EntryPoint*? start = chart.entry_point(call.entry);
		if (catch start) continue; // a call into an entry the flow doesn't have does nothing
		foreach (next_call : calls_of_entry(a, chart, start))
		{
			Call target = { next_call.flow.len > 0 ? next_call.flow : call.flow, next_call.entry };
			if (target.flow != flow && !flows::contains(found.array_view(), target.flow)) found.push(target.flow);
			to_visit.push(target);
		}
	}
	String[] sorted = found.array_view();
	// sorted by name, case ignored (OotrR: sorted(flows, key=str.lower))
	for (usz i = 1; i < sorted.len; i++)
	{
		for (usz j = i; j > 0 && lower_less(sorted[j], sorted[j - 1]); j--) @swap(sorted[j], sorted[j - 1]);
	}
	return sorted;
}

fn bool lower_less(String left, String right) @local
{
	usz shorter = (usz)min(left.len, right.len);
	for (usz i = 0; i < shorter; i++)
	{
		char l = left[i].to_lower();
		char r = right[i].to_lower();
		if (l != r) return l < r;
	}
	return left.len < right.len;
}

<* The calls the events of `entry` reach make (flow "" for the same flowchart). *>
fn Call[] calls_of_entry(Allocator a, evfl::Flowchart* chart, evfl::EntryPoint* entry) @local
{
	List{Call} calls;
	calls.init(a);
	if (entry.main_event == evfl::NONE) return calls.array_view();
	usz count = (usz)chart.events.len();
	bool[] reached = alloc::new_array(a, bool, (sz)count);
	evfl::EventIndexList to_visit;
	to_visit.init(a);
	to_visit.push(entry.main_event);
	while (to_visit.len() > 0)
	{
		ushort index = to_visit.pop()!!;
		if (index == evfl::NONE || index >= count || reached[index]) continue;
		reached[index] = true;
		evfl::Event* event = chart.events.get_ref(index);
		if (event.kind == SUB_FLOW) calls.push({ event.sub_flow.flowchart, event.sub_flow.entry_point });
		if (event.kind == SUB_FLOW_SWITCH) calls.push({ event.sub_flow_switch.flowchart, event.sub_flow_switch.entry_point });
		event.targets(&to_visit, a);
	}
	return calls.array_view();
}

// ------------------------------------------------------------------------------------------- the watcher

<* The watcher's nodes: the wrapper, then the six of OotrR's watcher. *>
const usz WATCHER_NODES = 7;

<*
 MainUpdate with the watcher: while RandoAP.Pending is set, request RandoAP_Dispatch and clear Pending (module
 comment). The root's first child is wrapped in a Simultaneous that runs it and the watcher.
*>
fn void? add_watcher(PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest original = patches.read(MAIN_UPDATE_PATH)!;
	char[]? watched = main_update_with_watcher(a, original.data);
	if (catch failure = watched)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: %s is not as expected", MAIN_UPDATE_PATH)~;
	}
	patches.emit(MAIN_UPDATE_PATH, original.data, watched, original.dictionary, false)!;
}

<*
 MainUpdate `data` with the watcher, allocated with `allocator`. Refuses (bytes::INVALID_DATA) a file whose command
 doesn't start at a Simultaneous with children, or that can't take new nodes.

 @return? bytes::INVALID_DATA
*>
fn char[]? main_update_with_watcher(Allocator allocator, char[] data)
{
	if (!ainb::can_append_nodes(data)) return bytes::INVALID_DATA~;
	ushort root = ainb::command_root_node(data, MAIN_UPDATE_COMMAND)!;
	if (ainb::node_type(data, root)! != ainb::NODE_TYPE_SIMULTANEOUS) return bytes::INVALID_DATA~;
	ainb::Plug[] children = ainb::node_plugs(allocator, data, root, ainb::PLUG_KIND_CHILD)!;
	if (children.len == 0) return bytes::INVALID_DATA~;
	ushort first = (ushort)ainb::node_count(data)!;
	ushort wrapper = first;
	ushort query = first + 1;
	ushort selector = first + 2;
	ushort both = first + 3;
	ushort request = first + 4;
	ushort clear = first + 5;
	ushort idle = first + 6;
	NewNode[WATCHER_NODES] nodes;
	// runs the root's first child, as before, and the watcher
	nodes[0] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = (ushort)children[0].target_node, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = selector, .name = "" },
		},
		.guid = watcher_guid(0),
	};
	nodes[1] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "SeqQueryGetNonStructGameDataBool",
		.flags = ainb::NODE_FLAG_QUERY,
		.properties = { { .type = BOOL, .name = "OutputOnlyOnEnter" } },
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = (uint)-1 },
			{ .type = BOOL, .name = "IsDirect", .flags = ainb::CONSTANT_INPUT_CHANGED, .value = 1 },
			{ .type = STRING, .name = "GameDataFullName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = SIGNAL_FLAG },
		},
		.outputs = { { .type = BOOL, .name = "Value", .read = true } },
		.guid = watcher_guid(1),
	};
	nodes[2] = {
		.node_type = ainb::NODE_TYPE_BOOL_SELECTOR,
		.properties = {
			{ .type = INT, .name = "CalculateTiming" },
			{ .type = BOOL, .name = "ChildFrameSync" },
			{ .type = BOOL, .name = "InputValue" },
			{ .type = BOOL, .name = "IsNoSelectWhenChildBusy" },
		},
		.inputs = { { .type = BOOL, .name = "Input", .linked = true, .source_node = query, .source_output = 0 } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_GENERIC, .target_node = query, .name = "Input" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = both, .name = "True" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = idle, .name = "False" },
		},
		.queries = { query },
		.guid = watcher_guid(2),
	};
	nodes[3] = {
		.node_type = ainb::NODE_TYPE_SIMULTANEOUS,
		.properties = { { .type = INT, .name = "EndPolicy" }, { .type = INT, .name = "ResultPolicy" } },
		.plugs = {
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = request, .name = "" },
			{ .kind = ainb::PLUG_KIND_CHILD, .target_node = clear, .name = "" },
		},
		.guid = watcher_guid(3),
	};
	nodes[4] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "SeqOneShotRequestEvent",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = {
			{ .type = BOOL, .name = "IsBancParamValue", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT },
			{ .type = STRING, .name = "EventName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = DISPATCH_ENTRY },
		},
		.guid = watcher_guid(4),
	};
	nodes[5] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "SeqOneShotSetNonStructGameDataBool",
		.properties = { { .type = BOOL, .name = "ExecuteEveryFrame" } },
		.inputs = {
			{ .type = INT, .name = "GameDataIndex", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT, .value = (uint)-1 },
			{ .type = BOOL, .name = "Value", .flags = ainb::CONSTANT_INPUT_AT_DEFAULT },
			{ .type = STRING, .name = "GameDataFullName", .flags = ainb::CONSTANT_INPUT_CHANGED, .text = SIGNAL_FLAG },
		},
		.guid = watcher_guid(5),
	};
	nodes[6] = {
		.node_type = ainb::NODE_TYPE_USER_DEFINED,
		.type_name = "SeqExecuteGenericDummyAction",
		.guid = watcher_guid(6),
	};
	char[] watched = ainb::append_nodes(allocator, data, &nodes)!;
	ainb::set_plug_target_at(watched, root, ainb::PLUG_KIND_CHILD, 0, wrapper)!;
	return watched;
}

<* Added node `place`'s GUID: "GOTArchipelago", a zero, then its place + 1 (fixed: a seed's files are the same each time). *>
fn char[16] watcher_guid(usz place) @local
{
	char[16] guid = { 0x47, 0x4F, 0x54, 0x41, 0x72, 0x63, 0x68, 0x69, 0x70, 0x65, 0x6C, 0x61, 0x67, 0x6F, 0x00, 0x00 };
	guid[15] = (char)(place + 1);
	return guid;
}

// ------------------------------------------------------------------------------------------- the goal

<* Defeat_Ganon sets RandoAP.Goal right after Ganon's death (GOAL_EVENT), before the ending goes on. *>
fn void? add_goal_flag(PatchSet* patches, Progress* progress) @local
{
	Allocator a = patches.allocator;
	patchset::Latest original = patches.read(GOAL_FLOW_PATH)!;
	evfl::Document document = flows::read_flow(a, original.data, GOAL_FLOW, progress)!;
	Flowchart* flowchart = flows::expect_flowchart(&document, GOAL_FLOW, progress)!;
	ushort? step = flowchart.event_by_name(GOAL_EVENT);
	if (catch step) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: %s has no %s", GOAL_FLOW, GOAL_EVENT)~;
	evfl::Event* complete = flowchart.events.get_ref(step);
	if (complete.kind != ACTION) return progress.fail(patchset::NOT_AS_EXPECTED, "Archipelago: %s's %s is not an action", GOAL_FLOW, GOAL_EVENT)~;
	flows::ensure_system_actor(flowchart, a, "GameDataActor", GOAL_FLOW_PATH, progress)!;
	ushort[2] set_bool = flows::require_action(flowchart, a, "GameDataActor", "EventTriggerSetGameDataBool", progress)!;
	// (the list may have grown: the event is found again)
	complete = flowchart.events.get_ref(step);
	ushort after = complete.action.next;
	ushort mark = flowchart.add_event(a, evfl::make_action("RandoAP_Goal", set_bool, after, set_bool_params(a, GOAL_FLAG, true)));
	flowchart.events.get_ref(step).action.next = mark;
	char[] written = flows::write_back(a, &document, "Archipelago goal", progress)!;
	patches.emit_zs(GOAL_FLOW_PATH, original, written)!;
}
