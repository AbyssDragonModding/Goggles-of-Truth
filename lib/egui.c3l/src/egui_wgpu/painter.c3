<*
 egui_wgpu::Painter - everything needed to paint egui with wgpu into native windows, one per egui
 viewport (Rust egui_wgpu::winit::Painter): instance, RenderState (adapter, device, queue, Renderer),
 and per viewport a surface with its MSAA and depth targets; screenshots. The windows are not owned:
 pass a raw_window_handle::NativeWindowHandle (Win32 HWND, Xlib Window or a macOS CAMetalLayer).

 ```
 Painter painter = painter::new(wgpu_configuration::default_(), false, egui_wgpu::DEFAULT_RENDERER_OPTIONS);
 defer painter.destroy();
 painter.set_window(window.native_handle())!;     // the ROOT viewport: creates its surface and the RenderState
 painter.add_viewport(child_id, child.native_handle())!;   // another window (egui viewport), same device
 // on resize:
 painter.on_window_resized(width_px, height_px);   // ROOT; on_viewport_resized(child_id, w, h) for others
 // each frame, per viewport:
 painter.paint_and_update_textures(ppp, clear_color, primitives, &textures_delta)!;   // ROOT
 painter.paint_viewport(child_id, ppp, clear_color, child_primitives, &child_textures_delta)!;
 // after handling the viewport output:
 painter.gc_viewports(active_viewport_ids);
 ```
 Viewport ids are `ulong`s (`(ulong)egui::ViewportId`; egui_wgpu does not import egui), ROOT_VIEWPORT_ID (0) is
 the root viewport. The methods without a viewport id are shorthands for ROOT.
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, emath, ecolor, epaint, raw_window_handle, egui_wgpu::native, std::io, std::math, std::time, std::time::clock @norecurse;
import std::collections::list, egui_wgpu::topmost_visual @norecurse;

<* The id of the root viewport (`egui::viewport_id::ROOT`). *>
const ulong ROOT_VIEWPORT_ID = 0;

<* The device reported a fatal surface error (out of memory or device lost). *>
excuse SURFACE_ERROR;
<* The RenderState is not created yet: set_window was not called (Rust: `None`). *>
excuse NO_RENDER_STATE;
<* The painter has no surface for that viewport (add_viewport / set_window was not called for it). *>
excuse NO_SURFACE;
<*
 The adapter of the painter's RenderState (picked for the first window) can not present to the surface of a later
 window, or not in the painter's target format.
*>
excuse INCOMPATIBLE_SURFACE;

<* Number of uncaptured WebGPU errors reported so far (all devices). *>
uint g_error_count @local;

<* Number of uncaptured WebGPU (validation/out-of-memory) errors reported so far. *>
fn uint error_count() => g_error_count;

<* Uncaptured-error callback: print and count the error instead of panicking. *>
fn void on_uncaptured_error(webgpu::ErrorType type, ZString message, void* user_data)
{
	g_error_count++;
	io::eprintfn("egui_wgpu: %s error: %s", type, message);
}

<*
 Create a WebGPU surface for a native window.
 @return? HANDLE_ERROR : "the handle is empty"
 @return? CREATE_SURFACE_ERROR
*>
fn webgpu::Surface? create_surface(webgpu::Instance instance, NativeWindowHandle handle)
{
	if (!handle.is_valid()) return HANDLE_ERROR~;
	webgpu::SurfaceDescriptorFromWindowsHWND hwnd = {
		.chain = { .sType = SURFACE_DESCRIPTOR_FROM_WINDOWS_HWND }, .hinstance = (webgpu::HInstance)handle.display, .hwnd = (webgpu::WindowsHWND)(uptr)handle.window };
	webgpu::SurfaceDescriptorFromXlibWindow xlib = {
		.chain = { .sType = SURFACE_DESCRIPTOR_FROM_XLIB_WINDOW }, .display = (webgpu::X11Display)handle.display, .window = (webgpu::X11Window)handle.window };
	webgpu::SurfaceDescriptorFromMetalLayer metal = {
		.chain = { .sType = SURFACE_DESCRIPTOR_FROM_METAL_LAYER }, .layer = (webgpu::MetalLayer)handle.display };
	webgpu::ChainedStruct* chain;
	switch (handle.kind)
	{
		case WIN32: chain = &hwnd.chain;
		case XLIB: chain = &xlib.chain;
		case METAL: chain = &metal.chain;
	}
	webgpu::Surface surface = instance.createSurface(&&(webgpu::SurfaceDescriptor){ .next = chain, .label = "egui" });
	if (!surface) return CREATE_SURFACE_ERROR~;
	return surface;
}

<*
 `wanted` if the surface supports it; for a no-vsync mode the other no-vsync mode
 (IMMEDIATE <-> MAILBOX), else FIFO, which is always supported (like wgpu's Auto* modes).
*>
fn webgpu::PresentMode supported_present_mode(webgpu::PresentMode[] modes, webgpu::PresentMode wanted)
{
	foreach (m : modes) if (m == wanted) return wanted;
	webgpu::PresentMode other = wanted == IMMEDIATE ? MAILBOX : wanted == MAILBOX ? IMMEDIATE : FIFO;
	foreach (m : modes) if (m == other) return other;
	return FIFO;
}

<*
 The alpha mode for a surface: AUTO if not `transparent`, else one that keeps the alpha, if the surface
 supports one (premultiplied first), or AUTO with a warning if there is none (Painter::alpha_mode).
*>
fn webgpu::CompositeAlphaMode transparent_alpha_mode(webgpu::CompositeAlphaMode[] modes, bool transparent)
{
	if (!transparent) return AUTO;
	foreach (m : modes) if (m == PREMULTIPLIED) return PREMULTIPLIED;
	foreach (m : modes) if (m == UNPREMULTIPLIED) return UNPREMULTIPLIED;
	io::eprintn("egui_wgpu: a transparent surface was requested, but the surface does not support a CompositeAlphaMode with transparency");
	return AUTO;
}

<*
 The size a window's surface should have, in physical pixels: the area egui lays out over, i.e. its
 client area (egui_wgpu::winit::surface_size). For a CAMetalLayer, its drawable size.
*>
fn uint[<2>] surface_size(NativeWindowHandle window)
{
	if (!window.is_valid()) return { 0, 0 };
	switch (window.kind)
	{
		case WIN32:
			$if $feat(WIN32):
				int[4] rect;
				if (!native::get_client_rect((void*)(uptr)window.window, &rect)) return { 0, 0 };
				return { (uint)math::max(rect[2] - rect[0], 0), (uint)math::max(rect[3] - rect[1], 0) };
			$else
				return { 0, 0 };
			$endif
		case XLIB:
			$if $feat(LINUX):
				ulong root;
				int x;
				int y;
				uint w;
				uint h;
				uint border;
				uint depth;
				if (!native::x_get_geometry(window.display, window.window, &root, &x, &y, &w, &h, &border, &depth)) return { 0, 0 };
				return { w, h };
			$else
				return { 0, 0 };
			$endif
		case METAL:
			$if $feat(MACOS):
				double[<2>] size = native::metal_layer_drawable_size(window.display);
				return { (uint)size[0], (uint)size[1] };
			$else
				return { 0, 0 };
			$endif
	}
}


<* One window surface of the Painter (Rust: SurfaceState). *>
struct SurfaceState
{
	webgpu::Surface surface;
	<* The window the surface was made for (to recreate it). *>
	NativeWindowHandle window;
	bool transparent;
	webgpu::CompositeAlphaMode alpha_mode;
	uint width;
	uint height;
	bool resizing;
	<* See Painter.set_viewport_present_with_transaction. *>
	bool present_with_transaction;
	bool needs_reconfigure;
	bool needs_recreate;
	<* The visual the surface presents into, above the window's child windows (Rust: `topmost_visual`; none if invalid). *>
	TopmostVisual topmost_visual;
}

<* Shows the swap chain in the topmost visual, if there is one (Rust: `SurfaceState::commit_topmost_visual`). *>
fn void SurfaceState.commit_topmost_visual(&self)
{
	if (!self.topmost_visual.is_valid()) return;
	if (catch err = self.topmost_visual.commit()) io::eprintfn("egui_wgpu: failed to commit the topmost visual: %s", err);
}

<* Makes a Metal surface present in the current Core Animation transaction, or not. Does nothing for other surfaces. *>
fn void SurfaceState.update_present_with_transaction(&self)
{
	$if $feat(MACOS):
		if (self.window.kind == METAL && self.window.display)
		{
			native::metal_layer_set_presents_with_transaction(self.window.display, self.resizing || self.present_with_transaction);
		}
	$endif
}

<* Release the surface (unconfigure it first if it was configured). *>
fn void SurfaceState.release(&self)
{
	if (self.surface)
	{
		if (self.width && self.height) self.surface.unconfigure();
		self.surface.release();
	}
	self.topmost_visual.destroy();   // after the surface that presents into it
	*self = {};
}

<*
 Everything the Painter keeps per viewport: its SurfaceState and its depth and MSAA targets (Rust: the entries of
 `surfaces`, `depth_texture_view` and `msaa_texture_view` for one ViewportId).
*>
struct ViewportSurface
{
	ulong viewport_id;
	SurfaceState state;
	webgpu::Texture depth_texture;
	webgpu::TextureView depth_texture_view;
	webgpu::Texture msaa_texture;
	webgpu::TextureView msaa_texture_view;
}

<* Release the depth and MSAA targets. *>
fn void ViewportSurface.release_targets(&self)
{
	if (self.depth_texture_view) self.depth_texture_view.release();
	if (self.depth_texture) self.depth_texture.release();
	if (self.msaa_texture_view) self.msaa_texture_view.release();
	if (self.msaa_texture) self.msaa_texture.release();
	self.depth_texture_view = (webgpu::TextureView)null;
	self.depth_texture = (webgpu::Texture)null;
	self.msaa_texture_view = (webgpu::TextureView)null;
	self.msaa_texture = (webgpu::Texture)null;
}

<* Release the surface and the targets. *>
fn void ViewportSurface.release(&self)
{
	self.release_targets();
	self.state.release();
}

<*
 Everything you need to paint egui with wgpu into native windows (egui_wgpu::winit::Painter).
 Create it with painter::new, then call set_window (ROOT) and add_viewport (other viewports). Alternatively you
 can use Renderer directly.

 NOTE: all egui viewports share the same painter: one instance, RenderState (adapter, device, queue, Renderer and
 its textures) and target format, with a surface and depth/MSAA targets per viewport.
*>
struct Painter
{
	<* Allocates the surface list, the RenderState and the screenshot read-backs (given to `painter::new`). *>
	Allocator allocator;
	WgpuConfiguration config;
	RendererOptions options;
	bool support_transparent_backbuffer;
	<* Created on the first screenshot (capture_state.texture is null until then); shared by all viewports. *>
	CaptureState screen_capture_state;
	webgpu::Instance instance;
	<* Created by the first set_window / add_viewport (render_state.instance is null until then). *>
	RenderState render_state_;
	<* The surfaces of the viewports (Rust: `surfaces: ViewportIdMap<SurfaceState>`), allocated with `allocator`. *>
	List{ViewportSurface} surfaces;
}

<*
 Get the RenderState (egui_wgpu::winit::Painter::render_state). Fails if the render state has not been
 initialized yet.
 @return? NO_RENDER_STATE : "set_window was not called yet"
*>
fn RenderState*? Painter.render_state(&self)
{
	if (!self.render_state_.instance) return NO_RENDER_STATE~;
	return &self.render_state_;
}

<*
 The surface and targets of `viewport_id`. The pointer is valid until a viewport is added or removed.
 @return? NO_SURFACE : "no surface for that viewport"
*>
fn ViewportSurface*? Painter.viewport_surface(&self, ulong viewport_id)
{
	foreach (&vs : self.surfaces)
	{
		if (vs.viewport_id == viewport_id) return vs;
	}
	return NO_SURFACE~;
}

<* True if the painter has a surface for `viewport_id`. *>
fn bool Painter.has_viewport(&self, ulong viewport_id) => @ok(self.viewport_surface(viewport_id));

<* How many viewports have a surface. *>
fn sz Painter.viewport_count(&self) => self.surfaces.len();

<* The surface configuration (present mode, frame latency) the surfaces are configured with (Painter::surface_config). *>
fn SurfaceConfig Painter.surface_config(&self) => self.config.surface;

<*
 Change the surface configuration (present mode, frame latency) at runtime (Painter::set_surface_config).
 All surfaces are reconfigured before the next paint. This is cheap to call every frame.
*>
fn void Painter.set_surface_config(&self, SurfaceConfig surface_config)
{
	if (self.config.surface == surface_config) return;
	self.config.surface = surface_config;
	foreach (&vs : self.surfaces) vs.state.needs_reconfigure = true;
}

<*
 Makes the surface of `viewport_id` keep its alpha, or makes it opaque again (Painter::set_transparent). A surface
 that keeps its alpha shows what is behind it where egui paints nothing or clears it: the window's background, or a
 view below egui's surface. A surface starts out with the `support_transparent_backbuffer` passed to painter::new.
 Call this after the viewport got its surface, since it does nothing for a viewport without one. The surface is
 reconfigured before the next paint. This is cheap to call every frame.
*>
fn void Painter.set_viewport_transparent(&self, ulong viewport_id, bool transparent)
{
	if (!self.render_state_.instance) return;
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs || vs.state.transparent == transparent) return;
	vs.state.transparent = transparent;
	vs.state.alpha_mode = self.alpha_mode(vs.state.surface, transparent);
	vs.state.needs_reconfigure = true;
}

<* set_viewport_transparent for the ROOT viewport. *>
fn void Painter.set_transparent(&self, bool transparent) => self.set_viewport_transparent(ROOT_VIEWPORT_ID, transparent);

<*
 Presents the frames of `viewport_id` together with the changes to the native views of its window, or stops doing
 so (Painter::set_present_with_transaction). Use this when a native view must move in step with what egui paints;
 otherwise the frame can appear after the view has moved. On macOS with Metal this sets the CAMetalLayer's
 presentsWithTransaction, which adds a frame of latency; it does nothing on other platforms. Does nothing for a
 viewport without a surface. The surface is reconfigured before the next paint. This is cheap to call every frame.
*>
fn void Painter.set_viewport_present_with_transaction(&self, ulong viewport_id, bool present_with_transaction)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs || vs.state.present_with_transaction == present_with_transaction) return;
	vs.state.present_with_transaction = present_with_transaction;
	vs.state.update_present_with_transaction();
	vs.state.needs_reconfigure = true;
}

<* set_viewport_present_with_transaction for the ROOT viewport. *>
fn void Painter.set_present_with_transaction(&self, bool present_with_transaction)
	=> self.set_viewport_present_with_transaction(ROOT_VIEWPORT_ID, present_with_transaction);

<* The alpha mode for `surface` (see transparent_alpha_mode) (Painter::alpha_mode). *>
fn webgpu::CompositeAlphaMode Painter.alpha_mode(&self, webgpu::Surface surface, bool transparent)
{
	if (!transparent) return AUTO;
	native::SurfaceCapabilities caps;
	native::surface_get_capabilities(surface, self.render_state_.adapter, &caps);
	defer native::surface_capabilities_free_members(caps);
	return transparent_alpha_mode(caps.alpha_modes[:caps.alpha_mode_count], transparent);
}

<* Configure the surface of `vs` for its size with the SurfaceConfig (Painter::configure_surface). *>
fn void Painter.configure_surface(&self, ViewportSurface* vs)
{
	SurfaceState* s = &vs.state;
	if (!s.surface || !s.width || !s.height || !self.render_state_.instance) return;
	native::SurfaceCapabilities caps;
	native::surface_get_capabilities(s.surface, self.render_state_.adapter, &caps);
	webgpu::PresentMode present_mode = supported_present_mode(caps.present_modes[:caps.present_mode_count], self.config.surface.present_mode);
	native::surface_capabilities_free_members(caps);

	uint latency = self.config.surface.desired_maximum_frame_latency;
	$if $feat(MACOS):
		// Presenting with a transaction holds a drawable until the transaction commits: use three.
		if (s.resizing || s.present_with_transaction) latency = math::max(latency ?: 2, 2u);
	$endif
	native::SurfaceConfigurationExtras extras = {
		.chain = { .s_type = native::STYPE_SURFACE_CONFIGURATION_EXTRAS }, .desired_maximum_frame_latency = latency };
	webgpu::TextureFormat view_format = self.render_state_.target_format;
	s.surface.configure(&&(webgpu::SurfaceConfiguration){
		.next = latency ? (webgpu::ChainedStruct*)&extras : null,
		.device = self.render_state_.device,
		.format = self.render_state_.target_format,
		.usage = { .renderAttachment },
		.viewFormatCount = 1,
		.viewFormats = &view_format,
		.alphaMode = s.alpha_mode,
		.width = s.width,
		.height = s.height,
		.presentMode = present_mode,
	});
}

<*
 Checks that the RenderState's adapter can present to `surface` in the target format. Rust picks the adapter (and
 the one target format of the Renderer) for the first window and assumes later windows are compatible; here a later
 window that is not gives a fault instead of a validation error.
 @return? INCOMPATIBLE_SURFACE
*>
fn void? Painter.check_surface_compatible(&self, webgpu::Surface surface)
{
	native::SurfaceCapabilities caps;
	native::surface_get_capabilities(surface, self.render_state_.adapter, &caps);
	defer native::surface_capabilities_free_members(caps);
	foreach (format : caps.formats[:caps.format_count])
	{
		if (format == self.render_state_.target_format) return;
	}
	return INCOMPATIBLE_SURFACE~;
}

<*
 Creates the surface of `window`, presenting into a new topmost visual if `WgpuConfiguration.present_above_child_windows`
 asks for it and egui can present that way (Rust: `Painter::create_surface` + `create_topmost_surface`). Otherwise
 (always with the linked wgpu-native, see topmost_visual.c3) a warning is logged and `*topmost` stays invalid.
 @return? HANDLE_ERROR, CREATE_SURFACE_ERROR
*>
fn webgpu::Surface? Painter.create_window_surface(&self, NativeWindowHandle window, TopmostVisual* topmost)
{
	*topmost = {};
	if (self.config.present_above_child_windows && window.kind == WIN32)
	{
		// With `WgpuSetup::CreateNew`, the first surface decides the adapter, which then supports it.
		webgpu::Adapter adapter = self.render_state_.adapter;
		if (!adapter && self.config.wgpu_setup.kind == EXISTING) adapter = self.config.wgpu_setup.existing.adapter;
		TopmostSurface? made = topmost_visual::create_surface(self.instance, adapter, window);
		if (try made)
		{
			*topmost = made.visual;
			return made.surface;
		}
		io::eprintfn("egui_wgpu: can't present egui above the child windows of its window, so they cover egui: %s", @catch(made));
	}
	return create_surface(self.instance, window);
}

<*
 Drop the existing surface of `viewport_id` and create a fresh one for the same window, then configure it
 (Painter::recreate_surface). Used to recover from a LOST surface, where reconfiguring the existing surface
 cannot recover. On failure the viewport has no surface any more.
 @return? HANDLE_ERROR, CREATE_SURFACE_ERROR
*>
fn void? Painter.recreate_surface(&self, ulong viewport_id)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs) return;
	SurfaceState old = vs.state;
	// Drop the old surface before creating the new one: some backends allow only one surface per window.
	self.remove_viewport(viewport_id);
	TopmostVisual topmost;
	webgpu::Surface surface = self.create_window_surface(old.window, &topmost)!;
	self.install_surface(viewport_id, surface, old.window, old.width, old.height, old.resizing, old.transparent || topmost.is_valid(), topmost);
	self.set_viewport_present_with_transaction(viewport_id, old.present_with_transaction);
}

<*
 Inserts a freshly created surface as the surface of `viewport_id` and configures it (Painter::install_surface).
 The render state must already be initialised before calling this.
*>
fn void Painter.install_surface(&self, ulong viewport_id, webgpu::Surface surface, NativeWindowHandle window, uint width, uint height,
                                bool resizing, bool transparent, TopmostVisual topmost_visual = {})
{
	self.remove_viewport(viewport_id);
	if (!self.surfaces.is_initialized()) self.surfaces.init(self.allocator, 4);
	ViewportSurface vs = { .viewport_id = viewport_id };
	vs.state = { .surface = surface, .window = window, .transparent = transparent, .resizing = resizing, .topmost_visual = topmost_visual };
	vs.state.alpha_mode = self.alpha_mode(surface, transparent);
	self.surfaces.push(vs);
	if (width && height) self.resize_and_generate_depth_texture_view_and_msaa_view(viewport_id, width, height);
}

<*
 Creates a surface for the window of `viewport_id` (egui_wgpu::winit::Painter::set_window with `Some(window)`),
 as well as initializing the RenderState if needed, with an adapter that can present to it. Later windows use the
 same instance, adapter, device and target format; their surface must be supported by that adapter. Does nothing
 if the viewport has a surface already. This must be called before trying to render the viewport via
 paint_viewport.
 @return? HANDLE_ERROR, CREATE_SURFACE_ERROR, REQUEST_ADAPTER_ERROR, CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR, REQUEST_DEVICE_ERROR, NO_SURFACE_FORMATS_AVAILABLE, INCOMPATIBLE_SURFACE
*>
fn void? Painter.add_viewport(&self, ulong viewport_id, NativeWindowHandle window)
{
	if (!window.is_valid()) return HANDLE_ERROR~;
	if (self.has_viewport(viewport_id)) return;
	TopmostVisual topmost;
	webgpu::Surface surface = self.create_window_surface(window, &topmost)!;
	defer catch
	{
		surface.release();
		topmost.destroy();
	}
	if (!self.render_state_.instance)
	{
		self.render_state_ = render_state::create(&self.config, self.instance, surface, self.options, self.allocator)!;
	}
	else
	{
		self.check_surface_compatible(surface)!;
	}
	uint[<2>] size = surface_size(window);
	// The child windows below a topmost visual only show through a surface with alpha.
	self.install_surface(viewport_id, surface, window, size[0], size[1], false, self.support_transparent_backbuffer || topmost.is_valid(), topmost);
}

<*
 Drops the surface and the targets of `viewport_id` (egui_wgpu::winit::Painter::set_window with `None`, for one
 viewport). Call it before the window is destroyed. Does nothing for an unknown viewport.
*>
fn void Painter.remove_viewport(&self, ulong viewport_id)
{
	foreach (i, &vs : self.surfaces)
	{
		if (vs.viewport_id != viewport_id) continue;
		// The GPU may still read the targets of a frame in flight: wgpu keeps them alive until it is done.
		vs.release();
		self.surfaces.remove_at(i);
		return;
	}
}

<*
 Drops the surfaces and targets of all viewports not in `active_viewports` (Painter::gc_viewports).
 The RenderState and the textures are kept.
*>
fn void Painter.gc_viewports(&self, ulong[] active_viewports)
{
	for (sz i = self.surfaces.len(); i > 0; i--)
	{
		ViewportSurface* vs = &self.surfaces[i - 1];
		bool active;
		foreach (id : active_viewports)
		{
			if (id == vs.viewport_id) active = true;
		}
		if (active) continue;
		vs.release();
		self.surfaces.remove_at(i - 1);
	}
}

<*
 Updates (or clears) the window of the ROOT viewport (egui_wgpu::winit::Painter::set_window): add_viewport for
 ROOT_VIEWPORT_ID. An empty handle (Rust `None`) clears all surfaces.

 Portability: on Android a window surface can only be created between the `Resumed` and `Paused` lifecycle
 events, so set the window for each `Resumed` event and clear it for each `Paused` event. On all other
 platforms it may be set as soon as you have a valid window. Fails if the wgpu configuration does not match
 an available device.
 @return? HANDLE_ERROR, CREATE_SURFACE_ERROR, REQUEST_ADAPTER_ERROR, CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR, REQUEST_DEVICE_ERROR, NO_SURFACE_FORMATS_AVAILABLE, INCOMPATIBLE_SURFACE
*>
fn void? Painter.set_window(&self, NativeWindowHandle window)
{
	if (window.is_valid()) return self.add_viewport(ROOT_VIEWPORT_ID, window);
	if (self.surfaces.len()) io::eprintn("egui_wgpu: no window - clearing all surfaces");
	foreach (&vs : self.surfaces) vs.release();
	self.surfaces.clear();
}

<*
 Like set_window, without taking ownership of the window (Painter::set_window_unsafe): C3 never takes over the
 window, so this is the same. The user is responsible for ensuring that the window is alive for as long as it
 is set.
*>
fn void? Painter.set_window_unsafe(&self, NativeWindowHandle window) => self.set_window(window);

<*
 Returns the maximum texture dimension supported, if known (Painter::max_texture_side). This will only
 return a known dimension after set_window has been called at least once, since the underlying device and
 render state are initialized lazily once we have a window (that may determine the choice of adapter/device).
 @return? NO_RENDER_STATE : "set_window was not called yet"
*>
fn usz? Painter.max_texture_side(&self)
{
	RenderState* rs = self.render_state()!;
	return rs.renderer.max_texture_side();
}

<* Resize the surface of `viewport_id` and recreate its depth and MSAA targets. *>
fn void Painter.resize_and_generate_depth_texture_view_and_msaa_view(&self, ulong viewport_id, uint width, uint height)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs || !self.render_state_.instance) return;
	uint max = self.render_state_.renderer ? self.render_state_.renderer.max_texture_side() : 8192;
	width = math::min(width, max);
	height = math::min(height, max);
	vs.state.width = width;
	vs.state.height = height;
	self.configure_surface(vs);
	vs.release_targets();
	webgpu::Device device = self.render_state_.device;
	uint samples = math::max(self.options.msaa_samples, 1u);
	if (self.options.depth_stencil_format != UNDEFINED)
	{
		webgpu::TextureFormat format = self.options.depth_stencil_format;
		vs.depth_texture = device.createTexture(&&(webgpu::TextureDescriptor){
			.label = "egui_depth_texture", .usage = { .renderAttachment, .textureBinding }, .dimension = DIMENSION_2D,
			.size = { width, height, 1 }, .format = format, .mipLevelCount = 1, .sampleCount = samples,
			.viewFormatCount = 1, .viewFormats = &format });
		vs.depth_texture_view = vs.depth_texture.createView();
	}
	if (self.options.msaa_samples > 1)
	{
		webgpu::TextureFormat format = self.render_state_.target_format;
		vs.msaa_texture = device.createTexture(&&(webgpu::TextureDescriptor){
			.label = "egui_msaa_texture", .usage = { .renderAttachment }, .dimension = DIMENSION_2D,
			.size = { width, height, 1 }, .format = format, .mipLevelCount = 1, .sampleCount = samples,
			.viewFormatCount = 1, .viewFormats = &format });
		vs.msaa_texture_view = vs.msaa_texture.createView();
	}
}

<*
 Handles changes of the resizing state of the window of `viewport_id`: a live resize starts (true) or ends (false)
 (Painter::on_window_resize_state_change). Should be called prior to the first on_viewport_resized call and
 after the last in the chain. Used to apply platform-specific logic: on macOS this presents with the Core
 Animation transaction meanwhile (the OSX Metal window resize jitter fix).
*>
fn void Painter.on_viewport_resize_state_change(&self, ulong viewport_id, bool resizing)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs || vs.state.resizing == resizing) return;
	vs.state.resizing = resizing;
	vs.state.update_present_with_transaction();
	$if $feat(MACOS):
		self.configure_surface(vs);
	$endif
}

<* on_viewport_resize_state_change for the ROOT viewport. *>
fn void Painter.on_window_resize_state_change(&self, bool resizing) => self.on_viewport_resize_state_change(ROOT_VIEWPORT_ID, resizing);

<*
 The client area of the window of `viewport_id` is now `width_in_pixels` x `height_in_pixels`
 (Painter::on_window_resized). A zero size is ignored (Rust takes NonZeroU32).
*>
fn void Painter.on_viewport_resized(&self, ulong viewport_id, uint width_in_pixels, uint height_in_pixels)
{
	if (!self.has_viewport(viewport_id))
	{
		io::eprintn("egui_wgpu: ignoring window resize notification with no surface created via Painter.add_viewport()");
		return;
	}
	if (!width_in_pixels || !height_in_pixels) return;
	self.resize_and_generate_depth_texture_view_and_msaa_view(viewport_id, width_in_pixels, height_in_pixels);
}

<* on_viewport_resized for the ROOT viewport. *>
fn void Painter.on_window_resized(&self, uint width_in_pixels, uint height_in_pixels)
	=> self.on_viewport_resized(ROOT_VIEWPORT_ID, width_in_pixels, height_in_pixels);

<* The colour format of all surfaces (RenderState.target_format), UNDEFINED before set_window. *>
fn webgpu::TextureFormat Painter.surface_format(&self) => self.render_state_.target_format;

<* True if the surface of `viewport_id` really blends with what is behind the window (transparency was asked for and granted). *>
fn bool Painter.is_viewport_transparent(&self, ulong viewport_id)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	return vs && vs.state.transparent && vs.state.alpha_mode != AUTO && vs.state.alpha_mode != OPAQUE;
}

<* is_viewport_transparent for the ROOT viewport. *>
fn bool Painter.is_transparent(&self) => self.is_viewport_transparent(ROOT_VIEWPORT_ID);

<* The surface size of `viewport_id` in physical pixels (from add_viewport / on_viewport_resized); zero without a surface. *>
fn uint[<2>] Painter.viewport_surface_size(&self, ulong viewport_id)
{
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs) return { 0, 0 };
	return { vs.state.width, vs.state.height };
}

<* viewport_surface_size for the ROOT viewport. *>
fn uint[<2>] Painter.surface_size(&self) => self.viewport_surface_size(ROOT_VIEWPORT_ID);

<* Name and backend of the selected GPU, e.g. "NVIDIA GeForce RTX 3070 (VULKAN)". *>
fn String Painter.adapter_name(&self, Allocator allocator)
{
	if (!self.render_state_.adapter) return string::format(allocator, "none");
	webgpu::AdapterProperties props;
	self.render_state_.adapter.getProperties(&props);
	return string::format(allocator, "%s (%s)", props.name ? props.name.str_view() : "unknown", props.backendType);
}

<*
 Draw one frame of `viewport_id` (egui_wgpu::winit::Painter::paint_and_update_textures): upload
 `textures_delta.set` and the primitives, run paint callbacks, clear to `clear_color` (normalized
 gamma RGBA, e.g. Color32.to_normalized_gamma_f32()), draw, present, then apply
 `textures_delta.free`. The textures are shared by all viewports: pass each FullOutput's delta when painting
 the viewport that output belongs to. If `capture_data` is not empty the frame is also captured and given to
 the callbacks (this blocks until the GPU is done with the frame). Returns the approximate
 seconds spent waiting for vsync. Without a RenderState it does nothing; without a surface for the viewport (or
 with a zero size) it only updates the textures; a failed frame acquisition goes through
 WgpuConfiguration.on_surface_status.
 @return? SURFACE_ERROR : "out of memory or device lost"
 @return? TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE, TEXTURE_NOT_FOUND
*>
fn float? Painter.paint_viewport(&self, ulong viewport_id, float pixels_per_point, float[<4>] clear_color, ClippedPrimitive[] clipped_primitives,
                                 TexturesDelta* textures_delta = null, ScreenshotCallback[] capture_data = {})
{
	bool capture = capture_data.len > 0;
	float vsync_sec = 0;
	ViewportSurface* vs = self.viewport_surface(viewport_id) ?? null;
	if (vs && vs.state.needs_recreate)
	{
		if (catch err = self.recreate_surface(viewport_id))
		{
			io::eprintfn("egui_wgpu: failed to recreate the surface of viewport %d: %s", viewport_id, err);
			return vsync_sec;
		}
	}
	RenderState* rs = self.render_state() ?? null;
	if (!rs) return vsync_sec;
	Renderer* renderer = rs.renderer;

	if (textures_delta) renderer.update_textures(rs.device, rs.queue, textures_delta)!;
	// Free textures after submitting: they may still be used in this frame.
	defer if (textures_delta) renderer.free_textures(textures_delta);
	vs = self.viewport_surface(viewport_id) ?? null;
	if (!vs || !vs.state.surface || !vs.state.width || !vs.state.height)
	{
		// Submit anyway, so queued buffer writes complete and don't pile up.
		rs.queue.submit(0, null);
		return vsync_sec;
	}
	SurfaceState* s = &vs.state;

	webgpu::CommandEncoder encoder = rs.device.createCommandEncoder(&&(webgpu::CommandEncoderDescriptor){ .label = "encoder" });
	defer encoder.release();
	ScreenDescriptor screen = { { s.width, s.height }, pixels_per_point };
	webgpu::CommandBuffer[] user_cmd_bufs = renderer.update_buffers(rs.device, rs.queue, encoder, clipped_primitives, &screen, tmem);

	if (s.needs_reconfigure)
	{
		self.configure_surface(vs);
		s.needs_reconfigure = false;
	}

	Clock start = clock::now();
	webgpu::SurfaceTexture frame;
	native::surface_get_current_texture(s.surface, &frame);
	vsync_sec += (float)(long)start.to_now() / 1e9f;
	bool has_frame = true;
	switch (frame.status)
	{
		case SUCCESS:
			if (frame.suboptimal) s.needs_reconfigure = true;
		default:
			if (frame.texture) frame.texture.release();
			frame.texture = (webgpu::Texture)null;
			has_frame = false;
			OnSurfaceStatusFn on_status = self.config.on_surface_status ?: &default_on_surface_status;
			switch (on_status(frame.status, self.config.on_surface_status_user))
			{
				case RECONFIGURE: self.configure_surface(vs);
				case RECREATE_SURFACE: s.needs_recreate = true;
				case SKIP_FRAME: break;
			}
			if (frame.status == OUT_OF_MEMORY || frame.status == DEVICE_LOST)
			{
				rs.queue.submit(0, null);
				return SURFACE_ERROR~;
			}
			if (!capture)
			{
				// Submit anyway, so queued buffer writes complete and don't pile up.
				rs.queue.submit(0, null);
				return vsync_sec;
			}
	}
	defer if (frame.texture) frame.texture.release();

	webgpu::Texture target_texture;
	if (capture)
	{
		webgpu::Extent3D size = has_frame
			? { frame.texture.getWidth(), frame.texture.getHeight(), 1 }
			: { s.width, s.height, 1 };
		webgpu::TextureFormat format = has_frame ? frame.texture.getFormat() : rs.target_format;
		if (!self.screen_capture_state.texture)
		{
			self.screen_capture_state = capture_state::new(rs.device, size, format, self.allocator);
		}
		self.screen_capture_state.update(rs.device, size);
		target_texture = self.screen_capture_state.texture;
	}
	else
	{
		target_texture = frame.texture;
	}
	webgpu::TextureView target_view = target_texture.createView();
	defer target_view.release();

	native::RenderPassColorAttachment color = {
		.view = vs.msaa_texture_view ?: target_view,
		.resolve_target = vs.msaa_texture_view ? target_view : (webgpu::TextureView)null,
		.load_op = CLEAR, .store_op = STORE,
		.clear_value = { clear_color[0], clear_color[1], clear_color[2], clear_color[3] },
	};
	native::RenderPassDepthStencilAttachment depth;
	if (vs.depth_texture_view)
	{
		bool has_stencil = self.options.depth_stencil_format == STENCIL8 || self.options.depth_stencil_format == DEPTH24_PLUS_STENCIL8
		                   || self.options.depth_stencil_format == DEPTH32_FLOAT_STENCIL8;
		bool has_depth = self.options.depth_stencil_format != STENCIL8;
		// The depth buffer is very unlikely to be needed after egui: discard it.
		depth = {
			.view = vs.depth_texture_view,
			.depth_load_op = has_depth ? CLEAR : UNDEFINED, .depth_store_op = has_depth ? DISCARD : UNDEFINED,
			.depth_clear_value = 1.0f, .depth_read_only = has_depth ? 0 : 1,
			.stencil_load_op = has_stencil ? CLEAR : UNDEFINED, .stencil_store_op = has_stencil ? DISCARD : UNDEFINED,
			.stencil_clear_value = 0, .stencil_read_only = has_stencil ? 0 : 1,
		};
	}
	webgpu::RenderPassEncoder pass = native::begin_render_pass(encoder, &&(native::RenderPassDescriptor){
		.label = "egui_render", .color_attachment_count = 1, .color_attachments = &color,
		.depth_stencil_attachment = vs.depth_texture_view ? &depth : null });
	renderer.render(pass, clipped_primitives, &screen);
	native::render_pass_end(pass);
	pass.release();

	webgpu::Buffer capture_buffer;
	if (capture)
	{
		capture_buffer = self.screen_capture_state.copy_textures(rs.device, has_frame ? &frame : null, encoder);
	}

	webgpu::CommandBuffer encoded = encoder.finish();
	webgpu::CommandBuffer[] all = mem::temp_array(webgpu::CommandBuffer, (sz)user_cmd_bufs.len + 1);
	all[:user_cmd_bufs.len] = user_cmd_bufs[..];
	all[^1] = encoded;
	start = clock::now();
	rs.queue.submit(all.len, all.ptr);
	vsync_sec += (float)(long)start.to_now() / 1e9f;
	foreach (b : all) b.release();

	if (capture_buffer) self.screen_capture_state.read_screen_rgba(capture_buffer, capture_data);

	if (has_frame)
	{
		start = clock::now();
		s.surface.present();
		s.commit_topmost_visual();
		vsync_sec += (float)(long)start.to_now() / 1e9f;
	}
	// The screenshot callbacks run once the GPU is done with the frame (Rust waits on a thread).
	if (capture_buffer) native::device_poll(rs.device, 1);
	return vsync_sec;
}

<* paint_viewport for the ROOT viewport. *>
fn float? Painter.paint_and_update_textures(&self, float pixels_per_point, float[<4>] clear_color, ClippedPrimitive[] clipped_primitives,
                                            TexturesDelta* textures_delta = null, ScreenshotCallback[] capture_data = {})
	=> self.paint_viewport(ROOT_VIEWPORT_ID, pixels_per_point, clear_color, clipped_primitives, textures_delta, capture_data);

<* Wait for the GPU and release everything (idempotent) (Painter::destroy). *>
fn void Painter.destroy(&self)
{
	if (!self.instance) return;
	if (self.render_state_.device) native::device_poll(self.render_state_.device, 1);
	self.screen_capture_state.destroy();
	foreach (&vs : self.surfaces) vs.release();
	self.surfaces.free();
	self.render_state_.destroy();
	self.instance.release();
	*self = {};
}

<* Constructors of `Painter` (Rust: `egui_wgpu::winit::Painter::new`). *>
module egui_wgpu::painter @feat(EGUI_WGPU);
import egui_wgpu;

<*
 A painter that manages wgpu state, including surface state, required to render egui (Painter::new).
 Only the wgpu instance is created here. Device selection and the initialization of render + surface state is
 deferred until the painter is given its first window target via set_window / add_viewport (ensuring that a device
 that's compatible with the native window is chosen). Before calling paint_viewport, a surface (and the
 corresponding render state) must be initialized by calling add_viewport (set_window for ROOT) once you have a
 window with a valid native handle. `support_transparent_backbuffer` makes the surfaces keep their alpha.
 The painter's own memory (surface list, RenderState, screenshot read-backs) comes from `allocator`.
 Release it with destroy().
*>
fn Painter new(WgpuConfiguration config, bool support_transparent_backbuffer, RendererOptions options, Allocator allocator = mem)
	=> { .allocator = allocator, .config = config, .options = options, .support_transparent_backbuffer = support_transparent_backbuffer,
	     .instance = config.wgpu_setup.new_instance() };
