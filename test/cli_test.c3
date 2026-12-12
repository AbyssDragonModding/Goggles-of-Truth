// Tests for goggles::cli (src/cli.c3), goggles_cli. Zig's cli.zig has no tests of its own; these run the tool's
// `run` with the text going into a string, and compare it with what the Zig reference's own goggles_cli.exe printed
// for the same arguments (run from a scratch copy with an empty user_settings.toml): the usage, the argument errors of
// each command, the Mod Manager's errors, and (when the game is on this computer) the game check and a test seed
// made and remade into a scratch folder. Every command was also compared with the Zig tool by a parity script on the
// real game (docs/api/cli.md). Nothing here writes outside the system's temporary folder.
module goggles::tests::cli;
import goggles::cli;
import goggles::core::fs;
import goggles::generator::generator;
import goggles::platform::env;
import std::io, std::time, std::io::path, std::collections::list;

const String GAME_NUP = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String ZIG_SHA256 = "7db9ddfda088c22d219ef13496decd7077c68cd67d4b37f53f4ac46a082768f2";

<* What a run printed and its exit code. *>
struct Printed
{
	int exit_code;
	String text;
}

<*
 Runs the tool with `arguments` (without the program's name) in a scratch program folder with an empty
 user_settings.toml. The text is in scratch memory.
*>
fn Printed run_tool(String app_dir, String[] arguments) @local
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	ProgramEnvironment environment = { .variables = &variables, .app_dir = app_dir };
	DString printed;
	printed.init(mem);
	defer printed.free();
	List{String} all_arguments;
	all_arguments.init(tmem);
	all_arguments.push("goggles_cli");
	foreach (argument : arguments) all_arguments.push(argument);
	int exit_code = cli::run(mem, &environment, &printed, all_arguments.array_view());
	return { .exit_code = exit_code, .text = printed.str_view().tcopy() };
}

<* A new empty program folder (with an empty user_settings.toml) under the system's temporary folder. *>
fn String make_app_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_cli_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	fs::write_all(fs::join(tmem, folder, "user_settings.toml"), "")!!;
	return folder;
}

// ------------------------------------------------------------------------------------------------- arguments

fn void wrong_arguments_print_the_usage_with_exit_code_2() @test => @pool()
{
	String app_dir = make_app_folder("usage");
	defer (void)fs::delete_tree(app_dir);
	String[][] wrong = {
		{}, { "bogus" }, { "generate" }, { "generate", "--game" }, { "generate", "--game", "g" },
		{ "generate", "--game", "g", "--out", "o", "--what" }, { "check" }, { "check", "a", "b" }, { "scan", "a", "b" },
		{ "icons", "x" }, { "icons", "a", "b", "c", "d" }, { "icons", "a", "b", "abc" }, { "icons", "a", "b", "-5" },
		{ "icons", "a", "b", "4294967296" }, { "vanilla-test" }, { "dump-world", "a" }, { "dump-plan", "a", "b" },
		{ "selftest" }, { "mods" }, { "mods", "frobnicate" }, { "mods", "rescan" }, { "mods", "deploy" },
		{ "test" }, { "test", "a", "b" }, { "test", "--dump-placement" }, { "test-catalog" }, { "test-catalog", "a", "b" },
	};
	foreach (arguments : wrong)
	{
		Printed printed = run_tool(app_dir, arguments);
		assert(printed.exit_code == 2, "%s", arguments);
		assert(printed.text == cli::USAGE, "%s: %s", arguments, printed.text);
	}
}

fn void numbers_are_read_as_zigs_parse_int() @test
{
	assert(cli::parse_zig_u32("64")!! == 64);
	assert(cli::parse_zig_u32("+3_2")!! == 32);
	assert(cli::parse_zig_u32("-0")!! == 0);
	assert(cli::parse_zig_u32("4294967295")!! == 4294967295);
	String[] refused = { "", "+", "-", "-5", "abc", "_1", "1_", "4294967296", "0x10", " 1", "1 " };
	foreach (text : refused) assert(@catch(cli::parse_zig_u32(text)) == cli::BAD_ARGUMENTS, "%s", text);
}

fn void zig_error_names_come_from_the_fault_names() @test => @pool()
{
	assert(cli::zig_error_name(tmem, cli::FAILED) == "Failed");
	assert(cli::zig_error_name(tmem, fs::NOT_FOUND) == "NotFound");
	assert(cli::zig_error_name(tmem, mem::OUT_OF_MEMORY) == "OutOfMemory");
	assert(cli::zig_error_name(tmem, generator::GENERATION_FAILED) == "GenerationFailed");
}

// ------------------------------------------------------------------------------------------------- errors

fn void generate_refuses_what_it_cant_use_as_zig_did() @test => @pool()
{
	String app_dir = make_app_folder("generate");
	defer (void)fs::delete_tree(app_dir);
	String empty_folder = fs::join(tmem, app_dir, "empty");
	fs::make_path(empty_folder)!!;

	Printed bad_place = run_tool(app_dir, { "generate", "--game", "g", "--out", "o", "--place", "nothing" });
	assert(bad_place.exit_code == 1);
	assert(bad_place.text == "error: --place wants \"LOCATION=ITEM\", got \"nothing\"\nerror: Failed\n", "%s", bad_place.text);

	Printed rebuild_with_out = run_tool(app_dir, { "generate", "--game", "g", "--rebuild", "x", "--out", "o" });
	assert(rebuild_with_out.exit_code == 1);
	assert(rebuild_with_out.text == "error: --rebuild takes the seed, settings, test placements, folder and name from the seed folder; leave out --out, --seed, --name, --settings, --preset, --place and --from-user-settings\nerror: Failed\n");

	Printed not_a_seed = run_tool(app_dir, { "generate", "--game", "g", "--rebuild", string::tformat("%s/", empty_folder) });
	assert(not_a_seed.exit_code == 1);
	assert(not_a_seed.text == string::tformat("error: %s has no readable settings.txt, so it isn't a seed folder\nerror: Failed\n", empty_folder));

	Printed bad_settings = run_tool(app_dir, { "generate", "--game", "g", "--out", "o", "--settings", "!!" });
	assert(bad_settings.text == "error: invalid settings string\nerror: Failed\n" && bad_settings.exit_code == 1);

	Printed bad_preset = run_tool(app_dir, { "generate", "--game", "g", "--out", "o", "--preset", "Nope" });
	assert(bad_preset.text == "error: no built-in preset named Nope (Beginner, Standard, Expert, Hell, Race)\nerror: Failed\n");
}

fn void test_and_test_catalog_say_what_is_missing() @test => @pool()
{
	String app_dir = make_app_folder("test");
	defer (void)fs::delete_tree(app_dir);
	String plan = fs::join(tmem, app_dir, "nothing.test.toml");

	Printed missing_plan = run_tool(app_dir, { "test", plan, "--game", "g", "--out", "o" });
	assert(missing_plan.exit_code == 1);
	assert(missing_plan.text == string::tformat("error: the test plan %s can't be read (NotFound)\nerror: Failed\n", plan),
		"%s", missing_plan.text);

	String real_plan = fs::join(tmem, app_dir, "real.test.toml");
	fs::write_all(real_plan, "name = \"x\"\n")!!;
	Printed no_out = run_tool(app_dir, { "test", real_plan });
	assert(no_out.text == "error: no game or output folder: give --game and --out, or set them in the window once (user_settings.toml)\nerror: Failed\n");

	Printed no_game = run_tool(app_dir, { "test-catalog", fs::join(tmem, app_dir, "catalog") });
	assert(no_game.text == "error: no game: give --game, or set it in the window once (user_settings.toml)\nerror: Failed\n");
	assert(no_game.exit_code == 1);
}

fn void the_mod_manager_names_zigs_errors() @test => @pool()
{
	String app_dir = make_app_folder("mods");
	defer (void)fs::delete_tree(app_dir);
	Printed listed = run_tool(app_dir, { "mods", "list" });
	assert(listed.exit_code == 0 && listed.text == "", "%s", listed.text);
	Printed checked = run_tool(app_dir, { "mods", "check" });
	assert(checked.exit_code == 0 && checked.text == "0 unresolved conflicts\n", "%s", checked.text);
	Printed unknown = run_tool(app_dir, { "mods", "enable", "nope" });
	assert(unknown.exit_code == 1);
	assert(unknown.text == "error: ModNotInstalled\nerror: Failed\n", "%s", unknown.text);
	Printed bad_game = run_tool(app_dir, { "mods", "install", "x.zip", "--game", fs::join(tmem, app_dir, "nothing_here") });
	assert(bad_game.exit_code == 1);
	assert(bad_game.text.starts_with("error: the game couldn't be opened: "), "%s", bad_game.text);
	assert(bad_game.text.ends_with("\nerror: Failed\n"));
}

// ------------------------------------------------------------------------------------------------- the game

fn void the_game_check_prints_zigs_lines() @test => @pool()
{
	if (!fs::is_file(GAME_NUP)) return;
	String app_dir = make_app_folder("check");
	defer (void)fs::delete_tree(app_dir);
	Printed checked = run_tool(app_dir, { "check", GAME_NUP });
	assert(checked.exit_code == 0);
	assert(checked.text.ends_with(string::tformat("\nsha256: %s\n", ZIG_SHA256)), "%s", checked.text);
	Printed missing = run_tool(app_dir, { "check", fs::join(tmem, app_dir, "nothing_here") });
	assert(missing.exit_code == 1 && missing.text.ends_with("\nerror: Failed\n"));
}

fn void a_test_seed_is_made_and_made_again_with_its_placement_dump() @test => @pool()
{
	if (!fs::is_file(GAME_NUP)) return;
	String app_dir = make_app_folder("seed");
	defer (void)fs::delete_tree(app_dir);
	String plan = fs::join(tmem, app_dir, "cli.test.toml");
	fs::write_all(plan, "name = \"cli_test\"\nseed = \"CLITEST\"\n")!!;
	String out = fs::join(tmem, app_dir, "out");
	String dump = fs::join(tmem, app_dir, "placement.json");
	Printed made = run_tool(app_dir, { "test", plan, "--game", GAME_NUP, "--out", out, "--dump-placement", dump });
	assert(made.exit_code == 0, "%s", made.text);
	assert(made.text.ends_with("\nStart a NEW game in it to get the test start.\n"), "%s", made.text);
	assert(made.text.contains("Test seed CLITEST written to "));
	char[] first_dump = fs::read_all(tmem, dump)!!;
	assert(((String)first_dump).starts_with("{\"placement\":[{\"location\":"));
	assert(((String)first_dump).ends_with("]}"));

	// the same plan into the same folder: a rebuild, the same placements
	Printed again = run_tool(app_dir, { "test", plan, "--game", GAME_NUP, "--out", out, "--dump-placement", dump });
	assert(again.exit_code == 0, "%s", again.text);
	assert(fs::read_all(tmem, dump)!! == first_dump);

	// and `generate --rebuild` of that folder keeps the seed
	String folder = fs::join(tmem, out, "GogglesOfTruth_cli_test");
	Printed rebuilt = run_tool(app_dir, { "generate", "--game", GAME_NUP, "--rebuild", folder });
	assert(rebuilt.exit_code == 0, "%s", rebuilt.text);
	assert(rebuilt.text.contains("Rebuilding seed CLITEST (made by "), "%s", rebuilt.text);
	assert(rebuilt.text.contains("\nSeed CLITEST written to "));
}
