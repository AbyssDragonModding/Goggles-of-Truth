// Tests for goggles::ui::themes (src/ui/themes.c3). Zig's themes.zig has no tests; these pin the theme table to the
// Zig one (values, labels and looks, in order) and the lookup, without the Goggles of Truth theme, deprecated since
// 0.9.0 (Raven Dark is the default instead, its label saying so). `apply_theme` needs a Raven window and isn't run here.
module goggles::tests::ui::themes;
import goggles::ui::themes, raven;

struct ExpectedTheme @local
{
	String value;
	String label;
	Look look;
}

// Copied from the frozen Zig src/ui/themes.zig (0.8.9), without its first theme ("goggles_of_truth", "Goggles of Truth
// (default)", RAVEN_GLASS_DARK), and with Raven Dark marked as the default.
const ExpectedTheme[*] ZIG_THEMES @local = {
	{ "raven_dark", "Raven Dark (default)", Look.RAVEN_DARK },
	{ "raven_light", "Raven Light", Look.RAVEN_LIGHT },
	{ "raven_glass_dark", "Raven Glass Dark", Look.RAVEN_GLASS_DARK },
	{ "raven_glass_light", "Raven Glass Light", Look.RAVEN_GLASS_LIGHT },
	{ "raven_high_contrast_dark", "High Contrast Dark", Look.RAVEN_HIGH_CONTRAST_DARK },
	{ "raven_high_contrast_light", "High Contrast Light", Look.RAVEN_HIGH_CONTRAST_LIGHT },
	{ "windows_dark", "Windows Dark", Look.WINDOWS_DARK },
	{ "windows_light", "Windows Light", Look.WINDOWS_LIGHT },
	{ "macos_dark", "macOS Dark", Look.MACOS_DARK },
	{ "macos_light", "macOS Light", Look.MACOS_LIGHT },
	{ "macos_glass_dark", "macOS Glass Dark", Look.MACOS_GLASS_DARK },
	{ "macos_glass_light", "macOS Glass Light", Look.MACOS_GLASS_LIGHT },
	{ "gnome_dark", "GNOME Dark", Look.GNOME_DARK },
	{ "gnome_light", "GNOME Light", Look.GNOME_LIGHT },
	{ "native_dark", "This System's Look, Dark", Look.NATIVE_DARK },
	{ "native_light", "This System's Look, Light", Look.NATIVE_LIGHT },
};

fn void the_themes_are_the_zig_ones_in_the_same_order() @test
{
	assert(themes::THEMES.len == ZIG_THEMES.len);
	foreach (index, expected : ZIG_THEMES)
	{
		themes::Theme theme = themes::THEMES[index];
		assert(theme.value == expected.value, "theme %d value", index);
		assert(theme.label.str_view() == expected.label, "theme %d label", index);
		assert(theme.look == expected.look, "theme %d look", index);
		// the picker's rows, index for index
		assert(themes::THEME_LABELS[index].str_view() == expected.label);
		assert(themes::THEME_VALUES[index] == expected.value);
	}
	assert(themes::DEFAULT_VALUE == "raven_dark");
	assert(themes::THEMES[0].value == themes::DEFAULT_VALUE);
}

fn void a_theme_is_found_by_its_exact_value() @test
{
	foreach (index, expected : ZIG_THEMES)
	{
		assert(themes::index_of_theme(expected.value)!! == (usz)index);
	}
	// std.mem.eql: exact bytes, no case folding or trimming
	assert(@catch(themes::index_of_theme("Raven_Dark")));
	assert(@catch(themes::index_of_theme(" raven_dark")));
	assert(@catch(themes::index_of_theme("")));
	assert(@catch(themes::index_of_theme("raven")));
	// the deprecated Goggles of Truth theme is the default one
	assert(themes::index_of_theme("goggles_of_truth")!! == 0);
}

fn void the_code_colors_start_as_the_old_randomizer_themes() @test
{
	CodeColors colors = themes::code_colors();
	assert(colors.heading.r == 0.961f && colors.heading.g == 0.800f && colors.heading.b == 0.380f && colors.heading.a == 1.0f);
	assert(colors.muted.r == 0.780f && colors.muted.g == 0.820f && colors.muted.b == 0.859f && colors.muted.a == 0.85f);
	assert(colors.success.r == 0.40f && colors.success.g == 0.86f && colors.success.b == 0.52f && colors.success.a == 1.0f);
	assert(colors.danger.r == 0.96f && colors.danger.g == 0.46f && colors.danger.b == 0.44f && colors.danger.a == 1.0f);
	assert(colors.placeholder.r == 0.78f && colors.placeholder.g == 0.82f && colors.placeholder.b == 0.86f && colors.placeholder.a == 0.6f);
}
