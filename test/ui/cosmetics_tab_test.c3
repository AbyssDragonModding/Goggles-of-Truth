// Tests for goggles::ui::cosmetics_tab (src/ui/cosmetics_tab.c3). Zig's CosmeticsTab.zig has no tests. These run the
// tab's pure parts without a window: the picker's color to bytes (unit_to_byte, rgb_from_unit_color), the swatch
// colors (unit_color), the code beside a swatch (color_code_text), the model update (update_colors) over a fixed
// sequence of every message with four seeded random sources, the cosmetics.toml those colors write, the save timer
// and the action names. The whole dump is compared line for line with what a throwaway Zig program printed from the
// frozen reference (test/ui/cosmetics_tab_zig_values.c3).
module goggles::tests::ui::cosmetics_tab;
import goggles::ui::cosmetics_tab, goggles::settings::cosmetics, goggles::core::rng;
import goggles::tests::ui::cosmetics_tab_zig_values;
import std::collections::list;

fn ulong fnv_of(String data) @local
{
	ulong digest = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		digest ^= byte;
		digest *= 0x100000001b3;
	}
	return digest;
}

<* Zig's tag name of a message kind (the dump prints it). *>
fn String zig_message_name(CosmeticsMessageKind kind) @local
{
	switch (kind)
	{
		case TIMER_TICKED: return "timer_ticked";
		case COLOR_PICKED: return "color_picked";
		case RANDOMIZE_REQUESTED: return "randomize_requested";
		case GAME_COLOR_REQUESTED: return "game_color_requested";
		case RANDOMIZE_ROW_REQUESTED: return "randomize_row_requested";
		case GAME_COLORS_OF_ROW_REQUESTED: return "game_colors_of_row_requested";
		case RANDOMIZE_ALL_REQUESTED: return "randomize_all_requested";
		case RESET_ALL_REQUESTED: return "reset_all_requested";
		case TUNIC_BLEND_MODE_CHOSEN: return "tunic_blend_mode_chosen";
		// not in the Zig reference (its sequence never sends it)
		case NEW_COLORS_EACH_SEED_SWITCHED: return "new_colors_each_seed_switched";
	}
}

<* The harness's fixed message sequence (messageSequence). *>
fn CosmeticsMessage[] message_sequence()
{
	List{CosmeticsMessage} list;
	list.init(tmem);
	ColorOptionKey[] keys = ColorOptionKey::values[..];
	foreach (key : keys) list.push({ .kind = RANDOMIZE_REQUESTED, .key = key });
	list.push({ .kind = COLOR_PICKED, .key = keys[0], .color = { 0, 0, 0 } });
	list.push({ .kind = COLOR_PICKED, .key = keys[1], .color = { 18, 52, 86 } });
	list.push({ .kind = COLOR_PICKED, .key = keys[1], .color = { 18, 52, 86 } });
	list.push({ .kind = GAME_COLOR_REQUESTED, .key = keys[2] });
	for (usz row = 0; row < cosmetics::COLOR_ROW_SPECS.len; row++) list.push({ .kind = RANDOMIZE_ROW_REQUESTED, .row_index = row });
	list.push({ .kind = GAME_COLORS_OF_ROW_REQUESTED, .row_index = 0 });
	list.push({ .kind = GAME_COLORS_OF_ROW_REQUESTED, .row_index = cosmetics::COLOR_ROW_SPECS.len - 1 });
	list.push({ .kind = RANDOMIZE_ALL_REQUESTED });
	list.push({ .kind = TUNIC_BLEND_MODE_CHOSEN, .blend_mode = OVERLAY });
	list.push({ .kind = TUNIC_BLEND_MODE_CHOSEN, .blend_mode = OVERLAY });
	list.push({ .kind = TUNIC_BLEND_MODE_CHOSEN, .blend_mode = HUE });
	list.push({ .kind = RESET_ALL_REQUESTED });
	list.push({ .kind = RANDOMIZE_ALL_REQUESTED });
	return list.array_view();
}

const ulong[4] SEEDS = { 1, 2, 0xDEADBEEF, 0xFFFF_FFFF_FFFF_FFFF };

fn void append_state(DString* out, Cosmetics* chosen) @local
{
	foreach (key : ColorOptionKey::values)
	{
		HexCodeText hex = chosen.shown_color(key).hex_code();
		out.appendf("%s%s", @ok(chosen.chosen_color(key)) ? "*" : "=", hex.text());
	}
	out.appendf(" %s\n", chosen.tunic_blend_mode.toml_key);
}

fn uint float_bits(float value) @local => bitcast(value, uint);

<* The same lines as the harness's dumpCosmetics. *>
fn String cosmetics_dump() @local
{
	DString out = dstring::temp();
	for (uint k = 0; k <= 255; k++)
	{
		float x = (float)k / 255.0f;
		out.appendf("U %08x %d\n", float_bits(x), cosmetics_tab::unit_to_byte(x));
		float below = bitcast(float_bits(x) - 1, float);
		if (k > 0) out.appendf("U %08x %d\n", float_bits(below), cosmetics_tab::unit_to_byte(below));
		float half = ((float)k + 0.5f) / 255.0f;
		out.appendf("U %08x %d\n", float_bits(half), cosmetics_tab::unit_to_byte(half));
	}
	float[*] odd = { -0.0f, -1.0f, -0.001f, 1.0001f, 2.5f, 1e30f, -1e30f, bitcast(0x7f80_0000u, float), bitcast(0xff80_0000u, float), bitcast(0x7fc0_0000u, float) };
	foreach (x : odd) out.appendf("U %08x %d\n", float_bits(x), cosmetics_tab::unit_to_byte(x));
	Rgb triple = cosmetics_tab::rgb_from_unit_color(0.1f, 0.5f, 0.9f);
	out.appendf("T %d %d %d\n", triple.red, triple.green, triple.blue);
	Cosmetics defaults = cosmetics::GAME_DEFAULTS;
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		float[4] unit = cosmetics_tab::unit_color(spec.game_color);
		out.appendf("C %s %08x %08x %08x %08x %s\n", spec.key.toml_key, float_bits(unit[0]), float_bits(unit[1]),
			float_bits(unit[2]), float_bits(unit[3]), cosmetics_tab::color_code_text(tmem, &defaults, spec.key));
	}
	foreach (seed : SEEDS)
	{
		Xoshiro256 random = rng::xoshiro256_from_seed(seed);
		Cosmetics chosen = cosmetics::GAME_DEFAULTS;
		out.appendf("seed %x\n", seed);
		foreach (message : message_sequence())
		{
			bool changed = cosmetics_tab::update_colors(&chosen, message, &random);
			out.appendf("M %s %d ", zig_message_name(message.kind), changed ? 1 : 0);
			append_state(&out, &chosen);
		}
		foreach (spec : cosmetics::COLOR_OPTION_SPECS)
		{
			out.appendf("K %s %s\n", spec.key.toml_key, cosmetics_tab::color_code_text(tmem, &chosen, spec.key));
		}
		String text = cosmetics::seed_folder_file_text(tmem, &chosen);
		out.appendf("F %d %x\n%s", text.len, fnv_of(text), text);
	}
	String events = "tmtttttmttmttttttmtttmtmtmttttttt";
	SaveTimer timer;
	out.append("timer");
	foreach (index, event : events)
	{
		if (event == 'm')
		{
			timer.mark_changed();
			continue;
		}
		if (timer.tick()) out.appendf(" %d", index);
	}
	out.append("\n");
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		String name = string::tformat("%s%s", cosmetics_tab::RANDOMIZE_ACTION_PREFIX, spec.key.toml_key);
		ColorOptionKey? key = cosmetics_tab::option_of_action(name, cosmetics_tab::RANDOMIZE_ACTION_PREFIX);
		out.appendf("A %s %s\n", name, @ok(key) ? key!!.toml_key : "-");
	}
	foreach (row : cosmetics::COLOR_ROW_SPECS)
	{
		String name = string::tformat("%s%s", cosmetics_tab::GAME_COLORS_OF_ROW_ACTION_PREFIX, row.id);
		usz? index = cosmetics_tab::row_of_action(name, cosmetics_tab::GAME_COLORS_OF_ROW_ACTION_PREFIX);
		if (try index) { out.appendf("R %s %d\n", name, index); } else { out.appendf("R %s null\n", name); }
	}
	out.appendf("A cosmetic.randomize.nope %s\n", @ok(cosmetics_tab::option_of_action("cosmetic.randomize.nope", cosmetics_tab::RANDOMIZE_ACTION_PREFIX)) ? "?" : "-");
	out.appendf("R cosmetic.default_row.nope %s\n", @ok(cosmetics_tab::row_of_action("cosmetic.default_row.nope", cosmetics_tab::GAME_COLORS_OF_ROW_ACTION_PREFIX)) ? "?" : "null");
	return out.str_view();
}

<* Compares two dumps line by line and names the first line that differs. *>
fn void assert_same_lines(String made, String expected) @local
{
	String[] made_lines = made.tsplit("\n");
	String[] expected_lines = expected.tsplit("\n");
	usz count = (usz)min(made_lines.len, expected_lines.len);
	for (usz index = 0; index < count; index++)
	{
		assert(made_lines[index] == expected_lines[index], "line %d: C3 \"%s\", Zig \"%s\"", index + 1, made_lines[index], expected_lines[index]);
	}
	assert(made_lines.len == expected_lines.len, "C3 made %d lines, Zig %d", made_lines.len, expected_lines.len);
}

fn void the_tabs_colors_codes_saved_file_and_actions_come_out_as_zigs() @test => @pool()
{
	// why without '\r': the dump is a raw string, and a Windows checkout (core.autocrlf) puts "\r" into it
	assert_same_lines(cosmetics_dump(), cosmetics_tab_zig_values::COSMETICS_DUMP.treplace("\r", ""));
}

fn void a_picked_color_equal_to_the_shown_one_changes_nothing() @test
{
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	Xoshiro256 random = rng::xoshiro256_from_seed(5);
	Rgb game_color = cosmetics::color_option_spec(NAVI_GLOW).game_color;
	assert(!cosmetics_tab::update_colors(&chosen, { .kind = COLOR_PICKED, .key = NAVI_GLOW, .color = game_color }, &random));
	// the game's own color stays the game's own (not chosen), so the code still says so
	assert(!@ok(chosen.chosen_color(NAVI_GLOW)));
	assert(cosmetics_tab::update_colors(&chosen, { .kind = COLOR_PICKED, .key = NAVI_GLOW, .color = { 1, 2, 3 } }, &random));
	@pool()
	{
		assert(cosmetics_tab::color_code_text(tmem, &chosen, NAVI_GLOW) == "#010203");
	};
	assert(!cosmetics_tab::update_colors(&chosen, { .kind = TIMER_TICKED }, &random));
}

fn void reset_all_keeps_the_blend_mode() @test
{
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	Xoshiro256 random = rng::xoshiro256_from_seed(9);
	assert(cosmetics_tab::update_colors(&chosen, { .kind = TUNIC_BLEND_MODE_CHOSEN, .blend_mode = OVERLAY }, &random));
	assert(cosmetics_tab::update_colors(&chosen, { .kind = RANDOMIZE_ALL_REQUESTED }, &random));
	assert(!chosen.keeps_every_game_color());
	assert(cosmetics_tab::update_colors(&chosen, { .kind = RESET_ALL_REQUESTED }, &random));
	assert(chosen.keeps_every_game_color());
	assert(chosen.tunic_blend_mode == OVERLAY);
}

fn void new_colors_for_each_seed_change_navi_and_the_tunics_only() @test
{
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	chosen.choose_color(HEARTS, { 1, 2, 3 });
	Xoshiro256 random = rng::xoshiro256_from_seed(11);
	// switched off: the chosen colors stay
	Cosmetics before = chosen;
	assert(!cosmetics_tab::roll_colors_for_new_seed(&chosen, false, &random));
	assert(chosen.equals(&before));
	// switched on: Navi and every tunic part get a color, the hearts and magic meter keep theirs
	assert(cosmetics_tab::roll_colors_for_new_seed(&chosen, true, &random));
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		bool rolled = spec.group == "Navi" || spec.group == "Tunics";
		if (rolled) assert(@ok(chosen.chosen_color(spec.key)), "%s kept the game's color", spec.key.toml_key);
	}
	assert(chosen.chosen_color(HEARTS)!!.equals({ 1, 2, 3 }));
	assert(!@ok(chosen.chosen_color(MAGIC_METER)));
	assert(chosen.tunic_blend_mode == before.tunic_blend_mode);
	// the next seed gets other colors
	Cosmetics first_seed = chosen;
	assert(cosmetics_tab::roll_colors_for_new_seed(&chosen, true, &random));
	assert(!chosen.equals(&first_seed));
	// the switch isn't a color: the colors' update leaves it to the tab
	assert(!cosmetics_tab::update_colors(&chosen, { .kind = NEW_COLORS_EACH_SEED_SWITCHED, .on = true }, &random));
}

fn void the_file_is_saved_after_half_a_second_without_a_change() @test
{
	SaveTimer timer;
	assert(!timer.tick());
	timer.mark_changed();
	for (int tick = 1; tick < 5; tick++) assert(!timer.tick());
	assert(timer.tick());
	// saved: nothing more until the next change
	assert(!timer.tick());
	assert(!timer.colors_unsaved);
}
