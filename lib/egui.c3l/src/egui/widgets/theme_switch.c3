<*
 A small ☀ / 🌙 button that switches the whole app between the light and dark theme
 (egui/src/widgets/mod.rs: `global_theme_preference_switch`, `Theme::small_toggle_button`).

   egui::global_theme_preference_switch(ui);
*>
module egui;

<*
 Show a small button to switch to/from dark/light mode (globally).
 This does not allow switching back to following the system theme, which is why
 `global_theme_preference_buttons` is preferred.

 Shows a frameless ☀ (in dark mode) or 🌙 (in light mode) button; clicking it switches the
 context to `visuals::light()` / `visuals::dark()`. Returns the button's response.
 Rust: `egui::widgets::global_theme_preference_switch`.
*>
fn Response global_theme_preference_switch(Ui* ui)
{
	bool dark = ui.ctx.style.visuals.dark_mode;
	Response r = button::new(dark ? "☀" : "🌙").frame(false).ui(ui)
		.on_hover_text(dark ? "Switch to light mode" : "Switch to dark mode");
	if (r.clicked())
	{
		ui.ctx.set_visuals(dark ? visuals::light() : visuals::dark());
		ui.ctx.request_repaint();
	}
	return r;
}
