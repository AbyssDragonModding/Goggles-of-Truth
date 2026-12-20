// The overlay's view (ELM, AGENTS.md): draws the model (overlay_model_api.h) as ImGui windows in the game, and turns
// clicks into messages for the model. It keeps no checklist state of its own; what it keeps is only how it shows
// things (the area filter's text, the Notes box being typed in, the icons' textures, which windows show).
//
// Windows, like the window's Checklist tab:
//   "Checks"            the seed's name and how many of its checks are done, then its checks by area: hidden until
//                       double-clicked, then green with their item; double-click an area's heading to collapse it
//   "Items"             the item tracker by section (left-click one up, right-click one back), the maps, compasses
//                       and keys by dungeon
//   "Notes"             the seed's notes (hints, barren areas...), a window of its own since 0.9.0 (it was the Items
//                       window's last section): moved, docked, shown and hidden like the others
//   "Goggles of Truth"  a small bar: the seed line, Track save, and switches for the other windows; for an
//                       Archipelago seed, the overlay's own connection to the room (overlay_archipelago.c3): its
//                       state, the server address (editable), a password box and Connect / Disconnect
//   "Overlay Settings"  which windows show, the two keys, the icon sizes (Items and Map), how see-through the windows are
//   "Map"               the game's area and dungeon maps (off by default: the Settings window's switch), each
//                       check an icon on its spot for its original item, with a checkmark once done; pick a map, or
//                       let it follow the check marked done last; double-click an icon to mark its check
//   "Archipelago"       an Archipelago seed's server log (written by whichever is joined to the room: the randomizer
//                       window or the overlay itself): chat, items found and sent, players joining and leaving,
//                       errors, each kind in its colour; its switches hide kinds of lines
//
// The look (applyZeldaStyle): dark green-black backgrounds, Hyrule green for buttons, headers and title bars, gold
// (the Triforce's) for what is active or ticked, rounded corners and roomy padding; text stays light on dark.
// Two keys: one (Home unless changed) shows and hides Checks, Items and Notes, the other (F9 unless changed; never Insert or Esc, which open Longshot's menu) the bar and
// Settings, so the trackers can stay on screen without the bar.
//
// The windows can be docked into each other and to the game's edges (ImGui's docking: drag a window's title onto
// another, or to an edge), and undocked again by dragging their tab or bar away. On Windows a window dragged past the
// game window's edge becomes a desktop window of its own (ImGui's viewports; the Settings window can switch that off).
// Where they are and how they are docked is kept in goggles_overlay/overlay_layout.ini next to the overlay.

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstddef>
#include <cstdio>
#include <cstring>
#include <string>
#include <unordered_map>
#include <vector>

#include "imgui.h"
#include "imgui_internal.h"
#include "overlay_model_api.h"
#include "overlay_platform.h"
#include "overlay_view.h"

// the same layout as the C3 side (overlay_library.c3 checks it too)
static_assert(sizeof(GogglesOverlaySettings) == 40 && offsetof(GogglesOverlaySettings, menu_hotkey_index) == 16 &&
                  offsetof(GogglesOverlaySettings, window_opacity) == 28 && offsetof(GogglesOverlaySettings, windows_leave_game) == 3 &&
                  offsetof(GogglesOverlaySettings, show_notes_window) == 4 && offsetof(GogglesOverlaySettings, map_icon_scale) == 32,
              "GogglesOverlaySettings must match overlay_library.c3's Settings");
static_assert(sizeof(GogglesOverlayTrackerEntry) == 56 && offsetof(GogglesOverlayTrackerEntry, group) == 28 &&
                  offsetof(GogglesOverlayTrackerEntry, dungeon_rank) == 48,
              "GogglesOverlayTrackerEntry must match overlay_library.c3's TrackerEntry");
static_assert(sizeof(GogglesOverlayCheck) == 32 && offsetof(GogglesOverlayCheck, done) == 16 && offsetof(GogglesOverlayCheck, hidden) == 17 &&
                  offsetof(GogglesOverlayCheck, owner_name) == 24,
              "GogglesOverlayCheck must match overlay_library.c3's Check");
static_assert(sizeof(GogglesOverlayArea) == 40 && offsetof(GogglesOverlayArea, hidden) == 33 && sizeof(GogglesOverlayArchipelago) == 32,
              "GogglesOverlayArea and GogglesOverlayArchipelago must match overlay_library.c3's Area and ArchipelagoClientView");
static_assert(offsetof(GogglesOverlaySettings, show_map_window) == 5 && sizeof(GogglesOverlayMapSpot) == 24 &&
                  offsetof(GogglesOverlayMapSpot, icon) == 8 && offsetof(GogglesOverlayMapSpot, done) == 12 &&
                  offsetof(GogglesOverlayMapSpot, hidden) == 13 && offsetof(GogglesOverlayMapSpot, check_index) == 16,
              "GogglesOverlayMapSpot and show_map_window must match overlay_library.c3's MapSpot and Settings");
static_assert(sizeof(GogglesOverlayMapPlayer) == 16 && offsetof(GogglesOverlayMapPlayer, x) == 4 && offsetof(GogglesOverlayMapPlayer, facing) == 12,
              "GogglesOverlayMapPlayer must match overlay_library.c3's MapPlayer");

namespace {

bool context_made = false;
bool model_ready = false;
// the Checks, Items and Notes windows (the trackers' key)
bool trackers_visible = false;
// the Goggles of Truth bar and the Settings window (the menu's key)
bool menu_visible = false;
bool settings_window_open = false;
float font_size_made_for = 0.0f;
char area_filter[128] = "";
std::string notes_being_typed;
bool notes_box_active = false;
// item icons by "<name>|<gray>", made once (the texture data lives as long as the game)
std::unordered_map<std::string, ImTextureData*> icon_textures;
// the Map window's picture: one map's at a time (a 1024-pixel map is 3 MB); the ones before wait in
// retiring_map_textures until the Vulkan backend has let them go, then are freed
ImTextureData* map_texture = nullptr;
size_t map_texture_index = SIZE_MAX;
std::vector<ImTextureData*> retiring_map_textures;
// The Map window's zoom and where it looks: only how the view shows the picture (not the model's), back to the whole
// map when another map is shown. `map_view_center` is the picture point (0..1) in the middle of the frame.
constexpr float MAP_MIN_ZOOM = 1.0f;
constexpr float MAP_MAX_ZOOM = 8.0f;
float map_zoom = 1.0f;
ImVec2 map_view_center(0.5f, 0.5f);
size_t map_view_of_map = SIZE_MAX;
// Following Link, the map moves only when he gets this far from the frame's middle (a share of the frame's shorter
// side): he walks about the middle without the map sliding under him at every step.
constexpr float MAP_FOLLOW_RADIUS = 0.2f;
// the player moved the map by hand: with Follow on Link it stops staying on him until another map shows, Follow is
// picked again, or a double-click shows the whole map
bool map_view_moved_by_hand = false;
// the map shown changed: following Link, it starts centred on him
bool map_view_needs_link = true;
const char* const MAP_FOLLOW_NAMES[] = {"Link", "Last check", "Nothing"};
// goggles_overlay/overlay_layout.ini: ImGui keeps the pointer, so the text lives as long as the game
std::string layout_file_path;
// windows of their own were allowed in the last frame (ImGui's viewports)
bool own_windows_were_enabled = false;
// Seconds after the overlay's first frame before windows of their own are made. A window left outside the game window
// (the layout keeps it there) was made again in the game's first frames, and a few seconds later Longshot crashed
// inside the graphics driver, on a thread of its own, while it was still starting (the Archipelago window, with a
// multiworld seed). Every step of making and drawing the window had finished by then; made later, as when a window is
// dragged out while playing, it never crashed. Until then those windows wait (outside the picture, unseen).
// The wait is counted on the wall clock from the first frame the overlay made, not with ImGui::GetTime(): ImGui's
// Win32 backend counts its first frame's time from when it was set up, at the game's first present. An overlay hidden
// at the start (shown later with its key) or a game that loads a long while between its first presents got a first
// frame "older" than 15 s, and the windows of their own were made at once, on ImGui's very first frames.
constexpr double OWN_WINDOWS_START_DELAY_SECONDS = 15.0;
// when the overlay made its first frame (own_windows_wait_started: it has)
std::chrono::steady_clock::time_point first_frame_time;
bool own_windows_wait_started = false;
// the style's colors (applyZeldaStyle) before the Settings window's opacity is applied
ImVec4 base_colors[ImGuiCol_COUNT];

// Triforce gold, Hyrule green and the light text of the style (applyZeldaStyle); every text colour here keeps a
// contrast of 7:1 or more on the windows' near-black background
const ImVec4 heading_color(0.96f, 0.80f, 0.36f, 1.0f);
const ImVec4 done_color(0.50f, 0.88f, 0.52f, 1.0f);
const ImVec4 muted_color(0.72f, 0.75f, 0.70f, 1.0f);
// another player's item in an Archipelago seed, and the log's colours
const ImVec4 other_player_color(0.58f, 0.80f, 1.00f, 1.0f);
const ImVec4 error_color(1.00f, 0.52f, 0.48f, 1.0f);
const ImVec4 hint_color(0.82f, 0.72f, 1.00f, 1.0f);
const ImVec4 server_color(0.62f, 0.84f, 0.82f, 1.0f);

// RGBA from 0..255 values (the palette below reads easier that way)
constexpr ImVec4 rgba(int red, int green, int blue, float alpha = 1.0f) {
    return ImVec4(red / 255.0f, green / 255.0f, blue / 255.0f, alpha);
}

// The overlay's look: a modern dark style in the game's colours. Backgrounds are near-black with a green cast, the
// frames and buttons Hyrule green, and gold marks what is active, ticked or dragged. Rounded corners and roomier
// padding than ImGui's own; the sizes are pixels at the 18 px font (the font grows with the game window).
void applyZeldaStyle() {
    ImGui::StyleColorsDark();
    ImGuiStyle& style = ImGui::GetStyle();
    style.WindowPadding = ImVec2(14.0f, 12.0f);
    style.FramePadding = ImVec2(10.0f, 6.0f);
    style.CellPadding = ImVec2(8.0f, 5.0f);
    style.ItemSpacing = ImVec2(10.0f, 8.0f);
    style.ItemInnerSpacing = ImVec2(8.0f, 6.0f);
    style.IndentSpacing = 20.0f;
    style.ScrollbarSize = 14.0f;
    style.GrabMinSize = 12.0f;
    style.WindowRounding = 10.0f;
    style.ChildRounding = 8.0f;
    style.FrameRounding = 6.0f;
    style.PopupRounding = 8.0f;
    style.ScrollbarRounding = 10.0f;
    style.GrabRounding = 6.0f;
    style.TabRounding = 6.0f;
    style.WindowBorderSize = 1.0f;
    style.ChildBorderSize = 1.0f;
    style.PopupBorderSize = 1.0f;
    style.FrameBorderSize = 0.0f;
    style.TabBorderSize = 0.0f;
    style.TabBarOverlineSize = 2.0f;
    style.SeparatorTextBorderSize = 2.0f;
    style.WindowTitleAlign = ImVec2(0.5f, 0.5f);
    style.WindowMenuButtonPosition = ImGuiDir_None;
    style.DockingSeparatorSize = 3.0f;

    const ImVec4 gold = rgba(232, 188, 72);
    const ImVec4 bright_gold = rgba(250, 210, 92);
    const ImVec4 hyrule_green = rgba(38, 104, 58);
    const ImVec4 light_green = rgba(56, 136, 76);
    const ImVec4 deep_green = rgba(24, 66, 38);
    ImVec4* colors = style.Colors;
    colors[ImGuiCol_Text] = rgba(240, 238, 226);
    colors[ImGuiCol_TextDisabled] = rgba(140, 146, 134);
    colors[ImGuiCol_WindowBg] = rgba(14, 20, 16, 0.94f);
    colors[ImGuiCol_ChildBg] = rgba(20, 28, 22, 0.55f);
    colors[ImGuiCol_PopupBg] = rgba(16, 23, 18, 0.97f);
    colors[ImGuiCol_Border] = rgba(232, 188, 72, 0.28f);
    colors[ImGuiCol_BorderShadow] = rgba(0, 0, 0, 0.0f);
    colors[ImGuiCol_FrameBg] = rgba(30, 42, 33);
    colors[ImGuiCol_FrameBgHovered] = rgba(40, 62, 45);
    colors[ImGuiCol_FrameBgActive] = rgba(48, 78, 55);
    colors[ImGuiCol_TitleBg] = rgba(16, 30, 20);
    colors[ImGuiCol_TitleBgActive] = deep_green;
    colors[ImGuiCol_TitleBgCollapsed] = rgba(16, 30, 20, 0.75f);
    colors[ImGuiCol_MenuBarBg] = rgba(20, 30, 23);
    colors[ImGuiCol_ScrollbarBg] = rgba(10, 14, 11, 0.5f);
    colors[ImGuiCol_ScrollbarGrab] = rgba(56, 82, 61);
    colors[ImGuiCol_ScrollbarGrabHovered] = rgba(74, 108, 80);
    colors[ImGuiCol_ScrollbarGrabActive] = gold;
    colors[ImGuiCol_CheckMark] = bright_gold;
    colors[ImGuiCol_CheckboxSelectedBg] = rgba(30, 42, 33);
    colors[ImGuiCol_SliderGrab] = gold;
    colors[ImGuiCol_SliderGrabActive] = bright_gold;
    colors[ImGuiCol_Button] = hyrule_green;
    colors[ImGuiCol_ButtonHovered] = light_green;
    colors[ImGuiCol_ButtonActive] = rgba(176, 140, 44);
    colors[ImGuiCol_Header] = rgba(38, 104, 58, 0.55f);
    colors[ImGuiCol_HeaderHovered] = rgba(56, 136, 76, 0.80f);
    colors[ImGuiCol_HeaderActive] = rgba(66, 152, 86);
    colors[ImGuiCol_Separator] = rgba(232, 188, 72, 0.30f);
    colors[ImGuiCol_SeparatorHovered] = rgba(232, 188, 72, 0.65f);
    colors[ImGuiCol_SeparatorActive] = gold;
    colors[ImGuiCol_ResizeGrip] = rgba(232, 188, 72, 0.20f);
    colors[ImGuiCol_ResizeGripHovered] = rgba(232, 188, 72, 0.60f);
    colors[ImGuiCol_ResizeGripActive] = gold;
    colors[ImGuiCol_InputTextCursor] = bright_gold;
    colors[ImGuiCol_Tab] = rgba(22, 44, 28);
    colors[ImGuiCol_TabHovered] = light_green;
    colors[ImGuiCol_TabSelected] = hyrule_green;
    colors[ImGuiCol_TabSelectedOverline] = gold;
    colors[ImGuiCol_TabDimmed] = rgba(18, 30, 22);
    colors[ImGuiCol_TabDimmedSelected] = deep_green;
    colors[ImGuiCol_TabDimmedSelectedOverline] = rgba(232, 188, 72, 0.45f);
    colors[ImGuiCol_DockingPreview] = rgba(232, 188, 72, 0.55f);
    colors[ImGuiCol_DockingEmptyBg] = rgba(0, 0, 0, 0.0f);
    colors[ImGuiCol_PlotHistogram] = gold;
    colors[ImGuiCol_PlotHistogramHovered] = bright_gold;
    colors[ImGuiCol_TableHeaderBg] = rgba(24, 46, 30);
    colors[ImGuiCol_TableBorderStrong] = rgba(232, 188, 72, 0.30f);
    colors[ImGuiCol_TableBorderLight] = rgba(232, 188, 72, 0.12f);
    colors[ImGuiCol_TableRowBg] = rgba(0, 0, 0, 0.0f);
    colors[ImGuiCol_TableRowBgAlt] = rgba(255, 255, 255, 0.035f);
    colors[ImGuiCol_TextLink] = other_player_color;
    colors[ImGuiCol_TextSelectedBg] = rgba(232, 188, 72, 0.35f);
    colors[ImGuiCol_DragDropTarget] = bright_gold;
    colors[ImGuiCol_NavCursor] = gold;
    colors[ImGuiCol_NavWindowingHighlight] = rgba(250, 210, 92, 0.70f);
    colors[ImGuiCol_NavWindowingDimBg] = rgba(0, 0, 0, 0.45f);
    colors[ImGuiCol_ModalWindowDimBg] = rgba(0, 0, 0, 0.50f);
}

std::string stringOf(const char* text) {
    return std::string(text);
}

void wrappedTextOf(const char* text, const ImVec4& color) {
    ImGui::PushStyleColor(ImGuiCol_Text, color);
    ImGui::PushTextWrapPos(0.0f);
    ImGui::TextUnformatted(text);
    ImGui::PopTextWrapPos();
    ImGui::PopStyleColor();
}

bool containsIgnoringCase(const std::string& text, const char* part) {
    if (part[0] == '\0') return true;
    std::string lower_text = text;
    std::string lower_part = part;
    std::transform(lower_text.begin(), lower_text.end(), lower_text.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    std::transform(lower_part.begin(), lower_part.end(), lower_part.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
    return lower_text.find(lower_part) != std::string::npos;
}

void logViewLine(const std::string& line) {
    goggles_overlay_log(line.c_str());
}

// The first time: ImGui's context, its look, docking, and the system's fonts (Segoe UI, with Segoe UI Symbol for
// ✓ ▸ ▾ →).
void makeContext(const std::string& overlay_folder) {
    IMGUI_CHECKVERSION();
    ImGui::CreateContext();
    ImGuiIO& io = ImGui::GetIO();
    // where the windows are and how they are docked, kept next to the overlay (not in the game's own folder)
    // "/" works on Windows as well
    layout_file_path = overlay_folder.empty() ? std::string() : overlay_folder + "/overlay_layout.ini";
    io.IniFilename = layout_file_path.empty() ? nullptr : layout_file_path.c_str();
    io.LogFilename = nullptr;
    io.ConfigFlags |= ImGuiConfigFlags_DockingEnable;
    // the game may hide its pointer: ImGui draws its own while the overlay shows, and leaves the system's alone
    io.ConfigFlags |= ImGuiConfigFlags_NoMouseCursorChange;
    applyZeldaStyle();
    ImGuiStyle& style = ImGui::GetStyle();
    for (int color = 0; color < ImGuiCol_COUNT; color += 1) base_colors[color] = style.Colors[color];
    std::string ui_font = overlay_platform_ui_font_path();
    if (!ui_font.empty()) {
        io.Fonts->AddFontFromFileTTF(ui_font.c_str(), 18.0f);
        std::string symbol_font = overlay_platform_symbol_font_path();
        if (!symbol_font.empty()) {
            ImFontConfig merge;
            merge.MergeMode = true;
            io.Fonts->AddFontFromFileTTF(symbol_font.c_str(), 18.0f, &merge);
        }
    } else {
        io.Fonts->AddFontDefault();
    }
    context_made = true;
}

// The Settings window's opacity on the windows' backgrounds and title bars (the text stays solid).
void applyWindowOpacity(float opacity) {
    ImGuiStyle& style = ImGui::GetStyle();
    const ImGuiCol see_through[] = {ImGuiCol_WindowBg, ImGuiCol_ChildBg, ImGuiCol_TitleBg, ImGuiCol_TitleBgActive, ImGuiCol_TitleBgCollapsed,
                                    ImGuiCol_MenuBarBg, ImGuiCol_DockingEmptyBg, ImGuiCol_Header};
    for (ImGuiCol color : see_through) {
        style.Colors[color] = base_colors[color];
        style.Colors[color].w = base_colors[color].w * opacity;
    }
    // the style's window background is a little see-through to begin with: 100% means solid
    style.Colors[ImGuiCol_WindowBg].w = opacity;
}

// The texture of item icon `name` (gray copy or not), or null when the randomizer has no such file.
ImTextureData* iconTexture(const char* name, bool gray) {
    if (name[0] == '\0') return nullptr;
    std::string key = stringOf(name) + (gray ? "|gray" : "|color");
    auto found = icon_textures.find(key);
    if (found != icon_textures.end()) return found->second;
    const uint8_t* pixels = nullptr;
    uint32_t width = 0;
    uint32_t height = 0;
    ImTextureData* texture = nullptr;
    if (goggles_overlay_icon_pixels(name, gray, &pixels, &width, &height)) {
        texture = IM_NEW(ImTextureData)();
        texture->Create(ImTextureFormat_RGBA32, static_cast<int>(width), static_cast<int>(height));
        std::memcpy(texture->GetPixels(), pixels, static_cast<size_t>(width) * height * 4);
        // the Vulkan backend makes it on the next frame it renders
        ImGui::RegisterUserTexture(texture);
    }
    icon_textures[key] = texture;
    return texture;
}

// A key's name for texts ("Home").
std::string hotkeyName(size_t hotkey_index) {
    return stringOf(goggles_overlay_hotkey_name(hotkey_index));
}

// Where a window first shows, `offset` from the game window's top-left. With windows of their own on, ImGui places
// windows in desktop coordinates, so the game window's own place is added.
ImVec2 inGameWindow(ImVec2 offset) {
    ImVec2 game_window_corner = ImGui::GetMainViewport()->Pos;
    return ImVec2(game_window_corner.x + offset.x, game_window_corner.y + offset.y);
}

// Closes the overlay's desktop windows (ImGui makes them again when they are needed). Not ImGui's
// DestroyPlatformWindows: that also drops the game window's own entry (the main viewport's), and the next frame with
// windows of their own crashed reading it (hiding and showing the overlay crashed the game).
void closeOwnDesktopWindows() {
    ImGuiContext& context = *ImGui::GetCurrentContext();
    for (int index = 1; index < context.Viewports.Size; index += 1) ImGui::DestroyPlatformWindow(context.Viewports[index]);
}

// ImGui undocks a window docked to the game's edge only when its tab is dragged: a drag on the empty rest of its bar
// (where a floating window has its title) tries to move the whole game-sized dock space, which can't move, so nothing
// happened. Here that drag undocks the window's dock node as the tab would. Called right after Begin.
void undockWhenBarIsDragged() {
    ImGuiContext& context = *ImGui::GetCurrentContext();
    ImGuiWindow* window = ImGui::GetCurrentWindow();
    ImGuiDockNode* node = window->DockNode;
    if (!window->DockIsActive || node == nullptr || node->HostWindow == nullptr || node->VisibleWindow != window) return;
    // only a node of the game-sized dock space: windows docked together while floating already move by their bar
    if (!ImGui::DockNodeGetRootNode(node)->IsDockSpace()) return;
    // the same id ImGui gives the bar (DockNodeUpdateTabBar: "#TITLEBAR" under the node's own id)
    ImGuiID bar_id = ImHashStr("#TITLEBAR", 0, node->ID);
    // (ImGui hands a held bar on as the window's move: either id. A dragged tab undocks by itself: then a request is
    // already waiting, or a drag-and-drop runs, and nothing is added.)
    bool bar_held = (context.ActiveId == bar_id || context.ActiveId == window->MoveId) && !context.DragDropActive && context.DockContext.Requests.Size == 0;
    if (bar_held && ImGui::IsMouseDragging(ImGuiMouseButton_Left)) ImGui::DockContextQueueUndockNode(&context, node);
}

// ---------------------------------------------------------------------------------------------------- windows

void drawArchipelagoConnection(const GogglesOverlayArchipelago& client);

void drawControlBar(GogglesOverlaySettings& settings, bool& settings_changed) {
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x * 0.5f, 10.0f)), ImGuiCond_FirstUseEver, ImVec2(0.5f, 0.0f));
    ImGui::SetNextWindowSize(ImVec2(std::min(720.0f, io.DisplaySize.x - 20.0f), 0.0f), ImGuiCond_FirstUseEver);
    bool bar_shown = ImGui::Begin("Goggles of Truth", nullptr, ImGuiWindowFlags_NoCollapse);
    undockWhenBarIsDragged();
    if (!bar_shown) {
        ImGui::End();
        return;
    }
    wrappedTextOf(goggles_overlay_status_text(), ImGui::GetStyleColorVec4(ImGuiCol_Text));
    const char* save_status = goggles_overlay_save_status_text();
    if (save_status[0] != '\0') wrappedTextOf(save_status, muted_color);

    bool track_save = goggles_overlay_track_save();
    ImGui::BeginDisabled(!goggles_overlay_has_checklist());
    if (ImGui::Checkbox("Track save", &track_save)) goggles_overlay_send(GOGGLES_MESSAGE_SET_TRACK_SAVE, 0, track_save);
    ImGui::EndDisabled();
    if (ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) {
        ImGui::SetTooltip("Follow the game's own save: each time the game saves, the checks it shows done are marked\n"
                          "and the tracker shows what you own. Nothing you marked is ever unmarked.");
    }
    ImGui::SameLine();
    settings_changed |= ImGui::Checkbox("Checks", &settings.show_checks_window);
    ImGui::SameLine();
    settings_changed |= ImGui::Checkbox("Items", &settings.show_items_window);
    ImGui::SameLine();
    settings_changed |= ImGui::Checkbox("Notes", &settings.show_notes_window);
    ImGui::SameLine();
    if (ImGui::Button("Settings")) settings_window_open = !settings_window_open;
    ImGui::SameLine();
    if (ImGui::Button("Reload")) goggles_overlay_send(GOGGLES_MESSAGE_RELOAD, 0, false);
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("Read the seed's spoiler log and checklist.toml again.");
    std::string trackers_key = hotkeyName(settings.hotkey_index);
    std::string menu_key = hotkeyName(settings.menu_hotkey_index);
    ImGui::TextColored(muted_color, "%s shows and hides Checks, Items, Notes and Map.   %s shows and hides this bar and Settings.", trackers_key.c_str(), menu_key.c_str());
    GogglesOverlayArchipelago client = {};
    goggles_overlay_archipelago_client(&client);
    if (client.state != GOGGLES_AP_UNAVAILABLE && client.state != GOGGLES_AP_NOT_A_SLOT_SEED) drawArchipelagoConnection(client);
    ImGui::End();
}

// One row of the Checks list: an area's heading or one of its checks.
struct CheckListRow {
    bool is_heading;
    size_t index;
};

void drawChecksWindow(GogglesOverlaySettings& settings, bool& settings_changed) {
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(10.0f, 120.0f)), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(std::min(560.0f, io.DisplaySize.x * 0.45f), io.DisplaySize.y * 0.7f), ImGuiCond_FirstUseEver);
    bool open = true;
    bool shown = ImGui::Begin("Checks", &open);
    undockWhenBarIsDragged();
    if (!open) {
        settings.show_checks_window = false;
        settings_changed = true;
    }
    if (!shown) {
        ImGui::End();
        return;
    }
    if (!goggles_overlay_has_checklist()) {
        wrappedTextOf(goggles_overlay_status_text(), muted_color);
        ImGui::End();
        return;
    }
    // Reachable only, on its own line above the seed name: the list (and each area's count) holds only the checks
    // the tracker's items reach
    bool reachable_only = goggles_overlay_reachable_only();
    if (ImGui::Checkbox("Reachable only", &reachable_only)) goggles_overlay_send(GOGGLES_MESSAGE_SET_REACHABLE_ONLY, 0, reachable_only);
    if (ImGui::IsItemHovered()) {
        ImGui::SetTooltip("Show only the checks you can reach with the items on the tracker, by this seed's logic\n"
                          "(checks you marked done stay; each area counts only the checks shown). Dungeon checks\n"
                          "show only once you can finish the whole dungeon. Needs a game scan in the randomizer.");
    }
    // the seed and how far it is: "GoT_ABC123   12 / 544 checks done"
    const char* seed_name = goggles_overlay_seed_name();
    size_t check_count = goggles_overlay_check_count();
    size_t done_count = goggles_overlay_done_count();
    ImGui::TextColored(heading_color, "%s", seed_name);
    ImGui::SameLine();
    ImGui::TextColored(done_count == check_count ? done_color : ImGui::GetStyleColorVec4(ImGuiCol_Text), "  %zu / %zu checks done", done_count, check_count);
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("This seed has %zu checks; %zu are left.", check_count, check_count - done_count);

    ImGui::SetNextItemWidth(-ImGui::CalcTextSize("Collapse All  Expand All  ").x - ImGui::GetStyle().ItemSpacing.x * 4);
    ImGui::InputTextWithHint("##area_filter", "Filter areas (part of a name, such as Kokiri or Temple)", area_filter, sizeof(area_filter));
    ImGui::SameLine();
    if (ImGui::SmallButton("Collapse All")) goggles_overlay_send(GOGGLES_MESSAGE_COLLAPSE_ALL, 0, false);
    ImGui::SameLine();
    if (ImGui::SmallButton("Expand All")) goggles_overlay_send(GOGGLES_MESSAGE_EXPAND_ALL, 0, false);
    std::string menu_key = hotkeyName(settings.menu_hotkey_index);
    ImGui::TextColored(muted_color, "Double-click a check when done, a heading to collapse it. %s: the bar and Settings.", menu_key.c_str());

    // the rows shown: each area the filter lets through, and its checks unless it is collapsed (Reachable only leaves out
    // the checks the tracker's items don't reach, and the areas left without any)
    std::vector<CheckListRow> rows;
    std::vector<GogglesOverlayArea> areas(goggles_overlay_area_count());
    for (size_t area_index = 0; area_index < areas.size(); area_index += 1) {
        GogglesOverlayArea& area = areas[area_index];
        goggles_overlay_area(area_index, &area);
        if (area.hidden || !containsIgnoringCase(stringOf(area.name), area_filter)) continue;
        rows.push_back({true, area_index});
        // with Reachable only the heading counts the checks shown: "done / shown" (done checks are always shown)
        size_t shown_count = 0;
        size_t shown_done_count = 0;
        for (size_t check_index = area.check_start; check_index < area.check_start + area.check_count; check_index += 1) {
            GogglesOverlayCheck check = {};
            goggles_overlay_check(check_index, &check);
            if (check.hidden) continue;
            shown_count += 1;
            if (check.done) shown_done_count += 1;
            if (!area.collapsed) rows.push_back({false, check_index});
        }
        area.check_count = shown_count;
        area.done_count = shown_done_count;
    }

    ImGui::BeginChild("check_rows", ImVec2(0, 0), ImGuiChildFlags_Borders);
    ImGuiListClipper clipper;
    clipper.Begin(static_cast<int>(rows.size()));
    char label[640];
    while (clipper.Step()) {
        for (int row_index = clipper.DisplayStart; row_index < clipper.DisplayEnd; row_index += 1) {
            const CheckListRow& row = rows[static_cast<size_t>(row_index)];
            ImGui::PushID(row_index);
            if (row.is_heading) {
                const GogglesOverlayArea& area = areas[row.index];
                bool all_done = area.done_count == area.check_count;
                std::snprintf(label, sizeof(label), "%s %s%s   %zu / %zu", area.collapsed ? "\xE2\x96\xB8" : "\xE2\x96\xBE", all_done ? "\xE2\x9C\x93 " : "",
                              area.name, area.done_count, area.check_count);
                ImGui::PushStyleColor(ImGuiCol_Text, all_done ? done_color : heading_color);
                if (ImGui::Selectable(label, false, ImGuiSelectableFlags_AllowDoubleClick) && ImGui::IsMouseDoubleClicked(ImGuiMouseButton_Left)) {
                    goggles_overlay_send(GOGGLES_MESSAGE_TOGGLE_AREA, row.index, false);
                }
                ImGui::PopStyleColor();
            } else {
                GogglesOverlayCheck check = {};
                goggles_overlay_check(row.index, &check);
                if (check.done && check.owner_name[0] != '\0') {
                    // an Archipelago seed: another player's item, in their colour, with their name
                    std::snprintf(label, sizeof(label), "      \xE2\x9C\x93  %s   \xE2\x86\x92   %s (for %s)", check.location_name, check.item_name,
                                  check.owner_name);
                    ImGui::PushStyleColor(ImGuiCol_Text, other_player_color);
                } else if (check.done) {
                    std::snprintf(label, sizeof(label), "      \xE2\x9C\x93  %s   \xE2\x86\x92   %s", check.location_name, check.item_name);
                    ImGui::PushStyleColor(ImGuiCol_Text, done_color);
                } else {
                    // the item stays hidden until the check is done
                    std::snprintf(label, sizeof(label), "            %s", check.location_name);
                    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyleColorVec4(ImGuiCol_Text));
                }
                if (ImGui::Selectable(label, false, ImGuiSelectableFlags_AllowDoubleClick) && ImGui::IsMouseDoubleClicked(ImGuiMouseButton_Left)) {
                    goggles_overlay_send(GOGGLES_MESSAGE_TOGGLE_CHECK, row.index, false);
                }
                ImGui::PopStyleColor();
            }
            ImGui::PopID();
        }
    }
    ImGui::EndChild();
    ImGui::End();
}

// One tracker button: the game's icon (gray while not found), or the entry's name; a count in its corner.
void drawTrackerButton(size_t entry_index, const GogglesOverlayTrackerEntry& entry, float icon_size) {
    ImGui::PushID(static_cast<int>(entry_index));
    ImVec2 size(icon_size, icon_size);
    ImTextureData* texture = iconTexture(entry.icon_name, entry.icon_gray);
    ImVec2 corner = ImGui::GetCursorScreenPos();
    if (texture != nullptr) {
        ImVec4 tint = entry.level == 0 ? ImVec4(1, 1, 1, 0.55f) : ImVec4(1, 1, 1, 1);
        ImGui::InvisibleButton("tracker", size, ImGuiButtonFlags_MouseButtonLeft | ImGuiButtonFlags_MouseButtonRight);
        ImGui::GetWindowDrawList()->AddImage(texture->GetTexRef(), corner, ImVec2(corner.x + size.x, corner.y + size.y), ImVec2(0, 0), ImVec2(1, 1), ImGui::GetColorU32(tint));
    } else {
        // no icon file (the game wasn't scanned in the randomizer): the name in a box, filled once found
        ImGui::PushStyleColor(ImGuiCol_Button, entry.level > 0 ? ImVec4(0.26f, 0.55f, 0.30f, 1.0f) : ImGui::GetStyleColorVec4(ImGuiCol_FrameBg));
        ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(2, 2));
        std::string name = stringOf(entry.label);
        ImGui::Button(name.substr(0, std::min<size_t>(name.size(), 3)).c_str(), size);
        ImGui::PopStyleVar();
        ImGui::PopStyleColor();
    }
    if (ImGui::IsItemClicked(ImGuiMouseButton_Left)) goggles_overlay_send(GOGGLES_MESSAGE_TRACKER_STEP_UP, entry_index, false);
    if (ImGui::IsItemClicked(ImGuiMouseButton_Right)) goggles_overlay_send(GOGGLES_MESSAGE_TRACKER_STEP_BACK, entry_index, false);
    if (ImGui::IsItemHovered()) {
        if (entry.dungeon_name[0] != '\0') {
            ImGui::SetTooltip("%s, %s: %s\n(left-click: one up, right-click: one back)", entry.dungeon_name, entry.label, entry.state_text);
        } else {
            ImGui::SetTooltip("%s: %s\n(left-click: one up, right-click: one back)", entry.label, entry.state_text);
        }
    }
    if (entry.corner_count > 0) {
        char count_text[8];
        std::snprintf(count_text, sizeof(count_text), "%d", entry.corner_count);
        ImVec2 text_size = ImGui::CalcTextSize(count_text);
        ImVec2 badge_max(corner.x + size.x, corner.y + size.y);
        ImVec2 badge_min(badge_max.x - text_size.x - 6.0f, badge_max.y - text_size.y);
        ImDrawList* draw_list = ImGui::GetWindowDrawList();
        draw_list->AddRectFilled(badge_min, badge_max, IM_COL32(0, 0, 0, 180), 4.0f);
        draw_list->AddText(ImVec2(badge_min.x + 3.0f, badge_min.y), IM_COL32_WHITE, count_text);
    }
    ImGui::PopID();
}

// The entries of one tracker section, wrapped onto as many lines as the window needs.
void drawWrappedTrackerButtons(const std::vector<size_t>& entry_indices, const std::vector<GogglesOverlayTrackerEntry>& entries, float icon_size) {
    float row_right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    bool first_in_row = true;
    for (size_t entry_index : entry_indices) {
        // wrap: the next button goes on the line when there is room for it
        if (!first_in_row) {
            ImGui::SameLine();
            if (ImGui::GetCursorScreenPos().x + icon_size > row_right) ImGui::NewLine();
        }
        drawTrackerButton(entry_index, entries[entry_index], icon_size);
        first_in_row = false;
    }
}

// Maps, compasses and keys: one row per dungeon, in the game's order (its name, then its map, compass, keys and
// boss key).
void drawDungeonItems(const std::vector<GogglesOverlayTrackerEntry>& entries, float icon_size) {
    std::vector<int> dungeon_ranks;
    for (const GogglesOverlayTrackerEntry& entry : entries) {
        if (entry.group != GOGGLES_TRACKER_DUNGEON_ITEMS || entry.dungeon_rank < 0) continue;
        if (std::find(dungeon_ranks.begin(), dungeon_ranks.end(), entry.dungeon_rank) == dungeon_ranks.end()) dungeon_ranks.push_back(entry.dungeon_rank);
    }
    std::sort(dungeon_ranks.begin(), dungeon_ranks.end());
    if (!ImGui::BeginTable("dungeon_items", 2, ImGuiTableFlags_SizingFixedFit | ImGuiTableFlags_RowBg)) return;
    ImGui::TableSetupColumn("dungeon", ImGuiTableColumnFlags_WidthFixed);
    ImGui::TableSetupColumn("items", ImGuiTableColumnFlags_WidthStretch);
    for (int rank : dungeon_ranks) {
        std::vector<size_t> dungeon_entries;
        const char* dungeon_name = "";
        // maps and compasses come after the keys in the tracker's list: shown first, as in the window
        for (int pass = 0; pass < 2; pass += 1) {
            for (size_t entry_index = 0; entry_index < entries.size(); entry_index += 1) {
                const GogglesOverlayTrackerEntry& entry = entries[entry_index];
                if (entry.group != GOGGLES_TRACKER_DUNGEON_ITEMS || entry.dungeon_rank != rank) continue;
                bool is_map_or_compass = entry.corner_count < 0 && entry.max == 1 && (stringOf(entry.label) == "Map" || stringOf(entry.label) == "Compass");
                if ((pass == 0) != is_map_or_compass) continue;
                dungeon_entries.push_back(entry_index);
                dungeon_name = entry.dungeon_name;
            }
        }
        ImGui::TableNextRow();
        ImGui::TableSetColumnIndex(0);
        // the name in the middle of the icons' height
        ImGui::SetCursorPosY(ImGui::GetCursorPosY() + std::max(0.0f, (icon_size - ImGui::GetTextLineHeight()) * 0.5f));
        ImGui::TextColored(heading_color, "%s", dungeon_name);
        ImGui::TableSetColumnIndex(1);
        drawWrappedTrackerButtons(dungeon_entries, entries, icon_size);
    }
    ImGui::EndTable();
}

void drawItemsWindow(GogglesOverlaySettings& settings, bool& settings_changed) {
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x - 10.0f, 120.0f)), ImGuiCond_FirstUseEver, ImVec2(1.0f, 0.0f));
    ImGui::SetNextWindowSize(ImVec2(std::min(460.0f, io.DisplaySize.x * 0.4f), io.DisplaySize.y * 0.7f), ImGuiCond_FirstUseEver);
    bool open = true;
    bool shown = ImGui::Begin("Items", &open);
    undockWhenBarIsDragged();
    if (!open) {
        settings.show_items_window = false;
        settings_changed = true;
    }
    if (!shown) {
        ImGui::End();
        return;
    }
    struct Section {
        int group;
        const char* title;
    };
    static const Section sections[] = {
        {GOGGLES_TRACKER_EQUIPMENT, "Items"},
        {GOGGLES_TRACKER_TRADE, "Trade Items"},
        {GOGGLES_TRACKER_SONGS, "Songs"},
        {GOGGLES_TRACKER_STONES_AND_MEDALLIONS, "Spiritual Stones and Medallions"},
        {GOGGLES_TRACKER_DUNGEON_ITEMS, "Maps, Compasses and Keys"},
    };
    size_t entry_count = goggles_overlay_tracker_entry_count();
    std::vector<GogglesOverlayTrackerEntry> entries(entry_count);
    for (size_t entry_index = 0; entry_index < entry_count; entry_index += 1) goggles_overlay_tracker_entry(entry_index, &entries[entry_index]);
    float icon_size = settings.icon_size;
    ImGui::BeginDisabled(!goggles_overlay_has_checklist());
    for (const Section& section : sections) {
        if (!ImGui::CollapsingHeader(section.title, ImGuiTreeNodeFlags_DefaultOpen)) continue;
        if (section.group == GOGGLES_TRACKER_DUNGEON_ITEMS) {
            drawDungeonItems(entries, icon_size);
            continue;
        }
        std::vector<size_t> section_entries;
        for (size_t entry_index = 0; entry_index < entry_count; entry_index += 1) {
            if (entries[entry_index].group == section.group) section_entries.push_back(entry_index);
        }
        drawWrappedTrackerButtons(section_entries, entries, icon_size);
    }
    ImGui::EndDisabled();

    ImGui::End();
}

// The Notes window: the seed's notes, typed in a box that fills the window (saved with the seed's checklist.toml).
// Only for a seed with a checklist, as the other trackers.
void drawNotesWindow(GogglesOverlaySettings& settings, bool& settings_changed) {
    if (!goggles_overlay_has_checklist()) return;
    ImGuiIO& io = ImGui::GetIO();
    // first time: under the Items window, on the right
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x - 10.0f, io.DisplaySize.y * 0.72f)), ImGuiCond_FirstUseEver, ImVec2(1.0f, 0.0f));
    ImGui::SetNextWindowSize(ImVec2(std::min(460.0f, io.DisplaySize.x * 0.4f), io.DisplaySize.y * 0.22f), ImGuiCond_FirstUseEver);
    bool open = true;
    bool shown = ImGui::Begin("Notes", &open);
    undockWhenBarIsDragged();
    if (!open) {
        settings.show_notes_window = false;
        settings_changed = true;
    }
    if (!shown) {
        ImGui::End();
        return;
    }
    // the model's notes, unless they are being typed in now (then the box keeps what is typed)
    if (!notes_box_active) notes_being_typed = stringOf(goggles_overlay_notes());
    std::vector<char> buffer(notes_being_typed.begin(), notes_being_typed.end());
    buffer.resize(notes_being_typed.size() + 4096, '\0');
    bool shows_hint = notes_being_typed.empty() && !notes_box_active;
    float hint_height = shows_hint ? ImGui::GetTextLineHeightWithSpacing() : 0.0f;
    ImVec2 box_size(-1.0f, std::max(ImGui::GetTextLineHeight() * 3, ImGui::GetContentRegionAvail().y - hint_height));
    if (ImGui::InputTextMultiline("##notes", buffer.data(), buffer.size(), box_size)) {
        notes_being_typed = buffer.data();
        goggles_overlay_set_notes(notes_being_typed.c_str());
    }
    notes_box_active = ImGui::IsItemActive();
    if (shows_hint) ImGui::TextColored(muted_color, "Hints, barren areas, Rainbow Bridge requirements...");
    ImGui::End();
}

// ------------------------------------------------------------------------------------------- the Map window

// The kinds of a spot's original item (overlay_model_api.h's goggles_overlay_map_icon_name; map_layout's MapIconKind).
enum MapIcon {
    MAP_ICON_CHEST = 0,
    MAP_ICON_SMALL_KEY,
    MAP_ICON_BOSS_KEY,
    MAP_ICON_DUNGEON_MAP,
    MAP_ICON_COMPASS,
    MAP_ICON_HEART_PIECE,
    MAP_ICON_HEART_CONTAINER,
    MAP_ICON_SKULLTULA,
    MAP_ICON_SONG,
    MAP_ICON_RUPEE,
    MAP_ICON_POT,
    MAP_ICON_FAIRY,
    MAP_ICON_SHOP,
    MAP_ICON_DIG,
    MAP_ICON_SCRUB,
    MAP_ICON_ITEM,
    MAP_ICON_NPC,
};

// Frees the map pictures the backend has let go of (their textures destroyed after they were last drawn).
void freeRetiredMapTextures() {
    for (size_t index = 0; index < retiring_map_textures.size();) {
        ImTextureData* texture = retiring_map_textures[index];
        if (texture->Status != ImTextureStatus_Destroyed) {
            index += 1;
            continue;
        }
        ImGui::UnregisterUserTexture(texture);
        IM_DELETE(texture);
        retiring_map_textures.erase(retiring_map_textures.begin() + static_cast<std::ptrdiff_t>(index));
    }
}

// The texture of map `map_index`'s picture, or null when the randomizer's map cache has none. The one shown before
// is let go (ImGui asks the backend to destroy it once no frame draws it).
ImTextureData* mapTexture(size_t map_index) {
    if (map_index == map_texture_index) return map_texture;
    if (map_texture != nullptr) {
        map_texture->WantDestroyNextFrame = true;
        retiring_map_textures.push_back(map_texture);
        map_texture = nullptr;
    }
    map_texture_index = map_index;
    const uint8_t* pixels = nullptr;
    uint32_t width = 0;
    uint32_t height = 0;
    if (!goggles_overlay_map_pixels(map_index, &pixels, &width, &height)) return nullptr;
    map_texture = IM_NEW(ImTextureData)();
    map_texture->Create(ImTextureFormat_RGBA32, static_cast<int>(width), static_cast<int>(height));
    std::memcpy(map_texture->GetPixels(), pixels, static_cast<size_t>(width) * height * 4);
    ImGui::RegisterUserTexture(map_texture);
    return map_texture;
}

ImU32 colorOf(int red, int green, int blue, float alpha) {
    return IM_COL32(red, green, blue, static_cast<int>(alpha * 255.0f));
}

// A heart of `size` (its width) centred on `center`: two circles and a point.
void drawHeart(ImDrawList* draw, ImVec2 center, float size, ImU32 fill, ImU32 outline) {
    float lobe = size * 0.27f;
    ImVec2 left(center.x - lobe, center.y - lobe * 0.6f);
    ImVec2 right(center.x + lobe, center.y - lobe * 0.6f);
    ImVec2 point(center.x, center.y + size * 0.48f);
    ImVec2 left_edge(center.x - size * 0.5f, center.y - lobe * 0.3f);
    ImVec2 right_edge(center.x + size * 0.5f, center.y - lobe * 0.3f);
    draw->AddCircleFilled(left, lobe + 1.0f, outline);
    draw->AddCircleFilled(right, lobe + 1.0f, outline);
    draw->AddTriangleFilled(ImVec2(left_edge.x - 1.0f, left_edge.y), ImVec2(right_edge.x + 1.0f, right_edge.y), ImVec2(point.x, point.y + 1.5f), outline);
    draw->AddCircleFilled(left, lobe, fill);
    draw->AddCircleFilled(right, lobe, fill);
    draw->AddTriangleFilled(left_edge, right_edge, point, fill);
}

// A key of height `size`: a ring and a shaft with two teeth.
void drawKey(ImDrawList* draw, ImVec2 center, float size, ImU32 fill, ImU32 outline) {
    float ring = size * 0.2f;
    ImVec2 ring_center(center.x, center.y - size * 0.28f);
    float shaft = std::max(2.0f, size * 0.13f);
    ImVec2 shaft_top(center.x, ring_center.y + ring);
    ImVec2 shaft_bottom(center.x, center.y + size * 0.48f);
    draw->AddLine(shaft_top, shaft_bottom, outline, shaft + 2.0f);
    draw->AddCircle(ring_center, ring, outline, 0, shaft + 2.0f);
    draw->AddLine(shaft_top, shaft_bottom, fill, shaft);
    draw->AddCircle(ring_center, ring, fill, 0, shaft);
    draw->AddLine(ImVec2(center.x, center.y + size * 0.22f), ImVec2(center.x + size * 0.22f, center.y + size * 0.22f), fill, shaft);
    draw->AddLine(ImVec2(center.x, center.y + size * 0.4f), ImVec2(center.x + size * 0.18f, center.y + size * 0.4f), fill, shaft);
}

// One spot's icon, `size` pixels across, centred on `center`: a shape and colour for each kind of original item
// (drawn here, not the game's art). `alpha` dims it (Reachable only's unreachable checks).
void drawMapIcon(ImDrawList* draw, ImVec2 center, float size, int icon, float alpha) {
    float half = size * 0.5f;
    ImU32 outline = colorOf(20, 16, 10, alpha);
    ImVec2 top_left(center.x - half, center.y - half);
    ImVec2 bottom_right(center.x + half, center.y + half);
    switch (icon) {
    case MAP_ICON_CHEST: {
        ImVec2 box_top_left(center.x - half, center.y - half * 0.6f);
        ImVec2 box_bottom_right(center.x + half, center.y + half * 0.7f);
        draw->AddRectFilled(ImVec2(box_top_left.x - 1, box_top_left.y - 1), ImVec2(box_bottom_right.x + 1, box_bottom_right.y + 1), outline, 2.0f);
        draw->AddRectFilled(box_top_left, box_bottom_right, colorOf(150, 92, 40, alpha), 2.0f);
        draw->AddRectFilled(ImVec2(box_top_left.x, center.y - size * 0.08f), ImVec2(box_bottom_right.x, center.y + size * 0.04f), colorOf(236, 190, 70, alpha));
        draw->AddRectFilled(ImVec2(center.x - size * 0.08f, center.y - size * 0.12f), ImVec2(center.x + size * 0.08f, center.y + size * 0.14f), colorOf(236, 190, 70, alpha));
        break;
    }
    case MAP_ICON_SMALL_KEY:
        drawKey(draw, center, size, colorOf(200, 205, 215, alpha), outline);
        break;
    case MAP_ICON_BOSS_KEY:
        drawKey(draw, center, size * 1.15f, colorOf(232, 72, 52, alpha), outline);
        break;
    case MAP_ICON_DUNGEON_MAP:
        draw->AddRectFilled(ImVec2(top_left.x - 1, top_left.y - 1), ImVec2(bottom_right.x + 1, bottom_right.y + 1), outline, 2.0f);
        draw->AddRectFilled(top_left, bottom_right, colorOf(226, 208, 160, alpha), 2.0f);
        for (int line = 1; line <= 3; line += 1) {
            float y = top_left.y + size * line / 4.0f;
            draw->AddLine(ImVec2(top_left.x + size * 0.18f, y), ImVec2(bottom_right.x - size * 0.18f, y), colorOf(60, 90, 160, alpha), 1.5f);
        }
        break;
    case MAP_ICON_COMPASS:
        draw->AddCircleFilled(center, half + 1.0f, outline);
        draw->AddCircleFilled(center, half, colorOf(210, 214, 222, alpha));
        draw->AddTriangleFilled(ImVec2(center.x, center.y - half * 0.85f), ImVec2(center.x - half * 0.3f, center.y), ImVec2(center.x + half * 0.3f, center.y), colorOf(220, 50, 40, alpha));
        draw->AddTriangleFilled(ImVec2(center.x, center.y + half * 0.85f), ImVec2(center.x + half * 0.3f, center.y), ImVec2(center.x - half * 0.3f, center.y), colorOf(60, 60, 70, alpha));
        break;
    case MAP_ICON_HEART_PIECE:
        drawHeart(draw, center, size, colorOf(250, 140, 170, alpha), outline);
        break;
    case MAP_ICON_HEART_CONTAINER:
        drawHeart(draw, center, size * 1.15f, colorOf(230, 40, 60, alpha), outline);
        break;
    case MAP_ICON_SKULLTULA: {
        // a gold body with eight legs
        for (int leg = 0; leg < 8; leg += 1) {
            float angle = (leg + 0.5f) * 3.14159265f / 4.0f;
            ImVec2 end(center.x + std::cos(angle) * half, center.y + std::sin(angle) * half);
            draw->AddLine(center, end, outline, 2.0f);
        }
        draw->AddCircleFilled(center, size * 0.3f + 1.0f, outline);
        draw->AddCircleFilled(center, size * 0.3f, colorOf(250, 210, 60, alpha));
        break;
    }
    case MAP_ICON_SONG: {
        // a note
        ImVec2 head(center.x - size * 0.12f, center.y + size * 0.22f);
        draw->AddCircleFilled(head, size * 0.24f + 1.0f, outline);
        draw->AddLine(ImVec2(head.x + size * 0.2f, head.y), ImVec2(head.x + size * 0.2f, center.y - half), outline, 4.0f);
        draw->AddCircleFilled(head, size * 0.24f, colorOf(180, 120, 240, alpha));
        draw->AddLine(ImVec2(head.x + size * 0.2f, head.y), ImVec2(head.x + size * 0.2f, center.y - half), colorOf(180, 120, 240, alpha), 2.0f);
        draw->AddLine(ImVec2(head.x + size * 0.2f, center.y - half), ImVec2(head.x + size * 0.45f, center.y - half * 0.55f), colorOf(180, 120, 240, alpha), 2.0f);
        break;
    }
    case MAP_ICON_RUPEE: {
        ImVec2 points[6] = {
            ImVec2(center.x, center.y - half), ImVec2(center.x + half * 0.6f, center.y - half * 0.45f),
            ImVec2(center.x + half * 0.6f, center.y + half * 0.45f), ImVec2(center.x, center.y + half),
            ImVec2(center.x - half * 0.6f, center.y + half * 0.45f), ImVec2(center.x - half * 0.6f, center.y - half * 0.45f),
        };
        draw->AddConvexPolyFilled(points, 6, colorOf(60, 200, 90, alpha));
        draw->AddPolyline(points, 6, outline, ImDrawFlags_Closed, 1.5f);
        break;
    }
    case MAP_ICON_POT:
        draw->AddCircleFilled(ImVec2(center.x, center.y + size * 0.08f), half * 0.85f + 1.0f, outline);
        draw->AddCircleFilled(ImVec2(center.x, center.y + size * 0.08f), half * 0.85f, colorOf(176, 120, 80, alpha));
        draw->AddRectFilled(ImVec2(center.x - size * 0.22f, center.y - half), ImVec2(center.x + size * 0.22f, center.y - size * 0.25f), colorOf(120, 76, 46, alpha));
        break;
    case MAP_ICON_FAIRY:
        draw->AddCircleFilled(ImVec2(center.x - size * 0.25f, center.y - size * 0.1f), size * 0.25f, colorOf(170, 220, 255, alpha * 0.9f));
        draw->AddCircleFilled(ImVec2(center.x + size * 0.25f, center.y - size * 0.1f), size * 0.25f, colorOf(170, 220, 255, alpha * 0.9f));
        draw->AddCircleFilled(center, size * 0.2f + 1.0f, outline);
        draw->AddCircleFilled(center, size * 0.2f, colorOf(255, 180, 220, alpha));
        break;
    case MAP_ICON_SHOP:
        draw->AddCircleFilled(ImVec2(center.x, center.y + size * 0.1f), half * 0.8f + 1.0f, outline);
        draw->AddCircleFilled(ImVec2(center.x, center.y + size * 0.1f), half * 0.8f, colorOf(80, 130, 220, alpha));
        draw->AddRectFilled(ImVec2(center.x - size * 0.15f, center.y - half), ImVec2(center.x + size * 0.15f, center.y - size * 0.2f), colorOf(80, 130, 220, alpha));
        break;
    case MAP_ICON_DIG:
        draw->AddTriangleFilled(ImVec2(center.x, center.y - half * 0.7f), ImVec2(center.x + half + 1, center.y + half * 0.7f + 1), ImVec2(center.x - half - 1, center.y + half * 0.7f + 1), outline);
        draw->AddTriangleFilled(ImVec2(center.x, center.y - half * 0.55f), ImVec2(center.x + half, center.y + half * 0.7f), ImVec2(center.x - half, center.y + half * 0.7f), colorOf(130, 90, 50, alpha));
        break;
    case MAP_ICON_SCRUB:
        draw->AddCircleFilled(center, half * 0.9f + 1.0f, outline);
        draw->AddCircleFilled(center, half * 0.9f, colorOf(110, 150, 60, alpha));
        draw->AddCircleFilled(ImVec2(center.x, center.y + size * 0.08f), size * 0.15f, colorOf(40, 30, 20, alpha));
        break;
    case MAP_ICON_ITEM: {
        // a five-pointed star
        ImVec2 points[10];
        for (int corner = 0; corner < 10; corner += 1) {
            float angle = -3.14159265f / 2.0f + corner * 3.14159265f / 5.0f;
            float radius = (corner % 2 == 0) ? half : half * 0.45f;
            points[corner] = ImVec2(center.x + std::cos(angle) * radius, center.y + std::sin(angle) * radius);
        }
        // concave: drawn as triangles from the centre
        for (int corner = 0; corner < 10; corner += 1) {
            draw->AddTriangleFilled(center, points[corner], points[(corner + 1) % 10], colorOf(250, 250, 235, alpha));
        }
        draw->AddPolyline(points, 10, outline, ImDrawFlags_Closed, 1.5f);
        break;
    }
    default: {
        // a gift: a speech bubble
        ImVec2 bubble_top_left(center.x - half, center.y - half * 0.8f);
        ImVec2 bubble_bottom_right(center.x + half, center.y + half * 0.4f);
        draw->AddRectFilled(ImVec2(bubble_top_left.x - 1, bubble_top_left.y - 1), ImVec2(bubble_bottom_right.x + 1, bubble_bottom_right.y + 1), outline, size * 0.25f);
        draw->AddRectFilled(bubble_top_left, bubble_bottom_right, colorOf(240, 160, 60, alpha), size * 0.25f);
        draw->AddTriangleFilled(ImVec2(center.x - size * 0.2f, bubble_bottom_right.y), ImVec2(center.x, bubble_bottom_right.y), ImVec2(center.x - size * 0.3f, center.y + half), colorOf(240, 160, 60, alpha));
        break;
    }
    }
}

// The small checkmark beside a done check's icon (to its upper right).
void drawCheckmark(ImDrawList* draw, ImVec2 icon_center, float icon_size) {
    float mark = std::max(6.0f, icon_size * 0.6f);
    ImVec2 corner(icon_center.x + icon_size * 0.45f, icon_center.y - icon_size * 0.55f);
    ImVec2 start(corner.x, corner.y + mark * 0.5f);
    ImVec2 bend(corner.x + mark * 0.35f, corner.y + mark * 0.85f);
    ImVec2 end(corner.x + mark, corner.y);
    float thickness = std::max(2.0f, mark * 0.22f);
    ImU32 outline = IM_COL32(10, 30, 10, 255);
    draw->AddLine(start, bend, outline, thickness + 2.5f);
    draw->AddLine(bend, end, outline, thickness + 2.5f);
    ImU32 green = ImGui::ColorConvertFloat4ToU32(done_color);
    draw->AddLine(start, bend, green, thickness);
    draw->AddLine(bend, end, green, thickness);
}

// Link on the map: an arrow `size` long centred on `center`, pointing `facing` (radians: 0 down the picture, turning
// toward its right edge), with a dark outline so it shows on any ground.
void drawPlayerArrow(ImDrawList* draw, ImVec2 center, float size, float facing) {
    ImVec2 forward(std::sin(facing), std::cos(facing));
    ImVec2 side(forward.y, -forward.x);
    float half = size * 0.5f;
    ImVec2 tip(center.x + forward.x * half, center.y + forward.y * half);
    ImVec2 back_left(center.x - forward.x * half + side.x * half * 0.75f, center.y - forward.y * half + side.y * half * 0.75f);
    ImVec2 back_right(center.x - forward.x * half - side.x * half * 0.75f, center.y - forward.y * half - side.y * half * 0.75f);
    ImVec2 notch(center.x - forward.x * half * 0.4f, center.y - forward.y * half * 0.4f);
    ImVec2 outline[4] = {tip, back_left, notch, back_right};
    draw->AddCircleFilled(center, half * 1.05f, IM_COL32(10, 30, 60, 110));
    draw->AddTriangleFilled(tip, back_left, notch, IM_COL32(80, 200, 255, 255));
    draw->AddTriangleFilled(tip, notch, back_right, IM_COL32(40, 150, 230, 255));
    draw->AddPolyline(outline, 4, IM_COL32(8, 16, 30, 255), ImDrawFlags_Closed, 2.0f);
}

void drawMapWindow(GogglesOverlaySettings& settings, bool& settings_changed) {
    freeRetiredMapTextures();
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.15f)), ImGuiCond_FirstUseEver, ImVec2(0.5f, 0.0f));
    ImGui::SetNextWindowSize(ImVec2(std::min(760.0f, io.DisplaySize.x * 0.5f), std::min(640.0f, io.DisplaySize.y * 0.6f)), ImGuiCond_FirstUseEver);
    bool open = true;
    // "###map": the window keeps its place and docking if the title changes when the map leaves development
    // the mouse wheel zooms the map: it doesn't scroll the window
    bool shown = ImGui::Begin("Map###map", &open, ImGuiWindowFlags_NoScrollWithMouse);
    undockWhenBarIsDragged();
    if (!open) {
        settings.show_map_window = false;
        settings_changed = true;
    }
    if (!shown) {
        ImGui::End();
        return;
    }
    size_t map_count = goggles_overlay_map_count();
    if (map_count == 0) {
        wrappedTextOf("This version has no maps.", muted_color);
        ImGui::End();
        return;
    }
    // where Link is, before the map shown is read: with Follow on Link it is his map
    goggles_overlay_map_track_player();
    size_t selected = std::min(goggles_overlay_map_selected(), map_count - 1);
    int follow = goggles_overlay_map_follow();

    // the picker, Follow, and how many of the map's checks are done
    ImGui::SetNextItemWidth(std::min(320.0f, ImGui::GetContentRegionAvail().x * 0.5f));
    if (ImGui::BeginCombo("##map_picker", goggles_overlay_map_name(selected), ImGuiComboFlags_HeightLarge)) {
        for (size_t map_index = 0; map_index < map_count; map_index += 1) {
            ImGui::PushID(static_cast<int>(map_index));
            if (ImGui::Selectable(goggles_overlay_map_name(map_index), map_index == selected)) {
                goggles_overlay_send(GOGGLES_MESSAGE_SELECT_MAP, map_index, false);
            }
            if (map_index == selected) ImGui::SetItemDefaultFocus();
            ImGui::PopID();
        }
        ImGui::EndCombo();
    }
    ImGui::SameLine();
    ImGui::AlignTextToFramePadding();
    ImGui::TextUnformatted("Follow");
    ImGui::SameLine();
    ImGui::SetNextItemWidth(ImGui::CalcTextSize("Last check").x + ImGui::GetFrameHeight() * 2.0f);
    if (ImGui::BeginCombo("##map_follow", MAP_FOLLOW_NAMES[std::clamp(follow, 0, 2)])) {
        for (int choice = 0; choice < 3; choice += 1) {
            if (ImGui::Selectable(MAP_FOLLOW_NAMES[choice], choice == follow)) {
                goggles_overlay_send(GOGGLES_MESSAGE_SET_MAP_FOLLOW, static_cast<size_t>(choice), false);
                map_view_moved_by_hand = false;
                map_view_needs_link = true;
            }
        }
        ImGui::EndCombo();
    }
    if (ImGui::IsItemHovered()) {
        ImGui::SetTooltip("Link: the map Link is on, kept on him (a minimap).\n"
                          "Last check: the map of the check marked done last (by you, Track save or the Archipelago room).\n"
                          "Nothing: the map you pick stays.");
    }
    GogglesOverlayMapPlayer player = {};
    goggles_overlay_map_player(selected, &player);
    // With a seed's checklist, only its checks: a spot the seed left as it is in the game (Freestanding Rupees or
    // Potsanity off...) isn't one. Without a checklist every spot shows.
    bool seed_has_checklist = goggles_overlay_check_count() > 0;
    size_t map_spot_count = goggles_overlay_map_spot_count(selected);
    std::vector<GogglesOverlayMapSpot> spots;
    spots.reserve(map_spot_count);
    size_t done_count = 0;
    for (size_t spot_number = 0; spot_number < map_spot_count; spot_number += 1) {
        GogglesOverlayMapSpot spot = {};
        goggles_overlay_map_spot(selected, spot_number, &spot);
        if (seed_has_checklist && spot.check_index == SIZE_MAX) continue;
        if (spot.done) done_count += 1;
        spots.push_back(spot);
    }
    ImGui::SameLine();
    ImGui::TextColored(done_count == spots.size() && !spots.empty() ? done_color : muted_color, "%zu / %zu done here", done_count, spots.size());
    if (follow == GOGGLES_MAP_FOLLOW_LINK && player.unknown) {
        ImGui::SameLine();
        ImGui::TextColored(muted_color, "(where Link is can't be read)");
    } else if (follow == GOGGLES_MAP_FOLLOW_LINK && !player.on_map) {
        ImGui::SameLine();
        ImGui::TextColored(muted_color, "(Link isn't on a map here)");
    }

    // the legend, folded away until opened
    if (ImGui::CollapsingHeader("Legend")) {
        float legend_icon = ImGui::GetTextLineHeight();
        int icon_count = goggles_overlay_map_icon_count();
        float column_width = ImGui::CalcTextSize("Heart Container").x + legend_icon * 2.5f;
        int columns = std::max(1, static_cast<int>(ImGui::GetContentRegionAvail().x / column_width));
        for (int icon = 0; icon < icon_count; icon += 1) {
            if (icon % columns != 0) ImGui::SameLine(static_cast<float>(icon % columns) * column_width);
            ImVec2 at = ImGui::GetCursorScreenPos();
            drawMapIcon(ImGui::GetWindowDrawList(), ImVec2(at.x + legend_icon * 0.5f, at.y + legend_icon * 0.5f), legend_icon * 0.85f, icon, 1.0f);
            ImGui::Dummy(ImVec2(legend_icon * 1.3f, legend_icon));
            ImGui::SameLine();
            ImGui::TextUnformatted(goggles_overlay_map_icon_name(icon));
        }
        ImGui::TextColored(muted_color, "Checks in grottos, graves and rooms the game's map leaves out have no spot yet.");
        ImGui::TextColored(muted_color, "Zoom: mouse wheel or + and -. Move: drag, or the arrow keys (pointer over the map). "
                                        "Double-click the picture's empty ground to see the whole map.");
        ImGui::TextColored(muted_color, "The blue arrow is Link (Follow: Link keeps the map on him).");
    }

    // the picture, as large as the window allows, its shape kept, on a dark ground
    ImVec2 room = ImGui::GetContentRegionAvail();
    ImTextureData* texture = mapTexture(selected);
    if (texture == nullptr) {
        wrappedTextOf("No picture of this map yet: scan the game in the randomizer (this version takes the maps from the game "
                      "the first time it scans it).",
                      muted_color);
    }
    float aspect = texture != nullptr ? static_cast<float>(texture->Width) / static_cast<float>(texture->Height) : 2000.0f / 1440.0f;
    room = ImGui::GetContentRegionAvail();
    if (room.x < 40.0f || room.y < 40.0f) {
        ImGui::End();
        return;
    }
    // the frame: as large as the window allows, the map's shape kept, on a dark ground
    ImVec2 frame_size(room.x, room.x / aspect);
    if (frame_size.y > room.y) frame_size = ImVec2(room.y * aspect, room.y);
    ImVec2 corner = ImGui::GetCursorScreenPos();
    corner.x += (room.x - frame_size.x) * 0.5f;
    ImVec2 far_corner(corner.x + frame_size.x, corner.y + frame_size.y);
    // the whole frame takes the mouse: a drag moves the map (and doesn't move the window)
    ImGui::SetCursorScreenPos(corner);
    ImGui::InvisibleButton("##map_picture", frame_size, ImGuiButtonFlags_MouseButtonLeft | ImGuiButtonFlags_MouseButtonRight | ImGuiButtonFlags_MouseButtonMiddle);
    bool picture_hovered = ImGui::IsItemHovered();
    bool picture_dragged = ImGui::IsItemActive();

    // zoom and move: another map starts whole (following Link, it keeps the zoom: a minimap)
    if (map_view_of_map != selected) {
        map_view_of_map = selected;
        if (follow != GOGGLES_MAP_FOLLOW_LINK) map_zoom = 1.0f;
        map_view_center = ImVec2(0.5f, 0.5f);
        map_view_moved_by_hand = false;
        map_view_needs_link = true;
    }
    // the picture point under screen point `at`, for the zoom and centre before a change
    auto picturePointAt = [&](ImVec2 at) {
        return ImVec2(map_view_center.x + (at.x - (corner.x + frame_size.x * 0.5f)) / (frame_size.x * map_zoom),
                      map_view_center.y + (at.y - (corner.y + frame_size.y * 0.5f)) / (frame_size.y * map_zoom));
    };
    // zooms by `factor`, keeping the picture point under `anchor` (the pointer, or the frame's middle) where it is
    auto zoomBy = [&](float factor, ImVec2 anchor) {
        float new_zoom = std::clamp(map_zoom * factor, MAP_MIN_ZOOM, MAP_MAX_ZOOM);
        if (new_zoom == map_zoom) return;
        ImVec2 anchored = picturePointAt(anchor);
        map_zoom = new_zoom;
        ImVec2 anchored_after = picturePointAt(anchor);
        map_view_center.x += anchored.x - anchored_after.x;
        map_view_center.y += anchored.y - anchored_after.y;
    };
    ImVec2 frame_middle(corner.x + frame_size.x * 0.5f, corner.y + frame_size.y * 0.5f);
    if (picture_hovered && io.MouseWheel != 0.0f) zoomBy(std::pow(1.2f, io.MouseWheel), io.MousePos);
    if (picture_dragged && (io.MouseDelta.x != 0.0f || io.MouseDelta.y != 0.0f)) {
        map_view_center.x -= io.MouseDelta.x / (frame_size.x * map_zoom);
        map_view_center.y -= io.MouseDelta.y / (frame_size.y * map_zoom);
        map_view_moved_by_hand = true;
    }
    // the keys: while the pointer is over the map, and kept from the game then (the arrows would move Link)
    bool map_window_focused = ImGui::IsWindowFocused(ImGuiFocusedFlags_RootAndChildWindows);
    if (picture_hovered && map_window_focused && !io.WantTextInput) {
        ImGui::SetNextFrameWantCaptureKeyboard(true);
        if (ImGui::IsKeyPressed(ImGuiKey_Equal) || ImGui::IsKeyPressed(ImGuiKey_KeypadAdd)) zoomBy(1.25f, frame_middle);
        if (ImGui::IsKeyPressed(ImGuiKey_Minus) || ImGui::IsKeyPressed(ImGuiKey_KeypadSubtract)) zoomBy(1.0f / 1.25f, frame_middle);
        // half the frame a second, whatever the zoom
        float step = 0.5f * io.DeltaTime / map_zoom;
        if (ImGui::IsKeyDown(ImGuiKey_LeftArrow)) map_view_center.x -= step;
        if (ImGui::IsKeyDown(ImGuiKey_RightArrow)) map_view_center.x += step;
        if (ImGui::IsKeyDown(ImGuiKey_UpArrow)) map_view_center.y -= step;
        if (ImGui::IsKeyDown(ImGuiKey_DownArrow)) map_view_center.y += step;
        if (ImGui::IsKeyDown(ImGuiKey_LeftArrow) || ImGui::IsKeyDown(ImGuiKey_RightArrow) || ImGui::IsKeyDown(ImGuiKey_UpArrow) ||
            ImGui::IsKeyDown(ImGuiKey_DownArrow)) {
            map_view_moved_by_hand = true;
        }
    }
    // following Link (unless moved by hand): a new map starts on him; then the map moves only to keep him within
    // MAP_FOLLOW_RADIUS of the frame's middle
    if (follow == GOGGLES_MAP_FOLLOW_LINK && player.on_map && !map_view_moved_by_hand) {
        if (map_view_needs_link) {
            map_view_center = ImVec2(player.x, player.y);
            map_view_needs_link = false;
        } else {
            float pixels_wide = frame_size.x * map_zoom;
            float pixels_high = frame_size.y * map_zoom;
            ImVec2 off_middle((player.x - map_view_center.x) * pixels_wide, (player.y - map_view_center.y) * pixels_high);
            float distance = std::sqrt(off_middle.x * off_middle.x + off_middle.y * off_middle.y);
            float radius = MAP_FOLLOW_RADIUS * std::min(frame_size.x, frame_size.y);
            if (distance > radius) {
                float beyond = (distance - radius) / distance;
                map_view_center.x += off_middle.x * beyond / pixels_wide;
                map_view_center.y += off_middle.y * beyond / pixels_high;
            }
        }
    }
    // the frame always stays on the picture
    float half_view = 0.5f / map_zoom;
    map_view_center.x = std::clamp(map_view_center.x, half_view, 1.0f - half_view);
    map_view_center.y = std::clamp(map_view_center.y, half_view, 1.0f - half_view);
    // the whole (zoomed) picture's place on the screen: the frame clips it
    ImVec2 picture_size(frame_size.x * map_zoom, frame_size.y * map_zoom);
    ImVec2 picture_corner(frame_middle.x - map_view_center.x * picture_size.x, frame_middle.y - map_view_center.y * picture_size.y);

    ImDrawList* draw = ImGui::GetWindowDrawList();
    draw->PushClipRect(corner, far_corner, true);
    draw->AddRectFilled(corner, far_corner, IM_COL32(18, 22, 16, 255), 4.0f);
    // GetTexRef, never ImTextureRef(texture): that picks ImGui's legacy void* constructor, which hands the driver the
    // ImTextureData's address as a descriptor set (the game crashed in the graphics driver)
    if (texture != nullptr) {
        draw->AddImage(texture->GetTexRef(), picture_corner, ImVec2(picture_corner.x + picture_size.x, picture_corner.y + picture_size.y));
    }

    // the spots: unreachable ones (Reachable only) dimmed, done ones with a checkmark; the hovered one says its name
    // the frame-fitted size (12 to 30 px, a bit larger than the game's own map pins) times the Settings window's
    // Map icon size (default 2x, so they read at a glance over the game); Link's arrow keeps the frame-fitted size
    float frame_fitted_icon_size = std::max(12.0f, std::min(30.0f, frame_size.x * 0.03f));
    float icon_size = frame_fitted_icon_size * std::clamp(settings.map_icon_scale, 1.0f, 6.0f);
    ImVec2 mouse = io.MousePos;
    size_t hovered_spot = SIZE_MAX;
    float hovered_distance = icon_size * 0.6f;
    for (size_t spot_index = 0; spot_index < spots.size(); spot_index += 1) {
        const GogglesOverlayMapSpot& spot = spots[spot_index];
        ImVec2 center(picture_corner.x + spot.x * picture_size.x, picture_corner.y + spot.y * picture_size.y);
        drawMapIcon(draw, center, icon_size, spot.icon, spot.hidden ? 0.35f : (spot.done ? 0.75f : 1.0f));
        if (spot.done) drawCheckmark(draw, center, icon_size);
        float distance = std::sqrt((mouse.x - center.x) * (mouse.x - center.x) + (mouse.y - center.y) * (mouse.y - center.y));
        if (picture_hovered && !picture_dragged && distance < hovered_distance) {
            hovered_distance = distance;
            hovered_spot = spot_index;
        }
    }
    // Link: an arrow the way he faces, over the spots
    if (player.on_map) drawPlayerArrow(draw, ImVec2(picture_corner.x + player.x * picture_size.x, picture_corner.y + player.y * picture_size.y), frame_fitted_icon_size * 1.3f, player.facing);
    draw->PopClipRect();
    // a double-click on the ground (not a spot) shows the whole map again
    if (hovered_spot == SIZE_MAX && picture_hovered && ImGui::IsMouseDoubleClicked(ImGuiMouseButton_Left)) {
        map_zoom = 1.0f;
        map_view_center = ImVec2(0.5f, 0.5f);
        map_view_moved_by_hand = false;
        map_view_needs_link = true;
    }
    if (hovered_spot != SIZE_MAX) {
        const GogglesOverlayMapSpot& spot = spots[hovered_spot];
        ImVec2 center(picture_corner.x + spot.x * picture_size.x, picture_corner.y + spot.y * picture_size.y);
        draw->AddCircle(center, icon_size * 0.8f, ImGui::ColorConvertFloat4ToU32(heading_color), 0, 2.0f);
        GogglesOverlayCheck check = {};
        bool has_check = spot.check_index != SIZE_MAX && spot.check_index < goggles_overlay_check_count();
        if (has_check) goggles_overlay_check(spot.check_index, &check);
        ImGui::BeginTooltip();
        ImGui::TextColored(heading_color, "%s", goggles_overlay_map_icon_name(spot.icon));
        if (has_check) {
            ImGui::TextUnformatted(check.location_name);
            if (check.done && check.owner_name[0] != '\0') {
                ImGui::TextColored(other_player_color, "\xE2\x9C\x93  %s (for %s)", check.item_name, check.owner_name);
            } else if (check.done) {
                ImGui::TextColored(done_color, "\xE2\x9C\x93  %s", check.item_name);
            } else {
                ImGui::TextColored(muted_color, "Double-click when done.");
            }
        } else {
            ImGui::TextColored(muted_color, "Not in this seed's checklist.");
        }
        ImGui::EndTooltip();
        if (has_check && ImGui::IsMouseDoubleClicked(ImGuiMouseButton_Left)) goggles_overlay_send(GOGGLES_MESSAGE_TOGGLE_CHECK, spot.check_index, false);
    }
    ImGui::End();
}

// A drop-down of the keys; `other_key_index` (the other key's) isn't offered, so the two keys stay apart.
bool hotkeyCombo(const char* label, size_t& hotkey_index, size_t other_key_index) {
    bool changed = false;
    std::string current_name = hotkeyName(hotkey_index);
    ImGui::SetNextItemWidth(160.0f);
    if (ImGui::BeginCombo(label, current_name.c_str())) {
        for (size_t candidate = 0; candidate < goggles_overlay_hotkey_count(); candidate += 1) {
            if (candidate == other_key_index) continue;
            std::string name = hotkeyName(candidate);
            if (ImGui::Selectable(name.c_str(), candidate == hotkey_index)) {
                hotkey_index = candidate;
                changed = true;
            }
        }
        ImGui::EndCombo();
    }
    return changed;
}

// The newest Archipelago log line the window showed last frame (the file keeps only its last lines, so a new newest
// line, not the count, says lines came): new lines scroll it to the bottom.
std::string archipelago_newest_line_shown;
// the Archipelago window's switches: which kinds of lines it shows (only how it shows them: not the model's)
bool archipelago_shows_items = true;
bool archipelago_shows_other_players_items = true;
bool archipelago_shows_chat = true;
bool archipelago_shows_server = true;

// A log line's colour by its kind (GogglesOverlayLogKind).
ImVec4 archipelagoLineColor(int kind) {
    switch (kind) {
    case GOGGLES_LOG_ERROR: return error_color;
    case GOGGLES_LOG_CLIENT:
    case GOGGLES_LOG_ITEM_OTHER: return muted_color;
    case GOGGLES_LOG_SERVER: return server_color;
    case GOGGLES_LOG_ITEM_SENT: return other_player_color;
    case GOGGLES_LOG_ITEM_RECEIVED: return heading_color;
    case GOGGLES_LOG_ITEM_OWN: return done_color;
    case GOGGLES_LOG_HINT: return hint_color;
    case GOGGLES_LOG_CHAT:
    case GOGGLES_LOG_INFO:
    default: return ImGui::GetStyleColorVec4(ImGuiCol_Text);
    }
}

// Does the Archipelago window show lines of `kind` now (its switches)? Errors always show.
bool archipelagoShowsKind(int kind) {
    switch (kind) {
    case GOGGLES_LOG_ITEM_SENT:
    case GOGGLES_LOG_ITEM_RECEIVED:
    case GOGGLES_LOG_ITEM_OWN:
    case GOGGLES_LOG_HINT: return archipelago_shows_items;
    case GOGGLES_LOG_ITEM_OTHER: return archipelago_shows_items && archipelago_shows_other_players_items;
    case GOGGLES_LOG_CHAT: return archipelago_shows_chat;
    case GOGGLES_LOG_SERVER:
    case GOGGLES_LOG_CLIENT:
    case GOGGLES_LOG_INFO: return archipelago_shows_server;
    default: return true;
    }
}

// The password typed into the bar: only until Connect hands it over (then wiped), never stored.
char archipelago_password[128] = {};
// The server address box: filled with the remembered room's address, and again whenever that changes (the window
// joined somewhere else); what the player types stays until then. Connect saves a changed one (last_room.toml).
char archipelago_server[256] = {};
std::string archipelago_server_filled_from;

// The bar's Archipelago section (the F9 key shows the bar): the overlay's own connection to the
// room (the last room's address, which can be changed here, its slot, a password typed here), so the player can join
// without keeping the randomizer window open. Only for a slot seed; the room's log stays in the Archipelago window.
void drawArchipelagoConnection(const GogglesOverlayArchipelago& client) {
    std::string room = stringOf(client.server);
    std::string slot = stringOf(client.slot_name);
    ImGui::SeparatorText("Archipelago");
    wrappedTextOf(client.status_text, ImGui::GetStyleColorVec4(ImGuiCol_Text));
    if (client.state == GOGGLES_AP_NO_ROOM) return;
    if (room != archipelago_server_filled_from) {
        snprintf(archipelago_server, sizeof(archipelago_server), "%s", room.c_str());
        archipelago_server_filled_from = room;
    }
    if (client.can_connect) {
        ImGui::SetNextItemWidth(ImGui::GetFontSize() * 12.0f);
        ImGui::InputTextWithHint("Server", "archipelago.gg:38281", archipelago_server, sizeof(archipelago_server));
        if (ImGui::IsItemHovered()) {
            ImGui::SetTooltip("The room's address and port. A room on archipelago.gg gets a new port when it is opened\n"
                              "again: type the new one here. Connect saves it for next time (the window uses it too).");
        }
        ImGui::TextColored(muted_color, "Slot: %s", slot.c_str());
        ImGui::SetNextItemWidth(ImGui::GetFontSize() * 12.0f);
        bool pressed_enter = ImGui::InputTextWithHint("##archipelago_password", "room password (if any)", archipelago_password,
            sizeof(archipelago_password), ImGuiInputTextFlags_Password | ImGuiInputTextFlags_EnterReturnsTrue);
        if (ImGui::IsItemHovered()) ImGui::SetTooltip("The room's password. It is never saved: type it each time you join.");
        ImGui::SameLine();
        if (ImGui::Button("Connect") || pressed_enter) {
            goggles_overlay_archipelago_connect(archipelago_server, archipelago_password);
            memset(archipelago_password, 0, sizeof(archipelago_password));
        }
        if (ImGui::IsItemHovered()) ImGui::SetTooltip("Join the room at the address above as %s from the game.", slot.c_str());
    }
    if (client.can_disconnect) {
        if (ImGui::Button("Disconnect")) goggles_overlay_archipelago_disconnect();
        if (ImGui::IsItemHovered()) ImGui::SetTooltip("Leave the room. The randomizer window can then join as this slot.");
    }
}

// The Archipelago window: the multiworld room's log (what was found and sent, chat), shown with the Checks and Items
// windows while the seed has one. Joining the room from the game is on the bar (drawArchipelagoConnection).
void drawArchipelagoWindow() {
    size_t line_count = goggles_overlay_archipelago_line_count();
    if (line_count == 0) {
        archipelago_newest_line_shown.clear();
        return;
    }
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x * 0.55f, io.DisplaySize.y * 0.62f)), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(std::min(640.0f, io.DisplaySize.x * 0.42f), io.DisplaySize.y * 0.3f), ImGuiCond_FirstUseEver);
    bool shown = ImGui::Begin("Archipelago");
    undockWhenBarIsDragged();
    if (!shown) {
        ImGui::End();
        return;
    }
    ImGui::Checkbox("Items", &archipelago_shows_items);
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("Items you found and were sent (gold: yours from others, blue: yours for others), and hints.");
    ImGui::SameLine();
    ImGui::BeginDisabled(!archipelago_shows_items);
    ImGui::Checkbox("Others' items", &archipelago_shows_other_players_items);
    ImGui::EndDisabled();
    if (ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) ImGui::SetTooltip("Items other players found for each other.");
    ImGui::SameLine();
    ImGui::Checkbox("Chat", &archipelago_shows_chat);
    ImGui::SameLine();
    ImGui::Checkbox("Server", &archipelago_shows_server);
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("Players joining and leaving, the connection, and what the randomizer did. Errors always show.");
    ImGui::BeginChild("archipelago_lines", ImVec2(0, 0), ImGuiChildFlags_Borders);
    // new lines scroll to the newest one, unless the player scrolled up to read older ones
    std::string newest_line = stringOf(goggles_overlay_archipelago_line(line_count - 1));
    bool lines_came = newest_line != archipelago_newest_line_shown;
    bool was_at_bottom = archipelago_newest_line_shown.empty() || ImGui::GetScrollY() >= ImGui::GetScrollMaxY() - 1.0f;
    for (size_t line_index = 0; line_index < line_count; line_index += 1) {
        int kind = goggles_overlay_archipelago_line_kind(line_index);
        if (!archipelagoShowsKind(kind)) continue;
        wrappedTextOf(goggles_overlay_archipelago_line(line_index), archipelagoLineColor(kind));
    }
    if (was_at_bottom && lines_came) ImGui::SetScrollHereY(1.0f);
    archipelago_newest_line_shown = newest_line;
    ImGui::EndChild();
    ImGui::End();
}

void drawSettingsWindow(GogglesOverlaySettings& settings, bool& settings_changed) {
    ImGuiIO& io = ImGui::GetIO();
    ImGui::SetNextWindowPos(inGameWindow(ImVec2(io.DisplaySize.x * 0.5f, io.DisplaySize.y * 0.3f)), ImGuiCond_FirstUseEver, ImVec2(0.5f, 0.0f));
    bool settings_shown = ImGui::Begin("Overlay Settings", &settings_window_open, ImGuiWindowFlags_AlwaysAutoResize);
    undockWhenBarIsDragged();
    if (!settings_shown) {
        ImGui::End();
        return;
    }
    settings_changed |= ImGui::Checkbox("Show the Checks window", &settings.show_checks_window);
    settings_changed |= ImGui::Checkbox("Show the Items window", &settings.show_items_window);
    settings_changed |= ImGui::Checkbox("Show the Notes window", &settings.show_notes_window);
    settings_changed |= ImGui::Checkbox("Show the Map window", &settings.show_map_window);
    if (ImGui::IsItemHovered()) {
        ImGui::SetTooltip("The game's maps with an icon on each check for its original item, and a checkmark once it's done.\n"
                          "Not every check has a spot yet. Shows and hides with Checks, Items and Notes (their key, and when the game starts).");
    }
    settings_changed |= ImGui::Checkbox("Show Checks, Items, Notes and Map when the game starts", &settings.visible_at_start);
    settings_changed |= hotkeyCombo("Checks, Items, Notes and Map key", settings.hotkey_index, settings.menu_hotkey_index);
    settings_changed |= hotkeyCombo("Bar and Settings key", settings.menu_hotkey_index, settings.hotkey_index);
    ImGui::SetNextItemWidth(160.0f);
    settings_changed |= ImGui::SliderFloat("Icon size", &settings.icon_size, 16.0f, 96.0f, "%.0f px");
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("The Items window's icons.");
    ImGui::SetNextItemWidth(160.0f);
    settings_changed |= ImGui::SliderFloat("Map icon size", &settings.map_icon_scale, 1.0f, 6.0f, "%.1fx");
    if (ImGui::IsItemHovered()) {
        ImGui::SetTooltip("The Map window's check icons: 1x fits the map, larger reads more easily over the game.\n"
                          "Ctrl+click to type a size.");
    }
    float opacity_percent = settings.window_opacity * 100.0f;
    ImGui::SetNextItemWidth(160.0f);
    if (ImGui::SliderFloat("Window opacity", &opacity_percent, 20.0f, 100.0f, "%.0f%%")) {
        settings.window_opacity = opacity_percent / 100.0f;
        settings_changed = true;
    }
    if (ImGui::IsItemHovered()) ImGui::SetTooltip("How solid the windows' backgrounds are: lower lets more of the game show through.");
    bool own_windows_supported = overlay_platform_supports_own_windows();
    ImGui::BeginDisabled(!own_windows_supported);
    settings_changed |= ImGui::Checkbox("Windows can leave the game window", &settings.windows_leave_game);
    ImGui::EndDisabled();
    if (ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) {
#ifdef __linux__
        // Wayland (wayland_input.cpp): the compositor moves the window, and the overlay can't see it over the game
        ImGui::SetTooltip(own_windows_supported ? "A window dragged past the game window's edge becomes a window of its own on the desktop\n"
                                                  "(on another screen too). Close it from the taskbar (or Alt+F4) to put it back inside the game."
                                                : "Only with Windows, or a game running as a native Wayland window:\nhere the windows stay inside the game window.");
#else
        ImGui::SetTooltip(own_windows_supported ? "A window dragged past the game window's edge becomes a window of its own on the desktop\n"
                                                  "(on another screen too). Drag it back over the game to put it inside again."
                                                : "Only on Windows for now: here the windows stay inside the game window.");
#endif
    }
    ImGui::TextColored(muted_color, "Drag a window's title to an edge of the game or onto another window to dock it.");
    ImGui::TextColored(muted_color, "Drag its tab or bar away to undock it.");
    ImGui::TextColored(muted_color, "Saved in overlay_settings.toml in the randomizer's folder.");
    ImGui::End();
}

} // namespace

void goggles_overlay_imgui_check_failed(const char* expression, const char* file, int line) {
    // each failed check once: one in a frame loop would fill the log
    static std::vector<std::string> already_logged;
    std::string where = std::string(file) + ":" + std::to_string(line);
    if (std::find(already_logged.begin(), already_logged.end(), where) != already_logged.end()) return;
    already_logged.push_back(where);
    logViewLine("ImGui check failed (the overlay carries on): " + std::string(expression) + " at " + where);
}

bool overlay_view_prepare(void* native_window) {
    if (!context_made) {
        std::string folder = overlay_platform_overlay_folder();
        makeContext(folder);
        model_ready = !folder.empty() && goggles_overlay_model_start(folder.c_str());
        if (model_ready) {
            goggles_overlay_view_begin();
            GogglesOverlaySettings settings = {};
            goggles_overlay_settings(&settings);
            goggles_overlay_view_end();
            trackers_visible = settings.visible_at_start;
        }
    }
    if (!model_ready) return false;
    overlay_platform_attach_window(native_window);
    overlay_platform_poll_events(native_window);

    goggles_overlay_view_begin();
    GogglesOverlaySettings settings = {};
    goggles_overlay_settings(&settings);
    goggles_overlay_view_end();
    // the key names are the model's constant texts: they stay valid after view_end
    const char* trackers_key = goggles_overlay_hotkey_name(settings.hotkey_index);
    const char* menu_key = goggles_overlay_hotkey_name(settings.menu_hotkey_index);
    bool was_visible = trackers_visible || menu_visible;
    if (overlay_platform_hotkey_pressed(overlay_hotkey_trackers, trackers_key, strlen(trackers_key), native_window)) {
        trackers_visible = !trackers_visible;
        logViewLine(stringOf(trackers_key) + " pressed: Checks, Items, Notes and Map are " + (trackers_visible ? "shown" : "hidden"));
    }
    if (overlay_platform_hotkey_pressed(overlay_hotkey_menu, menu_key, strlen(menu_key), native_window)) {
        menu_visible = !menu_visible;
        logViewLine(stringOf(menu_key) + " pressed: the bar and Settings are " + (menu_visible ? "shown" : "hidden"));
    }
    bool visible = trackers_visible || menu_visible;
    // keys held while it was hidden must not count as pressed now
    if (visible && !was_visible) ImGui::GetIO().ClearInputKeys();
    // hidden, no frames are made: windows of their own on the desktop would stay up, frozen. ImGui makes them again
    // when they show.
    if (!visible && was_visible) closeOwnDesktopWindows();
    overlay_platform_set_overlay_visible(visible);
    return visible;
}

// The model's notice (Hardcore's Death Erases the Save), at the top middle of the game for a few seconds, whether
// the overlay's windows are shown or not. It takes no clicks.
void drawNotice() {
    const char* notice = goggles_overlay_notice_text();
    if (notice[0] == '\0') return;
    const ImGuiViewport* game_view = ImGui::GetMainViewport();
    ImGui::SetNextWindowPos(ImVec2(game_view->Pos.x + game_view->Size.x * 0.5f, game_view->Pos.y + game_view->Size.y * 0.06f), ImGuiCond_Always, ImVec2(0.5f, 0.0f));
    ImGui::SetNextWindowBgAlpha(0.85f);
    const ImGuiWindowFlags notice_flags = ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoInputs |
        ImGuiWindowFlags_NoNav | ImGuiWindowFlags_NoFocusOnAppearing | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoDocking;
    if (ImGui::Begin("##goggles_notice", nullptr, notice_flags)) {
        ImGui::TextUnformatted(notice);
    }
    ImGui::End();
}

ImDrawData* overlay_view_make_frame(void* native_window, uint32_t width, uint32_t height) {
    ImGuiIO& io = ImGui::GetIO();
    overlay_platform_new_frame();
    // the picture may be another size than the window (the game renders at its own resolution): ImGui works in the
    // window's coordinates (where the mouse is), drawn scaled to the picture
    float window_width = 0.0f;
    float window_height = 0.0f;
    overlay_platform_window_size(native_window, &window_width, &window_height);
    if (window_width <= 0.0f || window_height <= 0.0f) {
        window_width = static_cast<float>(width);
        window_height = static_cast<float>(height);
    }
    io.DisplaySize = ImVec2(window_width, window_height);
    io.DisplayFramebufferScale = ImVec2(static_cast<float>(width) / window_width, static_cast<float>(height) / window_height);
    // windows of their own (the Settings switch), where the system can make them
    goggles_overlay_view_begin();
    GogglesOverlaySettings switches = {};
    goggles_overlay_settings(&switches);
    goggles_overlay_view_end();
    auto now = std::chrono::steady_clock::now();
    if (!own_windows_wait_started) {
        first_frame_time = now;
        own_windows_wait_started = true;
    }
    bool game_settled = std::chrono::duration<double>(now - first_frame_time).count() >= OWN_WINDOWS_START_DELAY_SECONDS;
    bool own_windows_wanted = switches.windows_leave_game && overlay_platform_supports_own_windows() && game_settled;
    if (own_windows_wanted && !own_windows_were_enabled) goggles_overlay_log("windows of their own: on");
    if (own_windows_wanted) {
        io.ConfigFlags |= ImGuiConfigFlags_ViewportsEnable;
    } else {
        io.ConfigFlags &= ~ImGuiConfigFlags_ViewportsEnable;
        // switched off: their desktop windows go, and the windows come back inside the game's
        if (own_windows_were_enabled) closeOwnDesktopWindows();
    }
    own_windows_were_enabled = own_windows_wanted;
    // The game may hide the system's pointer: over the game ImGui draws its own and leaves the system's alone. Over a
    // window of the overlay's own the system's pointer shows, and ImGui sets its shape (resize arrows...).
    ImGuiViewport* pointer_viewport = ImGui::GetCurrentContext()->MouseViewport;
    bool pointer_over_own_window = own_windows_wanted && pointer_viewport != nullptr && pointer_viewport != ImGui::GetMainViewport();
    #ifdef __linux__
    // over the game window the game's own pointer shows; a window of the overlay's own has none (wayland_input.cpp
    // hides the system's there), so ImGui draws one
    io.MouseDrawCursor = pointer_over_own_window;
    #else
    io.MouseDrawCursor = !pointer_over_own_window;
    #endif
    if (pointer_over_own_window) {
        io.ConfigFlags &= ~ImGuiConfigFlags_NoMouseCursorChange;
    } else {
        io.ConfigFlags |= ImGuiConfigFlags_NoMouseCursorChange;
    }
    // text grows with the window: 18 px at 1080 lines
    float font_size = std::max(14.0f, std::min(30.0f, 18.0f * window_height / 1080.0f));
    if (font_size != font_size_made_for) {
        ImGui::GetStyle().FontSizeBase = font_size;
        font_size_made_for = font_size;
    }

    goggles_overlay_view_begin();
    GogglesOverlaySettings settings = {};
    goggles_overlay_settings(&settings);
    applyWindowOpacity(settings.window_opacity);
    ImGui::NewFrame();
    // The whole picture is a dockspace: a window dragged to an edge of the game docks there (and to another window,
    // as a tab). Its middle stays empty and see-through, and clicks there go to the game.
    ImGui::DockSpaceOverViewport(0, nullptr, ImGuiDockNodeFlags_PassthruCentralNode);
    bool settings_changed = false;
    if (menu_visible) drawControlBar(settings, settings_changed);
    if (trackers_visible && settings.show_checks_window) drawChecksWindow(settings, settings_changed);
    if (trackers_visible && settings.show_items_window) drawItemsWindow(settings, settings_changed);
    if (trackers_visible && settings.show_notes_window) drawNotesWindow(settings, settings_changed);
    if (trackers_visible && settings.show_map_window) drawMapWindow(settings, settings_changed);
    if (trackers_visible) drawArchipelagoWindow();
    if (menu_visible && settings_window_open) drawSettingsWindow(settings, settings_changed);
    drawNotice();
    if (settings_changed) goggles_overlay_set_settings(&settings);
    goggles_overlay_view_end();
    ImGui::Render();
    return ImGui::GetDrawData();
}

void overlay_view_draw_own_windows() {
    // ImGui's windows of their own on the desktop: made, moved and drawn by the backends (imgui_impl_win32 and
    // imgui_impl_vulkan, which presents each on the game's queue).
    // UpdatePlatformWindows runs after every frame, windows of their own or not: ImGui checks it was called after the
    // last frame when they are switched on, and with them off it only notes the frame as finished.
    ImGui::UpdatePlatformWindows();
    if ((ImGui::GetIO().ConfigFlags & ImGuiConfigFlags_ViewportsEnable) == 0) return;
    ImGui::RenderPlatformWindowsDefault();
}
