// The overlay's Linux part (overlay_platform.h): which game folder has the overlay installed, the window a Vulkan
// surface draws into, the game window's input for ImGui, the two show/hide keys and the system fonts.
//
// Which window systems: X11, including a game running through XWayland (SDL's x11 video driver). A native Wayland
// window can't be read from another library in the same program (Wayland gives input only to the code that made the
// window), so on a Wayland surface the overlay stays hidden unless adapted or run under X11
// Native Wayland windows are handled by wayland_input.cpp (it binds its own wl_seat on the game's connection); this
// file keeps the X11 half and picks the half per game window (an X window id, or a handle from
// overlay_wayland_register_surface).
// (SDL_VIDEODRIVER=x11 for SDL2, SDL_VIDEO_DRIVER=x11 for SDL3).
//
// Why XCB and not Xlib: Xlib reports a failed request (such as grabbing a key another program already grabbed) to one
// error handler for the whole program, and its default handler closes the program; replacing it would take it away
// from the game. XCB returns each request's error to the code that made it. libxcb.so.1 is opened at run time
// (dlopen), so the overlay builds without X11 headers and loads on systems without X11 (it then just stays hidden).
//
// Input, on the overlay's own connection to the X server (never the game's):
//   - the two keys: passive key grabs on the game window, so a press comes to the overlay and not to the game (it only
//     fires while the game window has the keyboard focus);
//   - the mouse: the pointer's position and buttons are read each frame (QueryPointer); while ImGui wants the mouse
//     (the pointer is over an overlay window) the overlay grabs the pointer, so clicks and the wheel come to it and
//     not to the game;
//   - typing: while a text box (the area filter, the notes) is being typed in, the overlay grabs the keyboard and
//     turns key presses into ImGui keys and characters (the keyboard map read once from the server).
// Everything runs on the game's render thread, inside vkQueuePresentKHR: the connection isn't shared.

#include <dlfcn.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#include "imgui.h"
#include "../../overlay_model_api.h"
#include "../../overlay_platform.h"
#include "linux_wayland.h"

namespace {

    // ---------------------------------------------------------------------------------------------- XCB, by hand
    // The few XCB types and functions used, as libxcb declares them (xcb/xproto.h, xcb/xcb.h); their layout is part of
    // the X11 protocol and doesn't change.

    struct xcb_connection_t;
    struct xcb_cookie_t {
        unsigned int sequence;
    };
    struct xcb_generic_error_t {
        uint8_t response_type;
        uint8_t error_code;
        uint16_t sequence;
        uint32_t resource_id;
        uint16_t minor_code;
        uint8_t major_code;
        uint8_t pad0;
        uint32_t pad[5];
        uint32_t full_sequence;
    };
    struct xcb_generic_event_t {
        uint8_t response_type;
        uint8_t pad0;
        uint16_t sequence;
        uint32_t pad[7];
        uint32_t full_sequence;
    };
    // KeyPress, KeyRelease, ButtonPress and ButtonRelease share this layout (`detail` is the key code or button)
    struct xcb_input_event_t {
        uint8_t response_type;
        uint8_t detail;
        uint16_t sequence;
        uint32_t time;
        uint32_t root;
        uint32_t event;
        uint32_t child;
        int16_t root_x;
        int16_t root_y;
        int16_t event_x;
        int16_t event_y;
        uint16_t state;
        uint8_t same_screen;
        uint8_t pad0;
    };
    struct xcb_query_pointer_reply_t {
        uint8_t response_type;
        uint8_t same_screen;
        uint16_t sequence;
        uint32_t length;
        uint32_t root;
        uint32_t child;
        int16_t root_x;
        int16_t root_y;
        int16_t win_x;
        int16_t win_y;
        uint16_t mask;
        uint8_t pad0[2];
    };
    struct xcb_get_geometry_reply_t {
        uint8_t response_type;
        uint8_t depth;
        uint16_t sequence;
        uint32_t length;
        uint32_t root;
        int16_t x;
        int16_t y;
        uint16_t width;
        uint16_t height;
        uint16_t border_width;
        uint8_t pad0[2];
    };
    struct xcb_grab_reply_t {
        uint8_t response_type;
        uint8_t status;
        uint16_t sequence;
        uint32_t length;
    };
    struct xcb_get_keyboard_mapping_reply_t {
        uint8_t response_type;
        uint8_t keysyms_per_keycode;
        uint16_t sequence;
        uint32_t length;
        uint8_t pad0[24];
        // followed by `length` keysyms (uint32)
    };
    struct xcb_setup_t {
        uint8_t status;
        uint8_t pad0;
        uint16_t protocol_major_version;
        uint16_t protocol_minor_version;
        uint16_t length;
        uint32_t release_number;
        uint32_t resource_id_base;
        uint32_t resource_id_mask;
        uint32_t motion_buffer_size;
        uint16_t vendor_len;
        uint16_t maximum_request_length;
        uint8_t roots_len;
        uint8_t pixmap_formats_len;
        uint8_t image_byte_order;
        uint8_t bitmap_format_bit_order;
        uint8_t bitmap_format_scanline_unit;
        uint8_t bitmap_format_scanline_pad;
        uint8_t min_keycode;
        uint8_t max_keycode;
        uint8_t pad1[4];
    };

    constexpr uint8_t xcb_key_press = 2;
    constexpr uint8_t xcb_key_release = 3;
    constexpr uint8_t xcb_button_press = 4;
    constexpr uint16_t xcb_event_mask_button_press = 4;
    constexpr uint16_t xcb_event_mask_button_release = 8;
    constexpr uint16_t xcb_event_mask_pointer_motion = 64;
    constexpr uint8_t xcb_grab_mode_async = 1;
    constexpr uint16_t xcb_mod_mask_any = 32768;
    constexpr uint16_t xcb_mod_mask_shift = 1;
    constexpr uint16_t xcb_mod_mask_lock = 2;
    constexpr uint16_t xcb_mod_mask_control = 4;
    constexpr uint16_t xcb_mod_mask_alt = 8;
    constexpr uint16_t xcb_button_mask_1 = 256;
    constexpr uint16_t xcb_button_mask_2 = 512;
    constexpr uint16_t xcb_button_mask_3 = 1024;
    constexpr uint8_t xcb_grab_status_success = 0;
    constexpr uint32_t xcb_current_time = 0;
    constexpr uint32_t xcb_none = 0;

    struct XcbFunctions {
        void* library = nullptr;
        xcb_connection_t* (*connect)(const char*, int*) = nullptr;
        int (*connection_has_error)(xcb_connection_t*) = nullptr;
        void (*disconnect)(xcb_connection_t*) = nullptr;
        int (*flush)(xcb_connection_t*) = nullptr;
        const xcb_setup_t* (*get_setup)(xcb_connection_t*) = nullptr;
        xcb_generic_event_t* (*poll_for_event)(xcb_connection_t*) = nullptr;
        xcb_generic_error_t* (*request_check)(xcb_connection_t*, xcb_cookie_t) = nullptr;
        xcb_cookie_t (*query_pointer)(xcb_connection_t*, uint32_t) = nullptr;
        xcb_query_pointer_reply_t* (*query_pointer_reply)(xcb_connection_t*, xcb_cookie_t, xcb_generic_error_t**) = nullptr;
        xcb_cookie_t (*get_geometry)(xcb_connection_t*, uint32_t) = nullptr;
        xcb_get_geometry_reply_t* (*get_geometry_reply)(xcb_connection_t*, xcb_cookie_t, xcb_generic_error_t**) = nullptr;
        xcb_cookie_t (*grab_pointer)(xcb_connection_t*, uint8_t, uint32_t, uint16_t, uint8_t, uint8_t, uint32_t, uint32_t, uint32_t) = nullptr;
        xcb_grab_reply_t* (*grab_pointer_reply)(xcb_connection_t*, xcb_cookie_t, xcb_generic_error_t**) = nullptr;
        xcb_cookie_t (*ungrab_pointer)(xcb_connection_t*, uint32_t) = nullptr;
        xcb_cookie_t (*grab_keyboard)(xcb_connection_t*, uint8_t, uint32_t, uint32_t, uint8_t, uint8_t) = nullptr;
        xcb_grab_reply_t* (*grab_keyboard_reply)(xcb_connection_t*, xcb_cookie_t, xcb_generic_error_t**) = nullptr;
        xcb_cookie_t (*ungrab_keyboard)(xcb_connection_t*, uint32_t) = nullptr;
        xcb_cookie_t (*grab_key_checked)(xcb_connection_t*, uint8_t, uint32_t, uint16_t, uint8_t, uint8_t, uint8_t) = nullptr;
        xcb_cookie_t (*ungrab_key)(xcb_connection_t*, uint8_t, uint32_t, uint16_t) = nullptr;
        xcb_cookie_t (*get_keyboard_mapping)(xcb_connection_t*, uint8_t, uint8_t) = nullptr;
        xcb_get_keyboard_mapping_reply_t* (*get_keyboard_mapping_reply)(xcb_connection_t*, xcb_cookie_t, xcb_generic_error_t**) = nullptr;
    };

    XcbFunctions xcb;

    template <typename Function>
    bool loadXcbFunction(Function& function, const char* name) {
        function = reinterpret_cast<Function>(dlsym(xcb.library, name));
        return function != nullptr;
    }

    // libxcb.so.1 and every function above, the first time; false when there is no X11 library (no input then).
    bool loadXcb() {
        if (xcb.library != nullptr) return true;
        void* library = dlopen("libxcb.so.1", RTLD_NOW | RTLD_LOCAL);
        if (library == nullptr) return false;
        xcb.library = library;
        bool loaded = loadXcbFunction(xcb.connect, "xcb_connect") && loadXcbFunction(xcb.connection_has_error, "xcb_connection_has_error") &&
        loadXcbFunction(xcb.disconnect, "xcb_disconnect") && loadXcbFunction(xcb.flush, "xcb_flush") &&
        loadXcbFunction(xcb.get_setup, "xcb_get_setup") && loadXcbFunction(xcb.poll_for_event, "xcb_poll_for_event") &&
        loadXcbFunction(xcb.request_check, "xcb_request_check") && loadXcbFunction(xcb.query_pointer, "xcb_query_pointer") &&
        loadXcbFunction(xcb.query_pointer_reply, "xcb_query_pointer_reply") && loadXcbFunction(xcb.get_geometry, "xcb_get_geometry") &&
        loadXcbFunction(xcb.get_geometry_reply, "xcb_get_geometry_reply") && loadXcbFunction(xcb.grab_pointer, "xcb_grab_pointer") &&
        loadXcbFunction(xcb.grab_pointer_reply, "xcb_grab_pointer_reply") && loadXcbFunction(xcb.ungrab_pointer, "xcb_ungrab_pointer") &&
        loadXcbFunction(xcb.grab_keyboard, "xcb_grab_keyboard") && loadXcbFunction(xcb.grab_keyboard_reply, "xcb_grab_keyboard_reply") &&
        loadXcbFunction(xcb.ungrab_keyboard, "xcb_ungrab_keyboard") && loadXcbFunction(xcb.grab_key_checked, "xcb_grab_key_checked") &&
        loadXcbFunction(xcb.ungrab_key, "xcb_ungrab_key") && loadXcbFunction(xcb.get_keyboard_mapping, "xcb_get_keyboard_mapping") &&
        loadXcbFunction(xcb.get_keyboard_mapping_reply, "xcb_get_keyboard_mapping_reply");
        if (!loaded) {
            dlclose(library);
            xcb.library = nullptr;
        }
        return loaded;
    }

    // ------------------------------------------------------------------------------------------------ the state

    enum class SurfaceKind {
        None,
        X11,
        Wayland,
    };

    struct SurfaceTarget {
        SurfaceKind kind = SurfaceKind::None;
        uint32_t x11_window = 0;
        // Wayland: the handle overlay_wayland_register_surface made for the surface (what the rest of the overlay holds)
        void* wayland_window = nullptr;
    };

    bool isWaylandNativeWindow(void* native_window) {
        return overlay_wayland_owns(native_window);
    }

    uint32_t x11WindowFromNative(void* native_window) {
        if (native_window == nullptr || isWaylandNativeWindow(native_window)) return 0;
        return static_cast<uint32_t>(reinterpret_cast<uintptr_t>(native_window));
    }

    std::recursive_mutex imgui_mutex;
    std::mutex surface_mutex;
    // surface -> target window kind and X11 window id (when X11)
    std::unordered_map<uint64_t, SurfaceTarget> target_of_surface;
    bool logged_wayland_surface = false;
    // the attached game window is a native Wayland one: the input comes from wayland_input.cpp, not from X
    bool wayland_active = false;

    xcb_connection_t* connection = nullptr;
    uint32_t attached_window = 0;
    bool overlay_visible = false;
    bool imgui_wants_mouse = false;
    bool imgui_wants_keyboard = false;
    bool pointer_grabbed = false;
    bool keyboard_grabbed = false;
    uint16_t last_button_mask = 0;
    std::chrono::steady_clock::time_point last_frame_time;
    bool has_last_frame_time = false;

    // the keyboard map: keysyms_per_keycode keysyms for each key code from min_keycode
    uint8_t min_keycode = 8;
    uint8_t keysyms_per_keycode = 0;
    std::vector<uint32_t> keyboard_map;

    // per hotkey: the key code grabbed (0: none yet), whether it is held, and a press not handed out yet
    uint8_t hotkey_keycode[overlay_hotkey_slot_count] = {};
    bool hotkey_held[overlay_hotkey_slot_count] = {};
    bool hotkey_press_waiting[overlay_hotkey_slot_count] = {};

    // OverlaySettings.hotkey_names -> X keysyms (keysymdef.h)
    struct NamedKey {
        const char* name;
        uint32_t keysym;
    };
    const NamedKey hotkey_keysyms[] = {
        {"Home", 0xff50},   {"End", 0xff57},  {"Delete", 0xffff}, {"Page Up", 0xff55}, {"Page Down", 0xff56},
        {"Pause", 0xff13},  {"Scroll Lock", 0xff14}, {"F1", 0xffbe}, {"F2", 0xffbf},   {"F3", 0xffc0},      {"F4", 0xffc1},
        {"F5", 0xffc2},     {"F6", 0xffc3},   {"F7", 0xffc4},     {"F8", 0xffc5},     {"F9", 0xffc6},      {"F10", 0xffc7},
        {"F11", 0xffc8},    {"F12", 0xffc9},
    };

    void logPlatformLine(const std::string& line) {
        goggles_overlay_log(line.c_str());
    }

    bool isFile(const std::string& path) {
        struct stat info;
        return stat(path.c_str(), &info) == 0 && S_ISREG(info.st_mode);
    }

    std::string folderOf(const std::string& path) {
        size_t separator = path.find_last_of('/');
        return separator == std::string::npos ? std::string() : path.substr(0, separator);
    }

    // --------------------------------------------------------------------------------------------- keyboard map

    void readKeyboardMap() {
        if (connection == nullptr || !keyboard_map.empty()) return;
        const xcb_setup_t* setup = xcb.get_setup(connection);
        if (setup == nullptr) return;
        min_keycode = setup->min_keycode;
        uint8_t count = static_cast<uint8_t>(setup->max_keycode - setup->min_keycode + 1);
        xcb_get_keyboard_mapping_reply_t* reply = xcb.get_keyboard_mapping_reply(connection, xcb.get_keyboard_mapping(connection, min_keycode, count), nullptr);
        if (reply == nullptr) return;
        keysyms_per_keycode = reply->keysyms_per_keycode;
        const uint32_t* keysyms = reinterpret_cast<const uint32_t*>(reply + 1);
        keyboard_map.assign(keysyms, keysyms + reply->length);
        std::free(reply);
    }

    // The keysym of key code `keycode`, shifted or not (0 when unknown).
    uint32_t keysymOf(uint8_t keycode, bool shifted) {
        if (keysyms_per_keycode == 0 || keycode < min_keycode) return 0;
        size_t row = static_cast<size_t>(keycode - min_keycode) * keysyms_per_keycode;
        if (row + 1 >= keyboard_map.size()) return 0;
        uint32_t unshifted = keyboard_map[row];
        uint32_t with_shift = keysyms_per_keycode > 1 ? keyboard_map[row + 1] : 0;
        if (shifted && with_shift != 0) return with_shift;
        // a letter key lists only its small letter: shift makes it a capital
        if (shifted && unshifted >= 'a' && unshifted <= 'z') return unshifted - 'a' + 'A';
        return unshifted;
    }

    // The first key code giving `keysym` without shift (0 when none does).
    uint8_t keycodeOf(uint32_t keysym) {
        if (keysyms_per_keycode == 0) return 0;
        for (size_t row = 0; row * keysyms_per_keycode < keyboard_map.size(); row += 1) {
            if (keyboard_map[row * keysyms_per_keycode] == keysym) return static_cast<uint8_t>(min_keycode + row);
        }
        return 0;
    }

    // The ImGui key of an X keysym (the keys a text box uses), or ImGuiKey_None.
    ImGuiKey imguiKeyOf(uint32_t keysym) {
        switch (keysym) {
            case 0xff08: return ImGuiKey_Backspace;
            case 0xff09: return ImGuiKey_Tab;
            case 0xff0d: return ImGuiKey_Enter;
            case 0xff8d: return ImGuiKey_KeypadEnter;
            case 0xff1b: return ImGuiKey_Escape;
            case 0xffff: return ImGuiKey_Delete;
            case 0xff50: return ImGuiKey_Home;
            case 0xff57: return ImGuiKey_End;
            case 0xff51: return ImGuiKey_LeftArrow;
            case 0xff52: return ImGuiKey_UpArrow;
            case 0xff53: return ImGuiKey_RightArrow;
            case 0xff54: return ImGuiKey_DownArrow;
            case 0xff55: return ImGuiKey_PageUp;
            case 0xff56: return ImGuiKey_PageDown;
            case 0xffe1: return ImGuiKey_LeftShift;
            case 0xffe2: return ImGuiKey_RightShift;
            case 0xffe3: return ImGuiKey_LeftCtrl;
            case 0xffe4: return ImGuiKey_RightCtrl;
            case 0xffe9: return ImGuiKey_LeftAlt;
            case 0xffea: return ImGuiKey_RightAlt;
            default: break;
        }
        if (keysym >= 'a' && keysym <= 'z') return static_cast<ImGuiKey>(ImGuiKey_A + (keysym - 'a'));
        if (keysym >= 'A' && keysym <= 'Z') return static_cast<ImGuiKey>(ImGuiKey_A + (keysym - 'A'));
        return ImGuiKey_None;
    }

    // The character a keysym types (0 for none): Latin-1 keysyms are their character, 0x01xxxxxx keysyms Unicode ones.
    unsigned int characterOf(uint32_t keysym) {
        if ((keysym >= 0x20 && keysym <= 0x7e) || (keysym >= 0xa0 && keysym <= 0xff)) return keysym;
        if ((keysym & 0xff000000u) == 0x01000000u) return keysym & 0x00ffffffu;
        return 0;
    }

    // ------------------------------------------------------------------------------------------------- grabs

    void releaseGrabs() {
        if (connection == nullptr) return;
        if (pointer_grabbed) xcb.ungrab_pointer(connection, xcb_current_time);
        if (keyboard_grabbed) xcb.ungrab_keyboard(connection, xcb_current_time);
        pointer_grabbed = false;
        keyboard_grabbed = false;
        xcb.flush(connection);
    }

    // The pointer and keyboard grabs follow what ImGui wanted at the end of the last frame.
    void followImGuiWants() {
        if (connection == nullptr || attached_window == 0) return;
        bool want_pointer = overlay_visible && imgui_wants_mouse;
        bool want_keyboard = overlay_visible && imgui_wants_keyboard;
        if (want_pointer && !pointer_grabbed) {
            uint16_t mask = xcb_event_mask_button_press | xcb_event_mask_button_release | xcb_event_mask_pointer_motion;
            xcb_grab_reply_t* reply = xcb.grab_pointer_reply(connection,
                                                             xcb.grab_pointer(connection, 0, attached_window, mask, xcb_grab_mode_async, xcb_grab_mode_async, xcb_none, xcb_none, xcb_current_time),
                                                             nullptr);
            // the game may hold its own grab (a captured mouse): then its clicks stay the game's
            pointer_grabbed = reply != nullptr && reply->status == xcb_grab_status_success;
            std::free(reply);
        } else if (!want_pointer && pointer_grabbed) {
            xcb.ungrab_pointer(connection, xcb_current_time);
            pointer_grabbed = false;
        }
        if (want_keyboard && !keyboard_grabbed) {
            xcb_grab_reply_t* reply = xcb.grab_keyboard_reply(connection, xcb.grab_keyboard(connection, 0, attached_window, xcb_current_time, xcb_grab_mode_async, xcb_grab_mode_async), nullptr);
            keyboard_grabbed = reply != nullptr && reply->status == xcb_grab_status_success;
            std::free(reply);
        } else if (!want_keyboard && keyboard_grabbed) {
            xcb.ungrab_keyboard(connection, xcb_current_time);
            keyboard_grabbed = false;
        }
        xcb.flush(connection);
    }

    void handleKeyEvent(const xcb_input_event_t& event, bool pressed, bool is_repeat) {
        for (int slot = 0; slot < overlay_hotkey_slot_count; slot += 1) {
            if (hotkey_keycode[slot] == 0 || event.detail != hotkey_keycode[slot]) continue;
            if (pressed && !hotkey_held[slot]) hotkey_press_waiting[slot] = true;
            if (!is_repeat) hotkey_held[slot] = pressed;
            return;
        }
        // other keys only reach the overlay while it holds the keyboard (a text box is being typed in)
        if (!overlay_visible || ImGui::GetCurrentContext() == nullptr) return;
        ImGuiIO& io = ImGui::GetIO();
        io.AddKeyEvent(ImGuiMod_Ctrl, (event.state & xcb_mod_mask_control) != 0);
        io.AddKeyEvent(ImGuiMod_Shift, (event.state & xcb_mod_mask_shift) != 0);
        io.AddKeyEvent(ImGuiMod_Alt, (event.state & xcb_mod_mask_alt) != 0);
        bool shifted = ((event.state & xcb_mod_mask_shift) != 0) != ((event.state & xcb_mod_mask_lock) != 0);
        uint32_t keysym = keysymOf(event.detail, shifted);
        ImGuiKey key = imguiKeyOf(keysym);
        if (key != ImGuiKey_None) io.AddKeyEvent(key, pressed);
        if (pressed && (event.state & xcb_mod_mask_control) == 0) {
            if (unsigned int character = characterOf(keysym)) io.AddInputCharacter(character);
        }
    }

    // The fonts folders a Linux system keeps fonts in, for `file_name`.
    std::string systemFont(const std::vector<const char*>& candidates) {
        for (const char* candidate : candidates) {
            if (isFile(candidate)) return candidate;
        }
        return "";
    }

    void rememberX11Surface(VkSurfaceKHR surface, uint32_t window) {
        if (window == 0) return;
        std::lock_guard<std::mutex> guard(surface_mutex);
        target_of_surface[reinterpret_cast<uint64_t>(surface)] = SurfaceTarget{SurfaceKind::X11, window};
    }

    void rememberWaylandSurface(VkSurfaceKHR surface, void* wayland_window) {
        std::lock_guard<std::mutex> guard(surface_mutex);
        SurfaceTarget target;
        target.kind = SurfaceKind::Wayland;
        target.wayland_window = wayland_window;
        target_of_surface[reinterpret_cast<uint64_t>(surface)] = target;
    }

} // namespace

// ------------------------------------------------------------------------------------------ linux_wayland.h
// X keysyms are what xkbcommon hands out too, so wayland_input.cpp shares these tables.

ImGuiKey overlay_linux_imgui_key_of(uint32_t keysym) {
    return imguiKeyOf(keysym);
}

unsigned int overlay_linux_character_of(uint32_t keysym) {
    return characterOf(keysym);
}

uint32_t overlay_linux_hotkey_keysym(const char* key_name, size_t name_length) {
    for (const NamedKey& key : hotkey_keysyms) {
        if (std::strlen(key.name) == name_length && std::memcmp(key.name, key_name, name_length) == 0) return key.keysym;
    }
    return 0;
}

// ------------------------------------------------------------------------------------- overlay_platform.h

std::string overlay_platform_library_folder() {
    Dl_info info;
    if (dladdr(reinterpret_cast<void*>(&overlay_platform_library_folder), &info) == 0 || info.dli_fname == nullptr) return "";
    return folderOf(info.dli_fname);
}

std::string overlay_platform_overlay_folder() {
    // the game folders the overlay may be installed in: next to an AppImage (Triforce on Linux; the program itself is
    // then inside the mounted image), next to the program, or one folder up (Longshot's program is bin/longshot)
    std::vector<std::string> candidates;
    // the start script Install to game writes (play_with_goggles_overlay.sh) names the folder itself
    if (const char* named = std::getenv("GOGGLES_OVERLAY_FOLDER")) {
        if (named[0] != '\0' && isFile(std::string(named) + "/overlay_config.toml")) return named;
    }
    if (const char* appimage = std::getenv("APPIMAGE")) candidates.push_back(folderOf(appimage));
    char program[PATH_MAX];
    ssize_t length = readlink("/proc/self/exe", program, sizeof(program) - 1);
    if (length > 0) {
        program[length] = '\0';
        std::string program_folder = folderOf(program);
        candidates.push_back(program_folder);
        candidates.push_back(folderOf(program_folder));
    }
    for (const std::string& game_folder : candidates) {
        if (game_folder.empty()) continue;
        std::string overlay_folder = game_folder + "/goggles_overlay";
        if (isFile(overlay_folder + "/overlay_config.toml")) return overlay_folder;
    }
    return "";
}

namespace {

    // VkXlibSurfaceCreateInfoKHR, VkXcbSurfaceCreateInfoKHR (vulkan_xlib.h, vulkan_xcb.h), without the X11 headers
    struct XlibSurfaceCreateInfo {
        VkStructureType sType;
        const void* pNext;
        VkFlags flags;
        void* display;
        unsigned long window;
    };
    struct XcbSurfaceCreateInfo {
        VkStructureType sType;
        const void* pNext;
        VkFlags flags;
        xcb_connection_t* connection;
        uint32_t window;
    };
    using CreateXlibSurface = VkResult(VKAPI_PTR*)(VkInstance, const XlibSurfaceCreateInfo*, const VkAllocationCallbacks*, VkSurfaceKHR*);
    using CreateXcbSurface = VkResult(VKAPI_PTR*)(VkInstance, const XcbSurfaceCreateInfo*, const VkAllocationCallbacks*, VkSurfaceKHR*);
    // VkWaylandSurfaceCreateInfoKHR (vulkan_wayland.h), without the Wayland headers
    struct WaylandSurfaceCreateInfo {
        VkStructureType sType;
        const void* pNext;
        VkFlags flags;
        void* display;
        void* surface;
    };
    using CreateWaylandSurface = VkResult(VKAPI_PTR*)(VkInstance, const WaylandSurfaceCreateInfo*, const VkAllocationCallbacks*, VkSurfaceKHR*);

    VKAPI_ATTR VkResult VKAPI_CALL hookedCreateXlibSurface(VkInstance instance, const XlibSurfaceCreateInfo* create_info, const VkAllocationCallbacks* allocator,
                                                           VkSurfaceKHR* surface) {
        auto next = reinterpret_cast<CreateXlibSurface>(overlay_layer_next_instance_proc(instance, "vkCreateXlibSurfaceKHR"));
        if (next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
        VkResult result = next(instance, create_info, allocator, surface);
        if (result == VK_SUCCESS) rememberX11Surface(*surface, static_cast<uint32_t>(create_info->window));
        return result;
    }

    VKAPI_ATTR VkResult VKAPI_CALL hookedCreateXcbSurface(VkInstance instance, const XcbSurfaceCreateInfo* create_info, const VkAllocationCallbacks* allocator,
                                                          VkSurfaceKHR* surface) {
        auto next = reinterpret_cast<CreateXcbSurface>(overlay_layer_next_instance_proc(instance, "vkCreateXcbSurfaceKHR"));
        if (next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
        VkResult result = next(instance, create_info, allocator, surface);
        if (result == VK_SUCCESS) rememberX11Surface(*surface, create_info->window);
        return result;
    }

    VKAPI_ATTR VkResult VKAPI_CALL hookedCreateWaylandSurface(VkInstance instance, const WaylandSurfaceCreateInfo* create_info, const VkAllocationCallbacks* allocator,
                                                              VkSurfaceKHR* surface) {
        auto next = reinterpret_cast<CreateWaylandSurface>(overlay_layer_next_instance_proc(instance, "vkCreateWaylandSurfaceKHR"));
        if (next == nullptr) return VK_ERROR_EXTENSION_NOT_PRESENT;
        VkResult result = next(instance, create_info, allocator, surface);
        if (result == VK_SUCCESS && create_info != nullptr) {
            // the game's own wl_display and wl_surface: wayland_input.cpp reads the input through them
            if (void* window = overlay_wayland_register_surface(create_info->display, create_info->surface)) {
                rememberWaylandSurface(*surface, window);
                if (!logged_wayland_surface) {
                    logged_wayland_surface = true;
                    logPlatformLine("native Wayland surface detected: the overlay reads the input through its own wl_seat (wayland_input.cpp)");
                }
            }
        }
        return result;
    }

} // namespace

PFN_vkVoidFunction overlay_platform_instance_hook(const char* function_name) {
    if (std::strcmp(function_name, "vkCreateXlibSurfaceKHR") == 0) return reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateXlibSurface);
    if (std::strcmp(function_name, "vkCreateXcbSurfaceKHR") == 0) return reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateXcbSurface);
    if (std::strcmp(function_name, "vkCreateWaylandSurfaceKHR") == 0) return reinterpret_cast<PFN_vkVoidFunction>(&hookedCreateWaylandSurface);
    return nullptr;
}

void* overlay_platform_window_of_surface(VkSurfaceKHR surface) {
    std::lock_guard<std::mutex> guard(surface_mutex);
    auto found = target_of_surface.find(reinterpret_cast<uint64_t>(surface));
    if (found == target_of_surface.end()) return nullptr;
    if (found->second.kind == SurfaceKind::X11 && found->second.x11_window != 0) {
        return reinterpret_cast<void*>(static_cast<uintptr_t>(found->second.x11_window));
    }
    if (found->second.kind == SurfaceKind::Wayland) return found->second.wayland_window;
    return nullptr;
}

void overlay_platform_forget_surface(VkSurfaceKHR surface) {
    void* wayland_window = nullptr;
    {
        std::lock_guard<std::mutex> guard(surface_mutex);
        auto found = target_of_surface.find(reinterpret_cast<uint64_t>(surface));
        if (found == target_of_surface.end()) return;
        wayland_window = found->second.wayland_window;
        target_of_surface.erase(found);
    }
    if (wayland_window != nullptr) overlay_wayland_forget(wayland_window);
}

void overlay_platform_attach_window(void* native_window) {
    if (isWaylandNativeWindow(native_window)) {
        wayland_active = true;
        releaseGrabs(); // an X window attached before: its grabs go
        attached_window = 0;
        overlay_wayland_attach(native_window);
        return;
    }
    wayland_active = false;
    uint32_t window = x11WindowFromNative(native_window);
    if (window == 0) {
        releaseGrabs();
        attached_window = 0;
        ImGuiIO& io = ImGui::GetIO();
        io.BackendPlatformName = "goggles_overlay_none";
        return;
    }
    if (window == attached_window) return;
    if (connection == nullptr) {
        if (!loadXcb()) {
            logPlatformLine("libxcb.so.1 couldn't be loaded: the overlay can't read the keys or the mouse");
            attached_window = window;
            return;
        }
        connection = xcb.connect(nullptr, nullptr);
        if (connection == nullptr || xcb.connection_has_error(connection) != 0) {
            logPlatformLine("the overlay couldn't connect to the X server (DISPLAY): it can't read the keys or the mouse");
            if (connection != nullptr) xcb.disconnect(connection);
            connection = nullptr;
            attached_window = window;
            return;
        }
        readKeyboardMap();
    }
    // a new game window: the old one's grabs go
    releaseGrabs();
    for (int slot = 0; slot < overlay_hotkey_slot_count; slot += 1) {
        if (hotkey_keycode[slot] != 0 && attached_window != 0) xcb.ungrab_key(connection, hotkey_keycode[slot], attached_window, xcb_mod_mask_any);
        hotkey_keycode[slot] = 0;
    }
    attached_window = window;
    ImGuiIO& io = ImGui::GetIO();
    io.BackendPlatformName = "goggles_overlay_xcb";
    xcb.flush(connection);
}

bool overlay_platform_supports_own_windows() {
    // a native Wayland game: wayland_input.cpp makes them. X11 (and XWayland): ImGui has no X11 window maker of its own
    // (only through GLFW or SDL), so the overlay's windows stay in the game's
    return wayland_active && overlay_wayland_supports_own_windows();
}

void overlay_platform_poll_events(void* native_window) {
    if (wayland_active) {
        overlay_wayland_poll(overlay_visible);
        return;
    }
    if (isWaylandNativeWindow(native_window) || connection == nullptr || attached_window == 0) return;
    followImGuiWants();
    std::vector<xcb_generic_event_t*> events;
    while (xcb_generic_event_t* event = xcb.poll_for_event(connection)) events.push_back(event);
    for (size_t index = 0; index < events.size(); index += 1) {
        const xcb_generic_event_t* event = events[index];
        uint8_t type = event->response_type & 0x7f;
        const xcb_input_event_t& input = *reinterpret_cast<const xcb_input_event_t*>(event);
        if (type == xcb_key_press || type == xcb_key_release) {
            // a held key repeats as a release and a press at the same moment: that is no new press
            bool is_repeat = false;
            if (type == xcb_key_release && index + 1 < events.size()) {
                const xcb_input_event_t& next = *reinterpret_cast<const xcb_input_event_t*>(events[index + 1]);
                is_repeat = (next.response_type & 0x7f) == xcb_key_press && next.detail == input.detail && next.time == input.time;
            }
            handleKeyEvent(input, type == xcb_key_press, is_repeat);
        } else if (type == xcb_button_press && overlay_visible && ImGui::GetCurrentContext() != nullptr) {
            // the wheel is buttons 4 (up) and 5 (down), 6 and 7 sideways; only while the pointer is grabbed
            ImGuiIO& io = ImGui::GetIO();
            if (input.detail == 4) io.AddMouseWheelEvent(0.0f, 1.0f);
            if (input.detail == 5) io.AddMouseWheelEvent(0.0f, -1.0f);
            if (input.detail == 6) io.AddMouseWheelEvent(1.0f, 0.0f);
            if (input.detail == 7) io.AddMouseWheelEvent(-1.0f, 0.0f);
        }
    }
    for (xcb_generic_event_t* event : events) std::free(event);
}

void overlay_platform_new_frame() {
    ImGuiIO& io = ImGui::GetIO();
    auto now = std::chrono::steady_clock::now();
    float seconds = has_last_frame_time ? std::chrono::duration<float>(now - last_frame_time).count() : 1.0f / 60.0f;
    io.DeltaTime = seconds > 0.0f ? seconds : 1.0f / 1000.0f;
    last_frame_time = now;
    has_last_frame_time = true;
    if (wayland_active) {
        overlay_wayland_new_frame();
        return;
    }
    if (connection == nullptr || attached_window == 0) return;
    xcb_query_pointer_reply_t* pointer = xcb.query_pointer_reply(connection, xcb.query_pointer(connection, attached_window), nullptr);
    if (pointer == nullptr) return;
    if (pointer->same_screen) io.AddMousePosEvent(static_cast<float>(pointer->win_x), static_cast<float>(pointer->win_y));
    const uint16_t buttons[3] = {xcb_button_mask_1, xcb_button_mask_3, xcb_button_mask_2};
    for (int button = 0; button < 3; button += 1) {
        bool down = (pointer->mask & buttons[button]) != 0;
        bool was_down = (last_button_mask & buttons[button]) != 0;
        if (down != was_down) io.AddMouseButtonEvent(button, down);
    }
    last_button_mask = pointer->mask;
    std::free(pointer);
}

void overlay_platform_window_size(void* native_window, float* width, float* height) {
    *width = 0;
    *height = 0;
    uint32_t window = x11WindowFromNative(native_window);
    if (connection == nullptr || window == 0) return;
    xcb_get_geometry_reply_t* geometry = xcb.get_geometry_reply(connection, xcb.get_geometry(connection, window), nullptr);
    if (geometry == nullptr) return;
    *width = static_cast<float>(geometry->width);
    *height = static_cast<float>(geometry->height);
    std::free(geometry);
}

bool overlay_platform_hotkey_pressed(int hotkey_slot, const char* key_name, size_t name_length, void* native_window) {
    if (wayland_active) return overlay_wayland_hotkey_pressed(hotkey_slot, overlay_linux_hotkey_keysym(key_name, name_length));
    if (isWaylandNativeWindow(native_window)) return false;
    if (hotkey_slot < 0 || hotkey_slot >= overlay_hotkey_slot_count || connection == nullptr || attached_window == 0) return false;
    uint32_t keysym = 0;
    for (const NamedKey& key : hotkey_keysyms) {
        if (std::strlen(key.name) == name_length && std::memcmp(key.name, key_name, name_length) == 0) keysym = key.keysym;
    }
    uint8_t keycode = keycodeOf(keysym);
    if (keycode != hotkey_keycode[hotkey_slot]) {
        // the key changed (or this is the first frame): grab the new one on the game window, with any modifiers
        if (hotkey_keycode[hotkey_slot] != 0) xcb.ungrab_key(connection, hotkey_keycode[hotkey_slot], attached_window, xcb_mod_mask_any);
        hotkey_keycode[hotkey_slot] = keycode;
        hotkey_held[hotkey_slot] = false;
        hotkey_press_waiting[hotkey_slot] = false;
        if (keycode != 0) {
            xcb_generic_error_t* error = xcb.request_check(connection, xcb.grab_key_checked(connection, 1, attached_window, xcb_mod_mask_any, keycode, xcb_grab_mode_async, xcb_grab_mode_async));
            if (error != nullptr) {
                logPlatformLine("the show/hide key " + std::string(key_name, name_length) + " is already taken by another program: choose another in the overlay's Settings");
                std::free(error);
            }
        }
        xcb.flush(connection);
    }
    bool pressed = hotkey_press_waiting[hotkey_slot];
    hotkey_press_waiting[hotkey_slot] = false;
    return pressed;
}

void overlay_platform_set_overlay_visible(bool visible) {
    std::lock_guard<std::recursive_mutex> guard(imgui_mutex);
    overlay_visible = visible;
    if (!visible) {
        imgui_wants_mouse = false;
        imgui_wants_keyboard = false;
        releaseGrabs();
    }
}

std::string overlay_platform_ui_font_path() {
    return systemFont({
        "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
    });
}

std::string overlay_platform_symbol_font_path() {
    // DejaVu Sans has ✓ ▸ ▾ →
    return systemFont({
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
    });
}

void overlay_imgui_lock() {
    imgui_mutex.lock();
}

void overlay_imgui_unlock() {
    // what ImGui wants is known after each frame; the next frame's grabs follow it
    if (ImGui::GetCurrentContext() != nullptr && overlay_visible) {
        ImGuiIO& io = ImGui::GetIO();
        imgui_wants_mouse = io.WantCaptureMouse;
        imgui_wants_keyboard = io.WantTextInput;
    }
    imgui_mutex.unlock();
}

bool overlay_imgui_wants_mouse() {
    return imgui_wants_mouse;
}

bool overlay_imgui_wants_keyboard() {
    return imgui_wants_keyboard;
}
