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
import goggles::formats::ainb, goggles::formats::sarc, goggles::formats::zstd, goggles::formats::elink, goggles::formats::msbt;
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

<* The game's file `path` (a .zs file, decompressed), or an empty slice without the game. *>
fn char[] game_zs_file(Allocator allocator, String path) @local
{
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	String file_path = GAME_ROMFS.tconcat(path);
	if (!fs::exists(dictionaries_path) || !fs::exists(file_path)) return {};
	zstd::Context context;
	context.init(allocator, fs::read_all(allocator, dictionaries_path)!!)!!;
	defer context.free();
	return context.decompress(allocator, fs::read_all(allocator, file_path)!!)!!.data;
}

fn bool same_keys(String[] a, String[] b) @local
{
	if (a.len != b.len) return false;
	foreach (usz k, key : a) if (key != b[k]) return false;
	return true;
}

<*
 Child Link's frozen effect calls get adult Link's ice shell trees (the whole-body branch, and the shatter); the other
 users' calls (Navi's) and the adult's stay as they were, and the file still reads.
*>
fn void child_link_gets_adult_links_ice_shell() @test => @pool()
{
	char[] original = game_zs_file(tmem, "ELink2/elink2.Product.110.belnk.zs");
	if (!original.ptr) return;
	String[2] shell = { "Condition_Frozen", "全身凍結" };
	String[1] shell_end = { "Condition_Frozen_End" };
	String[1] child_shell = { "Condition_Frozen" };
	String[] adult_shell_keys = elink::call_tree_keys(tmem, original, "Player_Adult", &shell)!!;
	String[] adult_end_keys = elink::call_tree_keys(tmem, original, "Player_Adult", &shell_end)!!;
	// the shell is a tree of poses; the shatter a single effect
	assert(adult_shell_keys.len > 1 && adult_end_keys.len == 1, "%d %d", adult_shell_keys.len, adult_end_keys.len);
	assert(!same_keys(elink::call_tree_keys(tmem, original, "Player", &child_shell)!![1..], adult_shell_keys[1..]));
	String[1] navi_call = { "無し" };
	String[]? navi_before = elink::call_tree_keys(tmem, original, "Npc_Navi", &navi_call);

	char[] grafted = elink::graft_call(tmem, original, "Player_Adult", "Player", "Condition_Frozen", &shell)!!;
	grafted = elink::graft_call(tmem, grafted, "Player_Adult", "Player", "Condition_Frozen_End", &shell_end)!!;
	assert(grafted.len > original.len);
	(void)elink::parse(grafted)!!;
	assert(same_keys(elink::call_tree_keys(tmem, grafted, "Player", &child_shell)!![1..], adult_shell_keys[1..]));
	ulong adult_shatter = elink::asset_record_at(tmem, original, "Player_Adult", &shell_end)!!;
	assert(elink::asset_record_at(tmem, original, "Player", &shell_end)!! != adult_shatter);
	assert(elink::asset_record_at(tmem, grafted, "Player", &shell_end)!! == adult_shatter);
	assert(same_keys(elink::call_tree_keys(tmem, grafted, "Player_Adult", &shell)!!, adult_shell_keys));
	if (try navi_before) assert(same_keys(elink::call_tree_keys(tmem, grafted, "Npc_Navi", &navi_call)!!, navi_before));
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

fn void each_ice_traps_option_asks_for_its_share_of_the_checks() @test
{
	Settings st = settings::defaults();
	assert(st.choice(ICE_TRAPS) == "off");
	assert(fill::ice_trap_share(&st) == 0);
	st.set(ICE_TRAPS, settings::choice_value("scarce"));
	assert(fill::ice_trap_share(&st) == 20);
	st.set(ICE_TRAPS, settings::choice_value("normal"));
	assert(fill::ice_trap_share(&st) == 40);
	st.set(ICE_TRAPS, settings::choice_value("abundant"));
	assert(fill::ice_trap_share(&st) == 80);
	assert(!fill::ice_trap_share_is_random(&st));
	// Random: the plan draws the share (junk_becomes_ice_traps...)
	st.set(ICE_TRAPS, settings::choice_value("random"));
	assert(fill::ice_trap_share(&st) == 0 && fill::ice_trap_share_is_random(&st));
	usz[2] random_range = fill::random_ice_trap_share_range(&st);
	assert(random_range[0] == 20 && random_range[1] == 80);
	// Custom Range: the two percentages, either way round, in tenths of a percent
	st.set(ICE_TRAPS, settings::choice_value("custom"));
	assert(fill::ice_trap_share(&st) == 0 && fill::ice_trap_share_is_random(&st));
	usz[2] default_range = fill::random_ice_trap_share_range(&st);
	assert(default_range[0] == 20 && default_range[1] == 80);
	st.set(ICE_TRAPS_PERCENT_FEWEST, settings::int_value(15));
	st.set(ICE_TRAPS_PERCENT_MOST, settings::int_value(5));
	usz[2] swapped_range = fill::random_ice_trap_share_range(&st);
	assert(swapped_range[0] == 50 && swapped_range[1] == 150);
	st.set(ICE_TRAPS_PERCENT_FEWEST, settings::int_value(2));
	st.set(ICE_TRAPS_PERCENT_MOST, settings::int_value(8));
	st.set(ICE_TRAPS, settings::choice_value("random"));
	// tenths of a percent of the checks, rounded, at least one, at most MAX_ICE_TRAPS
	assert(fill::ice_traps_for_share(0, 700) == 0);
	assert(fill::ice_traps_for_share(20, 700) == 14);
	assert(fill::ice_traps_for_share(40, 412) == 16);
	assert(fill::ice_traps_for_share(80, 400) == 32);
	assert(fill::ice_traps_for_share(20, 10) == 1);
	assert(fill::ice_traps_for_share(80, 5000) == fill::MAX_ICE_TRAPS);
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
		st.set(ICE_TRAPS, settings::choice_value("random"));
		Settings random_back = settings::from_string(tmem, settings::to_string(tmem, &st))!!;
		assert(random_back.choice(ICE_TRAPS) == "random");
	};
}

fn void a_traps_get_texts_follow_the_archives_language() @test
{
	assert(ice_traps::trap_get_texts_for("USen.Product.110.sarc.zs").message == "Too bad, it's an Ice Trap!");
	assert(ice_traps::trap_get_texts_for("USes.Product.110.sarc.zs").language == "es");
	assert(ice_traps::trap_get_texts_for("EUes.Product.110.sarc.zs").message.starts_with("¡"));
	assert(ice_traps::trap_get_texts_for("EUfr.Product.110.sarc.zs").caption == "Brrr... Link est gelé !");
	assert(ice_traps::trap_get_texts_for("USfr.Product.110.sarc.zs").language == "fr");
	// a language without its own texts gets English
	assert(ice_traps::trap_get_texts_for("JPja.Product.110.sarc.zs").language == "en");
	assert(ice_traps::trap_get_texts_for("x").language == "en");
}

<* A trap copies its look's own name and description from each language's item messages: the label is found the way
   World.item_name finds the English name (Iron Boots are Armor_Adult_HeavyBoot). *>
fn void a_trap_finds_its_looks_own_texts() @test => @pool()
{
	String archive_path = GAME_ROMFS.tconcat("Mals/USen.Product.110.sarc.zs");
	if (!fs::exists(archive_path)) return;
	String dictionaries_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
	zstd::Context context;
	context.init(tmem, fs::read_all(tmem, dictionaries_path)!!)!!;
	defer context.free();
	char[] archive = context.decompress(tmem, fs::read_all(tmem, archive_path)!!)!!.data;
	sarc::Entry entry;
	assert(sarc::find_file(tmem, archive, "ActorMsg/PouchContent.msbt", &entry)!!);
	msbt::Raw existing = msbt::raw(tmem, entry.data)!!;
	assert(ice_traps::item_label_in(tmem, "HeavyBoot", &existing) == "Armor_Adult_HeavyBoot");
	char[] name = existing.text("Armor_Adult_HeavyBoot_Name")!!;
	assert(((String)name).starts_with("Iron Boots"));
	assert(existing.text("Armor_Adult_HeavyBoot_Caption")!!.len > 10);
	assert(ice_traps::item_label_in(tmem, "NoSuchItemAtAll", &existing) == "");
	ice_traps::ItemTexts boots = ice_traps::item_texts_in(tmem, "HeavyBoot", &existing)!!;
	assert(((String)boots.name).starts_with("Iron Boots") && boots.caption.len > 10);
	assert(!@ok(ice_traps::item_texts_in(tmem, "NoSuchItemAtAll", &existing)));
	assert(ice_traps::language_of_archive("EUfr.Product.110.sarc.zs") == "fr");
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
 On the real game: each option turns its share of the checks' junk items into traps and leaves the rest of the pool alone; Off adds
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
	assert(off_plan.ice_traps_made == 0);

	// Random: any share from 2% to 8% of the checks, drawn by the seed; the same seed draws the same share
	st.set(ICE_TRAPS, settings::choice_value("random"));
	bool[101] shares_seen;
	usz different_shares = 0;
	for (int seed_number = 0; seed_number < 12; seed_number++)
	{
		String seed_key = string::format(a, "0.9.2|RANDOMTRAPS%d|test", seed_number);
		Plan* random_plan = fill::plan_init(a, game_world, &st, seed_key)!!;
		usz traps = 0;
		foreach (item : random_plan.pool) if (item == trap) traps++;
		usz share = random_plan.ice_trap_share;
		assert(share >= fill::RANDOM_ICE_TRAP_SHARE_FEWEST && share <= fill::RANDOM_ICE_TRAP_SHARE_MOST, "share %d", share);
		assert(traps == random_plan.ice_traps_made);
		assert(traps == fill::ice_traps_for_share(share, random_plan.ice_trap_checks), "%d traps for %d", traps, share);
		assert(fill::plan_init(a, game_world, &st, seed_key)!!.ice_trap_share == share);
		if (!shares_seen[share]) different_shares++;
		shares_seen[share] = true;
	}
	assert(different_shares >= 3, "only %d different random shares", different_shares);

	// Custom Range: every share between the two percentages, drawn by the seed
	st.set(ICE_TRAPS, settings::choice_value("custom"));
	st.set(ICE_TRAPS_PERCENT_FEWEST, settings::int_value(10));
	st.set(ICE_TRAPS_PERCENT_MOST, settings::int_value(12));
	for (int seed_number = 0; seed_number < 6; seed_number++)
	{
		String seed_key = string::format(a, "0.9.2|CUSTOMTRAPS%d|test", seed_number);
		Plan* custom_plan = fill::plan_init(a, game_world, &st, seed_key)!!;
		usz share = custom_plan.ice_trap_share;
		assert(share >= 100 && share <= 120, "custom share %d", share);
		assert(custom_plan.ice_traps_made > 0);
	}
	// the same percentage twice: exactly that share
	st.set(ICE_TRAPS_PERCENT_MOST, settings::int_value(10));
	assert(fill::plan_init(a, game_world, &st, "0.9.2|CUSTOMTRAPS|test")!!.ice_trap_share == 100);

	String[3] options = { "scarce", "normal", "abundant" };
	usz[3] shares = { 20, 40, 80 };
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
		assert(plan.ice_trap_checks == (usz)off_plan.pool.len());
		usz expected = fill::ice_traps_for_share(shares[option_index], plan.ice_trap_checks);
		assert(traps == expected, "%s: %d traps of %d checks, expected %d", option, traps, plan.ice_trap_checks, expected);
		assert(plan.ice_traps_made == traps);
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
