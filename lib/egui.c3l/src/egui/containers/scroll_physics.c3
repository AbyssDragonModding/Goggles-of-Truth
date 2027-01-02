<*
 Scroll physics of a ScrollArea along one axis: kinetic coasting, rubber-banding past the edges and
 trackpad/momentum wheel handling (egui/src/containers/scroll_physics.rs).

 How one axis of a `ScrollArea` moves: kinetic coasting, and rubber-banding past the edge of the content.
 This is pure math with no egui state, so that it is easy to test.

 Offsets are scroll offsets (0 = start of the contents); `bounds` is the valid range of offsets.
 Everything is in "offset space": a positive offset means the content is scrolled down/right, and a positive
 velocity means the offset is increasing. Distances are in ui points, times in seconds.
*>
module egui;
import emath, std::math @norecurse;

<*
 How closely the content follows the finger when first dragged past the edge on a touch screen.
 `1.0` would be exactly, `0.0` not at all. The resistance then grows the further out you go.
 This is what iOS uses.
*>
const float TOUCH_RUBBER_BAND_SLOPE = 0.55f;
<* How far past the edge a touch drag can stretch, as a fraction of the viewport. This is what iOS uses. *>
const float TOUCH_MAX_STRETCH @private = 1.0f;
<*
 Like `TOUCH_RUBBER_BAND_SLOPE`, but for trackpads. Trackpad scroll deltas are accelerated by the OS, so the
 fingers move much less than the deltas suggest. We also want to match the tight feel of native macOS, so the
 content follows the fingers a lot less than on a touch screen.
*>
const float TRACKPAD_RUBBER_BAND_SLOPE @private = 0.3f;
<* How far past the edge a trackpad scroll can stretch, as a fraction of the viewport. *>
const float TRACKPAD_MAX_STRETCH @private = 1.0f / 3.0f;
<*
 Time constant of the critically damped spring that pulls the content back to the edge, in seconds.
 It settles in roughly five time constants.
*>
const float RUBBER_BAND_TIME @private = 0.1f;

<*
 The valid range of scroll offsets along one axis. `max_offset` is `content_size - viewport_size`, which is
 negative if the content fits (counts as 0). Rust: `scroll_physics::scroll_bounds`.
*>
fn Rangef scroll_bounds(float max_offset) => rangef::new(0.0f, math::max(max_offset, 0.0f));

<* A scroll-wheel (or trackpad) delta along an axis, for `AxisPhysics.wheel`. Rust: `scroll_physics::WheelScroll`. *>
struct WheelScroll
{
	<* How far to move the offset (positive: towards the end). *>
	float delta;
	bool has_source;  // is `source` known (Rust: `Option<MouseWheelSource>`)
	<* What is driving the scrolling? See `InputState.scroll_source`. *>
	MouseWheelSource source;
	<* Is there an enclosing scroll area that could take the delta if we can't use it? *>
	bool can_chain_to_parent;
	<* Duration of this frame, in seconds. Used to turn `delta` into a speed when we bounce. *>
	float dt;
}

<* How one axis of a scroll area moves when coasting, and when pulled past the edge. Rust: `scroll_physics::AxisPhysics`. *>
struct AxisPhysics
{
	<* The valid offsets. Anything outside is overscroll. *>
	Rangef bounds;
	<* Size of the viewport along this axis. The rubber band can never stretch further than this. *>
	float viewport_extent;
	<*
	 Decay, stop distance, rubber band. Set `KineticScrollStyle.rubber_band` to `false` to never move past the
	 edge: no resistance, no spring.
	*>
	KineticScrollStyle style;
}

<* Clamp an offset to the bounds. Rust: `AxisPhysics::clamp`. *>
fn float AxisPhysics.clamp(&self, float offset) => self.bounds.clamp(offset);
<* How far past the edge `offset` is (signed). Negative means before the start. Rust: `AxisPhysics::overscroll`. *>
fn float AxisPhysics.overscroll(&self, float offset) => offset - self.clamp(offset);
<* Is the offset outside the bounds? Rust: `AxisPhysics::is_overscrolled`. *>
fn bool AxisPhysics.is_overscrolled(&self, float offset) => self.overscroll(offset) != 0.0f;
<* Are we deliberately past the edge (stretched by a rubber band), i.e. should the offset be left unclamped this frame? Rust: `AxisPhysics::is_rubber_banding`. *>
fn bool AxisPhysics.is_rubber_banding(&self, float offset) => self.style.rubber_band && self.is_overscrolled(offset);

<*
 A finger on a touch screen (or the pointer) moved the content by `delta`; returns the new offset.
 Rust: `AxisPhysics::drag`.

 Inside the bounds the content follows the finger exactly. Past the edge it follows with increasing
 resistance, if rubber-banding is enabled. If it isn't, the content still follows the finger exactly, and the
 caller is expected to clamp the offset at the end of the frame.
*>
fn float AxisPhysics.drag(&self, float offset, float delta)
{
	if (!self.style.rubber_band) return offset + delta;
	return rubber_band_drag(offset, delta, self.bounds, self.viewport_extent * TOUCH_MAX_STRETCH, TOUCH_RUBBER_BAND_SLOPE);
}

<*
 Nothing is touching the content; let `dt` seconds pass. Rust: `AxisPhysics::step`.

 If we are past the edge (and rubber-banding is enabled) we spring back to it, unless `hold` is set (the
 fingers are resting on the trackpad, like on macOS). Otherwise we coast with decaying velocity.
 Returns true if we are still moving and need another frame.
*>
fn bool AxisPhysics.step(&self, float* offset, float* vel, float dt, bool hold)
{
	KineticScrollStyle s = self.style;
	float edge = self.clamp(*offset);
	float overscroll = *offset - edge;
	if (s.rubber_band && overscroll != 0.0f)
	{
		if (hold) return false;
		float new_overscroll;
		float new_vel;
		critically_damped_spring_step(overscroll, *vel, dt, RUBBER_BAND_TIME, &new_overscroll, &new_vel);
		bool settled = math::abs(new_overscroll) < s.stop_distance && math::abs(new_vel * RUBBER_BAND_TIME) < s.stop_distance;
		if (settled)
		{
			*offset = edge;
			*vel = 0.0f;
			return false;
		}
		*offset = edge + new_overscroll;
		*vel = new_vel;
		return true;
	}
	float remaining_distance = math::abs(*vel) * s.decay_time;
	if (remaining_distance < s.stop_distance || !math::is_finite(remaining_distance))
	{
		*vel = 0.0f;
		return false;
	}
	float new_vel = *vel * math::exp(-dt / s.decay_time);
	*offset += s.decay_time * (*vel - new_vel);
	*vel = new_vel;
	return true;
}

<*
 A scroll-wheel or trackpad delta arrived while the pointer is over us. Rust: `AxisPhysics::wheel`.

 If there is room, we scroll.
 While fingers are on a trackpad we rubber-band past the edge (if enabled), unless we were already at the
 edge when the gesture started and there is an enclosing scroll area that can take the delta instead. Mouse
 wheels, and sources we can't tell, stop hard at the edge, as they do on macOS.
 During the OS-driven momentum phase we bounce off the edge once and then ignore the rest of it, so that the
 decaying deltas don't keep pushing us out. `bounced_this_momentum` remembers that between calls.
 Past the edge, a delta back towards the content moves us 1:1, without resistance, so that scrolling the
 other way during a bounce doesn't feel stuck.

 Returns true if the delta was consumed, i.e. no enclosing scroll area should get it.
*>
fn bool AxisPhysics.wheel(&self, float* offset, float* vel, WheelScroll scroll, bool* bounced_this_momentum)
{
	float delta = scroll.delta;
	bool is_momentum = scroll.has_source && scroll.source == MOMENTUM;
	bool is_trackpad = scroll.has_source && (scroll.source == TRACKPAD || scroll.source == MOMENTUM);
	if (!is_momentum) *bounced_this_momentum = false;
	if (delta == 0.0f) return false;
	bool can_scroll = (delta < 0.0f && self.bounds.min < *offset) || (0.0f < delta && *offset < self.bounds.max);
	bool rubber_band = self.style.rubber_band && is_trackpad
		&& (can_scroll || self.is_overscrolled(*offset) || !scroll.can_chain_to_parent || *bounced_this_momentum);
	if (!(rubber_band || can_scroll)) return false;

	if (rubber_band && self.overscroll(*offset) * delta < 0.0f)
	{
		// Scrolling back towards the bounds: follow the fingers 1:1.
		*offset += delta;
		*vel = 0.0f;
	}
	else if (rubber_band && is_momentum)
	{
		float unclamped = *offset + delta;
		if (*bounced_this_momentum)
		{
			// Ignore the rest of the momentum: the spring is pulling back.
		}
		else if (self.bounds.contains(unclamped))
		{
			*offset = unclamped;
		}
		else
		{
			if (!self.is_overscrolled(*offset)) *offset = self.clamp(unclamped);
			*vel = self.bounce_velocity(*offset, delta, scroll.dt);
			*bounced_this_momentum = true;
		}
	}
	else if (rubber_band)
	{
		*offset = rubber_band_drag(*offset, delta, self.bounds, self.viewport_extent * TRACKPAD_MAX_STRETCH, TRACKPAD_RUBBER_BAND_SLOPE);
		*vel = 0.0f;
	}
	else
	{
		*offset = self.clamp(*offset + delta);
	}
	return true;
}

<*
 The velocity of a bounce from `offset` when scrolling `delta` in `dt` seconds, limited so that we don't
 stretch past `TRACKPAD_MAX_STRETCH`.
*>
fn float AxisPhysics.bounce_velocity(&self, float offset, float delta, float dt) @private
{
	float room = math::max(self.viewport_extent * TRACKPAD_MAX_STRETCH - math::abs(self.overscroll(offset)), 0.0f);
	float max_speed = room * (float)math::E / RUBBER_BAND_TIME;
	float speed = 0.0f < dt ? math::abs(delta) / dt : 0.0f;
	speed = math::min(speed, max_speed);
	return delta < 0.0f ? -speed : speed;
}

<*
 Apply a drag `delta` to `offset`, with rubber-band resistance outside of `bounds`. Modeled after iOS: the
 content follows the finger with the given `slope` at the edge, and the resistance grows as we get further
 out, asymptotically approaching an overscroll of `viewport_extent`.
*>
fn float rubber_band_drag(float offset, float delta, Rangef bounds, float viewport_extent, float slope) @private
{
	if (bounds.contains(offset))
	{
		float unclamped = offset + delta;
		offset = bounds.clamp(unclamped);
		delta = unclamped - offset;
	}
	if (delta == 0.0f) return offset;
	float edge = bounds.clamp(offset);
	float overscroll = offset - edge;
	float fraction = 0.0f < viewport_extent ? math::min(math::abs(overscroll) / viewport_extent, 1.0f) : 1.0f;
	float factor = slope * (1.0f - fraction) * (1.0f - fraction);
	float new_overscroll = overscroll + delta * factor;
	if (overscroll != 0.0f && (new_overscroll < 0.0f) != (overscroll < 0.0f))
	{
		// Crossed back into the bounds: the rest of the delta moves 1:1.
		float delta_to_reach_edge = -overscroll / factor;
		float remaining = delta - delta_to_reach_edge;
		return bounds.clamp(edge + remaining);
	}
	return edge + new_overscroll;
}

<*
 Advance a critically damped spring by `dt`, writing the new position and velocity to `x` and `v`. The spring
 pulls towards zero with time constant `time_constant`. This is the exact solution, so it is independent of
 frame rate. Rust: `scroll_physics::critically_damped_spring_step` (returns a tuple).
*>
fn void critically_damped_spring_step(float x0, float v0, float dt, float time_constant, float* x, float* v)
{
	if (time_constant <= 0.0f)
	{
		*x = 0.0f;
		*v = 0.0f;
		return;
	}
	float w = 1.0f / time_constant;
	float e = math::exp(-w * dt);
	float a = v0 + w * x0;
	*x = (x0 + a * dt) * e;
	*v = (v0 - a * w * dt) * e;
}
