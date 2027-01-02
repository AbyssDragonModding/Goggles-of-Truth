<*
 UiStack: information about the chain of Uis a Ui is nested in (egui/src/ui_stack.rs), and the
 `ClosableTag` used by `Ui.close` (egui/src/containers/close_tag.rs).

 Rust keeps the stack in `Arc`s; here each node is allocated with the frame allocator of the Context (it lives
 until the end of the pass) and points to its parent.
*>
module egui;
import emath, ecolor, epaint;

<* What kind is this Ui? (What kind of container a Ui is.) Rust: `egui::UiKind`. *>
enum UiKind : char
{
	<* A Window. *>
	WINDOW,
	<* A CentralPanel. *>
	CENTRAL_PANEL,
	<* A left Panel (SidePanel). *>
	LEFT_PANEL,
	<* A right Panel (SidePanel). *>
	RIGHT_PANEL,
	<* A top Panel (TopBottomPanel). *>
	TOP_PANEL,
	<* A bottom Panel (TopBottomPanel). *>
	BOTTOM_PANEL,
	<* A modal Modal. *>
	MODAL,
	<* A Frame. *>
	FRAME,
	<* A ScrollArea. *>
	SCROLL_AREA,
	<* A Resize. *>
	RESIZE,
	<* The content of a regular menu. *>
	MENU,
	<* The content of a popup menu. *>
	POPUP,
	<* A tooltip, as shown by e.g. `Response.on_hover_ui`. *>
	TOOLTIP,
	<* A picker, such as color picker. *>
	PICKER,
	<* A table cell (from egui_extras). *>
	TABLE_CELL,
	<* An Area that is not of any other kind. *>
	GENERIC_AREA,
	<* A collapsible container, e.g. the body of a CollapsingHeader. *>
	COLLAPSIBLE,
}

<* Is this any kind of panel? Rust: `UiKind::is_panel`. *>
fn bool UiKind.is_panel(self)
{
	switch (self)
	{
		case CENTRAL_PANEL:
		case LEFT_PANEL:
		case RIGHT_PANEL:
		case TOP_PANEL:
		case BOTTOM_PANEL:
			return true;
		default:
			return false;
	}
}

<* Is this any kind of Area, i.e. floating (Window, Menu, Modal, Popup, Tooltip, Picker, GenericArea)? Rust: `UiKind::is_area`. *>
fn bool UiKind.is_area(self)
{
	switch (self)
	{
		case WINDOW:
		case MENU:
		case MODAL:
		case POPUP:
		case TOOLTIP:
		case PICKER:
		case GENERIC_AREA:
			return true;
		default:
			return false;
	}
}

// ---------------------------------------------------------------------------

<* Maximum number of tags in `UiTags`. *>
const UI_TAGS_CAPACITY = 8;

<* One tag of `UiTags`: a key with an optional value (`value.ptr == null`: no value). *>
struct UiTag
{
	String key;  // the tag name (borrowed)
	any value;   // the value (borrowed; must outlive the Ui), or null
}

<*
 User-chosen tags attached to a Ui, with optional values (inline storage). Rust: `egui::UiTags`
 (`HashMap<String, Option<Arc<dyn Any>>>`; here the values are borrowed `any` pointers).

 You can use this in any way you want, i.e. to set some tag on a Ui and then in your own widget check for the
 existence of this tag up the UiStack.

 Note that egui never sets any tags itself, so this is purely for user code. All tagging is transient, and will only
 live as long as the parent Ui, i.e. within a single render frame.

 (This port additionally stores the `ClosableTag` of `UiBuilder.closable` in these tags.)
*>
struct UiTags
{
	UiTag[UI_TAGS_CAPACITY] items;
	usz len;
}

<*
 Insert (or replace) a tag; `value` may be null (a tag without value). Rust: `UiTags::insert`.
 @require self.len < UI_TAGS_CAPACITY || self.contains(key) : "UiTags is full"
*>
fn void UiTags.insert(&self, String key, any value = null)
{
	foreach (&t : self.items[:self.len])
	{
		if (t.key == key)
		{
			t.value = value;
			return;
		}
	}
	self.items[self.len++] = { key, value };
}

<* Is there a tag with this key? Rust: `UiTags::contains`. *>
fn bool UiTags.contains(&self, String key)
{
	foreach (t : self.items[:self.len]) if (t.key == key) return true;
	return false;
}

<*
 Get the value of a tag. Rust: `UiTags::get_any`.

 Note that `NOT_FOUND` is returned both if the tag has no value, and if the key is not set at all.
 @return? NOT_FOUND
*>
fn any? UiTags.get_any(&self, String key)
{
	foreach (t : self.items[:self.len])
	{
		if (t.key == key && t.value.ptr) return t.value;
	}
	return NOT_FOUND~;
}

<*
 Get the value of a tag, if it is a `$Type`. Rust: `UiTags::get_downcast`.

 Note that `NOT_FOUND` is returned if the tag has no value, if the key is not set at all, or if the value has another
 type.
 @return? NOT_FOUND
*>
macro UiTags.get_downcast(&self, String key, $Type)
{
	any? v = self.get_any(key);
	if (catch v) return ($Type*)NOT_FOUND~;
	if (v.type != $Type::typeid) return ($Type*)NOT_FOUND~;
	return ($Type*)v.ptr;
}

// ---------------------------------------------------------------------------

<*
 Information about a Ui to be included in the corresponding UiStack, given by its creator (e.g. a container).
 Rust: `egui::UiStackInfo`.
*>
struct UiStackInfo
{
	bool has_kind;  // is `kind` set
	UiKind kind;    // what kind of container this is
	Frame frame;    // the frame painted around the Ui, if any
	UiTags tags;    // user tags
}

<* With this frame. Rust: `UiStackInfo::with_frame`. *>
fn UiStackInfo UiStackInfo.with_frame(self, Frame frame) { self.frame = frame; return self; }
<* Insert a tag with no value. Rust: `UiStackInfo::with_tag`. *>
fn UiStackInfo UiStackInfo.with_tag(self, String key) { self.tags.insert(key, null); return self; }
<* Insert a tag with some (borrowed) value. Rust: `UiStackInfo::with_tag_value`. *>
fn UiStackInfo UiStackInfo.with_tag_value(self, String key, any value) { self.tags.insert(key, value); return self; }

// ---------------------------------------------------------------------------

<*
 Information about a Ui and its parents: a node of the stack of Uis, with a link to the Ui it is nested in.
 Rust: `egui::UiStack`.

 UiStack serves to keep track of the current hierarchy of Uis, such that nested widgets or user code may adapt to the
 surrounding context or obtain layout information from a Ui that might be several steps higher in the hierarchy.

 Note: since UiStack contains a reference to its parent, it is both a stack, and a node within that stack. Most of its
 methods are about the specific node, but some methods walk up the hierarchy to provide information about the entire
 stack.
*>
struct UiStack
{
	<*
	 The unique id of this Ui. Globally unique, but NOT stable over time.

	 For the stable id scope, see `scope_id`.
	*>
	Id unique_id;
	<*
	 The scope id of this Ui. Stable over time, but shared with sibling Uis that were not given different id salts.

	 For a globally unique id, see `unique_id`.
	*>
	Id scope_id;
	UiStackInfo info;           // what its creator told about it
	Direction layout_direction; // main direction of its layout
	Rect min_rect;              // its min rect when it was created
	Rect max_rect;              // its max rect when it was created
	UiStack* parent;            // the Ui it is nested in, or null for a root Ui
	Classes classes;            // its style classes
}

<*
 What kind of container this is, if known. Rust: `UiStack::kind`.
 @return? NOT_FOUND
*>
fn UiKind? UiStack.kind(&self)
{
	if (!self.info.has_kind) return NOT_FOUND~;
	return self.info.kind;
}
<* The frame painted around the Ui. Rust: `UiStack::frame`. *>
fn Frame* UiStack.frame(&self) => &self.info.frame;
<* The user tags. Rust: `UiStack::tags`. *>
fn UiTags* UiStack.tags(&self) => &self.info.tags;
<* Is this Ui a panel? Rust: `UiStack::is_panel_ui`. *>
fn bool UiStack.is_panel_ui(&self) => self.info.has_kind && self.info.kind.is_panel();
<* Is this Ui an Area? Rust: `UiStack::is_area_ui`. *>
fn bool UiStack.is_area_ui(&self) => self.info.has_kind && self.info.kind.is_area();
<* Is this a root Ui (no parent), i.e. created with `ui::from_builder`? Rust: `UiStack::is_root_ui`. *>
fn bool UiStack.is_root_ui(&self) => self.parent == null;
<* Is this Ui a Frame with a visible stroke? Rust: `UiStack::has_visible_frame`. *>
fn bool UiStack.has_visible_frame(&self) => !self.info.frame.stroke_.is_empty();

<* The background color of this Ui. This blends together all frame fill colors up to the root. Rust: `UiStack::bg_color`. *>
fn Color32 UiStack.bg_color(&self)
{
	Color32 total = color32::TRANSPARENT;
	for (UiStack* node = self; node; node = node.parent)
	{
		Color32 fill = node.info.frame.fill_;
		if (fill != color32::TRANSPARENT)
		{
			total = fill.blend(total);
			if (total.is_opaque()) break;
		}
	}
	return total;
}

<* Return an iterator that walks the stack from this node to the root. Rust: `UiStack::iter`. *>
fn UiStackIterator UiStack.iter(&self) => { self };

<* Check if this node is or is contained in a Ui of a specific kind. Rust: `UiStack::contained_in`. *>
fn bool UiStack.contained_in(&self, UiKind kind)
{
	for (UiStack* node = self; node; node = node.parent)
	{
		if (node.info.has_kind && node.info.kind == kind) return true;
	}
	return false;
}

<* Does this Ui or any Ui it is nested in have this style class? Rust: `UiStack::has_class`. *>
fn bool UiStack.has_class(&self, String class)
{
	for (UiStack* node = self; node; node = node.parent)
	{
		if (node.classes.has_class(class)) return true;
	}
	return false;
}

<* Iterator that walks up a stack of UiStack nodes, from a node to the root. See `UiStack.iter`. Rust: `egui::UiStackIterator`. *>
struct UiStackIterator
{
	UiStack* next_; // the next node, or null when done
}

<*
 The next node. Rust: `Iterator::next`.
 @return? NOT_FOUND
*>
fn UiStack*? UiStackIterator.next(&self)
{
	UiStack* current = self.next_;
	if (!current) return NOT_FOUND~;
	self.next_ = current.parent;
	return current;
}

// ---------------------------------------------------------------------------

<*
 A tag (see `UiBuilder.closable`) that lets the contents of a container ask the container to close.
 Rust: `egui::containers::ClosableTag` (an `AtomicBool`; egui runs single-threaded here).
*>
struct ClosableTag
{
	bool close; // `set_close` was called
}

<* Ask the container to close. Rust: `ClosableTag::set_close`. *>
fn void ClosableTag.set_close(&self) => self.close = true;
<* Has `set_close` been called? Rust: `ClosableTag::should_close`. *>
fn bool ClosableTag.should_close(&self) => self.close;

<* Associated items of `UiStackInfo` (Rust: `UiStackInfo::...`). *>
module egui::ui_stack_info;
import egui;

<* Info about a Ui of a known kind. Rust: `UiStackInfo::new`. *>
fn UiStackInfo new(UiKind kind) => { .has_kind = true, .kind = kind };

<* Associated items of `ClosableTag` (Rust: `ClosableTag::...`). *>
module egui::closable_tag;
import egui;

<* The tag key of a ClosableTag. Rust: `ClosableTag::NAME`. *>
const String NAME = "egui_close_tag";
