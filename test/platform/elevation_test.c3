// Tests for goggles::platform::elevation (src/platform/elevation*.c3): the three tests of Zig's elevation.zig, same
// cases and expectations, the Zig reference's texts for more programs and arguments (updater_zig_values.c3), and the
// folder write check on a temporary folder.
//
// Nothing here asks for administrator rights: run_with_administrator_rights (the UAC / password prompt) is never
// called, only the texts it would pass are checked.
module goggles::tests::platform::elevation;
import goggles::platform::elevation, goggles::tests::platform::updater_zig_values;
import goggles::core::fs;
import std::io, std::os, std::time;

fn void windows_parameters_are_quoted() @test => @pool()
{
	DString parameters = elevation::windows_parameters(tmem, { "--install-only", "--pretend-version", "0.8.0" });
	assert(parameters.str_view() == `"--install-only" "--pretend-version" "0.8.0"`);
}

fn void the_macos_prompt_script_quotes_the_path() @test => @pool()
{
	DString script = elevation::macos_administrator_script(tmem, `/Applications/Goggles "Rando"/goggles_launcher`,
		{ "--install-only" });
	assert(script.str_view() == `do shell script (quoted form of "/Applications/Goggles \"Rando\"/goggles_launcher") & " " & (quoted form of "--install-only") with administrator privileges`);
}

fn void the_sudo_command_quotes_the_path() @test => @pool()
{
	DString command = elevation::manual_administrator_command(tmem, "/opt/it's here/goggles_launcher", { "--install-only" });
	assert(command.str_view() == `sudo '/opt/it'\''s here/goggles_launcher' '--install-only'`);
}

<* The arguments the harness joined with \x1f ("" is no argument at all only when nothing was joined). *>
fn String[] split_arguments(String joined, bool has_arguments) @local
{
	if (!has_arguments) return {};
	return joined.tsplit("\x1f");
}

fn void every_text_matches_zig() @test
{
	foreach (index, zig_case : updater_zig_values::QUOTE_CASES)
	{
		@pool()
		{
			// why: the harness's one case without arguments is "/x"; "" with an argument is the empty argument
			String[] arguments = split_arguments(zig_case.arguments, zig_case.program != "/x");
			assert(elevation::windows_parameters(tmem, arguments).str_view() == zig_case.windows_parameters);
			assert(elevation::macos_administrator_script(tmem, zig_case.program, arguments).str_view() == zig_case.macos_script);
			assert(elevation::manual_administrator_command(tmem, zig_case.program, arguments).str_view() == zig_case.sudo_command);
			assert(elevation::manual_command_text(tmem, zig_case.program, arguments).str_view() == zig_case.manual_text);
		};
	}
}

fn void a_folder_of_one_s_own_is_writable() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root, string::tformat("goggles_elevation_test_%d", (long)time::now()));
	fs::make_path(folder)!!;
	defer (void)fs::delete_tree(folder);
	assert(elevation::folder_write_access(folder) == WRITABLE);
	// the probe file is gone again
	assert(fs::list_dir(tmem, folder)!!.len == 0);
	// a folder that isn't there: asking for rights won't help, the install reports it (Zig: "anything else")
	assert(elevation::folder_write_access(fs::join(tmem, folder, "missing")) == WRITABLE);
}
