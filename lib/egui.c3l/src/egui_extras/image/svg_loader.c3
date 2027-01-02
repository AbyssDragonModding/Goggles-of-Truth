<*
 SVG loading (Rust: `egui_extras::image::load_svg_bytes{,_with_size}` and
 `egui_extras::loaders::svg_loader::SvgLoader`), on top of the pure C3 `egui_extras::svg` rasterizer.
*>
module egui_extras::image;
import egui, epaint, ecolor, emath;
import egui_extras::svg;
import std::collections::map, std::math @norecurse;

<*
 Rasterize an SVG (or SVGZ) file at its own size. Rust: `egui_extras::image::load_svg_bytes`.

 @param svg_bytes : `The SVG file.`
 @param options : `Units and default size (Rust: usvg::Options).`
 @param allocator : `Allocator of the returned pixels.`
 @return? svg::INVALID_SVG, svg::UNSUPPORTED_SVG
*>
fn ColorImage? load_svg_bytes(char[] svg_bytes, svg::Options options = svg::DEFAULT_OPTIONS, Allocator allocator = tmem)
	=> load_svg_bytes_with_size(svg_bytes, size_hint::default_(), options, allocator);

<*
 Rasterize an SVG (or SVGZ) file at the size the hint asks for; the image's `source_size` is the SVG's
 own size. Rust: `egui_extras::image::load_svg_bytes_with_size`.

 @param svg_bytes : `The SVG file.`
 @param size_hint : `The wanted size.`
 @param options : `Units and default size (Rust: usvg::Options).`
 @param allocator : `Allocator of the returned pixels.`
 @return? svg::INVALID_SVG, svg::UNSUPPORTED_SVG
*>
fn ColorImage? load_svg_bytes_with_size(char[] svg_bytes, SizeHint size_hint, svg::Options options = svg::DEFAULT_OPTIONS, Allocator allocator = tmem)
{
	Tree tree = tree::from_data(mem, svg_bytes, options)!;
	defer tree.free();
	Vec2 source_size = tree.size;
	Vec2 scaled_size;
	switch (size_hint.kind)
	{
		case SIZE:
			if (size_hint.maintain_aspect_ratio)
			{
				// As large as possible, without exceeding the given size:
				scaled_size = source_size * ((float)size_hint.width / source_size.x);
				if (scaled_size.y > (float)size_hint.height) scaled_size *= (float)size_hint.height / scaled_size.y;
			}
			else
			{
				scaled_size = { (float)size_hint.width, (float)size_hint.height };
			}
		case HEIGHT: scaled_size = source_size * ((float)size_hint.height / source_size.y);
		case WIDTH: scaled_size = source_size * ((float)size_hint.width / source_size.x);
		case SCALE: scaled_size = source_size * size_hint.scale;
	}
	float w = math::round(scaled_size.x);
	float h = math::round(scaled_size.y);
	if (!(w >= 1 && h >= 1 && w <= 65536 && h <= 65536)) return svg::UNSUPPORTED_SVG~; // Rust: "Failed to create SVG Pixmap"
	ColorImage image = tree.render_image(allocator, { (sz)w, (sz)h })!;
	return image.with_source_size(source_size);
}

<* A cached result of `SvgLoader`. *>
struct SvgEntry
{
	ulong last_used;
	ColorImage image; // allocated with the loader's cache allocator; empty if `error` is set
	fault error;
}

<*
 Rasterizes `.svg` uris (Rust: `egui_extras::loaders::svg_loader::SvgLoader`). Results, failures
 included, are cached per uri and size hint until `forget`. `load_sized` (what egui calls) rasterizes at the size
 hint egui asks for; `load` (no hint) at `size_hint` (default: the SVG's own size).
*>
struct SvgLoader (egui::ImageLoader)
{
	HashMap{String, SvgEntry} cache;
	ulong pass_index;
	<* Rust: the loader's `usvg::Options`. Zero means `svg::DEFAULT_OPTIONS`. *>
	svg::Options options;
	<* The size every image is rasterized at. Zero means `size_hint::default_()`. *>
	SizeHint size_hint;
	<* The allocator of the cache; `mem` when zero (see `svg_loader::new`). *>
	Allocator allocator;
}

<* Rust: `SvgLoader::ID` (also via `id()`). *>
fn String SvgLoader.id(&self) @dynamic => svg_loader::ID;

<* Rasterize the SVG that `uri` names at `self.size_hint`; uris without an `.svg` extension are `IMAGE_NOT_SUPPORTED`. *>
fn ColorImage? SvgLoader.load(&self, Allocator allocator, String uri, char[] bytes) @dynamic
	=> self.load_sized(allocator, uri, bytes, self.size_hint);

<*
 Rasterize the SVG that `uri` names at `size_hint` (Rust: `ImageLoader::load(ctx, uri, size_hint)`; the zero hint:
 the SVG's own size); uris without an `.svg` extension are `IMAGE_NOT_SUPPORTED`.
*>
fn ColorImage? SvgLoader.load_sized(&self, Allocator allocator, String uri, char[] bytes, SizeHint size_hint) @dynamic
{
	if (!svg_loader::is_supported(uri)) return egui::IMAGE_NOT_SUPPORTED~;
	if (!self.cache.is_initialized()) self.cache.init(self.allocator ?: mem);
	SizeHint hint = size_hint;
	if (hint.kind == SCALE && hint.scale == 0) hint = size_hint::default_();
	// Rust: the cache is keyed by `(uri, size_hint)`.
	String key = svg_loader::cache_key(uri, hint);
	SvgEntry*? cached = self.cache.get_ref(key);
	if (try cached)
	{
		cached.last_used = self.pass_index;
		if (cached.error) return cached.error~;
		return cached.image.clone(allocator);
	}
	svg::Options options = self.options.dpi > 0 ? self.options : svg::DEFAULT_OPTIONS;
	SvgEntry entry = { .last_used = self.pass_index };
	ColorImage? image = load_svg_bytes_with_size(bytes, hint, options, self.cache.allocator);
	if (catch err = image)
	{
		entry.error = err;
	}
	else
	{
		entry.image = image;
	}
	self.cache.set(key, entry); // the map copies the key
	if (entry.error) return entry.error~;
	return entry.image.clone(allocator);
}

<* Drop the cached images of `uri` (at every size hint). Rust: `ImageLoader::forget`. *>
fn void SvgLoader.forget(&self, String uri)
{
	if (!self.cache.is_initialized()) return;
	foreach (key : self.cache.keys(tmem))
	{
		if (key != uri && !(key.len > uri.len && key[uri.len] == 0x1f && key.starts_with(uri))) continue;
		SvgEntry*? e = self.cache.get_ref(key);
		if (catch e) continue;
		if (!e.error) e.image.free(self.cache.allocator);
		(void)self.cache.remove(key);
	}
}

<* Drop all cached images. Rust: `ImageLoader::forget_all`. *>
fn void SvgLoader.forget_all(&self) @dynamic
{
	if (!self.cache.is_initialized()) return;
	Allocator allocator = self.cache.allocator;
	self.cache.@each(; String key, SvgEntry value) {
		if (!value.error) value.image.free(allocator);
	};
	self.cache.free();
	self.cache = {}; // a freed map keeps its allocator but no table: start over on the next load
}

<* Release the cache (Rust: `Drop`; `Context.free` does this through `forget_all`). The loader stays usable. *>
fn void SvgLoader.free(&self) => self.forget_all();

<* Bytes used by the cache. Rust: `ImageLoader::byte_size`. *>
fn sz SvgLoader.byte_size(&self)
{
	if (!self.cache.is_initialized()) return 0;
	sz n = 0;
	self.cache.@each(; String key, SvgEntry value) {
		n += value.error ? 0 : value.image.pixels.len * Color32::size;
	};
	return n;
}

<* Remember the pass index, for `SvgEntry.last_used`. Rust: `ImageLoader::end_pass`. *>
fn void SvgLoader.end_pass(&self, ulong pass_index)
{
	self.pass_index = pass_index;
}

<* Associated items of `SvgLoader` (Rust: `SvgLoader::...` and `svg_loader::is_supported`). *>
module egui_extras::image::svg_loader;
import egui_extras::image, egui;

<* Rust: `SvgLoader::ID`. *>
const String ID = "egui_extras::loaders::svg_loader::SvgLoader";

<* A loader whose cache is allocated with `allocator`. Rust: `SvgLoader::default`. *>
fn SvgLoader new(Allocator allocator = mem) => { .allocator = allocator };

<* The cache key of `uri` at `hint` (Rust: `(String, SizeHint)`), allocated with tmem. *>
fn String cache_key(String uri, egui::SizeHint hint)
{
	switch (hint.kind)
	{
		case SCALE: return string::tformat("%s\x1fscale=%s", uri, hint.scale);
		case WIDTH: return string::tformat("%s\x1fwidth=%s", uri, hint.width);
		case HEIGHT: return string::tformat("%s\x1fheight=%s", uri, hint.height);
		case SIZE: return string::tformat("%s\x1fsize=%sx%s,%s", uri, hint.width, hint.height, hint.maintain_aspect_ratio);
	}
}

<* Does the uri have an `.svg` extension? *>
fn bool is_supported(String uri) => image::has_extension(uri, "svg");
