<*
 Image loading (Rust: `egui_extras::image`, `egui_extras::loaders` and `install_image_loaders`).

 The C3 egui loads synchronously (no `BytesPoll::Pending`), so the Rust background decoding
 (`loaders::background_decode::DecodeCache`, crate-private) is not needed: images are decoded
 on the thread that asks for them, once, and then cached as textures by egui.
*>
module egui_extras::image;
import egui, epaint, ecolor;
import egui_extras::png, egui_extras::bmp, egui_extras::tga, egui_extras::gif, egui_extras::jpeg, egui_extras::webp;
import std::io, std::collections::map, std::collections::list;

<*
 Decode the bytes of an image file: PNG, JPEG, WebP (first frame), BMP, GIF (first frame) or TGA.
 Rust: `egui_extras::image::load_image_bytes`.

 @param bytes : `The whole image file.`
 @param allocator : `Allocator of the returned pixels.`
 @return? egui::IMAGE_NOT_SUPPORTED, png::INVALID_PNG, png::UNSUPPORTED_PNG, png::CORRUPT_DATA, bmp::INVALID_BMP, bmp::UNSUPPORTED_BMP, gif::INVALID_GIF, gif::CORRUPT_DATA, tga::INVALID_TGA, tga::UNSUPPORTED_TGA, jpeg::INVALID_JPEG, jpeg::UNSUPPORTED_JPEG, jpeg::CORRUPT_DATA, webp::INVALID_WEBP, webp::UNSUPPORTED_WEBP, webp::CORRUPT_DATA
*>
fn epaint::ColorImage? load_image_bytes(char[] bytes, Allocator allocator = tmem)
{
	if (png::is_png(bytes)) return png::decode(allocator, bytes);
	if (jpeg::is_jpeg(bytes)) return jpeg::decode(allocator, bytes);
	if (webp::is_webp(bytes)) return webp::decode(allocator, bytes);
	if (gif::is_gif(bytes)) return gif::decode(allocator, bytes);
	if (bmp::is_bmp(bytes)) return bmp::decode(allocator, bytes);
	if (tga::is_tga(bytes)) return tga::decode(allocator, bytes);
	return egui::IMAGE_NOT_SUPPORTED~;
}

<* Does `uri` end with `.ext` (case-insensitive, ignoring a `#frame` suffix)? Rust: `egui::load::has_extension`. *>
fn bool has_extension(String uri, String ext)
{
	uri = strip_frame_index(uri);
	if (uri.len < ext.len + 1 || uri[uri.len - ext.len - 1] != '.') return false;
	for (sz i = 0; i < ext.len; i++)
	{
		char c = uri[uri.len - ext.len + i];
		if (c >= 'A' && c <= 'Z') c += 32;
		if (c != ext[i]) return false;
	}
	return true;
}

<*
 Split `uri#index` into the uri and the frame index of an animated image.
 Rust: `egui::decode_animated_image_uri`.

 @return? egui::IMAGE_NOT_SUPPORTED : "no `#index` suffix"
*>
fn String? decode_animated_image_uri(String uri, sz* frame_index)
{
	sz? hash = uri.rindex_of_char('#');
	if (catch hash) return egui::IMAGE_NOT_SUPPORTED~;
	String digits = uri[hash + 1..];
	if (digits.len == 0) return egui::IMAGE_NOT_SUPPORTED~;
	sz index = 0;
	foreach (c : digits)
	{
		if (c < '0' || c > '9') return egui::IMAGE_NOT_SUPPORTED~;
		index = index * 10 + (sz)(c - '0');
	}
	*frame_index = index;
	return uri[:hash];
}

<* The uri without a `#index` frame suffix. *>
fn String strip_frame_index(String uri)
{
	sz index;
	if (try base = decode_animated_image_uri(uri, &index)) return base;
	return uri;
}

<* The uri of frame `frame_index` of an animated image. Rust: `egui::encode_animated_image_uri`. *>
fn String encode_animated_image_uri(Allocator allocator, String uri, sz frame_index)
	=> string::format(allocator, "%s#%d", uri, frame_index);

// ---------------------------------------------------------------------------
// FileLoader

<* Reads `file://` uris from disk. Not on wasm. Rust: `egui_extras::loaders::file_loader::FileLoader`. *>
struct FileLoader (egui::BytesLoader)
{
	int unused;
}

<* Rust: `FileLoader::ID` (also via `id()`). *>
fn String FileLoader.id(&self) @dynamic => file_loader::ID;

<*
 The contents of the file a `file://` uri names (a `#frame` suffix is ignored);
 other uris are `IMAGE_NOT_SUPPORTED`.
*>
fn char[]? FileLoader.load(&self, Allocator allocator, String uri) @dynamic
{
	$if !env::WASM:
		String path = file_loader::convert_uri_to_path(uri, tmem)!;
		String decoded_path = file_loader::convert_uri_to_decoded_path(uri, tmem) ?? "";
		char[]? bytes = file_loader::read_file(allocator, path, decoded_path.len ? &decoded_path : null);
		if (catch err = bytes)
		{
			$if env::WIN32:
				// C3: a relative `file://dir/a.png` (which Rust turns into the UNC path `\\dir/a.png`) is also
				// looked up relative to the working directory, as the docs' `file://logo.png` examples expect.
				String rest = uri[file_loader::PROTOCOL.len..];
				if (rest.len && rest[0] != '/' && rest[0] != '\\')
				{
					if (try relative = file::load(allocator, rest)) return relative;
				}
			$endif
			// C3: egui passes the `#index` frame uris of animations on to the bytes loaders.
			String stripped = strip_frame_index(uri);
			if (stripped.len == uri.len) return err~;
			return self.load(allocator, stripped);
		}
		return bytes;
	$else
		return egui::IMAGE_NOT_SUPPORTED~;
	$endif
}

// ---------------------------------------------------------------------------
// ImageCrateLoader

<*
 Decodes PNG, JPEG, BMP and TGA files (Rust: `egui_extras::loaders::image_loader::ImageCrateLoader`, which
 uses the `image` crate; TIFF, AVIF, ... are not ported: no pure C3 decoders for them here).
 GIF, WebP and SVG have their own loaders, as in Rust.
*>
struct ImageCrateLoader (egui::ImageLoader)
{
	int unused;
}

<* Earlier name of `ImageCrateLoader` in this port. *>
alias PngLoader = ImageCrateLoader;

<* Rust: `ImageCrateLoader::ID` (also via `id()`). *>
fn String ImageCrateLoader.id(&self) @dynamic => image_crate_loader::ID;

<* Decode PNG/JPEG/BMP/TGA bytes; other formats are `IMAGE_NOT_SUPPORTED`. *>
fn epaint::ColorImage? ImageCrateLoader.load(&self, Allocator allocator, String uri, char[] bytes) @dynamic
{
	// Rust: guess from the extension of `file://` uris first (ignoring the frame index of animations).
	String plain_uri = strip_frame_index(uri);
	if (plain_uri.starts_with("file://") && !image_crate_loader::is_supported_uri(plain_uri)) return egui::IMAGE_NOT_SUPPORTED~;
	if (png::is_png(bytes)) return png::decode(allocator, bytes);
	if (jpeg::is_jpeg(bytes)) return jpeg::decode(allocator, bytes);
	if (bmp::is_bmp(bytes)) return bmp::decode(allocator, bytes);
	// TGA has no magic number: also require the extension unless the bytes come with the source.
	if (tga::is_tga(bytes) && (has_extension(uri, "tga") || has_extension(uri, "tpic") || has_extension(uri, "icb")))
	{
		return tga::decode(allocator, bytes);
	}
	return egui::IMAGE_NOT_SUPPORTED~;
}

// ---------------------------------------------------------------------------
// GifLoader

<* The frames of an animation and how long each is shown. Rust: `egui_extras::loaders::gif_loader::AnimatedImage`. *>
struct AnimatedImage
{
	List{ColorImage} frames;        // composed frames, premultiplied
	List{uint} frame_durations_ms;  // per frame (Rust: `FrameDurations`)
	Allocator allocator;            // of the frames and lists (see `free`)
}

<* Approximate size in bytes. Rust: `AnimatedImage::byte_len`. *>
fn sz AnimatedImage.byte_len(&self)
{
	sz n = AnimatedImage::size;
	foreach (f : self.frames) n += f.pixels.len * Color32::size + uint::size;
	return n;
}

<* The frame at `index` (wrapping around). Rust: `AnimatedImage::get_image`. *>
fn ColorImage* AnimatedImage.get_image(&self, sz index) => &self.frames[index % self.frames.len()];

<* Free the frames, with the allocator they were decoded with. *>
fn void AnimatedImage.free(&self)
{
	foreach (&f : self.frames) f.free(self.allocator);
	self.frames.free();
	self.frame_durations_ms.free();
	*self = {};
}

<*
 Decode all frames of a GIF. Rust: `AnimatedImage::load_gif` (private).

 @return? gif::INVALID_GIF, gif::CORRUPT_DATA, gif::UNSUPPORTED_GIF
*>
fn AnimatedImage? load_gif(Allocator allocator, char[] data)
{
	sz[2] size;
	GifFrame[] frames = gif::decode_frames(mem, data, &size)!; // scratch, freed below
	defer gif::free_frames(mem, frames);
	AnimatedImage a = { .allocator = allocator };
	a.frames.init(allocator, frames.len);
	a.frame_durations_ms.init(allocator, frames.len);
	foreach (f : frames)
	{
		a.frames.push(color_image::from_rgba_unmultiplied(allocator, size, f.rgba)!!);
		a.frame_durations_ms.push(f.delay_ms);
	}
	return a;
}

<*
 Decodes GIF files; the frame is chosen with a `#index` uri suffix (see `encode_animated_image_uri`),
 frame 0 without one. Decoded animations are cached per uri. Rust: `egui_extras::loaders::gif_loader::GifLoader`.
*>
struct GifLoader (egui::ImageLoader)
{
	HashMap{String, AnimatedImage} cache;  // decoded animations, by uri without `#index`
	<* The allocator of the cache; `mem` when zero (see `gif_loader::new`). *>
	Allocator allocator;
}

<* Rust: `GifLoader::ID` (also via `id()`). *>
fn String GifLoader.id(&self) @dynamic => gif_loader::ID;

<* Decode the frame of a GIF that the uri names; other formats are `IMAGE_NOT_SUPPORTED`. *>
fn epaint::ColorImage? GifLoader.load(&self, Allocator allocator, String uri, char[] bytes) @dynamic
{
	if (!gif::is_gif(bytes)) return egui::IMAGE_NOT_SUPPORTED~;
	sz frame_index = 0;
	String image_uri = uri;
	if (try base = decode_animated_image_uri(uri, &frame_index)) image_uri = base;
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	AnimatedImage*? cached = self.cache.get_ref(image_uri);
	if (try cached) return cached.get_image(frame_index).clone(allocator);
	AnimatedImage a = load_gif(self.cache.allocator, bytes)!;
	self.cache.set(image_uri, a);  // the map copies the key
	return a.get_image(frame_index).clone(allocator);
}

<* Drop the cached animation of `uri`. Rust: `ImageLoader::forget`. *>
fn void GifLoader.forget(&self, String uri)
{
	if (!self.cache.is_initialized()) return;
	String base = strip_frame_index(uri);
	AnimatedImage*? a = self.cache.get_ref(base);
	if (try a)
	{
		a.free();
		(void)self.cache.remove(base);
	}
}

<* Drop all cached animations. Rust: `ImageLoader::forget_all`. *>
fn void GifLoader.forget_all(&self) @dynamic
{
	if (!self.cache.is_initialized()) return;
	self.cache.@each(; String key, AnimatedImage value) {
		value.free();
	};
	self.cache.free();
	self.cache = {}; // a freed map keeps its allocator but no table: start over on the next load
}

<* Release the cache (Rust: `Drop`; `Context.free` does this through `forget_all`). The loader stays usable. *>
fn void GifLoader.free(&self) => self.forget_all();

<* Bytes used by the cache. Rust: `ImageLoader::byte_size`. *>
fn sz GifLoader.byte_size(&self)
{
	sz n = 0;
	if (!self.cache.is_initialized()) return 0;
	self.cache.@each(; String key, AnimatedImage value) { n += value.byte_len(); };
	return n;
}

<*
 egui_extras adds some features on top of `egui`: experimental features, and features that
 require big dependencies that do not belong in `egui` (Rust: the `egui_extras` crate).

 This part installs the image loaders (Rust: `egui_extras::install_image_loaders`).
*>
module egui_extras;
import egui, egui_extras::image;

FileLoader file_loader_ @private;
ImageCrateLoader image_crate_loader_ @private;
GifLoader gif_loader_ @private;
WebPLoader webp_loader_ @private;
SvgLoader svg_loader_ @private;
HttpLoader http_loader_ @private;
TcpHttpFetcher http_fetcher_ @private @feat(!WASM);

<*
 Installs a set of image loaders. Rust: `egui_extras::install_image_loaders`.

 Calling this enables the use of `egui::Image` and `Ui.image`.

 Installs: `file://` (not on wasm), plain `http://` (not on wasm; `https://` fails, see
 `TcpHttpFetcher`), GIF and WebP (with `#index` frame uris), SVG and PNG/JPEG/BMP/TGA,
 in Rust's order. There are no feature flags, unlike Rust.

 Calling this multiple times on the same `Context` is safe.
 It will never install duplicate loaders (they are deduplicated by id).

 Loader-specific information (the exact way bytes, images, and textures are loaded is subject
 to change, but the supported protocols and file extensions are not):

 The `file` loader is a `BytesLoader` for `file://` URIs. The path is what follows the `file://`
 prefix (on Windows a leading `/` is dropped, and `file://host/share/...` names the UNC path
 `\\host\share\...`); relative paths are relative to the current working directory. If no file
 has the raw path, the percent-decoded one (`%20` -> ` `) is tried, as in Rust.

 The `http` loader (`HttpLoader`) is a `BytesLoader` for `http://` and `https://` URIs.
 To use your own HTTP client, implement `HttpFetcher` and install a `HttpLoader` before calling
 this function.

 The image loaders (`ImageLoader`) recognize formats from the contents of the bytes; TGA and
 SVG also go by the URI extension (`.tga`/`.tpic`/`.icb`, `.svg`).
*>
fn void install_image_loaders(Context* ctx)
{
	$if !env::WASM:
		ctx.add_bytes_loader(&file_loader_);
		if (!http_loader_.fetcher) http_loader_ = http_loader::new(&http_fetcher_);
		ctx.add_bytes_loader(&http_loader_);
	$endif
	// Added in Rust's order; the newest is tried first, so SVG, WebP and GIF go before the generic image loader.
	ctx.add_image_loader(&image_crate_loader_);
	ctx.add_image_loader(&gif_loader_);
	ctx.add_image_loader(&webp_loader_);
	ctx.add_image_loader(&svg_loader_);
}

<* Associated constants of `FileLoader` (Rust: `FileLoader::...`). *>
module egui_extras::image::file_loader;
import egui, std::io;

<* Rust: `FileLoader::ID`. *>
const String ID = "egui_extras::loaders::file_loader::FileLoader";

<* The uri scheme the file loader handles. Rust: the private `file_loader::PROTOCOL`. *>
const String PROTOCOL = "file://";

<*
 NOTHING_TO_DECODE: `percent_decode` found no valid `%XX` escape (Rust: `None`).
 INVALID_PATH: the percent-decoded bytes are not a valid path on this platform (Rust: `None`).
*>
excuse NOTHING_TO_DECODE, INVALID_PATH;

<*
 Converts a `file://` URI into a path, without any percent-decoding. Rust: private `convert_uri_to_path`.

 There is only minimal translation of the uri string into a path, to support Windows file and UNC paths.
 See also `convert_uri_to_decoded_path`.
 @return? egui::IMAGE_NOT_SUPPORTED : "not a `file://` uri (Rust: `LoadError::NotSupported`)"
*>
fn String? convert_uri_to_path(String uri, Allocator allocator = tmem)
{
	if (!uri.starts_with(PROTOCOL)) return egui::IMAGE_NOT_SUPPORTED~;
	return uri_path_to_path(uri[PROTOCOL.len..], allocator);
}

<*
 Like `convert_uri_to_path`, but with `%XX` escapes (e.g. `%20`) percent-decoded. Rust: private
 `convert_uri_to_decoded_path`.
 @return? egui::IMAGE_NOT_SUPPORTED : "not a `file://` uri"
 @return? NOTHING_TO_DECODE : "no valid escapes, so the result would be the same as `convert_uri_to_path`"
 @return? INVALID_PATH : "the decoded bytes are not valid UTF-8 (on non-unix platforms)"
*>
fn String? convert_uri_to_decoded_path(String uri, Allocator allocator = tmem)
{
	if (!uri.starts_with(PROTOCOL)) return egui::IMAGE_NOT_SUPPORTED~;
	char[] bytes = percent_decode(uri[PROTOCOL.len..], tmem)!;
	$if env::POSIX:
		// Any bytes are a valid path on unix.
		return ((String)bytes).copy(allocator);
	$else
		if (catch ((String)bytes).to_utf32(tmem)) return INVALID_PATH~;
		return uri_path_to_path((String)bytes, allocator);
	$endif
}

<* Converts the part of a `file://` uri after the protocol into a path. Rust: private `uri_path_to_path`. *>
fn String uri_path_to_path(String s, Allocator allocator = tmem)
{
	$if env::WIN32:
		// Standard Windows file uris have the form `file:///c:/path/to/the%20file.txt`, with the host left out:
		// a slash after the scheme means a standard file path.
		if (s.starts_with("/")) return s[1..].copy(allocator);
		// Otherwise it may be a UNC network path, `file://hostname/path/to/the%20file.txt`, which needs the two
		// leading backslashes.
		return string::format(allocator, "\\\\%s", s);
	$else
		return s.copy(allocator);
	$endif
}

<*
 Percent-decodes `%XX` escapes, leaving any invalid escape (like `%zz` or a trailing `%`) as-is.
 Rust: private `file_loader::percent_decode`.
 @return? NOTHING_TO_DECODE : "there was nothing to decode"
*>
fn char[]? percent_decode(String s, Allocator allocator = tmem)
{
	char[] out = alloc::alloc_array(allocator, char, s.len);
	sz n = 0;
	bool decoded_any = false;
	for (sz i = 0; i < s.len;)
	{
		if (s[i] == '%' && i + 2 < s.len)
		{
			int hi = hex_digit(s[i + 1]);
			int lo = hex_digit(s[i + 2]);
			if (hi >= 0 && lo >= 0)
			{
				out[n++] = (char)(hi << 4 | lo);
				decoded_any = true;
				i += 3;
				continue;
			}
		}
		out[n++] = s[i++];
	}
	if (!decoded_any)
	{
		alloc::free(allocator, out.ptr);
		return NOTHING_TO_DECODE~;
	}
	return out[:n];
}

<* The value of a hex digit, or -1. *>
fn int hex_digit(char b) @private
{
	switch (b)
	{
		case '0'..'9': return b - '0';
		case 'a'..'f': return b - 'a' + 10;
		case 'A'..'F': return b - 'A' + 10;
		default: return -1;
	}
}

<*
 Reads the file at `path`, falling back to `decoded_path` (if not null) if `path` does not exist.
 Rust: private `read_file`.

 The raw path is tried first so that paths that worked before percent-decoding was added (e.g. a file literally
 named `My%20Doc.png`) keep resolving exactly as before.
 @return? io::FILE_NOT_FOUND : "neither path exists (the error of the raw path is returned)"
*>
fn char[]? read_file(Allocator allocator, String path, String* decoded_path = null)
{
	char[]? bytes = file::load(allocator, path);
	if (catch err = bytes)
	{
		if (err != io::FILE_NOT_FOUND || !decoded_path) return err~;
		char[]? decoded = file::load(allocator, *decoded_path);
		if (catch decoded) return err~;
		return decoded;
	}
	return bytes;
}

<* Associated constants of `ImageCrateLoader` (Rust: `ImageCrateLoader::...`). *>
module egui_extras::image::image_crate_loader;

<* Rust: `ImageCrateLoader::ID`. *>
const String ID = "egui_extras::loaders::image_loader::ImageCrateLoader";

<*
 Is there a decoder for this (lowercase) file extension? Rust: private `is_supported_extension`, which asks the
 `image` crate; here: the formats `egui_extras::image::load_image_bytes` decodes (PNG, JPEG, GIF, WebP, BMP, TGA).
 There are no `image` decoding hooks in C3.
*>
fn bool is_supported_extension(String ext)
{
	switch (ext)
	{
		case "png": case "apng":
		case "jpg": case "jpeg": case "jfif":
		case "gif":
		case "webp":
		case "bmp":
		case "tga":
			return true;
		default:
			return false;
	}
}

<*
 Is the extension of `uri` one of `is_supported_extension` (case-insensitively)? A uri without an extension is
 assumed to be supported (the bytes decide). Rust: private `image_loader::is_supported_uri`.
*>
fn bool is_supported_uri(String uri)
{
	// Rust: `Path::extension`: after the last '.' of the last path component, which must not start with it.
	sz start = 0;
	foreach (i, c : uri) if (c == '/' || (env::WIN32 && c == '\\')) start = i + 1;
	String file_name = uri[start..];
	sz? dot = file_name.rindex_of_char('.');
	if (catch dot) return true;
	if (dot == 0) return true;
	return is_supported_extension(file_name[dot + 1..].to_lower_copy(tmem));
}

<*
 Can a file with this mime type (e.g. "image/png", "image/jpeg; charset=utf-8") be decoded?
 Rust: private `image_loader::is_supported_mime`.
*>
fn bool is_supported_mime(String mime)
{
	// Some mime types mark binary files or downloads, which may or may not be images: let the bytes decide.
	foreach (m : (String[]){ "application/octet-stream", "application/x-msdownload", "application/force-download" })
	{
		// `contains` rather than equality, as e.g. encoding info might be appended.
		if (mime.contains(m)) return true;
	}
	// Some servers return a media type with an optional parameter, e.g. "image/jpeg; charset=utf-8".
	String mime_type = mime;
	if (try semi = mime.index_of_char(';')) mime_type = mime[:semi];
	mime_type = mime_type.trim().to_lower_copy(tmem);
	switch (mime_type)
	{
		case "image/png": case "image/apng":
		case "image/jpeg":
		case "image/gif":
		case "image/webp":
		case "image/bmp":
		case "image/x-targa": case "image/x-tga":
			return true;
		default:
			return false;
	}
}

<* Associated constants of `GifLoader` (Rust: `GifLoader::...`). *>
module egui_extras::image::gif_loader;
import egui_extras::image;

<* Rust: `GifLoader::ID`. *>
const String ID = "egui_extras::loaders::gif_loader::GifLoader";

<* A loader whose cache is allocated with `allocator`. Rust: `GifLoader::default`. *>
fn GifLoader new(Allocator allocator = mem) => { .allocator = allocator };
