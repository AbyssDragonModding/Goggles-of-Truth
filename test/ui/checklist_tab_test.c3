// Tests for goggles::ui::checklist_tab (src/ui/checklist_tab.c3): the texts and rows the Checklist tab shows, without a
// Raven window. Zig's ChecklistTab.zig has no tests of its own. The dump below is the same as the throwaway Zig program
// checklist_tab_dump.zig's (the frozen ChecklistTab.zig's pure parts, copied expression for expression): its hash and
// line count are pinned in test/ui/checklist_tab_zig_values.c3, made by that program; a few texts are pinned here too.
module goggles::tests::ui::checklist_tab;
import goggles::ui::checklist_tab, goggles::tests::ui::checklist_tab_zig_values;
import goggles::core::seedchecklist, goggles::core::error_messages, goggles::logic::logic;
import goggles::platform::overlay_settings, goggles::platform::overlayinstall, goggles::platform::host;
import std::collections::list, std::io;

// ------------------------------------------------------------------------------------------- the dump (as Zig's)

<* Zig's std.math.nan(f32) and inf(f32). *>
fn float float_nan() => bitcast(0x7fc00000u, float);
fn float float_infinity() => bitcast(0x7f800000u, float);

<* The area keys and object hash lists the dump gives the checks, in turn (checklist_tab_dump.zig's tables). *>
const String[*] AREA_KEYS = { "KokiriForest", "LostWood", "FireTemple", "InsideGanonCastle", "ForestTemple", "Market",
	"zUnknownPlace", "SpiritTemple", "DeathMountainTrail", "" };
const String[*] HASH_LISTS = { "", "123,456", "x,99,1_000", "+7,-0,-1,18446744073709551615,18446744073709551616,,_5,5_" };

fn String repeat(char c, usz count)
{
	char[] text = alloc::alloc_array(tmem, char, (sz)count);
	text[..] = c;
	return (String)text;
}

fn String[] triples_for(Check[] checks)
{
	List{String} list;
	list.init(tmem);
	foreach (usz index, check : checks)
	{
		list.push(check.location_name);
		list.push(AREA_KEYS[(index * 7) % AREA_KEYS.len]);
		list.push(HASH_LISTS[index % HASH_LISTS.len]);
	}
	return list.array_view();
}

fn void dump_triples(DString* out, String[] triples)
{
	LocationAreas areas;
	CheckObjectKeys keys;
	checklist_tab::read_location_triples(tmem, triples, &areas, &keys);
	out.appendf("triples %d: areas %d keys %d\n", triples.len, areas.len(), keys.len());
	for (usz index = 0; index + 2 < triples.len; index += 3)
	{
		String name = triples[index];
		out.appendf("  %s\t%s\t", name, areas.get(name) ?? "-");
		ulong[]? list = keys.get(name);
		if (try list)
		{
			foreach (key : list) out.appendf("%d;", key);
		}
		else
		{
			out.append("none");
		}
		out.append('\n');
	}
}

fn void dump_rows(DString* out, SeedChecklist* checklist, ListRow[] rows)
{
	foreach (usz row_index, row : rows)
	{
		String color;
		switch (checklist_tab::row_color_role(checklist, row))
		{
			case LIST_DEFAULT: color = "-";
			case HEADING: color = "H";
			case SUCCESS: color = "S";
			case SEEN: color = "O";
		}
		out.appendf("%d\t%s%d\t%s\t%s\t^%d\n", row_index, row.kind == AREA_HEADING ? "A" : "C", row.index,
			checklist_tab::row_text(tmem, checklist, row), color, checklist_tab::heading_row_above(rows, row_index));
	}
}

fn void dump_heading_rows(DString* out, String prefix, SeedChecklist* checklist, ListRow[] rows)
{
	for (usz area_index = 0; area_index < checklist.areas.len; area_index++)
	{
		usz? row = checklist_tab::heading_row_of_area(rows, area_index);
		if (try row)
		{
			out.appendf("%sarea %d row %d\n", prefix, area_index, row);
		}
		else
		{
			out.appendf("%sarea %d row -\n", prefix, area_index);
		}
	}
}

fn void dump_checklist(DString* out, String label, SeedChecklist* checklist, bool has_areas)
{
	out.appendf("== %s\n", label);
	String[2] statuses = { "", "Track save: following slot_01" };
	bool saved_track = checklist.track_save;
	foreach (bool areas_known : (bool[]){ false, true })
	{
		foreach (bool track : (bool[]){ false, true })
		{
			foreach (status : statuses)
			{
				checklist.track_save = track;
				out.appendf("seed: %s\n", checklist_tab::seed_line_text(tmem, checklist, areas_known, status));
			}
		}
	}
	checklist.track_save = saved_track;
	List{ListRow} rows;
	rows.init(tmem);
	String[*] filters = { "", "temple", "KOKIRI", "zzz", "e", "Forest Temple", "castle" };
	foreach (filter : filters)
	{
		checklist_tab::list_rows(checklist, filter, &rows);
		out.appendf("filter [%s] %d rows\n", filter, rows.len());
		dump_rows(out, checklist, rows.array_view());
	}
	if (checklist.areas.len > 0)
	{
		checklist.toggle_area_collapsed(0);
		checklist.toggle_area_collapsed(checklist.areas.len / 2);
	}
	checklist_tab::list_rows(checklist, "", &rows);
	out.append("collapsed two\n");
	dump_rows(out, checklist, rows.array_view());
	dump_heading_rows(out, "", checklist, rows.array_view());
	checklist_tab::list_rows(checklist, "temple", &rows);
	dump_heading_rows(out, "t ", checklist, rows.array_view());
	for (usz check_index = 0; check_index < checklist.checks.len; check_index += 3)
	{
		usz? entry = checklist.toggle_check_and_track_item(check_index);
		if (try entry)
		{
			out.appendf("toggle %d -> %d\n", check_index, entry);
		}
		else
		{
			out.appendf("toggle %d -> -\n", check_index);
		}
	}
	// every check of the first area done, so its heading is all done
	if (checklist.areas.len > 0)
	{
		AreaGroup area = checklist.areas[0];
		for (usz check_index = area.check_start; check_index < area.check_start + area.check_count; check_index++)
		{
			if (!checklist.checks[check_index].done) (void)checklist.toggle_check_and_track_item(check_index);
		}
	}
	checklist.set_all_areas_collapsed(false);
	checklist_tab::list_rows(checklist, "", &rows);
	out.append("after toggles\n");
	dump_rows(out, checklist, rows.array_view());
	out.appendf("seed: %s\n", checklist_tab::seed_line_text(tmem, checklist, has_areas, ""));
	checklist.set_all_areas_collapsed(true);
	checklist_tab::list_rows(checklist, "", &rows);
	out.append("all collapsed\n");
	dump_rows(out, checklist, rows.array_view());
	// Zig's buttons (the 0.9 settings' come after them)
	for (usz entry_index = 0; entry_index < seedchecklist::FIRST_FEATURE_TRACKER_ENTRY; entry_index++)
	{
		for (usz step = 0; step <= (usz)checklist.tracker_max[entry_index] + 1; step++)
		{
			String text = checklist.tracker_text(tmem, entry_index);
			char level = checklist.tracker_levels[entry_index];
			String file = "-";
			TrackerIcon? icon = seedchecklist::tracker_icon_for(entry_index, level);
			if (try icon)
			{
				file = checklist_tab::icon_file_name(tmem, icon.name, icon.gray);
				if (file.len > 128) file = "toolong";
			}
			out.appendf("tip %d.%d: %s\t%s\n", entry_index, level, checklist_tab::tracker_tooltip_text(tmem, entry_index, text), file);
			checklist.step_tracker(entry_index);
		}
	}
}

fn void dump_spoiler(DString* out, String text, String folder)
{
	SeedChecklist? plain = seedchecklist::from_spoiler_text(tmem, text, folder, null);
	if (catch failure = plain)
	{
		out.appendf("load error %s\n", failure);
		return;
	}
	defer plain.free();
	List{String} names;
	names.init(tmem);
	foreach (check : plain.checks) names.push(check.location_name);
	String[] triples = triples_for(plain.checks);
	dump_checklist(out, "no areas", &plain, false);
	LocationAreas areas;
	CheckObjectKeys keys;
	checklist_tab::read_location_triples(tmem, triples, &areas, &keys);
	SeedChecklist sorted = seedchecklist::from_spoiler_text(tmem, text, folder, &areas)!!;
	defer sorted.free();
	dump_checklist(out, "areas", &sorted, true);
}

fn void dump_static(DString* out)
{
	foreach (usz entry_index, entry : seedchecklist::TRACKER_ENTRIES[:seedchecklist::FIRST_FEATURE_TRACKER_ENTRY])
	{
		out.appendf("init %d %s: %s\n", entry_index, entry.label, checklist_tab::initials_of(tmem, entry.label));
	}
	foreach (label : (String[]){ "Biggoron Sword", "a-b'c d e", "", "  ", "x", "--a", "zora's  tunic-x", "Ä b" })
	{
		out.appendf("init [%s]: [%s]\n", label, checklist_tab::initials_of(tmem, label));
	}
	float[*] sizes = { -5, 0, 15.4f, 15.5f, 16, 31.5f, 32.49f, 32.5f, 33.5f, 64, 127.5f, 128, 128.4f, 128.5f, 500,
		float_nan(), float_infinity(), -float_infinity() };
	foreach (usz index, size : sizes)
	{
		out.appendf("size %d: %s\n", index, checklist_tab::icon_size_label_text(tmem, checklist_tab::icon_size_from_slider(size)));
	}
	String[2][*] pairs = { { "Kokiri Forest", "" }, { "Kokiri Forest", "kokiri" }, { "Kokiri Forest", "FOREST" },
		{ "Kokiri Forest", "Forest Temple" }, { "", "a" }, { "Fire Temple", "e t" }, { "abc", "abcd" },
		{ "Ganon's Castle", "N'S" } };
	foreach (pair : pairs)
	{
		out.appendf("match [%s] [%s]: %s\n", pair[0], pair[1], checklist_tab::area_matches_filter(pair[0], pair[1]));
	}
	String[*] slots = { "slot_01", "", repeat('s', 150), repeat('s', 160), repeat('s', 235), repeat('s', 236), repeat('s', 300) };
	foreach (slot : slots)
	{
		foreach (bool unreadable : (bool[]){ false, true })
		{
			foreach (bool has_keys : (bool[]){ false, true })
			{
				String status = checklist_tab::track_save_status_text(tmem, slot, unreadable, has_keys);
				out.appendf("status %d %s %s: %s\n", slot.len, unreadable, has_keys,
					checklist_tab::bounded_text(status, checklist_tab::SAVE_STATUS_BUFFER_LEN, "Track save"));
			}
		}
	}
	foreach (count : (usz[]){ 5, 300, 410, 411, 412, 413, 470, 480, 481, 482, 500 })
	{
		String name = repeat('n', count);
		out.appendf("problem %d missing: %s\n", count, checklist_tab::load_problem_text(tmem, seedchecklist::SPOILER_MISSING, name));
		out.appendf("problem %d unreadable: %s\n", count, checklist_tab::load_problem_text(tmem, seedchecklist::SPOILER_UNREADABLE, name));
	}
	String[][3] folder_sets = { {}, { "C:\\Games\\Longshot" }, { "/a/one", "/a/two", "/a/three" } };
	String[3] kind_tags = { "longshot", "longshot_nightly", "triforce" };
	foreach (kind_index, kind : (OverlayGameKind[]){ LONGSHOT, LONGSHOT_NIGHTLY, TRIFORCE })
	{
		foreach (bool other_unix : (bool[]){ false, true })
		{
			foreach (folders : folder_sets)
			{
				foreach (profile : (String[]){ "", "/p/goggles_overlay" })
				{
					foreach (script : (String[]){ "", "/home/u/start.sh" })
					{
						foreach (key : (String[]){ "Home", "F9" })
						{
							out.appendf("install %s %s %d [%s] [%s] %s\n", kind_tags[kind_index], other_unix, folders.len, profile, script, key);
							InstallReport report = { .kind = kind, .game_folders = folders, .profile_overlay_folder = profile, .start_script = script };
							InstallStatus status = checklist_tab::install_status_texts(tmem, report, key, other_unix ? HostSystem.OTHER_UNIX : HostSystem.WINDOWS);
							out.appendf("label: %s\nlog: %s\n", status.label_text, status.log_line);
						}
					}
				}
			}
		}
	}
	// the overlay keys line
	String[*] setting_texts = { "", "hotkey = \"Insert\"\n", "menu_hotkey = \"Esc\"\n", "hotkey = \"F9\"\nmenu_hotkey = \"Insert\"\n",
		"hotkey = \"End\"\nmenu_hotkey = \"Home\"\n" };
	foreach (text : setting_texts)
	{
		OverlaySettings settings = overlay_settings::from_text(tmem, text);
		bool names_menu_key = overlay_settings::names_longshot_menu_key(tmem, text);
		out.appendf("settings [%s] %s: %s %s\n", text, names_menu_key, settings.hotkey_name(TRACKERS), settings.hotkey_name(MENU));
		if (names_menu_key) out.appendf("notice: %s\n", checklist_tab::longshot_menu_key_notice(tmem, settings));
		foreach (slot : (HotkeySlot[]){ TRACKERS, MENU })
		{
			List{String} names;
			names.init(tmem);
			foreach (name : overlay_settings::HOTKEY_NAMES) names.push(name.str_view());
			foreach (name : (String[]){ "Insert", "Esc", "Nope", "" }) names.push(name);
			String slot_tag = slot == TRACKERS ? "trackers" : "menu";
			foreach (chosen_name : names)
			{
				HotkeyChange? changed = settings.with_hotkey(slot, chosen_name);
				if (catch refusal = changed)
				{
					out.appendf("  %s %s: %s\n", slot_tag, chosen_name, checklist_tab::refused_key_notice(tmem, chosen_name, refusal));
					continue;
				}
				out.appendf("  %s %s: %s\n", slot_tag, chosen_name, checklist_tab::saved_keys_notice(tmem, changed));
			}
		}
	}
	// a refused key whose notice is longer than the buffer
	out.appendf("long refusal: [%s]\n", checklist_tab::refused_key_notice(tmem, repeat('k', 250), overlay_settings::OVERLAY_KEY_UNKNOWN));
	// the triples
	dump_triples(out, { "A", "KokiriForest", "1,2", "B", "", "", "C", "LostWood", "+7,-0,-1,18446744073709551615,18446744073709551616,,_5,5_,1__2", "D", "FireTemple" });
	dump_triples(out, {});
	dump_triples(out, { "A", "KokiriForest", "", "A", "LostWood", "9" });
}

<* FNV-1a (64 bits) of `text`, as the pin was made. *>
fn ulong fnv1a(String text)
{
	ulong hash = 0xcbf29ce484222325;
	foreach (c : text)
	{
		hash ^= c;
		hash *= 0x100000001b3;
	}
	return hash;
}

fn usz line_count(String text)
{
	usz count = 0;
	foreach (c : text) if (c == '\n') count++;
	return count;
}

// ------------------------------------------------------------------------------------------------------ tests

fn void the_dump_comes_out_as_zigs() @test => @pool()
{
	DString out;
	out.init(tmem, 300 * 1024);
	dump_static(&out);
	// the seed's name shown is the folder's last part: a Windows path has none elsewhere, so each system uses its own
	dump_spoiler(&out, checklist_tab_zig_values::SPOILER_TEXT, env::WIN32 ? "C:\\mods\\seed_4242" : "/mods/seed_4242");
	String text = out.str_view();
	assert(line_count(text) == checklist_tab_zig_values::DUMP_LINES, "%d lines, Zig %d", line_count(text), checklist_tab_zig_values::DUMP_LINES);
	assert(text.len == checklist_tab_zig_values::DUMP_LENGTH, "%d bytes, Zig %d", text.len, checklist_tab_zig_values::DUMP_LENGTH);
	assert(fnv1a(text) == checklist_tab_zig_values::DUMP_FNV1A, "hash %x, Zig %x", fnv1a(text), checklist_tab_zig_values::DUMP_FNV1A);
}

fn void the_rows_and_headings_read_as_in_zig() @test => @pool()
{
	AreaGroup area = { .display_name = "Kokiri Forest", .check_start = 0, .check_count = 12, .done_count = 3 };
	assert(checklist_tab::heading_text(tmem, area) == "▾ Kokiri Forest   3 / 12");
	area.collapsed = true;
	area.done_count = 12;
	assert(checklist_tab::heading_text(tmem, area) == "▸ ✓ Kokiri Forest   12 / 12");
	Check check = { .location_name = "KF Midos Top Left Chest", .item_name = "Hookshot" };
	assert(checklist_tab::check_text(tmem, check) == "            KF Midos Top Left Chest");
	check.done = true;
	assert(checklist_tab::check_text(tmem, check) == "      ✓  KF Midos Top Left Chest   →   Hookshot");
	// a shop shelf seen in the game: its item and price until it's bought, in orange
	Check shelf = { .location_name = "Market Bazaar Item 1", .item_name = "Farore's Wind", .price = 95, .seen = true };
	assert(checklist_tab::check_text(tmem, shelf) == "      ·  Market Bazaar Item 1   →   Farore's Wind, 95 rupees");
	shelf.price = 0;
	assert(checklist_tab::check_text(tmem, shelf) == "      ·  Market Bazaar Item 1   →   Farore's Wind");
	shelf.done = true;
	assert(checklist_tab::check_text(tmem, shelf) == "      ✓  Market Bazaar Item 1   →   Farore's Wind");
}

fn void the_list_rows_follow_the_filter_and_collapsed_areas() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(tmem, checklist_tab_zig_values::SPOILER_TEXT, "C:\\mods\\seed_4242", null)!!;
	defer checklist.free();
	List{ListRow} rows;
	rows.init(tmem);
	checklist_tab::list_rows(&checklist, "", &rows);
	assert(rows.len() == checklist.areas.len + checklist.checks.len);
	assert(rows[0].kind == AREA_HEADING && rows[0].index == 0);
	checklist.set_all_areas_collapsed(true);
	checklist_tab::list_rows(&checklist, "", &rows);
	assert(rows.len() == checklist.areas.len);
	checklist_tab::list_rows(&checklist, "no area is called this", &rows);
	assert(rows.len() == 0);
	assert(@catch(checklist_tab::heading_row_of_area(rows.array_view(), 0)) == checklist_tab::NO_HEADING_ROW);
	ListRow[*] some_rows = { { AREA_HEADING, 0 }, { CHECK, 0 }, { CHECK, 1 }, { AREA_HEADING, 1 }, { CHECK, 2 } };
	assert(checklist_tab::heading_row_above(&some_rows, 2) == 0);
	assert(checklist_tab::heading_row_above(&some_rows, 4) == 3);
	assert(checklist_tab::heading_row_of_area(&some_rows, 1)!! == 3);
}

fn void reachable_only_leaves_out_the_checks_not_shown_and_areas_without_any() @test => @pool()
{
	SeedChecklist checklist = seedchecklist::from_spoiler_text(tmem, checklist_tab_zig_values::SPOILER_TEXT, "C:\\mods\\seed_4242", null)!!;
	defer checklist.free();
	assert(checklist.areas.len >= 2);
	List{ListRow} rows;
	rows.init(tmem);
	// only the first area's first check is shown
	bool[] shown = alloc::new_array(tmem, bool, (sz)checklist.checks.len);
	shown[checklist.areas[0].check_start] = true;
	checklist_tab::list_rows(&checklist, "", &rows, shown);
	assert(rows.len() == 2);
	assert(rows[0].kind == AREA_HEADING && rows[0].index == 0);
	assert(rows[1].kind == CHECK && rows[1].index == checklist.areas[0].check_start);
	// the heading counts the checks shown only: "0 / 1"; marked done it is "1 / 1", ticked and green
	AreaGroup first_area = checklist.areas[0];
	String heading = checklist_tab::row_text(tmem, &checklist, rows[0], shown);
	assert(heading.ends_with(string::tformat("%s   0 / 1", first_area.display_name)), "%s", heading);
	assert(checklist_tab::row_color_role(&checklist, rows[0], shown) == HEADING);
	checklist.toggle_check(first_area.check_start);
	heading = checklist_tab::row_text(tmem, &checklist, rows[0], shown);
	assert(heading.ends_with(string::tformat("✓ %s   1 / 1", first_area.display_name)), "%s", heading);
	assert(checklist_tab::row_color_role(&checklist, rows[0], shown) == SUCCESS);
	// Reachable only off (no list): the area's own counts
	assert(checklist_tab::row_text(tmem, &checklist, rows[0]) == checklist_tab::heading_text(tmem, checklist.areas[0]));
	// none shown: no rows at all
	checklist.toggle_check(first_area.check_start);
	shown[checklist.areas[0].check_start] = false;
	checklist_tab::list_rows(&checklist, "", &rows, shown);
	assert(rows.len() == 0);
}

fn void the_scans_rules_are_read_by_location_name() @test => @pool()
{
	String[*] triples = { "KF Kokiri Sword Chest", "KokiriForest", "", "Somewhere New", "", "" };
	String[*] rule_texts = { "overworld:KokiriForest:cf", "a_rule_from_a_newer_version" };
	CheckRules rules;
	checklist_tab::read_location_rules(tmem, &triples, &rule_texts, &rules);
	assert(rules.len() == 1);
	assert(rules.get("KF Kokiri Sword Chest")!!.kind == OVERWORLD);
}

fn void the_icon_size_is_rounded_and_kept_in_range() @test => @pool()
{
	assert(checklist_tab::icon_size_from_slider(32.5f) == 33);
	assert(checklist_tab::icon_size_from_slider(3) == checklist_tab::MIN_ICON_SIZE);
	assert(checklist_tab::icon_size_from_slider(1000) == checklist_tab::MAX_ICON_SIZE);
	assert(checklist_tab::icon_size_label_text(tmem, 48) == "48 px");
}

fn void the_install_texts_say_how_to_start_the_game() @test => @pool()
{
	InstallReport report = { .kind = LONGSHOT, .game_folders = { "C:\\Games\\Longshot" } };
	InstallStatus status = checklist_tab::install_status_texts(tmem, report, "Home", WINDOWS);
	assert(status.label_text == "Installed for Longshot in C:\\Games\\Longshot. Start the game and press Home. Only works with Longshot or Triforce.");
	report.start_script = "/home/u/start.sh";
	status = checklist_tab::install_status_texts(tmem, report, "F9", OTHER_UNIX);
	assert(status.log_line.ends_with("Then press F9. On Steam, set the launch options to: GOGGLES_OVERLAY=1 %command% (Longshot and Triforce only)"));
	assert(!status.label_text.contains("Longshot Launcher"));
	// the Longshot Launcher's own menu entry starts the game with the overlay too
	report.kind = LONGSHOT_NIGHTLY;
	report.launcher_entries = { "/home/u/.local/share/applications/longshot-launcher.desktop" };
	status = checklist_tab::install_status_texts(tmem, report, "F9", OTHER_UNIX);
	assert(status.label_text.contains("or with /home/u/start.sh. Playing from the Longshot Launcher in your apps menu or on your desktop works too (close it first if it's open). Then press F9."), "%s", status.label_text);
}

fn void the_overlay_key_lines_name_the_keys() @test => @pool()
{
	OverlaySettings settings = overlay_settings::DEFAULTS;
	HotkeyChange changed = settings.with_hotkey(TRACKERS, "End")!!;
	assert(checklist_tab::saved_keys_notice(tmem, changed) == "Saved: End shows Checks and Items, F9 the bar and Settings.");
	assert(checklist_tab::refused_key_notice(tmem, "Insert", overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU)
		== string::format(tmem, "Insert wasn't set: %s", error_messages::plain_message_for(overlay_settings::OVERLAY_KEY_OPENS_LONGSHOT_MENU).what_happened));
	assert(checklist_tab::bounded_text("abc", 3, "x") == "abc");
	assert(checklist_tab::bounded_text("abcd", 3, "x") == "x");
}

fn void a_seen_time_equals_like_zigs_optional() @test
{
	assert(checklist_tab::NO_TIME.equals(checklist_tab::NO_TIME));
	SeenTime one = { true, 5 };
	assert(one.equals({ true, 5 }));
	assert(!one.equals({ true, 6 }));
	assert(!one.equals(checklist_tab::NO_TIME));
}
