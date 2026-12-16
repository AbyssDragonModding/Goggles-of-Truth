// Tests for goggles::core::crashlog (src/core/crashlog.c3): the Zig src/core/crashlog.zig test, more dates (checked
// against Python's datetime in UTC, which counts days the same way as Zig's std.time.epoch), the report file names
// and the report's text. The panic and system crash hooks are not installed here: they are for the real program.
module goggles::tests::core::crashlog @test;
import std::io, std::io::file, std::io::path, std::time;
import goggles::core::crashlog, goggles::version, goggles::platform::host;

fn void a_date_from_seconds_since_1970()
{
	// the Zig test: November 2026
	UtcDateTime date = crashlog::date_time_from_seconds(1_795_000_000);
	assert(date.year == 2026);
	assert(date.month == 11);
}

macro void expect_date_time(long seconds, ushort year, char month, char day, char hour, char minute, char second)
{
	UtcDateTime date = crashlog::date_time_from_seconds(seconds);
	assert(date.year == year && date.month == month && date.day == day, "date of %d", seconds);
	assert(date.hour == hour && date.minute == minute && date.second == second, "time of %d", seconds);
}

fn void whole_dates_and_times()
{
	expect_date_time(1_795_000_000, 2026, 11, 18, 11, 6, 40);
	expect_date_time(0, 1970, 1, 1, 0, 0, 0);
	expect_date_time(86_399, 1970, 1, 1, 23, 59, 59);
	// leap days, the last second of a leap year, and 2100 (not a leap year)
	expect_date_time(1_709_164_800, 2024, 2, 29, 0, 0, 0);
	expect_date_time(951_782_400, 2000, 2, 29, 0, 0, 0);
	expect_date_time(1_735_689_599, 2024, 12, 31, 23, 59, 59);
	expect_date_time(4_102_444_800, 2100, 1, 1, 0, 0, 0);
	expect_date_time(4_107_542_400, 2100, 3, 1, 0, 0, 0);
}

fn void times_before_1970_count_as_1970()
{
	expect_date_time(-1, 1970, 1, 1, 0, 0, 0);
	expect_date_time(-9_223_372_036_854_775_807 - 1, 1970, 1, 1, 0, 0, 0);
}

fn void a_second_report_in_the_same_second_gets_a_number() => @pool()
{
	Path temp_folder = path::temp_directory(tmem)!!;
	String crash_folder = string::tformat("%s%cgoggles_crashlog_test_%d", temp_folder, host::NATIVE_PATH_SEPARATOR,
	                                      time::now());
	path::mkdir(crash_folder, recursive: true)!!;
	defer (void)path::rmtree(path::tnew(crash_folder)!!);

	UtcDateTime stamp = crashlog::date_time_from_seconds(1_709_164_800 + 3_723);
	char[1024] path_buffer;
	String expected_name_start = string::tformat("%s%ccrash_2024-02-29_01-02-03", crash_folder, host::NATIVE_PATH_SEPARATOR);
	for (int report_number = 1; report_number <= 3; report_number++)
	{
		String report_path;
		File report_file = crashlog::create_report_file(crash_folder, stamp, &path_buffer, &report_path)!!;
		(void)report_file.close();
		String expected_path = report_number == 1
			? string::tformat("%s.txt", expected_name_start)
			: string::tformat("%s_%d.txt", expected_name_start, report_number);
		assert(report_path == expected_path, "report %d is %s", report_number, report_path);
		assert(file::exists(report_path));
	}
}

fn void the_report_names_the_program_and_what_crashed() => @pool()
{
	DString report;
	report.init(tmem);
	UtcDateTime stamp = crashlog::date_time_from_seconds(1_709_164_800 + 3_723);
	crashlog::write_report_text(&report, { .kind = "Crash", .what = "Segmentation fault at address 0x10" }, stamp)!!;

	String expected_start = string::tformat(
		"%s crash report\n"
		"Attach this file to your bug report (GitHub issue or Discord).\n\n"
		"Version:  %s (%s build)\n"
		"Program:  program\n",
		version::RANDOMIZER_NAME, version::RELEASE_VERSION, crashlog::BUILD_MODE_NAME);
	String text = report.str_view();
	assert(text.starts_with(expected_start), "report starts:\n%s", text);
	assert(text.contains("\nTime:     2024-02-29 01:02:03 UTC\n\nCrash: Segmentation fault at address 0x10\n\nWhere:\n"),
	       "report:\n%s", text);
	$if env::COMPILER_SAFE_MODE && env::COMPILER_OPT_LEVEL == O0:
		// `c3c test` builds in safe mode without optimization
		assert(crashlog::BUILD_MODE_NAME == "Debug");
	$else
		// why: an optimized run (`c3c test -O3`) names its mode as the release builds do; a plain runtime check would
		// be a constant that is always false there, which the compiler refuses
		assert(crashlog::BUILD_MODE_NAME == (env::COMPILER_SAFE_MODE ? "ReleaseSafe" : "ReleaseFast"));
	$endif
}

fn void a_panic_report_says_where_c3_found_it() => @pool()
{
	DString report;
	report.init(tmem);
	UtcDateTime stamp = crashlog::date_time_from_seconds(0);
	crashlog::write_report_text(&report, { .kind = "Panic", .what = "index out of bounds", .source_file = "src/a.c3",
	                                       .function_name = "goggles.a.f", .line = 12 }, stamp)!!;
	assert(report.str_view().contains("\nPanic: index out of bounds\n\nAt:       src/a.c3:12, in goggles.a.f\n\nWhere:\n"),
	       "report:\n%s", report.str_view());
}
