<*
 Zooming the whole GUI of an app, i.e. changing `Context.zoom_factor` (egui/src/gui_zoom.rs).
*>
module egui::gui_zoom;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* Primary keyboard shortcut for zooming in (Cmd + `+`). Rust: `gui_zoom::kb_shortcuts::ZOOM_IN`. *>
const KeyboardShortcut ZOOM_IN = { modifiers::COMMAND, PLUS };
<*
 Secondary keyboard shortcut for zooming in (Cmd + `=`). On an English keyboard `+` is Shift + `=`, but it is
 annoying to have to press shift, so most browsers also allow Cmd + `=` for zooming in. We do the same.
 Rust: `gui_zoom::kb_shortcuts::ZOOM_IN_SECONDARY`.
*>
const KeyboardShortcut ZOOM_IN_SECONDARY = { modifiers::COMMAND, EQUALS };
<* Keyboard shortcut for zooming out (Cmd + `-`). Rust: `gui_zoom::kb_shortcuts::ZOOM_OUT`. *>
const KeyboardShortcut ZOOM_OUT = { modifiers::COMMAND, MINUS };
<* Keyboard shortcut for resetting the zoom (Cmd + `0`). Rust: `gui_zoom::kb_shortcuts::ZOOM_RESET`. *>
const KeyboardShortcut ZOOM_RESET = { modifiers::COMMAND, NUM0 };

<* Smallest zoom factor of `zoom_out` (Rust: private `MIN_ZOOM_FACTOR`). *>
const float MIN_ZOOM_FACTOR = 0.2f;
<* Largest zoom factor of `zoom_in` (Rust: private `MAX_ZOOM_FACTOR`). *>
const float MAX_ZOOM_FACTOR = 5.0f;

<*
 Consume a key press of `shortcut` this pass. Modifiers match logically (Rust: `Modifiers::matches_logically`):
 COMMAND is ctrl (or the Mac command key), and shift is ignored unless the shortcut needs it.
*>
fn bool consume_shortcut(InputState* input, KeyboardShortcut shortcut) @private
{
	for (sz i = 0; i < input.events.len(); i++)
	{
		Event e = input.events[i];
		if (e.kind != KEY || !e.key.pressed || e.key.key != shortcut.logical_key) continue;
		Modifiers m = e.key.modifiers;
		Modifiers want = shortcut.modifiers;
		bool command = m.command || m.ctrl || m.mac_cmd;
		if (want.command != command || want.alt != m.alt) continue;
		if (want.shift && !m.shift) continue;
		input.events.remove_at(i);
		return true;
	}
	return false;
}

<*
 Let the user zoom with Cmd+Plus, Cmd+Minus and Cmd+0, like in a browser. Called by the Context at the end of
 each pass when `Options.zoom_with_keyboard` is set. Rust: `gui_zoom::zoom_with_keyboard` (crate-private).
*>
fn void zoom_with_keyboard(Context* ctx)
{
	InputState* input = ctx.input();
	if (consume_shortcut(input, ZOOM_RESET))
	{
		ctx.set_zoom_factor(1.0f);
		return;
	}
	if (consume_shortcut(input, ZOOM_IN) || consume_shortcut(input, ZOOM_IN_SECONDARY)) zoom_in(ctx);
	if (consume_shortcut(input, ZOOM_OUT)) zoom_out(ctx);
}

<* Clamp and round a zoom factor to one decimal. *>
fn float clamp_zoom(float zoom_factor) @private
{
	zoom_factor = math::clamp(zoom_factor, MIN_ZOOM_FACTOR, MAX_ZOOM_FACTOR);
	return math::round(zoom_factor * 10.0f) / 10.0f;
}

<* Make everything larger by increasing `Context.zoom_factor` by 0.1. Rust: `gui_zoom::zoom_in`. *>
fn void zoom_in(Context* ctx) => ctx.set_zoom_factor(clamp_zoom(ctx.zoom_factor() + 0.1f));

<* Make everything smaller by decreasing `Context.zoom_factor` by 0.1. Rust: `gui_zoom::zoom_out`. *>
fn void zoom_out(Context* ctx) => ctx.set_zoom_factor(clamp_zoom(ctx.zoom_factor() - 0.1f));

<* A zoom button, with the shortcut text when keyboard zoom is on. *>
fn Button zoom_button(Context* ctx, String text, KeyboardShortcut shortcut) @private
{
	Button b = button::new(text);
	$if $defined(b.shortcut_text("")):
		if (ctx.options().zoom_with_keyboard) b = b.shortcut_text(ctx.format_shortcut(shortcut));
	$endif
	return b;
}

<* Show buttons for zooming the ui (meant for a menu, see `Ui.menu_button`). Rust: `gui_zoom::zoom_menu_buttons`. *>
fn void zoom_menu_buttons(Ui* ui)
{
	Context* ctx = ui.ctx;
	Button b = zoom_button(ctx, "Zoom In", ZOOM_IN);
	if (ui.add_enabled(ctx.zoom_factor() < MAX_ZOOM_FACTOR, &b).clicked()) zoom_in(ctx);
	b = zoom_button(ctx, "Zoom Out", ZOOM_OUT);
	if (ui.add_enabled(ctx.zoom_factor() > MIN_ZOOM_FACTOR, &b).clicked()) zoom_out(ctx);
	b = zoom_button(ctx, "Reset Zoom", ZOOM_RESET);
	if (ui.add_enabled(ctx.zoom_factor() != 1.0f, &b).clicked()) ctx.set_zoom_factor(1.0f);
}

<* The shortcuts as in Rust's `gui_zoom::kb_shortcuts` module. *>
module egui::gui_zoom::kb_shortcuts;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* Rust: `gui_zoom::kb_shortcuts::ZOOM_IN`. *>
const KeyboardShortcut ZOOM_IN = egui::gui_zoom::ZOOM_IN;
<* Rust: `gui_zoom::kb_shortcuts::ZOOM_IN_SECONDARY`. *>
const KeyboardShortcut ZOOM_IN_SECONDARY = egui::gui_zoom::ZOOM_IN_SECONDARY;
<* Rust: `gui_zoom::kb_shortcuts::ZOOM_OUT`. *>
const KeyboardShortcut ZOOM_OUT = egui::gui_zoom::ZOOM_OUT;
<* Rust: `gui_zoom::kb_shortcuts::ZOOM_RESET`. *>
const KeyboardShortcut ZOOM_RESET = egui::gui_zoom::ZOOM_RESET;
