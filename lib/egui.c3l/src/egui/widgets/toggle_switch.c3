<*
 iOS-style toggle switch (Rust: `egui_demo_lib/src/demo/toggle_switch.rs`).

 ``` text
      _____________
     /       /.....\
    |       |.......|
     \_______\_____/
 ```

 In Rust this is the demo's example of a custom widget; this port ships it as a built-in egui widget.

 ## Example:
 ```
 egui::toggle_ui(ui, &my_bool);
 ui.add(&&egui::toggle(&my_bool));
 ui.toggle(&my_bool);
 ```
*>
module egui;
import emath, ecolor, epaint;

<* The toggle switch as a widget (Rust: the closure returned by `toggle(&mut bool)`). *>
struct ToggleSwitch (Widget)
{
	<* The value shown, flipped when the switch is clicked. *>
	bool* on;
}

<* Paints the switch and flips `*on` when clicked. *>
fn Response ToggleSwitch.ui(&self, Ui* ui) @dynamic => toggle_ui(ui, self.on);

<*
 iOS-style toggle switch (Rust: `toggle_ui`).

 ## Example:
 ```
 toggle_ui(ui, &my_bool);
 ```

 @param [&inout] on : "The value to show and flip on click"
*>
fn Response toggle_ui(Ui* ui, bool* on)
{
	// Widget code can be broken up in four steps:
	//  1. Decide a size for the widget
	//  2. Allocate space for it
	//  3. Handle interactions with the widget (if any)
	//  4. Paint the widget

	// 1. Deciding widget size: a toggle that is twice as wide as an interactive row is high.
	Vec2 desired_size = (Vec2){ 2.0f, 1.0f } * ui.style.spacing.interact_size.y;

	// 2. Allocating space: this is where we get a `Response` that tells us how the user interacts with it.
	Rect rect;
	Response response = ui.allocate_exact_size(desired_size, SENSE_CLICK, &rect);

	// 3. Interact: time to check for clicks!
	if (response.clicked())
	{
		*on = !*on;
		response.mark_changed(); // report back that the value changed
	}

	// Attach some meta-data to the response which can be used by screen readers:
	if (ui.ctx.wants_widget_info())
	{
		response.widget_info_of(widget_info::selected(CHECK_BOX, ui.is_enabled(), *on, ""));
	}

	// 4. Paint! Make sure we need to paint:
	if (ui.is_rect_visible(rect))
	{
		// Let's ask for a simple animation from egui; it reuses the knob position from the last frame.
		float how_on = ui.ctx.animate_bool_responsive(response.id, *on);
		// We will follow the current style by asking "how should something that is being interacted with be painted?".
		// This will, for instance, give us different colors when the widget is hovered or clicked.
		WidgetVisuals visuals = ui.style.interact_selectable(&response, *on);
		// Styling framework (C3 extension; null without a stylesheet): the track is the look (always a pill), the
		// knob takes the accent color.
		WidgetLook* look = ui.style_widget(TOGGLE, &response, &visuals, {}, { .selected = *on });
		Color32 knob_fill = look && look.props.has(ACCENT_COLOR) ? look.accent_color() : visuals.bg_fill;
		// All coordinates are in absolute screen coordinates so we use `rect` to place the elements.
		rect = rect.expand(visuals.expansion);
		float radius = 0.5f * rect.height();
		if (look) look.v.radius = { radius, radius, radius, radius };
		if (!ui.paint_styled(look, rect)) ui.painter.rect(rect, corner_radius::from(radius), visuals.bg_fill, visuals.bg_stroke, INSIDE);
		// Paint the circle, animating it from left to right with `how_on`:
		float circle_x = emath::lerp(rect.min.x + radius, rect.max.x - radius, how_on);
		Pos2 center = { circle_x, rect.center().y };
		ui.painter.circle(center, 0.75f * radius, knob_fill, visuals.fg_stroke);
	}

	// All done! Return the interaction response so the user can check what happened
	// (hovered, clicked, ...) and maybe show a tooltip:
	return response;
}

<*
 iOS-style toggle switch (Rust: `toggle`).

 ## Example:
 ```
 ui.add(&&toggle(&my_bool));
 ```
*>
fn ToggleSwitch toggle(bool* on) => { on };

<*
 Show an iOS-style toggle switch for `*on`; the same as `toggle_ui(ui, on)`.
 C3 extension: Rust has no `Ui` method for it, since there it lives in the demo crate.

 @param [&inout] on : "The value to show and flip on click"
*>
fn Response Ui.toggle(&self, bool* on) => toggle_ui(self, on);
