// goggles::formats::png: writing PNG pictures (the Checklist tab's item icons, cached by Scan Game) and reading them
// back (the in-game overlay, which has no picture library). Port of src/formats/png.zig.
//
// Writing: 8-bit RGBA, not interlaced, every row with filter 0 (none), the pixels in one zlib stream in one IDAT chunk.
// The zlib stream is Zig's `std.compress.flate.Compress` at level `.default`, through the bit-exact port in
// formats/flate.c3, so the files are the same bytes the Zig build wrote.
// Reading (`decode_rgba`): 8-bit RGBA, not interlaced, any row filter; `decode_any_to_rgba` also grey, grey with alpha
// and RGB, at 8 or 16 bits.
//
// The format (PNG specification): the 8-byte signature, then chunks of a big-endian length, a 4-byte type, the data and
// a CRC-32 of type and data: IHDR (width, height, bit depth 8, colour type 6 = RGBA, compression 0, filter 0,
// interlace 0), IDAT, IEND.
module goggles::formats::png;
import goggles::formats::flate;
import std::collections::list;
import std::hash::crc32;

<* Not a PNG, or cut short (Zig: error.NotPng). *>
excuse NOT_PNG;
<* A PNG of another colour type, bit depth, interlacing or row filter (Zig: error.UnsupportedPng). *>
excuse UNSUPPORTED_PNG;

const char[8] SIGNATURE = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
const usz BYTES_PER_PIXEL = 4;
<* Colour type 6: red, green, blue and alpha. *>
const char COLOR_TYPE_RGBA = 6;
<* The other colour types the reader takes: grey (0), red, green and blue (2), grey and alpha (4). *>
const char COLOR_TYPE_GREY = 0;
const char COLOR_TYPE_RGB = 2;
const char COLOR_TYPE_GREY_ALPHA = 4;
<* Why a limit when reading: the icons are small, and a broken header must not ask for gigabytes. *>
const uint MAX_DECODED_SIDE = 4096;

<* An RGBA picture read from a PNG file: `pixels` holds `width` x `height` x 4 bytes, rows top to bottom. *>
struct DecodedPicture
{
	uint width;
	uint height;
	char[] pixels;
}

<* Frees the pixels (allocated with `allocator`, the one given to `decode_rgba`). *>
fn void DecodedPicture.free(&self, Allocator allocator)
{
	alloc::free(allocator, self.pixels);
	self.pixels = {};
}

// -------------------------------------------------------------------------------------------------------- writing

<*
 The PNG file of the `width` x `height` RGBA picture `rgba` (rows top to bottom), allocated with `allocator`.

 @require rgba.len == (usz)width * height * BYTES_PER_PIXEL : "rgba must hold width x height x 4 bytes"
*>
fn char[] encode_rgba(Allocator allocator, char[] rgba, uint width, uint height)
{
	// the rows, each after its filter byte (0: none)
	usz row_bytes = (usz)width * BYTES_PER_PIXEL;
	usz filtered_row_bytes = row_bytes + 1;
	char[] filtered_rows = alloc::new_array(allocator, char, (sz)(filtered_row_bytes * height));
	defer alloc::free(allocator, filtered_rows);
	for (usz row = 0; row < height; row++)
	{
		filtered_rows[row * filtered_row_bytes] = 0;
		filtered_rows[row * filtered_row_bytes + 1 : row_bytes] = rgba[row * row_bytes : row_bytes];
	}
	char[] compressed = flate::compress(allocator, filtered_rows, ZLIB, flate::DEFAULT);
	defer alloc::free(allocator, compressed);

	List{char} out;
	out.init(allocator, SIGNATURE.len + 3 * 12 + 13 + compressed.len);
	defer out.free();
	out.push_all(&SIGNATURE);
	char[13] header;
	write_u32_big(header[0:4], width);
	write_u32_big(header[4:4], height);
	header[8] = 8; // bits per channel
	header[9] = COLOR_TYPE_RGBA;
	header[10] = 0; // deflate
	header[11] = 0; // adaptive filtering (each row says its filter)
	header[12] = 0; // not interlaced
	append_chunk(&out, "IHDR", &header);
	append_chunk(&out, "IDAT", compressed);
	append_chunk(&out, "IEND", {});
	return out.to_array(allocator);
}

fn void append_chunk(List{char}* out, char[4] chunk_type, char[] data) @local
{
	char[4] length;
	write_u32_big(&length, (uint)data.len);
	out.push_all(&length);
	out.push_all(&chunk_type);
	out.push_all(data);
	Crc32 checksum;
	checksum.init();
	checksum.update(&chunk_type);
	checksum.update(data);
	char[4] checksum_bytes;
	write_u32_big(&checksum_bytes, checksum.final());
	out.push_all(&checksum_bytes);
}

fn void write_u32_big(char[] target, uint value) @local
{
	target[0] = (char)(value >> 24);
	target[1] = (char)(value >> 16);
	target[2] = (char)(value >> 8);
	target[3] = (char)value;
}

fn uint read_u32_big(char[] source) @local
{
	return (uint)source[0] << 24 | (uint)source[1] << 16 | (uint)source[2] << 8 | (uint)source[3];
}

// -------------------------------------------------------------------------------------------------------- reading

<*
 The pixels of PNG file `file`, which must be 8-bit RGBA and not interlaced (what `encode_rgba` writes; any row filter
 is undone), allocated with `allocator` (free with `DecodedPicture.free`). What Zig's reader took, no more.

 @return? NOT_PNG : "not a PNG, cut short, a broken zlib stream, or a size of 0 or over 4096"
 @return? UNSUPPORTED_PNG : "another colour type, bit depth, interlacing, or an unknown row filter"
*>
fn DecodedPicture? decode_rgba(Allocator allocator, char[] file) => decode_to_rgba(allocator, file, false);

<*
 The pixels of PNG file `file` as 8-bit RGBA, like `decode_rgba`, from any PNG that is grey, grey with alpha, RGB or
 RGBA at 8 or 16 bits per channel and not interlaced (a texture map made in a paint program: the Archipelago item's,
 archipelago/item_model). Grey fills red, green and blue, a missing alpha is 255, and a 16-bit channel keeps its high
 byte.

 @return? NOT_PNG : "not a PNG, cut short, a broken zlib stream, or a size of 0 or over 4096"
 @return? UNSUPPORTED_PNG : "a palette or another bit depth, interlacing, or an unknown row filter"
*>
fn DecodedPicture? decode_any_to_rgba(Allocator allocator, char[] file) => decode_to_rgba(allocator, file, true);

<* Both readers: `any_layout` takes every colour type and bit depth of `decode_any_to_rgba`, else only 8-bit RGBA. *>
fn DecodedPicture? decode_to_rgba(Allocator allocator, char[] file, bool any_layout) @local
{
	if (file.len < SIGNATURE.len || !mem::equals(file[:SIGNATURE.len], SIGNATURE[..])) return NOT_PNG~;
	uint width = 0;
	uint height = 0;
	char bit_depth = 8;
	char color_type = COLOR_TYPE_RGBA;
	List{char} compressed;
	compressed.init(allocator);
	defer compressed.free();
	usz offset = SIGNATURE.len;
	while (offset + 12 <= file.len)
	{
		uint length = read_u32_big(file[offset:4]);
		char[] chunk_type = file[offset + 4:4];
		if (offset + 12 + (usz)length > file.len) return NOT_PNG~;
		char[] data = file[offset + 8:length];
		if (mem::equals(chunk_type, (char[])"IHDR"))
		{
			if (data.len < 13) return NOT_PNG~;
			width = read_u32_big(data[0:4]);
			height = read_u32_big(data[4:4]);
			bit_depth = data[8];
			color_type = data[9];
			if (!any_layout && (bit_depth != 8 || color_type != COLOR_TYPE_RGBA)) return UNSUPPORTED_PNG~;
			if (bit_depth != 8 && bit_depth != 16) return UNSUPPORTED_PNG~;
			if (channels_of_color_type(color_type) == 0 || data[12] != 0) return UNSUPPORTED_PNG~;
		}
		else if (mem::equals(chunk_type, (char[])"IDAT"))
		{
			compressed.push_all(data);
		}
		else if (mem::equals(chunk_type, (char[])"IEND"))
		{
			break;
		}
		offset += 12 + (usz)length;
	}
	if (width == 0 || height == 0 || width > MAX_DECODED_SIDE || height > MAX_DECODED_SIDE) return NOT_PNG~;

	// the file's own pixel size: the filters work on its bytes, before they become RGBA
	usz file_pixel_bytes = channels_of_color_type(color_type) * (usz)(bit_depth / 8);
	usz row_bytes = (usz)width * file_pixel_bytes;
	usz filtered_row_bytes = row_bytes + 1;
	// Zig reads exactly the rows' bytes from the stream (readSliceAll); more output than that is ignored, less is NotPng.
	char[]? unpacked = flate::decompress(allocator, compressed.array_view(), ZLIB);
	if (catch unpacked) return NOT_PNG~;
	defer alloc::free(allocator, unpacked);
	if (unpacked.len < filtered_row_bytes * height) return NOT_PNG~;
	char[] filtered_rows = unpacked[:filtered_row_bytes * height];

	char[] file_pixels = alloc::new_array(allocator, char, (sz)(row_bytes * height));
	defer alloc::free(allocator, file_pixels);
	for (usz row = 0; row < height; row++)
	{
		char filter = filtered_rows[row * filtered_row_bytes];
		char[] source = filtered_rows[row * filtered_row_bytes + 1 : row_bytes];
		char[] target = file_pixels[row * row_bytes : row_bytes];
		bool has_row_above = row > 0;
		char[] above = has_row_above ? file_pixels[(row - 1) * row_bytes : row_bytes] : {};
		for (usz i = 0; i < row_bytes; i++)
		{
			char left = i >= file_pixel_bytes ? target[i - file_pixel_bytes] : 0;
			char up = has_row_above ? above[i] : 0;
			char up_left = has_row_above && i >= file_pixel_bytes ? above[i - file_pixel_bytes] : 0;
			char predicted;
			switch (filter)
			{
				case 0: predicted = 0;
				case 1: predicted = left;
				case 2: predicted = up;
				case 3: predicted = (char)(((ushort)left + up) / 2);
				case 4: predicted = paeth_predictor(left, up, up_left);
				default: return UNSUPPORTED_PNG~;
			}
			target[i] = source[i] + predicted; // wraps, as Zig's +%
		}
	}
	char[] pixels = alloc::new_array(allocator, char, (sz)((usz)width * height * BYTES_PER_PIXEL));
	usz channel_bytes = (usz)(bit_depth / 8);
	usz channel_count = channels_of_color_type(color_type);
	for (usz pixel = 0; pixel < (usz)width * height; pixel++)
	{
		// each channel's high byte (the only byte at 8 bits; PNG stores 16 bits big-endian)
		char[4] channel_values = { 0, 0, 0, 255 };
		for (usz channel = 0; channel < channel_count; channel++)
		{
			channel_values[channel] = file_pixels[(pixel * channel_count + channel) * channel_bytes];
		}
		char[] rgba = pixels[pixel * BYTES_PER_PIXEL : BYTES_PER_PIXEL];
		switch (color_type)
		{
			case COLOR_TYPE_GREY: rgba[..] = (char[4]){ channel_values[0], channel_values[0], channel_values[0], 255 }[..];
			case COLOR_TYPE_GREY_ALPHA: rgba[..] = (char[4]){ channel_values[0], channel_values[0], channel_values[0], channel_values[1] }[..];
			default: rgba[..] = channel_values[..];
		}
	}
	return { .width = width, .height = height, .pixels = pixels };
}

<* How many channels a pixel of PNG colour type `color_type` has, or 0 for one this reader doesn't take (palette). *>
fn usz channels_of_color_type(char color_type) @local
{
	switch (color_type)
	{
		case COLOR_TYPE_GREY: return 1;
		case COLOR_TYPE_GREY_ALPHA: return 2;
		case COLOR_TYPE_RGB: return 3;
		case COLOR_TYPE_RGBA: return 4;
		default: return 0;
	}
}

<* PNG's Paeth filter: whichever of left, up and up-left is nearest to left + up - up-left. *>
fn char paeth_predictor(char left, char up, char up_left)
{
	short estimate = (short)left + up - up_left;
	short left_distance = abs_short(estimate - left);
	short up_distance = abs_short(estimate - up);
	short up_left_distance = abs_short(estimate - up_left);
	if (left_distance <= up_distance && left_distance <= up_left_distance) return left;
	if (up_distance <= up_left_distance) return up;
	return up_left;
}

fn short abs_short(short value) @local => value < 0 ? -value : value;
