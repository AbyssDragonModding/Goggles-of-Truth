// Tests for goggles::core::error_log (src/core/error_log.c3): the four Zig src/core/error_log.zig tests, then entries
// and a written log compared with what the Zig reference wrote for the same errors (a throwaway Zig program that
// called formatLogEntry / logFilePath / appendEntry; its output is pasted below). Logs are written only in the
// system's temporary folder.
module goggles::tests::core::error_log;
import std::io, std::io::file, std::io::path, std::time;
import goggles::core::error_log, goggles::core::error_context, goggles::core::crashlog, goggles::core::fs;
import goggles::version, goggles::platform::host;

// Zig errors with no C3 fault in the modules imported here, named the way docs/api/error_messages.md asks
excuse GENERATION_FAILED, NOT_A_GAME, GAME_PROGRAM_NOT_FOUND;

// ------------------------------------------------------------------------------------------------- the Zig tests

fn void a_log_entry_names_the_time_version_component_error_and_place() @test
{
	UtcDateTime stamp = { .year = 2026, .month = 11, .day = 29, .hour = 9, .minute = 5, .second = 3 };
	ErrorContext context = { .failure = io::FILE_NOT_FOUND, .file = "ui/App.zig", .line = 1516,
	                         .component = "Seed generation", .detail = "" };
	DString entry = error_log::format_log_entry(mem, stamp, context);
	defer entry.free();
	String expected = "[2026-11-29 09:05:03 UTC] " +++ version::RELEASE_VERSION
		+++ " | Seed generation | FileNotFound | ui/App.zig:1516\n";
	assert(entry.str_view() == expected, "got %s", entry);
}

fn void a_log_entrys_detail_is_indented_under_it_line_by_line() @test
{
	UtcDateTime stamp = { .year = 2026, .month = 1, .day = 2, .hour = 3, .minute = 4, .second = 5 };
	ErrorContext context = { .failure = GENERATION_FAILED, .file = "ui/App.zig", .line = 7,
	                         .component = "Seed generation", .detail = "" };
	context = context.with_detail("No way to place the Kokiri Sword.\r\n\nTry another seed. ");
	DString entry = error_log::format_log_entry(mem, stamp, context);
	defer entry.free();
	String expected = "[2026-01-02 03:04:05 UTC] " +++ version::RELEASE_VERSION
		+++ " | Seed generation | GenerationFailed | ui/App.zig:7\n"
		+++ "    No way to place the Kokiri Sword.\n"
		+++ "    Try another seed.\n";
	assert(entry.str_view() == expected, "got %s", entry);
}

<* A new, empty folder in the system's temporary folder, standing in for the program's folder. *>
fn String make_scratch_app_folder(String test_name) @local
{
	Path temp_folder = path::temp_directory(tmem)!!;
	String app_folder = string::tformat("%s%cgoggles_error_log_test_%s_%d", temp_folder, host::NATIVE_PATH_SEPARATOR,
	                                    test_name, time::now());
	path::mkdir(app_folder, recursive: true)!!;
	return app_folder;
}

fn void entries_are_added_to_the_log_which_is_made_with_its_folder() @test => @pool()
{
	String app_folder = make_scratch_app_folder("append");
	defer (void)fs::delete_tree(app_folder);
	assert(error_log::append_entry(mem, app_folder, error_context::make(fs::ACCESS_DENIED, "Settings")));
	assert(error_log::append_entry(mem, app_folder,
	                               error_context::make(fs::OUT_OF_MEMORY, "Checklist").with_detail("checklist.toml")));
	String log_path = error_log::log_file_path(tmem, app_folder);
	String text = (String)fs::read_all(tmem, log_path)!!;
	assert(text.count("\n") == 3);
	assert(text.contains("| Settings | AccessDenied |"));
	assert(text.contains("| Checklist | OutOfMemory |"));
	assert(text.ends_with("    checklist.toml\n"));
	// the first entry is still the first: the file was added to, not replaced
	assert(text.index_of("AccessDenied")!! < text.index_of("OutOfMemory")!!);
}

fn void a_log_that_cant_be_written_is_skipped_not_an_error() @test => @pool()
{
	// a file where the logs folder should go: the folder can't be made
	String app_folder = make_scratch_app_folder("blocked");
	defer (void)fs::delete_tree(app_folder);
	fs::write_all(string::tformat("%s%c%s", app_folder, host::NATIVE_PATH_SEPARATOR, error_log::FOLDER_NAME),
	              "not a folder")!!;
	assert(!error_log::append_entry(mem, app_folder, error_context::make(io::FILE_NOT_FOUND, "Settings")));
}

// ------------------------------------------------------------------------------------- compared with Zig's output

struct ZigEntryCase @local
{
	UtcDateTime stamp;
	ErrorContext context;
	String zig_entry;
}

fn void entries_match_the_zig_reference() @test
{
	ZigEntryCase[] cases = {
		{
			{ 2026, 11, 29, 9, 5, 3 },
			{ io::FILE_NOT_FOUND, "ui/App.zig", 1516, "Seed generation", "" },
			"[2026-11-29 09:05:03 UTC] 0.9.1 | Seed generation | FileNotFound | ui/App.zig:1516\n",
		},
		{
			{ 2026, 1, 2, 3, 4, 5 },
			{ GENERATION_FAILED, "ui/App.zig", 7, "Seed generation", "No way to place the Kokiri Sword.\r\n\nTry another seed. " },
			"[2026-01-02 03:04:05 UTC] 0.9.1 | Seed generation | GenerationFailed | ui/App.zig:7\n"
			"    No way to place the Kokiri Sword.\n"
			"    Try another seed.\n",
		},
		{
			{ 1970, 1, 1, 0, 0, 0 },
			{ NOT_A_GAME, "a.c3", 0, "", "\n\n \t\r\n" },
			"[1970-01-01 00:00:00 UTC] 0.9.1 |  | NotAGame | a.c3:0\n",
		},
		{
			{ 2100, 12, 31, 23, 59, 59 },
			{ fs::IO_FAILED, "x/y.zig", 4294967295, "Settings", "  leading kept\ttabs\t \nlast\n" },
			"[2100-12-31 23:59:59 UTC] 0.9.1 | Settings | IoFailed | x/y.zig:4294967295\n"
			"      leading kept\ttabs\n"
			"    last\n",
		},
		{
			{ 9999, 12, 31, 1, 2, 3 },
			{ fs::OUT_OF_MEMORY, "f", 42, "Checklist", "one line" },
			"[9999-12-31 01:02:03 UTC] 0.9.1 | Checklist | OutOfMemory | f:42\n"
			"    one line\n",
		},
		{
			{ 2024, 2, 29, 12, 30, 0 },
			{ fs::ACCESS_DENIED, "f", 1, "Mod folder", "\r\nC:\\path with spaces\\file.toml\r\n\r\n  second\r\n" },
			"[2024-02-29 12:30:00 UTC] 0.9.1 | Mod folder | AccessDenied | f:1\n"
			"    C:\\path with spaces\\file.toml\n"
			"      second\n",
		},
		{
			{ 2025, 6, 7, 8, 9, 10 },
			{ GAME_PROGRAM_NOT_FOUND, "f", 3, "Game files", "unicode é ü\nmid\n\nend" },
			"[2025-06-07 08:09:10 UTC] 0.9.1 | Game files | GameProgramNotFound | f:3\n"
			"    unicode é ü\n"
			"    mid\n"
			"    end\n",
		},
	};
	// the expected lines are the Zig 0.8.9 program's, with this release in place of its "0.8.9"
	assert(version::RELEASE_VERSION == "0.9.1");
	foreach (index, test_case : cases)
	{
		DString entry = error_log::format_log_entry(mem, test_case.stamp, test_case.context);
		defer entry.free();
		assert(entry.str_view() == test_case.zig_entry, "case %d: got\n%s", index, entry);
	}
}

fn void the_log_path_matches_the_zig_reference() @test => @pool()
{
	String log_path = error_log::log_file_path(tmem, "some/app folder");
	// Zig, on Windows: "some/app folder\logs\goggles_error_log.txt" (std.fs.path.sep is the system's separator)
	String expected = string::tformat("some/app folder%clogs%cgoggles_error_log.txt", host::NATIVE_PATH_SEPARATOR,
	                                  host::NATIVE_PATH_SEPARATOR);
	assert(log_path == expected, "got %s", log_path);
}

fn void a_written_log_matches_the_zig_reference() @test => @pool()
{
	String app_folder = make_scratch_app_folder("zig");
	defer (void)fs::delete_tree(app_folder);
	ErrorContext first = { fs::ACCESS_DENIED, "f", 5, "Settings", "" };
	ErrorContext second = { fs::OUT_OF_MEMORY, "g", 6, "Checklist", "" };
	assert(error_log::append_entry(mem, app_folder, first));
	assert(error_log::append_entry(mem, app_folder, second.with_detail("checklist.toml\nmore")));
	String text = (String)fs::read_all(tmem, error_log::log_file_path(tmem, app_folder))!!;

	// Zig's file, its two time stamps aside ("[2026-12-12 05:28:53 UTC]" there)
	String zig_text_after_stamps =
		"0.9.1 | Settings | AccessDenied | f:5\n"
		"0.9.1 | Checklist | OutOfMemory | g:6\n"
		"    checklist.toml\n"
		"    more\n";
	DString text_after_stamps;
	text_after_stamps.init(tmem);
	foreach (line : text.tsplit("\n"))
	{
		if (line.len == 0) continue;
		if (line.starts_with("["))
		{
			// "[YYYY-MM-DD hh:mm:ss UTC] ": the stamp and its space are 26 bytes long
			assert(line.len > 26 && line[24] == ']' && line[25] == ' ', "bad stamp: %s", line);
			text_after_stamps.appendf("%s\n", line[26..]);
			continue;
		}
		text_after_stamps.appendf("%s\n", line);
	}
	assert(text_after_stamps.str_view() == zig_text_after_stamps, "got\n%s", text);
	assert(text.ends_with("\n"));
}

fn void fault_names_are_written_the_zig_way() @test
{
	DString name;
	name.init(mem);
	defer name.free();
	error_log::append_zig_error_name(&name, io::FILE_NOT_FOUND);
	name.append(" ");
	error_log::append_zig_error_name(&name, NOT_A_GAME);
	name.append(" ");
	error_log::append_zig_error_name(&name, fs::IO_FAILED);
	assert(name.str_view() == "FileNotFound NotAGame IoFailed", "got %s", name);
}
