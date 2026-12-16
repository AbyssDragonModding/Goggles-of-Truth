// goggles_cli: the randomizer without a window. Translated from Zig src/cli.zig (release 0.8.9).
//
//   goggles_cli generate --game <.nup or romfs> --out <folder> [--seed S] [--name N] [--settings STRING]
//                        [--from-user-settings] [--exefs <folder>] [--no-cache] [--preset NAME] [--dump-placement <file.json>]
//   goggles_cli generate --game <.nup or romfs> --rebuild <seed folder> [--dump-placement <file.json>]
//                                                     make a seed again with this release's fixes: the same seed,
//                                                     settings string and placements, into the same folder (its
//                                                     stored per-seed saves are kept)
//   --place "LOCATION=ITEM" (generate, repeatable)    test seeds: put an item at a location before the fill (names
//                                                     as the spoiler log shows them); kept in settings.txt
//   goggles_cli test <plan.test.toml> [--game G] [--out O] [--dump-placement F]
//                                                     make a test seed from a test plan (core/testplan): placed
//                                                     items, spawn, age, time, start items, quests, flags, cutscenes.
//                                                     The game and output folder default to user_settings.toml's.
//   goggles_cli test-catalog [--game G] <folder>      write the names a test plan can use (scenes, start spots, boot
//                                                     events, quests, cutscenes, locations, items) into <folder>
//   goggles_cli check <.nup, romfs or exefs>          game version check (prints the exefs/main SHA-256)
//   goggles_cli scan <.nup or romfs>                  scan the game and count the locations of each kind
//   goggles_cli icons <.nup or romfs> <folder> [size] write the Checklist tab's item icons (colour and grayscale
//                                                     PNGs), at most <size> pixels (default: the tab's)
//   goggles_cli maps <.nup or romfs> <folder> [size]  write the overlay's area and dungeon maps (PNGs), at most
//                                                     <size> pixels (default: the overlay's)
//   goggles_cli map-table <.nup or romfs> <out.c3>    write the overlay's map table (src/game/map_check_positions.c3)
//   goggles_cli vanilla-test <.nup or romfs>          is the vanilla placement beatable under the logic?
//   goggles_cli dump-world <game> <out.jsonl>         every location as JSON lines (for comparing builds)
//   goggles_cli dump-plan <game> <settings> <out.txt> the shuffled locations and the item pool
//   goggles_cli selftest <game>                       read and write back every event flow (byte check)
//   goggles_cli crash-test [segfault]                 crash on purpose, to check the crash reports (crash_logs)
//   goggles_cli mods <action> [--game G] [--out O]    the Mod Manager (the same mods as the window's tab, in the mods
//                                                     folder next to the program): list, install <archive>,
//                                                     (--file <name in archive> ... --name <mod name>: only
//                                                     those files, as the window's install chooser),
//                                                     enable <id>, disable <id>, uninstall <id>, rescan, check,
//                                                     adopt-seed <seed folder>, rename <id> <name>,
//                                                     resolve <file> <winner id> <loser id>, deploy. The game and the
//                                                     mods folder default to user_settings.toml's.
//
// Without --settings, generate uses user_settings.toml next to the program with --from-user-settings, else the
// defaults. Compressed files are always cached in the cache folder next to the program, unless --no-cache is
// given (to measure a seed without the cache).
//
// Everything goes to standard error, as Zig's std.debug.print did (the progress lines too), byte for byte the Zig
// tool's text: the exit code is 0, 2 with the usage for wrong arguments, 1 after "error: <Zig error name>". The
// program is the project's `cli` / `cli-release` targets (project.json): their GOGGLES_CLI feature turns on `main`
// (a section at the end of this file), which the window's program and the tests never have. The tests call `run`.
module goggles::cli;
import goggles::version;
import goggles::core::fs, goggles::core::progress, goggles::core::seedinfo, goggles::core::crashlog;
import goggles::core::error_log;
import goggles::core::mod_manager::manager, goggles::core::mod_manager::manifest;
import goggles::core::mod_manager::vanilla_cache, goggles::core::mod_manager::archive;
import goggles::core::mod_manager::diff_engine;
import goggles::formats::evfl, goggles::formats::zstd;
import goggles::game::gamecheck, goggles::game::world, goggles::game::itemicons, goggles::game::mapimages, goggles::game::map_layout;
import goggles::settings::settings, goggles::settings::usersettings, goggles::settings::cosmetics;
import goggles::logic::logic;
import goggles::generator::generator, goggles::generator::testseed, goggles::generator::teststart;
import goggles::generator::fill;
import goggles::platform::env, goggles::platform::longshot, goggles::platform::saves;
import std::io, std::thread, std::collections::list;

<* What the tool prints for wrong arguments (Zig: usage), word for word. *>
const String USAGE =
	"usage:\n"
	"  goggles_cli generate --game <.nup or romfs> --out <folder> [--seed S] [--name N] [--settings STRING]\n"
	"                       [--from-user-settings] [--exefs <folder>] [--no-cache] [--preset NAME]\n"
	"  goggles_cli generate --game <.nup or romfs> --rebuild <seed folder>\n"
	"  (generate also takes --place \"LOCATION=ITEM\", repeatable, for test seeds)\n"
	"  goggles_cli test <plan.test.toml> [--game G] [--out O] [--dump-placement F]\n"
	"  goggles_cli test-catalog [--game G] <folder>\n"
	"  goggles_cli check <.nup, romfs or exefs>\n"
	"  goggles_cli scan <.nup or romfs>\n"
	"  goggles_cli vanilla-test <.nup or romfs>\n"
	"  goggles_cli dump-world <game> <out.jsonl>\n"
	"  goggles_cli dump-plan <game> <settings string> <out.txt>\n"
	"  goggles_cli selftest <game>\n"
	"  goggles_cli crash-test [segfault]\n"
	"  goggles_cli mods list | install <archive> | enable <id> | disable <id> | uninstall <id> | rescan | check\n"
	"                  | resolve <file> <winner id> <loser id> | deploy     [--game G] [--out O]\n"
	"                  install <archive> --file <name in archive> ... [--name <mod name>]   (chosen files only)\n";

<* Wrong or missing arguments: the usage is printed, exit code 2 (Zig: error.BadArguments). *>
excuse BAD_ARGUMENTS;
<* The command said why it failed; "error: Failed" follows, exit code 1 (Zig: error.Failed). *>
excuse FAILED;

<* The size of the pages of a command's arena (Zig gave every command an ArenaAllocator over the gpa). *>
const usz COMMAND_ARENA_PAGE_SIZE @local = 1024 * 1024;

<*
 One run of the tool: where it writes and the program's own settings. Everything it prints goes to `out` (standard
 error in the program), one write per line under `lock`, so the generator's worker threads' lines never interleave.
*>
struct Cli
{
	<* thread-safe (the generator's compressor and the icon workers allocate with it) *>
	Allocator gpa;
	ProgramEnvironment* environment;
	OutStream out;
	Mutex lock;
}

<*
 Runs the tool with `arguments` (the program's own name first) and gives back its exit code (Zig: main).

 @param [&inout] environment : "the program folder (user_settings.toml, cache, mods) and the environment variables"
 @param out : "where every line goes (standard error in the program)"
*>
fn int run(Allocator gpa, ProgramEnvironment* environment, OutStream out, String[] arguments)
{
	Cli cli = { .gpa = gpa, .environment = environment, .out = out };
	// why: a mutex that can't be made leaves nothing to run with; the system is out of resources
	cli.lock.init()!!;
	defer (void)cli.lock.destroy();
	if (arguments.len < 2)
	{
		cli.print("%s", USAGE);
		return 2;
	}
	String command = arguments[1];
	String[] rest = arguments[2..];
	fault failure;
	switch (command)
	{
		case "generate": failure = @catch(cli.generate_command(rest));
		case "test": failure = @catch(cli.test_command(rest));
		case "test-catalog": failure = @catch(cli.test_catalog_command(rest));
		case "check": failure = @catch(cli.check_command(rest));
		case "scan": failure = @catch(cli.scan_command(rest));
		case "icons": failure = @catch(cli.icons_command(rest));
		case "maps": failure = @catch(cli.maps_command(rest));
		case "map-table": failure = @catch(cli.map_table_command(rest));
		case "vanilla-test": failure = @catch(cli.vanilla_test_command(rest));
		case "dump-world": failure = @catch(cli.dump_world_command(rest));
		case "dump-plan": failure = @catch(cli.dump_plan_command(rest));
		case "selftest": failure = @catch(cli.selftest_command(rest));
		case "crash-test": failure = @catch(cli.crash_test_command(rest));
		case "mods": failure = @catch(cli.mods_command(rest));
		default: failure = BAD_ARGUMENTS;
	}
	if (failure)
	{
		if (failure == BAD_ARGUMENTS)
		{
			cli.print("%s", USAGE);
			return 2;
		}
		cli.print("error: %s\n", zig_error_name(tmem, failure));
		return 1;
	}
	return 0;
}

// ------------------------------------------------------------------------------------------------- printing

<* Prints formatted text as one write (Zig: std.debug.print). A write that fails is dropped: there is nowhere else. *>
fn void Cli.print(&self, String format, args...) @format(1) => @pool()
{
	DString text = dstring::temp_with_capacity(format.len + 64);
	text.appendf(format, ...args);
	self.write_text(text.str_view());
}

fn void Cli.write_text(&self, String text)
{
	self.lock.lock();
	defer (void)self.lock.unlock();
	// why: like Zig's std.debug.print, text that can't reach standard error is dropped; there is nowhere else
	(void)self.out.write(text);
	if (&self.out.flush) (void)self.out.flush();
}

<* A Progress that prints its lines here (Zig: Progress.stderrPrinter()). *>
fn Progress Cli.printer(&self)
{
	return { .context = self, .write_fn = &print_progress_line };
}

fn void print_progress_line(void* context, String line) @local => @pool()
{
	Cli* self = context;
	DString text = dstring::temp_with_capacity(line.len + 1);
	text.append(line);
	text.append('\n');
	self.write_text(text.str_view());
}

<*
 The name Zig's @errorName gave the error a fault stands for: its UPPER_SNAKE short name in PascalCase
 ("FILE_NOT_FOUND" -> "FileNotFound"); the faults are named after the Zig errors (docs/api/error_messages.md).
*>
fn String zig_error_name(Allocator allocator, fault failure)
{
	DString name = dstring::new_with_capacity(allocator, 32);
	error_log::append_zig_error_name(&name, failure);
	return name.str_view();
}

<* The failure message the Progress kept, else the fault's Zig name (Zig: `failureMessage() or @errorName`). *>
fn String failure_text(Allocator allocator, Progress* progress, fault failure) @local
{
	if (progress.failure_message().len > 0) return progress.failure_message().copy(allocator);
	return zig_error_name(allocator, failure);
}

// ------------------------------------------------------------------------------------------------- arguments

<* The value after the option at `index` (moves past it); BAD_ARGUMENTS when there is none (Zig: optionValue). *>
fn String? option_value(String[] arguments, usz* index) @local
{
	*index += 1;
	if (*index >= arguments.len) return BAD_ARGUMENTS~;
	return arguments[*index];
}

<*
 Zig's `std.fmt.parseInt(u32, text, 10)`: decimal digits with an optional leading "+" (or "-" before a zero), and "_"
 between digits; anything else, or a number past 2^32 - 1, is refused.
*>
fn uint? parse_zig_u32(String text)
{
	if (text.len == 0) return BAD_ARGUMENTS~;
	bool negative = false;
	String digits = text;
	if (text[0] == '+' || text[0] == '-')
	{
		negative = text[0] == '-';
		digits = text[1..];
	}
	if (digits.len == 0 || digits[0] == '_' || digits[^1] == '_') return BAD_ARGUMENTS~;
	ulong value = 0;
	foreach (character : digits)
	{
		if (character == '_') continue;
		if (!character.is_digit()) return BAD_ARGUMENTS~;
		value = value * 10 + (ulong)(character - '0');
		if (value > 0xFFFF_FFFF) return BAD_ARGUMENTS~;
	}
	// a negative number fits a u32 only when it is zero
	if (negative && value != 0) return BAD_ARGUMENTS~;
	return (uint)value;
}

<* `text` without the path separators at its end (Zig: std.mem.trimEnd(u8, folder, "/\\")). *>
fn String trim_trailing_separators(String text) @local => text.trim_right("/\\");

// ------------------------------------------------------------------------------------------------- generate

<* `goggles_cli generate ...`: one seed (Zig: cmdGenerate). *>
fn void? Cli.generate_command(&self, String[] arguments)
{
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	String game = "";
	String out = "";
	String seed = {};
	String name = {};
	String settings_string = {};
	String exefs = "";
	bool from_user = false;
	bool no_cache = false;
	String dump_placement = {};
	String preset_name = {};
	String rebuild_folder = {};
	List{TestPlacement} test_placements;
	test_placements.init(a);
	// colors and looks (never part of the settings string): the user's with --from-user-settings, the seed's own
	// with --rebuild, else the game's (has_cosmetics false)
	Cosmetics chosen_cosmetics;
	bool has_cosmetics = false;
	for (usz i = 0; i < arguments.len; i++)
	{
		String argument = arguments[i];
		switch (argument)
		{
			case "--game": game = option_value(arguments, &i)!;
			case "--out": out = option_value(arguments, &i)!;
			case "--seed": seed = option_value(arguments, &i)!;
			case "--name": name = option_value(arguments, &i)!;
			case "--settings": settings_string = option_value(arguments, &i)!;
			case "--exefs": exefs = option_value(arguments, &i)!;
			case "--from-user-settings": from_user = true;
			case "--no-cache": no_cache = true;
			case "--dump-placement": dump_placement = option_value(arguments, &i)!;
			case "--preset": preset_name = option_value(arguments, &i)!;
			case "--rebuild": rebuild_folder = option_value(arguments, &i)!;
			case "--place":
				String text = option_value(arguments, &i)!;
				TestPlacement? placement = seedinfo::parse_test_placement(text);
				if (catch placement)
				{
					self.print("error: --place wants \"LOCATION=ITEM\", got \"%s\"\n", text);
					return FAILED~;
				}
				test_placements.push(placement);
			default:
				return BAD_ARGUMENTS~;
		}
	}

	// --rebuild: the seed number, settings string, output folder and folder name all come from the seed folder
	if (rebuild_folder.ptr != null)
	{
		if (out.len > 0 || seed.ptr != null || name.ptr != null || settings_string.ptr != null || preset_name.ptr != null
			|| from_user || test_placements.len() > 0)
		{
			self.print("error: --rebuild takes the seed, settings, test placements, folder and name from the seed folder; leave out --out, --seed, --name, --settings, --preset, --place and --from-user-settings\n");
			return FAILED~;
		}
		String trimmed = trim_trailing_separators(rebuild_folder);
		RebuildCheck check = generator::check_rebuild(a, trimmed)!;
		switch (check.state)
		{
			case NOT_A_SEED:
				self.print("error: %s has no readable settings.txt, so it isn't a seed folder\n", trimmed);
				return FAILED~;
			case OTHER_PLACEMENTS:
				self.print("error: %s\n", generator::placement_mismatch_message(a, fs::basename(trimmed), check.info));
				return FAILED~;
			case READY:
				seedinfo::SeedInfo info = check.info;
				seed = info.seed;
				settings_string = info.settings_string;
				out = fs::dirname(trimmed);
				name = fs::basename(trimmed);
				TestPlacement[]? recorded = seedinfo::parse_test_placements(a, info.test_placements);
				if (catch recorded)
				{
					self.print("error: the seed folder's test placements can't be read: %s\n", info.test_placements);
					return FAILED~;
				}
				foreach (placement : recorded) test_placements.push(placement);
				List{String} cosmetic_warnings;
				cosmetic_warnings.init(a);
				chosen_cosmetics = cosmetics::read_seed_folder_file(a, trimmed, &cosmetic_warnings);
				has_cosmetics = true;
				foreach (warning : cosmetic_warnings) self.print("warning: %s\n", warning);
				self.print("Rebuilding seed %s (made by %s) with %s\n", info.seed, info.release, version::RELEASE_VERSION);
		}
	}
	if (game.len == 0 || out.len == 0) return BAD_ARGUMENTS~;

	Settings chosen_settings = settings::defaults();
	if (settings_string.ptr != null)
	{
		Settings? from_text = settings::from_string(a, settings_string);
		if (catch from_text)
		{
			self.print("error: invalid settings string\n");
			return FAILED~;
		}
		chosen_settings = from_text;
		// the settings string leaves out where and how things are written: keep the file's choices
		if (from_user)
		{
			usersettings::Loaded loaded = usersettings::load(a, self.environment);
			settings::keep_settings_outside_string(&chosen_settings, &loaded.settings);
			chosen_cosmetics = loaded.app.cosmetics;
			has_cosmetics = true;
		}
	}
	else if (from_user)
	{
		usersettings::Loaded loaded = usersettings::load(a, self.environment);
		foreach (message : loaded.messages) self.print("%s\n", message);
		chosen_settings = loaded.settings;
		chosen_cosmetics = loaded.app.cosmetics;
		has_cosmetics = true;
	}

	// --preset: a built-in preset's gameplay settings on top of the settings chosen so far
	if (preset_name.ptr != null)
	{
		Preset*? preset = settings::find_preset(preset_name);
		if (catch preset)
		{
			self.print("error: no built-in preset named %s (Beginner, Standard, Expert, Hell, Race)\n", preset_name);
			return FAILED~;
		}
		chosen_settings = settings::apply_preset(chosen_settings, preset);
	}

	Request request = {
		.game_path = game,
		.out_dir = out,
		.settings = chosen_settings,
		.seed = seed,
		.mod_name = name,
		.exefs = exefs,
		.no_file_cache = no_cache,
		.test_placements = test_placements.array_view(),
		.rebuild = rebuild_folder.ptr != null,
		.cosmetics = chosen_cosmetics,
		.has_cosmetics = has_cosmetics,
	};
	Progress printer = self.printer();
	Result? made = generator::generate(self.gpa, a, self.environment, request, null, &printer);
	if (catch failure = made)
	{
		self.print("Generation failed: %s\n", failure_text(a, &printer, failure));
		return FAILED~;
	}
	self.print("Seed %s written to %s\nSettings string: %s\n", made.seed, made.mod_root, made.settings_string);
	if (dump_placement.ptr != null) fs::write_all(dump_placement, placement_json(a, &made))!;
}

<*
 The --dump-placement file: Zig's `std.json.fmt(.{ .placement, .hints })`, compact. Null Strings (Zig's nulls)
 print `null`.
*>
fn String placement_json(Allocator allocator, Result* made)
{
	DString json = dstring::new_with_capacity(allocator, 64 * 1024);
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
		json.append(",\"area\":");
		append_optional_json_string(&json, record.area);
		json.append(",\"location\":");
		append_optional_json_string(&json, record.location);
		json.append(",\"item\":");
		append_optional_json_string(&json, record.item);
		json.appendf(",\"line\":%d}", record.line);
	}
	json.append("]}");
	return json.str_view();
}

<* A JSON string, or `null` for a null String (Zig's null optional). *>
fn void append_optional_json_string(DString* out, String text) @local
{
	if (text.ptr == null)
	{
		out.append("null");
		return;
	}
	longshot::append_json_string(out, text);
}

// ------------------------------------------------------------------------------------------------- test seeds

<*
 `goggles_cli test <plan>`: a test seed from a test plan (Zig: cmdTest). The plan names the seed folder
 (GoT_<name>); the game and output folder come from --game / --out or user_settings.toml. Making a plan
 again into its folder keeps the folder's seed number (unless the plan sets one), and when the seed, settings and
 placements are the same it is a rebuild, which keeps the seed's saves (only the start changed, and a start only
 applies to new games).
*>
fn void? Cli.test_command(&self, String[] arguments)
{
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	String plan_path = {};
	String game = "";
	String out = "";
	String dump_placement = {};
	for (usz i = 0; i < arguments.len; i++)
	{
		String argument = arguments[i];
		switch
		{
			case argument == "--game": game = option_value(arguments, &i)!;
			case argument == "--out": out = option_value(arguments, &i)!;
			case argument == "--dump-placement": dump_placement = option_value(arguments, &i)!;
			case plan_path.ptr == null && !argument.starts_with("--"): plan_path = argument;
			default: return BAD_ARGUMENTS~;
		}
	}
	if (plan_path.ptr == null) return BAD_ARGUMENTS~;
	char[]? text = fs::read_all(a, plan_path);
	if (catch failure = text)
	{
		self.print("error: the test plan %s can't be read (%s)\n", plan_path, zig_error_name(a, failure));
		return FAILED~;
	}
	usersettings::Loaded user = usersettings::load(a, self.environment);
	if (game.len == 0) game = user.paths.game;
	if (out.len == 0) out = user.paths.output;
	if (game.len == 0 || out.len == 0)
	{
		self.print("error: no game or output folder: give --game and --out, or set them in the window once (user_settings.toml)\n");
		return FAILED~;
	}

	// the plan's settings stand on the user's own (user_settings.toml); generator/testseed is shared with the
	// window's Test Seeds tab
	testseed::Problem problem;
	testseed::Prepared? prepared = testseed::prepare(a, (String)text, user.settings, game, out, &problem);
	if (catch failure = prepared)
	{
		if (failure != testseed::INVALID_PLAN) return failure~;
		self.print("error: %s: %s\n", plan_path, problem.message);
		return FAILED~;
	}
	foreach (note : prepared.notes) self.print("%s\n", note);

	Progress printer = self.printer();
	Result? made = generator::generate(self.gpa, a, self.environment, prepared.request, null, &printer);
	if (catch failure = made)
	{
		self.print("Generation failed: %s\n", failure_text(a, &printer, failure));
		return FAILED~;
	}
	self.print("Test seed %s written to %s\nStart a NEW game in it to get the test start.\n", made.seed, made.mod_root);
	if (dump_placement.ptr != null) fs::write_all(dump_placement, placement_json(a, &made))!;
}

<* `goggles_cli test-catalog [--game G] <folder>`: the names a test plan can use, read from this game. *>
fn void? Cli.test_catalog_command(&self, String[] arguments)
{
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	String game = "";
	String folder = {};
	for (usz i = 0; i < arguments.len; i++)
	{
		String argument = arguments[i];
		switch
		{
			case argument == "--game": game = option_value(arguments, &i)!;
			case folder.ptr == null && !argument.starts_with("--"): folder = argument;
			default: return BAD_ARGUMENTS~;
		}
	}
	if (folder.ptr == null) return BAD_ARGUMENTS~;
	if (game.len == 0) game = usersettings::load(a, self.environment).paths.game;
	if (game.len == 0)
	{
		self.print("error: no game: give --game, or set it in the window once (user_settings.toml)\n");
		return FAILED~;
	}
	World* game_world = self.open_world(game, true)!;
	defer game_world.free();
	String[]? written = teststart::write_catalog(a, game_world, folder);
	if (catch failure = written)
	{
		self.print("error: the catalog couldn't be written (%s)\n", zig_error_name(a, failure));
		return FAILED~;
	}
	foreach (file : written) self.print("wrote %s\n", file);
}

// ------------------------------------------------------------------------------------------------- the game

<* `goggles_cli check <.nup, romfs or exefs>`: the game version check (Zig: cmdCheck). *>
fn void? Cli.check_command(&self, String[] arguments) => @pool()
{
	if (arguments.len != 1) return BAD_ARGUMENTS~;
	// an exefs folder (holding main) is checked as it is; anything else as a game
	String main_file = fs::join(tmem, arguments[0], "main");
	GameCheck result;
	if (fs::is_file(main_file))
	{
		result = gamecheck::check(tmem, arguments[0], "")!;
	}
	else
	{
		result = gamecheck::check(tmem, "", arguments[0])!;
	}
	self.print("%s\n", result.message);
	if (result.sha256.len > 0) self.print("sha256: %s\n", result.sha256);
	if (!result.ok) return FAILED~;
}

<*
 Scans the game; on failure prints why and faults FAILED (Zig: openWorld). `quiet`: without the scan's progress lines.
 Free the World with `free()`.
*>
fn World*? Cli.open_world(&self, String game, bool quiet)
{
	Progress scan_progress = quiet ? progress::silent() : self.printer();
	World*? opened = world::init(self.gpa, game, &scan_progress);
	if (catch failure = opened)
	{
		@pool()
		{
			self.print("error: %s\n", failure_text(tmem, &scan_progress, failure));
		};
		return FAILED~;
	}
	return opened;
}

<* `goggles_cli scan <game>`: how many locations of each kind (Zig: cmdScan). *>
fn void? Cli.scan_command(&self, String[] arguments)
{
	if (arguments.len != 1) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], false)!;
	defer game_world.free();
	// Zig counted into a [7]usize while world.Kind has 9 kinds: a shop slot or a fountain fairy wrote past the array
	// (see docs/api/cli.md). Here every kind has its count.
	usz[world::KIND_NAMES.len] counts;
	foreach (&location : game_world.locations) counts[location.kind.ordinal]++;
	self.print("%d locations (%d items known):\n", game_world.locations.len(), game_world.items.count());
	foreach (index, kind_name : world::KIND_NAMES) self.print("  %s: %d\n", kind_name, counts[index]);
}

<* `goggles_cli icons <game> <folder> [size]`: the Checklist tab's item icons (Zig: cmdIcons). *>
fn void? Cli.icons_command(&self, String[] arguments)
{
	if (arguments.len != 2 && arguments.len != 3) return BAD_ARGUMENTS~;
	uint max_side = itemicons::MAX_ICON_SIDE;
	if (arguments.len == 3) max_side = parse_zig_u32(arguments[2])!;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	Progress printer = self.printer();
	// the workers allocate their pictures at the same time, so they share the thread-safe allocator
	itemicons::extract_item_icons(self.gpa, game_world, arguments[1], max_side, &printer)!;
}

<* `goggles_cli maps <game> <folder> [size]`: the overlay's area and dungeon maps (game/mapimages). *>
fn void? Cli.maps_command(&self, String[] arguments)
{
	if (arguments.len != 2 && arguments.len != 3) return BAD_ARGUMENTS~;
	uint max_side = mapimages::MAX_MAP_SIDE;
	if (arguments.len == 3) max_side = parse_zig_u32(arguments[2])!;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	Progress printer = self.printer();
	// the workers allocate their pictures at the same time, so they share the thread-safe allocator
	mapimages::extract_map_images(self.gpa, game_world, arguments[1], max_side, &printer)!;
}

<* `goggles_cli map-table <game> <out.c3>`: the overlay's maps and check spots, as C3 source (game/map_layout). *>
fn void? Cli.map_table_command(&self, String[] arguments)
{
	if (arguments.len != 2) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	map_layout::write_map_table(self.gpa, game_world, arguments[1])!;
}

<* `goggles_cli vanilla-test <game>`: is the game's own placement beatable under the logic (Zig: cmdVanillaTest)? *>
fn void? Cli.vanilla_test_command(&self, String[] arguments)
{
	if (arguments.len != 1) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings default_settings = settings::defaults();
	Progress printer = self.printer();
	Plan* plan = fill::plan_init(a, game_world, &default_settings, "test")!;
	Filler filler = fill::filler_init(a, plan, 0, &printer);
	ItemId[] vanilla = alloc::new_array(a, ItemId, game_world.locations.len());
	foreach (index, &location : game_world.locations) vanilla[index] = location.vanilla;
	Sweep result = filler.sweep({}, vanilla);
	usz got = 0;
	foreach (collected : result.got)
	{
		if (collected) got++;
	}
	self.print("vanilla beatable: %s spheres %d reached %d / %d\n", result.state.is(WIN), result.spheres.len(), got, vanilla.len);
	foreach (index, derived_name : logic::DERIVED_NAMES)
	{
		self.print("  %-14s %s\n", derived_name, result.state.is((Derived)index));
	}
}

<* `goggles_cli dump-world <game> <out.jsonl>`: every location as a JSON line (Zig: cmdDumpWorld). *>
fn void? Cli.dump_world_command(&self, String[] arguments)
{
	if (arguments.len != 2) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	DString out;
	out.init(self.gpa, 4 * 1024 * 1024);
	defer out.free();
	foreach (&location : game_world.locations) append_location_json(&out, game_world, location);
	fs::write_all(arguments[1], out.str_view())!;
}

<*
 One location as Zig's `std.json.fmt` wrote its record (cmdDumpWorld's `rec`, in its field order): tuples as arrays,
 null optionals as `null`, numbers in decimal.
*>
fn void append_location_json(DString* out, World* game_world, Location* location) @local
{
	out.append("{\"id\":");
	longshot::append_json_string(out, location.id);
	out.append(",\"name\":");
	longshot::append_json_string(out, location.name);
	out.append(",\"region\":");
	append_optional_json_string(out, location.region);
	out.append(",\"dungeon\":");
	append_optional_json_string(out, location.dungeon);
	out.append(",\"kind\":");
	longshot::append_json_string(out, location.kind.tag_name());
	out.append(",\"category\":");
	longshot::append_json_string(out, location.category.tag_name());
	out.append(",\"ages\":[");
	if (location.ages.adult) out.append("\"adult\"");
	if (location.ages.adult && location.ages.child) out.append(',');
	if (location.ages.child) out.append("\"child\"");
	out.append("],\"vanilla\":");
	longshot::append_json_string(out, game_world.items.name(location.vanilla));
	out.append(",\"vanilla_actor\":");
	longshot::append_json_string(out, location.vanilla_actor);
	out.append(",\"stage_refs\":[");
	foreach (index, reference : location.stage_refs)
	{
		if (index > 0) out.append(',');
		out.append('[');
		longshot::append_json_string(out, reference.rel);
		out.appendf(",%d]", reference.hash);
	}
	out.append("],\"event_refs\":[");
	foreach (index, reference : location.event_refs)
	{
		if (index > 0) out.append(',');
		out.append('[');
		longshot::append_json_string(out, reference.rel);
		out.appendf(",%d]", reference.offset);
	}
	out.append("],\"presence\":");
	longshot::append_json_string(out, location.presence);
	out.append(",\"get_event\":");
	longshot::append_json_string(out, location.get_event);
	out.appendf(",\"conditional\":%s", location.conditional);
	if (location.has_room)
	{
		out.appendf(",\"room\":%d", location.room);
	}
	else
	{
		out.append(",\"room\":null");
	}
	out.append(",\"rule_key\":");
	if (location.has_rule_key)
	{
		longshot::append_json_string(out, location.rule_key.name());
	}
	else
	{
		out.append("null");
	}
	out.appendf(",\"upgrade_ok\":%s", location.upgrade_ok);
	out.append(",\"price_refs\":[");
	foreach (index, reference : location.price_refs)
	{
		if (index > 0) out.append(',');
		out.append('[');
		longshot::append_json_string(out, reference.rel);
		out.appendf(",%d,%d]", reference.offset, reference.price);
	}
	out.append("],\"shop\":");
	append_optional_json_string(out, location.shop);
	out.append("}\n");
}

<*
 `goggles_cli dump-plan <game> <settings string> <out.txt>`: the shuffled locations (S), the item pool (P), the fixed
 items (F), the excluded spots (X) and the scrub prices ($) (Zig: cmdDumpPlan).
*>
fn void? Cli.dump_plan_command(&self, String[] arguments)
{
	if (arguments.len != 3) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	Settings chosen_settings = settings::from_string(a, arguments[1])!;
	Plan* plan = fill::plan_init(a, game_world, &chosen_settings, "test")!;
	DString out = dstring::new_with_capacity(a, 64 * 1024);
	foreach (index : plan.shuffled) out.appendf("S %s\n", game_world.locations[(sz)index].id);
	foreach (item : plan.pool) out.appendf("P %s\n", game_world.items.name(item));
	foreach (index, item : plan.fixed)
	{
		if (item != fill::NO_ITEM) out.appendf("F %s %s\n", game_world.locations[(sz)index].id, game_world.items.name(item));
	}
	foreach (index, excluded : plan.excluded)
	{
		if (excluded) out.appendf("X %s\n", game_world.locations[(sz)index].id);
	}
	foreach (index, price : plan.scrub_prices)
	{
		if (price != fill::NO_PRICE) out.appendf("$ %s %d\n", game_world.locations[(sz)index].id, price);
	}
	fs::write_all(arguments[2], out.str_view())!;
}

<* `goggles_cli selftest <game>`: reads and writes back every event flow, which must come out byte for byte. *>
fn void? Cli.selftest_command(&self, String[] arguments)
{
	if (arguments.len != 1) return BAD_ARGUMENTS~;
	World* game_world = self.open_world(arguments[0], true)!;
	defer game_world.free();
	DynamicArenaAllocator keep_state;
	keep_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer keep_state.free();
	DynamicArenaAllocator scratch_state;
	scratch_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer scratch_state.free();
	Allocator scratch = &scratch_state;

	String[] names = game_world.files.list_dir(&keep_state, "Event/EventFlow")!;
	usz same = 0;
	usz different = 0;
	foreach (name : names)
	{
		if (!name.ends_with(".bfevfl.zs")) continue;
		scratch_state.reset();
		String rel = string::format(scratch, "Event/EventFlow/%s", name);
		zstd::Decompressed decompressed = game_world.read_zs(scratch, rel)!;
		evfl::Document? document = evfl::read(scratch, decompressed.data);
		if (catch document)
		{
			different++;
			self.print("  can't read %s\n", name);
			continue;
		}
		char[] written_back = evfl::write(scratch, &document)!;
		if (written_back == decompressed.data)
		{
			same++;
		}
		else
		{
			different++;
			self.print("  writes back differently: %s\n", name);
		}
	}
	self.print("event flows: %d write back byte-identical, %d not\n", same, different);
	if (different > 0) return FAILED~;
}

<*
 Crashes on purpose (a panic, or with "segfault" an invalid memory access), to check that a crash report is written
 to crash_logs next to the program (core/crashlog).
*>
fn void? Cli.crash_test_command(&self, String[] arguments)
{
	if (arguments.len > 0 && arguments[0] == "segfault")
	{
		// a read the system refuses: address 8 is never mapped
		const uptr UNMAPPED_ADDRESS = 8;
		char* pointer = (char*)UNMAPPED_ADDRESS;
		self.print("read: %d\n", @volatile_load(*pointer));
		return;
	}
	builtin::panic("crash-test: a crash on purpose, to check the crash reports", $$FILE, $$FUNC, $$LINE, "", {});
}

<* Says where the crash report went (core/crashlog; runs while crashing). *>
fn void print_report_path(String report_path)
{
	(void)io::fprintf(io::stderr(), "\nThe randomizer crashed. A crash report was saved to:\n%s\n\n", report_path);
	(void)io::stderr().flush();
}

// ------------------------------------------------------------------------------------------------- the Mod Manager

<* `goggles_cli mods ...`: the Mod Manager without the window (Zig: cmdMods). *>
fn void? Cli.mods_command(&self, String[] arguments)
{
	DynamicArenaAllocator arena_state;
	arena_state.init(self.gpa, COMMAND_ARENA_PAGE_SIZE);
	defer arena_state.free();
	Allocator a = &arena_state;

	List{String} positional;
	positional.init(a);
	usersettings::Loaded loaded = usersettings::load(a, self.environment);
	String game_path = loaded.paths.game;
	String mods_folder = loaded.paths.output;
	// install: only these files of the archive (as the window's install chooser), and the mod's name
	List{String} chosen_files;
	chosen_files.init(a);
	String chosen_name = "";
	for (usz i = 0; i < arguments.len; i++)
	{
		switch (arguments[i])
		{
			case "--file": chosen_files.push(option_value(arguments, &i)!);
			case "--name": chosen_name = option_value(arguments, &i)!;
			case "--game": game_path = option_value(arguments, &i)!;
			case "--out": mods_folder = option_value(arguments, &i)!;
			default: positional.push(arguments[i]);
		}
	}
	if (positional.len() == 0) return BAD_ARGUMENTS~;
	String action = positional[0];
	String[] operands = positional.array_view()[1..];

	ModManager mod_manager = manager::load(self.gpa, self.environment.app_dir);
	defer mod_manager.free();
	Progress printer = self.printer();
	VanillaBase* vanilla = null;
	defer if (vanilla) vanilla.free();
	bool needs_game = action == "install" || action == "rescan" || action == "deploy" || action == "adopt-seed";
	if (needs_game && game_path.len > 0)
	{
		VanillaBase*? opened = vanilla_cache::open(self.gpa, game_path, &printer);
		if (catch failure = opened)
		{
			if (action != "deploy")
			{
				self.print("error: the game couldn't be opened: %s\n", failure_text(a, &printer, failure));
				return FAILED~;
			}
		}
		else
		{
			vanilla = opened;
		}
	}

	fault failure = @catch(self.run_mods_action(a, &mod_manager, action, operands, chosen_files.array_view(),
		chosen_name, vanilla, mods_folder, &printer));
	if (failure)
	{
		if (failure == BAD_ARGUMENTS) return failure~;
		String message = printer.failure_message();
		self.print("error: %s%s%s\n", zig_error_name(a, failure), message.len > 0 ? ": " : "", message);
		return FAILED~;
	}

	foreach (&mod : mod_manager.mods)
	{
		String state_text;
		switch (mod.state)
		{
			case DISABLED: state_text = "off";
			case ENABLED: state_text = "on";
			case HAS_UNRESOLVED_CONFLICT: state_text = "CONFL";
		}
		String kind_text;
		switch (mod.kind)
		{
			case SEED: kind_text = "seed: ";
			case CODE: kind_text = "HSML: ";
			case ARCHIVE: kind_text = "";
		}
		self.print("%-6s p%-3d %s  (%s%s, %d files)\n", state_text, mod.priority, mod.id_text(), kind_text, mod.shown_name(),
			mod.diffs.len());
		foreach (index, &diff : mod.diffs)
		{
			if (index >= 12) break;
			self.print("         %s: %s, %d ranges\n", diff.relative_path.str_view(), MUTATION_KIND_NAMES[diff.kind.ordinal],
				diff.mutated_ranges.len());
		}
		if (mod.diffs.len() > 12) self.print("         and %d more\n", mod.diffs.len() - 12);
	}
	foreach (conflict : mod_manager.evaluate_file_mutation_conflicts(a))
	{
		self.print("conflict %s: %s / %s (%s) -> %s\n", conflict.relative_path, conflict.first_mod_id, conflict.second_mod_id,
			CONFLICT_REASON_NAMES[conflict.reason.ordinal],
			conflict.has_chosen_winner() ? conflict.chosen_winner_id : "UNRESOLVED");
	}
}

<* Zig's tag names of diff_engine.MutationKind and ConflictReason, in their order. *>
const String[4] MUTATION_KIND_NAMES @local = { "new_asset", "byte_ranges", "whole_file", "unchanged" };
const String[3] CONFLICT_REASON_NAMES @local = { "overlapping_ranges", "whole_file_replaced", "same_new_asset" };

<*
 One Mod Manager action (the `result` block of Zig's cmdMods). BAD_ARGUMENTS goes straight out (Zig returned it from
 cmdMods, before the list); any other fault is printed with the Progress's message by the caller.
*>
fn void? Cli.run_mods_action(&self, Allocator a, ModManager* mod_manager, String action, String[] operands,
	String[] chosen_files, String chosen_name, VanillaBase* vanilla, String mods_folder, Progress* printer)
{
	switch
	{
		case action == "list":
			return;
		case action == "install" && operands.len == 1:
			// an HSML code mod needs no game (--game)
			String mod_id;
			if (chosen_files.len > 0 || chosen_name.len > 0)
			{
				InstallChoice choice = { .display_name = chosen_name, .chosen_names = chosen_files };
				mod_id = mod_manager.install_chosen_archive_files(operands[0], choice, vanilla, printer)!;
			}
			else
			{
				String? installed = mod_manager.install_mod_archive(operands[0], vanilla, printer);
				if (catch failure = installed)
				{
					if (failure == archive::SEVERAL_MOD_VARIANTS || failure == archive::NO_ROMFS_IN_ARCHIVE)
					{
						self.print("hint: choose its files with --file <name in archive> (repeat it) and --name <mod name>\n");
					}
					return failure~;
				}
				mod_id = installed;
			}
			self.print("installed %s\n", mod_id);
			return;
		case (action == "enable" || action == "disable") && operands.len == 1:
			return mod_manager.set_mod_enabled(operands[0], action == "enable");
		case action == "uninstall" && operands.len == 1:
			return mod_manager.uninstall_mod(operands[0]);
		case action == "adopt-seed" && operands.len == 1:
			if (!vanilla) return BAD_ARGUMENTS~;
			String seed_folder = trim_trailing_separators(operands[0]);
			String seed_id = mod_manager.register_seed(saves::seed_name(fs::basename(seed_folder)), seed_folder, vanilla,
				printer)!;
			self.print("adopted %s\n", seed_id);
			return;
		case action == "rename" && operands.len == 2:
			return mod_manager.rename_mod(operands[0], operands[1]);
		case action == "rescan":
			if (!vanilla) return BAD_ARGUMENTS~;
			return mod_manager.evaluate_all_mod_diffs(vanilla, printer);
		case action == "resolve" && operands.len == 3:
			return mod_manager.resolve_conflict(operands[0], operands[1], operands[2]);
		case action == "check":
			ConflictValidation validation = mod_manager.validate_active_mod_conflicts(a);
			self.print("%d unresolved conflicts\n", validation.unresolved_conflicts.len);
			if (!validation.is_clear()) return manager::UNRESOLVED_MOD_CONFLICTS~;
			return;
		case action == "deploy":
			if (mods_folder.len == 0) return BAD_ARGUMENTS~;
			CodeTargets code_targets = manager::code_targets_for(a, self.environment, mods_folder);
			DeployReport report = mod_manager.deploy_merged_mod_assets(mods_folder, code_targets, vanilla, printer)!;
			usz manifests_written = manager::write_longshot_mod_manifests(a, self.environment, mods_folder,
				mod_manager.deployed_folder_names(a))!;
			if (manifests_written > 0) self.print("wrote mod.toml and mod.json for %d mod folders (Longshot Nightly)\n", manifests_written);
			self.print("deployed to %s: %d copied, %d merged (%d from the cache), %d unchanged, %d removed\n", mods_folder,
				report.files_copied, report.files_merged, report.merged_from_cache, report.files_unchanged, report.files_removed);
			foreach (port_folder : code_targets.port_folders)
			{
				self.print("HSML code mods (PC): %d files copied into %s, %d left alone\n", report.code_files_copied, port_folder,
					report.code_files_left_alone);
			}
			if (code_targets.has_emulator_mods_folder())
			{
				self.print("HSML code mods (Switch): %d files copied into %s, %d left alone\n", report.code_files_copied,
					code_targets.emulator_mods_folder, report.code_files_left_alone);
			}
			if (report.switch_mods_without_emulator) self.print("HSML Switch mods skipped: the output folder isn't an emulator's mods folder\n");
			if (report.module_slot_clash) self.print("warning: two Switch code mods use the same exefs slot\n");
			if (report.code_mods_without_port) self.print("HSML code mods skipped: the output folder isn't a Longshot or Triforce mods folder\n");
			if (report.hsml_missing) self.print("warning: HSML itself isn't in the game's folder: install its zip too\n");
			return;
		default:
			return BAD_ARGUMENTS~;
	}
}

// ----------------------------------------------------------------------------------------------------- main

// Only in goggles_cli itself (`c3c build cli`, feature GOGGLES_CLI).
module goggles::cli @feat(GOGGLES_CLI);
import goggles::core::crashlog, goggles::platform::env, goggles::platform::executable;
import std::io, std::os;

<* _O_BINARY: the C library writes "\n" as it is, not as "\r\n" (Zig wrote the bytes to the console as they are). *>
const CInt WINDOWS_BINARY_MODE @local @feat(WIN32) = 0x8000;

fn int main(String[] arguments)
{
	$if env::WIN32:
		win32::_setmode(2, WINDOWS_BINARY_MODE);
	$endif
	EnvironmentVariables variables = env::process_environment_variables(mem);
	defer variables.free();
	String app_dir = executable::own_folder_or_current(mem);
	defer app_dir.free(mem);
	ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
	// a crash writes a report to crash_logs next to the program (core/crashlog)
	crashlog::install(app_dir, "command-line tool", &print_report_path);
	return run(mem, &environment, io::stderr(), arguments);
}
