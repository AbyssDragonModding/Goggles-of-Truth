// Tests for goggles::core::rng (src/core/rng.c3). The Zig src/core/rng.zig has no test blocks; these tests pin the C3
// streams to values the Zig reference printed (rng_zig_values.c3): several seeds x 300 draws of every draw function and
// range helper, every function interleaved on one stream, text seeds, and hand-set states that reach the rare float
// exponent top-up paths. Any difference here changes every seed's placements.
module goggles::tests::core::rng;
import goggles::core::rng, goggles::core::hash;

const usz DRAWS_PER_SEED = 300;

// The weight lists the Zig generator cycles through (same order).
double[*] weights_0 = { 1, 1, 1 };
double[*] weights_1 = { 0.5, 2.25, 0, 7.125 };
double[*] weights_2 = { 1e-3, 1e3 };
double[*] weights_3 = { 0, 0, 1 };
double[*] weights_4 = { 3 };
double[*] weights_5 = { 0, 0 };
double[*] weights_6 = { 0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7 };

fn double[] weight_list(usz index)
{
	switch (index % 7)
	{
		case 0: return weights_0[..];
		case 1: return weights_1[..];
		case 2: return weights_2[..];
		case 3: return weights_3[..];
		case 4: return weights_4[..];
		case 5: return weights_5[..];
		default: return weights_6[..];
	}
}

const TEXT_COUNT = 5;
const String[TEXT_COUNT] TEXTS = { "", "hello", "1001", "Goggles of Truth", "MySeed-42" };

// Hand-set Xoshiro states: all zero (every draw is 0), and two whose first draw is 0.
const ulong[4][*] SPECIAL_STATES = {
	{ 0, 0, 0, 0 },
	{ 0, 0x0123456789ABCDEF, 0xFEDCBA9876543210, 0 },
	{ 0, 1, 0, 0 },
};

fn void xoshiro256_matches_zigs_own_sequence_test() @test
{
	// Zig's lib/std/Random/Xoshiro256.zig "sequence" test (seed 0, before the jump, which is not ported).
	ulong[*] zig_sequence = { 0x53175d61490b23df, 0x61da6f3dc380d507, 0x5c0fdf91ec9a7bfc,
	                          0x02eebf8c3bbe5e1a, 0x7eca04ebaf4a5eea, 0x0543c37757f08d9a };
	Xoshiro256 generator = rng::xoshiro256_from_seed(0);
	foreach (expected : zig_sequence) assert(generator.next() == expected);
}

fn void next_matches_zig() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			ulong expected = NEXT_EXPECTED[seed_index * DRAWS_PER_SEED + draw];
			assert(stream.next() == expected, "seed %x draw %d", seed, draw);
		}
	}
}

fn void fraction_matches_zig_bit_for_bit() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			double value = stream.fraction();
			assert(value >= 0 && value < 1);
			assert(bitcast(value, ulong) == FLOAT64_BITS_EXPECTED[seed_index * DRAWS_PER_SEED + draw],
			       "seed %x draw %d", seed, draw);
		}
	}
}

fn void float32_matches_zig_bit_for_bit() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			uint expected = FLOAT32_BITS_EXPECTED[seed_index * DRAWS_PER_SEED + draw];
			assert(bitcast(stream.prng.float32(), uint) == expected, "seed %x draw %d", seed, draw);
		}
	}
}

fn void random_byte_and_fill_bytes_match_zig() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < 40; draw++)
		{
			assert(stream.prng.random_byte() == BYTE_EXPECTED[seed_index * 40 + draw], "seed %x draw %d", seed, draw);
		}
	}
	// Fills of length 0..17 in turn on one stream per seed: a partial tail cuts the stream as in Zig.
	usz expected_index = 0;
	foreach (seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz length = 0; length < 18; length++)
		{
			char[17] buffer;
			stream.prng.fill_bytes(buffer[:length]);
			foreach (byte : buffer[:length]) assert(byte == FILL_EXPECTED[expected_index++], "seed %x length %d", seed, length);
		}
	}
	assert(expected_index == FILL_EXPECTED.len);
}

fn void below_matches_zig_including_rejection_heavy_limits() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			usz limit = BELOW_LIMITS[draw % BELOW_LIMITS.len];
			usz value = stream.below(limit);
			assert(value < limit);
			assert(value == BELOW_EXPECTED[seed_index * DRAWS_PER_SEED + draw], "seed %x draw %d", seed, draw);
		}
	}
}

fn void int_range_matches_zig_including_the_full_signed_range() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			long low = RANGE_LOW[draw % RANGE_LOW.len];
			long high = RANGE_HIGH[draw % RANGE_HIGH.len];
			long value = stream.int_range(low, high);
			assert(value >= low && value <= high);
			assert(value == INT_RANGE_EXPECTED[seed_index * DRAWS_PER_SEED + draw], "seed %x draw %d", seed, draw);
		}
	}
}

fn void shuffle_matches_zig() @test
{
	usz expected_index = 0;
	foreach (seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		foreach (size : SHUFFLE_SIZES)
		{
			usz[33] items;
			for (usz k = 0; k < size; k++) items[k] = k;
			// three shuffles of the same buffer
			for (usz round = 0; round < 3; round++)
			{
				stream.shuffle(items[:size]);
				foreach (item : items[:size]) assert(item == SHUFFLE_EXPECTED[expected_index++], "seed %x size %d", seed, size);
			}
		}
		// the stream after the shuffles: they took exactly Zig's number of draws
		assert(stream.next() == SHUFFLE_EXPECTED[expected_index++], "seed %x stream after shuffles", seed);
	}
	assert(expected_index == SHUFFLE_EXPECTED.len);

	// the element type does not change the draws
	expected_index = 0;
	foreach (seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		char[20] bytes;
		foreach (usz k, &byte : bytes) *byte = (char)(k * 3);
		stream.shuffle(bytes[..]);
		foreach (byte : bytes) assert(byte == SHUFFLE_BYTES_EXPECTED[expected_index++], "seed %x", seed);
	}
}

fn void weighted_matches_zig() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < DRAWS_PER_SEED; draw++)
		{
			usz expected = WEIGHTED_EXPECTED[seed_index * DRAWS_PER_SEED + draw];
			assert(stream.weighted(weight_list(draw)) == expected, "seed %x draw %d", seed, draw);
		}
	}
}

fn void every_function_interleaved_on_one_stream_matches_zig() @test
{
	foreach (usz seed_index, seed : SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz step = 0; step < DRAWS_PER_SEED; step++)
		{
			usz cycle = step / 7;
			ulong value;
			switch (step % 7)
			{
				case 0:
					value = stream.next();
				case 1:
					value = bitcast(stream.fraction(), ulong);
				case 2:
					value = stream.below(BELOW_LIMITS[cycle % BELOW_LIMITS.len]);
				case 3:
					value = bitcast(stream.int_range(RANGE_LOW[cycle % RANGE_LOW.len], RANGE_HIGH[cycle % RANGE_HIGH.len]), ulong);
				case 4:
					usz[6] items = { 0, 1, 2, 3, 4, 5 };
					stream.shuffle(items[..]);
					foreach (item : items) value = value * 8 + item;
				case 5:
					value = stream.weighted(weight_list(cycle));
				default:
					value = bitcast(stream.prng.float32(), uint);
			}
			assert(value == MIXED_EXPECTED[seed_index * DRAWS_PER_SEED + step], "seed %x step %d", seed, step);
		}
	}
}

fn void from_text_seeds_from_the_sha256_of_the_text() @test
{
	for (usz text_index = 0; text_index < TEXT_COUNT; text_index++)
	{
		String text = TEXTS[text_index];
		assert(hash::seed_from_text(text) == TEXT_SEEDS[text_index], "seed of '%s'", text);
		Rng stream = rng::from_text(text);
		for (usz draw = 0; draw < 20; draw++)
		{
			assert(stream.next() == FROM_TEXT_NEXT_EXPECTED[text_index * 20 + draw], "text '%s' draw %d", text, draw);
		}
	}
}

fn void floats_match_zig_on_the_rare_leading_zero_paths() @test
{
	// Hand-set states reach the exponent top-up loops: float64's 1022 cap on an all-zero stream, float32's extra
	// 32-bit draw, and a first draw of exactly 0.
	foreach (usz state_index, state : SPECIAL_STATES)
	{
		Rng stream = rng::from_seed(0);
		stream.prng.state = state;
		for (usz draw = 0; draw < 4; draw++)
		{
			assert(bitcast(stream.fraction(), ulong) == SPECIAL_FLOAT64_BITS_EXPECTED[state_index * 4 + draw],
			       "state %d draw %d", state_index, draw);
		}
		stream.prng.state = state;
		for (usz draw = 0; draw < 4; draw++)
		{
			assert(bitcast(stream.prng.float32(), uint) == SPECIAL_FLOAT32_BITS_EXPECTED[state_index * 4 + draw],
			       "state %d draw %d", state_index, draw);
		}
	}
	// Seeds whose first draw has 12 or more leading zeros (float64 takes a second draw for the exponent).
	foreach (usz seed_index, seed : TOPUP_SEEDS)
	{
		Rng stream = rng::from_seed(seed);
		for (usz draw = 0; draw < 3; draw++)
		{
			assert(bitcast(stream.fraction(), ulong) == TOPUP_FLOAT64_BITS_EXPECTED[seed_index * 3 + draw],
			       "seed %d draw %d", seed, draw);
		}
	}
}

fn void short_slices_are_left_alone_and_take_no_draws() @test
{
	Rng shuffled = rng::from_seed(7);
	Rng untouched = rng::from_seed(7);
	int[1] one = { 42 };
	shuffled.shuffle(one[..]);
	shuffled.shuffle(one[:0]);
	assert(one[0] == 42);
	assert(shuffled.next() == untouched.next());
}
