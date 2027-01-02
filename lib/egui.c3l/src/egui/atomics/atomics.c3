<*
 Atoms: the building blocks of widgets like `Button` (egui/src/atomics/*.rs).

 An `Atom` is a piece of a widget (text, image, empty space, custom painting, nested widgets); `Atoms` is the list of
 them, laid out in a row by a `ContainerAtom` / `WidgetAtom`:

   ui.add(&&button::new(image, "Save", atom::grow(), rich_text::new("Ctrl+S").weak()));
   WidgetAtomResponse r = widget_atom::new("A", atom::custom(MY_ID, { 10, 10 }), "B").sense(SENSE_CLICK).show(ui);
   Rect custom = r.rect(MY_ID)!!;

 Rust's `impl IntoAtoms` arguments are variadic macros here (`atoms::new(...)`, `button::new(...)`): each argument
 may be a `String`, `RichText`, `WidgetText`, `Image`, `ImageSource`, `LayoutJob*`, `Galley*`, `Atom`, `AtomKind`,
 `WidgetAtom*`, `ContainerAtom*` or a whole `Atoms`.
 Lists are stored inline (up to `ATOMS_CAPACITY` atoms, Rust uses a `Vec`), so atoms need no allocation and nothing
 to free. Nested containers/widgets are borrowed pointers; sized nested atoms are allocated with the frame allocator.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* Maximum number of atoms in an `Atoms` (and sized atoms in a `SizedContainerAtom`). *>
const ATOMS_CAPACITY = 12;

// ---------------------------------------------------------------------------
// AtomKind (atomics/atom_kind.rs)

<* Args passed when sizing an `Atom` (arguments of `AtomKind.into_sized`). Rust: `egui::IntoSizedArgs`. *>
struct IntoSizedArgs
{
	Vec2 available_size;
	TextWrapMode wrap_mode;
	FontSelection fallback_font;
}

<* Result returned when sizing an `Atom` (result of `AtomKind.into_sized`). Rust: `egui::IntoSizedResult`. *>
struct IntoSizedResult
{
	Vec2 intrinsic_size;
	SizedAtomKind sized;
}

<* Lazily sizes an atom. Rust: `egui::AtomClosure` (a boxed `FnOnce`). *>
alias AtomClosure = fn IntoSizedResult(Ui* ui, IntoSizedArgs args, void* user);

<* Args passed when painting a PAINT atom (arguments of an `AtomPaint` callback). Rust: `egui::AtomPaintArgs`. *>
struct AtomPaintArgs
{
	<* The rect the layout gave this atom. *>
	Rect rect;                    // where to paint
	<* The text color of the containing widget, e.g. the color the TEXT atoms next to this one are painted in. *>
	Color32 fallback_text_color;  // the container's text color
}

<* Paints an atom (see `AtomKindTag.PAINT`). Rust: `egui::AtomPaint` (an `Arc<dyn Fn>`). *>
alias AtomPaint = fn void(Ui* ui, AtomPaintArgs args, void* user);

<* The variant of an `AtomKind`. Rust: the variants of `enum AtomKind`. *>
enum AtomKindTag : char
{
	<* Empty, that can be used with `AtomExt.atom_grow` to reserve space. *>
	EMPTY,      // empty space; size it with `Atom.size` (Rust: `AtomKind::Empty`)
	<*
	 Text atom.

	 Truncation within `WidgetAtom` works like this: if `wrap_mode` is not EXTEND and no atom is `shrink`, the first
	 text atom is selected and will be marked as `shrink`. The atom marked as `shrink` will shrink / wrap based on
	 the selected wrap mode, and any other text atoms will have `wrap_mode` EXTEND. If `wrap_mode` is EXTEND, text
	 will extend as expected.

	 Unless `AtomExt.atom_max_width` is set, `wrap_mode` should only be set via `Style` or
	 `ContainerAtom.wrap_mode`, as setting a wrap mode on a `WidgetText` atom that is not `shrink` will have
	 unexpected results.

	 The size is determined by converting the `WidgetText` into a galley and using the galley's size. You can use
	 `AtomExt.atom_size` to override this, and `AtomExt.atom_max_width` to limit the width (causing the text to
	 wrap or truncate, depending on the `wrap_mode`). `AtomExt.atom_max_height` has no effect on text.
	*>
	TEXT,       // `text` (Rust: `AtomKind::Text`)
	<*
	 Image atom.

	 By default the size is determined via `Image.calc_size`. You can use `AtomExt.atom_max_size` or
	 `AtomExt.atom_size` to customize the size. There is also a helper `AtomExt.atom_max_height_font_size` to set
	 the max height to the default font height, which is convenient for icons.
	*>
	IMAGE,      // `image` (Rust: `AtomKind::Image`)
	<*
	 A custom closure that produces a sized atom.

	 The vec2 passed in is the available size to this atom. The returned vec2 should be the preferred / intrinsic
	 size.
	*>
	CLOSURE,    // `closure_` called at sizing time (Rust: `AtomKind::Closure`)
	<*
	 A closure that paints the atom at the `Rect` the layout gives it.

	 It has no size of its own, so set one with `AtomExt.atom_size`, or use `atom::paint`, which does that for you.
	 If the size depends on the `Ui`, return a sized PAINT atom from a CLOSURE atom instead.

	 Use this for widgets that draw their own shapes, like the check mark of `Checkbox`.
	*>
	PAINT,      // `paint_` called at paint time (Rust: `AtomKind::Paint`)
	<*
	 A nested `WidgetAtom`, letting you embed an atom-based widget as a single atom inside another `WidgetAtom`.

	 The nested widget is measured (sized) when the parent is sized, and painted (and interacted with) at the cell
	 rect the parent computes for it. Use CONTAINER instead if you don't need the nested layout to interact.
	*>
	WIDGET,     // a nested `WidgetAtom` (Rust: `AtomKind::Widget`)
	<*
	 A nested `ContainerAtom`, letting you embed a non-interactive atom-based layout as a single atom inside
	 another `WidgetAtom`.

	 Like WIDGET, the nested layout is measured when the parent is sized and painted at the cell rect the parent
	 computes for it. Unlike WIDGET, a `ContainerAtom` has no `Id` or `Sense`, so it is never interacted with.
	*>
	CONTAINER,  // a nested `ContainerAtom` (Rust: `AtomKind::Container`)
}

<* The different kinds of `Atom`s: the content of an `Atom`. Rust: `egui::AtomKind`. The zero value is EMPTY. *>
struct AtomKind
{
	AtomKindTag tag;
	union
	{
		WidgetText text;  // TEXT
		Image image;      // IMAGE
	}
	AtomClosure closure_;     // CLOSURE
	AtomPaint paint_;         // PAINT
	void* user;               // passed to `closure_` / `paint_`
	WidgetAtom* widget;       // WIDGET (borrowed)
	ContainerAtom* container; // CONTAINER (borrowed)
}

<*
 Turn this `AtomKind` into a `SizedAtomKind` (size this atom for `args`). Rust: `AtomKind::into_sized`.

 This converts `WidgetText` into `Galley` and tries to load and size `Image`. The returned `intrinsic_size` is the
 preferred size.
*>
fn IntoSizedResult AtomKind.into_sized(&self, Ui* ui, IntoSizedArgs args)
{
	switch (self.tag)
	{
		case TEXT:
			TextWrapMode mode = args.wrap_mode;
			Galley* galley = self.text.into_galley(ui, &mode, args.available_size.x, args.fallback_font);
			return { galley.intrinsic_size(), { .tag = TEXT, .galley = galley } };
		case IMAGE:
			Vec2 size = self.image.load_and_calc_size(ui, args.available_size) ?? vec2::ZERO;
			return { size, { .tag = IMAGE, .image = self.image, .size_ = size } };
		case EMPTY:
			return { vec2::ZERO, { .tag = EMPTY } };
		case CLOSURE:
			return self.closure_(ui, args, self.user);
		case PAINT:
			return { vec2::ZERO, { .tag = PAINT, .paint_ = self.paint_, .user = self.user } };
		case WIDGET:
			SizedWidgetAtom* sized = alloc::new(ui.ctx.frame_alloc, SizedWidgetAtom);
			*sized = self.widget.measure(ui, args.available_size);
			return { sized.container.intrinsic_size, { .tag = WIDGET, .widget = sized } };
		case CONTAINER:
			SizedContainerAtom* sized = alloc::new(ui.ctx.frame_alloc, SizedContainerAtom);
			*sized = self.container.measure(ui, args.available_size);
			return { sized.intrinsic_size, { .tag = CONTAINER, .container = sized } };
	}
}

<* Constructors of `AtomKind` (Rust: `AtomKind::...`). *>
module egui::atom_kind;
import egui, emath, ecolor, epaint;

<* Text. See `AtomKindTag.TEXT`. Rust: `AtomKind::text`. *>
fn AtomKind text(WidgetText text) => { .tag = TEXT, .text = text };
<* An image. See `AtomKindTag.IMAGE`. Rust: `AtomKind::image`. *>
fn AtomKind image(Image image) => { .tag = IMAGE, .image = image };
<* Custom painting; `user` is passed to `paint`. See `AtomKindTag.PAINT`. Rust: `AtomKind::paint`. *>
fn AtomKind paint(AtomPaint paint, void* user = null) => { .tag = PAINT, .paint_ = paint, .user = user };
<* Sized lazily by `closure`; `user` is passed to it. See `AtomKindTag.CLOSURE`. Rust: `AtomKind::closure`. *>
fn AtomKind closure(AtomClosure closure, void* user = null) => { .tag = CLOSURE, .closure_ = closure, .user = user };
<* Empty. Rust: `AtomKind::Empty` / `AtomKind::default`. *>
fn AtomKind empty() => {};

<* Any value `atoms::new` accepts as one atom, as an AtomKind. Rust: `impl Into<AtomKind>`. *>
macro AtomKind from(x)
{
	$switch:
		$case $Typeof(x)::typeid == AtomKind::typeid: return x;
		$case $Typeof(x)::typeid == Image::typeid: return image(x);
		$case $Typeof(x)::typeid == ImageSource::typeid: return image(egui::image::from_source(x));
		$case $Typeof(x)::typeid == WidgetAtom*::typeid: return { .tag = WIDGET, .widget = x };
		$case $Typeof(x)::typeid == ContainerAtom*::typeid: return { .tag = CONTAINER, .container = x };
		$default: return text(widget_text::from(x));
	$endswitch
}

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// SizedAtomKind, SizedAtom (atomics/sized_atom_kind.rs, sized_atom.rs)

<* A sized `AtomKind`. Rust: `egui::SizedAtomKind`. The zero value is EMPTY without a size. *>
struct SizedAtomKind
{
	AtomKindTag tag;              // never CLOSURE
	bool has_size;                // EMPTY: is `size_` set
	Vec2 size_;                   // EMPTY (if set), IMAGE, PAINT
	Galley* galley;               // TEXT
	Image image;                  // IMAGE
	AtomPaint paint_;             // PAINT
	void* user;                   // passed to `paint_`
	SizedContainerAtom* container; // CONTAINER
	SizedWidgetAtom* widget;      // WIDGET
}

<* Get the calculated size of this atom. Rust: `SizedAtomKind::size`. *>
fn Vec2 SizedAtomKind.size(&self)
{
	switch (self.tag)
	{
		case TEXT: return self.galley.size();
		case IMAGE:
		case PAINT: return self.size_;
		case EMPTY:
		case CLOSURE: return self.has_size ? self.size_ : vec2::ZERO;
		case WIDGET: return self.widget.container.outer_size;
		case CONTAINER: return self.container.outer_size;
	}
}

<* An `Atom` which has been sized, ready to be painted. Rust: `egui::SizedAtom`. *>
struct SizedAtom
{
	bool has_id;           // is `id` set
	Id id;                 // its rect is reported in `WidgetAtomResponse.rect(id)` (Rust: `IdSalt`)
	bool grow;             // takes a share of the extra space
	<* The size of the atom. Used for placing this atom in a `ContainerAtom`, the cursor will advance by size.x + gap. *>
	Vec2 size;             // size to allocate
	<* Intrinsic size of the atom. This is used to calculate the response's intrinsic size. *>
	Vec2 intrinsic_size;   // size it would like
	<* How will the atom be aligned in its available space? *>
	Align2 align;          // alignment within its cell
	SizedAtomKind kind;
}

<* Was this `Atom` marked as `grow` (does it take a share of the extra space)? Rust: `SizedAtom::is_grow`. *>
fn bool SizedAtom.is_grow(&self) => self.grow;

// ---------------------------------------------------------------------------
// Atom, AtomExt (atomics/atom.rs, atom_ext.rs)

<*
 A trait for conveniently building `Atom`s: builder methods for anything that converts into an `Atom`.
 Rust: `egui::AtomExt` (implemented for every `Into<Atom>`; here for `Atom`: convert a value first with
 `atom::from(x)`).

 The functions are prefixed with `atom_` to avoid conflicts with e.g. `RichText.size`.
*>
interface AtomExt
{
	fn Atom atom_id(Id id);
	fn Atom atom_size(Vec2 size);
	fn Atom atom_grow(bool grow);
	fn Atom atom_shrink(bool shrink);
	fn Atom atom_max_size(Vec2 max_size);
	fn Atom atom_max_width(float max_width);
	fn Atom atom_max_height(float max_height);
	fn Atom atom_max_height_font_size(Ui* ui);
	fn Atom atom_align(Align2 align);
}

<*
 A low-level ui building block: a piece of a widget. Rust: `egui::Atom`. Make one with the `atom::` functions
 (the zero value has a zero `max_size`, Rust's default is infinite).

 This can be a piece of text, an image, or even a custom widget. It can be decorated with various layout hints,
 such as `grow`, `shrink`, `align`, and more.

 `atom::from` accepts `String`, `Image` and much more for convenience. Many widgets take any number of values
 (see `atoms::new`), which allows you to easily create atoms from text, images, and other atoms.
*>
struct Atom (AtomExt)
{
	bool has_id;      // is `id` set
	<* See `AtomExt.atom_id`. *>
	Id id;            // report this atom's rect in the response (Rust: `IdSalt`)
	bool has_size;    // is `size` set
	<* See `AtomExt.atom_size`. *>
	Vec2 size;        // fixed size (at most `max_size`)
	<* See `AtomExt.atom_max_size`. *>
	Vec2 max_size;    // largest size; a finite width truncates text
	<* See `AtomExt.atom_grow`. *>
	bool grow;        // take a share of the extra space
	<* See `AtomExt.atom_shrink`. *>
	bool shrink;      // shrink (wrap or truncate) to fit; at most one per container
	<* See `AtomExt.atom_align`. *>
	Align2 align;     // alignment within its cell
	<* The atom type / content. *>
	AtomKind kind;    // the content
}

<*
 Set the id for custom rendering (reported with the atom's rect). Rust: `AtomExt::atom_id`.

 The id only needs to be unique among the atoms of the same widget. You can get the `Rect` with the id from
 `WidgetAtomResponse` and use a `Painter` or `Ui.place` to add/draw some custom content.
*>
fn Atom Atom.atom_id(&self, Id id) @dynamic { Atom a = *self; a.has_id = true; a.id = id; return a; }
<*
 Set the atom to a fixed size. Rust: `AtomExt::atom_size`.

 If `Atom.grow` is `true`, this will be the minimum width. If `Atom.shrink` is `true`, this will be the maximum
 width. If both are true, the width will have no effect.

 `atom_max_size` will limit size. See the `AtomKindTag` docs to see how the size affects the different types.
*>
fn Atom Atom.atom_size(&self, Vec2 size) @dynamic { Atom a = *self; a.has_size = true; a.size = size; return a; }
<*
 Grow this atom to the available space (take a share of the extra space). Rust: `AtomExt::atom_grow`.

 This will affect the size of the `Atom` in the main direction. Since `ContainerAtom` today only supports
 horizontal layout, it will affect the width.

 You can also combine this with `atom_shrink` to make it always take exactly the remaining space.
*>
fn Atom Atom.atom_grow(&self, bool grow) @dynamic { Atom a = *self; a.grow = grow; return a; }
<*
 Shrink this atom if there isn't enough space. Rust: `AtomExt::atom_shrink`.

 This will affect the size of the `Atom` in the main direction. Since `ContainerAtom` today only supports
 horizontal layout, it will affect the width.

 NOTE: Only a single `Atom` may shrink for each widget. If no atom was set to shrink and `wrap_mode` is not
 EXTEND, the first TEXT atom is set to shrink.
*>
fn Atom Atom.atom_shrink(&self, bool shrink) @dynamic { Atom a = *self; a.shrink = shrink; return a; }
<*
 Set the maximum size of this atom. Rust: `AtomExt::atom_max_size`.

 Will not affect the space taken by `grow` (all atoms marked as grow will always grow equally to fill the
 available space).
*>
fn Atom Atom.atom_max_size(&self, Vec2 max_size) @dynamic { Atom a = *self; a.max_size = max_size; return a; }
<*
 Set the maximum width of this atom. Rust: `AtomExt::atom_max_width`.

 Will not affect the space taken by `grow` (all atoms marked as grow will always grow equally to fill the
 available space).
*>
fn Atom Atom.atom_max_width(&self, float max_width) @dynamic { Atom a = *self; a.max_size.x = max_width; return a; }
<* Set the maximum height of this atom. Rust: `AtomExt::atom_max_height`. *>
fn Atom Atom.atom_max_height(&self, float max_height) @dynamic { Atom a = *self; a.max_size.y = max_height; return a; }
<*
 Set the max height of this atom to match the font size (at most as high as a row of the default font).
 Rust: `AtomExt::atom_max_height_font_size`.

 This is useful for e.g. limiting the height of icons in buttons.
*>
fn Atom Atom.atom_max_height_font_size(&self, Ui* ui) @dynamic
{
	FontId font_id = font_selection::default_().resolve(&ui.style);
	return self.atom_max_height(ui.ctx.fonts().row_height(font_id));
}
<* Sets the `Align2` of a single atom within its available space (its cell). Defaults to center-center. Rust: `AtomExt::atom_align`. *>
fn Atom Atom.atom_align(&self, Align2 align) @dynamic { Atom a = *self; a.align = align; return a; }

<*
 Turn this into a `SizedAtom`. Rust: `Atom::into_sized`.

 Size this atom: `wrap_mode` null means `ui.wrap_mode()` (non-shrinking atoms without a max width never wrap,
 atoms with a finite max width truncate). Rust: `Atom::into_sized`.
*>
fn SizedAtom Atom.into_sized(&self, Ui* ui, Vec2 available_size, TextWrapMode* wrap_mode, FontSelection fallback_font)
{
	bool has_mode = wrap_mode != null;
	TextWrapMode mode = has_mode ? *wrap_mode : EXTEND;
	if (!self.shrink && self.max_size.x == float::inf)
	{
		has_mode = true;
		mode = EXTEND;
	}
	available_size = math::min(available_size, self.max_size);
	if (self.has_size) available_size = math::min(available_size, self.size);
	if (self.max_size.x != float::inf)
	{
		has_mode = true;
		mode = TRUNCATE;
	}
	if (!has_mode) mode = ui.wrap_mode();
	IntoSizedResult r = self.kind.into_sized(ui, { available_size, mode, fallback_font });
	Vec2 size = self.has_size ? math::min(self.size, self.max_size) : r.sized.size();
	Vec2 intrinsic = self.has_size ? math::max(r.intrinsic_size, self.size) : r.intrinsic_size;
	return { self.has_id, self.id, self.grow, size, intrinsic, self.align, r.sized };
}

<* Constructors of `Atom` (Rust: `Atom::...`). *>
module egui::atom;
import egui, emath, ecolor, epaint;

<* An empty atom. Rust: `Atom::default`. *>
fn Atom default_() => { .max_size = { float::inf, float::inf }, .align = emath::CENTER_CENTER };
<*
 Create an empty `Atom` marked as `grow`. Rust: `Atom::grow`.

 This will expand in size, allowing all preceding atoms to be left-aligned, and all following atoms to be
 right-aligned.
*>
fn Atom grow()
{
	Atom a = default_();
	a.grow = true;
	return a;
}
<*
 Create an EMPTY atom with a specific size, whose rect is reported under `id` (`WidgetAtomResponse.rect(id)`).
 Rust: `Atom::custom`.
*>
fn Atom custom(Id id, Vec2 size)
{
	Atom a = default_();
	a.has_size = true;
	a.size = size;
	a.has_id = true;
	a.id = id;
	return a;
}
<*
 Create a PAINT atom with a specific size, painted by `paint(ui, args, user)`. Rust: `Atom::paint`.

 The callback paints the atom at the `AtomPaintArgs.rect` the layout gives it.
*>
fn Atom paint(Vec2 size, AtomPaint paint, void* user = null)
{
	Atom a = default_();
	a.has_size = true;
	a.size = size;
	a.kind = atom_kind::paint(paint, user);
	return a;
}
<*
 Nest a `WidgetAtom` (interactive and requests a response) as a single atom (borrowed). Rust: `Atom::widget`.

 The nested widget is sized when the parent is sized and painted (and interacted with) at the cell the parent
 computes for it. See `AtomKindTag.WIDGET`.

 You can get the response by setting an explicit `Id` and using `Context.read_response`.
*>
fn Atom widget(WidgetAtom* widget) => from_kind({ .tag = WIDGET, .widget = widget });
<*
 Nest a `ContainerAtom` (a non-interactive atom-based layout) as a single atom (borrowed). Rust: `Atom::container`.

 Like `widget`, the nested layout is sized when the parent is sized and painted at the cell the parent computes
 for it. Unlike `widget`, a `ContainerAtom` has no id or sense, so it is painted but not interacted with. See
 `AtomKindTag.CONTAINER`.
*>
fn Atom container(ContainerAtom* container) => from_kind({ .tag = CONTAINER, .container = container });
<* An atom with this content. Rust: `impl From<AtomKind> for Atom`. *>
fn Atom from_kind(AtomKind kind)
{
	Atom a = default_();
	a.kind = kind;
	return a;
}

<* Any value `atoms::new` accepts as one atom (see the module docs), as an Atom. Rust: `impl Into<Atom>`. *>
macro Atom from(x)
{
	$if $Typeof(x)::typeid == Atom::typeid:
		return x;
	$else
		return from_kind(atom_kind::from(x));
	$endif
}

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// Atoms, IntoAtoms (atomics/atoms.rs)

<*
 Trait for turning `Atom`s into `Atoms`: something that adds atoms to an `Atoms`. Rust: `egui::IntoAtoms`
 (variadic: see `atoms::new`).

 Many widgets take any number of values, which allows you to easily create atoms from text, images, and other atoms.
*>
interface IntoAtoms
{
	<* Add the atoms to `atoms`. *>
	fn void collect(Atoms* atoms);
	<* The atoms as an `Atoms`. *>
	fn Atoms into_atoms();
}

<* Pointers to the atom kinds of an `Atoms`; usable with `foreach`. *>
struct AtomKindRefs
{
	AtomKind*[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of items. *>
fn usz AtomKindRefs.length(&self) @operator(len) => self.len;
<* The item at `i`. *>
fn AtomKind* AtomKindRefs.get(&self, usz i) @operator([]) => self.items[i];

<* Pointers to the images of some atoms; usable with `foreach`. *>
struct ImageRefs
{
	Image*[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of items. *>
fn usz ImageRefs.length(&self) @operator(len) => self.len;
<* The item at `i`. *>
fn Image* ImageRefs.get(&self, usz i) @operator([]) => self.items[i];

<* Pointers to the texts of some atoms; usable with `foreach`. *>
struct WidgetTextRefs
{
	WidgetText*[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of items. *>
fn usz WidgetTextRefs.length(&self) @operator(len) => self.len;
<* The item at `i`. *>
fn WidgetText* WidgetTextRefs.get(&self, usz i) @operator([]) => self.items[i];

<*
 A list of `Atom`s (at most `ATOMS_CAPACITY`). The zero value is empty. Rust: `egui::Atoms`.

 Many widgets take any number of values (see `atoms::new`), which allows you to easily create atoms from text,
 images, and other atoms.
*>
struct Atoms (IntoAtoms)
{
	Atom[ATOMS_CAPACITY] items;
	usz len;
}

<* Number of atoms. Rust: `Deref<Target = [Atom]>::len`. *>
fn usz Atoms.length(&self) @operator(len) => self.len;
<* The atom at `i`. *>
fn Atom* Atoms.get(&self, usz i) @operator(&[]) => &self.items[i];
<* The atom at `i`. *>
fn Atom Atoms.get_value(&self, usz i) @operator([]) => self.items[i];
<* The atoms as a slice. Rust: `Deref<Target = [Atom]>`. *>
fn Atom[] Atoms.as_slice(&self) => self.items[:self.len];

<*
 Insert a new `Atom` at the end of the list (right side). Rust: `Atoms::push_right`.
 @require self.len < ATOMS_CAPACITY : "Atoms is full"
*>
fn void Atoms.push_right(&self, Atom atom) => self.items[self.len++] = atom;
<*
 Insert a new `Atom` at the beginning of the list (left side). Rust: `Atoms::push_left`.
 @require self.len < ATOMS_CAPACITY : "Atoms is full"
*>
fn void Atoms.push_left(&self, Atom atom)
{
	for (usz i = self.len; i > 0; i--) self.items[i] = self.items[i - 1];
	self.items[0] = atom;
	self.len++;
}
<* Extend the list of atoms by appending more atoms to the right side. Rust: `Atoms::extend_right`. *>
fn void Atoms.extend_right(&self, Atoms atoms)
{
	foreach (a : atoms.as_slice()) self.push_right(a);
}
<* Extend the list of atoms by prepending more atoms to the left side (in their order). Rust: `Atoms::extend_left`. *>
fn void Atoms.extend_left(&self, Atoms atoms)
{
	Atoms old = *self;
	*self = atoms;
	self.extend_right(old);
}
<* Add the atoms to `atoms`. Rust: `IntoAtoms::collect`. *>
fn void Atoms.collect(&self, Atoms* atoms) @dynamic => atoms.extend_right(*self);
<* A copy. Rust: `IntoAtoms::into_atoms`. *>
fn Atoms Atoms.into_atoms(&self) @dynamic => *self;

<*
 Concatenate and return the text contents: the texts of the atoms joined with spaces, else the first image alt
 text. Either way a single allocation from `allocator` that the caller frees with `text.free(allocator)`.
 Rust: `Atoms::text`.
 @return? NO_ATOM_TEXT
*>
fn String? Atoms.text(&self, Allocator allocator = tmem)
{
	DString s;
	s.init(tmem);
	bool found = false;
	foreach (&a : self.as_slice())
	{
		if (a.kind.tag != TEXT) continue;
		if (found) s.append_char(' ');
		s.append(a.kind.text.text());
		found = true;
	}
	if (found) return s.str_view().copy(allocator);
	foreach (&a : self.as_slice())
	{
		if (a.kind.tag == IMAGE && a.kind.image.has_alt_text) return a.kind.image.alt_text_.copy(allocator);
	}
	return NO_ATOM_TEXT~;
}

<*
 An id salt based on the contents of the atoms. Rust: `Atoms::salt` (an `IdSalt`).

 Useful for widgets that derive their id from their label, like `ComboBox`. This hashes the text of text atoms,
 the source of image atoms, and the `Atom.id` of any atom that has one. Other atom contents (e.g. closures) are
 ignored.
*>
fn Id Atoms.salt(&self)
{
	Id h = id::from_int(self.len);
	foreach (&a : self.as_slice())
	{
		switch (a.kind.tag)
		{
			case TEXT: h = h.with(a.kind.text.text());
			case IMAGE:
				if (a.kind.image.has_texture)
				{
					h = h.with_int(a.kind.image.texture_id.id);
				}
				else
				{
					h = h.with(a.kind.image.source.uri);
				}
			default: h = h.with_int(0xA70A);
		}
		if (a.has_id) h = h.with_int((ulong)a.id);
	}
	return h;
}

<* Do any of the atoms have `shrink` set to `true`? Rust: `Atoms::any_shrink`. *>
fn bool Atoms.any_shrink(&self)
{
	foreach (&a : self.as_slice()) if (a.shrink) return true;
	return false;
}

<* The kinds of all atoms. Rust: `Atoms::iter_kinds`. *>
fn AtomKindRefs Atoms.iter_kinds(&self)
{
	AtomKindRefs r;
	foreach (&a : self.as_slice()) r.items[r.len++] = &a.kind;
	return r;
}
<* The kinds of all atoms, to modify. Rust: `Atoms::iter_kinds_mut`. *>
fn AtomKindRefs Atoms.iter_kinds_mut(&self) => self.iter_kinds();
<* The images of the atoms. Rust: `Atoms::iter_images`. *>
fn ImageRefs Atoms.iter_images(&self)
{
	ImageRefs r;
	foreach (&a : self.as_slice()) if (a.kind.tag == IMAGE) r.items[r.len++] = &a.kind.image;
	return r;
}
<* The images of the atoms, to modify. Rust: `Atoms::iter_images_mut`. *>
fn ImageRefs Atoms.iter_images_mut(&self) => self.iter_images();
<* The texts of the atoms. Rust: `Atoms::iter_texts`. *>
fn WidgetTextRefs Atoms.iter_texts(&self)
{
	WidgetTextRefs r;
	foreach (&a : self.as_slice()) if (a.kind.tag == TEXT) r.items[r.len++] = &a.kind.text;
	return r;
}
<* The texts of the atoms, to modify. Rust: `Atoms::iter_texts_mut`. *>
fn WidgetTextRefs Atoms.iter_texts_mut(&self) => self.iter_texts();

<* Replace every atom with `f(atom, user)`. Rust: `Atoms::map_atoms`. *>
fn void Atoms.map_atoms(&self, AtomMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) *a = f(*a, user);
}
<* Replace every atom kind with `f(kind, user)`. Rust: `Atoms::map_kind`. *>
fn void Atoms.map_kind(&self, AtomKindMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) a.kind = f(a.kind, user);
}
<* Replace every image with `f(image, user)`. Rust: `Atoms::map_images`. *>
fn void Atoms.map_images(&self, ImageMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) if (a.kind.tag == IMAGE) a.kind.image = f(a.kind.image, user);
}
<* Replace every text with `f(text, user)`. Rust: `Atoms::map_texts`. *>
fn void Atoms.map_texts(&self, WidgetTextMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) if (a.kind.tag == TEXT) a.kind.text = f(a.kind.text, user);
}

<* Maps an atom (`Atoms.map_atoms`). *>
alias AtomMapFn = fn Atom(Atom atom, void* user);
<* Maps an atom kind (`Atoms.map_kind`). *>
alias AtomKindMapFn = fn AtomKind(AtomKind kind, void* user);
<* Maps an image (`Atoms.map_images`). *>
alias ImageMapFn = fn Image(Image image, void* user);
<* Maps a text (`Atoms.map_texts`). *>
alias WidgetTextMapFn = fn WidgetText(WidgetText text, void* user);

<* NO_ATOM_TEXT: no atom has text or alt text (Rust: `Atoms::text` returning `None`). *>
excuse NO_ATOM_TEXT;

<* Constructors of `Atoms` (Rust: `Atoms::...`). *>
module egui::atoms;
import egui, emath, ecolor, epaint;

<*
 Atoms from any number of values (see the module docs: strings, rich text, images, atoms, `Atoms`, ...).
 Rust: `Atoms::new(impl IntoAtoms)` with tuples.
*>
macro Atoms new(...)
{
	Atoms atoms;
	$for var $i = 0; $i < $vaarg.len; $i++:
		@push(&atoms, $vaarg[$i]);
	$endfor
	return atoms;
}

<* Add one value (an `Atoms` is appended whole). Rust: `IntoAtoms::collect`. *>
macro void @push(Atoms* atoms, x)
{
	$if $Typeof(x)::typeid == Atoms::typeid:
		atoms.extend_right(x);
	$else
		atoms.push_right(atom::from(x));
	$endif
}

<* Atoms from a slice of atoms. Rust: `From<&[T]>` / `FromIterator`. *>
fn Atoms from_slice(Atom[] atoms)
{
	Atoms a;
	foreach (x : atoms) a.push_right(x);
	return a;
}

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// ContainerAtom, SizedContainerAtom (atomics/container_atom.rs)

<* An id with its rect. *>
struct IdRect
{
	Id id;
	Rect rect;
}

<*
 The custom atom rects collected while painting (rects of the atoms with an id), keyed by atom id.
 There should rarely be more than one. Rust: `egui::CustomRects` (a `SmallVec<[(IdSalt, Rect); 1]>`).
*>
struct CustomRects
{
	IdRect[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of rects. *>
fn usz CustomRects.length(&self) @operator(len) => self.len;
<* The rect at `i`. *>
fn IdRect CustomRects.get(&self, usz i) @operator([]) => self.items[i];
<* As a slice. *>
fn IdRect[] CustomRects.as_slice(&self) => self.items[:self.len];

<*
 Describes how a set of `Atom`s is laid out (in a row or column, inside a frame) and painted.
 Rust: `egui::ContainerAtom`.

 This is the container part of an atom-based widget: it owns the `Atoms`, the `Frame` painted around them, the
 sizing constraints (`min_size_` / `max_size_`), the gap between atoms, alignment and text styling. It knows
 nothing about how the widget is shown inside a `Ui` (that is the job of `WidgetAtom`, which wraps a
 `ContainerAtom` and adds an `Id` and a `Sense`).

 Painting the atoms is split in two phases: `measure` calculates sizes, converts texts to `Galley`s and returns a
 `SizedContainerAtom`; `SizedContainerAtom.paint_at` paints the `Frame`, calculates individual `Atom` positions
 and paints each single atom.

 Make one with `container_atom::new(...)` (the zero value has a zero `max_size_`).
*>
struct ContainerAtom
{
	inline Atoms atoms;            // the atoms (Rust: `Deref<Target = Atoms>`)
	bool has_gap;                  // is `gap_` set
	float gap_;                    // space between atoms; default `spacing.icon_spacing`
	Frame frame_;                  // frame around the atoms
	bool has_fallback_text_color;  // is `fallback_text_color_` set
	Color32 fallback_text_color_;  // color of text without its own; default `visuals.text_color()`
	bool has_fallback_font;        // is `fallback_font_` set
	FontSelection fallback_font_;  // font of text without its own
	Vec2 min_size_;                // smallest size
	Vec2 max_size_;                // largest size
	bool has_wrap_mode;            // is `wrap_mode_` set
	TextWrapMode wrap_mode_;       // default `ui.wrap_mode()`
	bool has_align2;               // is `align2_` set
	Align2 align2_;                // alignment of the atoms; default the layout's
	Direction direction_;          // direction of the row
}

<* Set the gap between atoms. Default: `Spacing.icon_spacing`. Rust: `ContainerAtom::gap`. *>
fn ContainerAtom ContainerAtom.gap(self, float gap) { self.has_gap = true; self.gap_ = gap; return self; }
<* Set the gap between atoms if no gap has been set yet. Rust: `ContainerAtom::fallback_gap`. *>
fn ContainerAtom ContainerAtom.fallback_gap(self, float gap) => self.has_gap ? self : self.gap(gap);
<* Set the direction the atoms are laid out along. Rust: `ContainerAtom::direction`. *>
fn ContainerAtom ContainerAtom.direction(self, Direction direction) { self.direction_ = direction; return self; }
<* Set the `Frame` around the atoms. Rust: `ContainerAtom::frame`. *>
fn ContainerAtom ContainerAtom.frame(self, Frame frame) { self.frame_ = frame; return self; }
<* Set the fallback (default) text color, for text without its own. Default: `Visuals.text_color`. Rust: `ContainerAtom::fallback_text_color`. *>
fn ContainerAtom ContainerAtom.fallback_text_color(self, Color32 color) { self.has_fallback_text_color = true; self.fallback_text_color_ = color; return self; }
<* Set the fallback (default) font, for text without its own. Rust: `ContainerAtom::fallback_font`. *>
fn ContainerAtom ContainerAtom.fallback_font(self, FontSelection font) { self.has_fallback_font = true; self.fallback_font_ = font; return self; }
<*
 Set the minimum size of the widget. Rust: `ContainerAtom::min_size`.

 This will find and expand atoms with `grow: true`. If there are no growable atoms then everything will be
 left-aligned.
*>
fn ContainerAtom ContainerAtom.min_size(self, Vec2 size) { self.min_size_ = size; return self; }
<* Set the maximum size of the widget. By default, the size is limited by the available size in the `Ui`. Rust: `ContainerAtom::max_size`. *>
fn ContainerAtom ContainerAtom.max_size(self, Vec2 size) { self.max_size_ = size; return self; }
<* Set the maximum width of the widget. By default, the width is limited by the available width in the `Ui`. Rust: `ContainerAtom::max_width`. *>
fn ContainerAtom ContainerAtom.max_width(self, float width) { self.max_size_.x = width; return self; }
<* Set the maximum height of the widget. By default, the height is limited by the available height in the `Ui`. Rust: `ContainerAtom::max_height`. *>
fn ContainerAtom ContainerAtom.max_height(self, float height) { self.max_size_.y = height; return self; }
<*
 Set the `TextWrapMode` for the `Atom` marked as `shrink`. Rust: `ContainerAtom::wrap_mode`.

 Only a single `Atom` may shrink. If this (or `ui.wrap_mode()`) is not EXTEND and no item is set to shrink, the
 first (left-most) TEXT atom will be set to shrink.
*>
fn ContainerAtom ContainerAtom.wrap_mode(self, TextWrapMode wrap_mode) { self.has_wrap_mode = true; self.wrap_mode_ = wrap_mode; return self; }
<*
 Set the `Align2` of the atoms. Rust: `ContainerAtom::align2`.

 This will align the `Atom`s within the `Rect` returned by `Ui.allocate_space`. The default is chosen based on
 the `Ui`s `Layout`.
*>
fn ContainerAtom ContainerAtom.align2(self, Align2 align2) { self.has_align2 = true; self.align2_ = align2; return self; }

<* The `(main, cross)` axis indices for `direction`, for indexing a `Vec2` (0 = x, 1 = y). *>
fn int[2] atom_main_cross_axis(Direction direction) @private => direction.is_horizontal() ? { 0, 1 } : { 1, 0 };
<* Build a `Vec2` from `main`/`cross` components for `direction`. *>
fn Vec2 atom_main_cross_vec(Direction direction, float main, float cross) @private
	=> direction.is_horizontal() ? (Vec2){ main, cross } : (Vec2){ cross, main };
<* Build a cell `Rect` spanning `aligned_rect` fully on the cross axis and `[min_main, max_main]` along the main axis. *>
fn Rect atom_main_cross_rect(Direction direction, Rect aligned_rect, float min_main, float max_main) @private
	=> direction.is_horizontal()
		? rect::from_min_max({ min_main, aligned_rect.min.y }, { max_main, aligned_rect.max.y })
		: rect::from_min_max({ aligned_rect.min.x, min_main }, { aligned_rect.max.x, max_main });

<* The total margin (inner + stroke + outer) of a frame on each side. Rust: `Frame::total_margin`. *>
fn MarginF32 atom_frame_total_margin(Frame* frame) @private
{
	float w = frame.stroke_.width;
	return {
		(float)frame.inner_margin_.left + w + (float)frame.outer_margin_.left,
		(float)frame.inner_margin_.right + w + (float)frame.outer_margin_.right,
		(float)frame.inner_margin_.top + w + (float)frame.outer_margin_.top,
		(float)frame.inner_margin_.bottom + w + (float)frame.outer_margin_.bottom,
	};
}

<* Paint the frame around `content_rect` (shadow, fill and stroke). Rust: `Frame::paint`. *>
fn void atom_frame_paint(Painter* painter, Frame* frame, Rect content_rect) @private
{
	float w = frame.stroke_.width;
	Rect widget_rect = frame.inner_margin_.expand_rect(content_rect).expand(w);
	if (frame.shadow_ != epaint::SHADOW_NONE) painter.add(shape::from(frame.shadow_.as_shape(widget_rect, frame.corner_radius_)));
	if (frame.fill_.a == 0 && (w <= 0 || frame.stroke_.color.a == 0)) return;
	painter.add(shape::rect(widget_rect, frame.corner_radius_, frame.fill_, frame.stroke_, INSIDE));
}

<*
 Measure the atoms (sizing only) for `available_size`, without allocating space or interacting.
 Rust: `ContainerAtom::measure`.

 This converts texts to `Galley`s and calculates sizes, but it does not call `Ui.allocate_space` (so the parent
 cursor is left untouched) nor `Ui.interact`. Use the returned `SizedContainerAtom` to paint at an arbitrary
 `Rect` via `SizedContainerAtom.paint_at`. This is what makes it possible to nest one atom-based widget inside
 another.

 `available_size` is the space available to the whole widget (frame included); it is clamped by
 `max_size_`/`min_size_`, exactly like `WidgetAtom.allocate` does with `Ui.available_size`.
*>
fn SizedContainerAtom ContainerAtom.measure(&self, Ui* ui, Vec2 available_size)
{
	Atoms atoms = self.atoms;
	FontSelection fallback_font = self.has_fallback_font ? self.fallback_font_ : font_selection::default_();
	TextWrapMode wrap_mode = self.has_wrap_mode ? self.wrap_mode_ : ui.wrap_mode();
	if (wrap_mode != EXTEND && !atoms.any_shrink())
	{
		foreach (&a : atoms.as_slice())
		{
			if (a.kind.tag == TEXT)
			{
				a.shrink = true; // makes the text truncate or wrap, depending on wrap_mode
				break;
			}
		}
	}
	Color32 fallback_text_color = self.has_fallback_text_color ? self.fallback_text_color_ : ui.style.visuals.text_color();
	float gap = self.has_gap ? self.gap_ : ui.style.spacing.icon_spacing;
	Vec2 max_size = self.max_size_;
	Direction direction = self.direction_;
	if (direction.is_horizontal())
	{
		if (ui.placer.layout.horizontal_justify()) max_size.x = float::inf;
	}
	else if (ui.placer.layout.vertical_justify())
	{
		max_size.y = float::inf;
	}
	available_size = math::max(math::min(available_size, max_size), self.min_size_);
	MarginF32 margin = atom_frame_total_margin(&self.frame_);
	Vec2 available_inner_size = available_size - margin.sum();
	int[2] axes = atom_main_cross_axis(direction);
	int main_axis = axes[0];
	int cross_axis = axes[1];

	SizedContainerAtom sized = {
		.frame = self.frame_,
		.fallback_text_color = fallback_text_color,
		.align2 = self.has_align2 ? self.align2_ : ui.placer.layout.align2(),
		.gap = gap,
		.direction = direction,
	};
	float inner_main = 0;
	float intrinsic_main = 0;
	float intrinsic_cross = 0;
	float cross_size = 0;
	if (atoms.len > 1)
	{
		float gap_space = gap * (float)(atoms.len - 1);
		inner_main += gap_space;
		intrinsic_main += gap_space;
	}
	Id auto_id = ui.next_auto_id();
	bool has_shrink = false;
	usz shrink_index;
	foreach (idx, &item : atoms.as_slice())
	{
		if (item.kind.tag == WIDGET && !item.kind.widget.has_id)
		{
			item.kind.widget.has_id = true;
			item.kind.widget.id_ = auto_id.with_int((ulong)idx);
		}
		if (item.grow) sized.grow_count++;
		if (item.shrink && !has_shrink)
		{
			has_shrink = true;
			shrink_index = (usz)idx;
			sized.sized_atoms[sized.len++] = {}; // placeholder, sized below
			continue;
		}
		SizedAtom s = item.into_sized(ui, available_inner_size, &wrap_mode, fallback_font);
		inner_main += s.size[main_axis];
		intrinsic_main += s.intrinsic_size[main_axis];
		cross_size = math::max(cross_size, s.size[cross_axis]);
		intrinsic_cross = math::max(intrinsic_cross, s.intrinsic_size[cross_axis]);
		sized.sized_atoms[sized.len++] = s;
	}
	if (has_shrink)
	{
		Vec2 avail = atom_main_cross_vec(direction, available_inner_size[main_axis] - inner_main, available_inner_size[cross_axis]);
		SizedAtom s = atoms.items[shrink_index].into_sized(ui, avail, &wrap_mode, fallback_font);
		inner_main += s.size[main_axis];
		intrinsic_main += s.intrinsic_size[main_axis];
		cross_size = math::max(cross_size, s.size[cross_axis]);
		intrinsic_cross = math::max(intrinsic_cross, s.intrinsic_size[cross_axis]);
		sized.sized_atoms[shrink_index] = s;
	}
	sized.inner_size = atom_main_cross_vec(direction, inner_main, cross_size);
	sized.outer_size = math::max(sized.inner_size + margin.sum(), self.min_size_);
	sized.intrinsic_size = math::max(atom_main_cross_vec(direction, intrinsic_main, intrinsic_cross) + margin.sum(), self.min_size_);
	return sized;
}

<*
 A measured `ContainerAtom`, ready to be painted at a `Rect`. Rust: `egui::SizedContainerAtom`.

 Produced by `ContainerAtom.measure`. It has not yet allocated space or interacted, so it can be painted at an
 arbitrary `Rect` via `paint_at`. This is what lets one atom-based widget be nested inside another. To allocate
 space and interact, wrap it in a `SizedWidgetAtom` (or measure a `WidgetAtom` directly).
*>
struct SizedContainerAtom
{
	<* The total widget size we'll request, including the frame margin. Used to allocate space. Actual allocated size may be different. *>
	Vec2 outer_size;        // size including the frame
	<* The size of the inner content, before any growing. *>
	Vec2 inner_size;        // size of the atoms
	<* The contents. *>
	SizedAtom[ATOMS_CAPACITY] sized_atoms;
	usz len;                // number of `sized_atoms`
	<* The `Frame` painted around the contents. *>
	Frame frame;            // the frame
	<* The fallback (default) text color. *>
	Color32 fallback_text_color; // color of text without its own
	<* The intrinsic (un-wrapped, un-grown) size, including margin. *>
	Vec2 intrinsic_size;    // size it would like
	<* How many atoms were marked as `grow`? *>
	usz grow_count;         // number of growing atoms
	<* How will all the atoms be aligned within the allocated rect? *>
	Align2 align2;          // alignment of the atoms
	<* The gap between each `Atom`. *>
	float gap;              // space between atoms
	<* The axis the atoms are laid out along. The main axis carries `grow`/`shrink`/`gap`. *>
	Direction direction;    // direction of the row
	<* Text is painted a second time this far to the right, emulating a bolder font (styling framework; 0 = off). *>
	float faux_bold;
}

<* Pointers to sized atom kinds; usable with `foreach`. *>
struct SizedAtomKindRefs
{
	SizedAtomKind*[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of items. *>
fn usz SizedAtomKindRefs.length(&self) @operator(len) => self.len;
<* The item at `i`. *>
fn SizedAtomKind* SizedAtomKindRefs.get(&self, usz i) @operator([]) => self.items[i];

<* Galleys of sized text atoms; usable with `foreach`. *>
struct GalleyRefs
{
	Galley**[ATOMS_CAPACITY] items;
	usz len;
}
<* Number of items. *>
fn usz GalleyRefs.length(&self) @operator(len) => self.len;
<* The item at `i` (a pointer to the atom's galley pointer, to replace it). *>
fn Galley** GalleyRefs.get(&self, usz i) @operator([]) => self.items[i];

<* The sized atoms as a slice. Rust: `Deref<Target = [SizedAtom]>`. *>
fn SizedAtom[] SizedContainerAtom.as_slice(&self) => self.sized_atoms[:self.len];
<* The kinds of the sized atoms. Rust: `SizedContainerAtom::iter_kinds`. *>
fn SizedAtomKindRefs SizedContainerAtom.iter_kinds(&self)
{
	SizedAtomKindRefs r;
	foreach (&a : self.as_slice()) r.items[r.len++] = &a.kind;
	return r;
}
<* The kinds of the sized atoms, to modify. Rust: `SizedContainerAtom::iter_kinds_mut`. *>
fn SizedAtomKindRefs SizedContainerAtom.iter_kinds_mut(&self) => self.iter_kinds();
<* The images. Rust: `SizedContainerAtom::iter_images`. *>
fn ImageRefs SizedContainerAtom.iter_images(&self)
{
	ImageRefs r;
	foreach (&a : self.as_slice()) if (a.kind.tag == IMAGE) r.items[r.len++] = &a.kind.image;
	return r;
}
<* The images, to modify. Rust: `SizedContainerAtom::iter_images_mut`. *>
fn ImageRefs SizedContainerAtom.iter_images_mut(&self) => self.iter_images();
<* The galleys of the texts. Rust: `SizedContainerAtom::iter_texts`. *>
fn GalleyRefs SizedContainerAtom.iter_texts(&self)
{
	GalleyRefs r;
	foreach (&a : self.as_slice()) if (a.kind.tag == TEXT) r.items[r.len++] = &a.kind.galley;
	return r;
}
<* The galleys of the texts, to replace. Rust: `SizedContainerAtom::iter_texts_mut`. *>
fn GalleyRefs SizedContainerAtom.iter_texts_mut(&self) => self.iter_texts();
<* Replace every kind with `f(kind, user)`. Rust: `SizedContainerAtom::map_kind`. *>
fn void SizedContainerAtom.map_kind(&self, SizedAtomKindMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) a.kind = f(a.kind, user);
}
<* Replace every image with `f(image, user)`. Rust: `SizedContainerAtom::map_images`. *>
fn void SizedContainerAtom.map_images(&self, ImageMapFn f, void* user = null)
{
	foreach (&a : self.as_slice()) if (a.kind.tag == IMAGE) a.kind.image = f(a.kind.image, user);
}

<* Maps a sized atom kind (`SizedContainerAtom.map_kind`). *>
alias SizedAtomKindMapFn = fn SizedAtomKind(SizedAtomKind kind, void* user);

<*
 Paint the `Frame` and individual `Atom`s within `rect`. Rust: `SizedContainerAtom::paint_at`.

 `rect` is the full widget rect (frame included). For a top-level layout this is `response.rect`; when nested, the
 parent passes the cell rect it computed.

 Returns the `CustomRects` collected from `atom::custom` atoms (the rects of atoms with an id), so the caller can
 build a `WidgetAtomResponse`.
*>
fn CustomRects SizedContainerAtom.paint_at(&self, Ui* ui, Rect rect)
{
	MarginF32 margin = atom_frame_total_margin(&self.frame);
	Rect inner_rect = rect::from_min_max(rect.min + margin.left_top(), rect.max - margin.right_bottom());
	atom_frame_paint(&ui.painter, &self.frame, inner_rect);
	int[2] axes = atom_main_cross_axis(self.direction);
	int main_axis = axes[0];
	int cross_axis = axes[1];
	float main_to_fill = inner_rect.size()[main_axis];
	float inner_main = self.inner_size[main_axis];
	float extra_space = math::max(main_to_fill - inner_main, 0.0f);
	float grow_main = self.grow_count > 0 ? math::max(extra_space / (float)self.grow_count, 0.0f).floor_ui() : 0.0f;
	float block_main = self.grow_count > 0 ? main_to_fill : inner_main;
	Vec2 block_size = atom_main_cross_vec(self.direction, block_main, self.inner_size[cross_axis]);
	Rect aligned_rect = self.align2.align_size_within_rect(block_size, inner_rect);
	bool reverse = self.direction == RIGHT_TO_LEFT || self.direction == BOTTOM_UP;
	float cursor = aligned_rect.min[main_axis];
	CustomRects custom_rects;
	for (usz n = 0; n < self.len; n++)
	{
		SizedAtom* sized = &self.sized_atoms[reverse ? self.len - 1 - n : n];
		Vec2 size = sized.size;
		float growth = sized.is_grow() ? grow_main : 0.0f;
		float atom_main = size[main_axis] + growth;
		Rect cell = atom_main_cross_rect(self.direction, aligned_rect, cursor, cursor + atom_main);
		cursor += atom_main + self.gap;
		Rect item_rect = sized.align.align_size_within_rect(size, cell);
		if (sized.has_id) custom_rects.items[custom_rects.len++] = { sized.id, item_rect };
		switch (sized.kind.tag)
		{
			case TEXT:
				Galley* galley = sized.kind.galley;
				Pos2 text_pos = sized.align.align_size_within_rect(galley.size(), item_rect).min - galley.rect.min;
				ui.painter.galley(text_pos, galley, self.fallback_text_color);
				if (self.faux_bold > 0) ui.painter.galley(text_pos + (Vec2){ self.faux_bold, 0 }, galley, self.fallback_text_color);
			case IMAGE:
				sized.kind.image.paint_at(ui, item_rect);
			case PAINT:
				sized.kind.paint_(ui, { item_rect, self.fallback_text_color }, sized.kind.user);
			case WIDGET:
				sized.kind.widget.paint_at(ui, cell);
			case CONTAINER:
				sized.kind.container.paint_at(ui, cell);
			case EMPTY:
			case CLOSURE:
				break;
		}
	}
	return custom_rects;
}

<* Constructors of `ContainerAtom` (Rust: `ContainerAtom::...`). *>
module egui::container_atom;
import egui, emath, ecolor, epaint;

<* A container of the given atoms (see `atoms::new`). Rust: `ContainerAtom::new`. *>
macro ContainerAtom new(...) => from_atoms(atoms::new(...$vaarg));
<* A container of `atoms`. Rust: `ContainerAtom::new(atoms)`. *>
fn ContainerAtom from_atoms(Atoms atoms) => { .atoms = atoms, .max_size_ = { float::inf, float::inf }, .direction_ = LEFT_TO_RIGHT };

module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// WidgetAtom and friends (atomics/widget_atom.rs)

<*
 An atom-based widget: a `ContainerAtom` plus everything needed to show it inside a `Ui` (it allocates space,
 senses interaction and paints its atoms). Rust: `egui::WidgetAtom`.

 The `ContainerAtom` defines how the `Atom`s are laid out and painted (frame, sizes, gap, alignment). The
 `WidgetAtom` wraps it and adds the `Id` and `Sense` used to allocate a `Response` and interact. This is used
 internally by widgets like `Button` and `Checkbox`, and you can use it to make your own widgets.

 Painting can be split in two phases: `allocate` measures the `ContainerAtom` (see `ContainerAtom.measure`),
 allocates a `Response` and returns an `AllocatedWidgetAtom`; `AllocatedWidgetAtom.paint` paints the `Frame` and
 each single atom. You can use this to first allocate a response and then modify, e.g., the `Frame` on the
 `AllocatedWidgetAtom` for interaction styling.

 Make one with `widget_atom::new(...)`.
*>
struct WidgetAtom (Widget)
{
	inline ContainerAtom container;  // the atoms and their layout (Rust: `Deref<Target = ContainerAtom>`)
	bool has_id;                     // is `id_` set
	Id id_;                          // default: the next auto id
	Sense sense_;                    // what it reacts to (default hover)
	bool selectable_;                // text can be selected (adds click-and-drag sense)
}

<* Set the `Id` used to allocate a `Response`. Rust: `WidgetAtom::id`. *>
fn WidgetAtom WidgetAtom.id(self, Id id) { self.has_id = true; self.id_ = id; return self; }
<* Set the `Sense` used when allocating the `Response`. Rust: `WidgetAtom::sense`. *>
fn WidgetAtom WidgetAtom.sense(self, Sense sense) { self.sense_ = sense; return self; }
<* Make the text selectable with the mouse (only the sense: text selection is not ported). Rust: `WidgetAtom::selectable`. *>
fn WidgetAtom WidgetAtom.selectable(self, bool selectable) { self.selectable_ = selectable; return self; }
<* Set the gap between atoms. Default: `Spacing.icon_spacing`. Rust: `WidgetAtom::gap`. *>
fn WidgetAtom WidgetAtom.gap(self, float gap) { self.container = self.container.gap(gap); return self; }
<* Set the gap between atoms if no gap has been set yet. Rust: `WidgetAtom::fallback_gap`. *>
fn WidgetAtom WidgetAtom.fallback_gap(self, float gap) { self.container = self.container.fallback_gap(gap); return self; }
<* Set the direction the atoms are laid out along. Rust: `WidgetAtom::direction`. *>
fn WidgetAtom WidgetAtom.direction(self, Direction direction) { self.container = self.container.direction(direction); return self; }
<* Set the `Frame` around the atoms. Rust: `WidgetAtom::frame`. *>
fn WidgetAtom WidgetAtom.frame(self, Frame frame) { self.container = self.container.frame(frame); return self; }
<* Set the fallback (default) text color, for text without its own. Default: `Visuals.text_color`. Rust: `WidgetAtom::fallback_text_color`. *>
fn WidgetAtom WidgetAtom.fallback_text_color(self, Color32 color) { self.container = self.container.fallback_text_color(color); return self; }
<* Set the fallback (default) font, for text without its own. Rust: `WidgetAtom::fallback_font`. *>
fn WidgetAtom WidgetAtom.fallback_font(self, FontSelection font) { self.container = self.container.fallback_font(font); return self; }
<*
 Set the minimum size of the widget. Rust: `WidgetAtom::min_size`.

 This will find and expand atoms with `grow: true`. If there are no growable atoms then everything will be
 left-aligned.
*>
fn WidgetAtom WidgetAtom.min_size(self, Vec2 size) { self.container = self.container.min_size(size); return self; }
<* Set the maximum size of the widget. By default, the size is limited by the available size in the `Ui`. Rust: `WidgetAtom::max_size`. *>
fn WidgetAtom WidgetAtom.max_size(self, Vec2 size) { self.container = self.container.max_size(size); return self; }
<* Set the maximum width of the widget. By default, the width is limited by the available width in the `Ui`. Rust: `WidgetAtom::max_width`. *>
fn WidgetAtom WidgetAtom.max_width(self, float width) { self.container = self.container.max_width(width); return self; }
<* Set the maximum height of the widget. By default, the height is limited by the available height in the `Ui`. Rust: `WidgetAtom::max_height`. *>
fn WidgetAtom WidgetAtom.max_height(self, float height) { self.container = self.container.max_height(height); return self; }
<*
 Set the `TextWrapMode` for the `Atom` marked as `shrink`. Rust: `WidgetAtom::wrap_mode`.

 Only a single `Atom` may shrink. If this (or `ui.wrap_mode()`) is not EXTEND and no item is set to shrink, the
 first (left-most) TEXT atom will be set to shrink.
*>
fn WidgetAtom WidgetAtom.wrap_mode(self, TextWrapMode wrap_mode) { self.container = self.container.wrap_mode(wrap_mode); return self; }
<*
 Set the `Align2` of the atoms. Rust: `WidgetAtom::align2`.

 This will align the `Atom`s within the `Rect` returned by `Ui.allocate_space`. The default is chosen based on
 the `Ui`s `Layout`.
*>
fn WidgetAtom WidgetAtom.align2(self, Align2 align2) { self.container = self.container.align2(align2); return self; }

<* `allocate` and `AllocatedWidgetAtom.paint` in one go: allocate, interact and paint. Rust: `WidgetAtom::show`. *>
fn WidgetAtomResponse WidgetAtom.show(&self, Ui* ui) => self.allocate(ui).paint(ui);

<*
 Measure the atoms (sizing only) for `available_size`, without allocating space or interacting.
 Rust: `WidgetAtom::measure`.

 This resolves the `Id` and measures the `ContainerAtom` (see `ContainerAtom.measure`), but unlike `allocate` it
 does not call `Ui.allocate_space` nor `Ui.interact`. Use the returned `SizedWidgetAtom` to allocate later via
 `SizedWidgetAtom.allocate`, or to paint at an arbitrary `Rect` via `SizedWidgetAtom.paint_at`.

 `available_size` is the space available to the whole widget (frame included); it is clamped by the max and min
 size, exactly like `allocate` does with `Ui.available_size`.
*>
fn SizedWidgetAtom WidgetAtom.measure(&self, Ui* ui, Vec2 available_size)
{
	Sense sense = self.sense_;
	if (self.selectable_)
	{
		Sense select = SENSE_CLICK_AND_DRAG;
		select.focusable = false;
		sense = sense.union_(select);
	}
	Id id = self.has_id ? self.id_ : ui.next_auto_id();
	return { self.container.measure(ui, available_size), id, sense, self.selectable_ };
}

<*
 Calculate sizes (for the available size), create `Galley`s and allocate a `Response`. Rust: `WidgetAtom::allocate`.

 Use the returned `AllocatedWidgetAtom` for painting.
*>
fn AllocatedWidgetAtom WidgetAtom.allocate(&self, Ui* ui)
{
	SizedWidgetAtom sized = self.measure(ui, ui.available_size());
	return sized.allocate(ui);
}

<* Show it. Rust: `impl Widget for WidgetAtom`. *>
fn Response WidgetAtom.ui(&self, Ui* ui) @dynamic => self.show(ui).response;

<*
 A measured `WidgetAtom`: a `SizedContainerAtom` plus the `Id` and `Sense` needed to allocate a `Response`.
 Rust: `egui::SizedWidgetAtom`.

 Produced by `WidgetAtom.measure`. Unlike `AllocatedWidgetAtom`, it has not yet allocated space or interacted.
 Call `allocate` to do so, or `paint_at` to interact and paint at an arbitrary `Rect` (used when nesting one
 atom-based widget inside another).
*>
struct SizedWidgetAtom
{
	<* The measured container. *>
	inline SizedContainerAtom container;  // Rust: `Deref<Target = SizedContainerAtom>`
	<* The `Id` used to `Ui.interact` when this widget is allocated / painted. *>
	Id id;
	<* The `Sense` used to `Ui.interact` when this widget is allocated / painted. *>
	Sense sense;
	bool selectable;
}

<* Allocate space in `ui` and interact, producing an `AllocatedWidgetAtom` ready for painting. Rust: `SizedWidgetAtom::allocate`. *>
fn AllocatedWidgetAtom SizedWidgetAtom.allocate(&self, Ui* ui)
{
	Rect rect = ui.allocate_space(self.container.outer_size);
	Response response = ui.interact(rect, self.id, self.sense);
	response.set_intrinsic_size(self.container.intrinsic_size);
	return { self.container, self.selectable, response };
}

<*
 Interact at `rect` and paint the `Frame` and atoms there. Rust: `SizedWidgetAtom::paint_at`.

 Unlike `allocate` this does not call `Ui.allocate_space`; it interacts at the given `rect` using this widget's
 `Id` and `Sense`. This is used when nesting one atom-based widget inside another.
*>
fn WidgetAtomResponse SizedWidgetAtom.paint_at(&self, Ui* ui, Rect rect)
{
	Response response = ui.interact(rect, self.id, self.sense);
	return { response, self.container.paint_at(ui, rect) };
}

<*
 Instructions for painting a `WidgetAtom` (an allocated `WidgetAtom`, ready to paint).
 Rust: `egui::AllocatedWidgetAtom`.

 This is a `SizedContainerAtom` that has additionally allocated space and interacted, producing a `Response`.
*>
struct AllocatedWidgetAtom
{
	<* The measured container. *>
	inline SizedContainerAtom container;  // Rust: `Deref<Target = SizedContainerAtom>`
	bool selectable;
	Response response;
}

<* Paint the `Frame` and individual `Atom`s at the allocated `Response`'s rect. Rust: `AllocatedWidgetAtom::paint`. *>
fn WidgetAtomResponse AllocatedWidgetAtom.paint(&self, Ui* ui) => { self.response, self.container.paint_at(ui, self.response.rect) };

<*
 Response from a `WidgetAtom.show` or `AllocatedWidgetAtom.paint`, with the rects of atoms that have an id.
 Rust: `egui::WidgetAtomResponse`.

 Use `rect` to get the response rects from `atom::custom`.
*>
struct WidgetAtomResponse
{
	inline Response response;   // Rust: `Deref<Target = Response>`
	CustomRects custom_rects_;  // rects of the atoms with an id
}

<* The rects of the atoms with an id. Rust: `WidgetAtomResponse::custom_rects`. *>
fn IdRect[] WidgetAtomResponse.custom_rects(&self) => self.custom_rects_.as_slice();

<*
 The rect of the atom with this id. Rust: `WidgetAtomResponse::rect`.

 Use this together with `atom::custom` to add custom painting / child widgets.

 NOTE: Don't force-unwrap rects, they might be missing when the widget is not visible.
 @return? NO_ATOM_RECT
*>
fn Rect? WidgetAtomResponse.rect(&self, Id id)
{
	foreach (r : self.custom_rects_.as_slice()) if (r.id == id) return r.rect;
	return NO_ATOM_RECT~;
}

<* NO_ATOM_RECT: no atom with this id was painted. *>
excuse NO_ATOM_RECT;

<* `AtomLayout` was split into `WidgetAtom` (id, sense, allocation) and `ContainerAtom` (layout and painting). `WidgetAtom` is the direct replacement. Rust: deprecated alias `AtomLayout`. *>
alias AtomLayout = WidgetAtom;
<* `SizedAtomLayout` was split into `SizedWidgetAtom` (id, sense) and `SizedContainerAtom` (the measured contents). `SizedWidgetAtom` is the direct replacement. Rust: deprecated alias `SizedAtomLayout`. *>
alias SizedAtomLayout = SizedWidgetAtom;
<* Renamed to `AllocatedWidgetAtom`. Rust: deprecated alias `AllocatedAtomLayout`. *>
alias AllocatedAtomLayout = AllocatedWidgetAtom;
<* Renamed to `WidgetAtomResponse`. Rust: deprecated alias `AtomLayoutResponse`. *>
alias AtomLayoutResponse = WidgetAtomResponse;

<* Constructors of `WidgetAtom` (Rust: `WidgetAtom::...`). *>
module egui::widget_atom;
import egui, emath, ecolor, epaint;

<* A widget of the given atoms (see `atoms::new`), sensing hover. Rust: `WidgetAtom::new`. *>
macro WidgetAtom new(...) => from_atoms(atoms::new(...$vaarg));
<* A widget of `atoms`. Rust: `WidgetAtom::new(atoms)`. *>
fn WidgetAtom from_atoms(Atoms atoms) => { .container = container_atom::from_atoms(atoms), .sense_ = egui::SENSE_HOVER };
<* Rust: `WidgetAtom::default`. *>
fn WidgetAtom default_() => from_atoms({});

<* Constructors of `WidgetAtomResponse`. *>
module egui::widget_atom_response;
import egui, emath, ecolor, epaint;
<* A response without custom rects. Rust: `WidgetAtomResponse::empty`. *>
fn WidgetAtomResponse empty(Response response) => { .response = response };
