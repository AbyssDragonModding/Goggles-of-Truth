// What the overlay needs from the system it runs on, one implementation per system:
//   Windows: platform/windows/win32_input.cpp (the window's messages, GetAsyncKeyState)
//   Linux:   platform/linux/xcb_input.cpp (X11 through XCB: key and pointer grabs, pointer polling)
// src/platform/overlayinstall.zig says how the overlay is loaded on each. Everything here runs inside the game's
// process.

#pragma once
#include <stddef.h>
#include <string>
#include <vulkan/vulkan.h>

// The folder holding the overlay's library (goggles_overlay.dll, libgoggles_overlay.so), UTF-8 ("" when unknown).
std::string overlay_platform_library_folder();

// The game's goggles_overlay folder (overlay_config.toml, the log, the window layout), or "" when this program has no
// overlay installed. On Linux the layer is loaded into every Vulkan program of the user: "" means it does nothing.
std::string overlay_platform_overlay_folder();

// Instance-level Vulkan functions the platform part intercepts (the window a surface is made for), or null. They call
// on through overlay_layer_next_instance_proc (vulkan_layer.cpp).
PFN_vkVoidFunction overlay_platform_instance_hook(const char* function_name);
PFN_vkVoidFunction overlay_layer_next_instance_proc(VkInstance instance, const char* function_name);

// The game window a surface was made for (recorded by the platform's surface hook), or null.
void* overlay_platform_window_of_surface(VkSurfaceKHR surface);
void overlay_platform_forget_surface(VkSurfaceKHR surface);

// Starts taking the window's mouse and keyboard for ImGui (once per window; ImGui's context must exist).
void overlay_platform_attach_window(void* native_window);
// Once per frame, before the hotkeys are read (shown or hidden): the input that arrived since the last frame.
void overlay_platform_poll_events(void* native_window);
// Overlay windows can become windows of their own on the desktop when dragged past the game window's edge (ImGui's
// viewports): Windows yes; Linux not yet (it would need an X11 window maker for ImGui), its windows stay inside.
bool overlay_platform_supports_own_windows();
// ImGui's platform frame start: the time since the last frame and the mouse.
void overlay_platform_new_frame();
// The window's client size in pixels (0 x 0 when unknown).
void overlay_platform_window_size(void* native_window, float* width, float* height);
// The overlay's two keys: one shows and hides the Checks and Items windows, the other the Goggles of Truth bar and
// the Settings window.
enum OverlayHotkeySlot { overlay_hotkey_trackers = 0, overlay_hotkey_menu = 1, overlay_hotkey_slot_count = 2 };
// True once each time hotkey `hotkey_slot`, the key named `key_name` (OverlaySettings.hotkey_names), goes down while
// the game window is in front. Both keys are kept from the game.
bool overlay_platform_hotkey_pressed(int hotkey_slot, const char* key_name, size_t name_length, void* native_window);
// While the overlay shows, the game doesn't get the mouse and keys ImGui wants; hidden, it gets everything.
void overlay_platform_set_overlay_visible(bool visible);

// A UI font of the system and a fallback with symbols (✓, ▸), "" when there is none.
std::string overlay_platform_ui_font_path();
std::string overlay_platform_symbol_font_path();

// The lock between the input (the game's window thread on Windows) and the render thread (ImGui frames).
void overlay_imgui_lock();
void overlay_imgui_unlock();
// What ImGui wanted at the end of the last frame: the mouse (the pointer is over an overlay window) and the keyboard
// (a text box is being typed in).
bool overlay_imgui_wants_mouse();
bool overlay_imgui_wants_keyboard();
