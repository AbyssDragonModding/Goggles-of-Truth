// BC1 (DXT1) texture blocks: 4x4 texels in 8 bytes, written for recolored textures (the tunics,
// generator/tunic_colors). Translated from the Zig src/formats/bc1.zig (release 0.8.9).
//
// Why BC1: the game's own textures are ASTC, and this project only reads ASTC. BC1 is simple to write well, the game
// takes it (BNTX format 0x1a06, BC1 sRGB: the Playable Linkle mod ships Link's tunic textures this way), and at 8 bytes
// a block it is about the size of the game's ASTC 8x8.
//
// A block: two RGB565 colors (little-endian ushort each), then 16 two-bit indices (uint, texel 0 in the lowest bits,
// row by row). With color 0 > color 1 the four palette colors are c0, c1, (2*c0 + c1)/3 and (c0 + 2*c1)/3. With
// color 0 <= color 1 (the three-color mode) they are c0, c1, (c0 + c1)/2 and transparent. Blocks without transparent
// texels are written in the four-color mode (`encode_block`); blocks with some in the three-color mode
// (`encode_block_with_transparency`: the game's adult Kokiri Tunic cloth has see-through cut-outs).
//
// How the two colors are chosen: the line through the block's colors that spreads them most (the principal axis of
// their covariance, by power iteration), its two ends pulled in by 1/16 of the range (so the end colors aren't wasted
// on a single outlier), rounded to RGB565. Each texel then takes the nearest of the four palette colors.
//
// Byte parity with Zig: encoded blocks go into seeds, so the float math is Zig's exactly: every value is a 32-bit
// float (every literal carries the `f` suffix, so nothing is widened to double), the operations run in the same order,
// and rounding is half away from zero (Zig's @round, C3's math::round). Neither compiler fuses a multiply and an add
// here (Zig's default float mode is strict; c3c's -O0 to -O3 use strict float math), which the pinned values in
// test/formats/bc1_test.c3 check.
module goggles::formats::bc1;
import std::math;

const usz BLOCK_SIZE = 8;
const usz BLOCK_TEXELS = 4;
const usz TEXELS_PER_BLOCK = BLOCK_TEXELS * BLOCK_TEXELS;

<* One texel's red, green and blue (0-255). *>
alias Rgb8 = char[3];

<* Encodes 16 texels (row by row) into one BC1 block. *>
fn char[BLOCK_SIZE] encode_block(Rgb8[TEXELS_PER_BLOCK]* texels)
{
	ushort[2] endpoints = principal_axis_endpoint_colors(texels, 0);
	ushort packed_first = endpoints[0];
	ushort packed_second = endpoints[1];
	if (packed_first < packed_second) @swap(packed_first, packed_second);

	uint indices = 0;
	// why equal colors are special: with color 0 == color 1 the block is in its three-color mode; every texel then
	// takes index 0, which is that one color in both modes
	if (packed_first != packed_second)
	{
		Rgb8[4] palette = four_color_palette(packed_first, packed_second);
		foreach (usz texel_index, texel : *texels)
		{
			indices |= nearest_palette_index(texel, palette[..]) << (uint)(2 * texel_index);
		}
	}
	return pack_block(packed_first, packed_second, indices);
}

<*
 Encodes 16 texels (row by row) into one BC1 block in the three-color mode: the texels whose bit is set in
 `transparent_texels` (bit 0: texel 0) become transparent, the others take the nearest of the three colors.
*>
fn char[BLOCK_SIZE] encode_block_with_transparency(Rgb8[TEXELS_PER_BLOCK]* texels, ushort transparent_texels)
{
	// all transparent: any colors, every index 3
	if (transparent_texels == 0xFFFF) return pack_block(0, 0, 0xFFFF_FFFF);

	ushort[2] endpoints = principal_axis_endpoint_colors(texels, transparent_texels);
	ushort packed_first = endpoints[0];
	ushort packed_second = endpoints[1];
	// the three-color mode is color 0 <= color 1
	if (packed_first > packed_second) @swap(packed_first, packed_second);
	Rgb8[4] palette = three_color_palette(packed_first, packed_second);
	uint indices = 0;
	foreach (usz texel_index, texel : *texels)
	{
		bool is_transparent = (transparent_texels >> texel_index) & 1 != 0;
		uint index = is_transparent ? 3 : nearest_palette_index(texel, palette[0:3]);
		indices |= index << (uint)(2 * texel_index);
	}
	return pack_block(packed_first, packed_second, indices);
}

<* The texels of a block that are transparent (bit 0: texel 0): index 3 of a three-color-mode block. *>
fn ushort transparent_texels(char[BLOCK_SIZE]* block)
{
	ushort packed_first = read_u16_little(block, 0);
	ushort packed_second = read_u16_little(block, 2);
	if (packed_first > packed_second) return 0;
	uint indices = read_u32_little(block, 4);
	ushort transparent = 0;
	for (usz texel_index = 0; texel_index < TEXELS_PER_BLOCK; texel_index++)
	{
		if ((indices >> (uint)(2 * texel_index)) & 3 == 3) transparent |= (ushort)1 << texel_index;
	}
	return transparent;
}

<* Decodes a block read in the four-color mode whatever the order of its colors (BC3's color block). *>
fn Rgb8[TEXELS_PER_BLOCK] decode_block_four_color(char[BLOCK_SIZE]* block)
{
	Rgb8[4] palette = four_color_palette(read_u16_little(block, 0), read_u16_little(block, 2));
	return texels_from_palette(&palette, read_u32_little(block, 4));
}

<* Decodes one BC1 block into its 16 texels (row by row; three-color mode's fourth color is black). *>
fn Rgb8[TEXELS_PER_BLOCK] decode_block(char[BLOCK_SIZE]* block)
{
	ushort packed_first = read_u16_little(block, 0);
	ushort packed_second = read_u16_little(block, 2);
	Rgb8[4] palette = packed_first > packed_second
		? four_color_palette(packed_first, packed_second)
		: three_color_palette(packed_first, packed_second);
	return texels_from_palette(&palette, read_u32_little(block, 4));
}

// ---------------------------------------------------------------------------------------------------------- helpers

fn Rgb8[TEXELS_PER_BLOCK] texels_from_palette(Rgb8[4]* palette, uint indices) @local
{
	Rgb8[TEXELS_PER_BLOCK] texels;
	foreach (usz texel_index, &texel : texels) *texel = (*palette)[(indices >> (uint)(2 * texel_index)) & 3];
	return texels;
}

<* The 8-byte block: the two colors, then the indices, all little-endian. *>
fn char[BLOCK_SIZE] pack_block(ushort packed_first, ushort packed_second, uint indices) @local
{
	return {
		(char)packed_first, (char)(packed_first >> 8),
		(char)packed_second, (char)(packed_second >> 8),
		(char)indices, (char)(indices >> 8), (char)(indices >> 16), (char)(indices >> 24),
	};
}

fn ushort read_u16_little(char[BLOCK_SIZE]* block, usz offset) @local
{
	return (ushort)(*block)[offset] | (ushort)(*block)[offset + 1] << 8;
}

fn uint read_u32_little(char[BLOCK_SIZE]* block, usz offset) @local
{
	return (uint)(*block)[offset] | (uint)(*block)[offset + 1] << 8 | (uint)(*block)[offset + 2] << 16
		| (uint)(*block)[offset + 3] << 24;
}

<* The palette color closest to `texel` (squared distance; the first on a tie). *>
fn uint nearest_palette_index(Rgb8 texel, Rgb8[] palette) @local
{
	uint best_index = 0;
	uint best_distance = uint::max;
	foreach (usz palette_index, palette_color : palette)
	{
		uint distance = 0;
		for (usz channel = 0; channel < 3; channel++)
		{
			int difference = (int)texel[channel] - (int)palette_color[channel];
			distance += (uint)(difference * difference);
		}
		if (distance < best_distance)
		{
			best_distance = distance;
			best_index = (uint)palette_index;
		}
	}
	return best_index;
}

macro bool @is_skipped(ushort skipped_texels, usz texel_index) @local => (skipped_texels >> texel_index) & 1 != 0;

<*
 The block's two end colors (RGB565, in no particular order), from its texels whose bit is clear in `skipped_texels`
 (at least one must be).
*>
fn ushort[2] principal_axis_endpoint_colors(Rgb8[TEXELS_PER_BLOCK]* texels, ushort skipped_texels) @local
{
	// the mean and the covariance of the block's colors
	float[3] mean = { 0.0f, 0.0f, 0.0f };
	float used_count = 0.0f;
	foreach (usz texel_index, texel : *texels)
	{
		if (@is_skipped(skipped_texels, texel_index)) continue;
		for (usz channel = 0; channel < 3; channel++) mean[channel] += (float)texel[channel];
		used_count += 1.0f;
	}
	foreach (&channel_mean : mean) *channel_mean /= used_count;
	float[3][3] covariance;
	foreach (usz texel_index, texel : *texels)
	{
		if (@is_skipped(skipped_texels, texel_index)) continue;
		float[3] centered;
		for (usz channel = 0; channel < 3; channel++) centered[channel] = (float)texel[channel] - mean[channel];
		for (usz row = 0; row < 3; row++)
		{
			for (usz column = 0; column < 3; column++) covariance[row][column] += centered[row] * centered[column];
		}
	}
	// the principal axis: a few rounds of power iteration (starting along grey, which a block's spread rarely stands
	// at right angles to)
	float[3] axis = { 1.0f, 1.0f, 1.0f };
	for (int round = 0; round < 8; round++)
	{
		float[3] next = { 0.0f, 0.0f, 0.0f };
		for (usz row = 0; row < 3; row++)
		{
			for (usz column = 0; column < 3; column++) next[row] += covariance[row][column] * axis[column];
		}
		float length = math::sqrt(next[0] * next[0] + next[1] * next[1] + next[2] * next[2]);
		// a flat block (one color): any axis does
		if (length < 1e-6f) break;
		for (usz channel = 0; channel < 3; channel++) axis[channel] = next[channel] / length;
	}
	float lowest = float::inf;
	float highest = -float::inf;
	foreach (usz texel_index, texel : *texels)
	{
		if (@is_skipped(skipped_texels, texel_index)) continue;
		float projection = 0.0f;
		for (usz channel = 0; channel < 3; channel++)
		{
			projection += ((float)texel[channel] - mean[channel]) * axis[channel];
		}
		lowest = math::min(lowest, projection);
		highest = math::max(highest, projection);
	}
	float inset = (highest - lowest) / 16.0f;
	float[3] color_high;
	float[3] color_low;
	for (usz channel = 0; channel < 3; channel++)
	{
		color_high[channel] = mean[channel] + (highest - inset) * axis[channel];
		color_low[channel] = mean[channel] + (lowest + inset) * axis[channel];
	}
	return { pack_rgb565(color_high), pack_rgb565(color_low) };
}

fn Rgb8[4] four_color_palette(ushort packed_first, ushort packed_second) @local
{
	Rgb8 first = unpack_rgb565(packed_first);
	Rgb8 second = unpack_rgb565(packed_second);
	Rgb8[4] palette = { first, second, {}, {} };
	for (usz channel = 0; channel < 3; channel++)
	{
		palette[2][channel] = (char)((2 * (uint)first[channel] + second[channel] + 1) / 3);
		palette[3][channel] = (char)(((uint)first[channel] + 2 * (uint)second[channel] + 1) / 3);
	}
	return palette;
}

<* The three-color mode's palette; its fourth entry (transparent) is black. *>
fn Rgb8[4] three_color_palette(ushort packed_first, ushort packed_second) @local
{
	Rgb8 first = unpack_rgb565(packed_first);
	Rgb8 second = unpack_rgb565(packed_second);
	Rgb8 middle;
	for (usz channel = 0; channel < 3; channel++) middle[channel] = (char)(((uint)first[channel] + second[channel]) / 2);
	return { first, second, middle, { 0, 0, 0 } };
}

<* Rounds each channel (clamped to 0-255) half away from zero to 5, 6 and 5 bits, as Zig's @round. *>
fn ushort pack_rgb565(float[3] color) @local
{
	ushort red = (ushort)math::round(math::clamp(color[0], 0.0f, 255.0f) * 31.0f / 255.0f);
	ushort green = (ushort)math::round(math::clamp(color[1], 0.0f, 255.0f) * 63.0f / 255.0f);
	ushort blue = (ushort)math::round(math::clamp(color[2], 0.0f, 255.0f) * 31.0f / 255.0f);
	return red << 11 | green << 5 | blue;
}

fn Rgb8 unpack_rgb565(ushort packed_color) @local
{
	uint red = (packed_color >> 11) & 31;
	uint green = (packed_color >> 5) & 63;
	uint blue = packed_color & 31;
	return { (char)((red << 3) | (red >> 2)), (char)((green << 2) | (green >> 4)), (char)((blue << 3) | (blue >> 2)) };
}
