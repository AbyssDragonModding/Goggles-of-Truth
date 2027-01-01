// Link's tunic colors (Cosmetics tab): the Kokiri Tunic (child and adult), the Goron Tunic and the Zora Tunic, each in
// parts: its vest (Leather), cloth, threading and the linens worn under it.
// Translated from src/generator/tunic_colors.zig (Zig reference 0.8.9).
//
// Where the color is. Each tunic's fabric color is its albedo texture, Tex/Mt_Vest_*_Alb.bntx.zs (material Mt_Vest of
// Player_Child / Player_Adult, Armor_Adult_Goron and Armor_Adult_Zora; the cap is part of the same texture). The
// Kokiri Tunic is three materials: the vest (Mt_Vest, the "Leather" option), the knit threading of the sleeves, skirt
// hem and cap (the "Threading" option: Mt_Cloth_Parts_Player_Child and, for the adult, Mt_Angin_Acs_Player_Adult) and
// the plain cloth under them (the "Cloth" option: material Mt_Cloth, which tiles Angin_Tile_A_Alb and the child's
// darker Angin_Tile_A_Dark_Alb). Adult Link's linens (undershirt and leggings) are Mt_Inner_Player_Adult. No material
// parameter holds the color, so the texture itself is recolored.
//
// Link's own copies. The cloth tiles are shared: Mido, Saria, the Kokiri beds, the child's hat in the opening and more
// use them too. So the recolored tile is written as a new file under a name of the same length (`TextureCopy`:
// Angin_Tile_L_*), the name inside it changed to match, and only Link's models (`LINK_MODELS`) are pointed at it: each
// model names the tile once, in its material's texture list (one reference, in no lookup table), so the name is
// changed in place. The copy gets a size table entry like the game's tile.
//
// Finding the fabric by its color (no hand-drawn masks). Every tunic texture is nearly all one hue: green around 95
// degrees for Kokiri, red around 350 for Goron, blue around 220 for Zora. Each texel's share of the new color
// (`fabric_share`) is 1 within `full_strength_half_width` degrees of the tunic's hue, falls to 0 at
// `fade_out_half_width`, and fades out for nearly grey texels too. That keeps the Goron Tunic's gold trim and tan
// patches (around 20-40 degrees) and any grey stitching as they are.
//
// Recoloring a fabric texel (`Recoloring`) is an image editor's blend: the chosen color is a solid layer over the
// texture, set to the Cosmetics page's blend mode (settings/cosmetics TunicBlendMode: Multiply, Overlay or Hue), with
// the formulas of the W3C Compositing and Blending spec, which Photoshop and GIMP follow. The texel's share is that
// layer's opacity there. The blends keep the weave, folds and stitching, since each texel is blended on its own. The
// textures hold dark, unlit colors (the typical Kokiri green is #343E2E) that the game's lighting brightens, so a
// blended tunic looks darker in the window's terms than its swatch: Multiply most.
//
// Writing it back. The game's textures are ASTC (8x8, 10x8, 8x6), which this project reads (formats/astc) but does
// not write. The recolored texture is written as BC1 sRGB instead (formats/bc1), as the Playable Linkle mod ships
// these same textures: every mip level is made again from the recolored picture (each half the size of the one
// before, 2x2 texels averaged), encoded and laid out block linear with one-GOB blocks (bntx::rebuild_with_image). A
// BC1 file is somewhat bigger than the game's ASTC one (the size table grows with it); the four textures add a few MB
// to a seed.
//
// The textures are recolored on several threads (every CPU core, AGENTS.md), one texture each; every
// texture's bytes depend only on its own inputs, so the thread count never changes the output.
// Cosmetics never change where items are (settings/cosmetics).
//
// Float math: all of it is 32-bit, as in Zig (every literal carries `f`, so nothing widens to double), in Zig's
// operation order, so the texels, and the blocks written from them, are the Zig code's byte for byte.
module goggles::generator::tunic_colors;
import goggles::generator::patchset;
import goggles::generator::hud_colors;
import goggles::settings::cosmetics;
import goggles::core::progress;
import goggles::core::threads;
import goggles::core::bytes;
import goggles::formats::astc;
import goggles::formats::bc1;
import goggles::formats::bc3;
import goggles::formats::bntx;
import goggles::formats::restbl;
import std::math;
import std::thread, std::atomic::types;

<* A recolored texture written for Link's models only (see above). The names are the same length. Zig: TextureCopy. *>
struct TextureCopy
{
	String game_texture_name;
	String copy_texture_name;
	String copy_file;
}

<* Link's models (the child in the opening is a model of its own; Dark Link keeps the game's tiles). *>
const String[3] LINK_MODELS = {
	"Model/Player_Child.Player_Child.bfres.zs",
	"Model/Player_Child_Op.Player_Child_Op.bfres.zs",
	"Model/Player_Adult.Player_Adult.bfres.zs",
};

<* One color part of a tunic texture (one color option) and how its texels are found. Zig: FabricPart. *>
struct FabricPart
{
	ColorOptionKey option;
	<* the part's hue (degrees) *>
	float fabric_hue;
	<* texels this close to `fabric_hue` (degrees) are recolored fully *>
	float full_strength_half_width;
	<* texels this far from `fabric_hue` (degrees) or further keep their color *>
	float fade_out_half_width;
	<* every texel is fabric, whatever its hue: for the nearly grey linens, which finding by hue would miss *>
	bool whole_texture;
}

<* The most color parts one texture has (the Goron Tunic's cloth: its red and its gold trim). *>
const usz MAX_FABRIC_PARTS = 2;

<*
 One tunic texture and its color parts (each found by its own hue; a part whose option keeps the game's color is
 left as it is). Zig: TunicTexture, whose `copy: ?TextureCopy = null` is `has_copy` + `copy` here.
*>
struct TunicTexture
{
	String file;
	FabricPart[] parts;
	<* written as Link's own copy (`copy`) instead of over the game's file *>
	bool has_copy;
	TextureCopy copy;
}

const TunicTexture[14] TUNIC_TEXTURES = {
	{ .file = "Tex/Mt_Vest_Player_Child_Alb.bntx.zs", .parts = { { .option = KOKIRI_TUNIC, .fabric_hue = 95, .full_strength_half_width = 45, .fade_out_half_width = 65 } } },
	{ .file = "Tex/Mt_Vest_Player_Adult_Alb.bntx.zs", .parts = { { .option = KOKIRI_TUNIC, .fabric_hue = 95, .full_strength_half_width = 45, .fade_out_half_width = 65 } } },
	// the knit threading (sleeves, skirt hem, cap): a yellower green (60-90 degrees) than the vest. The adult's is
	// BC1 with see-through cut-outs (its jagged thread edges), which stay see-through.
	{ .file = "Tex/Mt_Cloth_Parts_Player_Child_Alb.bntx.zs", .parts = { { .option = KOKIRI_TUNIC_THREADING, .fabric_hue = 78, .full_strength_half_width = 30, .fade_out_half_width = 50 } } },
	{ .file = "Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs", .parts = { { .option = KOKIRI_TUNIC_THREADING, .fabric_hue = 72, .full_strength_half_width = 30, .fade_out_half_width = 50 } } },
	// the plain cloth: tiles in BC3 (an alpha channel, kept), shared with other characters (Link's own copies)
	{
		.file = "Tex/Angin_Tile_A_Alb.bntx.zs",
		.parts = { { .option = KOKIRI_TUNIC_CLOTH, .fabric_hue = 88, .full_strength_half_width = 30, .fade_out_half_width = 50 } },
		.has_copy = true,
		.copy = {
			.game_texture_name = "Angin_Tile_A_Alb",
			.copy_texture_name = "Angin_Tile_L_Alb",
			.copy_file = "Tex/Angin_Tile_L_Alb.bntx.zs",
		},
	},
	{
		.file = "Tex/Angin_Tile_A_Dark_Alb.bntx.zs",
		.parts = { { .option = KOKIRI_TUNIC_CLOTH, .fabric_hue = 88, .full_strength_half_width = 30, .fade_out_half_width = 50 } },
		.has_copy = true,
		.copy = {
			.game_texture_name = "Angin_Tile_A_Dark_Alb",
			.copy_texture_name = "Angin_Tile_L_Dark_Alb",
			.copy_file = "Tex/Angin_Tile_L_Dark_Alb.bntx.zs",
		},
	},
	// adult Link's linens: a pale beige (#978B76)
	{ .file = "Tex/Mt_Inner_Player_Adult_Alb.bntx.zs", .parts = { { .option = KOKIRI_TUNIC_LINENS, .fabric_hue = 37, .full_strength_half_width = 30, .fade_out_half_width = 60 } } },
	// the Goron and Zora Tunics' own cloth, threading and linens (models Armor_Adult_Goron / Armor_Adult_Zora:
	// materials Mt_Angin, Mt_Angin_Acs, Mt_Inner). The Goron cloth is two parts: its red, and the gold trim and
	// patterns on it (35-40 degrees, typically #8A7047).
	{
		.file = "Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs",
		.parts = {
			{ .option = GORON_TUNIC_CLOTH, .fabric_hue = 357, .full_strength_half_width = 20, .fade_out_half_width = 35 },
			{ .option = GORON_TUNIC_THREADING, .fabric_hue = 37, .full_strength_half_width = 15, .fade_out_half_width = 25 },
		},
	},
	{ .file = "Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs", .parts = { { .option = GORON_TUNIC_LINENS, .fabric_hue = 340, .full_strength_half_width = 0, .fade_out_half_width = 1, .whole_texture = true } } },
	{ .file = "Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs", .parts = { { .option = ZORA_TUNIC_CLOTH, .fabric_hue = 218, .full_strength_half_width = 35, .fade_out_half_width = 55 } } },
	{ .file = "Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs", .parts = { { .option = ZORA_TUNIC_THREADING, .fabric_hue = 228, .full_strength_half_width = 35, .fade_out_half_width = 55 } } },
	{ .file = "Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs", .parts = { { .option = ZORA_TUNIC_LINENS, .fabric_hue = 0, .full_strength_half_width = 0, .fade_out_half_width = 1, .whole_texture = true } } },
	// narrower: the gold trim and tan patches sit 30-50 degrees from the red
	{ .file = "Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs", .parts = { { .option = GORON_TUNIC, .fabric_hue = 350, .full_strength_half_width = 20, .fade_out_half_width = 35 } } },
	{ .file = "Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs", .parts = { { .option = ZORA_TUNIC, .fabric_hue = 220, .full_strength_half_width = 35, .fade_out_half_width = 55 } } },
};

// Zig checked this at compile time; C3 can't walk the parts slices in $foreach, so tunic_colors_test checks it.

<* Texels at least this saturated count fully as fabric; greyer ones fade out (grey stitching, highlights). *>
const float FABRIC_SATURATION_FLOOR @local = 0.12f;

// --------------------------------------------------------------------------------------------- the color math

<* Hue (degrees, 0-360), saturation and brightness (0-1). *>
struct Hsv
{
	float hue;
	float saturation;
	float brightness;
}

<*
 Zig's @mod on f32: the remainder with the sign of `divisor` (here always positive). Zig lowers it as
 fmod(a, b) when a >= 0, else fmod(fmod(a, b) + b, b); fmod is exact, so C3's `%` (also fmod) gives the same bits.
*>
fn float zig_float_mod(float dividend, float divisor) @local
{
	float remainder = dividend % divisor;
	if (dividend < 0.0f) return (remainder + divisor) % divisor;
	return remainder;
}

<* Zig: hsvFromUnitRgb. *>
fn Hsv hsv_from_unit_rgb(float red, float green, float blue)
{
	float largest = math::max(red, math::max(green, blue));
	float smallest = math::min(red, math::min(green, blue));
	float chroma = largest - smallest;
	float hue = 0.0f;
	if (chroma > 1e-6f)
	{
		if (largest == red)
		{
			hue = zig_float_mod((green - blue) / chroma, 6.0f);
		}
		else if (largest == green)
		{
			hue = (blue - red) / chroma + 2.0f;
		}
		else
		{
			hue = (red - green) / chroma + 4.0f;
		}
	}
	return {
		.hue = hue * 60.0f,
		.saturation = largest > 1e-6f ? chroma / largest : 0.0f,
		.brightness = largest,
	};
}

<* The signed difference `hue - reference` in degrees, between -180 and 180. Zig: hueDifference. *>
fn float hue_difference(float hue, float reference)
{
	return zig_float_mod(hue - reference + 180.0f, 360.0f) - 180.0f;
}

<* How much of the new color a texel takes (0-1): see the file's comment. Zig: fabricShare. *>
fn float fabric_share(Hsv texel, FabricPart* part)
{
	if (part.whole_texture) return 1.0f;
	float distance = math::abs(hue_difference(texel.hue, part.fabric_hue));
	float hue_share = math::clamp((part.fade_out_half_width - distance) / (part.fade_out_half_width - part.full_strength_half_width), 0.0f, 1.0f);
	float saturation_share = math::clamp(texel.saturation / FABRIC_SATURATION_FLOOR, 0.0f, 1.0f);
	return hue_share * saturation_share;
}

<* A part's chosen color and how it is blended over the texture. Zig: Recoloring. *>
struct Recoloring
{
	TunicBlendMode blend_mode;
	<* the chosen swatch color (0-1 each): the blend's top layer *>
	float[3] swatch;
}

<* `texel` (0-1 each, the base layer) with the swatch blended over it, as 0-1 red, green and blue. Zig: blendedTexel. *>
fn float[3] Recoloring.blended_texel(&self, float[3] texel)
{
	switch (self.blend_mode)
	{
		case MULTIPLY: return self.multiplied_texel(texel);
		case OVERLAY: return self.overlaid_texel(texel);
		case HUE: return self.hue_blended_texel(texel);
	}
}

<* Multiply, channel by channel: base * top (always darker than both). *>
fn float[3] Recoloring.multiplied_texel(&self, float[3] texel)
{
	return { texel[0] * self.swatch[0], texel[1] * self.swatch[1], texel[2] * self.swatch[2] };
}

<*
 Overlay, channel by channel (hud_colors::overlay_channel). The textures hold dark colors (most channels under 0.5),
 so nearly every texel takes the darkening half, 2 * base * top.
*>
fn float[3] Recoloring.overlaid_texel(&self, float[3] texel)
{
	float[3] overlaid;
	for (usz channel = 0; channel < 3; channel++) overlaid[channel] = hud_colors::overlay_channel(texel[channel], self.swatch[channel]);
	return overlaid;
}

<* Hue: the swatch's hue with the texel's own saturation and luminosity. *>
fn float[3] Recoloring.hue_blended_texel(&self, float[3] texel)
{
	return with_luminosity(with_saturation(self.swatch, saturation_of(texel)), luminosity_of(texel));
}

// The W3C spec's helpers for its non-separable blends (Hue): luminosity, saturation (largest minus smallest
// channel), and setting each while keeping the rest.

fn float luminosity_of(float[3] color)
{
	return 0.3f * color[0] + 0.59f * color[1] + 0.11f * color[2];
}

fn float saturation_of(float[3] color) @local
{
	return math::max(color[0], math::max(color[1], color[2])) - math::min(color[0], math::min(color[1], color[2]));
}

<* The spec's SetLum: `color` moved to luminosity `luminosity`, then ClipColor. *>
fn float[3] with_luminosity(float[3] color, float luminosity) @local
{
	float shift = luminosity - luminosity_of(color);
	return clipped_color({ color[0] + shift, color[1] + shift, color[2] + shift });
}

<*
 The spec's ClipColor: a color with channels below 0 or above 1 pulled toward its own luminosity until they fit,
 keeping that luminosity. Both tests use the smallest and largest channel from before either pull, as the spec does.
 Its divisions can't be by zero: a channel below 0 (or above 1) with all channels equal to the luminosity would make
 the luminosity itself below 0 (or above 1), which the colors this file blends never have.
*>
fn float[3] clipped_color(float[3] color) @local
{
	float luminosity = luminosity_of(color);
	float smallest = math::min(color[0], math::min(color[1], color[2]));
	float largest = math::max(color[0], math::max(color[1], color[2]));
	float[3] clipped = color;
	if (smallest < 0.0f && luminosity > smallest)
	{
		foreach (&channel : clipped) *channel = luminosity + (*channel - luminosity) * luminosity / (luminosity - smallest);
	}
	if (largest > 1.0f && largest > luminosity)
	{
		foreach (&channel : clipped) *channel = luminosity + (*channel - luminosity) * (1.0f - luminosity) / (largest - luminosity);
	}
	return clipped;
}

<*
 The spec's SetSat: `color` with saturation `saturation`: its smallest channel 0, its largest `saturation`, the middle
 one scaled between (all 0 when the color is grey).
*>
fn float[3] with_saturation(float[3] color, float saturation) @local
{
	float smallest = math::min(color[0], math::min(color[1], color[2]));
	float range = saturation_of(color);
	if (range <= 0.0f) return { 0.0f, 0.0f, 0.0f };
	return {
		(color[0] - smallest) * saturation / range,
		(color[1] - smallest) * saturation / range,
		(color[2] - smallest) * saturation / range,
	};
}

// ----------------------------------------------------------------------------------------------- the picture

<*
 A picture of red, green and blue texels, row by row. Zig: Picture, whose `?[]bool transparent` and `?[]u8 alpha`
 are `has_transparency` + `transparent` and `has_alpha` + `alpha` here (false: the slice is unused).
*>
struct Picture
{
	usz width;
	usz height;
	Rgb8[] texels;
	<* which texels are see-through (a BC1 texture's cut-outs) *>
	bool has_transparency;
	bool[] transparent;
	<* each texel's alpha (a BC3 texture's) *>
	bool has_alpha;
	char[] alpha;
}

<* Zig: Picture.isTransparent. *>
fn bool Picture.is_transparent(&self, usz texel_index)
{
	if (!self.has_transparency) return false;
	return self.transparent[texel_index];
}

<*
 Half the size (at least 1x1), each texel the average of the 2x2 (or fewer, at an odd edge) it covers. A texel is
 see-through when most of what it covers is (a tie stays solid); its color is the average of the solid texels it
 covers. Allocated with `allocator`. Zig: Picture.halved.
*>
fn Picture Picture.halved(&self, Allocator allocator)
{
	usz width = max((usz)1, self.width / 2);
	usz height = max((usz)1, self.height / 2);
	Picture half = { .width = width, .height = height, .has_transparency = self.has_transparency, .has_alpha = self.has_alpha };
	half.texels = alloc::alloc_array(allocator, Rgb8, (sz)(width * height));
	if (half.has_transparency) half.transparent = alloc::alloc_array(allocator, bool, (sz)(width * height));
	if (half.has_alpha) half.alpha = alloc::alloc_array(allocator, char, (sz)(width * height));
	for (usz y = 0; y < height; y++)
	{
		for (usz x = 0; x < width; x++)
		{
			uint alpha_sum = 0;
			uint[3] solid_sums = { 0, 0, 0 };
			uint[3] all_sums = { 0, 0, 0 };
			uint solid_count = 0;
			uint count = 0;
			for (usz dy = 0; dy < 2; dy++)
			{
				for (usz dx = 0; dx < 2; dx++)
				{
					usz source_x = x * 2 + dx;
					usz source_y = y * 2 + dy;
					if (source_x >= self.width || source_y >= self.height) continue;
					usz source_index = source_y * self.width + source_x;
					Rgb8 source = self.texels[source_index];
					for (usz channel = 0; channel < 3; channel++) all_sums[channel] += source[channel];
					if (self.has_alpha) alpha_sum += self.alpha[source_index];
					count++;
					if (self.is_transparent(source_index)) continue;
					for (usz channel = 0; channel < 3; channel++) solid_sums[channel] += source[channel];
					solid_count++;
				}
			}
			uint[3] sums = solid_count > 0 ? solid_sums : all_sums;
			uint averaged_count = solid_count > 0 ? solid_count : count;
			for (usz channel = 0; channel < 3; channel++)
			{
				half.texels[y * width + x][channel] = (char)((sums[channel] + averaged_count / 2) / averaged_count);
			}
			if (half.has_transparency) half.transparent[y * width + x] = 2 * solid_count < count;
			if (half.has_alpha) half.alpha[y * width + x] = (char)((alpha_sum + count / 2) / count);
		}
	}
	return half;
}

<* Level 0 of BC1 texture `texture` (in BNTX file `data`) as a picture, with its see-through texels. *>
fn Picture? decode_bc1_level_zero(Allocator allocator, char[] data, Texture texture) @local
{
	usz width = texture.width;
	usz height = texture.height;
	usz blocks_wide = (width + 3) / 4;
	usz blocks_high = (height + 3) / 4;
	Picture picture = { .width = width, .height = height };
	picture.texels = alloc::alloc_array(allocator, Rgb8, (sz)(width * height));
	picture.transparent = alloc::alloc_array(allocator, bool, (sz)(width * height));
	bool any_transparent = false;
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			usz block_offset = texture.data_offset + bntx::block_linear_byte_offset(block_x * bc1::BLOCK_SIZE, block_y,
				blocks_wide * bc1::BLOCK_SIZE, texture.block_height_gobs);
			if (block_offset + bc1::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			char[bc1::BLOCK_SIZE]* block = (char[bc1::BLOCK_SIZE]*)&data[block_offset];
			Rgb8[bc1::TEXELS_PER_BLOCK] block_texels = bc1::decode_block(block);
			ushort block_transparent = bc1::transparent_texels(block);
			if (block_transparent != 0) any_transparent = true;
			for (usz texel_y = 0; texel_y < 4; texel_y++)
			{
				for (usz texel_x = 0; texel_x < 4; texel_x++)
				{
					usz x = block_x * 4 + texel_x;
					usz y = block_y * 4 + texel_y;
					if (x >= width || y >= height) continue;
					usz texel_index = texel_y * 4 + texel_x;
					picture.texels[y * width + x] = block_texels[texel_index];
					picture.transparent[y * width + x] = (block_transparent >> texel_index) & 1 != 0;
				}
			}
		}
	}
	picture.has_transparency = any_transparent;
	return picture;
}

<* Level 0 of BC3 texture `texture` (in BNTX file `data`) as a picture, with its alpha. *>
fn Picture? decode_bc3_level_zero(Allocator allocator, char[] data, Texture texture) @local
{
	usz width = texture.width;
	usz height = texture.height;
	usz blocks_wide = (width + 3) / 4;
	usz blocks_high = (height + 3) / 4;
	Picture picture = { .width = width, .height = height, .has_alpha = true };
	picture.texels = alloc::alloc_array(allocator, Rgb8, (sz)(width * height));
	picture.alpha = alloc::alloc_array(allocator, char, (sz)(width * height));
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			usz block_offset = texture.data_offset + bntx::block_linear_byte_offset(block_x * bc3::BLOCK_SIZE, block_y,
				blocks_wide * bc3::BLOCK_SIZE, texture.block_height_gobs);
			if (block_offset + bc3::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			DecodedBlock decoded = bc3::decode_block((char[bc3::BLOCK_SIZE]*)&data[block_offset]);
			for (usz texel_y = 0; texel_y < 4; texel_y++)
			{
				for (usz texel_x = 0; texel_x < 4; texel_x++)
				{
					usz x = block_x * 4 + texel_x;
					usz y = block_y * 4 + texel_y;
					if (x >= width || y >= height) continue;
					picture.texels[y * width + x] = decoded.texels[texel_y * 4 + texel_x];
					picture.alpha[y * width + x] = decoded.alphas[texel_y * 4 + texel_x];
				}
			}
		}
	}
	return picture;
}

<* Level 0 of ASTC texture `texture` (in BNTX file `data`) as a picture. *>
fn Picture? decode_astc_level_zero(Allocator allocator, char[] data, Texture texture) @local
{
	uint[2] footprint;
	if (!bntx::astc_footprint(texture.format, &footprint)) return bytes::INVALID_DATA~;
	usz footprint_width = footprint[0];
	usz footprint_height = footprint[1];
	usz width = texture.width;
	usz height = texture.height;
	usz blocks_wide = (width + footprint_width - 1) / footprint_width;
	usz blocks_high = (height + footprint_height - 1) / footprint_height;
	Picture picture = { .width = width, .height = height };
	picture.texels = alloc::alloc_array(allocator, Rgb8, (sz)(width * height));
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] block_texels;
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			usz block_offset = texture.data_offset + bntx::block_linear_byte_offset(block_x * astc::BLOCK_SIZE, block_y,
				blocks_wide * astc::BLOCK_SIZE, texture.block_height_gobs);
			if (block_offset + astc::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			astc::decode_block_of_footprint((char[astc::BLOCK_SIZE]*)&data[block_offset], footprint[0], footprint[1], &block_texels);
			for (usz texel_y = 0; texel_y < footprint_height; texel_y++)
			{
				for (usz texel_x = 0; texel_x < footprint_width; texel_x++)
				{
					usz x = block_x * footprint_width + texel_x;
					usz y = block_y * footprint_height + texel_y;
					if (x >= width || y >= height) continue;
					astc::Rgba texel = block_texels[texel_y * footprint_width + texel_x];
					picture.texels[y * width + x] = { texel.r, texel.g, texel.b };
				}
			}
		}
	}
	return picture;
}

<* A channel byte as 0-1. Zig: unitOf. *>
fn float unit_of(char channel) => (float)channel / 255.0f;

<* A 0-1 channel as a byte: clamped, then rounded half away from zero (Zig's @round). Zig: byteOf. *>
fn char byte_of(float unit) => (char)math::round(math::clamp(unit, 0.0f, 1.0f) * 255.0f);

<*
 Each part's chosen swatch color, index for index with a texture's `parts` (not chosen: the part keeps its color).
 Zig: ChosenPartColors, `[max_fabric_parts]?Rgb`.
*>
alias ChosenPartColors = ChosenColor[MAX_FABRIC_PARTS];

<*
 Recolors `picture` in place: each part of `tunic` with its chosen color blended over it. Every part's share of a
 texel is found from the texel's own color (before any part changed it), so one part's new color never makes a texel
 count as another part; where two parts' fades overlap, the texel mixes both new colors. Zig: recolorPicture.
*>
fn void recolor_picture(Picture picture, TunicTexture* tunic, ChosenPartColors chosen_colors, TunicBlendMode blend_mode)
{
	bool[MAX_FABRIC_PARTS] has_recoloring;
	Recoloring[MAX_FABRIC_PARTS] recolorings;
	for (usz part_index = 0; part_index < tunic.parts.len; part_index++)
	{
		if (!chosen_colors[part_index].is_chosen) continue;
		has_recoloring[part_index] = true;
		recolorings[part_index] = { .blend_mode = blend_mode, .swatch = chosen_colors[part_index].color.to_unit_floats() };
	}
	foreach (usz texel_index, &texel : picture.texels)
	{
		if (picture.is_transparent(texel_index)) continue;
		float[3] unit = { unit_of((*texel)[0]), unit_of((*texel)[1]), unit_of((*texel)[2]) };
		Hsv texel_hsv = hsv_from_unit_rgb(unit[0], unit[1], unit[2]);
		float shares_sum = 0.0f;
		float[3] recolored_sum = { 0.0f, 0.0f, 0.0f };
		foreach (part_index, &part : tunic.parts)
		{
			if (!has_recoloring[part_index]) continue;
			float share = fabric_share(texel_hsv, part);
			if (share <= 0.0f) continue;
			float[3] recolored = recolorings[part_index].blended_texel(unit);
			for (usz channel = 0; channel < 3; channel++) recolored_sum[channel] += recolored[channel] * share;
			shares_sum += share;
		}
		if (shares_sum <= 0.0f) continue;
		// overlapping parts' shares can add past 1: then the texel is all new color, split between them
		float scale = shares_sum > 1.0f ? 1.0f / shares_sum : 1.0f;
		float kept_share = 1.0f - math::min(shares_sum, 1.0f);
		float[3] mixed;
		for (usz channel = 0; channel < 3; channel++) mixed[channel] = unit[channel] * kept_share + recolored_sum[channel] * scale;
		*texel = { byte_of(mixed[0]), byte_of(mixed[1]), byte_of(mixed[2]) };
	}
}

<*
 `picture` as one mip level, BC3 when it has alpha values and BC1 otherwise: block linear with one-GOB blocks, padded
 to whole GOBs. Allocated with `allocator`. Zig: encodeLevel.
*>
fn char[] encode_level(Allocator allocator, Picture picture) @local
{
	usz encoded_block_size = picture.has_alpha ? bc3::BLOCK_SIZE : bc1::BLOCK_SIZE;
	usz blocks_wide = (picture.width + 3) / 4;
	usz blocks_high = (picture.height + 3) / 4;
	usz width_bytes = blocks_wide * encoded_block_size;
	// zeroed: the padding to whole GOBs
	char[] level = alloc::new_array(allocator, char, (sz)bntx::level_size_with_one_gob_blocks(width_bytes, blocks_high));
	Rgb8[bc1::TEXELS_PER_BLOCK] block_texels;
	char[bc1::TEXELS_PER_BLOCK] block_alphas;
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			ushort transparent_texels = 0;
			for (usz texel_y = 0; texel_y < 4; texel_y++)
			{
				for (usz texel_x = 0; texel_x < 4; texel_x++)
				{
					// past the edge of a small level: the edge texel again
					usz x = min(block_x * 4 + texel_x, picture.width - 1);
					usz y = min(block_y * 4 + texel_y, picture.height - 1);
					usz texel_index = texel_y * 4 + texel_x;
					block_texels[texel_index] = picture.texels[y * picture.width + x];
					if (picture.has_alpha) block_alphas[texel_index] = picture.alpha[y * picture.width + x];
					if (picture.is_transparent(y * picture.width + x)) transparent_texels |= (ushort)1 << texel_index;
				}
			}
			usz offset = bntx::block_linear_byte_offset(block_x * encoded_block_size, block_y, width_bytes, 1);
			if (picture.has_alpha)
			{
				char[bc3::BLOCK_SIZE] block = bc3::encode_block(&block_texels, &block_alphas);
				level[offset:bc3::BLOCK_SIZE] = block[..];
			}
			else
			{
				char[bc1::BLOCK_SIZE] block = transparent_texels != 0
					? bc1::encode_block_with_transparency(&block_texels, transparent_texels)
					: bc1::encode_block(&block_texels);
				level[offset:bc1::BLOCK_SIZE] = block[..];
			}
		}
	}
	return level;
}

<*
 Mip level 0 of single-texture BNTX file `data` (one of TUNIC_TEXTURES, unpacked) as a picture, allocated with
 `allocator`. Most of the game's tunic textures are ASTC; a few are BC1 (the adult's threading) or BC3 (the cloth
 tiles). Fails with bytes::INVALID_DATA. Zig: decodeLevelZero.
*>
fn Picture? decode_level_zero(Allocator allocator, char[] data) => decode_layer_level_zero(allocator, data, 0);

<*
 Mip level 0 of array layer `layer` of single-texture BNTX file `data` (unpacked) as a picture, allocated with
 `allocator`; layer 0 is the only one of a texture that isn't an array. Fails with bytes::INVALID_DATA.
*>
fn Picture? decode_layer_level_zero(Allocator allocator, char[] data, uint layer)
{
	Texture texture = bntx::texture_at(data, 0)!;
	if (layer >= texture.layer_count) return bytes::INVALID_DATA~;
	texture.data_offset = texture.layer_data_offset(layer);
	switch (texture.format)
	{
		case bntx::FORMAT_BC1_SRGB: return decode_bc1_level_zero(allocator, data, texture);
		case bntx::FORMAT_BC3_SRGB: return decode_bc3_level_zero(allocator, data, texture);
		default: return decode_astc_level_zero(allocator, data, texture);
	}
}

<*
 The BNTX file `original` (one of TUNIC_TEXTURES, unpacked) with its parts recolored toward `chosen_colors`, as BC1
 (BC3 when it has alpha). Everything, the result included, is allocated with `allocator` (meant to be an arena: the
 intermediate pictures are not freed). Fails with bytes::INVALID_DATA. Zig: recolorTunicTexture.
*>
fn char[]? recolor_tunic_texture(Allocator allocator, char[] original, TunicTexture* tunic, ChosenPartColors chosen_colors, TunicBlendMode blend_mode)
{
	Picture picture = decode_level_zero(allocator, original)!;
	recolor_picture(picture, tunic, chosen_colors, blend_mode);
	char[] rebuilt = rebuilt_with_picture(allocator, original, picture)!;
	if (tunic.has_copy)
	{
		// the copy's texture is named like its file (the same length: nothing else moves)
		if (rename_in_place(rebuilt, tunic.copy.game_texture_name, tunic.copy.copy_texture_name) == 0) return bytes::INVALID_DATA~;
	}
	return rebuilt;
}

<*
 The single-texture BNTX file `original` with `picture` as its image: every mip level made again from it (each half
 the one before), as BC1 sRGB (BC3 when the picture has alpha). Everything, the result included, is allocated with
 `allocator` (an arena). Also bronze_scale's. Fails with bytes::INVALID_DATA.
*>
fn char[]? rebuilt_with_picture(Allocator allocator, char[] original, Picture picture)
{
	return rebuilt_with_layer_pictures(allocator, original, { picture });
}

<*
 The single-texture BNTX file `original` with `layer_pictures` as its images, one per array layer (all of them: a
 texture array such as a tree billboard holds several views, and a layer left out would be drawn from garbage); each
 layer's mip levels made again from its picture, as in `rebuilt_with_picture`. The pictures all have alpha or all
 have none. Allocated with `allocator` (an arena). Fails with bytes::INVALID_DATA.
*>
fn char[]? rebuilt_with_layer_pictures(Allocator allocator, char[] original, Picture[] layer_pictures)
{
	Texture texture = bntx::texture_at(original, 0)!;
	if (layer_pictures.len != texture.layer_count) return bytes::INVALID_DATA~;
	bool has_alpha = layer_pictures[0].has_alpha;
	char[][] level_images = alloc::alloc_array(allocator, char[], (sz)texture.mip_count * (sz)texture.layer_count);
	foreach (layer, layer_picture : layer_pictures)
	{
		if (layer_picture.has_alpha != has_alpha) return bytes::INVALID_DATA~;
		Picture picture = layer_picture;
		for (usz level = 0; level < texture.mip_count; level++)
		{
			if (level > 0) picture = picture.halved(allocator);
			level_images[(usz)layer * texture.mip_count + level] = encode_level(allocator, picture);
		}
	}
	uint new_format = has_alpha ? bntx::FORMAT_BC3_SRGB : bntx::FORMAT_BC1_SRGB;
	return bntx::rebuild_with_image(allocator, original, new_format, level_images);
}

<* Where `needle` first starts in `haystack` at or after `from`, or NOT_FOUND. Zig: std.mem.indexOfPos. *>
fn usz? index_of_from(char[] haystack, usz from, char[] needle) @local
{
	if (needle.len == 0) return from <= haystack.len ? from : NOT_FOUND~;
	if (haystack.len < needle.len) return NOT_FOUND~;
	char first_byte = needle[0];
	for (usz start = from; start + needle.len <= haystack.len; start++)
	{
		if (haystack[start] != first_byte) continue;
		if (haystack[start:needle.len] == needle) return start;
	}
	return NOT_FOUND~;
}

<* Overwrites every `old_name` in `data` with `new_name` (the same length); returns how many there were. Zig: renameInPlace. *>
fn usz rename_in_place(char[] data, String old_name, String new_name)
{
	assert(old_name.len == new_name.len);
	usz count = 0;
	usz search_from = 0;
	while (try found = index_of_from(data, search_from, old_name))
	{
		data[found:new_name.len] = ((char[])new_name)[..];
		search_from = found + new_name.len;
		count++;
	}
	return count;
}

// ------------------------------------------------------------------------------------------------- the patch

<* One texture's work on a worker thread. Zig: RecolorJob (`result: ?[]u8` is a null `result.ptr` here). *>
struct RecolorJob @local
{
	TunicTexture* tunic;
	ChosenPartColors chosen_colors;
	TunicBlendMode blend_mode;
	char[] original;
	<* the job's own memory (an arena over the thread-safe heap, so threads never share an arena's state) *>
	DynamicArenaAllocator arena;
	char[] result;
	bool failed;
}

<* Zig: RecolorQueue. *>
struct RecolorQueue @local
{
	RecolorJob[] jobs;
	<* the next job no thread has taken *>
	Atomic{usz} next_job;
}

<* Takes the next job no thread has taken, until none is left. Zig: RecolorQueue.work. *>
fn void RecolorQueue.work(&self)
{
	while (true)
	{
		// relaxed (Zig's .monotonic): each job is written by one thread, read after the threads are joined
		usz job_index = self.next_job.add(1, RELAXED);
		if (job_index >= self.jobs.len) return;
		RecolorJob* job = &self.jobs[job_index];
		char[]? recolored = recolor_tunic_texture(&job.arena, job.original, job.tunic, job.chosen_colors, job.blend_mode);
		if (catch recolored)
		{
			job.failed = true;
			continue;
		}
		job.result = recolored;
	}
}

<* A started thread's body. *>
fn int work_on_worker_thread(void* argument) @local
{
	RecolorQueue* queue = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread; nothing here uses it today, but a callee may
	@pool_init(mem, 64 * 1024)
	{
		queue.work();
	};
	return 0;
}

<*
 Recolors the texture of every tunic with a chosen color. Only warns (never fails the seed): a texture that can't be
 read keeps the game's colors. Faults are patchset's (reading and emitting). Zig: patchTunicColors.
*>
fn void? patch_tunic_colors(PatchSet* patches, Restbl* size_table, Cosmetics* chosen_cosmetics, Progress* progress)
{
	return patch_tunic_colors_on_threads(patches, size_table, chosen_cosmetics, progress, threads::target_thread_count());
}

<*
 `patch_tunic_colors` with at most `thread_count` threads (this one counted; 0 counts as 1) instead of
 threads::target_thread_count(). Kept apart so the tests can check that one thread and several give the same bytes.
 (Not in Zig, which always used targetThreadCount.)
*>
fn void? patch_tunic_colors_on_threads(PatchSet* patches, Restbl* size_table, Cosmetics* chosen_cosmetics, Progress* progress, usz thread_count)
{
	if (!chosen_cosmetics.changes_tunic_colors()) return;
	RecolorJob[TUNIC_TEXTURES.len] job_storage;
	usz job_count = 0;
	defer
	{
		foreach (&job : job_storage[:job_count]) job.arena.free();
	}
	foreach (&tunic : TUNIC_TEXTURES)
	{
		ChosenPartColors chosen_colors;
		bool any_chosen = false;
		foreach (part_index, part : tunic.parts)
		{
			Rgb? chosen = chosen_cosmetics.chosen_color(part.option);
			if (catch chosen) continue;
			chosen_colors[part_index] = { .is_chosen = true, .color = chosen };
			any_chosen = true;
		}
		if (!any_chosen) continue;
		if (!patches.world.files.exists(tunic.file))
		{
			progress.log("warning: tunic colors: %s is not in the game; that part keeps its color", tunic.file);
			continue;
		}
		patchset::Latest original = patches.read(tunic.file)!;
		RecolorJob* job = &job_storage[job_count];
		*job = {
			.tunic = tunic,
			.chosen_colors = chosen_colors,
			.blend_mode = chosen_cosmetics.tunic_blend_mode,
			.original = original.data,
		};
		job.arena.init(mem, 4 * 1024 * 1024);
		job_count++;
	}
	if (job_count == 0) return;

	RecolorQueue queue = { .jobs = job_storage[:job_count] };
	usz wanted_thread_count = min(thread_count, job_count);
	// this thread works too, so one fewer is started
	usz extra_thread_count = wanted_thread_count > 0 ? wanted_thread_count - 1 : 0;
	Thread[TUNIC_TEXTURES.len] worker_threads;
	usz started_count = 0;
	while (started_count < extra_thread_count)
	{
		// a thread the system won't start is left out: the threads already running (and this one) do its share
		if (catch worker_threads[started_count].create(&work_on_worker_thread, &queue)) break;
		started_count++;
	}
	queue.work();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();

	usz textures_recolored = 0;
	foreach (&job : job_storage[:job_count])
	{
		if (job.failed || job.result.ptr == null)
		{
			progress.log("warning: tunic colors: %s isn't laid out as expected; that part keeps its color", job.tunic.file);
			continue;
		}
		patchset::Latest original = patches.read(job.tunic.file)!;
		if (job.tunic.has_copy)
		{
			if (!emit_links_copy(patches, size_table, job.tunic.copy, job.tunic.file, original, job.result, progress)!) continue;
		}
		else
		{
			patches.emit_zs(job.tunic.file, original, job.result)!;
		}
		textures_recolored++;
	}
	progress.log("Cosmetics: tunic colors changed (%d textures, %s blend)", textures_recolored, chosen_cosmetics.tunic_blend_mode.toml_key);
}

<* The size table's key of romfs path `rel`: without its ".zs". *>
fn String size_key_of(String rel) @local => rel.ends_with(".zs") ? rel[:rel.len - 3] : rel;

<*
 Writes `recolored` as Link's own copy of a shared texture and points Link's models at it. Returns false (with a
 warning, nothing written) when a model doesn't name the texture as expected. Zig: emitLinksCopy.
*>
fn bool? emit_links_copy(PatchSet* patches, Restbl* size_table, TextureCopy copy, String game_file, patchset::Latest original, char[] recolored, Progress* progress) @local
{
	// the size table entry first: a path whose entry (or entry checksum) is taken can't be added safely
	if (size_table.is_crc_taken(size_key_of(copy.copy_file)))
	{
		progress.log("warning: tunic colors: %s can't get a size table entry; that part keeps its color", copy.copy_file);
		return false;
	}
	// every Link model naming the texture gets the copy's name (each names it once)
	bool[LINK_MODELS.len] has_renamed_model;
	char[][LINK_MODELS.len] renamed_models;
	patchset::Latest[LINK_MODELS.len] originals;
	foreach (model_index, model_file : LINK_MODELS)
	{
		if (!patches.world.files.exists(model_file)) continue;
		patchset::Latest model = patches.read(model_file)!;
		if (!@ok(index_of_from(model.data, 0, copy.game_texture_name))) continue;
		char[] renamed = alloc::alloc_array(patches.allocator, char, (sz)model.data.len);
		renamed[..] = model.data[..];
		if (rename_in_place(renamed, copy.game_texture_name, copy.copy_texture_name) != 1)
		{
			progress.log("warning: tunic colors: %s names %s more than once; that part keeps its color", model_file, copy.game_texture_name);
			return false;
		}
		has_renamed_model[model_index] = true;
		renamed_models[model_index] = renamed;
		originals[model_index] = model;
	}
	foreach (model_index, renamed : renamed_models)
	{
		if (!has_renamed_model[model_index]) continue;
		patches.emit_zs(LINK_MODELS[model_index], originals[model_index], renamed)!;
	}
	// the copy's entry: the game tile's (when it has one; the writer adds however much the copy grew)
	if (try game_size = size_table.get_size(size_key_of(game_file)))
	{
		size_table.set_size(size_key_of(copy.copy_file), game_size);
	}
	// a new file: its "original" is the game's tile, so the writer's size table step sees how much it grew
	patches.emit(copy.copy_file, original.data, recolored, original.dictionary, true)!;
	return true;
}
