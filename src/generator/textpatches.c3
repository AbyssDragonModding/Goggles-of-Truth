// Message edits with their flow edits: the Business Scrubs' sale lines, the Temple of Time altar's bridge status and
// the medallions menu's line. Translated from src/generator/textpatches.zig (frozen Zig reference 0.8.9).
//
// Every emitted file, log line and failure message is Zig's byte for byte (test/generator/textpatches_test.c3).
//
// Memory: like flows and evfl, nothing is freed piece by piece. The steps that go through every language archive
// give each archive its own file arena (freed once that language is emitted); everything else lives in the step's
// scratch memory (patches.allocator).
module goggles::generator::textpatches;
import goggles::formats::evfl, goggles::formats::sarc, goggles::formats::msbt;
import goggles::game::world;
import goggles::settings::settings;
import goggles::generator::patchset, goggles::generator::flows, goggles::generator::progressive_flows;
import goggles::generator::gamedata;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::math;

<* the game's text tags that start and end the red item colour *>
const String COLOR_ON @local = "\x0e\x00\x00\x03\x00\x02\x00\x00\x00";
const String COLOR_OFF @local = "\x0e\x00\x00\x03\x00\x02\x00\xff\xff";

const String MESSAGE_FOLDER @local = "Mals";
const String MESSAGE_ARCHIVE_SUFFIX @local = ".sarc.zs";

<* The sorted names of the message archives (Mals/*.sarc.zs). GAME_FILES when the folder can't be listed. Zig: messageArchives. *>
fn String[]? message_archives(Allocator allocator, World* game_world) @local
{
	String[]? names = game_world.files.list_dir(allocator, MESSAGE_FOLDER);
	if (catch failure = names)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return world::GAME_FILES~;
	}
	List{String} archives;
	archives.init(allocator);
	// why no sort here: list_dir already sorts by bytes, which is the order Zig's sort gives
	foreach (name : names)
	{
		if (name.ends_with(MESSAGE_ARCHIVE_SUFFIX)) archives.push(name);
	}
	return archives.array_view();
}

<*
 `archive` rebuilt with `messages` replaced by `new_messages`. Zig maps every rebuild failure but OutOfMemory to
 InvalidData.
*>
fn char[]? rebuild_archive(Allocator allocator, char[] archive, String messages, char[] new_messages) @local
{
	sarc::NewFile[1] replaced = { { .name = messages, .data = new_messages } };
	char[]? rebuilt = sarc::rebuild(allocator, archive, &replaced, {});
	if (catch failure = rebuilt)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return bytes::INVALID_DATA~;
	}
	return rebuilt;
}

<*
 Adds `new_texts` to message file `messages` in every UTF-8 language archive. Returns how many archives changed.
 The texts are plain UTF-8 without a terminator; each one gets the terminator every game text ends with. A language
 whose text isn't UTF-8 is skipped with a warning naming `what`. Zig: addToArchives.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? add_to_archives(World* game_world, PatchSet* patches, String messages, msbt::NewText[] new_texts, String what, Progress* progress)
{
	// why: the game takes a text's length as its size minus the terminator. Without one, a shop shelf's name lost its
	// last letter ("Progressive Scal", 0.8.3 test report)
	msbt::NewText[] terminated_texts = terminate_texts(patches.allocator, new_texts);
	usz done = 0;
	foreach (archive_name : message_archives(patches.allocator, game_world)!)
	{
		// one language at a time: an archive's original and rebuilt copy are freed before the next language
		// (a .nup has 16 languages, so holding them all made this the largest step of a seed)
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		Allocator a = &file_arena;
		String rel = string::format(a, "%s/%s", MESSAGE_FOLDER, archive_name);
		patchset::Latest original = patches.read_into(a, rel)!;
		sarc::Entry entry;
		if (!sarc::find_file(a, original.data, messages, &entry)!) continue;
		if (!msbt::is_utf8(entry.data))
		{
			progress.log("warning: %s %s text is not UTF-8; skipped for it", archive_name, what);
			continue;
		}
		char[]? changed_messages = msbt::add_texts(a, entry.data, terminated_texts);
		if (catch failure = changed_messages)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s in %s is not as expected", messages, archive_name)~;
		}
		char[] archive = rebuild_archive(a, original.data, messages, changed_messages)!;
		patches.emit_zs(rel, original, archive)!;
		done++;
	}
	return done;
}

<* Copies of `plain_texts` with the UTF-8 text terminator (one zero byte) added to each. Zig: terminateTexts. *>
fn msbt::NewText[] terminate_texts(Allocator allocator, msbt::NewText[] plain_texts)
{
	msbt::NewText[] terminated_texts = alloc::new_array(allocator, msbt::NewText, plain_texts.len);
	foreach (index, plain : plain_texts)
	{
		char[] text = alloc::new_array(allocator, char, plain.text.len + 1);
		text[:plain.text.len] = plain.text[..];
		text[plain.text.len] = 0;
		terminated_texts[index] = { .label = plain.label, .text = text };
	}
	return terminated_texts;
}

<* How many non-overlapping times `needle` occurs in `haystack` (Zig: std.mem.count). *>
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

<* Where `needle` first occurs in `haystack`, or NOT_FOUND. *>
fn usz? first_index_of(char[] haystack, char[] needle) @local
{
	if (needle.len > haystack.len) return evfl::NOT_FOUND~;
	for (usz at = 0; at + needle.len <= haystack.len; at++)
	{
		if ((String)haystack[at:needle.len] == (String)needle) return at;
	}
	return evfl::NOT_FOUND~;
}

// ===================================================================================== Business Scrub sale lines
// Each one-time scrub's purchase call (SimpleShopSub_Scrub_Business_OneTime in Enemy_Scrub_Business_Common) has a
// SellerMessageId naming its sale line in EventFlowMsg/Enemy_Event.msbt. The Hyrule Field and Death Mountain Crater
// scrubs share one line, so each shuffled scrub gets a line of its own: a new label "Rando_Scrub_<event>" in every
// language's Enemy_Event.msbt, and its purchase calls point at it. The line is the game's English Piece of Heart line
// with the item swapped in ("Ohhh, <item>! Shimmery glimmery! It's <price> rupees. Wanna buy it?"). It keeps the game's
// own colour and price tags (the price tag shows the call's Price, so changed prices read right). Like the hint
// stones, every language gets the English line.

const String SCRUB_FLOW @local = "Event/EventFlow/Enemy_Scrub_Business_Common.bfevfl.zs";
const String SCRUB_MESSAGES @local = "EventFlowMsg/Enemy_Event.msbt";
const String SCRUB_MESSAGE_FILE @local = "EventFlowMsg/Enemy_Event";
const String SCRUB_TEMPLATE_LANGUAGE @local = "USen";
const String SCRUB_TEMPLATE_LABEL @local = "Enemy_Scrub_Business_Heart_01";
const String SCRUB_TEMPLATE_ITEM @local = "a " +++ COLOR_ON +++ "Piece of Heart" +++ COLOR_OFF +++ ".";
const String SCRUB_LABEL_PREFIX @local = "Rando_Scrub_";
const String SELLER_MESSAGE_PARAM @local = "SellerMessageId";

<* A shuffled Business Scrub. Zig: Scrub. *>
struct Scrub
{
	<* its purchase events (the first names the new label) *>
	String[] events;
	String item_name;
}

<*
 The template sale line with its Piece of Heart swapped for `item_name` (zero bytes dropped), in the item colour.
 Zig: saleLine.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? sale_line(Allocator allocator, char[] template, String item_name, Progress* progress) @local
{
	if (count_occurrences(template, SCRUB_TEMPLATE_ITEM) != 1)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the Piece of Heart sale line is not as expected")~;
	}
	usz at = first_index_of(template, SCRUB_TEMPLATE_ITEM)!!; // counted once just above
	DString line;
	line.init(allocator);
	line.append((String)template[:at]);
	line.append(COLOR_ON);
	foreach (character : item_name) if (character != 0) line.append(character);
	line.append(COLOR_OFF +++ "!");
	line.append((String)template[at + SCRUB_TEMPLATE_ITEM.len..]);
	return line.str_view();
}

<* The flow parameter value that names a scrub's own sale line, allocated with `allocator`. *>
fn String seller_message_id(Allocator allocator, Scrub scrub) @local
	=> string::format(allocator, "%s:%s%s", SCRUB_MESSAGE_FILE, SCRUB_LABEL_PREFIX, scrub.events[0]);

<*
 Adds each shuffled scrub's sale line in every language and points its purchase calls at it. Returns the number of
 scrubs changed. NOT_AS_EXPECTED (with the reason) when the files aren't as expected: then nothing is written.
 Zig: writeScrubText.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? write_scrub_text(World* game_world, PatchSet* patches, Scrub[] scrubs, Progress* progress)
{
	if (scrubs.len == 0) return 0;
	Allocator a = patches.allocator;
	String[] archives = message_archives(a, game_world)!;
	String template_archive;
	foreach (archive_name : archives)
	{
		if (archive_name.starts_with(SCRUB_TEMPLATE_LANGUAGE))
		{
			template_archive = archive_name;
			break;
		}
	}
	if (!template_archive.len)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "no %s message archive", SCRUB_TEMPLATE_LANGUAGE)~;
	}
	String template_rel = string::format(a, "%s/%s", MESSAGE_FOLDER, template_archive);
	patchset::Latest template_messages = patches.read(template_rel)!;
	sarc::Entry template_entry;
	if (!sarc::find_file(a, template_messages.data, SCRUB_MESSAGES, &template_entry)!)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "no %s", SCRUB_MESSAGES)~;
	}
	msbt::Raw template_texts = msbt::raw(a, template_entry.data)!;
	char[]? template = template_texts.text(SCRUB_TEMPLATE_LABEL);
	if (catch template) return progress.fail(patchset::NOT_AS_EXPECTED, "no %s line", SCRUB_TEMPLATE_LABEL)~;

	List{msbt::NewText} lines;
	lines.init(a);
	foreach (scrub : scrubs)
	{
		String label = string::format(a, "%s%s", SCRUB_LABEL_PREFIX, scrub.events[0]);
		lines.push({ .label = label, .text = sale_line(a, template, scrub.item_name, progress)! });
	}

	// the flow first: if its events are not as expected, no text is written
	patchset::Latest original = patches.read(SCRUB_FLOW)!;
	evfl::Document document = flows::read_flow(a, original.data, "Enemy_Scrub_Business_Common", progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no scrub flowchart")~;
	foreach (scrub : scrubs)
	{
		foreach (event_name : scrub.events)
		{
			point_sale_at_own_line(a, flowchart, event_name, seller_message_id(a, scrub), progress)!;
		}
	}
	char[] new_flow = flows::write_back(a, &document, "the scrub flow", progress)!;

	usz done = add_to_archives(game_world, patches, SCRUB_MESSAGES, lines.array_view(), "scrub", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", SCRUB_MESSAGES)~;
	patches.emit_zs(SCRUB_FLOW, original, new_flow)!;
	progress.log("Business Scrubs: %d sale lines name their item (%d languages)", scrubs.len, done);
	return scrubs.len;
}

<*
 Points purchase event `event_name` (the last event of that name wins, as a Python dict built from the list) and its
 progressive copies at sale line `message_id`.

 @return? patchset::NOT_AS_EXPECTED
*>
fn void? point_sale_at_own_line(Allocator a, Flowchart* flowchart, String event_name, String message_id, Progress* progress) @local
{
	Event* purchase = null;
	foreach (&event : flowchart.events)
	{
		if (event.name == event_name) purchase = event;
	}
	Container* params = purchase ? purchase.params() : null;
	if (params == null || !params.has(SELLER_MESSAGE_PARAM))
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s has no sale line in %s", event_name, SCRUB_FLOW)~;
	}
	params.put(a, SELLER_MESSAGE_PARAM, evfl::string_param(message_id));
	// a progressive item's copies of the sale (one per tier, progressive_flows) say the same line
	foreach (&copy : flowchart.events)
	{
		if (!progressive_flows::is_copy_of(copy.name, event_name)) continue;
		Container* copy_params = copy.params();
		if (copy_params == null) continue;
		if (copy_params.has(SELLER_MESSAGE_PARAM)) copy_params.put(a, SELLER_MESSAGE_PARAM, evfl::string_param(message_id));
	}
}

// ====================================================================================== the altar's bridge status
// Reading the altar in the Temple of Time (DoorOfTime: Check_SpiritStoneBase) shows the inscription
// EventFlowMsg/SignboardWood:TempleOfTime_000, then ends. Both paths now go on to one more signboard message,
// Rando_BridgeStatus, e.g.
//
//     Rainbow Bridge to Ganon's Castle
//     Medallions: 2/4
//     Bow: 1/1    Light Arrows: 0/1
//
// The numbers are live. Before the message the flow counts, with the game's own GameDataActor actions, into three
// Int flags added to the save data (not saved): Rando_Bridge_Count (medallions or stones owned: +1 for each whose
// Rando_Have_<item> computed flag is true, the flags the bridge itself reads; or the token count, copied from
// PouchData.Item_Token_Gold.StockNum), Rando_Bridge_Bow and Rando_Bridge_LightArrows (0 or 1). The message shows an Int
// with the tag the token message uses. With Vanilla the message only says what Vanilla needs.

const String BRIDGE_FLOW @local = "Event/EventFlow/DoorOfTime.bfevfl.zs";
const String BRIDGE_ENTRY @local = "Check_SpiritStoneBase";
const String INSCRIPTION @local = "EventFlowMsg/SignboardWood:TempleOfTime_000";
const String BRIDGE_MESSAGES @local = "EventFlowMsg/SignboardWood.msbt";
const String BRIDGE_LABEL @local = "Rando_BridgeStatus";
const String BRIDGE_MESSAGE_ID @local = "EventFlowMsg/SignboardWood:" +++ BRIDGE_LABEL;
<* the altar's new events all start with this (a flow that already has one was patched before) *>
const String BRIDGE_EVENT_PREFIX @local = "RandoBridgeStatus";
<* the inscription path is a straight line of at most this many steps *>
const usz MAX_INSCRIPTION_STEPS @local = 20;

<* A game text tag: 0x0E, group, type, parameter size (u16 little endian each), then the parameters. Zig: tagBytes. *>
fn char[] tag_bytes(Allocator allocator, ushort group, ushort tag_type, char[] params) @local
{
	DString tag;
	tag.init(allocator);
	tag.append((char)0x0E);
	append_u16(&tag, group);
	append_u16(&tag, tag_type);
	append_u16(&tag, (ushort)params.len);
	tag.append((String)params);
	return tag.str_view();
}

fn void append_u16(DString* out, ushort value) @local
{
	out.append((char)(value & 0xFF));
	out.append((char)(value >> 8));
}

<* The tag that shows Int flag `name` (as Item_Token_Gold_SecondGetCaption shows UI_TokenGoldNumAfterGetting).
   Zig: numberTag. *>
fn char[] number_tag(Allocator allocator, String name) @local
{
	DString params;
	params.init(allocator);
	append_u16(&params, (ushort)name.len);
	params.append(name);
	params.append("\xff\xff\x01");
	return tag_bytes(allocator, 2, 1, params.str_view());
}

<* "IsGet.Item_Medal_Forest" -> "Rando_Have_Item_Medal_Forest". Zig: haveFlag. *>
fn String have_flag(Allocator allocator, String item_flag) @local
{
	sz dot = item_flag.index_of_char('.')!!; // every bridge flag is "IsGet.<actor>"
	return string::format(allocator, "Rando_Have_%s", item_flag[dot + 1..]);
}

<* One line of the altar's requirement. Zig: Requirement (`flags` null: the token count). *>
struct Requirement @local
{
	String what;
	long needed;
	<* true: the line shows the token count (no flags to count) *>
	bool counts_tokens;
	<* the Rando_Have flags to count *>
	String[] flags;
}

<*
 The altar's lines for the bridge requirement (one or two: All Tokens, Medallions & Stones shows its rewards and its
 tokens apart), or none for Vanilla. All the Medallions and the Stones together are counted as one line.
 Zig: requirements.
*>
fn Requirement[] requirements(Allocator allocator, Settings* seed_settings) @local
{
	BridgeNeeds needs = gamedata::bridge_needs_of(seed_settings.choice(RAINBOW_BRIDGE),
		seed_settings.integer(BRIDGE_MEDALLIONS), seed_settings.integer(BRIDGE_TOKENS));
	List{Requirement} out;
	out.init(allocator);
	if (needs.has_medallions || needs.stones)
	{
		List{String} flags;
		flags.init(allocator);
		if (needs.has_medallions) foreach (medallion : gamedata::BRIDGE_MEDALLIONS) flags.push(have_flag(allocator, medallion));
		if (needs.stones) foreach (stone : gamedata::BRIDGE_STONES) flags.push(have_flag(allocator, stone));
		String what = "Medallions";
		if (needs.has_medallions && needs.stones)
		{
			what = "Medallions & Stones";
		}
		else if (needs.stones)
		{
			what = "Spiritual Stones";
		}
		long needed = (needs.has_medallions ? math::clamp(needs.medallions, 1, 6) : 0) + (needs.stones ? 3 : 0);
		out.push({ .what = what, .needed = needed, .flags = flags.array_view() });
	}
	if (needs.has_tokens) out.push({ .what = "Gold Skulltula Tokens", .needed = needs.tokens, .counts_tokens = true });
	return out.array_view();
}

<*
 The status line's raw UTF-8 text (with its terminator), and with Barren Dungeons a second page naming them
 (`barren`: their names; a page break is the game's own tag 0:4). Zig: bridgeMessage.
*>
fn char[] bridge_message(Allocator allocator, Settings* seed_settings, String[] barren)
{
	char[] status = bridge_status(allocator, seed_settings);
	if (barren.len == 0) return status;
	DString out;
	out.init(allocator);
	out.append((String)status[:status.len - 1]); // without its terminator
	out.append((String)tag_bytes(allocator, 0, 4, ""));
	out.append((String)tag_bytes(allocator, 0, 3, "\x00\x00"));
	out.append(barren.len == 1 ? "Barren Dungeon" : "Barren Dungeons");
	out.append((String)tag_bytes(allocator, 0, 3, "\xff\xff"));
	// two names a line, so the box fits up to five dungeons on its three lines
	foreach (k, name : barren)
	{
		out.append(k % 2 == 0 ? "\n" : ", ");
		out.append(name);
	}
	out.append((char)0);
	return out.str_view();
}

<* The status page: the title, one line per requirement and the Bow and Light Arrows line. Zig: bridgeStatus. *>
fn char[] bridge_status(Allocator allocator, Settings* seed_settings) @local
{
	DString out;
	out.init(allocator);
	out.append((String)tag_bytes(allocator, 0, 3, "\x00\x00"));
	out.append("Rainbow Bridge to Ganon's Castle");
	out.append((String)tag_bytes(allocator, 0, 3, "\xff\xff"));
	out.append('\n');
	Requirement[] requirement_lines = requirements(allocator, seed_settings);
	if (requirement_lines.len == 0)
	{
		out.append("Finish the Shadow and Spirit Temples, then return\nhere to receive the Light Arrows.\x00");
		return out.str_view();
	}
	String[4] ints = gamedata::BRIDGE_STATUS_INTS;
	foreach (usz k, requirement : requirement_lines)
	{
		out.append(requirement.what);
		out.append(": ");
		out.append((String)number_tag(allocator, count_int_of(k)));
		out.appendf("/%d\n", requirement.needed);
	}
	out.append("Bow: ");
	out.append((String)number_tag(allocator, ints[1]));
	out.append("/1    Light Arrows: ");
	out.append((String)number_tag(allocator, ints[2]));
	out.append("/1\x00");
	return out.str_view();
}

<* The Int line `k` of the requirement counts into (the first line, then the second). Zig: countIntOf. *>
fn String count_int_of(usz k) @local
{
	String[4] ints = gamedata::BRIDGE_STATUS_INTS;
	return k == 0 ? ints[0] : ints[3];
}

<* The GameDataActor actions and query the counting uses. *>
struct CountingActions @local
{
	ushort[2] set_int;
	ushort[2] add_int;
	ushort[2] is_bool_exp;
}

<*
 DoorOfTime: after the altar's inscription, count and show the bridge status. The changed flow, written with
 `allocator`. Zig: bridgeFlow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn char[]? bridge_flow(Allocator allocator, char[] data, Settings* seed_settings, Progress* progress)
{
	Requirement[] requirement_lines = requirements(allocator, seed_settings);
	evfl::Document document = flows::read_flow(allocator, data, "DoorOfTime", progress)!;
	Flowchart* flowchart = document.flowchart;
	if (flowchart == null) return progress.fail(patchset::NOT_AS_EXPECTED, "no DoorOfTime flowchart")~;
	foreach (event : flowchart.events)
	{
		if (event.name.starts_with(BRIDGE_EVENT_PREFIX))
		{
			return progress.fail(patchset::NOT_AS_EXPECTED, "the altar already shows the bridge status")~;
		}
	}
	EntryPoint*? entry = flowchart.entry_point(BRIDGE_ENTRY);
	if (catch entry) return progress.fail(patchset::NOT_AS_EXPECTED, "no %s entry", BRIDGE_ENTRY)~;
	bool[] reached = flowchart.reach(allocator, entry.main_event);
	List{ushort} talks;
	talks.init(allocator);
	foreach (event_index, is_reached : reached)
	{
		if (!is_reached) continue;
		Event* event = flowchart.events.get_ref(event_index);
		if (event.kind != ACTION || (flowchart.action_name(event) ?? "") != "EventTalk") continue;
		Container* params = event.action.params;
		if (params == null) continue;
		if (params.is_string("MessageId", INSCRIPTION)) talks.push((ushort)event_index);
	}
	if (talks.len() == 0)
	{
		return progress.fail(patchset::NOT_AS_EXPECTED, "the altar's inscription is not in %s", BRIDGE_ENTRY)~;
	}

	// each inscription path is a straight line of actions / calls to its end: the status goes there
	List{ushort} ends;
	ends.init(allocator);
	foreach (talk : talks)
	{
		ushort event_index = talk;
		usz steps = 0;
		while (true)
		{
			Event* event = flowchart.events.get_ref(event_index);
			if ((event.kind != ACTION && event.kind != SUB_FLOW) || steps > MAX_INSCRIPTION_STEPS)
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the altar's inscription path branches")~;
			}
			ushort next = *event.next_ref();
			if (next == evfl::NONE) break;
			if (next >= flowchart.events.len())
			{
				return progress.fail(patchset::NOT_AS_EXPECTED, "the altar's inscription path is broken")~;
			}
			event_index = next;
			steps++;
		}
		ends.push(event_index);
	}

	evfl::ActionEvent base = flowchart.events[talks[0]].action;
	Container* talk_params = base.params.clone(allocator);
	talk_params.put(allocator, "MessageId", evfl::string_param(BRIDGE_MESSAGE_ID));
	ushort next = flowchart.add_event(allocator,
		evfl::make_action("RandoBridgeStatus_Talk", { base.actor, base.action }, evfl::NONE, talk_params));
	if (requirement_lines.len > 0)
	{
		next = add_counting(flowchart, allocator, requirement_lines, next, progress)!;
	}
	foreach (end : ends) *flowchart.events.get_ref(end).next_ref() = next;
	return flows::write_back(allocator, &document, "the altar flow", progress);
}

<*
 Adds the counting in front of `talk` (built back to front: the resets first, then each requirement's counts, then
 the Bow and the Light Arrows). Returns the first event. Part of Zig's bridgeFlow.

 @return? patchset::NOT_AS_EXPECTED
*>
fn ushort? add_counting(Flowchart* flowchart, Allocator allocator, Requirement[] requirement_lines, ushort talk, Progress* progress) @local
{
	// the order these are asked for is the order a missing action is added to the actor (it shows in the file)
	CountingActions actions;
	actions.set_int = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerSetGameDataInt", progress)!;
	actions.add_int = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerAddOrSubGameDataInt", progress)!;
	actions.is_bool_exp = flows::require_query(flowchart, allocator, "GameDataActor", "EventQueryIsGameDataBoolExp", progress)!;
	String[4] ints = gamedata::BRIDGE_STATUS_INTS;
	ushort next = talk;
	next = counted(flowchart, allocator, actions, ints[2], have_flag(allocator, gamedata::BRIDGE_LIGHT_ARROWS), next, "Arrows");
	next = counted(flowchart, allocator, actions, ints[1], have_flag(allocator, gamedata::BRIDGE_BOW), next, "Bow");
	usz line = requirement_lines.len;
	while (line > 0)
	{
		line--;
		Requirement requirement = requirement_lines[line];
		String count_int = count_int_of(line);
		if (!requirement.counts_tokens)
		{
			usz k = requirement.flags.len;
			while (k > 0)
			{
				k--;
				String suffix = string::format(allocator, "%d_%d", line, k);
				next = counted(flowchart, allocator, actions, count_int, requirement.flags[k], next, suffix);
			}
		}
		else
		{
			ushort[2] copy_int = flows::require_action(flowchart, allocator, "GameDataActor", "EventTriggerCopyGameDataInt", progress)!;
			String copy_name = string::format(allocator, "RandoBridgeStatus_Tokens%d", line);
			next = flowchart.add_event(allocator, evfl::make_action(copy_name, copy_int, next, evfl::container_from(allocator, {
				{ "SrcGameDataName", evfl::string_param(gamedata::TOKEN_COUNT) },
				{ "SrcGameDataIndex", evfl::int_param(-1) },
				{ "DstGameDataName", evfl::string_param(count_int) },
				{ "DstGameDataIndex", evfl::int_param(-1) },
			})));
		}
	}
	usz k = ints.len;
	while (k > 0)
	{
		k--;
		String name = string::format(allocator, "RandoBridgeStatus_Reset%s", ints[k]["Rando_Bridge_".len..]);
		next = flowchart.add_event(allocator, evfl::make_action(name, actions.set_int, next, evfl::container_from(allocator, {
			{ "GameDataName", evfl::string_param(ints[k]) },
			{ "Value", evfl::int_param(0) },
			{ "Index", evfl::int_param(-1) },
		})));
	}
	return next;
}

<* If computed flag `flag` (case 0 = true): +1 to Int `name`; then `then`. Returns the new switch. Zig: counted. *>
fn ushort counted(Flowchart* flowchart, Allocator allocator, CountingActions actions, String name, String flag, ushort then, String suffix) @local
{
	String add_name = string::format(allocator, "RandoBridgeStatus_Add%s", suffix);
	ushort plus = flowchart.add_event(allocator, evfl::make_action(add_name, actions.add_int, then, evfl::container_from(allocator, {
		{ "GameDataName", evfl::string_param(name) },
		{ "Value", evfl::int_param(1) },
		{ "Index", evfl::int_param(-1) },
	})));
	evfl::CaseList cases;
	cases.init(allocator);
	cases.push({ .value = 0, .event = plus });
	cases.push({ .value = 1, .event = then });
	String has_name = string::format(allocator, "RandoBridgeStatus_Has%s", suffix);
	return flowchart.add_event(allocator, {
		.name = has_name,
		.kind = SWITCH,
		.switch_event = {
			.actor = actions.is_bool_exp[0],
			.query = actions.is_bool_exp[1],
			.cases = cases,
			.params = evfl::container_from(allocator, { { "GameDataName", evfl::string_param(flag) } }),
		},
	});
}

<*
 The altar's status line in every language, and the flow edit. `barren_folders`: the barren dungeons' region
 folders (named on a second page). Zig: writeBridgeText.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn void? write_bridge_text(World* game_world, PatchSet* patches, Settings* seed_settings, String[] barren_folders, Progress* progress)
{
	Allocator a = patches.allocator;
	patchset::Latest original = patches.read(BRIDGE_FLOW)!;
	char[] new_flow = bridge_flow(a, original.data, seed_settings, progress)!;
	String[] barren = alloc::new_array(a, String, barren_folders.len);
	foreach (k, folder : barren_folders) barren[k] = game_world.region_name(folder);
	char[] line = bridge_message(a, seed_settings, barren);
	msbt::NewText[1] texts = { { .label = BRIDGE_LABEL, .text = line } };
	usz done = add_to_archives(game_world, patches, BRIDGE_MESSAGES, &texts, "altar", progress)!;
	if (done == 0) return progress.fail(patchset::NOT_AS_EXPECTED, "no message archive holds %s", BRIDGE_MESSAGES)~;
	patches.emit_zs(BRIDGE_FLOW, original, new_flow)!;
	progress.log("Temple of Time altar: shows the Rainbow Bridge requirement%s (%d languages)",
		barren.len > 0 ? " and the barren dungeons" : "", done);
}

// ===================================================================================== The medallions menu's line
// The medallions menu the new game opens at its start (teststart.OpeningStart.open_important_menu) is the Deku Tree's
// "important item" display. Its line, T_Message_00 in LayoutMsg/ImportantMenu_01.msbt, is fixed text: "Kokiri Emerald
// added to Key Items" (test report, ADULTINPLACE1: the start gave the Fire Medallion, the menu named the Kokiri
// Emerald). Each language's line gets the rewards the seed starts with in place of its own Kokiri Emerald name, taken
// from the item names of that language (ActorMsg/PouchContent.msbt, <actor>_Name), so every language keeps its own
// wording. When the menu also opens after rewards found later (rewardmenu), the line names none: "Added to Key
// Items". Without a reward at the start the start doesn't open it (patches). The Deku Tree's scene shows the same
// line, so it then shows the normal item window instead (npcrewards.useItemWindowForKeptImportantDisplays).

const String IMPORTANT_MENU_MESSAGES @local = "LayoutMsg/ImportantMenu_01.msbt";
const String IMPORTANT_MENU_LABEL @local = "T_Message_00";
const String ITEM_NAME_MESSAGES @local = "ActorMsg/PouchContent.msbt";
<* the reward the line names in the game *>
const String IMPORTANT_MENU_VANILLA_REWARD @local = "Item_Stone_Forest";
const String REWARD_NAME_SEPARATOR @local = ", ";

<* True for a Spiritual Stone or a medallion (the Key Items the medallions menu shows). Zig: isDungeonReward. *>
fn bool is_dungeon_reward(String actor) => actor.starts_with("Item_Stone_") || actor.starts_with("Item_Medal_");

<* The text of `label` without its terminator (trailing zero bytes), or msbt::MISSING_LABEL. Zig: textWithoutTerminator. *>
fn char[]? text_without_terminator(msbt::Raw* texts, String label) @local
{
	char[] text = texts.text(label)!;
	usz length = text.len;
	while (length > 0 && text[length - 1] == 0) length--;
	return text[:length];
}

<* The message file's texts, or NOT_AS_EXPECTED ("<messages> in <archive> is not as expected"). *>
fn msbt::Raw? read_texts(Allocator a, char[] file, String messages, String archive_name, Progress* progress) @local
{
	msbt::Raw? texts = msbt::raw(a, file);
	if (catch failure = texts)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return progress.fail(patchset::NOT_AS_EXPECTED, "%s in %s is not as expected", messages, archive_name)~;
	}
	return texts;
}

<*
 Makes the medallions menu's line name `start_rewards` (reward actors, in order; empty: no name, "Added to Key
 Items", for a menu that also opens after rewards found later: rewardmenu) in every UTF-8 language archive. Returns
 how many archives changed; a language whose files aren't as expected is skipped with a warning (its line stays the
 game's). Zig: writeStartRewardText.

 @return? patchset::NOT_AS_EXPECTED, world::GAME_FILES, bytes::INVALID_DATA
*>
fn usz? write_start_reward_text(World* game_world, PatchSet* patches, String[] start_rewards, Progress* progress)
{
	usz done = 0;
	foreach (archive_name : message_archives(patches.allocator, game_world)!)
	{
		DynamicArenaAllocator file_arena = patches.file_arena();
		defer file_arena.free();
		Allocator a = &file_arena;
		String rel = string::format(a, "%s/%s", MESSAGE_FOLDER, archive_name);
		patchset::Latest original = patches.read_into(a, rel)!;
		sarc::Entry menu_entry;
		if (!sarc::find_file(a, original.data, IMPORTANT_MENU_MESSAGES, &menu_entry)!) continue;
		sarc::Entry names_entry;
		if (!sarc::find_file(a, original.data, ITEM_NAME_MESSAGES, &names_entry)!) continue;
		if (!msbt::is_utf8(menu_entry.data) || !msbt::is_utf8(names_entry.data))
		{
			progress.log("warning: %s medallions menu text is not UTF-8; skipped for it", archive_name);
			continue;
		}
		msbt::Raw menu = read_texts(a, menu_entry.data, IMPORTANT_MENU_MESSAGES, archive_name, progress)!;
		msbt::Raw names = read_texts(a, names_entry.data, ITEM_NAME_MESSAGES, archive_name, progress)!;
		char[]? line = text_without_terminator(&menu, IMPORTANT_MENU_LABEL);
		if (catch line)
		{
			progress.log("warning: %s has no medallions menu line; skipped for it", archive_name);
			continue;
		}
		String vanilla_label = string::format(a, "%s_Name", IMPORTANT_MENU_VANILLA_REWARD);
		char[] vanilla_name = text_without_terminator(&names, vanilla_label) ?? "";
		usz? at = evfl::NOT_FOUND~;
		if (vanilla_name.len > 0) at = first_index_of(line, vanilla_name);
		if (catch at)
		{
			progress.log("warning: %s medallions menu line doesn't name the Kokiri Emerald; skipped for it", archive_name);
			continue;
		}
		DString new_line;
		new_line.init(a);
		if (start_rewards.len > 0)
		{
			new_line.append((String)line[:at]);
			foreach (k, reward : start_rewards)
			{
				String label = string::format(a, "%s_Name", reward);
				char[]? name = text_without_terminator(&names, label);
				if (catch name)
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "%s in %s has no %s", ITEM_NAME_MESSAGES, archive_name, label)~;
				}
				if (k > 0) new_line.append(REWARD_NAME_SEPARATOR);
				new_line.append((String)name);
			}
			new_line.append((String)line[at + vanilla_name.len..]);
		}
		else
		{
			// no name: the line without the Kokiri Emerald ("Added to Key Items"), its first letter a capital
			char[] rest = line[at + vanilla_name.len..];
			usz first = 0;
			while (first < rest.len && rest[first] == ' ') first++;
			new_line.append((String)rest[first..]);
			if (new_line.len() > 0) new_line[0] = ascii_upper(new_line[0]);
		}
		new_line.append((char)0);
		msbt::NewText[1] edits = { { .label = IMPORTANT_MENU_LABEL, .text = new_line.str_view() } };
		char[]? changed_menu = msbt::set_raw(a, menu_entry.data, &edits);
		if (catch failure = changed_menu)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return progress.fail(patchset::NOT_AS_EXPECTED, "%s in %s is not as expected", IMPORTANT_MENU_MESSAGES, archive_name)~;
		}
		char[] archive = rebuild_archive(a, original.data, IMPORTANT_MENU_MESSAGES, changed_menu)!;
		patches.emit_zs(rel, original, archive)!;
		done++;
	}
	return done;
}

<* Zig: std.ascii.toUpper (ASCII letters only). *>
fn char ascii_upper(char character) @local
	=> character >= 'a' && character <= 'z' ? character - 'a' + 'A' : character;
