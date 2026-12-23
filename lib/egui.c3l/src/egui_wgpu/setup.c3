<*
 How egui_wgpu gets its instance, adapter and device (Rust egui-wgpu setup.rs): WgpuSetup with
 its two variants WgpuSetupCreateNew and WgpuSetupExisting, NativeAdapterSelectorMethod and
 EguiDisplayHandle.
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, raw_window_handle, egui_wgpu::native, std::io, std::os::env @norecurse;

<*
 A cloneable display handle for use with the wgpu instance descriptor (egui_wgpu::EguiDisplayHandle).
 Rust's `wgpu::InstanceDescriptor` stores its display handle as a non-cloneable box; this interface wraps it so
 it can be cloned alongside the rest of the egui wgpu configuration. wgpu-native 0.19's instance descriptor
 takes no display handle, so here it is only carried along for integrations (eframe) that want one.
 raw_window_handle::NativeWindowHandle implements it (Rust: implemented for all types that satisfy the bounds,
 including winit's `OwnedDisplayHandle`).
*>
interface EguiDisplayHandle
{
	<*
	 Clone into what wgpu takes as the instance descriptor's display (Rust: `clone_for_wgpu`): the raw display
	 pointer (HINSTANCE, Display* or CAMetalLayer*).
	*>
	fn void* clone_for_wgpu();
	<* Clone into a new EguiDisplayHandle, allocated with `allocator`. *>
	fn EguiDisplayHandle clone_display_handle(Allocator allocator);
}

<* EguiDisplayHandle for NativeWindowHandle: its display pointer. *>
fn void* NativeWindowHandle.clone_for_wgpu(&self) @dynamic => self.display;

<* EguiDisplayHandle for NativeWindowHandle: a heap copy. *>
fn EguiDisplayHandle NativeWindowHandle.clone_display_handle(&self, Allocator allocator) @dynamic
	=> (EguiDisplayHandle)alloc::clone(allocator, *self);

<*
 Method for selecting an adapter on native (egui_wgpu::NativeAdapterSelectorMethod). This can be used for fully
 custom adapter selection. If available, the surface is passed to allow checking for surface compatibility
 (`surface` is null when there is none); return a fault (CUSTOM_NATIVE_ADAPTER_SELECTION_ERROR is reported) if no adapter fits.
 The returned adapter must be one of `adapters` (it is referenced, not taken over).
*>
alias NativeAdapterSelectorMethod = fn webgpu::Adapter?(webgpu::Adapter[] adapters, webgpu::Surface surface, void* user);

<*
 Builds the descriptor for the device request, given an adapter (WgpuSetupCreateNew::device_descriptor).
 Anything it points to must live until the end of the current temp pool (allocate it with tmem).
*>
alias DeviceDescriptorFn = fn native::DeviceDescriptor(webgpu::Adapter adapter, void* user);

<*
 The default device descriptor: label "egui wgpu device" and wgpu's default limits with an 8192
 texture side; on a GL adapter (Rust: downlevel_webgl2_defaults) the adapter's own limits.
*>
fn native::DeviceDescriptor default_device_descriptor(webgpu::Adapter adapter, void* user)
{
	native::DeviceDescriptor desc = { .label = "egui wgpu device" };
	webgpu::AdapterProperties info;
	adapter.getProperties(&info);
	if (info.backendType == OPENGL || info.backendType == OPENGL_ES)
	{
		native::SupportedLimits supported;
		if (native::adapter_get_limits(adapter, &supported))
		{
			native::RequiredLimits* required = mem::tnew(native::RequiredLimits);
			required.limits = supported.limits;
			desc.required_limits = required;
		}
	}
	return desc;
}

<* Which variant a WgpuSetup is. *>
enum WgpuSetupKind : char
{
	CREATE_NEW, // Construct a wgpu setup using some predefined settings & heuristics. This is the default option.
	EXISTING,   // Run on an existing wgpu setup.
}

<*
 How to create the wgpu adapter & device (egui_wgpu::WgpuSetup): `CREATE_NEW` constructs a wgpu setup using
 some predefined settings & heuristics (the default option; you can customize most behaviours by overriding the
 supported backends, power preferences, and device description), or `EXISTING` runs on an existing wgpu setup.

 By default the new setup can also be configured with these environment variables:
 * `WGPU_BACKEND`: comma separated `vulkan`, `dx12`, `dx11`, `metal`, `opengl`/`gl`, `webgpu`
 * `WGPU_POWER_PREF`: `low`, `high` or `none`
 * `WGPU_VALIDATION`: enables validation (`1` or `0`; on by default in debug/safe builds)
 * `WGPU_DEBUG`: generate debug information in shaders and objects (`1` or `0`; on by default in debug/safe builds)
 Rust also reads `WGPU_TRACE`, `WGPU_ALLOW_UNDERLYING_NONCOMPLIANT_ADAPTER` and `WGPU_GPU_BASED_VALIDATION`;
 wgpu-native has no equivalent, so they are ignored here.
*>
struct WgpuSetup
{
	WgpuSetupKind kind;
	union
	{
		<* For CREATE_NEW: construct a wgpu setup using some predefined settings & heuristics. *>
		WgpuSetupCreateNew create_new;
		<* For EXISTING: run on an existing wgpu setup. *>
		WgpuSetupExisting existing;
	}
}

<*
 Creates a new wgpu instance (CREATE_NEW: with its backends and flags) or references the existing
 one (WgpuSetup::new_instance). Does *not* store the wgpu instance, so calling this repeatedly may create
 a new instance every time! Each call returns a new reference; release it.
*>
fn webgpu::Instance WgpuSetup.new_instance(&self)
{
	switch (self.kind)
	{
		case CREATE_NEW:
			native::InstanceExtras extras = {
				.chain = { .s_type = native::STYPE_INSTANCE_EXTRAS },
				.backends = self.create_new.instance_descriptor.backends,
				.flags = self.create_new.instance_descriptor.flags,
			};
			webgpu::InstanceDescriptor desc = { .next = (webgpu::ChainedStruct*)&extras };
			return webgpu::createInstance(&desc);
		case EXISTING:
			self.existing.instance.reference();
			return self.existing.instance;
	}
}

<*
 Configuration for creating a new wgpu setup (egui_wgpu::WgpuSetupCreateNew). Used for WgpuSetup CREATE_NEW.

 Prefer wgpu_setup_create_new::from_display_handle when you have a display handle available. Most platforms
 work without one, but some (e.g. Wayland with GLES, or WebGL) require it, so providing one ensures maximum
 compatibility.

 Note: the display handle is stored in `display_handle` rather than in `instance_descriptor` so the config
 can be copied; it is injected at instance creation time.
*>
struct WgpuSetupCreateNew
{
	<*
	 Descriptor for the wgpu instance: its backends and flags. The most important field is `backends`, which
	 controls which backends are supported (wgpu will pick one of these).
	*>
	native::InstanceDescriptor instance_descriptor;
	<*
	 Display handle passed to wgpu at instance creation time (may be null; see EguiDisplayHandle).
	 Required on some platforms (e.g. Wayland with GLES, WebGL); optional elsewhere.
	 eframe's integrations will attempt to fill the display handle automatically if it is left empty.
	*>
	EguiDisplayHandle display_handle;
	<* Power preference for the adapter if native_adapter_selector is not set. *>
	webgpu::PowerPreference power_preference;
	<*
	 Optional selector for native adapters. If set, power_preference is ignored and the adapter is instead
	 selected by this method. Note that `instance_descriptor`'s backends are still used to filter the adapter
	 enumeration in the first place. Defaults to null.
	*>
	NativeAdapterSelectorMethod native_adapter_selector;
	<* Passed to native_adapter_selector. *>
	void* native_adapter_selector_user;
	<* Configuration passed on device request, given an adapter (null = default_device_descriptor). *>
	DeviceDescriptorFn device_descriptor;
	<* Passed to device_descriptor. *>
	void* device_descriptor_user;
}

<* Configuration for using an existing wgpu setup (egui_wgpu::WgpuSetupExisting); objects are referenced. *>
struct WgpuSetupExisting
{
	webgpu::Instance instance;
	webgpu::Adapter adapter;
	webgpu::Device device;
	webgpu::Queue queue;
}

<*
 The backends in `WGPU_BACKEND` (wgpu::Backends::from_env): a comma separated list of
 vulkan/vk, dx12/d3d12, dx11/d3d11, metal/mtl, opengl/gles/gl and webgpu.
 @return? NOT_FOUND : "the variable is not set"
*>
fn native::InstanceBackend? backends_from_env()
{
	@pool()
	{
		String value = env::tget_var("WGPU_BACKEND")!;
		return parse_backends(value);
	};
}

<* Parse a WGPU_BACKEND value (case insensitive, comma separated). *>
fn native::InstanceBackend parse_backends(String value)
{
	native::InstanceBackend backends;
	@pool()
	{
		foreach (part : value.tsplit(","))
		{
			String name = part.trim().to_lower_copy(tmem);
			switch (name)
			{
				case "vulkan": case "vk": backends.vulkan = true;
				case "dx12": case "d3d12": backends.dx12 = true;
				case "dx11": case "d3d11": backends.dx11 = true;
				case "metal": case "mtl": backends.metal = true;
				case "opengl": case "gles": case "gl": backends.gl = true;
				case "webgpu": backends.browser_webgpu = true;
				default: break;
			}
		}
	};
	return backends;
}

<*
 The power preference in `WGPU_POWER_PREF` (wgpu::PowerPreference::from_env): low, high or none.
 @return? NOT_FOUND : "the variable is not set or unknown"
*>
fn webgpu::PowerPreference? power_preference_from_env()
{
	@pool()
	{
		String value = env::tget_var("WGPU_POWER_PREF")!;
		switch (value.to_lower_copy(tmem))
		{
			case "low": return LOW_POWER;
			case "high": return HIGH_PERFORMANCE;
			case "none": return UNDEFINED;
			default: return NOT_FOUND~;
		}
	};
}

<*
 Debug and validation in safe (debug) builds, overridden by `WGPU_DEBUG` / `WGPU_VALIDATION`
 = 1 / 0 (wgpu::InstanceFlags::from_build_config().with_env()).
*>
fn native::InstanceFlag instance_flags_from_build_config_with_env()
{
	native::InstanceFlag flags = { .debug = env::COMPILER_SAFE_MODE, .validation = env::COMPILER_SAFE_MODE };
	@pool()
	{
		if (try v = env::tget_var("WGPU_DEBUG")) flags.debug = v != "0";
		if (try v = env::tget_var("WGPU_VALIDATION")) flags.validation = v != "0";
	};
	return flags;
}

<* Constructors of `WgpuSetup` (Rust: `WgpuSetup::from_display_handle` etc. and the `From` impls). *>
module egui_wgpu::wgpu_setup @feat(EGUI_WGPU);
import egui_wgpu;

<*
 Creates a new CREATE_NEW setup with the given display handle (WgpuSetup::from_display_handle).
 See wgpu_setup_create_new::from_display_handle for details.
*>
fn WgpuSetup from_display_handle(EguiDisplayHandle display_handle)
	=> { .kind = CREATE_NEW, .create_new = wgpu_setup_create_new::from_display_handle(display_handle) };

<*
 Creates a new CREATE_NEW setup without a display handle (WgpuSetup::without_display_handle).
 See wgpu_setup_create_new::without_display_handle for details.
*>
fn WgpuSetup without_display_handle() => { .kind = CREATE_NEW, .create_new = wgpu_setup_create_new::without_display_handle() };

<* WgpuSetup CREATE_NEW from its configuration (Rust: `From<WgpuSetupCreateNew>`). *>
fn WgpuSetup create_new(WgpuSetupCreateNew create_new) => { .kind = CREATE_NEW, .create_new = create_new };

<* WgpuSetup EXISTING from its objects (Rust: `From<WgpuSetupExisting>`). *>
fn WgpuSetup existing(WgpuSetupExisting existing) => { .kind = EXISTING, .existing = existing };

<* Constructors of `WgpuSetupCreateNew` (Rust: `WgpuSetupCreateNew::from_display_handle` etc.). *>
module egui_wgpu::wgpu_setup_create_new @feat(EGUI_WGPU);
import egui_wgpu, egui_wgpu::native @norecurse;

<*
 Creates a new configuration with the given display handle: without_display_handle() with `display_handle` set
 (WgpuSetupCreateNew::from_display_handle).

 This is the recommended constructor. Most platforms (Windows, macOS/iOS, Android, web) work fine without a
 display handle, but some (e.g. Wayland on Linux with GLES) require one. Providing it unconditionally ensures
 your app works everywhere. If you don't have a display handle available, use without_display_handle instead;
 it will still work on the majority of platforms.
*>
fn WgpuSetupCreateNew from_display_handle(EguiDisplayHandle display_handle)
{
	WgpuSetupCreateNew c = without_display_handle();
	c.display_handle = display_handle;
	return c;
}

<*
 Creates a new configuration without a display handle (WgpuSetupCreateNew::without_display_handle):
 backends from WGPU_BACKEND (default: primary + GL), flags from the build and the environment,
 power preference from WGPU_POWER_PREF (default: high performance), no adapter selector and the
 default device descriptor.

 A display handle is not required for headless operation (offscreen rendering, tests, compute-only workloads).
 It also isn't needed on most platforms even when presenting to a window; only some configurations (e.g.
 Wayland on Linux with GLES) require one. If you do have a display handle available, prefer from_display_handle
 for maximum compatibility. eframe's integrations will attempt to fill the display handle automatically if it
 is left empty.
*>
fn WgpuSetupCreateNew without_display_handle()
{
	native::InstanceBackend backends = native::BACKENDS_PRIMARY;
	backends.gl = true;
	return {
		.instance_descriptor = {
			.backends = egui_wgpu::backends_from_env() ?? backends,
			.flags = egui_wgpu::instance_flags_from_build_config_with_env(),
		},
		.power_preference = egui_wgpu::power_preference_from_env() ?? HIGH_PERFORMANCE,
		.device_descriptor = &egui_wgpu::default_device_descriptor,
	};
}
