<*
 WheelState: mouse wheel / trackpad scroll handling with smoothing (egui/src/input_state/wheel_state.rs).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* A scroll action ends after this many seconds without wheel events. *>
const double SCROLL_ACTION_TIMEOUT @private = 0.150;
<* With fingers resting on a trackpad (no END seen), give up after this many seconds. *>
const double RESTING_FINGER_TIMEOUT @private = 1.0;

<*
 The current state of scrolling. Rust: `wheel_state::Status`.

 There are two important types of scroll input devices:
 * Discrete scroll wheels on a mouse
 * Smooth scroll input from a trackpad

 Scroll wheels will usually fire one single scroll event,
 so it is important that egui smooths it out over time.

 On the contrary, trackpads usually provide smooth scroll input,
 and with kinetic scrolling (which on Mac is implemented by the OS)
 scroll events can arrive _after_ the user lets go of the trackpad.

 In either case, we consider us to be scrolling until there is no more
 scroll events expected.

 This means there are a few different states we can be in:
 * Not scrolling
 * "Smooth scrolling" (low-pass filter of discrete scroll events)
 * Trackpad-scrolling (we receive begin/end phases for these)
*>
enum Status : char
{
	<* Not scrolling. *>
	STATIC,
	<* We're smoothing out previous scroll events. *>
	SMOOTHING,
	<*
	 We're in-between the start and end phases (`TouchPhase`) of a trackpad scroll.

	 The end phase is not guaranteed to arrive (e.g. some mouse wheels on Wayland send
	 a start but never an end), so this also ends if there are no scroll events for a while.
	*>
	IN_TOUCH,
}

<* Mouse wheel / trackpad scroll state. Rust: `wheel_state::WheelState`. *>
struct WheelState
{
	<*
	 Are we currently in a scroll action?

	 This may be true even if no scroll events came in this frame,
	 but we are in a kinetic scroll or in a smoothed scroll.
	*>
	Status status;
	<* What drove the latest scroll event: a wheel, fingers on a trackpad, OS momentum... *>
	MouseWheelSource source;
	<* The modifiers at the start of the scroll action (sticky until it ends). *>
	Modifiers modifiers;
	<* Time of the last scroll event. *>
	double last_wheel_event;
	<* Used for smoothing the scroll delta: what is still to be applied. *>
	Vec2 unprocessed_wheel_delta;
	<*
	 How many points the user scrolled, smoothed over a few frames (to apply this frame).

	 The delta dictates how the _content_ should move.

	 A positive X-value indicates the content is being moved right,
	 as when swiping right on a touch-screen or track-pad with natural scrolling.

	 A positive Y-value indicates the content is being moved down,
	 as when swiping down on a touch-screen or track-pad with natural scrolling.

	 `ScrollArea` will both read and write to this field, so that
	 at the end of the frame this will be zero if a scroll-area consumed the delta.
	*>
	Vec2 smooth_wheel_delta;
}

<* Rust: `WheelState::default`. *>
fn void WheelState.init(&self)
{
	*self = { .status = STATIC, .source = UNKNOWN, .last_wheel_event = -double::inf };
}

<* Feed a MOUSE_WHEEL event. Rust: `WheelState::on_wheel_event`. *>
fn void WheelState.on_wheel_event(&self, Rect viewport_rect, InputOptions* options, double time, MouseWheelUnit unit,
	Vec2 delta, TouchPhase phase, MouseWheelSource source, Modifiers latest_modifiers)
{
	// An idle app may never run the pass that would see the timeout, so end a stale action here.
	if (self.is_scroll_action_over(time)) self.end_scroll_action();
	self.last_wheel_event = time;
	self.source = source;
	switch (phase)
	{
		case START:
			self.status = IN_TOUCH;
			self.modifiers = latest_modifiers;
		case MOVE:
			switch (self.status)
			{
				case STATIC:
				case SMOOTHING:
					self.modifiers = latest_modifiers;
					self.status = SMOOTHING;
				case IN_TOUCH:
					// Ignore released modifiers (more kinematic scrolling may arrive), but heed new ones.
					self.modifiers = self.modifiers | latest_modifiers;
			}
			Vec2 d;
			switch (unit)
			{
				case POINT: d = delta;
				case LINE: d = options.line_scroll_speed * delta;
				case PAGE: d = viewport_rect.height() * delta;
			}
			bool is_horizontal = self.modifiers.matches_any(options.horizontal_scroll_modifier);
			bool is_vertical = self.modifiers.matches_any(options.vertical_scroll_modifier);
			if (is_horizontal && !is_vertical) d = { d.x + d.y, 0.0f }; // treat all scrolling as horizontal
			if (!is_horizontal && is_vertical) d = { 0.0f, d.x + d.y }; // treat all scrolling as vertical
			// Mouse wheels often go very large steps: smooth them out; smooth trackpads are applied directly.
			bool is_smooth = self.status == IN_TOUCH || (unit == POINT && d.length() < 8.0f);
			if (is_smooth)
			{
				self.smooth_wheel_delta += d;
			}
			else
			{
				self.unprocessed_wheel_delta += d;
			}
		case END:
		case CANCEL:
			self.status = STATIC;
			self.modifiers = {};
			self.unprocessed_wheel_delta = {};
			self.smooth_wheel_delta = {};
	}
}

<* Move part of the unprocessed delta into this frame's smooth delta; end stale actions. Rust: `WheelState::after_events`. *>
fn void WheelState.after_events(&self, double time, float dt)
{
	float t = emath::exponential_smooth_factor(0.90f, 0.1f, dt); // reach 90% in 0.1 seconds
	if (self.unprocessed_wheel_delta != (Vec2){})
	{
		for (int d = 0; d < 2; d++)
		{
			if (math::abs(self.unprocessed_wheel_delta[d]) < 1.0f)
			{
				self.smooth_wheel_delta[d] += self.unprocessed_wheel_delta[d];
				self.unprocessed_wheel_delta[d] = 0.0f;
			}
			else
			{
				float applied = t * self.unprocessed_wheel_delta[d];
				self.smooth_wheel_delta[d] += applied;
				self.unprocessed_wheel_delta[d] -= applied;
			}
		}
	}
	if (self.smooth_wheel_delta == (Vec2){} && self.is_scroll_action_over(time)) self.end_scroll_action();
}

<*
 Has it been so long since the last scroll event that the scroll action must be over?

 On certain platforms, like web, we don't get the start & stop scrolling events,
 and on others (e.g. some mouse wheels on Wayland) we get a start but no stop event,
 so we rely on a timer.
*>
fn bool WheelState.is_scroll_action_over(&self, double time) @private
{
	double timeout = self.status == IN_TOUCH && self.source == TRACKPAD ? RESTING_FINGER_TIMEOUT : SCROLL_ACTION_TIMEOUT;
	return self.status != STATIC && timeout < time - self.last_wheel_event;
}

fn void WheelState.end_scroll_action(&self) @private
{
	self.status = STATIC;
	self.modifiers = {};
}

<* True if there is an active scroll action that might scroll more when using `smooth_wheel_delta`. Rust: `WheelState::is_scrolling`. *>
fn bool WheelState.is_scrolling(&self) => self.status != STATIC;
