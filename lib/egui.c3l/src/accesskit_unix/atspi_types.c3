<*
 Port of `accesskit_atspi_common` (0.21), the platform-independent translation of an AccessKit tree into AT-SPI terms,
 and of the AT-SPI types it uses from the `atspi-common` crate (0.13): roles, states, interfaces, coordinate types.
 This file has the types (lib.rs re-exports, action.rs, error.rs, events.rs, rect.rs, util.rs `WindowBounds`);
 atspi_node.c3 has node.rs and text_attributes.rs, atspi_adapter.c3 has adapter.rs and context.rs.

 The module has no OS dependency (no D-Bus): `accesskit_unix` puts it on the AT-SPI bus. It is not thread-safe by
 itself; `accesskit_unix` serializes every call into it with its own lock (Rust: the `RwLock`s of `Context`).

 The `simplified-api` feature (simplified.rs, an API closer to libatspi's) is in atspi_simplified.c3.
*>
module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::io;


<*
 The errors of `PlatformNode` / `PlatformRoot` queries: the variants of Rust's `accesskit_atspi_common::Error`
 (`Defunct`, `UnsupportedInterface`, `TooManyChildren`, `IndexOutOfRange`, `TooManyCharacters`,
 `UnsupportedTextGranularity`).
*>
excuse DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHILDREN, INDEX_OUT_OF_RANGE, TOO_MANY_CHARACTERS, UNSUPPORTED_TEXT_GRANULARITY;

<*
 An error of this crate: one of the faults DEFUNCT, UNSUPPORTED_INTERFACE, TOO_MANY_CHILDREN, INDEX_OUT_OF_RANGE,
 TOO_MANY_CHARACTERS or UNSUPPORTED_TEXT_GRANULARITY (Rust: `accesskit_atspi_common::Error`; `Display` is
 `error_message`).

 Rust's `accesskit_atspi_common::Result<T>` (`std::result::Result<T, Error>`) has no alias here: C3 cannot alias an
 optional type, so a fallible function returns `T?` and fails with one of these faults; each documents which ones
 with `@return?`.
*>
alias Error = fault;

<* The text Rust's `Display for Error` gives a fault of this module ("" for other faults). *>
fn String error_message(fault error)
{
	switch (error)
	{
		case DEFUNCT: return "defunct";
		case UNSUPPORTED_INTERFACE: return "unsupported interface";
		case TOO_MANY_CHILDREN: return "too many children";
		case INDEX_OUT_OF_RANGE: return "index out of range";
		case TOO_MANY_CHARACTERS: return "too many characters";
		case UNSUPPORTED_TEXT_GRANULARITY: return "unsupported text granularity";
		default: return "";
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// atspi-common: roles

<*
 An AT-SPI role (Rust: `atspi_common::Role`; the ordinal is the value sent over D-Bus, `nick` the libatspi name).
*>
enum AtspiRole : char (String nick)
{
	INVALID { "invalid" },
	ACCELERATOR_LABEL { "accelerator-label" },
	ALERT { "alert" },
	ANIMATION { "animation" },
	ARROW { "arrow" },
	CALENDAR { "calendar" },
	CANVAS { "canvas" },
	CHECK_BOX { "check-box" },
	CHECK_MENU_ITEM { "check-menu-item" },
	COLOR_CHOOSER { "color-chooser" },
	COLUMN_HEADER { "column-header" },
	COMBO_BOX { "combo-box" },
	DATE_EDITOR { "date-editor" },
	DESKTOP_ICON { "desktop-icon" },
	DESKTOP_FRAME { "desktop-frame" },
	DIAL { "dial" },
	DIALOG { "dialog" },
	DIRECTORY_PANE { "directory-pane" },
	DRAWING_AREA { "drawing-area" },
	FILE_CHOOSER { "file-chooser" },
	FILLER { "filler" },
	FOCUS_TRAVERSABLE { "focus-traversable" },
	FONT_CHOOSER { "font-chooser" },
	FRAME { "frame" },
	GLASS_PANE { "glass-pane" },
	HTML_CONTAINER { "html-container" },
	ICON { "icon" },
	IMAGE { "image" },
	INTERNAL_FRAME { "internal-frame" },
	LABEL { "label" },
	LAYERED_PANE { "layered-pane" },
	LIST { "list" },
	LIST_ITEM { "list-item" },
	MENU { "menu" },
	MENU_BAR { "menu-bar" },
	MENU_ITEM { "menu-item" },
	OPTION_PANE { "option-pane" },
	PAGE_TAB { "page-tab" },
	PAGE_TAB_LIST { "page-tab-list" },
	PANEL { "panel" },
	PASSWORD_TEXT { "password-text" },
	POPUP_MENU { "popup-menu" },
	PROGRESS_BAR { "progress-bar" },
	BUTTON { "button" },
	RADIO_BUTTON { "radio-button" },
	RADIO_MENU_ITEM { "radio-menu-item" },
	ROOT_PANE { "root-pane" },
	ROW_HEADER { "row-header" },
	SCROLL_BAR { "scroll-bar" },
	SCROLL_PANE { "scroll-pane" },
	SEPARATOR { "separator" },
	SLIDER { "slider" },
	SPIN_BUTTON { "spin-button" },
	SPLIT_PANE { "split-pane" },
	STATUS_BAR { "status-bar" },
	TABLE { "table" },
	TABLE_CELL { "table-cell" },
	TABLE_COLUMN_HEADER { "table-column-header" },
	TABLE_ROW_HEADER { "table-row-header" },
	TEAROFF_MENU_ITEM { "tearoff-menu-item" },
	TERMINAL { "terminal" },
	TEXT { "text" },
	TOGGLE_BUTTON { "toggle-button" },
	TOOL_BAR { "tool-bar" },
	TOOL_TIP { "tool-tip" },
	TREE { "tree" },
	TREE_TABLE { "tree-table" },
	UNKNOWN { "unknown" },
	VIEWPORT { "viewport" },
	WINDOW { "window" },
	EXTENDED { "extended" },
	HEADER { "header" },
	FOOTER { "footer" },
	PARAGRAPH { "paragraph" },
	RULER { "ruler" },
	APPLICATION { "application" },
	AUTOCOMPLETE { "autocomplete" },
	EDITBAR { "editbar" },
	EMBEDDED { "embedded" },
	ENTRY { "entry" },
	CHART { "chart" },
	CAPTION { "caption" },
	DOCUMENT_FRAME { "document-frame" },
	HEADING { "heading" },
	PAGE { "page" },
	SECTION { "section" },
	REDUNDANT_OBJECT { "redundant-object" },
	FORM { "form" },
	LINK { "link" },
	INPUT_METHOD_WINDOW { "input-method-window" },
	TABLE_ROW { "table-row" },
	TREE_ITEM { "tree-item" },
	DOCUMENT_SPREADSHEET { "document-spreadsheet" },
	DOCUMENT_PRESENTATION { "document-presentation" },
	DOCUMENT_TEXT { "document-text" },
	DOCUMENT_WEB { "document-web" },
	DOCUMENT_EMAIL { "document-email" },
	COMMENT { "comment" },
	LIST_BOX { "list-box" },
	GROUPING { "grouping" },
	IMAGE_MAP { "image-map" },
	NOTIFICATION { "notification" },
	INFO_BAR { "info-bar" },
	LEVEL_BAR { "level-bar" },
	TITLE_BAR { "title-bar" },
	BLOCK_QUOTE { "block-quote" },
	AUDIO { "audio" },
	VIDEO { "video" },
	DEFINITION { "definition" },
	ARTICLE { "article" },
	LANDMARK { "landmark" },
	LOG { "log" },
	MARQUEE { "marquee" },
	MATH { "math" },
	RATING { "rating" },
	TIMER { "timer" },
	STATIC { "static" },
	MATH_FRACTION { "math-fraction" },
	MATH_ROOT { "math-root" },
	SUBSCRIPT { "subscript" },
	SUPERSCRIPT { "superscript" },
	DESCRIPTION_LIST { "description-list" },
	DESCRIPTION_TERM { "description-term" },
	DESCRIPTION_VALUE { "description-value" },
	FOOTNOTE { "footnote" },
	CONTENT_DELETION { "content-deletion" },
	CONTENT_INSERTION { "content-insertion" },
	MARK { "mark" },
	SUGGESTION { "suggestion" },
	PUSH_BUTTON_MENU { "push-button-menu" },
	SWITCH { "switch" },
}

<* The value sent over D-Bus. *>
fn uint AtspiRole.to_u32(self) => (uint)self.ordinal;

<* The human-readable role name ("push button"; libatspi: `atspi_role_get_name`). *>
fn String AtspiRole.role_name(self, Allocator allocator)
{
	String name = self == BUTTON ? "push-button" : self.nick;
	String out = name.copy(allocator);
	foreach (&c : out) if (*c == '-') *c = ' ';
	return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// atspi-common: states

<* An AT-SPI state (Rust: `atspi_common::State`; the ordinal is the bit index, `nick` the name in StateChanged). *>
enum State : char (String nick)
{
	INVALID { "invalid" },
	ACTIVE { "active" },
	ARMED { "armed" },
	BUSY { "busy" },
	CHECKED { "checked" },
	COLLAPSED { "collapsed" },
	DEFUNCT { "defunct" },
	EDITABLE { "editable" },
	ENABLED { "enabled" },
	EXPANDABLE { "expandable" },
	EXPANDED { "expanded" },
	FOCUSABLE { "focusable" },
	FOCUSED { "focused" },
	HAS_TOOLTIP { "has-tooltip" },
	HORIZONTAL { "horizontal" },
	ICONIFIED { "iconified" },
	MODAL { "modal" },
	MULTI_LINE { "multi-line" },
	MULTISELECTABLE { "multiselectable" },
	OPAQUE { "opaque" },
	PRESSED { "pressed" },
	RESIZABLE { "resizable" },
	SELECTABLE { "selectable" },
	SELECTED { "selected" },
	SENSITIVE { "sensitive" },
	SHOWING { "showing" },
	SINGLE_LINE { "single-line" },
	STALE { "stale" },
	TRANSIENT { "transient" },
	VERTICAL { "vertical" },
	VISIBLE { "visible" },
	MANAGES_DESCENDANTS { "manages-descendants" },
	INDETERMINATE { "indeterminate" },
	REQUIRED { "required" },
	TRUNCATED { "truncated" },
	ANIMATED { "animated" },
	INVALID_ENTRY { "invalid-entry" },
	SUPPORTS_AUTOCOMPLETION { "supports-autocompletion" },
	SELECTABLE_TEXT { "selectable-text" },
	IS_DEFAULT { "is-default" },
	VISITED { "visited" },
	CHECKABLE { "checkable" },
	HAS_POPUP { "has-popup" },
	READ_ONLY { "read-only" },
}

<* Rust: `State::to_static_str` (the name of the state in a StateChanged event). *>
fn String State.to_static_str(self) => self.nick;

<* A set of states, one bit per `State` ordinal (Rust: `atspi_common::StateSet`; sent as two u32: low, high). *>
typedef StateSet = ulong;

<* Rust: `StateSet::empty`. *>
const StateSet STATE_SET_EMPTY = (StateSet)0;

<* Rust: `StateSet::insert`. *>
fn void StateSet.insert(&self, State state) => *self |= (StateSet)(1ul << state.ordinal);
<* Rust: `StateSet::remove`. *>
fn void StateSet.remove(&self, State state) => *self &= (StateSet)~(1ul << state.ordinal);
<* Rust: `StateSet::contains`. *>
fn bool StateSet.contains(self, State state) => ((ulong)self & (1ul << state.ordinal)) != 0;
<* Rust: `StateSet::is_empty`. *>
fn bool StateSet.is_empty(self) => (ulong)self == 0;
<* The set with only `state` (Rust: `State::into()`). *>
fn StateSet state_set_of(State state) => (StateSet)(1ul << state.ordinal);
<* The two u32 words sent over D-Bus (Rust: `StateSet` serialization). *>
fn uint[2] StateSet.to_words(self) => { (uint)((ulong)self & 0xFFFF_FFFF), (uint)((ulong)self >> 32) };

// ---------------------------------------------------------------------------------------------------------------------
// atspi-common: interfaces

<* An AT-SPI D-Bus interface (Rust: `atspi_common::Interface`; `dbus_name` is its D-Bus name). *>
enum Interface : char (String dbus_name)
{
	ACCESSIBLE { "org.a11y.atspi.Accessible" },
	ACTION { "org.a11y.atspi.Action" },
	APPLICATION { "org.a11y.atspi.Application" },
	CACHE { "org.a11y.atspi.Cache" },
	COLLECTION { "org.a11y.atspi.Collection" },
	COMPONENT { "org.a11y.atspi.Component" },
	DOCUMENT { "org.a11y.atspi.Document" },
	DEVICE_EVENT_CONTROLLER { "org.a11y.atspi.DeviceEventController" },
	DEVICE_EVENT_LISTENER { "org.a11y.atspi.DeviceEventListener" },
	EDITABLE_TEXT { "org.a11y.atspi.EditableText" },
	HYPERLINK { "org.a11y.atspi.Hyperlink" },
	HYPERTEXT { "org.a11y.atspi.Hypertext" },
	IMAGE { "org.a11y.atspi.Image" },
	REGISTRY { "org.a11y.atspi.Registry" },
	SELECTION { "org.a11y.atspi.Selection" },
	SOCKET { "org.a11y.atspi.Socket" },
	TABLE { "org.a11y.atspi.Table" },
	TABLE_CELL { "org.a11y.atspi.TableCell" },
	TEXT { "org.a11y.atspi.Text" },
	VALUE { "org.a11y.atspi.Value" },
}

<* The interface with this D-Bus name. @return? NOT_FOUND *>
fn Interface? interface_from_dbus_name(String name)
{
	foreach (iface : Interface::values) if (iface.dbus_name == name) return iface;
	return NOT_FOUND~;
}

<* A set of interfaces, one bit per `Interface` ordinal (Rust: `atspi_common::InterfaceSet`). *>
typedef InterfaceSet = uint;

<* Rust: `InterfaceSet::new(interface)`. *>
fn InterfaceSet interface_set_of(Interface iface) => (InterfaceSet)(1u << iface.ordinal);
<* Rust: `InterfaceSet::insert`. *>
fn void InterfaceSet.insert(&self, Interface iface) => *self |= (InterfaceSet)(1u << iface.ordinal);
<* Rust: `InterfaceSet::contains`. *>
fn bool InterfaceSet.contains(self, Interface iface) => ((uint)self & (1u << iface.ordinal)) != 0;
<* Rust: `InterfaceSet & InterfaceSet`. *>
fn InterfaceSet InterfaceSet.and(self, InterfaceSet other) => (InterfaceSet)((uint)self & (uint)other);
<* Rust: `InterfaceSet ^ InterfaceSet`. *>
fn InterfaceSet InterfaceSet.xor(self, InterfaceSet other) => (InterfaceSet)((uint)self ^ (uint)other);
<* Rust: `InterfaceSet::is_empty`. *>
fn bool InterfaceSet.is_empty(self) => (uint)self == 0;

// ---------------------------------------------------------------------------------------------------------------------
// atspi-common: small enums

<* Rust: `atspi_common::CoordType`. *>
enum CoordType : char
{
	SCREEN,
	WINDOW,
	PARENT,
}

<* Rust: `atspi_common::Layer`. *>
enum Layer : char
{
	INVALID,
	BACKGROUND,
	CANVAS,
	WIDGET,
	MDI,
	POPUP,
	OVERLAY,
	WINDOW,
}

<* Rust: `atspi_common::ScrollType`. *>
enum ScrollType : char
{
	TOP_LEFT,
	BOTTOM_RIGHT,
	TOP_EDGE,
	BOTTOM_EDGE,
	LEFT_EDGE,
	RIGHT_EDGE,
	ANYWHERE,
}

<* Rust: `atspi_common::Granularity` (AT-SPI `TextGranularity`). *>
enum Granularity : char
{
	CHAR,
	WORD,
	SENTENCE,
	LINE,
	PARAGRAPH,
}

<* Rust: `atspi_common::RelationType`. *>
enum RelationType : char
{
	NULL,
	LABEL_FOR,
	LABELLED_BY,
	CONTROLLER_FOR,
	CONTROLLED_BY,
	MEMBER_OF,
	TOOLTIP_FOR,
	NODE_CHILD_OF,
	NODE_PARENT_OF,
	EXTENDED,
	FLOWS_TO,
	FLOWS_FROM,
	SUBWINDOW_OF,
	EMBEDS,
	EMBEDDED_BY,
	POPUP_FOR,
	PARENT_WINDOW_OF,
	DESCRIPTION_FOR,
	DESCRIBED_BY,
	DETAILS,
	DETAILS_FOR,
	ERROR_MESSAGE,
	ERROR_FOR,
}

<* Rust: `atspi_common::Politeness` (the `detail1` of an Announcement). *>
enum Politeness : char
{
	NONE,
	POLITE,
	ASSERTIVE,
}

// ---------------------------------------------------------------------------------------------------------------------
// action.rs, rect.rs, util.rs

<*
 An action of the Action interface (a D-Bus `(sss)`). Rust: `accesskit_atspi_common::Action`. Not to be confused with
 `accesskit::Action`, the action an `ActionRequest` asks for. The strings are owned by whoever made the value (the
 ones `PlatformNode.actions` returns are static).
*>
struct Action
{
	String localized_name;
	String description;
	String key_binding;
}

<*
 A rectangle in AT-SPI integer coordinates (a D-Bus `(iiii)`). Rust: `accesskit_atspi_common::Rect`. Not to be
 confused with `accesskit::Rect` (floating point, corner based).
*>
struct Rect
{
	int x;
	int y;
	int width;
	int height;
}

<* Rust: `PartialEq for Rect`. *>
fn bool Rect.eq(self, Rect other) @operator(==)
	=> self.x == other.x && self.y == other.y && self.width == other.width && self.height == other.height;

<* Rust: `From<accesskit::Rect> for Rect`. *>
fn Rect from_accesskit_rect(accesskit::Rect value)
	=> { (int)value.x0, (int)value.y0, (int)value.width(), (int)value.height() };

<* The associated constants of `Rect` (Rust: `impl Rect`; `From<accesskit::Rect>` is `from_accesskit_rect`). *>
module accesskit_atspi_common::rect @feat(LINUX);
import accesskit_atspi_common;

<* What the Component and Text interfaces report when there are no bounds. Rust: `Rect::INVALID`. *>
const Rect INVALID = { -1, -1, -1, -1 };

module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::io;

<* The outer and inner bounds of the root window. Rust: `accesskit_atspi_common::WindowBounds`. *>
struct WindowBounds
{
	<* The window including its decorations, screen coordinates. *>
	accesskit::Rect outer;
	<* The client area, screen coordinates. *>
	accesskit::Rect inner;
}

<* Constructors of `WindowBounds`. *>
module accesskit_atspi_common::window_bounds @feat(LINUX);
import accesskit_atspi_common, accesskit;

<* Rust: `WindowBounds::new`. *>
fn WindowBounds new(accesskit::Rect outer, accesskit::Rect inner) => { outer, inner };

module accesskit_atspi_common @feat(LINUX);
import accesskit, accesskit_consumer, std::io;

<* Rust: `WindowBounds::accesskit_point_to_atspi_point`. `parent` may be null (Rust: `None`). *>
fn accesskit::Point WindowBounds.accesskit_point_to_atspi_point(&self, accesskit::Point point, NodeRef* parent, CoordType coord_type)
	=> (accesskit::Point)((double[<2>])self.origin(parent, coord_type) + (double[<2>])point);

<* Rust: `WindowBounds::atspi_point_to_accesskit_point`. `parent` may be null (Rust: `None`). *>
fn accesskit::Point WindowBounds.atspi_point_to_accesskit_point(&self, accesskit::Point point, NodeRef* parent, CoordType coord_type)
	=> (accesskit::Point)((double[<2>])point - (double[<2>])self.origin(parent, coord_type));

fn accesskit::Point WindowBounds.origin(&self, NodeRef* parent, CoordType coord_type)
{
	switch (coord_type)
	{
		case SCREEN: return self.inner.origin();
		case WINDOW: return accesskit::point::ZERO;
		case PARENT:
			if (!parent) return self.inner.origin();
			accesskit::Point parent_origin = (parent.bounding_box() ?? (accesskit::Rect){}).origin();
			return { -parent_origin.x, -parent_origin.y };
	}
}

<* Rust: `atspi_scroll_type_to_scroll_hint` (ANYWHERE: no hint). @return? NOT_FOUND *>
fn accesskit::ScrollHint? atspi_scroll_type_to_scroll_hint(ScrollType scroll_type)
{
	switch (scroll_type)
	{
		case TOP_LEFT: return TOP_LEFT;
		case BOTTOM_RIGHT: return BOTTOM_RIGHT;
		case TOP_EDGE: return TOP_EDGE;
		case BOTTOM_EDGE: return BOTTOM_EDGE;
		case LEFT_EDGE: return LEFT_EDGE;
		case RIGHT_EDGE: return RIGHT_EDGE;
		case ANYWHERE: return NOT_FOUND~;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// events.rs

<* A node of the tree or the application root. Rust: `accesskit_atspi_common::NodeIdOrRoot`. *>
struct NodeIdOrRoot
{
	bool is_root;
	<* The node (when not `is_root`). *>
	FullNodeId node;
}

<* Rust: `NodeIdOrRoot::Root`. *>
const NodeIdOrRoot ROOT = { .is_root = true };
<* Rust: `NodeIdOrRoot::Node(id)`. *>
fn NodeIdOrRoot node_or_root(FullNodeId id) => { .node = id };
<* Rust: `PartialEq for NodeIdOrRoot`. *>
fn bool NodeIdOrRoot.eq(self, NodeIdOrRoot other) @operator(==)
	=> self.is_root == other.is_root && (self.is_root || self.node == other.node);

<* Which property changed: the variants of Rust's `accesskit_atspi_common::Property` (the tag of `Property`). *>
enum PropertyKind : char
{
	NAME,
	DESCRIPTION,
	PARENT,
	ROLE,
	VALUE,
}

<*
 A property of an accessible object that changed, with its new value. Rust: `accesskit_atspi_common::Property`, an
 enum with data: `kind` is the variant and says which field holds its value. `text` is borrowed for the duration of
 the callback the event is given to.
*>
struct Property
{
	PropertyKind kind;
	<* NAME, DESCRIPTION: the new name or description (Rust: `Property::Name(String)`, `Property::Description(String)`). *>
	String text;
	<* PARENT: the new parent (Rust: `Property::Parent(NodeIdOrRoot)`). *>
	NodeIdOrRoot parent;
	<* ROLE: the new role (Rust: `Property::Role(Role)`). *>
	AtspiRole role;
	<* VALUE: the new value (Rust: `Property::Value(f64)`). *>
	double value;
}

<* Rust: `accesskit_atspi_common::ObjectEvent`'s variants. *>
enum ObjectEventKind : char
{
	ACTIVE_DESCENDANT_CHANGED,
	ANNOUNCEMENT,
	BOUNDS_CHANGED,
	CARET_MOVED,
	CHILD_ADDED,
	CHILD_REMOVED,
	PROPERTY_CHANGED,
	SELECTION_CHANGED,
	STATE_CHANGED,
	TEXT_INSERTED,
	TEXT_REMOVED,
	TEXT_SELECTION_CHANGED,
}

<*
 An event of an accessible object. Rust: `accesskit_atspi_common::ObjectEvent`; which fields are set depends on
 `kind`. Strings are borrowed for the duration of the callback they are given to.
*>
struct ObjectEvent
{
	ObjectEventKind kind;
	<* ACTIVE_DESCENDANT_CHANGED, CHILD_ADDED, CHILD_REMOVED: the child. *>
	FullNodeId child;
	<* CHILD_ADDED: its index. *>
	usz index;
	<* ANNOUNCEMENT: the message; TEXT_INSERTED / TEXT_REMOVED: the content. *>
	String text;
	<* ANNOUNCEMENT *>
	Politeness politeness;
	<* BOUNDS_CHANGED *>
	Rect bounds;
	<* CARET_MOVED: the offset; TEXT_INSERTED / TEXT_REMOVED: the start index. *>
	int offset;
	<* TEXT_INSERTED / TEXT_REMOVED *>
	int length;
	<* PROPERTY_CHANGED: the property and its new value. *>
	Property property;
	<* STATE_CHANGED: the state and its new value. *>
	State state;
	bool enabled;
}

<* An event of a window. Rust: `accesskit_atspi_common::WindowEvent`. *>
enum WindowEvent : char
{
	ACTIVATED,
	DEACTIVATED,
}

<* An event of a document. Rust: `accesskit_atspi_common::DocumentEvent`. *>
enum DocumentEvent : char
{
	LOAD_COMPLETE,
}

<* The variants of Rust's `accesskit_atspi_common::CacheEvent` (the tag of `CacheEvent`). *>
enum CacheEventKind : char
{
	ADDED,
	REMOVED,
}

<*
 A node entered or left the AT-SPI cache. Rust: `accesskit_atspi_common::CacheEvent` (`Added(FullNodeId)`,
 `Removed(FullNodeId)`).
*>
struct CacheEvent
{
	CacheEventKind kind;
	<* The node added or removed. *>
	FullNodeId node;
}

<* Rust: `accesskit_atspi_common::Event`'s variants. *>
enum EventKind : char
{
	OBJECT,
	WINDOW,
	DOCUMENT,
	CACHE,
}

<*
 An event for assistive technologies. Rust: `accesskit_atspi_common::Event`. OBJECT: `target` and `object`;
 WINDOW: `target.node`, `window_name` and `window`; DOCUMENT: `target.node` and `document`; CACHE: `cache` (whose
 node is also in `target.node`). Strings are borrowed for the duration of the callback.
*>
struct Event
{
	EventKind kind;
	NodeIdOrRoot target;
	ObjectEvent object;
	String window_name;
	WindowEvent window;
	DocumentEvent document;
	CacheEvent cache;
}

<* Rust: `Debug for Event` (enough to see what was emitted in tests and logs). *>
fn sz? Event.to_format(&self, Formatter* f) @dynamic
{
	String target = self.target.is_root ? "root" : string::tformat("%d", (uint128)self.target.node);
	switch (self.kind)
	{
		case OBJECT: return f.printf("Object(%s, %s)", target, self.object.kind);
		case WINDOW: return f.printf("Window(%s, %s, \"%s\")", target, self.window, self.window_name);
		case DOCUMENT: return f.printf("Document(%s, %s)", target, self.document);
		case CACHE: return f.printf("Cache(%s(%d))", self.cache.kind, (uint128)self.cache.node);
	}
}
