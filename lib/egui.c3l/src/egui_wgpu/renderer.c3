<*
 egui_wgpu - draws egui's tessellated output with WebGPU (wgpu-native), the C3 analogue of
 Rust's `egui-wgpu` crate.

 Requires the vendor `webgpu` library (not shipped with egui: `c3c vendor-fetch webgpu`, add
 "webgpu" to your dependencies) and the `EGUI_WGPU` feature ("features": ["EGUI_WGPU"] in
 project.json, or `-D EGUI_WGPU`).

 Two levels, like Rust:
 * `Renderer` (this file): pipelines, textures, vertex/index/uniform buffers and paint callbacks.
   Use it inside your own render pass:
   ```
   Renderer renderer = renderer::new(device, surface_format, { .msaa_samples = 1, .dithering = true }, mem);
   foreach (&s : delta.set) renderer.update_texture(device, queue, s.id, &s.delta)!;
   ScreenDescriptor screen = { { w, h }, pixels_per_point };
   webgpu::CommandBuffer[] user_cmd_bufs = renderer.update_buffers(device, queue, encoder, primitives, &screen);
   // ... begin a render pass on `encoder` ...
   renderer.render(pass, primitives, &screen);
   // ... end the pass, submit user_cmd_bufs and then the encoder ...
   foreach (id : delta.free) renderer.free_texture(id);
   ```
 * `Painter` (painter.c3): owns instance, surface, adapter and device for one native window
   (egui_wgpu::winit::Painter); one call per frame: `painter.paint_and_update_textures(...)`.
 * Custom wgpu painting inside egui: `CallbackTrait` and `callback::new_paint_callback` (callback.c3).

 Colour pipeline (egui.wgsl): textures are Rgba8Unorm holding premultiplied sRGBA, vertex colours
 are gamma-space; blending happens in gamma space with ONE, ONE_MINUS_SRC_ALPHA. For an *Srgb
 target format the `fs_main_linear_framebuffer` entry point converts to linear first.
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, emath, ecolor, epaint, egui_wgpu::native, std::collections::list, std::collections::maybe, std::io, std::math @norecurse;

<* The scissor rectangle of a clip rect: nothing of it is visible, so the primitive is skipped. *>
excuse NOTHING_VISIBLE;
<* A texture id the renderer does not know (or a partial update of an unknown texture). *>
excuse TEXTURE_NOT_FOUND;
<* A texture update did not fit the texture or had the wrong number of pixels. *>
excuse INVALID_TEXTURE_UPDATE;
<* A texture is larger than the device allows (see max_texture_side). *>
excuse TEXTURE_TOO_LARGE;
<* A PaintCallback that is not an egui_wgpu::Callback. *>
excuse NOT_A_WGPU_CALLBACK;

<*
 WGSL shader: Rust egui-wgpu's egui.wgsl (gamma-space colours, premultiplied alpha, dithering,
 optional software texture filtering). The vertex colour arrives as unorm8x4, which is what
 egui.wgsl's `unpack_color(u32)` computes.
*>
const String SHADER_WGSL = `
struct VertexOutput {
    @location(0) tex_coord: vec2<f32>,
    @location(1) color: vec4<f32>, // gamma 0-1
    @builtin(position) position: vec4<f32>,
};

struct Locals {
    screen_size: vec2<f32>,
    dithering: u32,                     // 1 if dithering is enabled, 0 otherwise
    predictable_texture_filtering: u32, // 1 to filter textures in the shader
};
@group(0) @binding(0) var<uniform> r_locals: Locals;

// 0-1 noise from the pixel position (Jimenez 2014, "Next Generation Post-Processing in Call of Duty").
fn interleaved_gradient_noise(n: vec2<f32>) -> f32 {
    let f = 0.06711056 * n.x + 0.00583715 * n.y;
    return fract(52.9829189 * fract(f));
}

fn dither_interleaved(rgb: vec3<f32>, levels: f32, frag_coord: vec4<f32>) -> vec3<f32> {
    var noise = interleaved_gradient_noise(frag_coord.xy);
    // scale down the noise slightly to ensure flat colors aren't getting dithered
    noise = (noise - 0.5) * 0.95;
    return rgb + noise / (levels - 1.0);
}

// 0-1 linear  from  0-1 sRGB gamma
fn linear_from_gamma_rgb(srgb: vec3<f32>) -> vec3<f32> {
    let cutoff = srgb < vec3<f32>(0.04045);
    let lower = srgb / vec3<f32>(12.92);
    let higher = pow((srgb + vec3<f32>(0.055)) / vec3<f32>(1.055), vec3<f32>(2.4));
    return select(higher, lower, cutoff);
}

fn position_from_screen(screen_pos: vec2<f32>) -> vec4<f32> {
    return vec4<f32>(
        2.0 * screen_pos.x / r_locals.screen_size.x - 1.0,
        1.0 - 2.0 * screen_pos.y / r_locals.screen_size.y,
        0.0,
        1.0,
    );
}

@vertex
fn vs_main(
    @location(0) a_pos: vec2<f32>,
    @location(1) a_tex_coord: vec2<f32>,
    @location(2) a_color: vec4<f32>, // unorm8x4: sRGBA bytes / 255
) -> VertexOutput {
    var out: VertexOutput;
    out.tex_coord = a_tex_coord;
    out.color = a_color;
    out.position = position_from_screen(a_pos);
    return out;
}

@group(1) @binding(0) var r_tex_color: texture_2d<f32>;
@group(1) @binding(1) var r_tex_sampler: sampler;

const TEX_FLAG_NEAREST: u32 = 1u;
const WRAP_MODE_CLAMP_TO_EDGE: u32 = 0u;
const WRAP_MODE_REPEAT: u32 = 1u;
const WRAP_MODE_MIRRORED_REPEAT: u32 = 2u;

// Texture flags, only read when predictable_texture_filtering is on.
// Bit 0: TEX_FLAG_NEAREST. Bits 1+: one of the WRAP_MODE_* constants.
@group(1) @binding(2) var<uniform> r_tex_flags: vec4<u32>;

fn wrap_texel_coord(coord: vec2<i32>, texture_size: vec2<i32>) -> vec2<i32> {
    let wrap_mode = r_tex_flags[0] >> 1u;
    if wrap_mode == WRAP_MODE_REPEAT {
        return ((coord % texture_size) + texture_size) % texture_size;
    } else if wrap_mode == WRAP_MODE_MIRRORED_REPEAT {
        let period = 2 * texture_size;
        let phase = ((coord % period) + period) % period;
        return min(phase, period - vec2<i32>(1, 1) - phase);
    } else {
        return clamp(coord, vec2<i32>(0, 0), texture_size - vec2<i32>(1, 1));
    }
}

fn sample_texture(in: VertexOutput) -> vec4<f32> {
    if r_locals.predictable_texture_filtering == 0 {
        // Hardware filtering: fast, but varies across GPUs and drivers.
        return textureSample(r_tex_color, r_tex_sampler, in.tex_coord);
    } else {
        let texture_size = vec2<i32>(textureDimensions(r_tex_color, 0));
        let texture_size_f = vec2<f32>(texture_size);

        if (r_tex_flags[0] & TEX_FLAG_NEAREST) != 0u {
            let texel = wrap_texel_coord(vec2<i32>(floor(in.tex_coord * texture_size_f)), texture_size);
            return textureLoad(r_tex_color, texel, 0);
        }

        // Manual bilinear filtering with four taps at pixel centers.
        let pixel_coord = in.tex_coord * texture_size_f - 0.5;
        let pixel_fract = fract(pixel_coord);
        let pixel_floor = vec2<i32>(floor(pixel_coord));

        let p00 = wrap_texel_coord(pixel_floor + vec2<i32>(0, 0), texture_size);
        let p10 = wrap_texel_coord(pixel_floor + vec2<i32>(1, 0), texture_size);
        let p01 = wrap_texel_coord(pixel_floor + vec2<i32>(0, 1), texture_size);
        let p11 = wrap_texel_coord(pixel_floor + vec2<i32>(1, 1), texture_size);

        let tl = textureLoad(r_tex_color, p00, 0);
        let tr = textureLoad(r_tex_color, p10, 0);
        let bl = textureLoad(r_tex_color, p01, 0);
        let br = textureLoad(r_tex_color, p11, 0);

        let top = mix(tl, tr, pixel_fract.x);
        let bottom = mix(bl, br, pixel_fract.x);
        return mix(top, bottom, pixel_fract.y);
    }
}

fn shade(in: VertexOutput) -> vec4<f32> {
    // We expect "normal" textures that are NOT sRGB-aware.
    let tex_gamma = sample_texture(in);
    var out_color_gamma = in.color * tex_gamma;
    // Dither the float color down to eight bits to reduce banding (on the gamma encoded values).
    if r_locals.dithering == 1u {
        let dithered = dither_interleaved(out_color_gamma.rgb, 256.0, in.position);
        out_color_gamma = vec4<f32>(dithered, out_color_gamma.a);
    }
    return out_color_gamma;
}

// For an *Srgb framebuffer: the GPU converts linear -> sRGB when writing.
@fragment
fn fs_main_linear_framebuffer(in: VertexOutput) -> @location(0) vec4<f32> {
    let out_color_gamma = shade(in);
    return vec4<f32>(linear_from_gamma_rgb(out_color_gamma.rgb), out_color_gamma.a);
}

// For a non-sRGB framebuffer (e.g. Bgra8Unorm): blend in gamma space like egui. Preferred.
@fragment
fn fs_main_gamma_framebuffer(in: VertexOutput) -> @location(0) vec4<f32> {
    return shade(in);
}
`;

<* WGSL for epaint::Primitive CLEAR (clear.wgsl): one triangle over the target, limited by the scissor rect. *>
const String CLEAR_WGSL = `
@vertex
fn vs_main(@builtin(vertex_index) index: u32) -> @builtin(position) vec4<f32> {
    let uv = vec2<f32>(f32((index << 1u) & 2u), f32(index & 2u));
    return vec4<f32>(uv * 2.0 - 1.0, 0.0, 1.0);
}

@fragment
fn fs_main() -> @location(0) vec4<f32> {
    return vec4<f32>(0.0);
}
`;

<* Ways to configure the Renderer during creation (egui_wgpu::RendererOptions). *>
struct RendererOptions
{
	<*
	 Set the level of the multisampling anti-aliasing (MSAA). Must be a power-of-two. Higher = more smooth 3D.
	 A value of 0 or 1 turns it off (default). egui already performs anti-aliasing via "feathering"
	 (controlled by epaint's TessellationOptions), but if you are embedding 3D in egui you may want to turn on
	 multisampling.
	*>
	uint msaa_samples;
	<*
	 What format to use for the depth and stencil buffers (the pass's depth/stencil attachment), e.g.
	 DEPTH32_FLOAT_STENCIL8. egui doesn't need depth/stencil, so the default value is UNDEFINED (Rust `None`:
	 no depth or stencil buffers).
	*>
	webgpu::TextureFormat depth_stencil_format;
	<*
	 Controls whether to apply dithering to minimize banding artifacts. Dithering assumes an sRGB output and
	 thus will apply noise to any input value that lies between two 8bit values after applying the sRGB OETF
	 function, i.e. if it's not a whole 8bit value in "gamma space". This means that only inputs from texture
	 interpolation and vertex colors should be affected in practice. Defaults to true.
	*>
	bool dithering;
	<*
	 Perform texture filtering in software (in the shader)? This is useful when you want predictable rendering
	 across different hardware, e.g. for kittest snapshots. Default is false.
	 See also https://github.com/emilk/egui/issues/5295.
	*>
	bool predictable_texture_filtering;
}

<* No MSAA, no depth buffer, dithering on (RendererOptions::default()). *>
const RendererOptions DEFAULT_RENDERER_OPTIONS = { 0, UNDEFINED, true, false };

<* Uniform buffer used when rendering: the uniforms of egui.wgsl (`Locals`). *>
struct UniformBuffer
{
	float[<2>] screen_size_in_points;
	uint dithering;
	<* 1 to do manual filtering for more predictable kittest snapshot images (see https://github.com/emilk/egui/issues/5295). *>
	uint predictable_texture_filtering;
}

<* Information about the screen used for rendering: the size of the render target (egui_wgpu::ScreenDescriptor). *>
struct ScreenDescriptor
{
	<* Size of the window (the target) in physical pixels. *>
	uint[<2>] size_in_pixels;
	<* High-DPI scale factor (physical pixels per egui point). *>
	float pixels_per_point;
}

<* The target size in "logical" points (ScreenDescriptor::screen_size_in_points). *>
fn float[<2>] ScreenDescriptor.screen_size_in_points(&self) => (float[<2>])self.size_in_pixels / self.pixels_per_point;

<* A rect in physical pixel space, used for setting clipping (scissor) rectangles. *>
struct ScissorRect
{
	<* Left edge. *>
	uint x;
	<* Top edge. *>
	uint y;
	<* Width (> 0 when returned by scissor_rect). *>
	uint width;
	<* Height (> 0 when returned by scissor_rect). *>
	uint height;
}

<*
 The scissor rectangle (physical pixels) for a clip rect in points: scaled, rounded to whole
 pixels and clamped to the target, like egui-wgpu's ScissorRect::new.
 @return? NOTHING_VISIBLE
*>
fn ScissorRect? scissor_rect(Rect clip, float pixels_per_point, uint[<2>] target_px)
{
	float x0 = math::clamp(math::round(clip.min.x * pixels_per_point), 0.0f, (float)target_px[0]);
	float y0 = math::clamp(math::round(clip.min.y * pixels_per_point), 0.0f, (float)target_px[1]);
	float x1 = math::clamp(math::round(clip.max.x * pixels_per_point), x0, (float)target_px[0]);
	float y1 = math::clamp(math::round(clip.max.y * pixels_per_point), y0, (float)target_px[1]);
	if (x1 - x0 < 1.0f || y1 - y0 < 1.0f) return NOTHING_VISIBLE~;
	return (ScissorRect){ (uint)x0, (uint)y0, (uint)(x1 - x0), (uint)(y1 - y0) };
}

<* Bytes per vertex: pos (2 x f32), uv (2 x f32), colour (4 x u8). *>
const uint VERTEX_STRIDE = 20;

<* The vertex attributes of epaint::Vertex: pos @0, uv @1, colour @2 (unorm8x4). *>
const native::VertexAttribute[3] VERTEX_ATTRIBUTES = {
	{ FLOAT_32X2, 0, 0 },
	{ FLOAT_32X2, 8, 1 },
	{ UNORM_8X4, 16, 2 },
};

<* True for the *Srgb colour formats, which need the linear fragment entry point. *>
fn bool is_srgb_format(webgpu::TextureFormat format)
{
	switch (format)
	{
		case RGBA8_UNORM_SRGB:
		case BGRA8_UNORM_SRGB:
			return true;
		default:
			return false;
	}
}

<* The fragment entry point of egui.wgsl for a target `format`. *>
fn ZString fragment_entry_point(webgpu::TextureFormat format)
	=> is_srgb_format(format) ? "fs_main_linear_framebuffer" : "fs_main_gamma_framebuffer";

<* Index into Renderer.samplers for a set of TextureOptions. *>
fn usz sampler_index(TextureOptions options) @inline
	=> ((usz)options.magnification.ordinal * 2 + options.minification.ordinal) * 3 + options.wrap_mode.ordinal;

<* The WebGPU filter mode for an egui TextureFilter. *>
fn webgpu::FilterMode to_filter_mode(TextureFilter f) @inline => f == NEAREST ? webgpu::FilterMode.NEAREST : webgpu::FilterMode.LINEAR;

<* The WebGPU address mode for an egui TextureWrapMode. *>
fn webgpu::AddressMode to_address_mode(TextureWrapMode w)
{
	switch (w)
	{
		case CLAMP_TO_EDGE: return CLAMP_TO_EDGE;
		case REPEAT: return REPEAT;
		case MIRRORED_REPEAT: return MIRROR_REPEAT;
	}
}

<* True if two TextureOptions are equal (and so can share a sampler). *>
fn bool options_eq(TextureOptions a, TextureOptions b) @inline
	=> a.magnification == b.magnification && a.minification == b.minification && a.wrap_mode == b.wrap_mode;

<* The next buffer size for `needed` bytes: a power of two, at least `minimum`. *>
fn ulong grow_buffer_size(ulong needed, ulong minimum)
{
	ulong size = minimum;
	while (size < needed) size *= 2;
	return size;
}

<* Set in bit 0 of the texture flags if the sampler uses nearest filtering. Must match TEX_FLAG_NEAREST in egui.wgsl. *>
const uint TEX_FLAG_NEAREST = 1;
<* Wrap modes, stored in bits 1+ of the texture flags. Must match the WRAP_MODE_* constants in egui.wgsl. *>
const uint WRAP_MODE_CLAMP_TO_EDGE = 0;
const uint WRAP_MODE_REPEAT = 1;
const uint WRAP_MODE_MIRRORED_REPEAT = 2;
<* Number of distinct values texture_flags can return. *>
const usz NUM_TEXTURE_FLAGS = 6;

<* The WRAP_MODE_* flag of an egui wrap mode. *>
fn uint wrap_mode_flag(TextureWrapMode wrap_mode)
{
	switch (wrap_mode)
	{
		case CLAMP_TO_EDGE: return WRAP_MODE_CLAMP_TO_EDGE;
		case REPEAT: return WRAP_MODE_REPEAT;
		case MIRRORED_REPEAT: return WRAP_MODE_MIRRORED_REPEAT;
	}
}

<* The WRAP_MODE_* flag of a wgpu address mode. *>
fn uint address_mode_wrap_flag(webgpu::AddressMode address_mode)
{
	switch (address_mode)
	{
		case REPEAT: return WRAP_MODE_REPEAT;
		case MIRROR_REPEAT: return WRAP_MODE_MIRRORED_REPEAT;
		default: return WRAP_MODE_CLAMP_TO_EDGE;
	}
}

<*
 Index into Renderer.texture_flag_buffers: the texture flags read by the shader when
 `predictable_texture_filtering` is on. Bit 0: TEX_FLAG_NEAREST. Bits 1+: one of the WRAP_MODE_* constants.
*>
fn usz texture_flags(bool nearest, uint wrap_mode) @inline => (usz)((nearest ? TEX_FLAG_NEAREST : 0) | (wrap_mode << 1));

<*
 A texture known to the renderer (egui_wgpu::Texture), as Renderer.texture returns it. The
 webgpu objects belong to the renderer.
*>
struct Texture
{
	<* The texture; null if the TextureId is just a handle to a user-provided view (register_native_texture). *>
	webgpu::Texture texture;
	<* Bind group for the texture + sampler (+ texture flags). *>
	webgpu::BindGroup bind_group;
	<* Options describing the sampler used in the bind group; none if the TextureId is just a handle to a user-provided view. *>
	Maybe{TextureOptions} options;
	<* The egui id. *>
	TextureId id;
	<* View of `texture`, or the (referenced) user view. *>
	webgpu::TextureView view;
	<* Size in pixels (0 for user views). *>
	uint[<2>] size;
	<* The sampler made for a user view (released with the texture); null for egui textures. *>
	webgpu::Sampler user_sampler;
}

<* Release a texture's GPU objects; wgpu keeps them alive while submitted work still uses them. *>
fn void Texture.release(&self)
{
	if (self.bind_group) self.bind_group.release();
	if (self.view) self.view.release();
	if (self.texture) self.texture.release();
	if (self.user_sampler) self.user_sampler.release();
	*self = {};
}

<* A growable GPU buffer. *>
struct GpuBuffer
{
	webgpu::Buffer buffer;
	ulong capacity;
}

<* Renderer for an egui based GUI: draws egui primitives with WebGPU (egui_wgpu::Renderer). Create it with renderer::new. *>
struct Renderer
{
	<* Allocates the texture list and the callback resources (given to `renderer::new`). *>
	Allocator allocator;
	webgpu::Device device;
	webgpu::RenderPipeline pipeline;
	<* Draws Primitive CLEAR: overwrites the pixels inside the scissor rect with transparent black, without blending. *>
	webgpu::RenderPipeline clear_pipeline;
	webgpu::PipelineLayout pipeline_layout;
	webgpu::PipelineLayout clear_pipeline_layout;
	webgpu::BindGroupLayout uniform_layout;
	webgpu::BindGroupLayout texture_layout;
	webgpu::BindGroup uniform_bind_group;
	webgpu::Buffer uniform_buffer;
	webgpu::ShaderModule shader;
	webgpu::ShaderModule clear_shader;
	<*
	 Uniform buffers each holding the texture flags (see texture_flags; one 16 byte buffer, binding 2 of the
	 texture bind group), indexed by that flag value. Read by the shader when `predictable_texture_filtering` is on.
	*>
	webgpu::Buffer[NUM_TEXTURE_FLAGS] texture_flag_buffers;
	GpuBuffer vertices;
	GpuBuffer indices;
	webgpu::Sampler[12] samplers;
	<*
	 Egui texture ids with their textures and associated bind groups (texture view + sampler). The texture may
	 be null if the TextureId is just a handle to a user-provided view.
	*>
	List{Texture} textures;
	ulong next_user_texture_id;
	uint max_texture_dim;
	UniformBuffer previous_uniform_buffer_content;
	RendererOptions options;
	<* Packed wgpu-native version, e.g. 0x00130101. *>
	uint wgpu_version;
	<* Storage for resources shared with all invocations of CallbackTrait's methods. See also CallbackTrait. *>
	CallbackResources callback_resources;
}

<* The depth/stencil state of both pipelines for `format` (none for UNDEFINED). *>
fn native::DepthStencilState depth_stencil_state(webgpu::TextureFormat format) @inline
	=> { .format = format, .depth_write_enabled = 0, .depth_compare = ALWAYS,
	     .stencil_front = { ALWAYS, KEEP, KEEP, KEEP }, .stencil_back = { ALWAYS, KEEP, KEEP, KEEP },
	     .stencil_read_mask = ~0u, .stencil_write_mask = ~0u };

<* Release every GPU object of the renderer and the callback resources (idempotent). *>
fn void Renderer.destroy(&self)
{
	if (!self.device) return;
	foreach (&t : self.textures) t.release();
	self.textures.free();
	self.callback_resources.free();
	foreach (s : self.samplers) if (s) s.release();
	foreach (b : self.texture_flag_buffers) if (b) b.release();
	if (self.vertices.buffer) self.vertices.buffer.release();
	if (self.indices.buffer) self.indices.buffer.release();
	if (self.uniform_bind_group) self.uniform_bind_group.release();
	if (self.uniform_buffer) self.uniform_buffer.release();
	if (self.pipeline) self.pipeline.release();
	if (self.clear_pipeline) self.clear_pipeline.release();
	if (self.pipeline_layout) self.pipeline_layout.release();
	if (self.clear_pipeline_layout) self.clear_pipeline_layout.release();
	if (self.texture_layout) self.texture_layout.release();
	if (self.uniform_layout) self.uniform_layout.release();
	if (self.shader) self.shader.release();
	if (self.clear_shader) self.clear_shader.release();
	*self = {};
}

<* The largest texture side the device supports (RawInput.max_texture_side). *>
fn uint Renderer.max_texture_side(&self) => self.max_texture_dim;

<* The (cached) sampler for `options` (Rust: create_sampler). *>
fn webgpu::Sampler Renderer.sampler(&self, TextureOptions options)
{
	usz index = sampler_index(options);
	if (self.samplers[index]) return self.samplers[index];
	webgpu::AddressMode address = to_address_mode(options.wrap_mode);
	self.samplers[index] = self.device.createSampler(&&(webgpu::SamplerDescriptor){
		.label = "egui_sampler",
		.addressModeU = address, .addressModeV = address, .addressModeW = CLAMP_TO_EDGE,
		.magFilter = to_filter_mode(options.magnification),
		.minFilter = to_filter_mode(options.minification),
		.mipmapFilter = NEAREST,
		.lodMaxClamp = 32.0f,
		.maxAnisotropy = 1,
	});
	return self.samplers[index];
}

<* A bind group (group 1) for a texture view, a sampler and the texture flags. *>
fn webgpu::BindGroup Renderer.make_texture_bind_group(&self, webgpu::TextureView view, webgpu::Sampler sampler, usz flags, ZString label)
{
	native::BindGroupEntry[3] entries = {
		{ .binding = 0, .texture_view = view },
		{ .binding = 1, .sampler = sampler },
		{ .binding = 2, .buffer = self.texture_flag_buffers[flags], .size = 16 },
	};
	return native::device_create_bind_group(self.device, &&(native::BindGroupDescriptor){
		.label = label, .layout = self.texture_layout, .entry_count = 3, .entries = &entries });
}

<* A bind group (group 1) for a texture view sampled with `options`. *>
fn webgpu::BindGroup Renderer.texture_bind_group(&self, webgpu::TextureView view, TextureOptions options)
	=> self.make_texture_bind_group(view, self.sampler(options),
	                                texture_flags(options.magnification == NEAREST, wrap_mode_flag(options.wrap_mode)), "egui_texture_bind_group");

<*
 Get the wgpu texture and bind group associated to a texture that has been allocated by egui
 (egui_wgpu::Renderer::texture). This could be used by custom paint hooks (callbacks) to render images that
 have been added through egui's `Context.load_texture`.
 @return? TEXTURE_NOT_FOUND
*>
fn Texture*? Renderer.texture(&self, TextureId id)
{
	foreach (&t : self.textures) if (t.id.eq(id)) return t;
	return TEXTURE_NOT_FOUND~;
}

<*
 Upload a texture delta (egui_wgpu::Renderer::update_texture): a whole image creates (or
 replaces) the texture, a partial one writes the pixels at `delta.pos`. Should be called before `render`.
 @return? TEXTURE_NOT_FOUND : "partial update of an unknown texture"
 @return? TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE
*>
fn void? Renderer.update_texture(&self, webgpu::Device device, webgpu::Queue queue, TextureId id, ImageDelta* delta)
{
	ColorImage* image = &delta.image;
	uint w = (uint)image.size[0];
	uint h = (uint)image.size[1];
	if (w == 0 || h == 0) return;
	if ((usz)image.pixels.len != (usz)w * h) return INVALID_TEXTURE_UPDATE~;
	if (w > self.max_texture_dim || h > self.max_texture_dim) return TEXTURE_TOO_LARGE~;

	Texture* target;
	uint[<2>] pos;
	if (delta.has_pos)
	{
		target = self.texture(id)!;
		pos = { (uint)delta.pos[0], (uint)delta.pos[1] };
		if (!target.texture || pos[0] + w > target.size[0] || pos[1] + h > target.size[1]) return INVALID_TEXTURE_UPDATE~;
		TextureOptions old = target.options.get() ?? delta.options;
		if (!options_eq(old, delta.options))
		{
			target.bind_group.release();
			target.bind_group = self.texture_bind_group(target.view, delta.options);
			target.options = maybe::value{TextureOptions}(delta.options);
		}
	}
	else
	{
		webgpu::Texture texture = device.createTexture(&&(webgpu::TextureDescriptor){
			.label = "egui_texture",
			.usage = { .textureBinding, .copyDestination },
			.dimension = DIMENSION_2D,
			.size = { w, h, 1 },
			.format = RGBA8_UNORM,
			.mipLevelCount = 1,
			.sampleCount = 1,
		});
		webgpu::TextureView view = texture.createView();
		Texture t = { .id = id, .texture = texture, .view = view, .size = { w, h }, .options = maybe::value{TextureOptions}(delta.options) };
		t.bind_group = self.texture_bind_group(view, delta.options);
		if (try existing = self.texture(id))
		{
			existing.release();
			*existing = t;
			target = existing;
		}
		else
		{
			self.textures.push(t);
			target = &self.textures[^1];
		}
	}
	webgpu::ImageCopyTexture dst = { .texture = target.texture, .origin = { pos[0], pos[1], 0 }, .aspect = ALL };
	native::TextureDataLayout layout = { .bytes_per_row = w * 4, .rows_per_image = h };
	native::queue_write_texture(queue, &dst, image.pixels.ptr, (usz)w * h * 4, &layout, &&(webgpu::Extent3D){ w, h, 1 });
}

<* Apply all `set` entries of a TexturesDelta. Frees are separate: see free_textures. *>
fn void? Renderer.update_textures(&self, webgpu::Device device, webgpu::Queue queue, TexturesDelta* delta)
{
	foreach (&s : delta.set) self.update_texture(device, queue, s.id, &s.delta)!;
}

<* Apply the `free` entries of a TexturesDelta (after submitting the frame). *>
fn void Renderer.free_textures(&self, TexturesDelta* delta)
{
	foreach (id : delta.free) self.free_texture(id);
}

<* Forget a texture (egui_wgpu::Renderer::free_texture). Unknown ids are ignored. *>
fn void Renderer.free_texture(&self, TextureId id)
{
	foreach (i, &t : self.textures)
	{
		if (t.id.eq(id))
		{
			t.release();
			self.textures.remove_at(i);
			return;
		}
	}
}

<* The sampler descriptor register_native_texture uses for a filter mode (wgpu's defaults otherwise). *>
fn webgpu::SamplerDescriptor user_sampler_descriptor(webgpu::FilterMode texture_filter) @inline
	=> { .label = "egui_user_image", .magFilter = texture_filter, .minFilter = texture_filter,
	     .addressModeU = CLAMP_TO_EDGE, .addressModeV = CLAMP_TO_EDGE, .addressModeW = CLAMP_TO_EDGE,
	     .mipmapFilter = NEAREST, .lodMaxClamp = 32.0f, .maxAnisotropy = 1 };

<*
 Registers a wgpu texture (view) with a TextureId, with a sampler filtering with `texture_filter`
 (egui_wgpu::Renderer::register_native_texture). This enables the application to reference the texture inside
 an image ui element (`ui.image(id, ...)`). This effectively enables off-screen rendering inside the egui UI.
 The view is referenced (not owned); it must be a 2D view of a texture with the format Rgba8Unorm. Free the id
 with free_texture.
*>
fn TextureId Renderer.register_native_texture(&self, webgpu::Device device, webgpu::TextureView texture, webgpu::FilterMode texture_filter)
	=> self.register_native_texture_with_sampler_options(device, texture, user_sampler_descriptor(texture_filter));

<*
 Registers a wgpu texture (view) with an existing TextureId: points the id at another view
 (egui_wgpu::Renderer::update_egui_texture_from_wgpu_texture). This enables applications to reuse TextureIds.
*>
fn void? Renderer.update_egui_texture_from_wgpu_texture(&self, webgpu::Device device, webgpu::TextureView texture,
                                                        webgpu::FilterMode texture_filter, TextureId id)
	=> self.update_egui_texture_from_wgpu_texture_with_sampler_options(device, texture, user_sampler_descriptor(texture_filter), id);

<*
 Registers a wgpu texture (view) with a TextureId while also accepting custom sampler descriptor options
 (egui_wgpu::Renderer::register_native_texture_with_sampler_options). This allows applications to specify
 individual minification/magnification filters as well as custom mipmap and tiling options. The texture must
 have the format Rgba8Unorm. Any compare function supplied in the sampler descriptor will be ignored.
*>
fn TextureId Renderer.register_native_texture_with_sampler_options(&self, webgpu::Device device, webgpu::TextureView texture,
                                                                   webgpu::SamplerDescriptor sampler_descriptor)
{
	TextureId id = { USER, self.next_user_texture_id++ };
	sampler_descriptor.compare = UNDEFINED;
	webgpu::Sampler sampler = device.createSampler(&sampler_descriptor);
	texture.reference();
	Texture t = { .id = id, .view = texture, .user_sampler = sampler };
	t.bind_group = self.make_texture_bind_group(texture, sampler,
		texture_flags(sampler_descriptor.magFilter == NEAREST, address_mode_wrap_flag(sampler_descriptor.addressModeU)), "egui_user_image");
	self.textures.push(t);
	return id;
}

<*
 Registers a wgpu texture (view) with an existing TextureId while also accepting custom sampler descriptor
 options (egui_wgpu::Renderer::update_egui_texture_from_wgpu_texture_with_sampler_options). This allows
 applications to reuse TextureIds created with custom sampler options.
 @return? TEXTURE_NOT_FOUND
*>
fn void? Renderer.update_egui_texture_from_wgpu_texture_with_sampler_options(&self, webgpu::Device device, webgpu::TextureView texture,
                                                                             webgpu::SamplerDescriptor sampler_descriptor, TextureId id)
{
	Texture* t = self.texture(id)!;
	sampler_descriptor.compare = UNDEFINED;
	webgpu::Sampler sampler = device.createSampler(&sampler_descriptor);
	texture.reference();
	if (t.bind_group) t.bind_group.release();
	if (t.user_sampler) t.user_sampler.release();
	if (t.view) t.view.release();
	t.view = texture;
	t.user_sampler = sampler;
	t.bind_group = self.make_texture_bind_group(texture, sampler,
		texture_flags(sampler_descriptor.magFilter == NEAREST, address_mode_wrap_flag(sampler_descriptor.addressModeU)), "egui_user_image");
}

<* Make sure `b` holds at least `needed` bytes (contents are not kept). *>
fn void Renderer.ensure_capacity(&self, GpuBuffer* b, ulong needed, webgpu::BufferUsage usage, ZString label)
{
	if (b.buffer && b.capacity >= needed) return;
	if (b.buffer) b.buffer.release();
	b.capacity = grow_buffer_size(needed, 1 << 16);
	b.buffer = native::device_create_buffer(self.device, &&(native::BufferDescriptor){ .label = label, .usage = usage, .size = b.capacity });
}

<*
 The egui_wgpu Callback of a PaintCallback.
 @return? NOT_A_WGPU_CALLBACK
*>
fn Callback*? wgpu_callback(PaintCallback* callback) @inline
{
	if (callback.callback.type != Callback::typeid || !callback.callback.ptr) return NOT_A_WGPU_CALLBACK~;
	return (Callback*)callback.callback.ptr;
}

<*
 Uploads the uniform, vertex and index data used by the renderer for `paint_jobs` and runs the
 CallbackTrait prepare and finish_prepare steps of their paint callbacks
 (egui_wgpu::Renderer::update_buffers). Should be called before `render` (before beginning the render pass
 that `render` draws into). Returns all user-defined command buffers gathered from the prepare and
 finish_prepare callbacks (prepare's, then finish_prepare's), allocated with `allocator`; submit them before
 `encoder`'s.
*>
fn webgpu::CommandBuffer[] Renderer.update_buffers(&self, webgpu::Device device, webgpu::Queue queue, webgpu::CommandEncoder encoder,
                                                   ClippedPrimitive[] paint_jobs, ScreenDescriptor* screen_descriptor, Allocator allocator = tmem)
{
	UniformBuffer uniform = {
		screen_descriptor.screen_size_in_points(),
		self.options.dithering ? 1 : 0,
		self.options.predictable_texture_filtering ? 1 : 0,
	};
	if (uniform.screen_size_in_points != self.previous_uniform_buffer_content.screen_size_in_points
	    || uniform.dithering != self.previous_uniform_buffer_content.dithering
	    || uniform.predictable_texture_filtering != self.previous_uniform_buffer_content.predictable_texture_filtering)
	{
		native::queue_write_buffer(queue, self.uniform_buffer, 0, &uniform, UniformBuffer::size);
		self.previous_uniform_buffer_content = uniform;
	}

	usz vertex_count = 0;
	usz index_count = 0;
	usz callback_count = 0;
	foreach (&p : paint_jobs)
	{
		switch (p.primitive.kind)
		{
			case MESH:
				vertex_count += (usz)p.primitive.mesh.vertices.len();
				index_count += (usz)p.primitive.mesh.indices.len();
			case CALLBACK:
				if (@ok(wgpu_callback(&p.primitive.callback)))
				{
					callback_count++;
				}
				else
				{
					io::eprintn("egui_wgpu: unknown paint callback: expected `egui_wgpu::Callback`");
				}
			case CLEAR:
				break;
		}
	}
	if (vertex_count && index_count)
	{
		self.ensure_capacity(&self.vertices, (ulong)vertex_count * VERTEX_STRIDE, { .vertex, .copyDestination }, "egui_vertex_buffer");
		self.ensure_capacity(&self.indices, (ulong)index_count * 4, { .index, .copyDestination }, "egui_index_buffer");
		ulong voff = 0;
		ulong ioff = 0;
		foreach (&p : paint_jobs)
		{
			if (p.primitive.kind != MESH) continue;
			usz nv = (usz)p.primitive.mesh.vertices.len();
			usz ni = (usz)p.primitive.mesh.indices.len();
			if (nv) native::queue_write_buffer(queue, self.vertices.buffer, voff, p.primitive.mesh.vertices.entries, nv * VERTEX_STRIDE);
			if (ni) native::queue_write_buffer(queue, self.indices.buffer, ioff, p.primitive.mesh.indices.entries, ni * 4);
			voff += (ulong)nv * VERTEX_STRIDE;
			ioff += (ulong)ni * 4;
		}
	}
	if (!callback_count) return {};

	CommandBufferList user_cmd_bufs;
	user_cmd_bufs.init(allocator);
	foreach (&p : paint_jobs)
	{
		if (p.primitive.kind != CALLBACK) continue;
		Callback* cb = wgpu_callback(&p.primitive.callback) ?? null;
		if (cb && &cb.callback.prepare)
		{
			cb.callback.prepare(device, queue, screen_descriptor, encoder, &self.callback_resources, &user_cmd_bufs);
		}
	}
	foreach (&p : paint_jobs)
	{
		if (p.primitive.kind != CALLBACK) continue;
		Callback* cb = wgpu_callback(&p.primitive.callback) ?? null;
		if (cb && &cb.callback.finish_prepare)
		{
			cb.callback.finish_prepare(device, queue, encoder, &self.callback_resources, &user_cmd_bufs);
		}
	}
	return user_cmd_bufs.array_view();
}

<* Set the full-target viewport, egui's pipeline, uniforms and buffers (after a callback or clear changed them). *>
fn void Renderer.reset_render_pass(&self, webgpu::RenderPassEncoder render_pass, uint[<2>] target)
{
	render_pass.setViewport(0, 0, (float)target[0], (float)target[1], 0.0f, 1.0f);
	render_pass.setPipeline(self.pipeline);
	render_pass.setBindGroup(0, self.uniform_bind_group);
	if (self.vertices.buffer) native::render_pass_set_vertex_buffer(render_pass, 0, self.vertices.buffer, 0, self.vertices.capacity);
	if (self.indices.buffer) native::render_pass_set_index_buffer(render_pass, self.indices.buffer, UINT32, 0, self.indices.capacity);
}

<*
 Executes the egui renderer onto an existing wgpu render pass (egui_wgpu::Renderer::render): records the
 draw calls for `paint_jobs` into `render_pass`: meshes,
 clear rects, and the CallbackTrait.paint step of paint callbacks, with the viewport set to the
 callback rect. The pass must target the format given to renderer::new and cover
 `screen_descriptor.size_in_pixels`. Always ensure that update_buffers has been called (with the same
 primitives) first. Primitives with an unknown texture or an empty clip rect are skipped.
*>
fn void Renderer.render(&self, webgpu::RenderPassEncoder render_pass, ClippedPrimitive[] paint_jobs, ScreenDescriptor* screen_descriptor)
{
	uint[<2>] target = screen_descriptor.size_in_pixels;
	float ppp = screen_descriptor.pixels_per_point;
	if (target[0] == 0 || target[1] == 0 || ppp <= 0.0f) return;

	bool needs_reset = true;
	webgpu::BindGroup bound = (webgpu::BindGroup)null;
	uint voff = 0;
	uint ioff = 0;
	foreach (&p : paint_jobs)
	{
		if (needs_reset)
		{
			self.reset_render_pass(render_pass, target);
			bound = (webgpu::BindGroup)null;
			needs_reset = false;
		}
		uint nv = p.primitive.kind == MESH ? (uint)p.primitive.mesh.vertices.len() : 0;
		uint ni = p.primitive.kind == MESH ? (uint)p.primitive.mesh.indices.len() : 0;
		defer
		{
			voff += nv;
			ioff += ni;
		}
		ScissorRect? scissor = scissor_rect(p.clip_rect, ppp, target);
		if (catch scissor) continue;
		render_pass.setScissorRect(scissor.x, scissor.y, scissor.width, scissor.height);

		switch (p.primitive.kind)
		{
			case MESH:
				if (!nv || !ni) continue;
				Texture*? texture = self.texture(p.primitive.mesh.texture_id);
				if (catch texture) continue;
				if (texture.bind_group != bound)
				{
					render_pass.setBindGroup(1, texture.bind_group);
					bound = texture.bind_group;
				}
				render_pass.drawIndexed(ni, 1, ioff, (int)voff, 0);
			case CALLBACK:
				Callback*? cb = wgpu_callback(&p.primitive.callback);
				if (catch cb) continue;
				PaintCallbackInfo info = { p.primitive.callback.rect, p.clip_rect, ppp, target };
				ViewportInPixels viewport_px = info.viewport_in_pixels();
				if (viewport_px.width_px > 0 && viewport_px.height_px > 0)
				{
					needs_reset = true;
					// A default viewport covering the callback rect; the callback may set its own.
					render_pass.setViewport((float)viewport_px.left_px, (float)viewport_px.top_px,
					                        (float)viewport_px.width_px, (float)viewport_px.height_px, 0.0f, 1.0f);
					cb.callback.paint(info, render_pass, &self.callback_resources);
				}
			case CLEAR:
				ScissorRect? clear = scissor_rect(p.clip_rect.intersect(p.primitive.clear), ppp, target);
				if (catch clear) continue;
				render_pass.setScissorRect(clear.x, clear.y, clear.width, clear.height);
				render_pass.setPipeline(self.clear_pipeline);
				render_pass.draw(3, 1, 0, 0);
				needs_reset = true;
		}
	}
	render_pass.setScissorRect(0, 0, target[0], target[1]);
}

<* Constructors of `Renderer` (Rust: `Renderer::new`). *>
module egui_wgpu::renderer @feat(EGUI_WGPU);
import webgpu, egui_wgpu, egui_wgpu::native, std::math @norecurse;

<*
 Creates a renderer for an egui UI, for render passes whose colour target is `output_color_format`
 (egui_wgpu::Renderer::new). `output_color_format` should preferably be Rgba8Unorm or Bgra8Unorm, i.e.
 in gamma-space. `device` must outlive the renderer; its texture list and callback resources are allocated with
 `allocator`. Release it with destroy().
*>
fn Renderer new(webgpu::Device device, webgpu::TextureFormat output_color_format, RendererOptions options = egui_wgpu::DEFAULT_RENDERER_OPTIONS,
	Allocator allocator = mem)
{
	Renderer r = { .allocator = allocator, .device = device, .options = options };
	r.textures.init(allocator);
	r.callback_resources.init(allocator);
	r.wgpu_version = native::get_version();

	native::SupportedLimits limits;
	r.max_texture_dim = native::device_get_limits(device, &limits) ? limits.limits.max_texture_dimension_2d : 8192;

	webgpu::ShaderModuleWGSLDescriptor wgsl = { .chain = { .sType = SHADER_MODULE_WGSL_DESCRIPTOR }, .code = (ZString)egui_wgpu::SHADER_WGSL.ptr };
	r.shader = device.createShaderModule(&&(webgpu::ShaderModuleDescriptor){ .next = (webgpu::ChainedStruct*)&wgsl, .label = "egui" });

	// The uniform buffer starts zeroed, which previous_uniform_buffer_content records.
	r.uniform_buffer = native::device_create_buffer(device, &&(native::BufferDescriptor){
		.label = "egui_uniform_buffer", .usage = { .uniform, .copyDestination }, .size = UniformBuffer::size });
	native::BindGroupLayoutEntry uniform_entry = {
		.binding = 0,
		.visibility = { .vertex, .fragment },
		.buffer = { .type = UNIFORM, .min_binding_size = UniformBuffer::size },
	};
	r.uniform_layout = native::device_create_bind_group_layout(device, &&(native::BindGroupLayoutDescriptor){
		.label = "egui_uniform_bind_group_layout", .entry_count = 1, .entries = &uniform_entry });
	native::BindGroupEntry uniform_binding = { .binding = 0, .buffer = r.uniform_buffer, .size = UniformBuffer::size };
	r.uniform_bind_group = native::device_create_bind_group(device, &&(native::BindGroupDescriptor){
		.label = "egui_uniform_bind_group", .layout = r.uniform_layout, .entry_count = 1, .entries = &uniform_binding });

	native::BindGroupLayoutEntry[3] texture_entries = {
		{ .binding = 0, .visibility = { .fragment }, .texture = { .sample_type = FLOAT, .view_dimension = SINGLE_2D } },
		{ .binding = 1, .visibility = { .fragment }, .sampler = { .type = FILTERING } },
		{ .binding = 2, .visibility = { .fragment }, .buffer = { .type = UNIFORM, .min_binding_size = 16 } },
	};
	r.texture_layout = native::device_create_bind_group_layout(device, &&(native::BindGroupLayoutDescriptor){
		.label = "egui_texture_bind_group_layout", .entry_count = 3, .entries = &texture_entries });

	// Filled while mapped at creation: wgpu-native 0.19 drops the device's queue when any handle
	// returned by wgpuDeviceGetQueue is released, so the renderer never takes one of its own.
	for (uint flag = 0; flag < egui_wgpu::NUM_TEXTURE_FLAGS; flag++)
	{
		r.texture_flag_buffers[flag] = native::device_create_buffer(device, &&(native::BufferDescriptor){
			.label = "egui_texture_flags", .usage = { .uniform }, .size = 16, .mapped_at_creation = 1 });
		uint* contents = native::buffer_get_mapped_range(r.texture_flag_buffers[flag], 0, 16);
		*(uint[4]*)contents = { flag, 0, 0, 0 };
		r.texture_flag_buffers[flag].unmap();
	}

	webgpu::BindGroupLayout[2] layouts = { r.uniform_layout, r.texture_layout };
	r.pipeline_layout = device.createPipelineLayout(&&(webgpu::PipelineLayoutDescriptor){
		.label = "egui_pipeline_layout", .bindGroupLayoutCount = 2, .bindGroupLayouts = &layouts });

	native::VertexBufferLayout vertex_layout = {
		.array_stride = egui_wgpu::VERTEX_STRIDE, .step_mode = VERTEX, .attribute_count = 3, .attributes = &egui_wgpu::VERTEX_ATTRIBUTES };
	webgpu::BlendState blend = {
		.color = { ADD, ONE, ONE_MINUS_SRC_ALPHA },
		.alpha = { ADD, ONE_MINUS_DST_ALPHA, ONE },
	};
	webgpu::ColorTargetState target = {
		.format = output_color_format, .blend = &blend, .writeMask = { true, true, true, true } };
	webgpu::FragmentState fragment = {
		.shaderModule = r.shader, .entryPoint = egui_wgpu::fragment_entry_point(output_color_format),
		.targetCount = 1, .targets = &target };
	native::DepthStencilState depth = egui_wgpu::depth_stencil_state(options.depth_stencil_format);
	uint samples = math::max(options.msaa_samples, 1u);
	r.pipeline = native::device_create_render_pipeline(device, &&(native::RenderPipelineDescriptor){
		.label = "egui_pipeline",
		.layout = r.pipeline_layout,
		.vertex = { .shaderModule = r.shader, .entryPoint = "vs_main", .bufferCount = 1, .buffers = (webgpu::VertexBufferLayout*)&vertex_layout },
		.primitive = { .topology = TRIANGLE_LIST, .frontFace = COUNTER_CLOCKWISE, .cullMode = NONE },
		.depth_stencil = options.depth_stencil_format == UNDEFINED ? null : &depth,
		.multisample = { .count = samples, .mask = ~0u },
		.fragment = &fragment,
	});

	// Primitive CLEAR: overwrite the target (no blending) with transparent black.
	webgpu::ShaderModuleWGSLDescriptor clear_wgsl = { .chain = { .sType = SHADER_MODULE_WGSL_DESCRIPTOR }, .code = (ZString)egui_wgpu::CLEAR_WGSL.ptr };
	r.clear_shader = device.createShaderModule(&&(webgpu::ShaderModuleDescriptor){ .next = (webgpu::ChainedStruct*)&clear_wgsl, .label = "egui_clear" });
	r.clear_pipeline_layout = device.createPipelineLayout(&&(webgpu::PipelineLayoutDescriptor){ .label = "egui_clear_pipeline_layout" });
	webgpu::ColorTargetState clear_target = { .format = output_color_format, .writeMask = { true, true, true, true } };
	webgpu::FragmentState clear_fragment = { .shaderModule = r.clear_shader, .entryPoint = "fs_main", .targetCount = 1, .targets = &clear_target };
	r.clear_pipeline = native::device_create_render_pipeline(device, &&(native::RenderPipelineDescriptor){
		.label = "egui_clear_pipeline",
		.layout = r.clear_pipeline_layout,
		.vertex = { .shaderModule = r.clear_shader, .entryPoint = "vs_main" },
		.primitive = { .topology = TRIANGLE_LIST, .frontFace = COUNTER_CLOCKWISE, .cullMode = NONE },
		.depth_stencil = options.depth_stencil_format == UNDEFINED ? null : &depth,
		.multisample = { .count = samples, .mask = ~0u },
		.fragment = &clear_fragment,
	});
	return r;
}

<* Constants of `RendererOptions` (Rust: `RendererOptions::PREDICTABLE`). *>
module egui_wgpu::renderer_options @feat(EGUI_WGPU);
import egui_wgpu;

<* Set options that produce the most predictable output. Useful for image snapshot tests (RendererOptions::PREDICTABLE). *>
const RendererOptions PREDICTABLE = { 1, UNDEFINED, false, true };
