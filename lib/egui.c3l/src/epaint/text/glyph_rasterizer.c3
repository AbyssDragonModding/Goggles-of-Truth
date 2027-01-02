<*
 epaint::text::glyph_rasterizer (Rust: `epaint/src/text/glyph_rasterizer.rs`): custom glyph rasterizers.
*>
module epaint;
import emath, ecolor, std::collections::list, std::io;

<* Input to a `GlyphRasterizer` (Rust: `GlyphRasterizerRequest`). *>
struct GlyphRasterizerRequest
{
	<*
	 The grapheme cluster to rasterize. For a fallback rasterizer (LOWEST) this is a cluster no installed font has.
	 A priority rasterizer (HIGHEST) is asked about every cluster.
	*>
	String cluster;
	<* The requested font family. *>
	FontFamily family;
	<* Requested font size in physical pixels. *>
	float font_size_px;
	<* Horizontal offset from the pixel grid in physical pixels. *>
	float subpixel_offset_px;
}

<* A glyph bitmap, ready to be copied into the glyph atlas (Rust: `GlyphBitmap`). *>
struct GlyphBitmap
{
	<* Pixels in physical pixels. Coverage glyphs are white with alpha; color glyphs retain their original colors. *>
	ColorImage image;
	<* Offset from the glyph origin (pen on the baseline) to the image top-left, in physical pixels (y down). *>
	Vec2 offset_px;
	<* A color glyph (e.g. emoji) that must not be tinted with the text color. *>
	bool is_color;
}

<* A glyph rasterized by a `GlyphRasterizer` (Rust: `RasterizedGlyph`). *>
struct RasterizedGlyph
{
	<* The pixels. *>
	GlyphBitmap bitmap;
	<* Horizontal advance, in physical pixels. *>
	float advance_px;
}

<* `RasterizeFn` result when the rasterizer does not handle a cluster (Rust returns `None`). *>
excuse NOT_RASTERIZED;

<*
 The callback of a `GlyphRasterizer` (Rust: `RasterizeFn`, a closure; here a function pointer plus `user`).
 Allocate the bitmap's pixels with `tmem`: `Fonts` calls it inside `@pool` and copies them into the atlas.
 Return `NOT_RASTERIZED~` if this rasterizer does not handle the cluster.
*>
alias RasterizeFn = fn RasterizedGlyph? (GlyphRasterizerRequest* request, void* user);

<*
 Releases what a `GlyphRasterizer` owns (its `user` state, and its `key` if allocated), see `GlyphRasterizer.drop`.
 The closure state of Rust's `Arc<RasterizeFn>` is dropped with the last reference; here the owner calls this once.
*>
alias GlyphRasterizerDropFn = fn void (GlyphRasterizer rasterizer);

<*
 Rasterizes grapheme clusters using something other than the installed fonts, e.g. the browser on web,
 or your own custom glyphs (Rust: `GlyphRasterizer`).

 By default (LOWEST) a rasterizer is a fallback: it is only asked about clusters that no installed font can render,
 after the `FontProvider`s have been asked for a font for them.

 With HIGHEST it is instead asked about every cluster, before any font. Use this to override how specific glyphs
 look, e.g. to always render "…" your own way. Return `NOT_RASTERIZED~` quickly for everything you do not want
 to override.

 Several rasterizers can be installed. Within a priority tier they are asked in the order they were added,
 and the first to answer wins.

 Results (and failures) are cached per cluster, family, and size,
 so each rasterizer is asked at most once per such combination.

 Every rasterizer has a `key`, which makes installing it idempotent:
 adding one when a rasterizer with the same key is already installed is a no-op.

 Ownership: a rasterizer with a `drop` callback owns its state. Handing it to `Fonts` (`add_glyph_rasterizer`,
 `with_glyph_rasterizer`, `set_glyph_rasterizers`) gives it to the Fonts, which calls `drop` when it rejects it as a
 duplicate, replaces it, or is freed. One without `drop` borrows its `key` and `user`, which must outlive the Fonts.
*>
struct GlyphRasterizer
{
	<*
	 Identifies this rasterizer: two rasterizers with the same key are the same rasterizer.

	 Adding one when a rasterizer with this key is already installed is a no-op, so it is safe to add it every frame.
	 To swap out an installed rasterizer, replace them all with e.g. `Context.set_glyph_rasterizers`.

	 Borrowed (Rust: `Arc<str>`).
	*>
	String key;
	<* Rasterize one grapheme cluster (Rust: `Arc<RasterizeFn>`). *>
	RasterizeFn rasterize;
	<* Passed to `rasterize` (the closure state in Rust). *>
	void* user;
	<* Is this a fallback (LOWEST, the default), or does it override the installed fonts (HIGHEST)? *>
	FontPriority priority;
	<* Releases `user` (and `key`) when the owner is done with the rasterizer; null when nothing is owned. *>
	GlyphRasterizerDropFn drop;
}

<* Release what the rasterizer owns by calling its `drop` callback, if any. *>
fn void GlyphRasterizer.free(self)
{
	if (self.drop) self.drop(self);
}

<* Is this the very same rasterizer (same key, callback, state and drop callback)? *>
fn bool GlyphRasterizer.same(self, GlyphRasterizer other)
	=> self.key.ptr == other.key.ptr && self.key.len == other.key.len && self.rasterize == other.rasterize
	&& self.user == other.user && self.drop == other.drop;

<* Should this rasterizer be asked before (HIGHEST) or after (LOWEST) the installed fonts? (Rust: `with_priority`) *>
fn GlyphRasterizer GlyphRasterizer.with_priority(self, FontPriority priority)
{
	self.priority = priority;
	return self;
}

<* Add `self` to `rasterizers`, unless one with the same key is already there. Returns true if it was added. *>
fn bool GlyphRasterizer.insert_into(self, List{GlyphRasterizer}* rasterizers)
{
	foreach (r : *rasterizers) if (r.key == self.key) return false;
	rasterizers.push(self);
	return true;
}

<* Debug formatting (Rust: `Debug`). *>
fn sz? GlyphRasterizer.to_format(&self, Formatter* f) @dynamic
	=> f.printf("GlyphRasterizer { priority: %s, key: \"%s\", .. }", self.priority, self.key);

<*
 Does this grapheme cluster have emoji presentation, per Unicode (UTS #51)? (Rust: `has_emoji_presentation`)

 True for clusters that default to a color glyph (😀, 🦀, 🇸🇪, 👨‍👩‍👧), for clusters with an explicit emoji
 presentation selector (U+FE0F), and for emoji modifier (skin tone) sequences.
 False for text-presentation symbols (⏮, ✔, ♥) and for clusters with an explicit text presentation selector (U+FE0E).
*>
fn bool has_emoji_presentation(String cluster)
{
	bool ascii = true;
	foreach (c : cluster) if (c >= 0x80) { ascii = false; break; }
	if (ascii) return false; // Fast path: no ASCII character has emoji presentation.
	bool result = false;
	for (sz i = 0; i < cluster.len;)
	{
		sz len;
		uint c = decode_utf8(cluster, i, &len);
		i += len;
		if (c == 0xFE0E) return false; // Explicit text presentation wins.
		result |= c == 0xFE0F || is_emoji_presentation_char(c);
	}
	return result;
}

<* Constructors of `GlyphRasterizer` (Rust: `GlyphRasterizer::...`). *>
module epaint::glyph_rasterizer;
import epaint;

<*
 A fallback rasterizer (LOWEST). `key` identifies the rasterizer: pick something unique,
 e.g. "my_crate::MyGlyphs". See `GlyphRasterizer.with_priority`. Rust: `GlyphRasterizer::new`.
*>
fn GlyphRasterizer new(String key, RasterizeFn rasterize, void* user = null, GlyphRasterizerDropFn drop = null)
	=> { .key = key, .rasterize = rasterize, .user = user, .priority = LOWEST, .drop = drop };
