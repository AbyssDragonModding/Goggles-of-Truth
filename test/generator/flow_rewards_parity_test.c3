// Game-flow parity of goggles::generator::great_fairy_rewards, ocarina_handover and rewardmenu with the Zig code.
//
// `same_results_as_zig_on_the_game_flows` pins the output of a throwaway Zig program built from the frozen evfl.zig,
// flows.zig, Progress.zig, great_fairy_rewards.zig, ocarina_handover.zig and rewardmenu.zig (with a stub patchset.zig
// holding the flows in a map). On the extracted romfs's 914 Event/EventFlow/*.bfevfl.zs it ran, for every flow: the
// Great Fairy reward patch (with the flow's own fountain, else fountain `index % 6`) and the patch again on its
// output, the Triforce mark patch and again on its output, the Ocarina hand-over patch with three Ocarinas (one
// naming the flow's first string parameter of a sub flow call) and again on its output, and the chest patch with two
// Ocarinas; then every fountain flow with every fountain's reward (6 x 6), the two chest scenes with 0, 1 and 3
// Ocarinas, and rewardmenu over every hand-over call naming an actor in the game's flows (one run per actor, all in
// one patch set, plus a silent hand-over and the Deku Tree's own menu), with every log line and every changed file.
// Each line holds the FNV-1a 64 of each written flow, or the fault and failure message. 1116 lines; the test checks
// the line count, the first line and the fingerprint of all of them. Skipped without the romfs. Set
// GOGGLES_FLOW_REWARDS_DUMP to a file path to have it write its lines there for comparison.
module goggles::tests::generator::flow_rewards_parity;
import goggles::generator::great_fairy_rewards;
import goggles::generator::ocarina_handover;
import goggles::generator::rewardmenu;
import goggles::generator::flows;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::evfl;
import goggles::formats::zstd;
import goggles::core::progress;
import goggles::core::fs;
import std::io, std::os::env, std::collections::list, std::collections::map;

alias RelList = List{String};

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

const usz ZIG_LINE_COUNT = 1116;
const ulong ZIG_OUTPUT_FINGERPRINT = 0x164273082cb8dab8;
const String ZIG_FIRST_LINE = "ActionGuide.bfevfl"
	"|gf:err:NotAsExpected:Dm_FairyFountain_Power: expected 1 check of IsGet.Item_FairyBless_MP before the healing scene, found 0"
	"|tf:err:NotAsExpected:TriForcePoint: expected 1 branch on the fountain leading to a Din's Fire check, found 0 branches and 0 checks"
	"|ho:err:NotAsExpected:Event/EventFlow/ActionGuide.bfevfl.zs: no hand-over of an Ocarina's display actor"
	"|ch:err:NotAsExpected:Event/EventFlow/ActionGuide.bfevfl.zs: no item guide call for the chest's item";

<* FNV-1a 64 (the harness's fingerprint). *>
fn ulong fingerprint(char[] data) @local
{
	ulong hash = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	return hash;
}

<* Appends "|<label>:ok:<fnv>" or "|<label>:err:<fault>:<message>"; returns the bytes when there are some. *>
macro char[]? @put_result(DString* line, String label, #result, Progress* used)
{
	char[]? result = #result;
	if (catch failure = result)
	{
		line.appendf("|%s:err:%s:%s", label, patchset::patch_fault_name(failure), used.failure_message());
		return failure~;
	}
	line.appendf("|%s:ok:%016x", label, fingerprint(result));
	return result;
}

<* The first string parameter of the first sub flow call that has one (the per-flow "display actor"). *>
fn String first_string_of_a_call(char[] data) @local
{
	evfl::Document? document = evfl::read(tmem, data);
	if (catch document) return "Item_None_Display";
	if (document.flowchart == null) return "Item_None_Display";
	foreach (event : document.flowchart.events)
	{
		if (event.kind != SUB_FLOW || event.sub_flow.params == null) continue;
		foreach (item : event.sub_flow.params.items)
		{
			if (item.value.kind == STRING) return item.value.string;
		}
	}
	return "Item_None_Display";
}

fn void keep_log_line(void* context, String line) @local
{
	DString* log = context;
	log.append("|log:");
	log.append(line);
}

const Ocarina[3] CHEST_OCARINAS @local = {
	{ .display_actor = "Item_Rando_Ocarina_Fairy", .real_actor = "Item_Ocarina_Fairy" },
	{ .display_actor = "Item_Rando_Ocarina_Time", .real_actor = "Item_Ocarina_Time" },
	{ .display_actor = "Item_Ocarina_Fairy", .real_actor = "Item_Ocarina_Time" },
};

<* Part A: the line of one flow (`name` without ".zs", `index` in the sorted list). *>
fn void every_flow_line(DString* output, usz index, String name, char[] data) @local
{
	String stem = name[:name.index_of_char('.') ?? name.len];
	String rel = string::tformat("Event/EventFlow/%s.zs", name);
	DString line;
	line.tinit();
	line.append(name);

	GreatFairyFountain fountain = great_fairy_rewards::FOUNTAINS[index % 6];
	foreach (candidate : great_fairy_rewards::FOUNTAINS)
	{
		if (candidate.flow_name == stem) fountain = candidate;
	}
	Progress first = progress::silent();
	if (try changed = @put_result(&line, "gf", great_fairy_rewards::remember_reward_per_fountain(tmem, data, fountain, &first), &first))
	{
		Progress again = progress::silent();
		(void)@put_result(&line, "gf2", great_fairy_rewards::remember_reward_per_fountain(tmem, changed, fountain, &again), &again);
	}
	first = progress::silent();
	if (try changed = @put_result(&line, "tf", great_fairy_rewards::open_every_fountain_without_dins_fire(tmem, data, &first), &first))
	{
		Progress again = progress::silent();
		(void)@put_result(&line, "tf2", great_fairy_rewards::open_every_fountain_without_dins_fire(tmem, changed, &again), &again);
	}
	Ocarina[3] ocarinas = {
		{ .display_actor = "Item_Ocarina_Fairy", .real_actor = "Item_Ocarina_Time" },
		{ .display_actor = first_string_of_a_call(data), .real_actor = "Item_Ocarina_Fairy" },
		{ .display_actor = "Item_Ocarina_Time", .real_actor = "Item_Ocarina_Fairy" },
	};
	first = progress::silent();
	if (try changed = @put_result(&line, "ho", ocarina_handover::finish_hand_overs(tmem, data, &ocarinas, rel, &first), &first))
	{
		Progress again = progress::silent();
		(void)@put_result(&line, "ho2", ocarina_handover::finish_hand_overs(tmem, changed, &ocarinas, rel, &again), &again);
	}
	first = progress::silent();
	Ocarina[3] chest_ocarinas = CHEST_OCARINAS;
	(void)@put_result(&line, "ch", ocarina_handover::finish_chest_openings(tmem, data, chest_ocarinas[:2], rel, &first), &first);
	output.append(line.str_view());
	output.append('\n');
}

fn char[] flow_named(String[] names, char[][] datas, String wanted) @local
{
	foreach (index, name : names)
	{
		if (name == wanted) return datas[index];
	}
	return "";
}

fn void same_results_as_zig_on_the_game_flows() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("flow_rewards_parity_test: extracted romfs not found, skipped");
		return;
	}
	DynamicArenaAllocator keep_arena;
	keep_arena.init(mem, 1024 * 1024);
	defer keep_arena.free();
	Allocator keep = &keep_arena;

	char[] dictionary_pack = fs::read_all(mem, GAME_ROMFS +++ "/Pack/ZsDic.pack.zs")!!;
	defer alloc::free(mem, dictionary_pack);
	zstd::Context zs;
	zs.init(mem, dictionary_pack)!!;
	defer zs.free();
	String folder = GAME_ROMFS +++ "/Event/EventFlow";
	String[] listed = fs::list_dir_sorted(mem, folder)!!;
	defer fs::free_names(mem, listed);

	// every flow, decompressed, named without ".zs" (the Zig harness's list)
	List{String} names;
	names.init(keep);
	List{char[]} datas;
	datas.init(keep);
	foreach (file_name : listed)
	{
		if (!file_name.ends_with(".bfevfl.zs")) continue;
		@pool()
		{
			char[] compressed = fs::read_all(tmem, folder.tconcat("/").tconcat(file_name))!!;
			names.push(file_name[:file_name.len - 3].copy(keep));
			datas.push(zs.decompress(keep, compressed)!!.data);
		};
	}

	DString output;
	output.init(mem);
	defer output.free();

	// A: every flow
	foreach (index, name : names)
	{
		@pool() { every_flow_line(&output, (usz)index, name, datas[index]); };
	}

	// B: every fountain flow with every fountain's reward
	foreach (flow_fountain : great_fairy_rewards::FOUNTAINS)
	{
		foreach (reward_fountain : great_fairy_rewards::FOUNTAINS)
		{
			@pool()
			{
				char[] data = flow_named(names.array_view(), datas.array_view(), flow_fountain.flow_name.tconcat(".bfevfl"));
				output.appendf("gfm|%s|%s", flow_fountain.flow_name, reward_fountain.vanilla_reward);
				GreatFairyFountain config = { .flow_name = flow_fountain.flow_name,
					.vanilla_reward = reward_fountain.vanilla_reward, .reward_given_flag = reward_fountain.reward_given_flag };
				Progress used = progress::silent();
				(void)@put_result(&output, "r", great_fairy_rewards::remember_reward_per_fountain(tmem, data, config, &used), &used);
				output.append('\n');
			};
		}
	}

	// C: the chest scenes with 0, 1 and 3 Ocarinas
	foreach (rel : ocarina_handover::CHEST_FLOWS)
	{
		foreach (count : (usz[3]){ 0, 1, 3 })
		{
			@pool()
			{
				String file_name = fs::basename(rel);
				char[] data = flow_named(names.array_view(), datas.array_view(), file_name[:file_name.len - 3]);
				output.appendf("chn|%s|%d", rel, count);
				Progress used = progress::silent();
				Ocarina[3] chest_ocarinas = CHEST_OCARINAS;
				(void)@put_result(&output, "r", ocarina_handover::finish_chest_openings(tmem, data, chest_ocarinas[:count], rel, &used), &used);
				output.append('\n');
			};
		}
	}

	// D: rewardmenu over every hand-over call naming an actor in the game's flows
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	World game_world; // every flow is put in the set first: nothing is read from the game
	PatchSet patches;
	patches.init(keep, &scratch, &game_world);
	defer patches.free();
	HashMap{String, ulong} original_fingerprints;
	original_fingerprints.init(keep);
	List{String} rels;
	rels.init(keep);
	foreach (index, name : names)
	{
		String rel = string::format(keep, "Event/EventFlow/%s.zs", name);
		rels.push(rel);
		patches.emit_zs(rel, { .data = datas[index], .dictionary = zstd::NO_DICTIONARY }, datas[index])!!;
		original_fingerprints.set(rel, fingerprint(datas[index]));
	}
	List{String} actors;
	actors.init(keep);
	List{RelList} actor_rels;
	actor_rels.init(keep);
	String[3] hand_over_flows = { "GetPouchContent", "Dm_SY_GetInEvent", "Dm_SY_Get" };
	foreach (index, data : datas)
	{
		evfl::Document? document = evfl::read(keep, data);
		if (catch document) continue;
		if (document.flowchart == null) continue;
		foreach (event : document.flowchart.events)
		{
			if (event.kind != SUB_FLOW) continue;
			if (!flows::contains(&hand_over_flows, event.sub_flow.flowchart)) continue;
			if (event.sub_flow.params == null) continue;
			String? actor = event.sub_flow.params.get_string("ActorName");
			if (catch actor) continue;
			usz? known = flows::index_of(actors.array_view(), actor);
			sz actor_index;
			if (try known)
			{
				actor_index = (sz)known;
			}
			else
			{
				actors.push(actor);
				RelList new_list;
				new_list.init(keep);
				actor_rels.push(new_list);
				actor_index = actors.len() - 1;
			}
			RelList* rels_of_actor = actor_rels.get_ref(actor_index);
			if (!flows::contains(rels_of_actor.array_view(), rels[index])) rels_of_actor.push(rels[index]);
		}
	}
	List{RewardHandOver} hand_overs;
	hand_overs.init(keep);
	foreach (index, actor : actors)
	{
		hand_overs.push({ .location = string::format(keep, "HO%d", index), .rels = actor_rels[index].array_view(), .actor = actor });
	}
	String[2] silent_rels = { rels[0], rels[1] };
	hand_overs.push({ .location = "Silent", .rels = &silent_rels, .actor = "Item_Nothing_Here" });
	String[1] deku_tree_rels = { "Event/EventFlow/Dm_Kokiri_0130.bfevfl.zs" };
	hand_overs.push({ .location = "DekuTree", .rels = &deku_tree_rels, .actor = "Item_Stone_Forest" });

	foreach (hand_over : hand_overs)
	{
		DString log;
		log.init(mem);
		defer log.free();
		Progress used = { .context = &log, .write_fn = &keep_log_line };
		output.appendf("rm|%s|%s|%d|", hand_over.location, hand_over.actor, hand_over.rels.len);
		RewardHandOver[1] one = { hand_over };
		usz? count = rewardmenu::add_menu_after_reward_hand_overs(&patches, &one, &used);
		if (catch failure = count)
		{
			output.appendf("err:%s:%s", patchset::patch_fault_name(failure), used.failure_message());
		}
		else
		{
			output.appendf("%d", count);
		}
		output.append(log.str_view());
		output.append('\n');
	}
	String[] paths = patches.sorted_paths(mem);
	defer alloc::free(mem, paths);
	foreach (rel : paths)
	{
		char[] now = patches.current.get(rel)!!.data;
		if (fingerprint(now) == original_fingerprints.get(rel)!!) continue;
		output.appendf("rmfile|%s|%d|%016x\n", rel, now.len, fingerprint(now));
	}

	String? dump_path = env::get_var(mem, "GOGGLES_FLOW_REWARDS_DUMP");
	if (try dump_path)
	{
		defer alloc::free(mem, dump_path);
		fs::write_all(dump_path, output.str_view())!!;
	}
	String text = output.str_view();
	usz line_count = 0;
	foreach (byte : text) if (byte == '\n') line_count++;
	String first_line = text[:text.index_of_char('\n') ?? text.len];
	assert(line_count == ZIG_LINE_COUNT, "%d lines, Zig had %d", line_count, ZIG_LINE_COUNT);
	assert(first_line == ZIG_FIRST_LINE, "first line differs: %s", first_line);
	assert(fingerprint(text) == ZIG_OUTPUT_FINGERPRINT, "the results differ from Zig's");
}
