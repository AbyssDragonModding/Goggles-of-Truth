// goggles::ui::wallpaper: the deprecated Goggles of Truth theme's wallpaper (Zig src/ui/wallpaper.zig); no window uses
// it since 0.9.0 (src/ui/themes.c3). A procedural night-sky gradient with soft
// glows, made at start-up (no image files shipped). The glass materials blur and refract it, which gives the frosted
// look.
//
// The file is the same bytes the Zig build made: the same f64 arithmetic per pixel, and the zlib stream of
// formats/flate.c3 (the bit-exact port of Zig's `std.compress.flate.Compress`) at level `.default`.
module goggles::ui::wallpaper;
import goggles::formats::flate;
import std::collections::list, std::hash::crc32, std::math;

struct Glow @local
{
	double x;
	double y;
	double radius;
	double[3] color;
}

const Glow[*] GLOWS @local = {
	{ .x = 0.18, .y = 0.22, .radius = 0.42, .color = { 34, 168, 116 } }, // forest green
	{ .x = 0.84, .y = 0.18, .radius = 0.34, .color = { 214, 168, 64 } }, // gold
	{ .x = 0.62, .y = 0.92, .radius = 0.46, .color = { 58, 92, 210 } }, // lake blue
	{ .x = 0.05, .y = 0.95, .radius = 0.30, .color = { 120, 60, 170 } }, // twilight purple
};

<* The wallpaper as a PNG file (RGB, 8 bits), `width` x `height` pixels. Allocated with `allocator`. *>
fn char[] png(Allocator allocator, uint width, uint height)
{
	// the pixel rows, each starting with filter type 0
	List{char} rows;
	rows.init(allocator, ((usz)width * 3 + 1) * height);
	defer rows.free();
	double w = (double)width;
	double h = (double)height;
	for (uint y = 0; y < height; y++)
	{
		rows.push(0);
		double v = (double)y / h;
		for (uint x = 0; x < width; x++)
		{
			double u = (double)x / w;
			double[3] channels = { 10 + 8 * v, 16 + 10 * (1 - v), 30 + 22 * v };
			foreach (glow : GLOWS)
			{
				double dx = u - glow.x;
				double dy = (v - glow.y) * h / w;
				double distance = math::sqrt(dx * dx + dy * dy) / glow.radius;
				// Zig: std.math.pow(f64, @max(0.0, 1.0 - d), 2). Its integer-exponent path multiplies the frexp
				// mantissa by itself and scales back by a power of two, which rounds exactly like base * base here
				// (the base is in [0, 1] and never small enough for the square to be subnormal, except 0 itself).
				double base = 1.0 - distance;
				if (base < 0.0) base = 0.0;
				double k = base * base * 0.6;
				foreach (channel_index, &channel : channels)
				{
					*channel = *channel * (1 - k) + glow.color[channel_index] * k;
				}
			}
			foreach (channel : channels)
			{
				double clamped = math::trunc(channel);
				if (clamped < 0.0) clamped = 0.0;
				if (clamped > 255.0) clamped = 255.0;
				rows.push((char)clamped);
			}
		}
	}

	// zlib stream of the rows
	char[] compressed = flate::compress(allocator, rows.array_view(), ZLIB, flate::DEFAULT);
	defer alloc::free(allocator, compressed);

	List{char} out;
	out.init(allocator, 8 + 3 * 12 + 13 + compressed.len);
	defer out.free();
	out.push_all("\x89PNG\r\n\x1a\n");
	char[13] header;
	write_u32_big(header[0:4], width);
	write_u32_big(header[4:4], height);
	header[8] = 8; // bit depth
	header[9] = 2; // RGB
	header[10] = 0;
	header[11] = 0;
	header[12] = 0;
	append_chunk(&out, "IHDR", &header);
	append_chunk(&out, "IDAT", compressed);
	append_chunk(&out, "IEND", {});
	return out.to_array(allocator);
}

<* One PNG chunk: big-endian length, type, data, CRC-32 of type and data. *>
fn void append_chunk(List{char}* out, char[4] tag, char[] data) @local
{
	char[4] length;
	write_u32_big(&length, (uint)data.len);
	out.push_all(&length);
	out.push_all(&tag);
	out.push_all(data);
	Crc32 checksum;
	checksum.init();
	checksum.update(&tag);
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
