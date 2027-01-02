<*
 PNG reading and writing of `RgbaImage`s for snapshot tests (Rust uses the `image` crate:
 `RgbaImage::save` and `image::open`).

 Encoding writes 8-bit RGBA, non-interlaced, with the per-row adaptive filter heuristic (the filter with the
 smallest sum of absolute values), zlib compressed with `std::compression::deflate`. The output only depends
 on the pixels, so it is byte-identical on every platform. Decoding uses `egui_extras::png`.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::collections::list, std::math @norecurse, std::compression::deflate, std::hash::crc32, std::hash::adler32;
import egui_extras::png;

<* The 8 byte PNG signature. *>
const char[8] PNG_SIGNATURE @private = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };

<* Append a big-endian `uint`. *>
fn void put_be32(List{char}* out, uint v) @private
{
	out.push((char)(v >> 24));
	out.push((char)(v >> 16));
	out.push((char)(v >> 8));
	out.push((char)v);
}

<* Append a chunk: length, type, data, CRC-32 of type and data. *>
fn void put_chunk(List{char}* out, String type, char[] data) @private
{
	put_be32(out, (uint)data.len);
	Crc32 crc;
	crc.init();
	crc.update(type);
	crc.update(data);
	foreach (c : type) out.push(c);
	foreach (c : data) out.push(c);
	put_be32(out, crc.final());
}

<* The Paeth predictor of the PNG spec. *>
fn char paeth(char a, char b, char c) @private @inline
{
	int p = (int)a + (int)b - (int)c;
	int pa = math::abs(p - (int)a);
	int pb = math::abs(p - (int)b);
	int pc = math::abs(p - (int)c);
	if (pa <= pb && pa <= pc) return a;
	if (pb <= pc) return b;
	return c;
}

<* Filter one row with filter type `filter` into `out` (`prev` is all zeros for the first row). *>
fn void filter_row(char filter, char[] row, char[] prev, char[] out) @private
{
	const sz BPP = 4;
	for (sz i = 0; i < row.len; i++)
	{
		char left = i >= BPP ? row[i - BPP] : 0;
		char up = prev[i];
		char up_left = i >= BPP ? prev[i - BPP] : 0;
		switch (filter)
		{
			case 0: out[i] = row[i];
			case 1: out[i] = row[i] - left;
			case 2: out[i] = row[i] - up;
			case 3: out[i] = row[i] - (char)(((int)left + (int)up) / 2);
			default: out[i] = row[i] - paeth(left, up, up_left);
		}
	}
}

<*
 The zlib stream of the filtered rows of the `w` x `h` rectangle at (`x`, `y`) of an 8-bit RGBA image `width` pixels
 wide (the payload of `IDAT`, or of `fdAT` after its sequence number), allocated with `allocator`.

 @require w > 0 && h > 0 : "the rectangle can not be empty"
 @require x + w <= width && (sz)(y + h) * width * 4 <= pixels.len : "the rectangle must be inside the image"
*>
fn char[] encode_rgba_zlib(Allocator allocator, char[] pixels, uint width, uint x, uint y, uint w, uint h) @private
{
	@pool()
	{
		sz src_stride = (sz)width * 4;
		sz stride = (sz)w * 4;
		char[] raw = alloc::alloc_array(tmem, char, (stride + 1) * h);
		char[] zeros = alloc::new_array(tmem, char, stride);
		char[] candidate = alloc::alloc_array(tmem, char, stride);
		for (sz row_y = 0; row_y < h; row_y++)
		{
			char[] row = pixels[(y + row_y) * src_stride + (sz)x * 4 : stride];
			char[] prev = row_y > 0 ? pixels[(y + row_y - 1) * src_stride + (sz)x * 4 : stride] : zeros;
			char[] dest = raw[row_y * (stride + 1) + 1 : stride];
			ulong best_sum = ulong::max;
			for (char filter = 0; filter < 5; filter++)
			{
				filter_row(filter, row, prev, candidate);
				ulong sum = 0;
				foreach (c : candidate) sum += (ulong)(c < 128 ? (int)c : 256 - (int)c);
				if (sum < best_sum)
				{
					best_sum = sum;
					raw[row_y * (stride + 1)] = filter;
					dest[..] = candidate[..];
				}
			}
		}

		// zlib stream: header (deflate, 32K window, default compression), raw deflate, Adler-32.
		char[] deflated = deflate::compress(tmem, raw, 6)!!;
		char[] out = alloc::alloc_array(allocator, char, deflated.len + 6);
		out[0] = 0x78;
		out[1] = 0x9C;
		out[2 : deflated.len] = deflated[..];
		uint adler = adler32::hash(raw);
		for (int i = 0; i < 4; i++) out[deflated.len + 2 + i] = (char)(adler >> (24 - 8 * i));
		return out;
	};
}

<* The 13 bytes of an `IHDR` chunk for an 8-bit RGBA, non-interlaced image. *>
fn char[13] rgba_ihdr(uint width, uint height) @private
{
	char[13] ihdr;
	for (int i = 0; i < 4; i++)
	{
		ihdr[i] = (char)(width >> (24 - 8 * i));
		ihdr[4 + i] = (char)(height >> (24 - 8 * i));
	}
	ihdr[8] = 8;  // bit depth
	ihdr[9] = 6;  // colour type: RGBA
	ihdr[10] = 0; // compression
	ihdr[11] = 0; // filter method
	ihdr[12] = 0; // no interlacing
	return ihdr;
}

<*
 Encode the image as a PNG file (8-bit RGBA), allocated with `allocator`.

 @require self.pixels.len == (sz)self.width * self.height * 4 : "pixels must hold width * height RGBA texels"
 @require self.width > 0 && self.height > 0 : "PNG images can not be empty"
*>
fn char[] RgbaImage.encode_png(&self, Allocator allocator)
{
	@pool()
	{
		char[] idat = encode_rgba_zlib(tmem, self.pixels, self.width, 0, 0, self.width, self.height);
		char[13] ihdr = rgba_ihdr(self.width, self.height);
		List{char} out;
		out.init(tmem, idat.len + 64);
		foreach (c : PNG_SIGNATURE) out.push(c);
		put_chunk(&out, "IHDR", &ihdr);
		put_chunk(&out, "IDAT", idat);
		put_chunk(&out, "IEND", {});
		char[] result = alloc::alloc_array(allocator, char, out.len());
		result[..] = out.array_view()[..];
		return result;
	};
}

<*
 Save the image as a PNG file (Rust: `RgbaImage::save` with a `.png` path).

 @return? io::FILE_NOT_FOUND, io::NO_PERMISSION, io::GENERAL_ERROR
*>
fn void? RgbaImage.save(&self, String path)
{
	@pool()
	{
		file::save(path, self.encode_png(tmem))!;
	};
}

<*
 Decode a PNG file to an `RgbaImage` (unmultiplied, any PNG colour type is converted to RGBA8),
 allocated with `mem`.

 @return? png::INVALID_PNG, png::UNSUPPORTED_PNG, png::CORRUPT_DATA
*>
fn RgbaImage? decode_png(char[] bytes)
{
	egui_extras::png::RgbaImage decoded = png::decode_rgba(mem, bytes)!;
	return { (uint)decoded.size[0], (uint)decoded.size[1], decoded.pixels, mem };
}

<*
 Load a PNG file (Rust: `image::open(path)?.to_rgba8()`), allocated with `mem`.

 @return? io::FILE_NOT_FOUND, png::INVALID_PNG, png::UNSUPPORTED_PNG, png::CORRUPT_DATA
*>
fn RgbaImage? open_image(String path)
{
	@pool()
	{
		char[] bytes = file::load(tmem, path)!;
		return decode_png(bytes);
	};
}
