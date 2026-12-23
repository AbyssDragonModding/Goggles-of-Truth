<*
 Options: global settings of a Context, kept in its Memory (egui/src/memory/mod.rs `Options`), and the
 Context API for styles, themes and zoom (egui/src/context.rs).

 The active style: Rust keeps two styles (`Options.dark_style` / `light_style`) and resolves the active one on
 every access. This port keeps the active one in `Context.style` (read directly by widgets and containers, so
 it must stay a plain field) and mirrors it into the Options slot of its theme. Change styles through the
 Context API below (`set_theme`, `global_style_mut`, `set_style_of`, `options_mut`, ...), or by writing
 `ctx.style` directly (which changes the style of the active theme); `Context.options()` reads are up to date.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* A closure changing a style, with its captures behind `user` (Rust: `FnOnce(&mut Style)`). *>
alias StyleFn = fn void(Style* style, void* user);
<* A closure over the options, with its captures behind `user` (Rust: `FnOnce(&mut Options)`). *>
alias OptionsFn = fn void(Options* options, void* user);
<* A closure over the tessellation options (Rust: `FnOnce(&mut TessellationOptions)`). *>
alias TessellationOptionsFn = fn void(TessellationOptions* options, void* user);

<*
 Some global options that you can read and write. Rust: `egui::Options`.

 See also `DebugOptions`.
*>
struct Options
{
	<* The default style for new `Ui`s in dark mode (`Context.style` while dark mode is active). *>
	Style dark_style;
	<* The default style for new `Ui`s in light mode. *>
	Style light_style;
	<*
	 Preference for selection between dark and light `Context.global_style`
	 as the active style used by all subsequent windows, panels, etc.

	 Default: `ThemePreference.SYSTEM`.
	*>
	ThemePreference theme_preference;
	<*
	 Which theme to use in case `theme_preference` is `ThemePreference.SYSTEM`
	 and egui fails to detect the system theme.

	 Default: `Theme.DARK`.
	*>
	Theme fallback_theme;
	<* Is `system_theme_` known. *>
	bool has_system_theme;
	<*
	 The current system theme, used to choose between
	 dark and light style in case `theme_preference` is `ThemePreference.SYSTEM`.
	 Set by the integration each pass; read it with `Context.system_theme`.
	*>
	Theme system_theme_;
	<*
	 If `true`, egui will keep the native window theme in sync with
	 `theme_preference` by sending a set-theme `ViewportCommand`
	 to the root viewport whenever the preference changes.

	 This makes the native window decorations (title bar, borders, ...) match the
	 theme selected inside egui.

	 Set this to `false` if you want to manage the native window theme yourself.

	 This is `true` by default.
	*>
	bool sync_window_theme;
	<*
	 Global zoom factor of the UI.

	 This is used to calculate the `pixels_per_point`
	 for the UI as `pixels_per_point = zoom_factor * native_pixels_per_point`.

	 The default is 1.0. Increase it to make all UI elements larger.

	 You should call `Context.set_zoom_factor`
	 instead of modifying this directly!
	*>
	float zoom_factor;
	<*
	 If `true`, egui will change the scale of the ui (`Context.zoom_factor`) when the user
	 presses Cmd+Plus, Cmd+Minus or Cmd+0, just like in a browser.

	 This is `true` by default.

	 On the web backend of Rust's `eframe` this is set to false by default,
	 so that the zoom shortcuts are handled exclusively by the browser.
	 You can still zoom egui independently by calling `Context.set_zoom_factor`,
	 which will be applied on top of the browser's global zoom.
	*>
	bool zoom_with_keyboard;
	<* Controls the tessellator. *>
	TessellationOptions tessellation_options;
	<*
	 If any widget moves or changes id, repaint everything.

	 It is recommended you keep this OFF, as it may
	 lead to endless repaints for an unknown reason. See
	 (https://github.com/rerun-io/rerun/issues/5018).
	*>
	bool repaint_on_widget_change;
	<*
	 Maximum number of passes to run in one frame.

	 Set to `1` for pure single-pass immediate mode.
	 Set to something larger than `1` to allow multi-pass when needed.

	 Default is `2`. This means sometimes a frame will cost twice as much,
	 but usually only rarely (e.g. when showing a new panel for the first time).

	 egui will usually only ever run one pass, even if `max_passes` is large.

	 If this is `1`, `Context.request_discard` will be ignored.

	 Multi-pass is supported by `Context.run_ui`.

	 See `Context.request_discard` for more.
	*>
	usz max_passes;
	<*
	 This is a signal to any backend that we want the `PlatformOutput.events` read out loud.

	 The only change to egui is that labels can be focused by pressing tab.

	 Screen readers are an experimental feature of egui, and not supported on all platforms.
	 Rust's `eframe` only supports it on web.
	*>
	bool screen_reader;
	<*
	 Check reusing of `Id`s, and show a visual warning on screen when one is found.

	 By default this is `true` in debug builds.
	*>
	bool warn_on_id_clash;
	<*
	 If `true`, egui will discard the loaded image data after
	 the texture is loaded onto the GPU to reduce memory usage.

	 In modern GPU rendering, the texture data is not required after the texture is loaded.

	 This is beneficial when using a large number or resolution of images and there is no need to
	 retain the image data, potentially saving a significant amount of memory.

	 The drawback is that it becomes impossible to serialize the loaded images or render in non-GPU systems.

	 Default is `false`.
	*>
	bool reduce_texture_memory;
	<* Options related to input (copied into `InputState.options` at the start of each pass). Rust: `Options::input_options`. *>
	InputOptions input_options;
}

<* Pick the theme from the preference (and the system theme). Rust: `Options::theme` (crate-private there). *>
fn Theme Options.theme(&self)
{
	switch (self.theme_preference)
	{
		case DARK: return DARK;
		case LIGHT: return LIGHT;
		case SYSTEM: return self.has_system_theme ? self.system_theme_ : self.fallback_theme;
	}
}

<* The style of a theme. *>
fn Style* Options.style_of(&self, Theme theme) => theme == DARK ? &self.dark_style : &self.light_style;
<* The style of the active theme. Rust: `Options::style`. *>
fn Style* Options.style(&self) => self.style_of(self.theme());
<* The style of the active theme, to change. Rust: `Options::style_mut`. *>
fn Style* Options.style_mut(&self) => self.style();

<* Take the per-pass values from the integration's input (the system theme). Rust: `Options::begin_pass`. *>
fn void Options.begin_pass(&self, RawInput* new_raw_input)
{
	switch (new_raw_input.system_theme)
	{
		case DARK:
			self.has_system_theme = true;
			self.system_theme_ = DARK;
		case LIGHT:
			self.has_system_theme = true;
			self.system_theme_ = LIGHT;
		default:
			self.has_system_theme = false;
	}
}

<* Show the options (theme, zoom, passes, ...). Rust: `Options::ui`. *>
fn void Options.ui(&self, Ui* ui)
{
	ui.collapsing("⚙ Options", fn (Ui* ui, void* user) {
		Options* o = user;
		ui.horizontal(fn (Ui* ui, void* user) {
			Options* o = user;
			ui.label("Max passes:");
			int passes = (int)o.max_passes;
			DragValue dv = drag_value::new(&passes).range(1, 10);
			ui.add(&dv);
			o.max_passes = (usz)passes;
		}, o);
		ui.horizontal(fn (Ui* ui, void* user) {
			Options* o = user;
			ui.label("Theme:");
			o.theme_preference.buttons(ui);
		}, o);
		ui.checkbox(&o.sync_window_theme, "Sync window theme");
		ui.checkbox(&o.zoom_with_keyboard, "Zoom with keyboard (Cmd +, Cmd -, Cmd 0)");
		ui.checkbox(&o.repaint_on_widget_change, "Repaint if any widget moves");
		ui.checkbox(&o.warn_on_id_clash, "Warn if two widgets have the same Id");
		ui.checkbox(&o.reduce_texture_memory, "Reduce texture memory");
	}, self);
	ui.collapsing("✒ Painting", fn (Ui* ui, void* user) {
		Options* o = user;
		ui.checkbox(&o.tessellation_options.feathering, "Feathering (anti-alias)");
		ui.checkbox(&o.tessellation_options.coarse_tessellation_culling, "Do coarse culling in the tessellator");
		ui.checkbox(&o.tessellation_options.prerasterized_discs, "Speed up filled circles with pre-rasterization");
		ui.checkbox(&o.tessellation_options.round_text_to_pixels, "Align text positions to the physical pixel grid");
		ui.checkbox(&o.tessellation_options.debug_paint_clip_rects, "Paint clip rectangles");
		ui.checkbox(&o.tessellation_options.debug_paint_text_rects, "Paint text bounds");
		ui.checkbox(&o.tessellation_options.debug_ignore_clip_rects, "Ignore clip rectangles");
	}, self);
	ui.collapsing("🖱 Input", fn (Ui* ui, void* user) => ((Options*)user).input_options.ui(ui), self);
}

<* Constructors of `Options` (Rust: `Options::...`). *>
module egui::options;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* The default options: default dark and light styles, follow the system theme, zoom 1. Rust: `Options::default`. *>
fn Options default_()
{
	return {
		.dark_style = Theme.DARK.default_style(),
		.light_style = Theme.LIGHT.default_style(),
		.theme_preference = SYSTEM,
		.fallback_theme = DARK,
		.sync_window_theme = true,
		.zoom_factor = 1.0f,
		.zoom_with_keyboard = true,
		.tessellation_options = epaint::TESSELLATION_OPTIONS_DEFAULT,
		.max_passes = 2,
		.warn_on_id_clash = env::COMPILER_SAFE_MODE,
		.input_options = input_options::default_(),
	};
}

// ---------------------------------------------------------------------------
// Context: options, styles, themes, zoom

module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* Write the active style (`Context.style`) back into the Options slot of its theme. *>
fn void Context.store_style(&self)
{
	*self.memory_.options.style_of(self.style_theme) = self.style;
}

<* Make `Context.style` the style of the theme the options pick now. *>
fn void Context.load_style(&self)
{
	self.style_theme = self.memory_.options.theme();
	self.style = *self.memory_.options.style_of(self.style_theme);
}

<* If the options now pick another theme, switch `Context.style` to that theme's style (keeping edits of the old one). *>
fn void Context.sync_style(&self)
{
	if (self.memory_.options.theme() == self.style_theme) return;
	self.store_style();
	self.load_style();
}

<* The options (up to date with `Context.style`). Change them with `options_mut`. Rust: `Context::options`. *>
fn Options* Context.options(&self)
{
	self.store_style();
	return &self.memory_.options;
}

<* Change the options; the active style is reloaded afterwards. Rust: `Context::options_mut`. *>
fn void Context.options_mut(&self, OptionsFn writer, void* user = null)
{
	self.store_style();
	writer(&self.memory_.options, user);
	self.load_style();
}

<* The tessellation options. Rust: `Context::tessellation_options`. *>
fn TessellationOptions* Context.tessellation_options(&self) => &self.memory_.options.tessellation_options;
<* Change the tessellation options. Rust: `Context::tessellation_options_mut`. *>
fn void Context.tessellation_options_mut(&self, TessellationOptionsFn writer, void* user = null)
	=> writer(&self.memory_.options.tessellation_options, user);

<*
 Does the OS use dark or light mode? Used when the theme preference is `SYSTEM`. Rust: `Context::system_theme`.
 @return? NOT_FOUND : "the integration did not report a system theme"
*>
fn Theme? Context.system_theme(&self)
{
	if (!self.memory_.options.has_system_theme) return NOT_FOUND~;
	return self.memory_.options.system_theme_;
}

<* The `Theme` used to select the appropriate `Style` (dark or light) used by all subsequent popups, menus, etc. Rust: `Context::theme`. *>
fn Theme Context.theme(&self) => self.memory_.options.theme();

<*
 Choose the theme: a `ThemePreference`, or a `Theme` (which means that preference). Rust: `Context::set_theme`.
 @require $Typeof(theme_preference)::typeid == Theme::typeid || $Typeof(theme_preference)::typeid == ThemePreference::typeid
*>
macro void Context.set_theme(&self, theme_preference)
{
	self.store_style();
	$if $Typeof(theme_preference)::typeid == Theme::typeid:
		self.memory_.options.theme_preference = theme_preference::from_theme(theme_preference);
	$else
		self.memory_.options.theme_preference = theme_preference;
	$endif
	self.load_style();
}

<* The currently active style, used by all subsequent popups, menus, etc. Rust: `Context::global_style`. *>
fn Style* Context.global_style(&self) => &self.style;

<* Change the currently active style. Use `all_styles_mut` to change both. Rust: `Context::global_style_mut`. *>
fn void Context.global_style_mut(&self, StyleFn mutate_style, void* user = null)
{
	mutate_style(&self.style, user);
	self.store_style();
}

<*
 Set the currently active `Style` used by all new popups, menus, etc. Rust: `Context::set_global_style`.

 Use `Context.all_styles_mut` to mutate both dark and light mode styles.

 You can also change this using `Context.global_style_mut`.

 You can use `Ui.style_mut` to change the style of a single `Ui`.
*>
fn void Context.set_global_style(&self, Style style)
{
	self.style = style;
	self.store_style();
}

<* Replace the style of the active theme. Rust: `Context::set_style` (renamed `set_global_style`). *>
fn void Context.set_style(&self, Style style) => self.set_global_style(style);

<* Change the styles of both dark and light mode. Rust: `Context::all_styles_mut`. *>
fn void Context.all_styles_mut(&self, StyleFn mutate_style, void* user = null)
{
	self.store_style();
	mutate_style(&self.memory_.options.dark_style, user);
	mutate_style(&self.memory_.options.light_style, user);
	self.load_style();
}

<* The `Style` of a theme, used by all subsequent popups, menus, etc. Rust: `Context::style_of`. *>
fn Style Context.style_of(&self, Theme theme) => theme == self.style_theme ? self.style : *self.memory_.options.style_of(theme);

<* Change the style of a theme. Rust: `Context::style_mut_of`. *>
fn void Context.style_mut_of(&self, Theme theme, StyleFn mutate_style, void* user = null)
{
	self.store_style();
	mutate_style(self.memory_.options.style_of(theme), user);
	self.load_style();
}

<*
 Replace the `Style` of a theme, used by all new popups, menus, etc. Rust: `Context::set_style_of`.

 Use `Context.set_theme` to choose between dark and light mode.

 You can also change this using `Context.style_mut_of`.

 You can use `Ui.style_mut` to change the style of a single `Ui`.
*>
fn void Context.set_style_of(&self, Theme theme, Style style)
{
	self.store_style();
	*self.memory_.options.style_of(theme) = style;
	self.load_style();
}

<*
 Replace the `Visuals` of a theme's style, used by all subsequent popups, menus, etc. Rust: `Context::set_visuals_of`.

 You can also use `Ui.visuals_mut` to change the visuals of a single `Ui`.
*>
fn void Context.set_visuals_of(&self, Theme theme, Visuals visuals)
{
	self.store_style();
	self.memory_.options.style_of(theme).visuals = visuals;
	self.load_style();
}

<*
 Replace the `Visuals` of the active theme's style, used by all subsequent popups, menus, etc. Rust:
 `Context::set_visuals`.

 You can also use `Ui.visuals_mut` to change the visuals of a single `Ui`.
*>
fn void Context.set_visuals(&self, Visuals visuals)
{
	self.style.visuals = visuals;
	self.store_style();
}

<*
 The number of physical pixels for each logical point. Rust: `Context::pixels_per_point`.

 This is calculated as `Context.zoom_factor` * `Context.native_pixels_per_point`.
*>
fn float Context.pixels_per_point(&self) => self.input_.pixels_per_point;

<*
 Set the number of physical pixels for each logical point. Rust: `Context::set_pixels_per_point`.
 Will become active at the start of the next pass.

 This will actually translate to a call to `Context.set_zoom_factor`.
*>
fn void Context.set_pixels_per_point(&self, float pixels_per_point)
{
	if (pixels_per_point != self.pixels_per_point())
	{
		self.set_zoom_factor(pixels_per_point / (self.native_pixels_per_point() ?? 1.0f));
	}
}

<*
 The number of physical pixels for each logical point on this monitor. Rust: `Context::native_pixels_per_point`.

 This is given as input to egui by the integration and cannot be changed.

 @return? NOT_FOUND : "no pass has run yet"
*>
fn float? Context.native_pixels_per_point(&self)
{
	if (self.native_ppp <= 0.0f) return NOT_FOUND~;
	return self.native_ppp;
}

<*
 Global zoom factor of the UI. Rust: `Context::zoom_factor`.

 This is used to calculate the `pixels_per_point`
 for the UI as `pixels_per_point = zoom_factor * native_pixels_per_point`.

 The default is 1.0.
 Make larger to make everything larger.
*>
fn float Context.zoom_factor(&self) => self.memory_.options.zoom_factor;

<*
 Sets the zoom factor of the UI. Rust: `Context::set_zoom_factor`.
 Will become active at the start of the next pass.

 Note that calling this will not update `Context.zoom_factor` until the end of the pass.

 This is used to calculate the `pixels_per_point`
 for the UI as `pixels_per_point = zoom_factor * native_pixels_per_point`.

 The default is 1.0.
 Make larger to make everything larger.

 It is better to call this than modifying
 `Options.zoom_factor`.

 @require zoom_factor > 0.0f : "zoom must be positive"
*>
fn void Context.set_zoom_factor(&self, float zoom_factor)
{
	if (self.memory_.options.zoom_factor != zoom_factor)
	{
		self.new_zoom_factor = zoom_factor;
		self.request_repaint();
	}
}

<*
 Apply a pending zoom change and the zoom factor to this pass's input. The integrations of this port measure the
 window and the pointer in native points (`raw.pixels_per_point` = native pixels per point), so the input is
 scaled here by 1/zoom: `pixels_per_point = zoom_factor * native_pixels_per_point` as in Rust.
*>
fn RawInput* Context.apply_zoom(&self, Allocator allocator, RawInput* raw)
{
	// Rust applies a new zoom factor in the outermost pass only (not in a nested immediate viewport's pass).
	if (self.new_zoom_factor > 0.0f && self.viewport_stack.len() <= 1)
	{
		self.memory_.options.zoom_factor = self.new_zoom_factor;
		self.new_zoom_factor = 0.0f;
	}
	if (raw.pixels_per_point > 0.0f)
	{
		self.native_ppp = raw.pixels_per_point;
	}
	else if (raw.viewport.native_pixels_per_point > 0.0f)
	{
		self.native_ppp = raw.viewport.native_pixels_per_point;
	}
	float zoom = self.memory_.options.zoom_factor;
	float prev_zoom = self.applied_zoom > 0.0f ? self.applied_zoom : 1.0f;
	self.applied_zoom = zoom;
	if (zoom == 1.0f && prev_zoom == 1.0f && raw.pixels_per_point > 0.0f) return raw;
	RawInput* z = alloc::new(allocator, RawInput);
	*z = *raw;
	if (self.native_ppp > 0.0f) z.pixels_per_point = self.native_ppp * zoom;
	float s = 1.0f / zoom;
	if (raw.screen_rect.is_positive())
	{
		z.screen_rect = { raw.screen_rect.min * s, raw.screen_rect.max * s };
	}
	else if (prev_zoom != zoom)
	{
		// The window was not measured this pass: rescale last pass's rect (Rust does the same).
		float ratio = prev_zoom / zoom;
		z.screen_rect = { self.input_.screen_rect.min * ratio, self.input_.screen_rect.max * ratio };
	}
	if (zoom == 1.0f) return z;
	z.events.init(allocator);
	foreach (e : raw.events)
	{
		switch (e.kind)
		{
			case POINTER_MOVED: e.pos *= s;
			case POINTER_BUTTON: e.button.pos *= s;
			default: break;
		}
		z.events.push(e);
	}
	return z;
}
