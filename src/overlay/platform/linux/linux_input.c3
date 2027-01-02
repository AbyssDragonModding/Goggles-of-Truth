<*
 The overlay's Linux part (overlay_platform.c3): which game folder has the overlay installed, the window a Vulkan
 surface draws into, the game window's input for egui, the two show/hide keys and the system fonts.

 Two window systems, in two files behind this one:
   xcb_input.c3      X11, including a game running through XWayland (SDL's x11 video driver)
   wayland_input.c3  a native Wayland window (it binds its own wl_seat on the game's connection)
 This file defines the functions every system provides (overlay_platform.c3's list) and picks the half per game
 window.

 Game window handles: the `void*` the surface hooks hand to remember_surface (and the layer to the view) always points
 at a LinuxWindow made here, tagged X11 (with the X window id) or WAYLAND (with the game's wl_display and wl_surface).
 Each window is made once and kept for the life of the process: a surface made again for the same window gets the same
 handle, so a handle the view still holds never dangles, and attach_window can tell "the same window" by the pointer.
 There are only ever a few (one per game window), so keeping them costs nothing.

 All the input runs on the game's render thread (inside vkQueuePresentKHR: poll_events, hotkey_pressed and the view's
 frame); the surface hooks run on whichever thread makes a surface, so the window list has its own lock.

 libxcb, libwayland-client and libxkbcommon are opened at run time (dlopen), so the overlay's library needs none of
 them to load: without them it just stays hidden.

 Ported from xcb_input.cpp and wayland_input.cpp, which fed Dear ImGui instead.
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER & LINUX);

import goggles::overlay::vk;
import goggles::overlay::vulkan_layer;
import goggles::overlay::overlay_library;
import egui;
import libc;
import std::collections::list;
import std::io;
import std::io::file;
import std::os::env;
import std::thread;

enum LinuxWindowKind : char
{
	X11,
	WAYLAND,
}

<* A game window, as the rest of the overlay holds it (see the top of this file). *>
struct LinuxWindow
{
	LinuxWindowKind kind;
	<* X11: the window id *>
	uint x11_window;
	<* WAYLAND: the game's own wl_display and wl_surface *>
	void* wayland_display;
	void* wayland_surface;
}

<* Which game window a surface was made for, kept here too: forget_surface_on_system only gets the surface. *>
struct LinuxSurfaceWindow
{
	VkSurfaceKHR surface;
	LinuxWindow* window;
}

Mutex linux_windows_lock @local;
List{LinuxWindow*} linux_windows @local;
List{LinuxSurfaceWindow} linux_surface_windows @local;
<* The window attach_window was last given (only touched on the render thread) *>
LinuxWindow* attached_linux_window @local;
<* The attached window is a native Wayland one: the input comes from wayland_input.c3, not from X *>
bool wayland_active @local;
bool logged_wayland_surface @local;

char[4096] overlay_folder_text @local;
bool overlay_folder_known @local;

fn void start_linux_platform() @init @local
{
	// A system mutex can only fail to be made when the system is out of resources, and a library loading has no one to
	// tell: the window list then runs without its lock.
	(void)linux_windows_lock.init();
	linux_windows.init(mem);
	linux_surface_windows.init(mem);
}

<* A line in the overlay's log (cut short past 511 bytes). *>
macro void log_platform_line(String format, args...) @private
{
	char[512] line;
	char[]? text = io::bprintf(line[:511], format, ...args);
	if (catch text) return;
	line[text.len] = 0;
	overlay_library::goggles_overlay_log((ZString)&line);
}

// ------------------------------------------------------------------------------------------------ game windows

<* The handle for an X window or a Wayland surface: the one made before for the same window, or a new one. *>
fn LinuxWindow* linux_window_for(LinuxWindowKind kind, uint x11_window, void* wayland_display, void* wayland_surface) @local
{
	linux_windows_lock.lock();
	defer linux_windows_lock.unlock();
	foreach (known : linux_windows)
	{
		if (known.kind != kind) continue;
		if (kind == X11 && known.x11_window == x11_window) return known;
		if (kind == WAYLAND && known.wayland_display == wayland_display && known.wayland_surface == wayland_surface) return known;
	}
	LinuxWindow* window = mem::new(LinuxWindow);
	*window = { .kind = kind, .x11_window = x11_window, .wayland_display = wayland_display, .wayland_surface = wayland_surface };
	linux_windows.push(window);
	return window;
}

<* `native_window` as a LinuxWindow, or null when it isn't one made here. *>
fn LinuxWindow* known_linux_window(void* native_window) @local
{
	if (!native_window) return null;
	linux_windows_lock.lock();
	defer linux_windows_lock.unlock();
	foreach (known : linux_windows) if ((void*)known == native_window) return known;
	return null;
}

fn void remember_linux_surface(VkSurfaceKHR surface, LinuxWindow* window) @local
{
	remember_surface(surface, window);
	linux_windows_lock.lock();
	defer linux_windows_lock.unlock();
	foreach (&entry : linux_surface_windows)
	{
		if (entry.surface != surface) continue;
		entry.window = window;
		return;
	}
	linux_surface_windows.push({ surface, window });
}

// ------------------------------------------------------------------------------------------------ surface hooks

fn VkResult hooked_create_xlib_surface(VkInstance instance, VkXlibSurfaceCreateInfoKHR* create_info, void* allocator, VkSurfaceKHR* surface) @local
{
	PfnCreateXlibSurfaceKHR next = (PfnCreateXlibSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateXlibSurfaceKHR");
	if (!next) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkResult result = next(instance, create_info, allocator, surface);
	// an X window id is 29 bits, whatever the width of Xlib's `Window` (unsigned long)
	if (result == vk::SUCCESS && create_info && create_info.window != 0)
	{
		remember_linux_surface(*surface, linux_window_for(X11, (uint)create_info.window, null, null));
		// the overlay's windows of their own get Xlib surfaces too, on the game's display (x11_own_windows.c3)
		x11_game_xlib_display = create_info.display;
	}
	return result;
}

fn VkResult hooked_create_xcb_surface(VkInstance instance, VkXcbSurfaceCreateInfoKHR* create_info, void* allocator, VkSurfaceKHR* surface) @local
{
	PfnCreateXcbSurfaceKHR next = (PfnCreateXcbSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateXcbSurfaceKHR");
	if (!next) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkResult result = next(instance, create_info, allocator, surface);
	if (result == vk::SUCCESS && create_info && create_info.window != 0)
	{
		remember_linux_surface(*surface, linux_window_for(X11, create_info.window, null, null));
		// the overlay's windows of their own get XCB surfaces too, on the overlay's connection (x11_own_windows.c3)
		x11_game_uses_xcb_surface = true;
	}
	return result;
}

fn VkResult hooked_create_wayland_surface(VkInstance instance, VkWaylandSurfaceCreateInfoKHR* create_info, void* allocator, VkSurfaceKHR* surface) @local
{
	PfnCreateWaylandSurfaceKHR next = (PfnCreateWaylandSurfaceKHR)vulkan_layer::next_instance_function(instance, "vkCreateWaylandSurfaceKHR");
	if (!next) return vk::ERROR_EXTENSION_NOT_PRESENT;
	VkResult result = next(instance, create_info, allocator, surface);
	// the game's own wl_display and wl_surface: wayland_input.c3 reads the input through them
	if (result == vk::SUCCESS && create_info && create_info.display && create_info.surface)
	{
		remember_linux_surface(*surface, linux_window_for(WAYLAND, 0, create_info.display, create_info.surface));
		if (!logged_wayland_surface)
		{
			logged_wayland_surface = true;
			log_platform_line("native Wayland surface detected: the overlay reads the input through its own wl_seat (wayland_input.c3)");
		}
	}
	return result;
}

fn PfnVoidFunction instance_hook(String function_name)
{
	switch (function_name)
	{
		case "vkCreateXlibSurfaceKHR": return (PfnVoidFunction)&hooked_create_xlib_surface;
		case "vkCreateXcbSurfaceKHR": return (PfnVoidFunction)&hooked_create_xcb_surface;
		case "vkCreateWaylandSurfaceKHR": return (PfnVoidFunction)&hooked_create_wayland_surface;
		default: return null;
	}
}

<* The surface was destroyed. Its window handle stays (see the top of this file); a Wayland window whose last surface
   went stops being read (its wl_surface may be destroyed next). *>
fn void forget_surface_on_system(VkSurfaceKHR surface) @private
{
	LinuxWindow* window;
	bool window_has_other_surfaces;
	linux_windows_lock.lock();
	foreach (index, entry : linux_surface_windows)
	{
		if (entry.surface != surface) continue;
		window = entry.window;
		linux_surface_windows.remove_at(index);
		break;
	}
	if (window)
	{
		foreach (entry : linux_surface_windows) if (entry.window == window) window_has_other_surfaces = true;
	}
	linux_windows_lock.unlock();
	if (!window || window_has_other_surfaces || window.kind != WAYLAND) return;
	wayland_forget_window(window);
	if (attached_linux_window == window) attached_linux_window = null;
}

// ------------------------------------------------------------------------------------------------ the overlay folder

<* `path` up to its last '/' ("" when it has none). *>
fn String folder_of(String path) @local
{
	sz? separator = path.rindex_of_char('/');
	if (catch separator) return "";
	return path[:separator];
}

fn bool has_overlay_config(String folder) @local
{
	return file::is_file(string::tformat("%s/overlay_config.toml", folder));
}

<* The search of overlay_folder, in temporary memory. *>
fn String find_overlay_folder() @local
{
	// the start script Install to game writes (play_with_goggles_overlay.sh) names the folder itself
	String? named = env::tget_var("GOGGLES_OVERLAY_FOLDER");
	if (try named && named.len > 0 && has_overlay_config(named)) return named;
	// the profile the Longshot launcher plays (it hands the game LONGSHOT_PROFILE): Install to game puts the overlay
	// in the profile's own folder too, so a build the launcher made after the install has it as well (started from
	// the launcher's menu entry, which Install to game switches the overlay on in)
	String? profile = env::tget_var("LONGSHOT_PROFILE");
	if (try profile && profile.len > 0)
	{
		String profile_overlay_folder = string::tformat("%s/goggles_overlay", profile);
		if (has_overlay_config(profile_overlay_folder)) return profile_overlay_folder;
	}
	// the game folders the overlay may be installed in: next to an AppImage (Triforce on Linux; the program itself is
	// then inside the mounted image), next to the program, or one folder up (Longshot's program is bin/longshot)
	String[3] candidates;
	usz candidate_count;
	String? appimage = env::tget_var("APPIMAGE");
	if (try appimage) candidates[candidate_count++] = folder_of(appimage);
	char[4096] program;
	sz length = libc::readlink("/proc/self/exe", &program, (sz)program.len - 1);
	if (length > 0)
	{
		String program_folder = ((String)program[:length]).tcopy();
		program_folder = folder_of(program_folder);
		candidates[candidate_count++] = program_folder;
		candidates[candidate_count++] = folder_of(program_folder);
	}
	foreach (game_folder : candidates[:candidate_count])
	{
		if (game_folder.len == 0) continue;
		String overlay_folder = string::tformat("%s/goggles_overlay", game_folder);
		if (has_overlay_config(overlay_folder)) return overlay_folder;
	}
	return "";
}

<* What dladdr tells of an address: the file of the library holding it (glibc's Dl_info). *>
struct DlInfo @local
{
	ZString file_name;
	void* file_base;
	ZString symbol_name;
	void* symbol_address;
}
extern fn CInt dladdr(void* address, DlInfo* info) @local;

<*
 Keeps this library (libgoggles_overlay.so) loaded until the game ends. Called before the model starts its thread.
 Why: a game that destroys its Vulkan instance and makes another gets the layer unloaded in between and loaded again;
 the model's thread kept running in the new copy, without its thread-local scratch memory, and the game aborted
 (seen on Windows, 0.9.2). RTLD_NODELETE on an already loaded library keeps it from ever being unloaded.
*>
fn void keep_library_loaded()
{
	DlInfo info;
	if (!dladdr((void*)&keep_library_loaded, &info) || !info.file_name) return;
	(void)libc::dlopen(info.file_name, libc::RTLD_NOW | libc::RTLD_NOLOAD | libc::RTLD_NODELETE);
}

<* The game's goggles_overlay folder, "" when this program has no overlay installed (the layer is loaded into every
   Vulkan program started with GOGGLES_OVERLAY=1: "" means it does nothing). Searched once, kept zero-terminated. *>
fn ZString overlay_folder()
{
	if (overlay_folder_known) return (ZString)&overlay_folder_text;
	@pool()
	{
		String found = find_overlay_folder();
		// a folder too long to keep counts as none (the overlay then stays off rather than using a cut path)
		if (found.len < overlay_folder_text.len)
		{
			overlay_folder_text[:found.len] = found[..];
			overlay_folder_text[found.len] = 0;
		}
	};
	// set after the text: a second thread asking meanwhile searches again (and finds the same) instead of reading ""
	overlay_folder_known = true;
	return (ZString)&overlay_folder_text;
}

// ------------------------------------------------------------------------------------------------ input

<* Starts taking the window's mouse and keyboard (once per window; called every frame). *>
fn void attach_window(void* native_window)
{
	LinuxWindow* window = known_linux_window(native_window);
	if (window == attached_linux_window) return;
	attached_linux_window = window;
	if (!window)
	{
		wayland_active = false;
		x11_detach();
		return;
	}
	if (window.kind == WAYLAND)
	{
		wayland_active = true;
		// an X window attached before: its grabs go
		x11_detach();
		wayland_attach_window(window);
		return;
	}
	wayland_active = false;
	x11_attach(window.x11_window);
}

<* Once per frame, before the hotkeys: the input that arrived since the last frame. *>
fn void poll_events(void* native_window)
{
	if (wayland_active)
	{
		wayland_poll();
		return;
	}
	x11_poll();
}

<*
 Windows of their own (an overlay window dragged past the game window's edge): X windows of the overlay's own under X11
 and XWayland (x11_own_windows.c3), xdg_toplevels of its own under a native Wayland game (wayland_own_windows.c3).
 Wayland gives a program no place on the desktop, so there the compositor places, moves and resizes them
 (own_windows_placed_by_system).
*>
fn bool supports_own_windows() => wayland_active ? wayland_supports_own_windows() : x11_supports_own_windows();

<* The system places, moves and resizes the windows of their own, and their place isn't known (native Wayland). *>
fn bool own_windows_placed_by_system() => wayland_active;

// The own-window calls overlay_platform.c3 lists (as win32_own_windows.c3 has them): Wayland's or X11's.
fn void* place_own_window(ulong viewport_id, int x, int y, int width, int height, String title)
{
	if (wayland_active) return wayland_place_own_window(viewport_id, width, height, title);
	return x11_place_own_window(viewport_id, x, y, width, height, title);
}
fn void take_own_window_events(ulong viewport_id, List{InputEvent}* into)
{
	if (wayland_active)
	{
		wayland_take_own_window_events(viewport_id, into);
		return;
	}
	x11_take_own_window_events(viewport_id, into);
}
fn bool take_own_window_close_request(ulong viewport_id)
	=> wayland_active ? wayland_take_own_window_close_request(viewport_id) : x11_take_own_window_close_request(viewport_id);
fn bool own_window_client_rect(ulong viewport_id, int* x, int* y, int* width, int* height)
	=> wayland_active ? wayland_own_window_client_rect(viewport_id, x, y, width, height) : x11_own_window_client_rect(viewport_id, x, y, width, height);
fn bool own_window_focused(ulong viewport_id) => wayland_active ? wayland_own_window_focused(viewport_id) : x11_own_window_focused(viewport_id);
fn void destroy_own_window(ulong viewport_id)
{
	if (wayland_active)
	{
		wayland_destroy_own_window(viewport_id);
		return;
	}
	x11_destroy_own_window(viewport_id);
}
fn void forget_unplaced_own_windows()
{
	if (wayland_active)
	{
		wayland_forget_unplaced_own_windows();
		return;
	}
	x11_forget_unplaced_own_windows();
}
fn void set_own_window_cursor(ulong viewport_id, CursorIcon icon)
{
	if (wayland_active)
	{
		wayland_set_own_window_cursor(viewport_id, icon);
		return;
	}
	x11_set_own_window_cursor(viewport_id, icon);
}
fn VkResult create_own_window_surface(VkInstance instance, void* window, VkSurfaceKHR* surface)
	=> wayland_active ? wayland_create_own_window_surface(instance, window, surface) : x11_create_own_window_surface(instance, window, surface);
<* egui asks the system to move the window with the pointer (START_DRAG, own_windows_placed_by_system only). *>
fn void start_own_window_move(ulong viewport_id)
{
	if (wayland_active) wayland_start_own_window_move(viewport_id);
}
<* egui asks the system to resize the window from an edge or corner (BEGIN_RESIZE, own_windows_placed_by_system only). *>
fn void start_own_window_resize(ulong viewport_id, ResizeDirection direction)
{
	if (wayland_active) wayland_start_own_window_resize(viewport_id, direction);
}

<* Where the game window's content starts on the desktop (X11 only). *>
fn bool window_client_origin(void* native_window, int* x, int* y)
{
	LinuxWindow* window = known_linux_window(native_window);
	if (!window || window.kind != X11) return false;
	return x11_desktop_origin_of(window.x11_window, x, y);
}

<* The game's own (system) pointer shows over the game window on Linux: ImGui drew its own only over a window of the
   overlay's own (none yet, see supports_own_windows). *>
fn bool draws_own_pointer() => false;

<* The game window's size in pixels (0 x 0 when unknown: a native Wayland window, whose size the view then takes from
   the picture, as the ImGui overlay did). *>
fn void window_size(void* native_window, float* width, float* height)
{
	*width = 0;
	*height = 0;
	LinuxWindow* window = known_linux_window(native_window);
	if (!window || window.kind != X11) return;
	x11_window_size(window.x11_window, width, height);
}

<* True once each time hotkey `slot`, the key named `key_name` (HOTKEY_NAMES), goes down while the game window has the
   keyboard focus. Under X11 the key never reaches the game (a key grab); on Wayland it does (Wayland has no grabs). *>
fn bool hotkey_pressed(HotkeySlot slot, String key_name, void* native_window)
{
	uint keysym = hotkey_keysym_of_name(key_name);
	if (wayland_active) return wayland_hotkey_pressed(slot, keysym);
	return x11_hotkey_pressed(slot, keysym, key_name);
}

<* Hotkey `slot`'s key goes back to the game (X11: its grab is let go). *>
fn void forget_hotkey(HotkeySlot slot)
{
	if (wayland_active)
	{
		wayland_forget_hotkey(slot);
		return;
	}
	// keysym 0 has no keycode: the old key's grab goes and none is made
	(void)x11_hotkey_pressed(slot, 0, "");
}

<* The controller isn't read on Linux yet: never connected (the radial menu opens with its keys there). *>
fn PadState pad_state(void* native_window) => {};

fn void set_overlay_visible_on_system(bool visible) @private
{
	if (!visible) x11_release_grabs();
}

// ------------------------------------------------------------------------------------------------ keysyms
// X keysyms (keysymdef.h) are what xkbcommon hands out too, so both halves share these.

<* HOTKEY_NAMES' X keysyms, in its order *>
const uint[*] HOTKEY_KEYSYMS @local = { 0xff50, 0xff57, 0xffff, 0xff55, 0xff56, 0xff13, 0xff14, 0xffbe, 0xffbf, 0xffc0,
	0xffc1, 0xffc2, 0xffc3, 0xffc4, 0xffc5, 0xffc6, 0xffc7, 0xffc8, 0xffc9 };

<* The keysym of a HOTKEY_NAMES entry ("Home", "F9"...), 0 when unknown. *>
fn uint hotkey_keysym_of_name(String key_name) @private
{
	int name_index = hotkey_index_of(key_name);
	return name_index < 0 ? 0 : HOTKEY_KEYSYMS[name_index];
}

<* A keypad keysym (XK_KP_Space .. XK_KP_Equal: what NumLock picks between) *>
fn bool is_keypad_keysym(uint keysym) @private => keysym >= 0xff80 && keysym <= 0xffbd;

<* egui's key for an X keysym; false for a key egui has no name for (Shift, Ctrl and Alt are modifiers in egui). *>
fn bool egui_key_of_keysym(uint keysym, Key* key) @private
{
	switch
	{
		case keysym >= 'a' && keysym <= 'z': *key = Key::from_ordinal(Key.A.ordinal + (keysym - 'a')); return true;
		case keysym >= 'A' && keysym <= 'Z': *key = Key::from_ordinal(Key.A.ordinal + (keysym - 'A')); return true;
		case keysym >= '0' && keysym <= '9': *key = Key::from_ordinal(Key.NUM0.ordinal + (keysym - '0')); return true;
		// XK_KP_0 .. XK_KP_9
		case keysym >= 0xffb0 && keysym <= 0xffb9: *key = Key::from_ordinal(Key.NUM0.ordinal + (keysym - 0xffb0)); return true;
		// XK_F1 .. XK_F35
		case keysym >= 0xffbe && keysym <= 0xffe0: *key = Key::from_ordinal(Key.F1.ordinal + (keysym - 0xffbe)); return true;
	}
	switch (keysym)
	{
		case 0xff08: *key = BACKSPACE;
		case 0xff09:
		case 0xfe20: *key = TAB; // XK_Tab, XK_ISO_Left_Tab (Shift+Tab)
		case 0xff0d:
		case 0xff8d: *key = ENTER; // XK_Return, XK_KP_Enter
		case 0xff1b: *key = ESCAPE;
		case 0xffff:
		case 0xff9f: *key = DELETE; // XK_Delete, XK_KP_Delete
		case 0xff63:
		case 0xff9e: *key = INSERT; // XK_Insert, XK_KP_Insert
		case 0xff50:
		case 0xff95: *key = HOME;
		case 0xff57:
		case 0xff9c: *key = END;
		case 0xff51:
		case 0xff96: *key = ARROW_LEFT;
		case 0xff52:
		case 0xff97: *key = ARROW_UP;
		case 0xff53:
		case 0xff98: *key = ARROW_RIGHT;
		case 0xff54:
		case 0xff99: *key = ARROW_DOWN;
		case 0xff55:
		case 0xff9a: *key = PAGE_UP;
		case 0xff56:
		case 0xff9b: *key = PAGE_DOWN;
		case 0x20:
		case 0xff80: *key = SPACE;
		case 0x2b:
		case 0xffab: *key = PLUS;
		case 0x2d:
		case 0xffad: *key = MINUS;
		case 0x2e:
		case 0xffae: *key = PERIOD;
		case 0x2f:
		case 0xffaf: *key = SLASH;
		case 0x2c: *key = COMMA;
		case 0x3b: *key = SEMICOLON;
		case 0x3d:
		case 0xffbd: *key = EQUALS;
		case 0x27: *key = QUOTE;
		case 0x60: *key = BACKTICK;
		case 0x5c: *key = BACKSLASH;
		case 0x5b: *key = OPEN_BRACKET;
		case 0x5d: *key = CLOSE_BRACKET;
		default: return false;
	}
	return true;
}

<* The character a keysym types (0 for none): Latin-1 keysyms are their character, 0x01xxxxxx keysyms Unicode ones. *>
fn uint character_of_keysym(uint keysym) @private
{
	if ((keysym >= 0x20 && keysym <= 0x7e) || (keysym >= 0xa0 && keysym <= 0xff)) return keysym;
	if ((keysym & 0xff000000) == 0x01000000) return keysym & 0x00ffffff;
	// the keypad's digits and signs (XK_KP_Multiply .. XK_KP_9, XK_KP_Space, XK_KP_Equal) type their ASCII character
	if (keysym >= 0xffaa && keysym <= 0xffb9) return keysym - 0xff80;
	if (keysym == 0xff80 || keysym == 0xffbd) return keysym - 0xff80;
	return 0;
}

// ------------------------------------------------------------------------------------------------ fonts

const String[*] UI_FONT_CANDIDATES @local = {
	"/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
	"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/TTF/DejaVuSans.ttf",
	"/usr/share/fonts/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
};

<* DejaVu Sans has ✓ ▸ ▾ → *>
const String[*] SYMBOL_FONT_CANDIDATES @local = {
	"/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/TTF/DejaVuSans.ttf",
	"/usr/share/fonts/dejavu/DejaVuSans.ttf",
	"/usr/share/fonts/dejavu-sans-fonts/DejaVuSans.ttf",
};

fn String first_existing_file(String[] candidates) @local
{
	foreach (candidate : candidates) if (file::is_file(candidate)) return candidate;
	return "";
}

<* A UI font of the system and a fallback with symbols (✓, ▸), "" when there is none (the paths are constants). *>
fn String ui_font_path() => first_existing_file(&UI_FONT_CANDIDATES);
fn String symbol_font_path() => first_existing_file(&SYMBOL_FONT_CANDIDATES);
