// goggles_overlay.dll's Vulkan layer: draws the overlay (overlay_view.cpp) on top of each picture the game presents.
//
// Why a Vulkan layer, and how it gets loaded: see the comment block at the top of src/platform/overlayinstall.zig.
// In short, both games draw with Vulkan and have no plugin system, so the overlay is a layer the Vulkan loader puts
// into the game's own call chain. On Windows the winmm.dll next to the game turns it on for that process only; on
// Linux it is a user-wide implicit layer the loader loads only into programs started with GOGGLES_OVERLAY=1 (the
// start script, Launch Game), and it stays a plain pass-through unless the program has the overlay installed
// (overlay_platform_overlay_folder finds goggles_overlay/overlay_config.toml).
//
// What the layer does:
//   vkCreateInstance / vkCreateDevice   remember the next layer's functions (the "dispatch" of each instance and
//                                        device, keyed by the loader's dispatch pointer that every handle starts with)
//   vkGetDeviceQueue(2)                  which queue family each queue is (the overlay draws on the present queue)
//   vkCreateSwapchainKHR                 its images, size and format; color-attachment use is added so the overlay
//                                        can draw into them
//   vkQueuePresentKHR                    when the overlay shows: one command buffer that draws ImGui into the image
//                                        being presented, submitted after the game's own work (it waits for the
//                                        game's semaphores), and the present then waits for it instead
// Every function the layer does not change goes straight to the next layer or the driver.
//
// ImGui's Vulkan backend is used as it is (imgui_impl_vulkan.cpp, with its functions loaded from the next layer).
// Command buffers the layer or the backend allocate get the loader's dispatch pointer (vkSetDeviceLoaderData), as
// the loader requires for dispatchable objects a layer makes itself.

#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>

#include <algorithm>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#include "imgui.h"
#include "backends/imgui_impl_vulkan.h"
#include "overlay_model_api.h"
#include "overlay_platform.h"
#include "overlay_view.h"

#if defined(_WIN32)
#define GOGGLES_LAYER_EXPORT extern "C" __declspec(dllexport)
#else
#define GOGGLES_LAYER_EXPORT extern "C" __attribute__((visibility("default")))
#endif

namespace {

// ------------------------------------------------------------------------------------------- what is remembered

struct InstanceDispatch {
    VkInstance instance = VK_NULL_HANDLE;
    uint32_t api_version = VK_API_VERSION_1_0;
    PFN_vkGetInstanceProcAddr next_get_instance_proc_address = nullptr;
    PFN_vkDestroyInstance destroy_instance = nullptr;
    PFN_vkGetPhysicalDeviceQueueFamilyProperties get_queue_family_properties = nullptr;
    PFN_vkDestroySurfaceKHR destroy_surface = nullptr;
};

struct DeviceDispatch {
    VkDevice device = VK_NULL_HANDLE;
    VkPhysicalDevice physical_device = VK_NULL_HANDLE;
    InstanceDispatch* instance = nullptr;
    PFN_vkGetDeviceProcAddr next_get_device_proc_address = nullptr;
    PFN_vkSetDeviceLoaderData set_device_loader_data = nullptr;
    std::vector<VkQueueFamilyProperties> queue_families;
    std::unordered_map<VkQueue, uint32_t> queue_family_of_queue;

    PFN_vkDestroyDevice destroy_device = nullptr;
    PFN_vkGetDeviceQueue get_device_queue = nullptr;
    PFN_vkGetDeviceQueue2 get_device_queue2 = nullptr;
    PFN_vkCreateSwapchainKHR create_swapchain = nullptr;
    PFN_vkDestroySwapchainKHR destroy_swapchain = nullptr;
    PFN_vkGetSwapchainImagesKHR get_swapchain_images = nullptr;
    PFN_vkQueuePresentKHR queue_present = nullptr;
    PFN_vkQueueSubmit queue_submit = nullptr;
    PFN_vkDeviceWaitIdle device_wait_idle = nullptr;
    PFN_vkCreateImageView create_image_view = nullptr;
    PFN_vkDestroyImageView destroy_image_view = nullptr;
    PFN_vkCreateFramebuffer create_framebuffer = nullptr;
    PFN_vkDestroyFramebuffer destroy_framebuffer = nullptr;
    PFN_vkCreateRenderPass create_render_pass = nullptr;
    PFN_vkDestroyRenderPass destroy_render_pass = nullptr;
    PFN_vkCreateCommandPool create_command_pool = nullptr;
    PFN_vkDestroyCommandPool destroy_command_pool = nullptr;
    PFN_vkAllocateCommandBuffers allocate_command_buffers = nullptr;
    PFN_vkResetCommandBuffer reset_command_buffer = nullptr;
    PFN_vkBeginCommandBuffer begin_command_buffer = nullptr;
    PFN_vkEndCommandBuffer end_command_buffer = nullptr;
    PFN_vkCmdBeginRenderPass cmd_begin_render_pass = nullptr;
    PFN_vkCmdEndRenderPass cmd_end_render_pass = nullptr;
    PFN_vkCreateFence create_fence = nullptr;
    PFN_vkDestroyFence destroy_fence = nullptr;
    PFN_vkWaitForFences wait_for_fences = nullptr;
    PFN_vkResetFences reset_fences = nullptr;
    PFN_vkCreateSemaphore create_semaphore = nullptr;
    PFN_vkDestroySemaphore destroy_semaphore = nullptr;

    // The families the game made queues in, and a graphics queue the layer asked for in vkCreateDevice (null when none
    // could be added). Some games present on a queue without graphics (a compute queue), which ImGui can't draw on:
    // the overlay then draws on this queue, and the swapchain's images are shared between the two families.
    std::vector<uint32_t> game_queue_families;
    VkQueue overlay_queue = VK_NULL_HANDLE;
    uint32_t overlay_queue_family = UINT32_MAX;
    // A GPU with a single graphics queue (RADV) leaves none to add: the overlay then shares the game's own. Vulkan wants
    // a queue used by one thread at a time, so every use of it, the game's (hooked below) and the overlay's, takes this lock.
    bool overlay_queue_is_games = false;
    std::mutex overlay_queue_lock;
    PFN_vkQueueWaitIdle queue_wait_idle = nullptr;
    PFN_vkQueueBindSparse queue_bind_sparse = nullptr;
#ifdef VK_VERSION_1_3
    PFN_vkQueueSubmit2 queue_submit2 = nullptr;
#endif

    // the render pass the overlay draws with (one per device: ImGui's pipeline is made for it)
    VkRenderPass overlay_render_pass = VK_NULL_HANDLE;
    VkFormat overlay_render_pass_format = VK_FORMAT_UNDEFINED;
};

// What the overlay needs per swapchain image: its view and framebuffer, and a command buffer, fence and semaphore
// of its own (one per image, so a semaphore is only reused once its image was presented again).
struct OverlayFrame {
    VkImageView image_view = VK_NULL_HANDLE;
    VkFramebuffer framebuffer = VK_NULL_HANDLE;
    VkCommandPool command_pool = VK_NULL_HANDLE;
    VkCommandBuffer command_buffer = VK_NULL_HANDLE;
    VkFence finished_fence = VK_NULL_HANDLE;
    VkSemaphore finished_semaphore = VK_NULL_HANDLE;
};

struct SwapchainState {
    VkSwapchainKHR swapchain = VK_NULL_HANDLE;
    DeviceDispatch* device = nullptr;
    void* native_window = nullptr;
    VkFormat format = VK_FORMAT_UNDEFINED;
    VkExtent2D extent = {0, 0};
    uint32_t min_image_count = 2;
    std::vector<VkImage> images;
    std::vector<OverlayFrame> frames;
    // the queue family the frames' command pools are for (UINT32_MAX until the first present)
    uint32_t frames_queue_family = UINT32_MAX;
    // the images may be used by the overlay's own queue (concurrent sharing, set when the swapchain was made)
    bool shared_with_overlay_queue = false;
};

// Holds the lock of the queue the overlay shares with the game when `queue` is that queue; holds nothing otherwise.
std::unique_lock<std::mutex> lockSharedQueue(DeviceDispatch* device, VkQueue queue) {
    if (device != nullptr && device->overlay_queue_is_games && queue == device->overlay_queue) return std::unique_lock<std::mutex>(device->overlay_queue_lock);
    return std::unique_lock<std::mutex>();
}

std::mutex layer_mutex;
// This program has the overlay installed (decided at its first vkCreateInstance). When false the layer only passes
// calls on: on Linux it can be loaded into a program started with GOGGLES_OVERLAY=1 that is not one of the games.
bool overlay_installed_here = false;
bool overlay_installed_known = false;
// what was already written to the overlay's log once (so a problem in every frame is written once)
bool logged_present_without_window = false;
bool logged_present_without_queue = false;
bool logged_overlay_queue_missing = false;
bool logged_overlay_queue_used = false;
std::unordered_map<void*, InstanceDispatch*> instance_of_dispatch_key;
std::unordered_map<void*, DeviceDispatch*> device_of_dispatch_key;
std::unordered_map<VkSwapchainKHR, SwapchainState*> swapchain_states;

// ImGui's Vulkan backend serves one device and one queue at a time: the one the overlay last drew for
DeviceDispatch* imgui_backend_device = nullptr;
VkQueue imgui_backend_queue = VK_NULL_HANDLE;
uint32_t imgui_backend_image_count = 0;

void* dispatchKeyOf(const void* dispatchable_handle) {
    return *static_cast<void* const*>(dispatchable_handle);
}

InstanceDispatch* instanceOf(const void* handle) {
    std::lock_guard<std::mutex> guard(layer_mutex);
    auto found = instance_of_dispatch_key.find(dispatchKeyOf(handle));
    return found == instance_of_dispatch_key.end() ? nullptr : found->second;
}

DeviceDispatch* deviceOf(const void* handle) {
    std::lock_guard<std::mutex> guard(layer_mutex);
    auto found = device_of_dispatch_key.find(dispatchKeyOf(handle));
    return found == device_of_dispatch_key.end() ? nullptr : found->second;
}

void logLine(const char* format, ...) __attribute__((format(printf, 1, 2)));
void logLine(const char* format, ...) {
    char line[512];
    va_list arguments;
    va_start(arguments, format);
    int length = std::vsnprintf(line, sizeof(line), format, arguments);
    va_end(arguments);
    // vsnprintf always ends the line with a zero, cutting a longer one short
    if (length > 0) goggles_overlay_log(line);
}

// --------------------------------------------------------------------------------------- the overlay's frames

void destroyFrames(SwapchainState* state) {
    DeviceDispatch* device = state->device;
    for (OverlayFrame& frame : state->frames) {
        if (frame.finished_fence != VK_NULL_HANDLE) {
            device->wait_for_fences(device->device, 1, &frame.finished_fence, VK_TRUE, UINT64_MAX);
            device->destroy_fence(device->device, frame.finished_fence, nullptr);
        }
        if (frame.finished_semaphore != VK_NULL_HANDLE) device->destroy_semaphore(device->device, frame.finished_semaphore, nullptr);
        if (frame.command_pool != VK_NULL_HANDLE) device->destroy_command_pool(device->device, frame.command_pool, nullptr);
        if (frame.framebuffer != VK_NULL_HANDLE) device->destroy_framebuffer(device->device, frame.framebuffer, nullptr);
        if (frame.image_view != VK_NULL_HANDLE) device->destroy_image_view(device->device, frame.image_view, nullptr);
    }
    state->frames.clear();
    state->frames_queue_family = UINT32_MAX;
}

// The device's render pass for the swapchain's format: it keeps what the game drew (load), and leaves the image
// ready to present.
bool ensureRenderPass(DeviceDispatch* device, VkFormat format) {
    if (device->overlay_render_pass != VK_NULL_HANDLE && device->overlay_render_pass_format == format) return true;
    VkAttachmentDescription attachment = {};
    attachment.format = format;
    attachment.samples = VK_SAMPLE_COUNT_1_BIT;
    attachment.loadOp = VK_ATTACHMENT_LOAD_OP_LOAD;
    attachment.storeOp = VK_ATTACHMENT_STORE_OP_STORE;
    attachment.stencilLoadOp = VK_ATTACHMENT_LOAD_OP_DONT_CARE;
    attachment.stencilStoreOp = VK_ATTACHMENT_STORE_OP_DONT_CARE;
    attachment.initialLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
    attachment.finalLayout = VK_IMAGE_LAYOUT_PRESENT_SRC_KHR;
    VkAttachmentReference color_reference = {0, VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL};
    VkSubpassDescription subpass = {};
    subpass.pipelineBindPoint = VK_PIPELINE_BIND_POINT_GRAPHICS;
    subpass.colorAttachmentCount = 1;
    subpass.pColorAttachments = &color_reference;
    VkSubpassDependency dependency = {};
    dependency.srcSubpass = VK_SUBPASS_EXTERNAL;
    dependency.dstSubpass = 0;
    dependency.srcStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dependency.dstStageMask = VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
    dependency.srcAccessMask = 0;
    dependency.dstAccessMask = VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT;
    VkRenderPassCreateInfo info = {};
    info.sType = VK_STRUCTURE_TYPE_RENDER_PASS_CREATE_INFO;
    info.attachmentCount = 1;
    info.pAttachments = &attachment;
    info.subpassCount = 1;
    info.pSubpasses = &subpass;
    info.dependencyCount = 1;
    info.pDependencies = &dependency;
    VkRenderPass render_pass = VK_NULL_HANDLE;
    if (device->create_render_pass(device->device, &info, nullptr, &render_pass) != VK_SUCCESS) return false;
    if (device->overlay_render_pass != VK_NULL_HANDLE) {
        device->device_wait_idle(device->device);
        device->destroy_render_pass(device->device, device->overlay_render_pass, nullptr);
    }
    device->overlay_render_pass = render_pass;
    device->overlay_render_pass_format = format;
    if (imgui_backend_device == device) {
        // ImGui's pipeline belongs to the old render pass: made again for the new one
        ImGui_ImplVulkan_PipelineInfo pipeline_info = {};
        pipeline_info.RenderPass = render_pass;
        pipeline_info.Subpass = 0;
        pipeline_info.MSAASamples = VK_SAMPLE_COUNT_1_BIT;
        ImGui_ImplVulkan_CreateMainPipeline(&pipeline_info);
    }
    return true;
}

bool createFrames(SwapchainState* state, uint32_t queue_family) {
    DeviceDispatch* device = state->device;
    destroyFrames(state);
    state->frames.resize(state->images.size());
    for (size_t index = 0; index < state->images.size(); index += 1) {
        OverlayFrame& frame = state->frames[index];
        VkImageViewCreateInfo view_info = {};
        view_info.sType = VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO;
        view_info.image = state->images[index];
        view_info.viewType = VK_IMAGE_VIEW_TYPE_2D;
        view_info.format = state->format;
        view_info.subresourceRange = {VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1};
        if (device->create_image_view(device->device, &view_info, nullptr, &frame.image_view) != VK_SUCCESS) return false;
        VkFramebufferCreateInfo framebuffer_info = {};
        framebuffer_info.sType = VK_STRUCTURE_TYPE_FRAMEBUFFER_CREATE_INFO;
        framebuffer_info.renderPass = device->overlay_render_pass;
        framebuffer_info.attachmentCount = 1;
        framebuffer_info.pAttachments = &frame.image_view;
        framebuffer_info.width = state->extent.width;
        framebuffer_info.height = state->extent.height;
        framebuffer_info.layers = 1;
        if (device->create_framebuffer(device->device, &framebuffer_info, nullptr, &frame.framebuffer) != VK_SUCCESS) return false;
        VkCommandPoolCreateInfo pool_info = {};
        pool_info.sType = VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO;
        pool_info.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
        pool_info.queueFamilyIndex = queue_family;
        if (device->create_command_pool(device->device, &pool_info, nullptr, &frame.command_pool) != VK_SUCCESS) return false;
        VkCommandBufferAllocateInfo buffer_info = {};
        buffer_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO;
        buffer_info.commandPool = frame.command_pool;
        buffer_info.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
        buffer_info.commandBufferCount = 1;
        if (device->allocate_command_buffers(device->device, &buffer_info, &frame.command_buffer) != VK_SUCCESS) return false;
        // a dispatchable object the layer made: it needs the loader's dispatch pointer before any call down the chain
        if (device->set_device_loader_data != nullptr) device->set_device_loader_data(device->device, frame.command_buffer);
        VkFenceCreateInfo fence_info = {};
        fence_info.sType = VK_STRUCTURE_TYPE_FENCE_CREATE_INFO;
        fence_info.flags = VK_FENCE_CREATE_SIGNALED_BIT;
        if (device->create_fence(device->device, &fence_info, nullptr, &frame.finished_fence) != VK_SUCCESS) return false;
        VkSemaphoreCreateInfo semaphore_info = {};
        semaphore_info.sType = VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO;
        if (device->create_semaphore(device->device, &semaphore_info, nullptr, &frame.finished_semaphore) != VK_SUCCESS) return false;
    }
    state->frames_queue_family = queue_family;
    return true;
}

// What ImGui's Vulkan backend reports failing (each kind once: it may fail every frame).
void logVulkanFailure(VkResult result) {
    static VkResult last_logged = VK_SUCCESS;
    if (result >= 0 || result == last_logged) return;
    last_logged = result;
    logLine("ImGui's Vulkan backend: a call failed with VkResult %d", static_cast<int>(result));
}

// ImGui's Vulkan backend loads its functions here: the next layer's (device first, then instance), except
// vkAllocateCommandBuffers, which also sets the loader's dispatch pointer on what it allocates.
VKAPI_ATTR VkResult VKAPI_CALL allocateCommandBuffersForImGui(VkDevice device, const VkCommandBufferAllocateInfo* info, VkCommandBuffer* buffers) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult result = dispatch->allocate_command_buffers(device, info, buffers);
    if (result == VK_SUCCESS && dispatch->set_device_loader_data != nullptr) {
        for (uint32_t index = 0; index < info->commandBufferCount; index += 1) dispatch->set_device_loader_data(device, buffers[index]);
    }
    return result;
}

PFN_vkVoidFunction loadFunctionForImGui(const char* function_name, void* user_data) {
    DeviceDispatch* device = static_cast<DeviceDispatch*>(user_data);
    if (std::strcmp(function_name, "vkAllocateCommandBuffers") == 0) return reinterpret_cast<PFN_vkVoidFunction>(&allocateCommandBuffersForImGui);
    // instance-level functions (the physical device's and the surfaces', used for windows of their own) only through
    // the instance: a driver may answer vkGetDeviceProcAddr for them with a function expecting its own handles
    bool instance_level = std::strncmp(function_name, "vkGetPhysicalDevice", 19) == 0 || std::strcmp(function_name, "vkDestroySurfaceKHR") == 0 ||
                          std::strcmp(function_name, "vkDestroyInstance") == 0 || std::strcmp(function_name, "vkEnumeratePhysicalDevices") == 0;
    if (instance_level) return device->instance->next_get_instance_proc_address(device->instance->instance, function_name);
    PFN_vkVoidFunction function = device->next_get_device_proc_address(device->device, function_name);
    if (function == nullptr) function = device->instance->next_get_instance_proc_address(device->instance->instance, function_name);
    return function;
}

// Starts (or moves) ImGui's Vulkan backend to `device` and `queue` for `state`'s swapchain.
bool ensureImGuiBackend(SwapchainState* state, VkQueue queue, uint32_t queue_family) {
    DeviceDispatch* device = state->device;
    uint32_t image_count = static_cast<uint32_t>(state->images.size());
    if (imgui_backend_device == device && imgui_backend_queue == queue) {
        if (imgui_backend_image_count != image_count) {
            ImGui_ImplVulkan_SetMinImageCount(state->min_image_count < 2 ? 2 : state->min_image_count);
            imgui_backend_image_count = image_count;
        }
        return true;
    }
    if (imgui_backend_device != nullptr) {
        imgui_backend_device->device_wait_idle(imgui_backend_device->device);
        ImGui_ImplVulkan_Shutdown();
        imgui_backend_device = nullptr;
    }
    uint32_t api_version = device->instance->api_version;
    if (!ImGui_ImplVulkan_LoadFunctions(api_version, &loadFunctionForImGui, device)) {
        logLine("ImGui's Vulkan functions couldn't be loaded: the overlay can't draw");
        return false;
    }
    ImGui_ImplVulkan_InitInfo info = {};
    info.ApiVersion = api_version;
    info.Instance = device->instance->instance;
    info.PhysicalDevice = device->physical_device;
    info.Device = device->device;
    info.QueueFamily = queue_family;
    info.Queue = queue;
    // one descriptor per texture: the font atlas and every item icon the Items window shows (two copies each,
    // in color and gray, about 250 in all)
    info.DescriptorPoolSize = 1024;
    info.MinImageCount = state->min_image_count < 2 ? 2 : state->min_image_count;
    info.ImageCount = image_count < info.MinImageCount ? info.MinImageCount : image_count;
    info.PipelineInfoMain.RenderPass = device->overlay_render_pass;
    info.PipelineInfoMain.Subpass = 0;
    info.PipelineInfoMain.MSAASamples = VK_SAMPLE_COUNT_1_BIT;
    info.CheckVkResultFn = &logVulkanFailure;
    if (!ImGui_ImplVulkan_Init(&info)) {
        logLine("ImGui's Vulkan backend couldn't start: the overlay can't draw");
        return false;
    }
    imgui_backend_device = device;
    imgui_backend_queue = queue;
    imgui_backend_image_count = image_count;
    return true;
}

// Draws the overlay into the image being presented. True when a submit was made that signals `*finished`.
bool drawOverlay(SwapchainState* state, VkQueue queue, uint32_t image_index, const VkPresentInfoKHR* present_info, VkSemaphore* finished) {
    DeviceDispatch* device = state->device;
    auto family_found = device->queue_family_of_queue.find(queue);
    if (family_found == device->queue_family_of_queue.end()) {
        if (!logged_present_without_queue) logLine("the game presents on a queue the overlay didn't see made: it can't draw");
        logged_present_without_queue = true;
        return false;
    }
    uint32_t present_family = family_found->second;
    VkQueue draw_queue = queue;
    uint32_t queue_family = present_family;
    // ImGui draws with a graphics pipeline: a queue without graphics (a compute queue some games present on) can't take
    // it. The overlay then draws on a graphics queue of its own, after the game's semaphores, and the present waits
    // for that.
    bool present_queue_draws = present_family < device->queue_families.size() && (device->queue_families[present_family].queueFlags & VK_QUEUE_GRAPHICS_BIT) != 0;
    if (!present_queue_draws) {
        if (device->overlay_queue == VK_NULL_HANDLE || !state->shared_with_overlay_queue) {
            if (!logged_overlay_queue_missing) {
                logged_overlay_queue_missing = true;
                logLine("the game presents on queue family %u, which can't draw, and the overlay has no graphics queue to use instead: it stays hidden", present_family);
            }
            return false;
        }
        draw_queue = device->overlay_queue;
        queue_family = device->overlay_queue_family;
        if (!logged_overlay_queue_used) {
            logged_overlay_queue_used = true;
            logLine("the game presents on queue family %u, which can't draw: the overlay draws on %s of family %u", present_family,
                    device->overlay_queue_is_games ? "the game's own graphics queue, shared with it," : "a queue of its own", queue_family);
        }
    }
    // the shared queue is the overlay's alone for the whole frame: ImGui's own uploads go through it too
    std::unique_lock<std::mutex> shared_queue_guard;
    if (!present_queue_draws) shared_queue_guard = lockSharedQueue(device, draw_queue);
    if (image_index >= state->images.size()) return false;

    if (!overlay_view_prepare(state->native_window)) return false;
    if (!ensureRenderPass(device, state->format)) return false;
    if (state->frames_queue_family != queue_family || state->frames.size() != state->images.size()) {
        if (!createFrames(state, queue_family)) {
            logLine("the overlay's frames couldn't be made for a %ux%u picture", state->extent.width, state->extent.height);
            destroyFrames(state);
            return false;
        }
    }
    if (!ensureImGuiBackend(state, draw_queue, queue_family)) return false;

    ImGui_ImplVulkan_NewFrame();
    ImDrawData* draw_data = overlay_view_make_frame(state->native_window, state->extent.width, state->extent.height);
    if (draw_data == nullptr) return false;

    OverlayFrame& frame = state->frames[image_index];
    device->wait_for_fences(device->device, 1, &frame.finished_fence, VK_TRUE, UINT64_MAX);
    device->reset_fences(device->device, 1, &frame.finished_fence);
    device->reset_command_buffer(frame.command_buffer, 0);
    VkCommandBufferBeginInfo begin_info = {};
    begin_info.sType = VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO;
    begin_info.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
    device->begin_command_buffer(frame.command_buffer, &begin_info);
    VkRenderPassBeginInfo pass_info = {};
    pass_info.sType = VK_STRUCTURE_TYPE_RENDER_PASS_BEGIN_INFO;
    pass_info.renderPass = device->overlay_render_pass;
    pass_info.framebuffer = frame.framebuffer;
    pass_info.renderArea.extent = state->extent;
    device->cmd_begin_render_pass(frame.command_buffer, &pass_info, VK_SUBPASS_CONTENTS_INLINE);
    ImGui_ImplVulkan_RenderDrawData(draw_data, frame.command_buffer);
    device->cmd_end_render_pass(frame.command_buffer);
    device->end_command_buffer(frame.command_buffer);

    std::vector<VkPipelineStageFlags> wait_stages(present_info->waitSemaphoreCount, VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT);
    VkSubmitInfo submit_info = {};
    submit_info.sType = VK_STRUCTURE_TYPE_SUBMIT_INFO;
    submit_info.waitSemaphoreCount = present_info->waitSemaphoreCount;
    submit_info.pWaitSemaphores = present_info->pWaitSemaphores;
    submit_info.pWaitDstStageMask = wait_stages.data();
    submit_info.commandBufferCount = 1;
    submit_info.pCommandBuffers = &frame.command_buffer;
    submit_info.signalSemaphoreCount = 1;
    submit_info.pSignalSemaphores = &frame.finished_semaphore;
    if (device->queue_submit(draw_queue, 1, &submit_info, frame.finished_fence) != VK_SUCCESS) {
        logLine("the overlay's drawing couldn't be submitted");
        // ImGui's frame still ends with its windows of their own (it checks that on the next frame)
        overlay_view_draw_own_windows();
        return false;
    }
    *finished = frame.finished_semaphore;
    // the windows dragged outside the game's: their own swapchains, drawn and presented on this queue
    overlay_view_draw_own_windows();
    return true;
}

// ------------------------------------------------------------------------------------------- the layer's hooks

const VkLayerInstanceCreateInfo* findInstanceLinkInfo(const VkInstanceCreateInfo* create_info, VkLayerFunction function) {
    auto* chain = static_cast<const VkLayerInstanceCreateInfo*>(create_info->pNext);
    while (chain != nullptr && !(chain->sType == VK_STRUCTURE_TYPE_LOADER_INSTANCE_CREATE_INFO && chain->function == function)) {
        chain = static_cast<const VkLayerInstanceCreateInfo*>(chain->pNext);
    }
    return chain;
}

const VkLayerDeviceCreateInfo* findDeviceLinkInfo(const VkDeviceCreateInfo* create_info, VkLayerFunction function) {
    auto* chain = static_cast<const VkLayerDeviceCreateInfo*>(create_info->pNext);
    while (chain != nullptr && !(chain->sType == VK_STRUCTURE_TYPE_LOADER_DEVICE_CREATE_INFO && chain->function == function)) {
        chain = static_cast<const VkLayerDeviceCreateInfo*>(chain->pNext);
    }
    return chain;
}

VKAPI_ATTR VkResult VKAPI_CALL hookedCreateInstance(const VkInstanceCreateInfo* create_info, const VkAllocationCallbacks* allocator, VkInstance* instance) {
    auto* link_info = const_cast<VkLayerInstanceCreateInfo*>(findInstanceLinkInfo(create_info, VK_LAYER_LINK_INFO));
    if (link_info == nullptr || link_info->u.pLayerInfo == nullptr) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkGetInstanceProcAddr next_get_instance_proc_address = link_info->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    // the next layer reads its own link from the chain
    link_info->u.pLayerInfo = link_info->u.pLayerInfo->pNext;
    auto next_create_instance = reinterpret_cast<PFN_vkCreateInstance>(next_get_instance_proc_address(VK_NULL_HANDLE, "vkCreateInstance"));
    if (next_create_instance == nullptr) return VK_ERROR_INITIALIZATION_FAILED;
    VkResult result = next_create_instance(create_info, allocator, instance);
    if (result != VK_SUCCESS) return result;

    auto* dispatch = new InstanceDispatch();
    dispatch->instance = *instance;
    if (create_info->pApplicationInfo != nullptr && create_info->pApplicationInfo->apiVersion != 0) dispatch->api_version = create_info->pApplicationInfo->apiVersion;
    dispatch->next_get_instance_proc_address = next_get_instance_proc_address;
    dispatch->destroy_instance = reinterpret_cast<PFN_vkDestroyInstance>(next_get_instance_proc_address(*instance, "vkDestroyInstance"));
    dispatch->get_queue_family_properties = reinterpret_cast<PFN_vkGetPhysicalDeviceQueueFamilyProperties>(next_get_instance_proc_address(*instance, "vkGetPhysicalDeviceQueueFamilyProperties"));
    dispatch->destroy_surface = reinterpret_cast<PFN_vkDestroySurfaceKHR>(next_get_instance_proc_address(*instance, "vkDestroySurfaceKHR"));
    {
        std::lock_guard<std::mutex> guard(layer_mutex);
        instance_of_dispatch_key[dispatchKeyOf(*instance)] = dispatch;
    }
    // the model (and its log) start with the game's Vulkan: what goes wrong from here on is written down. A program
    // without the overlay installed starts nothing.
    std::string folder = overlay_platform_overlay_folder();
    if (!overlay_installed_known) {
        overlay_installed_here = !folder.empty();
        overlay_installed_known = true;
    }
    if (overlay_installed_here && goggles_overlay_model_start(folder.c_str())) logLine("the game made a Vulkan instance (API %u.%u)", VK_API_VERSION_MAJOR(dispatch->api_version), VK_API_VERSION_MINOR(dispatch->api_version));
    return VK_SUCCESS;
}

VKAPI_ATTR void VKAPI_CALL hookedDestroyInstance(VkInstance instance, const VkAllocationCallbacks* allocator) {
    if (instance == VK_NULL_HANDLE) return;
    InstanceDispatch* dispatch = instanceOf(instance);
    if (dispatch == nullptr) return;
    {
        std::lock_guard<std::mutex> guard(layer_mutex);
        instance_of_dispatch_key.erase(dispatchKeyOf(instance));
    }
    dispatch->destroy_instance(instance, allocator);
    delete dispatch;
}

VKAPI_ATTR void VKAPI_CALL hookedDestroySurface(VkInstance instance, VkSurfaceKHR surface, const VkAllocationCallbacks* allocator) {
    overlay_platform_forget_surface(surface);
    InstanceDispatch* dispatch = instanceOf(instance);
    if (dispatch != nullptr && dispatch->destroy_surface != nullptr) dispatch->destroy_surface(instance, surface, allocator);
}

template <typename Function>
void loadDeviceFunction(DeviceDispatch* device, Function& function, const char* name) {
    function = reinterpret_cast<Function>(device->next_get_device_proc_address(device->device, name));
}

VKAPI_ATTR VkResult VKAPI_CALL hookedCreateDevice(VkPhysicalDevice physical_device, const VkDeviceCreateInfo* create_info,
                                                 const VkAllocationCallbacks* allocator, VkDevice* device) {
    InstanceDispatch* instance = instanceOf(physical_device);
    auto* link_info = const_cast<VkLayerDeviceCreateInfo*>(findDeviceLinkInfo(create_info, VK_LAYER_LINK_INFO));
    if (instance == nullptr || link_info == nullptr || link_info->u.pLayerInfo == nullptr) return VK_ERROR_INITIALIZATION_FAILED;
    PFN_vkGetInstanceProcAddr next_get_instance_proc_address = link_info->u.pLayerInfo->pfnNextGetInstanceProcAddr;
    PFN_vkGetDeviceProcAddr next_get_device_proc_address = link_info->u.pLayerInfo->pfnNextGetDeviceProcAddr;
    link_info->u.pLayerInfo = link_info->u.pLayerInfo->pNext;
    auto next_create_device = reinterpret_cast<PFN_vkCreateDevice>(next_get_instance_proc_address(instance->instance, "vkCreateDevice"));
    if (next_create_device == nullptr) return VK_ERROR_INITIALIZATION_FAILED;

    // The queue families first: the overlay may ask for one more queue (see DeviceDispatch::overlay_queue).
    uint32_t family_count = 0;
    instance->get_queue_family_properties(physical_device, &family_count, nullptr);
    std::vector<VkQueueFamilyProperties> families(family_count);
    instance->get_queue_family_properties(physical_device, &family_count, families.data());
    std::vector<VkDeviceQueueCreateInfo> queue_infos(create_info->pQueueCreateInfos, create_info->pQueueCreateInfos + create_info->queueCreateInfoCount);
    std::vector<uint32_t> game_families;
    for (const VkDeviceQueueCreateInfo& info : queue_infos) {
        if (std::find(game_families.begin(), game_families.end(), info.queueFamilyIndex) == game_families.end()) game_families.push_back(info.queueFamilyIndex);
    }
    VkDeviceCreateInfo changed_info = *create_info;
    std::vector<float> bumped_priorities;
    float extra_priority = 1.0f;
    uint32_t extra_family = UINT32_MAX;
    uint32_t extra_index = 0;
    bool share_games_queue = false;
    if (overlay_installed_here) {
        auto draws = [&](uint32_t family) { return family < families.size() && (families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT) != 0; };
        // a graphics family the game uses and has a queue to spare in: one more queue there, after the game's own
        for (VkDeviceQueueCreateInfo& info : queue_infos) {
            if (!draws(info.queueFamilyIndex) || info.flags != 0 || info.queueCount == 0 || info.queueCount >= families[info.queueFamilyIndex].queueCount) continue;
            bumped_priorities.assign(info.pQueuePriorities, info.pQueuePriorities + info.queueCount);
            bumped_priorities.push_back(extra_priority);
            extra_family = info.queueFamilyIndex;
            extra_index = info.queueCount;
            info.queueCount += 1;
            info.pQueuePriorities = bumped_priorities.data();
            break;
        }
        // otherwise a graphics family the game doesn't use at all
        if (extra_family == UINT32_MAX) {
            for (uint32_t family = 0; family < families.size(); family += 1) {
                if (!draws(family) || families[family].queueCount == 0) continue;
                if (std::find(game_families.begin(), game_families.end(), family) != game_families.end()) continue;
                VkDeviceQueueCreateInfo extra = {};
                extra.sType = VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO;
                extra.queueFamilyIndex = family;
                extra.queueCount = 1;
                extra.pQueuePriorities = &extra_priority;
                queue_infos.push_back(extra);
                extra_family = family;
                extra_index = 0;
                break;
            }
        }
        // else a GPU with one graphics queue that the game already uses (RADV): that queue, shared with the game
        if (extra_family == UINT32_MAX) {
            for (const VkDeviceQueueCreateInfo& info : queue_infos) {
                if (!draws(info.queueFamilyIndex) || info.flags != 0 || info.queueCount == 0) continue;
                extra_family = info.queueFamilyIndex;
                extra_index = 0;
                share_games_queue = true;
                break;
            }
        }
        if (extra_family != UINT32_MAX) {
            changed_info.queueCreateInfoCount = static_cast<uint32_t>(queue_infos.size());
            changed_info.pQueueCreateInfos = queue_infos.data();
        }
    }
    VkResult result = next_create_device(physical_device, &changed_info, allocator, device);
    if (result != VK_SUCCESS) return result;

    auto* dispatch = new DeviceDispatch();
    dispatch->device = *device;
    dispatch->physical_device = physical_device;
    dispatch->instance = instance;
    dispatch->next_get_device_proc_address = next_get_device_proc_address;
    if (const VkLayerDeviceCreateInfo* loader_data = findDeviceLinkInfo(create_info, VK_LOADER_DATA_CALLBACK)) {
        dispatch->set_device_loader_data = loader_data->u.pfnSetDeviceLoaderData;
    }
    dispatch->queue_families = families;
    dispatch->game_queue_families = game_families;

    loadDeviceFunction(dispatch, dispatch->destroy_device, "vkDestroyDevice");
    loadDeviceFunction(dispatch, dispatch->get_device_queue, "vkGetDeviceQueue");
    loadDeviceFunction(dispatch, dispatch->get_device_queue2, "vkGetDeviceQueue2");
    loadDeviceFunction(dispatch, dispatch->create_swapchain, "vkCreateSwapchainKHR");
    loadDeviceFunction(dispatch, dispatch->destroy_swapchain, "vkDestroySwapchainKHR");
    loadDeviceFunction(dispatch, dispatch->get_swapchain_images, "vkGetSwapchainImagesKHR");
    loadDeviceFunction(dispatch, dispatch->queue_present, "vkQueuePresentKHR");
    loadDeviceFunction(dispatch, dispatch->queue_submit, "vkQueueSubmit");
    loadDeviceFunction(dispatch, dispatch->queue_wait_idle, "vkQueueWaitIdle");
    loadDeviceFunction(dispatch, dispatch->queue_bind_sparse, "vkQueueBindSparse");
#ifdef VK_VERSION_1_3
    loadDeviceFunction(dispatch, dispatch->queue_submit2, "vkQueueSubmit2");
    if (dispatch->queue_submit2 == nullptr) loadDeviceFunction(dispatch, dispatch->queue_submit2, "vkQueueSubmit2KHR");
#endif
    loadDeviceFunction(dispatch, dispatch->device_wait_idle, "vkDeviceWaitIdle");
    loadDeviceFunction(dispatch, dispatch->create_image_view, "vkCreateImageView");
    loadDeviceFunction(dispatch, dispatch->destroy_image_view, "vkDestroyImageView");
    loadDeviceFunction(dispatch, dispatch->create_framebuffer, "vkCreateFramebuffer");
    loadDeviceFunction(dispatch, dispatch->destroy_framebuffer, "vkDestroyFramebuffer");
    loadDeviceFunction(dispatch, dispatch->create_render_pass, "vkCreateRenderPass");
    loadDeviceFunction(dispatch, dispatch->destroy_render_pass, "vkDestroyRenderPass");
    loadDeviceFunction(dispatch, dispatch->create_command_pool, "vkCreateCommandPool");
    loadDeviceFunction(dispatch, dispatch->destroy_command_pool, "vkDestroyCommandPool");
    loadDeviceFunction(dispatch, dispatch->allocate_command_buffers, "vkAllocateCommandBuffers");
    loadDeviceFunction(dispatch, dispatch->reset_command_buffer, "vkResetCommandBuffer");
    loadDeviceFunction(dispatch, dispatch->begin_command_buffer, "vkBeginCommandBuffer");
    loadDeviceFunction(dispatch, dispatch->end_command_buffer, "vkEndCommandBuffer");
    loadDeviceFunction(dispatch, dispatch->cmd_begin_render_pass, "vkCmdBeginRenderPass");
    loadDeviceFunction(dispatch, dispatch->cmd_end_render_pass, "vkCmdEndRenderPass");
    loadDeviceFunction(dispatch, dispatch->create_fence, "vkCreateFence");
    loadDeviceFunction(dispatch, dispatch->destroy_fence, "vkDestroyFence");
    loadDeviceFunction(dispatch, dispatch->wait_for_fences, "vkWaitForFences");
    loadDeviceFunction(dispatch, dispatch->reset_fences, "vkResetFences");
    loadDeviceFunction(dispatch, dispatch->create_semaphore, "vkCreateSemaphore");
    loadDeviceFunction(dispatch, dispatch->destroy_semaphore, "vkDestroySemaphore");

    if (extra_family != UINT32_MAX && dispatch->get_device_queue != nullptr) {
        dispatch->get_device_queue(*device, extra_family, extra_index, &dispatch->overlay_queue);
        if (dispatch->overlay_queue != VK_NULL_HANDLE) {
            dispatch->overlay_queue_family = extra_family;
            dispatch->overlay_queue_is_games = share_games_queue;
        }
    }

    if (overlay_installed_here) {
        // what the GPU offers and what the game took, so a game the overlay can't draw on can be understood from the log
        std::string offered;
        for (uint32_t family = 0; family < families.size(); family += 1) {
            VkQueueFlags flags = families[family].queueFlags;
            offered += " " + std::to_string(family) + ":" + ((flags & VK_QUEUE_GRAPHICS_BIT) ? "G" : "") + ((flags & VK_QUEUE_COMPUTE_BIT) ? "C" : "") +
                       ((flags & VK_QUEUE_TRANSFER_BIT) ? "T" : "") + "x" + std::to_string(families[family].queueCount);
        }
        std::string taken;
        for (uint32_t index = 0; index < create_info->queueCreateInfoCount; index += 1) {
            taken += " " + std::to_string(create_info->pQueueCreateInfos[index].queueFamilyIndex) + "x" + std::to_string(create_info->pQueueCreateInfos[index].queueCount);
        }
        logLine("device: queue families (family:flags x queues)%s; the game asked for (family x queues)%s; the overlay's own queue: %s", offered.c_str(),
                taken.c_str(), dispatch->overlay_queue == VK_NULL_HANDLE ? "none could be added"
                : dispatch->overlay_queue_is_games ? ("the game's own graphics queue, family " + std::to_string(dispatch->overlay_queue_family) + ", shared").c_str()
                                                   : ("family " + std::to_string(dispatch->overlay_queue_family)).c_str());
    }

    std::lock_guard<std::mutex> guard(layer_mutex);
    device_of_dispatch_key[dispatchKeyOf(*device)] = dispatch;
    return VK_SUCCESS;
}

VKAPI_ATTR void VKAPI_CALL hookedDestroyDevice(VkDevice device, const VkAllocationCallbacks* allocator) {
    if (device == VK_NULL_HANDLE) return;
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return;
    overlay_imgui_lock();
    if (imgui_backend_device == dispatch) {
        dispatch->device_wait_idle(device);
        ImGui_ImplVulkan_Shutdown();
        imgui_backend_device = nullptr;
        imgui_backend_queue = VK_NULL_HANDLE;
    }
    overlay_imgui_unlock();
    {
        std::lock_guard<std::mutex> guard(layer_mutex);
        for (auto entry = swapchain_states.begin(); entry != swapchain_states.end();) {
            if (entry->second->device == dispatch) {
                destroyFrames(entry->second);
                delete entry->second;
                entry = swapchain_states.erase(entry);
            } else {
                ++entry;
            }
        }
        device_of_dispatch_key.erase(dispatchKeyOf(device));
    }
    if (dispatch->overlay_render_pass != VK_NULL_HANDLE) dispatch->destroy_render_pass(device, dispatch->overlay_render_pass, nullptr);
    dispatch->destroy_device(device, allocator);
    delete dispatch;
}

void rememberQueue(VkDevice device, VkQueue queue, uint32_t queue_family) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr || queue == VK_NULL_HANDLE) return;
    std::lock_guard<std::mutex> guard(layer_mutex);
    dispatch->queue_family_of_queue[queue] = queue_family;
}

VKAPI_ATTR void VKAPI_CALL hookedGetDeviceQueue(VkDevice device, uint32_t queue_family, uint32_t queue_index, VkQueue* queue) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return;
    dispatch->get_device_queue(device, queue_family, queue_index, queue);
    rememberQueue(device, *queue, queue_family);
}

VKAPI_ATTR void VKAPI_CALL hookedGetDeviceQueue2(VkDevice device, const VkDeviceQueueInfo2* queue_info, VkQueue* queue) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr || dispatch->get_device_queue2 == nullptr) return;
    dispatch->get_device_queue2(device, queue_info, queue);
    rememberQueue(device, *queue, queue_info->queueFamilyIndex);
}

VKAPI_ATTR VkResult VKAPI_CALL hookedCreateSwapchain(VkDevice device, const VkSwapchainCreateInfoKHR* create_info,
                                                    const VkAllocationCallbacks* allocator, VkSwapchainKHR* swapchain) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return VK_ERROR_INITIALIZATION_FAILED;
    if (!overlay_installed_here) return dispatch->create_swapchain(device, create_info, allocator, swapchain);
    // the overlay draws into the swapchain's images: they must allow being drawn into (nearly every game asks for it)
    VkSwapchainCreateInfoKHR changed = *create_info;
    changed.imageUsage |= VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    // A game that made queues without graphics may present on one of them: the overlay then draws on its own graphics
    // queue, so the images are shared between the game's families and that one (concurrent sharing: no ownership
    // transfers are needed). A game whose queues all have graphics is left as it is.
    std::vector<uint32_t> shared_families;
    bool shared_with_overlay_queue = false;
    if (dispatch->overlay_queue != VK_NULL_HANDLE) {
        bool game_has_queue_without_graphics = false;
        for (uint32_t family : dispatch->game_queue_families) {
            if (family < dispatch->queue_families.size() && (dispatch->queue_families[family].queueFlags & VK_QUEUE_GRAPHICS_BIT) == 0) game_has_queue_without_graphics = true;
        }
        if (game_has_queue_without_graphics) {
            if (create_info->imageSharingMode == VK_SHARING_MODE_CONCURRENT) {
                shared_families.assign(create_info->pQueueFamilyIndices, create_info->pQueueFamilyIndices + create_info->queueFamilyIndexCount);
            } else {
                shared_families = dispatch->game_queue_families;
            }
            if (std::find(shared_families.begin(), shared_families.end(), dispatch->overlay_queue_family) == shared_families.end()) shared_families.push_back(dispatch->overlay_queue_family);
            if (shared_families.size() >= 2) {
                changed.imageSharingMode = VK_SHARING_MODE_CONCURRENT;
                changed.queueFamilyIndexCount = static_cast<uint32_t>(shared_families.size());
                changed.pQueueFamilyIndices = shared_families.data();
                shared_with_overlay_queue = true;
            }
        }
    }
    VkResult result = dispatch->create_swapchain(device, &changed, allocator, swapchain);
    if (result != VK_SUCCESS && shared_with_overlay_queue) {
        // a driver that doesn't take the shared images: the game's own sharing again, and the overlay may stay hidden
        shared_with_overlay_queue = false;
        changed.imageSharingMode = create_info->imageSharingMode;
        changed.queueFamilyIndexCount = create_info->queueFamilyIndexCount;
        changed.pQueueFamilyIndices = create_info->pQueueFamilyIndices;
        result = dispatch->create_swapchain(device, &changed, allocator, swapchain);
    }
    if (result != VK_SUCCESS) {
        // why try again unchanged: a driver that can't draw into this surface's images still lets the game run
        result = dispatch->create_swapchain(device, create_info, allocator, swapchain);
        if (result != VK_SUCCESS) return result;
        logLine("the game's swapchain doesn't allow drawing into it: the overlay stays hidden");
        return result;
    }

    auto* state = new SwapchainState();
    state->swapchain = *swapchain;
    state->device = dispatch;
    state->native_window = overlay_platform_window_of_surface(create_info->surface);
    state->format = create_info->imageFormat;
    state->extent = create_info->imageExtent;
    state->min_image_count = create_info->minImageCount;
    state->shared_with_overlay_queue = shared_with_overlay_queue;
    uint32_t image_count = 0;
    dispatch->get_swapchain_images(device, *swapchain, &image_count, nullptr);
    state->images.resize(image_count);
    dispatch->get_swapchain_images(device, *swapchain, &image_count, state->images.data());
    logLine("swapchain %ux%u, %u images, format %d, window %s, images shared with the overlay's queue: %s", state->extent.width, state->extent.height, image_count,
            static_cast<int>(state->format), state->native_window != nullptr ? "known" : "unknown (the overlay won't draw on it)",
            shared_with_overlay_queue ? "yes" : "no");
    std::lock_guard<std::mutex> guard(layer_mutex);
    swapchain_states[*swapchain] = state;
    return VK_SUCCESS;
}

VKAPI_ATTR void VKAPI_CALL hookedDestroySwapchain(VkDevice device, VkSwapchainKHR swapchain, const VkAllocationCallbacks* allocator) {
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return;
    SwapchainState* state = nullptr;
    {
        std::lock_guard<std::mutex> guard(layer_mutex);
        auto found = swapchain_states.find(swapchain);
        if (found != swapchain_states.end()) {
            state = found->second;
            swapchain_states.erase(found);
        }
    }
    if (state != nullptr) {
        overlay_imgui_lock();
        destroyFrames(state);
        overlay_imgui_unlock();
        delete state;
    }
    dispatch->destroy_swapchain(device, swapchain, allocator);
}

VKAPI_ATTR VkResult VKAPI_CALL hookedQueuePresent(VkQueue queue, const VkPresentInfoKHR* present_info) {
    DeviceDispatch* dispatch = deviceOf(queue);
    if (dispatch == nullptr) return VK_ERROR_DEVICE_LOST;
    if (!overlay_installed_here) return dispatch->queue_present(queue, present_info);
    VkPresentInfoKHR changed = *present_info;
    VkSemaphore overlay_finished = VK_NULL_HANDLE;
    SwapchainState* state = nullptr;
    if (present_info->swapchainCount > 0) {
        std::lock_guard<std::mutex> guard(layer_mutex);
        auto found = swapchain_states.find(present_info->pSwapchains[0]);
        if (found != swapchain_states.end()) state = found->second;
    }
    if (state != nullptr && state->native_window == nullptr && !logged_present_without_window) {
        logged_present_without_window = true;
        logLine("the game presents a swapchain whose window the overlay doesn't know: nothing is drawn");
    }
    // only a swapchain of a window the overlay knows (the game's own, not a helper's)
    if (state != nullptr && state->native_window != nullptr) {
        overlay_imgui_lock();
        bool drew = drawOverlay(state, queue, present_info->pImageIndices[0], present_info, &overlay_finished);
        overlay_imgui_unlock();
        if (drew) {
            changed.waitSemaphoreCount = 1;
            changed.pWaitSemaphores = &overlay_finished;
        }
    }
    std::unique_lock<std::mutex> shared_queue_guard = lockSharedQueue(dispatch, queue);
    return dispatch->queue_present(queue, &changed);
}

// The game's own uses of the queue the overlay shares with it: taken under the queue's lock (only handed to a device
// that shares its queue, see layerGetDeviceProcAddr).
VKAPI_ATTR VkResult VKAPI_CALL hookedQueueSubmit(VkQueue queue, uint32_t submit_count, const VkSubmitInfo* submits, VkFence fence) {
    DeviceDispatch* dispatch = deviceOf(queue);
    if (dispatch == nullptr) return VK_ERROR_DEVICE_LOST;
    std::unique_lock<std::mutex> shared_queue_guard = lockSharedQueue(dispatch, queue);
    return dispatch->queue_submit(queue, submit_count, submits, fence);
}

VKAPI_ATTR VkResult VKAPI_CALL hookedQueueBindSparse(VkQueue queue, uint32_t bind_count, const VkBindSparseInfo* binds, VkFence fence) {
    DeviceDispatch* dispatch = deviceOf(queue);
    if (dispatch == nullptr) return VK_ERROR_DEVICE_LOST;
    std::unique_lock<std::mutex> shared_queue_guard = lockSharedQueue(dispatch, queue);
    return dispatch->queue_bind_sparse(queue, bind_count, binds, fence);
}

VKAPI_ATTR VkResult VKAPI_CALL hookedQueueWaitIdle(VkQueue queue) {
    DeviceDispatch* dispatch = deviceOf(queue);
    if (dispatch == nullptr) return VK_ERROR_DEVICE_LOST;
    std::unique_lock<std::mutex> shared_queue_guard = lockSharedQueue(dispatch, queue);
    return dispatch->queue_wait_idle(queue);
}

#ifdef VK_VERSION_1_3
VKAPI_ATTR VkResult VKAPI_CALL hookedQueueSubmit2(VkQueue queue, uint32_t submit_count, const VkSubmitInfo2* submits, VkFence fence) {
    DeviceDispatch* dispatch = deviceOf(queue);
    if (dispatch == nullptr) return VK_ERROR_DEVICE_LOST;
    std::unique_lock<std::mutex> shared_queue_guard = lockSharedQueue(dispatch, queue);
    return dispatch->queue_submit2(queue, submit_count, submits, fence);
}
#endif

PFN_vkVoidFunction sharedQueueHook(DeviceDispatch* dispatch, const char* name) {
    if (std::strcmp(name, "vkQueueSubmit") == 0 && dispatch->queue_submit != nullptr) return reinterpret_cast<PFN_vkVoidFunction>(&hookedQueueSubmit);
    if (std::strcmp(name, "vkQueueBindSparse") == 0 && dispatch->queue_bind_sparse != nullptr) return reinterpret_cast<PFN_vkVoidFunction>(&hookedQueueBindSparse);
    if (std::strcmp(name, "vkQueueWaitIdle") == 0 && dispatch->queue_wait_idle != nullptr) return reinterpret_cast<PFN_vkVoidFunction>(&hookedQueueWaitIdle);
#ifdef VK_VERSION_1_3
    if ((std::strcmp(name, "vkQueueSubmit2") == 0 || std::strcmp(name, "vkQueueSubmit2KHR") == 0) && dispatch->queue_submit2 != nullptr) {
        return reinterpret_cast<PFN_vkVoidFunction>(&hookedQueueSubmit2);
    }
#endif
    return nullptr;
}

PFN_vkVoidFunction deviceHook(const char* name);

PFN_vkVoidFunction instanceHook(const char* name);

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL layerGetDeviceProcAddr(VkDevice device, const char* name) {
    if (PFN_vkVoidFunction hook = deviceHook(name)) return hook;
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return nullptr;
    if (dispatch->overlay_queue_is_games) {
        if (PFN_vkVoidFunction hook = sharedQueueHook(dispatch, name)) return hook;
    }
    return dispatch->next_get_device_proc_address(device, name);
}

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL layerGetInstanceProcAddr(VkInstance instance, const char* name) {
    if (PFN_vkVoidFunction hook = instanceHook(name)) return hook;
    if (PFN_vkVoidFunction hook = deviceHook(name)) return hook;
    if (instance == VK_NULL_HANDLE) return nullptr;
    if (PFN_vkVoidFunction hook = overlay_platform_instance_hook(name)) return hook;
    InstanceDispatch* dispatch = instanceOf(instance);
    if (dispatch == nullptr) return nullptr;
    return dispatch->next_get_instance_proc_address(instance, name);
}

PFN_vkVoidFunction instanceHook(const char* name) {
    struct Hook {
        const char* name;
        PFN_vkVoidFunction function;
    };
    static const Hook hooks[] = {
        {"vkGetInstanceProcAddr", reinterpret_cast<PFN_vkVoidFunction>(&layerGetInstanceProcAddr)},
        {"vkCreateInstance", reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateInstance)},
        {"vkDestroyInstance", reinterpret_cast<PFN_vkVoidFunction>(&hookedDestroyInstance)},
        {"vkCreateDevice", reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateDevice)},
        {"vkDestroySurfaceKHR", reinterpret_cast<PFN_vkVoidFunction>(&hookedDestroySurface)},
    };
    for (const Hook& hook : hooks) {
        if (std::strcmp(hook.name, name) == 0) return hook.function;
    }
    return nullptr;
}

PFN_vkVoidFunction deviceHook(const char* name) {
    struct Hook {
        const char* name;
        PFN_vkVoidFunction function;
    };
    static const Hook hooks[] = {
        {"vkGetDeviceProcAddr", reinterpret_cast<PFN_vkVoidFunction>(&layerGetDeviceProcAddr)},
        {"vkDestroyDevice", reinterpret_cast<PFN_vkVoidFunction>(&hookedDestroyDevice)},
        {"vkGetDeviceQueue", reinterpret_cast<PFN_vkVoidFunction>(&hookedGetDeviceQueue)},
        {"vkGetDeviceQueue2", reinterpret_cast<PFN_vkVoidFunction>(&hookedGetDeviceQueue2)},
        {"vkCreateSwapchainKHR", reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateSwapchain)},
        {"vkDestroySwapchainKHR", reinterpret_cast<PFN_vkVoidFunction>(&hookedDestroySwapchain)},
        {"vkQueuePresentKHR", reinterpret_cast<PFN_vkVoidFunction>(&hookedQueuePresent)},
    };
    for (const Hook& hook : hooks) {
        if (std::strcmp(hook.name, name) == 0) return hook.function;
    }
    return nullptr;
}

} // namespace

PFN_vkVoidFunction overlay_layer_next_instance_proc(VkInstance instance, const char* function_name) {
    InstanceDispatch* dispatch = instanceOf(instance);
    if (dispatch == nullptr) return nullptr;
    return dispatch->next_get_instance_proc_address(instance, function_name);
}

// The loader asks the layer which interface it speaks (version 2: it hands over its GetProcAddr functions here).
GOGGLES_LAYER_EXPORT VKAPI_ATTR VkResult VKAPI_CALL vkNegotiateLoaderLayerInterfaceVersion(VkNegotiateLayerInterface* interface_info) {
    if (interface_info == nullptr || interface_info->sType != LAYER_NEGOTIATE_INTERFACE_STRUCT) return VK_ERROR_INITIALIZATION_FAILED;
    if (interface_info->loaderLayerInterfaceVersion > 2) interface_info->loaderLayerInterfaceVersion = 2;
    interface_info->pfnGetInstanceProcAddr = &layerGetInstanceProcAddr;
    interface_info->pfnGetDeviceProcAddr = &layerGetDeviceProcAddr;
    interface_info->pfnGetPhysicalDeviceProcAddr = nullptr;
    return VK_SUCCESS;
}

// Older loaders look these up by name.
GOGGLES_LAYER_EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char* name) {
    return layerGetInstanceProcAddr(instance, name);
}

GOGGLES_LAYER_EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetDeviceProcAddr(VkDevice device, const char* name) {
    return layerGetDeviceProcAddr(device, name);
}
