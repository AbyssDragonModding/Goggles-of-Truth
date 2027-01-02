// Cowsanity (0.9.2): which cows are checks and their gift flags (src/game/cow_spots.c3), the setting's switch in the
// fill, the rule (Epona's Song, and Malon's horse race for Link's house cow), the game scan and the flow edits
// (src/generator/patches_cows.c3) on the game's own flows. The tests on the game's files are skipped without the
// extracted game.
module goggles::tests::generator::cowsanity;
import goggles::game::world, goggles::game::cow_spots;
import goggles::generator::patches, goggles::generator::fill, goggles::generator::flows;
import goggles::logic::logic;
import goggles::formats::evfl, goggles::formats::zstd;
import goggles::settings::settings, goggles::settings::table;
import goggles::core::fs, goggles::core::progress;
import std::io, std::collections::list;

const String GAME_ROMFS @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* Loose game file `rel` (a .zs file), decompressed with the game's dictionaries; empty without the game. *>
fn char[] game_file(Allocator allocator, String rel) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String path = GAME_ROMFS.tconcat(rel);
	if (!fs::exists(dictionaries_path) || !fs::exists(path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	return context.decompress(allocator, fs::read_all(allocator, path)!!)!!.data;
}

fn void the_four_cow_actors_are_checks_with_a_flag_each() @test => @pool()
{
	assert(cow_spots::cow_actor_of("Animal_Cow")!!.kind == PLAIN);
	assert(cow_spots::cow_actor_of("Animal_Cow_LinkHouse")!!.kind == LINK_HOUSE);
	assert(cow_spots::cow_actor_of("Animal_Cow_GerudoValley")!!.kind == GERUDO);
	assert(cow_spots::cow_actor_of("Animal_Cow_GerudoFortress")!!.kind == GERUDO);
	assert(!cow_spots::is_shuffled_cow("Animal_Horse"));
	assert(@catch(cow_spots::cow_actor_of("Obj_Pot_A_01")) == cow_spots::NOT_A_COW);
	char[cow_spots::COW_GIFT_FLAG_BUFFER_LEN] buffer;
	assert(cow_spots::cow_gift_flag_name(&buffer, 2139721051512122393) == "Rando_CowGift_2139721051512122393");
	// the longest placement hash fits
	assert(cow_spots::cow_gift_flag_name(&buffer, 0xFFFF_FFFF_FFFF_FFFF) == "Rando_CowGift_18446744073709551615");
	assert(cow_spots::cow_gift_flag(tmem, 42) == "Rando_CowGift_42");
	assert(world::Kind.COW.tag_name() == "cow" && world::Category.COW.tag_name() == "cow");
}

fn void cowsanity_is_off_by_default_and_shuffles_the_cows() @test => @pool()
{
	Settings st = settings::defaults();
	assert(!st.flag(SHUFFLE_COWS));
	Location cow = { .kind = COW, .category = COW, .region = "KakarikoVillage", .ages = { .child = true } };
	assert(!fill::category_shuffled(&st, &cow));
	st.set(SHUFFLE_COWS, settings::boolean_value(true));
	assert(fill::category_shuffled(&st, &cow));
	// the cow hands its item over as a character's gift: not lying on the ground, a progressive item gives its tier
	assert(!fill::is_ground_spot(&cow));
	assert(fill::can_give_progressive(&st, &cow));
	// the presets since 0.9.2: Standard, Expert and Hell shuffle the cows, Beginner and Race don't
	foreach (&preset : table::PRESETS)
	{
		bool shuffles_cows = preset.name == "Standard" || preset.name == "Expert" || preset.name == "Hell";
		assert(settings::apply_preset(settings::defaults(), preset).flag(SHUFFLE_COWS) == shuffles_cows, "%s", preset.name);
	}
	Settings read_back = settings::from_string(tmem, settings::to_string(tmem, &st))!!;
	assert(read_back.flag(SHUFFLE_COWS));
}

fn void a_cow_needs_an_ocarina_and_eponas_song() @test
{
	ItemTable items;
	Location cow = { .kind = COW, .category = COW, .region = "KakarikoVillage", .ages = { .child = true },
		.id = "stage:KakarikoVillage:1" };
	LocationRule rule = fill::location_rule_for(&cow, &items);
	assert(rule.kind == OVERWORLD && rule.overworld.needs_epona_song && !rule.overworld.needs_horse_race);
	// Link's house cow is there once Malon's horse race is won
	Location link_house_cow = { .kind = COW, .category = COW, .region = "KokiriForest", .ages = { .adult = true },
		.id = "stage:KokiriForest:1", .presence = cow_spots::HORSE_RACE_RECORD_FLAG };
	assert(fill::location_rule_for(&link_house_cow, &items).overworld.needs_horse_race);

	Options options = logic::default_options();
	State s = logic::new_state(mem, logic::ITEM_COUNT, &options);
	defer s.deinit(mem);
	// Kokiri Forest (child Link starts there): the cow's song is all that's missing
	LocationRule forest_cow = logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true, .needs_epona_song = true });
	LocationRule forest_spot = logic::overworld_rule({ .region = KOKIRI_FOREST, .child = true, .kf_free = true });
	assert(logic::check(&s, forest_spot));
	assert(!logic::check(&s, forest_cow));
	// the song without an ocarina: no
	s.add(logic::Item.MELODY_EPONA_SONG.id());
	s.clear_cache();
	assert(!logic::check(&s, forest_cow));
	s.add(logic::Item.OCARINA_FAIRY.id());
	s.clear_cache();
	assert(logic::check(&s, forest_cow));
	// the rule's text keeps both flags
	LocationRule both = logic::overworld_rule({ .region = KOKIRI_FOREST, .adult = true, .needs_epona_song = true, .needs_horse_race = true });
	LocationRule back = logic::rule_from_text(both.to_text(tmem))!!;
	assert(back.overworld.needs_epona_song && back.overworld.needs_horse_race);
}

fn void the_game_scan_finds_twelve_cows_after_every_other_location() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("cowsanity_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	usz cows = 0;
	foreach (&location : game_world.locations)
	{
		if (location.kind != COW)
		{
			// the cows come after every other location, so a seed with Cowsanity off places every item as before
			assert(cows == 0, "%s after a cow", location.name);
			continue;
		}
		cows++;
		assert(location.category == COW && !location.has_dungeon() && location.stage_refs.len == 1, "%s", location.name);
		assert(location.name.contains(" Child Cow ") || location.name.contains(" Adult Cow "), "%s", location.name);
		assert(cow_spots::is_shuffled_cow(location.stage_actor), "%s: %s", location.name, location.stage_actor);
		assert(game_world.items.is_junk(location.vanilla), "%s", location.name);
	}
	// Lon Lon Ranch 2 + 2, Kakariko 1 (the adult ones left out), the two grottos 2 + 2, Gerudo Valley, the Gerudo
	// Fortress, Link's house
	assert(cows == 12, "%d cows", cows);
}

<* The events entry point `entry` of `chart` reaches. *>
fn evfl::Event*[] reached_events(evfl::Flowchart* chart, String entry) @local
{
	bool[] reached = chart.reach(tmem, chart.entry_point(entry)!!.main_event);
	List{evfl::Event*} out;
	out.tinit();
	foreach (index, is_reached : reached)
	{
		if (is_reached) out.push(chart.events.get_ref(index));
	}
	return out.array_view();
}

<* How many sub-flow calls of `flowchart`:`entry` the events of `events` make ("" for their own flow). *>
fn usz calls_to(evfl::Event*[] events, String flowchart, String entry) @local
{
	usz count = 0;
	foreach (event : events)
	{
		if (event.kind == SUB_FLOW && event.sub_flow.flowchart == flowchart && event.sub_flow.entry_point == entry) count++;
	}
	return count;
}

fn void each_cow_gets_its_own_gift_before_the_milk() @test => @pool()
{
	char[] cow_data = game_file(tmem, "Event/EventFlow/Animal_Cow.bfevfl.zs");
	char[] link_house_data = game_file(tmem, "Event/EventFlow/Animal_Cow_LinkHouse.bfevfl.zs");
	if (!cow_data.ptr || !link_house_data.ptr)
	{
		io::printn("cowsanity_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	evfl::Document cow_document = flows::read_flow(tmem, cow_data, "Animal_Cow", &quiet)!!;
	evfl::Document link_house_document = flows::read_flow(tmem, link_house_data, "Animal_Cow_LinkHouse", &quiet)!!;
	// both ranch cows (plain), Link's house cow and the two Gerudo cows
	patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow", 11, &quiet)!!;
	patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow", 12, &quiet)!!;
	patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow_LinkHouse", 13, &quiet)!!;
	patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow_GerudoValley", 14, &quiet)!!;
	patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow_GerudoFortress", 15, &quiet)!!;
	// a cow given its gift twice: refused, nothing half done counted on
	assert(!@ok(patches::add_cow_gift_to_flows(tmem, cow_document.flowchart, link_house_document.flowchart, "Animal_Cow", 11, &quiet)));
	flows::list_all_reached_calls(tmem, cow_document.flowchart);
	flows::list_all_reached_calls(tmem, link_house_document.flowchart);
	// written and read back as the game reads it
	evfl::Document cow_back = evfl::read(tmem, flows::write_back(tmem, &cow_document, "Animal_Cow", &quiet)!!)!!;
	evfl::Document link_house_back = evfl::read(tmem, flows::write_back(tmem, &link_house_document, "Animal_Cow_LinkHouse", &quiet)!!)!!;
	evfl::Flowchart* cow_flow = cow_back.flowchart;
	evfl::Flowchart* link_house_flow = link_house_back.flowchart;

	foreach (ulong hash : (ulong[]){ 11, 12, 13, 14, 15 })
	{
		String flag = cow_spots::cow_gift_flag(tmem, hash);
		String milk_entry = string::tformat("RandoCowMilk_%d", hash);
		evfl::Event*[] events = reached_events(cow_flow, milk_entry);
		// the flag's check: set, the milk as before; not set, the flag set then the item handed over
		evfl::Event* check = null;
		foreach (event : events)
		{
			if (cow_flow.is_query(event, "GameDataActor", "EventQueryIsGameDataBool") && event.switch_event.params.is_string("GameDataName", flag)) check = event;
		}
		assert(check && check.switch_event.cases.len() == 2, "%d: no flag check", hash);
		evfl::Event* milk;
		evfl::Event* mark;
		foreach (switch_case : check.switch_event.cases)
		{
			if (switch_case.value == 0) milk = cow_flow.events.get_ref(switch_case.event);
			if (switch_case.value == 1) mark = cow_flow.events.get_ref(switch_case.event);
		}
		assert(cow_flow.is_action(mark, "GameDataActor", "EventTriggerSetGameDataBool") && mark.action.params.is_string("GameDataName", flag));
		evfl::Event* give = cow_flow.events.get_ref(mark.action.next);
		assert(give.kind == SUB_FLOW && give.sub_flow.flowchart == "Dm_SY_GetInEvent" && give.sub_flow.entry_point == "GetInEvent_NotTurn_NotNpc");
		assert(give.name == string::tformat("RandoCowGive_%d", hash));
		// after the item, the event goes on as after the milk
		if (hash == 14 || hash == 15)
		{
			assert(milk.kind == SUB_FLOW && milk.sub_flow.entry_point == "PushToBottleMilk_LinkHouse0");
			assert(give.sub_flow.next == milk.sub_flow.next);
		}
		else
		{
			assert(cow_flow.is_action(milk, "EventSystemActor", "EventTransition"));
			assert(give.sub_flow.next == milk.action.next);
		}
	}
	// each plain cow's own event calls its copy, for its own actor
	assert(calls_to(reached_events(cow_flow, "RandoCow_11"), "", "RandoCowMilk_11") == 1);
	assert(calls_to(reached_events(cow_flow, "RandoCow_12"), "", "RandoCowMilk_12") == 1);
	assert(@ok(cow_flow.find_actor("Animal_Cow_Rando_11")) && @ok(cow_flow.find_actor("Animal_Cow_Rando_12")));
	// every other plain cow's event is as before
	assert(calls_to(reached_events(cow_flow, "GiveMilk"), "", "Cow_GiveMilk") == 1);
	// Link's house cow and the Gerudo cows call theirs instead of the shared part
	evfl::Event*[] link_house_events = reached_events(link_house_flow, "GiveMilk_LinkHouse");
	assert(calls_to(link_house_events, "Animal_Cow", "RandoCowMilk_13") == 1);
	assert(calls_to(link_house_events, "Animal_Cow", "Cow_GiveMilk") == 0);
	evfl::Event*[] valley_events = reached_events(cow_flow, "GiveMilk_GerudoValley");
	assert(calls_to(valley_events, "", "RandoCowMilk_14") + calls_to(valley_events, "Animal_Cow", "RandoCowMilk_14") == 1);
	assert(calls_to(valley_events, "", "Cow_GiveMilk_gerudo") == 0);
	evfl::Event*[] fortress_events = reached_events(cow_flow, "GiveMilk_GerudoFortress");
	assert(calls_to(fortress_events, "", "RandoCowMilk_15") + calls_to(fortress_events, "Animal_Cow", "RandoCowMilk_15") == 1);
}
