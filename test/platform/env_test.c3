// Tests for goggles::platform::env (src/platform/env.c3). Zig's Env.zig had no tests of its own; these check the
// behaviour its callers rely on (empty values count as missing, the fallbacks, Windows' case-blind names).
module goggles::tests::platform::env;
import goggles::platform::env, goggles::platform::host, goggles::core::fs, std::os::env;

fn void missing_and_empty_variables_are_not_set() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("EMPTY", "");
	variables.set("FULL", "value");
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "app" };

	assert(@catch(environment.get("MISSING")) == env::NOT_SET);
	assert(@catch(environment.get("EMPTY")) == env::NOT_SET);
	// The set itself still holds the empty value, as Zig's map did.
	assert(variables.get("EMPTY")!! == "");
	assert(environment.get("FULL")!! == "value");
	assert(variables.count() == 2);
}

fn void a_second_value_replaces_the_first() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("NAME", "first");
	variables.set("NAME", "second");
	assert(variables.get("NAME")!! == "second");
	assert(variables.count() == 1);
}

fn void names_ignore_case_only_on_windows() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("Path", "C:\\bin");
	$if host::HOST_SYSTEM == WINDOWS:
		assert(variables.get("PATH")!! == "C:\\bin");
		assert(variables.get("path")!! == "C:\\bin");
		variables.set("PATH", "D:\\bin");
		assert(variables.count() == 1);
		assert(variables.get("Path")!! == "D:\\bin");
	$else
		assert(@catch(variables.get("PATH")) == env::NOT_SET);
		variables.set("PATH", "/bin");
		assert(variables.count() == 2);
		assert(variables.get("Path")!! == "C:\\bin");
	$endif
}

fn void home_prefers_user_profile_on_windows_then_home_then_dot() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "" };
	assert(environment.home() == ".");

	variables.set("HOME", "/home/link");
	assert(environment.home() == "/home/link");

	variables.set("USERPROFILE", "C:\\Users\\Link");
	$if host::HOST_SYSTEM == WINDOWS:
		assert(environment.home() == "C:\\Users\\Link");
		// An empty USERPROFILE counts as missing.
		variables.set("USERPROFILE", "");
		assert(environment.home() == "/home/link");
	$else
		assert(environment.home() == "/home/link");
	$endif
}

fn void folders_come_from_their_variable_when_set() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("LOCALAPPDATA", "L");
	variables.set("APPDATA", "R");
	variables.set("XDG_DATA_HOME", "D");
	variables.set("XDG_CONFIG_HOME", "C");
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "" };
	@pool()
	{
		assert(environment.local_app_data(tmem) == "L");
		assert(environment.roaming_app_data(tmem) == "R");
		assert(environment.xdg_data(tmem) == "D");
		assert(environment.xdg_config(tmem) == "C");
	};
}

fn void folders_fall_back_to_the_home_folder() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	variables.set("HOME", "h");
	variables.set("USERPROFILE", "h");
	// Empty variables count as missing, so the fallback is used.
	variables.set("LOCALAPPDATA", "");
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "" };
	@pool()
	{
		assert(environment.local_app_data(tmem) == fs::join(tmem, "h", "AppData", "Local"));
		assert(environment.roaming_app_data(tmem) == fs::join(tmem, "h", "AppData", "Roaming"));
		assert(environment.xdg_data(tmem) == fs::join(tmem, "h", ".local", "share"));
		assert(environment.xdg_config(tmem) == fs::join(tmem, "h", ".config"));
	};
}

fn void folders_fall_back_to_the_current_folder_without_a_home() @test
{
	EnvironmentVariables variables;
	variables.init(mem);
	defer variables.free();
	ProgramEnvironment environment = { .variables = &variables, .app_dir = "" };
	@pool()
	{
		assert(environment.xdg_config(tmem) == fs::join(tmem, ".", ".config"));
	};
}

fn void the_process_environment_is_read() @test
{
	EnvironmentVariables variables = env::process_environment_variables(mem);
	defer variables.free();
	assert(variables.count() > 0);
	// Every system the program runs on starts it with a PATH (Windows spells it "Path").
	String path = variables.get("PATH")!!;
	assert(path.len > 0);
	// The process's own variables, read the C3 way, agree.
	@pool()
	{
		assert(path == std::os::env::tget_var("PATH")!!);
	};
}

fn void utf16_becomes_utf8_keeping_unpaired_surrogates() @test
{
	@pool()
	{
		assert(env::wtf16_to_wtf8(tmem, {}) == "");
		assert(env::wtf16_to_wtf8(tmem, { 'A', 'b' }) == "Ab");
		// é, €, and U+1F600 written as a surrogate pair.
		assert(env::wtf16_to_wtf8(tmem, { 0xE9, 0x20AC, 0xD83D, 0xDE00 }) == "é€\U0001F600");
		// An unpaired high and low surrogate each become their own 3 bytes (WTF-8).
		char[] expected = { 0xED, 0xA0, 0xBD, 'x', 0xED, 0xB8, 0x80 };
		assert(mem::equals((char[])env::wtf16_to_wtf8(tmem, { 0xD83D, 'x', 0xDE00 }), expected));
	};
}

fn void the_builtin_env_module_is_still_reachable() @test
{
	// A file importing goggles::platform::env can still ask C3's compile-time module.
	assert(std::core::env::WIN32 == (host::HOST_SYSTEM == WINDOWS));
}
