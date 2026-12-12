// Tests for goggles::ui::auto_detect_box (src/ui/auto_detect_box.c3). Zig's AutoDetectBox.zig has no tests; the rows
// here are what the frozen Zig rowText (0.8.9) gives for the same folders. `show`, `selected_row` and `close` need a
// Raven window and aren't run here.
module goggles::tests::ui::auto_detect_box;
import goggles::ui::auto_detect_box, goggles::platform::modsfolders;

fn void assert_row(FoundModsFolder found, String expected) @local
{
	ZString row = auto_detect_box::row_text(mem, found);
	defer free(row);
	assert(row.str_view() == expected, "row_text: got '%s', want '%s'", row, expected);
}

fn void row_text_leaves_out_unknown_parts() @test
{
	assert_row({ .launcher = LONGSHOT_STABLE, .mods_folder = "C:\\Users\\x\\mods" }, "Longshot  \u00B7  C:\\Users\\x\\mods");
	assert_row({ .launcher = TRIFORCE, .version = "v3.2.0", .mods_folder = "D:\\tf\\mods" },
		"Triforce  \u00B7  v3.2.0  \u00B7  D:\\tf\\mods");
	assert_row({ .launcher = LICHII, .profile = "Default", .mods_folder = "/home/x/mods" },
		"Lichii  \u00B7  profile Default  \u00B7  /home/x/mods");
}

fn void row_text_puts_profile_before_version() @test
{
	assert_row({ .launcher = LONGSHOT_NIGHTLY, .profile = "Default", .version = "nightly-978-dae49479",
		.mods_folder = "C:\\Users\\x\\mods" },
		"Longshot (Nightly)  \u00B7  profile Default  \u00B7  nightly-978-dae49479  \u00B7  C:\\Users\\x\\mods");
	assert_row({ .launcher = FRITCHII, .version = "Fritchii v5.8.4", .mods_folder = "C:\\Users\\x\\mods",
		.game_file = "C:\\game.nup" },
		"Fritchii  \u00B7  Fritchii v5.8.4  \u00B7  C:\\Users\\x\\mods");
}

fn void auto_detect_page_names_the_list_and_actions() @test
{
	String xml = auto_detect_box::AUTO_DETECT_XML;
	assert(xml.contains("Name=\"auto_detect_list\""));
	assert(xml.contains(auto_detect_box::USE_ACTION.str_view()));
	assert(xml.contains(auto_detect_box::CANCEL_ACTION.str_view()));
}
