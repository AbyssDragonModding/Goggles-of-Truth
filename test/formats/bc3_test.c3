// Tests for goggles::formats::bc3 (src/formats/bc3.c3).
//
// The first two tests are the Zig module's own tests. The others pin what the frozen Zig src/formats/bc3.zig (release
// 0.8.9, Zig 0.17.1) produced, printed by a throwaway Zig program fed the very same blocks: a few edge-case blocks
// byte for byte, then SHA-256 digests over every output of 200 edge-case blocks (pairs of alpha levels, ramps), of
// 200,000 random blocks of four color kinds and six alpha kinds (encoded, then decoded), and of 200,000 arbitrary
// 16-byte blocks decoded (both alpha modes, a quarter with equal ends). Encoded textures go into seeds.
module goggles::tests::formats::bc3;
import goggles::formats::bc3;
import goggles::formats::bc1;
import goggles::core::hash;
import std::hash::sha256, std::math;

alias Block = Rgb8[bc3::TEXELS_PER_BLOCK];
alias Alphas = char[bc3::TEXELS_PER_BLOCK];

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void a_blocks_colors_and_alpha_values_come_back_close() @test
{
	Block texels;
	Alphas alphas;
	foreach (usz texel_index, &texel : texels)
	{
		*texel = texel_index % 2 == 0 ? (Rgb8){ 60, 90, 40 } : (Rgb8){ 80, 120, 50 };
		alphas[texel_index] = (char)(22 + texel_index * 15);
	}
	char[bc3::BLOCK_SIZE] block = bc3::encode_block(&texels, &alphas);
	DecodedBlock decoded = bc3::decode_block(&block);
	foreach (usz texel_index, got : decoded.texels)
	{
		for (usz channel = 0; channel < 3; channel++)
		{
			assert(math::abs((int)got[channel] - (int)texels[texel_index][channel]) <= 8);
		}
	}
	// the range is 225: each value within half a step (225 / 14) of its own
	foreach (usz texel_index, got : decoded.alphas) assert(math::abs((int)got - (int)alphas[texel_index]) <= 17);
}

fn void a_block_of_one_alpha_value_keeps_it() @test
{
	Block texels;
	foreach (&texel : texels) *texel = { 10, 20, 30 };
	Alphas alphas;
	foreach (&alpha : alphas) *alpha = 200;
	char[bc3::BLOCK_SIZE] block = bc3::encode_block(&texels, &alphas);
	DecodedBlock decoded = bc3::decode_block(&block);
	foreach (alpha : decoded.alphas) assert(alpha == 200);
}

// ------------------------------------------------------------------------------------------ pinned Zig outputs

ulong split_state @local;

<* SplitMix64, the parity harness's generator. *>
fn ulong next_random() @local
{
	split_state += 0x9E3779B97F4A7C15;
	ulong z = split_state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn Rgb8 random_color() @local
{
	Rgb8 color;
	color[0] = (char)next_random();
	color[1] = (char)next_random();
	color[2] = (char)next_random();
	return color;
}

<* Four kinds: any colors, one color with noise, one color, two colors. *>
fn Block random_texels() @local
{
	Block block;
	switch (next_random() % 4)
	{
		case 0:
			foreach (&texel : block) *texel = random_color();
		case 1:
			Rgb8 base = random_color();
			foreach (&texel : block)
			{
				for (usz channel = 0; channel < 3; channel++)
				{
					int value = (int)base[channel] + (int)(next_random() % 17) - 8;
					(*texel)[channel] = (char)math::clamp(value, 0, 255);
				}
			}
		case 2:
			Rgb8 color = random_color();
			foreach (&texel : block) *texel = color;
		default:
			Rgb8 first = random_color();
			Rgb8 second = random_color();
			ulong bits = next_random();
			foreach (usz texel_index, &texel : block) *texel = (bits >> texel_index) & 1 != 0 ? first : second;
	}
	return block;
}

<* Six kinds: any values, one value, two values, a narrow range, a ramp, 0 / 255 / any. *>
fn Alphas random_alphas() @local
{
	Alphas alphas;
	switch (next_random() % 6)
	{
		case 0:
			foreach (&alpha : alphas) *alpha = (char)next_random();
		case 1:
			char value = (char)next_random();
			foreach (&alpha : alphas) *alpha = value;
		case 2:
			char first = (char)next_random();
			char second = (char)next_random();
			ulong bits = next_random();
			foreach (usz texel_index, &alpha : alphas) *alpha = (bits >> texel_index) & 1 != 0 ? first : second;
		case 3:
			char lowest = (char)next_random();
			ulong span = next_random() % 16;
			foreach (&alpha : alphas) *alpha = (char)min((ulong)lowest + next_random() % (span + 1), (ulong)255);
		case 4:
			char first = (char)next_random();
			char second = (char)next_random();
			foreach (usz texel_index, &alpha : alphas) *alpha = ramp_value(first, second, texel_index);
		default:
			foreach (&alpha : alphas)
			{
				switch (next_random() % 3)
				{
					case 0: *alpha = 0;
					case 1: *alpha = 255;
					default: *alpha = (char)next_random();
				}
			}
	}
	return alphas;
}

<* Texel `texel_index` of 16 going from `first` to `second` (Zig's @divTrunc). *>
fn char ramp_value(char first, char second, usz texel_index) @local
{
	return (char)((int)first + ((int)second - (int)first) * (int)texel_index / 15);
}

<* Encodes, decodes the encoding, and hashes both (the harness's output for one block). *>
fn char[bc3::BLOCK_SIZE] hash_block_outputs(Sha256* sha, Block* texels, Alphas* alphas) @local
{
	char[bc3::BLOCK_SIZE] encoded = bc3::encode_block(texels, alphas);
	DecodedBlock decoded = bc3::decode_block(&encoded);
	sha.update(&encoded);
	sha.update(((char*)&decoded.texels)[:48]);
	sha.update(&decoded.alphas);
	return encoded;
}

fn bool digest_is(Sha256* sha, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(sha.final());
	return (String)digest_hex[..] == expected_hex;
}

fn void edge_case_blocks_encode_and_decode_as_in_zig() @test
{
	char[10] levels = { 0, 1, 2, 7, 8, 127, 128, 200, 254, 255 };
	Block color;
	foreach (&texel : color) *texel = { 10, 20, 30 };
	Sha256 sha;
	sha.init();
	foreach (first : levels)
	{
		foreach (second : levels)
		{
			Alphas alphas;
			foreach (usz texel_index, &alpha : alphas) *alpha = texel_index % 3 == 0 ? first : second;
			char[bc3::BLOCK_SIZE] every_third = hash_block_outputs(&sha, &color, &alphas);
			foreach (usz texel_index, &alpha : alphas) *alpha = ramp_value(first, second, texel_index);
			char[bc3::BLOCK_SIZE] ramp = hash_block_outputs(&sha, &color, &alphas);
			// alphas 0 and 1 (written highest first: the eight-value mode): the index packing, byte for byte
			if (first == 0 && second == 1)
			{
				assert(every_third == x"0100010204081020a408a40800000000");
				assert(ramp == x"0100499224499204a408a40800000000");
			}
		}
	}
	Block texels;
	Alphas alphas;
	foreach (usz texel_index, &texel : texels)
	{
		*texel = texel_index % 2 == 0 ? (Rgb8){ 60, 90, 40 } : (Rgb8){ 80, 120, 50 };
		alphas[texel_index] = (char)(22 + texel_index * 15);
	}
	char[bc3::BLOCK_SIZE] zig_test_block = hash_block_outputs(&sha, &texels, &alphas);
	assert(zig_test_block == x"f716c96fb7e42601a653e53a11111111");
	assert(digest_is(&sha, "36e906c468a9050867c8dff4c5ea4842038cd2088e7c6d40611628d9f49c2cbd"));
}

fn void random_blocks_encode_and_decode_as_in_zig() @test
{
	split_state = 31337;
	Sha256 sha;
	sha.init();
	for (int block_index = 0; block_index < 200_000; block_index++)
	{
		Block texels = random_texels();
		Alphas alphas = random_alphas();
		hash_block_outputs(&sha, &texels, &alphas);
	}
	assert(digest_is(&sha, "cf1da67ee03d5db3a62c4753c1a6e8f0050eae8b1a5bc81ca689bab1669a2187"));

	// then arbitrary blocks decoded (the generator goes on from where the encoding left it)
	Sha256 decode_sha;
	decode_sha.init();
	for (int block_index = 0; block_index < 200_000; block_index++)
	{
		char[bc3::BLOCK_SIZE] block;
		foreach (&byte : block) *byte = (char)next_random();
		if (block_index % 4 == 0) block[1] = block[0];
		DecodedBlock decoded = bc3::decode_block(&block);
		decode_sha.update(((char*)&decoded.texels)[:48]);
		decode_sha.update(&decoded.alphas);
	}
	assert(digest_is(&decode_sha, "472ce5fcef5ba5cc08aa036020806bab5623b0e269d556d9dfb9a063cdeebbef"));
}

fn void six_value_mode_decodes_zero_and_full_alpha() @test
{
	// alpha 0 (10) <= alpha 1 (60): the ends, four steps between them, then 0 and 255; indices 0..7 then 7..0
	char[bc3::BLOCK_SIZE] block = x"0a3c88c6fa773905a408a40800000000";
	DecodedBlock decoded = bc3::decode_block(&block);
	char[16] expected = { 10, 60, 20, 30, 40, 50, 0, 255, 255, 0, 50, 40, 30, 20, 60, 10 };
	assert(decoded.alphas == expected);
}
