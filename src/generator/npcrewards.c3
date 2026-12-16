// Character gifts and minigames show and name the item they really give. Translated from
// src/generator/npcrewards.zig (frozen Zig reference 0.8.9); the tables are in npc_tables.c3.
//
// Models. A few gift flows show the reward with an actor of their own before handing it over (the hand-over itself
// already gets the shuffled item through the location's event_refs): the Lost Woods target scrub's bullet bags,
// Darunia's Goron Bracelet, Biggoron's sword and Zelda's letter. All are created by the event, so the actor's name in
// the flow's actor table decides the model: it is renamed to the actor a chest would show for the placed item. Their
// animations live in event files named after the original actor, so a renamed actor doesn't play them; none of those
// calls waits for its end, so the scene goes on, with the item where it is bound. Two actors renamed to the same item
// get different instance names (the engine tells event actors apart by name and instance name).
//
// Text. The lines that announce or describe a reward name it in highlight colour ("I'll give you a bigger
// {Deku-seed bag}!"); the phrase, with its lead-in ("a bigger", "an extremely rare"), becomes "the {item}". The game's
// two English archives have the same bytes for every one of these lines. A line that would get too long gets a line
// break before the item. Locations that keep their vanilla item keep their text.
//
// Every emitted file, log line and failure message is Zig's byte for byte (test/generator/npcrewards_test.c3).
// Memory: everything lives in the step's scratch memory (patches.allocator) or, for one language archive at a time,
// in a file arena; nothing is freed piece by piece.
module goggles::generator::npcrewards;
import goggles::formats::evfl, goggles::formats::sarc, goggles::formats::msbt;
import goggles::game::world;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::generator::fill, goggles::generator::patchset, goggles::generator::flows;
import goggles::generator::progressive_flows, goggles::generator::npc_tables;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::sort;

<* A gift scene's reward actor. Zig: Display. *>
struct Display
{
	String location;
	String flow;
	String actor;
	<* The scene shows its reward with the "important item" display (EventOpenPerformanceImportantMenu) instead of
	   the normal item window. That display only knows the vanilla item's model (test report, DIGREWARD1: the Deku
	   Tree handed over the Megaton Hammer but the display showed the Kokiri Emerald), so for another item it is
	   replaced by the normal item window for the item the scene really gives. *>
	bool shows_important_item_display;
}

<* A reward line to rewrite. Zig: Line. *>
struct Line
{
	String location;
	<* message file (EventFlowMsg/<file>.msbt) *>
	String file;
	String label;
	String old;
	String new;
}

<* highlight colour on / off (as the game's own lines) *>
const String HIGHLIGHT_ON @local = "\x0e\x00\x00\x03\x00\x02\x00\x00\x00";
const String HIGHLIGHT_OFF @local = "\x0e\x00\x00\x03\x00\x02\x00\xff\xff";
const String PAGE @local = "\x0e\x00\x00\x04\x00\x00\x00";
const String ITEM_MARKER @local = "\x01";
const usz LINE_WIDTH @local = 50;

// ------------------------------------------------------------------------------------------------ byte search

<* The last index of `needle` in `haystack`, or NOT_FOUND. Zig: std.mem.lastIndexOf. *>
fn usz? last_index_of(char[] haystack, String needle) @local
{
	if (needle.len > haystack.len) return evfl::NOT_FOUND~;
	usz at = haystack.len - needle.len + 1;
	while (at > 0)
	{
		at--;
		if ((String)haystack[at:needle.len] == needle) return at;
	}
	return evfl::NOT_FOUND~;
}

<* The first index at or after `start` of `needle` in `haystack`, or NOT_FOUND. Zig: std.mem.indexOfPos. *>
fn usz? index_of_from(char[] haystack, usz start, String needle) @local
{
	if (needle.len > haystack.len) return evfl::NOT_FOUND~;
	for (usz at = start; at + needle.len <= haystack.len; at++)
	{
		if ((String)haystack[at:needle.len] == needle) return at;
	}
	return evfl::NOT_FOUND~;
}

<* How many non-overlapping times `needle` occurs in `haystack`. Zig: std.mem.count. *>
fn usz count_occurrences(char[] haystack, String needle) @local
{
	usz found = 0;
	usz at = 0;
	while (at + needle.len <= haystack.len)
	{
		if ((String)haystack[at:needle.len] == needle)
		{
			found++;
			at += needle.len;
		}
		else
		{
			at++;
		}
	}
	return found;
}

<* `haystack` with every non-overlapping `needle` (left to right) replaced by `replacement`, allocated with
   `allocator`. Zig: std.mem.replaceOwned. *>
fn char[] replace_all(Allocator allocator, char[] haystack, String needle, char[] replacement) @local
{
	List{char} out;
	out.init(allocator);
	usz at = 0;
	while (at < haystack.len)
	{
		if (at + needle.len <= haystack.len && (String)haystack[at:needle.len] == needle)
		{
			out.push_all(replacement);
			at += needle.len;
		}
		else
		{
			out.push(haystack[at]);
			at++;
		}
	}
	return out.array_view();
}

// ------------------------------------------------------------------------------------------------ line text

<* Characters shown in `segment` (tags left out; UTF-8 lead bytes only). Zig: visibleLen. *>
fn usz visible_len(char[] segment) @local
{
	usz shown = 0;
	usz at = 0;
	while (at < segment.len)
	{
		if (segment[at] == 0x0E && at + 7 <= segment.len)
		{
			usz parameter_length = (usz)segment[at + 5] | (usz)segment[at + 6] << 8;
			at += 7 + parameter_length;
			continue;
		}
		if ((segment[at] & 0xC0) != 0x80) shown++;
		at++;
	}
	return shown;
}

<* If the line holding offset `at` is longer than LINE_WIDTH, break it at the last space before `at`. The result is
   `raw` itself or a new copy allocated with `allocator`. Zig: wrap. *>
fn char[] wrap(Allocator allocator, char[] raw, usz at) @local
{
	usz start = 0;
	usz? newline = last_index_of(raw[:at], "\n");
	usz? page_break = last_index_of(raw[:at], PAGE);
	if (@ok(newline) || @ok(page_break))
	{
		sz best = -1;
		if (try found = newline) best = max(best, (sz)found);
		if (try found = page_break) best = max(best, (sz)found);
		start = (usz)(best + 1);
	}
	usz end = raw.len - 1;
	if (try line_end = index_of_from(raw, at, "\n")) end = min(end, line_end);
	if (try page_end = index_of_from(raw, at, PAGE)) end = min(end, page_end);
	if (visible_len(raw[start:end - start]) <= LINE_WIDTH) return raw;
	usz? space = last_index_of(raw[start:at - start], " ");
	if (catch space) return raw;
	usz position = start + space;
	char[] out = alloc::new_array(allocator, char, raw.len);
	out[:position] = raw[:position];
	out[position] = '\n';
	out[position + 1..] = raw[position + 1..];
	return out;
}

<*
 `raw` with fragment `old` replaced by `new` (the marker byte = the highlighted item name), or NOT_FOUND if `old`
 isn't there exactly once. Zig: newLine (null for NOT_FOUND).

 @return? evfl::NOT_FOUND
*>
fn char[]? new_line(Allocator allocator, char[] raw, String old, String new, String name) @local
{
	if (count_occurrences(raw, old) != 1) return evfl::NOT_FOUND~;
	List{char} item;
	item.init(allocator);
	item.push_all(HIGHLIGHT_ON);
	foreach (c : name)
	{
		if (c != 0) item.push(c);
	}
	item.push_all(HIGHLIGHT_OFF);
	char[] replacement = replace_all(allocator, new, ITEM_MARKER, item.array_view());
	char[] out = replace_all(allocator, raw, old, replacement);
	usz? at = index_of_from(out, 0, (String)item.array_view());
	if (catch at) return out;
	return wrap(allocator, out, at);
}

// -------------------------------------------------------------------------------------------- changed gifts

<* A gift location whose placed item isn't its vanilla one. Zig: Changed. *>
struct Changed
{
	String location;
	ItemId item;
}

<*
 The gift locations whose item isn't the vanilla one: the shuffled ones in plan order, then the other placed ones
 (forced placements, such as a test seed's --place) in location order. Without those, a test seed that forced an
 item onto a gift kept the vanilla model and text (DIGREWARD1: the Deku Tree's scene was never changed). `placed`
 has fill::NO_ITEM where nothing is placed. Allocated with `allocator`. Zig: changedLocations.
*>
fn Changed[] changed_locations(Allocator allocator, Plan* plan, ItemId[] placed)
{
	List{Changed} out;
	out.init(allocator);
	foreach (index : plan.shuffled) append_if_changed_gift(&out, plan, placed, index);
	for (usz index = 0; index < placed.len; index++)
	{
		if (plan.is_shuffled[index]) continue;
		append_if_changed_gift(&out, plan, placed, index);
	}
	return out.array_view();
}

<* Zig: appendIfChangedGift. *>
fn void append_if_changed_gift(List{Changed}* out, Plan* plan, ItemId[] placed, usz index) @local
{
	Location* loc = plan.location(index);
	bool listed = false;
	foreach (display : npc_tables::DISPLAY)
	{
		if (display.location == loc.name) listed = true;
	}
	foreach (line : npc_tables::LINES)
	{
		if (line.location == loc.name) listed = true;
	}
	if (!listed) return;
	ItemId item = placed[index];
	if (item == fill::NO_ITEM) return;
	if (item != loc.vanilla) out.push({ .location = loc.name, .item = item });
}

<* A gift's item whose prop is an actor built by the generator instead of the item's own actor (patches makes it
   with the chest display actors, before their table rows are written). Zig: BuiltProp. *>
struct BuiltProp
{
	ItemId item;
	String actor;
}

<*
 The item base ("Ocarina_Fairy") whose chest display actor (pickups' chest_display_actor, "Item_Rando_<base>") a gift
 must show for item `key`, or a null String when the item's own actor will do. A progressive item shows its first
 tier, as World.actor_for does. Zig: builtPropItemBase.

 Why: an Ocarina's own actors can't be the prop a character holds up. Its Item_ actor is equipment Link wears, and
 its Pouch_ actor (what World.actor_for names for the chest context) is a pause-menu pouch display. The Lost Woods
 target scene binds its prop to a locator, plays the prop's animation and sends it offstage; with Pouch_Ocarina_Fairy
 the scene stopped there, the Deku Scrub talking with no text box and Link stuck (report: 0.8.5, seed R46444UN7F;
 test seed LWTARGETOCA on 0.8.8). The chest display actor is an item-get actor, like the bullet bag it replaces.
*>
fn String built_prop_item_base(String key) => built_prop_item_base_in(progressive::lines(false), key);

<*
 As built_prop_item_base, with the seed's upgrade lines (World.progressive_lines: with Swimming Requires Bronze
 Scale, the scale line starts with the Bronze Scale).
*>
fn String built_prop_item_base_in(Chain[] lines, String key)
{
	Chain* chain = progressive::chain_of_progressive_item_in(lines, key);
	String shown_key = chain ? chain.tiers[0].key : key;
	return world::worn_equipment_base(shown_key);
}

<* Zig: builtPropOf (a null String for none). *>
fn String built_prop_of(BuiltProp[] built_props, ItemId item) @local
{
	foreach (prop : built_props)
	{
		if (prop.item == item) return prop.actor;
	}
	return {};
}

fn int compare_names(String* first, String* second) @local => fill::compare_bytes(*first, *second);

<* Zig's `std.mem.sort` of names by bytes (the names are distinct, so stability doesn't matter). *>
fn void sort_names(List{String}* names) @local
{
	sort::quicksort(names.array_view(), &compare_names);
}

// ------------------------------------------------------------------------------------------------- models

<*
 Renames the display actors of `changed` locations to their placed item's model (or its prop in `built_props`).
 Returns how many. Zig: swapModels.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? swap_models(World* game_world, PatchSet* patches, Changed[] changed, BuiltProp[] built_props, Progress* progress)
{
	Allocator a = patches.allocator;
	// the flows to change, in name order
	List{String} flow_names;
	flow_names.init(a);
	foreach (gift : changed)
	{
		foreach (display : npc_tables::DISPLAY)
		{
			if (display.location == gift.location && !flows::contains(flow_names.array_view(), display.flow))
			{
				flow_names.push(display.flow);
			}
		}
	}
	sort_names(&flow_names);

	usz done = 0;
	foreach (flow : flow_names)
	{
		String rel = game_world.find(a, "Event/EventFlow", flow)!;
		patchset::Latest original = patches.read(rel)!;
		evfl::Document document = flows::read_flow(a, original.data, flow, progress)!;
		Flowchart* flowchart = document.flowchart;
		if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", flow)~;
		foreach (gift : changed)
		{
			foreach (display : npc_tables::DISPLAY)
			{
				if (display.location != gift.location || display.flow != flow) continue;
				String new_name = built_prop_of(built_props, gift.item);
				if (!new_name.ptr) new_name = game_world.handed_out_actor_for_id(a, gift.item, ActorContext.CHEST);
				if (!new_name.ptr)
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "no actor for %s", game_world.items.name(gift.item))~;
				}
				sz hit;
				usz count = 0;
				foreach (actor_index, actor : flowchart.actors)
				{
					if (actor.name == display.actor)
					{
						hit = actor_index;
						count++;
					}
				}
				if (count != 1)
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected one %s actor, found %d", flow, display.actor, count)~;
				}
				Actor* actor = &flowchart.actors[hit];
				String secondary = actor.secondary_name;
				for (usz k = 2; taken_by(flowchart, hit, new_name, secondary); k++)
				{
					secondary = string::format(a, "%s_%d", actor.secondary_name.len > 0 ? actor.secondary_name : "Rando", k);
				}
				actor.name = new_name;
				actor.secondary_name = secondary;
				if (display.shows_important_item_display)
				{
					String given_actor = game_world.handed_out_actor_for_id(a, gift.item, ActorContext.EVENT);
					if (!given_actor.ptr)
					{
						return progress.fail(patchset::NOT_AS_EXPECTED, "no event actor for %s", game_world.items.name(gift.item))~;
					}
					ushort window = replace_important_item_display_with_item_window(a, flowchart, flow, given_actor, progress)!;
					Chain* chain = game_world.chain_of_progressive_item(game_world.items.name(gift.item));
					if (chain)
					{
						// a progressive item: the window shows the tier just handed over (the highest one owned)
						String[] tier_actors = alloc::new_array(a, String, chain.tiers.len);
						foreach (tier_index, tier : chain.tiers)
						{
							tier_actors[tier_index] = game_world.actor_for(a, tier.key, ActorContext.EVENT);
							if (!tier_actors[tier_index].ptr)
							{
								return progress.fail(patchset::NOT_AS_EXPECTED, "no event actor for %s", tier.key)~;
							}
						}
						progressive_flows::branch_event(a, flowchart, window, "ActorName", {
							.item_offset = 0,
							.chain = chain,
							.tier_actors = tier_actors,
							.shows_item_only = true,
						}, flow, progress)!;
					}
				}
				done++;
			}
		}
		char[] written = flows::write_back(a, &document, flow, progress)!;
		patches.emit_zs(rel, original, written)!;
	}
	if (done > 0) progress.log("Character gifts: %d reward models show the shuffled item", done);
	return done;
}

<*
 The scenes that show their reward with the "important item" display and keep their vanilla reward (not in
 `changed`) now show the normal item window for it. Used when the display's line no longer names the Kokiri Emerald
 (textpatches' write_start_reward_text: the medallions menu at the start shares it). Returns how many.
 Zig: useItemWindowForKeptImportantDisplays.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? use_item_window_for_kept_important_displays(World* game_world, PatchSet* patches, Changed[] changed, Progress* progress)
{
	Allocator a = patches.allocator;
	usz done = 0;
	foreach (display : npc_tables::DISPLAY)
	{
		if (!display.shows_important_item_display) continue;
		bool is_changed = false;
		foreach (gift : changed)
		{
			if (gift.location == display.location) is_changed = true;
		}
		// a changed reward's display is already the item window (swap_models)
		if (is_changed) continue;
		String rel = game_world.find(a, "Event/EventFlow", display.flow)!;
		patchset::Latest original = patches.read(rel)!;
		evfl::Document document = flows::read_flow(a, original.data, display.flow, progress)!;
		Flowchart* flowchart = document.flowchart;
		if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no flowchart", display.flow)~;
		// the scene's reward actor is the vanilla item's own actor, which the item window takes as is
		replace_important_item_display_with_item_window(a, flowchart, display.flow, display.actor, progress)!;
		char[] written = flows::write_back(a, &document, display.flow, progress)!;
		patches.emit_zs(rel, original, written)!;
		done++;
	}
	return done;
}

const String IMPORTANT_ITEM_DISPLAY_ACTION @local = "EventOpenPerformanceImportantMenu";
<* The game's item hand-over flow and its entry that opens the normal "You got ..." window for an actor
   (SetForGetWindow, then OpenGetWindow; dump: Event/EventFlow/GetPouchContent.bfevfl). *>
const String ITEM_WINDOW_FLOW @local = "GetPouchContent";
const String ITEM_WINDOW_ENTRY @local = "DisplayGetByActorName";

<*
 Replaces the scene's one important-item display with the normal item window for `given_actor`, in place: every
 event that led to the display now reaches the window, which goes on where the display went on. Returns the event's
 index. Zig: replaceImportantItemDisplayWithItemWindow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort? replace_important_item_display_with_item_window(Allocator allocator, Flowchart* flowchart, String flow, String given_actor, Progress* progress) @local
{
	sz display_event;
	usz count = 0;
	foreach (event_index, &event : flowchart.events)
	{
		if (event.kind != ACTION) continue;
		Actor* actor = &flowchart.actors[event.action.actor];
		if (event.action.action >= actor.actions.len()) continue;
		if (actor.actions[event.action.action] != IMPORTANT_ITEM_DISPLAY_ACTION) continue;
		display_event = event_index;
		count++;
	}
	if (count != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s: expected one %s, found %d", flow, IMPORTANT_ITEM_DISPLAY_ACTION, count)~;
	}
	Event* old = &flowchart.events[display_event];
	ushort go_on = old.next() ?? evfl::NONE;
	Container* params = evfl::container_from(allocator, { { "ActorName", evfl::string_param(given_actor) } });
	*old = evfl::make_sub_flow(old.name, ITEM_WINDOW_FLOW, ITEM_WINDOW_ENTRY, go_on, params);
	return (ushort)display_event;
}

<* True when an actor other than `except` is named `name` with instance name `secondary`. Zig: takenBy. *>
fn bool taken_by(Flowchart* flowchart, sz except, String name, String secondary) @local
{
	foreach (actor_index, actor : flowchart.actors)
	{
		if (actor_index == except) continue;
		if (actor.name == name && actor.secondary_name == secondary) return true;
	}
	return false;
}

// --------------------------------------------------------------------------------------------------- text

<* One reward line to rewrite with the placed item's name. Zig: writeText's Edit. *>
struct Edit @local
{
	Line line;
	String item_name;
}

<*
 Rewrites the reward lines of `changed` locations in every language archive. Returns the lines changed.
 Zig: writeText.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? write_text(World* game_world, PatchSet* patches, Changed[] changed, Progress* progress)
{
	Allocator a = patches.allocator;
	List{Edit} edits;
	edits.init(a);
	List{String} files_used;
	files_used.init(a);
	foreach (gift : changed)
	{
		foreach (line : npc_tables::LINES)
		{
			if (line.location != gift.location) continue;
			edits.push({ .line = line, .item_name = game_world.item_name_by_id(a, gift.item) });
			if (!flows::contains(files_used.array_view(), line.file)) files_used.push(line.file);
		}
	}
	if (edits.len() == 0) return 0;
	sort_names(&files_used);

	usz total = 0;
	List{String} missed;
	missed.init(a);
	String[]? archives = game_world.files.list_dir(a, "Mals");
	if (catch archives) return world::GAME_FILES~;
	foreach (archive_name : archives)
	{
		if (!archive_name.ends_with(".sarc.zs")) continue;
		// one language at a time: its archive and rebuilt copy are freed before the next (a .nup has 16 languages)
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		Allocator la = &file_arena;
		String rel = string::format(la, "Mals/%s", archive_name);
		patchset::Latest original = patches.read_into(la, rel)!;
		List{sarc::NewFile} replace;
		replace.init(la);
		foreach (message_file : files_used)
		{
			String path = string::format(la, "EventFlowMsg/%s.msbt", message_file);
			sarc::Entry entry;
			bool found = sarc::find_file(la, original.data, path, &entry)!;
			if (!found || !msbt::is_utf8(entry.data))
			{
				add_missed(&missed, string::format(a, "%s (%s)", message_file, archive_name));
				continue;
			}
			msbt::Raw texts = msbt::raw(la, entry.data)!;
			List{msbt::NewText} lines;
			lines.init(la);
			foreach (edit : edits)
			{
				if (edit.line.file != message_file) continue;
				// an earlier edit of the same label is built on
				char[]? raw = texts.text(edit.line.label);
				foreach (written : lines)
				{
					if ((String)written.label == edit.line.label) raw = written.text;
				}
				char[]? new_text = evfl::NOT_FOUND~;
				if (try raw_text = raw) new_text = new_line(la, raw_text, edit.line.old, edit.line.new, edit.item_name);
				if (catch new_text)
				{
					add_missed(&missed, string::format(a, "%s %s:%s", edit.line.location, message_file, edit.line.label));
					continue;
				}
				bool replaced = false;
				foreach (&written : lines)
				{
					if ((String)written.label == edit.line.label)
					{
						written.text = new_text;
						replaced = true;
					}
				}
				if (!replaced) lines.push({ .label = edit.line.label, .text = new_text });
			}
			if (lines.len() > 0)
			{
				replace.push({ .name = path, .data = msbt::add_texts(la, entry.data, lines.array_view())! });
				total += (usz)lines.len();
			}
		}
		if (replace.len() > 0)
		{
			char[]? archive = sarc::rebuild(la, original.data, replace.array_view(), {});
			if (catch failure = archive)
			{
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				return bytes::INVALID_DATA~;
			}
			patches.emit_zs(rel, original, archive)!;
		}
	}
	sort_names(&missed);
	foreach (text : missed) progress.log("warning: reward text not as expected, left as it is: %s", text);
	if (total > 0) progress.log("Character gifts: %d reward lines name the shuffled item", total);
	return total;
}

<* Zig: addMissed. *>
fn void add_missed(List{String}* missed, String text) @local
{
	if (!flows::contains(missed.array_view(), text)) missed.push(text);
}
