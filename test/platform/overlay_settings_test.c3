// Tests for goggles::platform::overlay_settings (src/platform/overlay_settings.c3).
//
// The first two tests are the Zig module's own tests (same cases, same expectations). The others compare against what
// the frozen Zig src/platform/OverlaySettings.zig (release 0.8.9, Zig 0.17.1) produced, printed by a throwaway Zig
// program into overlay_settings_zig_values.c3: the settings read from 38 overlay_settings.toml texts, the files written
// for 15 settings (byte for byte), 162 key choices, and Zig's float printing (`{d:.2}`, `{d}`) on chosen values and on
// strided runs of f32 bit patterns. Nothing here touches the user's real overlay_settings.toml: only texts in memory.
module goggles::tests::platform::overlay_settings;
import goggles::platform::overlay_settings, goggles::tests::platform::overlay_settings_zig_values;
import std::hash::sha256;

fn OverlaySettings settings_of(ZigSettings zig) @local
{
	return {
		.show_checks_window = zig.show_checks_window,
		.show_items_window = zig.show_items_window,
		// not in the Zig reference (0.9.0): shown, as Zig's Items window showed the notes
		.show_notes_window = true,
		.hotkey_index = zig.hotkey_index,
		.menu_hotkey_index = zig.menu_hotkey_index,
		.icon_size = bitcast(zig.icon_size_bits, float),
		.window_opacity = bitcast(zig.window_opacity_bits, float),
		.visible_at_start = zig.visible_at_start,
		.windows_leave_game = zig.windows_leave_game,
		// not in the Zig reference (0.9.0): the default, which isn't written, as Zig's map had no such setting
		.map_icon_scale = overlay_settings::DEFAULT_MAP_ICON_SCALE,
		// not in the Zig reference (0.9.2): the radial menu off, its keys and buttons the defaults (not written)
		.radial_gear_key_index = overlay_settings::DEFAULT_RADIAL_GEAR_KEY_INDEX,
		.radial_items_key_index = overlay_settings::DEFAULT_RADIAL_ITEMS_KEY_INDEX,
		.radial_pad_hold_index = overlay_settings::DEFAULT_RADIAL_PAD_HOLD_INDEX,
		.radial_pad_gear_index = overlay_settings::DEFAULT_RADIAL_PAD_GEAR_INDEX,
		.radial_pad_items_index = overlay_settings::DEFAULT_RADIAL_PAD_ITEMS_INDEX,
	};
}

fn bool same_settings(OverlaySettings settings, ZigSettings zig) @local
{
	return settings.show_checks_window == zig.show_checks_window
		&& settings.show_items_window == zig.show_items_window
		&& settings.show_notes_window
		&& settings.hotkey_index == zig.hotkey_index
		&& settings.menu_hotkey_index == zig.menu_hotkey_index
		&& bitcast(settings.icon_size, uint) == zig.icon_size_bits
		&& bitcast(settings.window_opacity, uint) == zig.window_opacity_bits
		&& settings.visible_at_start == zig.visible_at_start
		&& settings.windows_leave_game == zig.windows_leave_game;
}

fn String hex_of(char[] bytes) @local
{
	DString text;
	text.tinit();
	foreach (b : bytes) text.appendf("%02x", b);
	return text.str_view();
}

fn bool is_fault(fault actual, String refusal_name) @local
{
	switch (refusal_name)
	{
		case "OVERLAY_KEY_OPENS_LONGSHOT_MENU": return actual == overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU;
		case "OVERLAY_KEYS_THE_SAME": return actual == overlay_settings::OVERLAY_KEYS_THE_SAME;
		case "OVERLAY_KEY_UNKNOWN": return actual == overlay_settings::OVERLAY_KEY_UNKNOWN;
		default: return false;
	}
}

<*
 The Hide window headers switch: off by default and then not written (old files, and files without it, read as
 before), written once on, read back, and a value that isn't true or false keeps the default.
*>
fn void the_hide_window_headers_switch_is_off_by_default_and_written_only_when_on() @test => @pool()
{
	assert(!overlay_settings::DEFAULTS.hide_window_headers);
	DString default_text = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!default_text.str_view().contains("hide_window_headers"));
	assert(!overlay_settings::from_text(tmem, default_text.str_view()).hide_window_headers);
	OverlaySettings hidden = overlay_settings::DEFAULTS;
	hidden.hide_window_headers = true;
	DString hidden_text = hidden.to_text(tmem);
	assert(hidden_text.str_view().contains("hide_window_headers = true\n"));
	OverlaySettings read_back = overlay_settings::from_text(tmem, hidden_text.str_view());
	assert(read_back.hide_window_headers);
	// the other settings are untouched by it
	read_back.hide_window_headers = false;
	assert(read_back.to_text(tmem).str_view() == default_text.str_view());
	assert(overlay_settings::from_text(tmem, "[overlay]\nhide_window_headers = true\n").hide_window_headers);
	assert(!overlay_settings::from_text(tmem, "[overlay]\nhide_window_headers = false\n").hide_window_headers);
	assert(!overlay_settings::from_text(tmem, "[overlay]\nhide_window_headers = \"yes\"\n").hide_window_headers);
}

<*
 The Lock windows switch: off by default and then not written, written once on, read back, apart from Hide window
 headers (each on its own).
*>
fn void the_lock_windows_switch_is_off_by_default_and_written_only_when_on() @test => @pool()
{
	assert(!overlay_settings::DEFAULTS.lock_windows);
	DString default_text = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!default_text.str_view().contains("lock_windows"));
	OverlaySettings locked = overlay_settings::DEFAULTS;
	locked.lock_windows = true;
	DString locked_text = locked.to_text(tmem);
	assert(locked_text.str_view().contains("lock_windows = true\n"));
	OverlaySettings read_back = overlay_settings::from_text(tmem, locked_text.str_view());
	assert(read_back.lock_windows && !read_back.hide_window_headers);
	read_back.lock_windows = false;
	assert(read_back.to_text(tmem).str_view() == default_text.str_view());
	assert(!overlay_settings::from_text(tmem, "[overlay]\nhide_window_headers = true\n").lock_windows);
	assert(!overlay_settings::from_text(tmem, "[overlay]\nlock_windows = \"yes\"\n").lock_windows);
}

<*
 The equipment radial menu's switch: off by default and then not written; on, written and read back. Its keys and
 buttons have defaults (Page Up / Page Down, Left Trigger + D-pad Up / Down), are written only when changed, and
 a broken value keeps the default.
*>
fn void the_radial_menu_switch_is_off_by_default_and_written_only_when_on() @test => @pool()
{
	assert(!overlay_settings::DEFAULTS.radial_menu_enabled);
	assert(overlay_settings::HOTKEY_NAMES[overlay_settings::DEFAULTS.radial_gear_key_index].str_view() == "Page Up");
	assert(overlay_settings::HOTKEY_NAMES[overlay_settings::DEFAULTS.radial_items_key_index].str_view() == "Page Down");
	assert(overlay_settings::PAD_BUTTON_NAMES[overlay_settings::DEFAULTS.radial_pad_hold_index].str_view() == "Left Trigger");
	assert(overlay_settings::PAD_BUTTON_NAMES[overlay_settings::DEFAULTS.radial_pad_gear_index].str_view() == "D-pad Up");
	assert(overlay_settings::PAD_BUTTON_NAMES[overlay_settings::DEFAULTS.radial_pad_items_index].str_view() == "D-pad Down");
	DString default_text = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!default_text.str_view().contains("radial"));
	OverlaySettings radial = overlay_settings::DEFAULTS;
	radial.radial_menu_enabled = true;
	DString radial_text = radial.to_text(tmem);
	assert(radial_text.str_view().contains("radial_menu = true\n"));
	assert(!radial_text.str_view().contains("radial_gear_key"));
	OverlaySettings read_back = overlay_settings::from_text(tmem, radial_text.str_view());
	assert(read_back.radial_menu_enabled && !read_back.lock_windows);
	read_back.radial_menu_enabled = false;
	assert(read_back.to_text(tmem).str_view() == default_text.str_view());
	assert(!overlay_settings::from_text(tmem, "[overlay]\nradial_menu = \"yes\"\n").radial_menu_enabled);
}

fn void the_radial_menu_keys_and_buttons_are_written_when_changed_and_read_back() @test => @pool()
{
	OverlaySettings changed = overlay_settings::DEFAULTS;
	changed.radial_gear_key_index = overlay_settings::hotkey_index_of("F5")!!;
	changed.radial_items_key_index = overlay_settings::hotkey_index_of("F6")!!;
	changed.radial_pad_hold_index = overlay_settings::pad_button_index_of("Right Bumper")!!;
	changed.radial_pad_gear_index = overlay_settings::pad_button_index_of("Y")!!;
	changed.radial_pad_items_index = overlay_settings::pad_button_index_of("X")!!;
	DString text = changed.to_text(tmem);
	assert(text.str_view().contains("radial_gear_key = \"F5\"\n"));
	assert(text.str_view().contains("radial_items_key = \"F6\"\n"));
	assert(text.str_view().contains("radial_pad_hold = \"Right Bumper\"\n"));
	assert(text.str_view().contains("radial_pad_gear = \"Y\"\n"));
	assert(text.str_view().contains("radial_pad_items = \"X\"\n"));
	OverlaySettings read_back = overlay_settings::from_text(tmem, text.str_view());
	assert(read_back.radial_gear_key_index == changed.radial_gear_key_index);
	assert(read_back.radial_items_key_index == changed.radial_items_key_index);
	assert(read_back.radial_pad_hold_index == changed.radial_pad_hold_index);
	assert(read_back.radial_pad_gear_index == changed.radial_pad_gear_index);
	assert(read_back.radial_pad_items_index == changed.radial_pad_items_index);
	// names in any case; unknown names and Longshot's menu keys keep the defaults
	assert(overlay_settings::from_text(tmem, "[overlay]\nradial_pad_hold = \"left bumper\"\n").radial_pad_hold_index
		== overlay_settings::pad_button_index_of("Left Bumper")!!);
	OverlaySettings broken = overlay_settings::from_text(tmem,
		"[overlay]\nradial_gear_key = \"Insert\"\nradial_items_key = \"Q\"\nradial_pad_gear = \"Turbo\"\n");
	assert(broken.radial_gear_key_index == overlay_settings::DEFAULT_RADIAL_GEAR_KEY_INDEX);
	assert(broken.radial_items_key_index == overlay_settings::DEFAULT_RADIAL_ITEMS_KEY_INDEX);
	assert(broken.radial_pad_gear_index == overlay_settings::DEFAULT_RADIAL_PAD_GEAR_INDEX);
}

<* The radial menu's keys never share a key with the show/hide keys or each other; its buttons neither. *>
fn void the_radial_menu_keys_and_buttons_stay_apart() @test => @pool()
{
	// the trackers' key on Page Up (the gear's default): the gear's key moves to the first free key
	OverlaySettings settings = overlay_settings::from_text(tmem, "[overlay]\nhotkey = \"Page Up\"\n");
	assert(settings.hotkey_index == overlay_settings::hotkey_index_of("Page Up")!!);
	assert(settings.radial_gear_key_index != settings.hotkey_index);
	assert(settings.radial_gear_key_index != settings.menu_hotkey_index);
	assert(settings.radial_gear_key_index != settings.radial_items_key_index);
	assert(settings.radial_gear_key_index == overlay_settings::hotkey_index_of("Home")!!);
	// both radial keys the same: the items' key goes back to its default
	OverlaySettings same = overlay_settings::from_text(tmem, "[overlay]\nradial_gear_key = \"F5\"\nradial_items_key = \"F5\"\n");
	assert(same.radial_gear_key_index == overlay_settings::hotkey_index_of("F5")!!);
	assert(same.radial_items_key_index == overlay_settings::DEFAULT_RADIAL_ITEMS_KEY_INDEX);
	// a direction button that is the held button: back to its default
	OverlaySettings buttons = overlay_settings::from_text(tmem, "[overlay]\nradial_pad_gear = \"Left Trigger\"\n");
	assert(buttons.radial_pad_gear_index == overlay_settings::DEFAULT_RADIAL_PAD_GEAR_INDEX);
	// the held button on D-pad Up: the gear's button can't keep its default, so it takes the first free one
	OverlaySettings held_up = overlay_settings::from_text(tmem, "[overlay]\nradial_pad_hold = \"D-pad Up\"\n");
	assert(held_up.radial_pad_hold_index == overlay_settings::pad_button_index_of("D-pad Up")!!);
	assert(held_up.radial_pad_gear_index == overlay_settings::pad_button_index_of("Left Trigger")!!);
	assert(held_up.radial_pad_items_index == overlay_settings::DEFAULT_RADIAL_PAD_ITEMS_INDEX);
	// the separation is the model's too: a show/hide key changed onto a radial key
	OverlaySettings moved = overlay_settings::DEFAULTS;
	moved.menu_hotkey_index = overlay_settings::DEFAULT_RADIAL_ITEMS_KEY_INDEX;
	moved.separate_radial_menu_bindings();
	assert(moved.radial_items_key_index != moved.menu_hotkey_index);
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void overlay_settings_are_read_back_as_they_were_written() @test
{
	@pool()
	{
		OverlaySettings changed = overlay_settings::DEFAULTS;
		changed.show_checks_window = false;
		changed.hotkey_index = 10;
		changed.menu_hotkey_index = 5;
		changed.icon_size = 48;
		changed.window_opacity = 0.5f;
		changed.visible_at_start = true;
		changed.windows_leave_game = false;
		DString text = changed.to_text(mem);
		defer text.free();
		OverlaySettings read_back = overlay_settings::from_text(tmem, text.str_view());
		assert(read_back.show_checks_window == false);
		assert(read_back.show_items_window == true);
		assert(read_back.hotkey_index == 10);
		assert(read_back.menu_hotkey_index == 5);
		assert(read_back.icon_size == 48);
		assert(read_back.window_opacity == 0.5f);
		assert(read_back.visible_at_start == true);
		assert(read_back.windows_leave_game == false);
		// a broken file gives the defaults
		OverlaySettings defaults = overlay_settings::from_text(tmem, "[overlay\nhotkey = ");
		assert(defaults.hotkey_index == overlay_settings::DEFAULT_HOTKEY_INDEX);
		assert(defaults.menu_hotkey_index == overlay_settings::DEFAULT_MENU_HOTKEY_INDEX);
	};
}

fn void the_overlays_keys_parsed_saved_and_kept_off_longshots_menu_keys() @test
{
	@pool()
	{
		// the defaults stay clear of Longshot's menu (Insert, Esc) and of each other
		assert(overlay_settings::HOTKEY_NAMES[overlay_settings::DEFAULT_HOTKEY_INDEX].str_view() == "Home");
		assert(overlay_settings::HOTKEY_NAMES[overlay_settings::DEFAULT_MENU_HOTKEY_INDEX].str_view() == "F9");
		foreach (name : overlay_settings::HOTKEY_NAMES)
		{
			usz other = overlay_settings::hotkey_index_of(name.str_view())!!;
			AcceptedHotkey? refused = overlay_settings::check_hotkey_choice("Insert", other);
			if (catch problem = refused)
			{
				assert(problem == overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU);
			}
			else
			{
				assert(false, "Insert was accepted");
			}
		}

		// parse: an old file with the bar on Insert gets the new default (F9); key names in any case
		OverlaySettings old_file = overlay_settings::from_text(tmem, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"Insert\"\n");
		assert(old_file.hotkey_name(TRACKERS).str_view() == "End");
		assert(old_file.hotkey_name(MENU).str_view() == "F9");
		assert(overlay_settings::names_longshot_menu_key(tmem, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"Insert\"\n"));
		assert(!overlay_settings::names_longshot_menu_key(tmem, "[overlay]\nhotkey = \"end\"\nmenu_hotkey = \"F9\"\n"));
		// Esc, a key that doesn't exist, and both keys the same are never taken from a file
		OverlaySettings hand_edited = overlay_settings::from_text(tmem, "[overlay]\nhotkey = \"Escape\"\nmenu_hotkey = \"Shift\"\n");
		assert(hand_edited.hotkey_index == overlay_settings::DEFAULT_HOTKEY_INDEX);
		assert(hand_edited.menu_hotkey_index == overlay_settings::DEFAULT_MENU_HOTKEY_INDEX);
		OverlaySettings same_twice = overlay_settings::from_text(tmem, "[overlay]\nhotkey = \"F5\"\nmenu_hotkey = \"F5\"\n");
		assert(same_twice.hotkey_name(TRACKERS).str_view() == "F5");
		assert(same_twice.hotkey_name(MENU).str_view() == "F9");
		OverlaySettings same_as_default = overlay_settings::from_text(tmem, "[overlay]\nhotkey = \"F9\"\nmenu_hotkey = \"F9\"\n");
		assert(same_as_default.hotkey_index != same_as_default.menu_hotkey_index);

		// the conflict check: Longshot's menu keys and the other key refused, Longshot's other keys warned about
		OverlaySettings settings = overlay_settings::DEFAULTS;
		assert(@catch(settings.with_hotkey(MENU, "Insert")) == overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU);
		assert(@catch(settings.with_hotkey(TRACKERS, "esc")) == overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU);
		assert(@catch(settings.with_hotkey(TRACKERS, "Escape")) == overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU);
		assert(@catch(settings.with_hotkey(MENU, "Home")) == overlay_settings::OVERLAY_KEYS_THE_SAME);
		assert(@catch(settings.with_hotkey(MENU, "Caps Lock")) == overlay_settings::OVERLAY_KEY_UNKNOWN);
		HotkeyChange with_f1 = settings.with_hotkey(MENU, "F1")!!;
		assert(with_f1.warning.len > 0);
		assert(with_f1.settings.hotkey_name(MENU).str_view() == "F1");
		HotkeyChange with_end = settings.with_hotkey(TRACKERS, "End")!!;
		assert(with_end.warning == "");

		// save: the chosen keys are written and read back, the other settings kept
		OverlaySettings changed = overlay_settings::DEFAULTS;
		changed.icon_size = 64;
		changed.hotkey_index = with_end.settings.hotkey_index;
		changed.menu_hotkey_index = with_f1.settings.menu_hotkey_index;
		DString text = changed.to_text(mem);
		defer text.free();
		assert(text.str_view().contains("hotkey = \"End\"\n"));
		assert(text.str_view().contains("menu_hotkey = \"F1\"\n"));
		OverlaySettings read_back = overlay_settings::from_text(tmem, text.str_view());
		assert(read_back.hotkey_name(TRACKERS).str_view() == "End");
		assert(read_back.hotkey_name(MENU).str_view() == "F1");
		assert(read_back.icon_size == 64);
	};
}

// ------------------------------------------------------------------------------------------ against the Zig values

fn void settings_read_from_files_match_zig() @test
{
	foreach (index, test_case : overlay_settings_zig_values::FROM_TEXT_CASES)
	{
		@pool()
		{
			OverlaySettings settings = overlay_settings::from_text(tmem, test_case.text);
			assert(same_settings(settings, test_case.settings), "from_text case %d", index);
			assert(overlay_settings::names_longshot_menu_key(tmem, test_case.text) == test_case.names_longshot_menu_key,
				"names_longshot_menu_key case %d", index);
		};
	}
}

fn void written_files_match_zig_byte_for_byte() @test
{
	foreach (index, test_case : overlay_settings_zig_values::TO_TEXT_CASES)
	{
		DString text = settings_of(test_case.settings).to_text(mem);
		defer text.free();
		assert(text.str_view() == test_case.text, "to_text case %d:\n%s\nZig:\n%s", index, text, test_case.text);
	}
}

fn void key_choices_match_zig() @test
{
	foreach (index, test_case : overlay_settings_zig_values::HOTKEY_CHOICE_CASES)
	{
		AcceptedHotkey? accepted = overlay_settings::check_hotkey_choice(test_case.name, test_case.other_hotkey_index);
		if (catch problem = accepted)
		{
			assert(is_fault(problem, test_case.refusal), "check_hotkey_choice case %d", index);
		}
		else
		{
			assert(test_case.refusal == "", "check_hotkey_choice case %d accepted", index);
			assert(accepted.index == test_case.index && accepted.warning == test_case.warning, "check_hotkey_choice case %d", index);
		}

		// with_hotkey is the same check with the other slot's key as the other key
		if (test_case.other_hotkey_index >= overlay_settings::HOTKEY_NAMES.len) continue;
		OverlaySettings settings = overlay_settings::DEFAULTS;
		settings.hotkey_index = test_case.other_hotkey_index == 0 ? 1 : 0;
		settings.menu_hotkey_index = test_case.other_hotkey_index;
		HotkeyChange? change = settings.with_hotkey(TRACKERS, test_case.name);
		if (catch problem = change)
		{
			assert(is_fault(problem, test_case.refusal), "with_hotkey case %d", index);
		}
		else
		{
			assert(test_case.refusal == "", "with_hotkey case %d accepted", index);
			assert(change.settings.hotkey_index == test_case.index && change.warning == test_case.warning);
			assert(change.settings.menu_hotkey_index == test_case.other_hotkey_index);
		}
	}
}

fn void float_printing_matches_zig() @test
{
	foreach (test_case : overlay_settings_zig_values::FLOAT_TEXT_CASES)
	{
		@pool()
		{
			float value = bitcast(test_case.bits, float);
			DString two_places;
			two_places.tinit();
			overlay_settings::append_zig_f32_decimal(&two_places, value, 2);
			assert(two_places.str_view() == test_case.two_places, "{d:.2} of 0x%08x: %s, Zig %s", test_case.bits, two_places, test_case.two_places);
			DString plain;
			plain.tinit();
			overlay_settings::append_zig_f32_decimal(&plain, value, -1);
			assert(plain.str_view() == test_case.plain, "{d} of 0x%08x: %s, Zig %s", test_case.bits, plain, test_case.plain);
		};
	}
}

<* SHA-256 of the f32s from `first` to `last` (bit patterns, every `step`th), each printed "{d:.2}\n" (and "{d}\n"). *>
fn String float_text_digest(ulong first, ulong last, ulong step, bool with_plain) @local
{
	Sha256 hasher;
	hasher.init();
	DString line;
	line.init(mem, 128);
	defer line.free();
	for (ulong bits = first; bits <= last; bits += step)
	{
		float value = bitcast((uint)bits, float);
		line.clear();
		overlay_settings::append_zig_f32_decimal(&line, value, 2);
		line.append_char('\n');
		if (with_plain)
		{
			overlay_settings::append_zig_f32_decimal(&line, value, -1);
			line.append_char('\n');
		}
		hasher.update(line.str_view());
	}
	char[32] digest = hasher.final();
	return hex_of(&digest);
}

fn void window_opacities_print_as_zig_prints_them() @test
{
	@pool()
	{
		ulong low = bitcast(0.2f, uint);
		ulong high = bitcast(1.0f, uint);
		assert(float_text_digest(low, high, 97, false) == overlay_settings_zig_values::OPACITY_STEP_97_DIGEST);
	};
}

fn void all_kinds_of_f32_print_as_zig_prints_them() @test
{
	@pool()
	{
		assert(float_text_digest(0, 0xFFFF_FFFF, 65537, true) == overlay_settings_zig_values::ALL_F32_STEP_65537_DIGEST);
	};
}

<* Not in the Zig reference (0.9.0): the Notes window's switch. Shown by default and written only when hidden, so a file
   with it shown is the Zig reference's byte for byte. *>
fn void the_notes_window_switch_is_read_and_written_only_when_hidden() @test => @pool()
{
	assert(overlay_settings::DEFAULTS.show_notes_window);
	DString shown = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!shown.str_view().contains("show_notes_window"));
	OverlaySettings hidden = overlay_settings::DEFAULTS;
	hidden.show_notes_window = false;
	DString text = hidden.to_text(tmem);
	assert(text.str_view().contains("show_notes_window = false\n"));
	assert(!overlay_settings::from_text(tmem, text.str_view()).show_notes_window);
	assert(overlay_settings::from_text(tmem, shown.str_view()).show_notes_window);
}

fn void the_theme_is_read_and_written_only_when_not_hyrulian() @test => @pool()
{
	assert(overlay_settings::DEFAULTS.theme_index == overlay_settings::DEFAULT_THEME_INDEX);
	assert(overlay_settings::OVERLAY_THEMES[overlay_settings::DEFAULT_THEME_INDEX].value == "hyrulian");
	DString default_text = overlay_settings::DEFAULTS.to_text(tmem);
	assert(!default_text.str_view().contains("theme"));
	foreach (index, theme : overlay_settings::OVERLAY_THEMES)
	{
		OverlaySettings chosen = overlay_settings::DEFAULTS;
		chosen.theme_index = (uint)index;
		DString text = chosen.to_text(tmem);
		assert(overlay_settings::from_text(tmem, text.str_view()).theme_index == (uint)index);
		if (index != overlay_settings::DEFAULT_THEME_INDEX) assert(text.str_view().contains(string::tformat("theme = \"%s\"\n", theme.value)));
	}
	// any case; an unknown look keeps the default
	assert(overlay_settings::from_text(tmem, "[overlay]\ntheme = \"Raven_Glass_Light\"\n").theme_index == 4);
	assert(overlay_settings::from_text(tmem, "[overlay]\ntheme = \"zelda\"\n").theme_index == overlay_settings::DEFAULT_THEME_INDEX);
}
