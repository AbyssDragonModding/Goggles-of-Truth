<*
 egui: an immediate mode GUI library (port of the Rust crate `egui`).

 Usage, from an integration such as eframe:

   ctx.begin_pass(&raw_input);
   panel::central().show(ctx, fn (Ui* ui, void* app) { ui.label("Hello"); }, app);
   FullOutput output = ctx.end_pass();

 Rust closures (`|ui| { ... }`) become C3 lambdas `fn (Ui* ui, void* user) { ... }`. Lambdas
 do not capture, so state is passed through the `user` pointer given alongside the lambda.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map;
import std::hash::fnv64a;

<*
 A (hopefully) unique identity within this application: a stable identifier for widgets, windows and their state
 across frames.

 egui tracks widgets frame-to-frame using `Id`s.
 For instance, if you start dragging a slider one frame, egui stores
 the slider's `Id` as the current active id so that next frame when
 you move the mouse the same slider changes, even if the mouse has
 moved outside the slider.
 For some widgets `Id`s are also used to persist some state about the
 widgets, such as Window position or whether or not a collapsing header region is open.

 This implies that the `Id`s must be "globally" unique (unique within the running app).

 For simple things like sliders and buttons that don't have any memory and
 don't move we can use the location of the widget as a source of identity.
 For instance, a slider only needs a unique and persistent ID while you are
 dragging the slider. As long as it is still while moving, that is fine.

 For things that need to persist state even after moving (windows, collapsing headers)
 the location of the widgets is obviously not good enough. For instance,
 a collapsing region needs to remember whether or not it is open even
 if the layout next frame is different and the collapsing is not lower down
 on the screen.

 Then there are widgets that need no identifiers at all, like labels,
 because they have no state nor are interacted with.
*>
typedef Id @constinit = ulong;

<*
 A special `Id` that means "no widget", in particular used as a key to `Memory.data`
 for when there is no particular widget to attach the data. Rust: `Id::NULL`.

 The null `Id` is still a valid id to use in all circumstances,
 though obviously it will lead to a lot of collisions if you do use it!
*>
const Id ID_NULL = 0;

<* Hash for use as a HashMap key. *>
fn uint Id.hash(self) => (uint)(self ^ (self >> 32));
<* Equality for use as a HashMap key. *>
fn bool Id.equals(self, Id other) => self == other;
<* Is this `ID_NULL`? *>
fn bool Id.is_null(self) => self == ID_NULL;


<*
 Generate a child `Id` by salting the parent `Id` with the given salt: a string, an integer, an `Id` or an
 `IdSalt`. Rust: `Id::with` (generic over `impl AsIdSalt`).

 `id.with(salt)` is the same as `id.with_salt(id_salt::new(salt))` for strings.
 Prefer a single combined salt over a chain of `with` calls.

 @param child : "the salt"
*>
macro Id Id.with(self, child)
{
	$switch $Typeof(child):
		$case IdSalt:
			return self.with_salt(child);
		$case Id:
			Id id = self.hash_with_salt(mix64((ulong)child ^ 0x5851F42D4C957F2D));
			id_source::@insert_child(id, self, string::tformat("%s", child));
			return id;
		$default:
			$if types::is_int($Typeof(child)):
				Id id = self.hash_with_salt(mix64((ulong)child + 0x632BE59BD9B4E019));
				id_source::@insert_child(id, self, string::tformat("%d", child));
				return id;
			$else
				String s = child;
				Id id = self.hash_with_salt(fnv64a::hash(s));
				id_source::@insert_child(id, self, id_source::debug_str(s));
				return id;
			$endif
	$endswitch
}
<* A child id derived from this one and an integer. Rust: `Id::with` with an integer. *>
fn Id Id.with_int(self, ulong child)
{
	Id id = self.hash_with_salt(mix64(child + 0x632BE59BD9B4E019));
	id_source::@insert_child(id, self, string::tformat("%d", child));
	return id;
}

<* A 64-bit hash mixer (splitmix64 finalizer), used to derive ids. *>
fn ulong mix64(ulong z)
{
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

<* `id::new("...")` mirrors Rust's `Id::new("...")`. *>
module egui::id;
import egui, std::hash::fnv64a;

<* Same as `egui::ID_NULL`, mirroring Rust's `Id::NULL`. *>
const Id NULL = egui::ID_NULL;

<* Generate a new, globally unique, root `Id` by hashing some string, e.g. a window title. Rust: `Id::new`. *>
fn Id new(String source)
{
	Id id = (Id)fnv64a::hash(source) | 1;
	id_source::@insert_root(id, id_source::debug_str(source));
	return id;
}
<* A new id from an integer. Rust: `Id::new` with an integer. *>
fn Id from_int(ulong v)
{
	Id id = (Id)egui::mix64(v ^ 0x9E3779B97F4A7C15) | 1;
	id_source::@insert_root(id, string::tformat("%d", v));
	return id;
}

// ---------------------------------------------------------------------------

module egui;

<* What sort of interaction a widget is sensitive to. *>
bitstruct Sense : char
{
	<* Buttons, sliders, windows, ... that react to a pointer (mouse or touch) click. *>
	bool click     : 0;
	<* Sliders, windows, scroll bars, scroll areas, ... that react to dragging. *>
	bool drag      : 1;
	<*
	 This widget wants keyboard focus.

	 Anything interactive + labels that can be focused
	 for the benefit of screen readers.
	*>
	bool focusable : 2;
}

<* Only sense hovering. Rust: `Sense::hover()`. *>
const Sense SENSE_HOVER = {};
<* Sense clicks and hovering. Rust: `Sense::click()`. *>
const Sense SENSE_CLICK = { .click, .focusable };
<* Sense drags and hovering. Rust: `Sense::drag()`. *>
const Sense SENSE_DRAG = { .drag, .focusable };
<* Sense clicks, drags and hovering. Rust: `Sense::click_and_drag()`. *>
const Sense SENSE_CLICK_AND_DRAG = { .click, .drag, .focusable };
<* Can take keyboard focus but senses no clicks or drags. Rust: `Sense::focusable_noninteractive()`. *>
const Sense SENSE_FOCUSABLE_NONINTERACTIVE = { .focusable };

<* Does this sense clicks or drags? *>
fn bool Sense.interactive(self) => self.click || self.drag;
<* The combination of two senses. Rust: `Sense::union`. *>
fn Sense Sense.union_(self, Sense other) => { self.click || other.click, self.drag || other.drag, self.focusable || other.focusable };

module egui::sense;
import egui;

<* Same as `SENSE_HOVER`. *>
const Sense HOVER = egui::SENSE_HOVER;
<* Same as `SENSE_CLICK`. *>
const Sense CLICK = egui::SENSE_CLICK;
<* Same as `SENSE_DRAG`. *>
const Sense DRAG = egui::SENSE_DRAG;
<* Same as `SENSE_CLICK_AND_DRAG`. *>
const Sense CLICK_AND_DRAG = egui::SENSE_CLICK_AND_DRAG;

// ---------------------------------------------------------------------------

module egui;
import emath;

<* Different layer categories, from bottom to top. *>
enum Order : char
{
	<* Painted behind all floating windows (panels live here). *>
	BACKGROUND,
	PANEL_RESIZE_LINE, // resize lines of panels
	<* Normal moveable windows that you reorder by click. *>
	MIDDLE,
	<*
	 Popups, menus etc. that should always be painted on top of windows.
	 Foreground objects can also have tooltips.
	*>
	FOREGROUND,
	<*
	 Things floating on top of everything else, like tooltips.
	 You cannot interact with these.
	*>
	TOOLTIP,
	<* Debug layer, always painted last / on top. *>
	DEBUG,
}

<* Can widgets in this order be interacted with? *>
fn bool Order.allow_interaction(self) => true; // every order, as in Rust (interactive tooltips get the pointer)

<*
 An identifier for a paint layer (a window, a popup, the background, ...).
 Also acts as an identifier for `Area`s.
*>
struct LayerId
{
	Order order; // layer category
	Id id; // unique within the order
}

<* Are these the same layer? *>
fn bool LayerId.eq(self, LayerId o) => self.order == o.order && self.id == o.id;
<* Hash for use as a HashMap key. *>
fn uint LayerId.hash(self) => self.id.hash() * 7 + (uint)self.order;
<* Equality for use as a HashMap key. *>
fn bool LayerId.equals(self, LayerId o) => self.eq(o);
<* Can widgets in this layer be interacted with? *>
fn bool LayerId.allow_interaction(self) => self.order.allow_interaction();

<* Constructors of `LayerId` (Rust: `LayerId::...`). *>
module egui::layer_id;
import egui;

<* A layer id from an order and an id. Rust: `LayerId::new`. *>
fn LayerId new(Order order, Id id) => { order, id };
<* The layer of the background and the panels. Rust: `LayerId::background`. *>
fn LayerId background() => { BACKGROUND, id::new("background") };
<* The top-most layer, for debug painting. Rust: `LayerId::debug`. *>
fn LayerId debug() => { DEBUG, id::new("debug") };

// ---------------------------------------------------------------------------
// Additions of the API port (egui/src/id.rs, id_salt.rs, sense.rs, layers.rs)

module egui;
import std::collections::set, std::collections::map;

<* A set of ids. Rust: `egui::IdSet`. *>
alias IdSet = HashSet{Id};
<* A map from ids to values. Rust: `egui::IdMap<V>`. *>
alias IdMap <Ty> = HashMap{Id, Ty};

<* The inner value of the `Id`: a high-entropy hash, or `ID_NULL`. Rust: `Id::value`. *>
fn ulong Id.value(self) => (ulong)self;
<* A short and readable summary: the low 16 bits in hex (frame allocated). Rust: `Id::short_debug_format`. *>
fn String Id.short_debug_format(self, Allocator allocator = tmem) => string::format(allocator, "%04X", (ulong)self & 0xFFFF);
<*
 Generate a child `Id` by salting the parent `Id` with the given `IdSalt`. Rust: `Id::with_salt`.

 `id.with_salt(id_salt::new(salt))` is the same as `id.with(salt)`.
*>
fn Id Id.with_salt(self, IdSalt salt)
{
	Id id = self.hash_with_salt((ulong)salt);
	id_source::@insert_child(id, self, string::tformat("%s", salt));
	return id;
}

<*
 A salt for deriving child ids, already hashed (Rust: `egui::IdSalt`). Rust's `AsIdSalt` / `AsId` (anything
 `Hash`) become the `id_salt::new` (string) and `id_salt::from_int` constructors.
*>
typedef IdSalt @constinit = ulong;
<* The inner value of the `IdSalt`: a high-entropy hash. Rust: `IdSalt::value`. *>
fn ulong IdSalt.value(self) => (ulong)self;
<* Hash for use as a HashMap key. *>
fn uint IdSalt.hash(self) => (uint)(self ^ (self >> 32));
<* Equality for use as a HashMap key. *>
fn bool IdSalt.equals(self, IdSalt other) => self == other;
<* A set of id salts. Rust: `egui::IdSaltSet`. *>
alias IdSaltSet = HashSet{IdSalt};
<* A map from id salts to values. Rust: `egui::IdSaltMap<V>`. *>
alias IdSaltMap <Ty> = HashMap{IdSalt, Ty};

<* Does this sense clicks? Rust: `Sense::senses_click`. *>
fn bool Sense.senses_click(self) => self.click;
<* Does this sense drags? Rust: `Sense::senses_drag`. *>
fn bool Sense.senses_drag(self) => self.drag;
<* Can this take keyboard focus? Rust: `Sense::is_focusable`. *>
fn bool Sense.is_focusable(self) => self.focusable;

<* The top-most order. Rust: `Order::TOP`. *>
const Order ORDER_TOP = DEBUG;
<* Short and readable summary. Rust: `Order::short_debug_format`. *>
fn String Order.short_debug_format(self)
{
	switch (self)
	{
		case BACKGROUND: return "backg";
		case PANEL_RESIZE_LINE: return "panel";
		case MIDDLE: return "middl";
		case FOREGROUND: return "foreg";
		case TOOLTIP: return "toolt";
		case DEBUG: return "debug";
	}
}
<* Short and readable summary, e.g. "middl 1A2B" (frame allocated). Rust: `LayerId::short_debug_format`. *>
fn String LayerId.short_debug_format(self, Allocator allocator = tmem)
	=> string::format(allocator, "%s %s", self.order.short_debug_format(), self.id.short_debug_format(tmem));

module egui::id;
import egui;

<*
 Creates a new root `Id` from a globally unique source by hashing it (same as `new`; Rust only differs in
 debug-name tracking). Rust: `Id::unique`.

 The source must be unique within the whole application,
 or else you risk `Id` clashes with other widgets.

 If you only need something unique within a parent widget, use `IdSalt` instead.

 The source may be a string, an integer, an `Id` or an `IdSalt` (Rust: any `impl Hash + Debug`).
*>
macro Id unique(source)
{
	$switch $Typeof(source):
		$case Id:
			Id id = (Id)egui::mix64((ulong)source ^ 0x2545F4914F6CDD1D) | 1;
			id_source::@insert_root(id, string::tformat("%s", source));
			return id;
		$case IdSalt:
			Id id = (Id)egui::mix64((ulong)source ^ 0x1B873593CC9E2D51) | 1;
			id_source::@insert_root(id, string::tformat("%s", source));
			return id;
		$default:
			$if types::is_int($Typeof(source)):
				Id id = (Id)egui::mix64((ulong)source ^ 0x9E3779B97F4A7C15) | 1; // same as `from_int`
				id_source::@insert_root(id, string::tformat("%d", source));
				return id;
			$else
				return new(source);
			$endif
	$endswitch
}
<*
 Create a new `Id` from a high-entropy value (e.g. a hash). No hashing is done. Rust: `Id::from_high_entropy_bits`.

 This can be useful if you have an `Id` that was converted to some other type
 and you want to convert it back to an `Id`.

 You need to ensure that the value is high-entropy since it might be used in
 an `IdSet` or `IdMap`, which rely on the assumption that `Id`s have good entropy.

 Unlike Rust (which panics on zero), the lowest bit is set, so the result is never zero.
*>
fn Id from_high_entropy_bits(ulong bits) => (Id)(bits | 1);

module egui::id_salt;
import egui, std::hash::fnv64a;

<* A salt from a string, an integer, an `Id` or another `IdSalt`. Rust: `IdSalt::new` (any `impl AsIdSalt`). *>
macro IdSalt new(source)
{
	$switch $Typeof(source):
		$case Id:
			IdSalt salt = (IdSalt)egui::mix64((ulong)source ^ 0x5851F42D4C957F2D);
			id_source::@insert_salt(salt, string::tformat("%s", source));
			return salt;
		$case IdSalt:
			IdSalt salt = (IdSalt)egui::mix64((ulong)source ^ 0x27BB2EE687B0B0FD);
			id_source::@insert_salt(salt, string::tformat("%s", source));
			return salt;
		$default:
			$if types::is_int($Typeof(source)):
				IdSalt salt = (IdSalt)egui::mix64((ulong)source ^ 0x632BE59BD9B4E019); // same as `from_int`
				id_source::@insert_salt(salt, string::tformat("%d", source));
				return salt;
			$else
				String s = source;
				IdSalt salt = (IdSalt)fnv64a::hash(s);
				id_source::@insert_salt(salt, id_source::debug_str(s));
				return salt;
			$endif
	$endswitch
}
<* A salt from an integer. Rust: `IdSalt::new` with an integer. *>
fn IdSalt from_int(ulong v)
{
	IdSalt salt = (IdSalt)egui::mix64(v ^ 0x632BE59BD9B4E019);
	id_source::@insert_salt(salt, string::tformat("%d", v));
	return salt;
}

module egui::sense;
import egui;

<* Senses no clicks or drags, only hovering. Rust: `Sense::hover`. *>
fn Sense hover() => egui::SENSE_HOVER;
<* Senses clicks (and hover), can take focus. Rust: `Sense::click`. *>
fn Sense click() => egui::SENSE_CLICK;
<*
 Sense drags and hover, but not clicks, and make the widget focusable. Rust: `Sense::drag`.

 Use `SENSE_DRAG` without the focusable bit if you don't want the widget to be focusable.
*>
fn Sense drag() => egui::SENSE_DRAG;
<*
 Sense both clicks, drags and hover (e.g. a slider or window), and make the widget focusable.
 Rust: `Sense::click_and_drag`.

 Note that this will introduce a latency when dragging,
 because when the user starts a press egui can't know if this is the start
 of a click or a drag, and it won't know until the cursor has
 either moved a certain distance, or the user has released the mouse button.

 See `PointerState.is_decidedly_dragging` for details.
*>
fn Sense click_and_drag() => egui::SENSE_CLICK_AND_DRAG;
<* Can take keyboard focus but senses no clicks or drags (e.g. labels). Rust: `Sense::focusable_noninteractive`. *>
fn Sense focusable_noninteractive() => egui::SENSE_FOCUSABLE_NONINTERACTIVE;

module egui::order;
import egui;

<* The top-most order. Rust: `Order::TOP`. *>
const Order TOP = DEBUG;
