<*
 Render the harness with wgpu (Rust: `egui_kittest/src/wgpu.rs` and `texture_to_image.rs`), through `egui_wgpu` and
 wgpu-native. Only built with the feature EGUI_WGPU (add `--lib webgpu` and the `src/egui_wgpu` and
 `src/raw_window_handle` sources); without it the harness renders with the `SoftwareRenderer`.

 The GPU output is not byte-identical to the `SoftwareRenderer` (and differs between GPUs and drivers), so snapshots
 rendered with it need the `threshold` / `max_failed_pixels` of `SnapshotOptions`.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM & EGUI_WGPU);
import egui, epaint, emath, ecolor, webgpu, egui_wgpu, egui_wgpu::native, egui_wgpu::render_state, egui_wgpu::wgpu_setup,
	egui_wgpu::wgpu_configuration, egui_wgpu::renderer_options, egui_wgpu::wgpu_setup_create_new, std::io, std::time;

<* Ways to configure the wgpu renderer (Rust: `egui_wgpu::RendererOptions`). *>
alias RendererOptions = egui_wgpu::RendererOptions;

<* egui_wgpu's `RendererOptions::PREDICTABLE`, the harness default. *>
fn RendererOptions predictable_render_options() => renderer_options::PREDICTABLE;

<* The wgpu device could not be created (Rust: the "Failed to create render state" panic, as a fault). *>
excuse WGPU_UNAVAILABLE;
<* Waiting for the GPU timed out (Rust: `PollError`). *>
excuse WGPU_POLL_TIMEOUT;

<*
 Timeout for waiting on the GPU to finish rendering, in milliseconds (Rust: `WAIT_TIMEOUT`).

 Windows will reset native drivers after 2 seconds of being stuck (known was TDR - timeout detection & recovery).
 However, software rasterizers like lavapipe may not do that and take longer if there's a lot of work in flight.
 In the end, what we really want to protect here against is undetected errors that lead to device loss
 and therefore infinite waits.
*>
const long WAIT_TIMEOUT_MS = 10_000;

<* Prefer software rasterizers, then discrete GPUs (Rust: the `native_adapter_selector` of `default_wgpu_setup`). *>
fn webgpu::Adapter? select_test_adapter(webgpu::Adapter[] adapters, webgpu::Surface surface, void* user) @private
{
	if (!adapters.len) return egui_wgpu::CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR~;
	webgpu::Adapter best = adapters[0];
	int best_rank = int::max;
	foreach (a : adapters)
	{
		webgpu::AdapterProperties info;
		a.getProperties(&info);
		int backend;
		switch (info.backendType)
		{
			case METAL: backend = 0;
			case VULKAN: backend = 1;
			case D3_D12: backend = 2;
			case OPENGL: case OPENGL_ES: backend = 4;
			case WEBGPU: backend = 6;
			default: backend = 7;
		}
		int device;
		switch (info.adapterType)
		{
			case CPU: device = 0; // CPU is the best for our purposes!
			case DISCRETE_GPU: device = 1;
			default: device = 2;
		}
		int rank = device * 16 + backend;
		if (rank < best_rank)
		{
			best_rank = rank;
			best = a;
		}
	}
	return best;
}

<* Default wgpu setup used for the wgpu renderer: no display handle, software rasterizers preferred (Rust: `default_wgpu_setup`). *>
fn egui_wgpu::WgpuSetup default_wgpu_setup()
{
	// No display handle needed for headless testing — we don't present to a window.
	egui_wgpu::WgpuSetupCreateNew setup = wgpu_setup_create_new::without_display_handle();
	setup.native_adapter_selector = &select_test_adapter;
	return wgpu_setup::create_new(setup);
}

<*
 Create a headless render state (Rust: `create_render_state`). It holds the only reference to its wgpu instance:
 `destroy` releases both.
 @return? WGPU_UNAVAILABLE
*>
fn egui_wgpu::RenderState? create_render_state(egui_wgpu::WgpuSetup setup, RendererOptions options)
{
	egui_wgpu::WgpuConfiguration config = wgpu_configuration::default_();
	config.wgpu_setup = setup;
	webgpu::Instance instance = setup.new_instance();
	if (!instance) return WGPU_UNAVAILABLE~;
	egui_wgpu::RenderState? rs = render_state::create(&config, instance, (webgpu::Surface)null, options);
	// The render state keeps its own reference to the instance (Rust: an `Arc`).
	instance.release();
	if (catch rs) return WGPU_UNAVAILABLE~;
	return rs;
}

<* Utility to render snapshots from a `Harness` using `egui_wgpu` (Rust: `WgpuTestRenderer`). *>
struct WgpuTestRenderer (TestRenderer)
{
	egui_wgpu::RenderState render_state;
	<* Allocated with `allocator`: `destroy` frees the renderer too. *>
	bool boxed;
	<* Of the renderer itself and the rendered images (zero: `mem`). *>
	Allocator allocator;
}

<* The render state (eframe.c3 hands it to `eframe::CreationContext.wgpu_render_state`, like Rust's `setup_eframe`). *>
fn egui_wgpu::RenderState* WgpuTestRenderer.wgpu_render_state(&self) => &self.render_state;

<* Handle a `TexturesDelta` by updating the renderer's textures (Rust: `TestRenderer::handle_delta`). *>
fn void WgpuTestRenderer.handle_delta(&self, TexturesDelta* delta) @dynamic
{
	egui_wgpu::Renderer* renderer = self.render_state.renderer;
	foreach (&s : delta.set)
	{
		if (catch err = renderer.update_texture(self.render_state.device, self.render_state.queue, s.id, &s.delta))
		{
			io::eprintfn("egui_kittest: failed to update texture %s: %s", s.id, err);
		}
	}
	foreach (id : delta.free) renderer.free_texture(id);
}

<* Wait for the device, at most `WAIT_TIMEOUT_MS`. *>
fn void? poll_until(webgpu::Device device, bool* done) @private
{
	Clock start = clock::now();
	while (!*done)
	{
		native::device_poll(device, 1);
		if (start.mark().to_ms() > WAIT_TIMEOUT_MS) return WGPU_POLL_TIMEOUT~;
	}
}

<*
 Render the `Harness` and return the resulting image (Rust: `TestRenderer::render` and `texture_to_image`).
 The image is allocated with the renderer's allocator.
 @return? RENDER_ZERO_SIZE, WGPU_POLL_TIMEOUT
*>
fn RgbaImage? WgpuTestRenderer.render(&self, Context* ctx, FullOutput* output) @dynamic => @pool()
{
	webgpu::Device device = self.render_state.device;
	webgpu::Queue queue = self.render_state.queue;
	egui_wgpu::Renderer* renderer = self.render_state.renderer;
	float ppp = ctx.pixels_per_point();
	Vec2 size = ctx.content_rect().size() * ppp;
	uint width = round_to_u32(size.x);
	uint height = round_to_u32(size.y);
	if (width == 0 || height == 0) return RENDER_ZERO_SIZE~;
	egui_wgpu::ScreenDescriptor screen = { { width, height }, ppp };

	ClippedPrimitiveList tessellated = ctx.tessellate(output.shapes.array_view(), ppp);
	ClippedPrimitive[] prims = tessellated.array_view();

	webgpu::CommandEncoder encoder = device.createCommandEncoder();
	webgpu::CommandBuffer[] user_buffers = renderer.update_buffers(device, queue, encoder, prims, &screen, tmem);

	webgpu::Texture texture = device.createTexture(&&(webgpu::TextureDescriptor){
		.label = "Egui Texture", .usage = { .renderAttachment, .copySource }, .dimension = DIMENSION_2D,
		.size = { width, height, 1 }, .format = self.render_state.target_format, .mipLevelCount = 1, .sampleCount = 1 });
	defer texture.release();
	webgpu::TextureView view = texture.createView();
	defer view.release();

	native::RenderPassColorAttachment color = { .view = view, .load_op = CLEAR, .store_op = STORE, .clear_value = { 0, 0, 0, 0 } };
	webgpu::RenderPassEncoder pass = native::begin_render_pass(encoder, &&(native::RenderPassDescriptor){
		.color_attachment_count = 1, .color_attachments = &color });
	renderer.render(pass, prims, &screen);
	native::render_pass_end(pass);
	pass.release();

	// Rust: `texture_to_image`.
	BufferDimensions dims = buffer_dimensions(width, height);
	usz buffer_size = (usz)(dims.padded_bytes_per_row * height);
	webgpu::Buffer readback = native::device_create_buffer(device, &&(native::BufferDescriptor){
		.label = "Texture to bytes output buffer", .usage = { .mapRead, .copyDestination }, .size = buffer_size });
	defer readback.release();
	native::command_encoder_copy_texture_to_buffer(encoder,
		&&(webgpu::ImageCopyTexture){ .texture = texture, .aspect = ALL },
		&&(native::ImageCopyBuffer){ .layout = { .bytes_per_row = (uint)dims.padded_bytes_per_row, .rows_per_image = height }, .buffer = readback },
		&&(webgpu::Extent3D){ width, height, 1 });
	webgpu::CommandBuffer commands = encoder.finish();
	encoder.release();
	foreach (b : user_buffers)
	{
		queue.submit(1, &b);
		b.release();
	}
	queue.submit(1, &commands);
	commands.release();

	bool done;
	readback.mapAsync(READ, 0, buffer_size, fn (webgpu::BufferMapAsyncStatus status, void* data) {
		*(bool*)data = true;
	}, &done);
	poll_until(device, &done)!;
	char* mapped = native::buffer_get_const_mapped_range(readback, 0, buffer_size);
	Allocator allocator = self.allocator ?: mem;
	char[] pixels = dims.unpad(allocator, mapped[:(sz)buffer_size]);
	readback.unmap();
	if (self.render_state.target_format == BGRA8_UNORM || self.render_state.target_format == BGRA8_UNORM_SRGB)
	{
		for (usz i = 0; i < pixels.len; i += 4) @swap(pixels[i], pixels[i + 2]);
	}
	return { width, height, pixels, allocator };
}

<* Release the render state (and the renderer itself if it is boxed). *>
fn void WgpuTestRenderer.destroy(&self) @dynamic
{
	self.render_state.destroy();
	if (self.boxed) alloc::free(self.allocator ?: mem, self);
}

<* Configures the `RendererOptions` used by this harness's wgpu renderer (default: PREDICTABLE). Rust: `HarnessBuilder::with_render_options`. *>
fn HarnessBuilder HarnessBuilder.with_render_options(self, RendererOptions options)
{
	self.render_options = options;
	return self;
}

<*
 Enable wgpu rendering with a default setup suitable for testing (Rust: `HarnessBuilder::wgpu`): a
 `WgpuTestRenderer` with the builder's render options. Panics if no wgpu device can be created.
*>
fn HarnessBuilder HarnessBuilder.wgpu(self) => self.renderer(wgpu_test_renderer::with_render_options(self.render_options));

<* Enable wgpu rendering with the given setup (Rust: `HarnessBuilder::wgpu_setup`). Panics if no wgpu device can be created. *>
fn HarnessBuilder HarnessBuilder.wgpu_setup(self, egui_wgpu::WgpuSetup setup) => self.renderer(wgpu_test_renderer::from_setup(setup));

<* Constructors of `WgpuTestRenderer` (heap allocated; `destroy` frees them). *>
module egui_kittest::wgpu_test_renderer @feat(EGUI_KITTEST & !WASM & EGUI_WGPU);
import egui_kittest, egui_wgpu, webgpu, epaint;

<*
 A renderer with the given setup and options, or WGPU_UNAVAILABLE (Rust has no fallible constructor: it panics).
 @return? egui_kittest::WGPU_UNAVAILABLE
*>
fn WgpuTestRenderer*? try_new(egui_wgpu::WgpuSetup setup = egui_kittest::default_wgpu_setup(), egui_kittest::RendererOptions options = egui_kittest::predictable_render_options(), Allocator allocator = mem)
{
	egui_wgpu::RenderState rs = egui_kittest::create_render_state(setup, options)!;
	WgpuTestRenderer* r = alloc::new(allocator, WgpuTestRenderer);
	*r = { rs, true, allocator };
	return r;
}

<* Create a new `WgpuTestRenderer` with the default setup (Rust: `WgpuTestRenderer::new`). Panics without a wgpu device. *>
fn WgpuTestRenderer* new() => try_new()!!;

<* Create a new `WgpuTestRenderer` with the given setup (Rust: `WgpuTestRenderer::from_setup`). *>
fn WgpuTestRenderer* from_setup(egui_wgpu::WgpuSetup setup) => try_new(setup)!!;

<* Create a new `WgpuTestRenderer` with custom render options (Rust: `WgpuTestRenderer::with_render_options`). *>
fn WgpuTestRenderer* with_render_options(egui_kittest::RendererOptions options) => try_new(options: options)!!;

<*
 Create a new `WgpuTestRenderer` from an existing `RenderState`, which it takes over (Rust:
 `WgpuTestRenderer::from_render_state`).
 @require !@ok(render_state.renderer.texture(epaint::TEXTURE_DEFAULT)) : "The RenderState passed in has been used before, pass in a fresh RenderState instead."
*>
fn WgpuTestRenderer* from_render_state(egui_wgpu::RenderState render_state, Allocator allocator = mem)
{
	WgpuTestRenderer* r = alloc::new(allocator, WgpuTestRenderer);
	*r = { render_state, true, allocator };
	return r;
}
