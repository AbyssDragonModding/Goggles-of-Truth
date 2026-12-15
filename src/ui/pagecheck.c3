// Checks the window's pages (src/ui/pages/*.xml) against the setting table (src/settings/table.c3) and the other
// tables the window binds by name. Why: every setting row is written out in its page's XML (AGENTS.md: every widget is
// defined in XML), while the table holds what the generator reads (keys, options, defaults) and the same labels and
// tooltips. These checks fail when the two drift apart: a setting without its row, a row's control, label, tooltip,
// options or status badge that no longer matches its setting. The tests (test/ui/pagecheck_test.c3) run each check,
// so they need no window.
//
// A setting row, as the pages write it (the window finds the control and badge by these names):
//
//     <HBox Spacing="12">
//       <Label Text="<label>" ... Tooltip="<tip>"/>                     (not for a switch: its Text is the label)
//       <ComboBox Name="set_<key>" OnChanged="set.<key>" ... Items="<option labels>" Tooltip="<tip>"/>
//       [<ExeFsBadge/>]                                                 (a setting that changes the game's code)
//       <StableBadge Name="badge_<key>" LabelName="badgelab_<key>"/>    (the badge of the setting's status)
//     </HBox>
//
// Labels and option labels are the table's without their status notes ("(experimental)", "(testing)"): the badge
// shows the status instead. A choice's badge is that of its default option (the window recolours it).
//
// Each check prints what doesn't match (as Zig's tests did with std.debug.print) and returns PAGE_MISMATCH.
// Zig: src/ui/pagecheck.zig (release 0.8.9), whose tests are these checks. The page files are the Zig reference's,
// unchanged.
module goggles::ui::pagecheck;
import goggles::settings::settings, goggles::settings::table, goggles::settings::cosmetics;
import goggles::core::seedchecklist;
import goggles::platform::overlay_settings;
import std::io, std::collections::list;

<* A page and something the window binds by name in it don't match (Zig: error.PageMismatch). *>
excuse PAGE_MISMATCH;

struct Page
{
	String file;
	String xml;
}

<* Every page file whose setting rows and names are checked, as the window's layout builds them in. *>
const Page[9] PAGES = {
	{ "general_settings.xml", (String)$embed("pages/general_settings.xml") },
	{ "world.xml", (String)$embed("pages/world.xml") },
	{ "items.xml", (String)$embed("pages/items.xml") },
	{ "dungeon_items.xml", (String)$embed("pages/dungeon_items.xml") },
	{ "starting_inventory.xml", (String)$embed("pages/starting_inventory.xml") },
	{ "cosmetics.xml", (String)$embed("pages/cosmetics.xml") },
	{ "quality_of_life.xml", (String)$embed("pages/quality_of_life.xml") },
	{ "exclusions.xml", (String)$embed("pages/exclusions.xml") },
	{ "checklist.xml", (String)$embed("pages/checklist.xml") },
};

const String CHECKLIST_XML @local = (String)$embed("pages/checklist.xml");
const String COSMETICS_XML @local = (String)$embed("pages/cosmetics.xml");
const String AUTO_DETECT_XML @local = (String)$embed("pages/auto_detect.xml");
const String WIDGETS_XML @local = (String)$embed("widgets.xml");

<* `text` as an XML attribute value is written in the pages (line breaks as &#10;), in `tmem`. Zig: escapedAttribute. *>
fn String escaped_attribute(String text)
{
	DString out = dstring::temp();
	foreach (c : text)
	{
		switch (c)
		{
			case '&': out.append("&amp;");
			case '<': out.append("&lt;");
			case '>': out.append("&gt;");
			case '"': out.append("&quot;");
			case '\n': out.append("&#10;");
			default: out.append_char(c);
		}
	}
	return out.str_view();
}

<* Where `needle` was found: its page's text, file name, and position. *>
struct Found
{
	String page;
	String file;
	usz at;
}

<* The position of `needle` in `text` at or after `from`, or NOT_FOUND. Zig: std.mem.indexOfPos. *>
fn usz? index_of_from(String text, usz from, String needle) @local
{
	if (from > (usz)text.len) return NOT_FOUND~;
	sz found = text[from..].index_of(needle)!;
	return from + (usz)found;
}

<* The last position of `needle` in `text`, or NOT_FOUND. Zig: std.mem.lastIndexOf. *>
fn usz? last_index_of(String text, String needle) @local
{
	return (usz)text.rindex_of(needle)!;
}

<* The page holding `needle` exactly once across all pages; PAGE_MISMATCH (and a message) otherwise. Zig: findOnce. *>
fn Found? find_once(String needle)
{
	Found found;
	usz count = 0;
	foreach (page : PAGES)
	{
		usz from = 0;
		while (try at = index_of_from(page.xml, from, needle))
		{
			count++;
			found = { .page = page.xml, .file = page.file, .at = at };
			from = at + (usz)needle.len;
		}
	}
	if (count != 1)
	{
		io::eprintfn("src/ui/pages: %s found %d times (expected once)", needle, count);
		return PAGE_MISMATCH~;
	}
	return found;
}

<* The setting row around `at`: from the <HBox before it to the </HBox> after it. Zig: rowAround. *>
fn String row_around(String page, usz at) @local
{
	usz start = last_index_of(page[:at], "<HBox") ?? 0;
	usz end = index_of_from(page, at, "</HBox>") ?? (usz)page.len;
	return page[start:end - start];
}

fn void? expect_in_row(String row, String key, String what, String needle) @local
{
	if (row.contains(needle)) return;
	io::eprintfn("src/ui/pages: the row of setting %s has no %s matching src/settings/table.c3:\n  expected %s", key, what, needle);
	return PAGE_MISMATCH~;
}

<* Every setting's row in src/ui/pages matches src/settings/table.c3. Zig: the first test. *>
fn void? check_setting_rows() => @pool()
{
	foreach (setting : table::SPECS)
	{
		String key = table::KEY_NAMES[setting.key.ordinal];
		char[512] label_buffer;
		SplitStatus split = settings::split_status(&label_buffer, setting.label);
		if (setting.kind == LIST)
		{
			// a list setting has a page of its own (Exclusions, Starting Inventory), titled by its tab, with its status
			// badge
			Found page = find_once(string::tformat("Slot.Title=\"%s\"", setting.tab))!;
			expect_in_row(page.page, key, "status badge on its page", string::tformat("<%s", settings::badge_widget_name(split.status)))!;
			continue;
		}

		String control_tag;
		switch (setting.kind)
		{
			case BOOLEAN: control_tag = "Checkbox";
			case INT: control_tag = "SpinBox";
			case CHOICE: control_tag = "ComboBox";
			case LIST: unreachable("list settings were handled above");
		}
		Found found = find_once(string::tformat("Name=\"set_%s\"", key))!;
		String row = row_around(found.page, found.at);
		expect_in_row(row, key, "control", string::tformat("<%s Name=\"set_%s\"", control_tag, key))!;
		expect_in_row(row, key, "action", string::tformat("OnChanged=\"set.%s\"", key))!;
		String row_label = setting.page_label.len > 0 ? setting.page_label : split.text;
		expect_in_row(row, key, "label", string::tformat("Text=\"%s\"", escaped_attribute(row_label)))!;
		expect_in_row(row, key, "tooltip", string::tformat("Tooltip=\"%s\"", escaped_attribute(setting.tip)))!;
		if (setting.kind == CHOICE)
		{
			DString items = dstring::temp();
			foreach (usz index, option : setting.options)
			{
				if (index > 0) items.append_char('|');
				char[256] option_buffer;
				String option_label = settings::split_status(&option_buffer, option.label).text;
				// "|" separates the drop-down's items, so an option's own "|" is written "/"
				items.append(escaped_attribute(option_label.treplace("|", "/")));
			}
			expect_in_row(row, key, "options", string::tformat("Items=\"%s\"", items.str_view()))!;
		}
		SettingStatus status = setting.kind == CHOICE
			? settings::setting_option_status(setting.key, setting.default_value.choice)
			: split.status;
		String badge_name = string::tformat("Name=\"badge_%s\"", key);
		if (setting.has_own_status_badge)
		{
			expect_in_row(row, key, "status badge", string::tformat("<%s %s LabelName=\"badgelab_%s\"/>",
				settings::badge_widget_name(status), badge_name, key))!;
		}
		else if (row.contains(badge_name))
		{
			io::eprintfn("src/ui/pages: the row of setting %s has a status badge, but src/settings/table.c3 says has_own_status_badge = false", key);
			return PAGE_MISMATCH~;
		}
		// the "exeFS change" badge: on exactly the rows of the settings that change the game's code
		String exefs_badge = string::tformat("<%s/>", settings::EXEFS_BADGE_WIDGET);
		bool row_has_exefs_badge = row.contains(exefs_badge);
		if (row_has_exefs_badge != setting.changes_game_code)
		{
			io::eprintfn("src/ui/pages: the row of setting %s %s %s, but src/settings/table.c3 says changes_game_code = %s",
				key, row_has_exefs_badge ? "has" : "lacks", exefs_badge, setting.changes_game_code);
			return PAGE_MISMATCH~;
		}
	}
}

<* The exeFS change badge is declared in src/ui/widgets.xml. *>
fn bool exefs_badge_is_declared() => @pool()
{
	return WIDGETS_XML.contains(string::tformat("<Widget Name=\"%s\"", settings::EXEFS_BADGE_WIDGET));
}

struct SectionMarker @local
{
	String file;
	String marker;
}

<* The page markers a page itself holds: a section in its own file, which the window's layout puts in there (its page
   list names the page before its section). *>
const SectionMarker[1] SECTION_MARKERS @local = {
	// the QOL & Cosmetics tab: the Cosmetics section after the Quality of Life cards
	{ "quality_of_life.xml", "<!--@@page cosmetics@@-->" },
};

<* No page still has a generated-part marker (a <!--@@...@@--> that nothing fills in any more). *>
fn void? check_no_generated_part_markers()
{
	foreach (page : PAGES)
	{
		usz search_from = 0;
		while (try marker_start = index_of_from(page.xml, search_from, "<!--@@"))
		{
			search_from = marker_start + 1;
			bool is_section_marker = false;
			foreach (section : SECTION_MARKERS)
			{
				if (section.file == page.file && page.xml[marker_start..].starts_with(section.marker)) is_section_marker = true;
			}
			if (is_section_marker) continue;
			io::eprintfn("src/ui/pages/%s: a <!--@@...@@--> marker is left (nothing fills it in any more)", page.file);
			return PAGE_MISMATCH~;
		}
	}
}

<*
 Every item tracker entry has its icon in src/ui/pages/checklist.xml: the icon as the Checklist tab finds it (by name;
 it binds the clicks and the drawing itself), written out once. Its attributes may come in any order (Slot.Row /
 Slot.Column first in the dungeon grid), so the name is looked for on its own and its element must be a Custom widget.
*>
fn void? check_tracker_icons() => @pool()
{
	foreach (entry : seedchecklist::TRACKER_ENTRIES)
	{
		String name_attribute = string::tformat(" Name=\"cl_track_%s\"", entry.id);
		usz icon_count = 0;
		usz search_from = 0;
		while (try name_at = index_of_from(CHECKLIST_XML, search_from, name_attribute))
		{
			search_from = name_at + (usz)name_attribute.len;
			sz? element_start = CHECKLIST_XML[:name_at].rindex_of_char('<');
			if (catch element_start) continue;
			if (CHECKLIST_XML[(usz)element_start..].starts_with("<Custom ")) icon_count++;
		}
		if (icon_count != 1)
		{
			io::eprintfn("src/ui/pages/checklist.xml: tracker entry %s needs one <Custom Name=\"cl_track_%s\"/> (found %d)", entry.id, entry.id, icon_count);
			return PAGE_MISMATCH~;
		}
	}
	(void)find_once("Name=\"cl_icon_size\"")!;
}

<* The Auto Detect box and button have the names and actions the window binds (the box finds its list by name, and
   the window binds these actions). *>
fn void? check_auto_detect_names()
{
	foreach (needle : (String[4]){ "Name=\"auto_detect_list\"", "OnActivated=\"auto_detect.use\"", "OnClicked=\"auto_detect.use\"", "OnClicked=\"auto_detect.cancel\"" })
	{
		if (!AUTO_DETECT_XML.contains(needle))
		{
			io::eprintfn("src/ui/pages/auto_detect.xml has no %s", needle);
			return PAGE_MISMATCH~;
		}
	}
	(void)find_once("OnClicked=\"rando.auto_detect\"")!;
}

<* The element (from its '<' to before its '>') found at `found`. *>
fn String? element_at(Found found) @local
{
	sz? element_end = found.page[found.at..].index_of_char('>');
	if (catch element_end) return PAGE_MISMATCH~;
	return found.page[found.at:(usz)element_end];
}

<* `labels` joined with "|", in `tmem`. *>
fn String joined_items(String[] labels) @local
{
	DString items = dstring::temp();
	foreach (usz index, label : labels)
	{
		if (index > 0) items.append_char('|');
		items.append(label);
	}
	return items.str_view();
}

<*
 The overlay key pickers in src/ui/pages/checklist.xml list overlay_settings::HOTKEY_NAMES (the Checklist tab takes a
 picker's item number as the index into it), never Insert or Esc.
*>
fn void? check_overlay_key_pickers() => @pool()
{
	List{String} hotkey_names;
	hotkey_names.init(tmem);
	foreach (name : overlay_settings::HOTKEY_NAMES) hotkey_names.push(name.str_view());
	String expected_items = joined_items(hotkey_names.array_view());
	String items_attribute = string::tformat("Items=\"%s\"", expected_items);
	foreach (slot_name : (String[2]){ "trackers", "menu" })
	{
		Found found = find_once(string::tformat("<ComboBox Name=\"cl_overlay_%s_key\"", slot_name))!;
		String element = element_at(found)!;
		if (!element.contains(items_attribute))
		{
			io::eprintfn("src/ui/pages/checklist.xml: cl_overlay_%s_key needs %s", slot_name, items_attribute);
			return PAGE_MISMATCH~;
		}
		if (!element.contains(string::tformat("OnChanged=\"cl.overlay_%s_key\"", slot_name))) return PAGE_MISMATCH~;
	}
	if (expected_items.contains("Insert") || expected_items.contains("Esc"))
	{
		io::eprintfn("overlay_settings::HOTKEY_NAMES must not offer Insert or Esc: %s", expected_items);
		return PAGE_MISMATCH~;
	}
	(void)find_once("Name=\"cl_overlay_keys_lab\"")!;
}

<* The tunic Blend Mode box in src/ui/pages/cosmetics.xml lists cosmetics::TUNIC_BLEND_MODE_LABELS (the Cosmetics tab
   takes the box's item number as the TunicBlendMode). *>
fn void? check_tunic_blend_mode_box() => @pool()
{
	String items_attribute = string::tformat("Items=\"%s\"", joined_items(&cosmetics::TUNIC_BLEND_MODE_LABELS));
	Found found = find_once("<ComboBox Name=\"cosmetic_tunic_blend_mode\"")!;
	if (found.file != "cosmetics.xml")
	{
		io::eprintfn("cosmetic_tunic_blend_mode is in %s, not cosmetics.xml", found.file);
		return PAGE_MISMATCH~;
	}
	String element = element_at(found)!;
	if (!element.contains(items_attribute))
	{
		io::eprintfn("src/ui/pages/cosmetics.xml: cosmetic_tunic_blend_mode needs %s", items_attribute);
		return PAGE_MISMATCH~;
	}
	if (!element.contains("OnChanged=\"cosmetic.tunic_blend_mode\"")) return PAGE_MISMATCH~;
}

<* The game color as the pages write it ("#RRGGBB"), in `tmem`. *>
fn String game_color_text(Rgb color) @local
{
	HexCodeText code = color.hex_code();
	return ((String)code.bytes[..]).copy(tmem);
}

<*
 Every cosmetic color option has its row in src/ui/pages/cosmetics.xml, with its label, tip and game color, and every
 row of swatches its label, tip and both actions: the names and actions the Cosmetics tab finds and binds, each
 written out once.
*>
fn void? check_cosmetic_color_rows() => @pool()
{
	foreach (needle : (String[2]){ "OnClicked=\"cosmetic.randomize_all\"", "OnClicked=\"cosmetic.reset_all\"" })
	{
		if (!COSMETICS_XML.contains(needle))
		{
			io::eprintfn("src/ui/pages/cosmetics.xml has no %s", needle);
			return PAGE_MISMATCH~;
		}
	}
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		String key_name = spec.key.toml_key;
		Found found = find_once(string::tformat("PickerName=\"cosmetic_picker_%s\"", key_name))!;
		if (found.file != "cosmetics.xml")
		{
			io::eprintfn("cosmetic_picker_%s is in %s, not cosmetics.xml", key_name, found.file);
			return PAGE_MISMATCH~;
		}
		String hex_code = game_color_text(spec.game_color);
		if (spec.row_id.len > 0)
		{
			// a swatch: inside its row (after the row's start, before that row's end) with its short label
			usz swatch_start = (last_index_of(found.page[:found.at], "<CosmeticColorSwatch") ?? PAGE_MISMATCH~)!;
			usz swatch_end = (index_of_from(found.page, found.at, "/>") ?? PAGE_MISMATCH~)!;
			String swatch = found.page[swatch_start:swatch_end - swatch_start];
			expect_in_row(swatch, key_name, "attribute", string::tformat("Label=\"%s\"", escaped_attribute(spec.swatch_label)))!;
			expect_in_row(swatch, key_name, "attribute", string::tformat("Tip=\"%s\"", escaped_attribute(spec.tip)))!;
			expect_in_row(swatch, key_name, "attribute", string::tformat("GameColor=\"%s\"", hex_code))!;
			usz row_start = (last_index_of(found.page[:swatch_start], "<CosmeticColorRow") ?? PAGE_MISMATCH~)!;
			usz row_close = (index_of_from(found.page, row_start, "</CosmeticColorRow>") ?? PAGE_MISMATCH~)!;
			if (row_close < swatch_end)
			{
				io::eprintfn("src/ui/pages/cosmetics.xml: the swatch of %s is in no CosmeticColorRow", key_name);
				return PAGE_MISMATCH~;
			}
			sz? row_element_end = found.page[row_start..].index_of_char('>');
			if (catch row_element_end) return PAGE_MISMATCH~;
			String row_element = found.page[row_start:(usz)row_element_end];
			expect_in_row(row_element, key_name, "row", string::tformat("RandomizeAction=\"cosmetic.randomize_row.%s\"", spec.row_id))!;
			continue;
		}
		usz row_start = (last_index_of(found.page[:found.at], "<CosmeticColorOption") ?? PAGE_MISMATCH~)!;
		usz row_end = (index_of_from(found.page, found.at, "/>") ?? PAGE_MISMATCH~)!;
		String row = found.page[row_start:row_end - row_start];
		expect_in_row(row, key_name, "attribute", string::tformat("Label=\"%s\"", escaped_attribute(spec.label)))!;
		expect_in_row(row, key_name, "attribute", string::tformat("Tip=\"%s\"", escaped_attribute(spec.tip)))!;
		expect_in_row(row, key_name, "attribute", string::tformat("GameColor=\"%s\"", hex_code))!;
		expect_in_row(row, key_name, "attribute", string::tformat("CodeName=\"cosmetic_code_%s\"", key_name))!;
		expect_in_row(row, key_name, "attribute", string::tformat("RandomizeAction=\"cosmetic.randomize.%s\"", key_name))!;
		expect_in_row(row, key_name, "attribute", string::tformat("DefaultAction=\"cosmetic.default.%s\"", key_name))!;
	}
	// every row: its label, tip and both actions, written out once
	foreach (row_spec : cosmetics::COLOR_ROW_SPECS)
	{
		Found found = find_once(string::tformat("RandomizeAction=\"cosmetic.randomize_row.%s\"", row_spec.id))!;
		usz row_start = (last_index_of(found.page[:found.at], "<CosmeticColorRow") ?? PAGE_MISMATCH~)!;
		sz? row_element_end = found.page[row_start..].index_of_char('>');
		if (catch row_element_end) return PAGE_MISMATCH~;
		String row_element = found.page[row_start:(usz)row_element_end];
		expect_in_row(row_element, row_spec.id, "attribute", string::tformat("Label=\"%s\"", escaped_attribute(row_spec.label)))!;
		expect_in_row(row_element, row_spec.id, "attribute", string::tformat("Tip=\"%s\"", escaped_attribute(row_spec.tip)))!;
		expect_in_row(row_element, row_spec.id, "attribute", string::tformat("DefaultAction=\"cosmetic.default_row.%s\"", row_spec.id))!;
	}
}
