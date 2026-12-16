// Tests for goggles::generator::faststart (src/generator/faststart.c3).
//
// The Zig module (src/generator/faststart.zig) has no tests of its own. The small tests below check the paths and a
// hand-built flow. `same_results_as_zig_on_every_game_flow` pins the output of a throwaway Zig program built from the
// frozen faststart.zig, flows.zig, evfl.zig and Progress.zig: every edit (with four start item lists) on every game
// flow (all 914 of the romfs's Event/EventFlow/*.bfevfl.zs), each successful edit again on its own result, the
// opening's chain as patches.zig runs it (movie skip, new-game start, start items), and, for the four flows the edits
// are made for, mutated copies (an event's next cut, its parameters dropped, a switch's first case dropped, an entry
// point moved), one line each: the length and FNV-1a 64 of every written flow, or the fault and failure message. It
// reads the extracted romfs and is skipped when that is missing. Set GOGGLES_FASTSTART_DUMP to a file path to have it
// write its lines there for comparison.
module goggles::tests::generator::faststart;
import goggles::generator::faststart;
import goggles::generator::patchset;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;
import goggles::core::bytes;
import goggles::core::fs;
import std::io, std::os::env;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

<* FNV-1a 64 (the harness's fingerprint). *>
fn ulong fingerprint(char[] data, ulong hash = 0xcbf29ce484222325) @local
{
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

// --------------------------------------------------------------------------------------------- small tests

fn void paths_are_zigs() @test
{
	assert(faststart::OPENING_FLOW == "Event/EventFlow/OpeningEvent.bfevfl.zs");
	assert(faststart::START_ITEM_FLOW == faststart::OPENING_FLOW);
	assert(faststart::GIFT_FLOW == "GetPouchContent");
	assert(faststart::GIFT_ENTRY == "GetPouchContentByActorName");
	assert(faststart::START_BY_EVENT.len == 2);
	assert(faststart::START_BY_EVENT[0] == "Item_Ocarina_Fairy" && faststart::START_BY_EVENT[1] == "Item_Ocarina_Time");
	assert(faststart::MIDO_FLOW == "Event/EventFlow/Npc_Kokiri_Mido_Child.bfevfl.zs");
	assert(faststart::CHEST_FLOW == "Event/EventFlow/Dm_SY_Treasurebox.bfevfl.zs");
	assert(faststart::EPONA_SONG_FLOW == "Event/EventFlow/Dm_SY_Ocarina_EponaSong.bfevfl.zs");
}

fn void unreadable_flows_are_invalid_data() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] garbage = "not an event flow at all";
		fault failure = @catch(faststart::opening_without_movie(tmem, garbage, &quiet));
		assert(failure == bytes::INVALID_DATA);
		assert(@catch(faststart::start_outside(tmem, garbage, &quiet)) == bytes::INVALID_DATA);
		assert(@catch(faststart::give_at_start(tmem, garbage, {}, {}, &quiet)) == bytes::INVALID_DATA);
		assert(@catch(faststart::complete_deku_meeting(tmem, garbage, &quiet)) == bytes::INVALID_DATA);
		assert(@catch(faststart::quick_chest(tmem, garbage, &quiet)) == bytes::INVALID_DATA);
		assert(@catch(faststart::epona_without_race(tmem, garbage, &quiet)) == bytes::INVALID_DATA);
	};
}

fn evfl::NameList name_list(String[] names) @local
{
	evfl::NameList list;
	list.init(tmem, initial_capacity: 0);
	foreach (name : names) list.push(name);
	return list;
}

fn evfl::CaseList case_list(evfl::Case[] cases) @local
{
	evfl::CaseList list;
	list.init(tmem, initial_capacity: 0);
	foreach (switch_case : cases) list.push(switch_case);
	return list;
}

<*
 A small Epona's Song flow (allocated with tmem):
   actors   0 GameSystemActor (action Ranch; queries EventQueryHasOwnedHorse, EventQueryIsCurrentSceneEnableRide),
            1 GameDataActor
   events   0 HasOwnedHorse? 0 (yes) -> 1, 1 (no) -> 2; 1 EnableRide? (no cases); 2 GameSystemActor.Ranch -> end
   entries  EponaSong -> 0
*>
fn char[] small_epona_flow() @local
{
	evfl::Flowchart* flowchart = alloc::new(tmem, evfl::Flowchart);
	flowchart.name = "Dm_SY_Ocarina_EponaSong";
	flowchart.actors.init(tmem);
	flowchart.events.init(tmem);
	flowchart.entry_points.init(tmem);
	evfl::Actor game = evfl::new_actor("GameSystemActor");
	game.actions = name_list({ "Ranch" });
	game.queries = name_list({ "EventQueryHasOwnedHorse", "EventQueryIsCurrentSceneEnableRide" });
	flowchart.actors.push(game);
	flowchart.actors.push(evfl::new_actor("GameDataActor"));
	flowchart.events.push({ .name = "HasHorse", .kind = SWITCH, .switch_event = { .actor = 0, .query = 0,
		.cases = case_list({ { .value = 0, .event = 1 }, { .value = 1, .event = 2 } }) } });
	flowchart.events.push({ .name = "CanRide", .kind = SWITCH, .switch_event = { .actor = 0, .query = 1,
		.cases = case_list({}) } });
	flowchart.events.push(evfl::make_action("Ranch", { 0, 0 }, evfl::NONE, null));
	evfl::EntryPoint song = evfl::new_entry_point("EponaSong");
	song.main_event = 0;
	flowchart.entry_points.push(song);
	evfl::Document document = { .name = "Dm_SY_Ocarina_EponaSong", .flowchart = flowchart };
	return evfl::write(tmem, &document)!!;
}

fn void epona_is_registered_on_the_no_horse_branch() @test
{
	@pool()
	{
		Progress quiet = progress::silent();
		char[] changed = faststart::epona_without_race(tmem, small_epona_flow(), &quiet)!!;
		evfl::Document document = evfl::read(tmem, changed)!!;
		evfl::Flowchart* flowchart = document.flowchart;
		assert(flowchart.events.len() == 4);
		evfl::Event check = flowchart.events[0];
		assert(check.switch_event.cases[0].event == 1, "the yes case is kept");
		assert(check.switch_event.cases[1].event == 3, "the no case leads to the registration");
		evfl::Event* register = flowchart.events.get_ref(3);
		assert(register.name == "RandoEpona_Register");
		assert(flowchart.is_action(register, "GameDataActor", "EventTriggerSetGameDataString64"));
		assert(register.action.next == 1, "then the call");
		assert(register.action.params.is_string("GameDataName", "OwnedHorseList.ActorName"));
		assert(register.action.params.is_string("Value", "Animal_Epona_Adult"));
		assert(register.action.params.is("Index", evfl::int_param(0)));

		assert(@catch(faststart::epona_without_race(tmem, changed, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "Epona's Song flow already changed");
		assert(@catch(faststart::quick_chest(tmem, changed, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "no Success_ entry");
		assert(@catch(faststart::start_outside(tmem, changed, &quiet)) == patchset::NOT_AS_EXPECTED);
		assert(quiet.failure_message() == "OpeningEvent flowchart not found");
	};
}

// ------------------------------------------------------------------------------------- parity with the Zig code

const usz ZIG_LINE_COUNT = 1640;
const ulong ZIG_OUTPUT_FINGERPRINT = 0x265dccc93ec6d7a4;

<* Every successful edit of the game's own flows, as Zig wrote it (length:FNV-1a 64 of the bytes). *>
const String[*] ZIG_GAME_FLOW_RESULTS = {
	"OpeningEvent.bfevfl|op:17416:ce436a5976fd2247|again:ENotAsExpected:the opening's start is not the expected movie + load check",
	"|out:18456:8ab567f217c0e025|again:ENotAsExpected:the new-game start was already changed",
	"|g0:17504:2a32d4baac3b1ee4|again:17504:2a32d4baac3b1ee4",
	"|g1:18480:d6a9f8d2122722b7|again:ENotAsExpected:start items already added",
	"|g2:19272:758076f93eb54b0e|again:ENotAsExpected:start items already added",
	"|g3:17760:a0ecca276804ece5|again:ENotAsExpected:the opening's autosave is not reached by one event",
	"|c1:17416:ce436a5976fd2247|c2:18352:9aaf0ce96c7b12aa|c3:20120:51df4738ac7ad0f6|c4:19328:0c95d31df5e7ea87",
	"|deku:138816:2856fa8205d77086|again:ENotAsExpected:Mido's clear steps are not the expected ones",
	"|chest:40704:1f2d289204d5e917|again:ENotAsExpected:big chest flow already changed",
	"|epona:12408:b422ffb739b0e564|again:ENotAsExpected:Epona's Song flow already changed",
};

enum EditKind : char
{
	OPENING,
	OUTSIDE,
	GIVE_NOTHING,
	GIVE_ONE_OCARINA,
	GIVE_ITEMS_AND_GIFTS,
	GIVE_ONE_GIFT,
	DEKU,
	CHEST,
	EPONA,
}

const String[*] EDIT_LABELS = { "op", "out", "g0", "g1", "g2", "g3", "deku", "chest", "epona" };

fn char[]? run_edit(EditKind kind, char[] data, Progress* quiet) @local
{
	switch (kind)
	{
		case OPENING: return faststart::opening_without_movie(tmem, data, quiet);
		case OUTSIDE: return faststart::start_outside(tmem, data, quiet);
		case GIVE_NOTHING: return faststart::give_at_start(tmem, data, {}, {}, quiet);
		case GIVE_ONE_OCARINA: return faststart::give_at_start(tmem, data, { "Item_Ocarina_Fairy" }, {}, quiet);
		case GIVE_ITEMS_AND_GIFTS:
			return faststart::give_at_start(tmem, data, { "Item_Ocarina_Fairy", "Item_Ocarina_Time" },
				{ "Item_BombBag_A", "Item_Quiver_B" }, quiet);
		case GIVE_ONE_GIFT: return faststart::give_at_start(tmem, data, {}, { "Item_Rupee_Red" }, quiet);
		case DEKU: return faststart::complete_deku_meeting(tmem, data, quiet);
		case CHEST: return faststart::quick_chest(tmem, data, quiet);
		case EPONA: return faststart::epona_without_race(tmem, data, quiet);
	}
}

<* Appends "|<label>:<length>:<fnv>" or "|<label>:E<fault>:<message>"; returns the bytes, or an empty (null) slice
   on a refusal. *>
fn char[] report(DString* line, String label, EditKind kind, char[] data) @local
{
	Progress quiet = progress::silent();
	line.appendf("|%s:", label);
	char[]? written = run_edit(kind, data, &quiet);
	if (catch failure = written)
	{
		line.appendf("E%s:%s", patchset::patch_fault_name(failure),
			failure == patchset::NOT_AS_EXPECTED ? quiet.failure_message() : "");
		return {};
	}
	line.appendf("%d:%016x", written.len, fingerprint(written));
	return written;
}

<* The harness's line for one decompressed flow (`name` without ".zs"). Allocates with tmem. *>
fn void run_scenario(DString* line, String name, char[] data) @local
{
	line.append(name);
	foreach (kind_index, label : EDIT_LABELS)
	{
		EditKind kind = (EditKind)kind_index;
		char[] written = report(line, label, kind, data);
		if (written.ptr != null) report(line, "again", kind, written);
	}
	// the opening's chain, as patches.zig runs it: movie skip, new-game start, start items
	char[] skipped = report(line, "c1", OPENING, data);
	if (skipped.ptr == null) skipped = data;
	char[] outside = report(line, "c2", OUTSIDE, skipped);
	if (outside.ptr == null) outside = skipped;
	report(line, "c3", GIVE_ITEMS_AND_GIFTS, outside);
	report(line, "c4", GIVE_ONE_OCARINA, outside);
}

const EditKind[*] OPENING_EDITS = { OPENING, OUTSIDE, GIVE_ITEMS_AND_GIFTS };
const EditKind[*] DEKU_EDITS = { DEKU };
const EditKind[*] CHEST_EDITS = { CHEST };
const EditKind[*] EPONA_EDITS = { EPONA };

<* The edits a mutated copy of one of the targeted flows goes through (none for other flows). *>
fn EditKind[] edits_for(String name) @local
{
	switch (name)
	{
		case "OpeningEvent.bfevfl": return &OPENING_EDITS;
		case "Npc_Kokiri_Mido_Child.bfevfl": return &DEKU_EDITS;
		case "Dm_SY_Treasurebox.bfevfl": return &CHEST_EDITS;
		case "Dm_SY_Ocarina_EponaSong.bfevfl": return &EPONA_EDITS;
		default: return {};
	}
}

<* Mutation `mutation` of event (or entry point) `index`, as the harness makes it: 0 its next cut, 1 its
   parameters dropped (a switch without any gets one), 2 a switch's first case dropped, 3 entry point `index` moved
   to event 0. Empty (null) when the mutation doesn't apply. *>
fn char[] mutated(char[] data, sz mutation, sz index) @local
{
	evfl::Document document = evfl::read(tmem, data)!!;
	evfl::Flowchart* flowchart = document.flowchart;
	if (mutation == 3)
	{
		if (index >= flowchart.entry_points.len()) return {};
		flowchart.entry_points.get_ref(index).main_event = 0;
		return evfl::write(tmem, &document)!!;
	}
	evfl::Event* event = flowchart.events.get_ref(index);
	switch (mutation)
	{
		case 0:
			ushort* next = event.next_ref();
			if (next == null) return {};
			*next = evfl::NONE;
		case 1:
			switch (event.kind)
			{
				case ACTION: event.action.params = null;
				case SUB_FLOW: event.sub_flow.params = null;
				case SWITCH:
					event.switch_event.params = event.switch_event.params
						? null
						: evfl::container_from(tmem, { { "Extra", evfl::int_param(1) } });
				default: return {};
			}
		default:
			if (event.kind != SWITCH || event.switch_event.cases.len() == 0) return {};
			event.switch_event.cases.remove_at(0);
	}
	return evfl::write(tmem, &document)!!;
}

<* The harness's mutation lines for `name`, appended to `output`. *>
fn usz run_mutations(DString* output, String name, char[] data) @local
{
	EditKind[] kinds = edits_for(name);
	if (kinds.len == 0) return 0;
	sz event_count = evfl::read(tmem, data)!!.flowchart.events.len();
	usz line_count = 0;
	for (sz mutation = 0; mutation < 4; mutation++)
	{
		for (sz index = 0; index < event_count; index++)
		{
			char[] copy = mutated(data, mutation, index);
			if (copy.ptr == null) continue;
			DString line;
			line.init(tmem);
			line.appendf("%s#%d.%d", name, mutation, index);
			foreach (kind : kinds) report(&line, EDIT_LABELS[kind.ordinal], kind, copy);
			output.append(line.str_view());
			output.append('\n');
			line_count++;
		}
	}
	return line_count;
}

fn void same_results_as_zig_on_every_game_flow() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("faststart_test: extracted romfs not found, skipped");
		return;
	}
	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	String folder = GAME_ROMFS +++ "/Event/EventFlow";
	String[] names = fs::list_dir_sorted(mem, folder)!!;
	defer fs::free_names(mem, names);

	DString output;
	output.init(mem);
	defer output.free();
	DString game_flow_lines; // the lines of the four targeted flows
	game_flow_lines.init(mem);
	defer game_flow_lines.free();
	usz line_count = 0;
	foreach (name : names)
	{
		if (!name.ends_with(".bfevfl.zs")) continue;
		@pool()
		{
			String flow_name = name[:name.len - 3];
			char[] compressed = fs::read_all(tmem, folder.tconcat("/").tconcat(flow_name).tconcat(".zs"))!!;
			char[] data = zs.decompress(tmem, compressed)!!.data;
			DString line;
			line.init(tmem);
			run_scenario(&line, flow_name, data);
			if (edits_for(flow_name).len > 0) game_flow_lines.append(line.str_view());
			output.append(line.str_view());
			output.append('\n');
			line_count++;
			line_count += run_mutations(&output, flow_name, data);
		};
	}

	String? dump_path = env::get_var(mem, "GOGGLES_FASTSTART_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, output.str_view())!!;
	}
	foreach (expected : ZIG_GAME_FLOW_RESULTS)
	{
		assert(game_flow_lines.str_view().contains(expected), "not as Zig wrote it: %s", expected);
	}
	assert(line_count == ZIG_LINE_COUNT, "%d lines, Zig had %d", line_count, ZIG_LINE_COUNT);
	assert(fingerprint(output.str_view()) == ZIG_OUTPUT_FINGERPRINT, "the game flows' results differ from Zig's");
}
