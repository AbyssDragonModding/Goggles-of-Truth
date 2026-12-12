// Tests for goggles::formats::bc1 (src/formats/bc1.c3).
//
// The first three tests are the Zig module's own tests. The others pin what the frozen Zig src/formats/bc1.zig
// (release 0.8.9, Zig 0.17.1, the same output in Debug and ReleaseFast) produced, printed by a throwaway Zig program
// that fed it the very same blocks: a few edge-case blocks byte for byte, then SHA-256 digests over every output of
// many blocks (edge cases, 200,000 random blocks of six kinds with random transparency masks) and of three synthetic
// texture-sized images. Encoded textures go into seeds, so any drift in the float math shows up here.
module goggles::tests::formats::bc1;
import goggles::formats::bc1;
import std::hash::sha256, std::math;

alias Block = Rgb8[bc1::TEXELS_PER_BLOCK];

fn int channel_difference(Rgb8 got, Rgb8 wanted, usz channel) @local
{
	return math::abs((int)got[channel] - (int)wanted[channel]);
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void one_color_block_comes_back_as_that_color() @test
{
	Rgb8 color = { 200, 60, 30 };
	Block texels;
	foreach (&texel : texels) *texel = color;
	char[bc1::BLOCK_SIZE] block = bc1::encode_block(&texels);
	Block decoded = bc1::decode_block(&block);
	foreach (texel : decoded)
	{
		for (usz channel = 0; channel < 3; channel++) assert(channel_difference(texel, color, channel) <= 4);
	}
}

fn void two_color_block_keeps_both_colors_close() @test
{
	Block texels;
	foreach (usz texel_index, &texel : texels)
	{
		*texel = texel_index % 2 == 0 ? (Rgb8){ 20, 40, 200 } : (Rgb8){ 220, 200, 30 };
	}
	char[bc1::BLOCK_SIZE] block = bc1::encode_block(&texels);
	Block decoded = bc1::decode_block(&block);
	foreach (usz texel_index, got : decoded)
	{
		// the ends are pulled in by 1/16 of the range, so up to about 15 off on a 200-wide spread
		for (usz channel = 0; channel < 3; channel++)
		{
			assert(channel_difference(got, texels[texel_index], channel) <= 20);
		}
	}
}

fn void transparent_texels_stay_transparent() @test
{
	Block texels;
	foreach (usz texel_index, &texel : texels)
	{
		*texel = texel_index % 2 == 0 ? (Rgb8){ 40, 120, 40 } : (Rgb8){ 90, 160, 60 };
	}
	ushort transparent = 0b1000_0000_0000_0011;
	char[bc1::BLOCK_SIZE] block = bc1::encode_block_with_transparency(&texels, transparent);
	assert(bc1::transparent_texels(&block) == transparent);
	Block decoded = bc1::decode_block(&block);
	foreach (usz texel_index, got : decoded)
	{
		if ((transparent >> texel_index) & 1 != 0) continue;
		for (usz channel = 0; channel < 3; channel++)
		{
			assert(channel_difference(got, texels[texel_index], channel) <= 20);
		}
	}
	// a four-color block has none
	char[bc1::BLOCK_SIZE] four_color_block = bc1::encode_block(&texels);
	assert(bc1::transparent_texels(&four_color_block) == 0);
}

// --------------------------------------------------------------------------------- blocks pinned to Zig's bytes

fn bool block_is(char[bc1::BLOCK_SIZE] got, char[bc1::BLOCK_SIZE] wanted) @local
{
	foreach (index, byte : got) if (byte != wanted[index]) return false;
	return true;
}

fn void edge_case_blocks_match_zig() @test
{
	Block texels;
	// one color (200, 60, 30): equal end colors, every index 0
	foreach (&texel : texels) *texel = { 200, 60, 30 };
	assert(block_is(bc1::encode_block(&texels), x"e4c1e4c100000000"));
	assert(block_is(bc1::encode_block_with_transparency(&texels, 0b1000_0000_0000_0011), x"e4c1e4c10f0000c0"));
	// all transparent
	assert(block_is(bc1::encode_block_with_transparency(&texels, 0xFFFF), x"00000000ffffffff"));
	// black and white checker
	foreach (usz texel_index, &texel : texels) *texel = texel_index % 2 == 0 ? (Rgb8){ 0, 0, 0 } : (Rgb8){ 255, 255, 255 };
	assert(block_is(bc1::encode_block(&texels), x"7def821011111111"));
	assert(block_is(bc1::encode_block_with_transparency(&texels, 0x00F0), x"82107def44ff4444"));
	// black with one white outlier
	foreach (&texel : texels) *texel = { 0, 0, 0 };
	texels[0] = { 255, 255, 255 };
	assert(block_is(bc1::encode_block(&texels), x"7def821054555555"));
	assert(block_is(bc1::encode_block_with_transparency(&texels, 0x0F00), x"82107def0100ff00"));
	// a grey ramp, then a color ramp
	foreach (usz texel_index, &texel : texels) *texel = { (char)(texel_index * 17), (char)(texel_index * 17), (char)(texel_index * 17) };
	assert(block_is(bc1::encode_block(&texels), x"7def821055ffaa00"));
	foreach (usz texel_index, &texel : texels)
	{
		*texel = { (char)(texel_index * 17), (char)(255 - texel_index * 17), (char)((texel_index * 40) % 256) };
	}
	assert(block_is(bc1::encode_block(&texels), x"b0e8aa0fd5ffaa00"));
	assert(block_is(bc1::encode_block_with_transparency(&texels, 0x1234), x"880f8ce830af6e57"));
}

// ------------------------------------------------------------------------------- digests pinned to Zig's output
//
// The block generator below is the throwaway Zig program's, line for line: change neither without the other.

struct BlockGenerator @local
{
	ulong split_state;
}

<* SplitMix64. *>
fn ulong BlockGenerator.next_random(&self)
{
	self.split_state += 0x9E3779B97F4A7C15;
	ulong mixed = self.split_state;
	mixed = (mixed ^ (mixed >> 30)) * 0xBF58476D1CE4E5B9;
	mixed = (mixed ^ (mixed >> 27)) * 0x94D049BB133111EB;
	return mixed ^ (mixed >> 31);
}

fn Rgb8 BlockGenerator.random_color(&self)
{
	Rgb8 color;
	// one draw per channel, in channel order
	for (usz channel = 0; channel < 3; channel++) color[channel] = (char)self.next_random();
	return color;
}

<* A block of one of six kinds: noise, a color with small noise, two colors, one color, a ramp, RGB565 near-steps. *>
fn Block BlockGenerator.random_block(&self)
{
	Block block;
	switch (self.next_random() % 6)
	{
		case 0:
			foreach (&texel : block) *texel = self.random_color();
		case 1:
			Rgb8 base = self.random_color();
			foreach (&texel : block)
			{
				for (usz channel = 0; channel < 3; channel++)
				{
					int value = (int)base[channel] + (int)(self.next_random() % 17) - 8;
					(*texel)[channel] = (char)math::clamp(value, 0, 255);
				}
			}
		case 2:
			Rgb8 first = self.random_color();
			Rgb8 second = self.random_color();
			ulong choice_bits = self.next_random();
			foreach (usz texel_index, &texel : block) *texel = (choice_bits >> texel_index) & 1 != 0 ? first : second;
		case 3:
			Rgb8 color = self.random_color();
			foreach (&texel : block) *texel = color;
		case 4:
			Rgb8 start = self.random_color();
			Rgb8 end = self.random_color();
			foreach (usz texel_index, &texel : block)
			{
				for (usz channel = 0; channel < 3; channel++)
				{
					(*texel)[channel] = (char)((int)start[channel] + ((int)end[channel] - (int)start[channel]) * (int)texel_index / 15);
				}
			}
		default:
			foreach (&texel : block)
			{
				for (usz channel = 0; channel < 3; channel++)
				{
					ulong step = self.next_random() % 32;
					(*texel)[channel] = (char)(step * 8 + (self.next_random() % 3) + 2);
				}
			}
	}
	return block;
}

fn ushort BlockGenerator.random_mask(&self)
{
	switch (self.next_random() % 4)
	{
		case 0: return 0;
		case 1: return (ushort)self.next_random();
		case 2: return 0xFFFF;
		default: return (ushort)1 << (self.next_random() % 16);
	}
}

<* Feeds every output for one block: both encodings, the transparent texels, and both decodings. *>
fn void hash_block_outputs(Sha256* digest, Block* texels, ushort transparent_mask) @local
{
	char[bc1::BLOCK_SIZE] four_color_block = bc1::encode_block(texels);
	char[bc1::BLOCK_SIZE] three_color_block = bc1::encode_block_with_transparency(texels, transparent_mask);
	ushort transparent = bc1::transparent_texels(&three_color_block);
	Block decoded = bc1::decode_block(&four_color_block);
	Block decoded_four_color = bc1::decode_block_four_color(&three_color_block);
	char[2] transparent_bytes = { (char)transparent, (char)(transparent >> 8) };
	digest.update(&four_color_block);
	digest.update(&three_color_block);
	digest.update(&transparent_bytes);
	digest.update(((char*)&decoded)[:bc1::TEXELS_PER_BLOCK * 3]);
	digest.update(((char*)&decoded_four_color)[:bc1::TEXELS_PER_BLOCK * 3]);
}

fn bool digest_is(Sha256* digest, String expected_hex) @local
{
	char[sha256::HASH_SIZE] result = digest.final();
	char[sha256::HASH_SIZE * 2] result_hex;
	foreach (index, byte : result)
	{
		result_hex[index * 2] = "0123456789abcdef"[byte >> 4];
		result_hex[index * 2 + 1] = "0123456789abcdef"[byte & 15];
	}
	return (String)result_hex[..] == expected_hex;
}

fn void edge_case_digest_matches_zig() @test
{
	Rgb8[*] edge_colors = {
		{ 0, 0, 0 }, { 255, 255, 255 }, { 200, 60, 30 }, { 4, 2, 4 }, { 132, 130, 132 },
		{ 255, 0, 0 }, { 0, 255, 0 }, { 0, 0, 255 }, { 127, 128, 129 }, { 251, 253, 251 },
	};
	ushort[*] masks = { 0, 0xFFFF, 0x0001, 0x8000, 0x7FFF, 0xFFFE, 0b1000_0000_0000_0011, 0x5555 };
	Sha256 digest;
	digest.init();
	foreach (color : edge_colors)
	{
		Block texels;
		foreach (&texel : texels) *texel = color;
		foreach (mask : masks) hash_block_outputs(&digest, &texels, mask);
	}
	foreach (usz first_index, first : edge_colors)
	{
		foreach (usz second_index, second : edge_colors)
		{
			if (first_index == second_index) continue;
			Block checker;
			foreach (usz texel_index, &texel : checker) *texel = texel_index % 2 == 0 ? first : second;
			hash_block_outputs(&digest, &checker, 0x00F0);
			Block outlier;
			foreach (&texel : outlier) *texel = first;
			outlier[first_index % 16] = second;
			hash_block_outputs(&digest, &outlier, 0x0F00);
		}
	}
	Block ramp;
	foreach (usz texel_index, &texel : ramp) *texel = { (char)(texel_index * 17), (char)(texel_index * 17), (char)(texel_index * 17) };
	hash_block_outputs(&digest, &ramp, 0);
	foreach (usz texel_index, &texel : ramp)
	{
		*texel = { (char)(texel_index * 17), (char)(255 - texel_index * 17), (char)((texel_index * 40) % 256) };
	}
	hash_block_outputs(&digest, &ramp, 0x1234);
	assert(digest_is(&digest, "340fd7f8b1445b939831af4c837a32f7ce92d642374b5afbc1487f5c38c4e7ca"), "edge-case blocks differ from Zig");
}

fn void random_blocks_digest_matches_zig() @test
{
	BlockGenerator generator = { .split_state = 20261211 };
	Sha256 digest;
	digest.init();
	for (usz block_number = 0; block_number < 200_000; block_number++)
	{
		Block texels = generator.random_block();
		ushort transparent_mask = generator.random_mask();
		hash_block_outputs(&digest, &texels, transparent_mask);
	}
	assert(digest_is(&digest, "31612d213e3dd14c56d4015f3710431fa3f699852d2afd1ac137a20c6ba21698"),
		"random blocks differ from Zig");
}

enum SyntheticImage @local
{
	GRADIENT,
	PATTERN_WITH_NOISE,
	CLOTH_WITH_HOLES,
}

<* SHA-256 of a synthetic image encoded block by block (blocks row by row); the cloth uses the three-color mode. *>
fn bool image_digest_is(BlockGenerator* generator, usz width, usz height, SyntheticImage kind, String expected_hex) @local
{
	Sha256 digest;
	digest.init();
	for (usz block_y = 0; block_y < height; block_y += 4)
	{
		for (usz block_x = 0; block_x < width; block_x += 4)
		{
			Block texels;
			ushort transparent_mask = 0;
			for (usz texel_index = 0; texel_index < 16; texel_index++)
			{
				usz x = block_x + texel_index % 4;
				usz y = block_y + texel_index / 4;
				ulong noise = generator.next_random();
				switch (kind)
				{
					case GRADIENT:
						texels[texel_index] = { (char)(x * 255 / (width - 1)), (char)(y * 255 / (height - 1)),
							(char)((x + y) * 255 / (width + height - 2)) };
					case PATTERN_WITH_NOISE:
						texels[texel_index] = { (char)(x ^ y), (char)(x * 3 + y * 5), (char)noise };
					case CLOTH_WITH_HOLES:
						// two greens with noise, in stripes
						bool in_stripe = ((x / 6) + (y / 9)) % 3 == 0;
						char shade = (char)(noise % 24);
						texels[texel_index] = in_stripe
							? (Rgb8){ 30 + shade, 110 + shade, 25 + shade / 2 }
							: (Rgb8){ 70 + shade, 160 + shade / 2, 50 + shade };
						if ((x / 4 + y / 7) % 5 == 0 || (noise >> 32) % 11 == 0) transparent_mask |= (ushort)1 << texel_index;
				}
			}
			char[bc1::BLOCK_SIZE] block = kind == CLOTH_WITH_HOLES
				? bc1::encode_block_with_transparency(&texels, transparent_mask)
				: bc1::encode_block(&texels);
			digest.update(&block);
		}
	}
	return digest_is(&digest, expected_hex);
}

fn void texture_sized_images_match_zig() @test
{
	BlockGenerator generator = { .split_state = 77 };
	assert(image_digest_is(&generator, 256, 256, GRADIENT,
		"b3fc328b22c908f3a6cb3a0040afceb74f6d3647e4a4ae1d598126e607591bf0"));
	assert(image_digest_is(&generator, 512, 512, PATTERN_WITH_NOISE,
		"30b7e81e6569781d019b4d1cb92b206010fe25304e1c8a422a99dcb9953bbcd5"));
	assert(image_digest_is(&generator, 1024, 1024, CLOTH_WITH_HOLES,
		"3a10f942a641572269ae916be88bcf2f11e1c2d28bfaec4c2b4e6b98383b2d6d"));
}
