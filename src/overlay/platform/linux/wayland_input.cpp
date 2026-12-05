// The overlay's native Wayland input (the other half of xcb_input.cpp).
//
// How it reads a window it didn't make: the overlay runs inside the game's process, and the Vulkan surface hook gives
// it the game's own wl_display and wl_surface. On that same connection it makes its OWN event queue and binds its OWN
// wl_seat, wl_pointer and wl_keyboard. The compositor sends pointer and keyboard events per client and focused
// surface, not per object, so these extra objects get the same events as the game's. Nothing is taken from the game.
//
// What it can't do (Wayland has no grabs): the game gets every click and key as well. While the overlay shows, a click
// on an overlay window also reaches the game, and the two show/hide keys are also seen by the game (choose keys the
// game doesn't use, such as Home or Insert). Stopping that would mean intercepting the game's own libwayland calls.
//
// Threading: events are dispatched only from overlay_wayland_poll, on the render thread, with
// wl_display_dispatch_queue_pending. It never reads the socket itself (a read could wait on the game's own event
// thread); the game's thread reads it and sorts the events into each queue. So events arrive while the game keeps its
// own Wayland events flowing, which every game that takes input does.
//
// Pointer scale: Wayland reports the pointer in the surface's logical units, the picture is in pixels. They are the
// same at scale 1; for a HiDPI or fractional scale set GOGGLES_WAYLAND_SCALE (for example 2 or 1.5).
//
// libwayland-client.so.0 and libxkbcommon.so.0 are opened at run time (dlopen), like libxcb in xcb_input.cpp, so the
// overlay builds without their headers and loads where they are missing. The few protocol requests are marshalled by
// hand with wl_proxy_marshal_flags (libwayland 1.19 or newer); their opcodes are part of the protocol.

#include <dlfcn.h>
#include <sys/mman.h>
#include <unistd.h>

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
};
WlFunctions wl;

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
    goggles_overlay_log(line.data(), line.size());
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
        loadSymbol(library, wl.keyboard_interface, "wl_keyboard_interface");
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

struct Backend {
    WaylandWindow* attached = nullptr;
    wl_display* display = nullptr;
    wl_event_queue* queue = nullptr;
    void* display_wrapper = nullptr;
    wl_proxy* registry = nullptr;
    wl_proxy* seat = nullptr;
    wl_proxy* pointer = nullptr;
    wl_proxy* keyboard = nullptr;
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
void onPointerEnter(void*, wl_proxy*, uint32_t, wl_proxy* surface, int32_t x, int32_t y) {
    if (!isGameSurface(surface)) return;
    backend.pointer_on_game = true;
    backend.pointer_x = fixedToFloat(x) * pointerScale();
    backend.pointer_y = fixedToFloat(y) * pointerScale();
}

void onPointerLeave(void*, wl_proxy*, uint32_t, wl_proxy* surface) {
    if (isGameSurface(surface)) backend.pointer_on_game = false;
}

void onPointerMotion(void*, wl_proxy*, uint32_t, int32_t x, int32_t y) {
    if (!backend.pointer_on_game) return;
    backend.pointer_x = fixedToFloat(x) * pointerScale();
    backend.pointer_y = fixedToFloat(y) * pointerScale();
}

void onPointerButton(void*, wl_proxy*, uint32_t, uint32_t, uint32_t button, uint32_t state) {
    if (!backend.pointer_on_game) return;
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
    backend.keyboard_on_game = isGameSurface(surface);
}

void onKeyboardLeave(void*, wl_proxy*, uint32_t, wl_proxy* surface) {
    if (!isGameSurface(surface)) return;
    backend.keyboard_on_game = false;
    backend.repeating = false;
    // keys still down when the focus goes would never be seen going up
    if (ImGui::GetCurrentContext() != nullptr) ImGui::GetIO().ClearInputKeys();
}

void onKeyboardKey(void*, wl_proxy*, uint32_t, uint32_t, uint32_t key, uint32_t state) {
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

void onRegistryGlobal(void*, wl_proxy* registry, uint32_t name, const char* interface_name, uint32_t version) {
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
    if (backend.pointer_on_game) {
        io.AddMousePosEvent(backend.pointer_x, backend.pointer_y);
    } else {
        io.AddMousePosEvent(-FLT_MAX, -FLT_MAX);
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
