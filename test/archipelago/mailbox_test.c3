// Tests for goggles::archipelago::mailbox (src/archipelago/mailbox.c3): a slot's seed gets the flags, the hand-overs,
// the event rows, the watcher and the goal flag, and every item a pool can hold can be handed over. The game itself is
// not run here: in-game behaviour still needs a test. Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::mailbox_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::mailbox, goggles::archipelago::slot_seed, goggles::archipelago::slot_plan;
import goggles::archipelago::world_data;
import goggles::game::world, goggles::generator::fill, goggles::generator::generator, goggles::generator::patches;
import goggles::generator::gamedata;
import goggles::settings::settings, goggles::settings::table, goggles::logic::logic;
import goggles::formats::ainb, goggles::formats::evfl, goggles::formats::byml, goggles::formats::zstd;
import goggles::core::fs, goggles::core::progress, goggles::core::hash, goggles::platform::env;
import std::collections::list, std::io, std::time, std::io::path;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn void keys_are_twelve_hex_digits_and_differ() @test
{
	String first = mailbox::record_key(tmem, 2, 0x48_0000_1234);
	String other_player = mailbox::record_key(tmem, 3, 0x48_0000_1234);
	String other_location = mailbox::record_key(tmem, 2, 0x48_0000_1235);
	assert(first.len == 12 && other_player.len == 12, "%s", first);
	assert(first != other_player && first != other_location, "%s %s %s", first, other_player, other_location);
	assert(first == mailbox::record_key(tmem, 2, 0x48_0000_1234), "the same find gets the same key");
	assert(mailbox::received_flag(tmem, first) == string::tformat("RandoAP.Recv.%s", first));
}

<* The game's MainUpdate keeps running its first part, now beside the watcher. *>
fn void the_watcher_runs_beside_main_update() @test
{
	String file = GAME_ROMFS +++ "Sequence/MainUpdate.module.ainb";
	if (!fs::exists(file))
	{
		io::printn("mailbox_test: extracted romfs not found, skipped");
		return;
	}
	@pool()
	{
		char[] original = fs::read_all(tmem, file)!!;
		ushort root = ainb::command_root_node(original, "Root")!!;
		ainb::Plug[] before = ainb::node_plugs(tmem, original, root, ainb::PLUG_KIND_CHILD)!!;
		usz count = (usz)ainb::node_count(original)!!;
		char[] watched = mailbox::main_update_with_watcher(tmem, original)!!;
		assert((usz)ainb::node_count(watched)!! == count + 7);
		ainb::Plug[] after = ainb::node_plugs(tmem, watched, root, ainb::PLUG_KIND_CHILD)!!;
		assert(after.len == before.len && after[0].target_node == count, "the root's first child is the wrapper");
		for (usz i = 1; i < after.len; i++) assert(after[i].target_node == before[i].target_node);
		ainb::Plug[] wrapped = ainb::node_plugs(tmem, watched, count, ainb::PLUG_KIND_CHILD)!!;
		assert(wrapped.len == 2 && wrapped[0].target_node == before[0].target_node && wrapped[1].target_node == count + 2);
		String[] types = { "SeqQueryGetNonStructGameDataBool", "", "", "SeqOneShotRequestEvent",
			"SeqOneShotSetNonStructGameDataBool", "SeqExecuteGenericDummyAction" };
		foreach (place, type : types) assert(ainb::node_type_name(watched, count + 1 + (usz)place)!! == type, "node %d", place);
		ainb::Plug[] choices = ainb::node_plugs(tmem, watched, count + 2, ainb::PLUG_KIND_CHILD)!!;
		assert(choices.len == 2 && choices[0].name == "True" && choices[0].target_node == count + 3);
		// a second watcher is refused? no: the file only grows, so the generator adds it once (a fresh seed's files)
		assert(ainb::can_append_nodes(watched), "the watched file is still a valid AINB");
	};
}

<* The seed's version of `rel` (decompressed when it ends in .zs). *>
fn char[] seed_file(World* game_world, String mod_root, String rel) @local
{
	char[] data = fs::read_all(tmem, fs::join(tmem, fs::join(tmem, mod_root, "romfs"), rel))!!;
	if (!rel.ends_with(".zs")) return data;
	return game_world.zs.decompress(tmem, data)!!.data;
}

fn evfl::Flowchart* seed_flowchart(World* game_world, String mod_root, String rel) @local
{
	evfl::Document document = evfl::read(tmem, seed_file(game_world, mod_root, rel))!!;
	assert(document.flowchart != null, "%s has a flowchart", rel);
	return document.flowchart;
}

<* A seed that can receive one of every item its pool holds (each style of hand-over), and its files. *>
fn void a_slot_seed_has_its_mailbox() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("mailbox_test: extracted romfs not found, skipped");
		return;
	}
	@pool()
	{
		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		world_data::add_generator_items(game_world, tmem, &&(String){})!!;
		Settings chosen = settings::apply_preset(settings::defaults(), &table::PRESETS[2]);
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		Plan* plan = slot_plan::make_plan(&arena, game_world, &chosen, "mailbox-test")!!;

		// one record per item kind of the pool, as if another player had found each
		List{RemoteItem} remote;
		remote.tinit();
		bool[] listed = mem::temp_array(bool, game_world.items.count());
		foreach (item : plan.pool)
		{
			if (listed[item]) continue;
			listed[item] = true;
			remote.push({ .key = mailbox::record_key(tmem, 2, (long)remote.len()), .item = item });
		}
		assert(remote.len() > 50, "%d kinds of items", remote.len());

		Path temporary_root = path::temp_directory(tmem)!!;
		String out_dir = fs::join(tmem, (String)temporary_root, string::tformat("goggles_mailbox_test_%d", (long)time::now()));
		fs::make_path(out_dir)!!;
		defer (void)fs::delete_tree(out_dir);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, out_dir, "app") };
		Request request = {
			.game_path = GAME_ROMFS,
			.out_dir = out_dir,
			.settings = settings::from_string(tmem, settings::to_string(tmem, &chosen))!!,
			.seed = "mailbox-test",
			.mod_name = "MailboxTest",
			.remote_items = remote.array_view(),
			.no_file_cache = true,
		};
		Progress reporter = progress::silent();
		Result made = generator::generate(mem, mem, &environment, request, game_world, &reporter)!!;
		defer made.free(mem);

		// every record has its entry, and the dispatcher goes through them all
		evfl::Flowchart* gets = seed_flowchart(game_world, made.mod_root, mailbox::GET_FLOW_PATH);
		foreach (record : remote)
		{
			evfl::EntryPoint* entry = gets.entry_point(mailbox::entry_name(tmem, record.key))!!;
			assert(entry.main_event != evfl::NONE, "%s's entry is empty", game_world.items.name(record.item));
		}
		evfl::EntryPoint* dispatch = gets.entry_point(mailbox::DISPATCH_ENTRY)!!;
		usz checks = 0;
		foreach (event : gets.events) if (event.name.ends_with("_DispatchRecv")) checks++;
		assert(checks == (usz)remote.len() && dispatch.main_event != evfl::NONE, "%d dispatch checks", checks);

		// the goal flag follows Ganon's death
		evfl::Flowchart* ganon = seed_flowchart(game_world, made.mod_root, mailbox::GOAL_FLOW_PATH);
		ushort complete = ganon.event_by_name(mailbox::GOAL_EVENT)!!;
		ushort mark = ganon.events[complete].action.next;
		assert(ganon.events[mark].name == "RandoAP_Goal", "%s follows the Complete step", ganon.events[mark].name);

		// the watcher is in the seed's MainUpdate
		char[] main_update = seed_file(game_world, made.mod_root, mailbox::MAIN_UPDATE_PATH);
		char[] game_main_update = fs::read_all(tmem, GAME_ROMFS +++ mailbox::MAIN_UPDATE_PATH)!!;
		assert(ainb::node_count(main_update)!! == ainb::node_count(game_main_update)!! + 7);

		// the flags are in the save data
		String rel = game_world.find(tmem, "GameData", "GameDataList")!!;
		byml::Document save_data = byml::load(tmem, seed_file(game_world, made.mod_root, rel))!!;
		byml::Array* bools = save_data.root.dict.get_dict("Data")!!.get_array("Bool")!!;
		String[] flags = { mailbox::SIGNAL_FLAG, mailbox::GOAL_FLAG, mailbox::received_flag(tmem, remote[0].key),
			mailbox::got_flag(tmem, remote[remote.len() - 1].key) };
		foreach (flag : flags)
		{
			bool found = false;
			foreach (row : bools.items)
			{
				if ((row.as_dict()!!.get_int("Hash") ?? -1) == (int128)hash::murmur3_flag_hash(flag)) found = true;
			}
			assert(found, "%s is in the save data", flag);
		}

		// the dispatcher's event rows
		foreach (table : (String[]){ "EventSetting", "GameAnalyzedEventInfo" })
		{
			foreach (name : game_world.files.list_dir(tmem, "RSDB")!!)
			{
				if (!name.starts_with(table) || name[table.len] != '.') continue;
				byml::Document rows = byml::load(tmem, seed_file(game_world, made.mod_root, string::tformat("RSDB/%s", name)))!!;
				byml::Array* list = rows.root.kind == ARRAY ? rows.root.array : rows.root.dict.entries[0].value.array;
				usz found = 0;
				foreach (row : list.items)
				{
					byml::Dict* dict = row.as_dict()!!;
					if ((dict.get_string("__RowId") ?? "") != mailbox::DISPATCH_ENTRY) continue;
					found++;
					if (table != "GameAnalyzedEventInfo") continue;
					// the flows the item gets call (the game loads them before the event)
					byml::Array* called = dict.get_array("SubFlowList")!!;
					DString names;
					names.tinit();
					foreach (flow : called.items) names.appendf("%s ", flow.as_string()!!);
					io::printfn("mailbox_test: RandoAP_Dispatch calls %s", names);
					assert(called.items.len() >= 2, "%s", names);
				}
				assert(found == 1, "%s has the dispatcher once", table);
			}
		}
	};
}

<* A slot seed in a room where no other world holds this slot's items: still the mailbox's shared flags and watcher, so
   the window knows the game runs this slot's seed (and sees the goal). *>
fn void a_slot_seed_with_nothing_to_receive_still_has_its_mailbox() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("mailbox_test: extracted romfs not found, skipped");
		return;
	}
	@pool()
	{
		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		world_data::add_generator_items(game_world, tmem, &&(String){})!!;
		Settings chosen = settings::apply_preset(settings::defaults(), &table::PRESETS[2]);
		Path temporary_root = path::temp_directory(tmem)!!;
		String out_dir = fs::join(tmem, (String)temporary_root, string::tformat("goggles_mailbox_empty_test_%d", (long)time::now()));
		fs::make_path(out_dir)!!;
		defer (void)fs::delete_tree(out_dir);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, out_dir, "app") };
		Request request = {
			.game_path = GAME_ROMFS,
			.out_dir = out_dir,
			.settings = settings::from_string(tmem, settings::to_string(tmem, &chosen))!!,
			.seed = "mailbox-empty-test",
			.mod_name = "MailboxEmptyTest",
			.is_archipelago_slot = true,
			.no_file_cache = true,
		};
		Progress reporter = progress::silent();
		Result made = generator::generate(mem, mem, &environment, request, game_world, &reporter)!!;
		defer made.free(mem);

		String rel = game_world.find(tmem, "GameData", "GameDataList")!!;
		byml::Document save_data = byml::load(tmem, seed_file(game_world, made.mod_root, rel))!!;
		byml::Array* bools = save_data.root.dict.get_dict("Data")!!.get_array("Bool")!!;
		foreach (flag : (String[]){ mailbox::SIGNAL_FLAG, mailbox::GOAL_FLAG })
		{
			bool found = false;
			foreach (row : bools.items)
			{
				if ((row.as_dict()!!.get_int("Hash") ?? -1) == (int128)hash::murmur3_flag_hash(flag)) found = true;
			}
			assert(found, "%s is in the save data", flag);
		}
		char[] main_update = seed_file(game_world, made.mod_root, mailbox::MAIN_UPDATE_PATH);
		char[] game_main_update = fs::read_all(tmem, GAME_ROMFS +++ mailbox::MAIN_UPDATE_PATH)!!;
		assert(ainb::node_count(main_update)!! == ainb::node_count(game_main_update)!! + 7, "the watcher is there");
	};
}
