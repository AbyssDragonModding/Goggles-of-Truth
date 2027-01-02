<*
 PNG encoding for screenshots — constructors for `EncodedPng` (Rust: `egui_inspection/src/png.rs`, with the
 `image` crate's PNG encoder and `imageops::resize(.., FilterType::Triangle)`, here in pure C3 on top of
 `std::compression::deflate`).
*>
module egui_inspection::encoded_png;
import egui_inspection, epaint, std::compression::deflate, std::hash::crc32, std::hash::adler32, std::collections::list, std::math;

<* `from_rgba`: the buffer length doesn't match `width * height * 4` (Rust: `image::ImageError`). *>
excuse INVALID_IMAGE;

<*
 Encode an `epaint::ColorImage` (e.g. from `Context.request_screenshot`) as PNG, allocated with `allocator`.
 Rust: `EncodedPng::from_color_image`.
 @return? INVALID_IMAGE : "When the encoder fails"
*>
fn EncodedPng? from_color_image(ColorImage* image, Allocator allocator = mem)
{
	uint[<2>] size = { (uint)image.width(), (uint)image.height() };
	return from_rgba(size, image.as_raw(), allocator);
}

<*
 Encode an `epaint::ColorImage` downscaled by `scale` — a factor in `(0.0, 1.0]` of the
 captured pixel dimensions. `scale >= 1.0` encodes at native resolution unchanged: the
 framebuffer is the most detail available, so we never upscale.
 Rust: `EncodedPng::from_color_image_scaled`.
 @return? INVALID_IMAGE : "When the encoder fails"
*>
fn EncodedPng? from_color_image_scaled(ColorImage* image, float scale, Allocator allocator = mem)
{
	uint w = (uint)image.width();
	uint h = (uint)image.height();
	if (scale >= 1.0f || w == 0 || h == 0) return from_rgba({ w, h }, image.as_raw(), allocator);
	uint tw = math::max((uint)math::round((float)w * scale), 1u);
	uint th = math::max((uint)math::round((float)h * scale), 1u);
	@pool()
	{
		char[] resized = resize_triangle(image.as_raw(), { w, h }, { tw, th });
		return from_rgba({ tw, th }, resized, allocator);
	};
}

<*
 Encode tightly-packed RGBA8 pixels (`width * height * 4` bytes) as PNG, allocated with `allocator`.

 PNG keeps high-resolution captures off the hot path of socket throughput — a 1550×2114
 RGBA8 buffer is ~13 MiB raw but typically <1 MiB encoded.
 Rust: `EncodedPng::from_rgba`.
 @return? INVALID_IMAGE : "When the encoder fails (e.g. the buffer length doesn't match `width * height * 4`)"
*>
fn EncodedPng? from_rgba(uint[<2>] size, char[] rgba, Allocator allocator = mem)
{
	if ((ulong)size.x * size.y * 4 != (ulong)rgba.len || size.x == 0 || size.y == 0) return INVALID_IMAGE~;
	@pool()
	{
		// Scanlines, each with its filter byte (the filter with the smallest sum of absolute values, as libpng and
		// the `png` crate's adaptive filtering do).
		usz stride = (usz)size.x * 4;
		char[] raw = mem::talloc_array(char, (sz)((stride + 1) * size.y));
		char[] candidate = mem::talloc_array(char, (sz)stride);
		for (usz y = 0; y < size.y; y++)
		{
			char[] row = rgba[y * stride:stride];
			char[] prev = y > 0 ? rgba[(y - 1) * stride:stride] : {};
			char[] out = raw[y * (stride + 1) + 1:stride];
			ulong best = 0xFFFF_FFFF_FFFF_FFFFUL;
			for (char filter = 0; filter < 5; filter++)
			{
				ulong cost = 0;
				for (usz i = 0; i < stride; i++)
				{
					int a = i >= 4 ? row[i - 4] : 0;
					int b = prev.len ? prev[i] : 0;
					int c = i >= 4 && prev.len ? prev[i - 4] : 0;
					int predicted;
					switch (filter)
					{
						case 0: predicted = 0;
						case 1: predicted = a;
						case 2: predicted = b;
						case 3: predicted = (a + b) / 2;
						default: predicted = paeth(a, b, c);
					}
					char v = (char)(row[i] - predicted);
					candidate[i] = v;
					cost += (ulong)(v < 128 ? v : 256 - v);
				}
				if (cost < best)
				{
					best = cost;
					raw[y * (stride + 1)] = filter;
					out[..] = candidate[..];
				}
			}
		}
		char[] compressed = deflate::compress(tmem, raw) ?? INVALID_IMAGE~!;

		List{char} png;
		png.init(allocator);
		png.push_all({ 0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n' });
		char[13] ihdr;
		put_be32(ihdr[0:4], size.x);
		put_be32(ihdr[4:4], size.y);
		ihdr[8] = 8; // bit depth
		ihdr[9] = 6; // RGBA
		chunk(&png, "IHDR", &ihdr);
		// zlib: header (deflate, 32K window, default compression), the deflate stream, Adler-32 of the raw data.
		char[] zlib = mem::talloc_array(char, compressed.len + 6);
		zlib[0] = 0x78;
		zlib[1] = 0x9c;
		zlib[2:compressed.len] = compressed[..];
		put_be32(zlib[^4..], adler32::hash(raw));
		chunk(&png, "IDAT", zlib);
		chunk(&png, "IEND", {});
		return { size, png.array_view(), allocator };
	};
}

<* The Paeth predictor of PNG filter type 4. *>
fn int paeth(int a, int b, int c) @private
{
	int p = a + b - c;
	int pa = math::abs(p - a);
	int pb = math::abs(p - b);
	int pc = math::abs(p - c);
	if (pa <= pb && pa <= pc) return a;
	if (pb <= pc) return b;
	return c;
}

<* Write `v` big-endian into the 4 bytes of `out`. *>
fn void put_be32(char[] out, uint v) @private
{
	for (int i = 0; i < 4; i++) out[i] = (char)(v >> (24 - 8 * i));
}

<* Append a PNG chunk: length, type, data, CRC-32 of type and data. *>
fn void chunk(List{char}* png, String type, char[] data) @private
{
	char[4] len;
	put_be32(&len, (uint)data.len);
	png.push_all(&len);
	Crc32 crc;
	crc.init();
	crc.update((char[])type);
	crc.update(data);
	png.push_all((char[])type);
	png.push_all(data);
	char[4] sum;
	put_be32(&sum, crc.final());
	png.push_all(&sum);
}

<*
 The triangle (linear) filter kernel of `image::imageops::FilterType::Triangle`, with support 1.
*>
fn float triangle(float x) @private => math::abs(x) < 1.0f ? 1.0f - math::abs(x) : 0.0f;

<* The weights of one output sample: input index `start` and its normalized weights. *>
struct Kernel @private
{
	usz start;
	float[] weights;
}

<* The resampling kernels along one axis from `src` to `dst` samples (as `image::imageops::sample.rs`). *>
fn Kernel[] kernels(uint src, uint dst) @private
{
	Kernel[] out = mem::talloc_array(Kernel, (sz)dst);
	float ratio = (float)src / (float)dst;
	float sratio = ratio < 1.0f ? 1.0f : ratio;
	float src_support = 1.0f * sratio;
	for (uint x = 0; x < dst; x++)
	{
		float inputx = ((float)x + 0.5f) * ratio;
		long left = math::clamp((long)math::floor(inputx - src_support), 0, (long)src - 1);
		long right = math::clamp((long)math::ceil(inputx + src_support), left + 1, (long)src);
		inputx -= 0.5f;
		float[] w = mem::talloc_array(float, (sz)(right - left));
		float sum = 0;
		for (long i = left; i < right; i++)
		{
			float v = triangle(((float)i - inputx) / sratio);
			w[i - left] = v;
			sum += v;
		}
		if (sum != 0) foreach (&v : w) *v /= sum;
		out[x] = { (usz)left, w };
	}
	return out;
}

<*
 Resize RGBA8 pixels with a triangle filter, vertically then horizontally (Rust: `image::imageops::resize` with
 `FilterType::Triangle`), into the temp allocator.
*>
fn char[] resize_triangle(char[] rgba, uint[<2>] src, uint[<2>] dst) @private
{
	// Vertical pass into floats: src.x × dst.y.
	Kernel[] ky = kernels(src.y, dst.y);
	float[] mid = mem::talloc_array(float, (sz)(src.x * dst.y * 4));
	for (uint y = 0; y < dst.y; y++)
	{
		Kernel k = ky[y];
		for (uint x = 0; x < src.x; x++)
		{
			float[<4>] acc;
			foreach (i, w : k.weights)
			{
				usz p = (((usz)k.start + (usz)i) * src.x + x) * 4;
				acc += (float[<4>]){ rgba[p], rgba[p + 1], rgba[p + 2], rgba[p + 3] } * w;
			}
			usz o = ((usz)y * src.x + x) * 4;
			mid[o:4] = acc[..];
		}
	}
	// Horizontal pass, rounded and clamped to bytes: dst.x × dst.y.
	Kernel[] kx = kernels(src.x, dst.x);
	char[] out = mem::talloc_array(char, (sz)(dst.x * dst.y * 4));
	for (uint y = 0; y < dst.y; y++)
	{
		for (uint x = 0; x < dst.x; x++)
		{
			Kernel k = kx[x];
			float[<4>] acc;
			foreach (i, w : k.weights)
			{
				usz p = ((usz)y * src.x + (usz)k.start + (usz)i) * 4;
				acc += (float[<4>]){ mid[p], mid[p + 1], mid[p + 2], mid[p + 3] } * w;
			}
			usz o = ((usz)y * dst.x + x) * 4;
			for (usz c = 0; c < 4; c++) out[o + c] = (char)math::clamp(math::round(acc[c]), 0.0f, 255.0f);
		}
	}
	return out;
}
