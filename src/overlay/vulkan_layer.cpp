// goggles_overlay.dll's Vulkan layer: draws the overlay (overlay_view.cpp) on top of each picture the game presents.

#include <vulkan/vulkan.h>
#include <vulkan/vk_layer.h>

#include <algorithm>
#include <cmath>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#if !defined(_WIN32)
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <linux/input.h>
#include <sys/ioctl.h>
#include <unistd.h>
#endif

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

struct QueueEntry {
    VkQueue queue = VK_NULL_HANDLE;
    uint32_t family_index = UINT32_MAX;
    VkQueueFlags flags = 0;
};

struct DeviceDispatch {
    VkDevice device = VK_NULL_HANDLE;
    VkPhysicalDevice physical_device = VK_NULL_HANDLE;
    InstanceDispatch* instance = nullptr;
    PFN_vkGetDeviceProcAddr next_get_device_proc_address = nullptr;
    PFN_vkSetDeviceLoaderData set_device_loader_data = nullptr;
    std::vector<VkQueueFamilyProperties> queue_families;
    std::unordered_map<VkQueue, uint32_t> queue_family_of_queue;
    std::vector<QueueEntry> known_queues;
    std::mutex submit_mutex;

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

    VkRenderPass overlay_render_pass = VK_NULL_HANDLE;
    VkFormat overlay_render_pass_format = VK_FORMAT_UNDEFINED;
};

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
    uint32_t frames_queue_family = UINT32_MAX;
};

std::mutex layer_mutex;
bool overlay_installed_here = false;
bool overlay_installed_known = false;
bool logged_present_without_window = false;
bool logged_present_without_queue = false;
bool logged_graphics_fallback = false;
bool logged_no_graphics_queue = false;
bool logged_first_submit = false;
bool logged_sdl_poll_called = false;
bool logged_sdl_input_forwarded = false;
bool logged_evdev_status = false;

bool g_overlay_visible = false;

std::unordered_map<void*, InstanceDispatch*> instance_of_dispatch_key;
std::unordered_map<void*, DeviceDispatch*> device_of_dispatch_key;
std::unordered_map<VkSwapchainKHR, SwapchainState*> swapchain_states;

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
    if (length > 0) {
        goggles_overlay_log(line, static_cast<size_t>(length < static_cast<int>(sizeof(line)) ? length : static_cast<int>(sizeof(line)) - 1));
    }
}

float getEnvFloat(const char* name, float fallback) {
    const char* val = std::getenv(name);
    if (val == nullptr || *val == '\0') return fallback;
    char* end = nullptr;
    float parsed = std::strtof(val, &end);
    return (end != val && std::isfinite(parsed) && parsed > 0.0f) ? parsed : fallback;
}

// ----------------------------------------------------------------------- SDL + evdev input forwarding (Linux)

#if !defined(_WIN32)

struct Sdl2MouseMotionEvent {
    uint32_t type;
    uint32_t timestamp;
    uint32_t window_id;
    uint32_t which;
    uint32_t state;
    int32_t x;
    int32_t y;
    int32_t xrel;
    int32_t yrel;
};

struct Sdl3MouseMotionEvent {
    uint32_t type;
    uint32_t reserved;
    uint64_t timestamp;
    uint32_t window_id;
    uint32_t which;
    uint32_t state;
    float x;
    float y;
};

struct Sdl2MouseButtonEvent {
    uint32_t type;
    uint32_t timestamp;
    uint32_t window_id;
    uint32_t which;
    uint8_t button;
    uint8_t state;
    uint8_t clicks;
    uint8_t padding1;
    int32_t x;
    int32_t y;
};

struct Sdl3MouseButtonEvent {
    uint32_t type;
    uint32_t reserved;
    uint64_t timestamp;
    uint32_t window_id;
    uint32_t which;
    uint8_t button;
    bool down;
    uint8_t clicks;
    uint8_t padding;
    float x;
    float y;
};

struct Sdl2MouseWheelEvent {
    uint32_t type;
    uint32_t timestamp;
    uint32_t window_id;
    uint32_t which;
    int32_t x;
    int32_t y;
    uint32_t direction;
};

struct Sdl3MouseWheelEvent {
    uint32_t type;
    uint32_t reserved;
    uint64_t timestamp;
    uint32_t window_id;
    uint32_t which;
    float x;
    float y;
    uint32_t direction;
};

struct Sdl2KeyboardEvent {
    uint32_t type;
    uint32_t timestamp;
    uint32_t window_id;
    uint8_t state;
    uint8_t repeat;
    uint8_t padding2;
    uint8_t padding3;
    int32_t scancode;
    int32_t sym;
    uint16_t mod;
};

struct Sdl3KeyboardEvent {
    uint32_t type;
    uint32_t reserved;
    uint64_t timestamp;
    uint32_t window_id;
    uint32_t which;
    uint32_t scancode;
    int32_t keycode;
    uint16_t mod;
    uint16_t raw;
    bool down;
    bool repeat;
};

struct Sdl2TextInputEvent {
    uint32_t type;
    uint32_t timestamp;
    uint32_t window_id;
    char text[32];
};

struct Sdl3TextInputEvent {
    uint32_t type;
    uint32_t reserved;
    uint64_t timestamp;
    uint32_t window_id;
    const char* text;
};

union GenericSdlEvent {
    uint32_t type;
    Sdl2MouseMotionEvent m2;
    Sdl3MouseMotionEvent m3;
    Sdl2MouseButtonEvent b2;
    Sdl3MouseButtonEvent b3;
    Sdl2MouseWheelEvent w2;
    Sdl3MouseWheelEvent w3;
    Sdl2KeyboardEvent k2;
    Sdl3KeyboardEvent k3;
    Sdl2TextInputEvent t2;
    Sdl3TextInputEvent t3;
    uint8_t raw_bytes[128];
};

using PfnSdlPollEvent = int (*)(void* event);
using PfnSdlPeepEvents = int (*)(void* events, int numevents, int action, uint32_t minType, uint32_t maxType);

ImGuiKey mapScancodeToImGuiKey(uint32_t scancode) {
    switch (scancode) {
        case 4:
            return ImGuiKey_A;
        case 5:
            return ImGuiKey_B;
        case 6:
            return ImGuiKey_C;
        case 7:
            return ImGuiKey_D;
        case 8:
            return ImGuiKey_E;
        case 9:
            return ImGuiKey_F;
        case 10:
            return ImGuiKey_G;
        case 11:
            return ImGuiKey_H;
        case 12:
            return ImGuiKey_I;
        case 13:
            return ImGuiKey_J;
        case 14:
            return ImGuiKey_K;
        case 15:
            return ImGuiKey_L;
        case 16:
            return ImGuiKey_M;
        case 17:
            return ImGuiKey_N;
        case 18:
            return ImGuiKey_O;
        case 19:
            return ImGuiKey_P;
        case 20:
            return ImGuiKey_Q;
        case 21:
            return ImGuiKey_R;
        case 22:
            return ImGuiKey_S;
        case 23:
            return ImGuiKey_T;
        case 24:
            return ImGuiKey_U;
        case 25:
            return ImGuiKey_V;
        case 26:
            return ImGuiKey_W;
        case 27:
            return ImGuiKey_X;
        case 28:
            return ImGuiKey_Y;
        case 29:
            return ImGuiKey_Z;
        case 30:
            return ImGuiKey_1;
        case 31:
            return ImGuiKey_2;
        case 32:
            return ImGuiKey_3;
        case 33:
            return ImGuiKey_4;
        case 34:
            return ImGuiKey_5;
        case 35:
            return ImGuiKey_6;
        case 36:
            return ImGuiKey_7;
        case 37:
            return ImGuiKey_8;
        case 38:
            return ImGuiKey_9;
        case 39:
            return ImGuiKey_0;
        case 40:
            return ImGuiKey_Enter;
        case 41:
            return ImGuiKey_Escape;
        case 42:
            return ImGuiKey_Backspace;
        case 43:
            return ImGuiKey_Tab;
        case 44:
            return ImGuiKey_Space;
        case 73:
            return ImGuiKey_Insert;
        case 74:
            return ImGuiKey_Home;
        case 76:
            return ImGuiKey_Delete;
        case 77:
            return ImGuiKey_End;
        case 79:
            return ImGuiKey_RightArrow;
        case 80:
            return ImGuiKey_LeftArrow;
        case 81:
            return ImGuiKey_DownArrow;
        case 82:
            return ImGuiKey_UpArrow;
        case 224:
            return ImGuiKey_LeftCtrl;
        case 225:
            return ImGuiKey_LeftShift;
        case 226:
            return ImGuiKey_LeftAlt;
        case 228:
            return ImGuiKey_RightCtrl;
        case 229:
            return ImGuiKey_RightShift;
        case 230:
            return ImGuiKey_RightAlt;
        default:
            return ImGuiKey_None;
    }
}

ImGuiKey mapLinuxEvdevKeyToImGuiKey(uint16_t code) {
    switch (code) {
        case KEY_A:
            return ImGuiKey_A;
        case KEY_B:
            return ImGuiKey_B;
        case KEY_C:
            return ImGuiKey_C;
        case KEY_D:
            return ImGuiKey_D;
        case KEY_E:
            return ImGuiKey_E;
        case KEY_F:
            return ImGuiKey_F;
        case KEY_G:
            return ImGuiKey_G;
        case KEY_H:
            return ImGuiKey_H;
        case KEY_I:
            return ImGuiKey_I;
        case KEY_J:
            return ImGuiKey_J;
        case KEY_K:
            return ImGuiKey_K;
        case KEY_L:
            return ImGuiKey_L;
        case KEY_M:
            return ImGuiKey_M;
        case KEY_N:
            return ImGuiKey_N;
        case KEY_O:
            return ImGuiKey_O;
        case KEY_P:
            return ImGuiKey_P;
        case KEY_Q:
            return ImGuiKey_Q;
        case KEY_R:
            return ImGuiKey_R;
        case KEY_S:
            return ImGuiKey_S;
        case KEY_T:
            return ImGuiKey_T;
        case KEY_U:
            return ImGuiKey_U;
        case KEY_V:
            return ImGuiKey_V;
        case KEY_W:
            return ImGuiKey_W;
        case KEY_X:
            return ImGuiKey_X;
        case KEY_Y:
            return ImGuiKey_Y;
        case KEY_Z:
            return ImGuiKey_Z;
        case KEY_1:
            return ImGuiKey_1;
        case KEY_2:
            return ImGuiKey_2;
        case KEY_3:
            return ImGuiKey_3;
        case KEY_4:
            return ImGuiKey_4;
        case KEY_5:
            return ImGuiKey_5;
        case KEY_6:
            return ImGuiKey_6;
        case KEY_7:
            return ImGuiKey_7;
        case KEY_8:
            return ImGuiKey_8;
        case KEY_9:
            return ImGuiKey_9;
        case KEY_0:
            return ImGuiKey_0;
        case KEY_ENTER:
            return ImGuiKey_Enter;
        case KEY_ESC:
            return ImGuiKey_Escape;
        case KEY_BACKSPACE:
            return ImGuiKey_Backspace;
        case KEY_TAB:
            return ImGuiKey_Tab;
        case KEY_SPACE:
            return ImGuiKey_Space;
        case KEY_CAPSLOCK:
            return ImGuiKey_CapsLock;
        case KEY_INSERT:
            return ImGuiKey_Insert;
        case KEY_HOME:
            return ImGuiKey_Home;
        case KEY_DELETE:
            return ImGuiKey_Delete;
        case KEY_END:
            return ImGuiKey_End;
        case KEY_PAGEUP:
            return ImGuiKey_PageUp;
        case KEY_PAGEDOWN:
            return ImGuiKey_PageDown;
        case KEY_RIGHT:
            return ImGuiKey_RightArrow;
        case KEY_LEFT:
            return ImGuiKey_LeftArrow;
        case KEY_DOWN:
            return ImGuiKey_DownArrow;
        case KEY_UP:
            return ImGuiKey_UpArrow;
        case KEY_LEFTCTRL:
            return ImGuiKey_LeftCtrl;
        case KEY_LEFTSHIFT:
            return ImGuiKey_LeftShift;
        case KEY_LEFTALT:
            return ImGuiKey_LeftAlt;
        case KEY_RIGHTCTRL:
            return ImGuiKey_RightCtrl;
        case KEY_RIGHTSHIFT:
            return ImGuiKey_RightShift;
        case KEY_RIGHTALT:
            return ImGuiKey_RightAlt;
        case KEY_F1:
            return ImGuiKey_F1;
        case KEY_F2:
            return ImGuiKey_F2;
        case KEY_F3:
            return ImGuiKey_F3;
        case KEY_F4:
            return ImGuiKey_F4;
        case KEY_F5:
            return ImGuiKey_F5;
        case KEY_F6:
            return ImGuiKey_F6;
        case KEY_F7:
            return ImGuiKey_F7;
        case KEY_F8:
            return ImGuiKey_F8;
        case KEY_F9:
            return ImGuiKey_F9;
        case KEY_F10:
            return ImGuiKey_F10;
        case KEY_F11:
            return ImGuiKey_F11;
        case KEY_F12:
            return ImGuiKey_F12;
        default:
            return ImGuiKey_None;
    }
}

unsigned int evdevKeyToUtf8Char(uint16_t code, bool shift) {
    switch (code) {
        case KEY_A:
            return shift ? 'A' : 'a';
        case KEY_B:
            return shift ? 'B' : 'b';
        case KEY_C:
            return shift ? 'C' : 'c';
        case KEY_D:
            return shift ? 'D' : 'd';
        case KEY_E:
            return shift ? 'E' : 'e';
        case KEY_F:
            return shift ? 'F' : 'f';
        case KEY_G:
            return shift ? 'G' : 'g';
        case KEY_H:
            return shift ? 'H' : 'h';
        case KEY_I:
            return shift ? 'I' : 'i';
        case KEY_J:
            return shift ? 'J' : 'j';
        case KEY_K:
            return shift ? 'K' : 'k';
        case KEY_L:
            return shift ? 'L' : 'l';
        case KEY_M:
            return shift ? 'M' : 'm';
        case KEY_N:
            return shift ? 'N' : 'n';
        case KEY_O:
            return shift ? 'O' : 'o';
        case KEY_P:
            return shift ? 'P' : 'p';
        case KEY_Q:
            return shift ? 'Q' : 'q';
        case KEY_R:
            return shift ? 'R' : 'r';
        case KEY_S:
            return shift ? 'S' : 's';
        case KEY_T:
            return shift ? 'T' : 't';
        case KEY_U:
            return shift ? 'U' : 'u';
        case KEY_V:
            return shift ? 'V' : 'v';
        case KEY_W:
            return shift ? 'W' : 'w';
        case KEY_X:
            return shift ? 'X' : 'x';
        case KEY_Y:
            return shift ? 'Y' : 'y';
        case KEY_Z:
            return shift ? 'Z' : 'z';
        case KEY_1:
            return shift ? '!' : '1';
        case KEY_2:
            return shift ? '@' : '2';
        case KEY_3:
            return shift ? '#' : '3';
        case KEY_4:
            return shift ? '$' : '4';
        case KEY_5:
            return shift ? '%' : '5';
        case KEY_6:
            return shift ? '^' : '6';
        case KEY_7:
            return shift ? '&' : '7';
        case KEY_8:
            return shift ? '*' : '8';
        case KEY_9:
            return shift ? '(' : '9';
        case KEY_0:
            return shift ? ')' : '0';
        case KEY_SPACE:
            return ' ';
        case KEY_MINUS:
            return shift ? '_' : '-';
        case KEY_EQUAL:
            return shift ? '+' : '=';
        case KEY_LEFTBRACE:
            return shift ? '{' : '[';
        case KEY_RIGHTBRACE:
            return shift ? '}' : ']';
        case KEY_SEMICOLON:
            return shift ? ':' : ';';
        case KEY_APOSTROPHE:
            return shift ? '"' : '\'';
        case KEY_GRAVE:
            return shift ? '~' : '`';
        case KEY_BACKSLASH:
            return shift ? '|' : '\\';
        case KEY_COMMA:
            return shift ? '<' : ',';
        case KEY_DOT:
            return shift ? '>' : '.';
        case KEY_SLASH:
            return shift ? '?' : '/';
        default:
            return 0;
    }
}

bool testBit(const unsigned long* bits, unsigned int bit) {
    return (bits[bit / (8 * sizeof(unsigned long))] & (1UL << (bit % (8 * sizeof(unsigned long))))) != 0;
}

bool isUsableKeyboardOrPointer(int fd) {
    unsigned long ev_bits[(EV_MAX + 8 * sizeof(unsigned long) - 1) / (8 * sizeof(unsigned long))] = {};
    if (ioctl(fd, EVIOCGBIT(0, sizeof(ev_bits)), ev_bits) < 0) return false;

    bool has_rel = testBit(ev_bits, EV_REL);
    bool has_abs = testBit(ev_bits, EV_ABS);
    bool has_key = testBit(ev_bits, EV_KEY);

    bool is_pointer = false;
    if (has_rel) {
        unsigned long rel_bits[(REL_MAX + 8 * sizeof(unsigned long) - 1) / (8 * sizeof(unsigned long))] = {};
        if (ioctl(fd, EVIOCGBIT(EV_REL, sizeof(rel_bits)), rel_bits) >= 0) {
            if (testBit(rel_bits, REL_X) && testBit(rel_bits, REL_Y)) is_pointer = true;
        }
    }
    if (!is_pointer && has_abs) {
        unsigned long abs_bits[(ABS_MAX + 8 * sizeof(unsigned long) - 1) / (8 * sizeof(unsigned long))] = {};
        if (ioctl(fd, EVIOCGBIT(EV_ABS, sizeof(abs_bits)), abs_bits) >= 0) {
            if (testBit(abs_bits, ABS_X) && testBit(abs_bits, ABS_Y)) is_pointer = true;
        }
    }

    bool is_keyboard = false;
    if (has_key) {
        unsigned long key_bits[(KEY_MAX + 8 * sizeof(unsigned long) - 1) / (8 * sizeof(unsigned long))] = {};
        if (ioctl(fd, EVIOCGBIT(EV_KEY, sizeof(key_bits)), key_bits) >= 0) {
            int alpha_count = 0;
            for (unsigned int code = KEY_Q; code <= KEY_P; ++code) {
                if (testBit(key_bits, code)) alpha_count += 1;
            }
            for (unsigned int code = KEY_A; code <= KEY_L; ++code) {
                if (testBit(key_bits, code)) alpha_count += 1;
            }
            for (unsigned int code = KEY_Z; code <= KEY_M; ++code) {
                if (testBit(key_bits, code)) alpha_count += 1;
            }
            bool has_nav_or_enter = testBit(key_bits, KEY_ENTER) || testBit(key_bits, KEY_ESC) ||
            testBit(key_bits, KEY_BACKSPACE) || testBit(key_bits, KEY_TAB) ||
            testBit(key_bits, KEY_SPACE);
            if (alpha_count >= 3 || (alpha_count >= 1 && has_nav_or_enter)) is_keyboard = true;
        }
    }

    return is_pointer || is_keyboard;
}

struct EvdevState {
    bool initialized = false;
    std::vector<int> fds;
    float cursor_x = 0.0f;
    float cursor_y = 0.0f;
    bool cursor_inited = false;
};

EvdevState g_evdev;

void initEvdevDevices() {
    if (g_evdev.initialized) return;
    g_evdev.initialized = true;

    DIR* dir = opendir("/dev/input");
    if (dir == nullptr) {
        if (!logged_evdev_status) {
            logged_evdev_status = true;
            logLine("evdev: failed to open /dev/input");
        }
        return;
    }

    struct dirent* entry = nullptr;
    while ((entry = readdir(dir)) != nullptr) {
        if (std::strncmp(entry->d_name, "event", 5) != 0) continue;
        std::string path = std::string("/dev/input/") + entry->d_name;
        int fd = open(path.c_str(), O_RDONLY | O_NONBLOCK);
        if (fd < 0) continue;

        if (isUsableKeyboardOrPointer(fd)) {
            char name[128] = {};
            if (ioctl(fd, EVIOCGNAME(sizeof(name) - 1), name) < 0) {
                std::snprintf(name, sizeof(name), "unknown");
            }
            logLine("evdev: opened %s (%s)", path.c_str(), name);
            g_evdev.fds.push_back(fd);
        } else {
            close(fd);
        }
    }
    closedir(dir);

    if (!logged_evdev_status) {
        logged_evdev_status = true;
        logLine("evdev: opened %zu keyboard/pointer device(s)", g_evdev.fds.size());
    }
}

void pollEvdevIntoImGui(uint32_t width, uint32_t height) {
    if (!overlay_installed_here) return;
    if (ImGui::GetCurrentContext() == nullptr) return;
    initEvdevDevices();
    if (g_evdev.fds.empty()) return;

    overlay_imgui_lock();
    if (ImGui::GetCurrentContext() == nullptr) {
        overlay_imgui_unlock();
        return;
    }

    ImGuiIO& io = ImGui::GetIO();
    const float screen_w = getEnvFloat("GOGGLES_SCREEN_W", 1920.0f);
    const float screen_h = getEnvFloat("GOGGLES_SCREEN_H", 1080.0f);
    const float scale_x = getEnvFloat("GOGGLES_MOUSE_SCALE_X", 0.35f);
    const float scale_y = getEnvFloat("GOGGLES_MOUSE_SCALE_Y", 0.35f);

    static float screen_x = screen_w * 0.5f;
    static float screen_y = screen_h * 0.5f;
    static bool screen_inited = false;
    static bool shift_down = false;
    static int ev_key_log_count = 0;

    if (!screen_inited) {
        screen_x = screen_w * 0.5f;
        screen_y = screen_h * 0.5f;
        screen_inited = true;
    }

    const float target_w = io.DisplaySize.x > 1.0f ? io.DisplaySize.x : (width > 0 ? static_cast<float>(width) : screen_w);
    const float target_h = io.DisplaySize.y > 1.0f ? io.DisplaySize.y : (height > 0 ? static_cast<float>(height) : screen_h);

    if (!g_evdev.cursor_inited) {
        g_evdev.cursor_x = (screen_x / std::max(1.0f, screen_w)) * std::max(1.0f, target_w - 1.0f);
        g_evdev.cursor_y = (screen_y / std::max(1.0f, screen_h)) * std::max(1.0f, target_h - 1.0f);
        g_evdev.cursor_inited = true;
    }

    bool moved = false;
    float wheel_x = 0.0f;
    float wheel_y = 0.0f;

    for (int fd : g_evdev.fds) {
        input_event ev = {};
        while (read(fd, &ev, sizeof(ev)) == static_cast<ssize_t>(sizeof(ev))) {
            if (ev.type == EV_REL) {
                if (!g_overlay_visible) continue;
                if (ev.code == REL_X) {
                    screen_x += static_cast<float>(ev.value) * scale_x;
                    moved = true;
                } else if (ev.code == REL_Y) {
                    screen_y += static_cast<float>(ev.value) * scale_y;
                    moved = true;
                } else if (ev.code == REL_WHEEL) {
                    wheel_y += static_cast<float>(ev.value);
                } else if (ev.code == REL_HWHEEL) {
                    wheel_x += static_cast<float>(ev.value);
                }
            } else if (ev.type == EV_ABS) {
                if (!g_overlay_visible) continue;
                input_absinfo absinfo = {};
                if (ev.code == ABS_X && ioctl(fd, EVIOCGABS(ABS_X), &absinfo) == 0 && absinfo.maximum > absinfo.minimum) {
                    float norm = static_cast<float>(ev.value - absinfo.minimum) / static_cast<float>(absinfo.maximum - absinfo.minimum);
                    screen_x = norm * (screen_w > 1.0f ? (screen_w - 1.0f) : 0.0f);
                    moved = true;
                } else if (ev.code == ABS_Y && ioctl(fd, EVIOCGABS(ABS_Y), &absinfo) == 0 && absinfo.maximum > absinfo.minimum) {
                    float norm = static_cast<float>(ev.value - absinfo.minimum) / static_cast<float>(absinfo.maximum - absinfo.minimum);
                    screen_y = norm * (screen_h > 1.0f ? (screen_h - 1.0f) : 0.0f);
                    moved = true;
                }
            } else if (ev.type == EV_KEY) {
                bool down = (ev.value != 0);
                bool is_repeat = (ev.value == 2);

                if (ev.value == 1 && (ev.code == KEY_F2 || ev.code == KEY_HOME)) {
                    g_overlay_visible = !g_overlay_visible;
                    logLine("overlay toggled via key %u -> visible=%d", ev.code, g_overlay_visible ? 1 : 0);
                    continue;
                }

                if (!g_overlay_visible) continue;

                if (ev_key_log_count < 30) {
                    ev_key_log_count += 1;
                    logLine("evdev key/btn: code=%u value=%d pos=(%.1f, %.1f)", ev.code, ev.value, g_evdev.cursor_x, g_evdev.cursor_y);
                }

                if (ev.code == KEY_LEFTSHIFT || ev.code == KEY_RIGHTSHIFT) {
                    shift_down = down;
                }

                if (ev.code == BTN_LEFT) {
                    io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
                    io.AddMouseButtonEvent(0, down);
                } else if (ev.code == BTN_RIGHT) {
                    io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
                    io.AddMouseButtonEvent(1, down);
                } else if (ev.code == BTN_MIDDLE) {
                    io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
                    io.AddMouseButtonEvent(2, down);
                } else {
                    ImGuiKey key = mapLinuxEvdevKeyToImGuiKey(ev.code);
                    if (key != ImGuiKey_None) {
                        io.AddKeyEvent(key, down);
                    }
                    if (down && !is_repeat) {
                        unsigned int ch = evdevKeyToUtf8Char(ev.code, shift_down);
                        if (ch != 0) {
                            io.AddInputCharacter(ch);
                        }
                    }
                }
            }
        }
    }

    if (g_overlay_visible) {
        if (moved) {
            const float max_sx = screen_w > 1.0f ? (screen_w - 1.0f) : 0.0f;
            const float max_sy = screen_h > 1.0f ? (screen_h - 1.0f) : 0.0f;
            screen_x = std::clamp(screen_x, 0.0f, max_sx);
            screen_y = std::clamp(screen_y, 0.0f, max_sy);

            const float max_tx = target_w > 1.0f ? (target_w - 1.0f) : 0.0f;
            const float max_ty = target_h > 1.0f ? (target_h - 1.0f) : 0.0f;
            g_evdev.cursor_x = (screen_x / std::max(1.0f, screen_w)) * max_tx;
            g_evdev.cursor_y = (screen_y / std::max(1.0f, screen_h)) * max_ty;
            io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
        }
        if (wheel_x != 0.0f || wheel_y != 0.0f) {
            io.AddMouseWheelEvent(wheel_x, wheel_y);
        }
    }

    overlay_imgui_unlock();
}

bool looksLikeSdl3(const GenericSdlEvent* ev) {
    uint32_t second_word = 0;
    std::memcpy(&second_word, ev->raw_bytes + 4, sizeof(second_word));
    return second_word != 0;
}

void forwardSdlEventToImGui(const GenericSdlEvent* ev) {
    if (ev == nullptr || !overlay_installed_here) return;
    if (ImGui::GetCurrentContext() == nullptr) return;

    overlay_imgui_lock();
    if (ImGui::GetCurrentContext() == nullptr) {
        overlay_imgui_unlock();
        return;
    }
    ImGuiIO& io = ImGui::GetIO();
    bool is_sdl3 = looksLikeSdl3(ev);
    bool forwarded = false;

    if (ev->type == 0x400) {
        g_evdev.cursor_x = static_cast<float>(ev->m2.x);
        g_evdev.cursor_y = static_cast<float>(ev->m2.y);
        g_evdev.cursor_inited = true;
        io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
        forwarded = true;
    } else if (ev->type == 0x300) {
        if (is_sdl3) {
            g_evdev.cursor_x = ev->m3.x;
            g_evdev.cursor_y = ev->m3.y;
            g_evdev.cursor_inited = true;
            io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
            forwarded = true;
        } else {
            ImGuiKey key = mapScancodeToImGuiKey(static_cast<uint32_t>(ev->k2.scancode));
            if (key != ImGuiKey_None) {
                io.AddKeyEvent(key, true);
                forwarded = true;
            }
        }
    } else if (ev->type == 0x401 || ev->type == 0x402) {
        bool down = (ev->type == 0x401);
        int imgui_button = -1;
        if (ev->b2.button == 1) imgui_button = 0;
        else if (ev->b2.button == 3) imgui_button = 1;
        else if (ev->b2.button == 2) imgui_button = 2;
        if (imgui_button >= 0) {
            g_evdev.cursor_x = static_cast<float>(ev->b2.x);
            g_evdev.cursor_y = static_cast<float>(ev->b2.y);
            g_evdev.cursor_inited = true;
            io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
            io.AddMouseButtonEvent(imgui_button, down);
            forwarded = true;
        }
    } else if (ev->type == 0x301) {
        if (is_sdl3) {
            int imgui_button = -1;
            if (ev->b3.button == 1) imgui_button = 0;
            else if (ev->b3.button == 3) imgui_button = 1;
            else if (ev->b3.button == 2) imgui_button = 2;
            if (imgui_button >= 0) {
                g_evdev.cursor_x = ev->b3.x;
                g_evdev.cursor_y = ev->b3.y;
                g_evdev.cursor_inited = true;
                io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
                io.AddMouseButtonEvent(imgui_button, true);
                forwarded = true;
            }
        } else {
            ImGuiKey key = mapScancodeToImGuiKey(static_cast<uint32_t>(ev->k2.scancode));
            if (key != ImGuiKey_None) {
                io.AddKeyEvent(key, false);
                forwarded = true;
            }
        }
    } else if (ev->type == 0x302) {
        int imgui_button = -1;
        if (ev->b3.button == 1) imgui_button = 0;
        else if (ev->b3.button == 3) imgui_button = 1;
        else if (ev->b3.button == 2) imgui_button = 2;
        if (imgui_button >= 0) {
            g_evdev.cursor_x = ev->b3.x;
            g_evdev.cursor_y = ev->b3.y;
            g_evdev.cursor_inited = true;
            io.AddMousePosEvent(g_evdev.cursor_x, g_evdev.cursor_y);
            io.AddMouseButtonEvent(imgui_button, false);
            forwarded = true;
        }
    } else if (ev->type == 0x403) {
        float wx = static_cast<float>(ev->w2.x);
        float wy = static_cast<float>(ev->w2.y);
        if (ev->w2.direction == 1) {
            wx = -wx;
            wy = -wy;
        }
        io.AddMouseWheelEvent(wx, wy);
        forwarded = true;
    } else if (ev->type == 0x303) {
        if (is_sdl3) {
            float wx = ev->w3.x;
            float wy = ev->w3.y;
            if (ev->w3.direction == 1) {
                wx = -wx;
                wy = -wy;
            }
            io.AddMouseWheelEvent(wx, wy);
            forwarded = true;
        } else if (ev->t2.text[0] != '\0') {
            io.AddInputCharactersUTF8(ev->t2.text);
            forwarded = true;
        }
    } else if (ev->type == 0x200) {
        ImGuiKey key = mapScancodeToImGuiKey(ev->k3.scancode);
        if (key != ImGuiKey_None) {
            io.AddKeyEvent(key, ev->k3.down);
            forwarded = true;
        }
    } else if (ev->type == 0x201) {
        ImGuiKey key = mapScancodeToImGuiKey(ev->k3.scancode);
        if (key != ImGuiKey_None) {
            io.AddKeyEvent(key, false);
            forwarded = true;
        }
    } else if (ev->type == 0x305) {
        if (ev->t3.text != nullptr && ev->t3.text[0] != '\0') {
            io.AddInputCharactersUTF8(ev->t3.text);
            forwarded = true;
        }
    }

    if (forwarded && !logged_sdl_input_forwarded) {
        logged_sdl_input_forwarded = true;
        logLine("SDL input forwarded to ImGui (sdl3=%d, last_type=0x%x)", is_sdl3 ? 1 : 0, ev->type);
    }
    overlay_imgui_unlock();
}

#endif // !defined(_WIN32)

bool findGraphicsQueue(DeviceDispatch* device, VkQueue* out_queue, uint32_t* out_family) {
    std::lock_guard<std::mutex> guard(layer_mutex);
    for (const QueueEntry& entry : device->known_queues) {
        if (entry.queue != VK_NULL_HANDLE && (entry.flags & VK_QUEUE_GRAPHICS_BIT) != 0) {
            *out_queue = entry.queue;
            *out_family = entry.family_index;
            return true;
        }
    }
    return false;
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

void logVulkanFailure(VkResult result) {
    static VkResult last_logged = VK_SUCCESS;
    if (result >= 0 || result == last_logged) return;
    last_logged = result;
    logLine("ImGui's Vulkan backend: a call failed with VkResult %d", static_cast<int>(result));
}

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
    bool instance_level = std::strncmp(function_name, "vkGetPhysicalDevice", 19) == 0 || std::strcmp(function_name, "vkDestroySurfaceKHR") == 0 ||
    std::strcmp(function_name, "vkDestroyInstance") == 0 || std::strcmp(function_name, "vkEnumeratePhysicalDevices") == 0;
    if (instance_level) return device->instance->next_get_instance_proc_address(device->instance->instance, function_name);
    PFN_vkVoidFunction function = device->next_get_device_proc_address(device->device, function_name);
    if (function == nullptr) function = device->instance->next_get_instance_proc_address(device->instance->instance, function_name);
    return function;
}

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

bool drawOverlay(SwapchainState* state, VkQueue present_queue, uint32_t image_index, const VkPresentInfoKHR* present_info, VkSemaphore* finished) {
    if (!overlay_view_prepare(state->native_window)) return false;

    #if !defined(_WIN32)
    pollEvdevIntoImGui(state->extent.width, state->extent.height);
    if (!g_overlay_visible) return false;
    #endif

    DeviceDispatch* device = state->device;
    auto family_found = device->queue_family_of_queue.find(present_queue);
    if (family_found == device->queue_family_of_queue.end()) {
        if (!logged_present_without_queue) logLine("the game presents on a queue the overlay didn't see made: it can't draw");
        logged_present_without_queue = true;
        return false;
    }
    uint32_t present_family = family_found->second;
    VkQueueFlags present_flags = present_family < device->queue_families.size() ? device->queue_families[present_family].queueFlags : 0;
    VkQueue draw_queue = present_queue;
    uint32_t queue_family = present_family;
    if (present_family >= device->queue_families.size() || (present_flags & VK_QUEUE_GRAPHICS_BIT) == 0) {
        if (!findGraphicsQueue(device, &draw_queue, &queue_family)) {
            if (!logged_no_graphics_queue) {
                logged_no_graphics_queue = true;
                logLine("drawOverlay skip: present queue family %u lacks VK_QUEUE_GRAPHICS_BIT (flags=0x%x) and no graphics queue is known",
                        present_family, static_cast<unsigned int>(present_flags));
            }
            return false;
        }
        if (!logged_graphics_fallback) {
            logged_graphics_fallback = true;
            logLine("drawOverlay fallback: present queue family %u (flags=0x%x) -> graphics queue family %u",
                    present_family, static_cast<unsigned int>(present_flags), queue_family);
        }
    }
    if (image_index >= state->images.size()) return false;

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
    std::lock_guard<std::mutex> submit_guard(device->submit_mutex);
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
        return false;
    }
    if (!logged_first_submit) {
        logged_first_submit = true;
        logLine("drawOverlay submitted on graphics queue family %u (cmd_lists=%d)", queue_family, draw_data->CmdListsCount);
    }
    *finished = frame.finished_semaphore;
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
    std::string folder = overlay_platform_overlay_folder();
    if (!overlay_installed_known) {
        overlay_installed_here = !folder.empty();
        overlay_installed_known = true;
    }
    if (overlay_installed_here && goggles_overlay_model_start(folder.data(), folder.size())) logLine("the game made a Vulkan instance (API %u.%u)", VK_API_VERSION_MAJOR(dispatch->api_version), VK_API_VERSION_MINOR(dispatch->api_version));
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
    VkResult result = next_create_device(physical_device, create_info, allocator, device);
    if (result != VK_SUCCESS) return result;

    auto* dispatch = new DeviceDispatch();
    dispatch->device = *device;
    dispatch->physical_device = physical_device;
    dispatch->instance = instance;
    dispatch->next_get_device_proc_address = next_get_device_proc_address;
    if (const VkLayerDeviceCreateInfo* loader_data = findDeviceLinkInfo(create_info, VK_LOADER_DATA_CALLBACK)) {
        dispatch->set_device_loader_data = loader_data->u.pfnSetDeviceLoaderData;
    }
    uint32_t family_count = 0;
    instance->get_queue_family_properties(physical_device, &family_count, nullptr);
    dispatch->queue_families.resize(family_count);
    instance->get_queue_family_properties(physical_device, &family_count, dispatch->queue_families.data());

    loadDeviceFunction(dispatch, dispatch->destroy_device, "vkDestroyDevice");
    loadDeviceFunction(dispatch, dispatch->get_device_queue, "vkGetDeviceQueue");
    loadDeviceFunction(dispatch, dispatch->get_device_queue2, "vkGetDeviceQueue2");
    loadDeviceFunction(dispatch, dispatch->create_swapchain, "vkCreateSwapchainKHR");
    loadDeviceFunction(dispatch, dispatch->destroy_swapchain, "vkDestroySwapchainKHR");
    loadDeviceFunction(dispatch, dispatch->get_swapchain_images, "vkGetSwapchainImagesKHR");
    loadDeviceFunction(dispatch, dispatch->queue_present, "vkQueuePresentKHR");
    loadDeviceFunction(dispatch, dispatch->queue_submit, "vkQueueSubmit");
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
    VkQueueFlags flags = queue_family < dispatch->queue_families.size() ? dispatch->queue_families[queue_family].queueFlags : 0;
    std::lock_guard<std::mutex> guard(layer_mutex);
    dispatch->queue_family_of_queue[queue] = queue_family;
    for (QueueEntry& existing : dispatch->known_queues) {
        if (existing.queue == queue) {
            existing.family_index = queue_family;
            existing.flags = flags;
            return;
        }
    }
    dispatch->known_queues.push_back(QueueEntry{queue, queue_family, flags});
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
    VkSwapchainCreateInfoKHR changed = *create_info;
    changed.imageUsage |= VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT;
    VkResult result = dispatch->create_swapchain(device, &changed, allocator, swapchain);
    if (result != VK_SUCCESS) {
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
    uint32_t image_count = 0;
    dispatch->get_swapchain_images(device, *swapchain, &image_count, nullptr);
    state->images.resize(image_count);
    dispatch->get_swapchain_images(device, *swapchain, &image_count, state->images.data());
    logLine("swapchain %ux%u, %u images, format %d, window %s", state->extent.width, state->extent.height, image_count, static_cast<int>(state->format),
            state->native_window != nullptr ? "known" : "unknown (the overlay won't draw on it)");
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
    if (state != nullptr && state->native_window != nullptr) {
        overlay_imgui_lock();
        bool drew = drawOverlay(state, queue, present_info->pImageIndices[0], present_info, &overlay_finished);
        overlay_imgui_unlock();
        if (drew) {
            changed.waitSemaphoreCount = 1;
            changed.pWaitSemaphores = &overlay_finished;
        }
    }
    return dispatch->queue_present(queue, &changed);
}

PFN_vkVoidFunction deviceHook(const char* name);
PFN_vkVoidFunction instanceHook(const char* name);

VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL layerGetDeviceProcAddr(VkDevice device, const char* name) {
    if (PFN_vkVoidFunction hook = deviceHook(name)) return hook;
    DeviceDispatch* dispatch = deviceOf(device);
    if (dispatch == nullptr) return nullptr;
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

GOGGLES_LAYER_EXPORT VKAPI_ATTR VkResult VKAPI_CALL vkNegotiateLoaderLayerInterfaceVersion(VkNegotiateLayerInterface* interface_info) {
    if (interface_info == nullptr || interface_info->sType != LAYER_NEGOTIATE_INTERFACE_STRUCT) return VK_ERROR_INITIALIZATION_FAILED;
    if (interface_info->loaderLayerInterfaceVersion > 2) interface_info->loaderLayerInterfaceVersion = 2;
    interface_info->pfnGetInstanceProcAddr = &layerGetInstanceProcAddr;
    interface_info->pfnGetDeviceProcAddr = &layerGetDeviceProcAddr;
    interface_info->pfnGetPhysicalDeviceProcAddr = nullptr;
    return VK_SUCCESS;
}

GOGGLES_LAYER_EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetInstanceProcAddr(VkInstance instance, const char* name) {
    return layerGetInstanceProcAddr(instance, name);
}

GOGGLES_LAYER_EXPORT VKAPI_ATTR PFN_vkVoidFunction VKAPI_CALL vkGetDeviceProcAddr(VkDevice device, const char* name) {
    return layerGetDeviceProcAddr(device, name);
}

#if !defined(_WIN32)

extern "C" int SDL_PollEvent(void* event) {
    static PfnSdlPollEvent real_poll_event = nullptr;
    if (real_poll_event == nullptr) {
        real_poll_event = reinterpret_cast<PfnSdlPollEvent>(dlsym(RTLD_NEXT, "SDL_PollEvent"));
    }
    if (!logged_sdl_poll_called && overlay_installed_here) {
        logged_sdl_poll_called = true;
        logLine("SDL_PollEvent hook reached (resolved=%d)", real_poll_event != nullptr ? 1 : 0);
    }
    if (real_poll_event == nullptr) return 0;
    int polled = real_poll_event(event);
    if (polled > 0 && event != nullptr) {
        forwardSdlEventToImGui(static_cast<const GenericSdlEvent*>(event));
    }
    return polled;
}

extern "C" int SDL_PeepEvents(void* events, int numevents, int action, uint32_t minType, uint32_t maxType) {
    static PfnSdlPeepEvents real_peep_events = nullptr;
    if (real_peep_events == nullptr) {
        real_peep_events = reinterpret_cast<PfnSdlPeepEvents>(dlsym(RTLD_NEXT, "SDL_PeepEvents"));
    }
    if (!logged_sdl_poll_called && overlay_installed_here) {
        logged_sdl_poll_called = true;
        logLine("SDL_PeepEvents hook reached (resolved=%d)", real_peep_events != nullptr ? 1 : 0);
    }
    if (real_peep_events == nullptr) return 0;
    int count = real_peep_events(events, numevents, action, minType, maxType);
    if (count > 0 && events != nullptr && action == 2) {
        auto* raw_events = static_cast<const GenericSdlEvent*>(events);
        for (int index = 0; index < count; index += 1) {
            forwardSdlEventToImGui(&raw_events[index]);
        }
    }
    return count;
}

#endif // !defined(_WIN32)
