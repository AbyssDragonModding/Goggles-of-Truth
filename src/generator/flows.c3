// Helpers shared by the event-flow patches (faststart, qol, storyskip, hints, npcrewards, ...).
// Zig: src/generator/flows.zig.
//
// Every helper that can refuse a flow records a human-readable message on the `Progress` it is given and returns
// patchset::NOT_AS_EXPECTED, so a patch step can write `flows::require_action(fc, a, "X", "Y", progress)!` and let
// its caller decide whether that stops the seed or only skips the setting. The message texts are Zig's.
//
// Memory: like evfl itself, nothing here is freed piece by piece. Pass the step's scratch allocator (or a
// `file_arena()` from the patch set) as `allocator`; strings passed in (actor, action and query names) are stored in
// the flow as they are, so they must outlive the document (string literals do).
module goggles::generator::flows;
import goggles::formats::evfl, goggles::core::progress, goggles::generator::patchset;

// ---------------------------------------------------------------------------------------------- name lists

<* True when `name` is one of `names` (compared by bytes). *>
fn bool contains(String[] names, String name) => @ok(index_of(names, name));

<*
 Index of the first entry of `names` equal to `name` (compared by bytes), or evfl::NOT_FOUND.
 Zig: indexOf (null when missing).

 @return? evfl::NOT_FOUND
*>
fn usz? index_of(String[] names, String name)
{
	foreach (index, entry : names)
	{
		if (entry == name) return (usz)index;
	}
	return evfl::NOT_FOUND~;
}

// ------------------------------------------------------------------------------------------- finding things

<*
 The document's flowchart, which must be named `name`; NOT_AS_EXPECTED ("<name> flowchart not found") when the
 document is a timeline or its flowchart has another name. Zig: expectFlowchart.

 @return? patchset::NOT_AS_EXPECTED
*>
fn Flowchart*? expect_flowchart(Document* document, String name, Progress* progress)
{
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null || flowchart.name != name)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s flowchart not found", name)~;
	}
	return flowchart;
}

<* True when every (name, value) of `wanted` is a parameter of `params` with a loosely equal value
   (`Param.loose_equals`). No wanted parameters always match, even without parameters (`params` null).
   Zig: paramsMatch. *>
fn bool params_match(Container* params, Item[] wanted)
{
	if (wanted.len == 0) return true;
	if (params == null) return false;
	foreach (wanted_item : wanted)
	{
		if (!params.is(wanted_item.name, wanted_item.value)) return false;
	}
	return true;
}

<*
 The index of the one action event `actor`.`action` whose parameters include `wanted` (see params_match);
 NOT_AS_EXPECTED ("expected one <actor>.<action>, found <n>") when there are none or several. Zig: findOneAction.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort? find_one_action(Flowchart* flowchart, String actor, String action, Item[] wanted, Progress* progress)
{
	ushort found_index;
	usz match_count = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != ACTION || !flowchart.is_action(event, actor, action)) continue;
		if (!params_match(event.action.params, wanted)) continue;
		found_index = (ushort)event_index;
		match_count++;
	}
	if (match_count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "expected one %s.%s, found %d", actor, action, match_count)~;
	}
	return found_index;
}

<*
 (actor index, action index) of `actor`.`action`, adding the action to the actor when it is missing;
 NOT_AS_EXPECTED ("actor <actor> not in <flowchart>") when the flow has no such actor. Zig: requireAction.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort[2]? require_action(Flowchart* flowchart, Allocator allocator, String actor, String action, Progress* progress)
{
	if (try ushort[2] indices = flowchart.action_index(allocator, actor, action)) return indices;
	return progress.fail(patchset::NOT_AS_EXPECTED, "actor %s not in %s", actor, flowchart.name)~;
}

<*
 Like require_action, for a query: (actor index, query index), adding the query when it is missing.
 Zig: requireQuery.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort[2]? require_query(Flowchart* flowchart, Allocator allocator, String actor, String query, Progress* progress)
{
	if (try ushort[2] indices = flowchart.query_index(allocator, actor, query)) return indices;
	return progress.fail(patchset::NOT_AS_EXPECTED, "actor %s not in %s", actor, flowchart.name)~;
}

// --------------------------------------------------------------------------------------------- system actors

<* The first actor whose name ends in "SystemActor" and has no secondary name, or NOT_FOUND. *>
fn ushort? any_system_actor(Flowchart* flowchart) @local
{
	foreach (actor_index, actor : flowchart.actors)
	{
		if (actor.name.ends_with("SystemActor") && actor.secondary_name.len == 0) return (ushort)actor_index;
	}
	return evfl::NOT_FOUND~;
}

<*
 Adds system actor `name` (PouchSystemActor, GameDataActor, ...) to a flow that doesn't use it yet, with a copy of
 the parameters of a system actor the flow already has: GameSystemActor, else EventSystemActor, else GameDataActor,
 else the first "...SystemActor". Why model it on another: a system actor's parameters are the flow's own
 placeholders, the same for every system actor in a flow. Nothing happens when `name` is already there.
 NOT_AS_EXPECTED ("<rel> has no system actor to model <name> on") when the flow has none. Zig: ensureSystemActor.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? ensure_system_actor(Flowchart* flowchart, Allocator allocator, String name, String rel, Progress* progress)
{
	if (@ok(flowchart.find_actor(name))) return;
	ushort? template_index = flowchart.find_actor("GameSystemActor") ?? flowchart.find_actor("EventSystemActor")
		?? flowchart.find_actor("GameDataActor") ?? any_system_actor(flowchart);
	if (catch template_index)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no system actor to model %s on", rel, name)~;
	}
	Container* template_params = flowchart.actors[template_index].params;
	Actor added = evfl::new_actor(name);
	added.params = template_params ? template_params.clone(allocator) : evfl::new_container(allocator);
	if (!flowchart.actors.is_initialized()) flowchart.actors.init(allocator, initial_capacity: 0);
	flowchart.actors.push(added);
}

// ------------------------------------------------------------------------------------------ sub flow lists

<* Appends `event_index` to an entry point's sub flow list (initializing the list with `allocator` first). *>
fn void add_sub_flow_event(EntryPoint* entry, Allocator allocator, ushort event_index) @local
{
	if (!entry.sub_flow_events.is_initialized()) entry.sub_flow_events.init(allocator, initial_capacity: 0);
	entry.sub_flow_events.push(event_index);
}

<*
 An entry point lists the sub flow calls it reaches; a missing one hung the game (Clawshot round 13). Adds each of
 `added` (event indices, usually just-added sub flow calls) to every entry point that now reaches it and doesn't list
 it yet. Zig: listReachedCalls.
*>
fn void list_reached_calls(Allocator allocator, Flowchart* flowchart, ushort[] added)
{
	foreach (&entry : flowchart.entry_points)
	{
		bool[] reached = flowchart.reach(allocator, entry.main_event);
		defer alloc::free(allocator, reached);
		foreach (event_index : added)
		{
			if (event_index < reached.len && reached[event_index] && !entry.has_sub_flow_event(event_index))
			{
				add_sub_flow_event(entry, allocator, event_index);
			}
		}
	}
}

<* Like list_reached_calls, for every sub flow call (and sub flow switch) an entry point reaches, added in event
   order. Zig: listAllReachedCalls. *>
fn void list_all_reached_calls(Allocator allocator, Flowchart* flowchart)
{
	foreach (&entry : flowchart.entry_points)
	{
		bool[] reached = flowchart.reach(allocator, entry.main_event);
		defer alloc::free(allocator, reached);
		foreach (event_index, is_reached : reached)
		{
			if (!is_reached) continue;
			EventKind kind = flowchart.events[event_index].kind;
			if ((kind == SUB_FLOW || kind == SUB_FLOW_SWITCH) && !entry.has_sub_flow_event((ushort)event_index))
			{
				add_sub_flow_event(entry, allocator, (ushort)event_index);
			}
		}
	}
}

// ------------------------------------------------------------------------------------------ reading, writing

<*
 Parses a decompressed flow; a file that doesn't parse is NOT_AS_EXPECTED ("<what> is not a readable event flow").
 Strings point into `data`, which must outlive the document. Zig: readFlow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn Document? read_flow(Allocator allocator, char[] data, String what, Progress* progress)
{
	if (try Document document = evfl::read(allocator, data)) return document;
	return progress.fail(patchset::NOT_AS_EXPECTED, "%s is not a readable event flow", what)~;
}

<*
 The bytes of the changed document, checked to read back (evfl::write_checked), allocated with `allocator`; a flow
 that doesn't is NOT_AS_EXPECTED ("<what>: the written flow does not read back as the changed flow"). Zig: writeBack.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? write_back(Allocator allocator, Document* document, String what, Progress* progress)
{
	if (try char[] written = evfl::write_checked(allocator, document)) return written;
	return progress.fail(patchset::NOT_AS_EXPECTED, "%s: the written flow does not read back as the changed flow", what)~;
}
