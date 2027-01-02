<*
 Rust getters whose name is also a field of the C3 struct.

 c3c rejects a method with the same name as a field of its type ("already has a field with the same name"), so
 these Rust getters cannot keep their name. The rule used throughout this port:

 - A Rust `&self` getter `x()` whose name clashes with a C3 field `x` is `get_x()`, with the same arguments and
   result (a Rust reference `&T` is a `T*`, an `Option<T>` is a `T?`). The field itself stays public, so
   reading it directly is equivalent when the getter is a plain field read. The existing `Popup.get_ctx` and
   `ScrollState.get_offset` follow the same rule.
 - A Rust name that is a C3 keyword (`union`, `any`) gets a trailing underscore: `Response.union_`,
   `Modifiers.any_`, `ScrollSource.any_`.
 - Rust static constructors whose name is also a field (`Atom::grow`, `AtomKind::text`, `TextEdit::multiline`,
   `ScrollStyle::floating`, ...) are not affected: constructors live in the type's sub-module
   (`atom::grow`, `atom_kind::text`, `text_edit::multiline`, `scroll_style::floating`).
*>
module egui;
import emath, ecolor, epaint, std::collections::list;

// ---------------------------------------------------------------------------
// Ui

<* A unique identity of this `Ui`. Rust: `Ui::id`. *>
fn Id Ui.get_id(&self) => self.id;
<* Style options for this `Ui` and its children. Rust: `Ui::style`. *>
fn Style* Ui.get_style(&self) => &self.style;
<* Get a reference to the parent `Context`. Rust: `Ui::ctx`. *>
fn Context* Ui.get_ctx(&self) => self.ctx;
<* Use this to paint stuff within this `Ui`. Rust: `Ui::painter`. *>
fn Painter* Ui.get_painter(&self) => &self.painter;

// ---------------------------------------------------------------------------
// Painter

<* Get a reference to the parent `Context`. Rust: `Painter::ctx`. *>
fn Context* Painter.get_ctx(&self) => self.ctx;
<* Where we paint. Rust: `Painter::layer_id`. *>
fn LayerId Painter.get_layer_id(&self) => self.layer_id;
<* Everything painted in this `Painter` will be clipped against this. Rust: `Painter::clip_rect`. *>
fn Rect Painter.get_clip_rect(&self) => self.clip_rect;
<* Read the current opacity of the underlying painter. Rust: `Painter::opacity`. *>
fn float Painter.get_opacity(&self) => self.opacity;

// ---------------------------------------------------------------------------
// Layout

<* The main axis direction. Rust: `Layout::main_dir`. *>
fn Direction Layout.get_main_dir(&self) => self.main_dir;
<* Wrap on the main axis? Rust: `Layout::main_wrap`. *>
fn bool Layout.get_main_wrap(&self) => self.main_wrap;
<* How to align things on the cross axis. Rust: `Layout::cross_align`. *>
fn Align Layout.get_cross_align(&self) => self.cross_align;
<* Justify the cross axis? Rust: `Layout::cross_justify`. *>
fn bool Layout.get_cross_justify(&self) => self.cross_justify;

// ---------------------------------------------------------------------------
// Response, Area, PanelState, Memory

<*
 Was the widget enabled? If false, there was no interaction attempted
 and the widget should be drawn in a gray disabled look. Rust: `Response::enabled`.
*>
fn bool Response.get_enabled(&self) => self.enabled;

<* The id of the area (and of its layer). Rust: `Area::id`. *>
fn Id Area.get_id(&self) => self.id;

<*
 The _outer_ size of the panel (from previous frame), i.e. including the `Frame` margin & border.
 Rust: `PanelState::size`.
*>
fn Vec2 PanelState.get_size(&self) => self.outer_rect.size();

<* Access memory of the `Area`s, such as `Window`s. Rust: `Memory::areas`. *>
fn Areas* Memory.get_areas(&self) => &self.areas;

// ---------------------------------------------------------------------------
// Input

<* Information about the viewport the input is for. Rust: `RawInput::viewport`. *>
fn ViewportInfo* RawInput.get_viewport(&self) => &self.viewport;

<*
 How many points the user scrolled, smoothed over a few frames. `ScrollArea` both reads and writes it, so at the
 end of the frame this is zero if a scroll area consumed the delta. Rust: `InputState::smooth_scroll_delta`.
*>
fn Vec2 InputState.get_smooth_scroll_delta(&self) => self.smooth_scroll_delta;
<* Also known as device pixel ratio, > 1 for high resolution screens. Rust: `InputState::pixels_per_point`. *>
fn float InputState.get_pixels_per_point(&self) => self.pixels_per_point;

<* How much the pointer moved compared to last frame, in points. Rust: `PointerState::delta`. *>
fn Vec2 PointerState.get_delta(&self) => self.delta;
<*
 Current velocity of pointer. This is smoothed over a few frames, but can be ZERO when frame-rate is bad.
 Rust: `PointerState::velocity`.
*>
fn Vec2 PointerState.get_velocity(&self) => self.velocity;
<*
 Where did the current click/drag originate? Rust: `PointerState::press_origin`.
 @return? NO_POINTER : "no mouse button is down"
*>
fn Pos2? PointerState.get_press_origin(&self) => self.has_press_origin ? self.press_origin : NO_POINTER~;

// ---------------------------------------------------------------------------
// Style

<* All known text styles. Rust: `Style::text_styles`. *>
fn TextStyle[] Style.get_text_styles(&self, Allocator allocator = tmem)
{
	TextStyle[] out = alloc::new_array(allocator, TextStyle, TextStyle::values.len);
	foreach (i, ts : TextStyle::values) out[i] = ts;
	return out;
}

<* Window background color. Rust: `Visuals::window_fill`. *>
fn Color32 Visuals.get_window_fill(&self) => self.window_fill;
<* Rust: `Visuals::window_stroke`. *>
fn Stroke Visuals.get_window_stroke(&self) => self.window_stroke;
<* Disabled widgets have their alpha modified by this. Rust: `Visuals::disabled_alpha`. *>
fn float Visuals.get_disabled_alpha(&self) => self.disabled_alpha;

// ---------------------------------------------------------------------------
// Images

<*
 The source of the image. Rust: `Image::source` (which also selects the current frame of an animated image; this
 port's `Image` does not animate, so the source is returned as given).
*>
fn ImageSource Image.get_source(&self, Context* ctx) => self.source;

<*
 Get the `uri` that this image was constructed from. Rust: `ImageSource::uri`.
 @return? IMAGE_SIZE_UNKNOWN : "the source has no uri (Rust: `ImageSource::Texture`)"
*>
fn String? ImageSource.get_uri(&self) => self.uri.len ? self.uri : IMAGE_SIZE_UNKNOWN~;

<*
 Load the source as a texture, at the resolution `size_hint` asks for (it matters for scalable images, e.g. SVG;
 the zero hint means `size_hint::default_()`). A source with `bytes` is first registered with
 `Context.include_bytes`. Rust: `ImageSource::load`.
*>
fn TextureHandle? ImageSource.load(self, Context* ctx, TextureOptions texture_options, SizeHint size_hint = {})
{
	if (self.bytes.len) ctx.include_bytes(self.uri, self.bytes);
	return ctx.try_load_texture(self, texture_options, size_hint);
}

// ---------------------------------------------------------------------------
// Classes

<* The class as a string. Rust: `ClassName::as_str`. *>
fn String ClassName.as_str(self) => self;

// ---------------------------------------------------------------------------
// TypeId

<* A unique id for a type, used as key in `IdTypeMap`. Rust: `egui::util::id_type_map::TypeId` (C3's `typeid`). *>
alias TypeId = typeid;

<* Constructors of `TypeId` (Rust: `TypeId::...`). *>
module egui::type_id;

<* The id of `$Type`. Rust: `TypeId::of::<T>()`. *>
macro egui::TypeId of($Type) => $Type::typeid;

// ---------------------------------------------------------------------------
// Constructors that Rust has on the type

<* Constructors of `ScrollTarget` (Rust: `ScrollTarget::...`). *>
module egui::scroll_target;
import egui, emath;

<*
 A target to scroll to on axis `axis` (0 = x, 1 = y). Rust: `ScrollTarget::new` (Rust keeps one `ScrollTarget` per
 axis in `PassState::scroll_target`; this port's `ScrollTarget` holds both axes, so the axis is an argument).
 `align` is null for Rust's `None` (scroll just enough to bring the range into view).
 @require axis < 2 : "axis is 0 (x) or 1 (y)"
*>
fn egui::ScrollTarget new(Rangef range, Align* align, egui::ScrollAnimation animation, usz axis)
{
	egui::ScrollTarget t;
	t.has[axis] = true;
	t.range[axis] = range;
	t.has_animation[axis] = true;
	t.animation[axis] = animation;
	if (align)
	{
		t.has_align[axis] = true;
		t.align[axis] = *align;
	}
	return t;
}

<* Constructors of `FrameCache` (Rust: `FrameCache::...`). *>
module egui::frame_cache <Key, Value>;
import egui;

alias FrameCacheOf @private = egui::cache::FrameCache{Key, Value};
alias ComputerOf @private = egui::cache::ComputerMut{Key, Value};

<* A cache that computes values with `computer` (and its `user` data), allocated with `allocator`; free it with `free()`. Rust: `FrameCache::new`. *>
fn FrameCacheOf new(ComputerOf computer, void* user = null, Allocator allocator = mem)
{
	FrameCacheOf c;
	c.init(computer, user, allocator);
	return c;
}

<* Constructors of `FramePublisher` (Rust: `FramePublisher::...`). *>
module egui::frame_publisher <Key, Value>;
import egui;

alias FramePublisherOf @private = egui::cache::FramePublisher{Key, Value};

<* An empty publisher, allocated with `allocator`; free it with `free()`. Rust: `FramePublisher::new`. *>
fn FramePublisherOf new(Allocator allocator = mem)
{
	FramePublisherOf p;
	p.init(allocator);
	return p;
}
