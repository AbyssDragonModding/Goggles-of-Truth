// goggles::ui::layout: the window's XML layout (Zig src/ui/layout.zig). src/ui/main.xml with every page of its TabView
// put in from its own file in src/ui/pages (AGENTS.md: one XML file per page, every widget defined in XML). Every
// setting row is written out in its page; src/ui/pagecheck checks the rows against the setting table. Only the preset
// drop-down's items and tooltip are filled in here (the presets are data of the setting table). The XML files are
// built into the program.
//
// Everything here is pure (no Raven call), so the tests run it without a window. In the Elm split it is part of the
// view: the static layout the window is made from, plus the badge looks (`badge_styles`) the view recolours with.
//
// Differences from Zig: Zig's LayoutError is the one fault PAGE_MARKER_MISSING (C3 allocators don't fail, and the
// marker needs no fixed buffer). `preset_items()` returns the drop-down's items (Zig: the comptime array
// preset_items); `attribute` returns `String?` (fault NO_SUCH_ATTRIBUTE for Zig's null).
module goggles::ui::layout;
import goggles::settings::settings, goggles::settings::table;

const String MAIN_XML = (String)$embed("main.xml");
const String WIDGETS_XML = (String)$embed("widgets.xml");
<* The app icon (title bar and task bar). The Windows .exe also carries it as GogglesRandoAppIcon.ico. *>
const char[] APP_ICON_PNG = $embed("GogglesRandoAppIcon.png");
<* Debug builds (the local ones) have the Test Seeds tab; release builds (the GitHub ones) leave its marker empty. *>
const bool DEBUG_BUILD = env::COMPILER_SAFE_MODE && env::COMPILER_OPT_LEVEL == O0;
<*
 The Archipelago tab (src/ui/archipelago_tab.c3; experimental): a tab of its own in the builds with the
 GOGGLES_ARCHIPELAGO feature, which project.json's `debug` and `release` targets have (with the Archipelago client
 library). Every other build leaves its marker empty.
*>
const bool ARCHIPELAGO_TAB = $feat(GOGGLES_ARCHIPELAGO);

<* main.xml has no <!--@@page ...@@--> marker for a page of PAGE_DEFINITIONS (Zig: error.PageMarkerMissing). *>
excuse PAGE_MARKER_MISSING;
<* The tag has no such attribute (Zig: null). *>
excuse NO_SUCH_ATTRIBUTE;

<*
 One page (tab) of the window, or a section of one, defined in its own file: src/ui/pages/<marker_name>.xml goes where
 main.xml (or a page put in before it) has <!--@@page <marker_name>@@-->.
*>
struct PageDefinition
{
	String marker_name;
	String xml;
}

<*
 The Debug tab (pages/debug_tools.xml): a tab of its own tabs for the Debug-only pages, in builds that have one of them.
*>
const bool DEBUG_TOOLS_TAB = DEBUG_BUILD;
<* The Archipelago page's developer card (pages/archipelago_developer.xml): only what developers need, Debug builds only. *>
const bool ARCHIPELAGO_DEVELOPER_CARD = ARCHIPELAGO_TAB && DEBUG_BUILD;

<*
 Every page of the window, in tab order. A page that is a tab of a grouped tab (Randomizer, Debug) comes after the page
 or file holding its marker: the Randomizer tab's markers are in main.xml, the Debug tab's in pages/debug_tools.xml.
*>
const PageDefinition[14] PAGE_DEFINITIONS = {
	{ "general_settings", (String)$embed("pages/general_settings.xml") },
	{ "world", (String)$embed("pages/world.xml") },
	{ "items", (String)$embed("pages/items.xml") },
	{ "dungeon_items", (String)$embed("pages/dungeon_items.xml") },
	{ "starting_inventory", (String)$embed("pages/starting_inventory.xml") },
	{ "exclusions", (String)$embed("pages/exclusions.xml") },
	{ "quality_of_life", (String)$embed("pages/quality_of_life.xml") },
	// why after quality_of_life: the cosmetics section's marker is inside quality_of_life.xml (one QOL & Cosmetics
	// tab), so that page must be in place first
	{ "cosmetics", (String)$embed("pages/cosmetics.xml") },
	{ "checklist", (String)$embed("pages/checklist.xml") },
	{ "mod_manager", (String)$embed("pages/mod_manager.xml") },
	// a build without the tab has not even its marker's name (such a build holds no Archipelago text)
	{ ARCHIPELAGO_TAB ? "archipelago" : "", ARCHIPELAGO_TAB ? (String)$embed("pages/archipelago.xml") : "" },
	// the Archipelago page's developer card (Export World Data): Debug builds only, its marker is inside archipelago.xml
	{ ARCHIPELAGO_TAB ? "archipelago_developer" : "", ARCHIPELAGO_DEVELOPER_CARD ? (String)$embed("pages/archipelago_developer.xml") : "" },
	// release builds leave the Debug tab out, and with it the marker of the page after it
	{ "debug_tools", DEBUG_TOOLS_TAB ? (String)$embed("pages/debug_tools.xml") : "" },
	{ "test_seeds", DEBUG_BUILD ? (String)$embed("pages/test_seeds.xml") : "" },
};

<*
 main.xml with every page file put in at its marker, in `allocator`. A page whose marker is missing is an error (the
 window would silently lose a tab otherwise), unless the page is left out of this build (empty): a release build has
 no Debug tab, so the markers of the Debug-only pages aren't there.
*>
fn DString? assemble_pages(alloc::Allocator allocator) @local
{
	DString window_text;
	window_text.init(allocator);
	window_text.append(MAIN_XML);
	foreach (page : PAGE_DEFINITIONS)
	{
		@pool()
		{
			String page_marker = string::tformat("<!--@@page %s@@-->", page.marker_name);
			bool has_marker = window_text.str_view().contains(page_marker);
			if (!has_marker && page.xml.len > 0)
			{
				window_text.free();
				return PAGE_MARKER_MISSING~;
			}
			if (has_marker) window_text.replace(page_marker, page.xml);
		};
	}
	return window_text;
}

const usz STATUS_COUNT = SettingStatus::len;

<* The status badge widget of widgets.xml for `status`. *>
fn String badge_tag(SettingStatus status) => settings::badge_widget_name(status);

<* A badge's look as widgets.xml declares it (to recolour a drop-down's badge when another option is chosen). *>
struct BadgeStyle
{
	String text;
	String background;
	String foreground;
}

<* The value of attribute `name` in the first tag at or after `from`, up to that tag's end. *>
fn String? attribute(String xml, usz from, String name)
{
	usz tag_end = (usz)xml.index_of_char_from('>', (sz)from) ?? NO_SUCH_ATTRIBUTE~!;
	String tag = xml[from:tag_end - from];
	// Zig printed the needle into a 64-byte buffer and gave null when it didn't fit
	if (name.len + 3 > 64) return NO_SUCH_ATTRIBUTE~;
	char[64] needle_buffer;
	String needle = string::bformat(&needle_buffer, " %s=\"", name);
	usz at = (usz)tag.index_of(needle) ?? NO_SUCH_ATTRIBUTE~!;
	usz start = at + needle.len;
	usz end = (usz)tag.index_of_char_from('"', (sz)start) ?? NO_SUCH_ATTRIBUTE~!;
	return tag[start:end - start];
}

<* Text / Background / Foreground of each status badge in widgets.xml, in SettingStatus order. *>
fn BadgeStyle[STATUS_COUNT] badge_styles()
{
	BadgeStyle[STATUS_COUNT] styles;
	foreach (usz index, status : SettingStatus::values)
	{
		char[64] needle_buffer;
		// the bound is proven: the longest tag, "ExperimentalBadge", makes a 32-byte needle, under the buffer's 64
		String needle = string::bformat(&needle_buffer, "<Widget Name=\"%s\"", badge_tag(status));
		usz widget = (usz)WIDGETS_XML.index_of(needle) ?? 0;
		usz badge = widget + ((usz)WIDGETS_XML[widget..].index_of("<Badge ") ?? 0);
		styles[index] = {
			.text = attribute(WIDGETS_XML, badge, "Text") ?? "",
			.background = attribute(WIDGETS_XML, badge, "Background") ?? "#2E9E5B",
			.foreground = attribute(WIDGETS_XML, badge, "Foreground") ?? "#FFFFFF",
		};
	}
	return styles;
}

<* Appends `text` as a value for an XML attribute: escaped, line breaks kept. *>
fn void append_attribute_value(DString* out, String text) @local
{
	foreach (char c : text)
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
}

const usz PRESET_ITEM_COUNT = table::PRESETS.len + 1;

<* The preset drop-down's items: "Custom" first, then the presets (Zig: preset_items). *>
fn String[PRESET_ITEM_COUNT] preset_items()
{
	String[PRESET_ITEM_COUNT] items;
	items[0] = "Custom";
	foreach (usz index, preset : table::PRESETS) items[index + 1] = preset.name;
	return items;
}

<* The first part of the preset drop-down's tooltip; each preset's own tip follows. *>
const String PRESET_TIP_INTRO @local =
	"Sets every gameplay setting for a seed difficulty, or for racing (Excluded Locations and the Title Screen Subtitle are kept).\n"
	"No experimental option is used. Change anything afterwards and the preset shows Custom. Your own saved presets (★) are listed after these.\n"
	"Every preset skips every cutscene it can and Ganon's trials, has Gold Skulltulas day and night at either age, one Cucco for Anju,\n"
	"one Big Poe for the Poe shop, and the Bunny Hood at 2x speed (build the game again in the Longshot launcher after making the seed).\n"
	"Choosing one also turns on new random Navi and tunic colors for every seed (QOL & Cosmetics tab); colors never change where items are.\n\n";

<* main.xml with its pages put in and its generated parts filled in. Allocated with `allocator`. *>
fn String? window_xml(alloc::Allocator allocator)
{
	DString text = assemble_pages(allocator)!;
	defer text.free();
	@pool()
	{
		DString joined = dstring::temp();
		foreach (usz index, item : preset_items())
		{
			if (index > 0) joined.append("|");
			joined.append(item);
		}
		DString items = dstring::temp();
		append_attribute_value(&items, joined.str_view());
		text.replace("@@preset_items@@", items.str_view());

		DString tip_text = dstring::temp();
		tip_text.append(PRESET_TIP_INTRO);
		foreach (usz index, preset : table::PRESETS)
		{
			if (index > 0) tip_text.append("\n\n");
			tip_text.appendf("%s: %s", preset.name, preset.tip);
		}
		DString tip = dstring::temp();
		append_attribute_value(&tip, tip_text.str_view());
		text.replace("@@preset_tip@@", tip.str_view());
	};
	return text.copy_str(allocator);
}

<* "#RRGGBB" or "#RRGGBBAA" as 0..1 floats; a pair that isn't a number is 0, a missing alpha 1. *>
fn float[4] rgba(String hex)
{
	usz first = 0;
	while (first < hex.len && hex[first] == '#') first++;
	String digits = hex[first..];
	float[4] out = { 0, 0, 0, 1 };
	for (usz i = 0; i < 4 && i * 2 + 2 <= digits.len; i++)
	{
		out[i] = (float)parse_zig_hex_byte(digits[i * 2:2]) / 255.0f;
	}
	return out;
}

<*
 Two characters as Zig's `std.fmt.parseInt(u8, pair, 16) catch 0` reads them: two hex digits, or a sign and one digit
 ("+F" is 15, "-0" is 0); anything else (an underscore at either end, "-1" below zero) is 0.
*>
fn char parse_zig_hex_byte(String pair) @local
{
	int high = hex_digit_value(pair[0]);
	int low = hex_digit_value(pair[1]);
	if (low < 0) return 0;
	if (high >= 0) return (char)(high * 16 + low);
	if (pair[0] == '+') return (char)low;
	return 0; // '-' with 0 is 0 too, any other first character is no number
}

fn int hex_digit_value(char c) @local
{
	switch
	{
		case c >= '0' && c <= '9': return c - '0';
		case c >= 'a' && c <= 'f': return c - 'a' + 10;
		case c >= 'A' && c <= 'F': return c - 'A' + 10;
		default: return -1;
	}
}
