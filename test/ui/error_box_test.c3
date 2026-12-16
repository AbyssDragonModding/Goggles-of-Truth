// Tests for goggles::ui::error_box (src/ui/error_box.c3). Zig's ErrorBox.zig has no tests; the texts here are what the
// frozen Zig ErrorBoxView.fromContext and plainText (0.8.9) give for the same errors. `show`, `on_ok` and
// `on_copy_details` need a Raven window and aren't run here.
module goggles::tests::ui::error_box;
import goggles::ui::error_box, goggles::core::error_context, goggles::core::error_messages, std::io;
import goggles::tests::zig_release_text;

// named as the Zig errors, so they match the same explanations (error_messages matches by name)
excuse NOT_A_GAME, SOMETHING_UNKNOWN_XYZ;

fn ErrorContext app_context(fault failure, String detail) @local
{
	return { .failure = failure, .file = "ui/App.zig", .line = 1516, .component = "Seed generation", .detail = detail };
}

fn void plain_text_without_detail_matches_zig() @test
{
	ErrorBoxView view = error_box::error_box_view(mem, "Generation failed", app_context(io::FILE_NOT_FOUND, ""),
		error_box::log_written("C:\\app\\logs\\errors.log"));
	defer view.free(mem);
	DString text = view.plain_text(mem);
	defer text.free();
	// the Zig reference's text, with this release's version (zig_release_text)
	String expected = zig_release_text::for_this_release("Generation failed\n\nA file or folder the randomizer needs wasn't found.\n\nWhat you can try:\n"
		"Check the game file and output folder on the General Settings tab: choose them again with Browse if they were "
		"moved, renamed or deleted.\n\nError: FileNotFound\nPart of the randomizer: Seed generation\n"
		"Where in the code: ui/App.zig:1516\nVersion: 0.8.9\nError log: C:\\app\\logs\\errors.log\n");
	assert(text.str_view() == expected, "plain text:\n%s", text);
}

fn void view_names_the_error_the_zig_way() @test
{
	ErrorBoxView view = error_box::error_box_view(mem, "Generation failed", app_context(NOT_A_GAME, ""),
		error_box::LOG_NOT_WRITTEN);
	defer view.free(mem);
	assert(view.error_name.str_view() == "NotAGame");
	assert(view.what_happened.str_view() == "The game files aren't what the randomizer expects.");
	assert(view.location.str_view() == "ui/App.zig:1516");
	assert(view.log_path.str_view() == error_box::LOG_NOT_WRITTEN_TEXT);

	ErrorBoxView unknown = error_box::error_box_view(mem, "x", app_context(SOMETHING_UNKNOWN_XYZ, ""), error_box::LOG_NOT_WRITTEN);
	defer unknown.free(mem);
	assert(unknown.error_name.str_view() == "SomethingUnknownXyz");
	assert(unknown.what_happened.str_view() == error_messages::UNKNOWN_ERROR_MESSAGE.what_happened);
}

fn void detail_is_trimmed_and_cut() @test
{
	ErrorBoxView spaces = error_box::error_box_view(mem, "t", app_context(NOT_A_GAME, "  \t\r\n "), error_box::LOG_NOT_WRITTEN);
	defer spaces.free(mem);
	assert(spaces.detail.len() == 0);
	DString spaces_text = spaces.plain_text(mem);
	defer spaces_text.free();
	assert(!spaces_text.str_view().contains("What the randomizer said"));

	ErrorBoxView path = error_box::error_box_view(mem, "t", app_context(NOT_A_GAME, "  The path C:\\x couldn't be written.\r\n"),
		error_box::LOG_NOT_WRITTEN);
	defer path.free(mem);
	assert(path.detail.str_view() == "The path C:\\x couldn't be written.");
	DString path_text = path.plain_text(mem);
	defer path_text.free();
	assert(path_text.str_view().contains("\nWhat the randomizer said:\nThe path C:\\x couldn't be written.\n\nError: NotAGame\n"));

	// 2500 digits and 3 spaces: cut at 2000 bytes (the trailing spaces go with the cut part)
	DString long_detail;
	long_detail.init(mem);
	defer long_detail.free();
	for (int i = 0; i < 250; i++) long_detail.append("0123456789");
	long_detail.append("   ");
	ErrorBoxView cut = error_box::error_box_view(mem, "t", app_context(NOT_A_GAME, long_detail.str_view()), error_box::LOG_NOT_WRITTEN);
	defer cut.free(mem);
	assert((usz)cut.detail.len() == error_box::MAX_DETAIL_LENGTH);
	assert(cut.detail.str_view() == long_detail.str_view()[:2000]);
}

fn void error_box_page_names_every_text() @test
{
	String xml = error_box::ERROR_BOX_XML;
	foreach (name : (String[*]){ "error_box_title", "error_box_what_happened", "error_box_what_to_try", "error_box_detail_row",
		"error_box_detail", "error_box_error_name", "error_box_component", "error_box_location", "error_box_log_path" })
	{
		assert(xml.contains(string::tformat("Name=\"%s\"", name)), "error_box.xml has no %s", name);
	}
	assert(xml.contains(string::tformat("OnClicked=\"%s\"", error_box::OK_ACTION)));
	assert(xml.contains(string::tformat("OnClicked=\"%s\"", error_box::COPY_ACTION)));
}
