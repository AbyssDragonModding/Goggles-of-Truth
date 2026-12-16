// Tests for goggles::ui::search_picker (src/ui/search_picker.c3). Zig's SearchPicker.zig has no tests; these run the
// picker's pure parts (which rows a search leaves, which row is selected, Up/Down, Enter, where the popup opens)
// against values a throwaway Zig program made from the frozen reference (test/ui/search_picker_zig_values.c3), and
// the picker's model (pick, select, clear, typed text, what the field shows) without a window: nothing here calls
// Raven.
module goggles::tests::ui::search_picker;
import std::collections::list, raven, goggles::ui::search_picker, goggles::tests::ui::search_picker_zig_values;

fn String visible_rows_text(usz[] visible) @local
{
	DString text = dstring::temp();
	foreach (index, source : visible)
	{
		if (index > 0) text.append_char(',');
		if (source == search_picker::NONE_ROW)
		{
			text.append_char('N');
		}
		else
		{
			text.appendf("%d", source);
		}
	}
	return text.str_view();
}

fn void refilter_matches_zig() @test => @pool()
{
	List{usz} visible;
	visible.init(tmem);
	foreach (test_case : search_picker_zig_values::ZIG_REFILTER_CASES)
	{
		search_picker::collect_visible_rows(&visible, &search_picker_zig_values::LABELS, test_case.has_none_row,
			test_case.filter);
		usz chosen = test_case.chosen < 0 ? search_picker::NOTHING_CHOSEN : (usz)test_case.chosen;
		CInt row = search_picker::row_to_select(visible.array_view(), chosen, test_case.typed.len == 0,
			test_case.filter);
		String shown = visible_rows_text(visible.array_view());
		assert(shown == test_case.visible, "filter '%s' none %s: rows %s, Zig %s", test_case.filter,
			test_case.has_none_row, shown, test_case.visible);
		assert(row == test_case.selected_row, "filter '%s' none %s chosen %d typed '%s': row %d, Zig %d",
			test_case.filter, test_case.has_none_row, test_case.chosen, test_case.typed, row, test_case.selected_row);
	}
}

fn void arrow_keys_match_zig() @test
{
	foreach (test_case : search_picker_zig_values::ZIG_ARROW_CASES)
	{
		CInt row = search_picker::row_after_arrow_key(test_case.row, test_case.count, test_case.down);
		assert(row == test_case.row_after, "row %d of %d down %s: %d, Zig %d", test_case.row, test_case.count,
			test_case.down, row, test_case.row_after);
	}
}

fn void enter_matches_zig() @test
{
	foreach (test_case : search_picker_zig_values::ZIG_ENTER_CASES)
	{
		EnterChoice choice = search_picker::enter_choice(test_case.selected_row, test_case.row_count, test_case.editable,
			test_case.text);
		assert(choice.ordinal == test_case.what, "row %d of %d editable %s text '%s': %s, Zig %d",
			test_case.selected_row, test_case.row_count, test_case.editable, test_case.text, choice, test_case.what);
	}
}

fn void popup_placement_matches_zig() @test
{
	foreach (test_case : search_picker_zig_values::ZIG_PLACEMENT_CASES)
	{
		PopupPlacement placement = search_picker::popup_placement(test_case.field_y, test_case.field_height,
			test_case.popup_height, test_case.window_height);
		assert(placement.opens_above == test_case.opens_above && placement.y == test_case.y,
			"field %f+%f popup %f window %f: above %s y %f, Zig %s %f", test_case.field_y, test_case.field_height,
			test_case.popup_height, test_case.window_height, placement.opens_above, placement.y,
			test_case.opens_above, test_case.y);
	}
}

fn void contains_ignore_case_is_ascii_only() @test
{
	assert(search_picker::contains_ignore_case("Hylian Shield", "SHIELD"));
	assert(search_picker::contains_ignore_case("Hylian Shield", ""));
	assert(!search_picker::contains_ignore_case("", "a"));
	assert(!search_picker::contains_ignore_case("Shield", "Shields"));
	// "ö" and "Ö" differ outside ASCII, so they don't match each other (as Zig's std.ascii)
	assert(!search_picker::contains_ignore_case("K\xc3\xb6kiri", "\xc3\x96"));
	assert(search_picker::contains_ignore_case("K\xc3\xb6kiri", "\xc3\xb6"));
}

const ZString[*] PICKER_LABELS @local = { "Kokiri Sword", "Deku Shield", "Hylian Shield" };
const String[*] PICKER_VALUES @local = { "kokiri_sword", "deku_shield", "hylian_shield" };

fn SearchPicker new_picker(ZString none_label, bool editable) @local
{
	SearchPicker picker;
	picker.init(mem, (Widget)raven::INVALID_ID, (Label)raven::INVALID_ID, "Pick an item...", none_label, editable);
	picker.labels = &PICKER_LABELS;
	picker.values = &PICKER_VALUES;
	return picker;
}

fn void picker_model_starts_with_nothing() @test
{
	SearchPicker picker = new_picker(null, false);
	defer picker.free();
	assert(picker.chosen_index() == search_picker::NOTHING_CHOSEN);
	assert(@catch(picker.selected()) == search_picker::NOTHING_PICKED);
	assert(picker.typed_text() == "");
	FieldView view = picker.field_view();
	assert(view.is_placeholder && view.text.str_view() == "Pick an item...");
}

fn void picker_model_finds_values_exactly() @test
{
	SearchPicker picker = new_picker(null, false);
	defer picker.free();
	assert(picker.index_of_value("deku_shield") == 1);
	assert(picker.index_of_value("Deku_Shield") == search_picker::NOTHING_CHOSEN);
	assert(picker.index_of_value("") == search_picker::NOTHING_CHOSEN);
}

fn void picker_model_shows_choice_typed_none_placeholder() @test
{
	SearchPicker picker = new_picker("(none)", true);
	defer picker.free();
	// the none row stands in for the placeholder when the picker has one
	FieldView view = picker.field_view();
	assert(!view.is_placeholder && view.text.str_view() == "(none)");

	picker.set_choice(2, "");
	assert(picker.selected()!! == "hylian_shield");
	view = picker.field_view();
	assert(!view.is_placeholder && view.text.str_view() == "Hylian Shield");

	// a typed text (Enter in an editable picker) is kept as typed, and read back trimmed
	picker.set_choice(search_picker::NOTHING_CHOSEN, " \tNavi's Hat ");
	assert(@catch(picker.selected()) == search_picker::NOTHING_PICKED);
	assert(picker.typed_text() == "Navi's Hat");
	view = picker.field_view();
	assert(!view.is_placeholder && view.text.str_view() == " \tNavi's Hat ");

	// picking a row drops the typed text
	picker.set_choice(0, "");
	assert(picker.typed_text() == "");
	assert(picker.field_view().text.str_view() == "Kokiri Sword");
}

fn void refilter_selects_none_row_only_without_typed_text() @test => @pool()
{
	List{usz} visible;
	visible.init(tmem);
	search_picker::collect_visible_rows(&visible, &PICKER_LABELS, true, "");
	assert(visible_rows_text(visible.array_view()) == "N,0,1,2");
	assert(search_picker::row_to_select(visible.array_view(), search_picker::NOTHING_CHOSEN, true, "") == 0);
	assert(search_picker::row_to_select(visible.array_view(), search_picker::NOTHING_CHOSEN, false, "") == -1);
	assert(search_picker::row_to_select(visible.array_view(), 2, true, "") == 3);
}
