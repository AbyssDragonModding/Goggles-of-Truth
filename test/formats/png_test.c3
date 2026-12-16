// Tests for goggles::formats::png (src/formats/png.c3).
//
// The first two tests are the Zig module's own tests. The others pin what the frozen Zig src/formats/png.zig (release
// 0.8.9, Zig 0.17.1) produced, printed by a throwaway Zig program (png_zig_values.c3): the files `encode_rgba` writes
// for 60 generated pictures (sizes 1x1 to 256x256, noise, gradients, solid, sparse, few-valued), byte for byte through
// their SHA-256 (and in full when small), and what `decode_rgba` makes of 49 files: every row filter, mixed filters,
// several IDAT chunks, an extra chunk, and broken or unsupported files.
module goggles::tests::formats::png;
import goggles::formats::png, goggles::formats::flate, goggles::tests::formats::png_zig_values;
import std::hash::sha256;

fn String hex_of(char[] bytes) @local
{
	DString text;
	text.tinit();
	foreach (b : bytes) text.appendf("%02x", b);
	return text.str_view();
}

fn String sha256_hex(char[] bytes) @local
{
	char[32] digest = sha256::hash(bytes);
	return hex_of(&digest);
}

fn uint read_u32_big(char[] source) @local
{
	return (uint)source[0] << 24 | (uint)source[1] << 16 | (uint)source[2] << 8 | (uint)source[3];
}

// ---------------------------------------------------------------------------------------------------- Zig's tests

fn void a_png_read_back_gives_the_pixels_it_was_written_with() @test
{
	char[16] pixels = { 255, 0, 0, 255, 0, 0, 255, 128, 1, 2, 3, 4, 250, 251, 252, 253 };
	char[] file = png::encode_rgba(mem, &pixels, 2, 2);
	defer mem::free(file);
	DecodedPicture picture = png::decode_rgba(mem, file)!!;
	defer picture.free(mem);
	assert(picture.width == 2);
	assert(picture.height == 2);
	assert(mem::equals(picture.pixels, pixels[..]));
	DecodedPicture? not_a_png = png::decode_rgba(mem, "not a png");
	assert(@catch(not_a_png) == png::NOT_PNG);
}

fn void a_png_has_its_signature_header_and_a_zlib_stream_that_unpacks_to_the_rows() @test
{
	// 2 x 1: red, then half-transparent blue
	char[8] pixels = { 255, 0, 0, 255, 0, 0, 255, 128 };
	char[] file = png::encode_rgba(mem, &pixels, 2, 1);
	defer mem::free(file);
	assert(mem::equals(file[:8], png::SIGNATURE[..]));
	assert((String)file[12:4] == "IHDR");
	assert(read_u32_big(file[16:4]) == 2);
	assert((String)file[file.len - 8:4] == "IEND");

	uint idat_length = read_u32_big(file[33:4]);
	assert((String)file[37:4] == "IDAT");
	char[] unpacked = flate::decompress(mem, file[41:idat_length], ZLIB)!!;
	defer mem::free(unpacked);
	char[9] expected = { 0, 255, 0, 0, 255, 0, 0, 255, 128 };
	assert(mem::equals(unpacked, expected[..]));
}

// ------------------------------------------------------------------------------------------- pinned Zig output

ulong generator_state @local;

fn ulong next_generated() @local
{
	generator_state += 0x9E3779B97F4A7C15;
	ulong mixed = generator_state;
	mixed = (mixed ^ (mixed >> 30)) * 0xBF58476D1CE4E5B9;
	mixed = (mixed ^ (mixed >> 27)) * 0x94D049BB133111EB;
	return mixed ^ (mixed >> 31);
}

<*
 The picture the Zig program encoded (SplitMix64 from `seed`): kind 0 noise, 1 a gradient, 2 one solid colour,
 3 mostly transparent black with sparse noise, 4 noise of four values. In `tmem`.
*>
fn char[] generated_picture(uint width, uint height, ulong kind, ulong seed) @local
{
	generator_state = seed;
	char[] pixels = mem::talloc_array(char, (usz)width * height * 4);
	foreach (usz i, &value : pixels)
	{
		usz x = (i / 4) % width;
		usz y = (i / 4) / width;
		usz channel = i % 4;
		switch (kind)
		{
			case 0: *value = (char)next_generated();
			case 1: *value = (char)(x * 3 + y * 5 + channel * 60);
			case 2: *value = (char)(0x40 + channel * 0x30);
			case 3: *value = next_generated() % 16 == 0 ? (char)next_generated() : 0;
			default: *value = (char)((next_generated() % 4) * 64);
		}
	}
	return pixels;
}

fn void encoded_files_match_zig_byte_for_byte() @test
{
	assert(png_zig_values::ENCODE_CASES.len == 60);
	foreach (pinned : png_zig_values::ENCODE_CASES)
	{
		@pool()
		{
			char[] pixels = generated_picture(pinned.width, pinned.height, pinned.kind, pinned.seed);
			char[] file = png::encode_rgba(tmem, pixels, pinned.width, pinned.height);
			assert(file.len == pinned.file_len, "%dx%d kind %d: %d bytes, Zig wrote %d", pinned.width, pinned.height,
				pinned.kind, file.len, pinned.file_len);
			assert(sha256_hex(file) == pinned.file_sha256, "%dx%d kind %d: other bytes than Zig", pinned.width,
				pinned.height, pinned.kind);
			if (pinned.file_hex.len > 0) assert(hex_of(file) == pinned.file_hex);
			// and it reads back
			DecodedPicture picture = png::decode_rgba(tmem, file)!!;
			assert(picture.width == pinned.width && picture.height == pinned.height);
			assert(mem::equals(picture.pixels, pixels));
		};
	}
}

fn void decoded_files_match_zig() @test
{
	assert(png_zig_values::DECODE_CASES.len == 49);
	foreach (pinned : png_zig_values::DECODE_CASES)
	{
		@pool()
		{
			DecodedPicture? picture = png::decode_rgba(tmem, pinned.file);
			if (catch decode_fault = picture)
			{
				String fault_name = decode_fault == png::NOT_PNG ? "NotPng" : decode_fault == png::UNSUPPORTED_PNG ? "UnsupportedPng" : "?";
				if (pinned.c3_rejects)
				{
					assert(fault_name == "NotPng", "%s: %s", pinned.name, fault_name);
					continue;
				}
				assert(fault_name == pinned.zig_error, "%s: %s, Zig: %s", pinned.name, fault_name, pinned.zig_error);
				continue;
			}
			assert(!pinned.c3_rejects, "%s: decoded, but expected the documented difference from Zig", pinned.name);
			assert(pinned.zig_error == "", "%s: decoded, Zig: %s", pinned.name, pinned.zig_error);
			assert(picture.width == pinned.width && picture.height == pinned.height, "%s: size", pinned.name);
			assert(sha256_hex(picture.pixels) == pinned.pixels_sha256, "%s: other pixels than Zig", pinned.name);
			char[] again = png::encode_rgba(tmem, picture.pixels, picture.width, picture.height);
			assert(sha256_hex(again) == pinned.reencoded_sha256, "%s: re-encoded to other bytes", pinned.name);
		};
	}
}

fn void paeth_picks_the_nearest_neighbour() @test
{
	assert(png::paeth_predictor(10, 20, 10) == 20); // estimate 20: up
	assert(png::paeth_predictor(20, 10, 10) == 20); // estimate 20: left
	assert(png::paeth_predictor(5, 5, 5) == 5);
	assert(png::paeth_predictor(255, 0, 255) == 0); // estimate 0
	assert(png::paeth_predictor(0, 255, 128) == 128); // estimate 127: up-left nearest
}
