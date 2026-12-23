<*
 InputState: the input of the current frame, digested from RawInput (egui/src/input_state/mod.rs).
 Multi-touch gestures are in touch_state.c3, scroll smoothing in wheel_state.c3.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::math @norecurse;

<* Default `InputOptions.max_click_dist`: a press that moves further than this (in points) is a drag. *>
const float MAX_CLICK_DIST = 6.0f;
<* Default `InputOptions.max_click_duration`: a press held longer than this (in seconds) is a drag, not a click. *>
const double MAX_CLICK_DURATION = 0.8;
<* Default `InputOptions.max_double_click_delay`: two clicks within this many seconds make a double click. *>
const double MAX_DOUBLE_CLICK_DELAY = 0.3;

<* `PointerState.press_start_time` / `press_modifiers`: no button is held. *>
excuse NOT_PRESSED;
<* `PointerState.motion`: the integration sends no raw mouse motion. *>
excuse NO_MOTION;
<* `InputState.scroll_source`: no scroll action in progress. *>
excuse NOT_SCROLLING;
<* `InputState.wants_repaint_after`: no repaint needed for the input. *>
excuse NO_REPAINT_NEEDED;

// ---------------------------------------------------------------------------------------------------------------------
// Options

<* When a focused widget surrenders its focus. Rust: `egui::SurrenderFocusOn`. *>
enum SurrenderFocusOn : char
{
	<* Surrender focus if the user _presses_ somewhere outside the focused widget (default). *>
	PRESSES,
	<* Surrender focus if the user _clicks_ somewhere outside the focused widget. *>
	CLICKS,
	<* Never surrender focus. *>
	NEVER,
}

<* Options for input state handling. Rust: `egui::InputOptions`. *>
struct InputOptions
{
	<* Multiplier for the scroll speed when reported in `MouseWheelUnit.LINE`s. *>
	float line_scroll_speed;
	<* Controls the speed at which we zoom in when doing ctrl/cmd + scroll. *>
	float scroll_zoom_speed;
	<* After a pointer-down event, if the pointer moves more than this, it won't become a click. *>
	float max_click_dist;
	<*
	 If the pointer is down for longer than this it will no longer register as a click.

	 If a touch is held for this many seconds while still, then it will register as a
	 "long-touch" which is equivalent to a secondary click.

	 This is to support "press and hold for context menu" on touch screens.
	*>
	double max_click_duration;
	<*
	 The new pointer press must come within this many seconds from the previous pointer release
	 for double click (or when this value is doubled, triple click) to count.
	*>
	double max_double_click_delay;
	<*
	 When this modifier is down, all scroll events are treated as zoom events.

	 The default is CTRL/CMD (`modifiers::COMMAND`), and it is STRONGLY recommended to NOT change this.
	*>
	Modifiers zoom_modifier;
	<*
	 When this modifier is down, all scroll events are treated as horizontal scrolls,
	 and when combined with `zoom_modifier` it will result in zooming
	 on only the horizontal axis.

	 The default is SHIFT, and it is STRONGLY recommended to NOT change this.
	*>
	Modifiers horizontal_scroll_modifier;
	<*
	 When this modifier is down, all scroll events are treated as vertical scrolls,
	 and when combined with `zoom_modifier` it will result in zooming
	 on only the vertical axis. The default is ALT.
	*>
	Modifiers vertical_scroll_modifier;
	<* When should we surrender focus from the focused widget? *>
	SurrenderFocusOn surrender_focus_on;
	<*
	 On Mac, treat Control-click as a secondary (right) click,
	 like native Mac apps do. On by default.
	*>
	bool ctrl_click_is_secondary_on_mac;
}

<* Constructors of `InputOptions`. *>
module egui::input_options;
import egui;

<* The default options (line scroll speed 40 natively, 8 on the web). Rust: `InputOptions::default`. *>
fn InputOptions default_() => {
	.line_scroll_speed = env::WASM ? 8.0f : 40.0f,
	.scroll_zoom_speed = 1.0f / 200.0f,
	.max_click_dist = egui::MAX_CLICK_DIST,
	.max_click_duration = egui::MAX_CLICK_DURATION,
	.max_double_click_delay = egui::MAX_DOUBLE_CLICK_DELAY,
	.zoom_modifier = modifiers::COMMAND,
	.horizontal_scroll_modifier = modifiers::SHIFT,
	.vertical_scroll_modifier = modifiers::ALT,
	.surrender_focus_on = PRESSES,
	.ctrl_click_is_secondary_on_mac = true,
};

// ---------------------------------------------------------------------------------------------------------------------
// Pointer events

module egui;
import emath, ecolor, epaint, std::collections::list, std::math @norecurse;

<* A click: where, how many in a row, with which modifiers. Rust: `egui::input_state::Click` (crate-private). *>
struct Click
{
	Pos2 pos; // where the click happened
	<* 1 or 2 (double-click) or 3 (triple-click). *>
	uint count;
	<* Allows you to check for e.g. shift-click. *>
	Modifiers modifiers;
}

<* Is this the second click in a row? Rust: `Click::is_double`. *>
fn bool Click.is_double(&self) => self.count == 2;
<* Is this the third click in a row? Rust: `Click::is_triple`. *>
fn bool Click.is_triple(&self) => self.count == 3;

<* Which `PointerEvent` this is. *>
enum PointerEventKind : char
{
	MOVED, // `pos`
	PRESSED, // `pos`, `button`
	RELEASED, // `button`, optional `click`
}

<* A pointer movement, press or release of this frame. Rust: `egui::input_state::PointerEvent` (crate-private). *>
struct PointerEvent
{
	PointerEventKind kind; // which event
	Pos2 pos; // MOVED / PRESSED: the position
	PointerButton button; // PRESSED / RELEASED
	bool has_click; // RELEASED: was it a click
	Click click; // RELEASED: the click, if `has_click`
}

<* Rust: `PointerEvent::is_press`. *>
fn bool PointerEvent.is_press(&self) => self.kind == PRESSED;
<* Rust: `PointerEvent::is_release`. *>
fn bool PointerEvent.is_release(&self) => self.kind == RELEASED;
<* Rust: `PointerEvent::is_click`. *>
fn bool PointerEvent.is_click(&self) => self.kind == RELEASED && self.has_click;

<*
 Recent pointer positions for the velocity (Rust uses `History<Pos2>` with 2..1000 samples and a 0.1 s max age);
 a fixed ring, so the PointerState owns no heap memory.
*>
struct PosHistory @private
{
	double[128] times;
	Pos2[128] values;
	usz start; // index of the oldest sample
	usz count; // number of samples
}

const usz POS_HISTORY_CAP @private = 128;
const usz POS_HISTORY_MIN_LEN @private = 2;
const double POS_HISTORY_MAX_AGE @private = 0.1;

fn void PosHistory.clear(&self) @private { self.start = 0; self.count = 0; }
fn usz PosHistory.len(&self) @private => self.count;
fn usz PosHistory.idx(&self, usz i) @private => (self.start + i) % POS_HISTORY_CAP;

fn void PosHistory.add(&self, double now, Pos2 value) @private
{
	if (self.count == POS_HISTORY_CAP) { self.start = (self.start + 1) % POS_HISTORY_CAP; self.count--; }
	usz i = self.idx(self.count);
	self.times[i] = now;
	self.values[i] = value;
	self.count++;
	self.flush(now);
}

fn void PosHistory.flush(&self, double now) @private
{
	double oldest_allowed_time = now - POS_HISTORY_MAX_AGE;
	while (POS_HISTORY_MIN_LEN < self.count && self.times[self.start] < oldest_allowed_time)
	{
		self.start = (self.start + 1) % POS_HISTORY_CAP;
		self.count--;
	}
}

fn float PosHistory.duration(&self) @private
{
	if (self.count < 1) return 0.0f;
	return (float)(self.times[self.idx(self.count - 1)] - self.times[self.start]);
}

<* Change per second from the oldest to the newest sample (zero if unknown). *>
fn Vec2 PosHistory.velocity(&self) @private
{
	if (self.count < 1) return {};
	float dt = self.duration();
	if (dt <= 0.0f) return {};
	return (self.values[self.idx(self.count - 1)] - self.values[self.start]) / dt;
}

// ---------------------------------------------------------------------------------------------------------------------
// PointerState

<*
 Mouse or touch state. `delta`, `velocity` and `press_origin` (with `has_press_origin`) are the Rust getters as
 fields; `clicked` / `double_clicked` / `triple_clicked` summarize this frame's primary click. Rust: `egui::PointerState`.
*>
struct PointerState
{
	<* Latest known time. *>
	double time;
	bool has_pos; // is the pointer in the window; see `has_pointer()`
	<* Latest reported pointer position; when tapping a touch screen there is none. Read with `latest_pos()`. *>
	Pos2 latest_pos_;
	bool has_interact_pos; // is `interact_pos_` set
	<*
	 Latest position of the mouse, but ignoring any pointer-gone event
	 if there were interactions this frame.
	 When tapping a touch screen, this will be the location of the touch. Read with `interact_pos()`.
	*>
	Pos2 interact_pos_;
	<* How much the pointer moved compared to last frame, in points. *>
	Vec2 delta;
	bool has_motion; // does the integration send raw mouse motion (MOUSE_MOVED)
	<*
	 How much the mouse moved since the last frame, in unspecified units.
	 Represents the actual movement of the mouse, without acceleration or clamped by screen edges.
	 May be unavailable on some integrations. Read with `motion()`.
	*>
	Vec2 motion_;
	<*
	 Current velocity of pointer, in points per second.

	 This is smoothed over a few frames,
	 but can be ZERO when frame-rate is bad.
	*>
	Vec2 velocity;
	<*
	 Current direction of the pointer (normalized); read with `direction()`.

	 This is less sensitive to bad framerate than `velocity`.
	*>
	Vec2 direction_;
	<* Recent movement of the pointer. Used for calculating velocity of pointer. *>
	PosHistory pos_history;
	<* Buttons currently down, excluding those released this frame. *>
	bool[NUM_POINTER_BUTTONS] down;
	bool has_press_origin; // is `press_origin` set
	<* Where did the current click/drag originate? Unset if no mouse button is down. *>
	Pos2 press_origin;
	bool has_press_start_time; // is `press_start_time_` set
	<* When did the current click/drag originate? Unset if no mouse button is down. *>
	double press_start_time_;
	bool has_press_modifiers; // is `press_modifiers_` set
	<* Which modifiers were held when the current press started? Unset if no mouse button is down. *>
	Modifiers press_modifiers_;
	<*
	 Set to `true` if the pointer has moved too much (since being pressed)
	 for it to be registered as a click.
	*>
	bool has_moved_too_much_for_a_click;
	<*
	 Did `is_decidedly_dragging` go from `false` to `true` this frame?

	 This could also be the trigger point for a long-touch.
	*>
	bool started_decidedly_dragging;
	<*
	 The click count that a click ending the latest press would have:
	 2 for the second press of a double-click, 3 for the third press of a triple-click, etc.

	 Unlike `Click.count` this is known already at the start of the press,
	 which is what e.g. double-click-and-drag text selection needs.
	*>
	uint press_click_count_;
	bool has_last_click_pos; // is `last_click_pos` set
	<* Where did the last click originate? Unset if no mouse click occurred. *>
	Pos2 last_click_pos;
	<* When did the pointer get click last? Used to check for double-clicks. *>
	double last_click_time;
	<* When did the pointer get click two clicks ago? Used to check for triple-clicks. *>
	double last_last_click_time;
	<* When was the pointer last moved? Used for things like showing hover ui/tooltip with a delay. *>
	double last_move_time;
	<*
	 All button events that occurred this frame: frame allocated during the pass, then (from `Context.end_pass`) a
	 view of `kept_events`, so they can still be read after the pass's frame allocator is freed.
	*>
	List{PointerEvent} pointer_events;
	<*
	 C3: an owned copy of the last pass's `pointer_events`, kept by `InputState.keep_pass_events` so another
	 viewport's input (`Context.input_for`) stays valid after that viewport's frame allocator is freed.
	 Freed by `InputState.free`.
	*>
	List{PointerEvent} kept_events;
	<*
	 Input state management configuration.

	 This gets copied from `Options` at the start of each frame for convenience.
	*>
	InputOptions options;
	bool clicked;               // a primary click happened this frame (= `primary_clicked()`)
	bool double_clicked; // this frame's primary click was the second in a row
	bool triple_clicked; // this frame's primary click was the third in a row
}

<* Set up the state before the first frame (it owns no heap memory). Rust: `PointerState::default`. *>
fn void PointerState.init(&self)
{
	*self = { .time = -double::inf, .last_click_time = -double::inf, .last_last_click_time = -double::inf,
	          .last_move_time = -double::inf, .options = input_options::default_() };
}

<*
 On Mac, Control-click is the standard secondary click (e.g. with a one-button mouse),
 so this turns primary presses made with Control held, and their releases, into secondary ones.
 Rust: `PointerState::ctrl_click_to_secondary`.
*>
fn void PointerState.ctrl_click_to_secondary(&self, Event[] events)
{
	bool has_press_modifiers = self.has_press_modifiers;
	Modifiers press_modifiers = self.press_modifiers_;
	foreach (&e : events)
	{
		if (e.kind != POINTER_BUTTON) continue;
		if (e.button.pressed)
		{
			has_press_modifiers = true;
			press_modifiers = e.button.modifiers;
		}
		if (e.button.button == PRIMARY && has_press_modifiers && press_modifiers.ctrl) e.button.button = SECONDARY;
		if (!e.button.pressed) has_press_modifiers = false;
	}
}

<*
 Digest the pointer events of a frame; this frame's pointer events are stored with `allocator` (the frame
 allocator). Rust: `PointerState::begin_pass`.
*>
fn void PointerState.begin_pass(&self, double time, RawInput* new, InputOptions options, Allocator allocator = tmem)
{
	bool was_decidedly_dragging = self.is_decidedly_dragging();
	self.time = time;
	self.options = options;
	self.pointer_events = {};
	self.pointer_events.init(allocator);
	self.clicked = false;
	self.double_clicked = false;
	self.triple_clicked = false;

	bool had_pos = self.has_pos;
	Pos2 old_pos = self.latest_pos_;
	self.has_interact_pos = self.has_pos;
	self.interact_pos_ = self.latest_pos_;
	if (self.has_motion) self.motion_ = {};
	bool clear_history_after_velocity_calculation = false;

	foreach (e : new.events)
	{
		switch (e.kind)
		{
			case POINTER_MOVED:
				Pos2 pos = e.pos;
				self.has_pos = true;
				self.latest_pos_ = pos;
				self.has_interact_pos = true;
				self.interact_pos_ = pos;
				if (self.has_press_origin && self.press_origin.distance(pos) > self.options.max_click_dist)
				{
					self.has_moved_too_much_for_a_click = true;
				}
				self.last_move_time = time;
				self.pointer_events.push({ .kind = MOVED, .pos = pos });
			case POINTER_BUTTON:
				Pos2 pos = e.button.pos;
				PointerButton button = e.button.button;
				bool pressed = e.button.pressed;
				self.has_pos = true;
				self.latest_pos_ = pos;
				self.has_interact_pos = true;
				self.interact_pos_ = pos;
				if (pressed)
				{
					// Start of a drag: track the velocity during the drag and ignore earlier movement.
					self.pos_history.clear();
					self.has_press_origin = true;
					self.press_origin = pos;
					self.has_press_start_time = true;
					self.press_start_time_ = time;
					self.has_press_modifiers = true;
					self.press_modifiers_ = e.button.modifiers;
					self.has_moved_too_much_for_a_click = false;
					self.press_click_count_ = self.click_count(time, pos);
					self.pointer_events.push({ .kind = PRESSED, .pos = pos, .button = button });
				}
				else
				{
					// We only treat it as a click if we had a press before and haven't moved too much.
					PointerEvent ev = { .kind = RELEASED, .button = button };
					if (self.could_any_button_be_click())
					{
						uint count = self.click_count(time, pos);
						self.last_last_click_time = self.last_click_time;
						self.last_click_time = time;
						self.has_last_click_pos = true;
						self.last_click_pos = pos;
						ev.has_click = true;
						ev.click = { pos, count, e.button.modifiers };
						if (button == PRIMARY)
						{
							self.clicked = true;
							self.double_clicked = count == 2;
							self.triple_clicked = count == 3;
						}
					}
					self.pointer_events.push(ev);
					self.has_press_origin = false;
					self.has_press_start_time = false;
					self.has_press_modifiers = false;
				}
				self.down[button.ordinal] = pressed; // must be done after the call to `could_any_button_be_click`
			case POINTER_GONE:
				self.has_pos = false;
				// A drag continues when the pointer leaves the viewport: this is not a release.
				clear_history_after_velocity_calculation = true;
			case MOUSE_MOVED:
				if (!self.has_motion)
				{
					self.has_motion = true;
					self.motion_ = {};
				}
				self.motion_ += e.delta;
			default:
				break;
		}
	}

	self.delta = had_pos && self.has_pos ? self.latest_pos_ - old_pos : (Vec2){};
	if (self.has_pos) self.pos_history.add(time, self.latest_pos_);
	self.pos_history.flush(time);
	Vec2 history_velocity = self.pos_history.velocity();
	self.velocity = self.pos_history.len() >= 3 && self.pos_history.duration() > 0.01f ? history_velocity : (Vec2){};
	if (self.velocity != (Vec2){}) self.last_move_time = time;
	if (clear_history_after_velocity_calculation) self.pos_history.clear();
	self.direction_ = history_velocity.length() > 0.0f ? history_velocity / history_velocity.length() : (Vec2){};
	self.started_decidedly_dragging = self.is_decidedly_dragging() && !was_decidedly_dragging;
}

<* Pointer events or movement this frame need a repaint. *>
fn bool PointerState.wants_repaint(&self) => !self.pointer_events.is_empty() || self.delta != (Vec2){};

<* Current direction of the pointer: the normalized velocity (zero when still). Rust: `PointerState::direction`. *>
fn Vec2 PointerState.direction(&self) => self.direction_;

<*
 How much the mouse moved since the last frame, in unspecified units (raw, unaccelerated). Rust: `PointerState::motion`.
 @return? NO_MOTION : "if the integration does not send MOUSE_MOVED events"
*>
fn Vec2? PointerState.motion(&self)
{
	if (!self.has_motion) return NO_MOTION~;
	return self.motion_;
}

<*
 How far has the pointer moved since the start of the drag (if any)? Rust: `PointerState::total_drag_delta`.
 @return? NO_POINTER : "if no button is held or the pointer is gone"
*>
fn Vec2? PointerState.total_drag_delta(&self)
{
	if (!self.has_pos || !self.has_press_origin) return NO_POINTER~;
	return self.latest_pos_ - self.press_origin;
}

<*
 When did the current click/drag originate? Rust: `PointerState::press_start_time`.
 @return? NOT_PRESSED
*>
fn double? PointerState.press_start_time(&self)
{
	if (!self.has_press_start_time) return NOT_PRESSED~;
	return self.press_start_time_;
}

<*
 The modifiers at the time of the latest press. Rust: `PointerState::press_modifiers`.
 @return? NOT_PRESSED
*>
fn Modifiers? PointerState.press_modifiers(&self)
{
	if (!self.has_press_modifiers) return NOT_PRESSED~;
	return self.press_modifiers_;
}

<*
 Do we have a pointer? Rust: `PointerState::has_pointer`.

 `false` if the mouse is not over the egui area, or if no touches are down on touch screens.
*>
fn bool PointerState.has_pointer(&self) => self.has_pos;

<*
 The latest known pointer position. Rust: `PointerState::latest_pos`.
 @return? NO_POINTER : "the pointer is not in the window"
*>
fn Pos2? PointerState.latest_pos(&self)
{
	if (!self.has_pos) return NO_POINTER~;
	return self.latest_pos_;
}

<*
 Where the pointer hovers. Rust: `PointerState::hover_pos`.
 @return? NO_POINTER : "the pointer is not in the window"
*>
fn Pos2? PointerState.hover_pos(&self) => self.latest_pos();

<*
 Where to interact (show a tooltip, where a touch press happened). Rust: `PointerState::interact_pos`.
 @return? NO_POINTER : "the pointer is not in the window"
*>
fn Pos2? PointerState.interact_pos(&self)
{
	if (!self.has_interact_pos) return NO_POINTER~;
	return self.interact_pos_;
}

<*
 Is the pointer currently still? Rust: `PointerState::is_still`.
 This is smoothed so a few frames of stillness is required before this returns `true`.
*>
fn bool PointerState.is_still(&self) => self.velocity == (Vec2){};
<*
 Is the pointer currently moving? Rust: `PointerState::is_moving`.
 This is smoothed so a few frames of stillness is required before this returns `false`.
*>
fn bool PointerState.is_moving(&self) => self.velocity != (Vec2){};
<* Seconds since the pointer was last moved. Rust: `PointerState::time_since_last_movement`. *>
fn float PointerState.time_since_last_movement(&self) => (float)(self.time - self.last_move_time);
<* Seconds since the pointer was last clicked. Rust: `PointerState::time_since_last_click`. *>
fn float PointerState.time_since_last_click(&self) => (float)(self.time - self.last_click_time);

<*
 How many clicks (1, 2 or 3) a click at the given time and place would count as,
 given the previous clicks. Rust: `PointerState::click_count`.

 Used both when a button is pressed (for `press_click_count`)
 and when it is released (for `Click.count`), so that the two always agree.
*>
fn uint PointerState.click_count(&self, double time, Pos2 pos) @private
{
	float click_dist_sq = self.has_last_click_pos ? self.last_click_pos.distance_sq(pos) : 0.0f;
	bool double_click = time - self.last_click_time < self.options.max_double_click_delay
		&& click_dist_sq < self.options.max_click_dist * self.options.max_click_dist;
	bool triple_click = double_click && self.last_click_time - self.last_last_click_time < self.options.max_double_click_delay;
	return triple_click ? 3 : double_click ? 2 : 1;
}

<* The click count (1, 2 or 3) of the latest press. Rust: `PointerState::press_click_count` (crate-private). *>
fn uint PointerState.press_click_count(&self) => self.press_click_count_;

<*
 Was any pointer button pressed (`!down -> down`) this frame? Rust: `PointerState::any_pressed`.

 This can sometimes return `true` even if `any_down() == false`
 because a press can be shorter than one frame.
*>
fn bool PointerState.any_pressed(&self)
{
	foreach (&e : self.pointer_events) if (e.is_press()) return true;
	return false;
}
<* Was any pointer button released this frame? Rust: `PointerState::any_released`. *>
fn bool PointerState.any_released(&self)
{
	foreach (&e : self.pointer_events) if (e.is_release()) return true;
	return false;
}
<* Was the button pressed this frame? Rust: `PointerState::button_pressed`. *>
fn bool PointerState.button_pressed(&self, PointerButton button)
{
	foreach (&e : self.pointer_events) if (e.kind == PRESSED && e.button == button) return true;
	return false;
}
<* Was the button released this frame? Rust: `PointerState::button_released`. *>
fn bool PointerState.button_released(&self, PointerButton button)
{
	foreach (&e : self.pointer_events) if (e.kind == RELEASED && e.button == button) return true;
	return false;
}
<* Was the primary button pressed this frame? Rust: `PointerState::primary_pressed`. *>
fn bool PointerState.primary_pressed(&self) => self.button_pressed(PRIMARY);
<* Was the secondary button pressed this frame? Rust: `PointerState::secondary_pressed`. *>
fn bool PointerState.secondary_pressed(&self) => self.button_pressed(SECONDARY);
<* Was the primary button released this frame? Rust: `PointerState::primary_released`. *>
fn bool PointerState.primary_released(&self) => self.button_released(PRIMARY);
<* Was the secondary button released this frame? Rust: `PointerState::secondary_released`. *>
fn bool PointerState.secondary_released(&self) => self.button_released(SECONDARY);
<*
 Is any pointer button currently down? Rust: `PointerState::any_down`.

 Buttons released this frame are NOT considered down.
*>
fn bool PointerState.any_down(&self)
{
	foreach (d : self.down) if (d) return true;
	return false;
}
<* Was there any type of click this frame? Rust: `PointerState::any_click`. *>
fn bool PointerState.any_click(&self)
{
	foreach (&e : self.pointer_events) if (e.is_click()) return true;
	return false;
}
<*
 Was the given pointer button clicked this frame? Rust: `PointerState::button_clicked`.

 A click is registered when the mouse or touch is released within
 a certain amount of time and distance from when and where it was pressed.

 Returns true on double- and triple- clicks too.
*>
fn bool PointerState.button_clicked(&self, PointerButton button)
{
	foreach (&e : self.pointer_events) if (e.is_click() && e.button == button) return true;
	return false;
}
<* Was the button double clicked this frame? Rust: `PointerState::button_double_clicked`. *>
fn bool PointerState.button_double_clicked(&self, PointerButton button)
{
	foreach (&e : self.pointer_events) if (e.is_click() && e.button == button && e.click.is_double()) return true;
	return false;
}
<* Was the button triple clicked this frame? Rust: `PointerState::button_triple_clicked`. *>
fn bool PointerState.button_triple_clicked(&self, PointerButton button)
{
	foreach (&e : self.pointer_events) if (e.is_click() && e.button == button && e.click.is_triple()) return true;
	return false;
}
<*
 Was the primary button clicked this frame? Rust: `PointerState::primary_clicked`.

 A click is registered when the mouse or touch is released within
 a certain amount of time and distance from when and where it was pressed.
*>
fn bool PointerState.primary_clicked(&self) => self.button_clicked(PRIMARY);
<*
 Was the secondary button clicked this frame? Rust: `PointerState::secondary_clicked`.

 A click is registered when the mouse or touch is released within
 a certain amount of time and distance from when and where it was pressed.
*>
fn bool PointerState.secondary_clicked(&self) => self.button_clicked(SECONDARY);
<*
 Is this button currently down? Rust: `PointerState::button_down`.

 Buttons released this frame are NOT considered down.
*>
fn bool PointerState.button_down(&self, PointerButton button) => self.down[button.ordinal];

<* If the pointer button is down, will it register as a click when released? Rust: `PointerState::could_any_button_be_click`. *>
fn bool PointerState.could_any_button_be_click(&self)
{
	if (!self.any_down() && !self.any_released()) return false;
	if (self.has_moved_too_much_for_a_click) return false;
	if (self.has_press_start_time && self.time - self.press_start_time_ > self.options.max_click_duration) return false;
	return true;
}

<*
 Just because the mouse is down doesn't mean we are dragging: we could be at the start of a click.
 True once the press has moved or lasted too long to be a click. `time` is ignored (kept for older callers).
 Rust: `PointerState::is_decidedly_dragging`.
*>
fn bool PointerState.is_decidedly_dragging(&self, double time = 0)
{
	return (self.any_down() || self.any_released()) && !self.any_pressed() && !self.could_any_button_be_click() && !self.any_click();
}

<* A long press: held still for longer than a click. Rust: `PointerState::is_long_press` (crate-private). *>
fn bool PointerState.is_long_press(&self)
{
	return self.started_decidedly_dragging && !self.has_moved_too_much_for_a_click && self.button_down(PRIMARY)
		&& self.has_press_start_time && self.time - self.press_start_time_ > self.options.max_click_duration;
}

<*
 Is the primary button currently down? Rust: `PointerState::primary_down`.

 Buttons released this frame are NOT considered down.
*>
fn bool PointerState.primary_down(&self) => self.button_down(PRIMARY);
<*
 Is the secondary button currently down? Rust: `PointerState::secondary_down`.

 Buttons released this frame are NOT considered down.
*>
fn bool PointerState.secondary_down(&self) => self.button_down(SECONDARY);
<*
 Is the middle button currently down? Rust: `PointerState::middle_down`.

 Buttons released this frame are NOT considered down.
*>
fn bool PointerState.middle_down(&self) => self.button_down(MIDDLE);

<* Is the mouse moving in the direction of the given rect? Rust: `PointerState::is_moving_towards_rect`. *>
fn bool PointerState.is_moving_towards_rect(&self, Rect rect)
{
	if (self.is_still() || !self.has_pos) return false;
	Vec2 dir = self.direction_;
	if (dir == (Vec2){}) return false;
	return rect.intersects_ray(self.latest_pos_, dir);
}

// ---------------------------------------------------------------------------------------------------------------------
// InputState

<*
 Input state that egui updates each frame, digested from RawInput. `screen_rect` is Rust's `viewport_rect`;
 `smooth_scroll_delta` and `pixels_per_point` are the Rust getters as fields. Rust: `egui::InputState`.

 You can access this with `Context.input`.

 You can check if egui is using the inputs using
 `Context.egui_wants_pointer_input` and `Context.egui_wants_keyboard_input`.
*>
struct InputState
{
	<* The raw input we got this frame from the backend (a shallow copy: its lists are valid during the pass). *>
	RawInput raw;
	<* State of the mouse or simple touch gestures which can be mapped to mouse operations. *>
	PointerState pointer;
	<*
	 State of touches, except those covered by `PointerState` (like clicks and drags).
	 A separate `TouchState` is kept for each encountered touch device (Rust: a BTreeMap by device id).
	*>
	TouchState[MAX_TOUCH_DEVICES] touch_states;
	usz num_touch_devices; // number of used `touch_states`
	WheelState wheel; // mouse wheel / trackpad scroll state
	<*
	 How many points the user scrolled, smoothed over a few frames.

	 The delta dictates how the _content_ should move.

	 A positive X-value indicates the content is being moved right,
	 as when swiping right on a touch-screen or track-pad with natural scrolling.

	 A positive Y-value indicates the content is being moved down,
	 as when swiping down on a touch-screen or track-pad with natural scrolling.

	 `ScrollArea` will both read and write to this field, so that
	 at the end of the frame this will be zero if a scroll-area consumed the delta.
	*>
	Vec2 smooth_scroll_delta;
	Vec2 unprocessed_scroll_delta; // scroll still to be applied in coming frames
	<*
	 Zoom scale factor this frame (e.g. from ctrl-scroll or pinch gesture).

	 * `zoom = 1`: no change.
	 * `zoom < 1`: pinch together
	 * `zoom > 1`: pinch spread
	*>
	float zoom_factor_delta;
	<* Rotation in radians this frame, measuring clockwise (e.g. from a rotation gesture). *>
	float rotation_radians;
	<*
	 Position and size of the egui area (Rust: `viewport_rect`).

	 This includes the area that may be covered by the safe area insets.
	*>
	Rect screen_rect;
	<* The safe area insets, subtracted from the viewport rect in `content_rect`; read with `safe_area_insets()`. *>
	SafeAreaInsets safe_area_insets_;
	<* Also known as device pixel ratio, > 1 for high resolution screens. *>
	float pixels_per_point;
	<*
	 Maximum size of one side of a texture.

	 This depends on the backend.
	*>
	sz max_texture_side;
	<* Time in seconds. Relative to whatever. Used for animation. *>
	double time;
	<*
	 Time since last frame, in seconds.

	 This can be very unstable in reactive mode (when we don't paint each frame).
	 For animations it is therefore better to use `stable_dt`.
	*>
	float unstable_dt;
	<*
	 Estimated time until next frame (provided we repaint right away).

	 Used for animations to get instant feedback (avoid frame delay).
	 Should be set to the expected time between frames when painting at vsync speeds.

	 On most integrations this has a fixed value of `1.0 / 60.0`, so it is not a very accurate estimate.
	*>
	float predicted_dt;
	<*
	 Time since last frame (in seconds), but gracefully handles the first frame after sleeping in reactive mode
	 (in this port: the frame time capped at twice `predicted_dt`).

	 In reactive mode (available in e.g. `eframe`), egui only updates when there is new input
	 or something is animating.
	 This can lead to large gaps of time (sleep), leading to large `unstable_dt`.

	 Note that a frame can still stall for various reasons, so `stable_dt` can
	 still be unusually large in some situations.

	 When animating something, it is recommended that you use something like
	 `min(stable_dt, 0.1)`: this will give you smooth animations when the framerate is good
	 (even in reactive mode), but will avoid large jumps when framerate is bad,
	 and will effectively slow down the animation when FPS drops below 10.
	*>
	float stable_dt;
	<*
	 The native window has the keyboard focus (i.e. is receiving key presses).

	 False when the user alt-tabs away from the application, for instance.
	*>
	bool focused;
	<* Which modifier keys are down at the start of the frame? *>
	Modifiers modifiers;
	<*
	 The keys that are currently being held down, indexed by `Key`.

	 Keys released this frame are NOT considered down.
	*>
	bool[NUM_KEYS] keys_down;
	<* In-order events received this frame (frame allocated). *>
	EventList events;
	<*
	 Input state management configuration.

	 This gets copied from `Options` at the start of each frame for convenience.
	*>
	InputOptions options;
}

<* Set up the state before the first frame. Rust: `InputState::default`. *>
fn void InputState.init(&self)
{
	*self = { .screen_rect = rect::from_min_size({ 0, 0 }, { 1280, 720 }), .pixels_per_point = 1.0f, .max_texture_side = 8192,
	          .predicted_dt = 1.0f / 60.0f, .stable_dt = 1.0f / 60.0f, .unstable_dt = 1.0f / 60.0f, .focused = true, .zoom_factor_delta = 1.0f,
	          .options = input_options::default_() };
	self.raw.viewport = { .focused = true, .decorated = true };
	self.pointer.init();
	self.wheel.init();
}

<* Free the copy of the last pass's pointer events (see `InputState.keep_pass_events`). *>
fn void InputState.free(&self)
{
	self.pointer.kept_events.free();
	self.pointer.pointer_events = {};
}

<*
 C3: at the end of a pass, copy this pass's pointer events into memory of `allocator` (long-lived, e.g. the
 Context's), and point `pointer.pointer_events` at the copy. Without it, reading a viewport's input after its pass
 (`Context.input_for` from another viewport's pass, as egui_dock's native windows do) would read the freed frame
 allocator. The other frame-allocated lists (`events`, `raw.events`) are still only valid until the pass's frame
 allocator is freed.
*>
fn void InputState.keep_pass_events(&self, Allocator allocator)
{
	PointerState* p = &self.pointer;
	if (!p.kept_events.allocator) p.kept_events.init(allocator);
	p.kept_events.clear();
	foreach (e : p.pointer_events) p.kept_events.push(e);
	p.pointer_events = p.kept_events; // a view: `begin_pass` replaces it with a fresh list and never frees it
}

<* The touch states in use. *>
fn TouchState[] InputState.touch_devices(&self) @private => self.touch_states[:self.num_touch_devices];

<*
 Digest a RawInput into the state for this frame. Events are copied into `allocator`.
 Rust: `InputState::begin_pass` (pixels_per_point comes from the RawInput, the options from `self.options`).
*>
fn void InputState.begin_pass(&self, Allocator allocator, RawInput* raw)
{
	double time = raw.time >= 0.0 ? raw.time : self.time + (double)raw.predicted_dt;
	float dt = (float)(time - self.time);
	if (dt <= 0.0f || dt > 1.0f) dt = raw.predicted_dt;
	self.unstable_dt = dt;
	self.stable_dt = math::min(dt, raw.predicted_dt * 2.0f);
	self.time = time;
	self.predicted_dt = raw.predicted_dt;
	if (raw.has_safe_area_insets) self.safe_area_insets_ = raw.safe_area_insets;
	if (raw.screen_rect.is_positive()) self.screen_rect = raw.screen_rect;
	if (raw.pixels_per_point > 0.0f) self.pixels_per_point = raw.pixels_per_point;
	if (raw.max_texture_side > 0) self.max_texture_side = raw.max_texture_side;
	self.focused = raw.focused;
	self.raw = *raw;

	// Touch states: one per device; gestures start at the previous frame's interact position.
	self.create_touch_states_for_new_devices(raw.events.array_view());
	Pos2? interact = self.pointer.interact_pos();
	foreach (&t : self.touch_devices()) t.begin_pass(time, raw, @ok(interact), interact ?? (Pos2){});

	self.pointer.begin_pass(time, raw, self.options, allocator);

	Modifiers modifiers = raw.modifiers;
	float zoom_factor_delta = 1.0f;
	float rotation_radians = 0.0f;
	self.wheel.smooth_wheel_delta = {};
	self.events.init(allocator);
	foreach (e : raw.events)
	{
		switch (e.kind)
		{
			case KEY:
				if (e.key.pressed)
				{
					bool first_press = !self.keys_down[e.key.key.ordinal];
					self.keys_down[e.key.key.ordinal] = true;
					e.key.repeat = !first_press;
				}
				else
				{
					self.keys_down[e.key.key.ordinal] = false;
				}
			case MOUSE_WHEEL:
				self.wheel.on_wheel_event(self.screen_rect, &self.options, time, e.wheel.unit, e.wheel.delta,
					e.wheel.phase, e.wheel.source, e.wheel.modifiers);
			case MODIFIERS_CHANGED:
				modifiers = e.modifiers;
			case ZOOM:
				zoom_factor_delta *= e.zoom;
			case ROTATE:
				rotation_radians += e.rotation;
			case WINDOW_FOCUSED:
				if (!e.focused)
				{
					// We will not get any key-up events for keys held while the window loses focus.
					self.keys_down = {};
					modifiers = {};
				}
			default:
				break;
		}
		self.events.push(e);
	}

	Vec2 smooth_scroll_delta = {};
	self.wheel.after_events(time, math::min(self.stable_dt, 0.1f));
	if (self.wheel.modifiers.matches_any(self.options.zoom_modifier))
	{
		zoom_factor_delta *= math::exp(self.options.scroll_zoom_speed * (self.wheel.smooth_wheel_delta.x + self.wheel.smooth_wheel_delta.y));
	}
	else
	{
		smooth_scroll_delta = self.wheel.smooth_wheel_delta;
	}
	self.smooth_scroll_delta = smooth_scroll_delta;
	self.unprocessed_scroll_delta = self.wheel.unprocessed_wheel_delta;
	self.zoom_factor_delta = zoom_factor_delta;
	self.rotation_radians = rotation_radians;
	self.modifiers = modifiers;
}

<*
 Scans `events` for device IDs of touch devices we have not seen before,
 and creates a new `TouchState` for each such device.
*>
fn void InputState.create_touch_states_for_new_devices(&self, Event[] events) @private
{
	foreach (&e : events)
	{
		if (e.kind != TOUCH) continue;
		usz n = self.num_touch_devices;
		usz i = 0;
		while (i < n && self.touch_states[i].device_id < e.touch.device_id) i++;
		if (i < n && self.touch_states[i].device_id == e.touch.device_id) continue;
		if (n == MAX_TOUCH_DEVICES) continue; // more devices than we track
		for (usz k = n; k > i; k--) self.touch_states[k] = self.touch_states[k - 1];
		self.touch_states[i] = touch_state::new(e.touch.device_id);
		self.num_touch_devices++;
	}
}

<* Info about the active viewport. Rust: `InputState::viewport`. *>
fn ViewportInfo* InputState.viewport(&self) => &self.raw.viewport;

<*
 Returns the region of the screen that is safe for content rendering. Rust: `InputState::content_rect`.

 Returns the viewport rect with the safe area insets removed.

 If you want to render behind e.g. the dynamic island on iOS, use `viewport_rect`.

 See also `RawInput.safe_area_insets`.
*>
fn Rect InputState.content_rect(&self) => self.screen_rect - self.safe_area_insets_;

<*
 Returns the full area available to egui, including parts that might be partially covered,
 for example, by the OS status bar or notches (see `safe_area_insets`). Rust: `InputState::viewport_rect`.

 Usually you want to use `content_rect` instead.

 This rectangle includes e.g. the dynamic island on iOS.
 If you want to only render _below_ that (not behind), then you should use `content_rect` instead.

 See also `RawInput.safe_area_insets`.
*>
fn Rect InputState.viewport_rect(&self) => self.screen_rect;

<*
 Get the safe area insets. Rust: `InputState::safe_area_insets`.

 This represents the area of the screen covered by status bars, navigation controls, notches,
 or other items that obscure part of the screen.

 See `content_rect` to get the viewport rect with the safe area insets removed.
*>
fn SafeAreaInsets InputState.safe_area_insets(&self) => self.safe_area_insets_;

<*
 Uniform zoom scale factor this frame (e.g. from ctrl-scroll or pinch gesture). Rust: `InputState::zoom_delta`.
 * `zoom = 1`: no change
 * `zoom < 1`: pinch together
 * `zoom > 1`: pinch spread

 If your application supports non-proportional zooming,
 then you probably want to use `zoom_delta_2d` instead.
*>
fn float InputState.zoom_delta(&self)
{
	if (try t = self.multi_touch()) return t.zoom_delta;
	return self.zoom_factor_delta;
}

<*
 2D non-proportional zoom scale factor this frame (e.g. from ctrl-scroll or pinch gesture).
 With the horizontal/vertical scroll modifier held, only that axis zooms. Rust: `InputState::zoom_delta_2d`.

 For multitouch devices the user can do a horizontal or vertical pinch gesture.
 In these cases a non-proportional zoom factor is available.
 In other cases, this reverts to `zoom_delta` in both components.

 For horizontal pinches, this will return `[z, 1]`,
 for vertical pinches this will return `[1, z]`,
 and otherwise this will return `[z, z]`,
 where `z` is the zoom factor:
 * `zoom = 1`: no change
 * `zoom < 1`: pinch together
 * `zoom > 1`: pinch spread
*>
fn Vec2 InputState.zoom_delta_2d(&self)
{
	if (try t = self.multi_touch()) return t.zoom_delta_2d;
	Vec2 zoom = { self.zoom_factor_delta, self.zoom_factor_delta };
	bool is_horizontal = self.modifiers.matches_any(self.options.horizontal_scroll_modifier);
	bool is_vertical = self.modifiers.matches_any(self.options.vertical_scroll_modifier);
	if (is_horizontal && !is_vertical) zoom.y = 1.0f;
	if (!is_horizontal && is_vertical) zoom.x = 1.0f;
	return zoom;
}

<* Rotation in radians this frame (e.g. from a rotation gesture). Rust: `InputState::rotation_delta`. *>
fn float InputState.rotation_delta(&self)
{
	if (try t = self.multi_touch()) return t.rotation_delta;
	return self.rotation_radians;
}

<*
 Panning translation in points this frame (e.g. from scrolling or a pan gesture). Rust: `InputState::translation_delta`.

 The delta indicates how the **content** should move.

 A positive X-value indicates the content is being moved right, as when swiping right on a touch-screen or
 track-pad with natural scrolling.

 A positive Y-value indicates the content is being moved down, as when swiping down on a touch-screen or
 track-pad with natural scrolling.
*>
fn Vec2 InputState.translation_delta(&self)
{
	if (try t = self.multi_touch()) return t.translation_delta;
	return self.smooth_scroll_delta;
}

<* True if there is an active scroll action that might scroll more when using `smooth_scroll_delta`. Rust: `InputState::is_scrolling`. *>
fn bool InputState.is_scrolling(&self) => self.wheel.is_scrolling();

<*
 What is driving the current scrolling, if any: a mouse wheel, fingers on a trackpad,
 or the OS continuing a trackpad scroll with momentum. Rust: `InputState::scroll_source`.

 There is a source while `is_scrolling`. For trackpads, that is between the start and end
 phases of the gesture; for mouse wheels, until the smoothing of the last notch is done.

 Touch screens don't scroll with wheel events but by dragging with the pointer,
 so there is none for them.

 Platform-specific (as in Rust):
 * macOS: `WHEEL`, `TRACKPAD` or `MOMENTUM`, all reliable.
 * Everywhere else: `UNKNOWN`, until the integration reports the source.

 @return? NOT_SCROLLING
*>
fn MouseWheelSource? InputState.scroll_source(&self)
{
	if (!self.wheel.is_scrolling()) return NOT_SCROLLING~;
	return self.wheel.source;
}

<* Seconds since the last scroll event. Rust: `InputState::time_since_last_scroll`. *>
fn float InputState.time_since_last_scroll(&self) => (float)(self.time - self.wheel.last_wheel_event);

<* Is there input or unfinished scrolling, so that another frame is needed now? *>
fn bool InputState.wants_repaint(&self)
{
	return self.pointer.wants_repaint() || math::max(math::abs(self.unprocessed_scroll_delta.x), math::abs(self.unprocessed_scroll_delta.y)) > 0.2f
		|| self.events.len() > 0 || self.raw.hovered_files.len() > 0 || self.raw.dropped_files.len() > 0;
}

<*
 In how many seconds the input wants a repaint (0 = now; e.g. to show a context menu after a long touch).
 Rust: `InputState::wants_repaint_after` (crate-private; returns a Duration).
 @return? NO_REPAINT_NEEDED
*>
fn double? InputState.wants_repaint_after(&self)
{
	if (self.wants_repaint()) return 0.0;
	if (self.any_touches() && !self.pointer.is_decidedly_dragging() && self.pointer.has_press_start_time)
	{
		double press_duration = self.time - self.pointer.press_start_time_;
		if (press_duration < self.options.max_click_duration) return self.options.max_click_duration - press_duration;
	}
	return NO_REPAINT_NEEDED~;
}

<*
 Count presses of a key. If non-zero, the presses are consumed (removed, so other widgets do not see them),
 so that this will only return non-zero once. Rust: `InputState::count_and_consume_key`.

 Includes key-repeat events.

 This uses `Modifiers.matches_logically` to match modifiers,
 meaning extra Shift and Alt modifiers are ignored.
 Therefore, you should match most specific shortcuts first,
 i.e. check for `Cmd-Shift-S` ("Save as...") before `Cmd-S` ("Save"),
 so that a user pressing `Cmd-Shift-S` won't trigger the wrong command!
*>
fn usz InputState.count_and_consume_key(&self, Modifiers modifiers, Key logical_key)
{
	usz count = 0;
	for (sz i = 0; i < self.events.len();)
	{
		Event e = self.events[i];
		if (e.kind == KEY && e.key.pressed && e.key.key == logical_key && e.key.modifiers.matches_logically(modifiers))
		{
			self.events.remove_at(i);
			count++;
			continue;
		}
		i++;
	}
	return count;
}

<*
 Check for a key press. If found, `true` is returned and the key press is consumed, so that this will only
 return `true` once. Rust: `InputState::consume_key`.

 Includes key-repeat events.

 This uses `Modifiers.matches_logically` to match modifiers,
 meaning extra Shift and Alt modifiers are ignored.
 Therefore, you should match most specific shortcuts first,
 i.e. check for `Cmd-Shift-S` ("Save as...") before `Cmd-S` ("Save"),
 so that a user pressing `Cmd-Shift-S` won't trigger the wrong command!
*>
fn bool InputState.consume_key(&self, Modifiers modifiers, Key logical_key) => self.count_and_consume_key(modifiers, logical_key) > 0;

<*
 Check if the given shortcut has been pressed. Rust: `InputState::consume_shortcut`.

 If so, `true` is returned and the key press is consumed, so that this will only return `true` once.

 This uses `Modifiers.matches_logically` to match modifiers,
 meaning extra Shift and Alt modifiers are ignored.
 Therefore, you should match most specific shortcuts first,
 i.e. check for `Cmd-Shift-S` ("Save as...") before `Cmd-S` ("Save"),
 so that a user pressing `Cmd-Shift-S` won't trigger the wrong command!
*>
fn bool InputState.consume_shortcut(&self, KeyboardShortcut shortcut) => self.consume_key(shortcut.modifiers, shortcut.logical_key);

<* Was the given key pressed this frame (including repeats)? Rust: `InputState::key_pressed`. *>
fn bool InputState.key_pressed(&self, Key key) => self.num_presses(key) > 0;

<* How many times was the given key pressed this frame (including repeats)? Rust: `InputState::num_presses`. *>
fn usz InputState.num_presses(&self, Key key)
{
	usz n = 0;
	foreach (e : self.events) if (e.kind == KEY && e.key.key == key && e.key.pressed) n++;
	return n;
}

<*
 Is the given key currently held down? Rust: `InputState::key_down`.

 Keys released this frame are NOT considered down.
*>
fn bool InputState.key_down(&self, Key key) => self.keys_down[key.ordinal];

<* Was the given key released this frame? Rust: `InputState::key_released`. *>
fn bool InputState.key_released(&self, Key key)
{
	foreach (e : self.events) if (e.kind == KEY && e.key.key == key && !e.key.pressed) return true;
	return false;
}

<* Size of a physical pixel in points. Rust: `InputState::physical_pixel_size`. *>
fn float InputState.physical_pixel_size(&self) => 1.0f / self.pixels_per_point;

<* How imprecise do we expect the mouse/touch input to be? In points. Rust: `InputState::aim_radius`. *>
fn float InputState.aim_radius(&self) => self.physical_pixel_size();

<*
 Returns details about the currently ongoing multi-touch gesture, if any. Note that there is none for
 single-touch gestures (click, drag, ...). Rust: `InputState::multi_touch`.

 By far not all touch devices are supported, and the details depend on the integration backend you are using.
 The backend has to be able to capture native touch events, but many systems pass such events only for
 touch _screens_, not touch _pads_.

 Refer to `MultiTouchInfo` for details about the touch information available.

 Consider using `zoom_delta()` instead of `MultiTouchInfo.zoom_delta` as the former
 delivers a synthetic zoom factor based on ctrl-scroll events, as a fallback.

 @return? NO_MULTI_TOUCH
*>
fn MultiTouchInfo? InputState.multi_touch(&self)
{
	foreach (&t : self.touch_devices())
	{
		if (try info = t.info()) return info;
	}
	return NO_MULTI_TOUCH~;
}

<* True if there currently are any fingers touching egui. Rust: `InputState::any_touches`. *>
fn bool InputState.any_touches(&self)
{
	foreach (&t : self.touch_devices()) if (t.any_touches()) return true;
	return false;
}

<* True if we have ever received a touch event. Rust: `InputState::has_touch_screen`. *>
fn bool InputState.has_touch_screen(&self) => self.num_touch_devices > 0;

<* The events that pass `filter` (copied, allocated with `allocator`). Rust: `InputState::filtered_events`. *>
fn Event[] InputState.filtered_events(&self, EventFilter* filter, Allocator allocator = tmem)
{
	List{Event} out;
	out.init(allocator);
	foreach (&e : self.events) if (filter.matches(e)) out.push(*e);
	return out.array_view();
}

<* A long touch: a press held still past the click duration on a touch screen. Rust: `InputState::is_long_touch` (crate-private). *>
fn bool InputState.is_long_touch(&self) => self.any_touches() && self.pointer.is_long_press();
