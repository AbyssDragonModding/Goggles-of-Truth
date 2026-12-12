// ASTC blocks (128 bits each) (Zig src/formats/astc.zig): telling a fully transparent block apart, writing a block of
// one colour (text drawn into a texture: the title screen's subtitle), and decoding any LDR block of a 2D footprint.
//
// From the ASTC specification (Khronos Data Format Specification, ASTC chapter), bits counted from the least
// significant bit of byte 0:
// - a void-extent block (one colour for the whole block) has bits 0..8 = 0x1FC; bit 9 clear means LDR, and its colour
//   is four 16-bit UNORM values R, G, B, A at bits 64..127;
// - extent coordinates all ones mean the colour has no extent (bits 12..63), and bits 10..11 are reserved and set.
// Only these one-colour blocks are written: a 2-colour block with per-texel weights (mode 0x042, endpoint mode 12)
// drawn as the subtitle didn't show in Longshot (test report, 0.8.4), and the game's own empty areas use void-extent
// blocks, which every decoder reads.
//
// `decode_block` reads any LDR 4x4 block into its 16 texels (the Checklist tab's item icons, UI/Tex/Icon), and
// `decode_block_of_footprint` any footprint from 4x4 to 12x12 (the game's textures use 8x6, 8x8, 10x8 and others): the
// block mode (weight grid, weight range, dual plane), the partitions and their colour endpoint modes, the integer
// sequence encoding (bits, trits, quints) of the endpoint values and of the weights (stored from the top of the block,
// bit reversed), their unquantization, the LDR endpoint modes (0, 1, 4, 5, 6, 8, 9, 10, 12, 13), the partition hash,
// the weight grid's bilinear infill and the 64-step interpolation. HDR endpoint modes and reserved or malformed blocks
// give the error colour (magenta), as the specification says.
//
// All of it is integer math (no floats). Unsigned arithmetic wraps in C3; every line where Zig's would trap (Debug)
// is unreachable for any block (the values are bounded as noted), and the partition hash wraps on purpose, as Zig's
// +% / -% / *%. The helpers are @private; test/formats/astc_internals_test.c3 is in this module to test them, as the
// Zig tests did.
module goggles::formats::astc;
import std::bits;

<* `solid_color`: the block isn't an LDR void-extent block (Zig returns null). *>
excuse NOT_SOLID_BLOCK;

<* Bytes of one block, whatever its footprint. *>
const usz BLOCK_SIZE = 16;
<* Texels along each side of a 4x4 block. *>
const uint BLOCK_TEXELS = 4;
const uint TEXELS_PER_BLOCK = BLOCK_TEXELS * BLOCK_TEXELS;
<* The largest block footprint ASTC has (12x12). *>
const uint MAX_FOOTPRINT_TEXELS = 12 * 12;

const uint128 VOID_EXTENT_MARKER @private = 0x1FC;
const uint128 VOID_EXTENT_MARKER_MASK @private = 0x1FF;
const uint128 VOID_EXTENT_HDR_BIT @private = (uint128)1 << 9;
<* Bits 10..11 of a void-extent block are reserved and set. *>
const uint128 VOID_EXTENT_RESERVED_BITS @private = (uint128)0b11 << 10;
<* The four 13-bit extent coordinates all ones: no extent. *>
const uint128 VOID_EXTENT_NO_EXTENT @private = (((uint128)1 << 52) - 1) << 12;

struct Rgba
{
	char r;
	char g;
	char b;
	char a;
}

fn bool Rgba.equals(self, Rgba other) => self.r == other.r && self.g == other.g && self.b == other.b && self.a == other.a;

<* What a malformed, reserved or HDR block decodes to (the specification's error colour). *>
const Rgba ERROR_COLOR = { .r = 255, .g = 0, .b = 255, .a = 255 };

<* The block's 128 bits, little endian (byte 0 is the lowest). *>
fn uint128 block_bits(char[BLOCK_SIZE]* block) @private
{
	uint128 bits_of_block = 0;
	for (usz i = BLOCK_SIZE; i > 0; i--) bits_of_block = (bits_of_block << 8) | (*block)[i - 1];
	return bits_of_block;
}

fn bool is_ldr_void_extent(uint128 bits_of_block) @private
{
	return bits_of_block & VOID_EXTENT_MARKER_MASK == VOID_EXTENT_MARKER && bits_of_block & VOID_EXTENT_HDR_BIT == 0;
}

<* True for an LDR void-extent block whose alpha is zero: the whole block's area is fully transparent. *>
fn bool is_fully_transparent(char[BLOCK_SIZE]* block)
{
	uint128 bits_of_block = block_bits(block);
	if (!is_ldr_void_extent(bits_of_block)) return false;
	ushort alpha = (ushort)(bits_of_block >> 112);
	return alpha == 0;
}

<*
 A void-extent block: the whole block's area one colour (each channel 0..255, stored as 16-bit UNORM, value * 257).
 No extent coordinates (all ones), as the game's own empty blocks.
*>
fn char[BLOCK_SIZE] solid_block(Rgba color)
{
	uint128 bits_of_block = VOID_EXTENT_MARKER | VOID_EXTENT_RESERVED_BITS | VOID_EXTENT_NO_EXTENT;
	char[4] channels = { color.r, color.g, color.b, color.a };
	foreach (i, value : channels) bits_of_block |= (uint128)((uint)value * 257) << (64 + 16 * i);
	char[BLOCK_SIZE] out;
	for (usz i = 0; i < BLOCK_SIZE; i++) out[i] = (char)(bits_of_block >> (8 * i));
	return out;
}

<* The colour of an LDR void-extent block (the high byte of each 16-bit channel); NOT_SOLID_BLOCK for any other. *>
fn Rgba? solid_color(char[BLOCK_SIZE]* block)
{
	uint128 bits_of_block = block_bits(block);
	if (!is_ldr_void_extent(bits_of_block)) return NOT_SOLID_BLOCK~;
	return {
		.r = (char)(bits_of_block >> (64 + 8)),
		.g = (char)(bits_of_block >> (80 + 8)),
		.b = (char)(bits_of_block >> (96 + 8)),
		.a = (char)(bits_of_block >> (112 + 8)),
	};
}

// ------------------------------------------------------------------------------------------- decoding any block

<* Decodes one ASTC 4x4 block into its 16 texels, row by row. Reserved, malformed and HDR blocks give ERROR_COLOR. *>
fn void decode_block(char[BLOCK_SIZE]* block, Rgba[TEXELS_PER_BLOCK]* texels)
{
	decode_block_of_footprint(block, BLOCK_TEXELS, BLOCK_TEXELS, (*texels)[..]);
}

<*
 Decodes one ASTC block of any 2D footprint (4x4 up to 12x12) into its `footprint_width` x `footprint_height` texels,
 row by row, at the start of `texels` (which must hold them: MAX_FOOTPRINT_TEXELS always does). Reserved, malformed
 and HDR blocks, and footprints outside 4..12, give ERROR_COLOR.
*>
fn void decode_block_of_footprint(char[BLOCK_SIZE]* block, uint footprint_width, uint footprint_height, Rgba[] texels)
{
	uint texel_count = footprint_width * footprint_height;
	Rgba[] footprint_texels = texels[:texel_count];
	if (decode_block_or_fail(block, footprint_width, footprint_height, footprint_texels)) return;
	footprint_texels[..] = ERROR_COLOR;
}

<* Reads `bit_count` bits of `bits_of_block` from bit `first` (lowest first); 0 from bit 128 on. *>
fn uint bits_at(uint128 bits_of_block, uint first, uint bit_count) @private
{
	if (bit_count == 0 || first >= 128) return 0;
	uint128 shifted = bits_of_block >> first;
	return (uint)(shifted & (((uint128)1 << bit_count) - 1));
}

<* How values of one range are encoded: `bit_count` plain bits each, plus a trit or a quint when the range has one. *>
struct IseEncoding @private
{
	bool trits;
	bool quints;
	uint bit_count;
}

<* The ranges in the specification's order; a range of `levels` holds 0 .. levels - 1. *>
const ushort[21] ISE_LEVELS @private = { 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32, 40, 48, 64, 80, 96, 128, 160, 192, 256 };

fn IseEncoding ise_encoding_of(ushort levels) @private
{
	uint bit_count = 0;
	ushort remaining = levels;
	while (remaining % 2 == 0 && remaining > 1)
	{
		bit_count++;
		remaining /= 2;
	}
	return { .trits = remaining == 3, .quints = remaining == 5, .bit_count = bit_count };
}

<* The number of bits `value_count` values of range `levels` take in the integer sequence encoding. *>
fn uint ise_bit_count(uint value_count, ushort levels) @private
{
	IseEncoding encoding = ise_encoding_of(levels);
	uint total = value_count * encoding.bit_count;
	if (encoding.trits) total += (8 * value_count + 4) / 5;
	if (encoding.quints) total += (7 * value_count + 2) / 3;
	return total;
}

<* The five trits packed in 8 bits (the specification's decoding steps). *>
fn char[5] trits_of(uint packed_bits) @private
{
	uint t = packed_bits;
	char[5] out;
	uint c;
	if ((t >> 2) & 7 == 7)
	{
		c = ((t >> 5) & 7) << 2 | (t & 3);
		out[4] = 2;
		out[3] = 2;
	}
	else
	{
		c = t & 0x1F;
		if ((t >> 5) & 3 == 3)
		{
			out[4] = 2;
			out[3] = (char)((t >> 7) & 1);
		}
		else
		{
			out[4] = (char)((t >> 7) & 1);
			out[3] = (char)((t >> 5) & 3);
		}
	}
	uint c4 = (c >> 4) & 1;
	uint c3 = (c >> 3) & 1;
	uint c2 = (c >> 2) & 1;
	uint c1 = (c >> 1) & 1;
	uint c0 = c & 1;
	if (c & 3 == 3)
	{
		out[2] = 2;
		out[1] = (char)c4;
		out[0] = (char)(c3 << 1 | (c2 & (c3 ^ 1)));
	}
	else if ((c >> 2) & 3 == 3)
	{
		out[2] = 2;
		out[1] = 2;
		out[0] = (char)(c & 3);
	}
	else
	{
		out[2] = (char)c4;
		out[1] = (char)((c >> 2) & 3);
		out[0] = (char)(c1 << 1 | (c0 & (c1 ^ 1)));
	}
	return out;
}

<* The three quints packed in 7 bits (the specification's decoding steps). *>
fn char[3] quints_of(uint packed_bits) @private
{
	uint q = packed_bits;
	char[3] out;
	uint q0 = q & 1;
	uint q3 = (q >> 3) & 1;
	uint q4 = (q >> 4) & 1;
	if ((q >> 1) & 3 == 3 && (q >> 5) & 3 == 0)
	{
		out[2] = (char)(q0 << 2 | (q4 & (q0 ^ 1)) << 1 | (q3 & (q0 ^ 1)));
		out[1] = 4;
		out[0] = 4;
		return out;
	}
	uint c;
	if ((q >> 1) & 3 == 3)
	{
		out[2] = 4;
		c = ((q >> 3) & 3) << 3 | ((~(q >> 5)) & 3) << 1 | q0;
	}
	else
	{
		out[2] = (char)((q >> 5) & 3);
		c = q & 0x1F;
	}
	if (c & 7 == 5)
	{
		out[1] = 4;
		out[0] = (char)((c >> 3) & 3);
	}
	else
	{
		out[1] = (char)((c >> 3) & 3);
		out[0] = (char)(c & 7);
	}
	return out;
}

<* One decoded value of the integer sequence: its plain bits and its trit or quint (0 when the range has none). *>
struct IseValue @private
{
	uint bits;
	char extra;
}

<*
 Decodes `out.len` values of range `levels` from `all_bits`, starting at bit `first`. The sequence's bits end where
 its bit count says: a last group of trits or quints that isn't full reads its missing bits as zero (the
 specification), not from whatever follows in the block.
*>
fn void decode_ise(uint128 all_bits, uint first, ushort levels, IseValue[] out) @private
{
	uint end = first + ise_bit_count((uint)out.len, levels);
	uint128 sequence_bits = end >= 128 ? all_bits : all_bits & (((uint128)1 << end) - 1);
	IseEncoding encoding = ise_encoding_of(levels);
	uint plain_bit_count = encoding.bit_count;
	uint at = first;
	usz index = 0;
	if (encoding.trits)
	{
		// blocks of five: m0 T0T1 m1 T2T3 m2 T4 m3 T5T6 m4 T7
		uint[5] packed_widths = { 2, 2, 1, 2, 1 };
		while (index < out.len)
		{
			uint packed_bits = 0;
			uint packed_at = 0;
			uint[5] plain;
			for (usz k = 0; k < 5; k++)
			{
				plain[k] = bits_at(sequence_bits, at, plain_bit_count);
				at += plain_bit_count;
				packed_bits |= bits_at(sequence_bits, at, packed_widths[k]) << packed_at;
				at += packed_widths[k];
				packed_at += packed_widths[k];
			}
			char[5] trits = trits_of(packed_bits);
			for (usz k = 0; k < 5; k++)
			{
				if (index >= out.len) break;
				out[index] = { .bits = plain[k], .extra = trits[k] };
				index++;
			}
		}
	}
	else if (encoding.quints)
	{
		// blocks of three: m0 Q0Q1Q2 m1 Q3Q4 m2 Q5Q6
		uint[3] packed_widths = { 3, 2, 2 };
		while (index < out.len)
		{
			uint packed_bits = 0;
			uint packed_at = 0;
			uint[3] plain;
			for (usz k = 0; k < 3; k++)
			{
				plain[k] = bits_at(sequence_bits, at, plain_bit_count);
				at += plain_bit_count;
				packed_bits |= bits_at(sequence_bits, at, packed_widths[k]) << packed_at;
				at += packed_widths[k];
				packed_at += packed_widths[k];
			}
			char[3] quints = quints_of(packed_bits);
			for (usz k = 0; k < 3; k++)
			{
				if (index >= out.len) break;
				out[index] = { .bits = plain[k], .extra = quints[k] };
				index++;
			}
		}
	}
	else
	{
		foreach (&value : out)
		{
			*value = { .bits = bits_at(sequence_bits, at, plain_bit_count), .extra = 0 };
			at += plain_bit_count;
		}
	}
}

<* `value` of `bit_count` bits repeated to fill `target_bits` (its top bits first). *>
fn uint replicate_bits(uint value, uint bit_count, uint target_bits) @private
{
	if (bit_count == 0) return 0;
	uint out = 0;
	uint filled = 0;
	for (; filled < target_bits; filled += bit_count) out = (out << bit_count) | value;
	return out >> (filled - target_bits);
}

<*
 A colour endpoint value of range `levels`, unquantized to 0..255 (the specification's table: C and the bit pattern B
 per range, then T = D * C + B, T ^= A, (A & 0x80) | (T >> 2)).
*>
fn char unquantize_color(IseValue value, ushort levels) @private
{
	IseEncoding encoding = ise_encoding_of(levels);
	uint b = encoding.bit_count;
	if (!encoding.trits && !encoding.quints) return (char)replicate_bits(value.bits, b, 8);
	uint a = value.bits & 1 != 0 ? 0x1FF : 0;
	uint high = value.bits >> 1; // the bits above bit "a": b, cb, dcb...
	uint c = 0;
	uint pattern = 0;
	if (encoding.trits)
	{
		switch (b)
		{
			case 1:
				c = 204;
			case 2:
				c = 93; // b000b0bb0
				pattern = high << 8 | high << 4 | high << 2 | high << 1;
			case 3:
				c = 44; // cb000cbcb
				pattern = high << 7 | high << 2 | high;
			case 4:
				c = 22; // dcb000dcb
				pattern = high << 6 | high;
			case 5:
				c = 11; // edcb000ed
				pattern = high << 5 | (high >> 2);
			case 6:
				c = 5; // fedcb000f
				pattern = high << 4 | (high >> 4);
			default:
				return 0;
		}
	}
	else
	{
		switch (b)
		{
			case 1:
				c = 113;
			case 2:
				c = 54; // b0000bb00
				pattern = high << 8 | high << 3 | high << 2;
			case 3:
				c = 26; // cb0000cbc
				pattern = high << 7 | high << 1 | (high >> 1);
			case 4:
				c = 13; // dcb0000dc
				pattern = high << 6 | (high >> 1);
			case 5:
				c = 6; // edcb0000e
				pattern = high << 5 | (high >> 3);
			default:
				return 0;
		}
	}
	uint t = value.extra * c + pattern;
	t ^= a;
	return (char)(((a & 0x80) | (t >> 2)) & 0xFF);
}

<* A weight of range `levels`, unquantized to 0..64 (the same steps as the colours, 7-bit, then +1 above 32). *>
fn char unquantize_weight(IseValue value, ushort levels) @private
{
	IseEncoding encoding = ise_encoding_of(levels);
	uint b = encoding.bit_count;
	uint result;
	if (!encoding.trits && !encoding.quints)
	{
		result = replicate_bits(value.bits, b, 6);
	}
	else if (b == 0)
	{
		uint[3] trit_weights = { 0, 32, 63 };
		uint[5] quint_weights = { 0, 16, 32, 47, 63 };
		result = encoding.trits ? trit_weights[value.extra] : quint_weights[value.extra];
	}
	else
	{
		uint a = value.bits & 1 != 0 ? 0x7F : 0;
		uint high = value.bits >> 1;
		uint c = 0;
		uint pattern = 0;
		if (encoding.trits)
		{
			switch (b)
			{
				case 1:
					c = 50;
				case 2:
					c = 23; // b000b0b
					pattern = high << 6 | high << 2 | high;
				case 3:
					c = 11; // cb000cb
					pattern = high << 5 | high;
				default:
					return 0;
			}
		}
		else
		{
			switch (b)
			{
				case 1:
					c = 28;
				case 2:
					c = 13; // b0000b0
					pattern = high << 6 | high << 1;
				default:
					return 0;
			}
		}
		uint t = value.extra * c + pattern;
		t ^= a;
		result = ((a & 0x20) | (t >> 2)) & 0x3F;
	}
	if (result > 32) result += 1;
	return (char)result;
}

<* A block mode's weight grid, weight range and plane count. *>
struct BlockMode @private
{
	uint grid_width;
	uint grid_height;
	ushort weight_levels;
	bool dual_plane;
}

<* The block mode of the low 11 bits of a block, or false for a reserved mode (the specification's 2D layouts). *>
fn bool block_mode_of(uint mode, BlockMode* block_mode) @private
{
	uint range_bits = (mode >> 4) & 1;
	uint high_precision = (mode >> 9) & 1;
	uint dual = (mode >> 10) & 1;
	uint a = (mode >> 5) & 3;
	uint width = 0;
	uint height = 0;
	if (mode & 3 != 0)
	{
		range_bits |= (mode & 3) << 1;
		uint b = (mode >> 7) & 3;
		switch ((mode >> 2) & 3)
		{
			case 0:
				width = b + 4;
				height = a + 2;
			case 1:
				width = b + 8;
				height = a + 2;
			case 2:
				width = a + 2;
				height = b + 8;
			default:
				b &= 1;
				if (mode & 0x100 != 0)
				{
					width = b + 2;
					height = a + 2;
				}
				else
				{
					width = a + 2;
					height = b + 6;
				}
		}
	}
	else
	{
		range_bits |= ((mode >> 2) & 3) << 1;
		if ((mode >> 2) & 3 == 0) return false;
		uint b = (mode >> 9) & 3;
		switch ((mode >> 7) & 3)
		{
			case 0:
				width = 12;
				height = a + 2;
			case 1:
				width = a + 2;
				height = 12;
			case 2:
				width = a + 6;
				height = b + 6;
				dual = 0;
				high_precision = 0;
			default:
				switch ((mode >> 5) & 3)
				{
					case 0:
						width = 6;
						height = 10;
					case 1:
						width = 10;
						height = 6;
					default:
						return false;
				}
		}
	}
	if (range_bits < 2) return false;
	// range bits 2..7 are the six weight ranges of each precision
	ushort[12] weight_levels_by_index = { 2, 3, 4, 5, 6, 8, 10, 12, 16, 20, 24, 32 };
	*block_mode = {
		.grid_width = width,
		.grid_height = height,
		.weight_levels = weight_levels_by_index[(range_bits - 2) + 6 * high_precision],
		.dual_plane = dual != 0,
	};
	return true;
}

<*
 The specification's partition hash: which of `partition_count` partitions texel (`x_in`, `y_in`) of a block is in.
 `small_block`: the block has fewer than 31 texels (4x4, 5x4, 5x5, 6x5), which doubles its coordinates. The hash
 wraps on purpose (Zig's +%, -%, *%); C3's unsigned math wraps the same way.
*>
fn uint select_partition(uint seed_in, uint x_in, uint y_in, uint partition_count, bool small_block) @private
{
	uint x = small_block ? x_in << 1 : x_in;
	uint y = small_block ? y_in << 1 : y_in;
	uint seed = seed_in + (partition_count - 1) * 1024;
	uint rnum = seed;
	rnum ^= rnum >> 15;
	rnum -= rnum << 17;
	rnum += rnum << 7;
	rnum += rnum << 4;
	rnum ^= rnum >> 5;
	rnum += rnum << 16;
	rnum ^= rnum >> 7;
	rnum ^= rnum >> 3;
	rnum ^= rnum << 6;
	rnum ^= rnum >> 17;
	uint[12] seeds = {
		rnum & 0xF,         (rnum >> 4) & 0xF,  (rnum >> 8) & 0xF,  (rnum >> 12) & 0xF,
		(rnum >> 16) & 0xF, (rnum >> 20) & 0xF, (rnum >> 24) & 0xF, (rnum >> 28) & 0xF,
		(rnum >> 18) & 0xF, (rnum >> 22) & 0xF, (rnum >> 26) & 0xF, ((rnum >> 30) | (rnum << 2)) & 0xF,
	};
	foreach (&s : seeds) *s *= *s;
	uint shift1;
	uint shift2;
	if (seed & 1 != 0)
	{
		shift1 = seed & 2 != 0 ? 4 : 5;
		shift2 = partition_count == 3 ? 6 : 5;
	}
	else
	{
		shift1 = partition_count == 3 ? 6 : 5;
		shift2 = seed & 2 != 0 ? 4 : 5;
	}
	uint shift3 = seed & 0x10 != 0 ? shift1 : shift2;
	uint[12] shifts = { shift1, shift2, shift1, shift2, shift1, shift2, shift1, shift2, shift3, shift3, shift3, shift3 };
	foreach (i, &s : seeds) *s >>= shifts[i];
	// z is 0 in a 2D block, so seeds 9..12 add nothing
	uint a = (seeds[0] * x + seeds[1] * y + (rnum >> 14)) & 0x3F;
	uint b = (seeds[2] * x + seeds[3] * y + (rnum >> 10)) & 0x3F;
	uint c = (seeds[4] * x + seeds[5] * y + (rnum >> 6)) & 0x3F;
	uint d = (seeds[6] * x + seeds[7] * y + (rnum >> 2)) & 0x3F;
	if (partition_count < 4) d = 0;
	if (partition_count < 3) c = 0;
	if (a >= b && a >= c && a >= d) return 0;
	if (b >= c && b >= d) return 1;
	if (c >= d) return 2;
	return 3;
}

fn int clamp_to_byte(int value) @private => value < 0 ? 0 : value > 255 ? 255 : value;

<* Each endpoint pair channel's average with blue (the specification's blue_contract), alpha kept. *>
fn int[4] blue_contract(int r, int g, int b, int alpha) @private
{
	return { (r + b) >> 1, (g + b) >> 1, b, alpha };
}

<* Moves the top bit of `a` into `b` and makes `a` a signed 6-bit offset (the specification's bit_transfer_signed). *>
fn void bit_transfer_signed(int* a, int* b) @private
{
	*b >>= 1;
	*b |= *a & 0x80;
	*a >>= 1;
	*a &= 0x3F;
	if (*a & 0x20 != 0) *a -= 0x40;
}

<*
 The two endpoint colours of LDR endpoint mode `mode` from its values (0..255) into `ends`, or false for an HDR mode.
 Every endpoint channel comes out 0..255.
*>
fn bool endpoints_of(uint mode, int[] values, int[4][2]* ends) @private
{
	int[8] v;
	foreach (i, value : values) v[i] = value;
	switch (mode)
	{
		case 0:
			*ends = { { v[0], v[0], v[0], 255 }, { v[1], v[1], v[1], 255 } };
		case 1:
			int l0 = (v[0] >> 2) | (v[1] & 0xC0);
			int l1 = l0 + (v[1] & 0x3F);
			if (l1 > 255) l1 = 255;
			*ends = { { l0, l0, l0, 255 }, { l1, l1, l1, 255 } };
		case 4:
			*ends = { { v[0], v[0], v[0], v[2] }, { v[1], v[1], v[1], v[3] } };
		case 5:
			bit_transfer_signed(&v[1], &v[0]);
			bit_transfer_signed(&v[3], &v[2]);
			int l1 = clamp_to_byte(v[0] + v[1]);
			*ends = { { v[0], v[0], v[0], v[2] }, { l1, l1, l1, clamp_to_byte(v[2] + v[3]) } };
		case 6:
			*ends = { { (v[0] * v[3]) >> 8, (v[1] * v[3]) >> 8, (v[2] * v[3]) >> 8, 255 }, { v[0], v[1], v[2], 255 } };
		case 8:
			if (v[1] + v[3] + v[5] >= v[0] + v[2] + v[4])
			{
				*ends = { { v[0], v[2], v[4], 255 }, { v[1], v[3], v[5], 255 } };
			}
			else
			{
				*ends = { blue_contract(v[1], v[3], v[5], 255), blue_contract(v[0], v[2], v[4], 255) };
			}
		case 9:
			bit_transfer_signed(&v[1], &v[0]);
			bit_transfer_signed(&v[3], &v[2]);
			bit_transfer_signed(&v[5], &v[4]);
			if (v[1] + v[3] + v[5] >= 0)
			{
				*ends = {
					{ v[0], v[2], v[4], 255 },
					{ clamp_to_byte(v[0] + v[1]), clamp_to_byte(v[2] + v[3]), clamp_to_byte(v[4] + v[5]), 255 },
				};
			}
			else
			{
				*ends = {
					blue_contract(clamp_to_byte(v[0] + v[1]), clamp_to_byte(v[2] + v[3]), clamp_to_byte(v[4] + v[5]), 255),
					blue_contract(v[0], v[2], v[4], 255),
				};
			}
		case 10:
			*ends = { { (v[0] * v[3]) >> 8, (v[1] * v[3]) >> 8, (v[2] * v[3]) >> 8, v[4] }, { v[0], v[1], v[2], v[5] } };
		case 12:
			if (v[1] + v[3] + v[5] >= v[0] + v[2] + v[4])
			{
				*ends = { { v[0], v[2], v[4], v[6] }, { v[1], v[3], v[5], v[7] } };
			}
			else
			{
				*ends = { blue_contract(v[1], v[3], v[5], v[7]), blue_contract(v[0], v[2], v[4], v[6]) };
			}
		case 13:
			bit_transfer_signed(&v[1], &v[0]);
			bit_transfer_signed(&v[3], &v[2]);
			bit_transfer_signed(&v[5], &v[4]);
			bit_transfer_signed(&v[7], &v[6]);
			if (v[1] + v[3] + v[5] >= 0)
			{
				*ends = {
					{ v[0], v[2], v[4], v[6] },
					{ clamp_to_byte(v[0] + v[1]), clamp_to_byte(v[2] + v[3]), clamp_to_byte(v[4] + v[5]), clamp_to_byte(v[6] + v[7]) },
				};
			}
			else
			{
				*ends = {
					blue_contract(clamp_to_byte(v[0] + v[1]), clamp_to_byte(v[2] + v[3]), clamp_to_byte(v[4] + v[5]), clamp_to_byte(v[6] + v[7])),
					blue_contract(v[0], v[2], v[4], v[6]),
				};
			}
		default:
			return false;
	}
	return true;
}

<* `decode_block_of_footprint`'s work; false when the block can't be decoded. *>
fn bool decode_block_or_fail(char[BLOCK_SIZE]* block, uint footprint_width, uint footprint_height, Rgba[] texels) @private
{
	if (footprint_width < 4 || footprint_height < 4 || footprint_width > 12 || footprint_height > 12) return false;
	uint128 bits_of_block = block_bits(block);
	if (bits_of_block & VOID_EXTENT_MARKER_MASK == VOID_EXTENT_MARKER)
	{
		Rgba? color = solid_color(block);
		if (catch color) return false;
		texels[..] = color;
		return true;
	}
	BlockMode mode;
	if (!block_mode_of(bits_at(bits_of_block, 0, 11), &mode)) return false;
	if (mode.grid_width > footprint_width || mode.grid_height > footprint_height) return false;
	uint plane_count = mode.dual_plane ? 2 : 1;
	uint weight_count = mode.grid_width * mode.grid_height * plane_count;
	if (weight_count > 64) return false;
	uint weight_bits = ise_bit_count(weight_count, mode.weight_levels);
	if (weight_bits < 24 || weight_bits > 96) return false;

	uint partition_count = bits_at(bits_of_block, 11, 2) + 1;
	if (mode.dual_plane && partition_count == 4) return false;

	// each partition's endpoint mode, and where the endpoint values start
	uint[4] endpoint_modes;
	uint color_start;
	uint extra_mode_bits = 0;
	uint partition_seed = 0;
	if (partition_count == 1)
	{
		endpoint_modes[0] = bits_at(bits_of_block, 13, 4);
		color_start = 17;
	}
	else
	{
		partition_seed = bits_at(bits_of_block, 13, 10);
		color_start = 29;
		uint encoded = bits_at(bits_of_block, 23, 6);
		if (encoded & 3 == 0)
		{
			for (uint p = 0; p < partition_count; p++) endpoint_modes[p] = (encoded >> 2) & 0xF;
		}
		else
		{
			// the rest of the modes sits just below the weights
			extra_mode_bits = 3 * partition_count - 4;
			encoded |= bits_at(bits_of_block, 128 - weight_bits - extra_mode_bits, extra_mode_bits) << 6;
			uint base_class = (encoded & 3) - 1;
			uint at = 2;
			uint[4] class_offsets;
			for (uint p = 0; p < partition_count; p++)
			{
				class_offsets[p] = (encoded >> at) & 1;
				at++;
			}
			for (uint p = 0; p < partition_count; p++)
			{
				endpoint_modes[p] = ((base_class + class_offsets[p]) << 2) | ((encoded >> at) & 3);
				at += 2;
			}
		}
	}
	uint selector_bits = mode.dual_plane ? 2 : 0;
	uint color_end = 128 - weight_bits - extra_mode_bits - selector_bits;
	if (color_end <= color_start) return false;
	uint plane_two_channel = bits_at(bits_of_block, color_end, selector_bits);

	uint color_value_count = 0;
	foreach (endpoint_mode : endpoint_modes[:partition_count]) color_value_count += ((endpoint_mode >> 2) + 1) * 2;
	if (color_value_count > 18) return false;
	// the endpoints use the largest range whose encoding fits between the header and the weights
	ushort color_levels = 0;
	usz level_index = ISE_LEVELS.len;
	while (level_index > 0)
	{
		level_index--;
		if (ISE_LEVELS[level_index] < 6) break;
		if (ise_bit_count(color_value_count, ISE_LEVELS[level_index]) <= color_end - color_start)
		{
			color_levels = ISE_LEVELS[level_index];
			break;
		}
	}
	if (color_levels == 0) return false;
	IseValue[18] color_values;
	decode_ise(bits_of_block, color_start, color_levels, color_values[:color_value_count]);

	int[4][2][4] endpoints;
	usz value_at = 0;
	for (uint p = 0; p < partition_count; p++)
	{
		uint value_count = ((endpoint_modes[p] >> 2) + 1) * 2;
		int[8] unquantized;
		for (uint k = 0; k < value_count; k++) unquantized[k] = unquantize_color(color_values[value_at + k], color_levels);
		value_at += value_count;
		if (!endpoints_of(endpoint_modes[p], unquantized[:value_count], &endpoints[p])) return false;
	}

	// the weights are stored from the top of the block down, so they are read from the block bit-reversed
	IseValue[64] weight_values;
	decode_ise(bits::reverse(bits_of_block), 0, mode.weight_levels, weight_values[:weight_count]);
	char[64][2] grid_weights;
	for (uint k = 0; k < weight_count; k++)
	{
		grid_weights[k % plane_count][k / plane_count] = unquantize_weight(weight_values[k], mode.weight_levels);
	}

	// each texel: its weights by the grid's bilinear infill (the specification's fixed-point steps), its partition,
	// and each channel interpolated between the partition's endpoints
	uint step_across = (1024 + footprint_width / 2) / (footprint_width - 1);
	uint step_down = (1024 + footprint_height / 2) / (footprint_height - 1);
	bool small_block = footprint_width * footprint_height < 31;
	for (uint t = 0; t < footprint_height; t++)
	{
		for (uint s = 0; s < footprint_width; s++)
		{
			uint gs = (step_across * s * (mode.grid_width - 1) + 32) >> 6;
			uint gt = (step_down * t * (mode.grid_height - 1) + 32) >> 6;
			uint js = gs >> 4;
			uint fs = gs & 0xF;
			uint jt = gt >> 4;
			uint ft = gt & 0xF;
			uint w11 = (fs * ft + 8) >> 4;
			uint w10 = ft - w11;
			uint w01 = fs - w11;
			// why w11 is added first: 16 - fs - ft alone goes below zero when fs + ft > 16 (Zig traps on it in Debug);
			// the sum is never negative, since w11 = round(fs * ft / 16)
			uint w00 = 16 + w11 - fs - ft;
			uint at = js + jt * mode.grid_width;
			// a neighbour past the grid's edge has no share (its fraction is 0), so the texel's own grid point stands in
			uint right = js + 1 < mode.grid_width ? at + 1 : at;
			uint below = jt + 1 < mode.grid_height ? at + mode.grid_width : at;
			uint below_right = js + 1 < mode.grid_width ? below + 1 : below;
			uint[2] texel_weights;
			for (uint plane = 0; plane < plane_count; plane++)
			{
				char[64]* grid = &grid_weights[plane];
				texel_weights[plane] = ((uint)(*grid)[at] * w00 + (uint)(*grid)[right] * w01
					+ (uint)(*grid)[below] * w10 + (uint)(*grid)[below_right] * w11 + 8) >> 4;
			}
			uint partition = partition_count > 1 ? select_partition(partition_seed, s, t, partition_count, small_block) : 0;
			int[4][2]* ends = &endpoints[partition];
			char[4] channels;
			for (uint channel = 0; channel < 4; channel++)
			{
				uint weight = mode.dual_plane && channel == plane_two_channel ? texel_weights[1] : texel_weights[0];
				// each endpoint widened to 16 bits (v * 257), mixed in 64 steps, then its top byte
				uint c0 = (uint)(*ends)[0][channel] * 257;
				uint c1 = (uint)(*ends)[1][channel] * 257;
				channels[channel] = (char)(((c0 * (64 - weight) + c1 * weight + 32) >> 6) >> 8);
			}
			texels[t * footprint_width + s] = { .r = channels[0], .g = channels[1], .b = channels[2], .a = channels[3] };
		}
	}
	return true;
}
