<*
 Render text glyphs from SVG files (Rust: `egui_extras::svg_glyph`). See `SvgGlyph`.
*>
module egui_extras;
import egui_extras::svg, epaint, ecolor, emath;
import std::math @norecurse, std::io;

<*
 A glyph rendered from an SVG, for a `GlyphRasterizer` (Rust: `egui_extras::SvgGlyph`).

 Use it to override how a character looks or to add your own icons to a (private use) character.

 The SVG is scaled so that its height is `with_height` (default: one em), and placed with its bottom
 edge `with_baseline_offset` above the baseline (default: on it).

 An SVG that only uses shades of gray is tinted with the text color, like a normal glyph.
 One with other colors keeps them, like a color emoji. Use `with_color` to decide yourself.

 ```c3
 SvgGlyph ellipsis = svg_glyph::from_bytes(file::load(mem, "ellipsis.svg")!!)!!;
 fonts.add_glyph_rasterizer(ellipsis.into_rasterizer("…"));
 ```

 The parsed SVG is shared between copies (Rust: `Arc<Tree>`); `free` releases it, unless it was
 handed to `into_rasterizer`.
*>
struct SvgGlyph
{
	Tree* tree;
	<* Height of the rendered SVG, in em (fractions of the font size). *>
	float height_em;
	<* How far above the baseline the bottom of the SVG sits, in em. *>
	float baseline_offset_em;
	<* Horizontal advance in em; NaN means the width of the rendered SVG (Rust: `Option<f32>`). *>
	float advance_em;
	<* Keep the colors of the SVG, instead of tinting it with the text color? *>
	bool is_color;
}

<*
 Height of the rendered SVG, in em (fractions of the font size).
 Default: 1. The width follows from the aspect ratio of the SVG. Rust: `SvgGlyph::with_height`.
*>
fn SvgGlyph SvgGlyph.with_height(self, float height_em)
{
	self.height_em = height_em;
	return self;
}

<*
 How far above the baseline the bottom of the SVG sits, in em.
 Default: 0, i.e. the SVG stands on the baseline. Negative values reach below the baseline.
 Rust: `SvgGlyph::with_baseline_offset`.
*>
fn SvgGlyph SvgGlyph.with_baseline_offset(self, float baseline_offset_em)
{
	self.baseline_offset_em = baseline_offset_em;
	return self;
}

<*
 Horizontal advance in em, i.e. how much room the glyph takes in the text.
 Default: the width of the rendered SVG. If wider than the SVG, the SVG is centered in the advance.
 Rust: `SvgGlyph::with_advance`.
*>
fn SvgGlyph SvgGlyph.with_advance(self, float advance_em)
{
	self.advance_em = advance_em;
	return self;
}

<*
 Keep the colors of the SVG (like a color emoji), instead of tinting its shape with the text color?
 Default: true if the SVG uses any color that is not a shade of gray. Rust: `SvgGlyph::with_color`.
*>
fn SvgGlyph SvgGlyph.with_color(self, bool is_color)
{
	self.is_color = is_color;
	return self;
}

<*
 Render the SVG for this font size (Rust: `SvgGlyph::rasterize`). The pixels are allocated with `allocator`.

 @return? epaint::NOT_RASTERIZED : "for sizes that are not positive and finite, or would exceed MAX_GLYPH_SIZE"
*>
fn RasterizedGlyph? SvgGlyph.rasterize(&self, float font_size_px, Allocator allocator = tmem)
{
	if (!math::is_finite(font_size_px) || font_size_px <= 0) return epaint::NOT_RASTERIZED~;
	Vec2 source_size = self.tree.size;
	if (source_size.x <= 0 || source_size.y <= 0) return epaint::NOT_RASTERIZED~;
	float height_px = self.height_em * font_size_px;
	Vec2 size_px = source_size * (height_px / source_size.y);
	size_px = { math::max(math::round(size_px.x), 1.0f), math::max(math::round(size_px.y), 1.0f) };
	if (!((double)size_px.x <= (double)epaint::MAX_GLYPH_SIZE && (double)size_px.y <= (double)epaint::MAX_GLYPH_SIZE))
	{
		io::eprintfn("SVG glyph of %sx%s px is too big for the font atlas", size_px.x, size_px.y);
		return epaint::NOT_RASTERIZED~;
	}
	sz[<2>] size = { (sz)size_px.x, (sz)size_px.y };
	ColorImage image = color_image::filled(allocator, size, { 0, 0, 0, 0 });
	self.tree.render(svg::from_scale(size_px.x / source_size.x, size_px.y / source_size.y), size, image.as_raw_mut());
	if (!self.is_color)
	{
		// The atlas stores coverage for monochrome glyphs, and the tessellator tints them:
		foreach (&pixel : image.pixels) *pixel = color32::from_white_alpha(pixel.a);
	}
	float advance_px = math::is_nan(self.advance_em) ? size_px.x : self.advance_em * font_size_px;
	Vec2 offset_px = { (advance_px - size_px.x) / 2.0f, -(self.baseline_offset_em * font_size_px + size_px.y) };
	return { { image, offset_px, self.is_color }, advance_px };
}

<* Closure state of `SvgGlyph.into_rasterizer`. *>
struct SvgGlyphRasterizer @private
{
	SvgGlyph glyph;
	String cluster;
	<* Allocated this state, `cluster` and the rasterizer's key. *>
	Allocator allocator;
}

fn RasterizedGlyph? rasterize_svg_glyph(GlyphRasterizerRequest* request, void* user) @private
{
	SvgGlyphRasterizer* r = user;
	if (request.cluster != r.cluster) return epaint::NOT_RASTERIZED~;
	return r.glyph.rasterize(request.font_size_px, tmem);
}

<*
 A `GlyphRasterizer` that renders this SVG for the given grapheme cluster (usually a single character),
 in every font family (Rust: `SvgGlyph::into_rasterizer`).

 It has `FontPriority.HIGHEST`, so it overrides the installed fonts. Use `GlyphRasterizer.with_priority`
 to make it a fallback instead. Its `key` is derived from `cluster`, so adding it again, or adding another
 `SvgGlyph` for the same cluster, is a no-op.

 The rasterizer keeps a copy of the glyph, the cluster and the key (allocated from `allocator`), and owns the SVG
 from now on. Its `drop` callback is `free_svg_glyph_rasterizer` (Rust frees them with the last `Arc`): a `Fonts`
 it is handed to releases it (also when rejecting it as a duplicate, so adding it every frame does not leak).
 Call `free_svg_glyph_rasterizer` yourself only for a rasterizer never given to a `Fonts`.
*>
fn GlyphRasterizer SvgGlyph.into_rasterizer(self, String cluster, Allocator allocator = mem)
{
	SvgGlyphRasterizer* state = alloc::new(allocator, SvgGlyphRasterizer, { self, cluster.copy(allocator), allocator });
	String key = string::format(allocator, "egui_extras::SvgGlyph %s", cluster);
	return glyph_rasterizer::new(key, &rasterize_svg_glyph, state, &free_svg_glyph_rasterizer).with_priority(HIGHEST);
}

<*
 Free what `SvgGlyph.into_rasterizer` allocated (the glyph's SVG included). This is the rasterizer's `drop`
 callback, so a `Fonts` calls it; call it directly only for a rasterizer never handed to a `Fonts`.

 @require rasterizer.rasterize == &rasterize_svg_glyph : "not made by SvgGlyph.into_rasterizer"
*>
fn void free_svg_glyph_rasterizer(GlyphRasterizer rasterizer)
{
	SvgGlyphRasterizer* state = rasterizer.user;
	Allocator allocator = state.allocator;
	state.glyph.free();
	state.cluster.free(allocator);
	rasterizer.key.free(allocator);
	alloc::free(allocator, state);
}

<* Release the parsed SVG (shared by all copies of this glyph). *>
fn void SvgGlyph.free(&self)
{
	if (!self.tree) return;
	self.tree.free();
	mem::free(self.tree);
	self.tree = null;
}

<* Constructors of `SvgGlyph` (Rust: `SvgGlyph::...`). *>
module egui_extras::svg_glyph;
import egui_extras, egui_extras::svg;

<*
 Parse an SVG with default options. Rust: `SvgGlyph::from_bytes`.

 @return? svg::INVALID_SVG, svg::UNSUPPORTED_SVG : "on invalid SVG"
*>
fn SvgGlyph? from_bytes(char[] svg_bytes, svg::Options options = svg::DEFAULT_OPTIONS)
	=> from_tree(tree::from_data(mem, svg_bytes, options)!);

<* Use an already parsed SVG; the glyph takes ownership of it. Rust: `SvgGlyph::from_tree`. *>
fn SvgGlyph from_tree(Tree tree)
{
	return {
		.is_color = tree.has_color(),
		.tree = mem::new(Tree, tree),
		.height_em = 1.0f,
		.baseline_offset_em = 0.0f,
		.advance_em = float::nan,
	};
}
