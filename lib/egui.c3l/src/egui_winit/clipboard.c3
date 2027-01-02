<*
 Handles interfacing with the OS clipboard (Rust: `egui_winit::clipboard`).

 `Clipboard` talks to the OS through a `ClipboardBackend` (Rust: `arboard` / `smithay-clipboard`), which each window
 backend implements for its platform. Without a backend, a fallback clipboard that only works within the same app is
 used instead.

 Images: `ClipboardImage` is arboard's format (RGBA, un-multiplied alpha). The DIB/BMP helpers here convert it from and to
 what the platforms put on the clipboard (Windows CF_DIB, SDL3 "image/bmp").
*>
module egui_winit @feat(!WASM);
import egui, epaint, ecolor, std::io;

<* The clipboard does not hold the requested kind of content (e.g. text was asked for, an image is there, or it is empty). Rust: `arboard::Error::ContentNotAvailable`. *>
excuse CONTENT_NOT_AVAILABLE;
<* The platform has no clipboard (or not for this kind of content). Rust: `arboard::Error::ClipboardNotSupported`. *>
excuse CLIPBOARD_NOT_SUPPORTED;
<* Another application holds the clipboard. Rust: `arboard::Error::ClipboardOccupied`. *>
excuse CLIPBOARD_OCCUPIED;
<* The content could not be converted to or from the requested format. Rust: `arboard::Error::ConversionFailure`. *>
excuse CONVERSION_FAILURE;
<* Any other failure. Rust: `arboard::Error::Unknown`. *>
excuse UNKNOWN_CLIPBOARD_ERROR;

<* An image on the clipboard: RGBA bytes with un-multiplied ("straight") alpha, row by row from the top. Rust: `arboard::ImageData`. *>
struct ClipboardImage
{
	usz width; // pixels
	usz height; // pixels
	char[] bytes; // width * height * 4 bytes
}

<* The OS clipboard of a window backend (Rust: `arboard::Clipboard`). Strings are UTF-8. *>
interface ClipboardBackend
{
	<* The clipboard text. @return? CONTENT_NOT_AVAILABLE, CLIPBOARD_OCCUPIED, CONVERSION_FAILURE, UNKNOWN_CLIPBOARD_ERROR *>
	fn String? get_text(Allocator allocator);
	<* Put text on the clipboard. @return? CLIPBOARD_OCCUPIED, CONVERSION_FAILURE, UNKNOWN_CLIPBOARD_ERROR *>
	fn void? set_text(String text);
	<* The clipboard image. @return? CONTENT_NOT_AVAILABLE, CLIPBOARD_NOT_SUPPORTED, CONVERSION_FAILURE *>
	fn ClipboardImage? get_image(Allocator allocator) @optional;
	<* Put an image on the clipboard. @return? CLIPBOARD_NOT_SUPPORTED, CLIPBOARD_OCCUPIED, CONVERSION_FAILURE *>
	fn void? set_image(ClipboardImage image) @optional;
	<* The PRIMARY selection (X11/Wayland). @return? CONTENT_NOT_AVAILABLE *>
	fn String? get_primary_text(Allocator allocator) @optional;
	<* Set the PRIMARY selection (X11/Wayland). @return? CLIPBOARD_OCCUPIED *>
	fn void? set_primary_text(String text) @optional;
}

<*
 Handles interfacing with the OS clipboard. If there is no backend, a fallback clipboard that just works within the
 same app is used instead. Rust: `egui_winit::clipboard::Clipboard`.
*>
struct Clipboard
{
	ClipboardBackend backend; // the OS clipboard (null = none)
	String clipboard; // fallback manual clipboard (allocated with `allocator`)
	<* Allocates the fallback clipboard text (given to `clipboard::new`). *>
	Allocator allocator;
}

<*
 Whether a clipboard fault is the expected, mundane outcome of the clipboard simply not holding the requested
 content type (as opposed to a genuine failure worth an error log). Rust: `is_expected_content_absence`.
*>
fn bool is_expected_content_absence(fault err) => err == CONTENT_NOT_AVAILABLE;

<*
 The clipboard text, allocated with `allocator`. Rust: `Clipboard::get`.
 @return? CONTENT_NOT_AVAILABLE : "the clipboard holds no text (the caller may try `get_image`), or reading it failed"
*>
fn String? Clipboard.get(&self, Allocator allocator = mem)
{
	if (self.backend)
	{
		String? text = self.backend.get_text(allocator);
		if (catch err = text)
		{
			// Expected whenever the clipboard holds something other than text (e.g. an image).
			if (!is_expected_content_absence(err)) io::eprintfn("egui_winit: paste error: %s", err);
			return CONTENT_NOT_AVAILABLE~;
		}
		return text;
	}
	return self.clipboard.copy(allocator);
}

<* Put text on the clipboard. Rust: `Clipboard::set_text`. *>
fn void Clipboard.set_text(&self, String text)
{
	if (self.backend)
	{
		if (catch err = self.backend.set_text(text)) io::eprintfn("egui_winit: copy/cut error: %s", err);
		return;
	}
	if (self.clipboard.ptr) self.clipboard.free(self.allocator);
	self.clipboard = text.copy(self.allocator);
}

<*
 An image from the clipboard, if there is one and the platform backend supports it, allocated with `allocator`
 (pixels premultiplied, as egui wants them). Mirrors `get` for images. Rust: `Clipboard::get_image`.
 @return? CONTENT_NOT_AVAILABLE : "no image, or the backend cannot read images"
*>
fn ColorImage? Clipboard.get_image(&self, Allocator allocator = mem)
{
	if (!self.backend || !&self.backend.get_image) return CONTENT_NOT_AVAILABLE~;
	@pool()
	{
		ClipboardImage? image = self.backend.get_image(tmem);
		if (catch err = image)
		{
			if (!is_expected_content_absence(err) && err != CLIPBOARD_NOT_SUPPORTED) io::eprintfn("egui_winit: paste-image error: %s", err);
			return CONTENT_NOT_AVAILABLE~;
		}
		return color_image_from_image_data(allocator, &image) ?? CONTENT_NOT_AVAILABLE~;
	};
}

<* Put an image on the clipboard (logs an error if the backend cannot). Rust: `Clipboard::set_image`. *>
fn void Clipboard.set_image(&self, ColorImage* image)
{
	if (self.backend && &self.backend.set_image)
	{
		@pool()
		{
			if (catch err = self.backend.set_image(image_data_from_color_image(tmem, image))) io::eprintfn("egui_winit: copy-image error: %s", err);
		};
		return;
	}
	io::eprintn("egui_winit: copying images is not supported by this window backend");
}

<*
 Read the PRIMARY selection, if there is one (X11/Wayland only). Rust: `Clipboard::get_primary_text`.
 @return? CONTENT_NOT_AVAILABLE
*>
fn String? Clipboard.get_primary_text(&self, Allocator allocator = mem)
{
	if (!self.backend || !&self.backend.get_primary_text) return CONTENT_NOT_AVAILABLE~;
	return self.backend.get_primary_text(allocator) ?? CONTENT_NOT_AVAILABLE~;
}

<* Set the PRIMARY selection (X11/Wayland only; does nothing elsewhere). Rust: `Clipboard::set_primary_text`. *>
fn void Clipboard.set_primary_text(&self, String text)
{
	if (!self.backend || !&self.backend.set_primary_text) return;
	if (catch err = self.backend.set_primary_text(text)) io::eprintfn("egui_winit: primary copy error: %s", err);
}

<* Free the fallback text. *>
fn void Clipboard.free(&self)
{
	if (self.clipboard.ptr) self.clipboard.free(self.allocator);
	self.clipboard = {};
}

<*
 Convert a clipboard image (straight alpha) into an egui image (premultiplied), allocated with `allocator`.
 Rust: `color_image_from_arboard`.
 @return? CONVERSION_FAILURE : "the byte count does not match the size"
*>
fn ColorImage? color_image_from_image_data(Allocator allocator, ClipboardImage* image)
{
	return color_image::from_rgba_unmultiplied(allocator, { (sz)image.width, (sz)image.height }, image.bytes) ?? CONVERSION_FAILURE~;
}

<*
 Convert an egui image (premultiplied) into a clipboard image (straight alpha, as the OS clipboards expect), allocated
 with `allocator`. Rust: `arboard_from_color_image`.
*>
fn ClipboardImage image_data_from_color_image(Allocator allocator, ColorImage* image)
{
	char[] bytes = alloc::new_array(allocator, char, (sz)image.pixels.len * 4);
	foreach (i, p : image.pixels) bytes[i * 4 : 4] = p.to_srgba_unmultiplied()[..];
	return { (usz)image.width(), (usz)image.height(), bytes };
}

<* Constructors of `Clipboard`. *>
module egui_winit::clipboard @feat(!WASM);
import egui_winit;

<*
 Construct a new instance on top of the OS clipboard `backend` (null = an app-internal clipboard).
 Rust: `Clipboard::new` (which takes the display handle the OS clipboard needs; here the backend holds it).
 The fallback clipboard text is allocated with `allocator`; free it with `free`.
*>
fn Clipboard new(ClipboardBackend backend = null, Allocator allocator = mem) => { .backend = backend, .allocator = allocator };

// ---------------------------------------------------------------------------------------------------------------------
// DIB / BMP: the image formats of the Windows clipboard (CF_DIB) and of SDL3 ("image/bmp")

module egui_winit @feat(!WASM);
import std::io;

<* Little-endian u32 at `at`. *>
fn uint read_u32(char[] b, usz at) @local => (uint)b[at] | (uint)b[at + 1] << 8 | (uint)b[at + 2] << 16 | (uint)b[at + 3] << 24;
<* Little-endian u16 at `at`. *>
fn ushort read_u16(char[] b, usz at) @local => (ushort)((uint)b[at] | (uint)b[at + 1] << 8);
<* Store `v` little-endian at `at`. *>
fn void write_u32(char[] b, usz at, uint v) @local
{
	b[at] = (char)v;
	b[at + 1] = (char)(v >> 8);
	b[at + 2] = (char)(v >> 16);
	b[at + 3] = (char)(v >> 24);
}

<* Position and width of a channel mask's lowest set bit (for BI_BITFIELDS). *>
fn uint mask_shift(uint mask) @local
{
	if (!mask) return 0;
	uint s = 0;
	while (!(mask & 1)) { mask >>= 1; s++; }
	return s;
}

<* The channel of `pixel` selected by a BI_BITFIELDS `mask`, scaled to 0..=255. *>
fn char mask_value(uint pixel, uint mask) @local
{
	if (!mask) return 0;
	uint s = mask_shift(mask);
	uint m = mask >> s;
	return (char)(((pixel >> s) & m) * 255 / m);
}

<*
 Decode a device-independent bitmap (BITMAPINFOHEADER or later, followed by the pixels: what CF_DIB / CF_DIBV5 hold)
 into straight-alpha RGBA, allocated with `allocator`. Supports 24 and 32 bits per pixel, BI_RGB and BI_BITFIELDS,
 bottom-up and top-down. A 32-bit image whose alpha bytes are all zero is opaque (most apps leave them zero).
 @return? CONVERSION_FAILURE : "not a supported DIB"
*>
fn ClipboardImage? image_data_from_dib(Allocator allocator, char[] dib)
{
	if (dib.len < 40) return CONVERSION_FAILURE~;
	uint header_size = read_u32(dib, 0);
	if (header_size < 40 || header_size > dib.len) return CONVERSION_FAILURE~;
	int width = (int)read_u32(dib, 4);
	int height = (int)read_u32(dib, 8);
	ushort bits = read_u16(dib, 14);
	uint compression = read_u32(dib, 16);
	uint colors_used = read_u32(dib, 32);
	const uint BI_RGB = 0;
	const uint BI_BITFIELDS = 3;
	if (width <= 0 || height == 0 || (bits != 24 && bits != 32)) return CONVERSION_FAILURE~;
	if (compression != BI_RGB && compression != BI_BITFIELDS) return CONVERSION_FAILURE~;
	bool top_down = height < 0;
	usz h = top_down ? (usz)-(long)height : (usz)height;
	usz w = (usz)width;
	uint r_mask = 0x00FF0000;
	uint g_mask = 0x0000FF00;
	uint b_mask = 0x000000FF;
	uint a_mask = 0xFF000000;
	usz offset = header_size;
	if (compression == BI_BITFIELDS)
	{
		if (header_size >= 52)
		{
			r_mask = read_u32(dib, 40);
			g_mask = read_u32(dib, 44);
			b_mask = read_u32(dib, 48);
			a_mask = header_size >= 56 ? read_u32(dib, 52) : 0;
		}
		else
		{
			// BITMAPINFOHEADER + three DWORD masks after the header.
			if (dib.len < 52) return CONVERSION_FAILURE~;
			r_mask = read_u32(dib, 40);
			g_mask = read_u32(dib, 44);
			b_mask = read_u32(dib, 48);
			a_mask = 0;
			offset += 12;
		}
	}
	else if (bits == 32 && header_size < 56)
	{
		a_mask = 0xFF000000; // BI_RGB 32-bit: the fourth byte is (maybe) alpha
	}
	offset += (usz)colors_used * 4;
	usz stride = (w * bits / 8 + 3) & ~(usz)3;
	if (offset + stride * h > dib.len) return CONVERSION_FAILURE~;

	char[] out = alloc::new_array(allocator, char, (sz)(w * h * 4));
	bool any_alpha = false;
	for (usz y = 0; y < h; y++)
	{
		usz src_row = top_down ? y : h - 1 - y;
		char[] row = dib[offset + src_row * stride : stride];
		for (usz x = 0; x < w; x++)
		{
			char* d = &out[(y * w + x) * 4];
			if (bits == 24)
			{
				d[0] = row[x * 3 + 2];
				d[1] = row[x * 3 + 1];
				d[2] = row[x * 3];
				d[3] = 255;
			}
			else
			{
				uint px = read_u32(row, x * 4);
				d[0] = mask_value(px, r_mask);
				d[1] = mask_value(px, g_mask);
				d[2] = mask_value(px, b_mask);
				d[3] = a_mask ? mask_value(px, a_mask) : 255;
				if (d[3]) any_alpha = true;
			}
		}
	}
	if (bits == 32 && !any_alpha)
	{
		for (usz i = 3; i < out.len; i += 4) out[i] = 255;
	}
	return { w, h, out };
}

<*
 Encode straight-alpha RGBA as a 32-bit top-down DIB with a BITMAPV5HEADER (alpha mask set, sRGB), allocated with
 `allocator`: what CF_DIB / CF_DIBV5 expect.
*>
fn char[] dib_from_image_data(Allocator allocator, ClipboardImage image)
{
	const uint HEADER = 124; // BITMAPV5HEADER
	usz pixels = image.width * image.height;
	char[] dib = alloc::new_array(allocator, char, (sz)(HEADER + pixels * 4));
	write_u32(dib, 0, HEADER);
	write_u32(dib, 4, (uint)image.width);
	write_u32(dib, 8, (uint)-(int)image.height); // top-down
	dib[12] = 1; // planes
	dib[14] = 32; // bits per pixel
	write_u32(dib, 16, 3); // BI_BITFIELDS
	write_u32(dib, 20, (uint)(pixels * 4));
	write_u32(dib, 24, 2835); // 72 dpi
	write_u32(dib, 28, 2835);
	write_u32(dib, 40, 0x00FF0000);
	write_u32(dib, 44, 0x0000FF00);
	write_u32(dib, 48, 0x000000FF);
	write_u32(dib, 52, 0xFF000000);
	write_u32(dib, 56, 0x73524742); // LCS_sRGB 'sRGB'
	write_u32(dib, 108, 4); // LCS_GM_IMAGES
	for (usz i = 0; i < pixels; i++)
	{
		char* s = &image.bytes[i * 4];
		char* d = &dib[HEADER + i * 4];
		d[0] = s[2];
		d[1] = s[1];
		d[2] = s[0];
		d[3] = s[3];
	}
	return dib;
}

<*
 Decode a BMP file (14-byte file header + DIB) into straight-alpha RGBA, allocated with `allocator`.
 @return? CONVERSION_FAILURE : "not a supported BMP"
*>
fn ClipboardImage? image_data_from_bmp(Allocator allocator, char[] bmp)
{
	if (bmp.len < 14 + 40 || bmp[0] != 'B' || bmp[1] != 'M') return CONVERSION_FAILURE~;
	return image_data_from_dib(allocator, bmp[14..]);
}

<* Encode straight-alpha RGBA as a BMP file (file header + `dib_from_image_data`), allocated with `allocator`. *>
fn char[] bmp_from_image_data(Allocator allocator, ClipboardImage image)
{
	@pool()
	{
		char[] dib = dib_from_image_data(tmem, image);
		char[] bmp = alloc::new_array(allocator, char, (sz)(14 + dib.len));
		bmp[0] = 'B';
		bmp[1] = 'M';
		write_u32(bmp, 2, (uint)bmp.len);
		write_u32(bmp, 10, 14 + 124);
		bmp[14..] = dib[..];
		return bmp;
	};
}

// ---------------------------------------------------------------------------------------------------------------------
// PNG: what X11 ("image/png") and macOS ("public.png") clipboards hold. Encoding needs only std; decoding is left to
// the backends, which use egui_extras' PNG decoder (`egui_extras::png::decode_rgba`).

module egui_winit @feat(!WASM);
import std::compression::deflate, std::hash::crc32, std::hash::adler32;

<* Store `v` big-endian at `at`. *>
fn void write_be32(char[] b, sz at, uint v) @local
{
	b[at] = (char)(v >> 24);
	b[at + 1] = (char)(v >> 16);
	b[at + 2] = (char)(v >> 8);
	b[at + 3] = (char)v;
}

<* Append one PNG chunk (length, type, data, CRC of type + data) at `at`; returns the new end. *>
fn sz write_png_chunk(char[] out, sz at, String kind, char[] data) @local
{
	write_be32(out, at, (uint)data.len);
	out[at + 4 : 4] = kind[:4];
	if (data.len) out[at + 8 : data.len] = data[..];
	sz end = at + 8 + data.len;
	write_be32(out, end, crc32::hash(out[at + 4 : data.len + 4]));
	return end + 4;
}

<*
 Encode straight-alpha RGBA as a PNG file (8-bit RGBA, no interlacing, filter type 0), allocated with `allocator`.
 Rust: what arboard does for the X11 and macOS clipboards (through the `image` crate).
 @return? CONVERSION_FAILURE : "the byte count does not match the size, the image is empty, or compression failed"
*>
fn char[]? png_from_image_data(Allocator allocator, ClipboardImage image)
{
	if (!image.width || !image.height || image.bytes.len != image.width * image.height * 4) return CONVERSION_FAILURE~;
	if (image.width > uint::max / 4 || image.height > (usz)int::max) return CONVERSION_FAILURE~;
	@pool()
	{
		sz stride = (sz)image.width * 4;
		sz height = (sz)image.height;
		char[] raw = mem::temp_array(char, (stride + 1) * height);
		for (sz y = 0; y < height; y++)
		{
			raw[y * (stride + 1)] = 0; // filter: none
			raw[y * (stride + 1) + 1 : stride] = image.bytes[y * stride : stride];
		}
		char[] deflated = deflate::compress(tmem, raw) ?? CONVERSION_FAILURE~!;
		char[13] ihdr;
		write_be32(ihdr[..], 0, (uint)image.width);
		write_be32(ihdr[..], 4, (uint)image.height);
		ihdr[8] = 8; // bit depth
		ihdr[9] = 6; // colour type: RGBA
		// zlib stream: header (deflate, 32K window) + deflate data + Adler-32 of the raw scanlines.
		char[] zlib = mem::temp_array(char, deflated.len + 6);
		zlib[0] = 0x78;
		zlib[1] = 0x9C;
		zlib[2 : deflated.len] = deflated[..];
		write_be32(zlib, deflated.len + 2, adler32::hash(raw));
		char[] out = alloc::new_array(allocator, char, 8 + (12 + 13) + (12 + zlib.len) + 12);
		char[8] signature = { 0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n' };
		out[:8] = signature[..];
		sz at = write_png_chunk(out, 8, "IHDR", ihdr[..]);
		at = write_png_chunk(out, at, "IDAT", zlib);
		at = write_png_chunk(out, at, "IEND", {});
		return out[:at];
	};
}
