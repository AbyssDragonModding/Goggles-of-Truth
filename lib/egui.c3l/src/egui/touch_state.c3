<*
 TouchState: multi-touch gesture detection (pinch zoom, rotation, pan) for one touch device
 (egui/src/input_state/touch_state.rs).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* The most touch devices `InputState` tracks. *>
const usz MAX_TOUCH_DEVICES = 4;
<* The most simultaneous touches a `TouchState` tracks (more are ignored). *>
const usz MAX_TOUCHES = 16;

<* All you probably need to know about a multi-touch gesture. Rust: `egui::MultiTouchInfo`. *>
struct MultiTouchInfo
{
	<* Point in time when the gesture started. *>
	double start_time;
	<* Position of the pointer at the time the gesture started. *>
	Pos2 start_pos;
	<* Center position of the current gesture (average of all touch points). *>
	Pos2 center_pos;
	<* Number of touches (fingers) on the surface; at least 2, since for a single touch no MultiTouchInfo is created. *>
	usz num_touches;
	<*
	 Proportional zoom factor (pinch gesture), relative to the previous frame.
	 * `zoom = 1`: no change
	 * `zoom < 1`: pinch together
	 * `zoom > 1`: pinch spread
	*>
	float zoom_delta;
	<*
	 2D non-proportional zoom factor (pinch gesture).

	 For horizontal pinches, this will return `[z, 1]`,
	 for vertical pinches this will return `[1, z]`,
	 and otherwise this will return `[z, z]`,
	 where `z` is the zoom factor:
	 * `zoom = 1`: no change
	 * `zoom < 1`: pinch together
	 * `zoom > 1`: pinch spread
	*>
	Vec2 zoom_delta_2d;
	<*
	 Rotation in radians (positive = clockwise). Moving fingers around each other will change this value. This is a
	 relative value, comparing the orientation of fingers in the current frame with the previous
	 frame. If all fingers are resting, this value is `0.0`.
	*>
	float rotation_delta;
	<*
	 Relative movement (comparing previous frame and current frame) of the average position of
	 all touch points. Without movement this value is zero.

	 Note that this may not necessarily be measured in screen points (although it _will_ be for
	 most mobile devices). In general (depending on the touch device), touch coordinates cannot
	 be directly mapped to the screen. A touch always is considered to start at the position of
	 the pointer, but touch movement is always measured in the units delivered by the device,
	 and may depend on hardware and system settings.
	*>
	Vec2 translation_delta;
	<*
	 Current force of the touch (average of the forces of the individual fingers). This is a
	 value in the interval `[0.0, 1.0]`.

	 Note 1: A value of `0.0` either indicates a very light touch, or it means that the device
	 is not capable of measuring the touch force at all.

	 Note 2: Just increasing the physical pressure without actually moving the finger may not
	 necessarily lead to a change of this value.
	*>
	float force;
}

<* How a pinch zooms. *>
enum PinchType : char @private
{
	HORIZONTAL,
	VERTICAL,
	PROPORTIONAL,
}

<*
 Describes an individual touch (finger or digitizer) on the touch surface. Instances exist as
 long as the finger/pen touches the surface.
*>
struct ActiveTouch @private
{
	TouchId id; // the touch id (the list is sorted by it)
	<* Current position of this touch, in device coordinates (not necessarily screen position). *>
	Pos2 pos;
	bool has_force; // is `force` known
	<*
	 Current force of the touch. A value in the interval [0.0 .. 1.0].

	 Note that a value of 0.0 either indicates a very light touch, or it means that the device
	 is not capable of measuring the touch force.
	*>
	float force;
}

<* Gesture data that can change over time. *>
struct DynGestureState @private
{
	<* Used for proportional zooming. *>
	float avg_distance;
	<* Used for non-proportional zooming. *>
	Vec2 avg_abs_distance2;
	Pos2 avg_pos;
	float avg_force;
	float heading;
}

<* Gesture data that stays the same for the whole gesture. *>
struct GestureState @private
{
	double start_time;
	Pos2 start_pointer_pos;
	PinchType pinch_type;
	bool has_previous;
	DynGestureState previous;
	DynGestureState current;
}

<* The current state (for a specific touch device) of touch events and gestures. Rust: `TouchState`. *>
struct TouchState
{
	<*
	 Technical identifier of the touch device. This is used to identify relevant touch events
	 for this TouchState instance.
	*>
	TouchDeviceId device_id;
	<*
	 Active touches, if any, sorted by id (Rust: a BTreeMap).

	 `TouchId` is the unique identifier of the touch. It is valid as long as the finger/pen touches the surface.
	 The next touch will receive a new unique ID.
	*>
	ActiveTouch[MAX_TOUCHES] touches;
	usz num_touches; // number of used `touches`
	bool has_gesture_state; // is `gesture_state` set
	<*
	 If a gesture has been recognized (i.e. when exactly two fingers touch the surface), this
	 holds state information.
	*>
	GestureState gesture_state;
}

<* The active touches, sorted by id. *>
fn ActiveTouch[] TouchState.active_touches(&self) @private => self.touches[:self.num_touches];

<* Digest this frame's touch events of this device. Rust: `TouchState::begin_pass`. *>
fn void TouchState.begin_pass(&self, double time, RawInput* new, bool has_pointer_pos, Pos2 pointer_pos)
{
	bool added_or_removed_touches = false;
	foreach (e : new.events)
	{
		if (e.kind != TOUCH || e.touch.device_id != self.device_id) continue;
		TouchEvent t = e.touch;
		switch (t.phase)
		{
			case START:
				self.insert_touch({ t.id, t.pos, t.has_force, t.force });
				added_or_removed_touches = true;
			case MOVE:
				foreach (&a : self.active_touches())
				{
					if (a.id != t.id) continue;
					a.pos = t.pos;
					a.has_force = t.has_force;
					a.force = t.force;
				}
			case END:
			case CANCEL:
				for (usz i = 0; i < self.num_touches; i++)
				{
					if (self.touches[i].id != t.id) continue;
					for (usz k = i + 1; k < self.num_touches; k++) self.touches[k - 1] = self.touches[k];
					self.num_touches--;
					break;
				}
				added_or_removed_touches = true;
		}
	}
	// This needs to be called each frame, even if there are no new touch events; otherwise the
	// "current" and "previous" values would not be updated correctly.
	self.update_gesture(time, has_pointer_pos, pointer_pos);
	if (added_or_removed_touches && self.has_gesture_state)
	{
		// Adding or removing fingers makes the average values "jump"; no deltas this frame.
		self.gesture_state.has_previous = false;
	}
}

fn void TouchState.insert_touch(&self, ActiveTouch touch) @private
{
	usz i = 0;
	while (i < self.num_touches && self.touches[i].id < touch.id) i++;
	if (i < self.num_touches && self.touches[i].id == touch.id)
	{
		self.touches[i] = touch;
		return;
	}
	if (self.num_touches == MAX_TOUCHES) return; // more fingers than we track
	for (usz k = self.num_touches; k > i; k--) self.touches[k] = self.touches[k - 1];
	self.touches[i] = touch;
	self.num_touches++;
}

<* Is any finger on the surface? Rust: `TouchState::any_touches`. *>
fn bool TouchState.any_touches(&self) => self.num_touches > 0;

<*
 The multi-touch gesture in progress. Rust: `TouchState::info`.
 @return? NO_MULTI_TOUCH : "when fewer than two fingers are down"
*>
fn MultiTouchInfo? TouchState.info(&self)
{
	if (!self.has_gesture_state) return NO_MULTI_TOUCH~;
	GestureState* state = &self.gesture_state;
	// Use `current` as `previous` when there is no previous: the deltas are then neutral.
	DynGestureState prev = state.has_previous ? state.previous : state.current;
	float zoom_delta = state.current.avg_distance / prev.avg_distance;
	Vec2 zoom_delta_2d;
	switch (state.pinch_type)
	{
		case HORIZONTAL: zoom_delta_2d = { state.current.avg_abs_distance2.x / prev.avg_abs_distance2.x, 1.0f };
		case VERTICAL: zoom_delta_2d = { 1.0f, state.current.avg_abs_distance2.y / prev.avg_abs_distance2.y };
		case PROPORTIONAL: zoom_delta_2d = { zoom_delta, zoom_delta };
	}
	return {
		.start_time = state.start_time,
		.start_pos = state.start_pointer_pos,
		.num_touches = self.num_touches,
		.zoom_delta = zoom_delta,
		.zoom_delta_2d = zoom_delta_2d,
		.rotation_delta = emath::normalized_angle(state.current.heading - prev.heading),
		.translation_delta = state.current.avg_pos - prev.avg_pos,
		.force = state.current.avg_force,
		.center_pos = state.current.avg_pos,
	};
}

fn void TouchState.update_gesture(&self, double time, bool has_pointer_pos, Pos2 pointer_pos) @private
{
	DynGestureState? dyn_state = self.calc_dynamic_state();
	if (try dyn_state)
	{
		if (self.has_gesture_state)
		{
			// Updating an ongoing gesture.
			self.gesture_state.previous = self.gesture_state.current;
			self.gesture_state.has_previous = true;
			self.gesture_state.current = dyn_state;
		}
		else if (has_pointer_pos)
		{
			// Starting a new gesture.
			self.has_gesture_state = true;
			self.gesture_state = { .start_time = time, .start_pointer_pos = pointer_pos,
			                       .pinch_type = self.classify_pinch(), .current = dyn_state };
		}
	}
	else
	{
		// The end of a gesture (if there is any).
		self.has_gesture_state = false;
	}
}

<* `calc_dynamic_state`: fewer than two touches. *>
excuse NO_MULTI_TOUCH;

<*
 The state of the current gesture.
 @return? NO_MULTI_TOUCH : "if there are fewer than two fingers"
*>
fn DynGestureState? TouchState.calc_dynamic_state(&self) @private
{
	usz num_touches = self.num_touches;
	if (num_touches < 2) return NO_MULTI_TOUCH~;
	DynGestureState state;
	float recip = 1.0f / (float)num_touches;
	// first pass: calculate force and center of touch positions
	foreach (t : self.active_touches())
	{
		state.avg_force += t.has_force ? t.force : 0.0f;
		state.avg_pos += t.pos;
	}
	state.avg_force *= recip;
	state.avg_pos *= recip;
	// second pass: calculate distances from center
	foreach (t : self.active_touches())
	{
		state.avg_distance += state.avg_pos.distance(t.pos);
		state.avg_abs_distance2.x += math::abs(state.avg_pos.x - t.pos.x);
		state.avg_abs_distance2.y += math::abs(state.avg_pos.y - t.pos.y);
	}
	state.avg_distance *= recip;
	state.avg_abs_distance2 *= recip;
	// Calculate the direction from the first touch to the center position.
	Vec2 dir = state.avg_pos - self.touches[0].pos;
	state.heading = math::atan2(dir.y, dir.x);
	return state;
}

fn PinchType TouchState.classify_pinch(&self) @private
{
	// For non-proportional 2d zooming: if the user is pinching with two fingers that have roughly
	// the same Y coordinate, then the Y zoom is unstable and should be 1.
	if (self.num_touches != 2) return PROPORTIONAL;
	Pos2 t0 = self.touches[0].pos;
	Pos2 t1 = self.touches[1].pos;
	float dx = math::abs(t0.x - t1.x);
	float dy = math::abs(t0.y - t1.y);
	if (dx > 3.0f * dy) return HORIZONTAL;
	if (dy > 3.0f * dx) return VERTICAL;
	return PROPORTIONAL;
}

<* Constructors of `TouchState`. *>
module egui::touch_state;
import egui;

<* Rust: `TouchState::new`. *>
fn TouchState new(TouchDeviceId device_id) => { .device_id = device_id };
