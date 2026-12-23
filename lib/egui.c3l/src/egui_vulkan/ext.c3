<*
 Vulkan extension declarations egui_vulkan needs on top of the core API of the vendor
 `vulkan` library (`c3c vendor-fetch vulkan`, module vulkan::vk), which only covers
 Vulkan 1.0-1.3 core: VK_KHR_surface, VK_KHR_swapchain, the Win32 / Xlib / Metal surface
 extensions, VK_EXT_debug_utils and VK_KHR_portability_enumeration.

 The extension functions are not linked: they are looked up at run time with
 vkGetInstanceProcAddr / vkGetDeviceProcAddr into an `ExtFns` table (see ExtFns.load_instance
 and ExtFns.load_device), so a loader without e.g. the Xlib surface entry point still works.

 Also here: `check` (VkResult -> fault) and small "enumerate into tmem" helpers.
*>
module egui_vulkan @feat(EGUI_VULKAN & !WASM);
import vulkan::vk, std::io, std::collections::list;

// ---------------------------------------------------------------- faults

<* Faults for failing VkResult codes (see `check`). The raw code is kept in `last_vk_result()`. *>
excuse OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY, INITIALIZATION_FAILED, DEVICE_LOST, SURFACE_LOST,
       OUT_OF_DATE, LAYER_NOT_PRESENT, EXTENSION_NOT_PRESENT, INCOMPATIBLE_DRIVER, VULKAN_ERROR,
       MISSING_FUNCTION;

VkResult g_last_result @local;

<* The last failing VkResult turned into a fault by `check`. *>
fn VkResult last_vk_result() => g_last_result;

<*
 Turn a VkResult into a fault: success codes (>= 0, e.g. SUBOPTIMAL_KHR, INCOMPLETE) pass.
 @return? OUT_OF_HOST_MEMORY, OUT_OF_DEVICE_MEMORY, INITIALIZATION_FAILED, DEVICE_LOST, SURFACE_LOST, OUT_OF_DATE, LAYER_NOT_PRESENT, EXTENSION_NOT_PRESENT, INCOMPATIBLE_DRIVER, VULKAN_ERROR
*>
fn void? check(VkResult result)
{
	int r = (int)result;
	if (r >= 0) return;
	g_last_result = result;
	switch (r)
	{
		case -1: return OUT_OF_HOST_MEMORY~;
		case -2: return OUT_OF_DEVICE_MEMORY~;
		case -3: return INITIALIZATION_FAILED~;
		case -4: return DEVICE_LOST~;
		case -6: return LAYER_NOT_PRESENT~;
		case -7: return EXTENSION_NOT_PRESENT~;
		case -9: return INCOMPATIBLE_DRIVER~;
		case ERROR_SURFACE_LOST_KHR: return SURFACE_LOST~;
		case ERROR_OUT_OF_DATE_KHR: return OUT_OF_DATE~;
		default: return VULKAN_ERROR~;
	}
}

// ---------------------------------------------------------------- extension constants

const ZString KHR_SURFACE_EXTENSION_NAME = "VK_KHR_surface";
const ZString KHR_SWAPCHAIN_EXTENSION_NAME = "VK_KHR_swapchain";
const ZString KHR_WIN32_SURFACE_EXTENSION_NAME = "VK_KHR_win32_surface";
const ZString KHR_XLIB_SURFACE_EXTENSION_NAME = "VK_KHR_xlib_surface";
const ZString EXT_METAL_SURFACE_EXTENSION_NAME = "VK_EXT_metal_surface";
const ZString EXT_DEBUG_UTILS_EXTENSION_NAME = "VK_EXT_debug_utils";
const ZString KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME = "VK_KHR_portability_enumeration";
const ZString KHR_PORTABILITY_SUBSET_EXTENSION_NAME = "VK_KHR_portability_subset";
<* VK_KHR_get_physical_device_properties2: a dependency of VK_KHR_portability_subset on Vulkan 1.0. *>
const ZString KHR_GET_PHYSICAL_DEVICE_PROPERTIES_2_EXTENSION_NAME = "VK_KHR_get_physical_device_properties2";
const ZString KHRONOS_VALIDATION_LAYER_NAME = "VK_LAYER_KHRONOS_validation";

const int SUBOPTIMAL_KHR = 1000001003;
const int ERROR_OUT_OF_DATE_KHR = -1000001004;
const int ERROR_SURFACE_LOST_KHR = -1000000000;

const VkStructureType STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR = (VkStructureType)1000001000;
const VkStructureType STRUCTURE_TYPE_PRESENT_INFO_KHR = (VkStructureType)1000001001;
const VkStructureType STRUCTURE_TYPE_XLIB_SURFACE_CREATE_INFO_KHR = (VkStructureType)1000004000;
const VkStructureType STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR = (VkStructureType)1000009000;
const VkStructureType STRUCTURE_TYPE_DEBUG_UTILS_MESSENGER_CREATE_INFO_EXT = (VkStructureType)1000128004;
const VkStructureType STRUCTURE_TYPE_METAL_SURFACE_CREATE_INFO_EXT = (VkStructureType)1000217000;

const VkImageLayout IMAGE_LAYOUT_PRESENT_SRC_KHR = (VkImageLayout)1000001002;
const VkFlags INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR = 1;

<* VkColorSpaceKHR *>
const int COLOR_SPACE_SRGB_NONLINEAR_KHR = 0;
<* VkPresentModeKHR *>
const int PRESENT_MODE_IMMEDIATE_KHR = 0;
const int PRESENT_MODE_MAILBOX_KHR = 1;
const int PRESENT_MODE_FIFO_KHR = 2;
<* VkCompositeAlphaFlagBitsKHR *>
const VkFlags COMPOSITE_ALPHA_OPAQUE_BIT_KHR = 1;
const VkFlags COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR = 2;
const VkFlags COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR = 4;
const VkFlags COMPOSITE_ALPHA_INHERIT_BIT_KHR = 8;
<* VkDebugUtilsMessageSeverityFlagBitsEXT *>
const VkFlags DEBUG_UTILS_MESSAGE_SEVERITY_WARNING_BIT_EXT = 0x100;
const VkFlags DEBUG_UTILS_MESSAGE_SEVERITY_ERROR_BIT_EXT = 0x1000;
<* VkDebugUtilsMessageTypeFlagBitsEXT *>
const VkFlags DEBUG_UTILS_MESSAGE_TYPE_GENERAL_BIT_EXT = 1;
const VkFlags DEBUG_UTILS_MESSAGE_TYPE_VALIDATION_BIT_EXT = 2;
const VkFlags DEBUG_UTILS_MESSAGE_TYPE_PERFORMANCE_BIT_EXT = 4;

// ---------------------------------------------------------------- extension types

<* VkSurfaceKHR (the vendor library calls it VkSurface). *>
alias VkSurfaceKHR = VkSurface;
typedef VkSwapchainKHR = uptr;
typedef VkDebugUtilsMessengerEXT = uptr;

struct VkSurfaceCapabilitiesKHR
{
	uint minImageCount;
	uint maxImageCount;
	VkExtent2D currentExtent;
	VkExtent2D minImageExtent;
	VkExtent2D maxImageExtent;
	uint maxImageArrayLayers;
	VkFlags supportedTransforms;
	int currentTransform;
	VkFlags supportedCompositeAlpha;
	VkFlags supportedUsageFlags;
}

struct VkSurfaceFormatKHR
{
	VkFormat format;
	int colorSpace;
}

struct VkSwapchainCreateInfoKHR
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	VkSurfaceKHR surface;
	uint minImageCount;
	VkFormat imageFormat;
	int imageColorSpace;
	VkExtent2D imageExtent;
	uint imageArrayLayers;
	VkFlags imageUsage;
	VkSharingMode imageSharingMode;
	uint queueFamilyIndexCount;
	uint* pQueueFamilyIndices;
	int preTransform;
	VkFlags compositeAlpha;
	int presentMode;
	VkBool32 clipped;
	VkSwapchainKHR oldSwapchain;
}

struct VkPresentInfoKHR
{
	VkStructureType sType;
	void* pNext;
	uint waitSemaphoreCount;
	VkSemaphore* pWaitSemaphores;
	uint swapchainCount;
	VkSwapchainKHR* pSwapchains;
	uint* pImageIndices;
	VkResult* pResults;
}

struct VkWin32SurfaceCreateInfoKHR
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	void* hinstance;
	void* hwnd;
}

struct VkXlibSurfaceCreateInfoKHR
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	void* dpy;
	CULong window;
}

struct VkMetalSurfaceCreateInfoEXT
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	void* pLayer;
}

struct VkDebugUtilsMessengerCallbackDataEXT
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	ZString pMessageIdName;
	int messageIdNumber;
	ZString pMessage;
	uint queueLabelCount;
	void* pQueueLabels;
	uint cmdBufLabelCount;
	void* pCmdBufLabels;
	uint objectCount;
	void* pObjects;
}

<* PFN_vkDebugUtilsMessengerCallbackEXT *>
alias DebugUtilsMessengerCallback = fn VkBool32(VkFlags severity, VkFlags types, VkDebugUtilsMessengerCallbackDataEXT* data, void* user_data);

struct VkDebugUtilsMessengerCreateInfoEXT
{
	VkStructureType sType;
	void* pNext;
	VkFlags flags;
	VkFlags messageSeverity;
	VkFlags messageType;
	DebugUtilsMessengerCallback pfnUserCallback;
	void* pUserData;
}

// ---------------------------------------------------------------- extension functions

alias PfnGetPhysicalDeviceSurfaceSupportKHR = fn VkResult(VkPhysicalDevice, uint, VkSurfaceKHR, VkBool32*);
alias PfnGetPhysicalDeviceSurfaceCapabilitiesKHR = fn VkResult(VkPhysicalDevice, VkSurfaceKHR, VkSurfaceCapabilitiesKHR*);
alias PfnGetPhysicalDeviceSurfaceFormatsKHR = fn VkResult(VkPhysicalDevice, VkSurfaceKHR, uint*, VkSurfaceFormatKHR*);
alias PfnGetPhysicalDeviceSurfacePresentModesKHR = fn VkResult(VkPhysicalDevice, VkSurfaceKHR, uint*, int*);
alias PfnDestroySurfaceKHR = fn void(VkInstance, VkSurfaceKHR, void*);
alias PfnCreateWin32SurfaceKHR = fn VkResult(VkInstance, VkWin32SurfaceCreateInfoKHR*, void*, VkSurfaceKHR*);
alias PfnCreateXlibSurfaceKHR = fn VkResult(VkInstance, VkXlibSurfaceCreateInfoKHR*, void*, VkSurfaceKHR*);
alias PfnCreateMetalSurfaceEXT = fn VkResult(VkInstance, VkMetalSurfaceCreateInfoEXT*, void*, VkSurfaceKHR*);
alias PfnCreateDebugUtilsMessengerEXT = fn VkResult(VkInstance, VkDebugUtilsMessengerCreateInfoEXT*, void*, VkDebugUtilsMessengerEXT*);
alias PfnDestroyDebugUtilsMessengerEXT = fn void(VkInstance, VkDebugUtilsMessengerEXT, void*);
alias PfnCreateSwapchainKHR = fn VkResult(VkDevice, VkSwapchainCreateInfoKHR*, void*, VkSwapchainKHR*);
alias PfnDestroySwapchainKHR = fn void(VkDevice, VkSwapchainKHR, void*);
alias PfnGetSwapchainImagesKHR = fn VkResult(VkDevice, VkSwapchainKHR, uint*, VkImage*);
alias PfnAcquireNextImageKHR = fn VkResult(VkDevice, VkSwapchainKHR, ulong, VkSemaphore, VkFence, uint*);
alias PfnQueuePresentKHR = fn VkResult(VkQueue, VkPresentInfoKHR*);

<* Extension entry points, loaded per instance/device (null when the extension is unavailable). *>
struct ExtFns
{
	PfnGetPhysicalDeviceSurfaceSupportKHR get_physical_device_surface_support;
	PfnGetPhysicalDeviceSurfaceCapabilitiesKHR get_physical_device_surface_capabilities;
	PfnGetPhysicalDeviceSurfaceFormatsKHR get_physical_device_surface_formats;
	PfnGetPhysicalDeviceSurfacePresentModesKHR get_physical_device_surface_present_modes;
	PfnDestroySurfaceKHR destroy_surface;
	PfnCreateWin32SurfaceKHR create_win32_surface;
	PfnCreateXlibSurfaceKHR create_xlib_surface;
	PfnCreateMetalSurfaceEXT create_metal_surface;
	PfnCreateDebugUtilsMessengerEXT create_debug_utils_messenger;
	PfnDestroyDebugUtilsMessengerEXT destroy_debug_utils_messenger;
	PfnCreateSwapchainKHR create_swapchain;
	PfnDestroySwapchainKHR destroy_swapchain;
	PfnGetSwapchainImagesKHR get_swapchain_images;
	PfnAcquireNextImageKHR acquire_next_image;
	PfnQueuePresentKHR queue_present;
}

<* Look up the instance-level extension functions (surface, debug utils). *>
fn void ExtFns.load_instance(&self, VkInstance instance)
{
	self.get_physical_device_surface_support = (PfnGetPhysicalDeviceSurfaceSupportKHR)vk::getInstanceProcAddr(instance, "vkGetPhysicalDeviceSurfaceSupportKHR");
	self.get_physical_device_surface_capabilities = (PfnGetPhysicalDeviceSurfaceCapabilitiesKHR)vk::getInstanceProcAddr(instance, "vkGetPhysicalDeviceSurfaceCapabilitiesKHR");
	self.get_physical_device_surface_formats = (PfnGetPhysicalDeviceSurfaceFormatsKHR)vk::getInstanceProcAddr(instance, "vkGetPhysicalDeviceSurfaceFormatsKHR");
	self.get_physical_device_surface_present_modes = (PfnGetPhysicalDeviceSurfacePresentModesKHR)vk::getInstanceProcAddr(instance, "vkGetPhysicalDeviceSurfacePresentModesKHR");
	self.destroy_surface = (PfnDestroySurfaceKHR)vk::getInstanceProcAddr(instance, "vkDestroySurfaceKHR");
	self.create_win32_surface = (PfnCreateWin32SurfaceKHR)vk::getInstanceProcAddr(instance, "vkCreateWin32SurfaceKHR");
	self.create_xlib_surface = (PfnCreateXlibSurfaceKHR)vk::getInstanceProcAddr(instance, "vkCreateXlibSurfaceKHR");
	self.create_metal_surface = (PfnCreateMetalSurfaceEXT)vk::getInstanceProcAddr(instance, "vkCreateMetalSurfaceEXT");
	self.create_debug_utils_messenger = (PfnCreateDebugUtilsMessengerEXT)vk::getInstanceProcAddr(instance, "vkCreateDebugUtilsMessengerEXT");
	self.destroy_debug_utils_messenger = (PfnDestroyDebugUtilsMessengerEXT)vk::getInstanceProcAddr(instance, "vkDestroyDebugUtilsMessengerEXT");
}

<* Look up the device-level swapchain functions. *>
fn void ExtFns.load_device(&self, VkDevice device)
{
	self.create_swapchain = (PfnCreateSwapchainKHR)vk::getDeviceProcAddr(device, "vkCreateSwapchainKHR");
	self.destroy_swapchain = (PfnDestroySwapchainKHR)vk::getDeviceProcAddr(device, "vkDestroySwapchainKHR");
	self.get_swapchain_images = (PfnGetSwapchainImagesKHR)vk::getDeviceProcAddr(device, "vkGetSwapchainImagesKHR");
	self.acquire_next_image = (PfnAcquireNextImageKHR)vk::getDeviceProcAddr(device, "vkAcquireNextImageKHR");
	self.queue_present = (PfnQueuePresentKHR)vk::getDeviceProcAddr(device, "vkQueuePresentKHR");
}

// ---------------------------------------------------------------- enumerate helpers

<* The installed instance layers (allocated with `allocator`). *>
fn VkLayerProperties[]? enumerate_instance_layers(Allocator allocator)
{
	uint n;
	check(vk::enumerateInstanceLayerProperties(&n, null))!;
	VkLayerProperties[] out = alloc::new_array(allocator, VkLayerProperties, n);
	defer catch alloc::free(allocator, out.ptr);
	check(vk::enumerateInstanceLayerProperties(&n, out.ptr))!;
	return out[:n];
}

<* The available instance extensions (allocated with `allocator`). *>
fn VkExtensionProperties[]? enumerate_instance_extensions(Allocator allocator)
{
	uint n;
	check(vk::enumerateInstanceExtensionProperties(null, &n, null))!;
	VkExtensionProperties[] out = alloc::new_array(allocator, VkExtensionProperties, n);
	defer catch alloc::free(allocator, out.ptr);
	check(vk::enumerateInstanceExtensionProperties(null, &n, out.ptr))!;
	return out[:n];
}

<* The extensions of `gpu` (allocated with `allocator`). *>
fn VkExtensionProperties[]? enumerate_device_extensions(Allocator allocator, VkPhysicalDevice gpu)
{
	uint n;
	check(vk::enumerateDeviceExtensionProperties(gpu, null, &n, null))!;
	VkExtensionProperties[] out = alloc::new_array(allocator, VkExtensionProperties, n);
	defer catch alloc::free(allocator, out.ptr);
	check(vk::enumerateDeviceExtensionProperties(gpu, null, &n, out.ptr))!;
	return out[:n];
}

<* The physical devices of `instance` (allocated with `allocator`). *>
fn VkPhysicalDevice[]? enumerate_physical_devices(Allocator allocator, VkInstance instance)
{
	uint n;
	check(vk::enumeratePhysicalDevices(instance, &n, null))!;
	VkPhysicalDevice[] out = alloc::new_array(allocator, VkPhysicalDevice, n);
	defer catch alloc::free(allocator, out.ptr);
	check(vk::enumeratePhysicalDevices(instance, &n, out.ptr))!;
	return out[:n];
}

<* The queue families of `gpu` (allocated with `allocator`). *>
fn VkQueueFamilyProperties[] queue_families(Allocator allocator, VkPhysicalDevice gpu)
{
	uint n;
	vk::getPhysicalDeviceQueueFamilyProperties(gpu, &n, null);
	VkQueueFamilyProperties[] out = alloc::new_array(allocator, VkQueueFamilyProperties, n);
	vk::getPhysicalDeviceQueueFamilyProperties(gpu, &n, out.ptr);
	return out[:n];
}

<* The properties of `gpu`. *>
fn VkPhysicalDeviceProperties physical_device_properties(VkPhysicalDevice gpu)
{
	VkPhysicalDeviceProperties props;
	vk::getPhysicalDeviceProperties(gpu, &props);
	return props;
}

<* A NUL-terminated fixed-size name (layerName, extensionName, deviceName) as a String view. *>
macro String @fixed_name(#name) => ((ZString)&#name[0]).str_view();

<* True if `layers` contains `name`. *>
fn bool has_layer(VkLayerProperties[] layers, ZString name)
{
	foreach (&layer : layers) if (@fixed_name(layer.layerName) == name.str_view()) return true;
	return false;
}

<* True if `exts` contains `name`. *>
fn bool has_extension(VkExtensionProperties[] exts, ZString name)
{
	foreach (&e : exts) if (@fixed_name(e.extensionName) == name.str_view()) return true;
	return false;
}

<* Append `name` to `list` unless it is already there (window libraries may list extensions egui adds too). *>
fn void push_unique(List{ZString}* list, ZString name)
{
	foreach (e : *list) if (e.str_view() == name.str_view()) return;
	list.push(name);
}

<* Pass a slice of ZStrings to a `ZString pp...Names` field of the vendor bindings (declared as ZString, really `char**`). *>
macro ZString zstring_array(ZString[] names) => names.len ? (ZString)(void*)names.ptr : null;

// ---------------------------------------------------------------- flag bits used by egui_vulkan
// (the vendor bindings declare the *FlagBits as int constdefs, the *Flags fields as uint)

const VkFlags BUFFER_USAGE_TRANSFER_SRC = (VkFlags)VkBufferUsageFlagBits.TRANSFER_SRC_BIT;
const VkFlags BUFFER_USAGE_TRANSFER_DST = (VkFlags)VkBufferUsageFlagBits.TRANSFER_DST_BIT;
const VkFlags BUFFER_USAGE_INDEX = (VkFlags)VkBufferUsageFlagBits.INDEX_BUFFER_BIT;
const VkFlags BUFFER_USAGE_VERTEX = (VkFlags)VkBufferUsageFlagBits.VERTEX_BUFFER_BIT;
const VkFlags MEMORY_DEVICE_LOCAL = (VkFlags)VkMemoryPropertyFlagBits.DEVICE_LOCAL_BIT;
const VkFlags MEMORY_HOST_VISIBLE = (VkFlags)VkMemoryPropertyFlagBits.HOST_VISIBLE_BIT;
const VkFlags MEMORY_HOST_COHERENT = (VkFlags)VkMemoryPropertyFlagBits.HOST_COHERENT_BIT;
const VkFlags IMAGE_USAGE_TRANSFER_SRC = (VkFlags)VkImageUsageFlagBits.TRANSFER_SRC_BIT;
const VkFlags IMAGE_USAGE_TRANSFER_DST = (VkFlags)VkImageUsageFlagBits.TRANSFER_DST_BIT;
const VkFlags IMAGE_USAGE_SAMPLED = (VkFlags)VkImageUsageFlagBits.SAMPLED_BIT;
const VkFlags IMAGE_USAGE_COLOR_ATTACHMENT = (VkFlags)VkImageUsageFlagBits.COLOR_ATTACHMENT_BIT;
const VkFlags SHADER_STAGE_VERTEX = (VkFlags)VkShaderStageFlagBits.VERTEX_BIT;
const VkFlags SHADER_STAGE_FRAGMENT = (VkFlags)VkShaderStageFlagBits.FRAGMENT_BIT;
const VkFlags ACCESS_SHADER_READ = (VkFlags)VkAccessFlagBits.SHADER_READ_BIT;
const VkFlags ACCESS_COLOR_ATTACHMENT_WRITE = (VkFlags)VkAccessFlagBits.COLOR_ATTACHMENT_WRITE_BIT;
const VkFlags ACCESS_TRANSFER_READ = (VkFlags)VkAccessFlagBits.TRANSFER_READ_BIT;
const VkFlags ACCESS_TRANSFER_WRITE = (VkFlags)VkAccessFlagBits.TRANSFER_WRITE_BIT;
const VkFlags STAGE_TOP_OF_PIPE = (VkFlags)VkPipelineStageFlagBits.TOP_OF_PIPE_BIT;
const VkFlags STAGE_FRAGMENT_SHADER = (VkFlags)VkPipelineStageFlagBits.FRAGMENT_SHADER_BIT;
const VkFlags STAGE_COLOR_ATTACHMENT_OUTPUT = (VkFlags)VkPipelineStageFlagBits.COLOR_ATTACHMENT_OUTPUT_BIT;
const VkFlags STAGE_TRANSFER = (VkFlags)VkPipelineStageFlagBits.TRANSFER_BIT;
const VkFlags ASPECT_COLOR = (VkFlags)VkImageAspectFlagBits.COLOR_BIT;
const VkFlags QUEUE_GRAPHICS = (VkFlags)VkQueueFlagBits.GRAPHICS_BIT;
const VkFlags COLOR_COMPONENT_RGBA = 0xF;
