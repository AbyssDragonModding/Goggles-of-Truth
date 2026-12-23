<*
 Context: the root of all egui state (egui/src/context.rs).

 Lifetime: one Context per app, created with `Context.init()` and released with `Context.free()`.
 Each frame:
     mem::@pool()  (or any @pool scope)
     {
         ctx.begin_pass(&raw_input);      // frame data is allocated with tmem
         ... build the UI ...
         FullOutput out = ctx.end_pass();
         ClippedPrimitiveList prims = ctx.tessellate(out.shapes.array_view(), out.pixels_per_point);
         ... render prims, apply out.textures_delta and out.platform_output ...
     };
 or simply `ctx.run(&raw_input, fn (Context* ctx, void* user) { ... }, user)`.

 Viewports: `RawInput.viewport_id` says which viewport (native window) a pass is for. The Context keeps the
 state of the current viewport in its own fields (input, graphics, widgets, pass state, output, per-viewport
 memory, ...) and the state of every other viewport in a heap allocated `ViewportState`; the two are swapped when
 the current viewport changes. A pass of an immediate viewport runs nested inside its parent's pass (see
 `Context.show_viewport_immediate`); when it ends, the parent's state is back exactly as it was.
 Outside a pass the current viewport is the root (as in Rust, where `viewport_id()` is ROOT then).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse;

<* Returned when there is no pointer position (Rust returns `None`). *>
excuse NO_POINTER;

<* A frame's UI code, run by `Context.run`; a Rust closure taking `&Context`. *>
alias ContextFn = fn void(Context* ctx, void* user);
<* The contents of a container or layout: a Rust closure `|ui| { ... }` with its captures behind `user`. *>
alias UiFn = fn void(Ui* ui, void* user);

<*
 Used to store each widget's Id, Rect and Sense each frame.

 Used to check which widget gets input when a user clicks somewhere.
 A widget registered this frame is used next frame for hit testing.
*>
struct WidgetRect
{
	<*
	 The globally unique widget id.

	 For interactive widgets, this better be globally unique.
	 If not there will be weird bugs,
	 and also a big red warning text on the screen in debug builds
	 (see `Options.warn_on_id_clash`).

	 You can ensure globally unique ids using `Ui.push_id`.

	 For the WidgetRect of a Ui this is the unique id of that Ui.
	*>
	Id id;
	<* What layer the widget is on. *>
	LayerId layer_id;
	<* The full widget rectangle, in local layer coordinates. *>
	Rect rect;
	<*
	 Where the widget is, in local layer coordinates.

	 This is after clipping with the parent ui clip rect.
	*>
	Rect interact_rect;
	<*
	 How the widget responds to interaction.

	 Note: if `enabled` is `false`, then
	 the widget _effectively_ doesn't sense anything,
	 but can still have the same `Sense`.
	 This is because the sense informs the styling of the widget,
	 but we don't want to change the style when a widget is disabled
	 (that is handled by the `Painter` directly).
	*>
	Sense sense;
	<* Is the widget enabled? Disabled widgets are not interacted with. *>
	bool enabled;
	<*
	 The unique id of the parent Ui that hosts this widget (set by `Ui.interact`).

	 Used by debug checks to distinguish true id-instability from
	 cascading id shifts caused by a parent Ui's auto-id changing.
	*>
	Id parent_id;
	<*
	 Is the widget invisible? The inverse of Rust's `WidgetRect::visible` (so that a zeroed `WidgetRect` is visible);
	 see `WidgetRect.visible`.

	 Invisible widgets (see `Ui.is_visible`) are not exposed to accessibility.
	*>
	bool invisible;
}

<*
 Is the widget visible? Rust: `WidgetRect::visible`.

 Invisible widgets (see `Ui.is_visible`) are not exposed to accessibility.
*>
fn bool WidgetRect.visible(&self) => !self.invisible;

<* What the pointer is over, computed at the start of the frame from last frame's widgets. *>
struct HitInfo
{
	LayerId layer; // top-most layer under the pointer
	Id top;            // the top-most widget under the pointer
	Id click;          // the top-most click-sensing widget
	Id drag;           // the top-most drag-sensing widget
	bool drag_senses_click; // the drag widget also senses clicks
	bool click_above_drag;   // the click widget was registered after (is on top of) the drag widget
	<*
	 The layers whose widgets were hit tested, back-to-front: `layer` and its sublayers (see `Context.set_sublayer`),
	 e.g. the transformed layer of a `Scene` on top of the panel it is in.
	*>
	LayerId[MAX_HIT_LAYERS] layers;
	usz num_layers; // used entries of `layers`
	<* The result of `hit_test::hit_test` (frame allocated). Rust: `ViewportState::hits`. *>
	WidgetHits widget_hits;
	<*
	 The widgets that are hovered: the click and drag widgets and the non-interactive widgets on top of them that
	 contain the pointer (frame allocated). Rust: `InteractionSnapshot::hovered`.
	*>
	Id[] hovered;
	<* All widgets that contain the pointer, plus the click and drag widgets (frame allocated). Rust: `InteractionSnapshot::contains_pointer`. *>
	Id[] contains_pointer;
}

<* Is `id` hovered (see `HitInfo.hovered`)? *>
fn bool HitInfo.is_hovered(&self, Id id)
{
	foreach (h : self.hovered) if (h == id) return true;
	return false;
}

<* Does `id` contain the pointer (see `HitInfo.contains_pointer`)? *>
fn bool HitInfo.is_under_pointer(&self, Id id)
{
	foreach (h : self.contains_pointer) if (h == id) return true;
	return false;
}

<* How many layers (the one under the pointer and its sublayers) the hit test considers. *>
const usz MAX_HIT_LAYERS = 16;

<* Was `layer` hit tested this pass (is it the layer under the pointer, or one of its sublayers)? *>
fn bool HitInfo.has_layer(&self, LayerId layer)
{
	foreach (l : self.layers[:self.num_layers]) if (l.eq(layer)) return true;
	return false;
}

<* Add `layer` and then (above it) its interactable sublayers of last pass, recursively. *>
fn void HitInfo.add_layer_and_sublayers(&self, LayerId layer, Areas* areas)
{
	if (self.has_layer(layer) || self.num_layers == MAX_HIT_LAYERS) return;
	self.layers[self.num_layers++] = layer;
	foreach (pair : areas.sublayers_last_pass)
	{
		if (!pair[0].eq(layer) || !pair[1].allow_interaction()) continue;
		AreaState* st = areas.get(pair[1].id);
		if (st && !st.interactable) continue; // click-through area
		self.add_layer_and_sublayers(pair[1], areas);
	}
}

<*
 Your handle to egui: create it once, keep it between frames.

 This is the first thing you need when working with egui.
 Contains the `InputState`, `Memory`, `PlatformOutput`, and more.

 Rust's Context is cheap to clone and locks its data internally; in this port you pass a `Context*`
 around and there is no locking.

 `Ui` has many of the same accessor functions, and the same applies there.
*>
struct Context
{
	Style style; // look of the GUI
	Fonts fonts_; // loaded fonts; use `fonts()`
	bool has_fonts; // is `fonts_` set up
	bool has_new_font_definitions; // is `new_font_definitions` queued (Rust: `Memory::new_font_definitions`)
	FontDefinitions new_font_definitions; // queued by `set_fonts`, applied at the start of the next pass
	List{FontInsert} add_fonts; // queued by `add_font` (Rust: `Memory::add_fonts`)
	InputState input_; // input of the current frame; use `input()`
	Memory memory_; // state kept between frames; use `memory()`
	TextureManager tex_manager_; // textures; use `tex_manager()`
	List{BytesLoader} bytes_loaders; // see `add_bytes_loader`
	List{ImageLoader} image_loaders; // see `add_image_loader`
	List{TextureLoader} texture_loaders; // see `add_texture_loader`
	HashMap{String, CachedImage} image_cache; // loaded image sources by uri (the cache of `DefaultTextureLoader`)
	DefaultBytesLoader include_; // see `include_bytes`
	ulong frame_nr; // number of finished passes of the current viewport (Rust: `cumulative_pass_nr`)
	bool in_pass; // between `begin_pass` and `end_pass`
	Allocator frame_alloc; // allocator of per-frame data

	// Per-frame state:
	GraphicLayers graphics_; // shapes per layer; see `graphics` / `graphics_mut`
	WidgetRects widgets_prev; // last frame's widgets, used for hit testing
	WidgetRects widgets_cur; // this frame's widgets
	PassState pass_state_; // the rest of the per-pass state (see pass_state.c3)
	HitInfo hits; // what the pointer is over
	PlatformOutput output_; // platform output; use `output()`
	Rect available_rect;      // what is left for the CentralPanel after side/top panels
	Rect used_by_panels;
	Id tooltip_id;            // widget showing a tooltip this frame
	sz tooltip_count;

	// Added for the Context API port (options.c3, animation.c3, plugin.c3, drag_and_drop.c3, ...):
	Theme style_theme; // the theme whose style `style` is (see options.c3)
	float native_ppp; // native pixels per point last given by the integration (0 = unknown)
	float new_zoom_factor; // zoom factor to apply at the next pass (0 = none)
	float applied_zoom; // zoom factor applied to the input of the current pass
	AnimationManager animation_manager; // see `animate_bool` / `animate_value_with_time`
	Plugins plugins; // see `add_plugin`
	DragAndDrop* dnd; // the built-in drag-and-drop plugin (owned by `plugins`)
	OperatingSystem os_; // see `os()`
	RepaintState repaint; // the repaint callbacks (the per-viewport repaint state is in `ViewportState.repaint`)
	IdSet highlighted_this_pass; // see `highlight_widget`
	IdSet highlighted_next_pass; // widgets to highlight next pass
	Ui root_ui_; // see `root_ui` (valid while `has_root_ui`)
	bool has_root_ui; // was the root Ui created this pass
	bool embed_viewports_; // see `embed_viewports`
	ImmediateViewportRendererCallback immediate_viewport_renderer; // see `set_immediate_viewport_renderer`
	void* immediate_viewport_renderer_user;
	<* All viewports (the root first), heap allocated. Rust: `ContextImpl.viewports` / `viewport_parents`. *>
	List{ViewportState*} viewports;
	<* The viewports of the running (possibly nested) passes, outermost first. Rust: `ContextImpl.viewport_stack`. *>
	List{ViewportStackEntry} viewport_stack;
	<* The current viewport, whose per-pass state is in the fields above (see `ViewportState`). *>
	ViewportState* vp;
	sz max_texture_side_; // the latest `RawInput.max_texture_side` of any viewport (0 = none yet), for the font atlas
	bool debug_on_hover_; // see `debug_on_hover`
	Rect content_rect_; // see `content_rect`
	Themes themes; // style providers of the widget styles (see themes.c3)
	StyleEngine* style_engine_; // the styling framework (styling/style_ui.c3); null until a stylesheet is installed
	bool accesskit_enabled_; // see `enable_accesskit` (widget infos are kept for an accessibility tree, e.g. egui_kittest)
	<* Owns everything the context keeps between frames (see `init`); per-pass data uses `frame_alloc`. *>
	Allocator allocator;
	<* Output commands sent between passes (owned copies in `allocator`), delivered by the next pass. *>
	List{OutputCommand} pending_commands;
}

<* A running pass: its viewport and what to restore when it ends. *>
struct ViewportStackEntry
{
	ViewportIdPair ids; // the viewport of the pass and its parent
	Allocator prev_frame_alloc; // the frame allocator of the enclosing pass
	bool prev_in_pass; // was a pass running when this one began
}

<*
 Initialize the context with egui's default fonts (embedded, see font_definitions::default_()). Everything the
 context keeps between frames (memory, fonts, textures, plugins, viewports, ...) is allocated with `allocator`;
 release it with `free()`. Rust: `Context::default`.
*>
fn void Context.init(&self, Allocator allocator = mem)
{
	*self = { .style = style::default_(), .applied_zoom = 1.0f, .embed_viewports_ = true, .allocator = allocator };
	self.viewports.init(allocator);
	self.viewport_stack.init(allocator);
	self.vp = viewport_state::new(viewport_id_pair::ROOT, allocator);
	self.viewports.push(self.vp);
	self.input_.init();
	self.memory_.init(allocator);
	self.os_ = operating_system::from_target_os();
	self.load_style();
	self.animation_manager.init(allocator);
	self.plugins.init(allocator);
	self.themes.init(allocator);
	self.highlighted_this_pass.init(allocator);
	self.highlighted_next_pass.init(allocator);
	label_selection_state::register(self); // Rust: `Context::default` adds the `LabelSelectionState` plugin
	self.dnd = self.add_builtin_plugins();
	DefaultStyle default_style;
	default_style.register(self);
	self.tex_manager_.init(allocator);
	self.bytes_loaders.init(allocator);
	self.image_loaders.init(allocator);
	self.texture_loaders.init(allocator);
	self.image_cache.init(allocator);
	self.widgets_prev.init(allocator);
	self.widgets_cur.init(allocator);
	self.add_fonts.init(allocator);
	self.include_.allocator = allocator;
	self.pending_commands.init(allocator, 0);
	self.set_fonts(font_definitions::default_(allocator));
}

<*
 Tell egui which fonts to use.

 The default egui fonts only support latin and cyrillic alphabets,
 but you can call this to install additional fonts that support e.g. korean characters.

 The new fonts will become active at the start of the next pass,
 or right away if no text has been laid out yet this pass.
 This will overwrite the existing fonts.

 These fonts will be used before any system fallback.
 The context takes ownership of the definitions.

 @param defs : "the new font definitions"
*>
fn void Context.set_fonts(&self, FontDefinitions defs)
{
	// NOTE: this comparison is expensive since it checks TTF data for equality
	if (self.has_fonts && self.fonts_.definitions().eq(&defs))
	{
		defs.free();
		return;
	}
	if (self.has_new_font_definitions) self.new_font_definitions.free();
	self.new_font_definitions = defs;
	self.has_new_font_definitions = true;
	self.apply_font_changes_now_if_unused();
}

<*
 Apply queued font changes right away if no text has been laid out yet this pass.

 Nothing is laid out with the old fonts, so there is nothing to keep consistent,
 and text later in this pass already gets the new fonts, providers and rasterizers.
 Without this, an app that sets up its fonts during its first pass
 (e.g. from inside an `egui_kittest` harness, which has no earlier hook)
 would lay out that whole pass with the fonts it started with, or with none.
 Rust: `Context::apply_font_changes_now_if_unused`.
*>
fn void Context.apply_font_changes_now_if_unused(&self) @private
{
	// C3: `fonts()` hands out the fonts directly, so they are created right away when there are none yet
	// (Rust: lazily, by `fonts_or_create`).
	if (!self.has_fonts || !self.fonts_.used_since_begin_pass(self.viewport_key())) self.update_fonts_mut();
}

<* Apply queued font changes, and load fonts unless already loaded. Rust: `ContextImpl::update_fonts_mut`. *>
fn void Context.update_fonts_mut(&self) @private
{
	self.apply_font_changes();
	self.fonts_.begin_pass(self.text_options(), self.viewport_key());
	self.fonts_.pixels_per_point = self.input_.pixels_per_point; // used by the frame-allocated layout calls
}

<*
 Apply the font changes queued by `Context.set_fonts` and `Context.add_font`.

 The `Fonts` are recreated if anything changed (keeping their font providers, glyph rasterizers and
 missing-glyph policy). Rust: `ContextImpl::apply_font_changes`.
*>
fn void Context.apply_font_changes(&self) @private
{
	if (self.has_fonts && !self.has_new_font_definitions && self.add_fonts.is_empty()) return;
	FontDefinitions defs;
	if (self.has_new_font_definitions)
	{
		// New font definition loaded, so we need to reload all fonts.
		defs = self.new_font_definitions;
		self.has_new_font_definitions = false;
	}
	else
	{
		defs = self.has_fonts ? self.fonts_.definitions().clone() : font_definitions::default_();
	}
	foreach (&font : self.add_fonts)
	{
		defs.font_data.insert(font.name, font.data.clone());
		foreach (f : font.families)
		{
			switch (f.priority)
			{
				case HIGHEST: defs.families.insert_font(f.family, 0, font.name);
				case LOWEST: defs.families.push_font(f.family, font.name);
			}
		}
		font.free();
	}
	self.add_fonts.clear();

	Fonts new_fonts = fonts::new(self.text_options(), defs);
	if (self.has_fonts)
	{
		new_fonts.set_font_providers(self.fonts_.font_providers.array_view());
		new_fonts.set_glyph_rasterizers(self.fonts_.glyph_rasterizers.array_view());
		self.fonts_.glyph_rasterizers.clear(); // now owned by `new_fonts`: the old Fonts must not drop them
		new_fonts.set_missing_glyph_policy(self.fonts_.missing_glyph_policy());
		self.fonts_.free();
	}
	self.fonts_ = new_fonts;
	self.fonts_.pixels_per_point = self.input_.pixels_per_point;
	self.has_fonts = true;
}

<* The TextOptions for the fonts: the defaults with the backend's max texture side. *>
fn TextOptions Context.text_options(&self)
{
	TextOptions options = epaint::TEXT_OPTIONS_DEFAULT;
	// The latest value of any viewport, so that viewports whose integration doesn't tell share one atlas.
	sz max_texture_side = self.max_texture_side_ > 0 ? self.max_texture_side_ : self.input_.max_texture_side;
	if (max_texture_side >= 1024) options.max_texture_side = max_texture_side;
	return options;
}

<* Release everything the context owns. *>
fn void Context.free(&self)
{
	if (self.has_fonts) self.fonts_.free();
	if (self.has_new_font_definitions) self.new_font_definitions.free();
	foreach (&font : self.add_fonts) font.free();
	self.add_fonts.free();
	self.input_.free();
	self.memory_.free();
	self.tex_manager_.free_all();
	foreach (l : self.bytes_loaders) if (&l.forget_all) l.forget_all();
	foreach (l : self.image_loaders) if (&l.forget_all) l.forget_all();
	self.bytes_loaders.free();
	self.image_loaders.free();
	self.texture_loaders.free();
	self.image_cache.free();
	self.include_.free();
	self.themes.free();
	self.free_style_engine();
	self.widgets_prev.free();
	self.widgets_cur.free();
	self.animation_manager.free();
	self.plugins.free();
	self.highlighted_this_pass.free();
	self.highlighted_next_pass.free();
	foreach (s : self.viewports) s.destroy(); // the current viewport's ViewportState holds a spare set of per-pass data
	self.viewports.free();
	self.viewport_stack.free();
	foreach (&cmd : self.pending_commands) cmd.free(self.allocator);
	self.pending_commands.free();
}

// ---------------------------------------------------------------------------
// Viewport state switching

<* Exchange the per-pass fields of the Context with those of `s` (see `ViewportState`). *>
fn void Context.swap_viewport_data(&self, ViewportState* s) @private
{
	@swap(self.input_, s.input_);
	@swap(self.frame_nr, s.frame_nr);
	@swap(self.graphics_, s.graphics_);
	@swap(self.widgets_prev, s.widgets_prev);
	@swap(self.widgets_cur, s.widgets_cur);
	@swap(self.pass_state_, s.pass_state_);
	@swap(self.hits, s.hits);
	@swap(self.output_, s.output_);
	@swap(self.available_rect, s.available_rect);
	@swap(self.used_by_panels, s.used_by_panels);
	@swap(self.tooltip_id, s.tooltip_id);
	@swap(self.tooltip_count, s.tooltip_count);
	@swap(self.native_ppp, s.native_ppp);
	@swap(self.applied_zoom, s.applied_zoom);
	@swap(self.highlighted_this_pass, s.highlighted_this_pass);
	@swap(self.highlighted_next_pass, s.highlighted_next_pass);
	@swap(self.root_ui_, s.root_ui_);
	@swap(self.has_root_ui, s.has_root_ui);
	self.memory_.swap_viewport(&s.memory);
}

<*
 Make `s` the current viewport: store the per-pass state of the current one in its ViewportState and load that
 of `s` into the Context (Rust: `viewport_stack` + `Memory::set_viewport_id`).
*>
fn void Context.set_current_viewport(&self, ViewportState* s) @private
{
	if (s == self.vp) return;
	self.swap_viewport_data(self.vp); // the current viewport's data goes home, the Context gets its spare set
	self.swap_viewport_data(s); // the spare set goes to `s`, the Context gets the data of `s`
	self.vp = s;
}

<* The key of the current viewport's galley cache in the `Fonts`. *>
fn ViewportKey Context.viewport_key(&self) @private => epaint::viewport_key::new((ulong)self.vp.ids.this);

<* The state of viewport `id`, or null if there is no such viewport. *>
fn ViewportState* Context.find_viewport(&self, ViewportId id) @private
{
	foreach (s : self.viewports) if (s.ids.this == id) return s;
	return null;
}

<*
 The state of viewport `id`, created (as a child of the current viewport) if missing, as Rust's
 `viewports.entry(id).or_default()`. A viewport that is not shown is dropped at the end of its parent's pass.

 For the current viewport, the per-pass fields of the ViewportState are a spare set: the current values are in
 the Context (`input()`, `memory()`, ...). Rust: `Context::viewport_for` (which reads the `ViewportState`).
*>
fn ViewportState* Context.viewport_state_for(&self, ViewportId id)
{
	ViewportState* found = self.find_viewport(id);
	if (found) return found;
	ViewportState* s = viewport_state::new({ id, id == viewport_id::ROOT ? viewport_id::ROOT : self.viewport_id() });
	self.viewports.push(s);
	return s;
}

<*
 The state of the current viewport (Rust: `Context::viewport`, which reads the `ViewportState`; `Context.viewport`
 here returns the window info).

 Its per-pass fields are a spare set: the current values are in the Context (`input()`, `memory()`, ...).
*>
fn ViewportState* Context.viewport_state(&self) => self.vp;

<* The input state of `s` (in the Context if `s` is the current viewport). *>
fn InputState* Context.input_of(&self, ViewportState* s) @private => s == self.vp ? &self.input_ : &s.input_;

<* The number of completed passes of `s` (in the Context if `s` is the current viewport). *>
fn ulong Context.pass_nr_of(&self, ViewportState* s) @private => s == self.vp ? self.frame_nr : s.frame_nr;

<*
 Start the repaint bookkeeping of a pass: we are repainting now, so wait for the next request, unless an immediate
 repaint is still outstanding (each immediate request results in two repaints). Rust: `begin_pass_repaint_logic`.
*>
fn void Context.begin_pass_repaint_logic(&self, ViewportState* s) @private
{
	ViewportRepaintInfo* repaint = &s.repaint;
	repaint.prev_pass_paint_delay = repaint.repaint_delay;
	if (repaint.outstanding == 0)
	{
		repaint.repaint_delay = double::inf;
		return;
	}
	repaint.repaint_delay = 0;
	repaint.outstanding--;
	if (self.repaint.callback) self.repaint.callback({ s.ids.this, 0, self.pass_nr_of(s) }, self.repaint.callback_user);
}

<* Is viewport `id` running a pass (it, or a viewport nested in it, is between begin_pass and end_pass)? *>
fn bool Context.is_viewport_in_pass(&self, ViewportId id) @private
{
	foreach (e : self.viewport_stack) if (e.ids.this == id) return true;
	return false;
}

<*
 Rust's viewport bookkeeping of `end_pass`: drop the children of the ended viewport that were not shown during
 its pass (and reset `used` of the others), then the viewports whose parent is gone, recursively.
 The root and viewports with a running pass are never removed.
*>
fn void Context.remove_unused_viewports(&self, ViewportId ended) @private
{
	for (sz i = self.viewports.len(); i > 0; i--)
	{
		ViewportState* s = self.viewports[i - 1];
		if (s.ids.this == viewport_id::ROOT || s.ids.parent != ended || self.is_viewport_in_pass(s.ids.this)) continue;
		if (s.used)
		{
			s.used = false; // reset so we can check again next pass
			continue;
		}
		s.destroy(); // it was never used this pass
		self.viewports.remove_at(i - 1);
	}
	bool removed = true;
	while (removed)
	{
		removed = false;
		for (sz i = self.viewports.len(); i > 0; i--)
		{
			ViewportState* s = self.viewports[i - 1];
			if (s.ids.this == viewport_id::ROOT || self.is_viewport_in_pass(s.ids.this)) continue;
			if (self.find_viewport(s.ids.parent)) continue;
			s.destroy(); // the parent is gone
			self.viewports.remove_at(i - 1);
			removed = true;
		}
	}
}


// ---------------------------------------------------------------------------
// Accessors (Rust reads these through closures, `ctx.input(|i| ..)`; here they return pointers)

<* A closure over the input state, with its captures behind `user` (Rust: `FnOnce(&mut InputState)`). *>
alias InputFn = fn void(InputState* input, void* user);
<* A closure over the memory, with its captures behind `user` (Rust: `FnOnce(&mut Memory)`). *>
alias MemoryFn = fn void(Memory* memory, void* user);
<* A closure over the platform output, with its captures behind `user` (Rust: `FnOnce(&mut PlatformOutput)`). *>
alias OutputFn = fn void(PlatformOutput* output, void* user);

<* Access the `InputState`: the input of the current frame. Rust: `Context::input`. *>
fn InputState* Context.input(&self) @inline => &self.input_;
<* State kept between frames: focus, popups, window positions, widget state. Rust: `Context::memory`. *>
fn Memory* Context.memory(&self) @inline => &self.memory_;
<* What egui wants the platform to do this frame (cursor, clipboard, urls). Rust: `Context::output`. *>
fn PlatformOutput* Context.output(&self) @inline => &self.output_;
<*
 Access the loaded `Fonts`. Rust: `Context::fonts`.

 The fonts are created from the font definitions by `init` and `set_fonts`, and use the `pixels_per_point`
 that egui knows so far.
*>
fn Fonts* Context.fonts(&self) @inline => &self.fonts_;
<*
 Low-level texture manager. Rust: `Context::tex_manager`.

 In general it is easier to use `Context.load_texture` and `TextureHandle`.
 You can show stats about the allocated textures using `Context.texture_ui`.
*>
fn TextureManager* Context.tex_manager(&self) @inline => &self.tex_manager_;
<* Change the input of this frame. Rust: `Context::input_mut`. *>
fn void Context.input_mut(&self, InputFn writer, void* user = null) => writer(&self.input_, user);
<* Change the memory. Rust: `Context::memory_mut`. *>
fn void Context.memory_mut(&self, MemoryFn writer, void* user = null) => writer(&self.memory_, user);
<* Change the platform output of this frame. Rust: `Context::output_mut`. *>
fn void Context.output_mut(&self, OutputFn writer, void* user = null) => writer(&self.output_, user);

// ---------------------------------------------------------------------------
// Frame lifecycle

<*
 Start a frame. Everything produced during the frame is allocated with `allocator`,
 which must stay valid until the output has been rendered (normally tmem inside @pool).

 The pass is for the viewport `raw.viewport_id`. It may be begun inside the pass of another viewport (an
 immediate viewport, see `Context.show_viewport_immediate`); `end_pass` then resumes the enclosing pass.
*>
fn void Context.begin_pass(&self, RawInput* raw, Allocator allocator = tmem) => self.begin_pass_impl(allocator, raw, false, 0);

<* `begin_pass`; `in_run`: called by `run`, which has completed `completed_passes` passes of this frame. *>
fn void Context.begin_pass_impl(&self, Allocator allocator, RawInput* raw, bool in_run, usz completed_passes) @private
{
	// Rust `ContextImpl::begin_pass`: the viewport and its parent go on the viewport stack.
	ViewportId viewport_id = raw.viewport_id;
	ViewportState* state = self.find_viewport(viewport_id);
	ViewportId parent_id = viewport_id::ROOT;
	if (viewport_id != viewport_id::ROOT)
	{
		if (raw.viewport.has_parent)
		{
			parent_id = raw.viewport.parent;
		}
		else if (state)
		{
			parent_id = state.ids.parent;
		}
	}
	ViewportIdPair ids = { viewport_id, parent_id };
	if (!state)
	{
		state = viewport_state::new(ids);
		self.viewports.push(state);
	}
	state.ids = ids;
	self.viewport_stack.push({ ids, self.frame_alloc, self.in_pass });
	self.set_current_viewport(state);

	self.frame_alloc = allocator;
	self.in_pass = true;
	if (raw.max_texture_side > 0) self.max_texture_side_ = raw.max_texture_side;
	// Rust keeps the viewport commands until the outermost `end_pass` takes them, so commands sent before this
	// pass (from `output_hook` or between frames) and from `input_hook` below are delivered.
	// Likewise the repaint requests and platform output of `input_hook` belong to this pass.
	// Repaint bookkeeping (Rust: `begin_pass_repaint_logic`).
	ViewportRepaintInfo* repaint = &state.repaint;
	repaint.in_run = in_run;
	repaint.num_completed_passes = in_run ? completed_passes : 0; // the integration drives single passes
	List{RepaintCause} prev = repaint.prev_causes;
	repaint.prev_causes = repaint.causes;
	repaint.causes = prev;
	repaint.causes.clear();
	self.output_ = { .num_completed_passes = repaint.num_completed_passes };
	// Deliver the commands sent between passes (Rust keeps them in the platform output until the next pass).
	foreach (&cmd : self.pending_commands)
	{
		self.send_cmd(*cmd); // copies into the frame allocator
		cmd.free(self.allocator);
	}
	self.pending_commands.clear();
	self.begin_pass_repaint_logic(state);
	self.plugins.on_input(self, raw);
	raw = self.apply_zoom(allocator, raw);
	state.store_info(raw.viewport);
	self.memory_.begin_pass(raw);
	InputOptions input_options = self.memory_.options.input_options;
	if (self.os_ == MAC && input_options.ctrl_click_is_secondary_on_mac) self.input_.pointer.ctrl_click_to_secondary(raw.events.array_view());
	self.input_.options = input_options;
	self.input_.begin_pass(allocator, raw);
	self.sync_style(); // the system theme may have changed
	// Highlights requested last pass apply now.
	IdSet h = self.highlighted_this_pass;
	self.highlighted_this_pass = self.highlighted_next_pass;
	self.highlighted_next_pass = h;
	self.highlighted_next_pass.clear();
	self.has_root_ui = false;
	self.update_fonts_mut(); // applies the font changes queued last pass
	// The input may want a repaint, e.g. to show a context menu after a long touch.
	if (try delay = self.input_.wants_repaint_after()) self.request_repaint_after(delay);

	// Widgets registered last frame become the hit-test targets.
	WidgetRects tmp = self.widgets_prev;
	self.widgets_prev = self.widgets_cur;
	self.widgets_cur = tmp;
	self.widgets_cur.clear();
	self.compute_hits();

	InteractionState* ia = &self.memory_.interaction;
	PointerState* p = &self.input_.pointer;
	ia.prev_dragged_id = ia.dragged_id;
	if (p.primary_pressed())
	{
		ia.potential_click_id = self.hits.click;
		ia.potential_drag_id = self.hits.drag;
		ia.drag_needs_no_click = !self.hits.drag.is_null() && !self.hits.drag_senses_click && !self.hits.click_above_drag;
		ia.dragged_id = ID_NULL;
		// Clicking a window brings it to the front.
		if (self.hits.layer.order == MIDDLE) self.memory_.areas.move_to_top(self.hits.layer);
	}
	if (p.secondary_pressed()) ia.secondary_click_id = self.hits.click;
	for (int i = 1; i < NUM_POINTER_BUTTONS; i++) // every button but PRIMARY
	{
		PointerButton b = PointerButton::from_ordinal(i);
		if (p.button_pressed(b)) ia.button_click_id[b.ordinal] = self.hits.click;
	}
	ia.clicked_id = p.primary_released() && p.clicked && !p.has_moved_too_much_for_a_click ? ia.potential_click_id : ID_NULL;
	if (!ia.potential_drag_id.is_null() && p.primary_down() && ia.dragged_id.is_null())
	{
		// A widget sensing both clicks and drags waits until the drag is decided, unless the pointer has left it: a
		// click has to be released on the widget, so there is nothing left to wait for (Rust: `interaction::interact`;
		// the hit test may pick a thin handle within `interact_radius` while the pointer is outside it).
		bool could_still_be_clicked = true;
		if (try w = self.widgets_prev.get(ia.potential_drag_id))
		{
			bool pointer_inside = false;
			foreach (&c : self.hits.widget_hits.contains_pointer) if (c.id == w.id) pointer_inside = true;
			could_still_be_clicked = !w.sense.senses_click() || pointer_inside || self.hits.click == w.id;
		}
		if (ia.drag_needs_no_click || p.is_decidedly_dragging(self.input_.time) || !could_still_be_clicked) ia.dragged_id = ia.potential_drag_id;
	}
	if (!p.primary_down()) ia.dragged_id = ID_NULL;
	// We implement "press-and-hold for context menu" on touch screens here (Rust: `interaction::interact`).
	ia.long_touched_id = ID_NULL;
	if (self.input_.is_long_touch() && !ia.potential_click_id.is_null() && self.widgets_prev.contains(ia.potential_click_id))
	{
		ia.dragged_id = ID_NULL;
		ia.long_touched_id = ia.potential_click_id;
		ia.potential_click_id = ID_NULL;
		ia.potential_drag_id = ID_NULL;
	}

	self.graphics_.init(allocator);
	self.pass_state_.begin_pass(allocator);
	self.accesskit_begin_pass();
	self.available_rect = self.input_.screen_rect;
	self.used_by_panels = rect::NOTHING;
	self.tooltip_id = ID_NULL;
	self.tooltip_count = 0;
	self.memory_.focus_given_this_frame = false;
	self.memory_.open_popup_this_frame = ID_NULL;

	// Plugins (Rust runs these in `run_pass` with the root Ui; here every integration's begin_pass gets them).
	self.root_ui(fn (Ui* ui, void* u) { ui.ctx.plugins.on_begin_pass(ui); });
}

<*
 Find what is under the pointer, using last frame's widgets (Rust: `Context::begin_pass` running
 `hit_test::hit_test` and the hover part of `interaction::interact`).

 All interactable layers with widgets are tested in paint order, and the closest widgets within
 `Style.interaction.interact_radius` of the pointer get the click and the drag (see `hit_test::hit_test`). The
 widget rects are in their layer's coordinates, so the pointer is transformed into each layer (see
 `Context.set_transform_layer`). `hits.layer` is the area under the pointer (for window focus and
 `is_pointer_over_area`).
*>
fn void Context.compute_hits(&self)
{
	self.hits = { .layer = layer_id::background() };
	Pos2? pos = self.input_.pointer.interact_pos();
	if (catch pos) return;
	Allocator allocator = self.frame_alloc;
	self.hits.layer = self.memory_.layer_id_at(pos, self.style.interaction.resize_grab_radius_side);
	self.hits.add_layer_and_sublayers(self.hits.layer, &self.memory_.areas);

	// Areas that are not interactable are click-through: skip them in the hit test. Back-to-front.
	List{LayerId} layers;
	layers.init(allocator);
	foreach (layer : self.widgets_prev.layer_ids(allocator))
	{
		if (!self.memory_.areas.is_interactable(layer)) continue;
		sz i = layers.len();
		while (i > 0 && self.memory_.areas.compare_order(layers[i - 1], layer) > 0) i--;
		layers.insert_at(i, layer);
	}
	WidgetHits wh = hit_test::hit_test(&self.widgets_prev, layers.array_view(), &self.memory_.to_global, pos,
		self.style.interaction.interact_radius, allocator);
	self.hits.widget_hits = wh;

	// The top-most widget that contains the pointer.
	if (wh.contains_pointer.len) self.hits.top = wh.contains_pointer[^1].id;
	sz click_order = 0;
	sz drag_order = 0;
	foreach (i, &w : wh.close)
	{
		if (wh.has_click && w.id == wh.click.id) click_order = i;
		if (wh.has_drag && w.id == wh.drag.id) drag_order = i;
	}
	if (wh.has_click) self.hits.click = wh.click.id;
	if (wh.has_drag)
	{
		self.hits.drag = wh.drag.id;
		self.hits.drag_senses_click = wh.drag.sense.click;
	}
	// A separate click widget on top of a drag-only widget (e.g. a button on a scroll area): the drag waits.
	self.hits.click_above_drag = wh.has_click && wh.has_drag && wh.click.id != wh.drag.id && click_order > drag_order;

	// contains_pointer: all widgets containing the pointer, plus the click and drag widgets.
	List{Id} contains;
	contains.init(allocator);
	foreach (&w : wh.contains_pointer) contains.push(w.id);
	if (wh.has_click) contains.push(wh.click.id);
	if (wh.has_drag) contains.push(wh.drag.id);
	self.hits.contains_pointer = contains.array_view();

	// hovered: the click and drag widgets, and the non-interactive widgets on top of the top-most interactive one
	// (e.g. a label in a draggable window, so that it can show a tooltip).
	sz top_interactive_order = math::max(click_order, drag_order);
	List{Id} hovered;
	hovered.init(allocator);
	if (wh.has_click) hovered.push(wh.click.id);
	if (wh.has_drag && (!wh.has_click || wh.drag.id != wh.click.id)) hovered.push(wh.drag.id);
	foreach (&w : wh.contains_pointer)
	{
		if (w.sense.senses_click() || w.sense.senses_drag()) continue; // only `click` and `drag` are hovered
		sz order = 0;
		foreach (i, &c : wh.close) if (c.id == w.id) order = i;
		if (top_interactive_order <= order) hovered.push(w.id);
	}
	self.hits.hovered = hovered.array_view();
}

<*
 A position in global (screen) coordinates in the coordinates of `layer`: the inverse of its
 `Context.set_transform_layer` transform, if any, applied to `pos`.
*>
fn Pos2 Context.layer_pos_from_global(&self, LayerId layer, Pos2 pos)
{
	if (try to_global = self.memory_.to_global.get(layer)) return to_global.inverse() * pos;
	return pos;
}

<*
 Finish the frame and get what to paint and what to do (copy text, change cursor, ...).
 @require self.in_pass : "end_pass without begin_pass"
*>
fn FullOutput Context.end_pass(&self)
{
	self.root_ui(fn (Ui* ui, void* u) { ui.ctx.plugins.on_end_pass(ui); });
	if (self.memory_.options.zoom_with_keyboard) gui_zoom::zoom_with_keyboard(self);
	Allocator allocator = self.frame_alloc;
	InteractionState* ia = &self.memory_.interaction;
	PointerState* p = &self.input_.pointer;

	// Clicking somewhere else surrenders keyboard focus.
	if (p.primary_pressed() && !self.memory_.focus_given_this_frame
	    && ia.potential_click_id != self.memory_.focus_id && ia.potential_drag_id != self.memory_.focus_id)
	{
		self.memory_.focus_id = ID_NULL;
	}
	if (!p.any_down())
	{
		ia.potential_click_id = ID_NULL;
		ia.potential_drag_id = ID_NULL;
		ia.secondary_click_id = ID_NULL;
		ia.button_click_id = {};
	}
	// Close popups when clicking outside of them (the popup itself clears this when clicked inside).
	self.memory_.end_pass(self.widgets_cur.list.array_view());
	self.memory_.focus_id_last_frame = self.memory_.focus_id;
	self.memory_.areas.end_pass(self.frame_nr);
	self.store_style();
	// After the areas' end of pass (their paint order) and before the layer transforms are applied to the graphics:
	self.output_.embedded_views = embedded_view_outputs(allocator, self.pass_state_.embedded_views.array_view(),
		&self.memory_, &self.widgets_cur, &self.graphics_, self.input_.pixels_per_point);
	// Layer transforms (Rust: applied to the graphics at the end of the pass).
	self.memory_.to_global.@each(; LayerId layer, TSTransform t) { self.transform_layer_shapes(layer, t); };

	ViewportState* ended = self.vp;
	ViewportId ended_id = ended.ids.this;
	// C3: the pointer events must outlive this pass's frame allocator, for `input_for` from other viewports.
	self.input_.keep_pass_events(self.allocator);
	if (!ia.dragged_id.is_null()) ended.repaint.repaint_delay = 0;
	if (self.input_.unprocessed_scroll_delta.length_sq() > 0.01f) ended.repaint.repaint_delay = 0;

	FullOutput out;
	out.textures_delta.init(allocator);
	if (self.has_fonts)
	{
		if (try d = self.fonts_.font_image_delta(allocator)) out.textures_delta.push(epaint::TEXTURE_DEFAULT, d);
	}
	TexturesDelta user = self.tex_manager_.take_delta(allocator);
	out.textures_delta.append(&user);
	if (self.style.debug.warn_if_rect_changes_id)
	{
		warn_if_rect_changes_id(self.layer_shapes(layer_id::debug()), &self.widgets_prev, &self.widgets_cur,
			self.pass_state_.widget_id_change_warning_exclusions.array_view());
	}
	self.paint_multipass_warning();
	out.shapes = self.collect_shapes(allocator);
	self.accesskit_end_pass(&self.output_);
	out.platform_output = self.output_;
	// Moved out: the output's lists live in this pass's frame allocator, so nothing may append to them any more.
	self.output_ = { .num_completed_passes = self.output_.num_completed_passes };
	if (self.memory_.should_interrupt_ime() && out.platform_output.has_ime) out.platform_output.ime.should_interrupt_composition = true;
	out.platform_output.num_completed_passes = 1; // the sum is formed by `run`
	out.pixels_per_point = self.input_.pixels_per_point;
	self.frame_nr++;
	ended.repaint.num_completed_passes++;
	id_source::end_pass(); // forget the debug sources of ids not seen recently

	// The viewports (Rust `ContextImpl::end_pass`).
	self.remove_unused_viewports(ended_id);
	// If we are an immediate viewport, this will resume the previous viewport.
	ViewportStackEntry stack_top = self.viewport_stack.pop()!!;
	// The last viewport is not necessarily the root viewport, just the top _immediate_ viewport.
	bool is_last = self.viewport_stack.len() == 0;
	out.viewport_outputs.init(allocator);
	foreach (s : self.viewports)
	{
		ViewportOutput vo = { .parent = s.ids.parent, .class = s.class, .builder = s.builder, .repaint_delay = s.repaint.repaint_delay };
		vo.builder.title = s.builder.title.len ? s.builder.title.copy(allocator) : (String){};
		vo.builder.app_id = s.builder.app_id.len ? s.builder.app_id.copy(allocator) : (String){};
		if (s.class == DEFERRED && s.viewport_ui_cb)
		{
			vo.viewport_ui_cb = &deferred_viewport_ui;
			vo.viewport_ui_user = s;
		}
		if (is_last)
		{
			// Let the primary immediate viewport handle the commands of its children too.
			// This can make things easier for the backend, as otherwise we may get commands
			// that affect a viewport while its egui logic is running.
			vo.commands = s.take_commands(allocator);
		}
		else
		{
			vo.commands.init(allocator);
		}
		out.viewport_outputs.set(s.ids.this, vo);
	}
	out.viewport_output = out.viewport_outputs.get(ended_id)!!;
	List{ViewportCommand} own_commands; // a list of its own, so that appending to one doesn't touch the other
	own_commands.init(allocator);
	foreach (c : out.viewport_output.commands) own_commands.push(c);
	out.viewport_output.commands = own_commands;

	if (is_last && self.has_fonts)
	{
		// Forget the text layouts of dead viewports.
		self.fonts_.retain_galley_caches(fn bool(ViewportKey key, void* ctx) => ((Context*)ctx).find_viewport((ViewportId)key.value) != null, self);
	}
	self.in_pass = stack_top.prev_in_pass;
	if (!is_last)
	{
		self.frame_alloc = stack_top.prev_frame_alloc;
		self.set_current_viewport(self.find_viewport(self.viewport_stack[^1].ids.this));
	}
	else
	{
		self.set_current_viewport(self.viewports[0]); // outside a pass the root is current, as in Rust
	}
	self.plugins.on_output(self, &out);
	return out;
}

<*
 Paint a warning when `request_discard` was called `DebugOptions.consecutive_multipass_warning_cutoff` frames in a
 row. Rust: part of `Context::debug_painting`.
*>
fn void Context.paint_multipass_warning(&self) @private
{
	usz num_multipass_in_row = self.vp.repaint.num_multipass_in_row;
	DebugOptions* debug = &self.style.debug;
	if (!debug.has_consecutive_multipass_warning_cutoff || num_multipass_in_row < debug.consecutive_multipass_warning_cutoff) return;
	// If you see this message, it means we've been paying the cost of multi-pass for multiple frames in a row.
	// This is likely a bug. `request_discard` should only be called in rare situations, when some layout changes.
	DString warning;
	warning.init(self.frame_alloc);
	warning.appendf("egui PERF WARNING: request_discard has been called %d frames in a row", num_multipass_in_row);
	foreach (reason : self.output_.request_discard_reasons) warning.appendf("\n  %s:%d %s", reason.file, reason.line, reason.reason);
	self.debug_painter().debug_text({ 0, 0 }, emath::LEFT_TOP, color32::RED, warning.str_view());
}

<* All shapes of all layers, in paint order (background, windows bottom-to-top, popups, tooltips). *>
fn ClippedShapeList Context.collect_shapes(&self, Allocator allocator)
	=> self.graphics_.drain(allocator, &self.memory_.areas);

<*
 Convenience: begin_pass, run the closure, end_pass; more passes if `request_discard` asks for them (at most
 `Options.max_passes`), with their outputs merged (Rust: `Context::run_dyn` and `FullOutput::append`).
 Works for any viewport (`raw.viewport_id`), also nested inside another viewport's pass.
*>
fn FullOutput Context.run(&self, RawInput* raw, ContextFn run_ui, void* user = null, Allocator allocator = tmem)
{
	ViewportId viewport_id = raw.viewport_id;
	FullOutput output;
	RawInput* input = raw;
	RawInput empty;
	usz passes = 0;
	while (true)
	{
		self.begin_pass_impl(allocator, input, true, passes);
		run_ui(self, user);
		bool discard = self.output_.requested_discard();
		FullOutput pass_out = self.end_pass();
		passes++;
		if (passes == 1)
		{
			output = pass_out;
		}
		else
		{
			// Merge: keep all texture changes, the latest shapes and output (Rust: `FullOutput::append`).
			output.platform_output.request_discard_reasons.clear(); // fulfilled by this pass
			output.append(&pass_out);
		}
		if (!discard || passes >= self.memory_.options.max_passes) break;
		// The events were handled by the discarded pass: the next pass gets the same state without them.
		empty = *raw;
		empty.events.init(allocator);
		input = &empty;
	}
	ViewportState* s = self.find_viewport(viewport_id);
	if (s)
	{
		s.repaint.in_run = false;
		if (1 < passes)
		{
			s.repaint.num_multipass_in_row++;
		}
		else
		{
			s.repaint.num_multipass_in_row = 0;
		}
		s.repaint.cumulative_frame_nr++;
	}
	return output;
}

<*
 Tessellate the given shapes into triangle meshes for the backend (allocated with the frame allocator).

 `pixels_per_point` is used for feathering (anti-aliasing).
 For this you can use `FullOutput.pixels_per_point`, `Context.pixels_per_point`,
 or whatever is appropriate for your viewport.

 @param shapes : "the shapes of a FullOutput"
 @param pixels_per_point : "the pixel density, used for feathering"
*>
fn ClippedPrimitiveList Context.tessellate(&self, ClippedShape[] shapes, float pixels_per_point)
{
	sz[<2>] tex_size = self.has_fonts ? self.fonts_.font_image_resolution() : { 1, 1 };
	PreparedDisc[] prepared_discs = self.has_fonts ? self.fonts_.texture_atlas().prepared_discs(self.frame_alloc) : {};
	Tessellator tessellator = tessellator::new(self.frame_alloc, pixels_per_point, self.memory_.options.tessellation_options, tex_size, prepared_discs);
	return tessellator.tessellate_shapes(shapes);
}

// ---------------------------------------------------------------------------
// Painting

<* The shape list of a layer, created on first use. *>
fn ClippedShapeList* Context.layer_shapes(&self, LayerId layer) => &self.graphics_.entry(layer).list;

<* Get a full-screen painter for a new or existing layer (clipped to the screen). *>
fn Painter Context.layer_painter(&self, LayerId layer) => { self, layer, self.input_.screen_rect, 1.0f, false };
<* Paint on top of _everything_ else (even on top of tooltips and popups). *>
fn Painter Context.debug_painter(&self) => self.layer_painter(layer_id::debug());

// ---------------------------------------------------------------------------
// Interaction

<*
 Register a widget and check how the user is interacting with it.
 This is what Ui.interact / Ui.allocate_response use under the hood.

 `visible` is false for a widget of an invisible Ui (see `Ui.is_visible`): it is then not exposed to accessibility
 (Rust: `WidgetRect::visible`). A focused, enabled, click-sensing widget is clicked by Space or Enter.
*>
fn Response Context.interact(&self, Rect clip_rect, LayerId layer_id, Id id, Rect rect, Sense sense, bool enabled, bool visible = true)
{
	Rect interact_rect = rect.intersect(clip_rect);
	WidgetRect* w = self.widgets_cur.insert(layer_id, { id, layer_id, rect, interact_rect, sense, enabled, ID_NULL, !visible });
	Response r = { .ctx = self, .layer_id = layer_id, .id = id, .rect = rect, .interact_rect = interact_rect, .sense = sense, .enabled = enabled, .invisible_ = w.invisible };
	self.accesskit_create_widget(&r, clip_rect);

	PointerState* p = &self.input_.pointer;
	InteractionState* ia = &self.memory_.interaction;
	// The widget rects are in the coordinates of their layer: so is the pointer here (Rust: `hit_test`).
	Pos2? pointer = p.latest_pos();
	if (try pos = pointer) pointer = self.layer_pos_from_global(layer_id, pos);
	// Rust: `InteractionSnapshot::contains_pointer`, from the hit test of last pass's widgets.
	bool pointer_in = self.hits.is_under_pointer(id);
	r.contains_pointer_ = pointer_in;
	r.highlighted_ = self.highlighted_this_pass.contains(id);
	if (pointer_in && self.hits.top == id && env::COMPILER_SAFE_MODE) self.plugins.on_widget_under_pointer(self, w);
	// Rust `create_widget`: a widget that is not (or no longer, e.g. it was disabled) interested in focus is no focus
	// candidate, and loses the focus. (Judged on the merged registrations of this pass, so registering the same id
	// again with a hover sense does not drop the focus.)
	bool interested_in_focus = w.enabled && w.sense.focusable && self.memory_.allows_interaction(layer_id);
	if (!interested_in_focus) self.memory_.ignore_focus(id);
	if (!enabled) return r;
	if (sense.focusable) self.memory_.interested_in_focus(id, layer_id);
	// Space/Enter works like a primary click for e.g. a focused button (Rust: `Flags::FAKE_PRIMARY_CLICKED`).
	r.fake_primary_clicked_ = sense.click && self.memory_.has_focus(id)
		&& (self.input_.key_pressed(SPACE) || self.input_.key_pressed(ENTER));
	if (sense.click && self.input_.has_accesskit_action_request(id, CLICK)) r.fake_primary_clicked_ = true;

	// Press-and-hold on a touch screen: a secondary click (Rust: `Response::long_touched`).
	r.long_touched_ = sense.click && ia.long_touched_id == id;
	bool someone_dragged = !ia.dragged_id.is_null();
	if (someone_dragged)
	{
		r.hovered_ = ia.dragged_id == id;
	}
	else if (!ia.long_touched_id.is_null())
	{
		r.hovered_ = ia.long_touched_id == id; // only the long-touched widget is hovered
	}
	else
	{
		r.hovered_ = self.hits.is_hovered(id); // Rust: `InteractionSnapshot::hovered`
	}

	if (sense.click && ia.potential_click_id == id)
	{
		r.is_pointer_button_down_on_ = p.primary_down();
		if (p.primary_released() && p.clicked && !self.input_.pointer.has_moved_too_much_for_a_click)
		{
			r.clicked_[PointerButton.PRIMARY.ordinal] = true;
			r.double_clicked_ = p.double_clicked;
			r.triple_clicked_ = p.triple_clicked;
		}
	}
	// Every other button clicks too (Rust: `Response::clicked_by`, e.g. `middle_clicked`).
	for (int i = 1; i < NUM_POINTER_BUTTONS; i++) // every button but PRIMARY
	{
		PointerButton b = PointerButton::from_ordinal(i);
		if (sense.click && ia.button_click_id[b.ordinal] == id && p.button_clicked(b)) r.clicked_[b.ordinal] = true;
	}
	if (sense.drag && ia.potential_drag_id == id)
	{
		r.is_pointer_button_down_on_ = r.is_pointer_button_down_on_ || p.primary_down();
	}
	r.dragged_ = sense.drag && ia.dragged_id == id;
	r.drag_started_ = r.dragged_ && ia.prev_dragged_id != id;
	r.drag_stopped_ = ia.prev_dragged_id == id && ia.dragged_id != id;
	if (r.is_pointer_button_down_on_ || r.long_touched_ || r.clicked_[0] || r.dragged_ || r.drag_stopped_)
	{
		if (try pos = pointer)
		{
			r.has_interact_pos = true;
			r.interact_pointer_pos_ = pos;
		}
	}
	if (r.dragged_ || r.is_pointer_button_down_on_) self.vp.repaint.repaint_delay = 0;
	return r;
}

<* Is the pointer over a window or popup (so the app shouldn't react to it)? *>
fn bool Context.is_pointer_over_area(&self) => self.input_.pointer.has_pointer() && self.hits.layer.order != BACKGROUND;
<* Is egui using the pointer (dragging something)? *>
fn bool Context.is_using_pointer(&self) => !self.memory_.interaction.dragged_id.is_null();
<* Is egui interested in the pointer this frame? *>
fn bool Context.wants_pointer_input(&self) => self.is_using_pointer() || self.is_pointer_over_area();
<* Is egui interested in keyboard input, i.e. does a widget have focus? *>
fn bool Context.wants_keyboard_input(&self) => !self.memory_.focus_id.is_null();

// ---------------------------------------------------------------------------
// Misc API

<* The allocator of the current frame's data. *>
fn Allocator Context.frame_allocator(&self) => self.frame_alloc;


<*
 Send a command to the current viewport. Rust: `Context::send_viewport_cmd`.

 This lets you affect the current viewport, e.g. resizing the window.
 The commands are handed out in `FullOutput.viewport_outputs` when the outermost pass ends; outside a pass
 (e.g. from `Plugin.output_hook`) they are kept for the next pass, as in Rust.
*>
fn void Context.send_viewport_cmd(&self, ViewportCommand cmd) => self.send_viewport_cmd_to(self.viewport_id(), cmd);

<*
 Allocate a texture.

 This is for advanced users.
 Most users should use `Ui.image` or `Context.try_load_texture` instead.

 In order to display an image you must convert it to a texture using this function.
 The function will hand over the image data to the egui backend, which will
 upload it to the GPU.

 Make sure to only call this ONCE for each image, i.e. NOT in your main GUI code.
 The call is NOT immediate safe.

 The given name can be useful for later debugging, and will be visible if you call `Context.texture_ui`.
 The returned handle's id can be painted with `Painter.image` / `Ui.image`.

 For how to load an image, see `ImageData` and `ColorImage`.

 @param name : "a name for debugging"
 @param image : "the pixels"
 @param options : "filtering and wrapping of the texture"
*>
fn TextureHandle Context.load_texture(&self, String name, ColorImage image, TextureOptions options = epaint::TEXTURE_LINEAR)
{
	return texture_handle::new(&self.tex_manager_, self.tex_manager_.alloc(name, image_data::color(image), options));
}

<* Free a texture made with `load_texture` (Rust frees it when the handle is dropped). *>
fn void Context.free_texture(&self, TextureHandle handle) => self.tex_manager_.free(handle.id);


<* Lay out text with the context's fonts, wrapped at `wrap_width` (frame allocated). *>
fn Galley* Context.layout(&self, String text, FontId font_id, Color32 color, float wrap_width)
{
	self.mark_fonts_used();
	return self.fonts_.layout(self.frame_alloc, text, font_id, color, wrap_width);
}
<* Lay out text without wrapping (frame allocated). *>
fn Galley* Context.layout_no_wrap(&self, String text, FontId font_id, Color32 color)
{
	self.mark_fonts_used();
	return self.fonts_.layout_no_wrap(self.frame_alloc, text, font_id, color);
}
<* Lay out a `LayoutJob` (frame allocated). *>
fn Galley* Context.layout_job(&self, LayoutJob job)
{
	self.mark_fonts_used();
	return self.fonts_.layout_job(self.frame_alloc, job);
}

<*
 Text is laid out with the current fonts: font changes now wait for the next pass
 (see `Context.set_fonts`; Rust marks this in `FontsView::layout_job`).
*>
fn void Context.mark_fonts_used(&self) @private
{
	self.fonts_.pixels_per_point = self.input_.pixels_per_point;
	self.fonts_.viewport_cache(self.viewport_key()).used_since_begin_pass = true;
}

<* Format text into the frame allocator: `ctx.format("Count: %d", n)`. Rust: `format!`. *>
macro String Context.format(&self, String fmt, ...) => string::format(self.frame_alloc, fmt, ...$vaarg);
