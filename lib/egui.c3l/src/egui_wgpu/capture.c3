<*
 Helpers for capturing screenshots of the UI (Rust egui-wgpu capture.rs): CaptureState renders
 the frame into its own texture, copies it to the surface and to a buffer, and reads the buffer
 back into a ColorImage for ScreenshotCallbacks.
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, emath, ecolor, epaint, egui_wgpu::native, std::io @norecurse;

<* Gets the captured image; the image (and its pixels) is only valid during the call. *>
alias ScreenshotFn = fn void(ColorImage* image, void* user);

<* Who to give a screenshot to (Rust: egui::ScreenshotCallback, which C3 egui does not have). *>
struct ScreenshotCallback
{
	ScreenshotFn complete_fn;
	void* user;
}

<* Hand `image` to the callback (ScreenshotCallback::complete). *>
fn void ScreenshotCallback.complete(&self, ColorImage* image)
{
	if (self.complete_fn) self.complete_fn(image, self.user);
}

<* WGSL: draws one large triangle that copies a texture to the target (texture_copy.wgsl). *>
const String TEXTURE_COPY_WGSL = `
struct VertexOutput {
    @builtin(position) position: vec4<f32>,
};

var<private> positions: array<vec2f, 3> = array<vec2f, 3>(
    vec2f(-1.0, -3.0),
    vec2f(-1.0, 1.0),
    vec2f(3.0, 1.0)
);

@vertex
fn vs_main(@builtin(vertex_index) vertex_index: u32) -> VertexOutput {
    var result: VertexOutput;
    result.position = vec4f(positions[vertex_index], 0.0, 1.0);
    return result;
}

@group(0) @binding(0) var r_color: texture_2d<f32>;

@fragment
fn fs_main(vertex: VertexOutput) -> @location(0) vec4<f32> {
    return textureLoad(r_color, vec2i(vertex.position.xy), 0);
}
`;

<* Bytes per row of a texture copy must be a multiple of this (wgpu::COPY_BYTES_PER_ROW_ALIGNMENT). *>
const uint COPY_BYTES_PER_ROW_ALIGNMENT = 256;

<* Row sizes of a 4 bytes per pixel image, unpadded and padded to COPY_BYTES_PER_ROW_ALIGNMENT. *>
struct BufferPadding
{
	uint unpadded_bytes_per_row;
	uint padded_bytes_per_row;
}

<* The padding for rows of `width` pixels. *>
fn BufferPadding buffer_padding(uint width)
{
	uint unpadded = width * 4;
	uint padded = (unpadded + COPY_BYTES_PER_ROW_ALIGNMENT - 1) / COPY_BYTES_PER_ROW_ALIGNMENT * COPY_BYTES_PER_ROW_ALIGNMENT;
	return { unpadded, padded };
}

<*
 A texture and a buffer for reading the rendered frame back to the cpu (egui_wgpu::CaptureState).

 The texture is required since COPY_SRC is not an allowed usage for the surface texture on all platforms.
 This means that anytime we want to capture the frame, we first render it to this texture, and then we can
 copy it to both the surface texture (via a render pass) and the buffer (via a texture to buffer copy), from
 where we can pull it back to the cpu.

 Since the frame is rendered to this texture and not to the surface, a capture needs no surface texture at
 all: an occluded or minimized window, which has none to give, can still be captured.
 Release it with destroy(). The read-back of a screenshot (`read_screen_rgba`) allocates with `allocator`.
*>
struct CaptureState
{
	<* Allocates the pending read-backs and their pixels (given to `capture_state::new`). *>
	Allocator allocator;
	BufferPadding padding;
	<* The texture the frame is rendered into. *>
	webgpu::Texture texture;
	webgpu::TextureView view;
	webgpu::ShaderModule shader;
	webgpu::RenderPipeline pipeline;
	webgpu::BindGroupLayout bind_group_layout;
	webgpu::BindGroup bind_group;
	webgpu::Extent3D size;
	webgpu::TextureFormat format;
}

<* (Re)create the capture texture and its bind group for `size`. *>
fn void CaptureState.create_texture(&self, webgpu::Device device, webgpu::Extent3D size)
{
	self.release_texture();
	self.texture = device.createTexture(&&(webgpu::TextureDescriptor){
		.label = "egui_screen_capture_texture",
		.usage = { .renderAttachment, .textureBinding, .copySource },
		.dimension = DIMENSION_2D,
		.size = size,
		.format = self.format,
		.mipLevelCount = 1,
		.sampleCount = 1,
	});
	self.size = size;
	self.padding = buffer_padding(size.width);
	self.view = self.texture.createView();
	native::BindGroupEntry entry = { .binding = 0, .texture_view = self.view };
	self.bind_group = native::device_create_bind_group(device, &&(native::BindGroupDescriptor){
		.layout = self.bind_group_layout, .entry_count = 1, .entries = &entry });
}

<* Release the texture, its view and its bind group. *>
fn void CaptureState.release_texture(&self)
{
	if (self.bind_group) self.bind_group.release();
	if (self.view) self.view.release();
	if (self.texture) self.texture.release();
	self.bind_group = (webgpu::BindGroup)null;
	self.view = (webgpu::TextureView)null;
	self.texture = (webgpu::Texture)null;
}

<* Updates the CaptureState (recreates the texture) if the size of the surface has changed (CaptureState::update). *>
fn void CaptureState.update(&self, webgpu::Device device, webgpu::Extent3D size)
{
	if (self.size.width != size.width || self.size.height != size.height || self.size.depthOrArrayLayers != size.depthOrArrayLayers)
	{
		self.create_texture(device, size);
	}
}

<*
 Handles copying from the CaptureState texture to the buffer, and to the surface texture when there is one
 to present to (CaptureState::copy_textures): records a copy of the capture texture into a new buffer and,
 if `output_frame` is not null, a blit of it onto the surface texture. Submit `encoder`, then pass
 the returned buffer to read_screen_rgba to read the data back to the cpu.
 The output frame must have the capture size: call CaptureState.update first.
*>
fn webgpu::Buffer CaptureState.copy_textures(&self, webgpu::Device device, webgpu::SurfaceTexture* output_frame, webgpu::CommandEncoder encoder)
{
	if (output_frame)
	{
		assert(output_frame.texture.getWidth() == self.size.width && output_frame.texture.getHeight() == self.size.height,
		       "texture sizes must match, CaptureState.update was probably not called");
	}
	webgpu::Buffer buffer = native::device_create_buffer(device, &&(native::BufferDescriptor){
		.label = "egui_screen_capture_buffer",
		.size = (ulong)self.padding.padded_bytes_per_row * self.size.height,
		.usage = { .copyDestination, .mapRead },
	});
	native::command_encoder_copy_texture_to_buffer(encoder,
		&&(webgpu::ImageCopyTexture){ .texture = self.texture, .aspect = ALL },
		&&(native::ImageCopyBuffer){ .layout = { .bytes_per_row = self.padding.padded_bytes_per_row, .rows_per_image = self.size.height }, .buffer = buffer },
		&self.size);

	if (output_frame)
	{
		webgpu::TextureView target = output_frame.texture.createView();
		defer target.release();
		native::RenderPassColorAttachment color = { .view = target, .load_op = CLEAR, .store_op = STORE, .clear_value = { 0, 0, 0, 0 } };
		webgpu::RenderPassEncoder pass = native::begin_render_pass(encoder, &&(native::RenderPassDescriptor){
			.label = "texture_copy", .color_attachment_count = 1, .color_attachments = &color });
		pass.setPipeline(self.pipeline);
		pass.setBindGroup(0, self.bind_group);
		pass.draw(3, 1, 0, 0);
		native::render_pass_end(pass);
		pass.release();
	}
	return buffer;
}

<* What a pending read_screen_rgba needs when its buffer is mapped. *>
struct PendingReadback
{
	<* The allocator of this record, its `callbacks` copy and the pixel buffers (the CaptureState's). *>
	Allocator allocator;
	webgpu::Buffer buffer;
	BufferPadding padding;
	uint width;
	uint height;
	char[4] to_rgba;
	ScreenshotCallback[] callbacks;
}

<*
 Read the buffer returned from copy_textures back to the cpu and hand the image to every callback
 (CaptureState::read_screen_rgba). Takes over `buffer`. This function is non-blocking: the callbacks
 get the data when it's ready, i.e. when wgpu maps the buffer during a later device poll
 (native::device_poll). Make sure to call this after the encoder has been submitted. Only Rgba8Unorm and Bgra8Unorm captures can be read.
*>
fn void CaptureState.read_screen_rgba(&self, webgpu::Buffer buffer, ScreenshotCallback[] callbacks)
{
	char[4] to_rgba;
	switch (self.format)
	{
		case RGBA8_UNORM: to_rgba = { 0, 1, 2, 3 };
		case BGRA8_UNORM: to_rgba = { 2, 1, 0, 3 };
		default:
			io::eprintfn("egui_wgpu: the screen can't be captured unless the surface format is Rgba8Unorm or Bgra8Unorm; it is %s", self.format);
			buffer.release();
			return;
	}
	Allocator allocator = self.allocator;
	PendingReadback* pending = alloc::new(allocator, PendingReadback, {
		.allocator = allocator, .buffer = buffer, .padding = self.padding, .width = self.size.width, .height = self.size.height,
		.to_rgba = to_rgba, .callbacks = alloc::clone_slice(allocator, callbacks) });
	buffer.mapAsync(READ, 0, (usz)self.padding.padded_bytes_per_row * self.size.height, &on_screen_mapped, pending);
}

<* mapAsync callback of read_screen_rgba: convert the rows, call the callbacks, free everything. *>
fn void on_screen_mapped(webgpu::BufferMapAsyncStatus status, void* data)
{
	PendingReadback* p = data;
	defer
	{
		p.buffer.release();
		alloc::free(p.allocator, p.callbacks.ptr);
		alloc::free(p.allocator, p);
	}
	if (status != SUCCESS)
	{
		io::eprintfn("egui_wgpu: failed to map buffer for reading: %s", status);
		return;
	}
	usz size = (usz)p.padding.padded_bytes_per_row * p.height;
	char* mapped = native::buffer_get_const_mapped_range(p.buffer, 0, size);
	if (!mapped)
	{
		io::eprintn("egui_wgpu: failed to get mapped range for reading");
		p.buffer.unmap();
		return;
	}
	Color32[] pixels = alloc::new_array(p.allocator, Color32, (sz)p.width * (sz)p.height);
	defer alloc::free(p.allocator, pixels.ptr);
	char[] row = alloc::new_array(p.allocator, char, (sz)p.padding.unpadded_bytes_per_row);
	defer alloc::free(p.allocator, row.ptr);
	for (uint y = 0; y < p.height; y++)
	{
		// Copy each row out in one go: mapped memory may be uncached and slow to read byte by byte.
		row[..] = mapped[(usz)y * p.padding.padded_bytes_per_row:p.padding.unpadded_bytes_per_row];
		for (uint x = 0; x < p.width; x++)
		{
			char[] c = row[x * 4:4];
			pixels[(usz)y * p.width + x] = { c[p.to_rgba[0]], c[p.to_rgba[1]], c[p.to_rgba[2]], c[p.to_rgba[3]] };
		}
	}
	p.buffer.unmap();
	ColorImage image = color_image::new({ (sz)p.width, (sz)p.height }, pixels);
	foreach (&cb : p.callbacks) cb.complete(&image);
}

<* Release the GPU objects (idempotent). *>
fn void CaptureState.destroy(&self)
{
	self.release_texture();
	if (self.bind_group_layout) self.bind_group_layout.release();
	if (self.pipeline) self.pipeline.release();
	if (self.shader) self.shader.release();
	*self = {};
}

<* Constructors of `CaptureState` (Rust: `CaptureState::new`). *>
module egui_wgpu::capture_state @feat(EGUI_WGPU);
import webgpu, egui_wgpu, egui_wgpu::native @norecurse;

<*
 A capture state for a surface of `size` and `format`: those of the surface we would otherwise render to
 (CaptureState::new). Screenshot read-backs allocate with `allocator`.
*>
fn CaptureState new(webgpu::Device device, webgpu::Extent3D size, webgpu::TextureFormat format, Allocator allocator = mem)
{
	CaptureState s = { .allocator = allocator, .format = format };
	webgpu::ShaderModuleWGSLDescriptor wgsl = { .chain = { .sType = SHADER_MODULE_WGSL_DESCRIPTOR }, .code = (ZString)egui_wgpu::TEXTURE_COPY_WGSL.ptr };
	s.shader = device.createShaderModule(&&(webgpu::ShaderModuleDescriptor){ .next = (webgpu::ChainedStruct*)&wgsl, .label = "texture_copy" });
	webgpu::ColorTargetState target = { .format = format, .writeMask = { true, true, true, true } };
	webgpu::FragmentState fragment = { .shaderModule = s.shader, .entryPoint = "fs_main", .targetCount = 1, .targets = &target };
	s.pipeline = native::device_create_render_pipeline(device, &&(native::RenderPipelineDescriptor){
		.label = "texture_copy",
		.vertex = { .shaderModule = s.shader, .entryPoint = "vs_main" },
		.primitive = { .topology = TRIANGLE_LIST, .frontFace = COUNTER_CLOCKWISE, .cullMode = NONE },
		.multisample = { .count = 1, .mask = ~0u },
		.fragment = &fragment,
	});
	s.bind_group_layout = s.pipeline.getBindGroupLayout(0);
	s.create_texture(device, size);
	return s;
}
