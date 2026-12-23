<*
 Small public helpers of the egui crate: fonts on the Context (egui/src/context.rs), `HighlightState`
 (egui/src/highlight_state.rs), the font pickers of egui/src/introspection.rs and `warn_if_debug_build` (lib.rs).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::math @norecurse, std::io;

// ---------------------------------------------------------------------------
// Fonts

<* Called with the fonts (Rust: `FnOnce(&mut FontsView)`; the `Fonts` themselves here). *>
alias FontsFn = fn void(Fonts* fonts, void* user);

<* Read-write access to the `Fonts`, e.g. to add a glyph rasterizer. Rust: `Context::fonts_mut`. *>
fn void Context.fonts_mut(&self, FontsFn writer, void* user = null) => writer(&self.fonts_, user);

<*
 Add an additional font to egui.

 The default egui fonts only support latin and cyrillic alphabets, but you can call this to install additional
 fonts that support e.g. korean characters.

 The new font will become active at the start of the next pass,
 or right away if no text has been laid out yet this pass.
 This will keep the existing fonts.

 This font will be used before any system fallback.
 Takes over `new_font`. Rust: `Context::add_font`.
*>
fn void Context.add_font(&self, FontInsert new_font)
{
	if (self.has_fonts && self.fonts_.definitions().font_data.contains_key(new_font.name))
	{
		new_font.free(); // no need to update
		return;
	}
	self.add_fonts.push(new_font);
	self.apply_font_changes_now_if_unused();
}

<*
 Add a `FontProvider`, asked for fonts for characters that no installed font has.

 Fonts it finds are appended to the fallback chain of the requested font family. Providers are asked in the
 order they were added. It is kept by reference and must outlive the context.
 Rust: `Context::add_font_provider`.
*>
fn void Context.add_font_provider(&self, FontProvider provider)
{
	List{FontProvider} providers;
	providers.init(tmem);
	foreach (p : self.fonts_.font_providers) providers.push(p);
	providers.push(provider);
	self.fonts_.set_font_providers(providers.array_view());
}

// ---------------------------------------------------------------------------
// HighlightState

<*
 How the user is interacting with something that can be highlighted, e.g. the resize line between two panels.

 See `Ui.delayed_highlight` and `Ui.resize_line_stroke`. Rust: `egui::HighlightState`.
*>
enum HighlightState : char
{
	<* Neither hovered nor active. *>
	IDLE,
	<* The pointer is resting on it. *>
	HOVERED,
	<* It is being interacted with, e.g. pressed or dragged (highlighted right away, without the hover delay). *>
	ACTIVE,
}

<*
 The state of a widget: `ACTIVE` from the moment the pointer is pressed on it, before egui knows whether it is
 a click or a drag. Rust: `impl From<&Response> for HighlightState`.
*>
fn HighlightState Response.highlight_state(&self) => highlight_state::new(self.hovered(), self.is_pointer_button_down_on());

<* Constructors of `HighlightState`. *>
module egui::highlight_state;
import egui;

<*
 `active` means the user is interacting with the thing right now, e.g. pressing or dragging it, or scrolling
 with the mouse wheel. An active thing is highlighted right away, without the hover delay.
 Being active takes precedence over being hovered. Rust: `HighlightState::new`.
*>
fn HighlightState new(bool hovered, bool active) => active ? ACTIVE : hovered ? HOVERED : IDLE;
<* Rust: `HighlightState::default` (idle). *>
fn HighlightState default_() => IDLE;

// ---------------------------------------------------------------------------
// introspection

module egui;
import emath, ecolor, epaint, std::collections::list, std::math @norecurse, std::io;

<* Radio buttons choosing one of the font families. Rust: `egui::introspection::font_family_ui`. *>
fn void font_family_ui(Ui* ui, FontFamily* font_family)
{
	ui.horizontal(fn (Ui* ui, void* user) => family_radios(ui, (FontFamily*)user), font_family);
}

<* A size slider and family radio buttons for a font. Rust: `egui::introspection::font_id_ui`. *>
fn void font_id_ui(Ui* ui, FontId* font_id)
{
	ui.horizontal(fn (Ui* ui, void* user) {
		FontId* font_id = user;
		Slider s = slider::new(&font_id.size, 4.0f, 40.0f).max_decimals(1);
		ui.add(&s).on_hover_text("Font size");
		family_radios(ui, &font_id.family);
	}, font_id);
}

<* Radio buttons for the font families (Rust: the loop shared by `font_family_ui` and `font_id_ui`). *>
fn void family_radios(Ui* ui, FontFamily* current) @private
{
	FontFamily[] families = ui.ctx.fonts().families_(tmem);
	foreach (alternative : families)
	{
		Response r = ui.radio(current.eq(alternative), string::tformat("%s", alternative));
		if (r.clicked() && !current.eq(alternative))
		{
			*current = alternative;
			r.mark_changed();
		}
	}
}

<* The font families of the definitions, in order (names borrowed). Rust: `FontsView::families`. *>
fn FontFamily[] Fonts.families_(&self, Allocator allocator)
{
	FontsView view = { .fonts = self };
	return view.families(allocator);
}

<*
 Helper function that adds a small warning label when compiling with debug assertions enabled (safe mode here).
 Rust: `egui::warn_if_debug_build`.
*>
fn void warn_if_debug_build(Ui* ui)
{
	if (env::COMPILER_SAFE_MODE)
	{
		Label l = label::new("⚠ Debug build ⚠").text_style(SMALL).color(ui.style.visuals.warn_fg_color);
		ui.add(&l).on_hover_text("egui was compiled with debug assertions enabled.");
	}
}

<*
 Add a `GlyphRasterizer`, e.g. the browser on web, or for custom glyphs. Depending on its `FontPriority` it is
 either a fallback or an override. Rasterizers are asked in the order they were added.

 Adding a rasterizer whose `key` is already installed is a no-op, so this is safe to call every frame.
 Returns whether it was added. Rust: `Context::add_glyph_rasterizer`.
*>
fn bool Context.add_glyph_rasterizer(&self, GlyphRasterizer glyph_rasterizer) => self.fonts_.add_glyph_rasterizer(glyph_rasterizer);
<*
 Replace all glyph rasterizers (see `add_glyph_rasterizer`). Pass an empty list to only use the installed
 fonts. Rust: `Context::set_glyph_rasterizers`.
*>
fn void Context.set_glyph_rasterizers(&self, GlyphRasterizer[] glyph_rasterizers) => self.fonts_.set_glyph_rasterizers(glyph_rasterizers);
<*
 Replace all font providers (see `add_font_provider`; kept by reference). Pass an empty list to only use the
 installed fonts. Rust: `Context::set_font_providers`.
*>
fn void Context.set_font_providers(&self, FontProvider[] font_providers) => self.fonts_.set_font_providers(font_providers);
<*
 What to do with a character that nothing can draw: no installed font has it, no `FontProvider` finds a font
 for it, and no `GlyphRasterizer` handles it. The default is to draw a box ("tofu").
 Rust: `Context::set_missing_glyph_policy`.
*>
fn void Context.set_missing_glyph_policy(&self, MissingGlyphPolicy policy) => self.fonts_.set_missing_glyph_policy(policy);
<* See `set_missing_glyph_policy`. Rust: `Context::missing_glyph_policy`. *>
fn MissingGlyphPolicy Context.missing_glyph_policy(&self) => self.fonts_.missing_glyph_policy();

<* The current multi-touch gesture, if any. Rust: `Context::multi_touch`. *>
fn MultiTouchInfo? Context.multi_touch(&self) => self.input_.multi_touch();
<* Read the state of the current active viewport (its window info). Rust: `Context::viewport`. *>
fn ViewportInfo* Context.viewport(&self) => self.input_.viewport();

<* The widget rect transformed (e.g. by a layer transform). Rust: `WidgetRect::transform`. *>
fn WidgetRect WidgetRect.transform(self, TSTransform transform)
{
	self.rect = transform.mul_rect(self.rect);
	self.interact_rect = transform.mul_rect(self.interact_rect);
	return self;
}

<* Constructors of `PluginHandle`. *>
module egui::plugin_handle;
import egui;

<* Wrap a plugin (already a copy allocated with `allocator`, owned from now on by the handle). Rust: `PluginHandle::new`. *>
fn PluginHandle new(Plugin plugin, IdTypeDropFn drop = null, Allocator allocator = mem) => { plugin, drop, allocator };
