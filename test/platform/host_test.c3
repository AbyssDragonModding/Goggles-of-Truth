// Tests for goggles::platform::host (src/platform/host.c3).
module goggles::tests::platform::host @test;
import goggles::platform::host;

fn void the_separator_matches_the_drive_prefix_rule()
{
	// Zig test "the separator matches the drive prefix rule"
	assert(host::PATHS_HAVE_DRIVE_PREFIX == (host::NATIVE_PATH_SEPARATOR == '\\'));
}

fn void the_host_system_matches_the_compile_target()
{
	$switch host::HOST_SYSTEM:
		$case WINDOWS:
			assert(env::WIN32);
			assert(host::FOLDER_OPENER_COMMAND == "explorer");
			assert((String)host::PROGRAM_FILE_PATTERNS.str_view() == "*.exe");
		$case MACOS:
			assert(env::DARWIN);
			assert(host::FOLDER_OPENER_COMMAND == "open");
			assert((String)host::PROGRAM_FILE_PATTERNS.str_view() == "*.app");
		$case OTHER_UNIX:
			assert(!env::WIN32 && !env::DARWIN);
			assert(host::FOLDER_OPENER_COMMAND == "xdg-open");
			assert((String)host::PROGRAM_FILE_PATTERNS.str_view() == "*");
	$endswitch
	assert(host::FILE_NAMES_IGNORE_CASE == (host::HOST_SYSTEM != OTHER_UNIX));
	assert(host::RUNS_FROM_APP_BUNDLE == (host::HOST_SYSTEM == MACOS));
}
