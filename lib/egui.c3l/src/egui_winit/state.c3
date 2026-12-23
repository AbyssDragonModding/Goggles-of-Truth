<*
 egui_winit::State - handles the integration between egui and a native window (Rust: `egui_winit::State`).
 Instantiate one of these per viewport/window.

 The window backends (egui_win32, egui_x11, egui_cocoa, egui_glfw, egui_sdl3) re-export it as their `State`
 (`alias State = egui_winit::State`). Two ways to use it:
 * `state.init(&window)` attaches it to the window: the backend's `pump_events` then delivers every window event to
   `on_window_event` itself (what eframe and egui_glow do).
 * `state::new(...)` (Rust: `State::new`) makes an unattached state; feed it events with `on_window_event`.

 Memory: events (and their texts), dropped files and the fallback clipboard are allocated with the state's
 `allocator` (given to `state::new` / `State.init`, `mem` by default). `take_egui_input` moves the events into the
 returned RawInput, which the caller owns and must release with `raw.free(state.allocator)` once egui has consumed it.
 The dropped files of a RawInput stay valid until the next `take_egui_input` (see `keep_dropped_files`).
*>
module egui_winit @feat(!WASM);
import egui, emath, epaint, std::time::clock, std::io, std::io::file, std::collections::list, std::math @norecurse;

<* The result of `State.on_window_event`. Rust: `egui_winit::EventResponse`. *>
struct EventResponse
{
	<*
	 If true, egui consumed this event, i.e. wants exclusive use of this event (e.g. a mouse click on an egui window,
	 or entering text into a text field). For instance, if you use egui for a game, you should only pass on the
	 events to your game when `consumed` is false. Note that egui uses `tab` to move focus between elements, so this
	 will always be true for tabs.
	*>
	bool consumed;
	<* Do we need an egui refresh because of this event? *>
	bool repaint;
}

<* A file dropped on a window: its path (Rust: egui-winit's private `NativeFile`). *>
struct NativeFile (DroppedFile)
{
	String path_; // allocated with the State's allocator
}

<* The path of the dropped file. *>
fn String NativeFile.path(&self) @dynamic => self.path_;

<*
 Read the whole file into memory allocated with `allocator`.
 @return? io::FILE_NOT_FOUND : "or any other error when the file cannot be read"
*>
fn char[]? NativeFile.bytes(&self, Allocator allocator) @dynamic => file::load(allocator, self.path_);

<* Handles the integration between egui and a native window. Rust: `egui_winit::State`. *>
struct State
{
	<* Allocates the events, their texts, the dropped files and the fallback clipboard (see the module docs). *>
	Allocator allocator;
	Context* egui_ctx_; // the egui context (null: zoom 1, OS from the build target, `consumed` always false)
	ViewportId viewport_id; // the viewport this state collects input for
	Clock start_time; // `time()` counts from here
	double start_offset; // the egui time when the state was made
	<* The current input state: changed by `on_window_event`, cleared by `take_egui_input` (Rust: `egui_input`). *>
	RawInput input;
	<* The current modifier state; stamped onto per-event `modifiers` fields. *>
	Modifiers modifiers;
	bool has_pointer_pos; // is `pointer_pos_in_points` set (the pointer is in the window)
	Pos2 pointer_pos_in_points; // last pointer position, native points
	bool any_pointer_button_down; // a simulated touch is down
	bool has_current_cursor_icon; // is `current_cursor_icon` what the window shows
	CursorIcon current_cursor_icon; // the cursor icon last applied to the window
	bool has_custom_cursor; // is `current_custom_cursor` what the window shows
	uptr current_custom_cursor; // the bitmap cursor last applied (keyed by the address of its pixels)
	Clipboard clipboard; // the OS clipboard (through the window backend)
	<* If true, mouse inputs will be treated as touches. Useful for debugging touch support in egui. *>
	bool simulate_touch_screen;
	bool has_pointer_touch_id; // is a touch being translated to the pointer
	ulong pointer_touch_id; // the touch that drives the pointer
	bool allow_ime_; // the last value given to `set_ime_allowed`
	bool clipboard_shortcuts_; // see `set_clipboard_shortcuts`
	bool has_ime_cursor_rect_px; // is `ime_cursor_rect_px` what the IME was last told
	Rect ime_cursor_rect_px; // the IME cursor area that the IME was last told, if it still has it
	IMEPurpose old_ime_purpose; // the IME purpose last applied
	bool has_scroll_momentum_monitor; // macOS: is `scroll_momentum_monitor` installed
	ScrollMomentumMonitor scroll_momentum_monitor; // macOS: detects momentum scrolling
	List{uint} pressed_processed_physical_keys; // Windows: physical keys whose press the IME consumed
	WinitWindow window; // the window `init` attached this state to (port)
	<*
	 The dropped files not released yet, oldest first: the batch delivered by the last `take_egui_input` (the first
	 `dropped_files_delivered`) followed by files dropped since. Released by the next `take_egui_input` or `free`.
	*>
	List{NativeFile*} dropped_files_;
	<* How many of `dropped_files_` the last `take_egui_input` handed to egui (released by the next one). *>
	sz dropped_files_delivered;
	<* The AccessKit adapter of the window, borrowed (null: none). Rust: `State::accesskit`. *>
	AccessKitAdapter accesskit;
}

<* Constructors of `State`. *>
module egui_winit::state @feat(!WASM);
import egui_winit, egui, std::time::clock, std::math @norecurse;

<*
 Construct a new instance (Rust: `State::new`). `display_target` gives the OS clipboard (if it implements
 `ClipboardBackend`); the state is not attached to it: feed it events with `on_window_event`, or use `State.init`.
 `native_pixels_per_point` 0 = unknown; `theme` SYSTEM_DEFAULT = unknown; `max_texture_side` 0 = unknown.
 The state's memory comes from `allocator` (see the module docs). Free it with `free`.
*>
fn egui_winit::State new(Context* egui_ctx, ViewportId viewport_id, WinitWindow display_target, float native_pixels_per_point = 0,
	SystemTheme theme = SYSTEM_DEFAULT, sz max_texture_side = 0, Allocator allocator = mem)
{
	egui_winit::State s = {
		.allocator = allocator,
		.egui_ctx_ = egui_ctx,
		.viewport_id = viewport_id,
		.start_time = clock::now(),
		.start_offset = egui_ctx ? math::max(egui_ctx.time(), 0.0) : 0.0,
		.clipboard = clipboard::new(display_target ? (ClipboardBackend)display_target : null, allocator),
		.clipboard_shortcuts_ = true,
		.old_ime_purpose = NORMAL,
	};
	s.input.init(allocator);
	// A zero List would allocate from tmem on its first push: give every list our allocator now.
	if (!s.input.hovered_files.is_initialized()) s.input.hovered_files.init(allocator);
	if (!s.input.dropped_files.is_initialized()) s.input.dropped_files.init(allocator);
	s.dropped_files_.init(allocator);
	s.pressed_processed_physical_keys.init(allocator);
	s.input.focused = false; // the window will tell us when we have focus
	s.input.viewport_id = viewport_id;
	s.input.viewport.native_pixels_per_point = native_pixels_per_point;
	s.input.system_theme = theme;
	if (env::DARWIN)
	{
		if (try monitor = scroll_momentum_monitor::install())
		{
			s.has_scroll_momentum_monitor = true;
			s.scroll_momentum_monitor = monitor;
		}
	}
	if (max_texture_side) s.set_max_texture_side(max_texture_side);
	return s;
}

module egui_winit @feat(!WASM);
import egui, emath, epaint, std::time::clock, std::io, std::io::file, std::collections::list, std::math @norecurse;

<*
 Start collecting input for `window` and attach to it: the window's events are routed to `on_window_event` by the
 backend's event pump. `max_texture_side`: the renderer's limit (e.g. Painter.max_texture_side()); 0 = unknown.
 `egui_ctx` may be null (see `State.egui_ctx_`). The state's memory comes from `allocator` (see the module docs).
 Detach with `free`.
 @require window != null : "State needs the Window it reads input from"
*>
fn void State.init(&self, WinitWindow window, sz max_texture_side = 0, Context* egui_ctx = null, Allocator allocator = mem)
{
	SystemTheme theme = &window.theme ? window.theme() : SYSTEM_DEFAULT;
	*self = state::new(egui_ctx, viewport_id::ROOT, window, (float)window.scale_factor(), theme, max_texture_side, allocator);
	self.input.focused = window.has_focus();
	self.window = window;
	if (&window.attach_state) window.attach_state(self);
}

<* Detach from the window and free pending events, the dropped files and the fallback clipboard. *>
fn void State.free(&self)
{
	if (self.window && &self.window.attach_state) self.window.attach_state(null);
	self.window = null;
	self.input.free(self.allocator);
	self.clipboard.free();
	self.release_dropped_files(self.dropped_files_.len());
	self.dropped_files_.free();
	self.pressed_processed_physical_keys.free();
}

<* Free the `count` oldest dropped files. *>
fn void State.release_dropped_files(&self, sz count) @private
{
	for (sz i = 0; i < count; i++)
	{
		NativeFile* f = self.dropped_files_[i];
		f.path_.free(self.allocator);
		alloc::free(self.allocator, f);
	}
	for (sz i = 0; i < count; i++) self.dropped_files_.remove_at(0);   // keep the newer files in order
	self.dropped_files_delivered = self.dropped_files_delivered > count ? self.dropped_files_delivered - count : 0;
}

<*
 Keep the dropped files of the last `take_egui_input` for one more `take_egui_input`: for a caller that did not let
 egui consume that RawInput yet (eframe keeps the input of a logic-only tick for the next pass). Port: Rust shares
 them with an `Arc`.
*>
fn void State.keep_dropped_files(&self) => self.dropped_files_delivered = 0;

<*
 Use `adapter` to expose egui's accessibility tree to assistive technologies (see `AccessKitAdapter`). The state
 borrows it: free it after the state. Rust: `State::init_accesskit` (which makes the `accesskit_winit::Adapter`; here
 the window backend makes it).
*>
fn void State.init_accesskit(&self, AccessKitAdapter adapter) => self.accesskit = adapter;

<*
 Call this when there is a new AccessKit action request (the request is copied, with the state's allocator).
 The result can be found in `egui_input` and be extracted with `take_egui_input`.
 Rust: `State::on_accesskit_action_request`.
*>
fn void State.on_accesskit_action_request(&self, AccessKitActionRequest request)
{
	self.input.events.push(event::accesskit_action_request(request, self.allocator));
}

<* Seconds since the state was made (continuing the egui context's time), from a monotonic clock. *>
fn double State.time(&self) => self.start_offset + (double)(long)self.start_time.to_now() / 1.0e9;

<* Queue an event for the next `take_egui_input` (its texts must be allocated with the state's `allocator`). *>
fn void State.push_event(&self, Event event) => self.input.events.push(event);

<*
 Call this once a graphics context has been created to update the maximum texture dimensions that egui will use.
 Rust: `State::set_max_texture_side`.
*>
fn void State.set_max_texture_side(&self, sz max_texture_side) { self.input.max_texture_side = max_texture_side; }

<* Use (or stop using, with null) an egui context: for `consumed`, the zoom factor and the OS. *>
fn void State.set_egui_ctx(&self, Context* egui_ctx) { self.egui_ctx_ = egui_ctx; }

<*
 Fetches text from the clipboard and returns it, allocated with `allocator`. Rust: `State::clipboard_text`.
 @return? CONTENT_NOT_AVAILABLE
*>
fn String? State.clipboard_text(&self, Allocator allocator = mem) => self.clipboard.get(allocator);

<*
 Fetches an image from the clipboard and returns it, if there is one and the platform backend supports it.
 Mirrors `clipboard_text` for images. Rust: `State::clipboard_image`.
 @return? CONTENT_NOT_AVAILABLE
*>
fn ColorImage? State.clipboard_image(&self, Allocator allocator = mem) => self.clipboard.get_image(allocator);

<* Places the text onto the clipboard. Rust: `State::set_clipboard_text`. *>
fn void State.set_clipboard_text(&self, String text) => self.clipboard.set_text(text);

<* Returns false or the last value that `set_ime_allowed` was called with, used for debouncing. Rust: `State::allow_ime`. *>
fn bool State.allow_ime(&self) => self.allow_ime_;

<* Set the last value that `set_ime_allowed` was called with. Rust: `State::set_allow_ime`. *>
fn void State.set_allow_ime(&self, bool allow) { self.allow_ime_ = allow; }

<* Are clipboard keyboard shortcuts translated into clipboard events? See `set_clipboard_shortcuts`. Rust: `State::clipboard_shortcuts`. *>
fn bool State.clipboard_shortcuts(&self) => self.clipboard_shortcuts_;

<*
 Should the platform clipboard keyboard shortcuts be translated into CUT, COPY and PASTE events?
 The shortcuts are Cmd/Ctrl+X/C/V, the dedicated Cut/Copy/Paste keys, and on Windows also Shift+Delete, Ctrl+Insert
 and Shift+Insert. If false, these key presses are instead passed on as ordinary KEY events, so your app can bind
 them to whatever it wants. Note that this means built-in widgets such as `TextEdit` will no longer respond to these
 shortcuts, since they listen for the clipboard events. Default: true. Rust: `State::set_clipboard_shortcuts`.
*>
fn void State.set_clipboard_shortcuts(&self, bool enabled) { self.clipboard_shortcuts_ = enabled; }

<* The egui context (null if none was given). Rust: `State::egui_ctx`. *>
fn Context* State.egui_ctx(&self) => self.egui_ctx_;

<* The current input state. This is changed by `on_window_event` and cleared by `take_egui_input`. Rust: `State::egui_input`. *>
fn RawInput* State.egui_input(&self) => &self.input;

<* The current input state, to change. Rust: `State::egui_input_mut`. *>
fn RawInput* State.egui_input_mut(&self) => &self.input;

<* Returns true when the pointer is currently inside the window. Rust: `State::is_pointer_in_window`. *>
fn bool State.is_pointer_in_window(&self) => self.has_pointer_pos;

<* Returns true if any (simulated touch) pointer button is currently held down. Rust: `State::is_any_pointer_button_down`. *>
fn bool State.is_any_pointer_button_down(&self) => self.any_pointer_button_down;

<* egui wants the pointer (Context.egui_wants_pointer_input); false without a Context. *>
fn bool State.wants_pointer_input(&self) => self.egui_ctx_ && self.egui_ctx_.egui_wants_pointer_input();
<* egui is using the pointer, e.g. dragging (Context.egui_is_using_pointer); false without a Context. *>
fn bool State.is_using_pointer(&self) => self.egui_ctx_ && self.egui_ctx_.egui_is_using_pointer();
<* egui wants keyboard input (Context.egui_wants_keyboard_input); false without a Context. *>
fn bool State.wants_keyboard_input(&self) => self.egui_ctx_ && self.egui_ctx_.egui_wants_keyboard_input();

<*
 Prepare for a new frame by extracting the accumulated input, as well as setting the time and the screen rectangle.
 Port: also fills `RawInput.viewport` (`update_viewport_info`), `pixels_per_point` (native: egui's Context applies its
 zoom) and `modifiers`. Rust: `State::take_egui_input`.
 The events are the caller's (free with `raw.free(self.allocator)`); the dropped files stay the state's and are valid
 until the next `take_egui_input`, which releases them (egui has consumed them by then).
*>
fn RawInput State.take_egui_input(&self, WinitWindow window)
{
	// The files of the previous batch were consumed by egui's pass: release them (R2.6: they used to pile up until `free`).
	self.release_dropped_files(self.dropped_files_delivered);
	self.dropped_files_delivered = self.dropped_files_.len();
	self.input.time = self.time();

	// On Windows, a minimized window will have 0 width and height (winit#208): then keep the previous rect.
	float native_ppp = (float)window.scale_factor();
	Vec2 screen_size_in_points = screen_size_in_pixels(window) / native_ppp;
	self.input.screen_rect = screen_size_in_points.x > 0 && screen_size_in_points.y > 0
		? rect::from_min_size({ 0, 0 }, screen_size_in_points) : (Rect){};

	// Tell egui which viewport is now active:
	self.input.viewport_id = self.viewport_id;
	update_viewport_info(&self.input.viewport, self.egui_ctx_, window, false);
	self.input.viewport.native_pixels_per_point = native_ppp;
	self.input.pixels_per_point = native_ppp;
	self.input.modifiers = self.modifiers;
	RawInput raw = self.input.take(self.allocator);
	// `take` may leave the file lists zero: keep them with our allocator (a zero List would use tmem).
	if (!self.input.hovered_files.is_initialized()) self.input.hovered_files.init(self.allocator);
	if (!self.input.dropped_files.is_initialized()) self.input.dropped_files.init(self.allocator);
	return raw;
}

<*
 Port: report the modifier keys the backend sees; sends a MODIFIERS_CHANGED window event when they changed (winit
 tracks this itself and sends the event).
*>
fn void State.update_modifiers(&self, WinitWindow window, ModifiersState state)
{
	Modifiers m = self.modifiers_from_state(state);
	if (m == self.modifiers) return;
	WindowEvent ev = window_event::modifiers_changed(state);
	self.on_window_event(window, &ev);
}

<* egui Modifiers from winit's ModifiersState (`command` = super on macOS, ctrl elsewhere). *>
fn Modifiers State.modifiers_from_state(&self, ModifiersState state)
{
	// Use `Context.os()` rather than the build target, as Rust does (it also works on the web there).
	bool is_mac = self.egui_ctx_ ? self.egui_ctx_.os().is_mac() : env::DARWIN;
	Modifiers m;
	m.alt = state.alt_key;
	m.ctrl = state.control_key;
	m.shift = state.shift_key;
	m.mac_cmd = is_mac && state.super_key;
	m.command = is_mac ? state.super_key : state.control_key;
	return m;
}

<*
 Port: release the buttons egui thinks are held at the last pointer position (after the OS took over the pointer for
 a native window move or resize and swallowed the release).
*>
fn void State.release_all_buttons(&self)
{
	if (!self.has_pointer_pos) return;
	self.push_event(event::pointer_button(self.pointer_pos_in_points, PRIMARY, false, self.modifiers));
}

<*
 Call this when there is a new event. The result can be found in `egui_input` and be extracted with
 `take_egui_input`. Rust: `State::on_window_event`.
*>
fn EventResponse State.on_window_event(&self, WinitWindow window, WindowEvent* event)
{
	if (self.accesskit) self.accesskit.process_event(window, event);
	switch (event.kind)
	{
		case SCALE_FACTOR_CHANGED:
			self.input.viewport.native_pixels_per_point = (float)event.scale_factor;
			return { .repaint = true };
		case MOUSE_INPUT:
			self.on_mouse_button_input(event.mouse_input.state, event.mouse_input.button);
			return { .repaint = true, .consumed = self.wants_pointer_input() };
		case MOUSE_WHEEL:
			self.on_mouse_wheel(window, event.wheel.delta, event.wheel.phase);
			return { .repaint = true, .consumed = self.wants_pointer_input() };
		case CURSOR_MOVED:
			self.on_cursor_moved(window, event.cursor_position);
			return { .repaint = true, .consumed = self.is_using_pointer() };
		case CURSOR_LEFT:
			self.has_pointer_pos = false;
			self.push_event(event::pointer_gone());
			return { .repaint = true };
		case TOUCH:
			self.on_touch(window, &event.touch);
			bool consumed = event.touch.phase == MOVED ? self.is_using_pointer() : self.wants_pointer_input();
			return { .repaint = true, .consumed = consumed };
		case IME:
			self.on_ime(&event.ime);
			return { .repaint = true, .consumed = self.wants_keyboard_input() };
		case KEYBOARD_INPUT:
			if (event.is_synthetic && event.key.state == PRESSED)
			{
				// Synthetic key presses (sent when the focus moves to the window) represent no real key presses.
				return { .repaint = true };
			}
			bool egui_wants_keyboard_input = self.wants_keyboard_input();
			if (try response = self.try_on_ime_processed_keyboard_input(&event.key, egui_wants_keyboard_input)) return response;
			self.on_keyboard_input(&event.key);
			// When pressing the Tab key, egui focuses the first focusable element, hence Tab always consumes.
			bool is_tab = event.key.has_logical_key && event.key.logical_key == TAB;
			return { .repaint = true, .consumed = egui_wants_keyboard_input || is_tab };
		case FOCUSED:
			// macOS reports focus changes unreliably (winit#4371): ask the window.
			bool focused = env::DARWIN ? window.has_focus() : event.focused;
			self.input.focused = focused;
			if (focused)
			{
				// The IME may have forgotten the cursor area while the window was unfocused.
				self.has_ime_cursor_rect_px = false;
			}
			else
			{
				// Avoid sticky modifiers when focus is lost (egui clears its own copy too).
				self.modifiers = {};
			}
			self.push_event(event::window_focused(focused));
			return { .repaint = true };
		case THEME_CHANGED:
			self.input.system_theme = event.theme;
			return { .repaint = true };
		case HOVERED_FILE:
			if (!self.input.hovered_files.is_initialized()) self.input.hovered_files.init(self.allocator);
			self.input.hovered_files.push({ .path = event.path.copy(self.allocator) });
			return { .repaint = true };
		case HOVERED_FILE_CANCELLED:
			foreach (f : self.input.hovered_files)
			{
				if (f.path.ptr) f.path.free(self.allocator);
				if (f.mime.ptr) f.mime.free(self.allocator);
			}
			self.input.hovered_files.clear();
			return { .repaint = true };
		case DROPPED_FILE:
			WindowEvent cancel = window_event::hovered_file_cancelled();
			self.on_window_event(window, &cancel);
			NativeFile* file = alloc::new(self.allocator, NativeFile, { .path_ = event.path.copy(self.allocator) });
			// Explicitly with our allocator: an implicitly initialized list would live in the temp allocator.
			if (!self.dropped_files_.is_initialized()) self.dropped_files_.init(self.allocator);
			self.dropped_files_.push(file);
			if (!self.input.dropped_files.is_initialized()) self.input.dropped_files.init(self.allocator);
			self.input.dropped_files.push(file);
			return { .repaint = true };
		case MODIFIERS_CHANGED:
			self.modifiers = self.modifiers_from_state(event.modifiers);
			self.push_event(event::modifiers_changed(self.modifiers));
			return { .repaint = true };
		// Things that may require repaint:
		case REDRAW_REQUESTED:
		case CURSOR_ENTERED:
		case DESTROYED:
		case OCCLUDED:
		case RESIZED:
		case TOUCHPAD_PRESSURE:
		case CLOSE_REQUESTED:
			return { .repaint = true };
		// Things we completely ignore:
		case ACTIVATION_TOKEN_DONE:
		case MOVED: // no new frame needed: the compositor shows the last frame at the new position
		case AXIS_MOTION:
		case DOUBLE_TAP_GESTURE:
			return {};
		case PINCH_GESTURE:
			// Positive delta values indicate magnification (zooming in).
			self.push_event(event::zoom((float)math::exp(event.gesture.delta)));
			return { .repaint = true, .consumed = self.wants_pointer_input() };
		case ROTATION_GESTURE:
			// Positive delta values indicate counterclockwise rotation; egui's sign convention is the opposite.
			self.push_event(event::rotate(-(float)(event.gesture.delta * math::PI / 180.0)));
			return { .repaint = true, .consumed = self.wants_pointer_input() };
		case PAN_GESTURE:
			float native_ppp = (float)window.scale_factor();
			Vec2 delta = { event.gesture.pan.x, event.gesture.pan.y };
			self.push_event(event::mouse_wheel(POINT, delta / native_ppp, self.modifiers, to_egui_touch_phase(event.gesture.phase), TRACKPAD));
			return { .repaint = true, .consumed = self.wants_pointer_input() };
	}
}

<*
 On Windows the IME still delivers the key events it processed (winit#4508): they have `ime_processed` set
 (VK_PROCESSKEY). Filter them, and the releases of their keys, out. Rust: `State::try_on_ime_processed_keyboard_input`.
 @return? NOT_SUPPORTED : "the event is a normal key event"
*>
fn EventResponse? State.try_on_ime_processed_keyboard_input(&self, KeyEvent* event, bool egui_wants_keyboard_input)
{
	if (!env::WIN32 || !self.allow_ime_) return NOT_SUPPORTED~;
	if (event.ime_processed)
	{
		if (!self.pressed_processed_physical_keys.is_initialized()) self.pressed_processed_physical_keys.init(self.allocator);
		self.pressed_processed_physical_keys.push(event.physical_code);
		return { .consumed = egui_wants_keyboard_input };
	}
	if (event.state == RELEASED)
	{
		foreach (i, code : self.pressed_processed_physical_keys)
		{
			if (code == event.physical_code)
			{
				self.pressed_processed_physical_keys.remove_at(i);
				return { .consumed = egui_wants_keyboard_input };
			}
		}
	}
	return NOT_SUPPORTED~;
}

<* The number of UTF-8 characters in `text` (counting lead bytes). *>
fn usz char_count(String text) @local
{
	usz n = 0;
	foreach (c : text) if (c >> 6 != 0x2) n++;
	return n;
}

<* Handle an input method event. Rust: `State::on_ime`. *>
fn void State.on_ime(&self, Ime* ime)
{
	switch (ime.kind)
	{
		case ENABLED:
			// A newly enabled IME doesn't know the cursor area yet.
			self.has_ime_cursor_rect_px = false;
		case DISABLED:
			break;
		case PREEDIT:
			String text = ime.text;
			bool has_range = false;
			usz start_chars, middle_chars;
			if (ime.has_cursor)
			{
				usz start = ime.cursor[0];
				usz end = ime.cursor[1];
				if (start <= end && end <= text.len)
				{
					start_chars = char_count(text[:start]);
					middle_chars = char_count(text[start:end - start]);
					// Windows: winit reports the cursor at the start of the preedit text with the Korean IME (egui#8083).
					has_range = !(env::WIN32 && start_chars == 0 && middle_chars == 0);
				}
				else
				{
					io::eprintfn("egui_winit: ignoring the invalid IME preedit range %d..%d", start, end);
				}
			}
			String owned = text.copy(self.allocator);
			self.push_event(event::ime(has_range ? ime_event::preedit_with_range(owned, start_chars, start_chars + middle_chars)
			                                    : ime_event::preedit(owned)));
		case COMMIT:
			self.push_event(event::ime(ime_event::commit(ime.text.copy(self.allocator))));
	}
}

<*
 Forward raw mouse motion (e.g. a `DeviceEvent` MOUSE_MOTION) to egui as MOUSE_MOVED. The motion is ignored unless the
 pointer is inside the window or a pointer button is held down, so that mouse motion elsewhere on the screen doesn't
 cause repaints. Returns true if the event was sent to egui. Rust: `State::on_mouse_motion`.
*>
fn bool State.on_mouse_motion(&self, double[<2>] delta)
{
	if (!self.is_pointer_in_window() && !self.any_pointer_button_down) return false;
	self.push_event(event::mouse_moved({ (float)delta.x, (float)delta.y }));
	return true;
}

<* A mouse button press/release at the last pointer position (or a simulated touch). *>
fn void State.on_mouse_button_input(&self, ElementState state, MouseButton winit_button)
{
	if (!self.has_pointer_pos) return;
	PointerButton? button = translate_mouse_button(winit_button);
	if (catch button) return;
	Pos2 pos = self.pointer_pos_in_points;
	bool pressed = state == PRESSED;
	self.push_event(event::pointer_button(pos, button, pressed, self.modifiers));

	// Middle-click pastes the PRIMARY selection on X11 and Wayland:
	if (pressed && button == MIDDLE)
	{
		if (try text = self.clipboard.get_primary_text(self.allocator))
		{
			if (text.len)
			{
				self.push_event(event::middle_click_paste(pos, text));
			}
			else
			{
				text.free(self.allocator);
			}
		}
	}

	if (self.simulate_touch_screen)
	{
		if (pressed)
		{
			self.any_pointer_button_down = true;
			self.push_event(event::touch((TouchDeviceId)0, (TouchId)0, START, pos));
		}
		else
		{
			self.any_pointer_button_down = false;
			self.push_event(event::pointer_gone());
			self.push_event(event::touch((TouchDeviceId)0, (TouchId)0, END, pos));
		}
	}
}

<* The pointer moved to `pos_in_pixels` (physical pixels in the window): PointerMoved (or a simulated touch). *>
fn void State.on_cursor_moved(&self, WinitWindow window, double[<2>] pos_in_pixels)
{
	float native_ppp = (float)window.scale_factor();
	Pos2 pos_in_points = { (float)pos_in_pixels.x / native_ppp, (float)pos_in_pixels.y / native_ppp };
	self.has_pointer_pos = true;
	self.pointer_pos_in_points = pos_in_points;

	if (self.simulate_touch_screen)
	{
		if (self.any_pointer_button_down)
		{
			self.push_event(event::pointer_moved(pos_in_points));
			self.push_event(event::touch((TouchDeviceId)0, (TouchId)0, MOVE, pos_in_points));
		}
	}
	else
	{
		self.push_event(event::pointer_moved(pos_in_points));
	}
}

<* A touch: egui Touch event, and the first finger also drives the pointer. *>
fn void State.on_touch(&self, WinitWindow window, Touch* touch)
{
	float native_ppp = (float)window.scale_factor();
	Pos2 pos = { (float)touch.location.x / native_ppp, (float)touch.location.y / native_ppp };

	// Emit touch event
	TouchDeviceId device = (TouchDeviceId)touch.device_id;
	egui::TouchPhase phase = to_egui_touch_phase(touch.phase);
	if (try force = touch.force.normalized())
	{
		self.push_event(event::touch_with_force(device, (TouchId)touch.id, phase, pos, (float)force));
	}
	else
	{
		self.push_event(event::touch(device, (TouchId)touch.id, phase, pos));
	}

	// If we're not yet translating a touch or we're translating this very touch ...
	if (!self.has_pointer_touch_id || self.pointer_touch_id == touch.id)
	{
		// ... emit PointerButton resp. PointerMoved events to emulate mouse
		switch (touch.phase)
		{
			case STARTED:
				self.has_pointer_touch_id = true;
				self.pointer_touch_id = touch.id;
				// First move the pointer to the right location
				self.on_cursor_moved(window, touch.location);
				self.on_mouse_button_input(PRESSED, LEFT);
			case MOVED:
				self.on_cursor_moved(window, touch.location);
			case ENDED:
				self.has_pointer_touch_id = false;
				self.on_mouse_button_input(RELEASED, LEFT);
				// The pointer should vanish completely to not get any hover effects
				self.has_pointer_pos = false;
				self.push_event(event::pointer_gone());
			case CANCELLED:
				self.has_pointer_touch_id = false;
				self.has_pointer_pos = false;
				self.push_event(event::pointer_gone());
		}
	}
}

<* A wheel / trackpad scroll: MouseWheel event in lines or points. *>
fn void State.on_mouse_wheel(&self, WinitWindow window, MouseScrollDelta delta, TouchPhase phase)
{
	MouseWheelUnit unit;
	Vec2 d;
	switch (delta.kind)
	{
		case LINE_DELTA:
			unit = LINE;
			d = { (float)delta.delta.x, (float)delta.delta.y };
		case PIXEL_DELTA:
			unit = POINT;
			d = (Vec2){ (float)delta.delta.x, (float)delta.delta.y } / (float)window.scale_factor();
	}
	// macOS: tell momentum scrolling, trackpads (precise deltas) and wheels apart.
	MouseWheelSource source = UNKNOWN;
	if (env::DARWIN)
	{
		if (self.has_scroll_momentum_monitor && self.scroll_momentum_monitor.latest_scroll_event_is_momentum())
		{
			source = MOMENTUM;
		}
		else
		{
			source = unit == POINT ? TRACKPAD : WHEEL;
		}
	}
	self.push_event(event::mouse_wheel(unit, d, self.modifiers, to_egui_touch_phase(phase), source));
}

<* A key event: Copy/Cut/Paste shortcuts, Key and Text events. *>
fn void State.on_keyboard_input(&self, KeyEvent* event)
{
	bool pressed = event.state == PRESSED;

	// "Logical OR physical key" is a fallback mechanism for keyboard layouts without Latin characters: it lets them
	// emit events as if the corresponding keys from the Latin layout were pressed (egui#3653).
	if (event.has_logical_key || event.has_physical_key)
	{
		Key active_key = event.has_logical_key ? event.logical_key : event.physical_key;
		if (pressed && self.clipboard_shortcuts_)
		{
			if (is_cut_command(self.modifiers, active_key))
			{
				self.push_event(event::cut());
				return;
			}
			if (is_copy_command(self.modifiers, active_key))
			{
				self.push_event(event::copy());
				return;
			}
			if (is_paste_command(self.modifiers, active_key))
			{
				if (try contents = self.clipboard.get(self.allocator))
				{
					String text = contents.treplace("\r\n", "\n").copy(self.allocator);
					contents.free(self.allocator);
					if (text.len)
					{
						self.push_event(event::paste(text));
					}
					else
					{
						text.free(self.allocator);
					}
				}
				else if (try image = self.clipboard.get_image(self.allocator))
				{
					// No usable text on the clipboard (e.g. an image was copied with Snipping Tool): paste the image.
					ColorImage* boxed = alloc::new(self.allocator, ColorImage, image);
					self.push_event(event::paste_image(boxed));
				}
				return;
			}
		}
		if (event.has_physical_key)
		{
			self.push_event(event::key_with_physical(active_key, event.physical_key, pressed, false, self.modifiers));
		}
		else
		{
			self.push_event(event::key(active_key, pressed, false, self.modifiers)); // egui fills in `repeat`
		}
	}

	String text = event.text;
	// Make sure there is text, and that it is not control characters (e.g. delete is "\u{f728}" on macOS).
	if (text.len && is_printable_text(text))
	{
		// On some platforms we get here when the user presses Cmd-C (copy), ctrl-W, etc.: ignore these characters.
		// Also make sure the key is pressed (not released): on Linux, text might come with releases too.
		bool is_cmd = self.modifiers.ctrl || self.modifiers.command || self.modifiers.mac_cmd;
		if (pressed && !is_cmd) self.push_event(event::text(text.copy(self.allocator)));
	}
}

<*
 Call with the output given by egui. This will, if needed: update the cursor, copy text to the clipboard, open any
 clicked urls and update the IME. Rust: `State::handle_platform_output`.
*>
fn void State.handle_platform_output(&self, WinitWindow window, PlatformOutput* platform_output)
{
	self.handle_platform_output_inner(window, false, platform_output);
}

<*
 Same as `handle_platform_output`, but also applies `PlatformOutput.cursor_image` (a bitmap cursor) when the backend
 can (Rust: needs the `ActiveEventLoop` to register a `CustomCursor`; here the window does it).
 Rust: `State::handle_platform_output_with_event_loop`.
*>
fn void State.handle_platform_output_with_event_loop(&self, WinitWindow window, PlatformOutput* platform_output)
{
	self.handle_platform_output_inner(window, true, platform_output);
}

<* `handle_platform_output` with or without custom cursor images. *>
fn void State.handle_platform_output_inner(&self, WinitWindow window, bool custom_cursors, PlatformOutput* platform_output)
{
	foreach (&command : platform_output.commands)
	{
		switch (command.kind)
		{
			case COPY_TEXT:
				self.clipboard.set_text(command.text);
			case TEXT_SELECTION_SETTLED:
				self.clipboard.set_primary_text(command.text);
			case COPY_IMAGE:
				self.clipboard.set_image(&command.image);
			case OPEN_URL:
				if (&window.open_url)
				{
					window.open_url(command.open_url.url);
				}
				else
				{
					io::eprintfn("egui_winit: cannot open %s: the window backend cannot open urls", command.open_url.url);
				}
		}
	}
	if (platform_output.commands.is_empty())
	{
		// Older single-value forms (filled by egui alongside the commands; set by hand by some callers).
		if (platform_output.copied_text.len) self.clipboard.set_text(platform_output.copied_text);
		if (platform_output.open_url.len && &window.open_url) window.open_url(platform_output.open_url);
	}

	self.apply_cursor(window, custom_cursors, platform_output.cursor_icon,
	                  platform_output.has_cursor_image ? &platform_output.cursor_image : null);

	bool has_ime = platform_output.has_ime || platform_output.has_ime_rect;
	IMEOutput ime = platform_output.has_ime ? platform_output.ime
		: (IMEOutput){ .rect = platform_output.ime_rect, .cursor_rect = platform_output.ime_rect };
	bool allow_ime = has_ime;
	bool is_toggling_ime = self.allow_ime_ != allow_ime;
	if (is_toggling_ime)
	{
		self.allow_ime_ = allow_ime;
		// Windows: defensively forget the keys the IME processed.
		if (!allow_ime) self.pressed_processed_physical_keys.clear();
		if (&window.set_ime_allowed) window.set_ime_allowed(allow_ime);
		self.has_ime_cursor_rect_px = false;
	}

	if (has_ime)
	{
		if (!is_toggling_ime && ime.should_interrupt_composition && &window.set_ime_allowed)
		{
			window.set_ime_allowed(false);
			window.set_ime_allowed(true);
			self.has_ime_cursor_rect_px = false;
		}
		if (ime.purpose != self.old_ime_purpose)
		{
			self.old_ime_purpose = ime.purpose;
			if (&window.set_ime_purpose) window.set_ime_purpose(ime.purpose);
		}
		float ppp = pixels_per_point(self.egui_ctx_, window);
		Rect r = { ime.cursor_rect.min * ppp, ime.cursor_rect.max * ppp };
		// Only when it changed, or the IME may have lost it (calling it every frame repaints every frame on Wayland).
		if (!self.has_ime_cursor_rect_px || !self.ime_cursor_rect_px.eq(r))
		{
			self.has_ime_cursor_rect_px = true;
			self.ime_cursor_rect_px = r;
			if (&window.set_ime_cursor_area)
			{
				window.set_ime_cursor_area({ (int)r.min.x, (int)r.min.y },
				                           { (uint)math::max(r.width(), 0.0f), (uint)math::max(r.height(), 0.0f) });
			}
		}
	}
	else
	{
		self.has_ime_cursor_rect_px = false;
	}

	if (self.accesskit && platform_output.has_accesskit_update) self.accesskit.update_if_active(&platform_output.accesskit_update);
}

<*
 Apply either a bitmap cursor (when `custom_cursors` and an image is given) or the standard `cursor_icon` to the
 window, without re-applying an unchanged cursor (that flickers on Windows). Rust: `State::apply_cursor`.
*>
fn void State.apply_cursor(&self, WinitWindow window, bool custom_cursors, CursorIcon cursor_icon, CustomCursorImage* cursor_image)
{
	if (!self.is_pointer_in_window())
	{
		// Drop both caches so the cursor gets re-applied once the pointer comes back.
		self.has_current_cursor_icon = false;
		self.has_custom_cursor = false;
		return;
	}
	if (custom_cursors && cursor_image && &window.set_custom_cursor)
	{
		uptr key = (uptr)cursor_image.rgba.ptr;
		if (self.has_custom_cursor && self.current_custom_cursor == key) return;
		if (catch err = window.set_custom_cursor(cursor_image))
		{
			io::eprintfn("egui_winit: invalid cursor bitmap, falling back to cursor_icon: %s", err);
			self.has_custom_cursor = false;
			self.set_cursor_icon_inner(window, cursor_icon);
			return;
		}
		window.set_cursor_visible(true);
		self.has_custom_cursor = true;
		self.current_custom_cursor = key;
		// Resync so that the next icon-only path notices a real change.
		self.has_current_cursor_icon = false;
		return;
	}
	self.has_custom_cursor = false;
	self.set_cursor_icon_inner(window, cursor_icon);
}

<* Icon-only path of `apply_cursor`. Rust: `State::set_cursor_icon_inner`. *>
fn void State.set_cursor_icon_inner(&self, WinitWindow window, CursorIcon cursor_icon)
{
	// Prevent flickering near frame boundary when Windows tries to control the cursor icon for window resizing.
	if (self.has_current_cursor_icon && self.current_cursor_icon == cursor_icon) return;
	self.has_current_cursor_icon = true;
	self.current_cursor_icon = cursor_icon;
	if (cursor_icon == NONE)
	{
		window.set_cursor_visible(false);
	}
	else
	{
		window.set_cursor_visible(true);
		window.set_cursor(cursor_icon);
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// macos_scroll_momentum.rs

<*
 Detects the OS-driven momentum ("kinetic") phase of trackpad scrolling on macOS. AppKit reports it via
 `NSEvent.momentumPhase`, which winit collapses into the regular touch phase; egui_cocoa sees the NSEvents itself and
 records the phase of each scroll event here (`record`). Rust: `egui_winit::ScrollMomentumMonitor` (macOS only).
*>
struct ScrollMomentumMonitor
{
	bool latest_is_momentum; // was the latest scroll event part of a momentum phase
}

<* Is the latest scroll event part of the momentum phase? Rust: `ScrollMomentumMonitor::latest_scroll_event_is_momentum`. *>
fn bool ScrollMomentumMonitor.latest_scroll_event_is_momentum(&self) => self.latest_is_momentum;

<* Record the `momentumPhase` of a scroll NSEvent (0 = none). *>
fn void ScrollMomentumMonitor.record(&self, ulong momentum_phase) { self.latest_is_momentum = momentum_phase != 0; }

<* Constructors of `ScrollMomentumMonitor`. *>
module egui_winit::scroll_momentum_monitor @feat(!WASM);
import egui_winit;

<*
 Install the monitor. Rust: `ScrollMomentumMonitor::install`.
 @return? egui_winit::NOT_SUPPORTED : "not on macOS"
*>
fn ScrollMomentumMonitor? install()
{
	return env::DARWIN ? (ScrollMomentumMonitor){} : egui_winit::NOT_SUPPORTED~;
}
