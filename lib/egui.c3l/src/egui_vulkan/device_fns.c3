<*
 The Vulkan entry points the `Renderer` calls, as a function-pointer table (`DeviceFns`).

 The Renderer never calls the loader's exported `vk*` functions itself: every call goes through
 `Renderer.fns`. That makes it usable where the loader must not be called, most of all inside a
 Vulkan *layer*, which has to call down its own dispatch chain (the next link's
 vkGetInstanceProcAddr / vkGetDeviceProcAddr) instead of the loader's trampolines:
 ```
 DeviceFns fns = device_fns::load(next_get_instance_proc_addr, instance, next_get_device_proc_addr, device)!;
 renderer.init_with_fns(&fns, physical_device, device, render_pass)!;
 ```
 `device_fns::from_loader(device)` fills the same table from the linked loader (that is what
 `Renderer.init` does), and `Renderer.init_with_device` loads it from a `DeviceContext`.
*>
module egui_vulkan @feat(EGUI_VULKAN & !WASM);
import vulkan::vk;

<* PFN_vkGetInstanceProcAddr: the next link's (in a layer) or the loader's instance lookup. *>
alias PfnGetInstanceProcAddr = fn PFN_vkVoidFunction(VkInstance instance, ZString name);
<* PFN_vkGetDeviceProcAddr: the next link's (in a layer) or the loader's device lookup. *>
alias PfnGetDeviceProcAddr = fn PFN_vkVoidFunction(VkDevice device, ZString name);
<*
 PFN_vkSetDeviceLoaderData (from the layer's VkLayerDeviceCreateInfo, VK_LOADER_DATA_CALLBACK):
 a layer must call it on every dispatchable object (command buffer) it creates down the chain.
*>
alias PfnSetDeviceLoaderData = fn VkResult(VkDevice device, void* object);

alias PfnGetPhysicalDeviceProperties = fn void(VkPhysicalDevice, VkPhysicalDeviceProperties*);
alias PfnGetPhysicalDeviceMemoryProperties = fn void(VkPhysicalDevice, VkPhysicalDeviceMemoryProperties*);
alias PfnCreateDescriptorSetLayout = fn VkResult(VkDevice, VkDescriptorSetLayoutCreateInfo*, VkAllocationCallbacks*, VkDescriptorSetLayout*);
alias PfnDestroyDescriptorSetLayout = fn void(VkDevice, VkDescriptorSetLayout, VkAllocationCallbacks*);
alias PfnCreatePipelineLayout = fn VkResult(VkDevice, VkPipelineLayoutCreateInfo*, VkAllocationCallbacks*, VkPipelineLayout*);
alias PfnDestroyPipelineLayout = fn void(VkDevice, VkPipelineLayout, VkAllocationCallbacks*);
alias PfnCreateShaderModule = fn VkResult(VkDevice, VkShaderModuleCreateInfo*, VkAllocationCallbacks*, VkShaderModule*);
alias PfnDestroyShaderModule = fn void(VkDevice, VkShaderModule, VkAllocationCallbacks*);
alias PfnCreateGraphicsPipelines = fn VkResult(VkDevice, VkPipelineCache, uint, VkGraphicsPipelineCreateInfo*, VkAllocationCallbacks*, VkPipeline*);
alias PfnDestroyPipeline = fn void(VkDevice, VkPipeline, VkAllocationCallbacks*);
alias PfnCreateImage = fn VkResult(VkDevice, VkImageCreateInfo*, VkAllocationCallbacks*, VkImage*);
alias PfnDestroyImage = fn void(VkDevice, VkImage, VkAllocationCallbacks*);
alias PfnCreateImageView = fn VkResult(VkDevice, VkImageViewCreateInfo*, VkAllocationCallbacks*, VkImageView*);
alias PfnDestroyImageView = fn void(VkDevice, VkImageView, VkAllocationCallbacks*);
alias PfnCreateSampler = fn VkResult(VkDevice, VkSamplerCreateInfo*, VkAllocationCallbacks*, VkSampler*);
alias PfnDestroySampler = fn void(VkDevice, VkSampler, VkAllocationCallbacks*);
alias PfnCreateBuffer = fn VkResult(VkDevice, VkBufferCreateInfo*, VkAllocationCallbacks*, VkBuffer*);
alias PfnDestroyBuffer = fn void(VkDevice, VkBuffer, VkAllocationCallbacks*);
alias PfnAllocateMemory = fn VkResult(VkDevice, VkMemoryAllocateInfo*, VkAllocationCallbacks*, VkDeviceMemory*);
alias PfnFreeMemory = fn void(VkDevice, VkDeviceMemory, VkAllocationCallbacks*);
alias PfnMapMemory = fn VkResult(VkDevice, VkDeviceMemory, VkDeviceSize, VkDeviceSize, VkMemoryMapFlags, void**);
alias PfnBindBufferMemory = fn VkResult(VkDevice, VkBuffer, VkDeviceMemory, VkDeviceSize);
alias PfnBindImageMemory = fn VkResult(VkDevice, VkImage, VkDeviceMemory, VkDeviceSize);
alias PfnGetBufferMemoryRequirements = fn void(VkDevice, VkBuffer, VkMemoryRequirements*);
alias PfnGetImageMemoryRequirements = fn void(VkDevice, VkImage, VkMemoryRequirements*);
alias PfnCreateDescriptorPool = fn VkResult(VkDevice, VkDescriptorPoolCreateInfo*, VkAllocationCallbacks*, VkDescriptorPool*);
alias PfnDestroyDescriptorPool = fn void(VkDevice, VkDescriptorPool, VkAllocationCallbacks*);
alias PfnAllocateDescriptorSets = fn VkResult(VkDevice, VkDescriptorSetAllocateInfo*, VkDescriptorSet*);
alias PfnFreeDescriptorSets = fn VkResult(VkDevice, VkDescriptorPool, uint, VkDescriptorSet*);
alias PfnUpdateDescriptorSets = fn void(VkDevice, uint, VkWriteDescriptorSet*, uint, VkCopyDescriptorSet*);
alias PfnCmdPipelineBarrier = fn void(VkCommandBuffer, VkPipelineStageFlags, VkPipelineStageFlags, VkDependencyFlags, uint, VkMemoryBarrier*, uint, VkBufferMemoryBarrier*, uint, VkImageMemoryBarrier*);
alias PfnCmdCopyBufferToImage = fn void(VkCommandBuffer, VkBuffer, VkImage, VkImageLayout, uint, VkBufferImageCopy*);
alias PfnCmdBindPipeline = fn void(VkCommandBuffer, VkPipelineBindPoint, VkPipeline);
alias PfnCmdSetViewport = fn void(VkCommandBuffer, uint, uint, VkViewport*);
alias PfnCmdSetScissor = fn void(VkCommandBuffer, uint, uint, VkRect2D*);
alias PfnCmdPushConstants = fn void(VkCommandBuffer, VkPipelineLayout, VkShaderStageFlags, uint, uint, void*);
alias PfnCmdBindVertexBuffers = fn void(VkCommandBuffer, uint, uint, VkBuffer*, VkDeviceSize*);
alias PfnCmdBindIndexBuffer = fn void(VkCommandBuffer, VkBuffer, VkDeviceSize, VkIndexType);
alias PfnCmdBindDescriptorSets = fn void(VkCommandBuffer, VkPipelineBindPoint, VkPipelineLayout, uint, uint, VkDescriptorSet*, uint, uint*);
alias PfnCmdDrawIndexed = fn void(VkCommandBuffer, uint, uint, uint, int, uint);
alias PfnCmdClearAttachments = fn void(VkCommandBuffer, uint, VkClearAttachment*, uint, VkClearRect*);
alias PfnCreateCommandPool = fn VkResult(VkDevice, VkCommandPoolCreateInfo*, VkAllocationCallbacks*, VkCommandPool*);
alias PfnDestroyCommandPool = fn void(VkDevice, VkCommandPool, VkAllocationCallbacks*);
alias PfnAllocateCommandBuffers = fn VkResult(VkDevice, VkCommandBufferAllocateInfo*, VkCommandBuffer*);
alias PfnFreeCommandBuffers = fn void(VkDevice, VkCommandPool, uint, VkCommandBuffer*);
alias PfnBeginCommandBuffer = fn VkResult(VkCommandBuffer, VkCommandBufferBeginInfo*);
alias PfnEndCommandBuffer = fn VkResult(VkCommandBuffer);
alias PfnResetCommandBuffer = fn VkResult(VkCommandBuffer, VkCommandBufferResetFlags);
alias PfnCreateFence = fn VkResult(VkDevice, VkFenceCreateInfo*, VkAllocationCallbacks*, VkFence*);
alias PfnDestroyFence = fn void(VkDevice, VkFence, VkAllocationCallbacks*);
alias PfnWaitForFences = fn VkResult(VkDevice, uint, VkFence*, VkBool32, ulong);
alias PfnResetFences = fn VkResult(VkDevice, uint, VkFence*);
alias PfnQueueSubmit = fn VkResult(VkQueue, uint, VkSubmitInfo*, VkFence);

<*
 Every Vulkan function the `Renderer` calls (resources, descriptors, the pipeline, the
 commands it records, and the queue submission of `Renderer.update_textures_now`). Fill it with
 `device_fns::load` (from proc-addr functions, e.g. a layer's next link) or
 `device_fns::from_loader` (the linked loader). Paint callbacks can use it too:
 `context.renderer.fns`.
*>
struct DeviceFns
{
	// physical device (instance level)
	PfnGetPhysicalDeviceProperties get_physical_device_properties;
	PfnGetPhysicalDeviceMemoryProperties get_physical_device_memory_properties;
	// pipeline
	PfnCreateDescriptorSetLayout create_descriptor_set_layout;
	PfnDestroyDescriptorSetLayout destroy_descriptor_set_layout;
	PfnCreatePipelineLayout create_pipeline_layout;
	PfnDestroyPipelineLayout destroy_pipeline_layout;
	PfnCreateShaderModule create_shader_module;
	PfnDestroyShaderModule destroy_shader_module;
	PfnCreateGraphicsPipelines create_graphics_pipelines;
	PfnDestroyPipeline destroy_pipeline;
	// images, buffers, memory
	PfnCreateImage create_image;
	PfnDestroyImage destroy_image;
	PfnCreateImageView create_image_view;
	PfnDestroyImageView destroy_image_view;
	PfnCreateSampler create_sampler;
	PfnDestroySampler destroy_sampler;
	PfnCreateBuffer create_buffer;
	PfnDestroyBuffer destroy_buffer;
	PfnAllocateMemory allocate_memory;
	PfnFreeMemory free_memory;
	PfnMapMemory map_memory;
	PfnBindBufferMemory bind_buffer_memory;
	PfnBindImageMemory bind_image_memory;
	PfnGetBufferMemoryRequirements get_buffer_memory_requirements;
	PfnGetImageMemoryRequirements get_image_memory_requirements;
	// descriptors
	PfnCreateDescriptorPool create_descriptor_pool;
	PfnDestroyDescriptorPool destroy_descriptor_pool;
	PfnAllocateDescriptorSets allocate_descriptor_sets;
	PfnFreeDescriptorSets free_descriptor_sets;
	PfnUpdateDescriptorSets update_descriptor_sets;
	// recording
	PfnCmdPipelineBarrier cmd_pipeline_barrier;
	PfnCmdCopyBufferToImage cmd_copy_buffer_to_image;
	PfnCmdBindPipeline cmd_bind_pipeline;
	PfnCmdSetViewport cmd_set_viewport;
	PfnCmdSetScissor cmd_set_scissor;
	PfnCmdPushConstants cmd_push_constants;
	PfnCmdBindVertexBuffers cmd_bind_vertex_buffers;
	PfnCmdBindIndexBuffer cmd_bind_index_buffer;
	PfnCmdBindDescriptorSets cmd_bind_descriptor_sets;
	PfnCmdDrawIndexed cmd_draw_indexed;
	PfnCmdClearAttachments cmd_clear_attachments;
	// immediate texture uploads (Renderer.update_textures_now)
	PfnCreateCommandPool create_command_pool;
	PfnDestroyCommandPool destroy_command_pool;
	PfnAllocateCommandBuffers allocate_command_buffers;
	PfnFreeCommandBuffers free_command_buffers;
	PfnBeginCommandBuffer begin_command_buffer;
	PfnEndCommandBuffer end_command_buffer;
	PfnResetCommandBuffer reset_command_buffer;
	PfnCreateFence create_fence;
	PfnDestroyFence destroy_fence;
	PfnWaitForFences wait_for_fences;
	PfnResetFences reset_fences;
	PfnQueueSubmit queue_submit;
}

ZString g_missing_function @local;

<* The Vulkan name of the entry point the last failing `device_fns::load` / `DeviceFns.load_*` could not find. *>
fn ZString missing_device_function() => g_missing_function;

fn PFN_vkVoidFunction? lookup_device(PfnGetDeviceProcAddr get_device_proc_addr, VkDevice device, ZString name) @local
{
	PFN_vkVoidFunction f = get_device_proc_addr(device, name);
	if (!f)
	{
		g_missing_function = name;
		return MISSING_FUNCTION~;
	}
	return f;
}

fn PFN_vkVoidFunction? lookup_instance(PfnGetInstanceProcAddr get_instance_proc_addr, VkInstance instance, ZString name) @local
{
	PFN_vkVoidFunction f = get_instance_proc_addr(instance, name);
	if (!f)
	{
		g_missing_function = name;
		return MISSING_FUNCTION~;
	}
	return f;
}

<*
 Look up the physical-device queries of `DeviceFns` with `get_instance_proc_addr` (in a layer:
 the next link's, from VkLayerInstanceCreateInfo).
 @return? MISSING_FUNCTION : "see missing_device_function()"
*>
fn void? DeviceFns.load_instance(&self, PfnGetInstanceProcAddr get_instance_proc_addr, VkInstance instance)
{
	self.get_physical_device_properties = (PfnGetPhysicalDeviceProperties)lookup_instance(get_instance_proc_addr, instance, "vkGetPhysicalDeviceProperties")!;
	self.get_physical_device_memory_properties = (PfnGetPhysicalDeviceMemoryProperties)lookup_instance(get_instance_proc_addr, instance, "vkGetPhysicalDeviceMemoryProperties")!;
}

<*
 Look up every device-level entry point of `DeviceFns` with `get_device_proc_addr` (in a layer:
 the next link's, from VkLayerDeviceCreateInfo).
 @return? MISSING_FUNCTION : "see missing_device_function()"
*>
fn void? DeviceFns.load_device(&self, PfnGetDeviceProcAddr get_device_proc_addr, VkDevice device)
{
	self.create_descriptor_set_layout = (PfnCreateDescriptorSetLayout)lookup_device(get_device_proc_addr, device, "vkCreateDescriptorSetLayout")!;
	self.destroy_descriptor_set_layout = (PfnDestroyDescriptorSetLayout)lookup_device(get_device_proc_addr, device, "vkDestroyDescriptorSetLayout")!;
	self.create_pipeline_layout = (PfnCreatePipelineLayout)lookup_device(get_device_proc_addr, device, "vkCreatePipelineLayout")!;
	self.destroy_pipeline_layout = (PfnDestroyPipelineLayout)lookup_device(get_device_proc_addr, device, "vkDestroyPipelineLayout")!;
	self.create_shader_module = (PfnCreateShaderModule)lookup_device(get_device_proc_addr, device, "vkCreateShaderModule")!;
	self.destroy_shader_module = (PfnDestroyShaderModule)lookup_device(get_device_proc_addr, device, "vkDestroyShaderModule")!;
	self.create_graphics_pipelines = (PfnCreateGraphicsPipelines)lookup_device(get_device_proc_addr, device, "vkCreateGraphicsPipelines")!;
	self.destroy_pipeline = (PfnDestroyPipeline)lookup_device(get_device_proc_addr, device, "vkDestroyPipeline")!;
	self.create_image = (PfnCreateImage)lookup_device(get_device_proc_addr, device, "vkCreateImage")!;
	self.destroy_image = (PfnDestroyImage)lookup_device(get_device_proc_addr, device, "vkDestroyImage")!;
	self.create_image_view = (PfnCreateImageView)lookup_device(get_device_proc_addr, device, "vkCreateImageView")!;
	self.destroy_image_view = (PfnDestroyImageView)lookup_device(get_device_proc_addr, device, "vkDestroyImageView")!;
	self.create_sampler = (PfnCreateSampler)lookup_device(get_device_proc_addr, device, "vkCreateSampler")!;
	self.destroy_sampler = (PfnDestroySampler)lookup_device(get_device_proc_addr, device, "vkDestroySampler")!;
	self.create_buffer = (PfnCreateBuffer)lookup_device(get_device_proc_addr, device, "vkCreateBuffer")!;
	self.destroy_buffer = (PfnDestroyBuffer)lookup_device(get_device_proc_addr, device, "vkDestroyBuffer")!;
	self.allocate_memory = (PfnAllocateMemory)lookup_device(get_device_proc_addr, device, "vkAllocateMemory")!;
	self.free_memory = (PfnFreeMemory)lookup_device(get_device_proc_addr, device, "vkFreeMemory")!;
	self.map_memory = (PfnMapMemory)lookup_device(get_device_proc_addr, device, "vkMapMemory")!;
	self.bind_buffer_memory = (PfnBindBufferMemory)lookup_device(get_device_proc_addr, device, "vkBindBufferMemory")!;
	self.bind_image_memory = (PfnBindImageMemory)lookup_device(get_device_proc_addr, device, "vkBindImageMemory")!;
	self.get_buffer_memory_requirements = (PfnGetBufferMemoryRequirements)lookup_device(get_device_proc_addr, device, "vkGetBufferMemoryRequirements")!;
	self.get_image_memory_requirements = (PfnGetImageMemoryRequirements)lookup_device(get_device_proc_addr, device, "vkGetImageMemoryRequirements")!;
	self.create_descriptor_pool = (PfnCreateDescriptorPool)lookup_device(get_device_proc_addr, device, "vkCreateDescriptorPool")!;
	self.destroy_descriptor_pool = (PfnDestroyDescriptorPool)lookup_device(get_device_proc_addr, device, "vkDestroyDescriptorPool")!;
	self.allocate_descriptor_sets = (PfnAllocateDescriptorSets)lookup_device(get_device_proc_addr, device, "vkAllocateDescriptorSets")!;
	self.free_descriptor_sets = (PfnFreeDescriptorSets)lookup_device(get_device_proc_addr, device, "vkFreeDescriptorSets")!;
	self.update_descriptor_sets = (PfnUpdateDescriptorSets)lookup_device(get_device_proc_addr, device, "vkUpdateDescriptorSets")!;
	self.cmd_pipeline_barrier = (PfnCmdPipelineBarrier)lookup_device(get_device_proc_addr, device, "vkCmdPipelineBarrier")!;
	self.cmd_copy_buffer_to_image = (PfnCmdCopyBufferToImage)lookup_device(get_device_proc_addr, device, "vkCmdCopyBufferToImage")!;
	self.cmd_bind_pipeline = (PfnCmdBindPipeline)lookup_device(get_device_proc_addr, device, "vkCmdBindPipeline")!;
	self.cmd_set_viewport = (PfnCmdSetViewport)lookup_device(get_device_proc_addr, device, "vkCmdSetViewport")!;
	self.cmd_set_scissor = (PfnCmdSetScissor)lookup_device(get_device_proc_addr, device, "vkCmdSetScissor")!;
	self.cmd_push_constants = (PfnCmdPushConstants)lookup_device(get_device_proc_addr, device, "vkCmdPushConstants")!;
	self.cmd_bind_vertex_buffers = (PfnCmdBindVertexBuffers)lookup_device(get_device_proc_addr, device, "vkCmdBindVertexBuffers")!;
	self.cmd_bind_index_buffer = (PfnCmdBindIndexBuffer)lookup_device(get_device_proc_addr, device, "vkCmdBindIndexBuffer")!;
	self.cmd_bind_descriptor_sets = (PfnCmdBindDescriptorSets)lookup_device(get_device_proc_addr, device, "vkCmdBindDescriptorSets")!;
	self.cmd_draw_indexed = (PfnCmdDrawIndexed)lookup_device(get_device_proc_addr, device, "vkCmdDrawIndexed")!;
	self.cmd_clear_attachments = (PfnCmdClearAttachments)lookup_device(get_device_proc_addr, device, "vkCmdClearAttachments")!;
	self.create_command_pool = (PfnCreateCommandPool)lookup_device(get_device_proc_addr, device, "vkCreateCommandPool")!;
	self.destroy_command_pool = (PfnDestroyCommandPool)lookup_device(get_device_proc_addr, device, "vkDestroyCommandPool")!;
	self.allocate_command_buffers = (PfnAllocateCommandBuffers)lookup_device(get_device_proc_addr, device, "vkAllocateCommandBuffers")!;
	self.free_command_buffers = (PfnFreeCommandBuffers)lookup_device(get_device_proc_addr, device, "vkFreeCommandBuffers")!;
	self.begin_command_buffer = (PfnBeginCommandBuffer)lookup_device(get_device_proc_addr, device, "vkBeginCommandBuffer")!;
	self.end_command_buffer = (PfnEndCommandBuffer)lookup_device(get_device_proc_addr, device, "vkEndCommandBuffer")!;
	self.reset_command_buffer = (PfnResetCommandBuffer)lookup_device(get_device_proc_addr, device, "vkResetCommandBuffer")!;
	self.create_fence = (PfnCreateFence)lookup_device(get_device_proc_addr, device, "vkCreateFence")!;
	self.destroy_fence = (PfnDestroyFence)lookup_device(get_device_proc_addr, device, "vkDestroyFence")!;
	self.wait_for_fences = (PfnWaitForFences)lookup_device(get_device_proc_addr, device, "vkWaitForFences")!;
	self.reset_fences = (PfnResetFences)lookup_device(get_device_proc_addr, device, "vkResetFences")!;
	self.queue_submit = (PfnQueueSubmit)lookup_device(get_device_proc_addr, device, "vkQueueSubmit")!;
}

<* Constructors of `DeviceFns`. *>
module egui_vulkan::device_fns @feat(EGUI_VULKAN & !WASM);
import egui_vulkan, vulkan::vk;

<*
 The table for `device` (created from `instance`), looked up only through the given functions:
 instance-level queries through `get_instance_proc_addr`, everything else through
 `get_device_proc_addr`. In a Vulkan layer pass the next link's functions; nothing of the loader
 is called.
 @return? egui_vulkan::MISSING_FUNCTION : "see egui_vulkan::missing_device_function()"
*>
fn DeviceFns? load(PfnGetInstanceProcAddr get_instance_proc_addr, VkInstance instance, PfnGetDeviceProcAddr get_device_proc_addr, VkDevice device)
{
	DeviceFns fns;
	fns.load_instance(get_instance_proc_addr, instance)!;
	fns.load_device(get_device_proc_addr, device)!;
	return fns;
}

<*
 The table for `device` from the linked Vulkan loader: device-level functions through the
 loader's vkGetDeviceProcAddr (which skips the loader's dispatch trampolines), the two
 physical-device queries are the loader's exports. This is what `Renderer.init` uses.
 @return? egui_vulkan::MISSING_FUNCTION : "see egui_vulkan::missing_device_function()"
*>
fn DeviceFns? from_loader(VkDevice device)
{
	DeviceFns fns = {
		.get_physical_device_properties = &vk::getPhysicalDeviceProperties,
		.get_physical_device_memory_properties = &vk::getPhysicalDeviceMemoryProperties,
	};
	fns.load_device(&vk::getDeviceProcAddr, device)!;
	return fns;
}
