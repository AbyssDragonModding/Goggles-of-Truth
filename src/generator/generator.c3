// Making a seed: check the game, plan and place the items (with retries), choose hints, write the mod folder, the
// spoiler log, then switch the output folder's other seeds off and the saves over.
// (rando/generator.py generate and write_spoiler.) Zig: src/generator/generator.zig.
//
// The area's other steps are their own modules beside this one (src/generator/fill.c3 is goggles::generator::fill,
// src/generator/patches.c3 goggles::generator::patches, ...); this file was the area's comment-only root module until
// the generator itself was translated into it.
//
// Memory: everything a seed needs lives in one arena over `gpa`, freed when `generate` returns; the Result's strings are
// copied to the caller's `result_allocator`. `gpa` must be thread-safe (the program's heap is): the mod's files are
// compressed on several threads (patches, compressor; every core).
module goggles::generator::generator;
import goggles::game::world, goggles::game::gamecheck;
import goggles::logic::logic;
import goggles::generator::fill, goggles::generator::hints, goggles::generator::patches, goggles::generator::patchset;
import goggles::generator::bunny_hood_speed, goggles::generator::hardcore, goggles::generator::filecache;
import goggles::generator::teststart, goggles::generator::progressive_pickups, goggles::generator::ice_traps;
import goggles::platform::env, goggles::platform::hardcoresaves, goggles::platform::longshot;
import goggles::platform::modsfolders, goggles::platform::saves, goggles::platform::updater;
import goggles::core::fs, goggles::core::bytes, goggles::core::rng, goggles::core::progress, goggles::core::seedinfo;
import goggles::core::testplan, goggles::core::seedchecklist;
import goggles::core::mod_manager::manager;
import goggles::settings::settings, goggles::settings::table, goggles::settings::randomize, goggles::settings::cosmetics;
import goggles::version;
import std::collections::list, std::sort, std::time, std::math::random;

<* The seed couldn't be made; the Progress failure message says why. Zig: GenerateError.GenerationFailed. *>
excuse GENERATION_FAILED;

<*
 What to make. A zeroed Request is Zig's defaults (`.{}`): a random seed, the default folder name, the file cache on,
 the game's own cosmetics. Zig's null texts are null Strings here (`seed`, `mod_name`, `test_plan_text`,
 `switch_back_on_folder`); an empty `seed` or `mod_name` counts as none, as in Zig.
*>
struct Request
{
	<* the .nup or the romfs folder *>
	String game_path;
	String out_dir;
	Settings settings;
	<* null or "": a random seed *>
	String seed;
	<* null or "": GoT_<seed> (longshot::MOD_PREFIX) *>
	String mod_name;
	<* the exefs folder ("": next to the romfs folder) *>
	String exefs;
	<*
	 Compress every file without the file cache (filecache.c3). Zig: `use_file_cache = false`, turned the other way
	 round so a zeroed Request keeps Zig's default (the cache on). Only `goggles_cli --no-cache` sets it, to measure a
	 seed without the cache; the mod is byte for byte the same either way.
	*>
	bool no_file_cache;
	<*
	 Test seeds only (`goggles_cli generate --place`): items put at chosen locations before the fill. Written to
	 settings.txt, so a rebuild places them again.
	*>
	TestPlacement[] test_placements;
	<*
	 Every shuffled location's item, given (by location index; fill::NO_ITEM elsewhere): the fill doesn't run, and the
	 seed holds exactly these. An Archipelago slot's seed (archipelago/slot_seed.c3: the room placed the items). Empty
	 for every other seed. `given_placements_note` goes into settings.txt as its test placements, so a rebuild, which
	 can't place them again, refuses the folder instead of making another seed in it.
	*>
	ItemId[] given_placements;
	String given_placements_note;
	<* an Archipelago slot's seed: the items other players can send it (patches Inputs.remote_items) *>
	patches::RemoteItem[] remote_items;
	<* an Archipelago slot's seed, with or without `remote_items` (patches Inputs.is_archipelago_slot) *>
	bool is_archipelago_slot;
	<*
	 Test seeds only (`goggles_cli test`): the test plan's text (core/testplan), for its start: spawn, age, time, start
	 items, quests, flags, cutscenes. Kept in the seed folder as test_plan.toml; a rebuild without one here uses the
	 folder's. Its placements come in `test_placements`. A null String: none.
	*>
	String test_plan_text;
	<*
	 Rebuild Seed / `--rebuild`: the same seed made again into its own folder. Its saves stay with it
	 (saves::keep_saves_for_rebuild): the game's slots are never emptied or switched away for it.
	*>
	bool rebuild;
	<*
	 Test seeds only (testseed::prepare): the seed's own folder switched off since (_GoT_<name>), switched
	 back on (renamed to the seed's folder) to make the seed again in it. Why here and not in prepare: the rename waits
	 until every check has passed and files are about to be written, so a refused seed (the game running, a failed
	 fill) leaves the mods folder as it was. A null String: none.
	*>
	String switch_back_on_folder;
	<*
	 Tests only: the logic version to place the seed with and to write in its texts, instead of this release's
	 (version::LOGIC_VERSION). Why: the tests that compare whole seeds with the Zig reference's need its "0.8.8", as
	 0.9.0 changed the placements. A null or empty String: this release's.
	*>
	String logic_version;
	<*
	 How things look (settings/cosmetics): kept apart from `settings`, so they never enter the settings string or the
	 seed's random stream (a color never moves an item). Written to the seed's cosmetics.toml as a record. Read only
	 when `has_cosmetics`; otherwise the game's own (cosmetics::GAME_DEFAULTS, Zig's `.{}`), because a zeroed
	 Cosmetics is not the game's look (its blend mode would be MULTIPLY).
	*>
	Cosmetics cosmetics;
	bool has_cosmetics;
}

<* The cosmetics a request makes the seed with (see Request.cosmetics). *>
fn Cosmetics Request.chosen_cosmetics(&self) => self.has_cosmetics ? self.cosmetics : cosmetics::GAME_DEFAULTS;

<* The made seed. Every string is allocated with `generate`'s `result_allocator`; `free` releases them. *>
struct Result
{
	String seed;
	String settings_string;
	String mod_root;
	usz file_count;
	<* every shuffled location's id and the item key placed there (for tools that compare builds) *>
	Placement[] placement;
	<* the hints on the stones (label, kind and the location / area / item / joke line they name) *>
	HintRecord[] hints;
}

<* A hint as the result lists it. A null String is Zig's null (no area, location or item). *>
struct HintRecord
{
	String label;
	<* the kind's name ("woth", "item", ...): a constant, not allocated *>
	String kind;
	String area;
	String location;
	String item;
	usz line;
}

struct Placement
{
	String location;
	String item;
}

<* Frees what `generate` allocated for the result with `allocator`. *>
fn void Result.free(&self, Allocator allocator)
{
	self.seed.free(allocator);
	self.settings_string.free(allocator);
	self.mod_root.free(allocator);
	foreach (placed : self.placement)
	{
		placed.location.free(allocator);
		placed.item.free(allocator);
	}
	alloc::free(allocator, self.placement.ptr);
	foreach (record : self.hints)
	{
		record.label.free(allocator);
		if (record.area.ptr != null) record.area.free(allocator);
		if (record.location.ptr != null) record.location.free(allocator);
		if (record.item.ptr != null) record.item.free(allocator);
	}
	alloc::free(allocator, self.hints.ptr);
	*self = {};
}

const String SEED_ALPHABET @local = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

<*
 A random 10-character seed name, written into `buffer`, from the OS's random source as Zig's (std.Io.random).
 Zig: randomSeed.
*>
fn String random_seed(char[10]* buffer)
{
	char[10] raw;
	rng::fill_from_os_random(&raw);
	foreach (index, &character : *buffer) *character = SEED_ALPHABET[raw[index] % SEED_ALPHABET.len];
	return (String)(*buffer)[..];
}

<*
 The filler of a seed whose every shuffled location's item is given (Request.given_placements): each placed as given,
 and nothing else. Faults: GENERATION_FAILED when the list doesn't fit the plan (another scan of the game, or a shuffled
 location without an item).
*>
fn Filler*? place_given_items(Allocator a, Plan* plan, ItemId[] given, Progress* progress) @local
{
	if (given.len != plan.fixed.len)
	{
		return progress.fail(GENERATION_FAILED, "the given placements are for %d locations, the game has %d",
			given.len, plan.fixed.len)~;
	}
	Filler* filler = alloc::new(a, Filler);
	*filler = fill::filler_init(a, plan, 0, progress);
	foreach (index : plan.shuffled)
	{
		if (given[index] == fill::NO_ITEM)
		{
			return progress.fail(GENERATION_FAILED, "no item given for %s", plan.location(index).name)~;
		}
		filler.place(index, given[index]);
	}
	progress.log("Placing items: %d given placements, no fill", plan.shuffled.len());
	return filler;
}

<* The size of the generation arena's pages. *>
const usz GENERATION_ARENA_PAGE_SIZE @local = 1024 * 1024;

<*
 Makes one seed. `world_in`: the scanned game when the caller keeps one (the window), else null (it is scanned here).
 Strings in the result are allocated with `result_allocator`; everything else lives in a generation arena.
 `gpa` must be thread-safe (the program's heap is): the mod's files are compressed on several threads.
 Faults: GENERATION_FAILED (the Progress failure message says why) or mem::OUT_OF_MEMORY. Zig: generate.
*>
fn Result? generate(Allocator gpa, Allocator result_allocator, ProgramEnvironment* environment, Request request, World* world_in, Progress* progress)
{
	DynamicArenaAllocator arena_state;
	arena_state.init(gpa, GENERATION_ARENA_PAGE_SIZE);
	defer arena_state.free(); // the whole generation run is freed at once
	Allocator a = &arena_state;
	Clock started = clock::now();

	GameCheck game = gamecheck::check(a, request.exefs, request.game_path)!;
	if (!game.ok) return progress.fail(GENERATION_FAILED, "%s", game.message)~;
	progress.log("%s", game.message);
	// Mod Manager (core/mod_manager): mods switched on that change the same part of a file stop the seed before
	// anything is made, until the player chooses which one wins (the window opens its resolver for that)
	if (try conflicts = manager::describe_unresolved_conflicts(a, environment.app_dir))
	{
		return progress.fail(GENERATION_FAILED, "%s", conflicts)~;
	}

	Settings* st = &request.settings;
	String sstr = settings::to_string(a, st);
	char[10] seed_buffer;
	String seed = request.seed.len > 0 ? request.seed : random_seed(&seed_buffer);
	String name = request.mod_name.len > 0 ? request.mod_name : string::format(a, "%s%s", longshot::MOD_PREFIX, seed);
	refuse_while_game_holds_other_seeds(a, environment, request.out_dir, name, progress)!;

	World* own_world = null;
	defer if (own_world) own_world.free();
	World* game_world = world_in;
	if (!game_world)
	{
		World*? opened = world::init(gpa, request.game_path, progress);
		if (catch failure = opened)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return GENERATION_FAILED~; // the scan already said why
		}
		own_world = opened;
		game_world = opened;
	}

	// a test plan's start (teststart): the request's, or when rebuilding, the plan the seed folder keeps. Checked
	// against the game before the fill, so a wrong name stops the test at once (and before the earlier build's files,
	// the kept plan among them, are removed).
	String plan_folder = request.switch_back_on_folder.ptr != null ? request.switch_back_on_folder : fs::join(a, request.out_dir, name);
	String test_plan_text = request.test_plan_text;
	if (test_plan_text.ptr == null && request.rebuild)
	{
		String? kept_plan = testplan::read_from_seed_folder(a, plan_folder);
		if (catch failure = kept_plan)
		{
			if (failure != testplan::NO_PLAN_IN_SEED_FOLDER) return mem::OUT_OF_MEMORY~;
		}
		else
		{
			test_plan_text = kept_plan;
		}
	}
	teststart::Resolved resolved_start;
	teststart::Resolved* test_start = null;
	if (test_plan_text.ptr != null)
	{
		testplan::Problem problem;
		testplan::TestPlan? test_plan = testplan::parse(a, test_plan_text, &problem);
		if (catch test_plan) return progress.fail(GENERATION_FAILED, "test plan: %s", problem.message)~;
		teststart::Outcome? outcome = teststart::resolve(a, game_world, &test_plan.start);
		if (catch failure = outcome) return patch_error(failure, progress)~;
		if (!outcome.ready) return progress.fail(GENERATION_FAILED, "test plan: %s", outcome.problem)~;
		foreach (line : outcome.resolved.summary) progress.log("Test start: %s", line);
		resolved_start = outcome.resolved;
		test_start = &resolved_start;
	}

	progress.log("Building item pool...");
	// why: the logic version, not the release, so a release that only fixes patches places a seed the same way
	// (version.c3); the text is "<logic version>|<seed>|<settings string>" as before 0.7.4, so seeds made with 0.7.3
	// come out the same
	String logic_version = request.logic_version.len > 0 ? request.logic_version : version::LOGIC_VERSION;
	String seed_key = string::format(a, "%s|%s|%s", logic_version, seed, sstr);
	// the Random options (open areas, the bridge and its counts, random starting items), rolled from the seed into the
	// settings the fill and every patch read; the settings string keeps "Random" (settings/randomize)
	Rolled rolled = randomize::roll_random_choices(a, st, seed_key);
	Settings* rolled_st = alloc::new(a, Settings);
	*rolled_st = rolled.settings;
	foreach (roll : rolled.rolls) progress.log("Random: %s is %s", roll.label, roll.value);
	Roll[] random_rolls = rolled.rolls;
	// Ice Traps stay out of Archipelago slots (archipelago slot_plan does the same, so the room and the seed agree):
	// another player's world can't send one, and a trap is an item no other world knows
	if (request.is_archipelago_slot) rolled_st.set(ICE_TRAPS, settings::choice_value("off"));
	// Rock Shuffle stays out of them too (archipelago slot_plan does the same): the apworld doesn't know the rocks' checks yet
	if (request.is_archipelago_slot) rolled_st.set(SHUFFLE_ROCKS, settings::boolean_value(false));
	// and Cowsanity (0.9.2), for the same reason
	if (request.is_archipelago_slot) rolled_st.set(SHUFFLE_COWS, settings::boolean_value(false));
	// Starting Age: Adult always has an Open Kokiri Forest. An adult start begins past the forest's opening (the Forest
	// quest at Step02), which moves Mido aside, but his blocker flag stays set unless the forest is Open: child Link met
	// an invisible wall on the way to the Deku Tree (player report, 0.8.5). Closed and Closed Deku are for child starts
	// only.
	if (fill::starts_as_adult(rolled_st, seed_key) && !rolled_st.is(OPEN_FOREST, "open"))
	{
		rolled_st.set(OPEN_FOREST, settings::choice_value("open"));
		progress.log("Starting Age: Adult opens Kokiri Forest (Closed and Closed Deku are for child starts)");
		Roll[] with_forest = alloc::alloc_array(a, Roll, rolled.rolls.len + 1);
		with_forest[:rolled.rolls.len] = rolled.rolls[..];
		with_forest[rolled.rolls.len] = { .label = "Kokiri Forest", .value = "Open (adult start)" };
		random_rolls = with_forest;
	}
	Plan*? planned = fill::plan_init(a, game_world, rolled_st, seed_key);
	if (catch failure = planned) return plan_error(failure, progress)~;
	Plan* plan = planned;
	plan.chosen_settings = st;
	plan.random_rolls = random_rolls;
	if (request.test_placements.len > 0)
	{
		String problem = plan.apply_test_placements(request.test_placements)!;
		if (problem.ptr != null) return progress.fail(GENERATION_FAILED, "test placement: %s", problem)~;
		plan.test_placements_text = seedinfo::format_test_placements(a, request.test_placements);
		foreach (placement : request.test_placements)
		{
			progress.log("Test placement: %s holds %s", placement.location, placement.item);
		}
	}
	if (plan.exclusion_ignored.len() > 0)
	{
		progress.log("note: %d excluded location(s) can only hold a song or a boss reward with these settings, so they aren't excluded: %s",
			plan.exclusion_ignored.len(), string::join(a, plan.exclusion_ignored.array_view(), ", "));
	}
	if (plan.start_inventory.len > 0)
	{
		String[] names = alloc::alloc_array(a, String, plan.start_inventory.len);
		foreach (index, item : plan.start_inventory) names[index] = game_world.item_name_by_id(a, item);
		progress.log("Starting Inventory: %s", string::join(a, names, ", "));
	}
	if (plan.start_inventory_unknown.len > 0)
	{
		progress.log("warning: Starting Inventory: not items of this game, left out: %s", string::join(a, plan.start_inventory_unknown, ", "));
	}
	if (st.item_restrictions().len > 0)
	{
		progress.log("Item Restrictions: %d of %d entries apply", st.item_restrictions().len - plan.restriction_problems.len(),
			st.item_restrictions().len);
		foreach (problem : plan.restriction_problems) progress.log("warning: Item Restrictions: %s (ignored)", problem);
	}
	{
		usz behind_rocks = 0;
		foreach (behind : plan.behind_bomb_rock) if (behind) behind_rocks++;
		progress.log("Bomb Bag rule: %d spots behind bombable rocks never get the first Bomb Bag", behind_rocks);
	}
	usz user_excluded = plan.count_user_excluded();
	if (user_excluded > 0) progress.log("Excluded locations: %d of the shuffled locations only get junk", user_excluded);

	// locations no item set can reach are treated as excluded (they only get junk)
	{
		Filler probe = fill::filler_init(a, plan, 0, progress);
		List{ItemId} everything;
		everything.init(a);
		foreach (item : plan.pool) if (logic::is_read_by_logic(item)) everything.push(item);
		foreach (item : plan.fixed) if (item != fill::NO_ITEM) everything.push(item);
		ItemId[] none = alloc::alloc_array(a, ItemId, plan.fixed.len);
		none[..] = fill::NO_ITEM;
		Sweep full = probe.sweep(everything.array_view(), none);
		usz unreachable_count = 0;
		foreach (index : plan.shuffled)
		{
			if (!plan.reachable(index, &full.state))
			{
				unreachable_count++;
				if (!st.is(LOGIC_RULES, "none")) plan.excluded[index] = true;
			}
		}
		if (unreachable_count > 0 && !st.is(LOGIC_RULES, "none"))
		{
			progress.log("note: %d location(s) are out of logic and will only hold junk", unreachable_count);
		}
	}

	// every attempt gets its own stream from the seed's stream, so a seed always comes out the same
	Rng stream = rng::from_text(seed_key);
	Filler* placed_filler = null;
	String last_error = "";
	if (request.given_placements.len > 0)
	{
		placed_filler = place_given_items(a, plan, request.given_placements, progress)!;
		plan.test_placements_text = request.given_placements_note.copy(a);
	}
	for (usz attempt = 1; attempt <= 40 && !placed_filler; attempt++)
	{
		progress.log("Placing items (attempt %d)...", attempt);
		Filler* candidate = alloc::new(a, Filler);
		*candidate = fill::filler_init(a, plan, stream.next(), progress);
		if (catch failure = candidate.run())
		{
			if (failure != fill::PLACEMENT_FAILED) return plan_error(failure, progress)~;
			last_error = progress.failure_message().copy(a);
			continue;
		}
		if (st.is(LOGIC_RULES, "none"))
		{
			placed_filler = candidate;
			break;
		}
		Sweep result = candidate.sweep({}, candidate.contents());
		if (!result.state.is(WIN))
		{
			last_error = "seed not beatable";
			continue;
		}
		if (st.is(REACHABLE_LOCATIONS, "all"))
		{
			usz missing = 0;
			foreach (index : plan.shuffled) if (!result.got[index] && !plan.excluded[index]) missing++;
			if (missing > 0)
			{
				last_error = string::format(a, "%d locations unreachable", missing);
				continue;
			}
		}
		placed_filler = candidate;
		break;
	}
	if (!placed_filler)
	{
		if (request.test_placements.len > 0)
		{
			return progress.fail(GENERATION_FAILED, "could not place items after 40 attempts: %s - a test placement may be behind what its own item opens (Kokiri Forest's grotto chests need bombs and the Song of Storms, for example); choose a location that is open sooner.", last_error)~;
		}
		if (user_excluded > 0)
		{
			return progress.fail(GENERATION_FAILED, "could not place items after 40 attempts: %s - %d locations are excluded; the items that have to be placed (progression, dungeon items) may not fit in the rest, or not where they can be reached in time. Exclude fewer locations.", last_error, user_excluded)~;
		}
		return progress.fail(GENERATION_FAILED, "could not place items after 40 attempts: %s", last_error)~;
	}

	// Ice Traps: what each placed trap looks like (nothing without traps)
	{
		ItemId[] holding = alloc::alloc_array(a, ItemId, plan.forced.len);
		foreach (index, &slot : holding)
		{
			*slot = placed_filler.placed[index] != fill::NO_ITEM ? placed_filler.placed[index] : plan.forced[index];
		}
		plan.choose_ice_trap_looks(holding);
		usz trap_count = 0;
		foreach (index, item : holding)
		{
			if (!plan.is_ice_trap(item)) continue;
			if (plan.ice_trap_looks[index] == fill::NO_ITEM) return progress.fail(GENERATION_FAILED, "Ice Traps: the seed has no item a trap could look like")~;
			trap_count++;
		}
		if (trap_count > 0) progress.log("Ice Traps: %d placed, each looking like an item of the seed", trap_count);
	}

	Hint[] hint_list = {};
	if (!st.is(HINT_DISTRIBUTION, "none"))
	{
		progress.log("Choosing hints...");
		Hint[]? chosen = hints::choose(a, game_world, plan, placed_filler, seed, st.choice(HINT_DISTRIBUTION), st.is(GOSSIP_STONES, "mask"));
		if (catch failure = chosen) return patch_error(failure, progress)~;
		hint_list = chosen;
	}

	String mod_root = fs::join(a, request.out_dir, name);
	// The game files are only ever read: every patched file is written to the mod folder. Refuse an output folder inside
	// a romfs folder (the window checks this too), so a mistake can never write into the game files. A .nup is a single
	// file opened read-only, so there is nothing to protect there.
	if (game_world.files.kind == FOLDER)
	{
		// (Zig turned any failure of absolute() into OutOfMemory; so does this)
		String? game_absolute = fs::absolute(a, game_world.files.romfs);
		if (catch game_absolute) return mem::OUT_OF_MEMORY~;
		String? mod_absolute = fs::absolute(a, mod_root);
		if (catch mod_absolute) return mem::OUT_OF_MEMORY~;
		if (fs::is_inside(game_absolute, mod_absolute))
		{
			return progress.fail(GENERATION_FAILED, "The output folder must not be inside the romfs folder.")~;
		}
	}

	// a switched-off seed folder to make again in: its files are read from there until it is switched back on below
	String existing_seed_folder = request.switch_back_on_folder.ptr != null ? request.switch_back_on_folder : mod_root;
	if (request.rebuild)
	{
		// why checked again here (the window and the command line check before starting): nothing may rebuild a seed
		// over one with other placements, whichever way the request came; nothing has been written yet
		RebuildCheck check = check_rebuild(a, existing_seed_folder, logic_version)!;
		if (check.state == OTHER_PLACEMENTS)
		{
			return progress.fail(GENERATION_FAILED, "%s", placement_mismatch_message(a, name, check.info))~;
		}
		// why: the game would keep running on the old mod files and could save over the slots being kept
		if (try target = saves::target_for(a, environment, request.out_dir))
		{
			if (try running = saves::game_running(a, target))
			{
				if (running.len > 0)
				{
					return progress.fail(GENERATION_FAILED, "%s is running: close it first, then rebuild the seed (its saves are kept)", running)~;
				}
			}
		}
	}
	// every check has passed: only now is the switched-off seed folder switched back on (see Request.switch_back_on_folder)
	if (request.switch_back_on_folder.ptr != null)
	{
		String switched_off_folder = request.switch_back_on_folder;
		if (!fs::exists(mod_root) && fs::is_dir(switched_off_folder))
		{
			if (catch failure = fs::rename(switched_off_folder, mod_root))
			{
				return progress.fail(GENERATION_FAILED, "%s is switched off and couldn't be switched back on (%s). Close the game, then make the seed again (nothing was written).",
					name, zig_error_name(failure))~;
			}
			progress.log("%s was switched off: switched back on to make it again", name);
		}
	}
	clear_earlier_build(a, mod_root, name, progress)!;
	progress.log("Writing mod files...");
	ItemId[] placed = placed_filler.contents();
	// what gets patched: the shuffled placements and the forced items, not the vanilla fixed ones
	ItemId[] to_patch = alloc::alloc_array(a, ItemId, placed.len);
	foreach (index, &slot : to_patch)
	{
		*slot = placed_filler.placed[index] != fill::NO_ITEM ? placed_filler.placed[index] : plan.forced[index];
	}
	String out_romfs = fs::join(a, mod_root, "romfs");
	// the file cache: compressing the patched files is most of a seed's time, and many come out the same from seed to
	// seed (filecache)
	FileCache cache_state;
	FileCache* cache = null;
	if (!request.no_file_cache)
	{
		// (Zig's init could only run out of memory; here it fails only when the system can't make the lock)
		if (catch cache_state.init(a, environment.app_dir)) return mem::OUT_OF_MEMORY~;
		cache = &cache_state;
	}
	defer if (cache) cache.free();
	String[]? written = patches::write_patches(gpa, a, {
		.world = game_world,
		.plan = plan,
		.placed = to_patch,
		.hint_list = hint_list,
		.out_romfs = out_romfs,
		.cache = cache,
		.test_start = test_start,
		.cosmetics = request.chosen_cosmetics(),
		.remote_items = request.remote_items,
		.is_archipelago_slot = request.is_archipelago_slot,
	}, progress);
	if (catch failure = written) return patch_error(failure, progress)~;
	if (cache)
	{
		progress.log("File cache: %d of %d large files reused, %d compressed and stored", cache.hits, cache.hits + cache.misses, cache.misses);
		if (cache.finished_reused + cache.finished_stored > 0)
		{
			progress.log("File cache: %d finished file(s) reused, %d stored", cache.finished_reused, cache.finished_stored);
		}
		if (cache.replaced > 0) progress.log("File cache: %d damaged file(s) made again", cache.replaced);
		if (cache.has_warning()) progress.log("warning: the file cache is off for this seed: %s", cache.warning);
		if ((cache.misses > 0 || cache.finished_stored > 0) && !cache.has_warning()) cache.trim();
	}

	// Bunny Hood Speed Boost: a code patch, so it goes to the seed's exefs folder, not its romfs (bunny_hood_speed)
	// ...and the Hardcore code patches (hardcore) go into the same file: one patch file per executable
	List{ExecutableByteReplacement} executable_replacements;
	executable_replacements.init(a);
	BunnyHoodSpeedCode bunny_hood_code_bytes;
	if (try speed_multiplier = bunny_hood_speed::multiplier_from_setting_value(st.choice(BUNNY_HOOD_SPEED_BOOST)))
	{
		bunny_hood_code_bytes = bunny_hood_speed::multiplier_code_bytes(speed_multiplier);
		ExecutableByteReplacement[2] bunny_hood_runs = bunny_hood_speed::bunny_hood_speed_replacements(&bunny_hood_code_bytes);
		executable_replacements.push_all(&bunny_hood_runs);
		progress.log("Bunny Hood Speed Boost (%sx): in the game code patch", st.choice(BUNNY_HOOD_SPEED_BOOST));
	}
	if (st.flag(HARDCORE_LOSE_CONTAINER_PER_HIT))
	{
		ExecutableByteReplacement[4] container_loss_runs = hardcore::container_loss_replacements();
		executable_replacements.push_all(&container_loss_runs);
		progress.log("Every Hit Costs a Heart Container: in the game code patch");
	}
	if (st.flag(HARDCORE_SHIELD_BLOCKS_HALF_DAMAGE))
	{
		ExecutableByteReplacement[2] shield_block_runs = hardcore::shield_block_replacements(st.flag(HARDCORE_LOSE_CONTAINER_PER_HIT));
		executable_replacements.push_all(&shield_block_runs);
		progress.log("Shield Blocks Take Half Damage: in the game code patch");
	}
	if (executable_replacements.len() > 0)
	{
		String? patch_path = bunny_hood_speed::write_executable_patch(a, mod_root, executable_replacements.array_view());
		if (catch failure = patch_path)
		{
			if (failure == mem::OUT_OF_MEMORY || failure == fs::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
			return progress.fail(GENERATION_FAILED, "couldn't write the game code patch to %s (%s)", mod_root, zig_error_name(failure))~;
		}
		progress.log("Game code patch: %s written; Longshot applies it the next time it builds the game", patch_path);
	}

	// every seed has its spoiler log (Create Spoiler Log was a setting until 0.8.6)
	if (catch failure = write_spoiler(a, game_world, plan, placed_filler, hint_list, seed, sstr, mod_root, logic_version))
	{
		return patch_error(failure, progress)~;
	}
	String settings_txt = settings_text(a, seed, sstr, plan.test_placements_text, logic_version);
	if (catch failure = fs::write_all(fs::join(a, mod_root, "settings.txt"), settings_txt))
	{
		return progress.fail(GENERATION_FAILED, "couldn't write settings.txt (%s)", zig_error_name(failure))~;
	}
	// the shuffled shop shelves' bought flags, for the Checklist's Track save (core/seedchecklist_shops.c3)
	if (catch failure = write_shop_shelf_flags(a, game_world, plan, to_patch, mod_root))
	{
		return progress.fail(GENERATION_FAILED, "couldn't write %s (%s)", seedchecklist::SHOP_SHELF_FLAGS_FILE_NAME, zig_error_name(failure))~;
	}
	// Death Erases the Save: tells the overlay and the window this seed's saves go when Link dies (hardcoresaves)
	if (st.flag(HARDCORE_DELETE_SAVE_ON_DEATH))
	{
		if (catch failure = fs::write_all(fs::join(a, mod_root, hardcoresaves::SEED_MARKER), hardcoresaves::SEED_MARKER_TEXT))
		{
			return progress.fail(GENERATION_FAILED, "couldn't write %s (%s)", hardcoresaves::SEED_MARKER, zig_error_name(failure))~;
		}
	}
	// the colors and looks this build used (a record: a rebuild uses the window's current cosmetics)
	Cosmetics chosen_cosmetics = request.chosen_cosmetics();
	String cosmetics_text = cosmetics::seed_folder_file_text(a, &chosen_cosmetics);
	if (catch failure = fs::write_all(fs::join(a, mod_root, cosmetics::FILE_NAME_IN_SEED_FOLDER), cosmetics_text))
	{
		return progress.fail(GENERATION_FAILED, "couldn't write %s (%s)", cosmetics::FILE_NAME_IN_SEED_FOLDER, zig_error_name(failure))~;
	}
	if (test_plan_text.ptr != null)
	{
		// kept with the seed, so a rebuild makes the same start (testplan::read_from_seed_folder)
		if (catch failure = fs::write_all(fs::join(a, mod_root, testplan::FILE_NAME_IN_SEED_FOLDER), test_plan_text))
		{
			return progress.fail(GENERATION_FAILED, "couldn't write %s (%s)", testplan::FILE_NAME_IN_SEED_FOLDER, zig_error_name(failure))~;
		}
	}
	// a Longshot Nightly profile only loads a mod folder with a manifest (longshot::MOD_MANIFEST_FILE), and only once the
	// mod is switched on in its profile.json (a mod it hasn't seen starts off)
	if (try nightly_profile = modsfolders::longshot_nightly_profile_of(a, request.out_dir))
	{
		if (catch failure = longshot::write_mod_manifest_if_missing(mod_root, name))
		{
			if (failure == fs::OUT_OF_MEMORY || failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
			return progress.fail(GENERATION_FAILED, "couldn't write %s (%s)", longshot::MOD_MANIFEST_FILE, zig_error_name(failure))~;
		}
		String mod_id = longshot::mod_id_of(a, name);
		bool switched_on = longshot::switch_mod_on_in_profile(nightly_profile, name, mod_id) ?? false;
		if (switched_on)
		{
			progress.log("Longshot: %s switched on in the profile's mod list", name);
		}
		else
		{
			progress.log("warning: Longshot's profile.json couldn't be updated: switch %s on in Longshot's Mods tab", name);
		}
		if (fs::is_dir(fs::join(a, mod_root, "exefs")))
		{
			progress.log("Longshot: this seed changes the game's code, so Longshot asks you to allow %s once before it builds the game", name);
		}
	}

	switch_other_seeds(a, environment, request.out_dir, name, request.rebuild, progress);

	long milliseconds = (long)started.to_now() / 1_000_000;
	progress.log("Done in %d.%ds: %d files written to %s", milliseconds / 1000, (milliseconds % 1000) / 100, written.len, mod_root);
	return {
		.seed = seed.copy(result_allocator),
		.settings_string = sstr.copy(result_allocator),
		.mod_root = mod_root.copy(result_allocator),
		.file_count = written.len,
		.placement = placement_list(result_allocator, game_world, placed_filler),
		.hints = hint_records(result_allocator, game_world, hint_list),
	};
}

fn Placement[] placement_list(Allocator allocator, World* game_world, Filler* filler) @local
{
	List{Placement} out;
	out.init(allocator);
	foreach (index, item : filler.placed)
	{
		if (item == fill::NO_ITEM) continue;
		out.push({
			.location = game_world.locations[(sz)index].id.copy(allocator),
			.item = game_world.items.name(item).copy(allocator),
		});
	}
	// the list's own array, cut to its length (freed with the allocator, as Result.free does)
	Placement[] list = alloc::alloc_array(allocator, Placement, out.len());
	list[..] = out.array_view()[..];
	out.free();
	return list;
}

fn HintRecord[] hint_records(Allocator allocator, World* game_world, Hint[] list) @local
{
	HintRecord[] out = alloc::alloc_array(allocator, HintRecord, list.len);
	foreach (index, hint : list)
	{
		HintRecord* record = &out[index];
		*record = { .label = hint.label.copy(allocator), .kind = hint.kind.tag_name(), .line = hint.line };
		if (hint.area.ptr != null) record.area = hint.area.copy(allocator);
		if (hint.location != hints::NO_LOCATION) record.location = game_world.locations[(sz)hint.location].id.copy(allocator);
		if (hint.item != fill::NO_ITEM) record.item = game_world.items.name(hint.item).copy(allocator);
	}
	return out;
}

<*
 The fill's faults as the generator reports them (Zig: planError): placement and layout problems keep the message the
 step gave, unreadable or unexpected game files get a short one. Returns the fault to pass on.
*>
fn fault plan_error(fault failure, Progress* progress) @local
{
	switch (failure)
	{
		case mem::OUT_OF_MEMORY:
			return failure;
		case fill::PLACEMENT_FAILED:
		case patchset::NOT_AS_EXPECTED:
			return progress.fail(GENERATION_FAILED, "%s", progress.failure_message());
		case world::GAME_FILES:
			return progress.fail(GENERATION_FAILED, "a game file couldn't be read");
		case bytes::INVALID_DATA:
			return progress.fail(GENERATION_FAILED, "a game file isn't as expected");
		default:
			// (no other fault reaches here from the fill; kept as Zig's catch-all would read)
			return progress.fail(GENERATION_FAILED, "%s", progress.failure_message());
	}
}

<*
 The faults of the later steps (test start, hints, patches, the spoiler log) as the generator reports them (Zig:
 patchError): the step already said why, except for unreadable or unexpected game files; a step that left no message
 gets the fault's name.
*>
fn fault patch_error(fault failure, Progress* progress) @local
{
	switch (failure)
	{
		case mem::OUT_OF_MEMORY:
			return failure;
		case world::GAME_FILES:
			return progress.fail(GENERATION_FAILED, "a game file couldn't be read");
		case bytes::INVALID_DATA:
			return progress.fail(GENERATION_FAILED, "a game file isn't as expected");
		default:
			// the step already said why (NotAsExpected, SettingFailed, WriteFailed)
			if (progress.failure_message().len == 0) progress.set_failure("%s", zig_error_name(failure));
			return GENERATION_FAILED;
	}
}

<* The name Zig's @errorName gave a fault the generator prints. *>
fn String zig_error_name(fault failure)
{
	switch (failure)
	{
		case fs::NOT_FOUND: return "NotFound";
		case fs::ACCESS_DENIED: return "AccessDenied";
		case fs::ALREADY_EXISTS: return "AlreadyExists";
		case fs::IO_FAILED: return "IoFailed";
		case fs::OUT_OF_MEMORY: return "OutOfMemory";
		case mem::OUT_OF_MEMORY: return "OutOfMemory";
		case bunny_hood_speed::RECORD_TOO_LONG: return "RecordTooLong";
		case bunny_hood_speed::OFFSET_IS_END_MARKER: return "OffsetIsEndMarker";
		case fill::PLACEMENT_FAILED: return "PlacementFailed";
		case teststart::NO_SUCH_ITEM: return "NoSuchItem";
		default: return patches::write_fault_name(failure);
	}
}

<*
 Longshot and emulators load every mod folder: the other seeds are switched off, and with Per-Seed Saves the saves
 follow the new seed.
 Stops before anything is made when the game is running and other seeds in the output folder are switched on.
 Why: the running game keeps every switched-on seed's files open, so they can't be switched off (renamed or moved), and
 the game would load them together with the new seed (test report: older test seeds stayed on). Rebuilding a seed is
 refused while the game runs anyway (generate).
*>
fn void? refuse_while_game_holds_other_seeds(Allocator a, ProgramEnvironment* environment, String out_dir, String name, Progress* progress) @local
{
	SaveTarget? target = saves::target_for(a, environment, out_dir);
	if (catch target) return;
	String? running = saves::game_running(a, target);
	if (catch running) return;
	if (running.len == 0) return;
	List{String} other_active_seeds;
	other_active_seeds.init(a);
	if (modsfolders::switches_mods_off_by_renaming(a, out_dir))
	{
		foreach (seed_name : longshot::active_seeds(a, out_dir, name)) other_active_seeds.push(seed_name);
	}
	if (target.kind == EMULATOR)
	{
		foreach (seed_entry : saves::seeds(a, target))
		{
			if (seed_entry.on && seed_entry.name != name) other_active_seeds.push(seed_entry.name);
		}
	}
	if (other_active_seeds.len() == 0) return;
	String listed = string::join(a, other_active_seeds.array_view(), ", ");
	return progress.fail(GENERATION_FAILED, "%s is running and these seeds are switched on: %s. While the game runs it keeps their files open, so they can't be switched off, and it would load them together with the new seed. Close %s first, then make the seed again (nothing was written).",
		running, listed, running)~;
}

fn void switch_other_seeds(Allocator a, ProgramEnvironment* environment, String out_dir, String name, bool rebuild, Progress* progress) @local
{
	if (modsfolders::switches_mods_off_by_renaming(a, out_dir))
	{
		// two seeds at once would mix, so the others are switched off
		foreach (renamed : longshot::switch_off_other_seeds(a, out_dir, name))
		{
			progress.log("Longshot: switched off the older seed %s (renamed to %s)", renamed.old_name, renamed.new_name);
		}
		String[] left = longshot::active_seeds(a, out_dir, name);
		if (left.len > 0)
		{
			progress.log("WARNING: Longshot would load these seeds too, and they couldn't be renamed (close the game first, then put _ in front of their names): %s",
				string::join(a, left, ", "));
		}
		// the player's other mods are left switched on, but one that replaces the seed's files is named
		foreach (clash : longshot::mods_replacing_seed_files(a, out_dir, name))
		{
			if (clash.replaces_texts)
			{
				progress.log("WARNING: the mod %s is switched on and replaces this seed's game texts (files in common: %d). New item names show as \"MsgNotFound\" and their item windows can softlock. Switch it off while playing this seed (close the game, then put _ in front of its folder name).",
					clash.mod_folder_name, clash.shared_files);
			}
			else
			{
				progress.log("WARNING: the mod %s is switched on and replaces some of this seed's game files (files in common: %d), so parts of the seed may not work. Switch it off while playing this seed (close the game, then put _ in front of its folder name).",
					clash.mod_folder_name, clash.shared_files);
			}
		}
	}
	SaveTarget? target = saves::target_for(a, environment, out_dir);
	if (catch target) return;
	if (target.note.len > 0) progress.log("WARNING: %s", target.note);
	if (target.kind == EMULATOR)
	{
		// the emulator loads every mod folder in load/<title id>: move the other seeds out
		List{String} before;
		before.init(a);
		foreach (seed_entry : saves::seeds(a, target))
		{
			if (seed_entry.on && seed_entry.name != name) before.push(seed_entry.name);
		}
		String[] failed = saves::switch_off_emulator_seeds(a, target, name);
		mergesort(before.array_view(), &fill::compare_bytes, buffer_allocator: a);
		foreach (seed_name : before)
		{
			bool did_fail = false;
			foreach (failed_name : failed) if (failed_name == seed_name) did_fail = true;
			if (!did_fail) progress.log("Emulator: switched off the older seed %s (moved to %s)", seed_name, target.off);
		}
		if (failed.len > 0)
		{
			progress.log("WARNING: the emulator would load these seeds too, and they couldn't be moved (close the emulator first): %s",
				string::join(a, failed, ", "));
		}
	}
	// every seed keeps its own save slots (Per-Seed Saves was a setting until 0.8.6)
	SaveMessages messages;
	messages.init(a);
	bool switch_failed = false;
	if (rebuild)
	{
		if (catch saves::keep_saves_for_rebuild(a, environment, target, name, &messages)) switch_failed = true;
	}
	else
	{
		if (catch saves::switch_saves(a, environment, target, name, &messages)) switch_failed = true;
	}
	if (switch_failed)
	{
		progress.log("WARNING: per-seed saves not switched (%s). Your saves weren't changed; once the game is closed, use Play This Seed on the General Settings tab.",
			messages.failure);
	}
	foreach (line : messages.lines) progress.log("Per-seed saves: %s", line);
}

// ------------------------------------------------------------------------------------------------ seed folders

<*
 settings.txt (also the top of spoiler.txt): the release, the logic version (labelled "Placement version", the name
 every seed folder has used), the seed and the settings string. Rebuilding a seed reads it back (core/seedinfo), and
 per-seed saves compare it to know a seed folder's saves fit. A test seed adds its chosen placements ("Test placements:
 ..."); they are only listed there, not in the spoiler's regions (they aren't shuffled). `logic_version` is this
 release's unless a test asks for another (Request.logic_version). Zig: settingsText.
*>
fn String settings_text(Allocator allocator, String seed, String settings_string, String test_placements_text,
	String logic_version = version::LOGIC_VERSION)
{
	if (test_placements_text.len == 0)
	{
		return string::format(allocator, "%s %s\nPlacement version: %s\nSeed: %s\nSettings string: %s\n",
			version::RANDOMIZER_NAME, version::RELEASE_VERSION, logic_version, seed, settings_string);
	}
	return string::format(allocator, "%s %s\nPlacement version: %s\nSeed: %s\nSettings string: %s\nTest placements: %s\n",
		version::RANDOMIZER_NAME, version::RELEASE_VERSION, logic_version, seed, settings_string, test_placements_text);
}

<* What `check_rebuild` found (Zig: the RebuildCheck union's tags). *>
enum RebuildState : char
{
	<* the folder can be made again with this release: the same seed, settings string and placements *>
	READY,
	<* no readable settings.txt in the folder *>
	NOT_A_SEED,
	<* made by a release whose placements differ: a rebuild would put items elsewhere, and its saves wouldn't fit *>
	OTHER_PLACEMENTS,
}

<* Zig: RebuildCheck (a tagged union). `info` is set for READY and OTHER_PLACEMENTS. *>
struct RebuildCheck
{
	RebuildState state;
	SeedInfo info;
}

<*
 Can the seed in `seed_folder` be rebuilt with this release? Strings point into memory from `allocator` (the
 settings.txt text is kept there). Only fault: fs::OUT_OF_MEMORY (Zig: OutOfMemory). `logic_version` is this
 release's unless a test asks for another (Request.logic_version). Zig: checkRebuild.
*>
fn RebuildCheck? check_rebuild(Allocator allocator, String seed_folder, String logic_version = version::LOGIC_VERSION)
{
	String path = fs::join(allocator, seed_folder, "settings.txt");
	char[]? text = fs::read_all(allocator, path);
	if (catch failure = text)
	{
		if (failure == fs::OUT_OF_MEMORY) return failure~;
		return { .state = NOT_A_SEED };
	}
	SeedInfo? info = seedinfo::parse_settings_text((String)text);
	if (catch info) return { .state = NOT_A_SEED };
	if (info.logic_version != logic_version) return { .state = OTHER_PLACEMENTS, .info = info };
	return { .state = READY, .info = info };
}

<*
 Why a seed with other placements can't be rebuilt, for the window and the command line alike: the reason, and that the
 seed and its saves are untouched and still playable. Why refuse at all: the logic version goes into the seed's random
 stream (version.c3), so rebuilt with another one, the same seed number would put items elsewhere and the saves (which
 record what was collected where) would no longer fit. Zig: placementMismatchMessage.
*>
fn String placement_mismatch_message(Allocator allocator, String seed_name, SeedInfo info)
{
	// (this release's logic version always parses: version.c3 checks it at compile time; a seed's unreadable one counts
	// as older)
	bool made_by_newer = false;
	if (try seed_placements = updater::parse_semantic_version(info.logic_version))
	{
		made_by_newer = updater::compare_semantic_versions(seed_placements,
			updater::parse_semantic_version(version::LOGIC_VERSION)!!) > 0;
	}
	String reason = made_by_newer
		? "it was made by a newer version that places items differently"
		: "this version places items differently than the one that made it";
	return string::format(allocator,
		"%s can't be rebuilt with %s: %s (seed made by %s, placement version %s; this version's placement version "
		"is %s), so a rebuild would be a different seed.\n\nYour seed and its saves are safe and nothing was changed: keep "
		"playing it as it is. It just won't get the fixes and features of %s; start a new seed for those.",
		seed_name, version::RELEASE_VERSION, reason, info.release, info.logic_version, version::LOGIC_VERSION,
		version::RELEASE_VERSION);
}

<*
 Writes shop_shelf_flags.tsv (core/seedchecklist_shops.c3): each shuffled shop shelf and the save flag that shows it
 bought. As patches builds the shelves (patch_actor's SHOP case): a shelf holding an item that isn't junk becomes a
 Shop_Rando_ shelf hidden once IsGet.<its item's event actor> is set, a progressive item's being the shelf's own
 stand-in item (progressive_pickups), an Ice Trap's its own trap item (ice_traps); junk leaves the shelf's normal
 goods, with no flag. `placed`: what was patched (per location, fill::NO_ITEM for none). No file when the seed has no
 such shelf.
*>
fn void? write_shop_shelf_flags(Allocator a, World* game_world, Plan* plan, ItemId[] placed, String mod_root) @local
{
	progressive_pickups::Needs stand_in_needs = progressive_pickups::needs_of(a, game_world, placed)!;
	ice_traps::Needs ice_trap_needs = ice_traps::needs_of(a, plan, placed);
	List{ShopShelfFlag} rows;
	rows.init(a);
	foreach (usz index, item : placed)
	{
		if (item == fill::NO_ITEM) continue;
		Location* location = &game_world.locations[(sz)index];
		if (location.kind != world::Kind.SHOP || game_world.items.is_junk(item)) continue;
		String event_actor = stand_in_needs.shelf_item_at(index);
		if (event_actor.ptr == null) event_actor = ice_trap_needs.actor_at(index);
		if (event_actor.ptr == null) event_actor = game_world.handed_out_actor_for_id(a, item, EVENT);
		// why skipped: patches fails the seed for an item with no actor, so a seed that got here has none
		if (event_actor.ptr == null) continue;
		rows.push({ .location_name = location.name, .bought_flag = string::format(a, "IsGet.%s", event_actor) });
	}
	if (rows.len() == 0) return;
	fs::write_all(fs::join(a, mod_root, seedchecklist::SHOP_SHELF_FLAGS_FILE_NAME), seedchecklist::shop_shelf_flags_text(a, rows.array_view()))!;
}

<*
 What every build writes at the top of a mod folder (and checklist.xlsx, which builds before 0.8.5 wrote: a rebuild
 removes it). The Checklist tab's checklist.toml isn't one: a rebuild keeps the player's progress. Everything else there
 (the stored per-seed saves in saves/) is kept when a seed is made again into its own folder.
*>
const String[*] GENERATED_ENTRIES = {
	"romfs", "exefs", "settings.txt", "spoiler.txt", "spoiler.json", "checklist.xlsx", testplan::FILE_NAME_IN_SEED_FOLDER,
	cosmetics::FILE_NAME_IN_SEED_FOLDER, hardcoresaves::SEED_MARKER, seedchecklist::SHOP_SHELF_FLAGS_FILE_NAME,
};

<*
 Rebuilding a seed into its folder: the earlier build's files go first, so a file the new build no longer changes
 doesn't stay behind. Only the entries a build writes are removed.
*>
fn void? clear_earlier_build(Allocator a, String mod_root, String name, Progress* progress) @local
{
	if (!fs::is_dir(mod_root)) return;
	bool removed_any = false;
	foreach (entry : GENERATED_ENTRIES)
	{
		String path = fs::join(a, mod_root, entry);
		if (fs::is_dir(path))
		{
			if (catch failure = fs::delete_tree(path))
			{
				return progress.fail(GENERATION_FAILED, "couldn't remove the earlier build's %s (%s); close the game and try again", path, zig_error_name(failure))~;
			}
			removed_any = true;
		}
		else if (fs::exists(path))
		{
			if (catch failure = fs::delete_file(path))
			{
				return progress.fail(GENERATION_FAILED, "couldn't remove the earlier build's %s (%s); close the game and try again", path, zig_error_name(failure))~;
			}
			removed_any = true;
		}
	}
	if (removed_any) progress.log("%s already exists: its earlier mod files are replaced (its stored saves are kept)", name);
}

// ------------------------------------------------------------------------------------------------------- spoiler

struct SpoilerRow @local
{
	String location;
	String item;
}

<* Zig's lessPair: by location, then item, as bytes. *>
fn int compare_rows(SpoilerRow x, SpoilerRow y) @local
{
	int order = fill::compare_bytes(x.location, y.location);
	if (order != 0) return order;
	return fill::compare_bytes(x.item, y.item);
}

struct RegionRows @local
{
	String name;
	List{SpoilerRow} rows;
}

fn int compare_regions(RegionRows x, RegionRows y) @local => fill::compare_bytes(x.name, y.name);

<* `text` padded with spaces to `width` (Python's "%-28s"). *>
fn void padded(DString* out, String text, usz width) @local
{
	out.append(text);
	for (usz n = text.len; n < width; n++) out.append_char(' ');
}

<* A setting's value as the spoiler log prints it (Python's str / repr). *>
fn String value_text(Allocator a, SettingValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: return value.boolean ? "True" : "False";
		case INT: return string::format(a, "%d", value.integer);
		case CHOICE: return value.choice;
		case LIST:
			// Python's repr of a list of strings
			DString out;
			out.init(a);
			out.append_char('[');
			foreach (index, entry : value.list)
			{
				if (index > 0) out.append(", ");
				out.appendf("'%s'", entry);
			}
			out.append_char(']');
			return out.str_view();
	}
}

<* A setting's value as JSON (Zig's std.json.fmt: compact, strings escaped as longshot::append_json_string does). *>
fn void json_value(DString* out, SettingValue value) @local
{
	switch (value.kind)
	{
		case BOOLEAN: out.append(value.boolean ? "true" : "false");
		case INT: out.appendf("%d", value.integer);
		case CHOICE: longshot::append_json_string(out, value.choice);
		case LIST:
			out.append_char('[');
			foreach (index, entry : value.list)
			{
				if (index > 0) out.append_char(',');
				longshot::append_json_string(out, entry);
			}
			out.append_char(']');
	}
}

<*
 spoiler.txt and spoiler.json next to the mod: where every item is, the hints and the settings. Faults:
 patches::WRITE_FAILED (the folder or a file couldn't be written). Zig: writeSpoiler.
*>
fn void? write_spoiler(Allocator a, World* game_world, Plan* plan, Filler* filler, Hint[] hint_list, String seed, String sstr, String mod_root,
	String logic_version) @local
{
	if (catch fs::make_path(mod_root)) return patches::WRITE_FAILED~;
	ItemId[] contents = filler.contents();
	Location[] locs = game_world.locations.array_view();

	// the playthrough: the progression items each sphere collects (placed ones only)
	List{SpoilerRow[]} playthrough;
	playthrough.init(a);
	Sweep sweep = filler.sweep({}, contents);
	foreach (sphere : sweep.spheres)
	{
		List{SpoilerRow} progression;
		progression.init(a);
		foreach (index : sphere)
		{
			ItemId item = contents[index];
			if (logic::is_progression(item) && filler.placed[index] != fill::NO_ITEM)
			{
				progression.push({ locs[index].name, plan.spoiler_item_text(a, index, item) });
			}
		}
		if (progression.len() > 0)
		{
			mergesort(progression.array_view(), &compare_rows, buffer_allocator: a);
			playthrough.push(progression.array_view());
		}
	}

	// every shuffled location, by region, and a test seed's chosen placements (they left the shuffle, but each is a
	// check the player finds, and a shop shelf among them has a price only this list shows: the overlay's seen shop
	// shelves read it, 0.9.2 in-game test)
	List{usz} listed;
	listed.init(a);
	foreach (index : plan.shuffled) listed.push(index);
	foreach (usz index, forced_item : plan.forced)
	{
		if (forced_item != fill::NO_ITEM && !plan.is_shuffled[index]) listed.push(index);
	}
	List{RegionRows} regions;
	regions.init(a);
	foreach (index : listed)
	{
		Location* loc = &locs[index];
		String region = loc.has_region() ? game_world.region_name(loc.region) : "Events";
		ItemId item = plan.forced[index] != fill::NO_ITEM ? plan.forced[index] : contents[index];
		String item_text = plan.spoiler_item_text(a, index, item);
		if (loc.kind == world::Kind.SHOP)
		{
			if (item == loc.vanilla || game_world.items.is_junk(item))
			{
				item_text = "(normal shop goods)";
			}
			else
			{
				item_text = string::format(a, "%s  [%d rupees]", item_text, plan.shop_prices[index]);
			}
		}
		else if (plan.scrub_prices[index] != fill::NO_PRICE)
		{
			item_text = string::format(a, "%s  [%d rupees]", item_text, plan.scrub_prices[index]);
		}
		RegionRows* slot = null;
		foreach (&r : regions) if (r.name == region) slot = r;
		if (!slot)
		{
			RegionRows fresh = { .name = region };
			fresh.rows.init(a);
			regions.push(fresh);
			slot = &regions[regions.len() - 1];
		}
		slot.rows.push({ loc.name, item_text });
	}
	mergesort(regions.array_view(), &compare_regions, buffer_allocator: a);

	DString txt;
	txt.init(a, 64 * 1024);
	txt.append(settings_text(a, seed, sstr, plan.test_placements_text, logic_version));
	txt.append("\nSettings:\n");
	Settings* shown_settings = plan.chosen_settings ? plan.chosen_settings : plan.st;
	foreach (spec : table::SPECS)
	{
		txt.append("  ");
		padded(&txt, string::format(a, "%s:", spec.label), 28);
		txt.appendf(" %s\n", value_text(a, shown_settings.get(spec.key)));
	}
	// what the seed chose for Starting Age: Random and Barren Dungeons
	txt.append("\nThis seed:\n");
	txt.appendf("  Starting age:               %s\n", plan.options.start_adult ? "Adult" : "Child");
	foreach (roll : plan.random_rolls)
	{
		txt.append("  ");
		padded(&txt, string::format(a, "%s:", roll.label), 28);
		txt.appendf(" %s\n", roll.value);
	}
	// Ice Traps: how many the seed has, and the share of checks asked for (Random draws it; fewer when the seed has
	// less junk, MAX_ICE_TRAPS at most)
	if (plan.ice_traps_made > 0)
	{
		txt.appendf("  Ice Traps:                  %d (%s%d.%d%% of %d checks)\n", plan.ice_traps_made,
			plan.st.choice(ICE_TRAPS) == "custom" ? "Custom Range: " : (fill::ice_trap_share_is_random(plan.st) ? "Random: " : ""),
			plan.ice_trap_share / 10, plan.ice_trap_share % 10,
			plan.ice_trap_checks);
	}
	if (plan.barren_dungeons.len > 0)
	{
		String[] names = alloc::alloc_array(a, String, plan.barren_dungeons.len);
		foreach (k, folder : plan.barren_dungeons) names[k] = game_world.region_name(folder);
		txt.appendf("  Barren dungeons:            %s\n", string::join(a, names, ", "));
	}
	if (plan.start_inventory.len > 0)
	{
		String[] names = alloc::alloc_array(a, String, plan.start_inventory.len);
		foreach (k, item : plan.start_inventory) names[k] = game_world.item_name_by_id(a, item);
		txt.appendf("  Starting inventory:         %s\n", string::join(a, names, ", "));
	}
	txt.append("\nPlaythrough:\n");
	foreach (n, sphere : playthrough)
	{
		txt.appendf("  Sphere %d\n", n + 1);
		foreach (row : sphere)
		{
			txt.append("    ");
			padded(&txt, row.location, 55);
			txt.appendf(" %s\n", row.item);
		}
	}
	if (hint_list.len > 0)
	{
		txt.appendf("\nHints (%s):\n", plan.st.choice(HINT_DISTRIBUTION));
		foreach (hint : hint_list)
		{
			txt.append("  ");
			padded(&txt, hint.label, 34);
			txt.append_char(' ');
			padded(&txt, hint.kind.tag_name(), 9);
			txt.appendf(" %s\n", hints::text(a, game_world, hint, false));
		}
	}
	txt.append("\nLocations:\n");
	foreach (&r : regions)
	{
		txt.appendf("  %s\n", r.name);
		mergesort(r.rows.array_view(), &compare_rows, buffer_allocator: a);
		foreach (row : r.rows)
		{
			txt.append("    ");
			padded(&txt, row.location, 55);
			txt.appendf(" %s\n", row.item);
		}
	}
	if (catch fs::write_all(fs::join(a, mod_root, "spoiler.txt"), txt.str_view())) return patches::WRITE_FAILED~;

	// spoiler.json
	DString js;
	js.init(a, 64 * 1024);
	js.append("{\n \"version\": ");
	longshot::append_json_string(&js, version::RELEASE_VERSION);
	js.append(",\n \"placement_version\": ");
	longshot::append_json_string(&js, logic_version);
	js.append(",\n \"seed\": ");
	longshot::append_json_string(&js, seed);
	js.append(",\n \"settings_string\": ");
	longshot::append_json_string(&js, sstr);
	js.append(",\n \"settings\": {");
	foreach (index, spec : table::SPECS)
	{
		js.append(index > 0 ? ",\n  " : "\n  ");
		longshot::append_json_string(&js, spec.key.name());
		js.append(": ");
		json_value(&js, plan.st.get(spec.key));
	}
	js.append("\n },\n \"playthrough\": [");
	foreach (index, sphere : playthrough)
	{
		js.append(index > 0 ? ",\n  [" : "\n  [");
		foreach (k, row : sphere)
		{
			js.append(k > 0 ? ",\n   [" : "\n   [");
			longshot::append_json_string(&js, row.location);
			js.append(", ");
			longshot::append_json_string(&js, row.item);
			js.append_char(']');
		}
		js.append("\n  ]");
	}
	js.append("\n ],\n \"hints\": {");
	foreach (index, hint : hint_list)
	{
		js.append(index > 0 ? ",\n  " : "\n  ");
		longshot::append_json_string(&js, hint.label);
		js.append(": {\"kind\": ");
		longshot::append_json_string(&js, hint.kind.tag_name());
		js.append(", \"text\": ");
		longshot::append_json_string(&js, hints::text(a, game_world, hint, false));
		js.append_char('}');
	}
	js.append("\n },\n \"locations\": {");
	// every location that holds something, by name
	List{SpoilerRow} all;
	all.init(a);
	foreach (index, item : contents)
	{
		if (item == fill::NO_ITEM) continue;
		all.push({ locs[index].name, plan.spoiler_item_text(a, (usz)index, item) });
	}
	mergesort(all.array_view(), &compare_rows, buffer_allocator: a);
	foreach (index, row : all)
	{
		js.append(index > 0 ? ",\n  " : "\n  ");
		longshot::append_json_string(&js, row.location);
		js.append(": ");
		longshot::append_json_string(&js, row.item);
	}
	js.append("\n }\n}");
	if (catch fs::write_all(fs::join(a, mod_root, "spoiler.json"), js.str_view())) return patches::WRITE_FAILED~;
}
