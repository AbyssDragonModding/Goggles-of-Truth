// Tests for goggles::archipelago::slot_seed (src/archipelago/slot_seed.c3): a room's scouted items become every shuffled
// location's item, and the generator makes the seed with exactly those. Debug builds only (GOGGLES_ARCHIPELAGO).
module goggles::tests::archipelago::slot_seed_test @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::slot_seed, goggles::archipelago::slot_plan, goggles::archipelago::world_data;
import goggles::archipelago::archipelago_item, goggles::archipelago::item_model;
import goggles::game::world, goggles::generator::fill, goggles::generator::generator;
import goggles::settings::settings, goggles::settings::table, goggles::logic::logic;
import goggles::core::fs, goggles::core::progress, goggles::platform::env;
import goggles::platform::archipelago, std::os::env, goggles::archipelago::delivery, goggles::generator::patches;
import std::collections::list, std::io, std::time, std::io::path, std::thread, std::encoding::json, std::collections::object;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";
const String SEED = "slot-seed-test";

<*
 A room for `plan`, as the server would answer the scouts: every reachable shuffled location, each fifth holding another
 player's item, the rest this player's pool in order (so the items the fifths would have held went to other worlds).
*>
fn Scout[] room_for(Plan* plan) @local
{
	bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
	ushort[] copies = mem::temp_array(ushort, (sz)plan.world.items.count());
	foreach (item : plan.pool) copies[item]++;
	slot_plan::set_aside_unreachable_junk(tmem, plan, unreachable, copies);
	List{ItemId} own_items;
	own_items.tinit();
	foreach (usz item, count : copies) for (usz copy = 0; copy < count; copy++) own_items.push((ItemId)item);
	List{Scout} scouts;
	scouts.tinit();
	usz next_own = 0;
	foreach (usz spot, index : plan.shuffled)
	{
		if (unreachable[index]) continue;
		long location_id = world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id);
		if (spot % 5 == 4)
		{
			scouts.push({ .location_id = location_id, .item_id = 12345, .own = false });
			continue;
		}
		ItemId item = own_items[(sz)next_own++];
		scouts.push({ .location_id = location_id,
			.item_id = world_data::stable_id(world_data::ITEM_ID_BASE, plan.world.items.name(item)), .own = true });
	}
	return scouts.array_view();
}

fn void a_rooms_items_fill_every_shuffled_location() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("slot_seed_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	world_data::add_generator_items(game_world, tmem, &&(String){})!!;
	// the default settings, and the Potsanity preset (spots the logic never reaches)
	foreach (int preset : (int[]){ -1, 2 })
	{
		@pool()
		{
			Settings chosen = settings::defaults();
			if (preset >= 0) chosen = settings::apply_preset(chosen, &table::PRESETS[preset]);
			DynamicArenaAllocator arena;
			arena.init(mem, 256 * 1024);
			defer arena.free();
			Plan* plan = slot_plan::make_plan(&arena, game_world, &chosen, SEED)!!;
			Scout[] scouts = room_for(plan);
			String problem;
			SlotPlacements placements = slot_seed::placements_for_scouts(tmem, plan, scouts, tmem, &problem)!!;
			usz unreachable = 0;
			foreach (flag : slot_plan::never_reachable_spots(tmem, plan)) if (flag) unreachable++;
			assert(placements.own_items + placements.stand_ins == scouts.len);
			assert(placements.stand_ins > 0 && placements.set_aside_junk == unreachable, "preset %d: %d junk for %d spots",
				preset, placements.set_aside_junk, unreachable);
			if (preset >= 0) assert(unreachable > 0, "the Potsanity preset has spots the logic never reaches");
			foreach (usz index, item : placements.items_at)
			{
				assert((item != fill::NO_ITEM) == plan.is_shuffled[index], "preset %d: %s", preset, plan.location(index).name);
			}

			// a room that isn't this slot's is refused, saying why
			Scout[] wrong = mem::temp_array(Scout, scouts.len);
			wrong[..] = scouts[..];
			wrong[0].location_id = 1;
			assert(@catch(slot_seed::placements_for_scouts(tmem, plan, wrong, tmem, &problem)) == slot_seed::SLOT_MISMATCH);
			assert(problem.contains("location this game doesn't"), "%s", problem);
			assert(@catch(slot_seed::placements_for_scouts(tmem, plan, scouts[1..], tmem, &problem)) == slot_seed::SLOT_MISMATCH);
			assert(problem.contains("said nothing about"), "%s", problem);
			wrong[..] = scouts[..];
			foreach (&scout : wrong) if (scout.own) scout.item_id = scouts[0].own ? scouts[0].item_id : scout.item_id;
			if (scouts[0].own)
			{
				assert(@catch(slot_seed::placements_for_scouts(tmem, plan, wrong, tmem, &problem)) == slot_seed::SLOT_MISMATCH);
				assert(problem.contains("more of"), "%s", problem);
			}
		};
	}
}

<* The generator makes a slot's seed with exactly the given items, with the slot's seed name and settings. *>
fn void a_slot_seed_holds_the_rooms_items() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("slot_seed_test: extracted romfs not found, skipped");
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
		Plan* plan = slot_plan::make_plan(&arena, game_world, &chosen, SEED)!!;
		String problem;
		SlotPlacements placements = slot_seed::placements_for_scouts(tmem, plan, room_for(plan), tmem, &problem)!!;

		Path temporary_root = path::temp_directory(tmem)!!;
		String out_dir = fs::join(tmem, (String)temporary_root, string::tformat("goggles_slot_seed_test_%d", (long)time::now()));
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
			.seed = SEED,
			.mod_name = "SlotSeedTest",
			.given_placements = placements.items_at,
			.given_placements_note = "Archipelago slot (test)",
		};
		Progress reporter = progress::silent();
		Result made = generator::generate(mem, mem, &environment, request, game_world, &reporter)!!;
		defer made.free(mem);
		// every shuffled location holds the given item
		usz matched = 0;
		foreach (placed : made.placement)
		{
			foreach (usz index, &location : game_world.locations)
			{
				if (location.id != placed.location) continue;
				assert(placed.item == game_world.items.name(placements.items_at[index]), "%s holds %s, given %s",
					location.name, placed.item, game_world.items.name(placements.items_at[index]));
				matched++;
			}
		}
		assert(matched == (usz)plan.shuffled.len(), "%d of %d placements", matched, plan.shuffled.len());
		String settings_txt = (String)fs::read_all(tmem, fs::join(tmem, made.mod_root, "settings.txt"))!!;
		assert(settings_txt.contains("Test placements: Archipelago slot (test)"), "%s", settings_txt);
		// other players' items lie there as the Archipelago item: its model, textures and actor are in the seed
		usz archipelago_items = 0;
		foreach (placed : made.placement) if (placed.item == archipelago_item::ITEM_KEY) archipelago_items++;
		assert(archipelago_items > 0 && archipelago_items <= placements.stand_ins, "%d Archipelago items, %d stand-ins",
			archipelago_items, placements.stand_ins);
		String romfs = fs::join(tmem, made.mod_root, "romfs");
		assert(fs::exists(fs::join(tmem, romfs, "Model/Item_Archipelago.Item_Ocarina_Time.bfres.zs")));
		assert(fs::exists(fs::join(tmem, romfs, "Pack/Actor/Item_Archipelago.pack.zs")));
		foreach (map : item_model::TEXTURE_MAPS)
		{
			String texture = string::tformat("Tex/Mt_Item_APMultiworld_%s.bntx.zs", map.name);
			assert(fs::exists(fs::join(tmem, romfs, texture)), "%s missing", texture);
		}
	};
}

<*
 The whole step against a real room, only when GOGGLES_AP_TEST_ROOM is "address|slot name" (a local Archipelago server
 hosting a room with that Goggles of Truth slot; docs/ARCHIPELAGO.md): connect, read the slot data, scout every
 location, make the placements and the seed. Leaves each location's item ("location id=item key", or "=other" for
 another player's) in build/archipelago/live_slot_placements.txt, for comparing with the room's spoiler.
*>
fn void a_live_rooms_slot_makes_its_seed() @test
{
	String? room = std::os::env::tget_var("GOGGLES_AP_TEST_ROOM");
	if (catch room) return;
	if (!fs::exists(GAME_ROMFS)) return;
	@pool()
	{
		String[] parts = room.tsplit("|");
		assert(parts.len == 2, "GOGGLES_AP_TEST_ROOM is address|slot name");
		archipelago::connect(parts[0], parts[1], "", { "seed", "settings_string", "locations_hash", "incoming", "own_items" });
		defer archipelago::disconnect();
		for (usz wait = 0; wait < 200 && archipelago::status() != AUTHENTICATED; wait++) (void)thread::sleep_ms(100);
		while (try line = archipelago::next_log_line(tmem)) io::printfn("ap: %s", line.text);
		assert(archipelago::status() == AUTHENTICATED, "the room didn't accept the slot");
		String seed;
		String settings_string;
		String room_hash;
		for (usz wait = 0; wait < 50; wait++)
		{
			if (try raw = archipelago::slot_data(tmem, "locations_hash")) break;
			(void)thread::sleep_ms(100);
		}
		seed = json::tparse(archipelago::slot_data(tmem, "seed")!!)!!.s;
		settings_string = json::tparse(archipelago::slot_data(tmem, "settings_string")!!)!!.s;
		room_hash = json::tparse(archipelago::slot_data(tmem, "locations_hash")!!)!!.s;

		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		world_data::add_generator_items(game_world, tmem, &&(String){})!!;
		assert(room_hash == string::tformat("%016x", slot_plan::locations_hash(game_world)), "another scan's room");
		Settings chosen = settings::from_string(tmem, settings_string)!!;
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		Plan* plan = slot_plan::make_plan(&arena, game_world, &chosen, seed)!!;
		bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
		List{long} location_ids;
		location_ids.tinit();
		foreach (index : plan.shuffled)
		{
			if (!unreachable[index]) location_ids.push(world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id));
		}
		archipelago::scout_locations(location_ids.array_view());
		List{Scout} scouts;
		scouts.tinit();
		int own_player = archipelago::player_id();
		for (usz wait = 0; wait < 200 && scouts.len() < location_ids.len(); wait++)
		{
			while (try scouted = archipelago::next_scouted_item(tmem))
			{
				scouts.push({ .location_id = scouted.location_id, .item_id = scouted.item_id, .own = scouted.player == own_player });
			}
			if (scouts.len() < location_ids.len()) (void)thread::sleep_ms(100);
		}
		assert(scouts.len() == location_ids.len(), "%d of %d answers", scouts.len(), location_ids.len());
		String problem;
		SlotPlacements placements = slot_seed::placements_for_scouts(tmem, plan, scouts.array_view(), tmem, &problem)!!;
		io::printfn("live room: seed %s, %d own items, %d other players', %d set-aside junk", seed, placements.own_items,
			placements.stand_ins, placements.set_aside_junk);
		DString listing;
		listing.tinit();
		foreach (scout : scouts)
		{
			listing.appendf("%d=", scout.location_id);
			if (!scout.own)
			{
				listing.append("other\n");
				continue;
			}
			foreach (usz index, &location : game_world.locations)
			{
				if (world_data::stable_id(world_data::LOCATION_ID_BASE, location.id) != scout.location_id) continue;
				listing.appendf("%s\n", game_world.items.name(placements.items_at[index]));
			}
		}
		(void)fs::make_path("build/archipelago");
		fs::write_all("build/archipelago/live_slot_placements.txt", listing.str_view())!!;

		// sending checks (step 6): the room says back that they are checked. The first three locations, and the first
		// rock, bush, tree and cow the slot has (Rocksanity, Grasssanity, Treesanity and Cowsanity, in Archipelago
		// slots since 0.9.2)
		List{long} to_send;
		to_send.tinit();
		foreach (id : location_ids.array_view()[:3]) to_send.push(id);
		// (" Tree " alone would be the Great Deku Tree's spots too)
		foreach (kind : (String[]){ " Rock ", " Grass ", " Child Tree ", " Adult Tree ", " Cow " })
		{
			usz of_kind = 0;
			foreach (index : plan.shuffled)
			{
				if (unreachable[index] || !plan.location(index).name.contains(kind)) continue;
				long id = world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id);
				if (of_kind == 0 && !to_send.contains(id)) to_send.push(id);
				of_kind++;
			}
			io::printfn("live room: %d shuffled%slocations", of_kind, kind);
		}
		long[] sent = to_send.array_view();
		archipelago::send_checks(sent);
		List{long} echoed;
		echoed.tinit();
		for (usz wait = 0; wait < 100 && echoed.len() < sent.len; wait++)
		{
			while (try location_id = archipelago::next_checked_location())
			{
				if (!echoed.contains(location_id)) echoed.push(location_id);
			}
			if (echoed.len() < sent.len) (void)thread::sleep_ms(100);
		}
		foreach (id : sent) assert(echoed.contains(id), "the room didn't take check %d", id);

		Path temporary_root = path::temp_directory(tmem)!!;
		String out_dir = fs::join(tmem, (String)temporary_root, string::tformat("goggles_live_slot_%d", (long)time::now()));
		fs::make_path(out_dir)!!;
		defer (void)fs::delete_tree(out_dir);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = fs::join(tmem, out_dir, "app") };
		// the slot's items in other worlds: one mailbox record each, every one of them an item this game knows
		Incoming[] incoming = delivery::parse_incoming(tmem, archipelago::slot_data(tmem, "incoming")!!)!!;
		OwnItem[] own_items = delivery::parse_own_items(tmem, archipelago::slot_data(tmem, "own_items")!!)!!;
		String unknown;
		RemoteItem[] remote_items = delivery::remote_items_for(tmem, game_world, incoming, &unknown)!!;
		usz own_in_room = 0;
		foreach (scout : scouts) if (scout.own) own_in_room++;
		assert(own_items.len == own_in_room, "%d own items in the slot data, %d scouted", own_items.len, own_in_room);
		io::printfn("slot_seed_test: %d items in other worlds, %d in this one", incoming.len, own_items.len);
		Request request = {
			.game_path = GAME_ROMFS, .out_dir = out_dir, .settings = chosen, .seed = seed, .mod_name = "LiveSlot",
			.given_placements = placements.items_at, .given_placements_note = "Archipelago slot (live test)",
			.remote_items = remote_items, .is_archipelago_slot = true,
		};
		Progress reporter = progress::silent();
		Result made = generator::generate(mem, mem, &environment, request, game_world, &reporter)!!;
		defer made.free(mem);
		assert(made.placement.len == (usz)plan.shuffled.len());
	};
}
