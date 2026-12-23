<*
 The window events the backends deliver to `State.on_window_event` (Rust: `winit::event::WindowEvent` and friends).

 winit is not available to C3, so each window backend of this port (egui_win32, egui_x11, egui_cocoa, egui_glfw,
 egui_sdl3) plays winit's part: it turns its native messages into these events. Keys arrive already translated to
 egui keys (Rust: `key_from_winit_key` / `key_from_key_code`), since each OS reports them differently.

 Strings in events (`KeyEvent.text`, `Ime.text`, file paths) are borrowed: `State` copies what it keeps.
*>
module egui_winit @feat(!WASM);
import egui, emath;

<* Whether a key or button is pressed or released. Rust: `winit::event::ElementState`. *>
enum ElementState : char
{
	RELEASED, // the key or button is up
	PRESSED, // the key or button is down
}

<* True for PRESSED. Rust: `ElementState::is_pressed`. *>
fn bool ElementState.is_pressed(self) => self == PRESSED;

<* A button of a mouse. Rust: `winit::event::MouseButton`. *>
enum MouseButton : char
{
	LEFT, // the primary button
	RIGHT, // the secondary button
	MIDDLE, // the wheel button
	BACK, // the "back" side button
	FORWARD, // the "forward" side button
	OTHER, // any other button (Rust: `Other(u16)`, the number is in `MouseInput.other`)
}

<* The phase of a touch or a gesture. Rust: `winit::event::TouchPhase`. *>
enum TouchPhase : char
{
	STARTED, // a finger touched the screen, or a gesture started
	MOVED, // a finger moved, or the gesture continues
	ENDED, // a finger was lifted, or the gesture ended
	CANCELLED, // the system cancelled the touch or gesture
}

<*
 The modifier keys held. Rust: `winit::keyboard::ModifiersState` (its `shift_key()`, `control_key()`, `alt_key()` and
 `super_key()` are the fields).
*>
bitstruct ModifiersState : char
{
	bool shift_key : 0; // either shift key
	bool control_key : 1; // either control key
	bool alt_key : 2; // either alt (option) key
	bool super_key : 3; // the "logo" key: the Windows key, or the command key on macOS
}

<* Same modifier keys? *>
fn bool ModifiersState.eq(self, ModifiersState other) @operator(==) => (char)self == (char)other;

<*
 A key press or release. Rust: `winit::event::KeyEvent`. The keys are egui keys: the backend translates its own key
 codes (Rust: `key_from_winit_key` for the logical key, `key_from_key_code` for the physical key).
*>
struct KeyEvent
{
	bool has_logical_key; // is `logical_key` set (an unknown or dead key has none)
	Key logical_key; // the key after the keyboard layout, e.g. what "Ctrl+F" means on a Dvorak layout
	bool has_physical_key; // is `physical_key` set
	Key physical_key; // the position of the key, named after the US layout (for non-Latin layouts and games)
	uint physical_code; // the native code of the physical key (scancode), 0 = unknown; identifies the key for releases
	String text; // the text this key press produced (borrowed; empty = none)
	ElementState state; // pressed or released
	bool repeat; // an auto-repeat of a held key
	bool ime_processed; // the IME consumed this key (Windows `VK_PROCESSKEY`; Rust: `logical_key == NamedKey::Process`)
}

<* What an IME event is about. Rust: the variants of `winit::event::Ime`. *>
enum ImeKind : char
{
	ENABLED, // the IME was enabled
	PREEDIT, // a new composing text should be set at the cursor position (`text`, `cursor`)
	COMMIT, // text should be inserted (`text`)
	DISABLED, // the IME was disabled
}

<* An input method event. Rust: `winit::event::Ime`. *>
struct Ime
{
	ImeKind kind; // which event
	String text; // PREEDIT / COMMIT text (borrowed)
	bool has_cursor; // PREEDIT: is `cursor` set
	usz[2] cursor; // PREEDIT: the byte range of the active part of the preedit text
}

<* How a scroll delta is measured. Rust: the variants of `winit::event::MouseScrollDelta`. *>
enum MouseScrollDeltaKind : char
{
	LINE_DELTA, // lines (and columns) to scroll, as a mouse wheel reports them
	PIXEL_DELTA, // physical pixels to scroll, as a touchpad reports them
}

<* A scroll amount. Positive y scrolls the content down (the wheel moves away from the user). Rust: `MouseScrollDelta`. *>
struct MouseScrollDelta
{
	MouseScrollDeltaKind kind; // the unit of `delta`
	double[<2>] delta; // lines or physical pixels
}

<* What a `Force` holds. *>
enum ForceKind : char
{
	NONE, // the device reports no force
	NORMALIZED, // `force` is 0..=1
	CALIBRATED, // `force` relative to `max_possible_force` (iOS)
}

<* The force of a touch. Rust: `Option<winit::event::Force>`. *>
struct Force
{
	ForceKind kind; // which form
	double force; // the force
	double max_possible_force; // CALIBRATED: the force of a full press
}

<*
 The force, normalized to 0..=1. Rust: `Force::normalized`.
 @return? NOT_SUPPORTED : "the device reports no force"
*>
fn double? Force.normalized(&self)
{
	switch (self.kind)
	{
		case NONE: return NOT_SUPPORTED~;
		case NORMALIZED: return self.force;
		case CALIBRATED: return self.max_possible_force > 0 ? self.force / self.max_possible_force : 0;
	}
}

<* A touch on a touch screen. Rust: `winit::event::Touch`. *>
struct Touch
{
	ulong device_id; // the touch device (hashed into egui's TouchDeviceId)
	TouchPhase phase; // started, moved, ended or cancelled
	double[<2>] location; // physical pixels, relative to the window's inner area
	Force force; // the pressure, if the device reports it
	ulong id; // unique for each finger until it is lifted
}

<* MOUSE_INPUT payload. *>
struct MouseInput
{
	ElementState state; // pressed or released
	MouseButton button; // which button
	ushort other; // OTHER: the button number
}

<* MOUSE_WHEEL payload. *>
struct MouseWheel
{
	MouseScrollDelta delta; // the scroll amount
	TouchPhase phase; // touchpads bracket a scroll with STARTED / ENDED; a wheel sends MOVED
}

<* PINCH_GESTURE, PAN_GESTURE and ROTATION_GESTURE payload. *>
struct Gesture
{
	double delta; // PINCH: magnification (positive = zoom in); ROTATION: degrees, counter-clockwise
	float[<2>] pan; // PAN: physical pixels
	TouchPhase phase; // the phase of the gesture
}

<* TOUCHPAD_PRESSURE payload. *>
struct TouchpadPressure
{
	float pressure; // 0..=1
	long stage; // click level
}

<* AXIS_MOTION payload. *>
struct AxisMotion
{
	uint axis; // the axis
	double value; // its value
}

<* Which `WindowEvent` this is (Rust's variant names, in Rust's order). *>
enum WindowEventKind : char
{
	ACTIVATION_TOKEN_DONE, // an activation token was created
	RESIZED, // `size`: the new inner size, physical pixels
	MOVED, // `position`: the new outer position, physical pixels
	CLOSE_REQUESTED, // the user asked to close the window
	DESTROYED, // the window was destroyed
	DROPPED_FILE, // `path`: a file was dropped on the window
	HOVERED_FILE, // `path`: a file is being dragged over the window
	HOVERED_FILE_CANCELLED, // the drag left the window or was cancelled
	FOCUSED, // `focused`: the window gained or lost keyboard focus
	KEYBOARD_INPUT, // `key`, `is_synthetic`
	MODIFIERS_CHANGED, // `modifiers`
	IME, // `ime`
	CURSOR_MOVED, // `cursor_position`: physical pixels relative to the inner area
	CURSOR_ENTERED, // the pointer entered the window
	CURSOR_LEFT, // the pointer left the window
	MOUSE_WHEEL, // `wheel`
	MOUSE_INPUT, // `mouse_input`
	PINCH_GESTURE, // `gesture.delta` = magnification
	PAN_GESTURE, // `gesture.pan`
	DOUBLE_TAP_GESTURE, // a double tap on a touchpad (smart magnification)
	ROTATION_GESTURE, // `gesture.delta` = degrees
	TOUCHPAD_PRESSURE, // `touchpad_pressure`
	AXIS_MOTION, // `axis_motion`
	TOUCH, // `touch`
	SCALE_FACTOR_CHANGED, // `scale_factor`: the new native pixels per point
	THEME_CHANGED, // `theme`: LIGHT or DARK
	OCCLUDED, // `occluded`
	REDRAW_REQUESTED, // the OS asks for a repaint
}

<* An event of a window. Which payload is set depends on `kind`. Rust: `winit::event::WindowEvent`. *>
struct WindowEvent
{
	WindowEventKind kind; // which event
	bool is_synthetic; // KEYBOARD_INPUT: a fake event winit-style backends send when the focus changes
	union
	{
		uint[<2>] size; // RESIZED
		int[<2>] position; // MOVED
		String path; // DROPPED_FILE / HOVERED_FILE (borrowed)
		bool focused; // FOCUSED
		KeyEvent key; // KEYBOARD_INPUT
		ModifiersState modifiers; // MODIFIERS_CHANGED
		Ime ime; // IME
		double[<2>] cursor_position; // CURSOR_MOVED
		MouseWheel wheel; // MOUSE_WHEEL
		MouseInput mouse_input; // MOUSE_INPUT
		Gesture gesture; // PINCH_GESTURE / PAN_GESTURE / ROTATION_GESTURE
		TouchpadPressure touchpad_pressure; // TOUCHPAD_PRESSURE
		AxisMotion axis_motion; // AXIS_MOTION
		Touch touch; // TOUCH
		double scale_factor; // SCALE_FACTOR_CHANGED
		SystemTheme theme; // THEME_CHANGED
		bool occluded; // OCCLUDED
	}
}

<* Which `DeviceEvent` this is. *>
enum DeviceEventKind : char
{
	ADDED, // a device was connected
	REMOVED, // a device was disconnected
	MOUSE_MOTION, // `delta`: raw, unaccelerated mouse motion
	MOUSE_WHEEL, // `wheel`
	MOTION, // `axis`, `value`: motion on some analog axis
	BUTTON, // `button`, `state`
	KEY, // `physical_code`, `state`
}

<* A raw device event, not tied to a window. Rust: `winit::event::DeviceEvent`. *>
struct DeviceEvent
{
	DeviceEventKind kind; // which event
	double[<2>] delta; // MOUSE_MOTION
	MouseScrollDelta wheel; // MOUSE_WHEEL
	uint axis; // MOTION
	double value; // MOTION
	uint button; // BUTTON
	uint physical_code; // KEY
	ElementState state; // BUTTON / KEY
}

<*
 Short and fast description of a device event. Useful for logging and profiling.
 Rust: `egui_winit::short_device_event_description`.
*>
fn String short_device_event_description(DeviceEvent* event)
{
	switch (event.kind)
	{
		case ADDED: return "DeviceEvent::Added";
		case REMOVED: return "DeviceEvent::Removed";
		case MOUSE_MOTION: return "DeviceEvent::MouseMotion";
		case MOUSE_WHEEL: return "DeviceEvent::MouseWheel";
		case MOTION: return "DeviceEvent::Motion";
		case BUTTON: return "DeviceEvent::Button";
		case KEY: return "DeviceEvent::Key";
	}
}

<*
 Short and fast description of a window event. Useful for logging and profiling.
 Rust: `egui_winit::short_window_event_description`.
*>
fn String short_window_event_description(WindowEvent* event)
{
	switch (event.kind)
	{
		case ACTIVATION_TOKEN_DONE: return "WindowEvent::ActivationTokenDone";
		case RESIZED: return "WindowEvent::Resized";
		case MOVED: return "WindowEvent::Moved";
		case CLOSE_REQUESTED: return "WindowEvent::CloseRequested";
		case DESTROYED: return "WindowEvent::Destroyed";
		case DROPPED_FILE: return "WindowEvent::DroppedFile";
		case HOVERED_FILE: return "WindowEvent::HoveredFile";
		case HOVERED_FILE_CANCELLED: return "WindowEvent::HoveredFileCancelled";
		case FOCUSED: return "WindowEvent::Focused";
		case KEYBOARD_INPUT: return "WindowEvent::KeyboardInput";
		case MODIFIERS_CHANGED: return "WindowEvent::ModifiersChanged";
		case IME: return "WindowEvent::Ime";
		case CURSOR_MOVED: return "WindowEvent::CursorMoved";
		case CURSOR_ENTERED: return "WindowEvent::CursorEntered";
		case CURSOR_LEFT: return "WindowEvent::CursorLeft";
		case MOUSE_WHEEL: return "WindowEvent::MouseWheel";
		case MOUSE_INPUT: return "WindowEvent::MouseInput";
		case PINCH_GESTURE: return "WindowEvent::PinchGesture";
		case PAN_GESTURE: return "WindowEvent::PanGesture";
		case DOUBLE_TAP_GESTURE: return "WindowEvent::DoubleTapGesture";
		case ROTATION_GESTURE: return "WindowEvent::RotationGesture";
		case TOUCHPAD_PRESSURE: return "WindowEvent::TouchpadPressure";
		case AXIS_MOTION: return "WindowEvent::AxisMotion";
		case TOUCH: return "WindowEvent::Touch";
		case SCALE_FACTOR_CHANGED: return "WindowEvent::ScaleFactorChanged";
		case THEME_CHANGED: return "WindowEvent::ThemeChanged";
		case OCCLUDED: return "WindowEvent::Occluded";
		case REDRAW_REQUESTED: return "WindowEvent::RedrawRequested";
	}
}

<* Constructors of `WindowEvent`, one per variant (Rust: `WindowEvent::...`). *>
module egui_winit::window_event @feat(!WASM);
import egui_winit, egui;

<* Rust: `WindowEvent::Resized`. *>
fn WindowEvent resized(uint[<2>] size) => { .kind = RESIZED, .size = size };
<* Rust: `WindowEvent::Moved`. *>
fn WindowEvent moved(int[<2>] position) => { .kind = MOVED, .position = position };
<* Rust: `WindowEvent::CloseRequested`. *>
fn WindowEvent close_requested() => { .kind = CLOSE_REQUESTED };
<* Rust: `WindowEvent::Destroyed`. *>
fn WindowEvent destroyed() => { .kind = DESTROYED };
<* Rust: `WindowEvent::DroppedFile`; `path` is borrowed. *>
fn WindowEvent dropped_file(String path) => { .kind = DROPPED_FILE, .path = path };
<* Rust: `WindowEvent::HoveredFile`; `path` is borrowed. *>
fn WindowEvent hovered_file(String path) => { .kind = HOVERED_FILE, .path = path };
<* Rust: `WindowEvent::HoveredFileCancelled`. *>
fn WindowEvent hovered_file_cancelled() => { .kind = HOVERED_FILE_CANCELLED };
<* Rust: `WindowEvent::Focused`. *>
fn WindowEvent focused(bool focused) => { .kind = FOCUSED, .focused = focused };
<* Rust: `WindowEvent::KeyboardInput`. *>
fn WindowEvent keyboard_input(egui_winit::KeyEvent key, bool is_synthetic = false) => { .kind = KEYBOARD_INPUT, .key = key, .is_synthetic = is_synthetic };
<* Rust: `WindowEvent::ModifiersChanged`. *>
fn WindowEvent modifiers_changed(ModifiersState modifiers) => { .kind = MODIFIERS_CHANGED, .modifiers = modifiers };
<* Rust: `WindowEvent::Ime`. *>
fn WindowEvent ime(Ime ime) => { .kind = IME, .ime = ime };
<* Rust: `WindowEvent::CursorMoved`; physical pixels relative to the inner area. *>
fn WindowEvent cursor_moved(double[<2>] position) => { .kind = CURSOR_MOVED, .cursor_position = position };
<* Rust: `WindowEvent::CursorEntered`. *>
fn WindowEvent cursor_entered() => { .kind = CURSOR_ENTERED };
<* Rust: `WindowEvent::CursorLeft`. *>
fn WindowEvent cursor_left() => { .kind = CURSOR_LEFT };
<* Rust: `WindowEvent::MouseWheel` with `MouseScrollDelta::LineDelta`. *>
fn WindowEvent mouse_wheel_lines(double[<2>] lines, egui_winit::TouchPhase phase = MOVED)
	=> { .kind = MOUSE_WHEEL, .wheel = { { LINE_DELTA, lines }, phase } };
<* Rust: `WindowEvent::MouseWheel` with `MouseScrollDelta::PixelDelta`. *>
fn WindowEvent mouse_wheel_pixels(double[<2>] pixels, egui_winit::TouchPhase phase = MOVED)
	=> { .kind = MOUSE_WHEEL, .wheel = { { PIXEL_DELTA, pixels }, phase } };
<* Rust: `WindowEvent::MouseInput`. *>
fn WindowEvent mouse_input(ElementState state, MouseButton button, ushort other = 0)
	=> { .kind = MOUSE_INPUT, .mouse_input = { state, button, other } };
<* Rust: `WindowEvent::PinchGesture`. *>
fn WindowEvent pinch_gesture(double delta, egui_winit::TouchPhase phase = MOVED) => { .kind = PINCH_GESTURE, .gesture = { .delta = delta, .phase = phase } };
<* Rust: `WindowEvent::PanGesture`. *>
fn WindowEvent pan_gesture(float[<2>] delta, egui_winit::TouchPhase phase = MOVED) => { .kind = PAN_GESTURE, .gesture = { .pan = delta, .phase = phase } };
<* Rust: `WindowEvent::RotationGesture` (degrees, counter-clockwise). *>
fn WindowEvent rotation_gesture(double degrees, egui_winit::TouchPhase phase = MOVED) => { .kind = ROTATION_GESTURE, .gesture = { .delta = degrees, .phase = phase } };
<* Rust: `WindowEvent::Touch`. *>
fn WindowEvent touch(Touch touch) => { .kind = TOUCH, .touch = touch };
<* Rust: `WindowEvent::ScaleFactorChanged`. *>
fn WindowEvent scale_factor_changed(double scale_factor) => { .kind = SCALE_FACTOR_CHANGED, .scale_factor = scale_factor };
<* Rust: `WindowEvent::ThemeChanged`. *>
fn WindowEvent theme_changed(SystemTheme theme) => { .kind = THEME_CHANGED, .theme = theme };
<* Rust: `WindowEvent::Occluded`. *>
fn WindowEvent occluded(bool occluded) => { .kind = OCCLUDED, .occluded = occluded };
<* Rust: `WindowEvent::RedrawRequested`. *>
fn WindowEvent redraw_requested() => { .kind = REDRAW_REQUESTED };

<* Constructors of `KeyEvent`. *>
module egui_winit::key_event @feat(!WASM);
import egui_winit, egui;

<* A key event with a logical key (and optionally a physical key and text). *>
fn egui_winit::KeyEvent new(Key logical_key, bool pressed, bool repeat = false, String text = "")
	=> { .has_logical_key = true, .logical_key = logical_key, .state = pressed ? PRESSED : RELEASED, .repeat = repeat, .text = text };
<* A key event that only carries text (e.g. a character from WM_CHAR or SDL's TEXT_INPUT): no key, pressed. *>
fn egui_winit::KeyEvent text_only(String text) => { .state = PRESSED, .text = text };
