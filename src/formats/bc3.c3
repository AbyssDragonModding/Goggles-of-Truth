// BC3 (DXT5) texture blocks: 4x4 texels in 16 bytes, an alpha block then a BC1 color block. Read and written for
// recolored textures that keep an alpha channel (the Kokiri Tunic's cloth tiles, generator/tunic_colors). Translated
// from the Zig src/formats/bc3.zig (release 0.8.9).
//
// The alpha block: two 8-bit end values, then 16 three-bit indices (48 bits, texel 0 in the lowest bits). With
// alpha 0 > alpha 1 the eight values are the two ends and six steps between them; otherwise the two ends, four steps
// between them, 0 and 255. The color block is a BC1 block always read in its four-color mode, whatever the order of
// its two colors.
//
// The alpha encoder writes the eight-value mode between the block's lowest and highest alpha, each texel taking the
// nearest of the eight (at most 1/14 of the block's alpha range off). The alpha math is all integer; the color block's
// float math lives in bc1 (see its notes on parity).
module goggles::formats::bc3;
import goggles::formats::bc1;

const usz BLOCK_SIZE = 16;
const usz TEXELS_PER_BLOCK = bc1::TEXELS_PER_BLOCK;
const usz ALPHA_BLOCK_SIZE @local = 8;

<* One block's texels: red, green and blue, and alpha. *>
struct DecodedBlock
{
	Rgb8[TEXELS_PER_BLOCK] texels;
	char[TEXELS_PER_BLOCK] alphas;
}

<* Encodes 16 texels and their alpha values (row by row) into one BC3 block. *>
fn char[BLOCK_SIZE] encode_block(Rgb8[TEXELS_PER_BLOCK]* texels, char[TEXELS_PER_BLOCK]* alphas)
{
	char[BLOCK_SIZE] block;
	block[:ALPHA_BLOCK_SIZE] = encode_alpha_block(alphas)[..];
	block[ALPHA_BLOCK_SIZE..] = bc1::encode_block(texels)[..];
	return block;
}

<* Decodes one BC3 block into its 16 texels and alpha values (row by row). *>
fn DecodedBlock decode_block(char[BLOCK_SIZE]* block)
{
	return {
		.texels = bc1::decode_block_four_color((char[bc1::BLOCK_SIZE]*)&(*block)[ALPHA_BLOCK_SIZE]),
		.alphas = decode_alpha_block((char[ALPHA_BLOCK_SIZE]*)&(*block)[0]),
	};
}

fn char[ALPHA_BLOCK_SIZE] encode_alpha_block(char[TEXELS_PER_BLOCK]* alphas) @local
{
	char highest = 0;
	char lowest = 255;
	foreach (alpha : *alphas)
	{
		if (alpha > highest) highest = alpha;
		if (alpha < lowest) lowest = alpha;
	}
	char[ALPHA_BLOCK_SIZE] block;
	block[0] = highest;
	block[1] = lowest;
	// why equal ends are special: with alpha 0 == alpha 1 the block is in its six-value mode; every texel then takes
	// index 0, which is that one value in both modes
	if (highest != lowest)
	{
		char[8] palette = alpha_palette(highest, lowest);
		ulong indices = 0;
		foreach (usz texel_index, alpha : *alphas)
		{
			ulong best_index = 0;
			uint best_distance = uint::max;
			foreach (usz palette_index, palette_alpha : palette)
			{
				int difference = (int)alpha - (int)palette_alpha;
				uint distance = (uint)(difference < 0 ? -difference : difference);
				// strictly nearer: on a tie the lower index wins, as in Zig
				if (distance < best_distance)
				{
					best_distance = distance;
					best_index = palette_index;
				}
			}
			indices |= best_index << (3 * texel_index);
		}
		// the 48 index bits, little-endian
		for (usz byte_index = 0; byte_index < 6; byte_index++) block[2 + byte_index] = (char)(indices >> (8 * byte_index));
	}
	return block;
}

fn char[TEXELS_PER_BLOCK] decode_alpha_block(char[ALPHA_BLOCK_SIZE]* block) @local
{
	char[8] palette = alpha_palette((*block)[0], (*block)[1]);
	ulong indices = 0;
	for (usz byte_index = 0; byte_index < 6; byte_index++) indices |= (ulong)(*block)[2 + byte_index] << (8 * byte_index);
	char[TEXELS_PER_BLOCK] alphas;
	foreach (usz texel_index, &alpha : alphas) *alpha = palette[(indices >> (3 * texel_index)) & 7];
	return alphas;
}

<* The eight alpha values of a block whose ends are `first` and `second` (see the mode rules above). *>
fn char[8] alpha_palette(char first, char second) @local
{
	char[8] palette = { first, second, 0, 0, 0, 0, 0, 255 };
	uint first_wide = first;
	uint second_wide = second;
	if (first > second)
	{
		for (uint step = 1; step < 7; step++)
		{
			palette[step + 1] = (char)(((7 - step) * first_wide + step * second_wide + 3) / 7);
		}
	}
	else
	{
		for (uint step = 1; step < 5; step++)
		{
			palette[step + 1] = (char)(((5 - step) * first_wide + step * second_wide + 2) / 5);
		}
		palette[6] = 0;
	}
	return palette;
}
