// Tests for goggles::generator::generator (src/generator/generator.c3).
//
// The Zig module's test is ported (`a_seed_with_other_placements_is_refused_with_a_message_that_its_saves_are_safe`),
// with tests of the seed-folder helpers (settings.txt, the rebuild check, the random seed name). The whole-seed test
// makes seeds on the game package with release 0.9.1's logic version and compares their placements and hints (the
// `--dump-placement` file) with what the 0.9.1 release wrote for the same seeds: a player's 0.9.1 seed rebuilt by this
// build keeps every item where it was. A rebuild into the same folder and a refused output folder inside the romfs are
// checked too. Those return early when the game files are missing, so the suite runs on any computer.
module goggles::tests::generator::generator_test;
import goggles::generator::generator;
import goggles::core::fs, goggles::core::hash, goggles::core::progress, goggles::core::seedinfo;
import goggles::generator::fill;
import goggles::platform::env, goggles::platform::longshot, goggles::platform::hardcoresaves;
import goggles::settings::settings, goggles::settings::cosmetics;
import goggles::version;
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

<* A seed made with the 0.9.1 release and what its `--dump-placement` file came out as. *>
struct Release091Seed @local
{
	String seed;
	String settings_string;
	usz placement_length;
	String placement_sha256;
}

<*
 Seeds made with the 0.9.1 release (tag 0.9.1, `goggles_cli generate --seed <seed> --settings <its settings.txt
 string> --dump-placement`): default settings, balanced hints with no mask needed for gossip stones and an excluded
 location, the Hardcore options, and each preset as 0.9.1 had it. To pin more, build the CLI at the tag in a scratch
 worktree and add its seed's settings string, file length and SHA-256 here.
*>
const Release091Seed[8] RELEASE_0_9_1_SEEDS = {
	{ "R091DEFAULT", "eJyrrgUAAXUA-Q",
		16129, "6d14c70e033fe6b860dff0ef6e9b472d29c2b56059bd90f674caac976af04ed9" },
	{ "R091HINTS", "eJwdjUsKwzAMRK9itM4JukygdNGeoAQjf7BFHKtEMi2U3r1qV8PwmDdvyK_YRsrJN46oxF3gdIfrxS2VWnJnkkq9wAQ3PLasbuY9xDosn83Av7sZC6wTFBahhxflnk0Dnf2OstnYHOoTiR4Uxu_FaMCGPeYEny95fC-M",
		21887, "52461901e167719ebf5c8ad22d45855577a0a9b5bd5c9ac376b423dc92bc8004" },
	{ "R091HARDCORE", "eJxlykEKQkEMA9C7_LUn8DKldqIdrNNPW92Id3dAPi5mkUDIe2_K0cQD1GAoUPIL5GNOLt3OFU-c_sg8QeKjuA8E7TPaa2E-QAqOoqzZy5_CIQdp4XuuRDus0cVc7knKdqXGD77hJz9fWNFIHg",
		16129, "b71ee41a6eb22fa000fb4b3d38df87e57df96e2676d72c61b6a36f863b67dc6f" },
	{ "R091BEGINNER", "eJxdkFFuhDAMRO-S71VV9ZPLWCExwQLsNDZaLavevQaJ7dK_-NmejOcZeipQBUEYQ2dtxVvoV-YHjCIZtCJm6EXUQhe-Pj7DLaQR1UBpQ1ii7dW5WESVKqi5mMPA4hM6-U5RiK5ptLx-GYkNMqk16lcjYV_wQrj4_BKrQpKlRtVDSi02gzvZ6F2pyJCX3dL-fBGR9g8N0vCw_g43afEP6bgOw4wwyUSNQO_ScuiGOKub1MnvSSPNGTacczzNHxyrcIQWE15wiSwMfpZLXBp7FvC9HobeMNfkOcRZynXcY2wP0IR8JvzzC-qenew",
		21545, "6c6696d347d92956153d0620bbeaddfbab888a82845f792307bc1d38157ff7a4" },
	{ "R091STANDARD", "eJxVj9FuwzAIRf_Fz1U17bE_g7AhiRUXLGOryqb--2inZMsLQudyufAdYp6hKoMKh1tvgy8hDpENFlUCq8wEUdV6uIXP60e4hNkAXe_5fjiWLB0oW285jp5VfDhiQUlM7tDKAqTaHL_6HU3a-L04FTXPIV6Ha7ZoNZTct1fmG4xpKgyE9-rVL7aq3fb0XW78wEaOw2_3z2mpjfhnWHOFtORC8MWF8MS5qiA0THzCM4oK-INYznukJj8Ji85nbl3b5sEsfAhdV5bjNRoys4qF5w9GKo8a",
		27644, "f8690de06b054822a3158772acb24f2e258280ba22b6b6f53bb345b82b86c7c7" },
	{ "R091EXPERT", "eJx9UdFqwzAM_Bc_lzHGnvozQo5VRzSRjO0Qwti_79qtoaXbXoy5891J548QOVP0OTYyp1h5kEl6OJ54anIIUTMVF3KTcOx1uUCL2Uaje6JWRBLU3qAIby-v4RCSJ7cMq5vv7pUbMZRd591rVOuUtPWqcenqBpvIE9sgCV6V1aKvGEtThijMknia8K6BbVyVqSGNfMDdeI9qQ10ilaqDIB8-lnymFVrsBnr08j_b2LRvIN-vwHI6TUKJ54ITlbTivd2WuNE_Qzzhv72tsnJNl3RUso5S5S6nLuj1SXLd6RnF-n_YrKI1keS8a85aKLO5EQpHUw-ElQG78eT5EW_d64Z0sbuZOteuKJ6v3_LdIKK7n8X27lBo-PwC1lTgOA",
		76690, "095fbebefbe25d8b35bb76c8d23b37687fbc329256ae2fd31b33b7939c3f9304" },
	{ "R091HELL", "eJx9UkFOxDAM_EvOCCHEaT9juYk3jTa1IztlVSH-jluxhaXAJQePZzxj5y0MmGGQaTBggUExUqUeTmesRg9hKBmaEAhTOHWd19LMvMAoksAaUXK2mDPC8-NTeAhJknB2qZvurpUN0Jm9TLvWiJqi6KYPI6F2sO7vAbeIGm8tSaXZsWUsVN1NlXgxGLGeIeGE-WtYYecW61qGuRdh9zybxzVz3xM2gyhTQzNy9eBeryMpOaZYeJCrr6ekVS_QK-nSXTA7aqgFwTw1iNssjHtkizoP0LTETVJpwgtBLsh9JY7S_gUNufTFsZetMJ_PldZQzV8_jDXp-x5u8KeFQ_23XqWrb-9H2B2c_boHypboWPXwf8hcqWgCynnnXEqDjCwMfgnf0x3ALXo2rJLv69ZFF59O_M3T-lX8BrAd2a_ESSYf3eVCvO8Oaw3vHxtXE1c",
		74578, "ec1e554ce22e904ecfa7630a1cec37162d0f597902edcc641ce8e748badace16" },
	{ "R091RACE", "eJxVUEFuxDAI_IvPUVVVPeUziNjEtuKAZRxFu6v-vSSrVM0NZmCG4eWmHKEKgTC5sbeNBje1HCLBSgFLycLqxm9DN-YHJJEAWokCTCLa3ei-Pj7d4Hwi7aD5aYvYj-6Si6KaK2g3CwMdi03oYjtRAU2z5_XPO2XuELL2lqetm7ktWCMcbX7FquBlrah6SmnH1mHPPRkrlRiCSDPiqC9olkbnob6I2t2Bls24hpkn2eGd1uh_eQenaZvnQtBoxxYOr3d1UIul8SmXAE8qAa_TT5yqMEJDTzc4IguDhcKiN4Krt7hYJN5x-1Z7gHri65E_v0_YnOE",
		22251, "1bebcc32634b796a89d491c943eb714da49bb1a07f59ffda94e1fdea3ffea694" }
};

<* Release 0.9.1's logic version: what its seeds were placed with, and what a rebuild of one of them uses. *>
const String RELEASE_0_9_1_LOGIC_VERSION @local = "0.9.0";

fn void keep_progress_line(void* context, String line) @local
{
	DString* out = context;
	out.append(line);
	out.append('\n');
}

<* `goggles_cli generate`'s request for a seed placed as 0.9.1 placed it: the settings string (or the defaults), the game's cosmetics. *>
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
		// 0.9.1's placements: its seeds are what these are compared with
		.logic_version = RELEASE_0_9_1_LOGIC_VERSION,
	};
}

<* The `--dump-placement` file as goggles_cli writes it (`{"placement":[...],"hints":[...]}`, compact). In scratch memory. *>
fn String placement_json(Result* made) @local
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
	return json.str_view();
}

<* Makes `request`'s seed into its out_dir as goggles_cli does and returns its `--dump-placement` text (scratch). *>
fn String make_seed_placements(ProgramEnvironment* environment, Request request, DString* log) @local
{
	Progress reporter = { .context = log, .write_fn = &keep_progress_line };
	Result made = generator::generate(mem, mem, environment, request, null, &reporter)!!;
	defer made.free(mem);
	assert(made.seed == request.seed && made.mod_root == fs::join(tmem, request.out_dir, request.mod_name));
	return placement_json(&made);
}

fn String sha256_text(String text) @local => ((String)&&hash::hex_lower(hash::sha256_digest(text))).tcopy();

fn void release_0_9_1_seeds_keep_their_placements() @test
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
		foreach (index, release_seed : RELEASE_0_9_1_SEEDS)
		{
			log.clear();
			Request request = baseline_request(GAME_NUP, out_dir, release_seed.seed, release_seed.seed, release_seed.settings_string);
			String placements = make_seed_placements(&environment, request, &log);
			assert(placements.len == release_seed.placement_length && sha256_text(placements) == release_seed.placement_sha256,
				"%s: placement file length %d, SHA-256 %s", release_seed.seed, placements.len, sha256_text(placements));
			// the first seed fills the scratch file cache
			if (index == 0) assert(log.str_view().contains("File cache: 0 of "), "%s", log);
		}

		// Hardcore: the game code patch and the Death Erases the Save marker
		Release091Seed hardcore = RELEASE_0_9_1_SEEDS[2];
		String hardcore_mod_name = string::tformat("seed_%s", hardcore.seed);
		String hardcore_folder = fs::join(tmem, out_dir, hardcore_mod_name);
		assert(fs::is_file(fs::join(tmem, hardcore_folder, hardcoresaves::SEED_MARKER)));

		// rebuilt into its own folder: the earlier build's files go first, the folder's other files stay, the items too
		String kept_file = fs::join(tmem, hardcore_folder, "checklist.toml");
		fs::write_all(kept_file, "kept")!!;
		fs::write_all(fs::join(tmem, hardcore_folder, "romfs", "stale.txt"), "left over")!!;
		Request hardcore_request = baseline_request(GAME_NUP, out_dir, hardcore.seed, hardcore.seed, hardcore.settings_string);
		hardcore_request.rebuild = true;
		log.clear();
		String rebuilt = make_seed_placements(&environment, hardcore_request, &log);
		assert(log.str_view().contains(string::tformat("%s already exists: its earlier mod files are replaced (its stored saves are kept)", hardcore_mod_name)), "%s", log);
		assert(log.str_view().contains("Game code patch: "), "%s", log);
		assert(!fs::exists(fs::join(tmem, hardcore_folder, "romfs", "stale.txt")));
		assert(fs::read_all(tmem, kept_file)!! == "kept");
		assert(sha256_text(rebuilt) == hardcore.placement_sha256);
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
