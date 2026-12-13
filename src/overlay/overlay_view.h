// The overlay's view (overlay_view.cpp): the ImGui windows drawn into the game. vulkan_layer.cpp calls these on the
// game's render thread, once per presented frame, while holding overlay_imgui_lock.

#pragma once
#include <stdint.h>

struct ImDrawData;

// Makes ImGui's context and starts the model the first time, takes the game window's input, and reads the hotkey.
// True when the overlay shows this frame (then the Vulkan backend must be ready before overlay_view_make_frame).
bool overlay_view_prepare(void* native_window);

// Builds this frame's overlay windows for a `width` x `height` picture; the draw data to render, or null.
ImDrawData* overlay_view_make_frame(void* native_window, uint32_t width, uint32_t height);

// After the frame's game picture was drawn: the overlay windows dragged outside the game window, each drawn into its
// own desktop window (only when windows of their own are on).
void overlay_view_draw_own_windows();
