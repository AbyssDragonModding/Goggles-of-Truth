// The Linux platform part is two window-system halves behind overlay_platform.h:
//   xcb_input.cpp      X11 (also a game running through XWayland), and the glue that picks the half per window
//   wayland_input.cpp  a native Wayland window
// This header is only what those two files share; nothing outside src/platform/linux includes it.

#pragma once
#include <stddef.h>
#include <stdint.h>

#include "imgui.h"

// ---- from xcb_input.cpp (X keysyms are also what xkbcommon hands out, so both halves share these)
ImGuiKey overlay_linux_imgui_key_of(uint32_t keysym);
unsigned int overlay_linux_character_of(uint32_t keysym);
// The keysym of an OverlaySettings.hotkey_names entry ("Home", "F9"...), 0 when unknown.
uint32_t overlay_linux_hotkey_keysym(const char* key_name, size_t name_length);

// ---- from wayland_input.cpp
// Called from the vkCreateWaylandSurfaceKHR hook. Returns a handle that stands for the game window in the rest of the
// overlay (what overlay_platform_window_of_surface hands out), or null when `surface` is null.
void* overlay_wayland_register_surface(void* wl_display, void* wl_surface);
// True when `native_window` is a handle made by overlay_wayland_register_surface.
bool overlay_wayland_owns(void* native_window);
// The surface was destroyed: the handle goes (and the input stops if it was the attached one).
void overlay_wayland_forget(void* native_window);
// Starts reading the pointer and keyboard for this window (once per window; ImGui's context must exist).
void overlay_wayland_attach(void* native_window);
// Once per frame, before the hotkeys: the events that arrived since the last frame.
void overlay_wayland_poll(bool overlay_visible);
// ImGui's mouse for this frame (position, buttons, wheel).
void overlay_wayland_new_frame();
// True once each time a key giving `keysym` went down while the game window had the keyboard focus.
bool overlay_wayland_hotkey_pressed(int hotkey_slot, uint32_t keysym);
// Whether windows dragged past the game window's edge can become windows of their own (xdg_toplevels; the
// compositor has xdg-shell version 3 or later).
bool overlay_wayland_supports_own_windows();
