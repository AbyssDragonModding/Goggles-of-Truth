<*
 The few Vulkan types the overlay's layer uses (vulkan_core.h, vk_layer.h), written out by hand: the layer must never
 link the Vulkan loader (it is a link in the loader's own call chain, and calls only the next link's functions, which
 it is handed), so no Vulkan binding with prototypes is used, and the build needs no Vulkan SDK.

 Every struct has the C header's layout (the members in their order, with C's sizes); the numbers are the header's.
 Dispatchable handles (instance, physical device, device, queue, command buffer) are pointers, the others 64-bit
 numbers, as on every 64-bit system.
*>
module goggles::overlay::vk @feat(GOGGLES_OVERLAY_LAYER);

alias VkInstance = void*;
alias VkPhysicalDevice = void*;
alias VkDevice = void*;
alias VkQueue = void*;
alias VkCommandBuffer = void*;

alias VkSurfaceKHR = ulong;
alias VkSwapchainKHR = ulong;
alias VkImage = ulong;
alias VkImageView = ulong;
alias VkFramebuffer = ulong;
alias VkRenderPass = ulong;
alias VkCommandPool = ulong;
alias VkFence = ulong;
alias VkSemaphore = ulong;
alias VkBuffer = ulong;
alias VkDeviceMemory = ulong;
alias VkSampler = ulong;
alias VkDescriptorSetLayout = ulong;
alias VkDescriptorPool = ulong;
alias VkDescriptorSet = ulong;
alias VkPipelineLayout = ulong;
alias VkPipeline = ulong;
alias VkShaderModule = ulong;
alias VkPipelineCache = ulong;

alias VkResult = CInt;
alias VkFlags = uint;
alias VkBool32 = uint;
alias VkDeviceSize = ulong;
alias VkFormat = CInt;

const VkResult SUCCESS = 0;
const VkResult NOT_READY = 1;
const VkResult TIMEOUT = 2;
const VkResult SUBOPTIMAL_KHR = 1000001003;
const VkResult ERROR_OUT_OF_DATE_KHR = -1000001004;
const VkResult ERROR_SURFACE_LOST_KHR = -1000000000;
const VkResult ERROR_INITIALIZATION_FAILED = -3;
const VkResult ERROR_DEVICE_LOST = -4;
const VkResult ERROR_EXTENSION_NOT_PRESENT = -7;

const uint API_VERSION_1_0 = 1 << 22;
macro uint api_version_major(uint version) => (version >> 22) & 0x7F;
macro uint api_version_minor(uint version) => (version >> 12) & 0x3FF;

const uint QUEUE_FAMILY_IGNORED = uint::max;
const uint SUBPASS_EXTERNAL = uint::max;
const ulong WHOLE_SIZE = ulong::max;

// ------------------------------------------------------------------------------------------- VkStructureType
const CInt STRUCTURE_TYPE_APPLICATION_INFO = 0;
const CInt STRUCTURE_TYPE_INSTANCE_CREATE_INFO = 1;
const CInt STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO = 2;
const CInt STRUCTURE_TYPE_DEVICE_CREATE_INFO = 3;
const CInt STRUCTURE_TYPE_SUBMIT_INFO = 4;
const CInt STRUCTURE_TYPE_MEMORY_ALLOCATE_INFO = 5;
const CInt STRUCTURE_TYPE_FENCE_CREATE_INFO = 8;
const CInt STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO = 9;
const CInt STRUCTURE_TYPE_BUFFER_CREATE_INFO = 12;
const CInt STRUCTURE_TYPE_IMAGE_CREATE_INFO = 14;
const CInt STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO = 15;
const CInt STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO = 16;
const CInt STRUCTURE_TYPE_PIPELINE_SHADER_STAGE_CREATE_INFO = 18;
const CInt STRUCTURE_TYPE_PIPELINE_VERTEX_INPUT_STATE_CREATE_INFO = 19;
const CInt STRUCTURE_TYPE_PIPELINE_INPUT_ASSEMBLY_STATE_CREATE_INFO = 20;
const CInt STRUCTURE_TYPE_PIPELINE_VIEWPORT_STATE_CREATE_INFO = 22;
const CInt STRUCTURE_TYPE_PIPELINE_RASTERIZATION_STATE_CREATE_INFO = 23;
const CInt STRUCTURE_TYPE_PIPELINE_MULTISAMPLE_STATE_CREATE_INFO = 24;
const CInt STRUCTURE_TYPE_PIPELINE_COLOR_BLEND_STATE_CREATE_INFO = 26;
const CInt STRUCTURE_TYPE_PIPELINE_DYNAMIC_STATE_CREATE_INFO = 27;
const CInt STRUCTURE_TYPE_GRAPHICS_PIPELINE_CREATE_INFO = 28;
const CInt STRUCTURE_TYPE_PIPELINE_LAYOUT_CREATE_INFO = 30;
const CInt STRUCTURE_TYPE_SAMPLER_CREATE_INFO = 31;
const CInt STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO = 32;
const CInt STRUCTURE_TYPE_DESCRIPTOR_POOL_CREATE_INFO = 33;
const CInt STRUCTURE_TYPE_DESCRIPTOR_SET_ALLOCATE_INFO = 34;
const CInt STRUCTURE_TYPE_WRITE_DESCRIPTOR_SET = 35;
const CInt STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO = 37;
const CInt STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO = 38;
const CInt STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO = 39;
const CInt STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO = 40;
const CInt STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO = 42;
const CInt STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO = 43;
const CInt STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER = 45;
const CInt STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO = 47;
const CInt STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO = 48;
const CInt STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR = 1000001000;
const CInt STRUCTURE_TYPE_PRESENT_INFO_KHR = 1000001001;
const CInt STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR = 1000004000;
const CInt STRUCTURE_TYPE_XCB_SURFACE_CREATE_INFO_KHR = 1000005000;
const CInt STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR = 1000006000;
const CInt STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR = 1000009000;

// ------------------------------------------------------------------------------------------- other enums
const VkFormat FORMAT_UNDEFINED = 0;
const VkFormat FORMAT_R8G8B8A8_UNORM = 37;
const VkFormat FORMAT_R8G8B8A8_SRGB = 43;
const VkFormat FORMAT_B8G8R8A8_SRGB = 50;
const VkFormat FORMAT_A8B8G8R8_SRGB_PACK32 = 57;
const VkFormat FORMAT_R32G32_SFLOAT = 103;

const CInt IMAGE_LAYOUT_UNDEFINED = 0;
const CInt IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL = 2;
const CInt IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL = 5;
const CInt IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL = 7;
const CInt IMAGE_LAYOUT_PRESENT_SRC_KHR = 1000001002;

const CInt ATTACHMENT_LOAD_OP_LOAD = 0;
const CInt ATTACHMENT_LOAD_OP_CLEAR = 1;
const CInt ATTACHMENT_LOAD_OP_DONT_CARE = 2;
const CInt ATTACHMENT_STORE_OP_STORE = 0;
const CInt ATTACHMENT_STORE_OP_DONT_CARE = 1;
const VkFlags SAMPLE_COUNT_1_BIT = 1;
const CInt PIPELINE_BIND_POINT_GRAPHICS = 0;

const VkFlags PIPELINE_STAGE_TOP_OF_PIPE_BIT = 0x1;
const VkFlags PIPELINE_STAGE_FRAGMENT_SHADER_BIT = 0x80;
const VkFlags PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT = 0x400;
const VkFlags PIPELINE_STAGE_TRANSFER_BIT = 0x1000;

const VkFlags ACCESS_SHADER_READ_BIT = 0x20;
const VkFlags ACCESS_COLOR_ATTACHMENT_READ_BIT = 0x80;
const VkFlags ACCESS_COLOR_ATTACHMENT_WRITE_BIT = 0x100;
const VkFlags ACCESS_TRANSFER_WRITE_BIT = 0x1000;

const VkFlags QUEUE_GRAPHICS_BIT = 0x1;
const VkFlags QUEUE_COMPUTE_BIT = 0x2;
const VkFlags QUEUE_TRANSFER_BIT = 0x4;

const VkFlags IMAGE_USAGE_TRANSFER_DST_BIT = 0x2;
const VkFlags IMAGE_USAGE_SAMPLED_BIT = 0x4;
const VkFlags IMAGE_USAGE_COLOR_ATTACHMENT_BIT = 0x10;
const VkFlags BUFFER_USAGE_TRANSFER_SRC_BIT = 0x1;
const VkFlags BUFFER_USAGE_INDEX_BUFFER_BIT = 0x40;
const VkFlags BUFFER_USAGE_VERTEX_BUFFER_BIT = 0x80;
const VkFlags MEMORY_PROPERTY_DEVICE_LOCAL_BIT = 0x1;
const VkFlags MEMORY_PROPERTY_HOST_VISIBLE_BIT = 0x2;
const VkFlags MEMORY_PROPERTY_HOST_COHERENT_BIT = 0x4;

const CInt SHARING_MODE_EXCLUSIVE = 0;
const CInt SHARING_MODE_CONCURRENT = 1;
const CInt IMAGE_TYPE_2D = 1;
const CInt IMAGE_VIEW_TYPE_2D = 1;
const CInt IMAGE_TILING_OPTIMAL = 0;
const VkFlags IMAGE_ASPECT_COLOR_BIT = 0x1;

const VkFlags COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT = 0x2;
const CInt COMMAND_BUFFER_LEVEL_PRIMARY = 0;
const VkFlags COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT = 0x1;
const VkFlags FENCE_CREATE_SIGNALED_BIT = 0x1;
const CInt SUBPASS_CONTENTS_INLINE = 0;

const CInt FILTER_NEAREST = 0;
const CInt FILTER_LINEAR = 1;
const CInt SAMPLER_MIPMAP_MODE_NEAREST = 0;
const CInt SAMPLER_ADDRESS_MODE_REPEAT = 0;
const CInt SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT = 1;
const CInt SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE = 2;
const CInt BORDER_COLOR_FLOAT_TRANSPARENT_BLACK = 0;

const CInt DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER = 1;
const VkFlags DESCRIPTOR_POOL_CREATE_FREE_DESCRIPTOR_SET_BIT = 0x1;
const VkFlags SHADER_STAGE_VERTEX_BIT = 0x1;
const VkFlags SHADER_STAGE_FRAGMENT_BIT = 0x10;
const CInt VERTEX_INPUT_RATE_VERTEX = 0;
const CInt PRIMITIVE_TOPOLOGY_TRIANGLE_LIST = 3;
const CInt POLYGON_MODE_FILL = 0;
const VkFlags CULL_MODE_NONE = 0;
const CInt FRONT_FACE_COUNTER_CLOCKWISE = 0;
const CInt BLEND_FACTOR_ONE = 1;
const CInt BLEND_FACTOR_ONE_MINUS_SRC_ALPHA = 7;
const CInt BLEND_FACTOR_ONE_MINUS_DST_ALPHA = 9;
const CInt BLEND_OP_ADD = 0;
const VkFlags COLOR_COMPONENT_RGBA = 0xF;
const CInt DYNAMIC_STATE_VIEWPORT = 0;
const CInt DYNAMIC_STATE_SCISSOR = 1;
const CInt INDEX_TYPE_UINT32 = 1;

// ------------------------------------------------------------------------------------------- plain structs
struct VkExtent2D { uint width; uint height; }
struct VkExtent3D { uint width; uint height; uint depth; }
struct VkOffset2D { int x; int y; }
struct VkOffset3D { int x; int y; int z; }
struct VkRect2D { VkOffset2D offset; VkExtent2D extent; }
struct VkViewport { float x; float y; float width; float height; float min_depth; float max_depth; }

struct VkApplicationInfo
{
	CInt s_type;
	void* next;
	ZString application_name;
	uint application_version;
	ZString engine_name;
	uint engine_version;
	uint api_version;
}

struct VkInstanceCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkApplicationInfo* application_info;
	uint enabled_layer_count;
	ZString* enabled_layer_names;
	uint enabled_extension_count;
	ZString* enabled_extension_names;
}

struct VkDeviceQueueCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint queue_family_index;
	uint queue_count;
	float* queue_priorities;
}

struct VkDeviceCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint queue_create_info_count;
	VkDeviceQueueCreateInfo* queue_create_infos;
	uint enabled_layer_count;
	ZString* enabled_layer_names;
	uint enabled_extension_count;
	ZString* enabled_extension_names;
	void* enabled_features;
}

struct VkQueueFamilyProperties
{
	VkFlags queue_flags;
	uint queue_count;
	uint timestamp_valid_bits;
	VkExtent3D min_image_transfer_granularity;
}

struct VkDeviceQueueInfo2
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint queue_family_index;
	uint queue_index;
}

struct VkSwapchainCreateInfoKHR
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkSurfaceKHR surface;
	uint min_image_count;
	VkFormat image_format;
	CInt image_color_space;
	VkExtent2D image_extent;
	uint image_array_layers;
	VkFlags image_usage;
	CInt image_sharing_mode;
	uint queue_family_index_count;
	uint* queue_family_indices;
	VkFlags pre_transform;
	VkFlags composite_alpha;
	CInt present_mode;
	VkBool32 clipped;
	VkSwapchainKHR old_swapchain;
}

struct VkPresentInfoKHR
{
	CInt s_type;
	void* next;
	uint wait_semaphore_count;
	VkSemaphore* wait_semaphores;
	uint swapchain_count;
	VkSwapchainKHR* swapchains;
	uint* image_indices;
	VkResult* results;
}

struct VkSubmitInfo
{
	CInt s_type;
	void* next;
	uint wait_semaphore_count;
	VkSemaphore* wait_semaphores;
	VkFlags* wait_dst_stage_mask;
	uint command_buffer_count;
	VkCommandBuffer* command_buffers;
	uint signal_semaphore_count;
	VkSemaphore* signal_semaphores;
}

struct VkAttachmentDescription
{
	VkFlags flags;
	VkFormat format;
	VkFlags samples;
	CInt load_op;
	CInt store_op;
	CInt stencil_load_op;
	CInt stencil_store_op;
	CInt initial_layout;
	CInt final_layout;
}

struct VkAttachmentReference { uint attachment; CInt layout; }

struct VkSubpassDescription
{
	VkFlags flags;
	CInt pipeline_bind_point;
	uint input_attachment_count;
	VkAttachmentReference* input_attachments;
	uint color_attachment_count;
	VkAttachmentReference* color_attachments;
	VkAttachmentReference* resolve_attachments;
	VkAttachmentReference* depth_stencil_attachment;
	uint preserve_attachment_count;
	uint* preserve_attachments;
}

struct VkSubpassDependency
{
	uint src_subpass;
	uint dst_subpass;
	VkFlags src_stage_mask;
	VkFlags dst_stage_mask;
	VkFlags src_access_mask;
	VkFlags dst_access_mask;
	VkFlags dependency_flags;
}

struct VkRenderPassCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint attachment_count;
	VkAttachmentDescription* attachments;
	uint subpass_count;
	VkSubpassDescription* subpasses;
	uint dependency_count;
	VkSubpassDependency* dependencies;
}

struct VkComponentMapping { CInt r; CInt g; CInt b; CInt a; }

struct VkImageSubresourceRange
{
	VkFlags aspect_mask;
	uint base_mip_level;
	uint level_count;
	uint base_array_layer;
	uint layer_count;
}

struct VkImageSubresourceLayers
{
	VkFlags aspect_mask;
	uint mip_level;
	uint base_array_layer;
	uint layer_count;
}

struct VkImageViewCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkImage image;
	CInt view_type;
	VkFormat format;
	VkComponentMapping components;
	VkImageSubresourceRange subresource_range;
}

struct VkFramebufferCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkRenderPass render_pass;
	uint attachment_count;
	VkImageView* attachments;
	uint width;
	uint height;
	uint layers;
}

struct VkCommandPoolCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint queue_family_index;
}

struct VkCommandBufferAllocateInfo
{
	CInt s_type;
	void* next;
	VkCommandPool command_pool;
	CInt level;
	uint command_buffer_count;
}

<* VkFenceCreateInfo and VkSemaphoreCreateInfo: the same three members *>
struct VkFlagsCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
}

struct VkCommandBufferBeginInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	void* inheritance_info;
}

struct VkRenderPassBeginInfo
{
	CInt s_type;
	void* next;
	VkRenderPass render_pass;
	VkFramebuffer framebuffer;
	VkRect2D render_area;
	uint clear_value_count;
	void* clear_values;
}

struct VkBufferCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkDeviceSize size;
	VkFlags usage;
	CInt sharing_mode;
	uint queue_family_index_count;
	uint* queue_family_indices;
}

struct VkMemoryRequirements
{
	VkDeviceSize size;
	VkDeviceSize alignment;
	uint memory_type_bits;
}

struct VkMemoryAllocateInfo
{
	CInt s_type;
	void* next;
	VkDeviceSize allocation_size;
	uint memory_type_index;
}

struct VkMemoryType { VkFlags property_flags; uint heap_index; }
struct VkMemoryHeap { VkDeviceSize size; VkFlags flags; }

struct VkPhysicalDeviceMemoryProperties
{
	uint memory_type_count;
	VkMemoryType[32] memory_types;
	uint memory_heap_count;
	VkMemoryHeap[16] memory_heaps;
}

struct VkImageCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	CInt image_type;
	VkFormat format;
	VkExtent3D extent;
	uint mip_levels;
	uint array_layers;
	VkFlags samples;
	CInt tiling;
	VkFlags usage;
	CInt sharing_mode;
	uint queue_family_index_count;
	uint* queue_family_indices;
	CInt initial_layout;
}

struct VkSamplerCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	CInt mag_filter;
	CInt min_filter;
	CInt mipmap_mode;
	CInt address_mode_u;
	CInt address_mode_v;
	CInt address_mode_w;
	float mip_lod_bias;
	VkBool32 anisotropy_enable;
	float max_anisotropy;
	VkBool32 compare_enable;
	CInt compare_op;
	float min_lod;
	float max_lod;
	CInt border_color;
	VkBool32 unnormalized_coordinates;
}

struct VkDescriptorSetLayoutBinding
{
	uint binding;
	CInt descriptor_type;
	uint descriptor_count;
	VkFlags stage_flags;
	VkSampler* immutable_samplers;
}

struct VkDescriptorSetLayoutCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint binding_count;
	VkDescriptorSetLayoutBinding* bindings;
}

struct VkDescriptorPoolSize { CInt type; uint descriptor_count; }

struct VkDescriptorPoolCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint max_sets;
	uint pool_size_count;
	VkDescriptorPoolSize* pool_sizes;
}

struct VkDescriptorSetAllocateInfo
{
	CInt s_type;
	void* next;
	VkDescriptorPool descriptor_pool;
	uint descriptor_set_count;
	VkDescriptorSetLayout* set_layouts;
}

struct VkDescriptorImageInfo
{
	VkSampler sampler;
	VkImageView image_view;
	CInt image_layout;
}

struct VkWriteDescriptorSet
{
	CInt s_type;
	void* next;
	VkDescriptorSet dst_set;
	uint dst_binding;
	uint dst_array_element;
	uint descriptor_count;
	CInt descriptor_type;
	VkDescriptorImageInfo* image_info;
	void* buffer_info;
	void* texel_buffer_view;
}

struct VkPushConstantRange { VkFlags stage_flags; uint offset; uint size; }

struct VkPipelineLayoutCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint set_layout_count;
	VkDescriptorSetLayout* set_layouts;
	uint push_constant_range_count;
	VkPushConstantRange* push_constant_ranges;
}

struct VkShaderModuleCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	usz code_size;
	uint* code;
}

struct VkPipelineShaderStageCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkFlags stage;
	VkShaderModule shader_module;
	ZString name;
	void* specialization_info;
}

struct VkVertexInputBindingDescription { uint binding; uint stride; CInt input_rate; }
struct VkVertexInputAttributeDescription { uint location; uint binding; VkFormat format; uint offset; }

struct VkPipelineVertexInputStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint vertex_binding_description_count;
	VkVertexInputBindingDescription* vertex_binding_descriptions;
	uint vertex_attribute_description_count;
	VkVertexInputAttributeDescription* vertex_attribute_descriptions;
}

struct VkPipelineInputAssemblyStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	CInt topology;
	VkBool32 primitive_restart_enable;
}

struct VkPipelineViewportStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint viewport_count;
	VkViewport* viewports;
	uint scissor_count;
	VkRect2D* scissors;
}

struct VkPipelineRasterizationStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkBool32 depth_clamp_enable;
	VkBool32 rasterizer_discard_enable;
	CInt polygon_mode;
	VkFlags cull_mode;
	CInt front_face;
	VkBool32 depth_bias_enable;
	float depth_bias_constant_factor;
	float depth_bias_clamp;
	float depth_bias_slope_factor;
	float line_width;
}

struct VkPipelineMultisampleStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkFlags rasterization_samples;
	VkBool32 sample_shading_enable;
	float min_sample_shading;
	uint* sample_mask;
	VkBool32 alpha_to_coverage_enable;
	VkBool32 alpha_to_one_enable;
}

struct VkPipelineColorBlendAttachmentState
{
	VkBool32 blend_enable;
	CInt src_color_blend_factor;
	CInt dst_color_blend_factor;
	CInt color_blend_op;
	CInt src_alpha_blend_factor;
	CInt dst_alpha_blend_factor;
	CInt alpha_blend_op;
	VkFlags color_write_mask;
}

struct VkPipelineColorBlendStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	VkBool32 logic_op_enable;
	CInt logic_op;
	uint attachment_count;
	VkPipelineColorBlendAttachmentState* attachments;
	float[4] blend_constants;
}

struct VkPipelineDynamicStateCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint dynamic_state_count;
	CInt* dynamic_states;
}

struct VkGraphicsPipelineCreateInfo
{
	CInt s_type;
	void* next;
	VkFlags flags;
	uint stage_count;
	VkPipelineShaderStageCreateInfo* stages;
	VkPipelineVertexInputStateCreateInfo* vertex_input_state;
	VkPipelineInputAssemblyStateCreateInfo* input_assembly_state;
	void* tessellation_state;
	VkPipelineViewportStateCreateInfo* viewport_state;
	VkPipelineRasterizationStateCreateInfo* rasterization_state;
	VkPipelineMultisampleStateCreateInfo* multisample_state;
	void* depth_stencil_state;
	VkPipelineColorBlendStateCreateInfo* color_blend_state;
	VkPipelineDynamicStateCreateInfo* dynamic_state;
	VkPipelineLayout layout;
	VkRenderPass render_pass;
	uint subpass;
	VkPipeline base_pipeline_handle;
	CInt base_pipeline_index;
}

struct VkImageMemoryBarrier
{
	CInt s_type;
	void* next;
	VkFlags src_access_mask;
	VkFlags dst_access_mask;
	CInt old_layout;
	CInt new_layout;
	uint src_queue_family_index;
	uint dst_queue_family_index;
	VkImage image;
	VkImageSubresourceRange subresource_range;
}

struct VkBufferImageCopy
{
	VkDeviceSize buffer_offset;
	uint buffer_row_length;
	uint buffer_image_height;
	VkImageSubresourceLayers image_subresource;
	VkOffset3D image_offset;
	VkExtent3D image_extent;
}

// A surface's abilities (vulkan_core.h, VK_KHR_surface): what the overlay's own windows are made with
struct VkSurfaceCapabilitiesKHR
{
	uint min_image_count;
	uint max_image_count;
	VkExtent2D current_extent;
	VkExtent2D min_image_extent;
	VkExtent2D max_image_extent;
	uint max_image_array_layers;
	VkFlags supported_transforms;
	VkFlags current_transform;
	VkFlags supported_composite_alpha;
	VkFlags supported_usage_flags;
}

struct VkSurfaceFormatKHR
{
	VkFormat format;
	CInt color_space;
}

<* VkClearValue as a color (the union's float member; 16 bytes like the union) *>
struct VkClearColorValue
{
	float[4] float32;
}

const CInt PRESENT_MODE_IMMEDIATE_KHR = 0;
const CInt PRESENT_MODE_MAILBOX_KHR = 1;
const CInt PRESENT_MODE_FIFO_KHR = 2;
const VkFlags SURFACE_TRANSFORM_IDENTITY_BIT_KHR = 0x1;
const VkFlags COMPOSITE_ALPHA_OPAQUE_BIT_KHR = 0x1;
const VkFlags COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR = 0x2;
const VkFlags COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR = 0x4;
const VkFlags COMPOSITE_ALPHA_INHERIT_BIT_KHR = 0x8;
const VkFormat FORMAT_B8G8R8A8_UNORM = 44;
const uint EXTENT_FROM_SWAPCHAIN = uint::max;

// Surfaces (vulkan_win32.h, vulkan_xlib.h, vulkan_xcb.h, vulkan_wayland.h): what the surface hooks read
struct VkWin32SurfaceCreateInfoKHR
{
	CInt s_type;
	void* next;
	VkFlags flags;
	void* hinstance;
	void* hwnd;
}

struct VkXlibSurfaceCreateInfoKHR
{
	CInt s_type;
	void* next;
	VkFlags flags;
	void* display;
	CULong window;
}

struct VkXcbSurfaceCreateInfoKHR
{
	CInt s_type;
	void* next;
	VkFlags flags;
	void* connection;
	uint window;
}

struct VkWaylandSurfaceCreateInfoKHR
{
	CInt s_type;
	void* next;
	VkFlags flags;
	void* display;
	void* surface;
}

// ------------------------------------------------------------------------------------------- the layer interface
// (vk_layer.h): how the loader hands a layer the next link of the chain

const CInt LAYER_LINK_INFO = 0;
const CInt LOADER_DATA_CALLBACK = 1;
const CInt LAYER_NEGOTIATE_INTERFACE_STRUCT = 1;

alias PfnVoidFunction = fn void();
alias PfnGetInstanceProcAddr = fn PfnVoidFunction(VkInstance instance, ZString name);
alias PfnGetDeviceProcAddr = fn PfnVoidFunction(VkDevice device, ZString name);
alias PfnSetDeviceLoaderData = fn VkResult(VkDevice device, void* dispatchable_object);

struct VkLayerInstanceLink
{
	VkLayerInstanceLink* next;
	PfnGetInstanceProcAddr next_get_instance_proc_address;
	void* next_get_physical_device_proc_address;
}

<* VkLayerInstanceCreateInfo: `u` is a union whose largest member is two pointers *>
struct VkLayerInstanceCreateInfo
{
	CInt s_type;
	void* next;
	CInt function;
	union u
	{
		VkLayerInstanceLink* layer_info;
		void*[2] largest_member;
	}
}

struct VkLayerDeviceLink
{
	VkLayerDeviceLink* next;
	PfnGetInstanceProcAddr next_get_instance_proc_address;
	PfnGetDeviceProcAddr next_get_device_proc_address;
}

struct VkLayerDeviceCreateInfo
{
	CInt s_type;
	void* next;
	CInt function;
	union u
	{
		VkLayerDeviceLink* layer_info;
		PfnSetDeviceLoaderData set_device_loader_data;
	}
}

struct VkNegotiateLayerInterface
{
	CInt s_type;
	void* next;
	uint loader_layer_interface_version;
	PfnGetInstanceProcAddr get_instance_proc_address;
	PfnGetDeviceProcAddr get_device_proc_address;
	void* get_physical_device_proc_address;
}

// ------------------------------------------------------------------------------------------- function types
alias PfnCreateInstance = fn VkResult(VkInstanceCreateInfo* create_info, void* allocator, VkInstance* instance);
alias PfnDestroyInstance = fn void(VkInstance instance, void* allocator);
alias PfnGetPhysicalDeviceQueueFamilyProperties = fn void(VkPhysicalDevice device, uint* count, VkQueueFamilyProperties* properties);
alias PfnGetPhysicalDeviceMemoryProperties = fn void(VkPhysicalDevice device, VkPhysicalDeviceMemoryProperties* properties);
alias PfnDestroySurfaceKHR = fn void(VkInstance instance, VkSurfaceKHR surface, void* allocator);
alias PfnCreateDevice = fn VkResult(VkPhysicalDevice physical_device, VkDeviceCreateInfo* create_info, void* allocator, VkDevice* device);
alias PfnDestroyDevice = fn void(VkDevice device, void* allocator);
alias PfnGetDeviceQueue = fn void(VkDevice device, uint family, uint index, VkQueue* queue);
alias PfnGetDeviceQueue2 = fn void(VkDevice device, VkDeviceQueueInfo2* info, VkQueue* queue);
alias PfnCreateSwapchainKHR = fn VkResult(VkDevice device, VkSwapchainCreateInfoKHR* info, void* allocator, VkSwapchainKHR* swapchain);
alias PfnDestroySwapchainKHR = fn void(VkDevice device, VkSwapchainKHR swapchain, void* allocator);
alias PfnGetSwapchainImagesKHR = fn VkResult(VkDevice device, VkSwapchainKHR swapchain, uint* count, VkImage* images);
alias PfnQueuePresentKHR = fn VkResult(VkQueue queue, VkPresentInfoKHR* info);
alias PfnQueueSubmit = fn VkResult(VkQueue queue, uint count, VkSubmitInfo* submits, VkFence fence);
alias PfnQueueSubmit2 = fn VkResult(VkQueue queue, uint count, void* submits, VkFence fence);
alias PfnQueueBindSparse = fn VkResult(VkQueue queue, uint count, void* binds, VkFence fence);
alias PfnQueueWaitIdle = fn VkResult(VkQueue queue);
alias PfnDeviceWaitIdle = fn VkResult(VkDevice device);
alias PfnCreateImageView = fn VkResult(VkDevice device, VkImageViewCreateInfo* info, void* allocator, VkImageView* view);
alias PfnDestroyImageView = fn void(VkDevice device, VkImageView view, void* allocator);
alias PfnCreateFramebuffer = fn VkResult(VkDevice device, VkFramebufferCreateInfo* info, void* allocator, VkFramebuffer* framebuffer);
alias PfnDestroyFramebuffer = fn void(VkDevice device, VkFramebuffer framebuffer, void* allocator);
alias PfnCreateRenderPass = fn VkResult(VkDevice device, VkRenderPassCreateInfo* info, void* allocator, VkRenderPass* render_pass);
alias PfnDestroyRenderPass = fn void(VkDevice device, VkRenderPass render_pass, void* allocator);
alias PfnCreateCommandPool = fn VkResult(VkDevice device, VkCommandPoolCreateInfo* info, void* allocator, VkCommandPool* pool);
alias PfnDestroyCommandPool = fn void(VkDevice device, VkCommandPool pool, void* allocator);
alias PfnAllocateCommandBuffers = fn VkResult(VkDevice device, VkCommandBufferAllocateInfo* info, VkCommandBuffer* buffers);
alias PfnResetCommandBuffer = fn VkResult(VkCommandBuffer buffer, VkFlags flags);
alias PfnBeginCommandBuffer = fn VkResult(VkCommandBuffer buffer, VkCommandBufferBeginInfo* info);
alias PfnEndCommandBuffer = fn VkResult(VkCommandBuffer buffer);
alias PfnCmdBeginRenderPass = fn void(VkCommandBuffer buffer, VkRenderPassBeginInfo* info, CInt contents);
alias PfnCmdEndRenderPass = fn void(VkCommandBuffer buffer);
alias PfnCreateFence = fn VkResult(VkDevice device, VkFlagsCreateInfo* info, void* allocator, VkFence* fence);
alias PfnDestroyFence = fn void(VkDevice device, VkFence fence, void* allocator);
alias PfnWaitForFences = fn VkResult(VkDevice device, uint count, VkFence* fences, VkBool32 wait_all, ulong timeout);
alias PfnResetFences = fn VkResult(VkDevice device, uint count, VkFence* fences);
alias PfnGetFenceStatus = fn VkResult(VkDevice device, VkFence fence);
alias PfnCreateSemaphore = fn VkResult(VkDevice device, VkFlagsCreateInfo* info, void* allocator, VkSemaphore* semaphore);
alias PfnDestroySemaphore = fn void(VkDevice device, VkSemaphore semaphore, void* allocator);
// the renderer's (layer/egui_painter.c3)
alias PfnCreateBuffer = fn VkResult(VkDevice device, VkBufferCreateInfo* info, void* allocator, VkBuffer* buffer);
alias PfnDestroyBuffer = fn void(VkDevice device, VkBuffer buffer, void* allocator);
alias PfnGetBufferMemoryRequirements = fn void(VkDevice device, VkBuffer buffer, VkMemoryRequirements* requirements);
alias PfnGetImageMemoryRequirements = fn void(VkDevice device, VkImage image, VkMemoryRequirements* requirements);
alias PfnAllocateMemory = fn VkResult(VkDevice device, VkMemoryAllocateInfo* info, void* allocator, VkDeviceMemory* memory);
alias PfnFreeMemory = fn void(VkDevice device, VkDeviceMemory memory, void* allocator);
alias PfnBindBufferMemory = fn VkResult(VkDevice device, VkBuffer buffer, VkDeviceMemory memory, VkDeviceSize offset);
alias PfnBindImageMemory = fn VkResult(VkDevice device, VkImage image, VkDeviceMemory memory, VkDeviceSize offset);
alias PfnMapMemory = fn VkResult(VkDevice device, VkDeviceMemory memory, VkDeviceSize offset, VkDeviceSize size, VkFlags flags, void** data);
alias PfnUnmapMemory = fn void(VkDevice device, VkDeviceMemory memory);
alias PfnCreateImage = fn VkResult(VkDevice device, VkImageCreateInfo* info, void* allocator, VkImage* image);
alias PfnDestroyImage = fn void(VkDevice device, VkImage image, void* allocator);
alias PfnCreateSampler = fn VkResult(VkDevice device, VkSamplerCreateInfo* info, void* allocator, VkSampler* sampler);
alias PfnDestroySampler = fn void(VkDevice device, VkSampler sampler, void* allocator);
alias PfnCreateDescriptorSetLayout = fn VkResult(VkDevice device, VkDescriptorSetLayoutCreateInfo* info, void* allocator, VkDescriptorSetLayout* layout);
alias PfnDestroyDescriptorSetLayout = fn void(VkDevice device, VkDescriptorSetLayout layout, void* allocator);
alias PfnCreateDescriptorPool = fn VkResult(VkDevice device, VkDescriptorPoolCreateInfo* info, void* allocator, VkDescriptorPool* pool);
alias PfnDestroyDescriptorPool = fn void(VkDevice device, VkDescriptorPool pool, void* allocator);
alias PfnAllocateDescriptorSets = fn VkResult(VkDevice device, VkDescriptorSetAllocateInfo* info, VkDescriptorSet* sets);
alias PfnFreeDescriptorSets = fn VkResult(VkDevice device, VkDescriptorPool pool, uint count, VkDescriptorSet* sets);
alias PfnUpdateDescriptorSets = fn void(VkDevice device, uint write_count, VkWriteDescriptorSet* writes, uint copy_count, void* copies);
alias PfnCreatePipelineLayout = fn VkResult(VkDevice device, VkPipelineLayoutCreateInfo* info, void* allocator, VkPipelineLayout* layout);
alias PfnDestroyPipelineLayout = fn void(VkDevice device, VkPipelineLayout layout, void* allocator);
alias PfnCreateShaderModule = fn VkResult(VkDevice device, VkShaderModuleCreateInfo* info, void* allocator, VkShaderModule* shader);
alias PfnDestroyShaderModule = fn void(VkDevice device, VkShaderModule shader, void* allocator);
alias PfnCreateGraphicsPipelines = fn VkResult(VkDevice device, VkPipelineCache cache, uint count, VkGraphicsPipelineCreateInfo* infos, void* allocator, VkPipeline* pipelines);
alias PfnDestroyPipeline = fn void(VkDevice device, VkPipeline pipeline, void* allocator);
alias PfnCmdBindPipeline = fn void(VkCommandBuffer buffer, CInt bind_point, VkPipeline pipeline);
alias PfnCmdSetViewport = fn void(VkCommandBuffer buffer, uint first, uint count, VkViewport* viewports);
alias PfnCmdSetScissor = fn void(VkCommandBuffer buffer, uint first, uint count, VkRect2D* scissors);
alias PfnCmdPushConstants = fn void(VkCommandBuffer buffer, VkPipelineLayout layout, VkFlags stages, uint offset, uint size, void* values);
alias PfnCmdBindVertexBuffers = fn void(VkCommandBuffer buffer, uint first, uint count, VkBuffer* buffers, VkDeviceSize* offsets);
alias PfnCmdBindIndexBuffer = fn void(VkCommandBuffer buffer, VkBuffer index_buffer, VkDeviceSize offset, CInt index_type);
alias PfnCmdBindDescriptorSets = fn void(VkCommandBuffer buffer, CInt bind_point, VkPipelineLayout layout, uint first_set, uint count, VkDescriptorSet* sets, uint dynamic_offset_count, uint* dynamic_offsets);
alias PfnCmdDrawIndexed = fn void(VkCommandBuffer buffer, uint index_count, uint instance_count, uint first_index, int vertex_offset, uint first_instance);
alias PfnCmdPipelineBarrier = fn void(VkCommandBuffer buffer, VkFlags src_stages, VkFlags dst_stages, VkFlags dependency_flags, uint memory_barrier_count, void* memory_barriers, uint buffer_barrier_count, void* buffer_barriers, uint image_barrier_count, VkImageMemoryBarrier* image_barriers);
alias PfnCmdCopyBufferToImage = fn void(VkCommandBuffer buffer, VkBuffer source, VkImage destination, CInt layout, uint region_count, VkBufferImageCopy* regions);
alias PfnAcquireNextImageKHR = fn VkResult(VkDevice device, VkSwapchainKHR swapchain, ulong timeout, VkSemaphore semaphore, VkFence fence, uint* image_index);
// surfaces
alias PfnGetPhysicalDeviceSurfaceSupportKHR = fn VkResult(VkPhysicalDevice device, uint queue_family, VkSurfaceKHR surface, VkBool32* supported);
alias PfnGetPhysicalDeviceSurfaceCapabilitiesKHR = fn VkResult(VkPhysicalDevice device, VkSurfaceKHR surface, VkSurfaceCapabilitiesKHR* capabilities);
alias PfnGetPhysicalDeviceSurfaceFormatsKHR = fn VkResult(VkPhysicalDevice device, VkSurfaceKHR surface, uint* count, VkSurfaceFormatKHR* formats);
alias PfnGetPhysicalDeviceSurfacePresentModesKHR = fn VkResult(VkPhysicalDevice device, VkSurfaceKHR surface, uint* count, CInt* modes);
alias PfnCreateWin32SurfaceKHR = fn VkResult(VkInstance instance, VkWin32SurfaceCreateInfoKHR* info, void* allocator, VkSurfaceKHR* surface);
alias PfnCreateXlibSurfaceKHR = fn VkResult(VkInstance instance, VkXlibSurfaceCreateInfoKHR* info, void* allocator, VkSurfaceKHR* surface);
alias PfnCreateXcbSurfaceKHR = fn VkResult(VkInstance instance, VkXcbSurfaceCreateInfoKHR* info, void* allocator, VkSurfaceKHR* surface);
alias PfnCreateWaylandSurfaceKHR = fn VkResult(VkInstance instance, VkWaylandSurfaceCreateInfoKHR* info, void* allocator, VkSurfaceKHR* surface);

<* Is a swapchain of this format sRGB (the hardware turns the shader's output from linear into sRGB)? *>
fn bool is_srgb_format(VkFormat format)
{
	switch (format)
	{
		case FORMAT_R8G8B8A8_SRGB:
		case FORMAT_B8G8R8A8_SRGB:
		case FORMAT_A8B8G8R8_SRGB_PACK32:
		case 29: // R8G8B8_SRGB
		case 36: // B8G8R8_SRGB
			return true;
		default:
			return false;
	}
}
