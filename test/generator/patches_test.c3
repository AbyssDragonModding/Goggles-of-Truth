// Tests for goggles::generator::patches (src/generator/patches.c3).
//
// The Zig module's two tests are ported (`an_item_in_a_pots_place_is_taken_off_its_pot_reset`,
// `a_chest_plays_the_opening_of_its_size`). The romfs tests compare whole seeds with a throwaway Zig program built from
// the frozen sources (release 0.8.9; patches-parity-harness.zig in the thread's notes): the fill as generator.zig runs
// it, hints::choose, then write_patches (no file cache) into a scratch folder. Each seed is pinned by one SHA-256 over
// its sorted written files ("<rel>\t<sha256 of the file>\n" each) and then its progress lines ("log\n" and one line
// each). On the .nup all 75 baseline seeds gave the baseline's romfs files byte for byte; on the romfs 203 seeds
// (baseline settings, cosmetics, test starts) gave Zig's files and log lines (docs/api/patches.md). The romfs tests
// return early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::patches_test;
import goggles::generator::patches, goggles::generator::pickups, goggles::generator::fill, goggles::generator::hints, goggles::generator::teststart;
import goggles::formats::byml;
import goggles::logic::logic;
import goggles::game::world;
import goggles::settings::settings, goggles::settings::randomize, goggles::settings::cosmetics;
import goggles::core::progress, goggles::core::fs, goggles::core::rng, goggles::core::hash, goggles::core::testplan;
import goggles::version;
import std::io, std::collections::list, std::sort, std::time, std::io::path;

<* The Zig reference's placement_version: the seeds compared here are the Zig program's, made with it (the
 release's own logic_version is newer since 0.9.0 changed the placements). *>
const String ZIG_LOGIC_VERSION @local = "0.8.8";

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's tests

fn void an_item_in_a_pots_place_is_taken_off_its_pot_reset() @test
{
	@pool()
	{
		ulong item_spot_hash = 4262167623178799478;
		ulong plain_pot_hash = 13260935631141400078;
		byml::Array* actors = byml::array_create(tmem);
		// a pot reset naming an item spot and a plain pot, and an actor of another kind linking to the item spot
		foreach (gyaml : (String[2]){ patches::POT_RESET_ACTOR_NAME, "Obj_SomethingElse" })
		{
			byml::Dict* actor = byml::dict_create(tmem);
			actor.put("Gyaml", byml::string_value(gyaml));
			byml::Array* links = byml::array_create(tmem);
			foreach (dst : (ulong[2]){ plain_pot_hash, item_spot_hash })
			{
				byml::Dict* link = byml::dict_create(tmem);
				link.put("Name", byml::string_value("Reference"));
				link.put("Dst", byml::uint64_value(dst));
				links.append(byml::dict_value(link));
			}
			actor.put("Links", byml::array_value(links));
			actors.append(byml::dict_value(actor));
		}
		assert(patches::unlink_item_spots_from_pot_resets(actors, {}) == 0);
		assert(patches::unlink_item_spots_from_pot_resets(actors, { item_spot_hash }) == 1);
		byml::Array* reset_links = actors.items[0].as_dict()!!.get_array("Links")!!;
		assert(reset_links.items.len() == 1);
		assert(reset_links.items[0].as_dict()!!.get_int("Dst")!! == (int128)plain_pot_hash);
		assert(actors.items[1].as_dict()!!.get_array("Links")!!.items.len() == 2);
	};
}

struct OpeningCase @local
{
	String gyaml;
	String event;
	String expected;
}

fn void a_chest_plays_the_opening_of_its_size() @test
{
	@pool()
	{
		// a null String: no GetEventName (Zig's null)
		String none = {};
		OpeningCase[*] cases = {
			// a dungeon map chest (long opening with a Navi comment) made small
			{ "Obj_TBox_A_01", "InsideTheDekuTree_GetMap", "Dm_SY_TreasureboxSmall" },
			// a Mido's house chest (short opening) made big, and one that checks what you own
			{ "Obj_TBox_A_02", "KokiriForest_TreasureBox_NaviChatOff", "Dm_SY_Treasurebox" },
			{ "Obj_TBox_A_02_NoBake" +++ pickups::BIG_TIER_CHEST_SUFFIX, "KokiriForest_TreasureBox_NaviChatOff", "Dm_SY_Treasurebox" },
			// already matching, the actor's default, or kept for the story: unchanged
			{ "Obj_TBox_A_02", "ForesetTemple_GetBossKey", "ForesetTemple_GetBossKey" },
			{ "Obj_TBox_A_06", none, none },
			{ "Obj_TBox_A_01", "SageOfWater_MelodyGet_Water", "SageOfWater_MelodyGet_Water" },
			// a chest without sizes (invisible) keeps its event
			{ "Obj_TBox_GlassTruth_A_01", "BottomOfTheWell_GetCompass", "BottomOfTheWell_GetCompass" },
		};
		foreach (test_case : cases)
		{
			byml::Dict* chest = byml::dict_create(tmem);
			chest.put("Gyaml", byml::string_value(test_case.gyaml));
			if (test_case.event.ptr != null) chest.ensure_dict("Dynamic").put("GetEventName", byml::string_value(test_case.event));
			patches::match_chest_opening_to_size(chest);
			String got = {};
			if (try dynamic = chest.get_dict("Dynamic")) got = dynamic.get_string("GetEventName") ?? (String){};
			if (test_case.expected.ptr == null)
			{
				assert(got.ptr == null, "%s: expected no opening, got %s", test_case.gyaml, got);
			}
			else
			{
				assert(got == test_case.expected, "%s: expected %s, got %s", test_case.gyaml, test_case.expected, got);
			}
		}
	};
}

// ------------------------------------------------------------------------------------------- parity with Zig

fn void keep_progress_line(void* context, String line) @local
{
	DString* out = context;
	out.append(line);
	out.append('\n');
}

fn int compare_rel(String first, String second) @local => fill::compare_bytes(first, second);

<* One seed as the Zig harness makes it: the generator's fill, hints, then write_patches into `scratch_folder`. The
   SHA-256 (lower-case hex) of its sorted files and log lines, as described at the top. *>
fn String seed_digest(String scratch_folder, String seed, String settings_string, Cosmetics chosen, String test_plan_text) @local
{
	DString log;
	log.init(mem);
	defer log.free();
	Progress reporter = { .context = &log, .write_fn = &keep_progress_line };
	Progress quiet = progress::silent();
	World* w = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer w.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;
	String out_romfs = fs::join(a, scratch_folder, "romfs");

	Settings st = settings::from_string(a, settings_string)!!;
	teststart::Resolved resolved_start;
	teststart::Resolved* test_start = null;
	if (test_plan_text.len > 0)
	{
		testplan::Problem problem;
		testplan::TestPlan test_plan = testplan::parse(a, test_plan_text, &problem)!!;
		teststart::Outcome outcome = teststart::resolve(a, w, &test_plan.start)!!;
		assert(outcome.ready, "test plan: %s", outcome.problem);
		foreach (summary_line : outcome.resolved.summary) reporter.log("Test start: %s", summary_line);
		resolved_start = outcome.resolved;
		test_start = &resolved_start;
	}
	String seed_key = string::format(a, "%s|%s|%s", ZIG_LOGIC_VERSION, seed, settings_string);
	Rolled rolled = randomize::roll_random_choices(a, &st, seed_key);
	Settings* rolled_st = alloc::new(a, Settings);
	*rolled_st = rolled.settings;
	if (fill::starts_as_adult(rolled_st, seed_key) && !rolled_st.is(OPEN_FOREST, "open"))
	{
		rolled_st.set(OPEN_FOREST, settings::choice_value("open"));
	}
	Plan* plan = fill::plan_init(a, w, rolled_st, seed_key)!!;
	plan.chosen_settings = &st;
	plan.random_rolls = rolled.rolls;
	{
		Filler probe = fill::filler_init(a, plan, 0, &quiet);
		List{ItemId} everything;
		everything.init(a);
		foreach (item : plan.pool) if (logic::is_read_by_logic(item)) everything.push(item);
		foreach (item : plan.fixed) if (item != fill::NO_ITEM) everything.push(item);
		ItemId[] none = alloc::alloc_array(a, ItemId, (sz)plan.fixed.len);
		none[..] = fill::NO_ITEM;
		Sweep full = probe.sweep(everything.array_view(), none);
		foreach (index : plan.shuffled)
		{
			if (!plan.reachable(index, &full.state) && !st.is(LOGIC_RULES, "none")) plan.excluded[index] = true;
		}
	}
	Rng stream = rng::from_text(seed_key);
	Filler* filler = null;
	for (usz attempt = 1; attempt <= 40; attempt++)
	{
		Filler* candidate = alloc::new(a, Filler);
		*candidate = fill::filler_init(a, plan, stream.next(), &quiet);
		if (catch failure = candidate.run())
		{
			assert(failure == fill::PLACEMENT_FAILED);
			continue;
		}
		if (st.is(LOGIC_RULES, "none")) { filler = candidate; break; }
		Sweep result = candidate.sweep({}, candidate.contents());
		if (!result.state.is(WIN)) continue;
		if (st.is(REACHABLE_LOCATIONS, "all"))
		{
			usz missing = 0;
			foreach (index : plan.shuffled) if (!result.got[index] && !plan.excluded[index]) missing++;
			if (missing > 0) continue;
		}
		filler = candidate;
		break;
	}
	assert(filler != null, "the fill failed");
	Hint[] hint_list = {};
	if (!st.is(HINT_DISTRIBUTION, "none"))
	{
		hint_list = hints::choose(a, w, plan, filler, seed, st.choice(HINT_DISTRIBUTION), st.is(GOSSIP_STONES, "mask"))!!;
	}
	ItemId[] to_patch = alloc::alloc_array(a, ItemId, (sz)filler.placed.len);
	foreach (usz index, &slot : to_patch) *slot = filler.placed[index] != fill::NO_ITEM ? filler.placed[index] : plan.forced[index];
	reporter.log("Writing mod files...");
	String[] written = patches::write_patches(mem, a, {
		.world = w,
		.plan = plan,
		.placed = to_patch,
		.hint_list = hint_list,
		.out_romfs = out_romfs,
		.cache = null,
		.test_start = test_start,
		.cosmetics = chosen,
	}, &reporter)!!;

	sort::quicksort(written, &compare_rel);
	DString summary;
	summary.init(a);
	foreach (rel : written)
	{
		char[] data = fs::read_all(a, fs::join(a, out_romfs, rel))!!;
		summary.appendf("%s\t%s\n", rel, (String)&&hash::hex_lower(hash::sha256_digest(data)));
	}
	summary.append("log\n");
	summary.append(log.str_view());
	return ((String)&&hash::hex_lower(hash::sha256_digest(summary.str_view()))).copy(mem);
}

<* Runs `seed_digest` in its own scratch folder under the system's temporary folder (removed afterwards). *>
fn String seed_digest_in_scratch(String label, String seed, String settings_string, Cosmetics chosen, String test_plan_text) @local
{
	String digest;
	@pool()
	{
		Path temporary_root = path::temp_directory(tmem)!!;
		String scratch_folder = fs::join(tmem, (String)temporary_root,
			string::tformat("goggles_patches_test_%s_%d", label, (long)time::now()));
		fs::delete_tree(scratch_folder)!!;
		defer (void)fs::delete_tree(scratch_folder);
		digest = seed_digest(scratch_folder, seed, settings_string, chosen, test_plan_text);
	};
	return digest;
}

<* Baseline seed 1074 (Bunny Hood speed, skips and quality of life) on the romfs. *>
fn void quality_of_life_seed_comes_out_as_zigs() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	String digest = seed_digest_in_scratch("qol", "1074", SETTINGS_1074, cosmetics::GAME_DEFAULTS, "");
	defer digest.free(mem);
	assert(digest == ZIG_DIGEST_1074, "seed 1074: %s", digest);
}

<* Baseline seed 1049's settings (Potsanity with dig spots and fountain fairies) with three chosen colors. *>
fn void potsanity_seed_with_colors_comes_out_as_zigs() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	chosen.choose_color(NAVI_GLOW, cosmetics::parse_hex_code("#00FF00")!!);
	chosen.choose_color(HEARTS, cosmetics::parse_hex_code("#123456")!!);
	chosen.choose_color(GORON_TUNIC_CLOTH, cosmetics::parse_hex_code("#FFFFFF")!!);
	String digest = seed_digest_in_scratch("pots", "C1049", SETTINGS_1049, chosen, "");
	defer digest.free(mem);
	assert(digest == ZIG_DIGEST_POTS_COLORS, "Potsanity with colors: %s", digest);
}

<* Default settings with the test start of test_plans/examples/adult_kakariko_night.test.toml. *>
fn void test_start_seed_comes_out_as_zigs() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	String digest = seed_digest_in_scratch("start", "TESTKIT1", SETTINGS_DEFAULT, cosmetics::GAME_DEFAULTS, ADULT_KAKARIKO_NIGHT_PLAN);
	defer digest.free(mem);
	assert(digest == ZIG_DIGEST_TEST_START, "test start: %s", digest);
}

const String SETTINGS_DEFAULT = "eJyrrgUAAXUA-Q";
const String SETTINGS_1049 = "eJyrVirOKE1Ly0mNT0nMLQCSmenxxQX5JcVKViVFpak6cOm0_NK8ksTMvPi0xMyizFQMeYSeWgBq0yCN";
const String SETTINGS_1074 = "eJxVjUEKwzAMBP-icyilx3xmUWzhmCSSazmHtPTvTaGU-jozyz5pygnFBKZCY6u7DDTtqgdmswgvIhGTmTca6Xa50kDJwadvefstfMkFYc5rxEPWyB2XYsqoHPo8sZqi1cyrd2JjX3Df5XP5h7UExDO21OferB7wICpf8XoD-oVPsQ";
const String ADULT_KAKARIKO_NIGHT_PLAN = `name = "TESTKIT1"

[place]
"Kokiri Forest Chest 1" = "Hover Boots"

[start]
age = "adult"
scene = "KakarikoVillage"
start_spot = "Kakariko_WellSide"
time = 21
items = ["Hookshot", "Fairy Bow"]
`;

// the Zig harness's digests of the same seeds (computed from its output folder and log), re-pinned for the 0.9.0
// Song from Windmill fix (qol::windmill_teaches_until_its_song_is_given), which every seed gets. Zig's digests were
// 262ffe38... (1074), 83f08c5f... (Potsanity with colors) and 7eeea376... (test start); with the fix the only
// differences were the windmill man's flow (one file more), its entry in the resource size table and one log line.
// Re-pinned again for the 0.9.0 Water Temple gate fix (longshot_vines::open_water_temple_gate_switch: the wall on the
// gate's hookshot switch reads the Iron Boots' IsGet flag), every seed too: the two Hyrule Field stage files the
// vines fix already changes, and one log line (with the windmill fix: 81602b88..., 23aa7934..., 3e9f6087...).
// Re-pinned again for 0.9.0's Deku Sticks and Nuts bringing their base bag (basebags AMMO_BAGS), every seed too: the
// hooked ActionGuide and the save data's new unsaved String64 (with the gate fix: fbbc99e3..., 75caf0fa..., 4efe7cb6...).
// Re-pinned again for 0.9.0's tripled ammo drops (ammo_drops), every seed: seven pickup packs and the resource size
// table (with the stick and nut bags: 6d20996d..., fb718d6c..., 17c21dbb...).
// Re-pinned again for the tripled drops' Pouch_Bomb, Pouch_Bombchu and Pouch_DekuNut copies, every seed: three more packs
// (before: 1b4bbd8e..., fe31ce65..., 8d091e31...). Re-pinned again for their item table rows (RSDB PouchActorInfo),
// every seed (before: 51866b97..., 398f6251..., 2aa95acd...). Re-pinned again for 0.9.2's basic pickups without the
// item-get scene (basic_pickups::add_quick_get), every seed: the item-get flow and one log line (before: ddce068b...,
// 773ac5df..., 360f22e5...). Re-pinned again for 0.9.2's basic items from chests and gifts without the item-get scene
// (basic_item_scenes), every seed: the two chest flows and the gift flow, the item-get flow's new entry and their log
// lines (before: f5e15303..., e43ea1f9..., 582bc995...; then 216, 265 and 184 files). Re-pinned again for the base
// stick and nut bags taking the quick get (the item-get flow) and the Red, Purple and Gold Rupees picked up with the
// plain chime (pickups quiet_pickup_jingles: three packs, a log line, before every pickup copy) and pot drops
// falling faster (pickups add_faster_fall: each drop copy's own curves and table), every seed (before: ff7d1a7a...,
// b770c631..., 9a6b7dca...). Re-pinned again for the token picked up with the plain chime too (a fourth pack) and
// pot drops falling twice as fast, not 4.5 times (before: 3d42ac1c..., edf80837..., 888f6ca1...). Re-pinned again
// for the item-get flow's quick get asking the randomizer's copies of basic items, emptying the kept name first and
// not awaiting the heart refill (before: a2c3360b..., 67af7dca..., 5a201a61...). Potsanity with colors re-pinned
// again for the gold pots (a pot holding an item a gold copy of its pot, not bigger; before: f96c28c7...).
// Re-pinned again for the Blue Rupee and the chests' rupees picked up with the plain chime too (five more packs) and
// the quick get asking the Business Scrub's seeds and the TBox_ names' copies, every seed (before: f16d2139...,
// 88d9e969..., b9586082...). Potsanity with colors re-pinned again for the gold pots' own textures (the artist's
// colour, normal and roughness maps instead of the tinted clay; before: 0214296b...). Re-pinned again for the quick get
// in the get without Link's pose too (Dm_SY_Get_WithoutPlayer), every seed (before: 0728c11b..., 49bd46e1..., 59e2346b...).
// Re-pinned again for the items that aren't basic playing their item get every time (pickups PlayGetEventManyTimes,
// every seed's pickup copies) and the Potsanity pots that come back until their item is taken (pickups_pot_saves:
// the gold pots' AI, death procedures and save setting, the drops' AI, the pots' save keys; before: 5aa178e3...,
// 010ad21b..., 0ef00058...). Re-pinned again for the quick get asking the game's get type first and the pot drops
// spinning and saving on any pickup (before: 58b017c1..., 2854366c..., a9439df0...).
const String ZIG_DIGEST_1074 = "29ec4e5cdb39d8e96ac6c12fcdf36fb16fb0a7297813c18f3a97293457062568";
const String ZIG_DIGEST_POTS_COLORS = "ad81d20d210e82e139ccac8986def8470a5b56c7aac20449bf5490c20d71c6f0";
const String ZIG_DIGEST_TEST_START = "5c46bc0ef55a07e8033f89c1337e9b4cd0de4edaddca3c071e2991571f3fe9ad";
