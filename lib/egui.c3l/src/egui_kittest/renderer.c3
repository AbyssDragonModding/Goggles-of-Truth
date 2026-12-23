<*
 A deterministic CPU renderer for the kittest `Harness` (Rust: `egui_kittest::wgpu::WgpuTestRenderer`, which
 renders with wgpu; this port rasterizes egui's triangles on the CPU instead).

 It reproduces what `egui_wgpu` does with `RendererOptions::PREDICTABLE` on an `Rgba8Unorm` target:

 - the target is cleared to transparent black (`wgpu::Color::TRANSPARENT`);
 - the image is `ctx.content_rect().size() * ctx.pixels_per_point()` pixels, rounded;
 - each primitive is scissored to its clip rect in pixels, rounded like egui-wgpu's `ScissorRect`;
 - vertex colors are interpolated in gamma (sRGB) space with premultiplied alpha, multiplied with the texture
   sample (manual bilinear filtering with four taps at texel centers, or nearest when the texture's
   magnification filter is `NEAREST`, wrapped by the texture's wrap mode), without dithering;
 - blending is `src + dst * (1 - src.a)` for color and `src.a * (1 - dst.a) + dst.a` for alpha, at 8 bits per channel;
 - `Primitive.CLEAR` sets its pixels to transparent black, paint callbacks are skipped.

 The result is read back as is, like Rust's `texture_to_image`: sRGB bytes with premultiplied alpha.

 Rasterization uses fixed point vertex positions (1/256 pixel) and exact integer edge functions with a top-left
 fill rule, sampling at pixel centers, so adjacent triangles never double-blend and the output is identical on
 every platform.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, std::collections::list, std::math @norecurse;

<* The frame to render has no pixels (the screen rect is empty). *>
excuse RENDER_ZERO_SIZE;

<* A texture uploaded to the `SoftwareRenderer`: premultiplied sRGBA texels, allocated with the renderer's allocator. *>
struct SoftwareTexture
{
	TextureId id;
	uint width;
	uint height;
	Color32[] pixels;
	<*
	 The sampling options of the last whole update (a partial update keeps them, like egui-wgpu's bind group).
	*>
	TextureOptions options;
}

<*
 Renders the harness output on the CPU. The default `TestRenderer` of the C3 harness
 (Rust's default is `WgpuTestRenderer`).

 Create with `software_renderer::new()` (a value) or `software_renderer::new_boxed()` (heap allocated; `destroy()`
 frees it too).
*>
struct SoftwareRenderer (TestRenderer)
{
	List{SoftwareTexture} textures;
	<* Allocated by `new_boxed`: `destroy` frees the renderer itself too. *>
	bool boxed;
	<* The textures, rendered images and (if boxed) the renderer itself; zero means `mem`. *>
	Allocator allocator;
}

<* The allocator of the renderer (see `allocator`). *>
fn Allocator SoftwareRenderer.owner(&self) @private => self.allocator ?: mem;

<* The uploaded texture with this id. *>
fn SoftwareTexture*? SoftwareRenderer.texture(&self, TextureId id)
{
	foreach (&t : self.textures) if (t.id.eq(id)) return t;
	return epaint::TEXTURE_NOT_ALLOCATED~;
}

<* Apply one texture update: a whole new image or a patch of an existing one. *>
fn void SoftwareRenderer.set_texture(&self, TextureId id, ImageDelta* delta)
{
	ColorImage* image = &delta.image.color;
	uint width = (uint)image.size[0];
	uint height = (uint)image.size[1];
	sz count = (sz)width * height;
	if (image.pixels.len < count) return;
	if (delta.has_pos)
	{
		SoftwareTexture*? existing = self.texture(id);
		if (catch existing) return; // egui-wgpu panics: "Tried to update a texture that has not been allocated yet."
		SoftwareTexture* t = existing;
		sz x0 = delta.pos[0];
		sz y0 = delta.pos[1];
		for (sz y = 0; y < height; y++)
		{
			if (y0 + y >= t.height) break;
			for (sz x = 0; x < width; x++)
			{
				if (x0 + x >= t.width) break;
				t.pixels[(y0 + y) * t.width + x0 + x] = image.pixels[y * width + x];
			}
		}
		return;
	}
	Color32[] pixels = alloc::alloc_array(self.owner(), Color32, count);
	pixels[..] = image.pixels[:count];
	if (try t = self.texture(id))
	{
		if (t.pixels.ptr) alloc::free(self.owner(), t.pixels.ptr);
		*t = { id, width, height, pixels, delta.options };
		return;
	}
	// A zero-initialized List would allocate with tmem: the textures outlive any @pool.
	if (!self.textures.is_initialized()) self.textures.init(self.owner());
	self.textures.push({ id, width, height, pixels, delta.options });
}

<* Release a texture (unknown ids are ignored). *>
fn void SoftwareRenderer.free_texture(&self, TextureId id)
{
	foreach (i, &t : self.textures)
	{
		if (!t.id.eq(id)) continue;
		if (t.pixels.ptr) alloc::free(self.owner(), t.pixels.ptr);
		self.textures.remove_at(i);
		return;
	}
}

<* Handle a `TexturesDelta` by updating the renderer's textures (Rust: `TestRenderer::handle_delta`). *>
fn void SoftwareRenderer.handle_delta(&self, TexturesDelta* delta) @dynamic
{
	foreach (&s : delta.set) self.set_texture(s.id, &s.delta);
	foreach (id : delta.free) self.free_texture(id);
}

<*
 Render the `Harness` output and return the resulting image, allocated with the renderer's allocator
 (Rust: `TestRenderer::render`).

 @return? RENDER_ZERO_SIZE
*>
fn RgbaImage? SoftwareRenderer.render(&self, Context* ctx, FullOutput* output) @dynamic
{
	float pixels_per_point = ctx.pixels_per_point();
	Vec2 size = ctx.content_rect().size() * pixels_per_point;
	uint width = round_to_u32(size.x);
	uint height = round_to_u32(size.y);
	if (width == 0 || height == 0) return RENDER_ZERO_SIZE~;

	RgbaImage image = { width, height, alloc::new_array(self.owner(), char, (sz)width * height * 4), self.owner() };
	@pool()
	{
		ClippedPrimitiveList primitives = ctx.tessellate(output.shapes.array_view(), pixels_per_point);
		Canvas canvas = { image.pixels, width, height };
		foreach (&clipped : primitives)
		{
			ScissorRect scissor = scissor_rect(clipped.clip_rect, pixels_per_point, width, height);
			if (scissor.width == 0 || scissor.height == 0) continue; // skip zero-sized clip areas
			switch (clipped.primitive.kind)
			{
				case MESH:
					SoftwareTexture*? texture = self.texture(clipped.primitive.mesh.texture_id);
					if (catch texture) continue; // egui-wgpu logs "Missing texture" and skips the mesh
					canvas.draw_mesh(&clipped.primitive.mesh, texture, scissor, pixels_per_point);
				case CALLBACK:
					break; // Paint callbacks need a GPU: skipped.
				case CLEAR:
					canvas.clear(scissor_rect(clipped.clip_rect.intersect(clipped.primitive.clear), pixels_per_point, width, height));
			}
		}
	};
	return image;
}

<* Free all textures, and the renderer itself if it was made by `new_boxed`. *>
fn void SoftwareRenderer.destroy(&self) @dynamic
{
	Allocator allocator = self.owner();
	foreach (&t : self.textures) if (t.pixels.ptr) alloc::free(allocator, t.pixels.ptr);
	self.textures.free();
	if (self.boxed) alloc::free(allocator, self);
}

// ---------------------------------------------------------------------------

<* Constructors of `SoftwareRenderer`. *>
module egui_kittest::software_renderer @feat(EGUI_KITTEST & !WASM);
import egui_kittest;

<* A renderer with no textures yet, allocating with `allocator`. Free with `destroy()`. *>
fn SoftwareRenderer new(Allocator allocator = mem) => { .allocator = allocator };

<* A renderer allocated with `allocator` (as are its textures); `destroy()` frees its textures and the renderer itself. *>
fn SoftwareRenderer* new_boxed(Allocator allocator = mem)
{
	SoftwareRenderer* r = alloc::new(allocator, SoftwareRenderer);
	r.boxed = true;
	r.allocator = allocator;
	return r;
}

// ---------------------------------------------------------------------------
// Rasterizer

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, std::collections::list, std::math @norecurse;

<* Fractional bits of the fixed point vertex positions. *>
const int SUBPIXEL_BITS @private = 8;
const long SUBPIXEL_ONE @private = 1L << SUBPIXEL_BITS;
const long SUBPIXEL_HALF @private = SUBPIXEL_ONE / 2;
<* Vertex positions are clamped to this many pixels, so the edge functions never overflow a `long`. *>
const float MAX_COORD_PIXELS @private = 1048576.0f;

<* A scissor rect in pixels (Rust: egui-wgpu's `ScissorRect`). *>
struct ScissorRect @private
{
	uint x;
	uint y;
	uint width;
	uint height;
}

<* Rust's `f32::round() as u32`: rounds half away from zero, saturating (NaN and negatives give 0). *>
fn uint round_to_u32(float f) @private
{
	if (!(f > 0.0f)) return 0;
	if (f >= 4294967295.0f) return uint::max;
	float fl = math::floor(f);
	if (f - fl >= 0.5f) fl += 1.0f;
	return (uint)fl;
}

<* The clip rect (points) in pixels, rounded and clamped to the target like egui-wgpu's `ScissorRect::new`. *>
fn ScissorRect scissor_rect(Rect clip_rect, float pixels_per_point, uint target_width, uint target_height) @private
{
	uint min_x = math::clamp(round_to_u32(pixels_per_point * clip_rect.min.x), 0u, target_width);
	uint min_y = math::clamp(round_to_u32(pixels_per_point * clip_rect.min.y), 0u, target_height);
	uint max_x = math::clamp(round_to_u32(pixels_per_point * clip_rect.max.x), min_x, target_width);
	uint max_y = math::clamp(round_to_u32(pixels_per_point * clip_rect.max.y), min_y, target_height);
	return { min_x, min_y, max_x - min_x, max_y - min_y };
}

<* An RGBA8 render target (premultiplied gamma space, like egui-wgpu's `Rgba8Unorm` target). *>
struct Canvas @private
{
	char[] pixels;
	uint width;
	uint height;
}

<* Set the pixels of the rect to transparent black, without blending (egui-wgpu's clear pipeline). *>
fn void Canvas.clear(&self, ScissorRect r)
{
	for (sz y = r.y; y < (sz)r.y + r.height; y++)
	{
		sz row = (y * self.width + r.x) * 4;
		self.pixels[row : (sz)r.width * 4] = 0;
	}
}

<* A float in [0, 1] to an 8 bit unorm value, like the GPU stores it (clamped, rounded to nearest). *>
fn char to_unorm8(float f) @private @inline
{
	if (!(f > 0.0f)) return 0;
	if (f >= 1.0f) return 255;
	return (char)(f * 255.0f + 0.5f);
}

<* Unpack a color to 0-1 floats (egui-wgpu's `unpack_color`). *>
fn float[<4>] unpack_color(Color32 c) @private @inline => (float[<4>]){ (float)c[0], (float)c[1], (float)c[2], (float)c[3] } * (1.0f / 255.0f);

<* Blend a premultiplied source color into pixel `index` (One, OneMinusSrcAlpha / OneMinusDstAlpha, One). *>
fn void Canvas.blend(&self, sz index, float[<4>] src) @inline
{
	char* p = &self.pixels[index * 4];
	float one_minus_src_a = 1.0f - src[3];
	float dst_a = p[3] * (1.0f / 255.0f);
	p[0] = to_unorm8(src[0] + p[0] * (1.0f / 255.0f) * one_minus_src_a);
	p[1] = to_unorm8(src[1] + p[1] * (1.0f / 255.0f) * one_minus_src_a);
	p[2] = to_unorm8(src[2] + p[2] * (1.0f / 255.0f) * one_minus_src_a);
	p[3] = to_unorm8(src[3] * (1.0f - dst_a) + dst_a);
}

<* Map a texel coordinate to a valid texel according to the wrap mode (egui.wgsl's `wrap_texel_coord`). *>
fn int wrap_texel_coord(int coord, int size, TextureWrapMode mode) @private @inline
{
	switch (mode)
	{
		case REPEAT:
			return ((coord % size) + size) % size;
		case MIRRORED_REPEAT:
			int period = 2 * size;
			int phase = ((coord % period) + period) % period;
			return math::min(phase, period - 1 - phase);
		case CLAMP_TO_EDGE:
			return math::clamp(coord, 0, size - 1);
	}
}

<* Clamp before converting to `int`, so far away texture coordinates stay defined. *>
fn int floor_to_int(float f) @private @inline
{
	float fl = math::floor(f);
	if (!(fl > -1073741824.0f)) return -1073741824;
	if (fl > 1073741824.0f) return 1073741824;
	return (int)fl;
}

<* The texel at (x, y) after wrapping, as 0-1 floats. *>
fn float[<4>] SoftwareTexture.load(&self, int x, int y) @inline
{
	int wx = wrap_texel_coord(x, (int)self.width, self.options.wrap_mode);
	int wy = wrap_texel_coord(y, (int)self.height, self.options.wrap_mode);
	return unpack_color(self.pixels[(sz)wy * self.width + wx]);
}

<*
 Sample the texture at a normalized uv, like egui.wgsl's `sample_texture` with `predictable_texture_filtering`:
 nearest when the magnification filter is `NEAREST`, else a manual bilinear filter with four taps at texel centers.
*>
fn float[<4>] SoftwareTexture.sample(&self, float[<2>] uv)
{
	float w = (float)self.width;
	float h = (float)self.height;
	if (self.options.magnification == NEAREST)
	{
		return self.load(floor_to_int(uv[0] * w), floor_to_int(uv[1] * h));
	}
	float px = uv[0] * w - 0.5f;
	float py = uv[1] * h - 0.5f;
	float fx = px - math::floor(px);
	float fy = py - math::floor(py);
	int x0 = floor_to_int(px);
	int y0 = floor_to_int(py);
	float[<4>] tl = self.load(x0, y0);
	float[<4>] tr = self.load(x0 + 1, y0);
	float[<4>] bl = self.load(x0, y0 + 1);
	float[<4>] br = self.load(x0 + 1, y0 + 1);
	float[<4>] top = tl * (1.0f - fx) + tr * fx;
	float[<4>] bottom = bl * (1.0f - fx) + br * fx;
	return top * (1.0f - fy) + bottom * fy;
}

<* A vertex coordinate in pixels to fixed point, clamped to +-`MAX_COORD_PIXELS`. *>
fn long to_fixed(float pixels) @private @inline
{
	if (pixels < -MAX_COORD_PIXELS) pixels = -MAX_COORD_PIXELS;
	if (pixels > MAX_COORD_PIXELS) pixels = MAX_COORD_PIXELS;
	return (long)math::floor(pixels * (float)SUBPIXEL_ONE + 0.5f);
}

<* Draw all triangles of a mesh, clipped to `scissor`. *>
fn void Canvas.draw_mesh(&self, Mesh* mesh, SoftwareTexture* texture, ScissorRect scissor, float pixels_per_point)
{
	Vertex[] vertices = mesh.vertices.array_view();
	uint[] indices = mesh.indices.array_view();
	for (sz i = 0; i + 2 < indices.len; i += 3)
	{
		uint i0 = indices[i];
		uint i1 = indices[i + 1];
		uint i2 = indices[i + 2];
		if (i0 >= vertices.len || i1 >= vertices.len || i2 >= vertices.len) continue;
		self.draw_triangle(&vertices[i0], &vertices[i1], &vertices[i2], texture, scissor, pixels_per_point);
	}
}

<* Does a pixel center exactly on the edge `a -> b` belong to the triangle (top-left rule, positive area)? *>
fn bool is_top_left(long dx, long dy) @private @inline => dy < 0 || (dy == 0 && dx > 0);

<* Rasterize one triangle: barycentric interpolation at pixel centers with a top-left fill rule. *>
fn void Canvas.draw_triangle(&self, Vertex* a, Vertex* b, Vertex* c, SoftwareTexture* texture, ScissorRect scissor, float ppp)
{
	float[<2>] pa = a.pos * ppp;
	float[<2>] pb = b.pos * ppp;
	float[<2>] pc = c.pos * ppp;
	// NaN positions: skip the triangle.
	if (pa[0] != pa[0] || pa[1] != pa[1] || pb[0] != pb[0] || pb[1] != pb[1] || pc[0] != pc[0] || pc[1] != pc[1]) return;
	long ax = to_fixed(pa[0]);
	long ay = to_fixed(pa[1]);
	long bx = to_fixed(pb[0]);
	long by = to_fixed(pb[1]);
	long cx = to_fixed(pc[0]);
	long cy = to_fixed(pc[1]);

	long area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
	if (area == 0) return;
	if (area < 0)
	{
		// egui's winding order is not consistent: make it positive.
		@swap(b, c);
		@swap(bx, cx);
		@swap(by, cy);
		area = -area;
	}

	// Pixel centers (px * 256 + 128) inside the bounding box, clipped to the scissor rect.
	long min_x = math::min(ax, bx, cx);
	long max_x = math::max(ax, bx, cx);
	long min_y = math::min(ay, by, cy);
	long max_y = math::max(ay, by, cy);
	long x0 = -((SUBPIXEL_HALF - min_x) >> SUBPIXEL_BITS); // ceil((min_x - half) / one)
	long x1 = (max_x - SUBPIXEL_HALF) >> SUBPIXEL_BITS;
	long y0 = -((SUBPIXEL_HALF - min_y) >> SUBPIXEL_BITS);
	long y1 = (max_y - SUBPIXEL_HALF) >> SUBPIXEL_BITS;
	x0 = math::max(x0, (long)scissor.x);
	y0 = math::max(y0, (long)scissor.y);
	x1 = math::min(x1, (long)scissor.x + scissor.width - 1);
	y1 = math::min(y1, (long)scissor.y + scissor.height - 1);
	if (x0 > x1 || y0 > y1) return;

	// Edge functions: e_a is opposite to a (edge b -> c), and so on. Inside: all > 0 (or == 0 on a top-left edge).
	long ea_dx = cx - bx;
	long ea_dy = cy - by;
	long eb_dx = ax - cx;
	long eb_dy = ay - cy;
	long ec_dx = bx - ax;
	long ec_dy = by - ay;
	long ea_bias = is_top_left(ea_dx, ea_dy) ? 0 : 1;
	long eb_bias = is_top_left(eb_dx, eb_dy) ? 0 : 1;
	long ec_bias = is_top_left(ec_dx, ec_dy) ? 0 : 1;

	bool flat_color = bitcast(a.color, uint) == bitcast(b.color, uint) && bitcast(b.color, uint) == bitcast(c.color, uint);
	bool flat_uv = a.uv[0] == b.uv[0] && a.uv[1] == b.uv[1] && b.uv[0] == c.uv[0] && b.uv[1] == c.uv[1];
	float[<4>] ca = unpack_color(a.color);
	float[<4>] cb = unpack_color(b.color);
	float[<4>] cc = unpack_color(c.color);
	float[<4>] flat_texel = flat_uv ? texture.sample(a.uv) : (float[<4>]){ 1, 1, 1, 1 };
	float[<4>] flat_src = ca * flat_texel;
	if (flat_color && flat_uv && flat_src[3] == 0.0f && flat_src[0] == 0.0f && flat_src[1] == 0.0f && flat_src[2] == 0.0f)
	{
		return; // fully transparent: blending changes nothing
	}
	double inv_area = 1.0 / (double)area;

	long px0 = x0 * SUBPIXEL_ONE + SUBPIXEL_HALF;
	for (long y = y0; y <= y1; y++)
	{
		long py = y * SUBPIXEL_ONE + SUBPIXEL_HALF;
		long wa = ea_dx * (py - by) - ea_dy * (px0 - bx);
		long wb = eb_dx * (py - cy) - eb_dy * (px0 - cx);
		long wc = ec_dx * (py - ay) - ec_dy * (px0 - ax);
		sz row = (sz)y * self.width;
		for (long x = x0; x <= x1; x++)
		{
			if (wa >= ea_bias && wb >= eb_bias && wc >= ec_bias)
			{
				float[<4>] src;
				if (flat_color && flat_uv)
				{
					src = flat_src;
				}
				else
				{
					float fa = (float)((double)wa * inv_area);
					float fb = (float)((double)wb * inv_area);
					float fc = (float)((double)wc * inv_area);
					float[<4>] color = flat_color ? ca : ca * fa + cb * fb + cc * fc;
					float[<4>] texel = flat_uv ? flat_texel : texture.sample(a.uv * fa + b.uv * fb + c.uv * fc);
					src = color * texel;
				}
				self.blend(row + (sz)x, src);
			}
			wa -= ea_dy * SUBPIXEL_ONE;
			wb -= eb_dy * SUBPIXEL_ONE;
			wc -= ec_dy * SUBPIXEL_ONE;
		}
	}
}

// ---------------------------------------------------------------------------
// LazyRenderer

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, std::collections::list;

<* `LazyRenderer` has no renderer to build (Rust: "No default renderer available"). *>
excuse NO_DEFAULT_RENDERER;

<* Creates the renderer of a `LazyRenderer` (Rust: `Box<dyn FnOnce() -> Box<dyn TestRenderer>>`). *>
alias TestRendererBuilderFn = fn TestRenderer(void* user);

<*
 A lazy renderer that initializes the renderer on the first render call (Rust: `egui_kittest::LazyRenderer`).

 Until then the texture changes are kept (as the textures they result in) and handed to the renderer once it exists.
 Create with `lazy_renderer::new(builder)` or `lazy_renderer::default_()`; `lazy_renderer::none()` is Rust's
 `LazyRenderer::Uninitialized { builder: None, .. }`, whose `render` fails with NO_DEFAULT_RENDERER.

 Difference from Rust: the harness's default renderer is the `SoftwareRenderer` itself, not a `LazyRenderer`
 (there is always a CPU renderer, so nothing needs to be lazy).
*>
struct LazyRenderer (TestRenderer)
{
	<* Rust: `LazyRenderer::Initialized` (else `Uninitialized`). *>
	bool initialized;
	<* The textures set while uninitialized (Rust: the accumulated `textures_delta`). *>
	SoftwareRenderer pending;
	<* Builds the renderer (null: none; Rust: `builder: None`). *>
	TestRendererBuilderFn builder;
	void* builder_user;
	<* The renderer, once initialized (destroyed with the lazy renderer). *>
	TestRenderer renderer;
	<* Allocated with `allocator`: `destroy` frees the lazy renderer too. *>
	bool boxed;
	<* Of the lazy renderer and its pending textures (zero: `mem`). *>
	Allocator allocator;
}

<* Handle a `TexturesDelta`: keep it until initialized, else pass it on (Rust: `TestRenderer::handle_delta`). *>
fn void LazyRenderer.handle_delta(&self, TexturesDelta* delta) @dynamic
{
	if (self.initialized)
	{
		self.renderer.handle_delta(delta);
		return;
	}
	self.pending.handle_delta(delta);
}

<*
 Build the renderer on the first call, hand it the textures so far, and render (Rust: `TestRenderer::render`).
 @return? NO_DEFAULT_RENDERER : "or a fault of the renderer"
*>
fn RgbaImage? LazyRenderer.render(&self, Context* ctx, FullOutput* output) @dynamic
{
	if (!self.initialized)
	{
		if (!self.builder) return NO_DEFAULT_RENDERER~;
		TestRenderer renderer = self.builder(self.builder_user);
		self.builder = null;
		@pool()
		{
			TexturesDelta delta;
			delta.init(tmem);
			foreach (&t : self.pending.textures)
			{
				ColorImage image = color_image::new({ t.width, t.height }, t.pixels);
				delta.push(t.id, image_delta::full(image, t.options));
			}
			if (!delta.is_empty()) renderer.handle_delta(&delta);
		};
		self.pending.destroy();
		self.renderer = renderer;
		self.initialized = true;
	}
	return self.renderer.render(ctx, output);
}

<* Pass the eframe setup on, once initialized (Rust: `TestRenderer::setup_eframe`). *>
fn void LazyRenderer.setup_eframe(&self, void* cc, void* frame) @dynamic
{
	if (self.initialized && &self.renderer.setup_eframe) self.renderer.setup_eframe(cc, frame);
}

<* Free the renderer (if built), the kept textures, and the lazy renderer itself if it is boxed (Rust: `Drop`). *>
fn void LazyRenderer.destroy(&self) @dynamic
{
	if (self.initialized)
	{
		self.renderer.destroy();
	}
	else
	{
		self.pending.destroy();
	}
	if (self.boxed) alloc::free(self.allocator ?: mem, self);
}

<* Constructors of `LazyRenderer`. *>
module egui_kittest::lazy_renderer @feat(EGUI_KITTEST & !WASM);
import egui_kittest;

<*
 A lazy renderer that builds its renderer with `builder` on the first render (Rust: `LazyRenderer::new`). Allocated
 with `allocator`, as are the textures it keeps until then.
*>
fn LazyRenderer* new(TestRendererBuilderFn builder, void* user = null, Allocator allocator = mem)
{
	LazyRenderer* r = alloc::new(allocator, LazyRenderer);
	r.builder = builder;
	r.builder_user = user;
	r.boxed = true;
	r.allocator = allocator;
	r.pending.allocator = allocator;
	return r;
}

<* A lazy renderer without a builder: rendering fails with NO_DEFAULT_RENDERER (Rust: `Uninitialized { builder: None }`). *>
fn LazyRenderer* none() => new(null);

<*
 The default lazy renderer (Rust: `LazyRenderer::default`): a `WgpuTestRenderer` with the feature EGUI_WGPU, else
 (unlike Rust, which has no renderer then) a `SoftwareRenderer`.
*>
fn LazyRenderer* default_()
{
	$if $feat(EGUI_WGPU):
		return new(fn TestRenderer(void* u) => (TestRenderer)egui_kittest::wgpu_test_renderer::new());
	$else
		return new(fn TestRenderer(void* u) => (TestRenderer)software_renderer::new_boxed());
	$endif
}
