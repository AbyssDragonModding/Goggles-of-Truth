<*
 A pure C3 GIF decoder (Rust's `GifLoader` uses the `image` crate's GIF decoder).

 Decodes GIF87a/GIF89a with global and local color tables, interlacing, transparency and the
 frame disposal methods; every frame is composed onto the full canvas, as the `image` crate's
 `AnimationDecoder::into_frames` does.
*>
module egui_extras::gif;
import epaint, std::collections::list, std::math;

<*
 INVALID_GIF: not a GIF file, or its block structure is broken.
 CORRUPT_DATA: damaged LZW image data.
 UNSUPPORTED_GIF: too large.
*>
excuse INVALID_GIF, CORRUPT_DATA, UNSUPPORTED_GIF;

<* Largest canvas (in pixels) that the decoder accepts. *>
const ulong MAX_PIXELS = 1UL << 26;

<* Does `bytes` start with `GIF87a` or `GIF89a`? Rust: `egui::has_gif_magic_header`. *>
fn bool is_gif(char[] bytes)
	=> bytes.len >= 6 && bytes[0] == 'G' && bytes[1] == 'I' && bytes[2] == 'F' && bytes[3] == '8'
		&& (bytes[4] == '7' || bytes[4] == '9') && bytes[5] == 'a';

<* A composed frame of an animation. *>
struct GifFrame
{
	char[] rgba;    // unmultiplied RGBA of the whole canvas, rows top to bottom
	uint delay_ms;  // how long the frame is shown
}

fn uint le16(char[] b, sz at) @private @inline => (uint)b[at] | (uint)b[at + 1] << 8;

<* Read the data sub-blocks starting at `*at` into one buffer (of `tmem`); `*at` ends after the terminator. *>
fn char[]? read_sub_blocks(char[] bytes, sz* at) @private
{
	DString buf;
	buf.init(tmem);
	while (true)
	{
		if (*at >= bytes.len) return INVALID_GIF~;
		sz n = bytes[(*at)++];
		if (n == 0) break;
		if (*at + n > bytes.len) return INVALID_GIF~;
		buf.append((String)bytes[*at : n]);
		*at += n;
	}
	return (char[])buf.str_view();
}

fn void skip_sub_blocks(char[] bytes, sz* at) @private
{
	while (*at < bytes.len)
	{
		sz n = bytes[(*at)++];
		if (n == 0) return;
		*at += n;
	}
}

<* LZW-decode `data` into `out` (one color index per pixel); returns the number of indices written. *>
fn sz? lzw_decode(char[] data, uint min_code_size, char[] out) @private
{
	if (min_code_size < 1 || min_code_size > 11) return CORRUPT_DATA~;
	if (min_code_size == 1) min_code_size = 2;  // some writers do this for 2-color images
	uint clear = 1u << min_code_size;
	uint eoi = clear + 1;
	ushort[4096] prefix;
	char[4096] suffix;
	char[4096] first;
	char[4097] stack;
	for (uint i = 0; i < clear; i++) { prefix[i] = 0xFFFF; suffix[i] = (char)i; first[i] = (char)i; }
	uint code_size = min_code_size + 1;
	uint next = eoi + 1;
	int prev = -1;
	sz written = 0;
	ulong bits = 0;
	uint nbits = 0;
	sz pos = 0;
	while (written < out.len)
	{
		while (nbits < code_size && pos < data.len)
		{
			bits |= (ulong)data[pos++] << nbits;
			nbits += 8;
		}
		if (nbits < code_size) break;  // out of data
		uint code = (uint)(bits & (ulong)((1u << code_size) - 1));
		bits >>= code_size;
		nbits -= code_size;

		if (code == clear)
		{
			code_size = min_code_size + 1;
			next = eoi + 1;
			prev = -1;
			continue;
		}
		if (code == eoi) break;

		uint c = code;
		sz sp = 0;
		if (prev < 0)
		{
			if (code >= clear) return CORRUPT_DATA~;
			out[written++] = (char)code;
			prev = (int)code;
			continue;
		}
		char first_char;
		if (code < next)
		{
			first_char = first[code];
		}
		else if (code == next)
		{
			first_char = first[prev];
			stack[sp++] = first_char;  // KwKwK: the string of prev plus its first char
			c = (uint)prev;
		}
		else
		{
			return CORRUPT_DATA~;
		}
		while (c >= clear)
		{
			if (sp >= 4096) return CORRUPT_DATA~;
			stack[sp++] = suffix[c];
			c = prefix[c];
		}
		stack[sp++] = (char)c;
		while (sp > 0 && written < out.len) out[written++] = stack[--sp];

		if (next < 4096)
		{
			prefix[next] = (ushort)prev;
			suffix[next] = first_char;
			first[next] = first[prev];
			next++;
			if (next == 1u << code_size && code_size < 12) code_size++;
		}
		prev = (int)code;
	}
	return written;
}

<*
 Decode up to `max_frames` frames of a GIF, each composed onto the full canvas.
 The frames (and their pixels) are allocated with `allocator`; free them with `free_frames`.

 @param allocator : `Allocator of the frames.`
 @param bytes : `The whole GIF file.`
 @param size_out : `Receives the canvas width and height.`
 @param max_frames : `Stop after this many frames.`
 @return? INVALID_GIF, CORRUPT_DATA, UNSUPPORTED_GIF
*>
fn GifFrame[]? decode_frames(Allocator allocator, char[] bytes, sz[2]* size_out, sz max_frames = sz::max)
{
	if (!is_gif(bytes) || bytes.len < 13) return INVALID_GIF~;
	sz w = (sz)le16(bytes, 6);
	sz h = (sz)le16(bytes, 8);
	char flags = bytes[10];
	if (w == 0 || h == 0) return INVALID_GIF~;
	if ((ulong)w * (ulong)h > MAX_PIXELS) return UNSUPPORTED_GIF~;
	sz at = 13;
	char[] global_table;
	if (flags & 0x80)
	{
		sz n = 3 * ((sz)1 << ((flags & 7) + 1));
		if (at + n > bytes.len) return INVALID_GIF~;
		global_table = bytes[at : n];
		at += n;
	}

	List{GifFrame} frames;
	frames.init(allocator);
	defer catch
	{
		foreach (f : frames) alloc::free(allocator, f.rgba.ptr);
		frames.free();
	}
	@pool()
	{
		char[] canvas = alloc::new_array(tmem, char, w * h * 4);
		char[] previous = alloc::new_array(tmem, char, w * h * 4);
		// Graphic control extension of the next image.
		uint delay_ms = 0;
		int transparent = -1;
		uint disposal = 0;
		while (frames.len() < max_frames)
		{
			if (at >= bytes.len) break;  // tolerate a missing trailer
			char block = bytes[at++];
			if (block == 0x3B) break;  // trailer
			if (block == 0x21)
			{
				if (at >= bytes.len) return INVALID_GIF~;
				char label = bytes[at++];
				if (label == 0xF9 && at + 5 <= bytes.len && bytes[at] >= 4)
				{
					char gflags = bytes[at + 1];
					delay_ms = le16(bytes, at + 2) * 10;
					transparent = (gflags & 1) ? (int)bytes[at + 4] : -1;
					disposal = (gflags >> 2) & 7;
				}
				skip_sub_blocks(bytes, &at);
				continue;
			}
			if (block != 0x2C) return INVALID_GIF~;
			if (at + 9 > bytes.len) return INVALID_GIF~;
			sz fx = (sz)le16(bytes, at);
			sz fy = (sz)le16(bytes, at + 2);
			sz fw = (sz)le16(bytes, at + 4);
			sz fh = (sz)le16(bytes, at + 6);
			char iflags = bytes[at + 8];
			at += 9;
			char[] table = global_table;
			if (iflags & 0x80)
			{
				sz n = 3 * ((sz)1 << ((iflags & 7) + 1));
				if (at + n > bytes.len) return INVALID_GIF~;
				table = bytes[at : n];
				at += n;
			}
			bool interlaced = (iflags & 0x40) != 0;
			if (at >= bytes.len) return INVALID_GIF~;
			uint min_code_size = bytes[at++];
			char[] data = read_sub_blocks(bytes, &at)!;
			if ((ulong)fw * (ulong)fh > MAX_PIXELS) return UNSUPPORTED_GIF~;
			char[] indices = alloc::new_array(tmem, char, math::max(fw * fh, (sz)1));
			sz got = lzw_decode(data, min_code_size, indices[:fw * fh])!;
			(void)got;  // missing pixels stay index 0 (as decoders commonly do)

			if (disposal == 3) previous[..] = canvas[..];
			// Draw the frame.
			for (sz row = 0; row < fh; row++)
			{
				sz y = interlaced ? interlaced_row(row, fh) : row;
				sz cy = fy + y;
				if (cy >= h) continue;
				for (sz x = 0; x < fw; x++)
				{
					sz cx = fx + x;
					if (cx >= w) continue;
					sz index = indices[row * fw + x];
					if ((int)index == transparent) continue;
					sz o = (cy * w + cx) * 4;
					if (index * 3 + 2 < table.len)
					{
						canvas[o] = table[index * 3];
						canvas[o + 1] = table[index * 3 + 1];
						canvas[o + 2] = table[index * 3 + 2];
						canvas[o + 3] = 255;
					}
				}
			}
			frames.push({ (char[])((String)canvas).copy(allocator), delay_ms });

			// Dispose of the frame before the next one.
			switch (disposal)
			{
				case 2:  // restore to background (transparent)
					for (sz y = fy; y < math::min(fy + fh, h); y++)
					{
						for (sz x = fx; x < math::min(fx + fw, w); x++) canvas[(y * w + x) * 4 : 4] = 0;
					}
				case 3:  // restore to previous
					canvas[..] = previous[..];
				default:
					break;
			}
			delay_ms = 0;
			transparent = -1;
			disposal = 0;
		}
	};
	if (frames.len() == 0) return INVALID_GIF~;
	*size_out = { w, h };
	return frames.array_view();
}

<* The row of the image stored at `row` of interlaced data. *>
fn sz interlaced_row(sz row, sz h) @private
{
	sz pass1 = (h + 7) / 8;
	if (row < pass1) return row * 8;
	row -= pass1;
	sz pass2 = (h + 3) / 8;
	if (row < pass2) return row * 8 + 4;
	row -= pass2;
	sz pass3 = (h + 1) / 4;
	if (row < pass3) return row * 4 + 2;
	row -= pass3;
	return row * 2 + 1;
}

<* Free frames returned by `decode_frames`. *>
fn void free_frames(Allocator allocator, GifFrame[] frames)
{
	foreach (f : frames) alloc::free(allocator, f.rgba.ptr);
	alloc::free(allocator, frames.ptr);
}

<*
 Decode frame `frame_index` (composed) of a GIF to egui's premultiplied `ColorImage`.
 An index past the last frame wraps around, as in Rust's `AnimatedImage::get_image`.

 @param allocator : `Allocator of the returned pixels.`
 @param bytes : `The whole GIF file.`
 @return? INVALID_GIF, CORRUPT_DATA, UNSUPPORTED_GIF
*>
fn epaint::ColorImage? decode(Allocator allocator, char[] bytes, sz frame_index = 0)
{
	sz[2] size;
	GifFrame[] frames = decode_frames(mem, bytes, &size)!;
	defer free_frames(mem, frames);
	return color_image::from_rgba_unmultiplied(allocator, size, frames[frame_index % frames.len].rgba)!!;
}
