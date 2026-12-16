// Wyhash (final v4.2), the hash Zig 0.17's std.hash.Wyhash computes: a port of its one-shot `Wyhash.hash`.
//
// Why it is here: some names and markers the Zig program made from this hash are still read and written (the overlay
// install and the Checklist tab use it), so the C3 program computes the same values. (Until 0.9.0 it also placed the
// mod manager's diff index entries in Zig's hash map order; that index is now written sorted by key.)
//
// All arithmetic wraps on purpose (the 64x64 -> 128 multiply keeps both halves), exactly as Zig's `*%`.
module goggles::core::wyhash;
import std::core::bitorder;

const ulong[4] SECRET = { 0xa0761d6478bd642f, 0xe7037ed1a0b428db, 0x8ebc6af09c88c6e3, 0x589965cc75374cc3 };

<* The full 128-bit product of a and b: a gets the low half, b the high half (Zig: mum). *>
macro void multiply_into_halves(ulong* a, ulong* b) @private
{
	uint128 product = (uint128)*a * (uint128)*b;
	*a = (ulong)product;
	*b = (ulong)(product >> 64);
}

<* Zig: mix. *>
fn ulong mix(ulong a, ulong b) @private
{
	multiply_into_halves(&a, &b);
	return a ^ b;
}

fn ulong read_u64_at(char[] data, sz offset) @private => bitorder::read(data[offset:8], ULongLE);

fn ulong read_u32_at(char[] data, sz offset) @private => (ulong)bitorder::read(data[offset:4], UIntLE);

<* Zig: Wyhash.hash(seed, input). Zig's StringHashMap uses seed 0. *>
fn ulong hash(ulong seed, char[] input)
{
	ulong first_lane = seed ^ mix(seed ^ SECRET[0], SECRET[1]);
	ulong[3] lanes = { first_lane, first_lane, first_lane };
	ulong a;
	ulong b;

	if (input.len <= 16)
	{
		// Zig: smallKey
		if (input.len >= 4)
		{
			sz end = input.len - 4;
			sz quarter = (input.len >> 3) << 2;
			a = (read_u32_at(input, 0) << 32) | read_u32_at(input, quarter);
			b = (read_u32_at(input, end) << 32) | read_u32_at(input, end - quarter);
		}
		else if (input.len > 0)
		{
			a = ((ulong)input[0] << 16) | ((ulong)input[input.len >> 1] << 8) | (ulong)input[input.len - 1];
			b = 0;
		}
		else
		{
			a = 0;
			b = 0;
		}
	}
	else
	{
		sz block_start = 0;
		if (input.len >= 48)
		{
			// Zig: round, for every whole 48-byte block but the last bytes, then final0
			while (block_start + 48 < input.len)
			{
				for (sz lane = 0; lane < 3; lane++)
				{
					ulong left = read_u64_at(input, block_start + 16 * lane);
					ulong right = read_u64_at(input, block_start + 16 * lane + 8);
					lanes[lane] = mix(left ^ SECRET[lane + 1], right ^ lanes[lane]);
				}
				block_start += 48;
			}
			lanes[0] ^= lanes[1] ^ lanes[2];
		}
		// Zig: final1(input, block_start): the remaining 16-byte pieces, then the input's last 16 bytes
		char[] rest = input[block_start..];
		for (sz piece = 0; piece + 16 < rest.len; piece += 16)
		{
			lanes[0] = mix(read_u64_at(rest, piece) ^ SECRET[1], read_u64_at(rest, piece + 8) ^ lanes[0]);
		}
		a = read_u64_at(input, input.len - 16);
		b = read_u64_at(input, input.len - 8);
	}

	// Zig: final2
	a ^= SECRET[1];
	b ^= lanes[0];
	multiply_into_halves(&a, &b);
	return mix(a ^ SECRET[0] ^ (ulong)input.len, b ^ SECRET[1]);
}
