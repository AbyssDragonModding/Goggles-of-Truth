<*
 Draws egui's meshes into the game's swapchain image, inside the layer's render pass (vulkan_layer.c3).

 Why not egui's own egui_vulkan renderer: it calls Vulkan through the loader (it links vulkan-1 / libvulkan), and a
 layer must call the next link of the chain instead, with the functions it was handed. This is the same drawing,
 with those functions: egui_vulkan's two shaders (their SPIR-V is embedded from the vendored egui), one pipeline,
 one descriptor set per texture, a vertex and an index buffer per swapchain image.

 What it draws with:
   vertices   epaint's Vertex as it is (20 bytes: position and uv in points, color as 4 bytes, premultiplied)
   push       the screen size in points (vertex shader)
   set 0      the texture (binding 0, combined image sampler, fragment shader)
   blending   premultiplied alpha, as egui wants
 Textures are R8G8B8A8_UNORM images, filled from a staging buffer in the frame's command buffer before the render
 pass. GPU objects a frame in flight may still use (a replaced or freed texture, a staging buffer) are retired with
 the number of the frame ("serial") that used them last, and destroyed once every frame of that number or older has
 finished (`release_finished`).
*>
module goggles::overlay::egui_painter @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::vk;
import epaint, emath, ecolor;
import std::collections::list;
import std::math @norecurse;

const char[*] VERTEX_SHADER_SPIRV = $embed("../../../lib/egui.c3l/src/egui_vulkan/shaders/egui.vert.spv");
const char[*] FRAGMENT_SHADER_SPIRV = $embed("../../../lib/egui.c3l/src/egui_vulkan/shaders/egui.frag.spv");

<* The largest texture side egui may ask for (every GPU the games run on allows at least this). *>
const uint MAX_TEXTURE_SIDE = 4096;
<* Descriptor sets one pool holds (a new pool is made when it is full): the font atlas, every item icon in color
   and gray (about 250) and the maps *>
const uint DESCRIPTOR_SETS_PER_POOL = 512;

excuse VULKAN_CALL_FAILED, NO_SUITABLE_MEMORY;

<*
 The device's functions the overlay calls (the next link's). Each member is named after its Vulkan function, so
 `load` finds them all by name (compile-time reflection over the members): add a member to call one more.
*>
struct DeviceFunctions
{
	PfnDestroyDevice vkDestroyDevice;
	PfnGetDeviceQueue vkGetDeviceQueue;
	PfnGetDeviceQueue2 vkGetDeviceQueue2;
	PfnCreateSwapchainKHR vkCreateSwapchainKHR;
	PfnDestroySwapchainKHR vkDestroySwapchainKHR;
	PfnGetSwapchainImagesKHR vkGetSwapchainImagesKHR;
	PfnQueuePresentKHR vkQueuePresentKHR;
	PfnAcquireNextImageKHR vkAcquireNextImageKHR;
	PfnQueueSubmit vkQueueSubmit;
	PfnQueueSubmit2 vkQueueSubmit2;
	PfnQueueSubmit2 vkQueueSubmit2KHR;
	PfnQueueBindSparse vkQueueBindSparse;
	PfnQueueWaitIdle vkQueueWaitIdle;
	PfnDeviceWaitIdle vkDeviceWaitIdle;
	PfnCreateImageView vkCreateImageView;
	PfnDestroyImageView vkDestroyImageView;
	PfnCreateFramebuffer vkCreateFramebuffer;
	PfnDestroyFramebuffer vkDestroyFramebuffer;
	PfnCreateRenderPass vkCreateRenderPass;
	PfnDestroyRenderPass vkDestroyRenderPass;
	PfnCreateCommandPool vkCreateCommandPool;
	PfnDestroyCommandPool vkDestroyCommandPool;
	PfnAllocateCommandBuffers vkAllocateCommandBuffers;
	PfnResetCommandBuffer vkResetCommandBuffer;
	PfnBeginCommandBuffer vkBeginCommandBuffer;
	PfnEndCommandBuffer vkEndCommandBuffer;
	PfnCmdBeginRenderPass vkCmdBeginRenderPass;
	PfnCmdEndRenderPass vkCmdEndRenderPass;
	PfnCreateFence vkCreateFence;
	PfnDestroyFence vkDestroyFence;
	PfnWaitForFences vkWaitForFences;
	PfnResetFences vkResetFences;
	PfnGetFenceStatus vkGetFenceStatus;
	PfnCreateSemaphore vkCreateSemaphore;
	PfnDestroySemaphore vkDestroySemaphore;
	PfnCreateBuffer vkCreateBuffer;
	PfnDestroyBuffer vkDestroyBuffer;
	PfnGetBufferMemoryRequirements vkGetBufferMemoryRequirements;
	PfnGetImageMemoryRequirements vkGetImageMemoryRequirements;
	PfnAllocateMemory vkAllocateMemory;
	PfnFreeMemory vkFreeMemory;
	PfnBindBufferMemory vkBindBufferMemory;
	PfnBindImageMemory vkBindImageMemory;
	PfnMapMemory vkMapMemory;
	PfnUnmapMemory vkUnmapMemory;
	PfnCreateImage vkCreateImage;
	PfnDestroyImage vkDestroyImage;
	PfnCreateSampler vkCreateSampler;
	PfnDestroySampler vkDestroySampler;
	PfnCreateDescriptorSetLayout vkCreateDescriptorSetLayout;
	PfnDestroyDescriptorSetLayout vkDestroyDescriptorSetLayout;
	PfnCreateDescriptorPool vkCreateDescriptorPool;
	PfnDestroyDescriptorPool vkDestroyDescriptorPool;
	PfnAllocateDescriptorSets vkAllocateDescriptorSets;
	PfnFreeDescriptorSets vkFreeDescriptorSets;
	PfnUpdateDescriptorSets vkUpdateDescriptorSets;
	PfnCreatePipelineLayout vkCreatePipelineLayout;
	PfnDestroyPipelineLayout vkDestroyPipelineLayout;
	PfnCreateShaderModule vkCreateShaderModule;
	PfnDestroyShaderModule vkDestroyShaderModule;
	PfnCreateGraphicsPipelines vkCreateGraphicsPipelines;
	PfnDestroyPipeline vkDestroyPipeline;
	PfnCmdBindPipeline vkCmdBindPipeline;
	PfnCmdSetViewport vkCmdSetViewport;
	PfnCmdSetScissor vkCmdSetScissor;
	PfnCmdPushConstants vkCmdPushConstants;
	PfnCmdBindVertexBuffers vkCmdBindVertexBuffers;
	PfnCmdBindIndexBuffer vkCmdBindIndexBuffer;
	PfnCmdBindDescriptorSets vkCmdBindDescriptorSets;
	PfnCmdDrawIndexed vkCmdDrawIndexed;
	PfnCmdPipelineBarrier vkCmdPipelineBarrier;
	PfnCmdCopyBufferToImage vkCmdCopyBufferToImage;
}

<* Every member from the next link (null for a function the device doesn't have). *>
fn void DeviceFunctions.load(&self, VkDevice device, PfnGetDeviceProcAddr next_get_device_proc_address)
{
	$foreach $member : DeviceFunctions::members:
		*(void**)&self.$member = (void*)next_get_device_proc_address(device, $member.name);
	$endforeach
}

<* A buffer the CPU writes (vertices, indices, a texture's pixels on their way), kept mapped. *>
struct HostBuffer
{
	VkBuffer buffer;
	VkDeviceMemory memory;
	void* mapped;
	VkDeviceSize capacity;
}

<* The vertex and index buffer of one swapchain image (reused once its fence says the image's last frame finished) *>
struct MeshBuffers
{
	HostBuffer vertices;
	HostBuffer indices;
}

struct Texture
{
	TextureId id;
	uint width;
	uint height;
	TextureOptions options;
	VkImage image;
	VkDeviceMemory memory;
	VkImageView view;
	VkDescriptorSet set;
	VkDescriptorPool pool;
}

<* GPU objects to destroy once the frame numbered `serial` (and every older one) has finished *>
struct Retired
{
	ulong serial;
	VkBuffer buffer;
	VkImage image;
	VkImageView view;
	VkDeviceMemory memory;
	VkDescriptorSet set;
	VkDescriptorPool pool;
}

struct Painter
{
	VkDevice device;
	DeviceFunctions* functions;
	VkPhysicalDeviceMemoryProperties memory_properties;
	VkRenderPass render_pass;
	VkDescriptorSetLayout set_layout;
	VkPipelineLayout pipeline_layout;
	VkPipeline pipeline;
	<* one per TextureOptions (filters x wrap mode), made when first needed *>
	VkSampler[12] samplers;
	List{VkDescriptorPool} descriptor_pools;
	List{Texture} textures;
	List{Retired} retired;
	<* the number of the frame being recorded: what is retired now waits for it *>
	ulong current_serial;
}

macro bool succeeded(VkResult result) => result == vk::SUCCESS;

<*
 Makes the pipeline for `render_pass`. `memory_properties` are the physical device's (the instance's function).
 @return? VULKAN_CALL_FAILED
*>
fn void? Painter.init(&self, VkDevice device, DeviceFunctions* functions, VkPhysicalDeviceMemoryProperties memory_properties,
	VkRenderPass render_pass)
{
	*self = {
		.device = device,
		.functions = functions,
		.memory_properties = memory_properties,
	};
	self.descriptor_pools.init(mem);
	self.textures.init(mem);
	self.retired.init(mem);

	VkDescriptorSetLayoutBinding binding = {
		.binding = 0,
		.descriptor_type = vk::DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
		.descriptor_count = 1,
		.stage_flags = vk::SHADER_STAGE_FRAGMENT_BIT,
	};
	VkDescriptorSetLayoutCreateInfo set_layout_info = {
		.s_type = vk::STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO,
		.binding_count = 1,
		.bindings = &binding,
	};
	if (!succeeded(functions.vkCreateDescriptorSetLayout(device, &set_layout_info, null, &self.set_layout))) return VULKAN_CALL_FAILED~;
	VkPushConstantRange push_range = { .stage_flags = vk::SHADER_STAGE_VERTEX_BIT, .offset = 0, .size = float[2]::size };
	VkPipelineLayoutCreateInfo layout_info = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO,
		.set_layout_count = 1,
		.set_layouts = &self.set_layout,
		.push_constant_range_count = 1,
		.push_constant_ranges = &push_range,
	};
	if (!succeeded(functions.vkCreatePipelineLayout(device, &layout_info, null, &self.pipeline_layout))) return VULKAN_CALL_FAILED~;
	self.use_render_pass(render_pass)!;
}

<*
 Makes the pipeline again for another render pass (the swapchain's format changed).
 @return? VULKAN_CALL_FAILED
*>
fn void? Painter.use_render_pass(&self, VkRenderPass render_pass)
{
	VkPipeline pipeline = self.create_pipeline(render_pass)!;
	if (self.pipeline) self.functions.vkDestroyPipeline(self.device, self.pipeline, null);
	self.pipeline = pipeline;
	self.render_pass = render_pass;
}

<* @return? VULKAN_CALL_FAILED *>
fn VkShaderModule? Painter.create_shader_module(&self, char[] spirv)
{
	// $embed data is only byte aligned, and SPIR-V is handed over as 32-bit words
	uint[] words = mem::new_array(uint, spirv.len / 4);
	defer free(words);
	mem::copy(words.ptr, spirv.ptr, words.len * 4);
	VkShaderModuleCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO,
		.code_size = words.len * 4,
		.code = words.ptr,
	};
	VkShaderModule shader;
	if (!succeeded(self.functions.vkCreateShaderModule(self.device, &info, null, &shader))) return VULKAN_CALL_FAILED~;
	return shader;
}

<* @return? VULKAN_CALL_FAILED *>
fn VkPipeline? Painter.create_pipeline(&self, VkRenderPass render_pass)
{
	VkShaderModule vertex_shader = self.create_shader_module(&VERTEX_SHADER_SPIRV)!;
	defer self.functions.vkDestroyShaderModule(self.device, vertex_shader, null);
	VkShaderModule fragment_shader = self.create_shader_module(&FRAGMENT_SHADER_SPIRV)!;
	defer self.functions.vkDestroyShaderModule(self.device, fragment_shader, null);

	VkPipelineShaderStageCreateInfo[2] stages = {
		{ .s_type = vk::STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk::SHADER_STAGE_VERTEX_BIT, .shader_module = vertex_shader, .name = "main" },
		{ .s_type = vk::STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO, .stage = vk::SHADER_STAGE_FRAGMENT_BIT, .shader_module = fragment_shader, .name = "main" },
	};
	VkVertexInputBindingDescription vertex_binding = { .binding = 0, .stride = Vertex::size, .input_rate = vk::VERTEX_INPUT_RATE_VERTEX };
	VkVertexInputAttributeDescription[3] attributes = {
		{ .location = 0, .binding = 0, .format = vk::FORMAT_R32G32_SFLOAT, .offset = (uint)$reflect(Vertex.pos).offset },
		{ .location = 1, .binding = 0, .format = vk::FORMAT_R32G32_SFLOAT, .offset = (uint)$reflect(Vertex.uv).offset },
		{ .location = 2, .binding = 0, .format = vk::FORMAT_R8G8B8A8_UNORM, .offset = (uint)$reflect(Vertex.color).offset },
	};
	VkPipelineVertexInputStateCreateInfo vertex_input = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO,
		.vertex_binding_description_count = 1,
		.vertex_binding_descriptions = &vertex_binding,
		.vertex_attribute_description_count = 3,
		.vertex_attribute_descriptions = &attributes,
	};
	VkPipelineInputAssemblyStateCreateInfo input_assembly = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO,
		.topology = vk::PRIMITIVE_TOPOLOGY_TRIANGLE_LIST,
	};
	VkPipelineViewportStateCreateInfo viewport_state = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO,
		.viewport_count = 1,
		.scissor_count = 1,
	};
	VkPipelineRasterizationStateCreateInfo rasterization = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO,
		.polygon_mode = vk::POLYGON_MODE_FILL,
		// egui's winding order is not consistent
		.cull_mode = vk::CULL_MODE_NONE,
		.front_face = vk::FRONT_FACE_COUNTER_CLOCKWISE,
		.line_width = 1.0f,
	};
	VkPipelineMultisampleStateCreateInfo multisample = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO,
		.rasterization_samples = vk::SAMPLE_COUNT_1_BIT,
	};
	// premultiplied alpha
	VkPipelineColorBlendAttachmentState blend_attachment = {
		.blend_enable = 1,
		.src_color_blend_factor = vk::BLEND_FACTOR_ONE,
		.dst_color_blend_factor = vk::BLEND_FACTOR_ONE_MINUS_SRC_ALPHA,
		.color_blend_op = vk::BLEND_OP_ADD,
		.src_alpha_blend_factor = vk::BLEND_FACTOR_ONE_MINUS_DST_ALPHA,
		.dst_alpha_blend_factor = vk::BLEND_FACTOR_ONE,
		.alpha_blend_op = vk::BLEND_OP_ADD,
		.color_write_mask = vk::COLOR_COMPONENT_RGBA,
	};
	VkPipelineColorBlendStateCreateInfo color_blend = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO,
		.attachment_count = 1,
		.attachments = &blend_attachment,
	};
	CInt[2] dynamic_states = { vk::DYNAMIC_STATE_VIEWPORT, vk::DYNAMIC_STATE_SCISSOR };
	VkPipelineDynamicStateCreateInfo dynamic_state = {
		.s_type = vk::STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO,
		.dynamic_state_count = 2,
		.dynamic_states = &dynamic_states,
	};
	VkGraphicsPipelineCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO,
		.stage_count = 2,
		.stages = &stages,
		.vertex_input_state = &vertex_input,
		.input_assembly_state = &input_assembly,
		.viewport_state = &viewport_state,
		.rasterization_state = &rasterization,
		.multisample_state = &multisample,
		.color_blend_state = &color_blend,
		.dynamic_state = &dynamic_state,
		.layout = self.pipeline_layout,
		.render_pass = render_pass,
		.subpass = 0,
		.base_pipeline_index = -1,
	};
	VkPipeline pipeline;
	if (!succeeded(self.functions.vkCreateGraphicsPipelines(self.device, 0, 1, &info, null, &pipeline))) return VULKAN_CALL_FAILED~;
	return pipeline;
}

<* Everything the painter made; the device must be idle (nothing it drew is still in flight). *>
fn void Painter.destroy(&self)
{
	DeviceFunctions* functions = self.functions;
	if (!functions) return;
	foreach (&retired : self.retired) self.destroy_retired(retired);
	foreach (&texture : self.textures)
	{
		functions.vkDestroyImageView(self.device, texture.view, null);
		functions.vkDestroyImage(self.device, texture.image, null);
		functions.vkFreeMemory(self.device, texture.memory, null);
	}
	// the descriptor sets go with their pools
	foreach (pool : self.descriptor_pools) functions.vkDestroyDescriptorPool(self.device, pool, null);
	foreach (sampler : self.samplers) if (sampler) functions.vkDestroySampler(self.device, sampler, null);
	if (self.pipeline) functions.vkDestroyPipeline(self.device, self.pipeline, null);
	if (self.pipeline_layout) functions.vkDestroyPipelineLayout(self.device, self.pipeline_layout, null);
	if (self.set_layout) functions.vkDestroyDescriptorSetLayout(self.device, self.set_layout, null);
	self.retired.free();
	self.textures.free();
	self.descriptor_pools.free();
	*self = {};
}

<* A swapchain image's vertex and index buffers, when the image goes (its last frame has finished). They belong to
   the image's device, which may no longer be the painter's. *>
fn void destroy_mesh_buffers(VkDevice device, DeviceFunctions* functions, MeshBuffers* buffers)
{
	destroy_buffer_of(device, functions, &buffers.vertices);
	destroy_buffer_of(device, functions, &buffers.indices);
}

fn void destroy_buffer_of(VkDevice device, DeviceFunctions* functions, HostBuffer* buffer)
{
	if (buffer.buffer) functions.vkDestroyBuffer(device, buffer.buffer, null);
	// freeing mapped memory unmaps it
	if (buffer.memory) functions.vkFreeMemory(device, buffer.memory, null);
	*buffer = {};
}

// ------------------------------------------------------------------------------------------------ memory

<* @return? NO_SUITABLE_MEMORY *>
fn uint? Painter.memory_type_index(&self, uint type_bits, VkFlags wanted)
{
	for (uint index = 0; index < self.memory_properties.memory_type_count; index++)
	{
		bool allowed = (type_bits & (1u << index)) != 0;
		if (allowed && (self.memory_properties.memory_types[index].property_flags & wanted) == wanted) return index;
	}
	return NO_SUITABLE_MEMORY~;
}

<* @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED *>
fn VkDeviceMemory? Painter.allocate(&self, VkMemoryRequirements* requirements, VkFlags wanted)
{
	VkMemoryAllocateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO,
		.allocation_size = requirements.size,
		.memory_type_index = self.memory_type_index(requirements.memory_type_bits, wanted)!,
	};
	VkDeviceMemory memory;
	if (!succeeded(self.functions.vkAllocateMemory(self.device, &info, null, &memory))) return VULKAN_CALL_FAILED~;
	return memory;
}

<* @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED *>
fn HostBuffer? Painter.create_host_buffer(&self, VkDeviceSize size, VkFlags usage)
{
	DeviceFunctions* functions = self.functions;
	HostBuffer buffer = { .capacity = size };
	VkBufferCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_BUFFER_CREATE_INFO,
		.size = size,
		.usage = usage,
		.sharing_mode = vk::SHARING_MODE_EXCLUSIVE,
	};
	if (!succeeded(functions.vkCreateBuffer(self.device, &info, null, &buffer.buffer))) return VULKAN_CALL_FAILED~;
	defer catch functions.vkDestroyBuffer(self.device, buffer.buffer, null);
	VkMemoryRequirements requirements;
	functions.vkGetBufferMemoryRequirements(self.device, buffer.buffer, &requirements);
	buffer.memory = self.allocate(&requirements, vk::MEMORY_PROPERTY_HOST_VISIBLE_BIT | vk::MEMORY_PROPERTY_HOST_COHERENT_BIT)!;
	defer catch functions.vkFreeMemory(self.device, buffer.memory, null);
	if (!succeeded(functions.vkBindBufferMemory(self.device, buffer.buffer, buffer.memory, 0))) return VULKAN_CALL_FAILED~;
	if (!succeeded(functions.vkMapMemory(self.device, buffer.memory, 0, vk::WHOLE_SIZE, 0, &buffer.mapped))) return VULKAN_CALL_FAILED~;
	return buffer;
}

fn void Painter.destroy_host_buffer(&self, HostBuffer* buffer) => destroy_buffer_of(self.device, self.functions, buffer);

<*
 Makes `buffer` hold at least `needed` bytes (half as much again, so it grows seldom). Only for a buffer no frame in
 flight uses.
 @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED
*>
fn void? Painter.ensure_capacity(&self, HostBuffer* buffer, VkDeviceSize needed, VkFlags usage)
{
	if (buffer.buffer && buffer.capacity >= needed) return;
	HostBuffer grown = self.create_host_buffer(max(needed + needed / 2, (VkDeviceSize)64 * 1024), usage)!;
	self.destroy_host_buffer(buffer);
	*buffer = grown;
}

// ------------------------------------------------------------------------------------------------ retiring

fn void Painter.retire(&self, Retired retired)
{
	retired.serial = self.current_serial;
	self.retired.push(retired);
}

fn void Painter.destroy_retired(&self, Retired* retired)
{
	DeviceFunctions* functions = self.functions;
	if (retired.set) functions.vkFreeDescriptorSets(self.device, retired.pool, 1, &retired.set);
	if (retired.view) functions.vkDestroyImageView(self.device, retired.view, null);
	if (retired.image) functions.vkDestroyImage(self.device, retired.image, null);
	if (retired.buffer) functions.vkDestroyBuffer(self.device, retired.buffer, null);
	if (retired.memory) functions.vkFreeMemory(self.device, retired.memory, null);
}

<* Destroys what was retired by frames older than `oldest_unfinished_serial` (those have all finished). *>
fn void Painter.release_finished(&self, ulong oldest_unfinished_serial)
{
	sz kept = 0;
	foreach (retired : self.retired)
	{
		if (retired.serial < oldest_unfinished_serial)
		{
			self.destroy_retired(&retired);
			continue;
		}
		self.retired[kept++] = retired;
	}
	while (self.retired.len() > kept) self.retired.pop()!!; // the length is above `kept`: never empty here
}

// ------------------------------------------------------------------------------------------------ textures

fn usz sampler_index(TextureOptions options) @inline
{
	return ((usz)options.magnification.ordinal * 2 + options.minification.ordinal) * 3 + options.wrap_mode.ordinal;
}

fn CInt filter_of(TextureFilter filter) @inline => filter == NEAREST ? vk::FILTER_NEAREST : vk::FILTER_LINEAR;

fn CInt address_mode_of(TextureWrapMode wrap_mode)
{
	switch (wrap_mode)
	{
		case CLAMP_TO_EDGE: return vk::SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE;
		case REPEAT: return vk::SAMPLER_ADDRESS_MODE_REPEAT;
		case MIRRORED_REPEAT: return vk::SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT;
	}
}

<* @return? VULKAN_CALL_FAILED *>
fn VkSampler? Painter.sampler(&self, TextureOptions options)
{
	usz index = sampler_index(options);
	if (self.samplers[index]) return self.samplers[index];
	CInt address_mode = address_mode_of(options.wrap_mode);
	VkSamplerCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
		.mag_filter = filter_of(options.magnification),
		.min_filter = filter_of(options.minification),
		.mipmap_mode = vk::SAMPLER_MIPMAP_MODE_NEAREST,
		.address_mode_u = address_mode,
		.address_mode_v = address_mode,
		.address_mode_w = address_mode,
		.border_color = vk::BORDER_COLOR_FLOAT_TRANSPARENT_BLACK,
	};
	if (!succeeded(self.functions.vkCreateSampler(self.device, &info, null, &self.samplers[index]))) return VULKAN_CALL_FAILED~;
	return self.samplers[index];
}

<* @return? VULKAN_CALL_FAILED *>
fn VkDescriptorPool? Painter.add_descriptor_pool(&self)
{
	VkDescriptorPoolSize size = { .type = vk::DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER, .descriptor_count = DESCRIPTOR_SETS_PER_POOL };
	VkDescriptorPoolCreateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO,
		.flags = vk::DESCRIPTOR_POOL_CREATE_FREE_DESCRIPTOR_SET_BIT,
		.max_sets = DESCRIPTOR_SETS_PER_POOL,
		.pool_size_count = 1,
		.pool_sizes = &size,
	};
	VkDescriptorPool pool;
	if (!succeeded(self.functions.vkCreateDescriptorPool(self.device, &info, null, &pool))) return VULKAN_CALL_FAILED~;
	self.descriptor_pools.push(pool);
	return pool;
}

<*
 A descriptor set showing `view` with the sampler of `options` (from the newest pool, or a new one when it is full).
 @return? VULKAN_CALL_FAILED
*>
fn VkDescriptorSet? Painter.texture_descriptor_set(&self, VkImageView view, TextureOptions options, VkDescriptorPool* pool_out)
{
	VkDescriptorSet set;
	VkDescriptorPool pool = self.descriptor_pools.len() > 0 ? self.descriptor_pools[^1] : self.add_descriptor_pool()!;
	VkDescriptorSetAllocateInfo info = {
		.s_type = vk::STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO,
		.descriptor_pool = pool,
		.descriptor_set_count = 1,
		.set_layouts = &self.set_layout,
	};
	if (!succeeded(self.functions.vkAllocateDescriptorSets(self.device, &info, &set)))
	{
		pool = self.add_descriptor_pool()!;
		info.descriptor_pool = pool;
		if (!succeeded(self.functions.vkAllocateDescriptorSets(self.device, &info, &set))) return VULKAN_CALL_FAILED~;
	}
	VkDescriptorImageInfo image_info = {
		.sampler = self.sampler(options)!,
		.image_view = view,
		.image_layout = vk::IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
	};
	VkWriteDescriptorSet write = {
		.s_type = vk::STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET,
		.dst_set = set,
		.descriptor_count = 1,
		.descriptor_type = vk::DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER,
		.image_info = &image_info,
	};
	self.functions.vkUpdateDescriptorSets(self.device, 1, &write, 0, null);
	*pool_out = pool;
	return set;
}

fn Texture* Painter.texture(&self, TextureId id)
{
	foreach (&texture : self.textures) if (texture.id.eq(id)) return texture;
	return null;
}

fn void Painter.retire_texture(&self, Texture* texture)
{
	self.retire({ .image = texture.image, .memory = texture.memory, .view = texture.view, .set = texture.set, .pool = texture.pool });
}

<* An R8G8B8A8_UNORM image, its view and descriptor set (layout UNDEFINED). @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED *>
fn Texture? Painter.create_texture(&self, TextureId id, uint width, uint height, TextureOptions options)
{
	DeviceFunctions* functions = self.functions;
	Texture texture = { .id = id, .width = width, .height = height, .options = options };
	VkImageCreateInfo image_info = {
		.s_type = vk::STRUCTURE_TYPE_IMAGE_CREATE_INFO,
		.image_type = vk::IMAGE_TYPE_2D,
		.format = vk::FORMAT_R8G8B8A8_UNORM,
		.extent = { width, height, 1 },
		.mip_levels = 1,
		.array_layers = 1,
		.samples = vk::SAMPLE_COUNT_1_BIT,
		.tiling = vk::IMAGE_TILING_OPTIMAL,
		.usage = vk::IMAGE_USAGE_TRANSFER_DST_BIT | vk::IMAGE_USAGE_SAMPLED_BIT,
		.sharing_mode = vk::SHARING_MODE_EXCLUSIVE,
		.initial_layout = vk::IMAGE_LAYOUT_UNDEFINED,
	};
	if (!succeeded(functions.vkCreateImage(self.device, &image_info, null, &texture.image))) return VULKAN_CALL_FAILED~;
	defer catch
	{
		if (texture.view) functions.vkDestroyImageView(self.device, texture.view, null);
		functions.vkDestroyImage(self.device, texture.image, null);
		if (texture.memory) functions.vkFreeMemory(self.device, texture.memory, null);
	}
	VkMemoryRequirements requirements;
	functions.vkGetImageMemoryRequirements(self.device, texture.image, &requirements);
	texture.memory = self.allocate(&requirements, vk::MEMORY_PROPERTY_DEVICE_LOCAL_BIT)!;
	if (!succeeded(functions.vkBindImageMemory(self.device, texture.image, texture.memory, 0))) return VULKAN_CALL_FAILED~;
	VkImageViewCreateInfo view_info = {
		.s_type = vk::STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
		.image = texture.image,
		.view_type = vk::IMAGE_VIEW_TYPE_2D,
		.format = vk::FORMAT_R8G8B8A8_UNORM,
		.subresource_range = { .aspect_mask = vk::IMAGE_ASPECT_COLOR_BIT, .level_count = 1, .layer_count = 1 },
	};
	if (!succeeded(functions.vkCreateImageView(self.device, &view_info, null, &texture.view))) return VULKAN_CALL_FAILED~;
	texture.set = self.texture_descriptor_set(texture.view, options, &texture.pool)!;
	return texture;
}

<*
 Records one texture change into `command_buffer` (outside the render pass). A whole image makes a new texture (the
 old one is retired: a frame in flight may still show it); a patch is copied into the existing one. A patch of an
 unknown texture, or a wrong size, is skipped.
 @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED
*>
fn void? Painter.update_texture(&self, VkCommandBuffer command_buffer, TextureId id, ImageDelta* delta)
{
	DeviceFunctions* functions = self.functions;
	uint width = (uint)delta.image.size[0];
	uint height = (uint)delta.image.size[1];
	if (width == 0 || height == 0 || (usz)delta.image.pixels.len != (usz)width * height) return;
	if (width > MAX_TEXTURE_SIDE || height > MAX_TEXTURE_SIDE) return;

	Texture* target;
	bool fresh;
	uint x;
	uint y;
	if (delta.has_pos)
	{
		target = self.texture(id);
		if (!target) return;
		x = (uint)delta.pos[0];
		y = (uint)delta.pos[1];
		if (x + width > target.width || y + height > target.height) return;
		if (!options_equal(target.options, delta.options))
		{
			VkDescriptorPool pool;
			VkDescriptorSet set = self.texture_descriptor_set(target.view, delta.options, &pool)!;
			self.retire({ .set = target.set, .pool = target.pool });
			target.set = set;
			target.pool = pool;
			target.options = delta.options;
		}
	}
	else
	{
		Texture texture = self.create_texture(id, width, height, delta.options)!;
		target = self.texture(id);
		if (target)
		{
			self.retire_texture(target);
			*target = texture;
		}
		else
		{
			self.textures.push(texture);
			target = &self.textures[^1];
		}
		fresh = true;
	}

	VkDeviceSize byte_count = (VkDeviceSize)width * height * 4;
	HostBuffer staging = self.create_host_buffer(byte_count, vk::BUFFER_USAGE_TRANSFER_SRC_BIT)!;
	mem::copy(staging.mapped, delta.image.pixels.ptr, (sz)byte_count);
	// the copy below reads it until this frame has finished
	self.retire({ .buffer = staging.buffer, .memory = staging.memory });

	VkImageMemoryBarrier to_transfer = {
		.s_type = vk::STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER,
		.src_access_mask = fresh ? 0 : vk::ACCESS_SHADER_READ_BIT,
		.dst_access_mask = vk::ACCESS_TRANSFER_WRITE_BIT,
		.old_layout = fresh ? vk::IMAGE_LAYOUT_UNDEFINED : vk::IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL,
		.new_layout = vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
		.src_queue_family_index = vk::QUEUE_FAMILY_IGNORED,
		.dst_queue_family_index = vk::QUEUE_FAMILY_IGNORED,
		.image = target.image,
		.subresource_range = { .aspect_mask = vk::IMAGE_ASPECT_COLOR_BIT, .level_count = 1, .layer_count = 1 },
	};
	VkFlags source_stage = fresh ? vk::PIPELINE_STAGE_TOP_OF_PIPE_BIT : vk::PIPELINE_STAGE_FRAGMENT_SHADER_BIT;
	functions.vkCmdPipelineBarrier(command_buffer, source_stage, vk::PIPELINE_STAGE_TRANSFER_BIT, 0, 0, null, 0, null, 1, &to_transfer);
	VkBufferImageCopy region = {
		.image_subresource = { .aspect_mask = vk::IMAGE_ASPECT_COLOR_BIT, .layer_count = 1 },
		.image_offset = { (int)x, (int)y, 0 },
		.image_extent = { width, height, 1 },
	};
	functions.vkCmdCopyBufferToImage(command_buffer, staging.buffer, target.image, vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, 1, &region);
	VkImageMemoryBarrier to_shader = to_transfer;
	to_shader.src_access_mask = vk::ACCESS_TRANSFER_WRITE_BIT;
	to_shader.dst_access_mask = vk::ACCESS_SHADER_READ_BIT;
	to_shader.old_layout = vk::IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL;
	to_shader.new_layout = vk::IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL;
	functions.vkCmdPipelineBarrier(command_buffer, vk::PIPELINE_STAGE_TRANSFER_BIT, vk::PIPELINE_STAGE_FRAGMENT_SHADER_BIT, 0, 0, null, 0, null, 1, &to_shader);
}

<* The textures egui made or changed this frame (before the render pass). @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED *>
fn void? Painter.update_textures(&self, VkCommandBuffer command_buffer, TexturesDelta* delta)
{
	foreach (&set : delta.set) self.update_texture(command_buffer, set.id, &set.delta)!;
}

<* The textures egui is done with (after the frame was recorded: retired, as the frame still shows them). *>
fn void Painter.free_textures(&self, TexturesDelta* delta)
{
	foreach (id : delta.free)
	{
		foreach (index, &texture : self.textures)
		{
			if (!texture.id.eq(id)) continue;
			self.retire_texture(texture);
			self.textures.remove_at(index);
			break;
		}
	}
}

fn bool options_equal(TextureOptions a, TextureOptions b) @inline
{
	return a.magnification == b.magnification && a.minification == b.minification && a.wrap_mode == b.wrap_mode;
}

// ------------------------------------------------------------------------------------------------ drawing

<* A clip rectangle in points as a scissor in pixels: rounded outward, inside the picture; false when nothing shows. *>
fn bool scissor_of(Rect clip, float pixels_per_point, uint width, uint height, VkRect2D* scissor)
{
	float x0 = math::clamp(math::floor(clip.min.x * pixels_per_point), 0.0f, (float)width);
	float y0 = math::clamp(math::floor(clip.min.y * pixels_per_point), 0.0f, (float)height);
	float x1 = math::clamp(math::ceil(clip.max.x * pixels_per_point), x0, (float)width);
	float y1 = math::clamp(math::ceil(clip.max.y * pixels_per_point), y0, (float)height);
	if (x1 - x0 < 1.0f || y1 - y0 < 1.0f) return false;
	*scissor = { .offset = { (int)x0, (int)y0 }, .extent = { (uint)(x1 - x0), (uint)(y1 - y0) } };
	return true;
}

<*
 Records the draws of `primitives` into `command_buffer`, inside the render pass, for a `width` x `height` picture.
 The meshes go into `buffers` (the swapchain image's, whose last frame has finished). Paint callbacks and clears are
 never made by the overlay's view, and are skipped. `pipeline` is the painter's own unless another is given (one made
 with `create_pipeline` for a render pass of another format: the overlay's windows of their own).
 @return? NO_SUITABLE_MEMORY, VULKAN_CALL_FAILED
*>
fn void? Painter.paint(&self, VkCommandBuffer command_buffer, MeshBuffers* buffers, uint width, uint height, float pixels_per_point,
	ClippedPrimitive[] primitives, VkPipeline pipeline = 0)
{
	if (!pipeline) pipeline = self.pipeline;
	DeviceFunctions* functions = self.functions;
	if (width == 0 || height == 0 || pixels_per_point <= 0.0f) return;
	sz vertex_count;
	sz index_count;
	foreach (&primitive : primitives)
	{
		if (primitive.primitive.kind != MESH) continue;
		vertex_count += primitive.primitive.mesh.vertices.len();
		index_count += primitive.primitive.mesh.indices.len();
	}
	if (vertex_count == 0 || index_count == 0) return;
	self.ensure_capacity(&buffers.vertices, (VkDeviceSize)vertex_count * Vertex::size, vk::BUFFER_USAGE_VERTEX_BUFFER_BIT)!;
	self.ensure_capacity(&buffers.indices, (VkDeviceSize)index_count * uint::size, vk::BUFFER_USAGE_INDEX_BUFFER_BIT)!;
	Vertex* vertex_destination = buffers.vertices.mapped;
	uint* index_destination = buffers.indices.mapped;
	sz vertex_offset;
	sz index_offset;
	foreach (&primitive : primitives)
	{
		if (primitive.primitive.kind != MESH) continue;
		Mesh* mesh = &primitive.primitive.mesh;
		sz mesh_vertices = mesh.vertices.len();
		sz mesh_indices = mesh.indices.len();
		if (mesh_vertices) mem::copy(vertex_destination + vertex_offset, mesh.vertices.entries, mesh_vertices * Vertex::size);
		if (mesh_indices) mem::copy(index_destination + index_offset, mesh.indices.entries, mesh_indices * uint::size);
		vertex_offset += mesh_vertices;
		index_offset += mesh_indices;
	}

	functions.vkCmdBindPipeline(command_buffer, vk::PIPELINE_BIND_POINT_GRAPHICS, pipeline);
	VkViewport viewport = { 0, 0, (float)width, (float)height, 0.0f, 1.0f };
	functions.vkCmdSetViewport(command_buffer, 0, 1, &viewport);
	float[2] screen_size_points = { width / pixels_per_point, height / pixels_per_point };
	functions.vkCmdPushConstants(command_buffer, self.pipeline_layout, vk::SHADER_STAGE_VERTEX_BIT, 0, float[2]::size, &screen_size_points);
	VkDeviceSize zero = 0;
	functions.vkCmdBindVertexBuffers(command_buffer, 0, 1, &buffers.vertices.buffer, &zero);
	functions.vkCmdBindIndexBuffer(command_buffer, buffers.indices.buffer, 0, vk::INDEX_TYPE_UINT32);

	VkDescriptorSet bound_set;
	vertex_offset = 0;
	index_offset = 0;
	foreach (&primitive : primitives)
	{
		if (primitive.primitive.kind != MESH) continue;
		Mesh* mesh = &primitive.primitive.mesh;
		sz mesh_vertices = mesh.vertices.len();
		sz mesh_indices = mesh.indices.len();
		defer
		{
			vertex_offset += mesh_vertices;
			index_offset += mesh_indices;
		}
		if (mesh_vertices == 0 || mesh_indices == 0) continue;
		VkRect2D scissor;
		if (!scissor_of(primitive.clip_rect, pixels_per_point, width, height, &scissor)) continue;
		Texture* texture = self.texture(mesh.texture_id);
		if (!texture) continue;
		if (texture.set != bound_set)
		{
			functions.vkCmdBindDescriptorSets(command_buffer, vk::PIPELINE_BIND_POINT_GRAPHICS, self.pipeline_layout, 0, 1, &texture.set, 0, null);
			bound_set = texture.set;
		}
		functions.vkCmdSetScissor(command_buffer, 0, 1, &scissor);
		functions.vkCmdDrawIndexed(command_buffer, (uint)mesh_indices, 1, (uint)index_offset, (int)vertex_offset, 0);
	}
}
