<*
 Debug/settings UIs of the input types (the `ui` methods of egui/src/data/input/*.rs and egui/src/input_state/*.rs).
 They live here, outside data/, because they need `Ui`.
*>
module egui;
import emath, ecolor, epaint, std::core::string;

<* Show the modifiers as text, e.g. "Ctrl+Shift". Rust: `Modifiers::ui`. *>
fn void Modifiers.ui(self, Ui* ui) => ui.label(modifier_names::NAMES.format(self, false));

<* Show the viewport info. Rust: `ViewportInfo::ui`. *>
fn void ViewportInfo.ui(&self, Ui* ui)
{
	ui.label(string::tformat("title: %s", self.title));
	ui.label(string::tformat("native_pixels_per_point: %s", self.native_pixels_per_point));
	ui.label(string::tformat("monitor_size: %s, refresh rate: %s Hz", self.monitor_size, self.monitor_refresh_rate));
	if (self.has_inner_rect) ui.label(string::tformat("inner_rect: pos %s, size %s", self.inner_rect.min, self.inner_rect.size()));
	if (self.has_outer_rect) ui.label(string::tformat("outer_rect: pos %s, size %s", self.outer_rect.min, self.outer_rect.size()));
	ui.label(string::tformat("minimized: %s, maximized: %s, fullscreen: %s, focused: %s", self.minimized, self.maximized, self.fullscreen, self.focused));
	bool? visible = self.visible();
	ui.label(@ok(visible) ? string::tformat("visible: %s", visible ?? false) : "visible: unknown");
	ui.label(string::tformat("close requested: %s", self.close_requested()));
}

<* Show the raw input. Rust: `RawInput::ui`. *>
fn void RawInput.ui(&self, Ui* ui)
{
	ui.label(string::tformat("viewport_id: %x", (ulong)self.viewport_id));
	self.viewport.ui(ui);
	ui.label(string::tformat("screen_rect: %s", self.screen_rect));
	ui.label(string::tformat("max_texture_side: %s", self.max_texture_side));
	ui.label(self.time >= 0 ? string::tformat("time: %.3f s", self.time) : "time: None");
	ui.label(string::tformat("predicted_dt: %.1f ms", 1e3 * self.predicted_dt));
	ui.label(string::tformat("modifiers: %s", modifier_names::NAMES.format(self.modifiers, false)));
	ui.label(string::tformat("hovered_files: %s, dropped_files: %s", self.hovered_files.len(), self.dropped_files.len()));
	ui.label(string::tformat("focused: %s, system_theme: %s", self.focused, self.system_theme));
	ui.label(string::tformat("events: %s", self.events.len())).on_hover_text("key presses etc");
}

<* Pick when to surrender focus. Rust: `SurrenderFocusOn::ui`. *>
fn void SurrenderFocusOn.ui(&self, Ui* ui)
{
	ui.selectable_value(self, SurrenderFocusOn.PRESSES, "Presses").on_hover_text("Surrender focus if the user presses somewhere outside the focused widget.");
	ui.selectable_value(self, SurrenderFocusOn.CLICKS, "Clicks").on_hover_text("Surrender focus if the user clicks somewhere outside the focused widget.");
	ui.selectable_value(self, SurrenderFocusOn.NEVER, "Never").on_hover_text("Never surrender focus.");
}

<* Edit the input options. Rust: `InputOptions::ui`. *>
fn void InputOptions.ui(&self, Ui* ui)
{
	ui.label("Line scroll speed");
	ui.add(&&drag_value::new(&self.line_scroll_speed).range(0, double::inf)).on_hover_text("How many lines to scroll with each tick of the mouse wheel");
	ui.label("Scroll zoom speed");
	ui.add(&&drag_value::new(&self.scroll_zoom_speed).range(0, double::inf).speed(0.001)).on_hover_text("How fast to zoom with ctrl/cmd + scroll");
	ui.label("Max click distance");
	ui.add(&&drag_value::new(&self.max_click_dist).range(0, double::inf)).on_hover_text("If the pointer moves more than this, it won't become a click");
	ui.label("Max click duration");
	ui.add(&&drag_value::new(&self.max_click_duration).range(0.1, double::inf).speed(0.1)).on_hover_text("If the pointer is down for longer than this it will no longer register as a click");
	ui.label("Max double click delay");
	ui.add(&&drag_value::new(&self.max_double_click_delay).range(0.01, double::inf).speed(0.1)).on_hover_text("Max time interval for double click to count");
	ui.label(string::tformat("zoom_modifier: %s", modifier_names::NAMES.format(self.zoom_modifier, false)));
	ui.label(string::tformat("horizontal_scroll_modifier: %s", modifier_names::NAMES.format(self.horizontal_scroll_modifier, false)));
	ui.label(string::tformat("vertical_scroll_modifier: %s", modifier_names::NAMES.format(self.vertical_scroll_modifier, false)));
	ui.label("surrender_focus_on");
	self.surrender_focus_on.ui(ui);
	ui.checkbox(&self.ctrl_click_is_secondary_on_mac, "ctrl_click_is_secondary_on_mac").on_hover_text("On Mac, treat Control-click as a secondary (right) click");
}

<* Show the pointer state. Rust: `PointerState::ui`. *>
fn void PointerState.ui(&self, Ui* ui)
{
	ui.label(self.has_pos ? string::tformat("latest_pos: %s", self.latest_pos_) : "latest_pos: None");
	ui.label(self.has_interact_pos ? string::tformat("interact_pos: %s", self.interact_pos_) : "interact_pos: None");
	ui.label(string::tformat("delta: %s", self.delta));
	ui.label(self.has_motion ? string::tformat("motion: %s", self.motion_) : "motion: None");
	ui.label(string::tformat("velocity: [%3.0f %3.0f] points/sec", self.velocity.x, self.velocity.y));
	ui.label(string::tformat("down: %s", self.down));
	ui.label(self.has_press_origin ? string::tformat("press_origin: %s", self.press_origin) : "press_origin: None");
	ui.label(string::tformat("has_moved_too_much_for_a_click: %s", self.has_moved_too_much_for_a_click));
	ui.label(string::tformat("started_decidedly_dragging: %s", self.started_decidedly_dragging));
	ui.label(string::tformat("press_click_count: %s", self.press_click_count_));
	ui.label(string::tformat("last_click_time: %s, last_last_click_time: %s", self.last_click_time, self.last_last_click_time));
	ui.label(string::tformat("pointer_events: %s", self.pointer_events.len()));
}

<* Show the touches and the gesture in progress. Rust: `TouchState::ui`. *>
fn void TouchState.ui(&self, Ui* ui)
{
	foreach (t : self.active_touches()) ui.label(string::tformat("#%s: pos %s, force %s", (ulong)t.id, t.pos, t.has_force ? t.force : 0));
	if (try info = self.info())
	{
		ui.label(string::tformat("gesture: %s touches, zoom %s, rotation %s, translation %s", info.num_touches, info.zoom_delta, info.rotation_delta, info.translation_delta));
	}
	else
	{
		ui.label("gesture: None");
	}
}

<* Show the scroll state. Rust: `WheelState::ui`. *>
fn void WheelState.ui(&self, Ui* ui, double time)
{
	ui.label(string::tformat("status: %s", self.status));
	ui.label(string::tformat("source: %s", self.source));
	ui.label(string::tformat("modifiers: %s", modifier_names::NAMES.format(self.modifiers, false)));
	ui.label(string::tformat("last_wheel_event: %.1fs ago", time - self.last_wheel_event));
	ui.label(string::tformat("unprocessed_wheel_delta: %s", self.unprocessed_wheel_delta));
	ui.label(string::tformat("smooth_wheel_delta: %s", self.smooth_wheel_delta));
}

<* Show the whole input state. Rust: `InputState::ui`. *>
fn void InputState.ui(&self, Ui* ui)
{
	ui.label("🖱️ Pointer");
	self.pointer.ui(ui);
	foreach (&t : self.touch_devices())
	{
		ui.label(string::tformat("👆 Touch device %s", (ulong)t.device_id));
		t.ui(ui);
	}
	ui.label("↕️ Scroll");
	self.wheel.ui(ui, self.time);
	ui.label(string::tformat("smooth_scroll_delta: %s", self.smooth_scroll_delta));
	ui.label(string::tformat("zoom_factor_delta: %4.2fx", self.zoom_factor_delta));
	ui.label(string::tformat("rotation_radians: %.3f", self.rotation_radians));
	ui.label(string::tformat("viewport_rect: %s", self.screen_rect));
	ui.label(string::tformat("%s physical pixels for each logical point", self.pixels_per_point));
	ui.label(string::tformat("max texture size (on each side): %s", self.max_texture_side));
	ui.label(string::tformat("time: %.3f s", self.time));
	ui.label(string::tformat("time since previous frame: %.1f ms", 1e3 * self.unstable_dt));
	ui.label(string::tformat("predicted_dt: %.1f ms", 1e3 * self.predicted_dt));
	ui.label(string::tformat("stable_dt: %.1f ms", 1e3 * self.stable_dt));
	ui.label(string::tformat("focused: %s", self.focused));
	ui.label(string::tformat("modifiers: %s", modifier_names::NAMES.format(self.modifiers, false)));
	ui.label(string::tformat("events: %s", self.events.len())).on_hover_text("key presses etc");
}
