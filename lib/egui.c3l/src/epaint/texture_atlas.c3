<* The font/disc texture atlas (Rust: `epaint/src/texture_atlas.rs`): `TextureAtlas`, `PreparedDisc`. *>
module epaint;
import emath, ecolor, std::collections::list, std::math @norecurse;

<* A texel rectangle: min inclusive, max exclusive (Rust: private `Rectu`). *>
struct Rectu
{
	<*
	 Inclusive.
	*>
	sz min_x;
	<*
	 Inclusive.
	*>
	sz min_y;
	<*
	 Exclusive.
	*>
	sz max_x;
	<*
	 Exclusive.
	*>
	sz max_y;
}

<* Nothing is dirty (Rust: private `Rectu::NOTHING`). *>
const Rectu RECTU_NOTHING = { (sz)(usz::max >> 1), (sz)(usz::max >> 1), 0, 0 };
<* Everything is dirty (Rust: private `Rectu::EVERYTHING`). *>
const Rectu RECTU_EVERYTHING = { 0, 0, (sz)(usz::max >> 1), (sz)(usz::max >> 1) };

<* Equality. *>
fn bool Rectu.eq(self, Rectu o)
	=> self.min_x == o.min_x && self.min_y == o.min_y && self.max_x == o.max_x && self.max_y == o.max_y;

<* A pre-rasterized disc in texels (Rust: private `PrerasterizedDisc`). *>
struct PrerasterizedDisc
{
	float r;
	Rectu uv;
}

<* A pre-rasterized disc (filled circle), somewhere in the texture atlas (Rust: `PreparedDisc`). *>
struct PreparedDisc
{
	<*
	 The radius of this disc in texels.
	*>
	float r;
	<*
	 Width in texels.
	*>
	float w;
	<*
	 Where in the texture atlas the disc is.
	 Normalized in 0-1 range.
	*>
	Rect uv;
}

<*
 Contains font data in an atlas, where each character occupies a small rectangle (Rust: `TextureAtlas`).

 More characters can be added, possibly expanding the texture.
 The top-left texel is white (`WHITE_UV`), followed by pre-rasterized discs.
 Rust's `image()` and `options()` are the `image` and `options` fields (C3 forbids methods named like fields).
 Create with `texture_atlas::new(size, options, allocator)`, release with `free()`.
*>
struct TextureAtlas
{
	<*
	 The full font atlas image (premultiplied white with coverage-derived alpha).
	*>
	ColorImage image;
	<*
	 Controls how to convert glyph coverage to alpha.
	*>
	TextOptions options;
	<*
	 What part of the image is dirty.
	 This field and the following ones are private in Rust.
	*>
	Rectu dirty;
	<*
	 Used for when allocating new rectangles.
	*>
	sz[<2>] cursor;
	<*
	 Height of the current row of allocations.
	*>
	sz row_height;
	<*
	 Set when someone requested more space than was available.
	*>
	bool overflowed;
	<*
	 Pre-rasterized discs of radii `2^(i/2 - 1)`, where `i` is the index (up to 8 texels).
	*>
	List{PrerasterizedDisc} discs;
	<*
	 Allocator given to `texture_atlas::new`; owns `image` and `discs`.
	*>
	Allocator allocator;
}

<* Release the image and disc list. *>
fn void TextureAtlas.free(&self)
{
	self.image.free(self.allocator);
	self.discs.free();
}

<* Current width and height in texels (Rust: `TextureAtlas::resolution`). *>
fn sz[<2>] TextureAtlas.resolution(&self) @inline => self.image.size;

<*
 Returns the locations and sizes of pre-rasterized discs (filled circles) in this atlas,
 allocated with `allocator` (Rust: `TextureAtlas::prepared_discs`).
*>
fn PreparedDisc[] TextureAtlas.prepared_discs(&self, Allocator allocator)
{
	sz[<2>] resolution = self.resolution();
	float inv_w = 1.0f / (float)resolution[0];
	float inv_h = 1.0f / (float)resolution[1];
	PreparedDisc[] out = alloc::new_array(allocator, PreparedDisc, self.discs.len());
	foreach (i, d : self.discs)
	{
		Rectu u = d.uv;
		out[i] = {
			d.r,
			(float)(u.max_x - u.min_x),
			{ { (float)u.min_x * inv_w, (float)u.min_y * inv_h }, { (float)u.max_x * inv_w, (float)u.max_y * inv_h } },
		};
	}
	return out;
}

<* The initial width is the max size. *>
fn sz TextureAtlas.max_height(&self) => math::max(self.image.size[0], self.image.size[1]);

<* When this gets high, it might be time to clear and start over (Rust: `TextureAtlas::fill_ratio`). *>
fn float TextureAtlas.fill_ratio(&self)
{
	if (self.overflowed) return 1.0f;
	return (float)(self.cursor[1] + self.row_height) / (float)self.max_height();
}

<*
 The change to the image since the last call, copied into `allocator` (Rust: `TextureAtlas::take_delta`,
 which returns `Option<ImageDelta>`).
 @return? NO_DELTA
*>
fn ImageDelta? TextureAtlas.take_delta(&self, Allocator allocator)
{
	TextureOptions texture_options = texture_atlas::texture_options();
	Rectu dirty = self.dirty;
	self.dirty = RECTU_NOTHING;
	if (dirty.eq(RECTU_NOTHING)) return NO_DELTA~;
	if (dirty.eq(RECTU_EVERYTHING)) return image_delta::full(self.image.clone(allocator), texture_options);
	sz[<2>] pos = { dirty.min_x, dirty.min_y };
	sz[<2>] size = { dirty.max_x - dirty.min_x, dirty.max_y - dirty.min_y };
	return image_delta::partial(pos, self.image.region_by_pixels(allocator, pos, size), texture_options);
}

<*
 Allocate a `wh = { w, h }` rectangle and return where it ended up, invalidating the region
 (Rust: `TextureAtlas::allocate`, which also returns `&mut ColorImage`: write through the `image` field).
 Grows the image height as needed; when it can't grow any more, it starts reusing space a third down and
 sets the overflow flag (see `fill_ratio`).
 @require wh[0] <= self.image.size[0] : "Tried to allocate a glyph wider than the texture atlas"
*>
fn sz[<2>] TextureAtlas.allocate(&self, sz[<2>] wh)
{
	// On some low-precision GPUs characters get muddled up without some empty texels between them.
	const sz PADDING = 1;
	sz w = wh[0];
	sz h = wh[1];
	if (self.cursor[0] + w > self.image.size[0])
	{
		// New row:
		self.cursor[0] = 0;
		self.cursor[1] += self.row_height + PADDING;
		self.row_height = 0;
	}
	self.row_height = math::max(self.row_height, h);
	sz required_height = self.cursor[1] + self.row_height;
	if (required_height > self.max_height())
	{
		// This is a bad place to be: start reusing space (the top has the important things in it).
		self.cursor = { 0, self.image.size[1] / 3 };
		self.overflowed = true; // signals that the atlas should be recreated next frame
	}
	else if (self.image.grow_to_min_height(self.allocator, required_height))
	{
		self.dirty = RECTU_EVERYTHING;
	}
	sz[<2>] pos = self.cursor;
	self.cursor[0] += w + PADDING;
	self.dirty.min_x = math::min(self.dirty.min_x, pos[0]);
	self.dirty.min_y = math::min(self.dirty.min_y, pos[1]);
	self.dirty.max_x = math::max(self.dirty.max_x, pos[0] + w);
	self.dirty.max_y = math::max(self.dirty.max_y, pos[1] + h);
	return pos;
}

<* Constructors of `TextureAtlas` (Rust: `TextureAtlas::...`). *>
module epaint::texture_atlas;
import epaint, emath, ecolor, std::math @norecurse;

<*
 A new atlas of `size` texels (allocated from `allocator`), with the white texel at (0, 0) and the pre-rasterized discs
 (Rust: `TextureAtlas::new`). The width is also the maximum height.
 @require size[0] >= 1024 : "Tiny texture atlas"
*>
fn TextureAtlas new(sz[<2>] size, TextOptions options, Allocator allocator = mem)
{
	TextureAtlas atlas = {
		.image = color_image::filled(allocator, size, color32::TRANSPARENT),
		.dirty = epaint::RECTU_EVERYTHING,
		.options = options,
		.allocator = allocator,
	};
	atlas.discs.init(allocator);

	// Make the top left texel fully white for WHITE_UV, i.e. painting something with a solid color:
	sz[<2>] pos = atlas.allocate({ 1, 1 });
	assert(pos == { 0, 0 }, "Expected the first allocation to be at (0, 0)");
	atlas.image.set(0, 0, color32::WHITE);

	// Allocate a series of anti-aliased discs used to render small filled circles:
	const float LARGEST_CIRCLE_RADIUS = 8.0f; // keep small so that the initial texture atlas is small
	for (int i = 0; ; i++)
	{
		float r = math::pow(2.0f, (float)i * 0.5f - 1.0f);
		if (r > LARGEST_CIRCLE_RADIUS) break;
		int hw = (int)math::ceil(r + 0.5f);
		sz w = (sz)(2 * hw + 1);
		sz[<2>] xy = atlas.allocate({ w, w });
		for (int dx = -hw; dx <= hw; dx++)
		{
			for (int dy = -hw; dy <= hw; dy++)
			{
				float distance_to_center = math::sqrt((float)(dx * dx + dy * dy));
				float coverage = emath::remap_clamp(distance_to_center, { r - 0.5f, r + 0.5f }, { 1.0f, 0.0f });
				sz px = (sz)xy[0] + hw + dx;
				sz py = (sz)xy[1] + hw + dy;
				atlas.image.set((sz)px, (sz)py, options.color_transfer_function.color_from_coverage(coverage));
			}
		}
		atlas.discs.push({ r, { xy[0], xy[1], xy[0] + w, xy[1] + w } });
	}
	return atlas;
}

<* The texture options suitable for a font texture: `TEXTURE_LINEAR` (Rust: `TextureAtlas::texture_options`). *>
fn TextureOptions texture_options() @inline => epaint::TEXTURE_LINEAR;
