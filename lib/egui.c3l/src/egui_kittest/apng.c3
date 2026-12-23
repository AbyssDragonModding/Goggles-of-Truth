<*
 An animated PNG (APNG) encoder for recordings (C3 only: Rust pipes the frames into `ffmpeg` for an MP4).

 Every frame is 8-bit RGBA. The first frame is the PNG's default image (so a viewer without APNG support shows it),
 the following ones only store the rectangle that changed since the frame before (`fcTL` offset, `APNG_DISPOSE_OP_NONE`,
 `APNG_BLEND_OP_SOURCE`), so the file stays small and lossless. The output only depends on the pixels and the
 delays, so it is byte-identical on every platform.

 Format: https://wiki.mozilla.org/APNG_Specification (and the PNG 3rd edition, which adopted it).
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::collections::list, std::math @norecurse;

<* A frame of an `ApngEncoder`: its rectangle on the canvas and its compressed rows. *>
struct ApngFrame @private
{
	uint x;
	uint y;
	uint width;
	uint height;
	<* How many frame times (`1 / frame_rate`) the frame is shown. *>
	uint duration;
	<* The zlib stream of the rectangle (allocated with the encoder's allocator). *>
	char[] zlib;
}

<*
 Collects the frames of an animated PNG (all of the same size) and writes the file in `encode` / `save`.
 Owns its compressed frames (allocated with `allocator`); release them with `free`.
*>
struct ApngEncoder
{
	Allocator allocator;
	uint width;
	uint height;
	<* Frames per second; each frame is shown for `duration / frame_rate` seconds. *>
	float frame_rate;
	List{ApngFrame} frames;
}

<* Start an animation of `width` x `height` pixels at `frame_rate` frames per second. *>
fn void ApngEncoder.init(&self, Allocator allocator, uint width, uint height, float frame_rate)
{
	*self = { .allocator = allocator, .width = width, .height = height, .frame_rate = frame_rate };
	self.frames.init(allocator);
}

<* The number of frames added so far. *>
fn sz ApngEncoder.len(&self) @inline => self.frames.len();

<*
 Add a frame shown for `duration` frame times. `previous` is the frame added before it (or null for the first one):
 only the rectangle where they differ is stored. A frame equal to `previous` only lengthens the last frame.

 @require frame.width == self.width && frame.height == self.height : "every frame (and `previous`) has the size of the animation"
 @require (previous == null) == (self.frames.len() == 0) : "pass the previous frame (and only then)"
*>
fn void ApngEncoder.push(&self, RgbaImage* frame, RgbaImage* previous, uint duration = 1)
{
	uint x0 = 0;
	uint y0 = 0;
	uint x1 = self.width;
	uint y1 = self.height;
	if (previous)
	{
		// The bounding box of the changed pixels.
		x0 = self.width;
		y0 = self.height;
		x1 = 0;
		y1 = 0;
		uint* now = (uint*)frame.pixels.ptr;      // one RGBA texel per uint
		uint* before = (uint*)previous.pixels.ptr;
		for (uint y = 0; y < self.height; y++)
		{
			sz row = (sz)y * self.width;
			for (uint x = 0; x < self.width; x++)
			{
				if (now[row + x] == before[row + x]) continue;
				x0 = math::min(x0, x);
				x1 = math::max(x1, x + 1);
				y0 = math::min(y0, y);
				y1 = math::max(y1, y + 1);
			}
		}
		if (x1 <= x0)
		{
			self.frames[self.frames.len() - 1].duration += duration;
			return;
		}
	}
	char[] zlib = encode_rgba_zlib(self.allocator, frame.pixels, self.width, x0, y0, x1 - x0, y1 - y0);
	self.frames.push({ x0, y0, x1 - x0, y1 - y0, duration, zlib });
}

<* Show the last frame for `duration` more frame times (e.g. to hold the end of a recording). *>
fn void ApngEncoder.hold_last(&self, uint duration)
{
	if (self.frames.len()) self.frames[self.frames.len() - 1].duration += duration;
}

<* Append a big-endian `ushort`. *>
fn void put_be16(List{char}* out, ushort v) @private
{
	out.push((char)(v >> 8));
	out.push((char)v);
}

<*
 The animated PNG file (plays forever), allocated with `allocator`.
 @require self.frames.len() > 0 : "an animation needs a frame"
*>
fn char[] ApngEncoder.encode(&self, Allocator allocator)
{
	@pool()
	{
		sz size = 128;
		foreach (&f : self.frames) size += f.zlib.len + 64;
		List{char} out;
		out.init(tmem, size);
		foreach (c : PNG_SIGNATURE) out.push(c);
		char[13] ihdr = rgba_ihdr(self.width, self.height);
		put_chunk(&out, "IHDR", &ihdr);

		List{char} data;
		data.init(tmem, 64);
		// acTL: number of frames, number of plays (0: forever).
		put_be32(&data, (uint)self.frames.len());
		put_be32(&data, 0);
		put_chunk(&out, "acTL", data.array_view());

		// The delays are in milliseconds; the frame rate is limited like the encoder's (`MAX_FRAME_RATE`).
		float rate = math::clamp(self.frame_rate, 1.0f, MAX_FRAME_RATE);
		uint sequence = 0;
		foreach (i, &f : self.frames)
		{
			data.clear();
			put_be32(&data, sequence++);
			put_be32(&data, f.width);
			put_be32(&data, f.height);
			put_be32(&data, f.x);
			put_be32(&data, f.y);
			double ms = math::round(1000.0 * (double)f.duration / (double)rate);
			put_be16(&data, (ushort)math::clamp(ms, 1.0, 65535.0)); // delay_num
			put_be16(&data, 1000);                                   // delay_den
			data.push(0);  // dispose_op: APNG_DISPOSE_OP_NONE (the next frame draws over this one)
			data.push(0);  // blend_op: APNG_BLEND_OP_SOURCE (replace, transparency included)
			put_chunk(&out, "fcTL", data.array_view());
			if (i == 0)
			{
				put_chunk(&out, "IDAT", f.zlib);
				continue;
			}
			data.clear();
			put_be32(&data, sequence++);
			foreach (c : f.zlib) data.push(c);
			put_chunk(&out, "fdAT", data.array_view());
		}
		put_chunk(&out, "IEND", {});
		char[] result = alloc::alloc_array(allocator, char, out.len());
		result[..] = out.array_view()[..];
		return result;
	};
}

<*
 Write the animated PNG file.
 @require self.frames.len() > 0 : "an animation needs a frame"
 @return? io::FILE_NOT_FOUND, io::NO_PERMISSION, io::GENERAL_ERROR
*>
fn void? ApngEncoder.save(&self, String path)
{
	@pool()
	{
		file::save(path, self.encode(tmem))!;
	};
}

<* Release the frames. *>
fn void ApngEncoder.free(&self)
{
	foreach (&f : self.frames) alloc::free(self.allocator, f.zlib.ptr);
	self.frames.free();
	*self = {};
}
