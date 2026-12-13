// Tests for goggles::ui::tunic_preview_popup (src/ui/tunic_preview_popup.c3). Zig's TunicPreviewPopup.zig has no
// tests. These run the popup's pure parts without a window: which tile each color option shows (shown_of_option), the
// title, where the popup goes under a swatch or beside the color picker, its size, and the status line. With the game
// (the romfs path below) they also load the textures through the popup's own loader thread and hash the blended
// preview pictures of four seeded color sets in every blend mode. The dump is compared line for line with what a
// throwaway Zig program printed from the frozen reference (test/ui/tunic_preview_popup_zig_values.c3).
module goggles::tests::ui::tunic_preview_popup;
import goggles::ui::tunic_preview_popup, goggles::ui::cosmetics_tab, goggles::generator::tunic_preview;
import goggles::settings::cosmetics, goggles::core::rng, goggles::core::fs;
import goggles::tests::ui::tunic_preview_popup_zig_values, goggles::tests::ui::cosmetics_tab;
import std::thread, std::io;
import raven;

<* The extracted game the picture part reads; the test skips that part when it is missing. *>
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

fn ulong fnv_of(char[] data) @local
{
	ulong digest = 0xcbf29ce484222325;
	foreach (byte : data)
	{
		digest ^= byte;
		digest *= 0x100000001b3;
	}
	return digest;
}

fn uint float_bits(float value) @local => bitcast(value, uint);

<* Zig's tag name of a blend mode. *>
fn String zig_mode_name(TunicBlendMode mode) @local => mode.toml_key;

<* Zig's error name of a load fault. *>
fn String zig_load_error_name(fault failure) @local
{
	if (failure == tunic_preview::NO_GAME) return "NoGame";
	if (failure == tunic_preview::UNREADABLE) return "Unreadable";
	if (failure == mem::OUT_OF_MEMORY) return "OutOfMemory";
	return "?";
}

<* The same lines as the harness's dumpPopup, without the game. *>
fn String popup_dump_without_game() @local
{
	DString out = dstring::temp();
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		Shown? shown = tunic_preview_popup::shown_of_option(spec.key);
		if (catch shown)
		{
			out.appendf("S %s -\n", spec.key.toml_key);
			continue;
		}
		out.appendf("S %s %d %d\n", spec.key.toml_key, shown.preview_index, shown.tile_index);
		foreach (mode : TunicBlendMode::values)
		{
			out.appendf("T %s\n", tunic_preview_popup::title_text(tmem, shown, mode));
		}
	}
	float[*] ys = { 0, 7.5, 100, 500, 540.25, 900, -20 };
	float[*] heights = { 460, 300, 0 };
	float[*] windows = { 0, -1, 480, 600, 1000, 1080 };
	foreach (y : ys)
	{
		foreach (height : heights)
		{
			foreach (window : windows)
			{
				out.appendf("Y %08x %08x\n", float_bits(tunic_preview_popup::popup_y_under_swatch(y, 22, height, window)),
					float_bits(tunic_preview_popup::popup_x_beside_picker(y, 330, height, window)));
			}
		}
	}
	float[2][*] desired = { { 0, 0 }, { 300, 100 }, { 100, 500 }, { 282, 460 }, { -5, 1000 }, { 282.5, 459.75 } };
	foreach (size : desired)
	{
		float[2] placed = tunic_preview_popup::placing_size(size[0], size[1]);
		out.appendf("D %08x %08x\n", float_bits(placed[0]), float_bits(placed[1]));
	}
	fault[*] failures = { tunic_preview::NO_GAME, tunic_preview::UNREADABLE, mem::OUT_OF_MEMORY };
	bool[2] both = { false, true };
	foreach (is_loading : both)
	{
		for (int failure_index = -1; failure_index < 3; failure_index++)
		{
			bool has_failure = failure_index >= 0;
			fault failure;
			if (has_failure) failure = failures[failure_index];
			foreach (shows : both)
			{
				out.appendf("Z %d %s %d %s\n", is_loading ? 1 : 0, has_failure ? zig_load_error_name(failure) : "-",
					shows ? 1 : 0, tunic_preview_popup::status_text(is_loading, has_failure, failure, shows));
			}
		}
	}
	return out.str_view();
}

<* Loads `game_path` through the popup's own loader thread and waits for it. *>
fn void load_with_popup(TunicPreviewPopup* popup, String game_path) @local
{
	popup.ensure_loading(game_path);
	while (!popup.poll_loader()) (void)thread::sleep_ms(5);
}

<* The harness's dumpTiles. *>
fn void append_tiles(DString* out, PreviewPictures* pictures, Cosmetics* chosen, ulong seed) @local
{
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		Shown? shown = tunic_preview_popup::shown_of_option(spec.key);
		if (catch shown) continue;
		RgbaTile? tile = pictures.blended_tile(tmem, shown.preview_index, shown.tile_index, chosen);
		if (catch tile)
		{
			out.appendf("P %x %s %s none\n", seed, zig_mode_name(chosen.tunic_blend_mode), spec.key.toml_key);
			continue;
		}
		out.appendf("P %x %s %s %dx%d %x\n", seed, zig_mode_name(chosen.tunic_blend_mode), spec.key.toml_key,
			tile.width, tile.height, fnv_of(tile.pixels));
	}
}

<* Compares two dumps line by line and names the first line that differs. *>
fn void assert_same_lines(String[] made_lines, String[] expected_lines) @local
{
	usz count = (usz)min(made_lines.len, expected_lines.len);
	for (usz index = 0; index < count; index++)
	{
		assert(made_lines[index] == expected_lines[index], "line %d: C3 \"%s\", Zig \"%s\"", index + 1, made_lines[index], expected_lines[index]);
	}
	assert(made_lines.len == expected_lines.len, "C3 made %d lines, Zig %d", made_lines.len, expected_lines.len);
}

<* The Zig dump. *>
// why without '\r': the dump is a raw string, and a Windows checkout (core.autocrlf) puts "\r" into it
fn String zig_dump() @local => tunic_preview_popup_zig_values::POPUP_DUMP.treplace("\r", "");

<* The Zig dump's lines up to the first game line ("L ..."): the part that needs no game. *>
fn String[] zig_lines_without_game() @local
{
	String[] lines = zig_dump().tsplit("\n");
	foreach (index, line : lines)
	{
		if (line.starts_with("L ")) return lines[:index];
	}
	return lines;
}

fn void the_shown_tiles_titles_places_sizes_and_status_lines_come_out_as_zigs() @test => @pool()
{
	String[] made = popup_dump_without_game().tsplit("\n");
	// the made dump ends with a newline: drop the empty last piece to compare lines
	assert_same_lines(made[:made.len - 1], zig_lines_without_game());
}

fn void the_preview_pictures_of_the_game_come_out_as_zigs() @test => @pool()
{
	if (!fs::is_dir(GAME_ROMFS))
	{
		io::printn("(skipped: the game's romfs isn't at the test's path)");
		return;
	}
	DString out = dstring::temp();
	out.append(popup_dump_without_game());
	TunicPreviewPopup popup = { .allocator = mem, .texture = (Texture)raven::INVALID_ID };
	// drop_pictures rather than free: free also destroys the texture, a Raven call (this test binary runs without
	// raven.dll); no texture is made here
	defer popup.drop_pictures();
	load_with_popup(&popup, "Z:/no/such/game");
	assert(popup.has_load_failure);
	out.appendf("L %s\n", zig_load_error_name(popup.load_failure));
	load_with_popup(&popup, GAME_ROMFS);
	assert(!popup.has_load_failure && popup.pictures);
	foreach (seed : goggles::tests::ui::cosmetics_tab::SEEDS)
	{
		Xoshiro256 random = rng::xoshiro256_from_seed(seed);
		Cosmetics chosen = cosmetics::GAME_DEFAULTS;
		foreach (message : goggles::tests::ui::cosmetics_tab::message_sequence()) (void)goggles::ui::cosmetics_tab::update_colors(&chosen, message, &random);
		foreach (mode : TunicBlendMode::values)
		{
			chosen.tunic_blend_mode = mode;
			append_tiles(&out, popup.pictures, &chosen, seed);
		}
	}
	Cosmetics game_colors = cosmetics::GAME_DEFAULTS;
	append_tiles(&out, popup.pictures, &game_colors, 0);
	String[] made = out.str_view().tsplit("\n");
	String[] expected = zig_dump().tsplit("\n");
	assert_same_lines(made, expected);
}

fn void the_pictures_of_the_same_game_are_not_read_twice() @test
{
	TunicPreviewPopup popup = { .allocator = mem, .texture = (Texture)raven::INVALID_ID };
	// drop_pictures rather than free: free also destroys the texture, a Raven call (this test binary runs without
	// raven.dll); no texture is made here
	defer popup.drop_pictures();
	load_with_popup(&popup, "Z:/no/such/game");
	assert(popup.has_load_failure && popup.load_failure == tunic_preview::NO_GAME);
	// the same game again: nothing starts
	popup.ensure_loading("Z:/no/such/game");
	assert(!popup.loader);
	// another game: a new load starts
	popup.ensure_loading("Z:/no/other/game");
	assert(popup.loader);
	while (!popup.poll_loader()) (void)thread::sleep_ms(5);
	assert(popup.pictures_game_path == "Z:/no/other/game");
	// dropping twice (the window's closing frees the popup twice, as Zig did) frees the game path once
	popup.drop_pictures();
	popup.drop_pictures();
	assert(!popup.pictures_game_path.ptr && !popup.pictures);
	// and a new load after a drop starts as the first one did
	load_with_popup(&popup, "Z:/no/such/game");
	assert(popup.has_load_failure && popup.pictures_game_path == "Z:/no/such/game");
}
