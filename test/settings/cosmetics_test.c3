// Tests for goggles::settings::cosmetics (src/settings/cosmetics.c3): the six Zig test blocks of
// src/settings/cosmetics.zig, the table checks Zig made at compile time, the baseline seeds' cosmetics.toml, and
// results of the Zig reference on varied inputs (cosmetics_zig_values.c3: hex codes, the color conversions bit for
// bit, randomized colors, reading and writing [cosmetics] tables and seed folders' files).
module goggles::tests::settings::cosmetics;
import goggles::settings::cosmetics;
import goggles::tests::settings::cosmetics_zig_values;
import goggles::formats::toml;
import goggles::core::fs;
import goggles::core::rng;
import std::collections::list;
import std::io, std::time, std::math;

// ---------------------------------------------------------------------------------------------------------------------
// The Zig test blocks

fn void a_hex_code_reads_back_as_written() @test
{
	Rgb color = cosmetics::parse_hex_code("#1a2B3c")!!;
	assert(color.red == 0x1A);
	assert(color.green == 0x2B);
	assert(color.blue == 0x3C);
	HexCodeText code = color.hex_code();
	assert(code.text() == "#1A2B3C");
	assert(!@ok(cosmetics::parse_hex_code("12345")));
	assert(!@ok(cosmetics::parse_hex_code("#GG0000")));
}

fn void choosing_the_games_own_color_is_the_default() @test
{
	Cosmetics choices = cosmetics::GAME_DEFAULTS;
	assert(choices.keeps_every_game_color());
	choices.choose_color(NAVI_GLOW, cosmetics::color_option_spec(NAVI_GLOW).game_color);
	assert(choices.keeps_every_game_color());
	choices.choose_color(NAVI_GLOW, { .red = 0, .green = 255, .blue = 0 });
	assert(choices.changes_navi_colors());
	choices.reset_to_game_color(NAVI_GLOW);
	assert(!choices.changes_navi_colors());
}

fn void the_cosmetics_table_reads_back_what_was_written_and_bad_values_keep_the_games_color() @test => @pool()
{
	Cosmetics choices = cosmetics::GAME_DEFAULTS;
	choices.choose_color(NAVI_RED_GLOW, { .red = 0x12, .green = 0x34, .blue = 0x56 });
	choices.tunic_blend_mode = OVERLAY;
	DString text;
	text.init(tmem);
	cosmetics::write_toml_table(&text, &choices);
	sz bad_line = 0;
	toml::Document document = toml::parse(tmem, text.str_view(), &bad_line)!!;
	List{String} warnings;
	warnings.init(tmem);
	Cosmetics read_back = cosmetics::read_toml_entries(tmem, document.table("cosmetics")!!.entries.array_view(),
		&warnings, "");
	assert(warnings.len() == 0);
	assert(choices.equals(&read_back));

	toml::Entry[*] bad_entries = {
		{ .key = "navi_glow", .value = toml::string_value("blue") },
		{ .key = "navi_wings", .value = toml::string_value("#000000") },
		// options of earlier builds: skipped without a warning
		{ .key = "navi_idle_inner", .value = toml::string_value("#00FF00") },
		{ .key = "tunic_hue_tint", .value = toml::bool_value(true) },
		{ .key = "tunic_blend_mode", .value = toml::string_value("screen") },
	};
	Cosmetics with_bad = cosmetics::read_toml_entries(tmem, &bad_entries, &warnings, "");
	assert(with_bad.keeps_every_game_color());
	assert(with_bad.tunic_blend_mode == HUE);
	assert(warnings.len() == 3);
}

fn void randomized_colors_are_bright_enough_to_see() @test
{
	Xoshiro256 prng = rng::xoshiro256_from_seed(1234);
	Cosmetics choices = cosmetics::GAME_DEFAULTS;
	for (int step = 0; step < 50; step++)
	{
		choices.randomize_color(NAVI_GLOW, &prng);
		Rgb color = choices.shown_color(NAVI_GLOW);
		assert(math::max(color.red, math::max(color.green, color.blue)) >= 190);
	}
}

fn void hue_saturation_and_brightness_convert_both_ways() @test
{
	Rgb original_color = { .red = 255, .green = 89, .blue = 61 };
	float[3] unit = original_color.to_unit_floats();
	Hsv hsv = cosmetics::hsv_from_unit_rgb(unit[0], unit[1], unit[2]);
	float[3] back = cosmetics::unit_rgb_from_hsv(hsv.hue_degrees, hsv.saturation, hsv.brightness);
	foreach (usz index, original : unit) assert(math::abs(original - back[index]) <= 0.0001f);
}

fn void the_tunic_blend_mode_is_not_a_color() @test
{
	// the seed keeps every game color, and Reset All leaves it
	Cosmetics choices = cosmetics::GAME_DEFAULTS;
	assert(choices.tunic_blend_mode == HUE);
	choices.tunic_blend_mode = OVERLAY;
	assert(choices.keeps_every_game_color());
	choices.choose_color(ZORA_TUNIC, { .red = 1, .green = 2, .blue = 3 });
	choices.reset_all_colors();
	assert(choices.keeps_every_game_color());
	assert(choices.tunic_blend_mode == OVERLAY);
}

// ---------------------------------------------------------------------------------------------------------------------
// What Zig checked at compile time, and the tables

fn void every_spec_is_in_key_order_and_names_a_row() @test
{
	assert(cosmetics::COLOR_OPTION_SPECS.len == cosmetics::COLOR_OPTION_COUNT);
	assert(cosmetics::COLOR_OPTION_COUNT == 16);
	foreach (usz index, spec : cosmetics::COLOR_OPTION_SPECS)
	{
		assert(spec.key.ordinal == index, "COLOR_OPTION_SPECS must be in ColorOptionKey order");
		if (spec.row_id.len == 0) continue;
		usz row_index = cosmetics::color_row_index(spec.row_id)!!;
		assert(cosmetics::is_in_row(spec.key, row_index));
		assert(spec.swatch_label.len > 0, "a color option in a row needs a swatch_label");
	}
	assert(!@ok(cosmetics::color_row_index("nope")));
	assert(cosmetics::color_row_index("hud")!! == 4);
	assert(!cosmetics::is_in_row(HEARTS, 0));
	assert(cosmetics::TUNIC_BLEND_MODE_LABELS.len == 3);
	assert(cosmetics::tunic_blend_mode_named("overlay")!! == OVERLAY);
	assert(!@ok(cosmetics::tunic_blend_mode_named("Hue")));
	assert(cosmetics::color_option_key_named("magic_meter")!! == MAGIC_METER);
	assert(!@ok(cosmetics::color_option_key_named("MAGIC_METER")));
}

fn void groups_are_told_apart() @test
{
	Cosmetics choices = cosmetics::GAME_DEFAULTS;
	choices.choose_color(HEARTS, { .red = 1, .green = 2, .blue = 3 });
	assert(choices.changes_hud_colors());
	assert(!choices.changes_navi_colors());
	assert(!choices.changes_tunic_colors());
	choices.choose_color(GORON_TUNIC_LINENS, { .red = 1, .green = 2, .blue = 3 });
	assert(choices.changes_tunic_colors());
	assert(choices.shown_color(GORON_TUNIC_LINENS).equals({ .red = 1, .green = 2, .blue = 3 }));
	assert(choices.shown_color(ZORA_TUNIC).equals(cosmetics::color_option_spec(ZORA_TUNIC).game_color));
	assert(!@ok(choices.chosen_color(ZORA_TUNIC)));
}

// ---------------------------------------------------------------------------------------------------------------------
// The baseline: every one of the 75 Zig seeds wrote this cosmetics.toml (seed-baseline/zig/seed_*/cosmetics.toml, all
// the same bytes).

// Escaped line by line, not a raw string: a Windows checkout (core.autocrlf) would put "\r" into a raw one.
const String BASELINE_COSMETICS_TOML =
	"# The cosmetics this seed was built with (a record: the window's Cosmetics tab decides what a rebuild uses).\n"
	"[cosmetics]\n"
	"# How things look in the game. Cosmetics never change where items are.\n"
	"# Each color is \"#RRGGBB\" or \"default\" (the game's own color).\n"
	"# Navi: Glow (game color #BAAD99)\n"
	"navi_glow = \"default\"\n"
	"# Navi: Enemy Glow (game color #FF0707)\n"
	"navi_red_glow = \"default\"\n"
	"# Tunics: Kokiri Tunic Leather (game color #687C5C)\n"
	"kokiri_tunic = \"default\"\n"
	"# Tunics: Kokiri Tunic Cloth (game color #7FA455)\n"
	"kokiri_tunic_cloth = \"default\"\n"
	"# Tunics: Kokiri Tunic Threading (game color #96B257)\n"
	"kokiri_tunic_threading = \"default\"\n"
	"# Tunics: Kokiri Tunic Linens (game color #E3D1B1)\n"
	"kokiri_tunic_linens = \"default\"\n"
	"# Tunics: Goron Tunic Leather (game color #705258)\n"
	"goron_tunic = \"default\"\n"
	"# Tunics: Goron Tunic Cloth (game color #BC2D34)\n"
	"goron_tunic_cloth = \"default\"\n"
	"# Tunics: Goron Tunic Threading (game color #CFA86A)\n"
	"goron_tunic_threading = \"default\"\n"
	"# Tunics: Goron Tunic Linens (game color #825E6A)\n"
	"goron_tunic_linens = \"default\"\n"
	"# Tunics: Zora Tunic Leather (game color #4E6498)\n"
	"zora_tunic = \"default\"\n"
	"# Tunics: Zora Tunic Cloth (game color #5D8ADB)\n"
	"zora_tunic_cloth = \"default\"\n"
	"# Tunics: Zora Tunic Threading (game color #596AB4)\n"
	"zora_tunic_threading = \"default\"\n"
	"# Tunics: Zora Tunic Linens (game color #D5D5D5)\n"
	"zora_tunic_linens = \"default\"\n"
	"# HUD: Hearts (game color #E6572C)\n"
	"hearts = \"default\"\n"
	"# HUD: Magic Meter (game color #2BA158)\n"
	"magic_meter = \"default\"\n"
	"# How the tunics take their colors, as an image editor's blend mode: \"multiply\", \"overlay\" or \"hue\" (default).\n"
	"tunic_blend_mode = \"hue\"\n";

fn void the_default_cosmetics_write_the_baseline_file() @test => @pool()
{
	Cosmetics defaults = cosmetics::GAME_DEFAULTS;
	String text = cosmetics::seed_folder_file_text(tmem, &defaults);
	assert(text == BASELINE_COSMETICS_TOML, "cosmetics.toml differs from the Zig baseline:\n%s", text);
}

// ---------------------------------------------------------------------------------------------------------------------
// Against the Zig reference (cosmetics_zig_values.c3)

fn void hex_codes_parse_like_zig() @test
{
	foreach (zig_case : cosmetics_zig_values::HEX_CODE_CASES)
	{
		Rgb? parsed = cosmetics::parse_hex_code(zig_case.text);
		if (catch parsed)
		{
			assert(!zig_case.is_valid, "%s should parse", zig_case.text);
			continue;
		}
		assert(zig_case.is_valid, "%s should not parse", zig_case.text);
		assert(parsed.equals({ .red = zig_case.red, .green = zig_case.green, .blue = zig_case.blue }), "%s", zig_case.text);
	}
}

fn float float_of(uint bits) @local => bitcast(bits, float);
fn uint bits_of(float value) @local => bitcast(value, uint);

fn void color_conversions_match_zig_bit_for_bit() @test
{
	$assert cosmetics_zig_values::UNIT_RGB_FROM_HSV_CASES.len == cosmetics_zig_values::RGB_FROM_HSV_RESULTS.len;
	foreach (usz index, row : cosmetics_zig_values::UNIT_RGB_FROM_HSV_CASES)
	{
		float[3] unit = cosmetics::unit_rgb_from_hsv(float_of(row[0]), float_of(row[1]), float_of(row[2]));
		for (usz channel = 0; channel < 3; channel++)
		{
			assert(bits_of(unit[channel]) == row[3 + channel], "unit_rgb_from_hsv case %d channel %d: %x, Zig %x", index,
				channel, bits_of(unit[channel]), row[3 + channel]);
		}
		Rgb color = cosmetics::rgb_from_hsv(float_of(row[0]), float_of(row[1]), float_of(row[2]));
		uint packed = (uint)color.red << 16 | (uint)color.green << 8 | color.blue;
		assert(packed == cosmetics_zig_values::RGB_FROM_HSV_RESULTS[index], "rgb_from_hsv case %d: %06x", index, packed);
	}
	foreach (usz index, row : cosmetics_zig_values::HSV_FROM_UNIT_RGB_CASES)
	{
		Hsv hsv = cosmetics::hsv_from_unit_rgb(float_of(row[0]), float_of(row[1]), float_of(row[2]));
		assert(bits_of(hsv.hue_degrees) == row[3], "hsv_from_unit_rgb case %d hue", index);
		assert(bits_of(hsv.saturation) == row[4], "hsv_from_unit_rgb case %d saturation", index);
		assert(bits_of(hsv.brightness) == row[5], "hsv_from_unit_rgb case %d brightness", index);
	}
	// to_unit_floats made the first 512 inputs (red, green, blue each from 0, 1, 37, 89, 128, 200, 254, 255)
	char[8] channel_values = { 0, 1, 37, 89, 128, 200, 254, 255 };
	usz case_index = 0;
	foreach (red : channel_values)
	{
		foreach (green : channel_values)
		{
			foreach (blue : channel_values)
			{
				Rgb color = { .red = red, .green = green, .blue = blue };
				float[3] unit = color.to_unit_floats();
				uint[6] row = cosmetics_zig_values::HSV_FROM_UNIT_RGB_CASES[case_index++];
				assert(bits_of(unit[0]) == row[0] && bits_of(unit[1]) == row[1] && bits_of(unit[2]) == row[2]);
			}
		}
	}
}

fn void randomized_colors_match_zig() @test
{
	foreach (usz seed_index, seed : cosmetics_zig_values::RANDOMIZE_SEEDS)
	{
		Xoshiro256 prng = rng::xoshiro256_from_seed(seed);
		Cosmetics choices = cosmetics::GAME_DEFAULTS;
		for (usz step = 0; step < 40; step++)
		{
			ColorOptionKey key = ColorOptionKey::from_ordinal(step % cosmetics::COLOR_OPTION_COUNT);
			choices.randomize_color(key, &prng);
			Rgb color = choices.shown_color(key);
			uint packed = (uint)color.red << 16 | (uint)color.green << 8 | color.blue;
			assert(packed == cosmetics_zig_values::RANDOMIZE_SHOWN_COLORS[seed_index][step], "seed %d step %d", seed, step);
		}
	}
}

<* The warnings, one per line, each ending in '\n' (as the Zig data joins them). *>
fn String joined_warnings(List{String}* warnings) @local
{
	DString joined;
	joined.init(tmem);
	foreach (line : *warnings)
	{
		joined.append(line);
		joined.append('\n');
	}
	return joined.str_view();
}

fn void cosmetics_tables_read_and_write_like_zig() @test
{
	foreach (usz index, zig_case : cosmetics_zig_values::TOML_CASES)
	{
		@pool()
		{
			toml::Document document = toml::parse(tmem, zig_case.input)!!;
			List{String} warnings;
			warnings.init(tmem);
			Cosmetics choices = cosmetics::read_toml_entries(tmem, document.table("cosmetics")!!.entries.array_view(),
				&warnings, "p: ");
			assert(joined_warnings(&warnings) == zig_case.warnings, "case %d warnings:\n%s", index, joined_warnings(&warnings));
			String written = cosmetics::seed_folder_file_text(tmem, &choices);
			assert(written == zig_case.written, "case %d written:\n%s", index, written);
		};
	}
}

fn void seed_folder_files_read_like_zig() @test => @pool()
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String root = fs::join(tmem, (String)temporary_root, string::tformat("goggles_cosmetics_test_%d", (long)time::now()));
	fs::delete_tree(root)!!;
	defer (void)fs::delete_tree(root);
	foreach (usz index, zig_case : cosmetics_zig_values::SEED_FOLDER_CASES)
	{
		String folder = fs::join(tmem, root, string::tformat("case_%d", index));
		fs::make_path(folder)!!;
		String file = fs::join(tmem, folder, cosmetics::FILE_NAME_IN_SEED_FOLDER);
		if (zig_case.has_file) fs::write_all(file, zig_case.file_text)!!;
		if (zig_case.folder_instead) fs::make_path(file)!!;
		List{String} warnings;
		warnings.init(tmem);
		Cosmetics choices = cosmetics::read_seed_folder_file(tmem, folder, &warnings);
		assert(joined_warnings(&warnings) == zig_case.warnings, "case %d warnings:\n%s", index, joined_warnings(&warnings));
		String written = cosmetics::seed_folder_file_text(tmem, &choices);
		assert(written == zig_case.written, "case %d written:\n%s", index, written);
	}
}
