// Tests for goggles::formats::flate (src/formats/flate.c3): the compressor must write exactly the bytes Zig 0.17.1's
// std.compress.flate writes. flate_zig_values.c3 holds what a Zig harness wrote for 400 generated inputs (random bytes
// over small and large alphabets, repetitive data with mutations, JSON-like text; 0 to 300 KB; levels 1 to 9; written
// in chunks of random sizes); the same generator runs here. Plus decompression and its Zig-compatible rules.
module goggles::tests::formats::flate;
import goggles::formats::flate;
import goggles::tests::formats::flate_zig_values;

// The harness's input generator (SplitMix64), identical in the Zig harness.
struct CaseGenerator
{
	ulong state;
}

fn ulong CaseGenerator.next(&self)
{
	self.state += 0x9E3779B97F4A7C15;
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn ulong CaseGenerator.below(&self, ulong n) => self.next() % n;

fn void CaseGenerator.fill(&self, char[] buffer)
{
	ulong kind = self.below(3);
	ulong[6] alphabet_sizes = { 1, 2, 4, 16, 64, 256 };
	ulong alphabet = alphabet_sizes[self.below(6)];
	String[14] words = { "\"small_keys\"", ":", "true", "false", ",", "\"anywhere\"", "{", "}", "[", "]", "\"KF Chest 1\"",
		"\"bridge_tokens\"", "40", "\\u00e9" };
	usz i = 0;
	while (i < buffer.len)
	{
		if (kind == 0 || i < 8)
		{
			buffer[i] = (char)(self.below(alphabet) + (alphabet < 64 ? (ulong)'a' : (ulong)0));
			i++;
		}
		else if (kind == 1)
		{
			// Copy an earlier chunk, sometimes mutated.
			ulong length = 1 + self.below(300);
			ulong from = self.below(i);
			for (usz k = 0; k < length && i < buffer.len; k++)
			{
				buffer[i] = self.below(50) == 0 ? (char)self.below(256) : buffer[from + (k % (i - from))];
				i++;
			}
		}
		else
		{
			foreach (c : words[self.below(14)])
			{
				if (i >= buffer.len) break;
				buffer[i] = c;
				i++;
			}
		}
	}
}

fn ulong fnv1a(char[] bytes)
{
	ulong hash = 0xcbf29ce484222325;
	foreach (b : bytes) hash = (hash ^ b) * 0x100000001b3;
	return hash;
}

const flate::Options[9] LEVELS = { flate::LEVEL_1, flate::LEVEL_2, flate::LEVEL_3, flate::LEVEL_4, flate::LEVEL_5,
	flate::LEVEL_6, flate::LEVEL_7, flate::LEVEL_8, flate::LEVEL_9 };

fn void compressed_bytes_match_zig() @test
{
	char[] buffer = mem::new_array(char, 300000);
	defer mem::free(buffer);
	foreach (usz case_index, expected : flate_zig_values::FLATE_CASES)
	{
		CaseGenerator generator = { .state = case_index * 7919 + 1 };
		ulong size_class = generator.below(10);
		usz size = size_class < 6 ? generator.below(2000) : size_class < 9 ? generator.below(70000) : generator.below(300000);
		usz level_index = generator.below(2) == 0 ? 8 : generator.below(9);
		assert(size == expected.input_size, "case %d: generator out of step", case_index);
		assert(level_index + 1 == expected.level);
		char[] data = buffer[:size];
		generator.fill(data);

		flate::Compressor* compressor = mem::new(flate::Compressor);
		defer mem::free(compressor);
		compressor.init(mem, ZLIB, LEVELS[level_index]);
		defer compressor.free();
		usz at = 0;
		while (at < data.len)
		{
			ulong limit = generator.below(2) == 0 ? 100 : 100000;
			usz piece = 1 + generator.below(limit);
			if (piece > data.len - at) piece = data.len - at;
			compressor.write_all(data[at:piece]);
			at += piece;
		}
		compressor.finish();
		char[] compressed = compressor.output.array_view();
		assert(compressed.len == expected.output_size, "case %d: %d bytes, Zig wrote %d", case_index, compressed.len,
			expected.output_size);
		assert(fnv1a(compressed) == expected.output_hash, "case %d: bytes differ from Zig's", case_index);

		char[] back = flate::decompress(mem, compressed, ZLIB)!!;
		defer mem::free(back);
		assert(mem::equals(back, data), "case %d: round trip", case_index);
	}
}

fn void small_inputs() @test => @pool()
{
	// "{}" is the settings string of the default settings: eJyrrgUAAXUA-Q.
	char[] empty_object = flate::zlib_compress_best(tmem, "{}");
	assert(mem::equals(empty_object, (char[]){ 0x78, 0x9C, 0xAB, 0xAE, 0x05, 0x00, 0x01, 0x75, 0x00, 0xF9 }));
	// Empty input: a final fixed block with only the end code, and Adler-32 = 1.
	char[] nothing = flate::zlib_compress_best(tmem, "");
	assert(mem::equals(nothing, (char[]){ 0x78, 0x9C, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01 }));
	char[] raw = flate::compress(tmem, "", RAW, flate::BEST);
	assert(mem::equals(raw, (char[]){ 0x03, 0x00 }));
	assert(flate::decompress(tmem, nothing, ZLIB)!!.len == 0);
}

fn void decompress_follows_zig_rules() @test => @pool()
{
	char[] good = flate::zlib_compress_best(tmem, "hello hello hello");
	assert(mem::equals((String)flate::decompress(tmem, good, ZLIB)!!, "hello hello hello"));

	// Bytes after the stream are ignored; the checksum is read but not compared.
	char[] trailing = mem::temp_array(char, (sz)good.len + 3);
	trailing[:good.len] = good[..];
	assert(mem::equals((String)flate::decompress(tmem, trailing, ZLIB)!!, "hello hello hello"));
	char[] wrong_checksum = mem::temp_array(char, (sz)good.len);
	wrong_checksum[..] = good[..];
	wrong_checksum[^1] ^= 0xFF;
	assert(mem::equals((String)flate::decompress(tmem, wrong_checksum, ZLIB)!!, "hello hello hello"));

	// The footer must be there.
	assert(@catch(flate::decompress(tmem, good[:good.len - 1], ZLIB)) == flate::INVALID_STREAM);
	// Zig's header checks: CM must be 8 and CINFO at most 7; FCHECK is not checked.
	assert(@catch(flate::decompress(tmem, (char[]){ 0x79, 0x94 }, ZLIB)) == flate::INVALID_STREAM);
	assert(@catch(flate::decompress(tmem, (char[]){ 0x88, 0x98 }, ZLIB)) == flate::INVALID_STREAM);
	assert(@catch(flate::decompress(tmem, (char[]){ 0x78 }, ZLIB)) == flate::INVALID_STREAM);
	assert(@catch(flate::decompress(tmem, (char[]){ 0x78, 0xda, 0x03, 0x00, 0x00 }, ZLIB)) == flate::INVALID_STREAM);
	char[] unchecked_fcheck = mem::temp_array(char, (sz)good.len);
	unchecked_fcheck[..] = good[..];
	unchecked_fcheck[1] = 0x00;
	assert(mem::equals((String)flate::decompress(tmem, unchecked_fcheck, ZLIB)!!, "hello hello hello"));

	// A stored block (Zig's "zlib decompress non compressed block (type 0)" test).
	char[] stored = {
		0x78, 0b10_0_11100, 0b0000_0001, 0b0000_1100, 0x00, 0b1111_0011, 0xff,
		'H', 'e', 'l', 'l', 'o', ' ', 'w', 'o', 'r', 'l', 'd', '\n', 0x1c, 0xf2, 0x04, 0x47,
	};
	assert(mem::equals((String)flate::decompress(tmem, stored, ZLIB)!!, "Hello world\n"));
	// A distance reaching before the start: fixed block, match length 3 at distance 1 with nothing written yet.
	assert(@catch(flate::decompress(tmem, (char[]){ 0x03, 0x02 }, RAW)) == flate::INVALID_STREAM);
}
