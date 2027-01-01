// Tests for goggles::generator::hints (src/generator/hints.c3). The Zig module had no tests of its own.
//
// The unit tests pin the area tables and the sentences. The last two compare with what release 0.9.1 wrote (this same
// dump, run at tag 0.9.1 with its logic version), on the extracted romfs:
//   - a few baseline seeds made the way the generator makes them, then the spoiler's "Hints" section, the stone texts
//     written into every language archive (length and FNV-1a of each), and every hint of six distribution / Mask of
//     Truth variants (label, kind, area, location, item, junk line and the marked sentence);
//   - the No Mask of Truth GossipStone flow, and the hint area of every location of the scanned game.
// Each output is pinned by its length and FNV-1a. Both return early when the game files are missing.
module goggles::tests::generator::hints_test;
import goggles::generator::hints, goggles::generator::fill, goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::zstd;
import goggles::logic::logic;
import goggles::settings::settings, goggles::settings::table, goggles::settings::randomize;
import goggles::core::progress, goggles::core::rng, goggles::core::fs, goggles::core::seedinfo;
import goggles::version;
import goggles::tests::zig_release_text;
import std::io, std::collections::list;

<* Release 0.9.1's logic version: the seeds compared here are placed as 0.9.1 placed them (the release's own is newer
 since 0.9.2 changed the dungeon needs; the logic switches by it, so 0.9.1's seeds keep their items). *>
const String RELEASE_0_9_1_LOGIC_VERSION @local = "0.9.0";

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------------------ the tables

fn void a_location_known_only_by_its_name_gets_its_area_from_the_name() @test
{
	// exact names first
	assert(hints::area_of_location_name("Song from Malon") == "LonLonRanch");
	assert(hints::area_of_location_name("Sheik at Temple") == "TimeTemple");
	// then prefixes, dungeons before areas
	assert(hints::area_of_location_name("Fire Temple Chest 3") == "FireTemple");
	assert(hints::area_of_location_name("KF Midos Top Left Chest") == "KokiriForest");
	assert(hints::area_of_location_name("Hideout Jail Guard") == "GerudoFortress");
	// a name that says nothing
	assert(hints::area_of_location_name("Some Check").ptr == null);
	assert(hints::area_of_location_name("KF").ptr == null);
}

fn void areas_have_names_and_ranks() @test
{
	assert(hints::area_name("LostWood") == "the Lost Woods");
	assert(hints::area_name("GanonCastle") == "Ganon's Castle");
	assert(hints::area_name("Nowhere") == "Nowhere");
	assert(hints::area_name({}) == "somewhere");
	assert(hints::area_rank("KokiriForest") == 0);
	assert(hints::area_rank("GanonCastle") == 34);
	// an area the table doesn't name comes after all of them
	assert(hints::area_rank("Nowhere") == 35);
	assert(hints::Kind.WOTH.tag_name() == "woth" && hints::Kind.SOMETIMES.tag_name() == "sometimes");
}

fn void hint_sentences() @test
{
	@pool()
	{
		Hint woth = { .label = "GOSSIP_X_01", .kind = WOTH, .area = "FireTemple", .location = hints::NO_LOCATION, .item = fill::NO_ITEM };
		assert(hints::text(tmem, null, woth, false) == "They say the Fire Temple holds something the hero cannot do without.");
		Hint barren = { .label = "GOSSIP_X_02", .kind = BARREN, .area = "Market", .location = hints::NO_LOCATION, .item = fill::NO_ITEM };
		assert(hints::text(tmem, null, barren, true) == "They say searching \x01the Market\x02 would only waste the hero's time.");
		Hint nowhere = { .label = "GOSSIP_X_03", .kind = BARREN, .location = hints::NO_LOCATION, .item = fill::NO_ITEM };
		assert(hints::text(tmem, null, nowhere, false) == "They say searching somewhere would only waste the hero's time.");
		Hint joke = { .label = "GOSSIP_X_04", .kind = JUNK, .location = hints::NO_LOCATION, .item = fill::NO_ITEM, .line = 5 };
		assert(hints::text(tmem, null, joke, true) == "They say Song of Time blocks are patient. Very, very patient.");
	};
}

// ------------------------------------------------------------------------------- against release 0.9.1

struct Variant @local
{
	String d;
	bool m;
}

fn ulong fnv(char[] data) @local
{
	ulong h = 0xcbf29ce484222325;
	foreach (b : data) h = (h ^ b) * 0x100000001b3;
	return h;
}

struct RegionRows @local
{
	String name;
	List{Pair} rows;
}

struct Pair @local
{
	String location;
	String item;
}

fn void padded(DString* out, String text, usz width) @local
{
	out.append(text);
	for (usz n = text.len; n < width; n++) out.append(' ');
}

<*
 One seed the way the generator makes it (random choices, adult start opening the forest, the plan, the probe that
 excludes spots nothing reaches, up to 40 attempts), then its hints, written out.
*>
fn void dump_seed(World* w, DString* out, String seed, String sstr, Progress* quiet) @local
{
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;
	String placements_text = "";
	Settings st = settings::from_string(a, sstr)!!;
	String seed_key = string::format(a, "%s|%s|%s", RELEASE_0_9_1_LOGIC_VERSION, seed, sstr);
	Rolled rolled = randomize::roll_random_choices(a, &st, seed_key);
	Settings* rolled_st = alloc::new(a, Settings);
	*rolled_st = rolled.settings;
	Roll[] random_rolls = rolled.rolls;
	if (fill::starts_as_adult(rolled_st, seed_key) && !rolled_st.is(OPEN_FOREST, "open"))
	{
		rolled_st.set(OPEN_FOREST, settings::choice_value("open"));
		List{Roll} rolls;
		rolls.init(a);
		rolls.push_all(rolled.rolls);
		rolls.push({ .label = "Kokiri Forest", .value = "Open (adult start)" });
		random_rolls = rolls.array_view();
	}
	Plan*? maybe_plan = fill::plan_init(a, w, rolled_st, seed_key);
	if (catch failure = maybe_plan)
	{
		out.append("PLAN FAILED\n");
		return;
	}
	Plan* plan = maybe_plan;
	plan.chosen_settings = &st;
	plan.random_rolls = random_rolls;
	if (placements_text.len > 0)
	{
		TestPlacement[] requests = seedinfo::parse_test_placements(a, placements_text)!!;
		String problem = plan.apply_test_placements(requests)!!;
		if (problem.ptr != null)
		{
			out.appendf("TEST PLACEMENT PROBLEM: %s\n", problem);
			return;
		}
		plan.test_placements_text = seedinfo::format_test_placements(a, requests);
		out.appendf("test placements: %s\n", plan.test_placements_text);
	}

	{
		Filler probe = fill::filler_init(a, plan, 0, quiet);
		List{ItemId} everything;
		everything.init(a);
		foreach (item : plan.pool) if (logic::is_read_by_logic(item)) everything.push(item);
		foreach (item : plan.fixed) if (item != fill::NO_ITEM) everything.push(item);
		ItemId[] none = alloc::alloc_array(a, ItemId, (sz)plan.fixed.len);
		none[..] = fill::NO_ITEM;
		Sweep full = probe.sweep(everything.array_view(), none);
		foreach (index : plan.shuffled)
		{
			if (!plan.reachable(index, &full.state))
			{
				if (!st.is(LOGIC_RULES, "none")) plan.excluded[index] = true;
			}
		}
	}

	String seed_text = string::format(a, "%s|%s|%s", RELEASE_0_9_1_LOGIC_VERSION, seed, sstr);
	Rng stream = rng::from_text(seed_text);
	Filler* filler = null;
	String last_error = "";
	usz attempts = 0;
	for (usz attempt = 1; attempt <= 40; attempt++)
	{
		attempts = attempt;
		Filler* f = alloc::new(a, Filler);
		*f = fill::filler_init(a, plan, stream.next(), quiet);
		if (catch failure = f.run())
		{
			if (failure == fill::PLACEMENT_FAILED)
			{
				last_error = quiet.failure_message().copy(a);
				out.appendf("attempt %d: %s\n", attempt, last_error);
				continue;
			}
			out.appendf("RUN ERROR %s\n", "other");
			return;
		}
		if (st.is(LOGIC_RULES, "none"))
		{
			filler = f;
			break;
		}
		Sweep result = f.sweep({}, f.contents());
		if (!result.state.is(WIN))
		{
			last_error = "seed not beatable";
			out.appendf("attempt %d: %s\n", attempt, last_error);
			continue;
		}
		if (st.is(REACHABLE_LOCATIONS, "all"))
		{
			usz missing = 0;
			foreach (index : plan.shuffled) if (!result.got[index] && !plan.excluded[index]) missing++;
			if (missing > 0)
			{
				last_error = string::format(a, "%d locations unreachable", missing);
				out.appendf("attempt %d: %s\n", attempt, last_error);
				continue;
			}
		}
		filler = f;
		break;
	}
	if (filler == null)
	{
		out.appendf("FAILED: %s\n", last_error);
		return;
	}

	out.appendf("attempts %d\n", attempts);
	if (!plan.st.is(HINT_DISTRIBUTION, "none"))
	{
		Hint[] list = hints::choose(a, w, plan, filler, seed, st.choice(HINT_DISTRIBUTION), st.is(GOSSIP_STONES, "mask"))!!;
		if (list.len > 0)
		{
			out.appendf("\nHints (%s):\n", plan.st.choice(HINT_DISTRIBUTION));
			foreach (h : list)
			{
				out.append("  ");
				padded(out, h.label, 34);
				out.append(' ');
				padded(out, h.kind.tag_name(), 9);
				out.appendf(" %s\n", hints::text(a, w, h, false));
			}
		}
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(a, &scratch, w);
		defer patches.free();
		hints::write_text(w, &patches, list, quiet)!!;
		foreach (p : patches.sorted_paths(a))
		{
			Patched d = patches.current.get(p)!!;
			out.appendf("WRITTEN %s %d %016x\n", p, d.data.len, fnv(d.data));
		}
	}
	Variant[6] variants = {
		{ "balanced", false }, { "balanced", true }, { "strong", false },
		{ "strong", true }, { "useless", true }, { "other", false },
	};
	foreach (v : variants)
	{
		Hint[] list = hints::choose(a, w, plan, filler, seed, v.d, v.m)!!;
		out.appendf("VARIANT %s %s: %d hints\n", v.d, v.m, list.len);
		foreach (h : list)
		{
			out.appendf("%s %s %s %s %s %d | %s\n", h.label, h.kind.tag_name(), h.area.ptr == null ? "-" : h.area,
				h.location == hints::NO_LOCATION ? "-" : w.locations[(sz)h.location].id,
				h.item == fill::NO_ITEM ? "-" : w.items.name(h.item), h.line, hints::text(a, w, h, true));
		}
	}
}

fn void dump_world(World* w, DString* out) @local
{
	Progress quiet = progress::silent();
	DynamicArenaAllocator arena_state;
	arena_state.init(mem, 1024 * 1024);
	defer arena_state.free();
	Allocator a = &arena_state;
	zstd::Decompressed d = w.read_zs(a, hints::GOSSIP_FLOW)!!;
	char[] flow = hints::stones_without_mask(a, d.data, &quiet)!!;
	out.appendf("GossipStone %d %016x -> %d %016x\n", d.data.len, fnv(d.data), flow.len, fnv(flow));
	foreach (&loc : w.locations)
	{
		// the locations added since 0.9.1 (Rock, Grass Patch and Tree Shuffle's spots, Cowsanity's cows, after every other location) aren't in its dump
		if (zig_release_text::is_location_new_since_zig(loc)) continue;
		String area = hints::area_of(loc);
		String by_name = hints::area_of_location_name(loc.name);
		out.appendf("%s\t%s\t%s\t%s\t%d\n", loc.name, area.ptr == null ? "-" : area, by_name.ptr == null ? "-" : by_name,
			hints::area_name(area), area.ptr == null ? 999 : hints::area_rank(area));
	}
	foreach (x : (String[]){ "KokiriForest", "GanonCastle", "LakeHylia", "Nowhere", "" })
	{
		out.appendf("%s %s %d\n", x, hints::area_name(x), hints::area_rank(x));
	}
	out.appendf("%s\n", hints::area_name({}));
}

struct ParitySeed @local
{
	String id;
	String seed;
	String settings_string;
	usz release_0_9_1_length;
	ulong release_0_9_1_fnv;
}

// what release 0.9.1 wrote for these on the extracted romfs (it has the two English archives only), for these baseline seeds (default settings: variants only; Beginner: strong;
// Standard: balanced; Hell: useless)
const ParitySeed[4] PARITY_SEEDS @local = {
	{ "1001", "1001", "eJyrrgUAAXUA-Q", 34824, 0xefb6877e74e60f33 },
	{ "1011", "1011", "eJxdj9EOgzAIRf-lz_sCf4agrZXYQlMwZi7797Etc4lv7bkHcnmEkTI0SSCcwmB9S7eQRZUaqDnTMAQWqKhr8EQB-Q5G9ZQXYoNIap3GzUjYB_wjnN2v2BQmqQ1VP6vUsBvsZIun0hJDrOb8_TyJSL-gWXrSq3dIxz_SZZvnkmCVlTqB7tJjGGYs6iV19XumhUqEI5WIv_IfnpGFwfu7-w2eL0d3ZXY", 40588, 0xb510a52c0aef54fa },
	{ "1016", "1016", "eJxVj8Fuw0AIRP-Fc0495mcQNthG3sBqYVWlVf-9m1Z2kgsavdFohm-YdMXqgm4C12xdLrAGkt0x9XaiTS2RNbLp1FPd4AoTFbJZGC7gVQzZvQ380AdavEnkgHPxEEaWvQ8vNq9Bpnkf1scf6MtSBJluddwxKapnHO2H3eSTGg8M_-olGXPr0zOwa8V508L4JYXpja9kbjg-oXIG0nexcxJ3W8Ut4OcX_2JpQA", 39615, 0x123c3c0257f56277 },
	{ "1026", "1026", "eJx9kMFuwzAIht_F5x536ssgbBOXNYEI40XVtHcvrbZsUrZdLIuP78f4PaG8DlAhKKMUTecJ506nlLFB1iV3EIVsWGgm32nVqtICfHXt5MLiULm7cR7OKumcRg-593RKhixZtwjk2igQvZHdPKQWtKMxQo9k0BJ3wT22FxsZVuNCMSsZLXglaIziD_Gi67-wo7Dfgr08C2OaZoKKyxonN-irephug77x5xMO9d96jTa0-hiOctsuZPRjjo2V6KA8NzpWY_k_YjZiq0Ct7Y6jefwc4PMrDaXqEoLrlWTfGOc5fdwBPUGy9A", 40208, 0x7a38c875249fc437 },
};

fn void release_0_9_1_hints_come_out_the_same() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hints_test: extracted romfs not found, skipped");
		return;
	}
	foreach (parity_seed : PARITY_SEEDS)
	{
		// a fresh world per seed, as a seed's generation loads it (a plan interns item names into world.items)
		Progress quiet = progress::silent();
		World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
		defer game_world.free();
		DString out;
		out.init(mem);
		defer out.free();
		dump_seed(game_world, &out, parity_seed.seed, parity_seed.settings_string, &quiet);
		assert((usz)out.len() == parity_seed.release_0_9_1_length && fnv(out.str_view()) == parity_seed.release_0_9_1_fnv,
			"seed %s: output length %d, FNV-1a %x", parity_seed.id, out.len(), fnv(out.str_view()));
	}
}

fn void the_no_mask_flow_and_every_locations_area_come_out_as_in_0_9_1() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hints_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	dump_world(game_world, &out);
	// as release 0.9.1 wrote it: 1114 lines
	assert((usz)out.len() == 78708 && fnv(out.str_view()) == 0xd2e3da0dad2dc87a,
		"output length %d, FNV-1a %x", out.len(), fnv(out.str_view()));
}
