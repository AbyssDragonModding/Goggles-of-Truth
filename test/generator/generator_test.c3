// Tests for goggles::generator::generator (src/generator/generator.c3).
//
// The Zig module's test is ported (`a_seed_with_other_placements_is_refused_with_a_message_that_its_saves_are_safe`),
// with tests of the seed-folder helpers (settings.txt, the rebuild check, the random seed name). The whole-seed tests
// make baseline seeds on the game package (docs/BASELINE.md) into a scratch folder, with the `--dump-placement` file the
// command-line tool writes, and compare the SHA-256 over every file ("<path>  <sha256>\n" sorted, as
// scripts/baseline_corpus.py's output_digest) with the Zig reference's: byte for byte the corpus. A rebuild into the same
// folder and a refused output folder inside the romfs are checked too. Those return early when the game files are
// missing, so the suite runs on any computer. All 75 baseline seeds were checked with a harness (docs/api/generator.md).
module goggles::tests::generator::generator_test;
import goggles::generator::generator;
import goggles::core::fs, goggles::core::hash, goggles::core::progress, goggles::core::seedinfo;
import goggles::generator::fill;
import goggles::platform::env, goggles::platform::longshot, goggles::platform::hardcoresaves;
import goggles::settings::settings, goggles::settings::cosmetics;
import goggles::version, goggles::tests::zig_release_text;
import std::io, std::time, std::sort, std::collections::list, std::io::path;

const String GAME_NUP = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ------------------------------------------------------------------------------------- the Zig module's test

fn void a_seed_with_other_placements_is_refused_with_a_message_that_its_saves_are_safe() @test
{
	SeedInfo older_seed = { .release = "0.7.5", .logic_version = "0.7.3", .seed = "OLDSEED", .settings_string = "eNqX", .test_placements = "" };
	String older_message = generator::placement_mismatch_message(mem, "GogglesOfTruth_OLDSEED", older_seed);
	defer older_message.free(mem);
	assert(older_message.contains("this version places items differently"));
	assert(older_message.contains("saves are safe"));
	assert(older_message.contains("placement version 0.7.3"));

	SeedInfo newer_seed = { .release = "99.0.0", .logic_version = "99.0.0", .seed = "NEWSEED", .settings_string = "eNqX", .test_placements = "" };
	String newer_message = generator::placement_mismatch_message(mem, "GogglesOfTruth_NEWSEED", newer_seed);
	defer newer_message.free(mem);
	assert(newer_message.contains("made by a newer version"));
}

// ------------------------------------------------------------------------------------------- seed folders

fn void settings_txt_names_the_release_the_logic_version_and_the_test_placements() @test
{
	@pool()
	{
		String plain = generator::settings_text(tmem, "1001", "eJyrrgUAAXUA-Q", "");
		assert(plain == string::tformat("Goggles of Truth Randomizer %s\nPlacement version: %s\nSeed: 1001\nSettings string: eJyrrgUAAXUA-Q\n",
			version::RELEASE_VERSION, version::LOGIC_VERSION), "%s", plain);
		String with_placements = generator::settings_text(tmem, "S", "X", "KF Chest 1 = Hookshot");
		assert(with_placements.ends_with("Settings string: X\nTest placements: KF Chest 1 = Hookshot\n"), "%s", with_placements);
		// what settings.txt says reads back (seedinfo is how a rebuild and per-seed saves read it)
		SeedInfo info = seedinfo::parse_settings_text(with_placements)!!;
		assert(info.release == version::RELEASE_VERSION && info.logic_version == version::LOGIC_VERSION);
		assert(info.seed == "S" && info.settings_string == "X" && info.test_placements == "KF Chest 1 = Hookshot");
	};
}

fn void the_rebuild_check_reads_the_seed_folders_settings_txt() @test
{
	@pool()
	{
		String folder = make_scratch_folder("rebuild");
		defer (void)fs::delete_tree(folder);
		assert(generator::check_rebuild(tmem, fs::join(tmem, folder, "none"))!!.state == NOT_A_SEED);
		fs::write_all(fs::join(tmem, folder, "settings.txt"), "not a seed")!!;
		assert(generator::check_rebuild(tmem, folder)!!.state == NOT_A_SEED);
		fs::write_all(fs::join(tmem, folder, "settings.txt"), generator::settings_text(tmem, "ABC", "eJyrrgUAAXUA-Q", ""))!!;
		RebuildCheck ready = generator::check_rebuild(tmem, folder)!!;
		assert(ready.state == READY && ready.info.seed == "ABC" && ready.info.settings_string == "eJyrrgUAAXUA-Q");
		fs::write_all(fs::join(tmem, folder, "settings.txt"),
			"Goggles of Truth Randomizer 0.7.5\nPlacement version: 0.7.3\nSeed: OLD\nSettings string: eNqX\n")!!;
		RebuildCheck older = generator::check_rebuild(tmem, folder)!!;
		assert(older.state == OTHER_PLACEMENTS && older.info.logic_version == "0.7.3" && older.info.release == "0.7.5");
	};
}

fn void a_random_seed_name_has_ten_characters_of_the_seed_alphabet() @test
{
	char[10] first_buffer;
	char[10] second_buffer;
	String first = generator::random_seed(&first_buffer);
	String second = generator::random_seed(&second_buffer);
	assert(first.len == 10 && second.len == 10);
	foreach (character : first) assert("ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains_char(character), "%s", first);
	assert(first != second, "two random seeds: %s", first);
}

fn void a_zeroed_request_uses_the_games_own_cosmetics() @test
{
	Request request;
	Cosmetics shown = request.chosen_cosmetics();
	assert(shown.equals(&cosmetics::GAME_DEFAULTS));
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	chosen.choose_color(NAVI_GLOW, cosmetics::parse_hex_code("#00FF00")!!);
	request.cosmetics = chosen;
	request.has_cosmetics = true;
	shown = request.chosen_cosmetics();
	assert(shown.equals(&chosen));
}

// ------------------------------------------------------------------------------------------- whole seeds

<* Baseline seed 1070: balanced hints, no mask for gossip stones, an excluded location. *>
const String SETTINGS_1070 = "eNodjUEKwjAQRa8SZt0TuKwgXegJRMIkGZKhaUY6CQri3Tu6-nwe__0P0DvWkSj5KhE7S1M43eG6uHPhmtyFtXDLMMEN95W6m2ULsQzLVzXw727GDI8Jsqjy02uXRqaBJn5DXW1sju4Ta985jN-L0YAVW6QE3wN5fC-M";
<* Baseline seed 1073: the Hardcore options (code patch, Death Erases the Save marker). *>
const String SETTINGS_1073 = "eNplykEKQjEMBNC7_LUn8DIhJqMp9jefJLoR725BxEUXMzDMe23GoeIBUnQUKPkJ8jEnl23nigdOf9Q9QeKjuA0EHTPWamE-QAaOoqzZy5_CIT-i4UeuxBq60qW73JOM-5WUd77hK98fWNFIHg";
<* The Zig reference's output digests (seed-baseline/zig/manifest.json), re-pinned for the 0.9.0 Song from Windmill fix
   (qol::windmill_teaches_until_its_song_is_given), which every seed gets: one flow more, its size table entry and a
   log line. Zig's were ac80f32f... (1001), 902d5f63... (1070) and 6b6b8210... (1073). Re-pinned again for the 0.9.0
   Water Temple gate fix (longshot_vines::open_water_temple_gate_switch), every seed too: the two Hyrule Field stage
   files and a log line (with the windmill fix: ed485ffe..., 5a308839..., 574b5d7b...). Re-pinned again for 0.9.0's
   Deku Sticks and Nuts bringing their base bag (basebags AMMO_BAGS), every seed too: the hooked ActionGuide and the
   save data's new unsaved String64 (with the gate fix: 77d2d1b7..., 02599508..., 2e55214c...). Re-pinned again for
   0.9.0's tripled ammo drops (ammo_drops), every seed: seven pickup packs and the resource size table (with the stick
   and nut bags: c116b4cf..., 5f841195..., 351a99db...). Re-pinned again for their Pouch_Bomb, Pouch_Bombchu and
   Pouch_DekuNut copies, every seed: three more packs (before: 12399d7f..., 7fd0bbc7..., fa6b751b...). Re-pinned again for their
   item table rows (RSDB PouchActorInfo), every seed (before: bf238315..., f84b146d..., 79a472bc...). Re-pinned again
   for 0.9.2's basic pickups without the item-get scene (basic_pickups::add_quick_get), every seed: the item-get flow
   and a log line (before: 1af0399a..., d30ee3bd..., eb256c25...). Re-pinned again for 0.9.2's basic items from chests
   and gifts without the item-get scene (basic_item_scenes), every seed: the two chest flows, the gift flow, the
   item-get flow's new entry and their log lines (before: a88642e6..., 34efd178..., b6f214b6...). Re-pinned again for
   the base stick and nut bags taking the quick get (the item-get flow) and the Red, Purple and Gold Rupees picked up
   with the plain chime (pickups quiet_pickup_jingles: three packs, a log line, before every pickup copy) and pot
   drops falling faster (pickups add_faster_fall), every seed (before: 7beb8df5..., 3c1cffa9..., b0b58980...).
   Re-pinned again for the token picked up with the plain chime too and pot drops falling twice as fast, not 4.5
   times (before: 54d4a7b7..., 97639181..., 2f791095...). Re-pinned again for the item-get flow's quick get asking
   the randomizer's copies of basic items, emptying the kept name first and not awaiting the heart refill (before:
   c1cfd79a..., b350d38a..., ecacb48b...). Re-pinned again for the Blue Rupee and the chests' rupees picked up with
   the plain chime too (five more packs) and the quick get asking the Business Scrub's seeds and the TBox_ names'
   copies (before: 08ed2269..., 90d6a395..., 5b8dff84...). Re-pinned again for the quick get in the get without
   Link's pose too, Dm_SY_Get_WithoutPlayer (before: 83c90764..., 954b7740..., b894d51d...). Re-pinned again for the
   items that aren't basic playing their item get every time (pickups PlayGetEventManyTimes, every seed's pickup
   copies) and the Potsanity pots that come back until their item is taken (pickups_pot_saves) (before: 65678c7c...,
   87e28947..., 2b764b53...). Re-pinned again for the quick get asking the game's get type first (the game's small
   get) and the pot drops spinning and saving on any pickup (before: c66357ee..., b53bfda9..., 627c9b34...). Re-pinned again for the Spanish and French texts
   (translations: the .nup's Spanish and French message archives) (before: c765676b..., 45a5db8d..., d8b9d1b6...). *>
const String ZIG_DIGEST_1001 = "64a2dd0f129b56c2a05183c91e56488d9d0d3eb129c176632bf4b48a9e4d63db";
const String ZIG_DIGEST_1070 = "d676a1f978a4169477bc6d35516ef72e76eb8167e097cf4cfd142b730c7ba87c";
const String ZIG_DIGEST_1073 = "214cb50fa3c6743563ddbd5f36ee1ecb7c458cd1aa77c5076d9187c717248805";

fn void keep_progress_line(void* context, String line) @local
{
	DString* out = context;
	out.append(line);
	out.append('\n');
}

<* The Zig reference's placement_version, which the baseline seeds were made with. *>
const String ZIG_LOGIC_VERSION @local = "0.8.8";

<* `goggles_cli generate`'s request for a baseline seed: the settings string (or the defaults), the game's cosmetics. *>
fn Request baseline_request(String game, String out_dir, String seed, String id, String settings_string) @local
{
	Settings st = settings::defaults();
	if (settings_string.len > 0) st = settings::from_string(tmem, settings_string)!!;
	return {
		.game_path = game,
		.out_dir = out_dir,
		.settings = st,
		.seed = seed,
		.mod_name = string::tformat("seed_%s", id),
		// the Zig reference's placements (0.9.0 changed them): its seeds are what these are compared with
		.logic_version = ZIG_LOGIC_VERSION,
	};
}

<* The `--dump-placement` file as goggles_cli writes it (Zig's std.json.fmt of `.{ .placement, .hints }`). *>
fn void write_placement_json(String path, Result* made) @local
{
	DString json;
	json.init(tmem);
	json.append("{\"placement\":[");
	foreach (index, placed : made.placement)
	{
		if (index > 0) json.append(',');
		json.append("{\"location\":");
		longshot::append_json_string(&json, placed.location);
		json.append(",\"item\":");
		longshot::append_json_string(&json, placed.item);
		json.append('}');
	}
	json.append("],\"hints\":[");
	foreach (index, record : made.hints)
	{
		if (index > 0) json.append(',');
		json.append("{\"label\":");
		longshot::append_json_string(&json, record.label);
		json.append(",\"kind\":");
		longshot::append_json_string(&json, record.kind);
		foreach (field : (String[3]){ "area", "location", "item" })
		{
			String value = field == "area" ? record.area : field == "location" ? record.location : record.item;
			json.appendf(",\"%s\":", field);
			if (value.ptr == null)
			{
				json.append("null");
			}
			else
			{
				longshot::append_json_string(&json, value);
			}
		}
		json.appendf(",\"line\":%d}", record.line);
	}
	json.append("]}");
	fs::write_all(path, json.str_view())!!;
}

fn void collect_files(String root, String rel, List{String}* out) @local
{
	String folder = rel.len == 0 ? root : fs::join(tmem, root, rel);
	foreach (name : fs::list_dir(tmem, folder)!!)
	{
		String child = rel.len == 0 ? name : string::tformat("%s/%s", rel, name);
		if (fs::is_dir(fs::join(tmem, root, child)))
		{
			collect_files(root, child, out);
		}
		else
		{
			out.push(child);
		}
	}
}

fn bool is_text_file(String rel) @local => rel.ends_with(".txt") || rel.ends_with(".json") || rel.ends_with(".toml");

<* `text` with the Zig reference's release in place of this one, without the lines of settings added since. *>
fn String as_zig_wrote_it(String text) @local
{
	String without_new = zig_release_text::without_new_location_lines(zig_release_text::without_new_setting_lines(text));
	return without_new.treplace(version::RELEASE_VERSION, zig_release_text::ZIG_RELEASE);
}

<* One SHA-256 over the sorted "<path>  <sha256>\n" lines of every file in `folder` (baseline_corpus.py's output_digest). *>
fn String folder_digest(String folder) @local
{
	List{String} files;
	files.init(tmem);
	collect_files(folder, "", &files);
	sort::quicksort(files.array_view(), &fill::compare_bytes);
	DString lines;
	lines.init(tmem);
	foreach (rel : files)
	{
		char[] data = fs::read_all(tmem, fs::join(tmem, folder, rel))!!;
		// the texts (spoiler, settings.txt, ...) as the Zig reference wrote them: its release, without the settings
		// and locations added since (zig_release_text)
		if (is_text_file(rel)) data = as_zig_wrote_it((String)data);
		lines.appendf("%s  %s\n", rel, (String)&&hash::hex_lower(hash::sha256_digest(data)));
	}
	return ((String)&&hash::hex_lower(hash::sha256_digest(lines.str_view()))).tcopy();
}

<*
 Makes a baseline seed into `out_dir` as goggles_cli does (with its placement.json) and returns the seed folder's
 digest. `log` gets the progress lines.
*>
fn String make_baseline_seed(ProgramEnvironment* environment, Request request, DString* log) @local
{
	Progress reporter = { .context = log, .write_fn = &keep_progress_line };
	Result made = generator::generate(mem, mem, environment, request, null, &reporter)!!;
	defer made.free(mem);
	assert(made.seed == request.seed && made.mod_root == fs::join(tmem, request.out_dir, request.mod_name));
	write_placement_json(fs::join(tmem, made.mod_root, "placement.json"), &made);
	return folder_digest(made.mod_root);
}

fn void baseline_seeds_come_out_as_the_zig_references() @test
{
	if (!fs::is_file(GAME_NUP)) return;
	@pool()
	{
		String out_dir = make_scratch_folder("seeds");
		defer (void)fs::delete_tree(out_dir);
		// the file cache in a scratch program folder: never the user's
		String app_dir = fs::join(tmem, out_dir, "app");
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
		DString log;
		log.init(tmem);

		// default settings, with the file cache
		String digest_1001 = make_baseline_seed(&environment, baseline_request(GAME_NUP, out_dir, "1001", "1001", ""), &log);
		assert(digest_1001 == ZIG_DIGEST_1001, "seed 1001: %s", digest_1001);
		assert(log.str_view().contains("File cache: 0 of "), "%s", log);

		// hints (the spoiler's Hints section, the placement file's hint records), without the file cache
		Request hints_request = baseline_request(GAME_NUP, out_dir, "1070", "1070", SETTINGS_1070);
		hints_request.no_file_cache = true;
		String digest_1070 = make_baseline_seed(&environment, hints_request, &log);
		assert(digest_1070 == ZIG_DIGEST_1070, "seed 1070: %s", digest_1070);

		// Hardcore: the game code patch and the Death Erases the Save marker
		Request hardcore_request = baseline_request(GAME_NUP, out_dir, "1073", "1073", SETTINGS_1073);
		log.clear();
		String digest_1073 = make_baseline_seed(&environment, hardcore_request, &log);
		assert(digest_1073 == ZIG_DIGEST_1073, "seed 1073: %s", digest_1073);
		assert(fs::is_file(fs::join(tmem, out_dir, "seed_1073", hardcoresaves::SEED_MARKER)));
		assert(log.str_view().contains("Game code patch: "), "%s", log);

		// rebuilt into its own folder: the earlier build's files go first, the folder's other files stay
		String kept_file = fs::join(tmem, out_dir, "seed_1073", "checklist.toml");
		fs::write_all(kept_file, "kept")!!;
		fs::write_all(fs::join(tmem, out_dir, "seed_1073", "romfs", "stale.txt"), "left over")!!;
		hardcore_request.rebuild = true;
		log.clear();
		Progress reporter = { .context = &log, .write_fn = &keep_progress_line };
		Result rebuilt = generator::generate(mem, mem, &environment, hardcore_request, null, &reporter)!!;
		defer rebuilt.free(mem);
		assert(log.str_view().contains("seed_1073 already exists: its earlier mod files are replaced (its stored saves are kept)"), "%s", log);
		assert(!fs::exists(fs::join(tmem, out_dir, "seed_1073", "romfs", "stale.txt")));
		fs::delete_file(kept_file)!!;
		write_placement_json(fs::join(tmem, rebuilt.mod_root, "placement.json"), &rebuilt);
		assert(folder_digest(rebuilt.mod_root) == ZIG_DIGEST_1073);
	};
}

fn void a_folder_inside_the_romfs_is_refused_before_anything_is_written() @test
{
	if (!fs::is_dir(GAME_ROMFS)) return;
	@pool()
	{
		String app_dir = make_scratch_folder("inside");
		defer (void)fs::delete_tree(app_dir);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
		// a folder that doesn't exist in the romfs: nothing may be made there
		String inside = fs::join(tmem, GAME_ROMFS, "goggles_generator_test_never_written");
		Progress quiet = progress::silent();
		Request request = baseline_request(GAME_ROMFS, inside, "1001", "1001", "");
		request.no_file_cache = true;
		if (catch failure = generator::generate(mem, mem, &environment, request, null, &quiet))
		{
			assert(failure == generator::GENERATION_FAILED);
			assert(quiet.failure_message() == "The output folder must not be inside the romfs folder.", "%s", quiet.failure_message());
			assert(!fs::exists(inside));
			return;
		}
		unreachable("a seed was made inside the romfs");
	};
}

fn void a_missing_game_stops_before_anything_is_made() @test
{
	@pool()
	{
		String folder = make_scratch_folder("missing");
		defer (void)fs::delete_tree(folder);
		EnvironmentVariables variables;
		variables.init(mem);
		defer variables.free();
		ProgramEnvironment environment = { .variables = &variables, .app_dir = folder };
		Progress quiet = progress::silent();
		Request request = baseline_request(fs::join(tmem, folder, "no game"), fs::join(tmem, folder, "out"), "1", "1", "");
		Result? made = generator::generate(mem, mem, &environment, request, null, &quiet);
		assert(@catch(made) == generator::GENERATION_FAILED);
		assert(quiet.failure_message().len > 0);
		assert(!fs::exists(fs::join(tmem, folder, "out")));
	};
}

// ---------------------------------------------------------------------------------------------------------- helpers

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_generator_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}
