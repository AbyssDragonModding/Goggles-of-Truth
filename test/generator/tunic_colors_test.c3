// Tests for goggles::generator::tunic_colors (src/generator/tunic_colors.c3).
//
// The first tests are tunic_colors.zig's own. The rest compare against what a throwaway program built from the frozen
// tunic_colors.zig (release 0.8.9, Zig 0.17.1, ReleaseFast) printed, in the same line format (the `dump_*` functions
// print what the harness printed):
// - the color math: every hue, saturation, brightness and part share over a color grid, the three blends' raw floats
//   over base and top grids, recolor_picture of a 32x32x32 color grid for every texture, mode and color pair (with and
//   without see-through texels), and halving random pictures down to 1x1;
// - the game's 14 tunic textures (read from the extracted romfs): each decoded, then recolored in every blend mode with
//   five color pairs (the whole rebuilt file's length and digest);
// - patch_tunic_colors end to end (World, PatchSet and the real size table) for six cosmetics choices, on one thread
//   and on threads::target_thread_count() threads: what it logs and emits, and the size table's entries for the copies.
// The romfs tests return early when the extracted romfs is missing, so the suite runs on any computer.
module goggles::tests::generator::tunic_colors;
import goggles::generator::tunic_colors;
import goggles::generator::patchset;
import goggles::settings::cosmetics;
import goggles::game::world;
import goggles::formats::restbl;
import goggles::formats::bc1;
import goggles::core::fs;
import goggles::core::progress;
import goggles::core::threads;
import std::io;
import std::math;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

// ---------------------------------------------------------------------------------------- tunic_colors.zig's tests

fn bool approx_equal(float wanted, float got, float tolerance) @local => math::abs(wanted - got) <= tolerance;

fn void hue_saturation_and_brightness_of_a_few_colors() @test
{
	tunic_colors::Hsv green = tunic_colors::hsv_from_unit_rgb(0, 1, 0);
	assert(approx_equal(120, green.hue, 0.01f));
	assert(approx_equal(1, green.saturation, 0.01f));
	tunic_colors::Hsv grey = tunic_colors::hsv_from_unit_rgb(0.5f, 0.5f, 0.5f);
	assert(approx_equal(0, grey.saturation, 0.01f));
	assert(approx_equal(0.5f, grey.brightness, 0.01f));
	assert(approx_equal(-20, tunic_colors::hue_difference(350, 10), 0.01f));
}

<* The first part, in any texture, for `option`. Zig: partOfOption. *>
fn FabricPart* part_of_option(ColorOptionKey option) @local
{
	foreach (&tunic : tunic_colors::TUNIC_TEXTURES)
	{
		foreach (&part : tunic.parts)
		{
			if (part.option == option) return part;
		}
	}
	return null;
}

fn void the_goron_tunics_red_is_fabric_and_its_gold_trim_isnt() @test
{
	FabricPart* goron = part_of_option(GORON_TUNIC);
	assert(goron != null);
	assert(tunic_colors::fabric_share({ .hue = 355, .saturation = 0.3f, .brightness = 0.2f }, goron) == 1.0f);
	assert(tunic_colors::fabric_share({ .hue = 35, .saturation = 0.5f, .brightness = 0.6f }, goron) == 0.0f);
	// nearly grey: little share whatever its hue
	assert(tunic_colors::fabric_share({ .hue = 350, .saturation = 0.02f, .brightness = 0.5f }, goron) < 0.2f);
}

fn void the_goron_cloths_gold_trim_is_its_threading_part_not_its_red_cloth() @test
{
	FabricPart* cloth = part_of_option(GORON_TUNIC_CLOTH);
	FabricPart* threading = part_of_option(GORON_TUNIC_THREADING);
	assert(cloth != null && threading != null);
	tunic_colors::Hsv gold = { .hue = 37, .saturation = 0.49f, .brightness = 0.54f };
	tunic_colors::Hsv red = { .hue = 357, .saturation = 0.6f, .brightness = 0.4f };
	assert(tunic_colors::fabric_share(gold, threading) == 1.0f);
	assert(tunic_colors::fabric_share(gold, cloth) == 0.0f);
	assert(tunic_colors::fabric_share(red, cloth) == 1.0f);
	assert(tunic_colors::fabric_share(red, threading) == 0.0f);
}

fn void a_textures_part_left_at_the_game_color_keeps_its_texels() @test
{
	TunicTexture* goron_cloth = null;
	foreach (&tunic : tunic_colors::TUNIC_TEXTURES)
	{
		if (tunic.parts.len == 2)
		{
			goron_cloth = tunic;
			break;
		}
	}
	assert(goron_cloth != null);
	// a red texel and a gold one; only the gold (threading) part gets a color
	Rgb8 red_texel = { 140, 30, 35 };
	Rgb8 gold_texel = { 138, 112, 71 };
	Rgb8[2] texels = { red_texel, gold_texel };
	Picture picture = { .width = 2, .height = 1, .texels = &texels };
	ChosenPartColors chosen_colors;
	chosen_colors[1] = { .is_chosen = true, .color = { .red = 60, .green = 90, .blue = 220 } };
	tunic_colors::recolor_picture(picture, goron_cloth, chosen_colors, MULTIPLY);
	assert(picture.texels[0] == red_texel);
	assert(picture.texels[1][2] > picture.texels[1][0]);
}

fn void every_tunic_blend_mode_keeps_darker_texels_darker() @test
{
	float[3] typical_rgb = { (float)(52.0 / 255.0), (float)(62.0 / 255.0), (float)(46.0 / 255.0) };
	float[3] darker_rgb = { typical_rgb[0] / 2, typical_rgb[1] / 2, typical_rgb[2] / 2 };
	Rgb chosen = { .red = 40, .green = 60, .blue = 200 };
	foreach (blend_mode : TunicBlendMode::values)
	{
		Recoloring recoloring = { .blend_mode = blend_mode, .swatch = chosen.to_unit_floats() };
		float[3] recolored = recoloring.blended_texel(typical_rgb);
		assert(tunic_colors::luminosity_of(recoloring.blended_texel(darker_rgb)) < tunic_colors::luminosity_of(recolored));
		// the chosen color shows: blue is the largest channel
		assert(recolored[2] > recolored[0] && recolored[2] > recolored[1]);
	}
}

// Reference values for the image-editor blends, from an independent implementation of the W3C Compositing and
// Blending spec: Chrome's canvas (globalCompositeOperation "multiply", "overlay" and "hue"; Skia's blending), each base
// color filled, then each top color filled over it in the mode, the pixel read back. Row `b`, entry `t` is base
// BLEND_REFERENCE_BASES[b] under top BLEND_REFERENCE_TOPS[t]. The bases include typical tunic texels (#343E2E,
// #978B76, #8A7047), bright ones that make Hue's ClipColor pull channels above 1 and below 0, and greys.
const char[3][8] BLEND_REFERENCE_BASES = { { 52, 62, 46 }, { 151, 139, 118 }, { 138, 112, 71 }, { 106, 28, 32 }, { 32, 48, 96 }, { 240, 232, 32 }, { 16, 16, 16 }, { 192, 192, 192 } };
const char[3][6] BLEND_REFERENCE_TOPS = { { 48, 80, 200 }, { 216, 192, 64 }, { 64, 224, 224 }, { 144, 64, 208 }, { 255, 255, 0 }, { 128, 128, 128 } };

struct BlendReference
{
	TunicBlendMode blend_mode;
	char[3][6][8] blended;
}

const BlendReference[3] BLEND_REFERENCES = {
	{ .blend_mode = MULTIPLY, .blended = {
		{ { 10, 20, 36 }, { 44, 47, 12 }, { 13, 55, 41 }, { 30, 16, 38 }, { 52, 62, 0 }, { 26, 31, 23 } },
		{ { 29, 44, 93 }, { 128, 105, 30 }, { 38, 122, 104 }, { 85, 35, 96 }, { 151, 139, 0 }, { 76, 70, 59 } },
		{ { 26, 35, 56 }, { 117, 84, 18 }, { 35, 98, 63 }, { 78, 28, 58 }, { 138, 112, 0 }, { 69, 56, 36 } },
		{ { 20, 9, 25 }, { 90, 21, 8 }, { 27, 25, 28 }, { 60, 7, 26 }, { 106, 28, 0 }, { 53, 14, 16 } },
		{ { 6, 15, 75 }, { 27, 36, 24 }, { 8, 42, 84 }, { 18, 12, 78 }, { 32, 48, 0 }, { 16, 24, 48 } },
		{ { 45, 73, 25 }, { 203, 174, 8 }, { 60, 203, 28 }, { 135, 58, 26 }, { 240, 232, 0 }, { 120, 116, 16 } },
		{ { 3, 5, 13 }, { 14, 12, 4 }, { 4, 14, 14 }, { 9, 4, 13 }, { 16, 16, 0 }, { 8, 8, 8 } },
		{ { 36, 60, 150 }, { 162, 144, 48 }, { 48, 168, 168 }, { 108, 48, 156 }, { 192, 192, 0 }, { 96, 96, 96 } },
	} },
	{ .blend_mode = OVERLAY, .blended = {
		{ { 20, 39, 72 }, { 88, 93, 23 }, { 26, 109, 81 }, { 59, 31, 75 }, { 104, 124, 0 }, { 52, 62, 46 } },
		{ { 86, 96, 185 }, { 223, 197, 59 }, { 99, 226, 207 }, { 164, 81, 192 }, { 255, 255, 0 }, { 151, 139, 118 } },
		{ { 65, 70, 111 }, { 219, 168, 36 }, { 80, 196, 125 }, { 153, 56, 116 }, { 255, 224, 0 }, { 138, 112, 71 } },
		{ { 40, 18, 50 }, { 179, 42, 16 }, { 53, 49, 56 }, { 120, 14, 52 }, { 212, 56, 0 }, { 106, 28, 32 } },
		{ { 12, 30, 150 }, { 54, 72, 48 }, { 16, 84, 168 }, { 36, 24, 156 }, { 64, 96, 0 }, { 32, 48, 96 } },
		{ { 230, 223, 50 }, { 250, 243, 16 }, { 232, 249, 56 }, { 241, 220, 52 }, { 255, 255, 0 }, { 240, 232, 32 } },
		{ { 6, 10, 25 }, { 27, 24, 8 }, { 8, 28, 28 }, { 18, 8, 26 }, { 32, 32, 0 }, { 16, 16, 16 } },
		{ { 153, 168, 227 }, { 235, 223, 160 }, { 160, 239, 239 }, { 200, 160, 231 }, { 255, 255, 129 }, { 192, 192, 192 } },
	} },
	{ .blend_mode = HUE, .blended = {
		{ { 53, 57, 69 }, { 60, 58, 44 }, { 46, 62, 62 }, { 62, 53, 69 }, { 59, 59, 43 }, { 57, 57, 57 } },
		{ { 133, 140, 166 }, { 147, 142, 114 }, { 117, 150, 150 }, { 149, 131, 164 }, { 144, 144, 111 }, { 140, 140, 140 } },
		{ { 100, 114, 167 }, { 129, 118, 62 }, { 68, 135, 135 }, { 134, 97, 164 }, { 123, 123, 56 }, { 115, 115, 115 } },
		{ { 34, 50, 112 }, { 65, 55, 0 }, { 0, 74, 74 }, { 74, 30, 108 }, { 58, 58, 0 }, { 52, 52, 52 } },
		{ { 33, 47, 97 }, { 61, 51, 0 }, { 4, 68, 68 }, { 66, 31, 95 }, { 54, 54, 0 }, { 48, 48, 48 } },
		{ { 199, 211, 255 }, { 255, 222, 47 }, { 113, 255, 255 }, { 229, 196, 255 }, { 235, 235, 27 }, { 212, 212, 212 } },
		{ { 16, 16, 16 }, { 16, 16, 16 }, { 16, 16, 16 }, { 16, 16, 16 }, { 16, 16, 16 }, { 16, 16, 16 } },
		{ { 192, 192, 192 }, { 192, 192, 192 }, { 192, 192, 192 }, { 192, 192, 192 }, { 192, 192, 192 }, { 192, 192, 192 } },
	} },
};

fn void the_tunic_blend_modes_match_the_w3c_specs_blends() @test
{
	foreach (reference : BLEND_REFERENCES)
	{
		foreach (base_index, base : BLEND_REFERENCE_BASES)
		{
			foreach (top_index, top : BLEND_REFERENCE_TOPS)
			{
				float[3] base_unit = { tunic_colors::unit_of(base[0]), tunic_colors::unit_of(base[1]), tunic_colors::unit_of(base[2]) };
				float[3] top_unit = { tunic_colors::unit_of(top[0]), tunic_colors::unit_of(top[1]), tunic_colors::unit_of(top[2]) };
				Recoloring recoloring = { .blend_mode = reference.blend_mode, .swatch = top_unit };
				float[3] blended = recoloring.blended_texel(base_unit);
				// the reference is 8-bit, so it may round the other way: within 1 of it
				for (usz channel = 0; channel < 3; channel++)
				{
					int difference = (int)tunic_colors::byte_of(blended[channel]) - (int)reference.blended[base_index][top_index][channel];
					assert(difference >= -1 && difference <= 1, "%s: base %s top %s channel %d: off by %d",
						reference.blend_mode.toml_key, base, top, channel, difference);
				}
			}
		}
	}
}

fn void a_halved_picture_keeps_a_see_through_texel_only_where_most_of_the_2x2_is() @test
{
	Rgb8[4] texels = { { 0, 0, 0 }, { 0, 0, 0 }, { 0, 0, 0 }, { 200, 100, 0 } };
	bool[4] transparent = { true, true, true, false };
	Picture picture = { .width = 2, .height = 2, .texels = &texels, .has_transparency = true, .transparent = &transparent };
	Picture half = picture.halved(mem);
	defer free(half.texels);
	defer free(half.transparent);
	assert(half.is_transparent(0));
	// its color is the solid texel's, not darkened by the see-through ones
	assert(half.texels[0][0] == 200);
}

fn void a_halved_picture_averages_each_2x2_and_stops_at_1x1() @test
{
	Rgb8[4] texels = { { 0, 0, 0 }, { 100, 100, 100 }, { 200, 200, 200 }, { 100, 100, 100 } };
	Picture picture = { .width = 2, .height = 2, .texels = &texels };
	Picture half = picture.halved(mem);
	defer free(half.texels);
	assert(half.width == 1);
	assert(half.texels[0][0] == 100);
	Picture still_one = half.halved(mem);
	defer free(still_one.texels);
	assert(still_one.width == 1);
}

fn void links_texture_copies_have_names_as_long_as_the_games() @test
{
	foreach (tunic : tunic_colors::TUNIC_TEXTURES)
	{
		if (!tunic.has_copy) continue;
		assert(tunic.copy.game_texture_name.len == tunic.copy.copy_texture_name.len);
	}
}

<* Zig checked this at compile time. *>
fn void every_tunic_texture_has_one_or_two_parts() @test
{
	foreach (tunic : tunic_colors::TUNIC_TEXTURES)
	{
		assert(tunic.parts.len >= 1 && tunic.parts.len <= tunic_colors::MAX_FABRIC_PARTS);
	}
}

// ---------------------------------------------------------------------------- what the Zig harness printed

struct Fnv
{
	ulong hash;
}

fn Fnv new_fnv() @local => { .hash = 0xcbf29ce484222325 };

fn void Fnv.add(&self, char[] data)
{
	foreach (byte : data)
	{
		self.hash ^= byte;
		self.hash *= 0x100000001b3;
	}
}

fn void Fnv.add_float(&self, float value)
{
	uint bits = bitcast(value, uint);
	char[4] little = { (char)bits, (char)(bits >> 8), (char)(bits >> 16), (char)(bits >> 24) };
	self.add(&little);
}

fn ulong fnv_of(char[] data) @local
{
	Fnv digest = new_fnv();
	digest.add(data);
	return digest.hash;
}

fn char[] texel_bytes(Rgb8[] texels) @local => ((char*)texels.ptr)[:texels.len * 3];
fn char[] bool_bytes(bool[] flags) @local => ((char*)flags.ptr)[:flags.len];

// the harness's colors and texture cases (an index into COLORS for part 0 and part 1, -1: the game's color)
const Rgb[6] COLORS = {
	{ 40, 80, 230 }, { 200, 30, 30 }, { 0, 0, 0 }, { 255, 255, 255 }, { 128, 128, 128 }, { 90, 200, 60 },
};
const int[2][5] PAIRS = { { 0, 1 }, { 2, -1 }, { -1, 3 }, { 4, 5 }, { 5, 0 } };

fn ChosenPartColors chosen_of(int[2] pair) @local
{
	ChosenPartColors chosen;
	for (usz part = 0; part < 2; part++)
	{
		if (pair[part] >= 0) chosen[part] = { .is_chosen = true, .color = COLORS[pair[part]] };
	}
	return chosen;
}

struct SplitMix
{
	ulong state;
}

fn ulong SplitMix.next(&self)
{
	self.state += 0x9e3779b97f4a7c15;
	ulong mixed = self.state;
	mixed = (mixed ^ (mixed >> 30)) * 0xbf58476d1ce4e5b9;
	mixed = (mixed ^ (mixed >> 27)) * 0x94d049bb133111eb;
	return mixed ^ (mixed >> 31);
}

<* The harness's "math" lines (M1-M4). *>
fn void dump_math(DString* out)
{
	// M1: hsv and every part's share over a color grid
	Fnv m1 = new_fnv();
	for (uint red = 0; red <= 255; red += 3)
	{
		for (uint green = 0; green <= 255; green += 3)
		{
			for (uint blue = 0; blue <= 255; blue += 3)
			{
				tunic_colors::Hsv hsv = tunic_colors::hsv_from_unit_rgb(tunic_colors::unit_of((char)red), tunic_colors::unit_of((char)green), tunic_colors::unit_of((char)blue));
				m1.add_float(hsv.hue);
				m1.add_float(hsv.saturation);
				m1.add_float(hsv.brightness);
				foreach (&tunic : tunic_colors::TUNIC_TEXTURES)
				{
					foreach (&part : tunic.parts) m1.add_float(tunic_colors::fabric_share(hsv, part));
				}
			}
		}
	}
	out.appendf("M1 hsv_share %x\n", m1.hash);
	// M2: the blends' raw floats over base and top grids
	foreach (mode : TunicBlendMode::values)
	{
		Fnv m2 = new_fnv();
		for (uint base_red = 0; base_red <= 255; base_red += 17)
		{
			for (uint base_green = 0; base_green <= 255; base_green += 17)
			{
				for (uint base_blue = 0; base_blue <= 255; base_blue += 17)
				{
					float[3] base = { tunic_colors::unit_of((char)base_red), tunic_colors::unit_of((char)base_green), tunic_colors::unit_of((char)base_blue) };
					for (uint top_red = 0; top_red <= 255; top_red += 51)
					{
						for (uint top_green = 0; top_green <= 255; top_green += 51)
						{
							for (uint top_blue = 0; top_blue <= 255; top_blue += 51)
							{
								Rgb top = { (char)top_red, (char)top_green, (char)top_blue };
								Recoloring recoloring = { .blend_mode = mode, .swatch = top.to_unit_floats() };
								float[3] blended = recoloring.blended_texel(base);
								foreach (value : blended) m2.add_float(value);
							}
						}
					}
				}
			}
		}
		out.appendf("M2 blend %s %x\n", mode.toml_key, m2.hash);
	}
	// M3: recolor_picture of a 32^3 color grid picture, every texture, every mode, every pair
	const usz GRID_TEXELS = 32 * 32 * 32;
	Rgb8[] grid = mem::new_array(Rgb8, GRID_TEXELS);
	defer free(grid);
	for (usz red = 0; red < 32; red++)
	{
		for (usz green = 0; green < 32; green++)
		{
			for (usz blue = 0; blue < 32; blue++) grid[(red * 32 + green) * 32 + blue] = { (char)(red * 8 + 3), (char)(green * 8 + 3), (char)(blue * 8 + 3) };
		}
	}
	Rgb8[] texels = mem::new_array(Rgb8, GRID_TEXELS);
	defer free(texels);
	bool[] transparent = mem::new_array(bool, GRID_TEXELS);
	defer free(transparent);
	foreach (index, &flag : transparent) *flag = index % 7 == 3;
	foreach (texture_index, &tunic : tunic_colors::TUNIC_TEXTURES)
	{
		foreach (mode : TunicBlendMode::values)
		{
			Fnv m3 = new_fnv();
			foreach (pair : PAIRS)
			{
				texels[..] = grid[..];
				tunic_colors::recolor_picture({ .width = 1024, .height = 32, .texels = texels }, tunic, chosen_of(pair), mode);
				m3.add(texel_bytes(texels));
				texels[..] = grid[..];
				tunic_colors::recolor_picture({ .width = 1024, .height = 32, .texels = texels, .has_transparency = true, .transparent = transparent },
					tunic, chosen_of(pair), mode);
				m3.add(texel_bytes(texels));
			}
			out.appendf("M3 recolor %d %s %x\n", texture_index, mode.toml_key, m3.hash);
		}
	}
	// M4: halving random pictures (odd sizes, with and without transparency / alpha) down to 1x1
	@pool()
	{
		usz[2][6] sizes = { { 37, 23 }, { 64, 64 }, { 1, 9 }, { 13, 1 }, { 2, 2 }, { 255, 3 } };
		SplitMix random = { .state = 12345 };
		foreach (size : sizes)
		{
			for (usz kind = 0; kind < 4; kind++)
			{
				usz count = size[0] * size[1];
				Picture picture = { .width = size[0], .height = size[1] };
				picture.texels = mem::temp_array(Rgb8, (sz)count);
				foreach (&texel : picture.texels)
				{
					ulong value = random.next();
					*texel = { (char)value, (char)(value >> 8), (char)(value >> 16) };
				}
				if (kind & 1 != 0)
				{
					picture.has_transparency = true;
					picture.transparent = mem::temp_array(bool, (sz)count);
					foreach (&flag : picture.transparent) *flag = random.next() % 3 == 0;
				}
				if (kind & 2 != 0)
				{
					picture.has_alpha = true;
					picture.alpha = mem::temp_array(char, (sz)count);
					foreach (&alpha : picture.alpha) *alpha = (char)random.next();
				}
				Fnv m4 = new_fnv();
				while (true)
				{
					picture = picture.halved(tmem);
					m4.add(texel_bytes(picture.texels));
					if (picture.has_transparency) m4.add(bool_bytes(picture.transparent));
					if (picture.has_alpha) m4.add(picture.alpha);
					if (picture.width == 1 && picture.height == 1) break;
				}
				out.appendf("M4 halved %dx%d kind %d %x\n", size[0], size[1], kind, m4.hash);
			}
		}
	};
}

<* The harness's T and R lines: every tunic texture decoded, then recolored with every mode and pair. *>
fn void dump_textures(DString* out, World* game_world)
{
	foreach (texture_index, &tunic : tunic_colors::TUNIC_TEXTURES)
	{
		char[] original = game_world.read_zs(mem, tunic.file)!!.data;
		defer free(original);
		DynamicArenaAllocator picture_arena;
		picture_arena.init(mem, 4 * 1024 * 1024);
		defer picture_arena.free();
		Picture picture = tunic_colors::decode_level_zero(&picture_arena, original)!!;
		Fnv picture_digest = new_fnv();
		picture_digest.add(texel_bytes(picture.texels));
		if (picture.has_transparency) picture_digest.add(bool_bytes(picture.transparent));
		if (picture.has_alpha) picture_digest.add(picture.alpha);
		out.appendf("T %d %s len=%d fnv=%x pic %dx%d tr=%s al=%s %x\n", texture_index, tunic.file, original.len, fnv_of(original),
			picture.width, picture.height, picture.has_transparency, picture.has_alpha, picture_digest.hash);
		foreach (mode : TunicBlendMode::values)
		{
			foreach (pair : PAIRS)
			{
				DynamicArenaAllocator arena;
				arena.init(mem, 4 * 1024 * 1024);
				defer arena.free();
				char[] recolored = tunic_colors::recolor_tunic_texture(&arena, original, tunic, chosen_of(pair), mode)!!;
				out.appendf("R %d %s %d,%d len=%d %x\n", texture_index, mode.toml_key, pair[0], pair[1], recolored.len, fnv_of(recolored));
			}
		}
	}
}

struct Choice
{
	ColorOptionKey key;
	Rgb color;
}

const Choice[*] EVERY_TUNIC_PART = {
	{ KOKIRI_TUNIC, { 0x20, 0x50, 0xE0 } }, { KOKIRI_TUNIC_CLOTH, { 0xC0, 0x20, 0x20 } },
	{ KOKIRI_TUNIC_THREADING, { 0xE0, 0xC0, 0x40 } }, { KOKIRI_TUNIC_LINENS, { 0x80, 0x80, 0x80 } },
	{ GORON_TUNIC, { 0x20, 0xA0, 0x20 } }, { GORON_TUNIC_CLOTH, { 0x40, 0x60, 0xC0 } },
	{ GORON_TUNIC_THREADING, { 0xFF, 0xFF, 0xFF } }, { GORON_TUNIC_LINENS, { 0x00, 0x00, 0x00 } },
	{ ZORA_TUNIC, { 0xFF, 0x80, 0x00 } }, { ZORA_TUNIC_CLOTH, { 0x80, 0x00, 0xFF } },
	{ ZORA_TUNIC_THREADING, { 0x00, 0xFF, 0xFF } }, { ZORA_TUNIC_LINENS, { 0x5A, 0x3C, 0x1E } },
};
const Choice[*] KOKIRI_CLOTH_ONLY = { { KOKIRI_TUNIC_CLOTH, { 0x12, 0x34, 0x56 } } };
const Choice[*] GORON_THREADING_AND_ZORA_LINENS = { { GORON_TUNIC_THREADING, { 0x30, 0x60, 0xFF } }, { ZORA_TUNIC_LINENS, { 0xFF, 0x20, 0x20 } } };
const Choice[*] HEARTS_ONLY = { { HEARTS, { 0x30, 0x60, 0xFF } } };

struct PatchCase
{
	Choice[] choices;
	TunicBlendMode mode;
}

const PatchCase[*] PATCH_CASES = {
	{ .choices = {}, .mode = HUE },
	{ .choices = &HEARTS_ONLY, .mode = HUE },
	{ .choices = &EVERY_TUNIC_PART, .mode = HUE },
	{ .choices = &KOKIRI_CLOTH_ONLY, .mode = OVERLAY },
	{ .choices = &GORON_THREADING_AND_ZORA_LINENS, .mode = MULTIPLY },
	{ .choices = &EVERY_TUNIC_PART, .mode = MULTIPLY },
};

fn void collect_log_line(void* context, String line) @local
{
	DString* out = context;
	out.appendf("LOG %s\n", line);
}

<* The harness's CASE, LOG, P and S lines: patch_tunic_colors_on_threads with `thread_count` threads, every case. *>
fn void dump_patch_cases(DString* out, World* game_world, usz thread_count)
{
	foreach (case_index, patch_case : PATCH_CASES)
	{
		DynamicArenaAllocator keep;
		keep.init(mem, 1024 * 1024);
		defer keep.free();
		ScratchArena scratch;
		scratch.init(mem);
		defer scratch.free();
		PatchSet patches;
		patches.init(&keep, &scratch, game_world);
		defer patches.free();
		String size_table_file = game_world.find(mem, "System/Resource", "ResourceSizeTable")!!;
		defer free(size_table_file);
		patchset::Latest size_table_original = patches.read(size_table_file)!!;
		Restbl size_table = restbl::parse(mem, size_table_original.data)!!;
		defer size_table.free();
		patches.end_step();
		Cosmetics chosen = cosmetics::GAME_DEFAULTS;
		chosen.tunic_blend_mode = patch_case.mode;
		foreach (choice : patch_case.choices) chosen.choose_color(choice.key, choice.color);
		DString log_lines;
		log_lines.init(mem);
		defer log_lines.free();
		Progress collecting = { .context = &log_lines, .write_fn = &collect_log_line };
		tunic_colors::patch_tunic_colors_on_threads(&patches, &size_table, &chosen, &collecting, thread_count)!!;
		out.appendf("CASE %d\n%s", case_index, log_lines.str_view());
		String[] paths = patches.sorted_paths(mem);
		defer free(paths);
		foreach (rel : paths)
		{
			patchset::Patched patched = patches.current.get(rel)!!;
			out.appendf("P %s len=%d original=%d dict=%s compressed=%s fnv=%x\n", rel, patched.data.len,
				patches.original_length.get(rel)!!, patched.dictionary.ptr == null ? "-null-" : patched.dictionary,
				patched.compressed, fnv_of(patched.data));
		}
		String[4] size_keys = {
			"Tex/Angin_Tile_L_Alb.bntx", "Tex/Angin_Tile_L_Dark_Alb.bntx", "Tex/Angin_Tile_A_Alb.bntx", "Tex/Angin_Tile_A_Dark_Alb.bntx",
		};
		foreach (key : size_keys)
		{
			if (try size = size_table.get_size(key))
			{
				out.appendf("S %s %d\n", key, size);
			}
			else
			{
				out.appendf("S %s none\n", key);
			}
		}
	}
}

<* Fails at the first line of `got` that isn't `wanted`'s. *>
fn void assert_same_lines(String got, String wanted, String what) @local => @pool()
{
	String[] got_lines = got.tsplit("\n");
	String[] wanted_lines = wanted.tsplit("\n");
	for (usz index = 0; index < (usz)min(got_lines.len, wanted_lines.len); index++)
	{
		assert(got_lines[index] == wanted_lines[index], "%s line %d: got '%s', Zig printed '%s'", what, index + 1,
			got_lines[index], wanted_lines[index]);
	}
	assert(got_lines.len == wanted_lines.len, "%s: %d lines, Zig printed %d", what, got_lines.len, wanted_lines.len);
}

fn bool romfs_is_missing() @local
{
	if (fs::exists(GAME_ROMFS)) return false;
	io::printn("tunic_colors_test: extracted romfs not found, skipped");
	return true;
}

fn void the_color_math_matches_zig() @test
{
	DString out;
	out.init(mem);
	defer out.free();
	dump_math(&out);
	assert_same_lines(out.str_view(), ZIG_MATH_LINES, "math");
}

fn void every_tunic_texture_recolored_matches_zig() @test
{
	if (romfs_is_missing()) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DString out;
	out.init(mem);
	defer out.free();
	dump_textures(&out, game_world);
	assert_same_lines(out.str_view(), ZIG_TEXTURE_LINES, "textures");
}

fn void the_patch_matches_zig_on_one_thread_and_on_several() @test
{
	if (romfs_is_missing()) return;
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	usz[2] thread_counts = { 1, max(threads::target_thread_count(), (usz)4) };
	foreach (thread_count : thread_counts)
	{
		DString out;
		out.init(mem);
		defer out.free();
		dump_patch_cases(&out, game_world, thread_count);
		assert_same_lines(out.str_view(), ZIG_PATCH_LINES, thread_count == 1 ? "patch on one thread" : "patch on several threads");
	}
}

// ------------------------------------------------------------------- the Zig harness's output, as printed

// tunic_dump math
const String ZIG_MATH_LINES = `M1 hsv_share bd658542a9932636
M2 blend multiply eb8e9e5c31641f35
M2 blend overlay 71e8d80dde3a95
M2 blend hue 8397409885ff19c7
M3 recolor 0 multiply 97d0ac67d34679c6
M3 recolor 0 overlay 72a367165beba97b
M3 recolor 0 hue 1e263d95e975e7ce
M3 recolor 1 multiply 97d0ac67d34679c6
M3 recolor 1 overlay 72a367165beba97b
M3 recolor 1 hue 1e263d95e975e7ce
M3 recolor 2 multiply 7b2fe8198b7cd831
M3 recolor 2 overlay c56f23d5d9fda947
M3 recolor 2 hue 1e827fa24a9d3ebf
M3 recolor 3 multiply e5ee2bd523bbeee
M3 recolor 3 overlay 70f1bb9ab4e191d3
M3 recolor 3 hue 938da676e6db55c8
M3 recolor 4 multiply b53975d75f6f01b
M3 recolor 4 overlay aac24cb7e78fc77c
M3 recolor 4 hue 107c83fe57e502ff
M3 recolor 5 multiply b53975d75f6f01b
M3 recolor 5 overlay aac24cb7e78fc77c
M3 recolor 5 hue 107c83fe57e502ff
M3 recolor 6 multiply ae2cbe72fd2a2c35
M3 recolor 6 overlay 7ede26d1894e0389
M3 recolor 6 hue 6280ff4e5e84bbe9
M3 recolor 7 multiply be57cbe5af30de0e
M3 recolor 7 overlay fc8835a9cec61ddd
M3 recolor 7 hue e76988b711150d87
M3 recolor 8 multiply 1b8d30a30107d674
M3 recolor 8 overlay 501086ea880fd1db
M3 recolor 8 hue bb30e0a8f640930e
M3 recolor 9 multiply 2a3840eb834afffc
M3 recolor 9 overlay 6e91059df0c03469
M3 recolor 9 hue 1304d874e6483127
M3 recolor 10 multiply 4917c26a8900648
M3 recolor 10 overlay 27e72299d93e73d1
M3 recolor 10 hue 6ab6ad332a322221
M3 recolor 11 multiply 1b8d30a30107d674
M3 recolor 11 overlay 501086ea880fd1db
M3 recolor 11 hue bb30e0a8f640930e
M3 recolor 12 multiply 57a445d1a59fe883
M3 recolor 12 overlay dfb311eb73ec5a2f
M3 recolor 12 hue f564a7db39e7722e
M3 recolor 13 multiply 8f3558125fe25538
M3 recolor 13 overlay 584db211db7ee105
M3 recolor 13 hue c7e3d6585a39b51b
M4 halved 37x23 kind 0 c2c2fa74b9ab6074
M4 halved 37x23 kind 1 5e0c1dde1fc076ab
M4 halved 37x23 kind 2 32739278e529b4c0
M4 halved 37x23 kind 3 6b111b9a92fb4434
M4 halved 64x64 kind 0 bdc2b973bb15a6fa
M4 halved 64x64 kind 1 3cae8c57cdf61a77
M4 halved 64x64 kind 2 e5c8276423be924
M4 halved 64x64 kind 3 f035c60e8a6511fa
M4 halved 1x9 kind 0 1e42a7d777316d29
M4 halved 1x9 kind 1 2d3054d8293cf96a
M4 halved 1x9 kind 2 952766456c80482d
M4 halved 1x9 kind 3 2a8a124dd5e399fc
M4 halved 13x1 kind 0 591afc56bafce31f
M4 halved 13x1 kind 1 6ce719ae9f4e32f0
M4 halved 13x1 kind 2 124de718b38efee
M4 halved 13x1 kind 3 e9ae64d28910abc9
M4 halved 2x2 kind 0 dc202517dc19c29b
M4 halved 2x2 kind 1 cbfa766737ddb31c
M4 halved 2x2 kind 2 5d9d0b613790fe9b
M4 halved 2x2 kind 3 797e42ead5f2c76f
M4 halved 255x3 kind 0 66ddb677656c3175
M4 halved 255x3 kind 1 11e4736b8f33ba70
M4 halved 255x3 kind 2 f99576b9e54954eb
M4 halved 255x3 kind 3 a87324b58dea93b4
`;

// tunic_dump romfs: the T and R lines
const String ZIG_TEXTURE_LINES = `T 0 Tex/Mt_Vest_Player_Child_Alb.bntx.zs len=651376 fnv=1ace837ee6a5b32 pic 1536x1536 tr=false al=false e14b2cd53b70df4e
R 0 multiply 0,1 len=1581168 68008386e8b0806b
R 0 multiply 2,-1 len=1581168 407786a2c647de39
R 0 multiply -1,3 len=1581168 b8e6c85b102ed4c0
R 0 multiply 4,5 len=1581168 1c9a106dc97fc733
R 0 multiply 5,0 len=1581168 1e71b072993de78b
R 0 overlay 0,1 len=1581168 20ee37c7caa7a601
R 0 overlay 2,-1 len=1581168 b24e9a2a5b16885
R 0 overlay -1,3 len=1581168 b8e6c85b102ed4c0
R 0 overlay 4,5 len=1581168 b8e6c85b102ed4c0
R 0 overlay 5,0 len=1581168 7d6f9ecd3123bb35
R 0 hue 0,1 len=1581168 403cce240b54c0f3
R 0 hue 2,-1 len=1581168 621783c3d1e94a00
R 0 hue -1,3 len=1581168 b8e6c85b102ed4c0
R 0 hue 4,5 len=1581168 621783c3d1e94a00
R 0 hue 5,0 len=1581168 da97a7d13a094f17
T 1 Tex/Mt_Vest_Player_Adult_Alb.bntx.zs len=794736 fnv=cfb5a92864a9e651 pic 1536x1536 tr=false al=false 831c301f9540e0c
R 1 multiply 0,1 len=1581168 382181c7b94c6f17
R 1 multiply 2,-1 len=1581168 2cdd9974664ec62e
R 1 multiply -1,3 len=1581168 42d6126db4af703b
R 1 multiply 4,5 len=1581168 732cc6f2339164bb
R 1 multiply 5,0 len=1581168 81573b9de8520c55
R 1 overlay 0,1 len=1581168 5ef5441ce5277f52
R 1 overlay 2,-1 len=1581168 2cdd9974664ec62e
R 1 overlay -1,3 len=1581168 42d6126db4af703b
R 1 overlay 4,5 len=1581168 42d6126db4af703b
R 1 overlay 5,0 len=1581168 86ce716422641745
R 1 hue 0,1 len=1581168 9b5eeaae54e8f618
R 1 hue 2,-1 len=1581168 5cd1cb79affd05e9
R 1 hue -1,3 len=1581168 42d6126db4af703b
R 1 hue 4,5 len=1581168 5cd1cb79affd05e9
R 1 hue 5,0 len=1581168 c6e22a5951f4247d
T 2 Tex/Mt_Cloth_Parts_Player_Child_Alb.bntx.zs len=335984 fnv=38f90dbd7f9b23c5 pic 768x768 tr=false al=false 7e39da1119f7074e
R 2 multiply 0,1 len=401520 1b1c9b9d1aedc196
R 2 multiply 2,-1 len=401520 e516432d63494033
R 2 multiply -1,3 len=401520 c2703bec2689ac3
R 2 multiply 4,5 len=401520 be09900fc8633b87
R 2 multiply 5,0 len=401520 617c3ed3b7c38c88
R 2 overlay 0,1 len=401520 7fff717c300d86bc
R 2 overlay 2,-1 len=401520 e516432d63494033
R 2 overlay -1,3 len=401520 c2703bec2689ac3
R 2 overlay 4,5 len=401520 c2703bec2689ac3
R 2 overlay 5,0 len=401520 ccf7bf0b784e2c81
R 2 hue 0,1 len=401520 9bf263f08814f08b
R 2 hue 2,-1 len=401520 982fbbf430ccf708
R 2 hue -1,3 len=401520 c2703bec2689ac3
R 2 hue 4,5 len=401520 982fbbf430ccf708
R 2 hue 5,0 len=401520 eb093965c06a8fa4
T 3 Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs len=401520 fnv=6b0e4d619f8b64a3 pic 768x768 tr=true al=false 772a6fb92c8e6868
R 3 multiply 0,1 len=401520 5617606191a77a64
R 3 multiply 2,-1 len=401520 74a9722eaca87cf6
R 3 multiply -1,3 len=401520 1755bfa2a543f55b
R 3 multiply 4,5 len=401520 afbf500a1d40ce2f
R 3 multiply 5,0 len=401520 95e7a8d85c771ff4
R 3 overlay 0,1 len=401520 196b027f25393023
R 3 overlay 2,-1 len=401520 f115a5520a201116
R 3 overlay -1,3 len=401520 1755bfa2a543f55b
R 3 overlay 4,5 len=401520 1755bfa2a543f55b
R 3 overlay 5,0 len=401520 50b377290eaf62a8
R 3 hue 0,1 len=401520 70cc5e48f94c1d9a
R 3 hue 2,-1 len=401520 f35226507fde7275
R 3 hue -1,3 len=401520 1755bfa2a543f55b
R 3 hue 4,5 len=401520 f35226507fde7275
R 3 hue 5,0 len=401520 ebf10bcb066df51c
T 4 Tex/Angin_Tile_A_Alb.bntx.zs len=356464 fnv=a428f83745c79f88 pic 512x512 tr=false al=true 6fd2d70edd189a14
R 4 multiply 0,1 len=356464 50c385eabb10aaae
R 4 multiply 2,-1 len=356464 3cd9d209f9d91ada
R 4 multiply -1,3 len=356464 f463880924ae09e4
R 4 multiply 4,5 len=356464 61e71adf0b995a3d
R 4 multiply 5,0 len=356464 899e01212ada6518
R 4 overlay 0,1 len=356464 4b00f0785ee399a9
R 4 overlay 2,-1 len=356464 3cd9d209f9d91ada
R 4 overlay -1,3 len=356464 f463880924ae09e4
R 4 overlay 4,5 len=356464 f463880924ae09e4
R 4 overlay 5,0 len=356464 a67337bd43b599b1
R 4 hue 0,1 len=356464 c86e7ac603c3f753
R 4 hue 2,-1 len=356464 3b686b53d6150d00
R 4 hue -1,3 len=356464 f463880924ae09e4
R 4 hue 4,5 len=356464 3b686b53d6150d00
R 4 hue 5,0 len=356464 86d3f956a62acdfc
T 5 Tex/Angin_Tile_A_Dark_Alb.bntx.zs len=295024 fnv=da5172814ae35d38 pic 512x512 tr=false al=false 8bd50a02988b5ed2
R 5 multiply 0,1 len=184432 7f9176b0065c5201
R 5 multiply 2,-1 len=184432 3192d66ff7721c56
R 5 multiply -1,3 len=184432 1f26155261216085
R 5 multiply 4,5 len=184432 8c999ad1f07afc57
R 5 multiply 5,0 len=184432 911f059d985b64e0
R 5 overlay 0,1 len=184432 1d5ec5603278676b
R 5 overlay 2,-1 len=184432 3192d66ff7721c56
R 5 overlay -1,3 len=184432 1f26155261216085
R 5 overlay 4,5 len=184432 1f26155261216085
R 5 overlay 5,0 len=184432 43b172789a23cf14
R 5 hue 0,1 len=184432 80c53fc31d5e232b
R 5 hue 2,-1 len=184432 354b023f2bb5ea3e
R 5 hue -1,3 len=184432 1f26155261216085
R 5 hue 4,5 len=184432 354b023f2bb5ea3e
R 5 hue 5,0 len=184432 66c1afe791c56e82
T 6 Tex/Mt_Inner_Player_Adult_Alb.bntx.zs len=458864 fnv=6c11a0f247ddfe0a pic 1152x1152 tr=false al=false 243a4fa7ea977707
R 6 multiply 0,1 len=897136 84fb97019a789c15
R 6 multiply 2,-1 len=897136 e841ae28de3ab27b
R 6 multiply -1,3 len=897136 9d5ea721acd6725b
R 6 multiply 4,5 len=897136 4d4ab806dfef1997
R 6 multiply 5,0 len=897136 185bcde72b200198
R 6 overlay 0,1 len=897136 c241f7efba6be744
R 6 overlay 2,-1 len=897136 c0a8ba402b5757c8
R 6 overlay -1,3 len=897136 9d5ea721acd6725b
R 6 overlay 4,5 len=897136 9d5ea721acd6725b
R 6 overlay 5,0 len=897136 dff6b71a751eb99f
R 6 hue 0,1 len=897136 213084427394cc97
R 6 hue 2,-1 len=897136 a1c702ba9f18bc8f
R 6 hue -1,3 len=897136 9d5ea721acd6725b
R 6 hue 4,5 len=897136 a1c702ba9f18bc8f
R 6 hue 5,0 len=897136 d2dd4345fa2d2b77
T 7 Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs len=491632 fnv=2fd0c619c0373693 pic 1024x1024 tr=false al=false c2c2556d1db1041
R 7 multiply 0,1 len=708720 67b0e5fe16f99c4f
R 7 multiply 2,-1 len=708720 7491316ea11e9b58
R 7 multiply -1,3 len=708720 f47004d02878cf16
R 7 multiply 4,5 len=708720 b2aa37331a78a43d
R 7 multiply 5,0 len=708720 8500e3aad231511b
R 7 overlay 0,1 len=708720 f35addc6c89f697d
R 7 overlay 2,-1 len=708720 32292b4c10f88a86
R 7 overlay -1,3 len=708720 4b997751a5d86944
R 7 overlay 4,5 len=708720 61e3f446d0ac472
R 7 overlay 5,0 len=708720 b0505673c05a66dc
R 7 hue 0,1 len=708720 7ada464ae655775b
R 7 hue 2,-1 len=708720 f5e610c4e433a462
R 7 hue -1,3 len=708720 16c9a696238dad33
R 7 hue 4,5 len=708720 e18e1a376b599242
R 7 hue 5,0 len=708720 8de2df6e455ea27d
T 8 Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs len=147568 fnv=c1c98e42f21b8473 pic 768x768 tr=false al=false 63b6c1fc4f25b696
R 8 multiply 0,1 len=401520 9d4ce19a3ed0eafc
R 8 multiply 2,-1 len=401520 7c06137d7f6d2435
R 8 multiply -1,3 len=401520 dd02df6cd8bbb1db
R 8 multiply 4,5 len=401520 fb9faf5588597ffc
R 8 multiply 5,0 len=401520 fd85faedf42b616d
R 8 overlay 0,1 len=401520 f5e05ed5ff046f9
R 8 overlay 2,-1 len=401520 7c06137d7f6d2435
R 8 overlay -1,3 len=401520 dd02df6cd8bbb1db
R 8 overlay 4,5 len=401520 dd02df6cd8bbb1db
R 8 overlay 5,0 len=401520 d172fc164ab77532
R 8 hue 0,1 len=401520 791d4684bf94469f
R 8 hue 2,-1 len=401520 6c8f37d055b1e9ce
R 8 hue -1,3 len=401520 dd02df6cd8bbb1db
R 8 hue 4,5 len=401520 6c8f37d055b1e9ce
R 8 hue 5,0 len=401520 8a071db5e159ea8c
T 9 Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs len=1056880 fnv=3fec65240edc598f pic 1536x1536 tr=false al=false 6bb1db6000b37c12
R 9 multiply 0,1 len=1581168 2e1d17ee7d152fd6
R 9 multiply 2,-1 len=1581168 b9654ea6b9ff093
R 9 multiply -1,3 len=1581168 d26c8c07610f443a
R 9 multiply 4,5 len=1581168 f4e79c0f0737121c
R 9 multiply 5,0 len=1581168 715b5c26f1669f6f
R 9 overlay 0,1 len=1581168 760480a2af55cc89
R 9 overlay 2,-1 len=1581168 5a7b8eb25b866776
R 9 overlay -1,3 len=1581168 d26c8c07610f443a
R 9 overlay 4,5 len=1581168 d26c8c07610f443a
R 9 overlay 5,0 len=1581168 95d6dac292307b13
R 9 hue 0,1 len=1581168 c60ef6ab7b978c58
R 9 hue 2,-1 len=1581168 e00f88917aede2f9
R 9 hue -1,3 len=1581168 d26c8c07610f443a
R 9 hue 4,5 len=1581168 e00f88917aede2f9
R 9 hue 5,0 len=1581168 ea699d6f75024b6a
T 10 Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs len=172144 fnv=dd1333b2404696f7 pic 768x768 tr=false al=false 53f79a41814fa384
R 10 multiply 0,1 len=401520 c721a12fbd69d1d8
R 10 multiply 2,-1 len=401520 c3ea827a7810697c
R 10 multiply -1,3 len=401520 aa62ad2c0f991885
R 10 multiply 4,5 len=401520 f83860ea22daf71d
R 10 multiply 5,0 len=401520 d6d0106fe566202d
R 10 overlay 0,1 len=401520 8c8a1c5ae2895be2
R 10 overlay 2,-1 len=401520 5f239d04c7b52cf3
R 10 overlay -1,3 len=401520 aa62ad2c0f991885
R 10 overlay 4,5 len=401520 aa62ad2c0f991885
R 10 overlay 5,0 len=401520 e0b089b686e5bca5
R 10 hue 0,1 len=401520 90dad971eef4000d
R 10 hue 2,-1 len=401520 875fcce395cbed56
R 10 hue -1,3 len=401520 aa62ad2c0f991885
R 10 hue 4,5 len=401520 875fcce395cbed56
R 10 hue 5,0 len=401520 162839d40a490343
T 11 Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs len=172144 fnv=62a27c8f99b5b9f2 pic 768x768 tr=false al=false 59bb1849d0c5c89d
R 11 multiply 0,1 len=401520 a708c3feeac9fba9
R 11 multiply 2,-1 len=401520 64571a3ac3b053f0
R 11 multiply -1,3 len=401520 abe12a35238fb5
R 11 multiply 4,5 len=401520 444c89e178b64362
R 11 multiply 5,0 len=401520 dd04b8ce62bd04d8
R 11 overlay 0,1 len=401520 b3873597fc19626f
R 11 overlay 2,-1 len=401520 6da1d368373f813d
R 11 overlay -1,3 len=401520 abe12a35238fb5
R 11 overlay 4,5 len=401520 abe12a35238fb5
R 11 overlay 5,0 len=401520 ffb9fcd9237919cd
R 11 hue 0,1 len=401520 8afa7621cb21c731
R 11 hue 2,-1 len=401520 9cf6ebfa91da8028
R 11 hue -1,3 len=401520 abe12a35238fb5
R 11 hue 4,5 len=401520 9cf6ebfa91da8028
R 11 hue 5,0 len=401520 6dd8d85ea1da55c2
T 12 Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs len=1056880 fnv=9428d320df663333 pic 1536x1536 tr=false al=false b3215f15f3f747b9
R 12 multiply 0,1 len=1581168 27283fa574a2cbf4
R 12 multiply 2,-1 len=1581168 514854b8903afb77
R 12 multiply -1,3 len=1581168 835108febade4231
R 12 multiply 4,5 len=1581168 62296fcf23dd1395
R 12 multiply 5,0 len=1581168 5d8d0c6e5e660508
R 12 overlay 0,1 len=1581168 cd038c9832d57a60
R 12 overlay 2,-1 len=1581168 c389163fb786dd0b
R 12 overlay -1,3 len=1581168 835108febade4231
R 12 overlay 4,5 len=1581168 835108febade4231
R 12 overlay 5,0 len=1581168 18ea7a8bbf6169a7
R 12 hue 0,1 len=1581168 c5a9afb19349358d
R 12 hue 2,-1 len=1581168 cfa2b34eca88299f
R 12 hue -1,3 len=1581168 835108febade4231
R 12 hue 4,5 len=1581168 cfa2b34eca88299f
R 12 hue 5,0 len=1581168 702fea65c41871a6
T 13 Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs len=491632 fnv=f8631da0fe8ac5e pic 1024x1024 tr=false al=false c30fc348e815d429
R 13 multiply 0,1 len=708720 eda8ae691b024b41
R 13 multiply 2,-1 len=708720 335a6bd9da773efa
R 13 multiply -1,3 len=708720 82e2499f1350dc8d
R 13 multiply 4,5 len=708720 9d2d5ba94cc66c21
R 13 multiply 5,0 len=708720 180769a722e99a9d
R 13 overlay 0,1 len=708720 cc1612c5aebcf1d2
R 13 overlay 2,-1 len=708720 43ef9c71b412a0e9
R 13 overlay -1,3 len=708720 82e2499f1350dc8d
R 13 overlay 4,5 len=708720 82e2499f1350dc8d
R 13 overlay 5,0 len=708720 e4c341562b9cb182
R 13 hue 0,1 len=708720 2897751292538940
R 13 hue 2,-1 len=708720 47173001a5fe2d18
R 13 hue -1,3 len=708720 82e2499f1350dc8d
R 13 hue 4,5 len=708720 47173001a5fe2d18
R 13 hue 5,0 len=708720 90f34c4d6a8975a9
`;

// tunic_dump romfs: the CASE, LOG, P and S lines
const String ZIG_PATCH_LINES = `CASE 0
S Tex/Angin_Tile_L_Alb.bntx none
S Tex/Angin_Tile_L_Dark_Alb.bntx none
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
CASE 1
S Tex/Angin_Tile_L_Alb.bntx none
S Tex/Angin_Tile_L_Dark_Alb.bntx none
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
CASE 2
LOG Cosmetics: tunic colors changed (14 textures, hue blend)
P Model/Player_Adult.Player_Adult.bfres.zs len=8825424 original=8825424 dict=zs.zsdic compressed=true fnv=6c4dd1652a4950d8
P Model/Player_Child.Player_Child.bfres.zs len=5696128 original=5696128 dict=zs.zsdic compressed=true fnv=cb441d1ec39e2025
P Model/Player_Child_Op.Player_Child_Op.bfres.zs len=6047944 original=6047944 dict=zs.zsdic compressed=true fnv=45dbeb39e3f58103
P Tex/Angin_Tile_L_Alb.bntx.zs len=356464 original=356464 dict=-null- compressed=true fnv=c479d1aa46a8b92c
P Tex/Angin_Tile_L_Dark_Alb.bntx.zs len=184432 original=295024 dict=-null- compressed=true fnv=62617bc36930d1de
P Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs len=401520 original=172144 dict=-null- compressed=true fnv=d065add7413ce8ca
P Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs len=401520 original=401520 dict=-null- compressed=true fnv=34ad43967a6e8d15
P Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs len=708720 original=491632 dict=-null- compressed=true fnv=5d5f5620705942be
P Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs len=1581168 original=1056880 dict=-null- compressed=true fnv=e00dccb976098c48
P Tex/Mt_Cloth_Parts_Player_Child_Alb.bntx.zs len=401520 original=335984 dict=-null- compressed=true fnv=4baba95b5876058b
P Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs len=401520 original=147568 dict=-null- compressed=true fnv=6c8f37d055b1e9ce
P Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs len=401520 original=172144 dict=-null- compressed=true fnv=e14d8411162f25fd
P Tex/Mt_Inner_Player_Adult_Alb.bntx.zs len=897136 original=458864 dict=-null- compressed=true fnv=a1c702ba9f18bc8f
P Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs len=1581168 original=1056880 dict=-null- compressed=true fnv=30fc94daa56f4dd8
P Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs len=708720 original=491632 dict=-null- compressed=true fnv=9745bab89fa1ffa9
P Tex/Mt_Vest_Player_Adult_Alb.bntx.zs len=1581168 original=794736 dict=-null- compressed=true fnv=16790d8f2c6dc5e0
P Tex/Mt_Vest_Player_Child_Alb.bntx.zs len=1581168 original=651376 dict=-null- compressed=true fnv=fcc30a59b6bb99ee
S Tex/Angin_Tile_L_Alb.bntx 356744
S Tex/Angin_Tile_L_Dark_Alb.bntx 295304
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
CASE 3
LOG Cosmetics: tunic colors changed (2 textures, overlay blend)
P Model/Player_Adult.Player_Adult.bfres.zs len=8825424 original=8825424 dict=zs.zsdic compressed=true fnv=6c4dd1652a4950d8
P Model/Player_Child.Player_Child.bfres.zs len=5696128 original=5696128 dict=zs.zsdic compressed=true fnv=cb441d1ec39e2025
P Model/Player_Child_Op.Player_Child_Op.bfres.zs len=6047944 original=6047944 dict=zs.zsdic compressed=true fnv=45dbeb39e3f58103
P Tex/Angin_Tile_L_Alb.bntx.zs len=356464 original=356464 dict=-null- compressed=true fnv=f1e66970429ade00
P Tex/Angin_Tile_L_Dark_Alb.bntx.zs len=184432 original=295024 dict=-null- compressed=true fnv=f8033e0e26fd838
S Tex/Angin_Tile_L_Alb.bntx 356744
S Tex/Angin_Tile_L_Dark_Alb.bntx 295304
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
CASE 4
LOG Cosmetics: tunic colors changed (2 textures, multiply blend)
P Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs len=708720 original=491632 dict=-null- compressed=true fnv=da224106805f9aa3
P Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs len=401520 original=172144 dict=-null- compressed=true fnv=e71297bf1762999c
S Tex/Angin_Tile_L_Alb.bntx none
S Tex/Angin_Tile_L_Dark_Alb.bntx none
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
CASE 5
LOG Cosmetics: tunic colors changed (14 textures, multiply blend)
P Model/Player_Adult.Player_Adult.bfres.zs len=8825424 original=8825424 dict=zs.zsdic compressed=true fnv=6c4dd1652a4950d8
P Model/Player_Child.Player_Child.bfres.zs len=5696128 original=5696128 dict=zs.zsdic compressed=true fnv=cb441d1ec39e2025
P Model/Player_Child_Op.Player_Child_Op.bfres.zs len=6047944 original=6047944 dict=zs.zsdic compressed=true fnv=45dbeb39e3f58103
P Tex/Angin_Tile_L_Alb.bntx.zs len=356464 original=356464 dict=-null- compressed=true fnv=2a80ffc4dff39cf5
P Tex/Angin_Tile_L_Dark_Alb.bntx.zs len=184432 original=295024 dict=-null- compressed=true fnv=828fb9dd9a3e016c
P Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs len=401520 original=172144 dict=-null- compressed=true fnv=d4b9f70d65cc7652
P Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs len=401520 original=401520 dict=-null- compressed=true fnv=8f6c5cec55cffcd8
P Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs len=708720 original=491632 dict=-null- compressed=true fnv=275c0183dee3c05b
P Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs len=1581168 original=1056880 dict=-null- compressed=true fnv=3e4e75875c0ee00b
P Tex/Mt_Cloth_Parts_Player_Child_Alb.bntx.zs len=401520 original=335984 dict=-null- compressed=true fnv=689eb9ec33b427ea
P Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs len=401520 original=147568 dict=-null- compressed=true fnv=7c06137d7f6d2435
P Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs len=401520 original=172144 dict=-null- compressed=true fnv=5a8b54a2e5bc2b52
P Tex/Mt_Inner_Player_Adult_Alb.bntx.zs len=897136 original=458864 dict=-null- compressed=true fnv=4d4ab806dfef1997
P Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs len=1581168 original=1056880 dict=-null- compressed=true fnv=104cd8904883afc
P Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs len=708720 original=491632 dict=-null- compressed=true fnv=5951575c10daa44b
P Tex/Mt_Vest_Player_Adult_Alb.bntx.zs len=1581168 original=794736 dict=-null- compressed=true fnv=4246933f754fc6be
P Tex/Mt_Vest_Player_Child_Alb.bntx.zs len=1581168 original=651376 dict=-null- compressed=true fnv=6923451f03f1e11c
S Tex/Angin_Tile_L_Alb.bntx 356744
S Tex/Angin_Tile_L_Dark_Alb.bntx 295304
S Tex/Angin_Tile_A_Alb.bntx 356744
S Tex/Angin_Tile_A_Dark_Alb.bntx 295304
`;
