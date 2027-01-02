<*
 egui_vulkan - draws egui's tessellated output with Vulkan (the role of egui-wgpu / egui_glow).
 Built on the official C3 vendor `vulkan` bindings (`c3c vendor-fetch vulkan`, module
 vulkan::vk). Compiled only when the project enables the `EGUI_VULKAN` feature and depends
 on the `vulkan` library (see README).

 Two levels:
 * `Renderer` (this file): pipeline, textures, vertex/index buffers and paint callbacks
   (`CallbackFn`, made with `callback_fn::new`). Use it inside
   your own render pass, like egui_wgpu::Renderer:
   ```
   renderer.init(gpu, device, my_render_pass)!;          // subpass 0, 2 frames in flight
   // every frame, after waiting for the fence of `frame_slot`:
   renderer.begin_frame(frame_slot);                      // releases what that slot retired
   foreach (s : delta.set) renderer.update_texture(cmd, s.id, &s.delta)!;  // outside the pass
   renderer.prepare_callbacks(cmd, size_px, pixels_per_point, primitives);  // CallbackFn.prepare
   vk::cmdBeginRenderPass(cmd, ...);
   renderer.paint(cmd, size_px, pixels_per_point, primitives)!;
   vk::cmdEndRenderPass(cmd);
   foreach (id : delta.free) renderer.free_texture(id);  // after painting, like egui-wgpu
   ```
   `update_buffers` (before the pass: vertices/indices + CallbackFn.prepare) and `render` (inside
   it) are the same split under egui-wgpu's names; `paint` does both but the prepare step.
 * Without the loader (e.g. in a Vulkan layer): every call of the Renderer goes through its
   `DeviceFns` table (device_fns.c3). `init` fills it from the linked loader;
   `init_with_device` loads it only through the proc-addr functions you give (a layer: the
   next link's vkGetInstanceProcAddr / vkGetDeviceProcAddr), and with a queue it can upload
   textures on its own (`update_textures_now`), so it only needs your command buffer inside
   your render pass:
   ```
   DeviceContext dc = {
       .get_instance_proc_addr = next_gipa, .get_device_proc_addr = next_gdpa,
       .instance = instance, .physical_device = gpu, .device = device,
       .queue_family = family, .queue = queue,
       .set_device_loader_data = set_loader_data,   // VkLayerDeviceCreateInfo's callback
   };
   renderer.init_with_device(&dc, my_render_pass, 0, image_count)!;
   // every frame (my command buffer, after waiting for the fence of `slot`):
   renderer.begin_frame(slot);
   renderer.update_textures_now(&delta)!;          // own submission on `queue`, waits for it
   ScreenDescriptor screen = { { width, height }, pixels_per_point };
   renderer.update_buffers(cmd, primitives, &screen)!;
   next.cmd_begin_render_pass(cmd, ...);           // my pass, my framebuffer
   renderer.render(cmd, primitives, &screen);
   next.cmd_end_render_pass(cmd);
   renderer.free_textures(&delta);
   ```
 * `Painter` (painter.c3): owns instance, device and, per window (viewport), a surface,
   swapchain and frame sync; one call per frame and window: `painter.paint_viewport(...)`
   (`paint_and_update_textures` for the first window). With several windows it drives the
   renderer in submission serial mode (`begin_submission` / `release_completed`).

 Colour pipeline (egui_glow's non-sRGB path): the render target must be a UNORM format
 (e.g. B8G8R8A8_UNORM, not _SRGB), textures are R8G8B8A8_UNORM, everything is premultiplied
 sRGBA and blended in gamma space: out = vertex_color * texture(uv);
 blend ONE, ONE_MINUS_SRC_ALPHA (color) and ONE_MINUS_DST_ALPHA, ONE (alpha).
*>
module egui_vulkan @feat(EGUI_VULKAN & !WASM);
import vulkan::vk, emath, ecolor, epaint, std::io, std::collections::list, std::math @norecurse;

<* The scissor rectangle of a clip rect: nothing of it is visible, so the primitive is skipped. *>
excuse NOTHING_VISIBLE;
<* Faults of the Renderer's texture and buffer handling. *>
excuse TEXTURE_NOT_FOUND, TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE, NO_SUITABLE_MEMORY;
<* A PaintCallback that is not an egui_vulkan::CallbackFn. *>
excuse NOT_A_VULKAN_CALLBACK;

<* Upper bound on frames in flight (sizes the per-frame arrays). *>
const uint MAX_FRAMES_IN_FLIGHT = 4;
const uint DESCRIPTOR_POOL_SIZE = 256;

<* The compiled SPIR-V shaders (egui-wgpu's egui.wgsl). *>
const char[*] VERT_SPV = $embed("shaders/egui.vert.spv");
const char[*] FRAG_SPV = $embed("shaders/egui.frag.spv");

<* The push constant block of egui.vert. *>
struct PushConstants
{
	float[2] screen_size_points;
}

<* A buffer with its own memory; `mapped` is non-null for host-visible buffers (persistently mapped). *>
struct GpuBuffer
{
	VkBuffer buffer;
	VkDeviceMemory memory;
	void* mapped;
	VkDeviceSize size;
}

<* One egui texture on the GPU. *>
struct GpuTexture
{
	TextureId id;
	VkImage image;            // 0 for native (user-registered) textures
	VkDeviceMemory memory;
	VkImageView view;         // owned unless `native`
	VkDescriptorSet set;
	VkDescriptorPool pool;    // the pool `set` came from
	uint[<2>] size;
	TextureOptions options;
	bool native;
}

<* A resource that may still be in use by the GPU; destroyed when its frame slot comes around again. *>
struct Retired
{
	VkImage image;
	VkDeviceMemory memory;
	VkImageView view;
	VkDescriptorSet set;
	VkDescriptorPool pool;
	VkBuffer buffer;
	<* Submission serial mode (see `Renderer.begin_submission`): the submission it was retired in. *>
	ulong serial;
}

<* Vertex, index and staging data of one frame in flight. *>
struct FrameResources
{
	GpuBuffer vertices;
	GpuBuffer indices;
	List{Retired} retired;
}

<*
 What a Vulkan paint callback records into (egui-ash's `CallbackContext`): the command buffer
 egui is recording and the renderer (for its device, textures and frame slot). Without the
 loader (a Vulkan layer), record through the renderer's table: `context.renderer.fns.cmd_draw_indexed(...)`.
*>
struct CallbackContext
{
	VkCommandBuffer command_buffer;
	Renderer* renderer;
}

<*
 The custom Vulkan painting of a `CallbackFn` (Rust: egui-ash's `Fn(PaintCallbackInfo, &mut
 CallbackContext)` closure; egui_wgpu's `CallbackTrait::paint`). It is called inside egui's
 render pass (the subpass given to `Renderer.init`) with the viewport set to
 `info.viewport_in_pixels()` and the scissor set to `info.clip_rect_in_pixels()`. It may bind its
 own pipeline (compatible with that render pass), descriptor sets and buffers; egui binds its own
 state again afterwards.
*>
alias CallbackFnFn = fn void(PaintCallbackInfo info, CallbackContext* context, void* user);

<*
 The optional step of a `CallbackFn` before egui's render pass (like egui_wgpu's
 `CallbackTrait::prepare`): record uploads, barriers or offscreen passes into
 `context.command_buffer`, which is outside any render pass. Run by `Renderer.prepare_callbacks`.
*>
alias CallbackPrepareFn = fn void(PaintCallbackInfo info, CallbackContext* context, void* user);

<*
 A callback for custom rendering with Vulkan inside egui (Rust: egui-ash's `CallbackFn`,
 egui_glow's `CallbackFn`): put a pointer to it in an `epaint::PaintCallback` and add that
 (`ui.painter().add(shape::paint_callback(rect, &my_callback))`). The renderer runs
 it when it meets the callback; callbacks of other types are skipped with a warning. The
 CallbackFn (and `user`) must stay alive until the frame is recorded.
*>
struct CallbackFn
{
	CallbackFnFn f;             // paints inside egui's render pass
	void* user;                 // passed to `f` and `prepare`
	CallbackPrepareFn prepare;  // optional: runs before the render pass
}

<* Records egui's primitives into a Vulkan command buffer (egui-wgpu's Renderer). *>
struct Renderer
{
	<* Every Vulkan call of the renderer goes through this table (see DeviceFns). *>
	DeviceFns fns;
	VkPhysicalDevice gpu;
	VkDevice device;
	VkPhysicalDeviceMemoryProperties memory_properties;
	uint max_texture_dim;
	VkDescriptorSetLayout set_layout;
	VkPipelineLayout pipeline_layout;
	VkPipeline pipeline;
	List{VkDescriptorPool} descriptor_pools;
	VkSampler[12] samplers;                 // lazily created, see sampler_index()
	List{GpuTexture} textures;
	FrameResources[MAX_FRAMES_IN_FLIGHT] frames;
	uint frames_in_flight;
	uint frame_slot;
	ulong next_native_id;
	bool warned_unsupported_callback;
	<* The vertex/index buffers `paint` fills when set (begin_submission); null: `frames[frame_slot]`. *>
	FrameResources* active;
	<* The pipeline `paint` binds (0: `pipeline`); see use_pipeline. *>
	VkPipeline active_pipeline;
	<* Non-zero in submission serial mode: retired resources are tagged with it and kept in `pending`. *>
	ulong serial;
	<* Resources retired in submission serial mode, destroyed by release_completed. *>
	List{Retired} pending;
	<* The queue of update_textures_now (0: not set, see set_upload_queue) and what it records with. *>
	VkQueue upload_queue;
	uint upload_queue_family;
	PfnSetDeviceLoaderData set_device_loader_data;
	VkCommandPool upload_pool;
	VkCommandBuffer upload_cmd;
	VkFence upload_fence;
}

<*
 The size of the render target and its scale (Rust: `egui_wgpu::ScreenDescriptor`), for
 `Renderer.update_buffers` and `Renderer.render`.
*>
struct ScreenDescriptor
{
	<* Size of the render target (the framebuffer) in physical pixels. *>
	uint[<2>] size_in_pixels;
	<* High-DPI scale factor (physical pixels per egui point). *>
	float pixels_per_point;
}

<* The target size in "logical" points (Rust: `ScreenDescriptor::screen_size_in_points`). *>
fn float[<2>] ScreenDescriptor.screen_size_in_points(&self) => (float[<2>])self.size_in_pixels / self.pixels_per_point;

<*
 A Vulkan device the renderer did not create and must not reach through the loader: the
 proc-addr functions to load `DeviceFns` with and the handles to draw with. In a Vulkan layer
 these are the next link's vkGetInstanceProcAddr / vkGetDeviceProcAddr (from
 VkLayerInstanceCreateInfo / VkLayerDeviceCreateInfo) and the objects the application created.
 See `Renderer.init_with_device`.
*>
struct DeviceContext
{
	PfnGetInstanceProcAddr get_instance_proc_addr;
	PfnGetDeviceProcAddr get_device_proc_addr;
	VkInstance instance;
	VkPhysicalDevice physical_device;
	VkDevice device;
	<*
	 Optional (0: no `update_textures_now`): the queue (of family `queue_family`) that
	 `update_textures_now` submits texture uploads to. Use the queue the frames are submitted to.
	*>
	VkQueue queue;
	uint queue_family;
	<*
	 Optional: in a layer, the `pfnSetDeviceLoaderData` of VkLayerDeviceCreateInfo
	 (VK_LOADER_DATA_CALLBACK); called on the command buffer the renderer allocates for uploads.
	*>
	PfnSetDeviceLoaderData set_device_loader_data;
}

<*
 Create the pipeline for `render_pass`/`subpass` (one UNORM color attachment, 1 sample).
 `frames_in_flight`: how many frame slots you cycle through with `begin_frame`. The renderer's lists (textures,
 descriptor pools, retired resources) are allocated with `allocator` and remember it.
 @require frames_in_flight >= 1 && frames_in_flight <= MAX_FRAMES_IN_FLIGHT
 @return? OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY : "or any other Vulkan fault from pipeline creation"
*>
fn void? Renderer.init(&self, VkPhysicalDevice gpu, VkDevice device, VkRenderPass render_pass, uint subpass = 0, uint frames_in_flight = 2,
	Allocator allocator = mem)
{
	DeviceFns fns = device_fns::from_loader(device)!;
	return self.init_with_fns(&fns, gpu, device, render_pass, subpass, frames_in_flight, allocator);
}

<*
 Like `init`, but load the Vulkan functions through the proc-addr functions of `context` instead
 of the linked loader, so that nothing of the loader is called (for a Vulkan layer, see the
 module docs); with `context.queue` set, `update_textures_now` can upload on its own.
 @require frames_in_flight >= 1 && frames_in_flight <= MAX_FRAMES_IN_FLIGHT
 @require context.get_instance_proc_addr != null && context.get_device_proc_addr != null
 @return? MISSING_FUNCTION : "a function of DeviceFns was not found (see missing_device_function())"
 @return? OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY : "or any other Vulkan fault from pipeline creation"
*>
fn void? Renderer.init_with_device(&self, DeviceContext* context, VkRenderPass render_pass, uint subpass = 0, uint frames_in_flight = 2,
	Allocator allocator = mem)
{
	DeviceFns fns = device_fns::load(context.get_instance_proc_addr, context.instance, context.get_device_proc_addr, context.device)!;
	self.init_with_fns(&fns, context.physical_device, context.device, render_pass, subpass, frames_in_flight, allocator)!;
	if (context.queue) self.set_upload_queue(context.queue_family, context.queue, context.set_device_loader_data);
}

<*
 Like `init`, with every Vulkan call going through `fns` (copied), e.g. from
 `device_fns::load(next_gipa, instance, next_gdpa, device)` in a Vulkan layer.
 @require frames_in_flight >= 1 && frames_in_flight <= MAX_FRAMES_IN_FLIGHT
 @return? OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY : "or any other Vulkan fault from pipeline creation"
*>
fn void? Renderer.init_with_fns(&self, DeviceFns* fns, VkPhysicalDevice gpu, VkDevice device, VkRenderPass render_pass, uint subpass = 0,
	uint frames_in_flight = 2, Allocator allocator = mem)
{
	*self = { .fns = *fns, .gpu = gpu, .device = device, .frames_in_flight = frames_in_flight };
	self.fns.get_physical_device_memory_properties(gpu, &self.memory_properties);
	VkPhysicalDeviceProperties props;
	self.fns.get_physical_device_properties(gpu, &props);
	self.max_texture_dim = props.limits.maxImageDimension2D;
	self.textures.init(allocator);
	self.descriptor_pools.init(allocator);
	self.pending.init(allocator);
	foreach (&f : self.frames) f.retired.init(allocator);
	defer catch self.destroy();

	VkDescriptorSetLayoutBinding binding = {
		.binding = 0,
		.descriptorType = COMBINED_IMAGE_SAMPLER,
		.descriptorCount = 1,
		.stageFlags = SHADER_STAGE_FRAGMENT,
	};
	VkDescriptorSetLayoutCreateInfo set_layout_info = {
		.sType = DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
		.bindingCount = 1,
		.pBindings = &binding,
	};
	check(self.fns.create_descriptor_set_layout(device, &set_layout_info, null, &self.set_layout))!;

	VkPushConstantRange push_range = { .stageFlags = SHADER_STAGE_VERTEX, .offset = 0, .size = PushConstants::size };
	VkPipelineLayoutCreateInfo layout_info = {
		.sType = PIPELINE_LAYOUT_CREATE_INFO,
		.setLayoutCount = 1,
		.pSetLayouts = &self.set_layout,
		.pushConstantRangeCount = 1,
		.pPushConstantRanges = &push_range,
	};
	check(self.fns.create_pipeline_layout(device, &layout_info, null, &self.pipeline_layout))!;

	self.pipeline = create_pipeline(&self.fns, device, self.pipeline_layout, render_pass, subpass)!;
}

fn VkShaderModule? create_shader_module(DeviceFns* fns, VkDevice device, char[] spirv)
{
	// $embed data is only byte aligned; SPIR-V must be handed over as 32-bit words.
	@pool()
	{
		uint[] words = alloc::new_array(tmem, uint, (spirv.len + 3) / 4);
		((char*)words.ptr)[:spirv.len] = spirv[..];
		VkShaderModuleCreateInfo info = { .sType = SHADER_MODULE_CREATE_INFO, .codeSize = spirv.len, .pCode = words.ptr };
		VkShaderModule module_;
		check(fns.create_shader_module(device, &info, null, &module_))!;
		return module_;
	};
}

fn VkPipeline? create_pipeline(DeviceFns* fns, VkDevice device, VkPipelineLayout layout, VkRenderPass render_pass, uint subpass)
{
	VkShaderModule vert = create_shader_module(fns, device, &VERT_SPV)!;
	defer fns.destroy_shader_module(device, vert, null);
	VkShaderModule frag = create_shader_module(fns, device, &FRAG_SPV)!;
	defer fns.destroy_shader_module(device, frag, null);

	VkPipelineShaderStageCreateInfo[2] stages = {
		{ .sType = PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = VERTEX_BIT, .vkmodule = vert, .pName = "main" },
		{ .sType = PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = FRAGMENT_BIT, .vkmodule = frag, .pName = "main" },
	};

	// epaint::Vertex: pos float2 @0, uv float2 @8, color R8G8B8A8 @16, stride 20
	VkVertexInputBindingDescription vertex_binding = { .binding = 0, .stride = Vertex::size, .inputRate = VERTEX };
	VkVertexInputAttributeDescription[3] attributes = {
		{ .location = 0, .binding = 0, .format = R32G32_SFLOAT, .offset = (uint)$reflect(Vertex.pos).offset },
		{ .location = 1, .binding = 0, .format = R32G32_SFLOAT, .offset = (uint)$reflect(Vertex.uv).offset },
		{ .location = 2, .binding = 0, .format = R8G8B8A8_UNORM, .offset = (uint)$reflect(Vertex.color).offset },
	};
	VkPipelineVertexInputStateCreateInfo vertex_input = {
		.sType = PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
		.vertexBindingDescriptionCount = 1,
		.pVertexBindingDescriptions = &vertex_binding,
		.vertexAttributeDescriptionCount = 3,
		.pVertexAttributeDescriptions = &attributes,
	};
	VkPipelineInputAssemblyStateCreateInfo input_assembly = {
		.sType = PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
		.topology = TRIANGLE_LIST,
	};
	VkPipelineViewportStateCreateInfo viewport_state = {
		.sType = PIPELINE_VIEWPORT_STATE_CREATE_INFO,
		.viewportCount = 1,
		.scissorCount = 1,
	};
	VkPipelineRasterizationStateCreateInfo rasterization = {
		.sType = PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		.polygonMode = FILL,
		.cullMode = 0,
		.frontFace = COUNTER_CLOCKWISE,
		.lineWidth = 1.0f,
	};
	VkPipelineMultisampleStateCreateInfo multisample = {
		.sType = PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
		.rasterizationSamples = COUNT_1_BIT,
	};
	// Premultiplied alpha.
	VkPipelineColorBlendAttachmentState blend_attachment = {
		.blendEnable = vk::VK_TRUE,
		.srcColorBlendFactor = ONE,
		.dstColorBlendFactor = ONE_MINUS_SRC_ALPHA,
		.colorBlendOp = ADD,
		.srcAlphaBlendFactor = ONE_MINUS_DST_ALPHA,
		.dstAlphaBlendFactor = ONE,
		.alphaBlendOp = ADD,
		.colorWriteMask = COLOR_COMPONENT_RGBA,
	};
	VkPipelineColorBlendStateCreateInfo color_blend = {
		.sType = PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
		.attachmentCount = 1,
		.pAttachments = &blend_attachment,
	};
	VkDynamicState[2] dynamic_states = { VIEWPORT, SCISSOR };
	VkPipelineDynamicStateCreateInfo dynamic_state = {
		.sType = PIPELINE_DYNAMIC_STATE_CREATE_INFO,
		.dynamicStateCount = 2,
		.pDynamicStates = &dynamic_states,
	};

	VkGraphicsPipelineCreateInfo info = {
		.sType = GRAPHICS_PIPELINE_CREATE_INFO,
		.stageCount = 2,
		.pStages = &stages,
		.pVertexInputState = &vertex_input,
		.pInputAssemblyState = &input_assembly,
		.pViewportState = &viewport_state,
		.pRasterizationState = &rasterization,
		.pMultisampleState = &multisample,
		.pColorBlendState = &color_blend,
		.pDynamicState = &dynamic_state,
		.layout = layout,
		.renderPass = render_pass,
		.subpass = subpass,
		.basePipelineIndex = -1,
	};
	VkPipeline pipeline;
	check(fns.create_graphics_pipelines(device, (VkPipelineCache)0, 1, &info, null, &pipeline))!;
	return pipeline;
}

<* Destroy everything (idempotent). The device must be idle (no frame using these resources in flight). *>
fn void Renderer.destroy(&self)
{
	VkDevice device = self.device;
	if (!device) return;
	for (uint i = 0; i < MAX_FRAMES_IN_FLIGHT; i++)
	{
		self.release_retired(i);
		self.frames[i].retired.free();
		self.destroy_buffer(&self.frames[i].vertices);
		self.destroy_buffer(&self.frames[i].indices);
	}
	self.release_completed(ulong::max);
	self.pending.free();
	foreach (&t : self.textures)
	{
		if (!t.native)
		{
			self.fns.destroy_image_view(device, t.view, null);
			self.fns.destroy_image(device, t.image, null);
			self.fns.free_memory(device, t.memory, null);
		}
	}
	self.textures.free();
	foreach (pool : self.descriptor_pools) self.fns.destroy_descriptor_pool(device, pool, null);
	self.descriptor_pools.free();
	foreach (s : self.samplers) if (s) self.fns.destroy_sampler(device, s, null);
	if (self.upload_fence) self.fns.destroy_fence(device, self.upload_fence, null);
	if (self.upload_pool) self.fns.destroy_command_pool(device, self.upload_pool, null);   // frees upload_cmd
	self.fns.destroy_pipeline(device, self.pipeline, null);
	self.fns.destroy_pipeline_layout(device, self.pipeline_layout, null);
	self.fns.destroy_descriptor_set_layout(device, self.set_layout, null);
	*self = {};
}

<* The largest texture width/height the device supports (give this to egui). *>
fn uint Renderer.max_texture_side(&self) => self.max_texture_dim;

<*
 Start frame `frame_slot` (0 .. frames_in_flight-1). Call once the GPU has finished the
 previous frame that used this slot (i.e. after waiting for its fence): resources retired
 by that frame (replaced/freed textures, staging buffers) are destroyed now.
 @require frame_slot < self.frames_in_flight
*>
fn void Renderer.begin_frame(&self, uint frame_slot)
{
	self.frame_slot = frame_slot;
	self.active = null;
	self.serial = 0;
	self.release_retired(frame_slot);
}

<*
 Start recording submission number `serial` (submission serial mode, for several swapchains
 sharing this renderer, as egui_vulkan::Painter does with one window per viewport): `paint`
 fills `buffers` (which the caller owns, destroys with destroy_buffer, and only passes in once
 the GPU has finished the previous submission that used them), and every resource retired
 from now on (replaced or freed textures, staging buffers) is tagged with `serial` and only
 destroyed by `release_completed` once every submission up to `serial` has finished, whichever
 window it was for. `frame_slot` is what paint callbacks see as `renderer.frame_slot`.
 @require serial > 0 : "serials start at 1 and grow with every submission"
 @require frame_slot < self.frames_in_flight
 @require buffers != null
*>
fn void Renderer.begin_submission(&self, uint frame_slot, FrameResources* buffers, ulong serial)
{
	self.frame_slot = frame_slot;
	self.active = buffers;
	self.serial = serial;
}

<*
 Submission serial mode: destroy the resources retired by submissions older than
 `oldest_pending`, the serial of the oldest submission the GPU may still be executing
 (`ulong::max` when none is pending).
*>
fn void Renderer.release_completed(&self, ulong oldest_pending)
{
	sz kept = 0;
	sz n = self.pending.len();
	for (sz i = 0; i < n; i++)
	{
		Retired r = self.pending[i];
		if (r.serial < oldest_pending)
		{
			self.destroy_retired(&r);
		}
		else
		{
			self.pending[kept++] = r;
		}
	}
	while (self.pending.len() > kept) self.pending.pop()!!;
}

<* Number of retired resources waiting for their submissions to finish (submission serial mode). *>
fn sz Renderer.pending_count(&self) => self.pending.len();

fn void Renderer.destroy_retired(&self, Retired* r)
{
	VkDevice device = self.device;
	if (r.set) self.fns.free_descriptor_sets(device, r.pool, 1, &r.set);
	if (r.view) self.fns.destroy_image_view(device, r.view, null);
	if (r.image) self.fns.destroy_image(device, r.image, null);
	if (r.buffer) self.fns.destroy_buffer(device, r.buffer, null);
	if (r.memory) self.fns.free_memory(device, r.memory, null);
}

<* Destroy the resources retired during the previous use of frame slot `slot`. *>
fn void Renderer.release_retired(&self, uint slot)
{
	foreach (&r : self.frames[slot].retired) self.destroy_retired(r);
	self.frames[slot].retired.clear();
}

<* Destroy `r` once the GPU can no longer be using it. *>
fn void Renderer.retire(&self, Retired r)
{
	if (self.serial)
	{
		r.serial = self.serial;
		self.pending.push(r);
		return;
	}
	self.frames[self.frame_slot].retired.push(r);
}

<*
 Draw with `pipeline` (made with create_pipeline_for for a render pass of another color format)
 instead of the one made by init; 0 goes back to init's pipeline.
*>
fn void Renderer.use_pipeline(&self, VkPipeline pipeline) => self.active_pipeline = pipeline;

<*
 Create egui's pipeline for another render pass (e.g. one with a different color format, for a
 second window), sharing this renderer's layout, textures and buffers. The caller destroys it.
 @return? OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY : "or any other Vulkan fault from pipeline creation"
*>
fn VkPipeline? Renderer.create_pipeline_for(&self, VkRenderPass render_pass, uint subpass = 0)
{
	return create_pipeline(&self.fns, self.device, self.pipeline_layout, render_pass, subpass);
}

<*
 Index of a memory type allowed by `type_bits` that has all `wanted` property flags.
 @return? NO_SUITABLE_MEMORY
*>
fn uint? Renderer.find_memory_type(&self, uint type_bits, VkFlags wanted)
{
	for (uint i = 0; i < self.memory_properties.memoryTypeCount; i++)
	{
		VkFlags flags = self.memory_properties.memoryTypes[i].propertyFlags;
		if (type_bits & (1u << i) && (flags & wanted) == wanted) return i;
	}
	return NO_SUITABLE_MEMORY~;
}

<*
 Allocate memory for `req` with `wanted` properties.
 @return? NO_SUITABLE_MEMORY, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn VkDeviceMemory? Renderer.allocate(&self, VkMemoryRequirements* req, VkFlags wanted)
{
	VkMemoryAllocateInfo alloc_info = {
		.sType = MEMORY_ALLOCATE_INFO,
		.allocationSize = req.size,
		.memoryTypeIndex = self.find_memory_type(req.memoryTypeBits, wanted)!,
	};
	VkDeviceMemory memory;
	check(self.fns.allocate_memory(self.device, &alloc_info, null, &memory))!;
	return memory;
}

<*
 Create a host-visible, host-coherent, persistently mapped buffer.
 @return? NO_SUITABLE_MEMORY, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn GpuBuffer? Renderer.create_host_buffer(&self, VkDeviceSize size, VkFlags usage)
{
	VkDevice device = self.device;
	VkBufferCreateInfo info = { .sType = BUFFER_CREATE_INFO, .size = size, .usage = usage, .sharingMode = EXCLUSIVE };
	GpuBuffer b = { .size = size };
	check(self.fns.create_buffer(device, &info, null, &b.buffer))!;
	defer catch self.destroy_buffer(&b);
	VkMemoryRequirements req;
	self.fns.get_buffer_memory_requirements(device, b.buffer, &req);
	b.memory = self.allocate(&req, MEMORY_HOST_VISIBLE | MEMORY_HOST_COHERENT)!;
	check(self.fns.bind_buffer_memory(device, b.buffer, b.memory, 0))!;
	check(self.fns.map_memory(device, b.memory, 0, vk::VK_WHOLE_SIZE, 0, &b.mapped))!;
	return b;
}

<* Destroy a buffer and free its memory. *>
fn void Renderer.destroy_buffer(&self, GpuBuffer* b)
{
	if (b.buffer) self.fns.destroy_buffer(self.device, b.buffer, null);
	if (b.memory) self.fns.free_memory(self.device, b.memory, null);   // implicitly unmaps
	*b = {};
}

<* Make sure `b` holds at least `needed` bytes (grows to the next power of two, min 64 KiB). *>
fn void? Renderer.ensure_capacity(&self, GpuBuffer* b, VkDeviceSize needed, VkFlags usage)
{
	if (b.buffer && b.size >= needed) return;
	VkDeviceSize size = 65536;
	while (size < needed) size *= 2;
	// The slot's previous frame has finished (begin_frame contract), so the old buffer is idle.
	self.destroy_buffer(b);
	*b = self.create_host_buffer(size, usage)!;
}

// ---------------------------------------------------------------- textures

<* Index into Renderer.samplers for a set of TextureOptions. *>
fn usz sampler_index(TextureOptions options) @inline
{
	return ((usz)options.magnification.ordinal * 2 + options.minification.ordinal) * 3 + options.wrap_mode.ordinal;
}

<* The Vulkan filter for an egui TextureFilter. *>
fn VkFilter to_vk_filter(TextureFilter f) @inline => f == NEAREST ? VkFilter.NEAREST : VkFilter.LINEAR;

<* The Vulkan address mode for an egui TextureWrapMode. *>
fn VkSamplerAddressMode to_vk_address_mode(TextureWrapMode w)
{
	switch (w)
	{
		case CLAMP_TO_EDGE: return VkSamplerAddressMode.CLAMP_TO_EDGE;
		case REPEAT: return VkSamplerAddressMode.REPEAT;
		case MIRRORED_REPEAT: return VkSamplerAddressMode.MIRRORED_REPEAT;
	}
}

<* The (cached) sampler for `options`. *>
fn VkSampler? Renderer.sampler(&self, TextureOptions options)
{
	usz index = sampler_index(options);
	if (self.samplers[index]) return self.samplers[index];
	VkSamplerAddressMode address = to_vk_address_mode(options.wrap_mode);
	VkSamplerCreateInfo info = {
		.sType = SAMPLER_CREATE_INFO,
		.magFilter = to_vk_filter(options.magnification),
		.minFilter = to_vk_filter(options.minification),
		.mipmapMode = NEAREST,
		.addressModeU = address,
		.addressModeV = address,
		.addressModeW = address,
		.maxLod = 0.0f,
		.borderColor = FLOAT_TRANSPARENT_BLACK,
	};
	check(self.fns.create_sampler(self.device, &info, null, &self.samplers[index]))!;
	return self.samplers[index];
}

<* Allocate a descriptor set (growing the pool list when a pool is full) and point it at view+sampler. *>
fn VkDescriptorSet? Renderer.allocate_texture_set(&self, VkImageView view, TextureOptions options, VkDescriptorPool* out_pool)
{
	VkSampler sampler = self.sampler(options)!;
	VkDescriptorSet set;
	VkDescriptorSetAllocateInfo alloc_info = {
		.sType = DESCRIPTOR_SET_ALLOCATE_INFO,
		.descriptorSetCount = 1,
		.pSetLayouts = &self.set_layout,
	};
	bool allocated = false;
	if (self.descriptor_pools.len())
	{
		alloc_info.descriptorPool = self.descriptor_pools[^1];
		allocated = (int)self.fns.allocate_descriptor_sets(self.device, &alloc_info, &set) == 0;
	}
	if (!allocated)
	{
		VkDescriptorPoolSize pool_size = { .type = COMBINED_IMAGE_SAMPLER, .descriptorCount = DESCRIPTOR_POOL_SIZE };
		VkDescriptorPoolCreateInfo pool_info = {
			.sType = DESCRIPTOR_POOL_CREATE_INFO,
			.flags = (VkFlags)VkDescriptorPoolCreateFlagBits.FREE_DESCRIPTOR_SET_BIT,
			.maxSets = DESCRIPTOR_POOL_SIZE,
			.poolSizeCount = 1,
			.pPoolSizes = &pool_size,
		};
		VkDescriptorPool pool;
		check(self.fns.create_descriptor_pool(self.device, &pool_info, null, &pool))!;
		self.descriptor_pools.push(pool);
		alloc_info.descriptorPool = pool;
		check(self.fns.allocate_descriptor_sets(self.device, &alloc_info, &set))!;
	}
	*out_pool = alloc_info.descriptorPool;

	VkDescriptorImageInfo image_info = { .sampler = sampler, .imageView = view, .imageLayout = SHADER_READ_ONLY_OPTIMAL };
	VkWriteDescriptorSet write = {
		.sType = WRITE_DESCRIPTOR_SET,
		.dstSet = set,
		.dstBinding = 0,
		.descriptorCount = 1,
		.descriptorType = COMBINED_IMAGE_SAMPLER,
		.pImageInfo = &image_info,
	};
	self.fns.update_descriptor_sets(self.device, 1, &write, 0, null);
	return set;
}

<*
 The texture with this id.
 @return? TEXTURE_NOT_FOUND
*>
fn GpuTexture*? Renderer.texture(&self, TextureId id)
{
	foreach (&t : self.textures) if (t.id.eq(id)) return t;
	return TEXTURE_NOT_FOUND~;
}

<*
 The descriptor set bound for `id` (binding 0: combined image sampler).
 @return? TEXTURE_NOT_FOUND
*>
fn VkDescriptorSet? Renderer.texture_descriptor_set(&self, TextureId id) => self.texture(id)!.set;

<* Retire a texture, to be destroyed when no frame in flight uses it. *>
fn void Renderer.retire_texture(&self, GpuTexture* t)
{
	if (t.native)
	{
		self.retire({ .set = t.set, .pool = t.pool });
	}
	else
	{
		self.retire({ .image = t.image, .memory = t.memory, .view = t.view, .set = t.set, .pool = t.pool });
	}
}

<* Create a device-local R8G8B8A8_UNORM image + view + descriptor set (layout UNDEFINED). *>
fn GpuTexture? Renderer.create_texture(&self, TextureId id, uint[<2>] size, TextureOptions options)
{
	VkDevice device = self.device;
	GpuTexture t = { .id = id, .size = size, .options = options };
	VkImageCreateInfo image_info = {
		.sType = IMAGE_CREATE_INFO,
		.imageType = TYPE_2D,
		.format = R8G8B8A8_UNORM,
		.extent = { size[0], size[1], 1 },
		.mipLevels = 1,
		.arrayLayers = 1,
		.samples = COUNT_1_BIT,
		.tiling = OPTIMAL,
		.usage = IMAGE_USAGE_TRANSFER_DST | IMAGE_USAGE_SAMPLED,
		.sharingMode = EXCLUSIVE,
		.initialLayout = UNDEFINED,
	};
	check(self.fns.create_image(device, &image_info, null, &t.image))!;
	defer catch
	{
		if (t.view) self.fns.destroy_image_view(device, t.view, null);
		self.fns.destroy_image(device, t.image, null);
		if (t.memory) self.fns.free_memory(device, t.memory, null);
	}
	VkMemoryRequirements req;
	self.fns.get_image_memory_requirements(device, t.image, &req);
	t.memory = self.allocate(&req, MEMORY_DEVICE_LOCAL)!;
	check(self.fns.bind_image_memory(device, t.image, t.memory, 0))!;

	VkImageViewCreateInfo view_info = {
		.sType = IMAGE_VIEW_CREATE_INFO,
		.image = t.image,
		.viewType = TYPE_2D,
		.format = R8G8B8A8_UNORM,
		.subresourceRange = { .aspectMask = ASPECT_COLOR, .levelCount = 1, .layerCount = 1 },
	};
	check(self.fns.create_image_view(device, &view_info, null, &t.view))!;
	t.set = self.allocate_texture_set(t.view, options, &t.pool)!;
	return t;
}

<*
 Record the upload of one texture delta into `cmd` (must be outside a render pass).
 A full delta (`has_pos == false`) creates the texture (or replaces it: the old image is
 retired, never modified while a previous frame may still sample it); a partial delta
 copies the pixels into the existing texture at `pos`.
 @return? TEXTURE_NOT_FOUND : "partial update of an unknown texture"
 @return? TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE, NO_SUITABLE_MEMORY
*>
fn void? Renderer.update_texture(&self, VkCommandBuffer cmd, TextureId id, ImageDelta* delta)
{
	ColorImage* image = &delta.image;
	uint w = (uint)image.size[0];
	uint h = (uint)image.size[1];
	if (w == 0 || h == 0) return;
	if ((usz)image.pixels.len != (usz)w * h) return INVALID_TEXTURE_UPDATE~;
	if (w > self.max_texture_dim || h > self.max_texture_dim) return TEXTURE_TOO_LARGE~;

	GpuTexture* target;
	bool fresh;
	uint[<2>] pos;
	if (delta.has_pos)
	{
		target = self.texture(id)!;
		pos = { (uint)delta.pos[0], (uint)delta.pos[1] };
		if (target.native || pos[0] + w > target.size[0] || pos[1] + h > target.size[1]) return INVALID_TEXTURE_UPDATE~;
		if (!options_eq(target.options, delta.options))
		{
			// New sampler: write a fresh descriptor set, retire the old one.
			VkDescriptorPool pool;
			VkDescriptorSet set = self.allocate_texture_set(target.view, delta.options, &pool)!;
			self.retire({ .set = target.set, .pool = target.pool });
			target.set = set;
			target.pool = pool;
			target.options = delta.options;
		}
	}
	else
	{
		GpuTexture t = self.create_texture(id, { w, h }, delta.options)!;
		if (try old = self.texture(id))
		{
			self.retire_texture(old);
			*old = t;
			target = old;
		}
		else
		{
			self.textures.push(t);
			target = &self.textures[^1];
		}
		fresh = true;
	}

	// Staging buffer, released when this frame slot comes around again.
	VkDeviceSize bytes = (VkDeviceSize)w * h * 4;
	GpuBuffer staging = self.create_host_buffer(bytes, BUFFER_USAGE_TRANSFER_SRC)!;
	mem::copy(staging.mapped, image.pixels.ptr, (sz)bytes);
	self.retire({ .buffer = staging.buffer, .memory = staging.memory });

	VkImageSubresourceRange range = { .aspectMask = ASPECT_COLOR, .levelCount = 1, .layerCount = 1 };
	VkImageMemoryBarrier to_transfer = {
		.sType = IMAGE_MEMORY_BARRIER,
		.srcAccessMask = fresh ? 0 : ACCESS_SHADER_READ,
		.dstAccessMask = ACCESS_TRANSFER_WRITE,
		.oldLayout = fresh ? VkImageLayout.UNDEFINED : VkImageLayout.SHADER_READ_ONLY_OPTIMAL,
		.newLayout = TRANSFER_DST_OPTIMAL,
		.srcQueueFamilyIndex = vk::VK_QUEUE_FAMILY_IGNORED,
		.dstQueueFamilyIndex = vk::VK_QUEUE_FAMILY_IGNORED,
		.image = target.image,
		.subresourceRange = range,
	};
	VkFlags src_stage = fresh ? STAGE_TOP_OF_PIPE : STAGE_FRAGMENT_SHADER;
	self.fns.cmd_pipeline_barrier(cmd, src_stage, STAGE_TRANSFER, 0, 0, null, 0, null, 1, &to_transfer);

	VkBufferImageCopy region = {
		.bufferOffset = 0,
		.imageSubresource = { .aspectMask = ASPECT_COLOR, .mipLevel = 0, .baseArrayLayer = 0, .layerCount = 1 },
		.imageOffset = { (int)pos[0], (int)pos[1], 0 },
		.imageExtent = { w, h, 1 },
	};
	self.fns.cmd_copy_buffer_to_image(cmd, staging.buffer, target.image, TRANSFER_DST_OPTIMAL, 1, &region);

	VkImageMemoryBarrier to_shader = to_transfer;
	to_shader.srcAccessMask = ACCESS_TRANSFER_WRITE;
	to_shader.dstAccessMask = ACCESS_SHADER_READ;
	to_shader.oldLayout = TRANSFER_DST_OPTIMAL;
	to_shader.newLayout = SHADER_READ_ONLY_OPTIMAL;
	self.fns.cmd_pipeline_barrier(cmd, STAGE_TRANSFER, STAGE_FRAGMENT_SHADER, 0, 0, null, 0, null, 1, &to_shader);
}

<* Record all `set` entries of a TexturesDelta (call before the render pass). Frees are separate: see free_textures. *>
fn void? Renderer.update_textures(&self, VkCommandBuffer cmd, TexturesDelta* delta)
{
	foreach (&s : delta.set) self.update_texture(cmd, s.id, &s.delta)!;
}

<*
 Give the renderer a queue of its own to upload textures with (`update_textures_now`), for
 callers that cannot record uploads before their render pass begins. Use the queue the frames
 are submitted to: uploads are then ordered after the frames that already sample a texture.
 `set_device_loader_data` (optional) is a layer's pfnSetDeviceLoaderData, called on the
 command buffer allocated here. The command pool, command buffer and fence are created on
 the first upload and destroyed by `destroy`.
 @require queue != (VkQueue)0
*>
fn void Renderer.set_upload_queue(&self, uint queue_family, VkQueue queue, PfnSetDeviceLoaderData set_device_loader_data = null)
{
	if (self.upload_queue_family != queue_family && self.upload_pool)
	{
		self.fns.destroy_fence(self.device, self.upload_fence, null);
		self.fns.destroy_command_pool(self.device, self.upload_pool, null);
		self.upload_fence = (VkFence)0;
		self.upload_pool = (VkCommandPool)0;
		self.upload_cmd = (VkCommandBuffer)0;
	}
	self.upload_queue = queue;
	self.upload_queue_family = queue_family;
	self.set_device_loader_data = set_device_loader_data;
}

<* Begin recording the upload command buffer (created on first use). *>
fn VkCommandBuffer? Renderer.begin_upload(&self)
{
	VkDevice device = self.device;
	if (!self.upload_pool)
	{
		VkCommandPoolCreateInfo pool_info = {
			.sType = COMMAND_POOL_CREATE_INFO,
			.flags = (VkFlags)VkCommandPoolCreateFlagBits.RESET_COMMAND_BUFFER_BIT,
			.queueFamilyIndex = self.upload_queue_family,
		};
		check(self.fns.create_command_pool(device, &pool_info, null, &self.upload_pool))!;
		VkCommandBufferAllocateInfo cmd_info = {
			.sType = COMMAND_BUFFER_ALLOCATE_INFO,
			.commandPool = self.upload_pool,
			.level = PRIMARY,
			.commandBufferCount = 1,
		};
		check(self.fns.allocate_command_buffers(device, &cmd_info, &self.upload_cmd))!;
		// A layer's command buffer needs the loader's dispatch pointer (VK_LOADER_DATA_CALLBACK).
		if (self.set_device_loader_data) check(self.set_device_loader_data(device, (void*)(uptr)self.upload_cmd))!;
		VkFenceCreateInfo fence_info = { .sType = FENCE_CREATE_INFO };
		check(self.fns.create_fence(device, &fence_info, null, &self.upload_fence))!;
	}
	check(self.fns.reset_command_buffer(self.upload_cmd, 0))!;
	VkCommandBufferBeginInfo begin_info = { .sType = COMMAND_BUFFER_BEGIN_INFO, .flags = (VkFlags)VkCommandBufferUsageFlagBits.ONE_TIME_SUBMIT_BIT };
	check(self.fns.begin_command_buffer(self.upload_cmd, &begin_info))!;
	return self.upload_cmd;
}

<* End the upload command buffer, submit it to the upload queue and wait for it. *>
fn void? Renderer.finish_upload(&self)
{
	check(self.fns.end_command_buffer(self.upload_cmd))!;
	VkSubmitInfo submit = { .sType = SUBMIT_INFO, .commandBufferCount = 1, .pCommandBuffers = &self.upload_cmd };
	check(self.fns.queue_submit(self.upload_queue, 1, &submit, self.upload_fence))!;
	check(self.fns.wait_for_fences(self.device, 1, &self.upload_fence, vk::VK_TRUE, ulong::max))!;
	check(self.fns.reset_fences(self.device, 1, &self.upload_fence))!;
}

<*
 Upload one texture delta right away (Rust: egui_wgpu's `Renderer::update_texture`, which
 writes through the queue): records it like `update_texture` into the renderer's own command
 buffer, submits that to the queue given to `set_upload_queue` / `DeviceContext.queue` and
 waits for it. Call it outside any command buffer recording of yours that uses the texture.
 @require self.upload_queue != (VkQueue)0 : "set_upload_queue first (or DeviceContext.queue)"
 @return? TEXTURE_NOT_FOUND : "partial update of an unknown texture"
 @return? TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE, NO_SUITABLE_MEMORY : "or a Vulkan fault of the submission"
*>
fn void? Renderer.update_texture_now(&self, TextureId id, ImageDelta* delta)
{
	VkCommandBuffer cmd = self.begin_upload()!;
	fault err = @catch(self.update_texture(cmd, id, delta));
	// Submit what was recorded even on failure: a texture created before the fault must reach its layout.
	self.finish_upload()!;
	if (err) return err~;
}

<*
 Upload all `set` entries of a TexturesDelta right away, in one submission (see
 `update_texture_now`). Frees are separate: see free_textures.
 @require self.upload_queue != (VkQueue)0 : "set_upload_queue first (or DeviceContext.queue)"
 @return? TEXTURE_NOT_FOUND : "partial update of an unknown texture"
 @return? TEXTURE_TOO_LARGE, INVALID_TEXTURE_UPDATE, NO_SUITABLE_MEMORY : "or a Vulkan fault of the submission"
*>
fn void? Renderer.update_textures_now(&self, TexturesDelta* delta)
{
	if (delta.set.is_empty()) return;
	VkCommandBuffer cmd = self.begin_upload()!;
	fault err = @catch(self.update_textures(cmd, delta));
	self.finish_upload()!;
	if (err) return err~;
}

<* Apply the `free` entries of a TexturesDelta (call after painting the frame). *>
fn void Renderer.free_textures(&self, TexturesDelta* delta)
{
	foreach (id : delta.free) self.free_texture(id);
}

<* Forget a texture; its GPU resources are destroyed once the current frame has finished. Unknown ids are ignored. *>
fn void Renderer.free_texture(&self, TextureId id)
{
	foreach (i, &t : self.textures)
	{
		if (t.id.eq(id))
		{
			self.retire_texture(t);
			self.textures.remove_at(i);
			return;
		}
	}
}

<*
 Make a Vulkan image view usable in egui (`ui.image(id, ...)`), like egui-wgpu's
 register_native_texture. The view must stay valid, in SHADER_READ_ONLY_OPTIMAL layout, while
 egui uses it; the renderer never destroys it. Free the id with free_texture.
*>
fn TextureId? Renderer.register_native_texture(&self, VkImageView view, uint[<2>] size, TextureOptions options = epaint::TEXTURE_LINEAR)
{
	TextureId id = { USER, self.next_native_id++ };
	GpuTexture t = { .id = id, .view = view, .size = size, .options = options, .native = true };
	t.set = self.allocate_texture_set(view, options, &t.pool)!;
	self.textures.push(t);
	return id;
}

// ---------------------------------------------------------------- painting

<*
 Compute the scissor rectangle (physical pixels) for a clip rect in points: scaled, rounded
 outward and clamped to the framebuffer.
 @return? NOTHING_VISIBLE
*>
fn VkRect2D? clip_rect_to_scissor(Rect clip, float pixels_per_point, uint[<2>] target_px)
{
	float x0 = math::clamp(math::floor(clip.min.x * pixels_per_point), 0.0f, (float)target_px[0]);
	float y0 = math::clamp(math::floor(clip.min.y * pixels_per_point), 0.0f, (float)target_px[1]);
	float x1 = math::clamp(math::ceil(clip.max.x * pixels_per_point), x0, (float)target_px[0]);
	float y1 = math::clamp(math::ceil(clip.max.y * pixels_per_point), y0, (float)target_px[1]);
	if (x1 - x0 < 1.0f || y1 - y0 < 1.0f) return NOTHING_VISIBLE~;
	return (VkRect2D){ .offset = { (int)x0, (int)y0 }, .extent = { (uint)(x1 - x0), (uint)(y1 - y0) } };
}

<*
 The egui_vulkan CallbackFn of a PaintCallback.
 @return? NOT_A_VULKAN_CALLBACK
*>
fn egui_vulkan::CallbackFn*? vulkan_callback(PaintCallback* callback) @inline
{
	if (callback.callback.type != egui_vulkan::CallbackFn::typeid || !callback.callback.ptr) return NOT_A_VULKAN_CALLBACK~;
	return (egui_vulkan::CallbackFn*)callback.callback.ptr;
}

<* Print the "unsupported render callback" warning once per renderer. *>
fn void Renderer.warn_unsupported_callback(&self)
{
	if (self.warned_unsupported_callback) return;
	self.warned_unsupported_callback = true;
	io::eprintn("egui_vulkan: unsupported render callback, expected egui_vulkan::CallbackFn");
}

<*
 Run the `prepare` step of every `CallbackFn` paint callback in `primitives` (like
 egui_wgpu::Renderer::update_buffers running CallbackTrait::prepare). Record into `cmd` outside
 any render pass, before the pass that `paint` draws into; `target_px` and `pixels_per_point`
 must be the ones given to `paint`. Callbacks of other types are skipped with a warning.
*>
fn void Renderer.prepare_callbacks(&self, VkCommandBuffer cmd, uint[<2>] target_px, float pixels_per_point, ClippedPrimitive[] primitives)
{
	if (target_px[0] == 0 || target_px[1] == 0 || pixels_per_point <= 0.0f) return;
	CallbackContext context = { cmd, self };
	foreach (&p : primitives)
	{
		if (p.primitive.kind != CALLBACK) continue;
		egui_vulkan::CallbackFn*? cb = vulkan_callback(&p.primitive.callback);
		if (catch cb)
		{
			self.warn_unsupported_callback();
			continue;
		}
		if (!cb.prepare || !p.primitive.callback.rect.is_positive()) continue;
		PaintCallbackInfo info = { p.primitive.callback.rect, p.clip_rect, pixels_per_point, target_px };
		cb.prepare(info, &context, cb.user);
	}
}

<* Bind egui's pipeline, full-target viewport, push constants and (when `frame` has them) vertex/index buffers. *>
fn void Renderer.bind_egui_state(&self, VkCommandBuffer cmd, uint[<2>] target_px, float pixels_per_point, FrameResources* frame)
{
	self.fns.cmd_bind_pipeline(cmd, GRAPHICS, self.active_pipeline ? self.active_pipeline : self.pipeline);
	VkViewport viewport = { 0, 0, (float)target_px[0], (float)target_px[1], 0.0f, 1.0f };
	self.fns.cmd_set_viewport(cmd, 0, 1, &viewport);
	PushConstants push = { (float[<2>])target_px / pixels_per_point };
	self.fns.cmd_push_constants(cmd, self.pipeline_layout, SHADER_STAGE_VERTEX, 0, PushConstants::size, &push);
	if (!frame) return;
	VkDeviceSize zero = 0;
	self.fns.cmd_bind_vertex_buffers(cmd, 0, 1, &frame.vertices.buffer, &zero);
	self.fns.cmd_bind_index_buffer(cmd, frame.indices.buffer, 0, UINT32);
}

<* The number of vertices and indices of the meshes in `primitives`. *>
fn sz[2] mesh_sizes(ClippedPrimitive[] primitives) @private
{
	sz[2] n;
	foreach (&p : primitives)
	{
		if (p.primitive.kind != MESH) continue;
		n[0] += p.primitive.mesh.vertices.len();
		n[1] += p.primitive.mesh.indices.len();
	}
	return n;
}

<* The vertex/index buffers of the current frame (`begin_frame` slot or `begin_submission` buffers). *>
fn FrameResources* Renderer.current_buffers(&self) => self.active ? self.active : &self.frames[self.frame_slot];

<*
 Copy the vertices and indices of every mesh in `primitives` into the current frame's mapped
 buffers, back to back (growing them when needed).
 @return? NO_SUITABLE_MEMORY, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn void? Renderer.upload_meshes(&self, ClippedPrimitive[] primitives)
{
	sz[2] n = mesh_sizes(primitives);
	if (!n[0] || !n[1]) return;
	FrameResources* frame = self.current_buffers();
	self.ensure_capacity(&frame.vertices, (VkDeviceSize)n[0] * Vertex::size, BUFFER_USAGE_VERTEX)!;
	self.ensure_capacity(&frame.indices, (VkDeviceSize)n[1] * uint::size, BUFFER_USAGE_INDEX)!;
	Vertex* vdst = frame.vertices.mapped;
	uint* idst = frame.indices.mapped;
	sz voff = 0;
	sz ioff = 0;
	foreach (&p : primitives)
	{
		if (p.primitive.kind != MESH) continue;
		sz nv = p.primitive.mesh.vertices.len();
		sz ni = p.primitive.mesh.indices.len();
		if (nv) mem::copy(vdst + voff, p.primitive.mesh.vertices.entries, nv * Vertex::size);
		if (ni) mem::copy(idst + ioff, p.primitive.mesh.indices.entries, ni * uint::size);
		voff += nv;
		ioff += ni;
	}
}

<*
 Record the draw calls for `primitives` into `cmd`, which must be inside a render pass
 compatible with the one given to init, covering `target_px` pixels (Rust:
 egui_wgpu::Renderer::render): meshes, clear rects and `CallbackFn` paint callbacks, which run
 with the viewport set to the callback rect and the scissor to its clip rect (egui's state is
 bound again afterwards). Uploads the vertices and indices into this frame slot's buffers.
 Primitives with an unknown texture or an empty clip rect, and callbacks of other types, are skipped.
 Run `prepare_callbacks` before the render pass if a callback has a `prepare` step.
 (`paint` = `update_buffers` without the prepare step + `render`.)
 @return? NO_SUITABLE_MEMORY, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn void? Renderer.paint(&self, VkCommandBuffer cmd, uint[<2>] target_px, float pixels_per_point, ClippedPrimitive[] primitives)
{
	if (target_px[0] == 0 || target_px[1] == 0 || pixels_per_point <= 0.0f) return;
	self.upload_meshes(primitives)!;
	self.record_draws(cmd, target_px, pixels_per_point, primitives);
}

<*
 The first half of a frame (Rust: `egui_wgpu::Renderer::update_buffers`): copy the vertices and
 indices of `primitives` into the current frame slot's buffers and run the `prepare` step of
 every `CallbackFn`, recording into `cmd` outside any render pass. Then begin your render pass
 and call `render` with the same primitives and screen.
 @require screen != null
 @return? NO_SUITABLE_MEMORY, OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY
*>
fn void? Renderer.update_buffers(&self, VkCommandBuffer cmd, ClippedPrimitive[] primitives, ScreenDescriptor* screen)
{
	if (screen.size_in_pixels[0] == 0 || screen.size_in_pixels[1] == 0 || screen.pixels_per_point <= 0.0f) return;
	self.upload_meshes(primitives)!;
	self.prepare_callbacks(cmd, screen.size_in_pixels, screen.pixels_per_point, primitives);
}

<*
 The second half of a frame (Rust: `egui_wgpu::Renderer::render`): record the draw calls of
 `primitives` into `cmd`, inside your render pass (compatible with the one given to init, on
 the subpass given there) whose framebuffer is `screen.size_in_pixels` large. `primitives` and
 `screen` must be the ones given to `update_buffers` this frame; meshes are skipped if their
 buffers were not filled.
 @require screen != null
*>
fn void Renderer.render(&self, VkCommandBuffer cmd, ClippedPrimitive[] primitives, ScreenDescriptor* screen)
{
	if (screen.size_in_pixels[0] == 0 || screen.size_in_pixels[1] == 0 || screen.pixels_per_point <= 0.0f) return;
	self.record_draws(cmd, screen.size_in_pixels, screen.pixels_per_point, primitives);
}

<* Record the draws of `primitives` from the current frame's buffers (filled by upload_meshes). *>
fn void Renderer.record_draws(&self, VkCommandBuffer cmd, uint[<2>] target_px, float pixels_per_point, ClippedPrimitive[] primitives)
{
	sz[2] n = mesh_sizes(primitives);
	FrameResources* frame = null;
	if (n[0] && n[1])
	{
		frame = self.current_buffers();
		// Not uploaded (update_buffers was not called with these primitives): draw no meshes.
		if (!frame.vertices.buffer || frame.vertices.size < (VkDeviceSize)n[0] * Vertex::size
			|| frame.indices.size < (VkDeviceSize)n[1] * uint::size) frame = null;
	}

	bool needs_reset = true;
	VkDescriptorSet bound = (VkDescriptorSet)0;
	CallbackContext context = { cmd, self };
	sz voff = 0;
	sz ioff = 0;
	foreach (&p : primitives)
	{
		if (needs_reset)
		{
			self.bind_egui_state(cmd, target_px, pixels_per_point, frame);
			bound = (VkDescriptorSet)0;
			needs_reset = false;
		}
		sz nv = p.primitive.kind == MESH ? p.primitive.mesh.vertices.len() : 0;
		sz ni = p.primitive.kind == MESH ? p.primitive.mesh.indices.len() : 0;
		defer
		{
			voff += nv;
			ioff += ni;
		}
		VkRect2D scissor;
		VkRect2D? scissor_opt = clip_rect_to_scissor(p.clip_rect, pixels_per_point, target_px);
		if (catch scissor_opt) continue;
		scissor = scissor_opt;

		switch (p.primitive.kind)
		{
			case MESH:
				if (!nv || !ni || !frame) continue;
				GpuTexture*? texture = self.texture(p.primitive.mesh.texture_id);
				if (catch texture) continue;
				if (texture.set != bound)
				{
					self.fns.cmd_bind_descriptor_sets(cmd, GRAPHICS, self.pipeline_layout, 0, 1, &texture.set, 0, null);
					bound = texture.set;
				}
				self.fns.cmd_set_scissor(cmd, 0, 1, &scissor);
				self.fns.cmd_draw_indexed(cmd, (uint)ni, 1, (uint)ioff, (int)voff, 0);
			case CALLBACK:
				egui_vulkan::CallbackFn*? cb = vulkan_callback(&p.primitive.callback);
				if (catch cb)
				{
					self.warn_unsupported_callback();
					continue;
				}
				if (!cb.f) continue;
				PaintCallbackInfo info = { p.primitive.callback.rect, p.clip_rect, pixels_per_point, target_px };
				ViewportInPixels vp = info.viewport_in_pixels();
				if (vp.width_px <= 0 || vp.height_px <= 0) continue;
				// A viewport covering the callback rect (Vulkan's origin is top-left); the callback may set its own.
				VkViewport viewport = { (float)vp.left_px, (float)vp.top_px, (float)vp.width_px, (float)vp.height_px, 0.0f, 1.0f };
				self.fns.cmd_set_viewport(cmd, 0, 1, &viewport);
				self.fns.cmd_set_scissor(cmd, 0, 1, &scissor);
				cb.f(info, &context, cb.user);
				needs_reset = true;
			case CLEAR:
				// Set the pixels of the rect to transparent black (no blending).
				VkRect2D? rect = clip_rect_to_scissor(p.clip_rect.intersect(p.primitive.clear), pixels_per_point, target_px);
				if (catch rect) continue;
				VkClearAttachment attachment = { .aspectMask = ASPECT_COLOR, .colorAttachment = 0 };
				VkClearRect clear_rect = { .rect = rect, .baseArrayLayer = 0, .layerCount = 1 };
				self.fns.cmd_clear_attachments(cmd, 1, &attachment, 1, &clear_rect);
		}
	}
}

<* True if two TextureOptions are equal (and so can share a sampler). *>
fn bool options_eq(TextureOptions a, TextureOptions b) @inline
	=> a.magnification == b.magnification && a.minification == b.minification && a.wrap_mode == b.wrap_mode;

<* Constructors of `CallbackFn` (Rust: `CallbackFn::new`). *>
module egui_vulkan::callback_fn @feat(EGUI_VULKAN & !WASM);
import egui_vulkan;

<*
 A paint callback that calls `callback(info, context, user)` inside egui's render pass and, if
 given, `prepare(info, context, user)` before it (Rust: egui-ash's `CallbackFn::new`).
*>
fn egui_vulkan::CallbackFn new(CallbackFnFn callback, void* user = null, CallbackPrepareFn prepare = null) => { callback, user, prepare };
