<*
 Loading and saving window icons as PNG (Rust: `eframe::icon_data`, its `from_png_bytes` and the `IconDataExt`
 trait). Decoding uses egui_extras' pure C3 PNG decoder, encoding std's DEFLATE: no C libraries, works on wasm32.
 ```
 IconData icon = icon_data::from_png_bytes(png_bytes)!;
 defer icon_data::free(&icon);
 options.viewport = options.viewport.with_icon(icon);
 ```
*>
module eframe::icon_data;
import egui, egui_extras::png, std::compression::deflate, std::hash::crc32, std::hash::adler32;

<* The IconData's `rgba` is not `width * height * 4` bytes, or the icon is empty or too large. *>
excuse INVALID_ICON_DATA;

<*
 Decode the contents of a .png file into an icon (RGBA, unmultiplied alpha; Rust: `eframe::icon_data::from_png_bytes`).
 Free it with `icon_data::free(&icon, allocator)`.
 @return? png::INVALID_PNG, png::UNSUPPORTED_PNG, png::CORRUPT_DATA
*>
fn IconData? from_png_bytes(char[] png_bytes, Allocator allocator = mem)
{
	RgbaImage image = png::decode_rgba(allocator, png_bytes)!;
	return { .rgba = image.pixels, .width = (uint)image.size[0], .height = (uint)image.size[1] };
}

<* The default window icon eframe uses when `NativeOptions.viewport` has none: eframe's `data/icon.png`. *>
const char[*] DEFAULT_ICON_PNG = $embed("data/icon.png");

<*
 Decode eframe's default window icon (Rust: `load_default_egui_icon`): the native runner sets it as
 `ViewportBuilder.icon` when the app did not set one. To have no icon, set an empty `IconData` with `with_icon`.
 Free it with `icon_data::free(&icon, allocator)`.
 @return? png::INVALID_PNG, png::UNSUPPORTED_PNG, png::CORRUPT_DATA
*>
fn IconData? default_icon(Allocator allocator = mem) => from_png_bytes(DEFAULT_ICON_PNG[..], allocator);

<* Free the pixels of an icon from `from_png_bytes` (with the same allocator). *>
fn void free(IconData* icon, Allocator allocator = mem)
{
	if (icon.rgba.ptr) alloc::free(allocator, icon.rgba.ptr);
	icon.rgba = {};
}

<*
 A copy of the icon as an 8-bit RGBA image (Rust: `IconDataExt::to_image`). Free it with `image.free(allocator)`.
 @return? INVALID_ICON_DATA : "`rgba.len != width * height * 4`, or the image is empty or too big"
*>
fn RgbaImage? IconData.to_image(&self, Allocator allocator = mem)
{
	ulong pixels = (ulong)self.width * self.height;
	if (!pixels || pixels > png::MAX_PIXELS || (ulong)self.rgba.len != pixels * 4) return INVALID_ICON_DATA~;
	return { .size = { (sz)self.width, (sz)self.height }, .pixels = copy_bytes(allocator, self.rgba) };
}

<*
 Encode the icon as a PNG file: 8-bit RGBA, not interlaced (Rust: `IconDataExt::to_png_bytes`).
 @return? INVALID_ICON_DATA : "see `to_image`"
*>
fn char[]? IconData.to_png_bytes(&self, Allocator allocator = mem)
{
	ulong pixels = (ulong)self.width * self.height;
	if (!pixels || pixels > png::MAX_PIXELS || (ulong)self.rgba.len != pixels * 4) return INVALID_ICON_DATA~;
	@pool()
	{
		// Scanlines with filter type 0 (none).
		sz stride = (sz)self.width * 4;
		char[] raw = mem::temp_array(char, (stride + 1) * (sz)self.height);
		for (sz y = 0; y < (sz)self.height; y++)
		{
			raw[y * (stride + 1)] = 0;
			raw[y * (stride + 1) + 1 : stride] = self.rgba[y * stride : stride];
		}
		char[] deflated = deflate::compress(tmem, raw)!;

		char[13] ihdr;
		put_be32(ihdr[0:4], self.width);
		put_be32(ihdr[4:4], self.height);
		ihdr[8] = 8;    // bit depth
		ihdr[9] = 6;    // colour type RGBA
		ihdr[10] = 0;   // compression
		ihdr[11] = 0;   // filter
		ihdr[12] = 0;   // no interlace

		// zlib stream: header (deflate, 32K window, default level) + deflate data + Adler-32.
		sz idat_len = 2 + deflated.len + 4;
		sz total = 8 + (12 + 13) + (12 + idat_len) + 12;
		char[] out = alloc::alloc_array(allocator, char, total);
		sz at = 0;
		char[8] signature = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
		out[0:8] = signature[..];
		at = 8;
		at = write_chunk(out, at, "IHDR", ihdr[..], {});
		char[2] zlib_header = { 0x78, 0x9C };
		char[4] adler;
		put_be32(adler[..], adler32::hash(raw));
		at = write_idat(out, at, zlib_header[..], deflated, adler[..]);
		at = write_chunk(out, at, "IEND", {}, {});
		return out[:at];
	};
}

fn char[] copy_bytes(Allocator allocator, char[] bytes) @private
{
	char[] out = alloc::alloc_array(allocator, char, bytes.len);
	out[..] = bytes[..];
	return out;
}

fn void put_be32(char[] b, uint v) @private
{
	b[0] = (char)(v >> 24);
	b[1] = (char)(v >> 16);
	b[2] = (char)(v >> 8);
	b[3] = (char)v;
}

<* Write a chunk of `kind` whose data is `a` followed by `b`; returns the new end. *>
fn sz write_chunk(char[] out, sz at, String kind, char[] a, char[] b) @private
{
	put_be32(out[at:4], (uint)(a.len + b.len));
	out[at + 4 : 4] = kind[:4];
	sz data = at + 8;
	if (a.len) out[data : a.len] = a[..];
	if (b.len) out[data + a.len : b.len] = b[..];
	sz end = data + a.len + b.len;
	put_be32(out[end:4], crc32::hash(out[at + 4 .. end - 1]));
	return end + 4;
}

<* The IDAT chunk: zlib header, deflate data and Adler-32 in one chunk. *>
fn sz write_idat(char[] out, sz at, char[] header, char[] deflated, char[] adler) @private
{
	sz len = header.len + deflated.len + adler.len;
	put_be32(out[at:4], (uint)len);
	out[at + 4 : 4] = "IDAT"[:4];
	sz p = at + 8;
	out[p : header.len] = header[..];
	p += header.len;
	if (deflated.len) out[p : deflated.len] = deflated[..];
	p += deflated.len;
	out[p : adler.len] = adler[..];
	p += adler.len;
	put_be32(out[p:4], crc32::hash(out[at + 4 .. p - 1]));
	return p + 4;
}
