<*
 egui_wgpu configuration (Rust egui-wgpu lib.rs): WgpuError, SurfaceConfig, SurfaceErrorAction,
 WgpuConfiguration, RenderState and the format/adapter helpers.
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, egui_wgpu::native, std::io, std::collections::list @norecurse;

<* An error produced by egui-wgpu (Rust `enum WgpuError`); its variants are the faults below. *>
alias WgpuError = fault;
<* No adapter (GPU) could be found for the requested options (WgpuError::RequestAdapterError). *>
excuse REQUEST_ADAPTER_ERROR;
<* The custom NativeAdapterSelectorMethod failed (WgpuError::CustomNativeAdapterSelectionError). *>
excuse CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR;
<* There was no valid format for the surface at all (WgpuError::NoSurfaceFormatsAvailable). *>
excuse NO_SURFACE_FORMATS_AVAILABLE;
<* The adapter refused to create a device (WgpuError::RequestDeviceError). *>
excuse REQUEST_DEVICE_ERROR;
<* The native window could not be turned into a WebGPU surface (WgpuError::CreateSurfaceError). *>
excuse CREATE_SURFACE_ERROR;
<* The window has no usable native handle (WgpuError::HandleError). *>
excuse HANDLE_ERROR;

<* Runtime-mutable subset of WgpuConfiguration (egui_wgpu::SurfaceConfig). *>
struct SurfaceConfig
{
	<* Present mode used for the primary surface; an unsupported one falls back to FIFO (vsync). *>
	webgpu::PresentMode present_mode;
	<*
	 Desired maximum number of frames that the presentation engine should queue in advance.
	 Use 1 for low-latency, and 2 for high-throughput. See wgpu's
	 `SurfaceConfiguration::desired_maximum_frame_latency` for details.
	 0 => let wgpu pick a default (currently 2) (Rust `None`).
	*>
	uint desired_maximum_frame_latency;
}

<* True if both configs are equal (Rust: `PartialEq`). *>
fn bool SurfaceConfig.eq(self, SurfaceConfig other) @operator(==)
	=> self.present_mode == other.present_mode && self.desired_maximum_frame_latency == other.desired_maximum_frame_latency;

<*
 Specifies which action should be taken as consequence of a surface error, i.e. after acquiring a surface
 texture failed (egui_wgpu::SurfaceErrorAction).
*>
enum SurfaceErrorAction : char
{
	SKIP_FRAME,       // Do nothing and skip the current frame.
	RECONFIGURE,      // Reconfigure the existing surface (configure it again), then skip the current frame. Use for OUTDATED.
	RECREATE_SURFACE, // Drop the surface, create a new one from the instance, configure it, then skip the current frame. Use for LOST, where reconfiguring the same surface cannot recover.
}

<* The type of WgpuConfiguration.on_surface_status: called with the status whenever acquiring a frame does not succeed. *>
alias OnSurfaceStatusFn = fn SurfaceErrorAction(webgpu::CurrentTextureStatus status, void* user);

<*
 Configuration for using wgpu with eframe or egui_wgpu's Painter (the egui-wgpu winit feature)
 (egui_wgpu::WgpuConfiguration).
*>
struct WgpuConfiguration
{
	<* Runtime-mutable configuration for the surface (present mode, frame latency). *>
	SurfaceConfig surface;
	<* How to create the wgpu adapter & device. *>
	WgpuSetup wgpu_setup;
	<*
	 Callback for surface status changes (see default_on_surface_status; null = default_on_surface_status).
	 Called with the status whenever acquiring a frame does not succeed. For a suboptimal frame, egui uses the
	 frame as-is and defers surface reconfiguration to the next frame; the callback is not invoked in that case
	 either.
	*>
	OnSurfaceStatusFn on_surface_status;
	<* Passed to on_surface_status. *>
	void* on_surface_status_user;
	<*
	 On Windows, present above the child windows of the window, such as a web view (Rust:
	 `present_above_child_windows`, `#[doc(hidden)]` behind the `windows-present-above-child-windows` feature). Off by
	 default; does nothing on other platforms.

	 egui then presents into a DirectComposition visual (`TopmostVisual`) that covers the window, so it paints over
	 the child windows. They show through where egui clears its surface. If egui can't present that way, it logs a
	 warning and presents as usual - which is always the case with the linked wgpu-native, whose C API can't make a
	 surface from a composition visual (see topmost_visual.c3).
	*>
	bool present_above_child_windows;
}

<* The configuration with `surface_config` as its surface config (WgpuConfiguration::with_surface_config). *>
fn WgpuConfiguration WgpuConfiguration.with_surface_config(self, SurfaceConfig surface_config) @inline
{
	self.surface = surface_config;
	return self;
}

<*
 WgpuConfiguration::default()'s on_surface_status: OUTDATED reconfigures, LOST recreates the
 surface, anything else skips the frame (with a warning, except a TIMEOUT).
*>
fn SurfaceErrorAction default_on_surface_status(webgpu::CurrentTextureStatus status, void* user)
{
	switch (status)
	{
		case OUTDATED: return RECONFIGURE;
		case LOST: return RECREATE_SURFACE;
		case TIMEOUT: return SKIP_FRAME;
		default:
			io::eprintfn("egui_wgpu: dropped frame with error: %s", status);
			return SKIP_FRAME;
	}
}

<* Constants of `SurfaceConfig` (Rust: `SurfaceConfig::LOW_LATENCY` etc.). *>
module egui_wgpu::surface_config @feat(EGUI_WGPU);
import egui_wgpu, webgpu;

<* Good default for GUIs with very little (or no) extra GPU work. *>
const SurfaceConfig LOW_LATENCY = { FIFO, env::OS_TYPE == IOS ? 0 : 1 };
<* Good default for GUIs with a lot of extra GPU work, or that want to prioritize smoothness over latency. *>
const SurfaceConfig HIGH_THROUGHPUT = { FIFO, 2 };

<* Constructors of `WgpuConfiguration` (Rust: `WgpuConfiguration::default`). *>
module egui_wgpu::wgpu_configuration @feat(EGUI_WGPU);
import egui_wgpu;

<* High-throughput surface, a new wgpu setup without display handle, default_on_surface_status. *>
fn WgpuConfiguration default_()
	=> { surface_config::HIGH_THROUGHPUT, wgpu_setup::without_display_handle(), &egui_wgpu::default_on_surface_status, null, false };

module egui_wgpu @feat(EGUI_WGPU);
import webgpu, egui_wgpu::native, std::io @norecurse;

<* Access to the render state for egui (egui_wgpu::RenderState). Release it with destroy(). *>
struct RenderState
{
	<* Allocates the adapter list and the Renderer (given to `render_state::create`). *>
	Allocator allocator;
	<* Wgpu adapter used for rendering. *>
	webgpu::Adapter adapter;
	<*
	 All the available adapters (released by destroy; the chosen one is referenced separately).
	 This is not available on web (Rust: there WebGPU is selected if available, falling back to WebGL).
	*>
	webgpu::Adapter[] available_adapters;
	<* Wgpu instance used for creating surfaces and adapters. *>
	webgpu::Instance instance;
	<* Wgpu device used for rendering, created from the adapter. *>
	webgpu::Device device;
	<* Wgpu queue used for rendering, created from the adapter. *>
	webgpu::Queue queue;
	<* The target texture format used for presenting to the window. *>
	webgpu::TextureFormat target_format;
	<* Egui renderer responsible for drawing the UI (heap allocated, owned). *>
	Renderer* renderer;
}

<* Release the renderer, device, queue, adapters and the instance reference (idempotent). *>
fn void RenderState.destroy(&self)
{
	if (!self.instance) return;
	if (self.renderer)
	{
		self.renderer.destroy();
		alloc::free(self.allocator, self.renderer);
	}
	foreach (a : self.available_adapters) a.release();
	if (self.available_adapters.ptr) alloc::free(self.allocator, self.available_adapters.ptr);
	if (self.queue) self.queue.release();
	if (self.device) self.device.release();
	if (self.adapter) self.adapter.release();
	self.instance.release();
	*self = {};
}

<* Request an adapter compatible with `surface` (may be null). *>
fn webgpu::Adapter? request_adapter(webgpu::Instance instance, webgpu::PowerPreference power_preference, webgpu::Surface compatible_surface,
                                    webgpu::Adapter[] available_adapters)
{
	native::RequestAdapterOptions options = { .compatible_surface = compatible_surface, .power_preference = power_preference };
	webgpu::Adapter? adapter = instance.requestAdapter((webgpu::RequestAdapterOptions*)&options);
	if (catch adapter)
	{
		if (!available_adapters.len)
		{
			io::eprintn("egui_wgpu: no wgpu adapter found");
		}
		else
		{
			@pool()
			{
				io::eprintfn("egui_wgpu: no suitable wgpu adapter found out of the %d available ones: %s",
				             available_adapters.len, describe_adapters(tmem, available_adapters));
			};
		}
		return REQUEST_ADAPTER_ERROR~;
	}
	return adapter;
}

<*
 "(none)", one summary, or `{summary}, {summary}`. A single allocation from `allocator` that the caller frees
 with `text.free(allocator)`.
*>
fn String describe_adapters(Allocator allocator, webgpu::Adapter[] adapters)
{
	if (!adapters.len) return string::format(allocator, "(none)");
	DString out;
	out.init(tmem);
	foreach (i, a : adapters)
	{
		webgpu::AdapterProperties info;
		a.getProperties(&info);
		@pool()
		{
			String s = adapter_info_summary(tmem, &info);
			if (adapters.len == 1)
			{
				out.append(s);
			}
			else
			{
				if (i) out.append(", ");
				out.appendf("{%s}", s);
			}
		};
	}
	return out.str_view().copy(allocator);
}

<*
 Find the framebuffer format that egui prefers: Rgba8Unorm or Bgra8Unorm, else the first one
 (egui_wgpu::preferred_framebuffer_format).
 @return? NO_SURFACE_FORMATS_AVAILABLE
*>
fn webgpu::TextureFormat? preferred_framebuffer_format(webgpu::TextureFormat[] formats)
{
	foreach (f : formats) if (f == RGBA8_UNORM || f == BGRA8_UNORM) return f;
	if (!formats.len) return NO_SURFACE_FORMATS_AVAILABLE~;
	return formats[0];
}

<* There is no depth/stencil format for the requested bits (depth_format_from_bits returned `None`). *>
excuse NO_DEPTH_FORMAT;

<*
 Takes eframe's (epi's) depth/stencil bits and returns the corresponding wgpu format
 (egui_wgpu::depth_format_from_bits).
 @return? NO_DEPTH_FORMAT
*>
fn webgpu::TextureFormat? depth_format_from_bits(char depth_buffer, char stencil_buffer)
{
	switch
	{
		case depth_buffer == 0 && stencil_buffer == 8: return STENCIL8;
		case depth_buffer == 16 && stencil_buffer == 0: return DEPTH16_UNORM;
		case depth_buffer == 24 && stencil_buffer == 0: return DEPTH24_PLUS;
		case depth_buffer == 24 && stencil_buffer == 8: return DEPTH24_PLUS_STENCIL8;
		case depth_buffer == 32 && stencil_buffer == 0: return DEPTH32_FLOAT;
		case depth_buffer == 32 && stencil_buffer == 8: return DEPTH32_FLOAT_STENCIL8;
		default: return NO_DEPTH_FORMAT~;
	}
}

<*
 A human-readable summary about an adapter (egui_wgpu::adapter_info_summary). A single allocation from
 `allocator` that the caller frees with `text.free(allocator)`.
*>
fn String adapter_info_summary(Allocator allocator, webgpu::AdapterProperties* info)
{
	DString s;
	s.init(tmem);
	s.appendf("backend: %s, device_type: %s", info.backendType, info.adapterType);
	if (info.name && info.name[0]) s.appendf(", name: \"%s\"", info.name);
	// wgpu-native reports wgpu's `driver` as vendorName and `driver_info` as driverDescription.
	if (info.vendorName && info.vendorName[0]) s.appendf(", driver: \"%s\"", info.vendorName);
	if (info.driverDescription && info.driverDescription[0]) s.appendf(", driver_info: \"%s\"", info.driverDescription);
	if (info.vendorID) s.appendf(", vendor: %s (0x%04X)", parse_vendor_id(info.vendorID), info.vendorID);
	if (info.deviceID) s.appendf(", device: 0x%02X", info.deviceID);
	return s.str_view().copy(allocator);
}

<* Tries to parse the adapter's (PCI) vendor ID to a human-readable string, or "Unknown" (egui_wgpu::parse_vendor_id). *>
fn String parse_vendor_id(uint vendor_id)
{
	switch (vendor_id)
	{
		case 0x1002: return "AMD";
		case 0x106B: return "Apple";
		case 0x13B5: return "ARM";
		case 0x14E4: return "Broadcom";
		case 0x1010: return "Imagination Technologies";
		case 0x8086: return "Intel";
		case 0x10005: return "Mesa";
		case 0x10DE: return "NVIDIA";
		case 0x5143: return "Qualcomm";
		default: return "Unknown";
	}
}

<* Constructors of `RenderState` (Rust: `RenderState::create`). *>
module egui_wgpu::render_state @feat(EGUI_WGPU);
import webgpu, egui_wgpu, egui_wgpu::native, std::io @norecurse;

<*
 Creates a new RenderState, containing everything needed for drawing egui with wgpu
 (RenderState::create). Wgpu initialization may fail due to incompatible hardware or driver for a
 given config.

 Steps: enumerate the adapters, pick one (or use the existing setup), create the device, choose the
 target format of `compatible_surface` (Rgba8Unorm without a surface) and create the Renderer. `instance` is
 referenced, not taken over. The adapter list and the Renderer are allocated with `allocator`. Release the result
 with destroy().
 @return? egui_wgpu::REQUEST_ADAPTER_ERROR, egui_wgpu::CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR, egui_wgpu::REQUEST_DEVICE_ERROR, egui_wgpu::NO_SURFACE_FORMATS_AVAILABLE
*>
fn RenderState? create(WgpuConfiguration* config, webgpu::Instance instance, webgpu::Surface compatible_surface, RendererOptions options,
	Allocator allocator = mem)
{
	RenderState rs = { .allocator = allocator };
	native::InstanceBackend backends = config.wgpu_setup.kind == CREATE_NEW
		? config.wgpu_setup.create_new.instance_descriptor.backends : (native::InstanceBackend){};
	native::InstanceEnumerateAdapterOptions enum_options = { .backends = backends };
	usz count = native::instance_enumerate_adapters(instance, &enum_options, null);
	if (count)
	{
		rs.available_adapters = alloc::new_array(allocator, webgpu::Adapter, (sz)count);
		rs.available_adapters = rs.available_adapters[:native::instance_enumerate_adapters(instance, &enum_options, rs.available_adapters.ptr)];
	}
	instance.reference();
	rs.instance = instance;
	defer catch rs.destroy();

	switch (config.wgpu_setup.kind)
	{
		case CREATE_NEW:
			WgpuSetupCreateNew* create_new = &config.wgpu_setup.create_new;
			if (create_new.native_adapter_selector)
			{
				rs.adapter = create_new.native_adapter_selector(rs.available_adapters, compatible_surface, create_new.native_adapter_selector_user)
					?? egui_wgpu::CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR~!;
				rs.adapter.reference();
			}
			else
			{
				rs.adapter = egui_wgpu::request_adapter(instance, create_new.power_preference, compatible_surface, rs.available_adapters)!;
			}
			if (rs.available_adapters.len > 1)
			{
				@pool()
				{
					io::eprintfn("egui_wgpu: there are %d available wgpu adapters: %s", rs.available_adapters.len,
					             egui_wgpu::describe_adapters(tmem, rs.available_adapters));
				};
			}
			@pool()
			{
				DeviceDescriptorFn make = create_new.device_descriptor ?: &egui_wgpu::default_device_descriptor;
				native::DeviceDescriptor desc = make(rs.adapter, create_new.device_descriptor_user);
				rs.device = rs.adapter.requestDevice((webgpu::DeviceDescriptor*)&desc) ?? egui_wgpu::REQUEST_DEVICE_ERROR~!;
			};
			rs.queue = rs.device.getQueue();
			native::device_set_uncaptured_error_callback(rs.device, &egui_wgpu::on_uncaptured_error, null);
		case EXISTING:
			WgpuSetupExisting* e = &config.wgpu_setup.existing;
			rs.adapter = e.adapter;
			rs.device = e.device;
			rs.queue = e.queue;
			rs.adapter.reference();
			rs.device.reference();
			rs.queue.reference();
	}

	webgpu::AdapterProperties info;
	rs.adapter.getProperties(&info);
	if (info.adapterType == CPU)
	{
		@pool()
		{
			io::eprintfn("egui_wgpu: software rasterizer detected - loss of performance expected. %s", egui_wgpu::adapter_info_summary(tmem, &info));
		};
	}

	if (compatible_surface)
	{
		native::SurfaceCapabilities caps;
		native::surface_get_capabilities(compatible_surface, rs.adapter, &caps);
		defer native::surface_capabilities_free_members(caps);
		rs.target_format = egui_wgpu::preferred_framebuffer_format(caps.formats[:caps.format_count])!;
	}
	else
	{
		rs.target_format = RGBA8_UNORM;
	}

	rs.renderer = alloc::new(allocator, Renderer, renderer::new(rs.device, rs.target_format, options, allocator));
	return rs;
}
