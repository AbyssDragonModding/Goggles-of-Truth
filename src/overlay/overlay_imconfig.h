// Dear ImGui's configuration for the in-game overlay (build.zig passes IMGUI_USER_CONFIG="overlay_imconfig.h").
//
// A failed ImGui check must never close the player's game: instead of aborting (ImGui's default in debug builds),
// it is written to goggles_overlay/overlay_log.txt (overlay_view.cpp) and the overlay carries on.

#pragma once

void goggles_overlay_imgui_check_failed(const char* expression, const char* file, int line);
#define IM_ASSERT(_EXPR) ((_EXPR) ? (void)0 : goggles_overlay_imgui_check_failed(#_EXPR, __FILE__, __LINE__))
