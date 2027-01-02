// Tests for goggles::ui::layout (src/ui/layout.c3). The badge looks, the preset items and the colours are what the
// frozen Zig layout.zig (0.8.9) gives. The window XML's length and FNV-1a hash are pinned for a Debug build (with the
// Debug tab) and a release one (without it), for this build's DEBUG_BUILD: Zig's values until the 0.9.0 window
// redesign (window_xml_is_pinned says why they moved). The window XML is measured with every '\r' taken out, so the
// pinned values hold whatever line endings the XML files were checked out with.
module goggles::tests::ui::layout;
import goggles::ui::layout, goggles::settings::settings, goggles::settings::table;
import goggles::tests::zig_release_text;

fn ulong fnv1a(String text) @local
{
	ulong hash = 0xcbf29ce484222325;
	foreach (c : text)
	{
		hash ^= c;
		hash *= 0x100000001b3;
	}
	return hash;
}

<* `text` without its carriage returns, in `allocator`. *>
fn String without_carriage_returns(Allocator allocator, String text) @local
{
	DString kept;
	kept.init(allocator);
	foreach (c : text) if (c != '\r') kept.append_char(c);
	String result = kept.copy_str(allocator);
	kept.free();
	return result;
}

<*
 `xml` without the row (the <HBox> line holding it, to its </HBox> line) of each setting added since the Zig
 reference. In scratch memory.
*>
fn String without_new_setting_rows(String xml) @local
{
	String result = xml;
	foreach (key : zig_release_text::SETTINGS_NEW_SINCE_ZIG)
	{
		usz control = (usz)result.index_of(string::tformat("Name=\"set_%s\"", key.name()))!!;
		usz row_start = (usz)result[:control].rindex_of("<HBox")!!;
		row_start = (usz)result[:row_start].rindex_of("\n")!! + 1;
		usz row_end = control + (usz)result[control..].index_of("</HBox>\n")!! + "</HBox>\n".len;
		result = string::tformat("%s%s", result[:row_start], result[row_end..]);
	}
	return result;
}

<*
 `xml` without the Archipelago tab's page (not in the Zig reference), so its own changes don't move the pins. In
 scratch memory.
*>
fn String without_archipelago_page(String xml) @local
{
	if (!layout::ARCHIPELAGO_TAB) return xml;
	String page = without_carriage_returns(tmem, (String)$embed("../../src/ui/pages/archipelago.xml"));
	// the page as put in: its developer card in Debug builds, nothing at the card's marker in Release builds
	String developer_card = layout::ARCHIPELAGO_DEVELOPER_CARD
		? without_carriage_returns(tmem, (String)$embed("../../src/ui/pages/archipelago_developer.xml")) : "";
	page = page.treplace("<!--@@page archipelago_developer@@-->", developer_card);
	usz page_start = (usz)xml.index_of(page)!!;
	return string::tformat("%s%s", xml[:page_start], xml[page_start + page.len..]);
}

<*
 The whole window XML, pinned by its length and FNV-1a hash, so any change to a page shows up here and is pinned again
 on purpose. Until 0.9.0 these were the frozen Zig layout's values; the pins have since been moved on purpose:
   - commit f8b4a17 reordered world.xml (0.9.0's new Hardcore rows), which the pins weren't moved for then;
   - the 0.9.0 window redesign: the Randomizer tab (World, Items, Dungeon Items, Starting Inventory and Exclusions as
     tabs of their own), the Debug tab (pages/debug_tools.xml), the Theme picker moved to General Settings, the Card
     style on every page's cards, the compact footer, the scrolling Exclusions and Starting Inventory pages, the QOL &
     Cosmetics title and the Death Resets the Save label;
   - the custom title bar (a HeaderBar with the buttons, its title filled in by app.c3: version, Debug Build).
   - Raven Dark as the default theme (the Theme picker's placeholder and tip, main.xml's comment).
   - the window's own tab bars (src/ui/tab_bar.c3: TabButtons over a Switcher) in place of Raven's TabViews.
   - the title bar's three buttons as one control (src/ui/segment_button.c3: SegmentButtons, no space between).
   - the Seed box moved to the footer next to the settings string; the Mod folder name box and its card are gone.
   - the seed list's rows with Play, Rebuild and Delete buttons (src/ui/seed_list.c3) in place of the list box and the
     Play Seed and Rebuild Seed buttons.
   - the Checklist tab's Ladder button (cl_track_ladder, shown only in seeds with Climbing Requires the Ladder).
   - the Theme picker moved from General Settings' Window card into the title bar (main.xml); the card is gone.
   - the 0.9.0 preset review: the presets' tips and the preset drop-down's tooltip (filled in by layout.c3), and the
     Cosmetics section's "New Navi and tunic colors for every seed" switch (cosmetics.xml).
   - the Archipelago tab moved out of the Debug tab into a tab of its own, in Release builds too (experimental).
   - the Checklist tab's Reachable only switch; the Rainbow Bridge's two random switches read "Random Count"
     (SettingSpec.page_label).
   - the Potsanity switch's tooltip: a pot that holds an item is gold.
   - the 0.9.2 presets' tips (cows, rocks, bushes, trees and Ice Traps in Standard, Expert and Hell), and the Ice
     Traps percentages' row around their two setting rows (side by side).
 The settings added since Zig and the Archipelago page are still taken out first, so their own changes don't move it.
*>
fn void window_xml_is_pinned() @test
{
	String raw_xml = layout::window_xml(mem)!!;
	defer free(raw_xml);
	String full_xml = without_carriage_returns(mem, raw_xml);
	defer free(full_xml);
	// without the rows of the settings added since Zig (zig_release_text)
	String xml = without_new_setting_rows(full_xml);
	assert(!xml.contains("@@"), "a marker was left in the window XML");
	// the Archipelago page is in Debug and Release builds alike: taken out of both
	if (layout::DEBUG_BUILD)
	{
		String debug_xml = without_archipelago_page(xml);
		assert(debug_xml.len == 149588, "window XML length %d", debug_xml.len);
		assert(fnv1a(debug_xml) == 0xcc3055803db8528d, "window XML hash %x", fnv1a(debug_xml));
		assert(xml.contains("Name=\"ts_seed\""), "no Test Seeds tab in a Debug build");
		assert(xml.contains("Name=\"debug_tabs\""), "no Debug tab in a Debug build");
		assert(!layout::ARCHIPELAGO_TAB || xml.contains("Name=\"ap_export\""), "no Archipelago developer card in a Debug build");
	}
	else
	{
		assert(!xml.contains("Name=\"ts_seed\""), "a Test Seeds tab in a release build");
		assert(!xml.contains("Name=\"debug_tabs\""), "a Debug tab in a release build");
		assert(!xml.contains("Name=\"ap_export\""), "the Archipelago developer card in a release build");
		String release_xml = without_archipelago_page(xml);
		assert(release_xml.len == 138763, "window XML length %d", release_xml.len);
		assert(fnv1a(release_xml) == 0x5c59b0c8dbb73981, "window XML hash %x", fnv1a(release_xml));
	}
	// the preset drop-down's tooltip, escaped into its attribute (main.xml has no @@preset_items@@ marker, in Zig too)
	assert(xml.contains("colors never change where items are.&#10;&#10;Beginner: A first randomizer"));
}

fn void every_page_has_its_marker() @test
{
	// each marker is in main.xml or in a page put in before it (cosmetics is inside quality_of_life, the Debug-only
	// pages inside debug_tools); a page left out of this build (empty) needs none
	DString seen;
	seen.init(mem);
	defer seen.free();
	seen.append(layout::MAIN_XML);
	foreach (page : layout::PAGE_DEFINITIONS)
	{
		if (page.xml.len == 0) continue;
		assert(seen.str_view().contains(string::tformat("<!--@@page %s@@-->", page.marker_name)), "no marker for %s",
			page.marker_name);
		seen.append(page.xml);
	}
}

fn void badge_styles_match_zig() @test
{
	BadgeStyle[layout::STATUS_COUNT] styles = layout::badge_styles();
	assert(layout::STATUS_COUNT == 3);
	assert(layout::badge_tag(STABLE) == "StableBadge");
	assert(styles[0].text == "Stable" && styles[0].background == "#2E9E5B" && styles[0].foreground == "#FFFFFF");
	assert(styles[1].text == "In Testing" && styles[1].background == "#E3B230" && styles[1].foreground == "#1E1E1E");
	assert(styles[2].text == "Experimental" && styles[2].background == "#D64545" && styles[2].foreground == "#FFFFFF");
}

fn void preset_items_start_with_custom() @test
{
	String[layout::PRESET_ITEM_COUNT] items = layout::preset_items();
	String[*] expected = { "Custom", "Beginner", "Standard", "Expert", "Hell", "Race" };
	assert(items.len == expected.len);
	foreach (i, item : items) assert(item == expected[i], "preset item %d: %s", i, item);
}

fn void attribute_reads_only_the_first_tag() @test
{
	String xml = "<Badge Text=\"Stable\" Background=\"#2E9E5B\" Empty=\"\" Broken=\"x>y\"/><Next Text=\"later\" Open=\"no end>";
	assert(layout::attribute(xml, 0, "Text")!! == "Stable");
	assert(layout::attribute(xml, 6, "Background")!! == "#2E9E5B");
	assert(layout::attribute(xml, 0, "Empty")!! == "");
	assert(@catch(layout::attribute(xml, 0, "Broken")));  // its value runs past the tag's first '>'
	assert(@catch(layout::attribute(xml, 0, "ext")));     // only whole names, after a space
	usz next = (usz)xml.index_of("<Next")!!;
	assert(layout::attribute(xml, next, "Text")!! == "later");
	assert(@catch(layout::attribute(xml, next, "Open")));
	assert(@catch(layout::attribute(xml, xml.len - 1, "Text")));
}

fn void assert_rgba(String hex, uint[4] expected_bits) @local
{
	float[4] colour = layout::rgba(hex);
	foreach (i, channel : colour)
	{
		assert(bitcast(channel, uint) == expected_bits[i], "rgba(%s)[%d] = %x, want %x", hex, i, bitcast(channel, uint),
			expected_bits[i]);
	}
}

fn void rgba_matches_zig() @test
{
	// float bits from the Zig rgba
	assert_rgba("", { 0, 0, 0, 0x3f800000 });
	assert_rgba("#2E9E5B", { 0x3e38b8b9, 0x3f1e9e9f, 0x3eb6b6b7, 0x3f800000 });
	assert_rgba("2e9e5b", { 0x3e38b8b9, 0x3f1e9e9f, 0x3eb6b6b7, 0x3f800000 });
	assert_rgba("#12345678", { 0x3d909091, 0x3e50d0d1, 0x3eacacad, 0x3ef0f0f1 });
	assert_rgba("#123", { 0x3d909091, 0, 0, 0x3f800000 });
	assert_rgba("###abcdef", { 0x3f2babac, 0x3f4dcdce, 0x3f6feff0, 0x3f800000 });
	assert_rgba("#GG0011", { 0, 0, 0x3d888889, 0x3f800000 });
	assert_rgba("#+F+F+F", { 0x3d70f0f1, 0x3d70f0f1, 0x3d70f0f1, 0x3f800000 });
	assert_rgba("#-0-1", { 0, 0, 0, 0x3f800000 });
	assert_rgba("#1_2_", { 0, 0, 0, 0x3f800000 });
	assert_rgba("#abcdefABCDEF", { 0x3f2babac, 0x3f4dcdce, 0x3f6feff0, 0x3f2babac });
	assert_rgba("#0x1234", { 0, 0x3d909091, 0x3e50d0d1, 0x3f800000 });
}
