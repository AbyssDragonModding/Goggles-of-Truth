<*
 UiBuilder: how to create a child Ui (egui/src/ui_builder.rs). Used with `Ui.new_child` and `Ui.scope_builder`.

   ui.scope_builder(ui_builder::new().id_salt("settings").layout(layout::left_to_right(CENTER)).sense(SENSE_CLICK),
       fn (Ui* ui, void* app) { ui.label("Hi"); }, app);

 The AccessKit options (`accessibility_parent`, `accessibility_label`, `accessibility_role`) go to the Ui's node in
 the accessibility tree (see `Context.accesskit_node_builder`).
*>
module egui;
import emath, ecolor, epaint;

<* Kind of an `IdSource`. *>
enum IdSourceKind : char
{
	<* Explicitly use this id (as scope id and unique id). *>
	EXPLICIT,
	<* Salt the parent id with this (derive the ids from the parent scope id and a salt). *>
	CHILD,
}

<*
 Is this Ui a root or a child of another Ui? Where the ids of a child Ui come from.
 Rust: `egui::ui_builder::IdSource` (`Explicit(Id)` / `Child(IdSalt)`).
*>
struct IdSource
{
	IdSourceKind kind; // which variant
	Id id;             // for EXPLICIT
	IdSalt salt;       // for CHILD
}

<*
 The properties specified when creating a top-level or child Ui. Rust: `egui::UiBuilder`.

 By default, everything is inherited from the parent, except for `max_rect` which by default is set to the parent's
 `available_rect_before_wrap`.

 See also `ui::from_builder` and `Ui.new_child` for uses.
*>
struct UiBuilder (HasClasses)
{
	bool has_id_source;          // is `id_source` set
	IdSource id_source;          // where the ids come from
	UiStackInfo ui_stack_info_;  // info for the UiStack
	bool has_layer_id;           // is `layer_id_` set
	LayerId layer_id_;           // paint to another layer
	bool has_max_rect;           // is `max_rect_` set
	Rect max_rect_;              // the space the Ui may use (default: what the parent has left)
	bool has_layout;             // is `layout_` set
	Layout layout_;              // the layout (default: the parent's)
	bool disabled_;              // make the Ui disabled
	bool invisible_;             // make the Ui invisible (and disabled)
	bool has_sizing_pass;        // is `sizing_pass_` set
	<*
	 Is this a sizing pass? If not set (`has_sizing_pass` false) it is inherited from the parent; a root defaults to
	 `false`.
	*>
	bool sizing_pass_;
	Style* style_;               // the style (borrowed, copied by `Ui.new_child`; null: the parent's)
	bool has_sense;              // is `sense_` set
	Sense sense_;                // what the Ui itself senses (default: hover)
	Classes classes;             // style classes of the Ui
	Id accessibility_parent_;    // the accessibility parent (ID_NULL: the parent Ui)
	bool has_accessibility_label; // is `accessibility_label_` set
	String accessibility_label_; // the name of the Ui's accessibility node (borrowed; copied when the Ui is made)
	bool has_accessibility_role; // is `accessibility_role_` set
	Role accessibility_role_;    // the role of the Ui's accessibility node (default: from its `UiKind`)
}

<* An id salt from a String, an IdSalt or an integer (Rust: `impl AsIdSalt`). *>
macro IdSalt to_id_salt(salt)
{
	$if $Typeof(salt)::typeid == String::typeid:
		return id_salt::new(salt);
	$else
		$if $Typeof(salt)::typeid == IdSalt::typeid:
			return salt;
		$else
			return id_salt::from_int((ulong)salt);
		$endif
	$endif
}

<*
 Seed the child Ui with this `salt` (a String, IdSalt or integer), which will be mixed with the scope id of the
 parent. Rust: `UiBuilder::id_salt`.

 You should give each Ui an `id_salt` that is unique within the parent, or give it none at all.
*>
macro UiBuilder UiBuilder.id_salt(self, salt)
{
	self.has_id_source = true;
	self.id_source = { .kind = CHILD, .salt = to_id_salt(salt) };
	return self;
}

<*
 Set the scope id of the new Ui to something independent of the parent Ui. Rust: `UiBuilder::scope_id`.

 This way child widgets can be moved in the ui tree without losing state. You have to ensure that in a frame the
 child widgets do not get rendered in multiple places.

 You should set the same unique `scope_id` at every place in the ui tree where you want the child widgets to share
 state. If the child widgets are not moved in the ui tree, use `UiBuilder.id_salt` instead.

 The `scope_id` is also used as the unique id of the new Ui, so it must be globally unique.
*>
fn UiBuilder UiBuilder.scope_id(self, Id scope_id)
{
	self.has_id_source = true;
	self.id_source = { .kind = EXPLICIT, .id = scope_id };
	return self;
}
<* Deprecated alias of `scope_id`. Rust: `UiBuilder::id`. *>
fn UiBuilder UiBuilder.id(self, Id id) => self.scope_id(id);
<* Provide some information about the new Ui being built (for the UiStack). Rust: `UiBuilder::ui_stack_info`. *>
fn UiBuilder UiBuilder.ui_stack_info(self, UiStackInfo info) { self.ui_stack_info_ = info; return self; }
<* Show the Ui in a different layer from its parent. Rust: `UiBuilder::layer_id`. *>
fn UiBuilder UiBuilder.layer_id(self, LayerId layer_id) { self.has_layer_id = true; self.layer_id_ = layer_id; return self; }
<*
 Set the max rectangle, within which widgets will go. Rust: `UiBuilder::max_rect`.

 New widgets will try to fit within this rectangle. Text labels will wrap to fit within `max_rect`. Separator lines
 will span the `max_rect`. If a new widget doesn't fit within the `max_rect` then the Ui will make room for it by
 expanding both `min_rect` and `max_rect`.

 If not set, this will be set to the parent's `available_rect_before_wrap`.
*>
fn UiBuilder UiBuilder.max_rect(self, Rect max_rect) { self.has_max_rect = true; self.max_rect_ = max_rect; return self; }
<* Override the layout. Will otherwise be inherited from the parent. Rust: `UiBuilder::layout`. *>
fn UiBuilder UiBuilder.layout(self, Layout layout) { self.has_layout = true; self.layout_ = layout; return self; }
<*
 Make the new Ui disabled, i.e. grayed-out and non-interactive. Rust: `UiBuilder::disabled`.

 Note that if the parent Ui is disabled, the child will always be disabled.

 See also `Ui.add_enabled`, `Ui.add_enabled_ui` and `Ui.is_enabled`.
*>
fn UiBuilder UiBuilder.disabled(self) { self.disabled_ = true; return self; }
<*
 Make the contents invisible; they still take up space. Rust: `UiBuilder::invisible`.

 Will also disable the Ui (see `UiBuilder.disabled`). If the parent Ui is invisible, the child will always be
 invisible.
*>
fn UiBuilder UiBuilder.invisible(self) { self.invisible_ = true; self.disabled_ = true; return self; }
<*
 Make the child Ui a sizing pass: one frame where we size up the contents of the Ui, without actually showing it
 (measure, don't justify or center). Rust: `UiBuilder::sizing_pass`.

 If the sizing pass flag is set on the parent, the child will inherit it automatically unless explicitly overridden
 with `no_sizing_pass`.
*>
fn UiBuilder UiBuilder.sizing_pass(self) { self.has_sizing_pass = true; self.sizing_pass_ = true; return self; }
<*
 Disable sizing mode for the new Ui, even if the parent is sizing. Rust: `UiBuilder::no_sizing_pass`.

 Use this for contents whose layout should not participate in sizing, such as widgets clipped inside a fixed
 viewport. Descendants inherit normal mode unless they explicitly enable `sizing_pass`.

 The new Ui retains its parent chain, visibility, enabled state, and input behavior. This does not change whether the
 current pass is discarded. To use a centered or justified layout, also specify `UiBuilder.layout`: the parent's
 inherited layout may already have been adjusted for sizing.
*>
fn UiBuilder UiBuilder.no_sizing_pass(self) { self.has_sizing_pass = true; self.sizing_pass_ = false; return self; }
<*
 Override the style (borrowed until the Ui is created). Otherwise will inherit the style of the parent.
 Rust: `UiBuilder::style`.
*>
fn UiBuilder UiBuilder.style(self, Style* style) { self.style_ = style; return self; }
<*
 Set if you want to sense clicks and/or drags, e.g. on the background (see `Ui.response`). Default is hover.
 Rust: `UiBuilder::sense`.

 The sense will be registered below the senses of any widgets contained in this Ui, so if the user clicks a button
 contained within this Ui, that button will receive the click instead.

 The response can be read early with `Ui.response`.
*>
fn UiBuilder UiBuilder.sense(self, Sense sense) { self.has_sense = true; self.sense_ = sense; return self; }

<*
 Make this Ui closable. Rust: `UiBuilder::closable`.

 Calling `Ui.close` in a child Ui will mark this Ui for closing. After `close` was called, `Ui.should_close` and
 `Response.should_close` will return `true` (for this frame).

 This works by adding a ClosableTag to the UiStackInfo; the tag is allocated with the temp allocator.
*>
fn UiBuilder UiBuilder.closable(self)
{
	ClosableTag* tag = mem::tnew(ClosableTag);
	self.ui_stack_info_.tags.insert(closable_tag::NAME, tag);
	return self;
}

<* The style classes, to read or change. Rust: `HasClasses::classes_mut`. *>
fn Classes* UiBuilder.classes_mut(&self) @dynamic => &self.classes;
<* Add a style class. Rust: `HasClasses::with_class`. *>
fn UiBuilder UiBuilder.with_class(self, ClassName class) { self.classes.add_class(class); return self; }

<*
 Set the accessibility parent for this Ui. Rust: `UiBuilder::accessibility_parent`.

 Pass `Ui.unique_id` or `Response.id`, not `Ui.scope_id`.

 This will override the automatic parent assignment for accessibility purposes.
 If not set, the parent Ui's ID will be used as the accessibility parent.
*>
fn UiBuilder UiBuilder.accessibility_parent(self, Id parent_id) { self.accessibility_parent_ = parent_id; return self; }

<*
 Name this Ui in the accessibility tree. Rust: `UiBuilder::accessibility_label`.

 Every `Ui` is a node there, with a role from its `UiKind`.
 A name lets a screen reader, or a test, tell this panel, popup or region from the others.
*>
fn UiBuilder UiBuilder.accessibility_label(self, String label)
{
	self.has_accessibility_label = true;
	self.accessibility_label_ = label;
	return self;
}

<*
 Give this Ui's node a role other than the one its `UiKind` implies, e.g. `Role.ALERT` for a toast.
 Rust: `UiBuilder::accessibility_role`.
*>
fn UiBuilder UiBuilder.accessibility_role(self, Role role)
{
	self.has_accessibility_role = true;
	self.accessibility_role_ = role;
	return self;
}

<*
 Give the node of the just registered Ui its role (the builder's, else the one of its `UiKind`) and label
 (Rust: the end of `Ui::new` / `Ui::new_child`). Nothing happens when AccessKit is disabled.
*>
fn void Ui.apply_builder_accessibility(&self, UiBuilder* builder) @private
{
	if (!self.ctx) return;
	AccessKitNode* node = self.ctx.accesskit_node_builder(self.unique_id_);
	if (!node) return;
	Role role = GENERIC_CONTAINER;
	if (builder.has_accessibility_role)
	{
		role = builder.accessibility_role_;
	}
	else if (self.stack_ && self.stack_.info.has_kind)
	{
		role = self.stack_.info.kind.accesskit_role();
	}
	node.set_role(role);
	if (builder.has_accessibility_label) node.set_label(builder.accessibility_label_);
}

<* Constructors of `UiBuilder` (Rust: `UiBuilder::...`). *>
module egui::ui_builder;
import egui;

<* A builder with all defaults (inherit everything from the parent). Rust: `UiBuilder::new`. *>
fn UiBuilder new() => {};
