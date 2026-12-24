<*
 What the overlay needs from the system it runs on. This file is the part every system shares; each system adds the
 rest to the same module:
   Windows: platform/windows/win32_input.c3 (the window's messages, GetAsyncKeyState)
   Linux:   platform/linux/linux_input.c3 (the per-OS functions, passing each call to:) platform/linux/xcb_input.c3
            (X11 through XCB) and platform/linux/wayland_input.c3 (a native Wayland game)
 src/platform/overlayinstall.c3 says how the overlay is loaded on each. Everything here runs inside the game's process.

 Every system provides:
   overlay_folder()            the game's goggles_overlay folder, "" when this program has no overlay installed
   instance_hook(name)         instance-level Vulkan functions it intercepts (the window a surface is made for)
   attach_window(window)       starts taking the window's mouse and keyboard (once per window)
   poll_events(window)         once per frame: input that arrives on the render thread (Linux; the pointer on Windows)
   window_size(window, ...)    the window's client size in pixels
   hotkey_pressed(slot, ...)   true once each time a hotkey goes down while the game window is in front
   forget_hotkey(slot)         the slot's key goes back to the game (the radial menu's keys while it is off)
   pad_state(window)           the controllers' buttons and sticks together (PadState), while the game window is in front
   set_overlay_visible(shown)  shown, the game doesn't get the input egui wants; hidden, it gets everything
   ui_font_path(), symbol_font_path()   a UI font of the system and one with symbols (✓, ▸), "" when none
 and pushes what the user does as InputEvents (`push_event`), in window pixels; the view takes them each frame.

 Threads: on Windows the input arrives on the game's window thread, the frames are made on its render thread (inside
 vkQueuePresentKHR). Both hold `lock()` (a recursive lock: the view's frame holds it while the platform pushes).
*>
module goggles::overlay::overlay_platform @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::vk;
import egui;
import std::atomic;
import std::collections::list;
import std::thread;

<* The overlay's keys: one shows and hides the Checks and Items windows, the other the Goggles of Truth bar and
   the Settings window; the last two open the equipment radial menu's gear and items (experimental, only while its
   setting is on: else `forget_hotkey` gives them back to the game). *>
enum HotkeySlot : char
{
	TRACKERS,
	MENU,
	RADIAL_GEAR,
	RADIAL_ITEMS,
}

<*
 The first controller, read once per frame (the equipment radial menu's button combos). `buttons` has bit `i` set while
 button `i` of overlay_settings::PAD_BUTTON_NAMES is down (the triggers count past a third of their travel); the sticks
 are -1..1 with y pointing down, as the screen's. Windows: XInput. Linux: not read yet (never connected).
*>
struct PadState
{
	bool connected;
	uint buttons;
	float left_stick_x;
	float left_stick_y;
	float right_stick_x;
	float right_stick_y;
}

<* Is button `button_index` (of overlay_settings::PAD_BUTTON_NAMES) down? *>
fn bool PadState.is_down(&self, usz button_index) => button_index < 32 && (self.buttons >> button_index) & 1 != 0;

enum InputKind : char
{
	POINTER_MOVED,
	POINTER_BUTTON,
	POINTER_GONE,
	WHEEL,
	KEY,
	TEXT,
	FOCUS,
}

<* What the user did, in the game window's pixels (the view turns it into egui's events, in points). *>
struct InputEvent
{
	InputKind kind;
	float x;
	float y;
	PointerButton button;
	bool pressed;
	Key key;
	bool repeat;
	Modifiers modifiers;
	<* the typed character (TEXT) *>
	uint codepoint;
	<* lines (WHEEL), positive up and left as egui wants *>
	float wheel_x;
	float wheel_y;
	bool focused;
}

RecursiveMutex view_lock @local;
List{InputEvent} pending_events @local;
<* While set, push_event adds to this list instead (a window of the overlay's own takes its messages into its own
   list, on the render thread) *>
List{InputEvent}* redirected_events @private;
<* The view's last frame: the overlay shows, and egui wants the pointer (it is over an overlay window) or the
   keyboard (a text box is being typed in). Read on the input thread with every message. *>
Atomic{bool} overlay_shown @local;
Atomic{bool} egui_wants_pointer @local;
Atomic{bool} egui_wants_keyboard @local;

struct SurfaceWindow
{
	VkSurfaceKHR surface;
	void* window;
}
Mutex surface_lock @local;
List{SurfaceWindow} surface_windows @local;

fn void start_platform() @init @local
{
	// A system mutex can only fail to be made when the system is out of resources, and a library loading has no one to
	// tell: the overlay then runs without the lock.
	(void)view_lock.init();
	(void)surface_lock.init();
	pending_events.init(mem);
	surface_windows.init(mem);
}

<* The lock between the input (the game's window thread on Windows) and the render thread (egui's frames). *>
fn void lock() => view_lock.lock();
fn void unlock() => view_lock.unlock();

fn void push_event(InputEvent event)
{
	lock();
	defer unlock();
	List{InputEvent}* events = redirected_events ? redirected_events : &pending_events;
	// a frame that never comes (the overlay hidden for a long while) must not keep every mouse move
	if (events.len() >= 4096) events.clear();
	events.push(event);
}

<* Moves the events since the last frame into `into`. *>
fn void take_events(List{InputEvent}* into)
{
	lock();
	defer unlock();
	foreach (event : pending_events) into.push(event);
	pending_events.clear();
}

fn void forget_events()
{
	lock();
	defer unlock();
	pending_events.clear();
}

<* After each frame: what egui wants, which the input thread reads with the next message. *>
fn void set_wants(bool pointer, bool keyboard)
{
	egui_wants_pointer.store(pointer);
	egui_wants_keyboard.store(keyboard);
}

fn bool wants_pointer() => overlay_shown.load() && egui_wants_pointer.load();
fn bool wants_keyboard() => overlay_shown.load() && egui_wants_keyboard.load();
fn bool is_overlay_shown() => overlay_shown.load();

<* Shown, the game doesn't get the mouse and keys egui wants; hidden, it gets everything. *>
fn void set_overlay_visible(bool visible)
{
	overlay_shown.store(visible);
	if (!visible) set_wants(false, false);
	set_overlay_visible_on_system(visible);
}

<* The game window a surface was made for (recorded by the system's surface hook), or null. *>
fn void* window_of_surface(VkSurfaceKHR surface)
{
	surface_lock.lock();
	defer surface_lock.unlock();
	foreach (entry : surface_windows) if (entry.surface == surface) return entry.window;
	return null;
}

fn void remember_surface(VkSurfaceKHR surface, void* window)
{
	surface_lock.lock();
	defer surface_lock.unlock();
	foreach (&entry : surface_windows)
	{
		if (entry.surface != surface) continue;
		entry.window = window;
		return;
	}
	surface_windows.push({ surface, window });
}

fn void forget_surface(VkSurfaceKHR surface)
{
	surface_lock.lock();
	defer surface_lock.unlock();
	foreach (index, entry : surface_windows)
	{
		if (entry.surface != surface) continue;
		surface_windows.remove_at(index);
		break;
	}
	// always: the system's half keeps its own table of surfaces (Linux: the window each one belongs to)
	forget_surface_on_system(surface);
}

<* A pointer button press or release at (`x`, `y`) in window pixels. *>
fn void push_pointer_button(float x, float y, PointerButton button, bool pressed, Modifiers modifiers)
{
	push_event({ .kind = POINTER_BUTTON, .x = x, .y = y, .button = button, .pressed = pressed, .modifiers = modifiers });
}

fn void push_pointer_moved(float x, float y) => push_event({ .kind = POINTER_MOVED, .x = x, .y = y });

fn void push_key(Key key, bool pressed, bool repeat, Modifiers modifiers)
{
	push_event({ .kind = KEY, .key = key, .pressed = pressed, .repeat = repeat, .modifiers = modifiers });
}

<* A typed character; control characters (Enter, Tab, Backspace as text) are left to their key events. *>
fn void push_text(uint codepoint)
{
	if (codepoint < 0x20 || codepoint == 0x7F) return;
	push_event({ .kind = TEXT, .codepoint = codepoint });
}

fn void push_wheel(float lines_x, float lines_y, Modifiers modifiers)
{
	push_event({ .kind = WHEEL, .wheel_x = lines_x, .wheel_y = lines_y, .modifiers = modifiers });
}

<* The hotkey names of the overlay's settings (OverlaySettings.hotkey_names, the same on every system). *>
const String[*] HOTKEY_NAMES = { "Home", "End", "Delete", "Page Up", "Page Down", "Pause", "Scroll Lock", "F1", "F2", "F3",
	"F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12" };

<* The index of `name` in HOTKEY_NAMES, or -1. *>
fn int hotkey_index_of(String name)
{
	foreach (index, known : HOTKEY_NAMES) if (known == name) return (int)index;
	return -1;
}
