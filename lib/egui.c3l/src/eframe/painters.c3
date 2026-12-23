<*
 The renderers eframe's runner can paint with (NativeOptions.renderer), each a thin wrapper with
 the same methods around one painter crate, used generically by `eframe::runner`:
   VulkanPainter  egui_vulkan (feature EGUI_VULKAN)
   GlowPainter    egui_glow   (EGUI_GLOW)
   WgpuPainter    egui_wgpu   (EGUI_WGPU)
*>
module eframe @feat(!WASM & EGUI_VULKAN);
import egui, emath, ecolor, epaint, egui_vulkan, vulkan::vk;

<* egui_vulkan::Painter for the runner. *>
struct VulkanPainter
{
	egui_vulkan::Painter painter;
	WindowSurface surface;
}

<* Which preparation the window needs: Vulkan surfaces through the window library when it has them. *>
fn GraphicsApi VulkanPainter.graphics_api(&self) => VULKAN;
<* Which Renderer this is. *>
fn Renderer VulkanPainter.renderer(&self) => VULKAN;

<* PainterOptions.create_surface → the window backend's callback. *>
fn egui_vulkan::VkSurfaceKHR vk_surface_trampoline(vk::VkInstance instance, void* user) @local
{
	WindowSurface* s = user;
	return (egui_vulkan::VkSurfaceKHR)s.vk_create_surface((uptr)instance, s.vk_user);
}

<*
 Create the Vulkan instance, device and swapchain for the window.
 @return? UNSUPPORTED_BACKEND : "the window offers neither a Vulkan surface nor a native handle"
*>
fn void? VulkanPainter.init(&self, WindowSurface surface, NativeOptions* options, bool transparent, Allocator allocator = mem)
{
	self.surface = surface;
	egui_vulkan::PainterOptions po = { .vsync = options.vsync, .validation = options.validation, .transparent = transparent };
	if (surface.vk_create_surface)
	{
		po.create_surface = &vk_surface_trampoline;
		po.create_surface_user = &self.surface;
		po.extra_instance_extensions = surface.vk_instance_extensions;
	}
	else if (!surface.handle.is_valid())
	{
		return UNSUPPORTED_BACKEND~;
	}
	self.painter.init(surface.handle, po, allocator)!;
}

<* Largest texture side the GPU supports. *>
fn sz VulkanPainter.max_texture_side(&self) => (sz)self.painter.max_texture_side();
<* True if the swapchain blends with the desktop. *>
fn bool VulkanPainter.is_transparent(&self) => self.painter.is_transparent();
<* GPU name (allocated with `allocator`). *>
fn String VulkanPainter.adapter_name(&self, Allocator allocator) => self.painter.adapter_name(allocator);
<* Clear, upload textures, draw, present. *>
fn void? VulkanPainter.paint(&self, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
	=> self.painter.paint_and_update_textures(size_px, pixels_per_point, clear, primitives, delta);
<* Wait for the GPU and free everything. *>
fn void VulkanPainter.destroy(&self) => self.painter.destroy();

<* One device, a surface + swapchain per window: egui viewports can be real windows. *>
fn bool VulkanPainter.supports_viewports(&self) => true;
<*
 Create the surface and swapchain of another viewport's window. `surface` must stay valid until `remove_viewport`
 (it is the user data of the Vulkan surface callback).
 @return? UNSUPPORTED_BACKEND : "the window offers neither a Vulkan surface nor a native handle"
*>
fn void? VulkanPainter.add_viewport(&self, ulong viewport_id, WindowSurface* surface)
{
	if (surface.vk_create_surface)
	{
		self.painter.add_viewport(viewport_id, surface.handle, &vk_surface_trampoline, surface)!;
		return;
	}
	if (!surface.handle.is_valid()) return UNSUPPORTED_BACKEND~;
	self.painter.add_viewport(viewport_id, surface.handle)!;
}
<* Free the surface and swapchain of a viewport (before its window is destroyed). *>
fn void VulkanPainter.remove_viewport(&self, ulong viewport_id) => self.painter.remove_viewport(viewport_id);
<* Clear, upload textures, draw, present into a viewport added with `add_viewport` (a zero size only updates textures). *>
fn void? VulkanPainter.paint_viewport(&self, ulong viewport_id, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
	=> self.painter.paint_viewport(viewport_id, size_px, pixels_per_point, clear, primitives, delta);
<* Nothing renderer-specific in Frame for Vulkan. *>
fn void VulkanPainter.fill_frame(&self, Frame* frame) {}
<* Nothing renderer-specific in CreationContext for Vulkan. *>
fn void VulkanPainter.fill_creation_context(&self, CreationContext* cc) {}

// ---------------------------------------------------------------------------

module eframe @feat(!WASM & EGUI_GLOW);
import egui, emath, ecolor, epaint, egui_glow;

<* egui_glow::Painter for the runner (the window presents with swap_buffers). *>
struct GlowPainter
{
	egui_glow::Painter painter;
	bool transparent;
}

<* Which preparation the window needs: an OpenGL context. *>
fn GraphicsApi GlowPainter.graphics_api(&self) => OPENGL;
<* Which Renderer this is. *>
fn Renderer GlowPainter.renderer(&self) => GLOW;

<*
 Load OpenGL and build the shaders, in the window's (current) context.
 @return? UNSUPPORTED_BACKEND : "the window has no OpenGL context"
*>
fn void? GlowPainter.init(&self, WindowSurface surface, NativeOptions* options, bool transparent, Allocator allocator = mem)
{
	if (!surface.gl_get_proc_address) return UNSUPPORTED_BACKEND~;
	self.transparent = transparent;
	self.painter.init(surface.gl_get_proc_address, "", options.glow_options.shader_version, options.dithering, allocator)!;
}

<* GL_MAX_TEXTURE_SIZE. *>
fn sz GlowPainter.max_texture_side(&self) => self.painter.max_texture_side();
<* NativeOptions.transparent (GL can not tell whether the compositor blends). *>
fn bool GlowPainter.is_transparent(&self) => self.transparent;
<* GL_RENDERER (allocated with `allocator`). *>
fn String GlowPainter.adapter_name(&self, Allocator allocator) => self.painter.renderer_name().copy(allocator);

<* Clear, upload textures, draw (the runner then swaps buffers). *>
fn void? GlowPainter.paint(&self, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
{
	if (size_px[0] && size_px[1]) self.painter.clear(size_px, egui_glow::color32_to_gamma_rgba(clear));
	self.painter.paint_and_update_textures(size_px, pixels_per_point, primitives, delta)!;
}
<* Free the GL objects. *>
fn void GlowPainter.destroy(&self) => self.painter.destroy();

<* Child windows share the root window's GL objects: egui viewports can be real windows. *>
fn bool GlowPainter.supports_viewports(&self) => true;
<* Nothing to create: the window shares the root's GL context (its per-context objects are made on first paint). *>
fn void? GlowPainter.add_viewport(&self, ulong viewport_id, WindowSurface* surface) {}
<* Delete the viewport's per-context objects; its window's context is current. *>
fn void GlowPainter.remove_viewport(&self, ulong viewport_id) => self.painter.remove_viewport(viewport_id);
<* Clear, upload textures, draw into a viewport's window, whose context is current (the runner then swaps buffers). *>
fn void? GlowPainter.paint_viewport(&self, ulong viewport_id, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
{
	if (size_px[0] && size_px[1]) self.painter.clear(size_px, egui_glow::color32_to_gamma_rgba(clear));
	self.painter.paint_viewport(viewport_id, size_px, pixels_per_point, primitives, delta)!;
}
<* Frame.gl / register_native_glow_texture. *>
fn void GlowPainter.fill_frame(&self, Frame* frame) => frame.glow_painter_ = &self.painter;
<* CreationContext.gl / get_proc_address. *>
fn void GlowPainter.fill_creation_context(&self, CreationContext* cc)
{
	cc.gl = self.painter.gl();
	cc.get_proc_address = self.painter.gl();
}

// ---------------------------------------------------------------------------

module eframe @feat(!WASM & EGUI_WGPU);
import egui, emath, ecolor, epaint, raw_window_handle, webgpu, egui_wgpu, egui_wgpu::painter, egui_wgpu::wgpu_configuration, egui_wgpu::wgpu_setup;

<* egui_wgpu::Painter for the runner. *>
struct WgpuPainter
{
	egui_wgpu::Painter painter;
	<* The window's handle, also the EguiDisplayHandle of the wgpu setup. *>
	NativeWindowHandle handle;
}

<* Which preparation the window needs: none, WebGPU uses the native handle. *>
fn GraphicsApi WgpuPainter.graphics_api(&self) => NONE;
<* Which Renderer this is. *>
fn Renderer WgpuPainter.renderer(&self) => WGPU;

<*
 Create the WebGPU instance, surface, adapter and device for the window (like eframe's
 WgpuWinitApp: vsync -> AutoVsync, else AutoNoVsync).
 @return? UNSUPPORTED_BACKEND : "the window backend can not give a native handle (e.g. GLFW on macOS)"
*>
fn void? WgpuPainter.init(&self, WindowSurface surface, NativeOptions* options, bool transparent, Allocator allocator = mem)
{
	if (!surface.handle.is_valid()) return UNSUPPORTED_BACKEND~;
	self.handle = surface.handle;
	egui_wgpu::WgpuConfiguration config = options.wgpu_options;
	if (!config.on_surface_status) config = wgpu_configuration::default_().with_surface_config(config.surface);
	config.wgpu_setup = wgpu_setup::from_display_handle((egui_wgpu::EguiDisplayHandle)&self.handle);
	// Rust eframe: RendererOptions from NativeOptions.multisampling / depth_buffer / stencil_buffer / dithering.
	egui_wgpu::RendererOptions ro = egui_wgpu::DEFAULT_RENDERER_OPTIONS;
	ro.msaa_samples = options.multisampling > 0 ? options.multisampling : 1;
	ro.depth_stencil_format = egui_wgpu::depth_format_from_bits(options.depth_buffer, options.stencil_buffer) ?? webgpu::TextureFormat.UNDEFINED;
	ro.dithering = options.dithering;
	self.painter = egui_wgpu::painter::new(config, transparent, ro, allocator);
	defer catch self.painter.destroy();
	self.painter.set_window(self.handle)!;
}

<* Largest texture side of the device. *>
fn sz WgpuPainter.max_texture_side(&self) => (sz)(self.painter.max_texture_side() ?? 2048);
<* True if the surface blends with the desktop. *>
fn bool WgpuPainter.is_transparent(&self) => self.painter.is_transparent();
<* Adapter name (allocated with `allocator`). *>
fn String WgpuPainter.adapter_name(&self, Allocator allocator) => self.painter.adapter_name(allocator);
<* Resize the surface if needed, then clear, upload textures, draw, present (a zero size only updates textures). *>
fn void? WgpuPainter.paint(&self, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
{
	uint[<2>] size = { (uint)size_px[0], (uint)size_px[1] };
	if (!size[0] || !size[1])
	{
		if (!delta) return;
		egui_wgpu::RenderState* rs = self.painter.render_state()!;
		rs.renderer.update_textures(rs.device, rs.queue, delta)!;
		rs.renderer.free_textures(delta);
		return;
	}
	if (self.painter.surface_size() != size) self.painter.on_window_resized(size[0], size[1]);
	self.painter.paint_and_update_textures(pixels_per_point, clear.to_normalized_gamma_f32(), primitives, delta)!;
}
<* Free everything. *>
fn void WgpuPainter.destroy(&self) => self.painter.destroy();

<* A surface per window (Rust egui-wgpu's `SurfaceState` per viewport): egui viewports can be real windows. *>
fn bool WgpuPainter.supports_viewports(&self) => true;
<*
 Create the surface of another viewport's window (Rust: `Painter::set_window(viewport_id, Some(window))`).
 @return? UNSUPPORTED_BACKEND : "the window backend can not give a native handle"
*>
fn void? WgpuPainter.add_viewport(&self, ulong viewport_id, WindowSurface* surface)
{
	if (!surface.handle.is_valid()) return UNSUPPORTED_BACKEND~;
	self.painter.add_viewport(viewport_id, surface.handle)!;
}
<* Free a viewport's surface (Rust: `Painter::set_window(viewport_id, None)`). *>
fn void WgpuPainter.remove_viewport(&self, ulong viewport_id) => self.painter.remove_viewport(viewport_id);
<* Resize the viewport's surface if needed, then clear, upload textures, draw, present (a zero size only updates textures). *>
fn void? WgpuPainter.paint_viewport(&self, ulong viewport_id, sz[2] size_px, float pixels_per_point, Color32 clear, ClippedPrimitive[] primitives, TexturesDelta* delta)
{
	uint[<2>] size = { (uint)size_px[0], (uint)size_px[1] };
	if (!size[0] || !size[1])
	{
		if (!delta) return;
		egui_wgpu::RenderState* rs = self.painter.render_state()!;
		rs.renderer.update_textures(rs.device, rs.queue, delta)!;
		rs.renderer.free_textures(delta);
		return;
	}
	if (self.painter.viewport_surface_size(viewport_id) != size) self.painter.on_viewport_resized(viewport_id, size[0], size[1]);
	self.painter.paint_viewport(viewport_id, pixels_per_point, clear.to_normalized_gamma_f32(), primitives, delta)!;
}
<* Frame.wgpu_render_state / wgpu_surface_config. *>
fn void WgpuPainter.fill_frame(&self, Frame* frame) => frame.wgpu_painter_ = &self.painter;
<* CreationContext.wgpu_render_state. *>
fn void WgpuPainter.fill_creation_context(&self, CreationContext* cc) => cc.wgpu_render_state = self.painter.render_state() ?? null;
