// The overlay's Windows part (overlay_platform.h): the game window's input for ImGui, the show/hide hotkey, which
// window a Vulkan surface draws into, the overlay's folder and the system fonts.
//
// Input: the game window's window procedure is replaced by one that hands every message to ImGui's Win32 backend
// first (imgui_impl_win32) and keeps the mouse or keyboard messages from the game while the overlay shows and ImGui
// wants them (the pointer is over an overlay window, or a text box has the keyboard). Hidden, the game gets
// everything and ImGui nothing. Messages arrive on the game's window thread, ImGui frames are made on its render
// thread: both take overlay_imgui_lock.
//
// Hotkey: GetAsyncKeyState, read once per frame on the render thread, so it works however the game reads its keys
// (window messages or raw input), and only while the game window (or one of the overlay's own windows) is in front. The hotkey's own key messages are
// kept from the game: Longshot opens its Debug Tools menu on Home, which would open with the overlay otherwise.
//
// Windows of their own: an overlay window dragged past the game window's edge becomes a desktop window of its own
// (ImGui's "viewports", made by imgui_impl_win32 on the render thread). The Vulkan backend draws into it through a
// surface made here (createViewportSurface, through the next layer like any call the layer makes), and its messages
// are taken from the render thread's queue each frame (overlay_platform_poll_events), where the window lives.

#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#include <cstdio>
#include <atomic>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>

#include "imgui.h"
#include "backends/imgui_impl_win32.h"
#include "../../overlay_platform.h"
#include "../../overlay_model_api.h"
#include <vulkan/vulkan_win32.h>

extern IMGUI_IMPL_API LRESULT ImGui_ImplWin32_WndProcHandler(HWND hWnd, UINT msg, WPARAM wParam, LPARAM lParam);

namespace {

std::recursive_mutex imgui_mutex;
std::mutex surface_mutex;
std::unordered_map<uint64_t, HWND> window_of_surface;

HWND attached_window = nullptr;
WNDPROC game_window_procedure = nullptr;
bool overlay_visible = false;
bool imgui_wants_mouse = false;
bool imgui_wants_keyboard = false;
// per hotkey (overlay_platform.h's slots): down at the last look
bool hotkey_was_down[overlay_hotkey_slot_count] = {};
// per hotkey: its Windows key code (0 until the first frame); its key messages never reach the game. Set on the
// render thread, read on the window thread.
std::atomic<int> hotkey_virtual_keys[overlay_hotkey_slot_count] = {};

bool isOverlayHotkey(WPARAM virtual_key) {
    for (const std::atomic<int>& hotkey : hotkey_virtual_keys) {
        int known = hotkey.load(std::memory_order_relaxed);
        if (known != 0 && static_cast<int>(virtual_key) == known) return true;
    }
    return false;
}

// OverlaySettings.hotkey_names -> Windows virtual-key codes
struct NamedKey {
    const char* name;
    int virtual_key;
};
const NamedKey hotkey_codes[] = {
    {"Home", VK_HOME},   {"End", VK_END},     {"Insert", VK_INSERT}, {"Delete", VK_DELETE},
    {"Page Up", VK_PRIOR}, {"Page Down", VK_NEXT}, {"Pause", VK_PAUSE}, {"Scroll Lock", VK_SCROLL},
    {"F1", VK_F1},       {"F2", VK_F2},       {"F3", VK_F3},         {"F4", VK_F4},
    {"F5", VK_F5},       {"F6", VK_F6},       {"F7", VK_F7},         {"F8", VK_F8},
    {"F9", VK_F9},       {"F10", VK_F10},     {"F11", VK_F11},       {"F12", VK_F12},
};

bool isMouseMessage(UINT message) {
    return (message >= WM_MOUSEFIRST && message <= WM_MOUSELAST) || message == WM_MOUSEHOVER || message == WM_MOUSELEAVE;
}

bool isKeyboardMessage(UINT message) {
    return (message >= WM_KEYFIRST && message <= WM_KEYLAST) || message == WM_CHAR || message == WM_SYSCHAR;
}

LRESULT CALLBACK overlayWindowProcedure(HWND window, UINT message, WPARAM w_param, LPARAM l_param) {
    bool keep_from_game = false;
    bool is_key_message = message == WM_KEYDOWN || message == WM_KEYUP || message == WM_SYSKEYDOWN || message == WM_SYSKEYUP;
    if (is_key_message && isOverlayHotkey(w_param)) return 0;
    {
        std::lock_guard<std::recursive_mutex> guard(imgui_mutex);
        if (overlay_visible && ImGui::GetCurrentContext() != nullptr) {
            ImGui_ImplWin32_WndProcHandler(window, message, w_param, l_param);
            if (isMouseMessage(message) && imgui_wants_mouse) keep_from_game = true;
            if (isKeyboardMessage(message) && imgui_wants_keyboard) keep_from_game = true;
        }
    }
    if (keep_from_game) return 0;
    return CallWindowProcW(game_window_procedure, window, message, w_param, l_param);
}

VKAPI_ATTR VkResult VKAPI_CALL hookedCreateWin32Surface(VkInstance instance, const VkWin32SurfaceCreateInfoKHR* create_info,
                                                       const VkAllocationCallbacks* allocator, VkSurfaceKHR* surface) {
    auto next = reinterpret_cast<PFN_vkCreateWin32SurfaceKHR>(overlay_layer_next_instance_proc(instance, "vkCreateWin32SurfaceKHR"));
    if (next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
    VkResult result = next(instance, create_info, allocator, surface);
    if (result == VK_SUCCESS) {
        std::lock_guard<std::mutex> guard(surface_mutex);
        window_of_surface[reinterpret_cast<uint64_t>(*surface)] = create_info->hwnd;
    }
    return result;
}

// ImGui's Vulkan backend asks for a surface for each window of its own (Platform_CreateVkSurface).
int createViewportSurface(ImGuiViewport* viewport, ImU64 instance, const void* allocator, ImU64* surface) {
    auto vk_instance = reinterpret_cast<VkInstance>(instance);
    auto next = reinterpret_cast<PFN_vkCreateWin32SurfaceKHR>(overlay_layer_next_instance_proc(vk_instance, "vkCreateWin32SurfaceKHR"));
    if (next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
    VkWin32SurfaceCreateInfoKHR info = {};
    info.sType = VK_STRUCTURE_TYPE_WIN32_SURFACE_CREATE_INFO_KHR;
    info.hinstance = GetModuleHandleW(nullptr);
    info.hwnd = static_cast<HWND>(viewport->PlatformHandleRaw != nullptr ? viewport->PlatformHandleRaw : viewport->PlatformHandle);
    VkSurfaceKHR made = VK_NULL_HANDLE;
    VkResult result = next(vk_instance, &info, static_cast<const VkAllocationCallbacks*>(allocator), &made);
    *surface = reinterpret_cast<ImU64>(made);
    return result;
}

// The game window is drawn at the game's own resolution (overlay_view sets DisplayFramebufferScale for it); a window
// of the overlay's own is drawn pixel for pixel.
ImVec2 viewportFramebufferScale(ImGuiViewport* viewport) {
    if (viewport == ImGui::GetMainViewport()) return ImGui::GetIO().DisplayFramebufferScale;
    return ImVec2(1.0f, 1.0f);
}

std::string utf8Of(const wchar_t* text, int length) {
    int size = WideCharToMultiByte(CP_UTF8, 0, text, length, nullptr, 0, nullptr, nullptr);
    std::string converted(static_cast<size_t>(size > 0 ? size : 0), '\0');
    if (size > 0) WideCharToMultiByte(CP_UTF8, 0, text, length, converted.data(), size, nullptr, nullptr);
    return converted;
}

std::string fontsFolderFile(const char* file_name) {
    wchar_t windows_folder[MAX_PATH];
    UINT length = GetWindowsDirectoryW(windows_folder, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) return "";
    std::string path = utf8Of(windows_folder, static_cast<int>(length)) + "\\Fonts\\" + file_name;
    DWORD attributes = GetFileAttributesA(path.c_str());
    if (attributes == INVALID_FILE_ATTRIBUTES) return "";
    return path;
}

} // namespace

std::string overlay_platform_library_folder() {
    HMODULE this_library = nullptr;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                            reinterpret_cast<LPCWSTR>(&overlay_platform_library_folder), &this_library)) {
        return "";
    }
    wchar_t path[32768];
    DWORD length = GetModuleFileNameW(this_library, path, 32768);
    if (length == 0 || length >= 32768) return "";
    // the folder: everything before the last separator
    while (length > 0 && path[length - 1] != L'\\' && path[length - 1] != L'/') length -= 1;
    if (length > 0) length -= 1;
    return utf8Of(path, static_cast<int>(length));
}

std::string overlay_platform_overlay_folder() {
    // on Windows the layer is only ever loaded from the game's goggles_overlay folder (winmm.dll points the Vulkan
    // loader there), so that folder is this library's
    return overlay_platform_library_folder();
}

void overlay_platform_poll_events(void*) {
    // the game window's procedure hands every message to ImGui as it arrives. The overlay's own windows belong to
    // this (the render) thread: their messages are taken here, one window at a time so the game's own stay queued
    // for the game.
    if (ImGui::GetCurrentContext() == nullptr) return;
    ImGuiPlatformIO& platform_io = ImGui::GetPlatformIO();
    for (int index = 1; index < platform_io.Viewports.Size; index += 1) {
        HWND own_window = static_cast<HWND>(platform_io.Viewports[index]->PlatformHandle);
        if (own_window == nullptr) continue;
        MSG message;
        while (PeekMessageW(&message, own_window, 0, 0, PM_REMOVE)) {
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

bool overlay_platform_supports_own_windows() {
    return true;
}

PFN_vkVoidFunction overlay_platform_instance_hook(const char* function_name) {
    if (std::strcmp(function_name, "vkCreateWin32SurfaceKHR") == 0) return reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateWin32Surface);
    return nullptr;
}

void* overlay_platform_window_of_surface(VkSurfaceKHR surface) {
    std::lock_guard<std::mutex> guard(surface_mutex);
    auto found = window_of_surface.find(reinterpret_cast<uint64_t>(surface));
    return found == window_of_surface.end() ? nullptr : found->second;
}

void overlay_platform_forget_surface(VkSurfaceKHR surface) {
    std::lock_guard<std::mutex> guard(surface_mutex);
    window_of_surface.erase(reinterpret_cast<uint64_t>(surface));
}

void overlay_platform_attach_window(void* native_window) {
    HWND window = static_cast<HWND>(native_window);
    if (window == nullptr || window == attached_window) return;
    std::lock_guard<std::recursive_mutex> guard(imgui_mutex);
    if (attached_window != nullptr) {
        // the game made a new window: give the old one its procedure back
        if (IsWindow(attached_window)) SetWindowLongPtrW(attached_window, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(game_window_procedure));
        ImGui_ImplWin32_Shutdown();
    }
    ImGui_ImplWin32_Init(window);
    // windows of their own (see the top of this file): their surfaces, and their pixel scale
    ImGuiPlatformIO& platform_io = ImGui::GetPlatformIO();
    platform_io.Platform_CreateVkSurface = &createViewportSurface;
    platform_io.Platform_GetWindowFramebufferScale = &viewportFramebufferScale;
    attached_window = window;
    game_window_procedure = reinterpret_cast<WNDPROC>(SetWindowLongPtrW(window, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(&overlayWindowProcedure)));
}

void overlay_platform_new_frame() {
    ImGui_ImplWin32_NewFrame();
}

void overlay_platform_window_size(void* native_window, float* width, float* height) {
    RECT client = {};
    if (native_window == nullptr || !GetClientRect(static_cast<HWND>(native_window), &client)) {
        *width = 0;
        *height = 0;
        return;
    }
    *width = static_cast<float>(client.right - client.left);
    *height = static_cast<float>(client.bottom - client.top);
}

bool overlay_platform_hotkey_pressed(int hotkey_slot, const char* key_name, size_t name_length, void* native_window) {
    if (hotkey_slot < 0 || hotkey_slot >= overlay_hotkey_slot_count) return false;
    int virtual_key = 0;
    for (const NamedKey& key : hotkey_codes) {
        if (std::strlen(key.name) == name_length && std::memcmp(key.name, key_name, name_length) == 0) virtual_key = key.virtual_key;
    }
    if (virtual_key == 0) return false;
    hotkey_virtual_keys[hotkey_slot].store(virtual_key, std::memory_order_relaxed);
    HWND foreground = GetForegroundWindow();
    HWND game_window = static_cast<HWND>(native_window);
    // the game window, or a window of the game's process (one of the overlay's own windows on the desktop)
    DWORD foreground_process = 0;
    if (foreground != nullptr) GetWindowThreadProcessId(foreground, &foreground_process);
    bool game_in_front = foreground != nullptr && (foreground == game_window || IsChild(foreground, game_window) || IsChild(game_window, foreground) ||
                                                   foreground_process == GetCurrentProcessId());
    bool down = game_in_front && (GetAsyncKeyState(virtual_key) & 0x8000) != 0;
    bool pressed = down && !hotkey_was_down[hotkey_slot];
    hotkey_was_down[hotkey_slot] = down;
    return pressed;
}

void overlay_platform_set_overlay_visible(bool visible) {
    std::lock_guard<std::recursive_mutex> guard(imgui_mutex);
    overlay_visible = visible;
    if (!visible) {
        imgui_wants_mouse = false;
        imgui_wants_keyboard = false;
    }
}

std::string overlay_platform_ui_font_path() {
    return fontsFolderFile("segoeui.ttf");
}

std::string overlay_platform_symbol_font_path() {
    return fontsFolderFile("seguisym.ttf");
}

void overlay_imgui_lock() {
    imgui_mutex.lock();
}

void overlay_imgui_unlock() {
    // what ImGui wants is known after each frame; the window thread reads it with the next message
    if (ImGui::GetCurrentContext() != nullptr && overlay_visible) {
        ImGuiIO& io = ImGui::GetIO();
        imgui_wants_mouse = io.WantCaptureMouse;
        imgui_wants_keyboard = io.WantCaptureKeyboard || io.WantTextInput;
    }
    imgui_mutex.unlock();
}

bool overlay_imgui_wants_mouse() {
    return imgui_wants_mouse;
}

bool overlay_imgui_wants_keyboard() {
    return imgui_wants_keyboard;
}
