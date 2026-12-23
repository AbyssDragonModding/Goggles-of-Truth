<*
 The debug and settings panels of the Context (Rust: `Context::settings_ui`, `inspection_ui`, `texture_ui`,
 `loaders_ui`, `memory_ui` and `style_ui`), built from the existing widgets. They show and edit the fields this
 port has; Rust's font tweak editor (`fonts_tweak_ui`) and the full `Style::ui` editor are not ported.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* Edit the global options (theme, zoom, tessellation, ...). Rust: `Context::settings_ui`. *>
fn void Context.settings_ui(&self, Ui* ui)
{
	Options options = self.memory_.options;
	options.ui(ui);
	self.memory_.options = options;
	self.load_style(); // the options may have switched the theme
}

<* What egui knows about the current pass: input, focus, pointer, interaction. Rust: `Context::inspection_ui`. *>
fn void Context.inspection_ui(&self, Ui* ui)
{
	ui.label(string::tformat("Total ui frames: %d", self.cumulative_frame_nr()));
	ui.label(string::tformat("Total ui passes: %d", self.cumulative_pass_nr()));
	ui.label(string::tformat("Is using pointer: %s", self.egui_is_using_pointer()))
		.on_hover_text("Is egui currently using the pointer actively (e.g. dragging a slider)?");
	ui.label(string::tformat("Wants pointer input: %s", self.egui_wants_pointer_input()))
		.on_hover_text("Is egui currently interested in the location of the pointer (either because it is in use, or because it is hovering over a window).");
	ui.label(string::tformat("Wants keyboard input: %s", self.egui_wants_keyboard_input()))
		.on_hover_text("Is egui currently listening for text input?");
	String focused = "";
	if (try f = self.memory_.focused()) focused = f.short_debug_format();
	ui.label(string::tformat("Keyboard focus widget: %s", focused));
	String pointer_pos = "";
	if (try pos = self.pointer_hover_pos()) pointer_pos = string::tformat("%s", pos);
	ui.label(string::tformat("Pointer pos: %s", pointer_pos));
	String top_layer = "";
	if (try pos = self.pointer_hover_pos())
	{
		if (try layer = self.layer_id_at(pos)) top_layer = layer.short_debug_format();
	}
	ui.label(string::tformat("Top layer under mouse: %s", top_layer));
	ui.label(string::tformat("There are %d text galleys in the layout cache", self.fonts_.num_galleys_in_cache()));

	ui.collapsing("🔃 Repaint Causes", fn (Ui* ui, void* user) {
		Context* ctx = ui.ctx;
		ui.label("What caused egui to repaint:");
		foreach (cause : ctx.repaint_causes()) ui.monospace(string::tformat("%s:%d %s", cause.file, cause.line, cause.reason));
	});
	ui.collapsing("📥 Input", fn (Ui* ui, void* user) => ui.ctx.input_.ui(ui));
	ui.collapsing("📊 Paint stats", fn (Ui* ui, void* user) {
		ui.label(string::tformat("%d widgets last pass, %d layers with shapes", ui.ctx.widgets_prev.len(), ui.ctx.graphics_.layers.len()));
	});
	ui.collapsing("🖼 Textures", fn (Ui* ui, void* user) => ui.ctx.texture_ui(ui));
	ui.collapsing("🖼 Image loaders", fn (Ui* ui, void* user) => ui.ctx.loaders_ui(ui));
	ui.collapsing("🔠 Font texture", fn (Ui* ui, void* user) {
		ui.label("The font atlas is texture 0 (see Textures).");
	});
	ui.collapsing("Interaction", fn (Ui* ui, void* user) => ui.ctx.snapshot_interaction().ui(ui));
}

<* The allocated textures, with a preview, size and name. Rust: `Context::texture_ui`. *>
fn void Context.texture_ui(&self, Ui* ui)
{
	TextureEntry[] textures = self.tex_manager_.allocated();
	sz bytes = 0;
	foreach (&t : textures) bytes += t.meta.resolution.x * t.meta.resolution.y * t.meta.bytes_per_pixel;
	ui.label(string::tformat("%d allocated texture(s), using %.1f MB", textures.len, (double)bytes * 1e-6));
	foreach (&t : textures)
	{
		ui.horizontal(fn (Ui* ui, void* user) {
			TextureEntry* t = user;
			Vec2 size = (Vec2){ (float)t.meta.resolution.x, (float)t.meta.resolution.y } / ui.ctx.pixels_per_point();
			if (size.x > 0.0f) size *= math::min(48.0f / size.x, 1.0f);
			if (size.y > 0.0f) size *= math::min(32.0f / size.y, 1.0f);
			ui.image(t.id, size);
			ui.monospace(string::tformat("%d x %d", t.meta.resolution.x, t.meta.resolution.y));
			ui.monospace(string::tformat("%.3f MB", (double)(t.meta.resolution.x * t.meta.resolution.y * t.meta.bytes_per_pixel) * 1e-6));
			ui.monospace(t.meta.name);
		}, t);
	}
}

<* The registered image loaders. Rust: `Context::loaders_ui`. *>
fn void Context.loaders_ui(&self, Ui* ui)
{
	ui.heading("Bytes loaders");
	ui.monospace(string::tformat("%s (%d bytes included)", DEFAULT_BYTES_LOADER_ID, self.include_.byte_size()));
	foreach (l : self.bytes_loaders) ui.monospace(l.id());
	ui.heading("Image loaders");
	foreach (l : self.image_loaders) ui.monospace(l.id());
	ui.heading("Texture loaders");
	foreach (l : self.texture_loaders) ui.monospace(l.id());
	ui.monospace(string::tformat("%s (%d cached)", DEFAULT_TEXTURE_LOADER_ID, self.image_cache.len()));
}

<* The stored widget state, areas and layers, with buttons to reset them. Rust: `Context::memory_ui`. *>
fn void Context.memory_ui(&self, Ui* ui)
{
	if (ui.button("Reset all").on_hover_text("Reset all egui state").clicked())
	{
		Options options = self.memory_.options;
		self.memory_.free();
		self.memory_.init();
		self.memory_.options = options;
	}
	ui.label(string::tformat("%d widget states stored (of which %d are serialized).", self.memory_.data.len(), self.memory_.data.count_serialized()));
	ui.horizontal(fn (Ui* ui, void* user) {
		Context* ctx = ui.ctx;
		ui.label(string::tformat("%d areas (panels, windows, popups, …)", ctx.memory_.areas.count()));
		if (ui.button("Reset").clicked()) ctx.memory_.reset_areas();
	});
	ui.indent("layers", fn (Ui* ui, void* user) {
		Context* ctx = ui.ctx;
		ui.label("Layers, ordered back to front.");
		foreach (layer_id : ctx.memory_.areas.order)
		{
			AreaState* area = ctx.memory_.areas.get(layer_id.id);
			if (!area)
			{
				ui.monospace(layer_id.short_debug_format());
				continue;
			}
			if (!ctx.memory_.areas.is_visible(layer_id)) continue;
			Rect r = rect::from_min_size(area.pivot_pos, area.size);
			Response response = ui.monospace(string::tformat("%s - %s", layer_id.short_debug_format(), r));
			if (response.hovered()) ui.ctx.debug_painter().rect_stroke(r, corner_radius::ZERO, { 1.0f, color32::RED }, OUTSIDE);
		}
	});
	ui.horizontal(fn (Ui* ui, void* user) {
		Context* ctx = ui.ctx;
		ui.label(string::tformat("%d popups open", ctx.memory_.popup_depth));
		if (ui.button("Close all").clicked()) ctx.memory_.popup_depth = 0;
	});
	ui.horizontal(fn (Ui* ui, void* user) {
		Context* ctx = ui.ctx;
		ui.label("Animations");
		if (ui.button("Reset").clicked()) ctx.clear_animations();
	});
}

<* Edit the style of a theme (the main settings: dark mode, spacing, animation). Rust: `Context::style_ui`. *>
fn void Context.style_ui(&self, Ui* ui, Theme theme)
{
	Style style = self.style_of(theme);
	ui.checkbox(&style.visuals.dark_mode, "Dark mode");
	ui.horizontal(fn (Ui* ui, void* user) {
		Style* style = user;
		ui.label("Item spacing");
		DragValue x = drag_value::new(&style.spacing.item_spacing.x).range(0, 20);
		ui.add(&x);
		DragValue y = drag_value::new(&style.spacing.item_spacing.y).range(0, 20);
		ui.add(&y);
	}, &style);
	ui.horizontal(fn (Ui* ui, void* user) {
		Style* style = user;
		ui.label("Button padding");
		DragValue x = drag_value::new(&style.spacing.button_padding.x).range(0, 20);
		ui.add(&x);
		DragValue y = drag_value::new(&style.spacing.button_padding.y).range(0, 20);
		ui.add(&y);
	}, &style);
	ui.horizontal(fn (Ui* ui, void* user) {
		Style* style = user;
		ui.label("Animation time");
		DragValue t = drag_value::new(&style.animation_time).range(0, 1).speed(0.01);
		ui.add(&t);
	}, &style);
	ui.checkbox(&style.debug.debug_on_hover, "Debug on hover");
	ui.checkbox(&style.debug.show_interactive_widgets, "Show interactive widgets");
	self.set_style_of(theme, style);
}
