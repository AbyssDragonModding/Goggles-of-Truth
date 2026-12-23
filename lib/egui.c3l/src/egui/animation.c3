<*
 Animations of bools and values by id (egui/src/animation_manager.rs and the animation API of context.rs).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* An easing function: maps 0..1 to 0..1 (Rust: `fn(f32) -> f32`, e.g. `emath::easing::cubic_out`). *>
alias EasingFn = fn float(float t);

<* State of a bool animation. *>
struct BoolAnim @private
{
	float last_value; // 0 = false, 1 = true
	double last_tick; // when `last_value` was updated
}

<* State of a value animation. *>
struct ValueAnim @private
{
	float from_value; // where the animation started
	float to_value;   // where it is going
	<* When did `to_value` last toggle? *>
	double toggle_time;
}

<* Keeps the state of the running animations (crate-private in Rust: `AnimationManager`). *>
struct AnimationManager
{
	HashMap{Id, BoolAnim} bools;
	HashMap{Id, ValueAnim} values;
}

<* Set up empty maps, allocated with `allocator`. *>
fn void AnimationManager.init(&self, Allocator allocator = mem)
{
	self.bools.init(allocator);
	self.values.init(allocator);
}

<* Free the maps. *>
fn void AnimationManager.free(&self)
{
	self.bools.free();
	self.values.free();
}

<* Forget all running animations. *>
fn void AnimationManager.clear(&self)
{
	self.bools.clear();
	self.values.clear();
}

<* Move the bool animation of `id` towards `value` (linear). Rust: `AnimationManager::animate_bool`. *>
fn float AnimationManager.animate_bool(&self, InputState* input, float animation_time, Id id, bool value)
{
	float start = value ? 0.0f : 1.0f;
	float end = value ? 1.0f : 0.0f;
	BoolAnim*? anim = self.bools.get_ref(id);
	if (catch anim)
	{
		self.bools.set(id, { end, input.time - (double)input.stable_dt });
		return end;
	}
	double current_time = input.time;
	float elapsed = math::min((float)(current_time - anim.last_tick), input.stable_dt);
	float new_value = anim.last_value + (end - start) * elapsed / animation_time;
	anim.last_value = math::is_finite(new_value) ? math::clamp(new_value, 0.0f, 1.0f) : end;
	anim.last_tick = current_time;
	return anim.last_value;
}

<* Move the value animation of `id` towards `value` (linear over `animation_time`). Rust: `AnimationManager::animate_value`. *>
fn float AnimationManager.animate_value(&self, InputState* input, float animation_time, Id id, float value)
{
	ValueAnim*? anim = self.values.get_ref(id);
	if (catch anim)
	{
		self.values.set(id, { value, value, -double::inf });
		return value;
	}
	if (animation_time == 0.0f)
	{
		*anim = { value, value, input.time };
		return value;
	}
	float time_since_toggle = (float)(input.time - anim.toggle_time) + input.predicted_dt * 0.5f;
	float current_value = emath::remap_clamp(time_since_toggle, { 0.0f, animation_time }, { anim.from_value, anim.to_value });
	if (anim.to_value != value)
	{
		*anim = { current_value, value, input.time }; // start the new animation from where the old one is
	}
	return current_value;
}

// ---------------------------------------------------------------------------
// Context API

<*
 Returns a value in the range [0, 1], to indicate "how on" this thing is. Rust: `Context::animate_bool`.

 The first time called it will return `1.0` if `value`, else `0.0` (no animation).
 Calling this with `value = true` will always yield a number larger than zero, quickly going towards one.
 Calling this with `value = false` will always yield a number less than one, quickly going towards zero.

 The function will call `Context.request_repaint` when appropriate.

 The animation time is taken from `Style.animation_time`.

 @param id : "identifies the animation"
 @param value : "the target state"
*>
fn float Context.animate_bool(&self, Id id, bool value) => self.animate_bool_with_time_and_easing(id, value, self.style.animation_time, &linear_easing);

<*
 Like `animate_bool`, but uses an easing function (cubic out) that makes the value move
 quickly in the beginning and slow down towards the end. Rust: `Context::animate_bool_responsive`.

 The exact easing function may come to change in future versions of egui.
*>
fn float Context.animate_bool_responsive(&self, Id id, bool value) => self.animate_bool_with_easing(id, value, &easing::cubic_out);

<* Like `animate_bool`, with an easing function. Rust: `Context::animate_bool_with_easing`. *>
fn float Context.animate_bool_with_easing(&self, Id id, bool value, EasingFn easing)
	=> self.animate_bool_with_time_and_easing(id, value, self.style.animation_time, easing);

<* Like `animate_bool`, with a duration in seconds. Rust: `Context::animate_bool_with_time`. *>
fn float Context.animate_bool_with_time(&self, Id id, bool target_value, float animation_time)
	=> self.animate_bool_with_time_and_easing(id, target_value, animation_time, &linear_easing);

<*
 Like `animate_bool` but allows you to control the animation time and easing function.
 Rust: `Context::animate_bool_with_time_and_easing`.

 Use e.g. `easing::quadratic_out` for a responsive start and a slow end.

 The easing function flips when `target_value` is `false`,
 so that when going back towards 0.0, we get the reverse behavior.

 @param animation_time : "duration in seconds"
*>
fn float Context.animate_bool_with_time_and_easing(&self, Id id, bool target_value, float animation_time, EasingFn easing)
{
	float animated_value = self.animation_manager.animate_bool(&self.input_, animation_time, id, target_value);
	if (animated_value > 0.0f && animated_value < 1.0f) self.request_repaint();
	return target_value ? easing(animated_value) : 1.0f - easing(1.0f - animated_value);
}

<*
 A value moving linearly towards `target_value` over `animation_time` seconds; the first call returns
 `target_value`. Rust: `Context::animate_value_with_time`.
*>
fn float Context.animate_value_with_time(&self, Id id, float target_value, float animation_time)
{
	float animated_value = self.animation_manager.animate_value(&self.input_, animation_time, id, target_value);
	if (animated_value != target_value) self.request_repaint();
	return animated_value;
}

<* Stop all animations, jumping to their end values. Rust: `Context::clear_animations`. *>
fn void Context.clear_animations(&self) => self.animation_manager.clear();

<* The identity easing. *>
fn float linear_easing(float t) @private => t;
