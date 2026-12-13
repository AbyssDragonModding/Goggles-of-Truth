// goggles::core::rng: seeded random streams. Every random choice of a seed comes from one of these, seeded from the
// seed's text, so a seed always comes out the same on every platform.
// Translated from the Zig src/core/rng.zig (reference release 0.8.9, Zig 0.17.1). Zig name -> C3 name:
//   Rng.init -> rng::from_seed, Rng.fromText -> rng::from_text, next -> next, float -> fraction (`float` is a C3 type keyword),
//   below -> below, intRange -> int_range, shuffle -> shuffle (a macro: any slice), weighted -> weighted,
//   Rng.random() (a std.Random) -> the Xoshiro256 methods below, reachable as `rng.prng`.
//
// Parity: Zig's Rng wraps std.Random.DefaultPrng (Xoshiro256++, seeded through SplitMix64) and std.Random's
// range helpers. C3 has no bit-identical equivalent, so this module reimplements Zig 0.17.1's algorithms exactly:
//   - SplitMix64 and Xoshiro256++ (lib/std/Random/SplitMix64.zig, Xoshiro256.zig);
//   - Random.fill (8 bytes per draw, little-endian, a partial tail cuts the stream);
//   - uintLessThan (Lemire's multiply-shift with the PCG "extra tweak" rejection threshold), uintAtMost,
//     intRangeAtMost, intRangeLessThan (two's-complement offset math);
//   - float(f64) and float(f32) (52/23 mantissa bits, exponent from leading zeros);
//   - shuffle (forward Fisher-Yates, j = intRangeLessThan(usize, i, len), usize = 64 bits on every target).
// Every Zig wrapping operator (+%, *%, -%) maps to plain C3 unsigned math, which wraps (it never traps, also in safe
// builds). Every non-wrapping Zig `+`/`-` here is proven not to overflow (see the comments at each one).
module goggles::core::rng;
import goggles::core::hash, std::bits, std::crypto::entropy, std::math::random;

// ---------------------------------------------------------------------------------------------------------------
// The operating system's random source: for what must differ every time (seed names, the window's Randomize
// buttons), never for a seed's own choices, which come from its text.
// ---------------------------------------------------------------------------------------------------------------

<*
 Fills `buffer` from the operating system's random source (Zig: std.Io.random). C3's random::entropy() is not enough
 here: its first bytes are the build time and two memory addresses, which on Linux are the same on every call, so two
 seed names in a row came out the same. If the OS source ever fails, it falls back to random::entropy() with its
 per-call bytes (a counter and the clock, bytes 16..23) folded into every byte, so calls still differ.
*>
fn void fill_from_os_random(char[] buffer)
{
	if (catch entropy::fill(buffer))
	{
		char[32] fallback_bytes = random::entropy();
		foreach (index, &byte : buffer) *byte = fallback_bytes[index % 32] ^ fallback_bytes[16 + index % 8];
	}
}

<* 8 bytes of the OS's random source as a little-endian number: the seed of a Randomize button's stream. *>
fn ulong os_random_seed_number()
{
	char[8] random_bytes;
	fill_from_os_random(&random_bytes);
	ulong seed_number = 0;
	foreach (index, byte : random_bytes) seed_number |= (ulong)byte << (8 * index);
	return seed_number;
}

// ---------------------------------------------------------------------------------------------------------------
// SplitMix64: extends the 64-bit seed into Xoshiro's 256 bits of state.
// ---------------------------------------------------------------------------------------------------------------

struct SplitMix64
{
	ulong state;
}

fn ulong SplitMix64.next(&self)
{
	self.state += 0x9e3779b97f4a7c15; // wrapping (+%= in Zig)
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9; // wrapping (*%)
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb; // wrapping (*%)
	return z ^ (z >> 31);
}

// ---------------------------------------------------------------------------------------------------------------
// Xoshiro256++: Zig's std.Random.DefaultPrng, with std.Random's helpers as methods.
// ---------------------------------------------------------------------------------------------------------------

struct Xoshiro256
{
	ulong[4] state;
}

<*
 Zig's `Xoshiro256.init(seed)`: the four state words are the first four SplitMix64 outputs of `seed`.
*>
fn Xoshiro256 xoshiro256_from_seed(ulong seed)
{
	SplitMix64 seed_expander = { .state = seed };
	Xoshiro256 generator;
	for (usz word = 0; word < 4; word++) generator.state[word] = seed_expander.next();
	return generator;
}

<*
 The next 64-bit output (Xoshiro256++).
*>
fn ulong Xoshiro256.next(&self)
{
	ulong result = (self.state[0] + self.state[3]).rotl(23) + self.state[0]; // both additions wrapping (+%)
	ulong shifted_word_1 = self.state[1] << 17;

	self.state[2] ^= self.state[0];
	self.state[3] ^= self.state[1];
	self.state[1] ^= self.state[2];
	self.state[0] ^= self.state[3];

	self.state[2] ^= shifted_word_1;
	self.state[3] = self.state[3].rotl(45);
	return result;
}

<*
 Zig's `Random.bytes`: whole 8-byte groups take one draw each, little-endian; a partial tail takes one more draw and
 throws its unused bytes away.
*>
fn void Xoshiro256.fill_bytes(&self, char[] buffer)
{
	usz aligned_len = buffer.len - (buffer.len & 7);
	usz index = 0;
	for (; index < aligned_len; index += 8)
	{
		ulong draw = self.next();
		for (usz byte = 0; byte < 8; byte++)
		{
			buffer[index + byte] = (char)draw;
			draw >>= 8;
		}
	}
	if (index != buffer.len)
	{
		ulong draw = self.next();
		for (; index < buffer.len; index++)
		{
			buffer[index] = (char)draw;
			draw >>= 8;
		}
	}
}

<*
 Zig's `random.int(u8)`: one draw, its lowest byte.
*>
fn char Xoshiro256.random_byte(&self)
{
	return (char)self.next();
}

<*
 Zig's `random.int(u64)`: one 8-byte fill, read little-endian, which is exactly one `next()`.
*>
fn ulong Xoshiro256.random_u64(&self) => self.next();

<*
 Zig's `uintLessThan(u64, less_than)`: an unbiased number in [0, less_than). Lemire's multiply-shift: the high 64 bits
 of draw * less_than, redrawing while the low 64 bits fall under (2^64 mod less_than).

 @require less_than > 0 : "Zig asserts 0 < less_than"
*>
fn ulong Xoshiro256.uint_less_than(&self, ulong less_than)
{
	uint128 product = (uint128)self.random_u64() * less_than;
	ulong low_bits = (ulong)product;
	if (low_bits < less_than)
	{
		// The rejection threshold, (2^64 - less_than) mod less_than = 2^64 mod less_than, computed as in Zig.
		ulong threshold = -less_than; // wrapping negation (-% in Zig)
		if (threshold >= less_than)
		{
			threshold -= less_than; // no underflow: threshold >= less_than
			if (threshold >= less_than) threshold %= less_than;
		}
		while (low_bits < threshold)
		{
			product = (uint128)self.random_u64() * less_than;
			low_bits = (ulong)product;
		}
	}
	return (ulong)(product >> 64);
}

<*
 Zig's `uintAtMost(u64, at_most)`: [0, at_most]; the full range is one plain draw.
*>
fn ulong Xoshiro256.uint_at_most(&self, ulong at_most)
{
	if (at_most == ~(ulong)0) return self.random_u64();
	return self.uint_less_than(at_most + 1); // no overflow: at_most < ulong max
}

<*
 Zig's `intRangeAtMost(i64, at_least, at_most)`: [at_least, at_most], both included. Two's complement: the offset
 from at_least is drawn as an unsigned number, and the sum wraps back to the signed result.

 @require at_least <= at_most : "Zig asserts at_least <= at_most"
*>
fn long Xoshiro256.int_range_at_most(&self, long at_least, long at_most)
{
	ulong low = bitcast(at_least, ulong);
	ulong high = bitcast(at_most, ulong);
	ulong result = low + self.uint_at_most(high - low); // both wrapping (+% and -% in Zig)
	return bitcast(result, long);
}

<*
 Zig's `intRangeLessThan(usize, at_least, less_than)` (the unsigned branch): [at_least, less_than).

 @require at_least < less_than : "Zig asserts at_least < less_than"
*>
fn ulong Xoshiro256.uint_range_less_than(&self, ulong at_least, ulong less_than)
{
	// No overflow either way: less_than > at_least, and the drawn offset is below less_than - at_least.
	return at_least + self.uint_less_than(less_than - at_least);
}

<*
 Zig's `float(f64)`: a double in [0, 1) that can be any representable value there. 52 bits are the mantissa; the
 leading zeros of the draw (topped up by further draws when the top 12 bits are all zero) pick the exponent.
*>
fn double Xoshiro256.float64(&self)
{
	ulong draw = self.random_u64();
	ulong leading_zeros = (ulong)draw.clz();
	if (leading_zeros >= 12)
	{
		leading_zeros = 12;
		while (true)
		{
			ulong extra_leading_zeros = (ulong)self.random_u64().clz();
			leading_zeros += extra_leading_zeros;
			if (extra_leading_zeros != 64) break;
			if (leading_zeros >= 1022)
			{
				leading_zeros = 1022;
				break;
			}
		}
	}
	ulong mantissa = draw & 0xFFFFFFFFFFFFF;
	ulong exponent = (1022 - leading_zeros) << 52; // no underflow: leading_zeros <= 1022 on every path
	return bitcast(exponent | mantissa, double);
}

<*
 Zig's `float(f32)`: a float in [0, 1). 23 bits are the mantissa; the leading zeros of a 64-bit draw (topped up by a
 second 64-bit draw and then a 32-bit draw when needed) pick the exponent.
*>
fn float Xoshiro256.float32(&self)
{
	ulong draw = self.random_u64();
	uint leading_zeros = (uint)draw.clz();
	if (leading_zeros >= 41)
	{
		leading_zeros = 41 + (uint)self.random_u64().clz();
		if (leading_zeros == 41 + 64)
		{
			// Zig's r.int(u32): a 4-byte fill, which takes one whole draw and keeps its low 32 bits.
			uint low_word = (uint)self.random_u64();
			leading_zeros += (uint)(low_word | 0x7FF).clz();
		}
	}
	uint mantissa = (uint)draw & 0x7FFFFF; // @truncate to u23
	uint exponent = (126 - leading_zeros) << 23; // no underflow: leading_zeros <= 126 (41 + 64 + 21)
	return bitcast(exponent | mantissa, float);
}

<*
 Zig's `shuffle(T, items)`: forward Fisher-Yates. For each i below len - 1, swap items[i] with
 items[intRangeLessThan(usize, i, len)]. Slices shorter than 2 are left alone and take no draws.
*>
macro void Xoshiro256.shuffle(&self, items)
{
	usz length = items.len;
	if (length < 2) return;
	for (usz index = 0; index < length - 1; index++)
	{
		usz swap_index = (usz)self.uint_range_less_than(index, length);
		@swap(items[index], items[swap_index]);
	}
}

// ---------------------------------------------------------------------------------------------------------------
// Rng: the randomizer's stream type (Zig's Rng in core/rng.zig).
// ---------------------------------------------------------------------------------------------------------------

struct Rng
{
	Xoshiro256 prng;
}

<*
 Zig's `Rng.init(seed)`.
*>
fn Rng from_seed(ulong seed)
{
	return { .prng = xoshiro256_from_seed(seed) };
}

<*
 Zig's `Rng.fromText(text)`: a stream seeded from the SHA-256 of `text` (its first 8 bytes, little-endian).
*>
fn Rng from_text(char[] text)
{
	return from_seed(hash::seed_from_text(text));
}

<*
 A 64-bit number (to seed another stream).
*>
fn ulong Rng.next(&self) => self.prng.next();

<*
 A double in [0, 1).
*>
fn double Rng.fraction(&self) => self.prng.float64();

<*
 A number in [0, n).

 @require n > 0 : "n must be above 0"
*>
fn usz Rng.below(&self, usz n) => (usz)self.prng.uint_less_than(n);

<*
 A number in [lo, hi] (both included).

 @require lo <= hi : "lo must not be above hi"
*>
fn long Rng.int_range(&self, long lo, long hi) => self.prng.int_range_at_most(lo, hi);

<*
 Shuffles any slice into a random order (the same order as Zig's `Rng.shuffle` for the same stream).
*>
macro void Rng.shuffle(&self, items) => self.prng.shuffle(items);

<*
 An index into `weights`, each chosen with a chance proportional to its weight. Same float operations in the same
 order as Zig (sum left to right, then subtract), so ties and rounding come out the same. An empty `weights`
 underflows the index in Zig too; callers never pass one.

 @require weights.len > 0 : "weights must not be empty"
*>
fn usz Rng.weighted(&self, double[] weights)
{
	double total = 0;
	foreach (weight : weights) total += weight;
	double remaining = self.fraction() * total;
	foreach (usz index, weight : weights)
	{
		if (remaining < weight) return index;
		remaining -= weight;
	}
	return weights.len - 1;
}
