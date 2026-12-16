// Tests of src/formats/astc.c3's @private helpers: the Zig tests of src/formats/astc.zig that call them, and sweeps of
// every input of the trit/quint unpacking, the unquantization, the integer-sequence bit counts, the block modes and the
// partition hash, pinned to the FNV-1a 64 a throwaway program built from the frozen astc.zig (release 0.8.9) gave. This
// file is in the module itself (test sources only) because those functions are @private.
module goggles::formats::astc;

<* FNV-1a 64 over bytes, to pin long outputs to one number. *>
struct AstcSweepHash @local
{
	ulong value;
}

fn AstcSweepHash new_sweep_hash() @local => { 0xcbf29ce484222325 };

fn void AstcSweepHash.add(&self, char[] data)
{
	foreach (b : data)
	{
		self.value ^= b;
		self.value *= 0x100000001b3;
	}
}

fn void AstcSweepHash.add_byte(&self, char b)
{
	char[1] one = { b };
	self.add(&one);
}

fn void trits_and_quints_decode_to_every_combination_once() @test
{
	// each combination's base-3 / base-5 number marks it seen
	bool[243] seen_trits;
	uint distinct_trits = 0;
	for (uint packed_bits = 0; packed_bits < 256; packed_bits++)
	{
		char[5] trits = trits_of(packed_bits);
		uint combination = 0;
		foreach_r (trit : trits)
		{
			assert(trit <= 2);
			combination = combination * 3 + trit;
		}
		if (!seen_trits[combination]) distinct_trits++;
		seen_trits[combination] = true;
	}
	assert(distinct_trits == 243);
	bool[125] seen_quints;
	uint distinct_quints = 0;
	for (uint packed_bits = 0; packed_bits < 128; packed_bits++)
	{
		char[3] quints = quints_of(packed_bits);
		uint combination = 0;
		foreach_r (quint : quints)
		{
			assert(quint <= 4);
			combination = combination * 5 + quint;
		}
		if (!seen_quints[combination]) distinct_quints++;
		seen_quints[combination] = true;
	}
	assert(distinct_quints == 125);
}

fn void weights_and_colours_unquantize_onto_their_full_scale() @test
{
	foreach (levels : ISE_LEVELS)
	{
		IseEncoding encoding = ise_encoding_of(levels);
		// a range with a trit or a quint isn't in order of the encoded values: its top is only the lowest bit set and
		// digit 0 (value 1), or the highest digit when it has no plain bits; a range of plain bits tops out all ones
		bool has_digit = encoding.trits || encoding.quints;
		uint top_bits = !has_digit ? (1u << encoding.bit_count) - 1 : encoding.bit_count > 0 ? 1 : 0;
		char top_digit = encoding.bit_count > 0 ? 0 : encoding.trits ? 2 : encoding.quints ? 4 : 0;
		IseValue top = { .bits = top_bits, .extra = top_digit };
		IseValue bottom = { .bits = 0, .extra = 0 };
		assert(unquantize_color(bottom, levels) == 0);
		if (levels >= 6) assert(unquantize_color(top, levels) == 255);
		if (levels <= 32)
		{
			assert(unquantize_weight(bottom, levels) == 0);
			assert(unquantize_weight(top, levels) == 64);
		}
	}
}

fn void trits_and_quints_match_zig_for_every_packing() @test
{
	AstcSweepHash hash = new_sweep_hash();
	for (uint packed_bits = 0; packed_bits < 256; packed_bits++)
	{
		char[5] trits = trits_of(packed_bits);
		hash.add(&trits);
	}
	for (uint packed_bits = 0; packed_bits < 128; packed_bits++)
	{
		char[3] quints = quints_of(packed_bits);
		hash.add(&quints);
	}
	assert(hash.value == 0x79fd4b9013605666);
}

<* Every encodable value of every range: its colour and (ranges up to 32) weight; and the bit count of 0..64 values. *>
fn void unquantization_and_bit_counts_match_zig_for_every_value() @test
{
	AstcSweepHash hash = new_sweep_hash();
	foreach (levels : ISE_LEVELS)
	{
		IseEncoding encoding = ise_encoding_of(levels);
		uint digit_count = encoding.trits ? 3 : encoding.quints ? 5 : 1;
		for (uint plain_bits = 0; plain_bits < 1u << encoding.bit_count; plain_bits++)
		{
			for (uint digit = 0; digit < digit_count; digit++)
			{
				IseValue value = { .bits = plain_bits, .extra = (char)digit };
				hash.add_byte(unquantize_color(value, levels));
				if (levels <= 32) hash.add_byte(unquantize_weight(value, levels));
			}
		}
		for (uint value_count = 0; value_count < 65; value_count++)
		{
			uint bit_count = ise_bit_count(value_count, levels);
			char[4] little_endian = { (char)bit_count, (char)(bit_count >> 8), (char)(bit_count >> 16), (char)(bit_count >> 24) };
			hash.add(&little_endian);
		}
	}
	assert(hash.value == 0x07145690df6394ec);
}

fn void block_modes_match_zig_for_all_2048() @test
{
	AstcSweepHash hash = new_sweep_hash();
	for (uint mode_bits = 0; mode_bits < 2048; mode_bits++)
	{
		BlockMode mode;
		if (block_mode_of(mode_bits, &mode))
		{
			char[5] described = { 1, (char)mode.grid_width, (char)mode.grid_height, (char)mode.weight_levels, mode.dual_plane ? 1 : 0 };
			hash.add(&described);
		}
		else
		{
			hash.add_byte(0);
		}
	}
	assert(hash.value == 0x299063d38fe3c025);
}

<* Every seed, partition count 2..4, small or not, texel 0..11 x 0..11. *>
fn void partition_hash_matches_zig_for_every_seed() @test
{
	AstcSweepHash hash = new_sweep_hash();
	for (uint seed = 0; seed < 1024; seed++)
	{
		for (uint partition_count = 2; partition_count < 5; partition_count++)
		{
			for (uint small = 0; small < 2; small++)
			{
				for (uint y = 0; y < 12; y++)
				{
					for (uint x = 0; x < 12; x++) hash.add_byte((char)select_partition(seed, x, y, partition_count, small == 1));
				}
			}
		}
	}
	assert(hash.value == 0xebb514aef391e836);
}
