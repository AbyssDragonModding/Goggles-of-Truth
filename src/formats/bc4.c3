// goggles::formats::bc4: BC4 and BC5 texture blocks (one or two channels of 4x4 texels each), for the Archipelago
// item's grey maps (metalness, roughness, ambient occlusion: BC4, as the game's own) and its normal map (BC5: the
// normal's X and Y). Written in C3 for 0.9 (not in the Zig reference).
//
// A BC4 block is 8 bytes: two endpoint values, then sixteen 3-bit indices (texel 0 in the lowest bits, little-endian
// over the remaining 6 bytes). When the first endpoint is larger, the palette is the two endpoints and six values
// evenly between them: index 0 is the first endpoint, 1 the second, and index i (2..7) is
// ((8 - i) * first + (i - 1) * second) / 7. A BC5 block is two BC4 blocks: red, then green.
//
// The encoder takes the block's highest and lowest values as the endpoints, and each texel the nearest palette value:
// simple, and close to the best for the smooth maps it is used on (at most 1/14 of the range off).
module goggles::formats::bc4;

const usz BLOCK_SIZE = 8;
const usz BC5_BLOCK_SIZE = 2 * BLOCK_SIZE;
const usz TEXELS_PER_BLOCK = 16;

<* One channel of a 4x4 block (texels row by row) as a BC4 block. *>
fn char[BLOCK_SIZE] encode_block(char[TEXELS_PER_BLOCK]* texels)
{
	char highest = 0;
	char lowest = 255;
	foreach (value : *texels)
	{
		if (value > highest) highest = value;
		if (value < lowest) lowest = value;
	}
	char[BLOCK_SIZE] block;
	block[0] = highest;
	block[1] = lowest;
	ulong indices = 0;
	if (highest != lowest)
	{
		uint range = (uint)highest - lowest;
		foreach (usz texel, value : *texels)
		{
			// how many sevenths of the range above the lowest value, rounded: 7 is the highest (index 0), 0 the lowest
			// (index 1), and step s between them is index 8 - s
			uint steps_above_lowest = (((uint)value - lowest) * 7 + range / 2) / range;
			ulong index = steps_above_lowest == 7 ? 0 : steps_above_lowest == 0 ? 1 : 8 - (ulong)steps_above_lowest;
			indices |= index << (3 * texel);
		}
	}
	// all alike: every index 0 (the first endpoint)
	for (usz byte_index = 0; byte_index < 6; byte_index++) block[2 + byte_index] = (char)(indices >> (8 * byte_index));
	return block;
}

<* Two channels of a 4x4 block (texels row by row) as a BC5 block: `red`'s BC4 block, then `green`'s. *>
fn char[BC5_BLOCK_SIZE] encode_bc5_block(char[TEXELS_PER_BLOCK]* red, char[TEXELS_PER_BLOCK]* green)
{
	char[BC5_BLOCK_SIZE] block;
	block[:BLOCK_SIZE] = encode_block(red)[..];
	block[BLOCK_SIZE:BLOCK_SIZE] = encode_block(green)[..];
	return block;
}

<* The sixteen texel values of BC4 block `block` (both palette modes), row by row. *>
fn char[TEXELS_PER_BLOCK] decode_block(char[BLOCK_SIZE]* block)
{
	uint first = (*block)[0];
	uint second = (*block)[1];
	char[8] palette;
	palette[0] = (char)first;
	palette[1] = (char)second;
	if (first > second)
	{
		for (uint index = 2; index < 8; index++) palette[index] = (char)(((8 - index) * first + (index - 1) * second + 3) / 7);
	}
	else
	{
		// the other mode: four values between, then 0 and 255
		for (uint index = 2; index < 6; index++) palette[index] = (char)(((6 - index) * first + (index - 1) * second + 2) / 5);
		palette[6] = 0;
		palette[7] = 255;
	}
	ulong indices = 0;
	for (usz byte_index = 0; byte_index < 6; byte_index++) indices |= (ulong)(*block)[2 + byte_index] << (8 * byte_index);
	char[TEXELS_PER_BLOCK] texels;
	foreach (usz texel, &value : texels) *value = palette[(indices >> (3 * texel)) & 7];
	return texels;
}
