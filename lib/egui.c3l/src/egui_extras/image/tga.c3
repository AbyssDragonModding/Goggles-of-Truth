<*
 A pure C3 TGA (Truevision Targa) decoder (the `image` crate's TGA support used by Rust's
 `ImageCrateLoader`).

 Supports uncompressed and RLE color-mapped (types 1/9), true-color (2/10) and gray (3/11)
 images with 8/15/16/24/32 bits per pixel, and all four origins.
*>
module egui_extras::tga;
import epaint;

<*
 INVALID_TGA: not a TGA file, or truncated.
 UNSUPPORTED_TGA: an image type or pixel depth this decoder does not handle.
*>
excuse INVALID_TGA, UNSUPPORTED_TGA;

<* Largest number of pixels that `decode` accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

fn uint le16(char[] b, sz at) @private @inline => (uint)b[at] | (uint)b[at + 1] << 8;

<*
 Could `bytes` be a TGA file? TGA has no magic number, so this checks that the header is plausible
 (image type, color map and pixel depth). Prefer checking the file extension too.
*>
fn bool is_tga(char[] bytes)
{
	if (bytes.len < 18) return false;
	char cmap_type = bytes[1];
	char type = bytes[2];
	char depth = bytes[16];
	if (cmap_type > 1) return false;
	switch (type)
	{
		case 1:
		case 9:
			if (cmap_type != 1 || depth != 8) return false;
		case 2:
		case 10:
			if (depth != 15 && depth != 16 && depth != 24 && depth != 32) return false;
		case 3:
		case 11:
			if (depth != 8 && depth != 16) return false;
		default:
			return false;
	}
	return le16(bytes, 12) > 0 && le16(bytes, 14) > 0;
}

<* Read one pixel of `depth` bits at `p` as RGBA. *>
fn char[4] read_color(char[] p, uint depth, bool gray, bool alpha_bits) @private
{
	if (gray)
	{
		return depth == 16 ? (char[4]){ p[0], p[0], p[0], p[1] } : (char[4]){ p[0], p[0], p[0], 255 };
	}
	switch (depth)
	{
		case 15:
		case 16:
			uint v = le16(p, 0);
			char r = (char)(((v >> 10) & 31) * 255 / 31);
			char g = (char)(((v >> 5) & 31) * 255 / 31);
			char b = (char)((v & 31) * 255 / 31);
			return { r, g, b, depth == 16 && alpha_bits ? ((v & 0x8000) ? 255 : 0) : 255 };
		case 24:
			return { p[2], p[1], p[0], 255 };
		default:
			return { p[2], p[1], p[0], alpha_bits ? p[3] : 255 };
	}
}

<*
 Decode a TGA file to unmultiplied RGBA bytes (4 per pixel, rows top to bottom).

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole TGA file.`
 @param size_out : `Receives width and height.`
 @return? INVALID_TGA, UNSUPPORTED_TGA
*>
fn char[]? decode_rgba(Allocator allocator, char[] bytes, sz[2]* size_out)
{
	if (bytes.len < 18) return INVALID_TGA~;
	sz id_len = bytes[0];
	char cmap_type = bytes[1];
	char type = bytes[2];
	sz cmap_first = (sz)le16(bytes, 3);
	sz cmap_len = (sz)le16(bytes, 5);
	uint cmap_depth = bytes[7];
	sz w = (sz)le16(bytes, 12);
	sz h = (sz)le16(bytes, 14);
	uint depth = bytes[16];
	char descriptor = bytes[17];
	if (w == 0 || h == 0) return INVALID_TGA~;
	if ((ulong)w * (ulong)h > MAX_PIXELS) return UNSUPPORTED_TGA~;

	bool rle = type >= 9;
	char base = rle ? type - 8 : type;
	bool mapped = base == 1;
	bool gray = base == 3;
	if (base < 1 || base > 3) return UNSUPPORTED_TGA~;
	if (mapped && depth != 8) return UNSUPPORTED_TGA~;
	if (gray && depth != 8 && depth != 16) return UNSUPPORTED_TGA~;
	if (base == 2 && depth != 15 && depth != 16 && depth != 24 && depth != 32) return UNSUPPORTED_TGA~;
	uint alpha_bits = descriptor & 0x0F;

	sz at = 18 + id_len;
	// Color map.
	char[4][256] cmap;
	if (cmap_type == 1)
	{
		sz entry = (sz)((cmap_depth + 7) / 8);
		if (cmap_depth != 15 && cmap_depth != 16 && cmap_depth != 24 && cmap_depth != 32) return UNSUPPORTED_TGA~;
		if (at + entry * cmap_len > bytes.len) return INVALID_TGA~;
		for (sz i = 0; i < cmap_len; i++)
		{
			sz index = cmap_first + i;
			if (index < 256) cmap[index] = read_color(bytes[at + i * entry : entry], cmap_depth, false, cmap_depth == 32 || alpha_bits > 0);
		}
		at += entry * cmap_len;
	}
	else if (mapped)
	{
		return INVALID_TGA~;
	}

	sz bpp = (sz)((depth + 7) / 8);
	sz n = w * h;
	char[] out = alloc::new_array(allocator, char, n * 4);
	defer catch alloc::free(allocator, out.ptr);
	bool right_to_left = (descriptor & 0x10) != 0;
	bool top_to_bottom = (descriptor & 0x20) != 0;
	bool has_alpha = alpha_bits > 0 || (depth == 32 && !mapped);

	sz i = 0;  // pixel index in file order
	while (i < n)
	{
		sz run = 1;
		bool repeat = false;
		if (rle)
		{
			if (at >= bytes.len) break;
			char header = bytes[at++];
			run = (sz)(header & 0x7F) + 1;
			repeat = (header & 0x80) != 0;
		}
		char[4] px;
		for (sz k = 0; k < run && i < n; k++, i++)
		{
			if (k == 0 || !repeat)
			{
				if (at + bpp > bytes.len) return INVALID_TGA~;
				px = mapped ? cmap[bytes[at]] : read_color(bytes[at : bpp], depth, gray, has_alpha);
				at += bpp;
			}
			sz fx = i % w;
			sz fy = i / w;
			sz x = right_to_left ? w - 1 - fx : fx;
			sz y = top_to_bottom ? fy : h - 1 - fy;
			out[(y * w + x) * 4 : 4] = px[..];
		}
	}
	if (i < n) return INVALID_TGA~;
	*size_out = { w, h };
	return out;
}

<*
 Decode a TGA file to egui's premultiplied `ColorImage`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole TGA file.`
 @return? INVALID_TGA, UNSUPPORTED_TGA
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes)
{
	sz[2] size;
	char[] rgba = decode_rgba(mem, bytes, &size)!;
	defer alloc::free(mem, rgba.ptr);
	return color_image::from_rgba_unmultiplied(allocator, size, rgba)!!;
}
