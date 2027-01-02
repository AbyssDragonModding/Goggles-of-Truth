<*
 Pluggable style providers that compute the style of each widget (egui/src/theme/**).
 The style computations of `DefaultStyle` are the `default_style::` functions of widget_style.c3.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<*
 A theme plugin that implements a style computation for a widget style: computes the style of type `style_type`
 (e.g. `ButtonStyle::typeid`) from the widget's classes and state, writing it to `out`.
 Rust: `egui::theme::StyleProvider<S>` (one C3 interface serves every style type).
*>
interface StyleProvider
{
	<* Write the `style_type` style for `args` to `out`; return false if this provider does not handle that type. Rust: `StyleProvider::style`. *>
	fn bool style(typeid style_type, StyleArgs* args, void* out);
}

<* The default `StyleProvider`, implementing the default egui look based on the `WidgetVisuals` of the `Visuals`. Rust: `egui::theme::DefaultStyle`. *>
struct DefaultStyle (StyleProvider)
{
	char unused_;
}

<* Rust: `impl StyleProvider<ButtonStyle | CheckboxStyle | TextEditStyle | SeparatorStyle> for DefaultStyle`. *>
fn bool DefaultStyle.style(&self, typeid style_type, StyleArgs* args, void* out) @dynamic
{
	switch (style_type)
	{
		case ButtonStyle::typeid: *(ButtonStyle*)out = default_style::button_style(args);
		case CheckboxStyle::typeid: *(CheckboxStyle*)out = default_style::checkbox_style(args);
		case TextEditStyle::typeid: *(TextEditStyle*)out = default_style::text_edit_style(args);
		case SeparatorStyle::typeid: *(SeparatorStyle*)out = default_style::separator_style(args);
		default: return false;
	}
	return true;
}

<*
 Register `DefaultStyle` as the `StyleProvider` of every built-in widget style (done by `Context.init`). Any theme
 you register yourself replaces the default one for that widget style. Rust: `DefaultStyle::register`.
*>
fn void DefaultStyle.register(&self, Context* ctx)
{
	ctx.add_widget_theme(ButtonStyle, *self);
	ctx.add_widget_theme(SeparatorStyle, *self);
	ctx.add_widget_theme(CheckboxStyle, *self);
	ctx.add_widget_theme(TextEditStyle, *self);
}

<* A registered provider: a heap copy, and how to free it. *>
struct ThemeEntry @private
{
	StyleProvider provider;
	IdTypeDropFn drop;
}

<*
 The registry of style providers, one per widget style type. Rust: `egui::theme::Themes`.

 Each widget asks this registry for the provider of its style type (e.g. `ButtonStyle`), and that provider
 computes the final style from the widget's classes and state. A default provider is registered for every
 built-in style (`DefaultStyle`, in `Context.init`). Register your own with `Context.add_widget_theme` or
 `Context.replace_widget_theme`.
*>
struct Themes
{
	HashMap{typeid, ThemeEntry} themes;
	Allocator allocator; // owns the map and the providers (a zero-initialized registry uses `mem`)
}

<* Set up an empty registry; providers registered through the Context are copied into `allocator`. *>
fn void Themes.init(&self, Allocator allocator = mem)
{
	self.allocator = allocator;
	self.themes.init(allocator);
}

<* Free the registered providers. *>
fn void Themes.free(&self)
{
	if (!self.themes.is_initialized()) return;
	self.themes.@each(; typeid t, ThemeEntry e) {
		if (e.drop) e.drop(e.provider.ptr);
		alloc::free(self.allocator, e.provider.ptr);
	};
	self.themes.free();
}

<*
 Register `provider` (already a copy allocated with the registry's `allocator`, owned from now on) for
 `style_type`. An existing provider of the same type is kept unless `force`. Rust: `Themes::register`.
*>
fn void Themes.register(&self, typeid style_type, StyleProvider provider, IdTypeDropFn drop, bool force)
{
	if (!self.themes.is_initialized()) self.init(self.allocator ?: mem);
	if (try old = self.themes.get(style_type))
	{
		if (!force && old.provider.type == provider.type)
		{
			if (drop) drop(provider.ptr);
			alloc::free(self.allocator, provider.ptr);
			return;
		}
		if (old.drop) old.drop(old.provider.ptr);
		alloc::free(self.allocator, old.provider.ptr);
	}
	self.themes.set(style_type, { provider, drop });
}

<* The provider of `style_type`. Rust: `Themes::get` (which panics when there is none). *>
fn StyleProvider? Themes.get(&self, typeid style_type)
{
	if (!self.themes.is_initialized()) return NOT_FOUND~;
	return self.themes.get(style_type).provider;
}

<*
 Register `theme` (copied to the heap) as the provider of the `$Style` widget style, unless one of the same type
 is registered already. Rust: `Context::add_widget_theme`.
*>
macro void Context.add_widget_theme(&self, $Style, theme) => self.register_widget_theme_($Style, theme, false);

<* Register `theme` as the provider of `$Style`, replacing any existing one. Rust: `Context::replace_widget_theme`. *>
macro void Context.replace_widget_theme(&self, $Style, theme) => self.register_widget_theme_($Style, theme, true);

<* Shared part of `add_widget_theme` / `replace_widget_theme` (Rust: `Themes::register` through the Context). *>
macro void Context.register_widget_theme_(&self, $Style, theme, bool force)
{
	var $Type = $Typeof(theme);
	if (!self.themes.themes.is_initialized()) self.themes.init(self.allocator ?: mem);
	$Type* p = alloc::new(self.themes.allocator, $Type, theme);
	IdTypeDropFn drop = null;
	$if $defined(p.free):
		drop = fn void(void* value) => (($Type*)value).free();
	$endif
	self.themes.register($Style::typeid, p, drop, force);
}

<*
 The `$Style` style computed by the registered provider (`DefaultStyle` unless replaced). Rust: `Context::get_widget_style`.
*>
macro Context.get_widget_style(&self, $Style, StyleArgs* args)
{
	$Style s;
	StyleProvider? p = self.themes.get($Style::typeid);
	if (try p)
	{
		if (p.style($Style::typeid, args, &s)) return s;
	}
	DefaultStyle d;
	(void)d.style($Style::typeid, args, &s);
	return s;
}

<*
 The `$Style` style of the widget `id` with `classes`, in the state it had last pass (an unknown widget gets the
 inactive state and a repaint is requested). Rust: `Ui::widget_style`.
*>
macro Ui.widget_style(&self, $Style, Id id, String[] classes)
{
	WidgetState state = INACTIVE;
	if (try r = self.ctx.read_response(id))
	{
		state = r.widget_state();
	}
	else
	{
		self.ctx.request_repaint();
	}
	StyleArgs args = { .classes = classes, .state = state, .stack = self.stack_, .style = &self.style, .ctx = self.ctx };
	return self.ctx.get_widget_style($Style, &args);
}
