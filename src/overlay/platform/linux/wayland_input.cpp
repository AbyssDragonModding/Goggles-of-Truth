// The overlay's native Wayland input (the other half of xcb_input.cpp).
//
// How it reads a window it didn't make: the overlay runs inside the game's process, and the Vulkan surface hook gives
// it the game's own wl_display and wl_surface. On that same connection it makes its OWN event queue and binds its OWN
// wl_seat, wl_pointer and wl_keyboard. The compositor sends pointer and keyboard events per client and focused
// surface, not per object, so these extra objects get the same events as the game's. Nothing is taken from the game.
//
// What it can't do (Wayland has no grabs): the game gets every click and key as well. While the overlay shows, a click
// on an overlay window also reaches the game, and the two show/hide keys are also seen by the game (choose keys the
// game doesn't use, such as Home or F9). Stopping that would mean intercepting the game's own libwayland calls.
//
// Threading: events are dispatched only from overlay_wayland_poll, on the render thread, with
// wl_display_dispatch_queue_pending. It never reads the socket itself (a read could wait on the game's own event
// thread); the game's thread reads it and sorts the events into each queue. So events arrive while the game keeps its
// own Wayland events flowing, which every game that takes input does.
//
// Pointer scale: Wayland reports the pointer in the surface's logical units, the picture is in pixels. They are the
// same at scale 1; for a HiDPI or fractional scale set GOGGLES_WAYLAND_SCALE (for example 2 or 1.5).
//
// Windows of their own ("Windows can leave the game window", ImGui's viewports): an overlay window dragged past the
// game window's edge becomes an xdg_toplevel of the overlay's own, on the game's connection and the overlay's queue,
// drawn by ImGui's Vulkan backend through a wl_surface Vulkan surface. Wayland gives a client no place on the desktop
// (it can't move its windows or learn where they are), so:
//   - each window of its own keeps a place in ImGui's coordinates (OwnWindow.origin) that only ImGui uses: the game
//     window is at 0,0 and the pointer over a window of its own is its origin plus the surface position;
//   - dragging such a window by its title bar hands the move to the compositor (xdg_toplevel.move): ImGui moving it
//     itself would move its picture inside the window, which the compositor never moves;
//   - closing it from the desktop (the taskbar, Alt+F4) puts it back into the game window;
//   - the menus, drop-downs and tooltips of a window of its own are xdg_popups placed on it, so they open where they
//     belong; nothing is drawn into a window before the compositor's first configure (drawing earlier is a protocol
//     error, which would end the game's connection to the compositor and so the game).
// A popup of the game window itself (one that overflows the game window) is a toplevel: the game's own xdg_surface
// isn't the overlay's to hang a popup on.
//
// libwayland-client.so.0 and libxkbcommon.so.0 are opened at run time (dlopen), like libxcb in xcb_input.cpp, so the
// overlay builds without their headers and loads where they are missing. The few protocol requests are marshalled by
// hand with wl_proxy_marshal_flags (libwayland 1.19 or newer); their opcodes are part of the protocol.

#include <dlfcn.h>
#include <sys/mman.h>
#include <unistd.h>

#include <algorithm>
#include <cfloat>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_set>
#include <vector>

#include "imgui.h"
#include "imgui_internal.h"
#include "../../overlay_model_api.h"
#include "../../overlay_platform.h"
#include "linux_wayland.h"

namespace {

// ------------------------------------------------------------------------------------ libwayland, by hand
struct wl_display;
struct wl_proxy;
struct wl_event_queue;
struct wl_interface;
struct wl_array {
    size_t size;
    size_t alloc;
    void* data;
};

constexpr uint32_t wl_marshal_flag_destroy = 1;
constexpr uint32_t wl_display_get_registry_opcode = 1;
constexpr uint32_t wl_registry_bind_opcode = 0;
constexpr uint32_t wl_seat_get_pointer_opcode = 0;
constexpr uint32_t wl_seat_get_keyboard_opcode = 1;
constexpr uint32_t wl_seat_release_opcode = 3;     // since version 5
constexpr uint32_t wl_pointer_release_opcode = 1;  // since version 3
constexpr uint32_t wl_keyboard_release_opcode = 0; // since version 3
constexpr uint32_t wl_seat_capability_pointer = 1;
constexpr uint32_t wl_seat_capability_keyboard = 2;
constexpr uint32_t wl_pointer_button_state_pressed = 1;
constexpr uint32_t wl_pointer_axis_vertical = 0;
constexpr uint32_t wl_keyboard_key_state_pressed = 1;
constexpr uint32_t wl_keyboard_keymap_format_xkb_v1 = 1;
constexpr uint32_t wanted_seat_version = 5;
constexpr uint32_t evdev_button_left = 0x110;
constexpr uint32_t evdev_button_right = 0x111;
constexpr uint32_t evdev_button_middle = 0x112;

struct WlFunctions {
    wl_event_queue* (*create_queue)(wl_display*) = nullptr;
    void (*queue_destroy)(wl_event_queue*) = nullptr;
    void* (*create_wrapper)(void*) = nullptr;
    void (*wrapper_destroy)(void*) = nullptr;
    void (*proxy_set_queue)(wl_proxy*, wl_event_queue*) = nullptr;
    int (*proxy_add_listener)(wl_proxy*, void (**)(void), void*) = nullptr;
    wl_proxy* (*marshal_flags)(wl_proxy*, uint32_t, const wl_interface*, uint32_t, uint32_t, ...) = nullptr;
    uint32_t (*proxy_get_version)(wl_proxy*) = nullptr;
    void (*proxy_destroy)(wl_proxy*) = nullptr;
    int (*dispatch_queue_pending)(wl_display*, wl_event_queue*) = nullptr;
    int (*display_flush)(wl_display*) = nullptr;
    const wl_interface* registry_interface = nullptr;
    const wl_interface* seat_interface = nullptr;
    const wl_interface* pointer_interface = nullptr;
    const wl_interface* keyboard_interface = nullptr;
    const wl_interface* compositor_interface = nullptr;
    const wl_interface* surface_interface = nullptr;
    const wl_interface* output_interface = nullptr;
};
WlFunctions wl;

// ------------------------------------------------------------------- xdg-shell (stable, version 3), by hand
// The interfaces wayland-scanner would write from xdg-shell.xml: libwayland marshals each request with them. Version
// 3 (xdg_popup.reposition, for tooltips that follow the pointer); no event of a later version is ever sent. The core
// interfaces in `types` come from libwayland-client at run time (fillXdgShellTypes).
struct WlMessageTable {
    const char* name;
    const char* signature;
    const wl_interface** types;
};
struct WlInterfaceTable {
    const char* name;
    int version;
    int method_count;
    const WlMessageTable* methods;
    int event_count;
    const WlMessageTable* events;
};
constexpr uint32_t xdg_shell_version = 3;

extern const WlInterfaceTable xdg_positioner_table;
extern const WlInterfaceTable xdg_surface_table;
extern const WlInterfaceTable xdg_toplevel_table;
extern const WlInterfaceTable xdg_popup_table;

const wl_interface* asInterface(const WlInterfaceTable& table) {
    return reinterpret_cast<const wl_interface*>(&table);
}

// no object arguments: every entry null (as long as the longest such signature)
const wl_interface* no_types[8] = {};
const wl_interface* wm_base_create_positioner_types[1] = {asInterface(xdg_positioner_table)};
const wl_interface* wm_base_get_xdg_surface_types[2] = {asInterface(xdg_surface_table), nullptr /* wl_surface */};
const wl_interface* surface_get_toplevel_types[1] = {asInterface(xdg_toplevel_table)};
const wl_interface* surface_get_popup_types[3] = {asInterface(xdg_popup_table), asInterface(xdg_surface_table), asInterface(xdg_positioner_table)};
const wl_interface* toplevel_set_parent_types[1] = {asInterface(xdg_toplevel_table)};
const wl_interface* seat_first_types[4] = {nullptr /* wl_seat */, nullptr, nullptr, nullptr};
const wl_interface* toplevel_set_fullscreen_types[1] = {nullptr /* wl_output */};
const wl_interface* popup_reposition_types[2] = {asInterface(xdg_positioner_table), nullptr};

const WlMessageTable xdg_wm_base_requests[] = {
    {"destroy", "", no_types}, {"create_positioner", "n", wm_base_create_positioner_types},
    {"get_xdg_surface", "no", wm_base_get_xdg_surface_types}, {"pong", "u", no_types}};
const WlMessageTable xdg_wm_base_events[] = {{"ping", "u", no_types}};
const WlInterfaceTable xdg_wm_base_table = {"xdg_wm_base", 3, 4, xdg_wm_base_requests, 1, xdg_wm_base_events};

const WlMessageTable xdg_positioner_requests[] = {
    {"destroy", "", no_types}, {"set_size", "ii", no_types}, {"set_anchor_rect", "iiii", no_types},
    {"set_anchor", "u", no_types}, {"set_gravity", "u", no_types}, {"set_constraint_adjustment", "u", no_types},
    {"set_offset", "ii", no_types}, {"set_reactive", "3", no_types}, {"set_parent_size", "3ii", no_types},
    {"set_parent_configure", "3u", no_types}};
const WlInterfaceTable xdg_positioner_table = {"xdg_positioner", 3, 10, xdg_positioner_requests, 0, nullptr};

const WlMessageTable xdg_surface_requests[] = {
    {"destroy", "", no_types}, {"get_toplevel", "n", surface_get_toplevel_types}, {"get_popup", "n?oo", surface_get_popup_types},
    {"set_window_geometry", "iiii", no_types}, {"ack_configure", "u", no_types}};
const WlMessageTable xdg_surface_events[] = {{"configure", "u", no_types}};
const WlInterfaceTable xdg_surface_table = {"xdg_surface", 3, 5, xdg_surface_requests, 1, xdg_surface_events};

const WlMessageTable xdg_toplevel_requests[] = {
    {"destroy", "", no_types}, {"set_parent", "?o", toplevel_set_parent_types}, {"set_title", "s", no_types},
    {"set_app_id", "s", no_types}, {"show_window_menu", "ouii", seat_first_types}, {"move", "ou", seat_first_types},
    {"resize", "ouu", seat_first_types}, {"set_max_size", "ii", no_types}, {"set_min_size", "ii", no_types},
    {"set_maximized", "", no_types}, {"unset_maximized", "", no_types}, {"set_fullscreen", "?o", toplevel_set_fullscreen_types},
    {"unset_fullscreen", "", no_types}, {"set_minimized", "", no_types}};
const WlMessageTable xdg_toplevel_events[] = {{"configure", "iia", no_types}, {"close", "", no_types}};
const WlInterfaceTable xdg_toplevel_table = {"xdg_toplevel", 3, 14, xdg_toplevel_requests, 2, xdg_toplevel_events};

const WlMessageTable xdg_popup_requests[] = {
    {"destroy", "", no_types}, {"grab", "ou", seat_first_types}, {"reposition", "3ou", popup_reposition_types}};
const WlMessageTable xdg_popup_events[] = {
    {"configure", "iiii", no_types}, {"popup_done", "", no_types}, {"repositioned", "3u", no_types}};
const WlInterfaceTable xdg_popup_table = {"xdg_popup", 3, 3, xdg_popup_requests, 3, xdg_popup_events};

// the core interfaces named in the tables above
void fillXdgShellTypes() {
    wm_base_get_xdg_surface_types[1] = wl.surface_interface;
    seat_first_types[0] = wl.seat_interface;
    toplevel_set_fullscreen_types[0] = wl.output_interface;
}

constexpr uint32_t wl_compositor_create_surface_opcode = 0;
constexpr uint32_t wl_surface_destroy_opcode = 0;
constexpr uint32_t wl_surface_commit_opcode = 6;
constexpr uint32_t wl_pointer_set_cursor_opcode = 0;
constexpr uint32_t wanted_compositor_version = 4;
constexpr uint32_t xdg_wm_base_destroy_opcode = 0;
constexpr uint32_t xdg_wm_base_create_positioner_opcode = 1;
constexpr uint32_t xdg_wm_base_get_xdg_surface_opcode = 2;
constexpr uint32_t xdg_wm_base_pong_opcode = 3;
constexpr uint32_t xdg_positioner_destroy_opcode = 0;
constexpr uint32_t xdg_positioner_set_size_opcode = 1;
constexpr uint32_t xdg_positioner_set_anchor_rect_opcode = 2;
constexpr uint32_t xdg_positioner_set_anchor_opcode = 3;
constexpr uint32_t xdg_positioner_set_gravity_opcode = 4;
constexpr uint32_t xdg_positioner_set_constraint_adjustment_opcode = 5;
constexpr uint32_t xdg_surface_destroy_opcode = 0;
constexpr uint32_t xdg_surface_get_toplevel_opcode = 1;
constexpr uint32_t xdg_surface_get_popup_opcode = 2;
constexpr uint32_t xdg_surface_ack_configure_opcode = 4;
constexpr uint32_t xdg_toplevel_destroy_opcode = 0;
constexpr uint32_t xdg_toplevel_set_title_opcode = 2;
constexpr uint32_t xdg_toplevel_set_app_id_opcode = 3;
constexpr uint32_t xdg_toplevel_move_opcode = 5;
constexpr uint32_t xdg_toplevel_set_min_size_opcode = 8;
constexpr uint32_t xdg_popup_destroy_opcode = 0;
constexpr uint32_t xdg_popup_reposition_opcode = 2;
// xdg_positioner's anchor and gravity: the popup's top-left at a point of the parent
constexpr uint32_t xdg_positioner_anchor_top_left = 5;
constexpr uint32_t xdg_positioner_gravity_bottom_right = 8;
// slide x and y: a popup that would leave the screen is pushed back onto it
constexpr uint32_t xdg_positioner_constraint_slide_xy = 3;

// ------------------------------------------------------------------------------------ xkbcommon, by hand
struct xkb_context;
struct xkb_keymap;
struct xkb_state;
constexpr int xkb_keymap_format_text_v1 = 1;
constexpr int xkb_state_mods_effective = 8;

struct XkbFunctions {
    xkb_context* (*context_new)(int) = nullptr;
    void (*context_unref)(xkb_context*) = nullptr;
    xkb_keymap* (*keymap_new_from_string)(xkb_context*, const char*, int, int) = nullptr;
    void (*keymap_unref)(xkb_keymap*) = nullptr;
    xkb_state* (*state_new)(xkb_keymap*) = nullptr;
    void (*state_unref)(xkb_state*) = nullptr;
    int (*state_update_mask)(xkb_state*, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t) = nullptr;
    uint32_t (*state_key_get_one_sym)(xkb_state*, uint32_t) = nullptr;
    int (*state_mod_name_is_active)(xkb_state*, const char*, int) = nullptr;
};
XkbFunctions xkb;

template <typename Function>
bool loadSymbol(void* library, Function& function, const char* name) {
    function = reinterpret_cast<Function>(dlsym(library, name));
    return function != nullptr;
}

bool libraries_tried = false;
bool wayland_loaded = false;
bool xkb_loaded = false;

void logWaylandLine(const std::string& line) {
    goggles_overlay_log(line.c_str());
}

// The libraries, the first time. libwayland-client is already in the process when a game runs on Wayland.
bool loadLibraries() {
    if (libraries_tried) return wayland_loaded;
    libraries_tried = true;
    void* library = dlopen("libwayland-client.so.0", RTLD_NOW | RTLD_LOCAL);
    if (library == nullptr) {
        logWaylandLine("libwayland-client.so.0 couldn't be loaded: the overlay can't read the keys or the mouse");
        return false;
    }
    wayland_loaded =
        loadSymbol(library, wl.create_queue, "wl_display_create_queue") && loadSymbol(library, wl.queue_destroy, "wl_event_queue_destroy") &&
        loadSymbol(library, wl.create_wrapper, "wl_proxy_create_wrapper") && loadSymbol(library, wl.wrapper_destroy, "wl_proxy_wrapper_destroy") &&
        loadSymbol(library, wl.proxy_set_queue, "wl_proxy_set_queue") && loadSymbol(library, wl.proxy_add_listener, "wl_proxy_add_listener") &&
        loadSymbol(library, wl.marshal_flags, "wl_proxy_marshal_flags") && loadSymbol(library, wl.proxy_get_version, "wl_proxy_get_version") &&
        loadSymbol(library, wl.proxy_destroy, "wl_proxy_destroy") && loadSymbol(library, wl.dispatch_queue_pending, "wl_display_dispatch_queue_pending") &&
        loadSymbol(library, wl.display_flush, "wl_display_flush") && loadSymbol(library, wl.registry_interface, "wl_registry_interface") &&
        loadSymbol(library, wl.seat_interface, "wl_seat_interface") && loadSymbol(library, wl.pointer_interface, "wl_pointer_interface") &&
        loadSymbol(library, wl.keyboard_interface, "wl_keyboard_interface") &&
        loadSymbol(library, wl.compositor_interface, "wl_compositor_interface") &&
        loadSymbol(library, wl.surface_interface, "wl_surface_interface") && loadSymbol(library, wl.output_interface, "wl_output_interface");
    if (wayland_loaded) fillXdgShellTypes();
    if (!wayland_loaded) {
        logWaylandLine("libwayland-client is older than 1.19 (no wl_proxy_marshal_flags): the overlay can't read the keys or the mouse");
        return false;
    }
    void* xkb_library = dlopen("libxkbcommon.so.0", RTLD_NOW | RTLD_LOCAL);
    xkb_loaded = xkb_library != nullptr && loadSymbol(xkb_library, xkb.context_new, "xkb_context_new") &&
                 loadSymbol(xkb_library, xkb.context_unref, "xkb_context_unref") &&
                 loadSymbol(xkb_library, xkb.keymap_new_from_string, "xkb_keymap_new_from_string") &&
                 loadSymbol(xkb_library, xkb.keymap_unref, "xkb_keymap_unref") && loadSymbol(xkb_library, xkb.state_new, "xkb_state_new") &&
                 loadSymbol(xkb_library, xkb.state_unref, "xkb_state_unref") && loadSymbol(xkb_library, xkb.state_update_mask, "xkb_state_update_mask") &&
                 loadSymbol(xkb_library, xkb.state_key_get_one_sym, "xkb_state_key_get_one_sym") &&
                 loadSymbol(xkb_library, xkb.state_mod_name_is_active, "xkb_state_mod_name_is_active");
    if (!xkb_loaded) logWaylandLine("libxkbcommon.so.0 couldn't be loaded: the mouse works, but the keys (and typing) don't");
    return true;
}

// ----------------------------------------------------------------------------------------------- the state
struct WaylandWindow {
    void* display;
    void* surface;
};

std::mutex windows_mutex;
std::unordered_set<WaylandWindow*> windows;

// A window of the overlay's own (an ImGui viewport other than the game window's; see the top of this file). Made,
// changed and destroyed only on the render thread, in ImGui's platform functions.
struct OwnWindow {
    ImGuiViewport* viewport = nullptr;
    wl_proxy* surface = nullptr;
    wl_proxy* xdg_surface = nullptr;
    wl_proxy* toplevel = nullptr; // a window...
    wl_proxy* popup = nullptr;    // ...or a popup of another window of the overlay's own
    OwnWindow* parent = nullptr;  // the popup's parent
    // the compositor configured it (acknowledged): only then may Vulkan attach pictures to it
    bool configured = false;
    // its place in ImGui's coordinates (the top of this file) and its size in pixels
    ImVec2 origin;
    ImVec2 size;
    // a size the compositor asked for in a configure not acknowledged yet (0 x 0: none)
    int pending_width = 0;
    int pending_height = 0;
    // ImGui moved it while the pointer was on it: ImGui is to take `origin` back once the button is up
    bool origin_to_restore = false;
    // the compositor asked to close it: it goes back into the game window
    bool back_to_game = false;
    uint32_t reposition_token = 0;
};

struct Backend {
    WaylandWindow* attached = nullptr;
    wl_display* display = nullptr;
    wl_event_queue* queue = nullptr;
    void* display_wrapper = nullptr;
    wl_proxy* registry = nullptr;
    wl_proxy* seat = nullptr;
    wl_proxy* pointer = nullptr;
    wl_proxy* keyboard = nullptr;
    // windows of their own: the globals that make them, and the windows
    wl_proxy* compositor = nullptr;
    wl_proxy* wm_base = nullptr;
    std::vector<OwnWindow*> own_windows;
    // the window of its own the pointer / keyboard is on (null: the game window, when pointer_on_game / keyboard_on_game)
    OwnWindow* pointer_window = nullptr;
    OwnWindow* keyboard_window = nullptr;
    uint32_t last_button_serial = 0;
    uint32_t seat_version = 0;

    // the pointer, in picture pixels
    bool pointer_on_game = false;
    float pointer_x = 0.0f;
    float pointer_y = 0.0f;
    uint8_t buttons = 0;
    uint8_t reported_buttons = 0;
    float wheel_x = 0.0f;
    float wheel_y = 0.0f;

    // the keyboard
    xkb_context* xkb_ctx = nullptr;
    xkb_keymap* keymap = nullptr;
    xkb_state* key_state = nullptr;
    bool keyboard_on_game = false;
    bool feed_keyboard = false;
    uint32_t hotkey_keysym[overlay_hotkey_slot_count] = {};
    std::vector<uint32_t> pressed_keysyms;

    // a held character key repeats (the compositor leaves that to each client)
    bool repeating = false;
    uint32_t repeat_key = 0;
    unsigned int repeat_character = 0;
    int32_t repeat_rate = 25;
    int32_t repeat_delay_ms = 600;
    std::chrono::steady_clock::time_point repeat_start;
    std::chrono::steady_clock::time_point repeat_last;
};
Backend backend;
bool logged_missing_input = false;

float pointerScale() {
    static float scale = [] {
        const char* text = std::getenv("GOGGLES_WAYLAND_SCALE");
        float value = text != nullptr ? static_cast<float>(std::atof(text)) : 1.0f;
        return value >= 0.25f && value <= 8.0f ? value : 1.0f;
    }();
    return scale;
}

float fixedToFloat(int32_t fixed) {
    return static_cast<float>(fixed) / 256.0f; // wl_fixed_t is 24.8
}

bool isGameSurface(wl_proxy* surface) {
    return backend.attached != nullptr && reinterpret_cast<void*>(surface) == backend.attached->surface;
}

// ---------------------------------------------------------------------------------------------- pointer
OwnWindow* ownWindowOfSurface(wl_proxy* surface) {
    if (surface == nullptr) return nullptr;
    for (OwnWindow* window : backend.own_windows) {
        if (window->surface == surface) return window;
    }
    return nullptr;
}

void onPointerEnter(void*, wl_proxy* pointer, uint32_t serial, wl_proxy* surface, int32_t x, int32_t y) {
    OwnWindow* own_window = ownWindowOfSurface(surface);
    if (own_window == nullptr && !isGameSurface(surface)) return;
    backend.pointer_on_game = true;
    backend.pointer_window = own_window;
    // windows of their own are drawn pixel for pixel: no GOGGLES_WAYLAND_SCALE there
    float scale = own_window != nullptr ? 1.0f : pointerScale();
    backend.pointer_x = fixedToFloat(x) * scale;
    backend.pointer_y = fixedToFloat(y) * scale;
    // a window of its own has no pointer picture of its own: the system's is hidden there and ImGui draws one
    // (overlay_view: MouseDrawCursor over a window of its own)
    if (own_window != nullptr) wl.marshal_flags(pointer, wl_pointer_set_cursor_opcode, nullptr, wl.proxy_get_version(pointer), 0, serial, nullptr, 0, 0);
}

void onPointerLeave(void*, wl_proxy*, uint32_t, wl_proxy* surface) {
    bool was_on = isGameSurface(surface) ? backend.pointer_window == nullptr : (backend.pointer_window != nullptr && backend.pointer_window->surface == surface);
    if (!was_on) return;
    backend.pointer_on_game = false;
    backend.pointer_window = nullptr;
}

// Why a motion or a button also means "on the game": the overlay's wl_pointer is made while the game already runs,
// usually with the pointer already over the game window, and a compositor (KWin, seen December 2026) sends a pointer
// made then no enter until the pointer leaves the window and comes back (an alt-tab). Motion and buttons go only to
// the client the pointer is over, and the overlay's objects are the game's client, so they say the same as an enter.
void notePointerOnGame() {
    if (backend.attached != nullptr) backend.pointer_on_game = true;
}

void onPointerMotion(void*, wl_proxy*, uint32_t, int32_t x, int32_t y) {
    notePointerOnGame();
    if (!backend.pointer_on_game) return;
    float scale = backend.pointer_window != nullptr ? 1.0f : pointerScale();
    backend.pointer_x = fixedToFloat(x) * scale;
    backend.pointer_y = fixedToFloat(y) * scale;
}

void onPointerButton(void*, wl_proxy*, uint32_t serial, uint32_t, uint32_t button, uint32_t state) {
    // a button without a position yet (no motion since the pointer object was made) would click at the old place
    if (!backend.pointer_on_game) return;
    // the press a compositor move (xdg_toplevel.move) is started with
    if (state == wl_pointer_button_state_pressed) backend.last_button_serial = serial;
    int index = button == evdev_button_left ? 0 : button == evdev_button_right ? 1 : button == evdev_button_middle ? 2 : -1;
    if (index < 0) return;
    if (state == wl_pointer_button_state_pressed) {
        backend.buttons = static_cast<uint8_t>(backend.buttons | (1u << index));
    } else {
        backend.buttons = static_cast<uint8_t>(backend.buttons & ~(1u << index));
    }
}

void onPointerAxis(void*, wl_proxy*, uint32_t, uint32_t axis, int32_t value) {
    if (!backend.pointer_on_game) return;
    // a wheel notch is 10 units; Wayland's down and right are positive, ImGui's wheel is up (y) and, like xcb_input.cpp's
    // buttons 6 and 7, left (x)
    float notches = fixedToFloat(value) / 10.0f;
    if (axis == wl_pointer_axis_vertical) {
        backend.wheel_y -= notches;
    } else {
        backend.wheel_x -= notches;
    }
}

void onPointerFrame(void*, wl_proxy*) {}
void onPointerAxisSource(void*, wl_proxy*, uint32_t) {}
void onPointerAxisStop(void*, wl_proxy*, uint32_t, uint32_t) {}
void onPointerAxisDiscrete(void*, wl_proxy*, uint32_t, int32_t) {}

struct PointerListener {
    void (*enter)(void*, wl_proxy*, uint32_t, wl_proxy*, int32_t, int32_t);
    void (*leave)(void*, wl_proxy*, uint32_t, wl_proxy*);
    void (*motion)(void*, wl_proxy*, uint32_t, int32_t, int32_t);
    void (*button)(void*, wl_proxy*, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*axis)(void*, wl_proxy*, uint32_t, uint32_t, int32_t);
    void (*frame)(void*, wl_proxy*);
    void (*axis_source)(void*, wl_proxy*, uint32_t);
    void (*axis_stop)(void*, wl_proxy*, uint32_t, uint32_t);
    void (*axis_discrete)(void*, wl_proxy*, uint32_t, int32_t);
};
const PointerListener pointer_listener = {onPointerEnter, onPointerLeave,      onPointerMotion,   onPointerButton,
                                          onPointerAxis,  onPointerFrame,      onPointerAxisSource, onPointerAxisStop,
                                          onPointerAxisDiscrete};

// --------------------------------------------------------------------------------------------- keyboard
void dropKeymap() {
    if (backend.key_state != nullptr) xkb.state_unref(backend.key_state);
    if (backend.keymap != nullptr) xkb.keymap_unref(backend.keymap);
    backend.key_state = nullptr;
    backend.keymap = nullptr;
}

void onKeyboardKeymap(void*, wl_proxy*, uint32_t format, int32_t fd, uint32_t size) {
    if (xkb_loaded && format == wl_keyboard_keymap_format_xkb_v1 && size > 0) {
        void* mapped = mmap(nullptr, size, PROT_READ, MAP_PRIVATE, fd, 0);
        if (mapped != MAP_FAILED) {
            if (backend.xkb_ctx == nullptr) backend.xkb_ctx = xkb.context_new(0);
            xkb_keymap* keymap = backend.xkb_ctx != nullptr
                                     ? xkb.keymap_new_from_string(backend.xkb_ctx, static_cast<const char*>(mapped), xkb_keymap_format_text_v1, 0)
                                     : nullptr;
            munmap(mapped, size);
            if (keymap != nullptr) {
                dropKeymap();
                backend.keymap = keymap;
                backend.key_state = xkb.state_new(keymap);
            }
        }
    }
    close(fd);
}

void onKeyboardEnter(void*, wl_proxy*, uint32_t, wl_proxy* surface, wl_array*) {
    backend.keyboard_window = ownWindowOfSurface(surface);
    backend.keyboard_on_game = isGameSurface(surface) || backend.keyboard_window != nullptr;
}

void onKeyboardLeave(void*, wl_proxy*, uint32_t, wl_proxy* surface) {
    OwnWindow* own_window = ownWindowOfSurface(surface);
    if (own_window != nullptr && own_window == backend.keyboard_window) backend.keyboard_window = nullptr;
    if (!isGameSurface(surface) && own_window == nullptr) return;
    backend.keyboard_on_game = false;
    backend.repeating = false;
    // keys still down when the focus goes would never be seen going up
    if (ImGui::GetCurrentContext() != nullptr) ImGui::GetIO().ClearInputKeys();
}

void onKeyboardKey(void*, wl_proxy*, uint32_t, uint32_t, uint32_t key, uint32_t state) {
    // as with the pointer (notePointerOnGame): a key goes only to the focused client, so it means the game has the
    // keyboard even when the overlay's wl_keyboard, made after the game got the focus, never had an enter
    if (backend.attached != nullptr) backend.keyboard_on_game = true;
    if (!backend.keyboard_on_game || backend.key_state == nullptr) return;
    bool pressed = state == wl_keyboard_key_state_pressed;
    uint32_t keycode = key + 8; // xkb key codes start 8 above evdev's
    uint32_t keysym = xkb.state_key_get_one_sym(backend.key_state, keycode);
    if (pressed) backend.pressed_keysyms.push_back(keysym);
    if (ImGui::GetCurrentContext() == nullptr) return;
    // the two show/hide keys are the hotkeys', not typing
    for (uint32_t hotkey : backend.hotkey_keysym) {
        if (hotkey != 0 && keysym == hotkey) return;
    }
    ImGuiIO& io = ImGui::GetIO();
    ImGuiKey imgui_key = overlay_linux_imgui_key_of(keysym);
    if (!pressed) {
        // always passed on, so a key can't stay down in ImGui
        if (imgui_key != ImGuiKey_None) io.AddKeyEvent(imgui_key, false);
        if (backend.repeating && backend.repeat_key == keycode) backend.repeating = false;
        return;
    }
    // other keys only count while a text box is being typed in (the overlay can't hold the keyboard on Wayland)
    if (!backend.feed_keyboard) return;
    bool control = xkb.state_mod_name_is_active(backend.key_state, "Control", xkb_state_mods_effective) > 0;
    io.AddKeyEvent(ImGuiMod_Ctrl, control);
    io.AddKeyEvent(ImGuiMod_Shift, xkb.state_mod_name_is_active(backend.key_state, "Shift", xkb_state_mods_effective) > 0);
    io.AddKeyEvent(ImGuiMod_Alt, xkb.state_mod_name_is_active(backend.key_state, "Mod1", xkb_state_mods_effective) > 0);
    if (imgui_key != ImGuiKey_None) io.AddKeyEvent(imgui_key, true);
    if (!control) {
        if (unsigned int character = overlay_linux_character_of(keysym)) {
            io.AddInputCharacter(character);
            backend.repeating = true;
            backend.repeat_key = keycode;
            backend.repeat_character = character;
            backend.repeat_start = std::chrono::steady_clock::now();
            backend.repeat_last = backend.repeat_start;
        }
    }
}

void onKeyboardModifiers(void*, wl_proxy*, uint32_t, uint32_t depressed, uint32_t latched, uint32_t locked, uint32_t group) {
    if (backend.key_state != nullptr) xkb.state_update_mask(backend.key_state, depressed, latched, locked, 0, 0, group);
}

void onKeyboardRepeatInfo(void*, wl_proxy*, int32_t rate, int32_t delay) {
    backend.repeat_rate = rate;
    backend.repeat_delay_ms = delay;
}

struct KeyboardListener {
    void (*keymap)(void*, wl_proxy*, uint32_t, int32_t, uint32_t);
    void (*enter)(void*, wl_proxy*, uint32_t, wl_proxy*, wl_array*);
    void (*leave)(void*, wl_proxy*, uint32_t, wl_proxy*);
    void (*key)(void*, wl_proxy*, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*modifiers)(void*, wl_proxy*, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*repeat_info)(void*, wl_proxy*, int32_t, int32_t);
};
const KeyboardListener keyboard_listener = {onKeyboardKeymap, onKeyboardEnter, onKeyboardLeave, onKeyboardKey, onKeyboardModifiers, onKeyboardRepeatInfo};

// ------------------------------------------------------------------------------------------------- seat
// A proxy's `release` request (it also destroys the proxy); older versions have none, so it is only destroyed.
void releaseProxy(wl_proxy*& proxy, uint32_t release_opcode, uint32_t release_since_version) {
    if (proxy == nullptr) return;
    uint32_t version = wl.proxy_get_version(proxy);
    if (version >= release_since_version) {
        wl.marshal_flags(proxy, release_opcode, nullptr, version, wl_marshal_flag_destroy);
    } else {
        wl.proxy_destroy(proxy);
    }
    proxy = nullptr;
}

void onSeatCapabilities(void*, wl_proxy* seat, uint32_t capabilities) {
    uint32_t version = wl.proxy_get_version(seat);
    bool has_pointer = (capabilities & wl_seat_capability_pointer) != 0;
    bool has_keyboard = (capabilities & wl_seat_capability_keyboard) != 0;
    if (has_pointer && backend.pointer == nullptr) {
        backend.pointer = wl.marshal_flags(seat, wl_seat_get_pointer_opcode, wl.pointer_interface, version, 0, nullptr);
        if (backend.pointer != nullptr) wl.proxy_add_listener(backend.pointer, reinterpret_cast<void (**)(void)>(const_cast<PointerListener*>(&pointer_listener)), nullptr);
    } else if (!has_pointer && backend.pointer != nullptr) {
        releaseProxy(backend.pointer, wl_pointer_release_opcode, 3);
        backend.pointer_on_game = false;
        backend.buttons = 0;
    }
    if (has_keyboard && backend.keyboard == nullptr) {
        backend.keyboard = wl.marshal_flags(seat, wl_seat_get_keyboard_opcode, wl.keyboard_interface, version, 0, nullptr);
        if (backend.keyboard != nullptr) wl.proxy_add_listener(backend.keyboard, reinterpret_cast<void (**)(void)>(const_cast<KeyboardListener*>(&keyboard_listener)), nullptr);
    } else if (!has_keyboard && backend.keyboard != nullptr) {
        releaseProxy(backend.keyboard, wl_keyboard_release_opcode, 3);
        backend.keyboard_on_game = false;
        backend.repeating = false;
    }
    wl.display_flush(backend.display);
}

void onSeatName(void*, wl_proxy*, const char*) {}

struct SeatListener {
    void (*capabilities)(void*, wl_proxy*, uint32_t);
    void (*name)(void*, wl_proxy*, const char*);
};
const SeatListener seat_listener = {onSeatCapabilities, onSeatName};

void onWmBasePing(void*, wl_proxy* wm_base, uint32_t serial) {
    wl.marshal_flags(wm_base, xdg_wm_base_pong_opcode, nullptr, wl.proxy_get_version(wm_base), 0, serial);
}

struct WmBaseListener {
    void (*ping)(void*, wl_proxy*, uint32_t);
};
const WmBaseListener wm_base_listener = {onWmBasePing};

void onRegistryGlobal(void*, wl_proxy* registry, uint32_t name, const char* interface_name, uint32_t version) {
    // windows of their own: wl_compositor makes their surfaces, xdg_wm_base their window roles
    if (backend.compositor == nullptr && std::strcmp(interface_name, "wl_compositor") == 0) {
        uint32_t bind_version = version < wanted_compositor_version ? version : wanted_compositor_version;
        backend.compositor = wl.marshal_flags(registry, wl_registry_bind_opcode, wl.compositor_interface, bind_version, 0, name, "wl_compositor", bind_version, nullptr);
        return;
    }
    if (backend.wm_base == nullptr && std::strcmp(interface_name, "xdg_wm_base") == 0 && version >= xdg_shell_version) {
        backend.wm_base = wl.marshal_flags(registry, wl_registry_bind_opcode, asInterface(xdg_wm_base_table), xdg_shell_version, 0, name, "xdg_wm_base", xdg_shell_version, nullptr);
        if (backend.wm_base != nullptr) wl.proxy_add_listener(backend.wm_base, reinterpret_cast<void (**)(void)>(const_cast<WmBaseListener*>(&wm_base_listener)), nullptr);
        return;
    }
    if (backend.seat != nullptr || std::strcmp(interface_name, "wl_seat") != 0) return;
    uint32_t bind_version = version < wanted_seat_version ? version : wanted_seat_version;
    backend.seat = wl.marshal_flags(registry, wl_registry_bind_opcode, wl.seat_interface, bind_version, 0, name, "wl_seat", bind_version, nullptr);
    if (backend.seat == nullptr) return;
    backend.seat_version = bind_version;
    wl.proxy_add_listener(backend.seat, reinterpret_cast<void (**)(void)>(const_cast<SeatListener*>(&seat_listener)), nullptr);
    wl.display_flush(backend.display);
}

void onRegistryGlobalRemove(void*, wl_proxy*, uint32_t) {}

struct RegistryListener {
    void (*global)(void*, wl_proxy*, uint32_t, const char*, uint32_t);
    void (*global_remove)(void*, wl_proxy*, uint32_t);
};
const RegistryListener registry_listener = {onRegistryGlobal, onRegistryGlobalRemove};

// ----------------------------------------------------------------------------------------------- start, stop
void stopBackend() {
    releaseProxy(backend.pointer, wl_pointer_release_opcode, 3);
    releaseProxy(backend.keyboard, wl_keyboard_release_opcode, 3);
    releaseProxy(backend.seat, wl_seat_release_opcode, 5);
    // windows of their own left (ImGui destroys them first; this only ends a connection that went away under them)
    for (OwnWindow* window : backend.own_windows) window->viewport->PlatformUserData = nullptr;
    backend.own_windows.clear();
    if (backend.wm_base != nullptr) wl.marshal_flags(backend.wm_base, xdg_wm_base_destroy_opcode, nullptr, wl.proxy_get_version(backend.wm_base), wl_marshal_flag_destroy);
    if (backend.compositor != nullptr) wl.proxy_destroy(backend.compositor);
    if (backend.registry != nullptr) wl.proxy_destroy(backend.registry);
    if (backend.display_wrapper != nullptr) wl.wrapper_destroy(backend.display_wrapper);
    if (backend.display != nullptr) wl.display_flush(backend.display);
    if (backend.queue != nullptr) wl.queue_destroy(backend.queue);
    if (xkb_loaded) {
        dropKeymap();
        if (backend.xkb_ctx != nullptr) xkb.context_unref(backend.xkb_ctx);
    }
    backend = Backend();
}

bool startBackend(void* display) {
    backend.display = static_cast<wl_display*>(display);
    backend.queue = wl.create_queue(backend.display);
    backend.display_wrapper = wl.create_wrapper(display);
    if (backend.queue == nullptr || backend.display_wrapper == nullptr) {
        stopBackend();
        return false;
    }
    // everything made from the wrapper lands in the overlay's own queue, never the game's
    wl.proxy_set_queue(static_cast<wl_proxy*>(backend.display_wrapper), backend.queue);
    backend.registry = wl.marshal_flags(static_cast<wl_proxy*>(backend.display_wrapper), wl_display_get_registry_opcode, wl.registry_interface, 1, 0, nullptr);
    if (backend.registry == nullptr) {
        stopBackend();
        return false;
    }
    wl.proxy_add_listener(backend.registry, reinterpret_cast<void (**)(void)>(const_cast<RegistryListener*>(&registry_listener)), nullptr);
    wl.display_flush(backend.display);
    return true;
}

// ------------------------------------------------------------------------------------- windows of their own
// ImGui's platform functions for the viewports other than the game window's (see the top of this file).

OwnWindow* ownWindowOf(ImGuiViewport* viewport) {
    return viewport != nullptr ? static_cast<OwnWindow*>(viewport->PlatformUserData) : nullptr;
}

void onToplevelConfigure(void* data, wl_proxy*, int32_t width, int32_t height, wl_array*) {
    OwnWindow* window = static_cast<OwnWindow*>(data);
    // 0 x 0: the size is the client's to choose (it keeps ImGui's)
    window->pending_width = width;
    window->pending_height = height;
}

void onToplevelClose(void* data, wl_proxy*) {
    static_cast<OwnWindow*>(data)->back_to_game = true;
}

struct ToplevelListener {
    void (*configure)(void*, wl_proxy*, int32_t, int32_t, wl_array*);
    void (*close)(void*, wl_proxy*);
};
const ToplevelListener toplevel_listener = {onToplevelConfigure, onToplevelClose};

void onPopupConfigure(void*, wl_proxy*, int32_t, int32_t, int32_t, int32_t) {}
// the compositor took the popup away (its parent went): ImGui closes it, and makes it again if it is still wanted
void onPopupDone(void* data, wl_proxy*) {
    OwnWindow* window = static_cast<OwnWindow*>(data);
    if (window->viewport != nullptr) window->viewport->PlatformRequestClose = true;
}
void onPopupRepositioned(void*, wl_proxy*, uint32_t) {}

struct PopupListener {
    void (*configure)(void*, wl_proxy*, int32_t, int32_t, int32_t, int32_t);
    void (*popup_done)(void*, wl_proxy*);
    void (*repositioned)(void*, wl_proxy*, uint32_t);
};
const PopupListener popup_listener = {onPopupConfigure, onPopupDone, onPopupRepositioned};

void onXdgSurfaceConfigure(void* data, wl_proxy* xdg_surface, uint32_t serial) {
    OwnWindow* window = static_cast<OwnWindow*>(data);
    wl.marshal_flags(xdg_surface, xdg_surface_ack_configure_opcode, nullptr, wl.proxy_get_version(xdg_surface), 0, serial);
    window->configured = true;
    // a size the compositor chose (a resize by its frame, a tiled window): ImGui takes it at its next frame
    if (window->pending_width > 0 && window->pending_height > 0 &&
        (window->pending_width != static_cast<int>(window->size.x) || window->pending_height != static_cast<int>(window->size.y))) {
        window->size = ImVec2(static_cast<float>(window->pending_width), static_cast<float>(window->pending_height));
        if (window->viewport != nullptr) window->viewport->PlatformRequestResize = true;
    }
    window->pending_width = 0;
    window->pending_height = 0;
}

struct XdgSurfaceListener {
    void (*configure)(void*, wl_proxy*, uint32_t);
};
const XdgSurfaceListener xdg_surface_listener = {onXdgSurfaceConfigure};

// A positioner placing a popup of `size` with its top-left at `offset` from its parent's top-left.
wl_proxy* makePositioner(ImVec2 offset, ImVec2 size) {
    wl_proxy* positioner = wl.marshal_flags(backend.wm_base, xdg_wm_base_create_positioner_opcode, asInterface(xdg_positioner_table),
                                            wl.proxy_get_version(backend.wm_base), 0, nullptr);
    if (positioner == nullptr) return nullptr;
    uint32_t version = wl.proxy_get_version(positioner);
    int width = std::max(1, static_cast<int>(size.x));
    int height = std::max(1, static_cast<int>(size.y));
    wl.marshal_flags(positioner, xdg_positioner_set_size_opcode, nullptr, version, 0, width, height);
    wl.marshal_flags(positioner, xdg_positioner_set_anchor_rect_opcode, nullptr, version, 0, static_cast<int>(offset.x), static_cast<int>(offset.y), 1, 1);
    wl.marshal_flags(positioner, xdg_positioner_set_anchor_opcode, nullptr, version, 0, xdg_positioner_anchor_top_left);
    wl.marshal_flags(positioner, xdg_positioner_set_gravity_opcode, nullptr, version, 0, xdg_positioner_gravity_bottom_right);
    wl.marshal_flags(positioner, xdg_positioner_set_constraint_adjustment_opcode, nullptr, version, 0, xdg_positioner_constraint_slide_xy);
    return positioner;
}

void destroyPositioner(wl_proxy* positioner) {
    if (positioner != nullptr) wl.marshal_flags(positioner, xdg_positioner_destroy_opcode, nullptr, wl.proxy_get_version(positioner), wl_marshal_flag_destroy);
}

// The window of its own a popup viewport hangs on: its parent viewport's, when that is one and already configured
// (a popup on an unmapped parent is dismissed at once). Null: it is a toplevel.
OwnWindow* popupParentOf(ImGuiViewport* viewport) {
    // a menu, drop-down or tooltip (a window lasting a moment), never a window the player drags around
    ImGuiWindow* owner = static_cast<ImGuiViewportP*>(viewport)->Window;
    if (owner == nullptr || (owner->Flags & (ImGuiWindowFlags_Popup | ImGuiWindowFlags_Tooltip | ImGuiWindowFlags_ChildMenu)) == 0) return nullptr;
    if (viewport->ParentViewportId == 0) return nullptr;
    OwnWindow* parent = ownWindowOf(ImGui::FindViewportByID(viewport->ParentViewportId));
    if (parent == nullptr || !parent->configured) return nullptr;
    return parent;
}

void platformCreateWindow(ImGuiViewport* viewport) {
    if (backend.compositor == nullptr || backend.wm_base == nullptr) return;
    OwnWindow* window = new OwnWindow();
    window->viewport = viewport;
    window->origin = viewport->Pos;
    window->size = viewport->Size;
    window->surface = wl.marshal_flags(backend.compositor, wl_compositor_create_surface_opcode, wl.surface_interface,
                                       wl.proxy_get_version(backend.compositor), 0, nullptr);
    if (window->surface != nullptr) {
        window->xdg_surface = wl.marshal_flags(backend.wm_base, xdg_wm_base_get_xdg_surface_opcode, asInterface(xdg_surface_table),
                                               wl.proxy_get_version(backend.wm_base), 0, nullptr, window->surface);
    }
    if (window->xdg_surface == nullptr) {
        if (window->surface != nullptr) wl.marshal_flags(window->surface, wl_surface_destroy_opcode, nullptr, wl.proxy_get_version(window->surface), wl_marshal_flag_destroy);
        delete window;
        return;
    }
    wl.proxy_add_listener(window->xdg_surface, reinterpret_cast<void (**)(void)>(const_cast<XdgSurfaceListener*>(&xdg_surface_listener)), window);
    uint32_t version = wl.proxy_get_version(window->xdg_surface);
    window->parent = popupParentOf(viewport);
    if (window->parent != nullptr) {
        wl_proxy* positioner = makePositioner(ImVec2(viewport->Pos.x - window->parent->origin.x, viewport->Pos.y - window->parent->origin.y), viewport->Size);
        if (positioner != nullptr) {
            window->popup = wl.marshal_flags(window->xdg_surface, xdg_surface_get_popup_opcode, asInterface(xdg_popup_table), version, 0, nullptr,
                                             window->parent->xdg_surface, positioner);
            destroyPositioner(positioner);
        }
        if (window->popup != nullptr) {
            wl.proxy_add_listener(window->popup, reinterpret_cast<void (**)(void)>(const_cast<PopupListener*>(&popup_listener)), window);
        } else {
            window->parent = nullptr;
        }
    }
    if (window->popup == nullptr) {
        window->toplevel = wl.marshal_flags(window->xdg_surface, xdg_surface_get_toplevel_opcode, asInterface(xdg_toplevel_table), version, 0, nullptr);
        if (window->toplevel != nullptr) {
            wl.proxy_add_listener(window->toplevel, reinterpret_cast<void (**)(void)>(const_cast<ToplevelListener*>(&toplevel_listener)), window);
            uint32_t toplevel_version = wl.proxy_get_version(window->toplevel);
            wl.marshal_flags(window->toplevel, xdg_toplevel_set_app_id_opcode, nullptr, toplevel_version, 0, "goggles-of-truth-overlay");
            wl.marshal_flags(window->toplevel, xdg_toplevel_set_title_opcode, nullptr, toplevel_version, 0, "Goggles of Truth");
            wl.marshal_flags(window->toplevel, xdg_toplevel_set_min_size_opcode, nullptr, toplevel_version, 0, 64, 32);
        }
    }
    // the first commit, with no picture: the compositor answers with the configure that lets it be drawn
    wl.marshal_flags(window->surface, wl_surface_commit_opcode, nullptr, wl.proxy_get_version(window->surface), 0);
    wl.display_flush(backend.display);
    backend.own_windows.push_back(window);
    viewport->PlatformUserData = window;
    viewport->PlatformHandle = window->surface;
    viewport->PlatformHandleRaw = window->surface;
    viewport->PlatformRequestResize = false;
}

void platformDestroyWindow(ImGuiViewport* viewport) {
    OwnWindow* window = ownWindowOf(viewport);
    viewport->PlatformUserData = nullptr;
    viewport->PlatformHandle = nullptr;
    viewport->PlatformHandleRaw = nullptr;
    if (window == nullptr) return;
    backend.own_windows.erase(std::remove(backend.own_windows.begin(), backend.own_windows.end(), window), backend.own_windows.end());
    if (backend.pointer_window == window) {
        backend.pointer_window = nullptr;
        backend.pointer_on_game = false;
    }
    if (backend.keyboard_window == window) backend.keyboard_window = nullptr;
    // a popup of it is ImGui's to destroy first; one left would lose its parent
    for (OwnWindow* other : backend.own_windows) {
        if (other->parent == window) other->parent = nullptr;
    }
    // the role first, then the xdg_surface, then the surface (the order xdg-shell requires)
    if (window->popup != nullptr) wl.marshal_flags(window->popup, xdg_popup_destroy_opcode, nullptr, wl.proxy_get_version(window->popup), wl_marshal_flag_destroy);
    if (window->toplevel != nullptr) wl.marshal_flags(window->toplevel, xdg_toplevel_destroy_opcode, nullptr, wl.proxy_get_version(window->toplevel), wl_marshal_flag_destroy);
    wl.marshal_flags(window->xdg_surface, xdg_surface_destroy_opcode, nullptr, wl.proxy_get_version(window->xdg_surface), wl_marshal_flag_destroy);
    wl.marshal_flags(window->surface, wl_surface_destroy_opcode, nullptr, wl.proxy_get_version(window->surface), wl_marshal_flag_destroy);
    wl.display_flush(backend.display);
    delete window;
}

void platformShowWindow(ImGuiViewport*) {}

void platformSetWindowPos(ImGuiViewport* viewport, ImVec2 position) {
    OwnWindow* window = ownWindowOf(viewport);
    if (window == nullptr) return;
    // ImGui moving a window under the pointer that is on it: its picture would run away from the pointer (the window
    // itself never moves), so `origin` stays and ImGui takes it back once the button is up
    if (backend.pointer_window == window && (backend.buttons & 1u) != 0) {
        window->origin_to_restore = true;
        return;
    }
    window->origin = position;
    if (window->popup != nullptr && window->parent != nullptr && wl.proxy_get_version(window->popup) >= 3) {
        wl_proxy* positioner = makePositioner(ImVec2(position.x - window->parent->origin.x, position.y - window->parent->origin.y), window->size);
        if (positioner != nullptr) {
            window->reposition_token += 1;
            wl.marshal_flags(window->popup, xdg_popup_reposition_opcode, nullptr, wl.proxy_get_version(window->popup), 0, positioner, window->reposition_token);
            destroyPositioner(positioner);
            wl.display_flush(backend.display);
        }
    }
}

ImVec2 platformGetWindowPos(ImGuiViewport* viewport) {
    OwnWindow* window = ownWindowOf(viewport);
    return window != nullptr ? window->origin : ImVec2(0.0f, 0.0f);
}

void platformSetWindowSize(ImGuiViewport* viewport, ImVec2 size) {
    // the client chooses its surface's size: the next picture (ImGui's Vulkan backend makes its swapchain this size) is it
    if (OwnWindow* window = ownWindowOf(viewport)) window->size = size;
}

ImVec2 platformGetWindowSize(ImGuiViewport* viewport) {
    if (viewport == ImGui::GetMainViewport()) return ImGui::GetIO().DisplaySize;
    OwnWindow* window = ownWindowOf(viewport);
    return window != nullptr ? window->size : viewport->Size;
}

// Wayland lets no client take the focus
void platformSetWindowFocus(ImGuiViewport*) {}

bool platformGetWindowFocus(ImGuiViewport* viewport) {
    if (viewport == ImGui::GetMainViewport()) return backend.keyboard_on_game && backend.keyboard_window == nullptr;
    OwnWindow* window = ownWindowOf(viewport);
    return window != nullptr && backend.keyboard_window == window;
}

bool platformGetWindowMinimized(ImGuiViewport*) {
    return false;
}

void platformSetWindowTitle(ImGuiViewport* viewport, const char* title) {
    OwnWindow* window = ownWindowOf(viewport);
    if (window == nullptr || window->toplevel == nullptr || title == nullptr) return;
    // ImGui's "Checks###checks": the part before "###" (or "##")
    std::string shown(title);
    size_t hidden = shown.find("##");
    if (hidden != std::string::npos) shown.resize(hidden);
    if (shown.empty()) shown = "Goggles of Truth";
    wl.marshal_flags(window->toplevel, xdg_toplevel_set_title_opcode, nullptr, wl.proxy_get_version(window->toplevel), 0, shown.c_str());
}

// vkCreateWaylandSurfaceKHR's create info (vulkan_wayland.h), by hand like xcb_input.cpp's
struct WaylandSurfaceInfo {
    VkStructureType sType;
    const void* pNext;
    VkFlags flags;
    void* display;
    void* surface;
};
using CreateWaylandSurfaceFunction = VkResult(VKAPI_PTR*)(VkInstance, const WaylandSurfaceInfo*, const VkAllocationCallbacks*, VkSurfaceKHR*);

// ImGui's Vulkan backend asks for a surface for each window of its own: one on its wl_surface, made through the next
// layer (as the game's own are), so the overlay's surface hook never takes it for a game window.
int platformCreateVkSurface(ImGuiViewport* viewport, ImU64 instance, const void* allocator, ImU64* surface) {
    OwnWindow* window = ownWindowOf(viewport);
    auto vk_instance = reinterpret_cast<VkInstance>(instance);
    auto next = reinterpret_cast<CreateWaylandSurfaceFunction>(overlay_layer_next_instance_proc(vk_instance, "vkCreateWaylandSurfaceKHR"));
    if (window == nullptr || next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
    WaylandSurfaceInfo info = {};
    info.sType = static_cast<VkStructureType>(1000006000); // VK_STRUCTURE_TYPE_WAYLAND_SURFACE_CREATE_INFO_KHR
    info.display = backend.display;
    info.surface = window->surface;
    VkSurfaceKHR made = VK_NULL_HANDLE;
    VkResult result = next(vk_instance, &info, static_cast<const VkAllocationCallbacks*>(allocator), &made);
    *surface = reinterpret_cast<ImU64>(made);
    return result;
}

// The game window is drawn at the game's own resolution (overlay_view sets DisplayFramebufferScale for it); a window of
// its own is drawn pixel for pixel.
ImVec2 platformFramebufferScale(ImGuiViewport* viewport) {
    if (viewport == ImGui::GetMainViewport()) return ImGui::GetIO().DisplayFramebufferScale;
    return ImVec2(1.0f, 1.0f);
}

// ImGui's Vulkan backend draws and presents every window of its own each frame: one not configured yet is skipped
// (a picture attached before the first configure is a protocol error, see the top of this file).
void (*imgui_render_window)(ImGuiViewport*, void*) = nullptr;
void (*imgui_swap_buffers)(ImGuiViewport*, void*) = nullptr;

void renderWindowOnceConfigured(ImGuiViewport* viewport, void* argument) {
    OwnWindow* window = ownWindowOf(viewport);
    if (window == nullptr || !window->configured || imgui_render_window == nullptr) return;
    imgui_render_window(viewport, argument);
}

void swapBuffersOnceConfigured(ImGuiViewport* viewport, void* argument) {
    OwnWindow* window = ownWindowOf(viewport);
    if (window == nullptr || !window->configured || imgui_swap_buffers == nullptr) return;
    imgui_swap_buffers(viewport, argument);
}

// The platform functions, once ImGui's context exists (overlay_wayland_attach), and again each frame for the
// renderer's two (ImGui's Vulkan backend sets them when it starts, and starts again for a new swapchain).
void installPlatformFunctions() {
    ImGuiIO& io = ImGui::GetIO();
    ImGuiPlatformIO& platform_io = ImGui::GetPlatformIO();
    io.BackendFlags |= ImGuiBackendFlags_PlatformHasViewports | ImGuiBackendFlags_HasMouseHoveredViewport;
    platform_io.Platform_CreateWindow = &platformCreateWindow;
    platform_io.Platform_DestroyWindow = &platformDestroyWindow;
    platform_io.Platform_ShowWindow = &platformShowWindow;
    platform_io.Platform_SetWindowPos = &platformSetWindowPos;
    platform_io.Platform_GetWindowPos = &platformGetWindowPos;
    platform_io.Platform_SetWindowSize = &platformSetWindowSize;
    platform_io.Platform_GetWindowSize = &platformGetWindowSize;
    platform_io.Platform_SetWindowFocus = &platformSetWindowFocus;
    platform_io.Platform_GetWindowFocus = &platformGetWindowFocus;
    platform_io.Platform_GetWindowMinimized = &platformGetWindowMinimized;
    platform_io.Platform_SetWindowTitle = &platformSetWindowTitle;
    platform_io.Platform_CreateVkSurface = &platformCreateVkSurface;
    platform_io.Platform_GetWindowFramebufferScale = &platformFramebufferScale;
    // the game window's own entry: ImGui wants a handle there too (the game window's, as on Windows)
    ImGuiViewport* game_view = ImGui::GetMainViewport();
    game_view->PlatformHandle = backend.attached;
    game_view->PlatformHandleRaw = backend.attached != nullptr ? backend.attached->surface : nullptr;
    // ImGui keeps new windows on a monitor: Wayland names no places, so one monitor holds every place ImGui may pick
    platform_io.Monitors.resize(0);
    ImGuiPlatformMonitor monitor;
    monitor.MainPos = monitor.WorkPos = ImVec2(-16384.0f, -16384.0f);
    monitor.MainSize = monitor.WorkSize = ImVec2(32768.0f, 32768.0f);
    monitor.DpiScale = 1.0f;
    platform_io.Monitors.push_back(monitor);
}

void guardRendererFunctions() {
    ImGuiPlatformIO& platform_io = ImGui::GetPlatformIO();
    if (platform_io.Renderer_RenderWindow != nullptr && platform_io.Renderer_RenderWindow != &renderWindowOnceConfigured) {
        imgui_render_window = platform_io.Renderer_RenderWindow;
        platform_io.Renderer_RenderWindow = &renderWindowOnceConfigured;
    }
    if (platform_io.Renderer_SwapBuffers != nullptr && platform_io.Renderer_SwapBuffers != &swapBuffersOnceConfigured) {
        imgui_swap_buffers = platform_io.Renderer_SwapBuffers;
        platform_io.Renderer_SwapBuffers = &swapBuffersOnceConfigured;
    }
}

// Once a frame, before ImGui's: what the compositor did to the windows of their own since the last frame, and a drag
// of one by its title bar handed to the compositor.
void updateOwnWindows() {
    ImGuiContext* context = ImGui::GetCurrentContext();
    if (context == nullptr) return;
    guardRendererFunctions();
    ImGuiViewport* game_view = ImGui::GetMainViewport();
    for (OwnWindow* window : backend.own_windows) {
        if (window->viewport == nullptr) continue;
        // closed from the desktop: back into the game window, near its top-left (ImGui merges a window that fits)
        if (window->back_to_game) {
            window->back_to_game = false;
            window->origin = ImVec2(game_view->Pos.x + 40.0f, game_view->Pos.y + 40.0f);
            window->viewport->PlatformRequestMove = true;
            continue;
        }
        if (window->origin_to_restore && (backend.buttons & 1u) == 0) {
            window->origin_to_restore = false;
            window->viewport->PlatformRequestMove = true;
        }
    }
    // ImGui moving a whole window of its own by its bar, with the pointer on it: the compositor moves it instead, and
    // ImGui sees the button go up (the compositor keeps the rest of the drag)
    OwnWindow* window = backend.pointer_window;
    ImGuiWindow* moving = context->MovingWindow;
    if (window != nullptr && window->toplevel != nullptr && moving != nullptr && (backend.buttons & 1u) != 0 &&
        moving->Viewport == window->viewport && moving->RootWindowDockTree == static_cast<ImGuiViewportP*>(window->viewport)->Window && backend.seat != nullptr) {
        wl.marshal_flags(window->toplevel, xdg_toplevel_move_opcode, nullptr, wl.proxy_get_version(window->toplevel), 0, backend.seat,
                         backend.last_button_serial);
        wl.display_flush(backend.display);
        backend.buttons = static_cast<uint8_t>(backend.buttons & ~1u);
        window->origin_to_restore = true;
    }
}

} // namespace

// ------------------------------------------------------------------------------------------ linux_wayland.h

void* overlay_wayland_register_surface(void* wl_display, void* wl_surface) {
    if (wl_display == nullptr || wl_surface == nullptr) return nullptr;
    std::lock_guard<std::mutex> guard(windows_mutex);
    for (WaylandWindow* window : windows) {
        if (window->display == wl_display && window->surface == wl_surface) return window;
    }
    WaylandWindow* window = new WaylandWindow{wl_display, wl_surface};
    windows.insert(window);
    return window;
}

bool overlay_wayland_owns(void* native_window) {
    if (native_window == nullptr) return false;
    std::lock_guard<std::mutex> guard(windows_mutex);
    return windows.count(static_cast<WaylandWindow*>(native_window)) != 0;
}

void overlay_wayland_forget(void* native_window) {
    WaylandWindow* window = static_cast<WaylandWindow*>(native_window);
    {
        std::lock_guard<std::mutex> guard(windows_mutex);
        if (windows.erase(window) == 0) return;
    }
    if (backend.attached == window) {
        backend.attached = nullptr;
        backend.pointer_on_game = false;
        backend.keyboard_on_game = false;
        backend.repeating = false;
    }
    delete window;
}

void overlay_wayland_attach(void* native_window) {
    if (!overlay_wayland_owns(native_window)) return;
    WaylandWindow* window = static_cast<WaylandWindow*>(native_window);
    if (window == backend.attached) return;
    if (!loadLibraries()) {
        backend.attached = window;
        return;
    }
    if (backend.display != window->display) {
        if (backend.display != nullptr) stopBackend();
        if (!startBackend(window->display)) {
            if (!logged_missing_input) {
                logged_missing_input = true;
                logWaylandLine("the overlay couldn't start reading the Wayland input: it can't read the keys or the mouse");
            }
            return;
        }
    }
    // a new game window on the same connection: the pointer and keys now count for it
    backend.attached = window;
    backend.pointer_on_game = false;
    backend.keyboard_on_game = false;
    backend.repeating = false;
    ImGui::GetIO().BackendPlatformName = "goggles_overlay_wayland";
    installPlatformFunctions();
    logWaylandLine("the game draws into a native Wayland window: the overlay reads its mouse and keys through its own wl_seat. "
                   "The game gets those clicks and keys too; set GOGGLES_WAYLAND_SCALE if the mouse is off on a HiDPI screen.");
}

void overlay_wayland_poll(bool overlay_visible) {
    if (backend.attached == nullptr || backend.queue == nullptr) return;
    backend.pressed_keysyms.clear();
    backend.feed_keyboard = overlay_visible && overlay_imgui_wants_keyboard();
    wl.dispatch_queue_pending(backend.display, backend.queue);
    wl.display_flush(backend.display);
    if (backend.repeating && backend.feed_keyboard && backend.repeat_rate > 0 && ImGui::GetCurrentContext() != nullptr) {
        auto now = std::chrono::steady_clock::now();
        auto delay = std::chrono::milliseconds(backend.repeat_delay_ms);
        auto interval = std::chrono::microseconds(1000000 / backend.repeat_rate);
        if (now - backend.repeat_start >= delay) {
            if (backend.repeat_last - backend.repeat_start < delay) backend.repeat_last = backend.repeat_start + delay;
            while (now - backend.repeat_last >= interval) {
                ImGui::GetIO().AddInputCharacter(backend.repeat_character);
                backend.repeat_last += interval;
            }
        }
    }
}

void overlay_wayland_new_frame() {
    if (ImGui::GetCurrentContext() == nullptr) return;
    ImGuiIO& io = ImGui::GetIO();
    updateOwnWindows();
    bool own_windows_on = (io.ConfigFlags & ImGuiConfigFlags_ViewportsEnable) != 0;
    if (backend.pointer_on_game && backend.pointer_window != nullptr && backend.pointer_window->viewport != nullptr) {
        // on a window of its own: its place in ImGui's coordinates plus the place on it (see the top of this file)
        OwnWindow* window = backend.pointer_window;
        io.AddMousePosEvent(window->origin.x + backend.pointer_x, window->origin.y + backend.pointer_y);
        io.AddMouseViewportEvent(window->viewport->ID);
    } else if (backend.pointer_on_game && backend.pointer_window == nullptr) {
        // the game window is at 0,0 in ImGui's coordinates
        io.AddMousePosEvent(backend.pointer_x, backend.pointer_y);
        if (own_windows_on) io.AddMouseViewportEvent(ImGui::GetMainViewport()->ID);
    } else {
        io.AddMousePosEvent(-FLT_MAX, -FLT_MAX);
        if (own_windows_on) io.AddMouseViewportEvent(0);
    }
    for (int button = 0; button < 3; button += 1) {
        bool down = (backend.buttons & (1u << button)) != 0;
        bool was_down = (backend.reported_buttons & (1u << button)) != 0;
        if (down != was_down) io.AddMouseButtonEvent(button, down);
    }
    backend.reported_buttons = backend.buttons;
    // the wheel only counts while the pointer is over an overlay window
    if ((backend.wheel_x != 0.0f || backend.wheel_y != 0.0f) && overlay_imgui_wants_mouse()) io.AddMouseWheelEvent(backend.wheel_x, backend.wheel_y);
    backend.wheel_x = 0.0f;
    backend.wheel_y = 0.0f;
}

bool overlay_wayland_hotkey_pressed(int hotkey_slot, uint32_t keysym) {
    if (hotkey_slot < 0 || hotkey_slot >= overlay_hotkey_slot_count || keysym == 0) return false;
    backend.hotkey_keysym[hotkey_slot] = keysym;
    for (uint32_t pressed : backend.pressed_keysyms) {
        if (pressed == keysym) return true;
    }
    return false;
}

bool overlay_wayland_supports_own_windows() {
    return backend.attached != nullptr && backend.compositor != nullptr && backend.wm_base != nullptr;
}
