// The tests of Zig's src/ui/pagecheck.zig: each runs one check of goggles::ui::pagecheck (src/ui/pagecheck.c3) over
// the pages in src/ui/pages, which print what doesn't match. Plus checks that the checks do catch a page that drifted.
module goggles::tests::ui::pagecheck_test;
import goggles::ui::pagecheck;

fn void every_settings_row_in_the_pages_matches_the_setting_table() @test
{
	pagecheck::check_setting_rows()!!;
}

fn void the_exefs_change_badge_is_declared_in_widgets_xml() @test
{
	assert(pagecheck::exefs_badge_is_declared());
}

fn void no_page_still_has_a_generated_part_marker() @test
{
	pagecheck::check_no_generated_part_markers()!!;
}

fn void every_item_tracker_entry_has_its_icon_in_checklist_xml() @test
{
	pagecheck::check_tracker_icons()!!;
}

fn void the_auto_detect_box_and_button_have_the_names_and_actions_the_window_binds() @test
{
	pagecheck::check_auto_detect_names()!!;
}

fn void the_overlay_key_pickers_list_the_hotkey_names_never_insert_or_esc() @test
{
	pagecheck::check_overlay_key_pickers()!!;
}

fn void the_tunic_blend_mode_box_lists_the_blend_mode_labels() @test
{
	pagecheck::check_tunic_blend_mode_box()!!;
}

fn void every_cosmetic_color_option_has_its_row_with_its_label_tip_and_game_color() @test
{
	pagecheck::check_cosmetic_color_rows()!!;
}

fn void the_helpers_find_what_the_checks_rely_on() @test => @pool()
{
	// written as the pages write attribute values
	assert(pagecheck::escaped_attribute("a & b <c> \"d\"\ne") == "a &amp; b &lt;c&gt; &quot;d&quot;&#10;e");
	// a name written once is found in its page; one written nowhere or more than once is a mismatch
	Found found = pagecheck::find_once("Name=\"cl_icon_size\"")!!;
	assert(found.file == "checklist.xml" && found.page[found.at..].starts_with("Name=\"cl_icon_size\""));
	assert(@catch(pagecheck::find_once("Name=\"no_such_widget_anywhere\"")) == pagecheck::PAGE_MISMATCH);
	assert(@catch(pagecheck::find_once("<HBox")) == pagecheck::PAGE_MISMATCH);
}
