<*
 A pure C3 BMP decoder (the `image` crate's BMP support used by Rust's `ImageCrateLoader`).

 Supports the BITMAPCOREHEADER (OS/2) and BITMAPINFOHEADER..V5 headers, 1/4/8-bit palettes,
 16/24/32-bit pixels with `BI_RGB` or `BI_BITFIELDS` masks, RLE8/RLE4 compression and both
 bottom-up and top-down rows. 32-bit images use their alpha only when a mask says so.
*>
module egui_extras::bmp;
import epaint;

<*
 INVALID_BMP: not a BMP file, or its header is broken.
 UNSUPPORTED_BMP: a compression or size this decoder does not handle (e.g. embedded JPEG/PNG).
*>
excuse INVALID_BMP, UNSUPPORTED_BMP;

<* Largest number of pixels that `decode` accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* Does `bytes` start with the BMP signature `BM`? *>
fn bool is_bmp(char[] bytes) => bytes.len >= 26 && bytes[0] == 'B' && bytes[1] == 'M';

fn uint le16(char[] b, sz at) @private @inline => (uint)b[at] | (uint)b[at + 1] << 8;
fn uint le32(char[] b, sz at) @private @inline => le16(b, at) | le16(b, at + 2) << 16;

<* The bit shift and width of a channel mask. *>
struct Mask @private
{
	uint mask;
	uint shift;
	uint bits;
}

fn Mask mask_of(uint m) @private
{
	Mask r = { .mask = m };
	if (m == 0) return r;
	while (((m >> r.shift) & 1) == 0) r.shift++;
	while (r.shift + r.bits < 32 && ((m >> (r.shift + r.bits)) & 1) != 0) r.bits++;
	return r;
}

<* The channel of pixel `v`, scaled to 8 bits; `fallback` without a mask (internal). *>
fn char Mask.extract(self, uint v, char fallback)
{
	if (self.mask == 0) return fallback;
	uint x = (v & self.mask) >> self.shift;
	if (self.bits >= 8) return (char)(x >> (self.bits - 8));
	uint max = (1u << self.bits) - 1;
	return (char)((x * 255 + max / 2) / max);
}

<*
 Decode a BMP file to unmultiplied RGBA bytes (4 per pixel, rows top to bottom).

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole BMP file.`
 @param size_out : `Receives width and height.`
 @return? INVALID_BMP, UNSUPPORTED_BMP
*>
fn char[]? decode_rgba(Allocator allocator, char[] bytes, sz[2]* size_out)
{
	if (!is_bmp(bytes)) return INVALID_BMP~;
	sz data_offset = (sz)le32(bytes, 10);
	uint header_size = le32(bytes, 14);
	if (14 + (sz)header_size > bytes.len || header_size < 12) return INVALID_BMP~;

	long width;
	long height;
	uint bpp;
	uint compression = 0;
	uint colors_used = 0;
	sz palette_entry = 4;
	if (header_size == 12)
	{
		// OS/2 BITMAPCOREHEADER
		width = le16(bytes, 18);
		height = (short)le16(bytes, 20);
		bpp = le16(bytes, 24);
		palette_entry = 3;
	}
	else
	{
		if (header_size < 40) return INVALID_BMP~;
		width = (int)le32(bytes, 18);
		height = (int)le32(bytes, 22);
		bpp = le16(bytes, 28);
		compression = le32(bytes, 30);
		colors_used = le32(bytes, 46);
	}
	bool top_down = height < 0;
	if (top_down) height = -height;
	if (width <= 0 || height <= 0) return INVALID_BMP~;
	if ((ulong)width * (ulong)height > MAX_PIXELS) return UNSUPPORTED_BMP~;

	// Channel masks.
	Mask r_mask;
	Mask g_mask;
	Mask b_mask;
	Mask a_mask;
	switch (compression)
	{
		case 0: // BI_RGB
			if (bpp == 16)
			{
				r_mask = mask_of(0x7C00); g_mask = mask_of(0x03E0); b_mask = mask_of(0x001F);
			}
			else if (bpp == 32)
			{
				r_mask = mask_of(0x00FF0000); g_mask = mask_of(0x0000FF00); b_mask = mask_of(0x000000FF);
			}
		case 3: // BI_BITFIELDS
		case 6: // BI_ALPHABITFIELDS
			if (bpp != 16 && bpp != 32) return INVALID_BMP~;
			sz at = 14 + 40;
			if (header_size == 40)
			{
				// The masks follow the header.
				if (at + (compression == 6 ? 16 : 12) > bytes.len) return INVALID_BMP~;
			}
			else if (header_size < 52)
			{
				return INVALID_BMP~;
			}
			r_mask = mask_of(le32(bytes, at));
			g_mask = mask_of(le32(bytes, at + 4));
			b_mask = mask_of(le32(bytes, at + 8));
			if ((header_size >= 56 || compression == 6) && at + 16 <= bytes.len) a_mask = mask_of(le32(bytes, at + 12));
		case 1: // BI_RLE8
			if (bpp != 8) return INVALID_BMP~;
		case 2: // BI_RLE4
			if (bpp != 4) return INVALID_BMP~;
		default:
			return UNSUPPORTED_BMP~;  // BI_JPEG, BI_PNG, ...
	}
	if (header_size >= 56 && compression == 0 && bpp == 32)
	{
		// A V4/V5 header carries an alpha mask even for BI_RGB.
		uint am = le32(bytes, 14 + 52);
		if (am) a_mask = mask_of(am);
	}

	// Palette.
	char[4][256] palette;
	uint palette_len = 0;
	if (bpp <= 8)
	{
		palette_len = colors_used ? colors_used : 1u << bpp;
		if (palette_len > 256) return INVALID_BMP~;
		sz at = 14 + (sz)header_size + (compression == 3 && header_size == 40 ? 12 : 0);
		for (uint i = 0; i < palette_len; i++)
		{
			sz p = at + (sz)i * palette_entry;
			if (p + 3 > bytes.len) return INVALID_BMP~;
			palette[i] = { bytes[p + 2], bytes[p + 1], bytes[p], 255 };
		}
	}
	else if (bpp != 16 && bpp != 24 && bpp != 32)
	{
		return UNSUPPORTED_BMP~;
	}

	sz w = (sz)width;
	sz h = (sz)height;
	char[] out = alloc::new_array(allocator, char, w * h * 4);
	defer catch alloc::free(allocator, out.ptr);
	char[] data = data_offset < bytes.len ? bytes[data_offset..] : (char[]){};

	if (compression == 1 || compression == 2)
	{
		decode_rle(data, out, w, h, top_down, compression == 2, &palette);
	}
	else
	{
		sz stride = ((w * (sz)bpp + 31) / 32) * 4;
		if (data.len < stride * (h - 1) + (w * (sz)bpp + 7) / 8) return INVALID_BMP~;
		bool any_alpha = false;
		for (sz y = 0; y < h; y++)
		{
			char[] row = data[stride * y : (w * (sz)bpp + 7) / 8];
			sz oy = top_down ? y : h - 1 - y;
			char[] dst = out[oy * w * 4 : w * 4];
			for (sz x = 0; x < w; x++)
			{
				char[4] px;
				switch (bpp)
				{
					case 1: px = palette[(row[x / 8] >> (7 - x % 8)) & 1];
					case 4: px = palette[(row[x / 2] >> (x % 2 == 0 ? 4 : 0)) & 0xF];
					case 8: px = palette[row[x]];
					case 24: px = { row[x * 3 + 2], row[x * 3 + 1], row[x * 3], 255 };
					case 16:
						uint v = le16(row, x * 2);
						px = { r_mask.extract(v, 0), g_mask.extract(v, 0), b_mask.extract(v, 0), a_mask.extract(v, 255) };
					default:
						uint v = le32(row, x * 4);
						px = { r_mask.extract(v, 0), g_mask.extract(v, 0), b_mask.extract(v, 0), a_mask.extract(v, 255) };
				}
				if (px[3] != 0) any_alpha = true;
				dst[x * 4 : 4] = px[..];
			}
		}
		// A mask that is all zero means "no alpha" in practice (many writers set it carelessly).
		if (a_mask.mask != 0 && !any_alpha)
		{
			for (sz i = 3; i < out.len; i += 4) out[i] = 255;
		}
	}
	*size_out = { w, h };
	return out;
}

fn void decode_rle(char[] data, char[] out, sz w, sz h, bool top_down, bool rle4, char[4][256]* palette) @private
{
	sz x = 0;
	sz y = 0;  // bmp row (0 = bottom unless top_down)
	sz i = 0;
	while (i + 1 < data.len && y < h)
	{
		char count = data[i];
		char value = data[i + 1];
		i += 2;
		if (count > 0)
		{
			for (int k = 0; k < count; k++)
			{
				char index = rle4 ? (k % 2 == 0 ? value >> 4 : value & 0xF) : value;
				put_rle(out, w, h, x, y, top_down, (*palette)[index]);
				x++;
			}
			continue;
		}
		switch (value)
		{
			case 0: x = 0; y++;            // end of line
			case 1: return;                // end of bitmap
			case 2:                        // delta
				if (i + 1 >= data.len) return;
				x += data[i];
				y += data[i + 1];
				i += 2;
			default:                       // absolute run of `value` pixels
				sz n = value;
				sz bytes_used = rle4 ? (n + 1) / 2 : n;
				for (sz k = 0; k < n; k++)
				{
					sz bi = i + (rle4 ? k / 2 : k);
					if (bi >= data.len) return;
					char index = rle4 ? (k % 2 == 0 ? data[bi] >> 4 : data[bi] & 0xF) : data[bi];
					put_rle(out, w, h, x, y, top_down, (*palette)[index]);
					x++;
				}
				i += bytes_used + (bytes_used % 2);  // word aligned
		}
	}
}

fn void put_rle(char[] out, sz w, sz h, sz x, sz y, bool top_down, char[4] px) @private @inline
{
	if (x >= w || y >= h) return;
	sz oy = top_down ? y : h - 1 - y;
	out[(oy * w + x) * 4 : 4] = px[..];
}

<*
 Decode a BMP file to egui's premultiplied `ColorImage`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole BMP file.`
 @return? INVALID_BMP, UNSUPPORTED_BMP
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes)
{
	sz[2] size;
	char[] rgba = decode_rgba(mem, bytes, &size)!;
	defer alloc::free(mem, rgba.ptr);
	return color_image::from_rgba_unmultiplied(allocator, size, rgba)!!;
}
