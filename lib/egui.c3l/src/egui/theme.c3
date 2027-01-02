<*
 Dark or light theme, and the user's preference between them (egui/src/memory/theme.rs).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* Dark or Light theme. Rust: `egui::Theme`. *>
enum Theme : char
{
	<* Dark mode: light text on a dark background. *>
	DARK,
	<* Light mode: dark text on a light background. *>
	LIGHT,
}

<* Default visuals for this theme. Rust: `Theme::default_visuals`. *>
fn Visuals Theme.default_visuals(self) => self == DARK ? visuals::dark() : visuals::light();

<* Default style for this theme: the default style with this theme's visuals. Rust: `Theme::default_style`. *>
fn Style Theme.default_style(self)
{
	Style s = style::default_();
	s.visuals = self.default_visuals();
	return s;
}

<* A lowercase name, "dark" or "light". *>
fn String Theme.name(self) => self == DARK ? "dark" : "light";

<*
 Show a small toggle button for light and dark mode; returns the theme the user picked (`NO_THEME_CHANGE` if none).
 This is not the best design as it doesn't allow switching back to "follow system".
 Rust: `Theme::small_toggle_button` (crate-private there).
 @return? NO_THEME_CHANGE
*>
fn Theme? Theme.small_toggle_button(self, Ui* ui)
{
	if (self == DARK)
	{
		if (ui.add(&&button::new("☀").frame(false)).on_hover_text("Switch to light mode").clicked()) return LIGHT;
	}
	else
	{
		if (ui.add(&&button::new("🌙").frame(false)).on_hover_text("Switch to dark mode").clicked()) return DARK;
	}
	return NO_THEME_CHANGE~;
}

<* Returned by `Theme.small_toggle_button` when the button was not clicked (Rust: `None`). *>
excuse NO_THEME_CHANGE;

<* The user's theme preference. Rust: `egui::ThemePreference` (default: `SYSTEM`). *>
enum ThemePreference : char
{
	<* Dark mode: light text on a dark background (always). *>
	DARK,
	<* Light mode: dark text on a light background (always). *>
	LIGHT,
	<* Follow the system's theme preference. *>
	SYSTEM,
}

<* A short icon representing this preference. Rust: `ThemePreference::icon`. *>
fn String ThemePreference.icon(self)
{
	switch (self)
	{
		case DARK: return "🌙";
		case LIGHT: return "☀";
		case SYSTEM: return "💻";
	}
}

<* A short name for this preference, e.g. "dark". Rust: `ThemePreference::name`. *>
fn String ThemePreference.name(self)
{
	switch (self)
	{
		case DARK: return "dark";
		case LIGHT: return "light";
		case SYSTEM: return "system";
	}
}

<*
 Show a row of buttons for picking between dark mode, light mode and following the system theme.
 The button of the current preference is highlighted. Each button is an icon (see `icon`) with a tooltip
 explaining it. See also `global_theme_preference_buttons`, which does the same for the theme of the whole
 `Context`. Rust: `ThemePreference::buttons`.
*>
fn void ThemePreference.buttons(&self, Ui* ui)
{
	ui.horizontal(fn (Ui* ui, void* user) {
		ThemePreference* pref = user;
		ui.spacing().item_spacing.x = 2.0f;
		ui.selectable_value(pref, ThemePreference.SYSTEM, ThemePreference.SYSTEM.icon())
			.on_hover_ui(&system_hover_ui);
		ui.selectable_value(pref, ThemePreference.DARK, ThemePreference.DARK.icon())
			.on_hover_text("Use the dark mode theme");
		ui.selectable_value(pref, ThemePreference.LIGHT, ThemePreference.LIGHT.icon())
			.on_hover_text("Use the light mode theme");
	}, self);
}

<* Deprecated name of `buttons`. Rust: `ThemePreference::radio_buttons`. *>
fn void ThemePreference.radio_buttons(&self, Ui* ui) => self.buttons(ui);

<* Tooltip of the "follow the system" button. *>
fn void system_hover_ui(Ui* ui, void* user) @private
{
	ui.label("Follow the system theme preference.");
	ui.add_space(4.0f);
	Theme? system = ui.ctx.system_theme();
	if (try system)
	{
		ui.label(ui.ctx.format("The current system theme is: %s", system.name()));
	}
	else
	{
		ui.label("The system theme is unknown.");
	}
}

<* Constructors of `Theme` (Rust: `Theme::...`). *>
module egui::theme;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* `DARK` if `dark_mode`, else `LIGHT`. Rust: `Theme::from_dark_mode`. *>
fn Theme from_dark_mode(bool dark_mode) => dark_mode ? Theme.DARK : Theme.LIGHT;

<* Constructors of `ThemePreference` (Rust: `ThemePreference::...`). *>
module egui::theme_preference;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* The preference for exactly this theme. Rust: `impl From<Theme> for ThemePreference`. *>
fn ThemePreference from_theme(Theme theme) => theme == DARK ? ThemePreference.DARK : ThemePreference.LIGHT;

<* The default preference: follow the system. Rust: `ThemePreference::default`. *>
fn ThemePreference default_() => ThemePreference.SYSTEM;
