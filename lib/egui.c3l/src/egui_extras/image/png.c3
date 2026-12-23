<*
 A pure C3 PNG decoder (no C libraries, also works on wasm32).

 Supports all colour types, bit depths 1/2/4/8/16, Adam7 interlacing, all scanline filters
 and `tRNS` transparency. Chunk CRCs and the zlib Adler-32 checksum are verified.
 Gamma and colour profile chunks are ignored (the data is taken to be sRGB).
*>
module egui_extras::png;
import std::compression::deflate, std::hash::crc32, std::hash::adler32;
import epaint;

<*
 INVALID_PNG: not a PNG, or its chunk structure or header is broken.
 UNSUPPORTED_PNG: a feature or size this decoder does not handle.
 CORRUPT_DATA: a checksum mismatch or damaged pixel data.
*>
excuse INVALID_PNG, UNSUPPORTED_PNG, CORRUPT_DATA;

<* Largest number of pixels that `decode` accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* A decoded image: 8-bit RGBA with separate (unmultiplied) alpha, row-major. *>
struct RgbaImage
{
	sz[2] size;    // width, height
	char[] pixels; // 4 bytes per pixel
}

<* Release the pixels with the allocator that created them. *>
fn void RgbaImage.free(&self, Allocator allocator) { alloc::free(allocator, self.pixels.ptr); self.pixels = {}; }

<* Does `bytes` start with the PNG signature? *>
fn bool is_png(char[] bytes)
	=> bytes.len >= 8 && bytes[0] == 0x89 && bytes[1] == 'P' && bytes[2] == 'N' && bytes[3] == 'G'
		&& bytes[4] == '\r' && bytes[5] == '\n' && bytes[6] == 0x1A && bytes[7] == '\n';

<* The parts of the header and the ancillary chunks needed to read pixels. *>
struct Header @private
{
	uint width;
	uint height;
	uint depth;
	uint color_type;
	bool interlaced;
	uint channels;
	char[] palette;      // RGB triples
	char[] transparency; // contents of tRNS
}

fn uint be32(char[] b, sz at) @private @inline
	=> (uint)b[at] << 24 | (uint)b[at + 1] << 16 | (uint)b[at + 2] << 8 | (uint)b[at + 3];

<*
 The header fields of an `IHDR` chunk (palette and transparency are left empty).
 @return? INVALID_PNG, UNSUPPORTED_PNG
*>
fn Header? read_header(char[] data) @private
{
	if (data.len != 13) return INVALID_PNG~;
	Header h;
	h.width = be32(data, 0);
	h.height = be32(data, 4);
	h.depth = data[8];
	h.color_type = data[9];
	if (h.width == 0 || h.height == 0) return INVALID_PNG~;
	if (data[10] != 0 || data[11] != 0 || data[12] > 1) return UNSUPPORTED_PNG~;
	h.interlaced = data[12] == 1;
	uint d = h.depth;
	bool pow = d == 1 || d == 2 || d == 4 || d == 8 || d == 16;
	switch (h.color_type)
	{
		case 0: h.channels = 1; if (!pow) return UNSUPPORTED_PNG~;
		case 2: h.channels = 3; if (d != 8 && d != 16) return UNSUPPORTED_PNG~;
		case 3: h.channels = 1; if (!pow || d == 16) return UNSUPPORTED_PNG~;
		case 4: h.channels = 2; if (d != 8 && d != 16) return UNSUPPORTED_PNG~;
		case 6: h.channels = 4; if (d != 8 && d != 16) return UNSUPPORTED_PNG~;
		default: return UNSUPPORTED_PNG~;
	}
	if (h.width > 65535 || h.height > 65535 || (ulong)h.width * h.height > MAX_PIXELS) return UNSUPPORTED_PNG~;
	return h;
}

// Adam7 pass origins and steps.
const uint[7] PASS_X @private = { 0, 4, 0, 2, 0, 1, 0 };
const uint[7] PASS_Y @private = { 0, 0, 4, 0, 2, 0, 1 };
const uint[7] PASS_DX @private = { 8, 8, 4, 4, 2, 2, 1 };
const uint[7] PASS_DY @private = { 8, 8, 8, 4, 4, 2, 2 };

<* Origin, step and size in pixels of one Adam7 pass (the whole image when not interlaced). *>
struct Pass @private
{
	uint x0, y0;  // first pixel
	uint dx, dy;  // distance between pixels
	uint w, ht;   // size of the pass
}

fn Pass pass_info(Header* h, int pass) @private
{
	Pass p = { 0, 0, 1, 1, 0, 0 };
	if (h.interlaced) p = { PASS_X[pass], PASS_Y[pass], PASS_DX[pass], PASS_DY[pass], 0, 0 };
	p.w = h.width > p.x0 ? (h.width - p.x0 + p.dx - 1) / p.dx : 0;
	p.ht = h.height > p.y0 ? (h.height - p.y0 + p.dy - 1) / p.dy : 0;
	return p;
}

fn sz row_bytes(Header* h, uint w) @private
	=> (sz)(((ulong)w * h.channels * h.depth + 7) / 8);

fn void? unfilter(char filter, char[] row, char[] prev, sz bpp) @private
{
	if (filter > 4) return CORRUPT_DATA~;
	for (sz i = 0; i < row.len; i++)
	{
		int a = i >= bpp ? row[i - bpp] : 0;
		int b = prev.len ? prev[i] : 0;
		int c = prev.len && i >= bpp ? prev[i - bpp] : 0;
		int add = 0;
		switch (filter)
		{
			case 1: add = a;
			case 2: add = b;
			case 3: add = (a + b) / 2;
			case 4:
				int p = a + b - c;
				int pa = p > a ? p - a : a - p;
				int pb = p > b ? p - b : b - p;
				int pc = p > c ? p - c : c - p;
				add = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c);
			default: break;
		}
		row[i] = (char)((row[i] + add) & 0xFF);
	}
}

// The `i`th sample of a scanline, at the file's bit depth.
fn uint sample(Header* h, char[] row, sz i) @private @inline
{
	switch (h.depth)
	{
		case 8: return row[i];
		case 16: return (uint)row[i * 2] << 8 | row[i * 2 + 1];
		default:
			uint bit = (uint)i * h.depth;
			return ((uint)row[bit / 8] >> (8 - h.depth - bit % 8)) & ((1u << h.depth) - 1);
	}
}

// Scale a sample to 8 bits.
fn char to8(Header* h, uint v) @private @inline
{
	switch (h.depth)
	{
		case 8: return (char)v;
		case 16: return (char)((v + 128) / 257);
		default: return (char)(v * (255 / ((1u << h.depth) - 1)));
	}
}

fn void? write_pixel(Header* h, char[] row, sz x, char[] out) @private
{
	char[] t = h.transparency;
	switch (h.color_type)
	{
		case 0:
			uint v = sample(h, row, x);
			out[0] = out[1] = out[2] = to8(h, v);
			out[3] = t.len >= 2 && v == ((uint)t[0] << 8 | t[1]) ? (char)0 : (char)255;
		case 2:
			uint r = sample(h, row, x * 3);
			uint g = sample(h, row, x * 3 + 1);
			uint b = sample(h, row, x * 3 + 2);
			out[0] = to8(h, r); out[1] = to8(h, g); out[2] = to8(h, b);
			bool clear = t.len >= 6 && r == ((uint)t[0] << 8 | t[1]) && g == ((uint)t[2] << 8 | t[3])
				&& b == ((uint)t[4] << 8 | t[5]);
			out[3] = clear ? (char)0 : (char)255;
		case 3:
			sz v = (sz)sample(h, row, x);
			if (v * 3 + 3 > h.palette.len) return CORRUPT_DATA~;
			out[0] = h.palette[v * 3]; out[1] = h.palette[v * 3 + 1]; out[2] = h.palette[v * 3 + 2];
			out[3] = v < t.len ? t[v] : (char)255;
		case 4:
			out[0] = out[1] = out[2] = to8(h, sample(h, row, x * 2));
			out[3] = to8(h, sample(h, row, x * 2 + 1));
		default:
			for (sz c = 0; c < 4; c++) out[c] = to8(h, sample(h, row, x * 4 + c));
	}
}

<*
 Decode a PNG file to unmultiplied RGBA8.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole PNG file.`
 @return? INVALID_PNG, UNSUPPORTED_PNG, CORRUPT_DATA
*>
fn RgbaImage? decode_rgba(Allocator allocator, char[] bytes)
{
	if (!is_png(bytes)) return INVALID_PNG~;

	Header h;
	bool has_header;
	bool has_end;
	char[] idat_buf = alloc::alloc_array(mem, char, bytes.len);
	defer alloc::free(mem, idat_buf.ptr);
	sz idat_len = 0;

	sz pos = 8;
	while (!has_end)
	{
		if (bytes.len - pos < 12) return INVALID_PNG~;
		uint len = be32(bytes, pos);
		if ((ulong)len > (ulong)(bytes.len - pos - 12)) return INVALID_PNG~;
		char[] type = bytes[pos + 4 : 4];
		char[] data = bytes[pos + 8 : (sz)len];
		if (crc32::hash(bytes[pos + 4 : (sz)len + 4]) != be32(bytes, pos + 8 + (sz)len)) return CORRUPT_DATA~;
		pos += (sz)len + 12;

		String name = (String)type;
		if (!has_header && name != "IHDR") return INVALID_PNG~;
		switch (name)
		{
			case "IHDR":
				if (has_header) return INVALID_PNG~;
				h = read_header(data)!;
				has_header = true;
			case "PLTE":
				if (data.len == 0 || data.len % 3 != 0 || data.len > 768) return INVALID_PNG~;
				h.palette = data;
			case "tRNS":
				h.transparency = data;
			case "IDAT":
				idat_buf[idat_len : data.len] = data[..];
				idat_len += data.len;
			case "IEND":
				has_end = true;
			default:
				// An upper case first letter marks a chunk that may not be skipped.
				if (!(type[0] & 0x20)) return UNSUPPORTED_PNG~;
		}
	}
	if (h.color_type == 3 && !h.palette.len) return INVALID_PNG~;

	// zlib: 2 byte header, deflate stream, Adler-32.
	char[] idat = idat_buf[:idat_len];
	if (idat.len < 6) return INVALID_PNG~;
	if ((idat[0] & 0x0F) != 8 || ((uint)idat[0] * 256 + idat[1]) % 31 != 0 || (idat[1] & 0x20)) return CORRUPT_DATA~;

	int passes = h.interlaced ? 7 : 1;
	ulong expected = 0;
	for (int p = 0; p < passes; p++)
	{
		Pass pass = pass_info(&h, p);
		if (pass.w && pass.ht) expected += (ulong)pass.ht * (1 + (ulong)row_bytes(&h, pass.w));
	}
	if (expected > (ulong)int::max) return UNSUPPORTED_PNG~;

	char[]? inflated = deflate::decompress(mem, idat[2 : idat.len - 6]);
	if (catch inflated) return CORRUPT_DATA~;
	char[] raw = inflated;
	defer alloc::free(mem, raw.ptr);
	if ((ulong)raw.len < expected) return CORRUPT_DATA~;
	if (adler32::hash(raw) != be32(idat, idat.len - 4)) return CORRUPT_DATA~;

	sz width = (sz)h.width;
	char[] pixels = alloc::alloc_array(allocator, char, width * (sz)h.height * 4);
	defer catch alloc::free(allocator, pixels.ptr);

	sz bpp = (sz)((h.channels * h.depth + 7) / 8);
	sz offset = 0;
	for (int p = 0; p < passes; p++)
	{
		Pass pass = pass_info(&h, p);
		if (!pass.w || !pass.ht) continue;
		sz stride = row_bytes(&h, pass.w);
		char[] prev = {};
		for (uint y = 0; y < pass.ht; y++)
		{
			char filter = raw[offset];
			char[] row = raw[offset + 1 : stride];
			offset += stride + 1;
			unfilter(filter, row, prev, bpp)!;
			prev = row;
			sz base = (sz)(pass.y0 + y * pass.dy) * width;
			for (uint x = 0; x < pass.w; x++)
			{
				write_pixel(&h, row, (sz)x, pixels[(base + (sz)(pass.x0 + x * pass.dx)) * 4 : 4])!;
			}
		}
	}
	return { { width, (sz)h.height }, pixels };
}

<*
 Decode a PNG file to egui's premultiplied `ColorImage`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole PNG file.`
 @return? INVALID_PNG, UNSUPPORTED_PNG, CORRUPT_DATA
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes)
{
	RgbaImage rgba = decode_rgba(mem, bytes)!;
	defer rgba.free(mem);
	return color_image::from_rgba_unmultiplied(allocator, rgba.size, rgba.pixels)!!;
}
