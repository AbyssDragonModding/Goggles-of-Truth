// Tests for the Ice Traps setting (settings ICE_TRAPS): the option amounts, the settings string, the pool conversion
// (src/generator/fill_ice_traps.c3), where traps may go, their looks and spoiler text, and the checklist's
// look-before-taken (src/core/seedchecklist_shops.c3). The tests on the real game return early without its files.
module goggles::tests::generator::ice_traps_test;
import goggles::generator::fill;
import goggles::game::world;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table;
import goggles::generator::ice_traps;
import goggles::core::progress, goggles::core::fs, goggles::core::seedchecklist;
import goggles::formats::ainb, goggles::formats::sarc, goggles::formats::zstd;
import std::io;

const String GAME_ROMFS @local = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

<* File `file` of actor `actor`'s pack in the game, or an empty slice without the game. *>
fn char[] pack_file(Allocator allocator, String actor, String file) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String pack_path = GAME_ROMFS.tconcat("Pack/Actor/").tconcat(actor).tconcat(".pack.zs");
	if (!fs::exists(dictionaries_path) || !fs::exists(pack_path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	char[] pack = context.decompress(allocator, fs::read_all(allocator, pack_path)!!)!!.data;
	sarc::Entry entry;
	if (!sarc::find_file(allocator, pack, file, &entry)!!) return {};
	return entry.data;
}

<* The trap's sensor AI: wait, attack a while, die; the command starts at the new sequence, the attack is its child. *>
fn void the_trap_sensor_waits_attacks_then_dies() @test => @pool()
{
	char[] template_ai = pack_file(tmem, "SongOfTheSunSensorActor", "AI/ConditionSensorActor.root.ainb");
	if (!template_ai.ptr) return;
	char[] changed = ice_traps::sensor_ai(tmem, template_ai)!!;
	assert(ainb::node_count(changed)!! == 6);
	assert(ainb::command_root_node(changed, "Root")!! == 5);
	assert(ainb::node_type_name(changed, 0)!! == "ExecuteSensorHitSetupAttack");
	assert(ainb::node_type_name(changed, 1)!! == "ExecuteGenericCounter");
	assert(ainb::node_type_name(changed, 4)!! == "OneShotDeathRequestDeath");
	ainb::Plug[] sequence = ainb::node_plugs(tmem, changed, 5, ainb::PLUG_KIND_CHILD)!!;
	assert(sequence.len == 3 && sequence[0].target_node == 1 && sequence[1].target_node == 3 && sequence[2].target_node == 4);
	ainb::Plug[] attacking = ainb::node_plugs(tmem, changed, 3, ainb::PLUG_KIND_CHILD)!!;
	assert(attacking.len == 2 && attacking[0].target_node == 2 && attacking[1].target_node == 0);
}

fn void each_ice_traps_option_asks_for_its_amount() @test
{
	Settings st = settings::defaults();
	assert(st.choice(ICE_TRAPS) == "off");
	assert(fill::ice_trap_count(&st) == 0);
	st.set(ICE_TRAPS, settings::choice_value("scarce"));
	assert(fill::ice_trap_count(&st) == 6);
	st.set(ICE_TRAPS, settings::choice_value("normal"));
	assert(fill::ice_trap_count(&st) == 15);
	st.set(ICE_TRAPS, settings::choice_value("abundant"));
	assert(fill::ice_trap_count(&st) == 30);
}

fn void ice_traps_survive_the_settings_string_and_off_leaves_it_unchanged() @test
{
	@pool()
	{
		Settings defaults = settings::defaults();
		String default_string = settings::to_string(tmem, &defaults);
		Settings st = settings::defaults();
		st.set(ICE_TRAPS, settings::choice_value("off"));
		assert(settings::to_string(tmem, &st) == default_string);
		st.set(ICE_TRAPS, settings::choice_value("normal"));
		String trap_string = settings::to_string(tmem, &st);
		assert(trap_string != default_string);
		Settings read_back = settings::from_string(tmem, trap_string)!!;
		assert(read_back.choice(ICE_TRAPS) == "normal");
	};
}

fn void the_checklist_shows_the_look_until_the_trap_is_taken() @test
{
	assert(seedchecklist::look_before_taken("Ice Trap (looks like Hookshot)") == "Hookshot");
	assert(seedchecklist::look_before_taken("Ice Trap (looks like Progressive Strength)") == "Progressive Strength");
	assert(seedchecklist::look_before_taken("Hookshot") == "Hookshot");
	assert(seedchecklist::look_before_taken("Ice Trap") == "Ice Trap");
	assert(seedchecklist::look_before_taken("Ice Trap (looks like )") == "Ice Trap (looks like )");
}

<*
 On the real game: each amount turns that many junk items into traps and leaves the rest of the pool alone; Off adds
 none. A trap goes only where takes_ice_trap says (never a character gift, a scrub or a dig spot), each placed trap
 gets a look worth having, and the spoiler names both.
*>
fn void junk_becomes_ice_traps_that_only_go_to_item_gets_and_look_like_real_items() @test
{
	if (!fs::exists(GAME_ROMFS)) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings st = settings::defaults();
	st.set(SHUFFLE_POTS, settings::boolean_value(true));
	Plan* off_plan = fill::plan_init(a, game_world, &st, "0.9.2|TRAPS|test")!!;
	ItemId trap = game_world.items.intern(world::ICE_TRAP_KEY);
	foreach (item : off_plan.pool) assert(item != trap);

	String[3] options = { "scarce", "normal", "abundant" };
	usz[3] amounts = { 6, 15, 30 };
	foreach (usz option_index, option : options)
	{
		st.set(ICE_TRAPS, settings::choice_value(option));
		Plan* plan = fill::plan_init(a, game_world, &st, "0.9.2|TRAPS|test")!!;
		assert(plan.pool.len() == off_plan.pool.len());
		usz traps = 0;
		foreach (usz index, item : plan.pool)
		{
			if (item == trap)
			{
				traps++;
				assert(off_plan.is_junk(off_plan.pool[(sz)index]), "a trap took %s", off_plan.item_name(off_plan.pool[(sz)index]));
				continue;
			}
			assert(item == off_plan.pool[(sz)index]);
		}
		assert(traps == amounts[option_index], "%s: %d traps", option, traps);
		assert(plan.is_junk(trap));

		// where a trap may go, and its look
		ItemId[] placed = mem::new_array(ItemId, (usz)game_world.locations.len());
		defer free(placed);
		placed[..] = fill::NO_ITEM;
		usz trap_spots = 0;
		foreach (index : plan.shuffled)
		{
			Location* loc = plan.location(index);
			bool allowed = plan.allowed(index, trap)!!;
			if (allowed)
			{
				assert(plan.takes_ice_trap(index), "%s", loc.name);
				assert(loc.kind != Kind.EVENT && loc.kind != Kind.FAIRY && loc.event_refs.len == 0, "%s", loc.name);
				if (trap_spots < 5) placed[index] = trap;
				trap_spots++;
			}
		}
		assert(trap_spots > 100, "%d trap spots", trap_spots);
		plan.choose_ice_trap_looks(placed);
		foreach (usz index, item : placed)
		{
			if (item != trap)
			{
				assert(plan.ice_trap_looks[index] == fill::NO_ITEM);
				continue;
			}
			ItemId look = plan.ice_trap_looks[index];
			assert(look != fill::NO_ITEM && plan.can_lend_ice_trap_look(look));
			String text = plan.spoiler_item_text(a, index, item);
			assert(text.starts_with("Ice Trap (looks like ") && text.ends_with(")"), "%s", text);
			assert(seedchecklist::look_before_taken(text) == game_world.item_name_by_id(a, look));
		}
	}
}
