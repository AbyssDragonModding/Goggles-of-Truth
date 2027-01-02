<*
 egui_wgpu::native - the pieces of wgpu-native that the vendor `webgpu` binding lacks or
 declares with a layout that does not match the bundled library (wgpu-native 0.19.1.1):
 * uint64_t fields/arguments are `CULong` in the binding, which is 32 bits on Windows, so every
   struct or call with a 64-bit size/offset is re-declared here with `ulong`;
 * WGPUBool is 32 bits (the binding's CBool is 1 byte, so the 3 bytes after it are uninitialised
   padding that C reads as part of the bool): every struct with a bool field is re-declared;
 * structs whose 0.19 layout differs (colour attachment, surface capabilities, limits);
 * wgpu.h extensions (wgpuDevicePoll, wgpuGetVersion) and calls with wrong signatures.

 The vendor library is not shipped with egui: fetch `webgpu.c3l` (c3c vendor-fetch webgpu) and
 add it to your project's dependencies, then enable the `EGUI_WGPU` feature.
*>
module egui_wgpu::native @feat(EGUI_WGPU);
import webgpu;

<* wgpu-native extension: process callbacks; with `wait` block until queued work is done. Returns true when the queue is empty. *>
extern fn uint device_poll(webgpu::Device device, uint wait, void* wrapped_submission_index = null) @cname("wgpuDevicePoll");

<* Pointer to the mapped bytes [offset, offset + size) of a buffer mapped for writing (or reading). *>
extern fn void* buffer_get_mapped_range(webgpu::Buffer buffer, usz offset, usz size) @cname("wgpuBufferGetMappedRange");

<* Pointer to the mapped bytes [offset, offset + size) of a buffer mapped for reading. *>
extern fn void* buffer_get_const_mapped_range(webgpu::Buffer buffer, usz offset, usz size) @cname("wgpuBufferGetConstMappedRange");

<* Called for every validation/out-of-memory error nobody captured with an error scope. *>
alias ErrorCallback = fn void(webgpu::ErrorType type, ZString message, void* user_data);

<* Install the uncaptured-error callback (wgpu-native panics on errors without one). *>
extern fn void device_set_uncaptured_error_callback(webgpu::Device device, ErrorCallback callback, void* user_data) @cname("wgpuDeviceSetUncapturedErrorCallback");

<* WGPURenderPassColorAttachment as wgpu-native 0.19.1 lays it out (no depthSlice). *>
struct RenderPassColorAttachment
{
	webgpu::ChainedStruct* next;
	webgpu::TextureView view;
	webgpu::TextureView resolve_target;
	webgpu::LoadOperation load_op;
	webgpu::StoreOperation store_op;
	webgpu::Color clear_value;
}

<* WGPURenderPassDescriptor using the 0.19.1 colour attachment layout. *>
struct RenderPassDescriptor
{
	webgpu::ChainedStruct* next;
	ZString label;
	usz color_attachment_count;
	RenderPassColorAttachment* color_attachments;
	RenderPassDepthStencilAttachment* depth_stencil_attachment;
	webgpu::QuerySet occlusion_query_set;
	webgpu::RenderPassTimestampWrites* timestamp_writes;
}

<* Begin a render pass from a 0.19.1-layout descriptor. *>
extern fn webgpu::RenderPassEncoder begin_render_pass(webgpu::CommandEncoder encoder, RenderPassDescriptor* descriptor) @cname("wgpuCommandEncoderBeginRenderPass");

<* End a render pass (returns nothing in C). *>
extern fn void render_pass_end(webgpu::RenderPassEncoder pass) @cname("wgpuRenderPassEncoderEnd");

<* WGPUSurfaceCapabilities as wgpu-native 0.19.1 lays it out (no `usages`). *>
struct SurfaceCapabilities
{
	webgpu::ChainedStructOut* next;
	usz format_count;
	webgpu::TextureFormat* formats;
	usz present_mode_count;
	webgpu::PresentMode* present_modes;
	usz alpha_mode_count;
	webgpu::CompositeAlphaMode* alpha_modes;
}

<* What the surface supports on `adapter`; free with surface_capabilities_free_members. *>
extern fn void surface_get_capabilities(webgpu::Surface surface, webgpu::Adapter adapter, SurfaceCapabilities* capabilities) @cname("wgpuSurfaceGetCapabilities");

<* Free the arrays of a SurfaceCapabilities (passed by value in 0.19). *>
extern fn void surface_capabilities_free_members(SurfaceCapabilities capabilities) @cname("wgpuSurfaceCapabilitiesFreeMembers");

<* Acquire the next surface texture (returns nothing in C). *>
extern fn void surface_get_current_texture(webgpu::Surface surface, webgpu::SurfaceTexture* texture) @cname("wgpuSurfaceGetCurrentTexture");

<* WGPUBufferDescriptor with a 64-bit size. *>
struct BufferDescriptor
{
	webgpu::ChainedStruct* next;
	ZString label;
	webgpu::BufferUsage usage;
	ulong size;
	uint mapped_at_creation;
}

<* Create a buffer. *>
extern fn webgpu::Buffer device_create_buffer(webgpu::Device device, BufferDescriptor* descriptor) @cname("wgpuDeviceCreateBuffer");

<* WGPUTextureDataLayout with a 64-bit offset. *>
struct TextureDataLayout
{
	webgpu::ChainedStruct* next;
	ulong offset;
	uint bytes_per_row;
	uint rows_per_image;
}

<* WGPUImageCopyBuffer using the 64-bit TextureDataLayout. *>
struct ImageCopyBuffer
{
	webgpu::ChainedStruct* next;
	TextureDataLayout layout;
	webgpu::Buffer buffer;
}

<* Write `data` into a texture region. *>
extern fn void queue_write_texture(webgpu::Queue queue, webgpu::ImageCopyTexture* destination, void* data, usz data_size,
                                   TextureDataLayout* data_layout, webgpu::Extent3D* write_size) @cname("wgpuQueueWriteTexture");

<* Write `data` into a buffer at `offset` (size must be a multiple of 4). *>
extern fn void queue_write_buffer(webgpu::Queue queue, webgpu::Buffer buffer, ulong offset, void* data, usz size) @cname("wgpuQueueWriteBuffer");

<* Copy a texture region into a buffer (rows padded to 256 bytes). *>
extern fn void command_encoder_copy_texture_to_buffer(webgpu::CommandEncoder encoder, webgpu::ImageCopyTexture* source,
                                                     ImageCopyBuffer* destination, webgpu::Extent3D* copy_size) @cname("wgpuCommandEncoderCopyTextureToBuffer");

<* WGPUBindGroupEntry with 64-bit offset/size. *>
struct BindGroupEntry
{
	webgpu::ChainedStruct* next;
	uint binding;
	webgpu::Buffer buffer;
	ulong offset;
	ulong size;
	webgpu::Sampler sampler;
	webgpu::TextureView texture_view;
}

<* WGPUBindGroupDescriptor using the 64-bit BindGroupEntry. *>
struct BindGroupDescriptor
{
	webgpu::ChainedStruct* next;
	ZString label;
	webgpu::BindGroupLayout layout;
	usz entry_count;
	BindGroupEntry* entries;
}

<* Create a bind group. *>
extern fn webgpu::BindGroup device_create_bind_group(webgpu::Device device, BindGroupDescriptor* descriptor) @cname("wgpuDeviceCreateBindGroup");

<* WGPUBufferBindingLayout with a 64-bit minimum binding size. *>
struct BufferBindingLayout
{
	webgpu::ChainedStruct* next;
	webgpu::BufferBindingType type;
	uint has_dynamic_offset;
	ulong min_binding_size;
}

<* WGPUBindGroupLayoutEntry using the 64-bit BufferBindingLayout. *>
struct BindGroupLayoutEntry
{
	webgpu::ChainedStruct* next;
	uint binding;
	webgpu::ShaderStage visibility;
	BufferBindingLayout buffer;
	webgpu::SamplerBindingLayout sampler;
	TextureBindingLayout texture;
	webgpu::StorageTextureBindingLayout storage_texture;
}

<* WGPUBindGroupLayoutDescriptor using the 64-bit entries. *>
struct BindGroupLayoutDescriptor
{
	webgpu::ChainedStruct* next;
	ZString label;
	usz entry_count;
	BindGroupLayoutEntry* entries;
}

<* Create a bind group layout. *>
extern fn webgpu::BindGroupLayout device_create_bind_group_layout(webgpu::Device device, BindGroupLayoutDescriptor* descriptor) @cname("wgpuDeviceCreateBindGroupLayout");

<* WGPUVertexAttribute with a 64-bit offset. *>
struct VertexAttribute
{
	webgpu::VertexFormat format;
	ulong offset;
	uint shader_location;
}

<* WGPUVertexBufferLayout with a 64-bit stride; pass its address as VertexState.buffers. *>
struct VertexBufferLayout
{
	ulong array_stride;
	webgpu::VertexStepMode step_mode;
	usz attribute_count;
	VertexAttribute* attributes;
}

<* Bind a vertex buffer range. *>
extern fn void render_pass_set_vertex_buffer(webgpu::RenderPassEncoder pass, uint slot, webgpu::Buffer buffer, ulong offset, ulong size) @cname("wgpuRenderPassEncoderSetVertexBuffer");

<* Bind an index buffer range. *>
extern fn void render_pass_set_index_buffer(webgpu::RenderPassEncoder pass, webgpu::Buffer buffer, webgpu::IndexFormat format, ulong offset, ulong size) @cname("wgpuRenderPassEncoderSetIndexBuffer");

<* WGPULimits of wgpu-native 0.19 with 64-bit sizes. *>
struct Limits
{
	uint max_texture_dimension_1d;
	uint max_texture_dimension_2d;
	uint max_texture_dimension_3d;
	uint max_texture_array_layers;
	uint max_bind_groups;
	uint max_bind_groups_plus_vertex_buffers;
	uint max_bindings_per_bind_group;
	uint max_dynamic_uniform_buffers_per_pipeline_layout;
	uint max_dynamic_storage_buffers_per_pipeline_layout;
	uint max_sampled_textures_per_shader_stage;
	uint max_samplers_per_shader_stage;
	uint max_storage_buffers_per_shader_stage;
	uint max_storage_textures_per_shader_stage;
	uint max_uniform_buffers_per_shader_stage;
	ulong max_uniform_buffer_binding_size;
	ulong max_storage_buffer_binding_size;
	uint min_uniform_buffer_offset_alignment;
	uint min_storage_buffer_offset_alignment;
	uint max_vertex_buffers;
	ulong max_buffer_size;
	uint max_vertex_attributes;
	uint max_vertex_buffer_array_stride;
	uint max_inter_stage_shader_components;
	uint max_inter_stage_shader_variables;
	uint max_color_attachments;
	uint max_color_attachment_bytes_per_sample;
	uint max_compute_workgroup_storage_size;
	uint max_compute_invocations_per_workgroup;
	uint max_compute_workgroup_size_x;
	uint max_compute_workgroup_size_y;
	uint max_compute_workgroup_size_z;
	uint max_compute_workgroups_per_dimension;
}

<* WGPUSupportedLimits. *>
struct SupportedLimits
{
	webgpu::ChainedStructOut* next;
	Limits limits;
}

<* The limits of a device; returns non-zero on success. *>
extern fn uint device_get_limits(webgpu::Device device, SupportedLimits* limits) @cname("wgpuDeviceGetLimits");

<* WGPUDepthStencilState with 32-bit WGPUBool. *>
struct DepthStencilState
{
	webgpu::ChainedStruct* next;
	webgpu::TextureFormat format;
	uint depth_write_enabled;
	webgpu::CompareFunction depth_compare;
	webgpu::StencilFaceState stencil_front;
	webgpu::StencilFaceState stencil_back;
	uint stencil_read_mask;
	uint stencil_write_mask;
	int depth_bias;
	float depth_bias_slope_scale;
	float depth_bias_clamp;
}

<* WGPUTextureBindingLayout with a 32-bit WGPUBool. *>
struct TextureBindingLayout
{
	webgpu::ChainedStruct* next;
	webgpu::TextureSampleType sample_type;
	webgpu::TextureViewDimension view_dimension;
	uint multisampled;
}

<* WGPUMultisampleState with a 32-bit WGPUBool. *>
struct MultisampleState
{
	webgpu::ChainedStruct* next;
	uint count;
	uint mask;
	uint alpha_to_coverage_enabled;
}

<* WGPURenderPipelineDescriptor using the 32-bit-bool MultisampleState and DepthStencilState. *>
struct RenderPipelineDescriptor
{
	webgpu::ChainedStruct* next;
	ZString label;
	webgpu::PipelineLayout layout;
	webgpu::VertexState vertex;
	webgpu::PrimitiveState primitive;
	DepthStencilState* depth_stencil;
	MultisampleState multisample;
	webgpu::FragmentState* fragment;
}

<* Create a render pipeline. *>
extern fn webgpu::RenderPipeline device_create_render_pipeline(webgpu::Device device, RenderPipelineDescriptor* descriptor) @cname("wgpuDeviceCreateRenderPipeline");

<* WGPURequestAdapterOptions with a 32-bit WGPUBool; pass its address cast to webgpu::RequestAdapterOptions*. *>
struct RequestAdapterOptions
{
	webgpu::ChainedStruct* next;
	webgpu::Surface compatible_surface;
	webgpu::PowerPreference power_preference;
	webgpu::BackendType backend_type;
	uint force_fallback_adapter;
}

// ---------------------------------------------------------------------------
// wgpu.h (wgpu-native 0.19) extensions used by WgpuSetup, RenderState and CaptureState

<* A chained struct with a raw `sType`, for wgpu-native's own sTypes that `webgpu::SType` lacks. *>
struct ChainedStruct
{
	ChainedStruct* next;
	uint s_type;
}

<* WGPUSType_InstanceExtras (wgpu.h). *>
const uint STYPE_INSTANCE_EXTRAS = 0x00030006;
<* WGPUSType_SurfaceConfigurationExtras (wgpu.h). *>
const uint STYPE_SURFACE_CONFIGURATION_EXTRAS = 0x0003000A;

<* WGPUInstanceBackendFlags: which backends an instance may use (wgpu::Backends). All false = all backends. *>
bitstruct InstanceBackend : uint
{
	bool vulkan : 0;
	bool gl : 1;
	bool metal : 2;
	bool dx12 : 3;
	bool dx11 : 4;
	bool browser_webgpu : 5;
}

<* Vulkan, Metal, DX12 and browser WebGPU (wgpu::Backends::PRIMARY). *>
const InstanceBackend BACKENDS_PRIMARY = { .vulkan, .metal, .dx12, .browser_webgpu };
<* GL and DX11 (wgpu::Backends::SECONDARY). *>
const InstanceBackend BACKENDS_SECONDARY = { .gl, .dx11 };

<* WGPUInstanceFlags (wgpu::InstanceFlags). *>
bitstruct InstanceFlag : uint
{
	bool debug : 0;
	bool validation : 1;
	bool discard_hal_labels : 2;
}

<* WGPUInstanceExtras: chain it into webgpu::InstanceDescriptor to pick backends and flags. *>
struct InstanceExtras
{
	ChainedStruct chain;
	InstanceBackend backends;
	InstanceFlag flags;
	uint dx12_shader_compiler;
	uint gles3_minor_version;
	ZString dxil_path;
	ZString dxc_path;
}

<* How to create a wgpu instance (the parts of wgpu::InstanceDescriptor that wgpu-native 0.19 takes). *>
struct InstanceDescriptor
{
	<* Backends wgpu may use; all false = every backend. *>
	InstanceBackend backends;
	<* Debug/validation flags. *>
	InstanceFlag flags;
}

<* WGPUInstanceEnumerateAdapterOptions. *>
struct InstanceEnumerateAdapterOptions
{
	ChainedStruct* next;
	InstanceBackend backends;
}

<* Writes up to the returned count of adapters into `adapters` (pass null first to get the count). *>
extern fn usz instance_enumerate_adapters(webgpu::Instance instance, InstanceEnumerateAdapterOptions* options, webgpu::Adapter* adapters) @cname("wgpuInstanceEnumerateAdapters");

<* WGPUSurfaceConfigurationExtras: chain it into webgpu::SurfaceConfiguration. *>
struct SurfaceConfigurationExtras
{
	ChainedStruct chain;
	uint desired_maximum_frame_latency;
}

<* WGPURequiredLimits with the 64-bit Limits. *>
struct RequiredLimits
{
	ChainedStruct* next;
	Limits limits;
}

<* WGPUQueueDescriptor. *>
struct QueueDescriptor
{
	ChainedStruct* next;
	ZString label;
}

<* WGPUDeviceDescriptor as wgpu-native 0.19 lays it out (64-bit RequiredLimits, no error callback info). *>
struct DeviceDescriptor
{
	ChainedStruct* next;
	ZString label;
	usz required_feature_count;
	webgpu::FeatureName* required_features;
	RequiredLimits* required_limits;
	QueueDescriptor default_queue;
	void* device_lost_callback;
	void* device_lost_userdata;
}

<* The limits of an adapter; returns non-zero on success. *>
extern fn uint adapter_get_limits(webgpu::Adapter adapter, SupportedLimits* limits) @cname("wgpuAdapterGetLimits");

<* WGPURenderPassDepthStencilAttachment with 32-bit WGPUBools. *>
struct RenderPassDepthStencilAttachment
{
	webgpu::TextureView view;
	webgpu::LoadOperation depth_load_op;
	webgpu::StoreOperation depth_store_op;
	float depth_clear_value;
	uint depth_read_only;
	webgpu::LoadOperation stencil_load_op;
	webgpu::StoreOperation stencil_store_op;
	uint stencil_clear_value;
	uint stencil_read_only;
}

// The static wgpu_native library needs these system libraries besides the ones in webgpu.c3l's
// manifest. @link takes effect through a function of the module, so get_version lives in each.
module egui_wgpu::native @feat(EGUI_WGPU) @feat(WIN32) @link("gdi32", "opengl32", "user32", "ole32", "oleaut32", "ws2_32", "ntdll");
<* The packed version of the linked wgpu-native, e.g. 0x00130101 for 0.19.1.1. *>
extern fn uint get_version() @cname("wgpuGetVersion");
<* user32 GetClientRect: the client area of `hwnd` as { left, top, right, bottom }; non-zero on success. *>
extern fn int get_client_rect(void* hwnd, int[4]* rect) @cname("GetClientRect");

module egui_wgpu::native @feat(EGUI_WGPU) @feat(LINUX) @link("dl", "pthread", "m");
import std::os;
<* The packed version of the linked wgpu-native, e.g. 0x00130101 for 0.19.1.1. *>
extern fn uint get_version() @cname("wgpuGetVersion");
<* Signature of Xlib's XGetGeometry. *>
alias XGetGeometryFn = fn int(void* display, ulong window, ulong* root, int* x, int* y, uint* width, uint* height,
                              uint* border_width, uint* depth);
XGetGeometryFn x_get_geometry_fn @local;
<*
 Xlib XGetGeometry: position, size, border and depth of an X11 window; non-zero on success.
 libX11 is loaded on first use (an Xlib window handle implies it is loaded already), so linking
 egui_wgpu does not need the X11 development files.
*>
fn int x_get_geometry(void* display, ulong window, ulong* root, int* x, int* y, uint* width, uint* height,
                      uint* border_width, uint* depth)
{
	if (!x_get_geometry_fn)
	{
		DylibHandle lib = os::dlopen_any("libX11.so.6", "libX11.so") ?? null;
		if (!lib) return 0;
		x_get_geometry_fn = (XGetGeometryFn)os::dlsym(lib, "XGetGeometry");
		if (!x_get_geometry_fn) return 0;
	}
	return x_get_geometry_fn(display, window, root, x, y, width, height, border_width, depth);
}

// macOS: from libwgpu_native.a's undefined symbols (MTL*, CF*, kCAGravity*, objc_* runtime calls).
module egui_wgpu::native @feat(EGUI_WGPU) @feat(MACOS) @link("Metal.framework", "QuartzCore.framework", "CoreFoundation.framework", "Foundation.framework", "IOKit.framework", "IOSurface.framework", "objc");
<* The packed version of the linked wgpu-native, e.g. 0x00130101 for 0.19.1.1. *>
extern fn uint get_version() @cname("wgpuGetVersion");
<* The Objective-C selector named `name`. *>
extern fn void* sel_register_name(ZString name) @cname("sel_registerName");
<* objc_msgSend, cast to the method's signature before calling. *>
extern fn void objc_msg_send() @cname("objc_msgSend");

<* objc_msgSend for a getter returning a CGSize (arm64: no stret). *>
alias SizeGetter = fn double[<2>](void* receiver, void* selector);
<* objc_msgSend for a setter taking a BOOL. *>
alias BoolSetter = fn void(void* receiver, void* selector, bool value);

<* `[layer drawableSize]` of a CAMetalLayer, in pixels. *>
fn double[<2>] metal_layer_drawable_size(void* layer)
{
	return ((SizeGetter)&objc_msg_send)(layer, sel_register_name("drawableSize"));
}

<* `[layer setPresentsWithTransaction:value]` of a CAMetalLayer. *>
fn void metal_layer_set_presents_with_transaction(void* layer, bool value)
{
	((BoolSetter)&objc_msg_send)(layer, sel_register_name("setPresentsWithTransaction:"), value);
}

module egui_wgpu::native @feat(EGUI_WGPU) @feat(!WIN32) @feat(!LINUX) @feat(!MACOS);
<* The packed version of the linked wgpu-native, e.g. 0x00130101 for 0.19.1.1. *>
extern fn uint get_version() @cname("wgpuGetVersion");
