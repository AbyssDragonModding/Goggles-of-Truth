<*
 egui_web paint commands: one compact command buffer per frame for the JavaScript painter
 (WebGPU, like egui-wgpu, or WebGL2) in web/egui.js.

 Portable (no JavaScript calls) so it can be tested natively; web.c3 hands the buffer to JS.

 The buffer is a list of little-endian 32-bit words. Every command starts with its opcode:

   BEGIN        1, width_px, height_px, clear_rgba, pixels_per_point (f32 bits),
                   vertices_ptr, vertex_count, indices_ptr, index_count
   SET_TEXTURE  2, kind, id_lo, id_hi, has_pos, x, y, w, h, mag_filter, min_filter, wrap, pixels_ptr
   DRAW         3, kind, id_lo, id_hi, clip_x, clip_y, clip_w, clip_h, first_index, index_count
   FREE_TEXTURE 4, kind, id_lo, id_hi
   CALLBACK     5, index, viewport_x, viewport_y, viewport_w, viewport_h, clip_x, clip_y, clip_w, clip_h
   END          0

 Commands come in that order: BEGIN, all SET_TEXTUREs, all DRAWs and CALLBACKs (in primitive
 order), all FREE_TEXTUREs, END (egui-wgpu also frees textures after painting).
 A CALLBACK is an `egui_web::CallbackFn` paint callback: egui.js sets the viewport (the callback
 rect, top-left origin, in physical pixels) and the scissor (the clip rect), calls the wasm export
 `egui_paint_callback(index)`, which runs `PaintCommands.run_callback(index)`, and then restores
 egui's painting state. The viewport is `PaintCallbackInfo.viewport_in_pixels()`, which is clamped
 to the canvas. Vertices are epaint::Vertex (20 bytes: pos in
 points, uv, premultiplied sRGBA color); all meshes share one vertex and one u32 index buffer,
 and indices are already offset to the shared vertex buffer, so a DRAW only needs an index range.
 Pixels are premultiplied sRGBA bytes (rgba8unorm). The clip rect is in physical pixels, clamped
 to the target. Colors are in gamma space and blended as premultiplied alpha.
*>
module egui_web;
import egui, emath, ecolor, epaint, std::io, std::collections::list, std::math @norecurse;

<* Opcode: end of the command buffer. *>
const uint CMD_END = 0;
<* Opcode: start a frame (target size, clear color, shared vertex/index buffers). *>
const uint CMD_BEGIN = 1;
<* Opcode: create (full image) or patch (`has_pos`) a texture. *>
const uint CMD_SET_TEXTURE = 2;
<* Opcode: draw an index range with a texture and a clip rect. *>
const uint CMD_DRAW = 3;
<* Opcode: free a texture after painting. *>
const uint CMD_FREE_TEXTURE = 4;
<* Opcode: run a paint callback with a viewport and a clip rect. *>
const uint CMD_CALLBACK = 5;

<*
 The custom painting of a `CallbackFn` (Rust: egui_glow's `Fn(PaintCallbackInfo, &Painter)` /
 egui-wgpu's `CallbackTrait::paint`, as used by eframe on the web). It runs inside egui's frame
 with the viewport set to `info.viewport_in_pixels()` and the scissor set to
 `info.clip_rect_in_pixels()`. The browser graphics objects are JavaScript values, so the
 callback draws through the app's own JS imports (`run(url, { imports })` in web/egui.js); during
 the call `paintCallbackContext()` from egui.js returns them: `{ api: "webgpu", device, pass,
 format }` or `{ api: "webgl2", gl }`. egui's state is restored afterwards.
*>
alias CallbackFnFn = fn void(PaintCallbackInfo info, void* user);

<*
 A callback for custom rendering inside egui on the web (Rust: `egui_glow::CallbackFn` /
 `egui_wgpu::Callback` with eframe's web painter): put a pointer to it in an
 `epaint::PaintCallback` and add that (`ui.painter().add(shape::paint_callback(rect,
 &my_callback))`). Callbacks of other types are skipped with a warning. The CallbackFn
 (and `user`) must stay alive until the frame is painted.
*>
struct CallbackFn
{
	CallbackFnFn f;
	void* user;
}

<* A paint callback of the frame being painted, with what it is called with. *>
struct CallbackJob
{
	CallbackFn* callback;
	PaintCallbackInfo info;
}

<* The reusable buffers of one frame's paint commands (heap allocated, kept between frames). *>
struct PaintCommands
{
	List{uint} words;
	List{Vertex} vertices;
	List{uint} indices;
	List{CallbackJob} callbacks;     // indexed by the CALLBACK commands
	bool warned_unsupported_callback;
}

<* Allocate the (empty) buffers with `allocator` (each list remembers it). Free with `free`. *>
fn void PaintCommands.init(&self, Allocator allocator = mem)
{
	self.words.init(allocator);
	self.vertices.init(allocator);
	self.indices.init(allocator);
	self.callbacks.init(allocator);
}

<* Free the buffers. *>
fn void PaintCommands.free(&self)
{
	self.words.free();
	self.vertices.free();
	self.indices.free();
	self.callbacks.free();
}

<* Pack a color as the little-endian word r | g << 8 | b << 16 | a << 24. *>
fn uint pack_color(Color32 c) @inline => (uint)c[0] | (uint)c[1] << 8 | (uint)c[2] << 16 | (uint)c[3] << 24;

<* The 32-bit address of `ptr` (wasm32 addresses; truncated elsewhere). *>
macro uint addr(ptr) => (uint)(uptr)ptr;

<* Append a TextureId as three words: kind, low and high 32 bits of the id. *>
fn void PaintCommands.push_texture_id(&self, TextureId id)
{
	self.words.push((uint)id.kind.ordinal);
	self.words.push((uint)id.id);
	self.words.push((uint)(id.id >> 32));
}

<*
 Clip rect in physical pixels, rounded and clamped to the target like egui-wgpu.
 Returns { x, y, w, h }; w or h is 0 when nothing is visible.
*>
fn uint[<4>] clip_rect_px(Rect clip, float pixels_per_point, uint[<2>] size_px)
{
	Vec2 size = (Vec2)size_px;
	Vec2 min = math::clamp(math::round(clip.min * pixels_per_point), (Vec2){ 0, 0 }, size);
	Vec2 max = math::clamp(math::round(clip.max * pixels_per_point), min, size);
	uint[<2>] pos = (uint[<2>])min;
	uint[<2>] extent = (uint[<2>])(max - min);
	return { pos.x, pos.y, extent.x, extent.y };
}

<*
 Build the commands for one frame: upload `textures_delta.set`, draw `primitives`, then free
 `textures_delta.free`. The buffers stay valid until the next `encode`.
 @param size_px : "the canvas size in physical pixels"
 @param clear : "the clear color (premultiplied sRGBA)"
*>
fn void PaintCommands.encode(&self, uint[<2>] size_px, float pixels_per_point, Color32 clear,
                             ClippedPrimitive[] primitives, TexturesDelta* textures_delta)
{
	self.words.clear();
	self.vertices.clear();
	self.indices.clear();
	self.callbacks.clear();

	// Merge all meshes into one vertex and one index buffer first (their addresses go in BEGIN).
	foreach (&p : primitives)
	{
		if (p.primitive.kind != MESH) continue;
		uint base = (uint)self.vertices.len();
		foreach (v : p.primitive.mesh.vertices) self.vertices.push(v);
		foreach (i : p.primitive.mesh.indices) self.indices.push(base + i);
	}

	self.words.push(CMD_BEGIN);
	self.words.push(size_px[0]);
	self.words.push(size_px[1]);
	self.words.push(pack_color(clear));
	self.words.push(bitcast(pixels_per_point, uint));
	self.words.push(addr(self.vertices.entries));
	self.words.push((uint)self.vertices.len());
	self.words.push(addr(self.indices.entries));
	self.words.push((uint)self.indices.len());

	foreach (&s : textures_delta.set)
	{
		ImageDelta* d = &s.delta;
		self.words.push(CMD_SET_TEXTURE);
		self.push_texture_id(s.id);
		self.words.push(d.has_pos ? 1 : 0);
		self.words.push((uint)d.pos[0]);
		self.words.push((uint)d.pos[1]);
		self.words.push((uint)d.image.size[0]);
		self.words.push((uint)d.image.size[1]);
		self.words.push((uint)d.options.magnification.ordinal);
		self.words.push((uint)d.options.minification.ordinal);
		self.words.push((uint)d.options.wrap_mode.ordinal);
		self.words.push(addr(d.image.pixels.ptr));
	}

	uint first_index = 0;
	foreach (&p : primitives)
	{
		if (p.primitive.kind == CALLBACK)
		{
			self.encode_callback(p, pixels_per_point, size_px);
			continue;
		}
		if (p.primitive.kind != MESH) continue; // clear rects are not supported here
		uint count = (uint)p.primitive.mesh.indices.len();
		uint[<4>] clip = clip_rect_px(p.clip_rect, pixels_per_point, size_px);
		if (count > 0 && clip[2] > 0 && clip[3] > 0)
		{
			self.words.push(CMD_DRAW);
			self.push_texture_id(p.primitive.mesh.texture_id);
			foreach (c : clip) self.words.push(c);
			self.words.push(first_index);
			self.words.push(count);
		}
		first_index += count;
	}

	foreach (id : textures_delta.free)
	{
		self.words.push(CMD_FREE_TEXTURE);
		self.push_texture_id(id);
	}
	self.words.push(CMD_END);
}

<*
 Append a CALLBACK command for an `egui_web::CallbackFn` primitive (others are skipped with a
 warning), unless its viewport or clip rect is empty.
*>
fn void PaintCommands.encode_callback(&self, ClippedPrimitive* p, float pixels_per_point, uint[<2>] size_px)
{
	PaintCallback* callback = &p.primitive.callback;
	if (callback.callback.type != CallbackFn::typeid || !callback.callback.ptr)
	{
		if (!self.warned_unsupported_callback)
		{
			self.warned_unsupported_callback = true;
			io::eprintn("egui_web: unsupported render callback, expected egui_web::CallbackFn");
		}
		return;
	}
	if (!callback.rect.is_positive()) return;
	PaintCallbackInfo info = { callback.rect, p.clip_rect, pixels_per_point, size_px };
	ViewportInPixels vp = info.viewport_in_pixels();
	uint[<4>] clip = clip_rect_px(p.clip_rect, pixels_per_point, size_px);
	if (vp.width_px <= 0 || vp.height_px <= 0 || clip[2] == 0 || clip[3] == 0) return;
	self.words.push(CMD_CALLBACK);
	self.words.push((uint)self.callbacks.len());
	self.words.push((uint)vp.left_px);
	self.words.push((uint)vp.top_px);
	self.words.push((uint)vp.width_px);
	self.words.push((uint)vp.height_px);
	foreach (c : clip) self.words.push(c);
	self.callbacks.push({ (CallbackFn*)callback.callback.ptr, info });
}

<*
 Run paint callback `index` of the encoded frame (what egui.js asks for through the wasm export
 `egui_paint_callback` while it paints a CALLBACK command). Unknown indices are ignored.
*>
fn void PaintCommands.run_callback(&self, uint index)
{
	if ((usz)index >= (usz)self.callbacks.len()) return;
	CallbackJob job = self.callbacks[(sz)index];
	if (job.callback.f) job.callback.f(job.info, job.callback.user);
}

<* Constructors of `CallbackFn` (Rust: `CallbackFn::new`). *>
module egui_web::callback_fn;
import egui_web;

<* A paint callback that calls `callback(info, user)` (Rust: `egui_glow::CallbackFn::new`). *>
fn CallbackFn new(CallbackFnFn callback, void* user = null) => { callback, user };
