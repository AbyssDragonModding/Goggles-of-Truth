<*
 accesskit: the data schema of [AccessKit](https://accesskit.dev/) 0.25.2, ported to C3 (Rust crate `accesskit`).

 AccessKit is a cross-platform accessibility infrastructure. A UI toolkit describes its UI as a tree of `Node`s and
 sends it, as a `TreeUpdate`, to a platform adapter (UI Automation on Windows, AT-SPI on Linux, NSAccessibility on
 macOS), which exposes it to assistive technologies such as screen readers. Requests from those technologies come
 back as `ActionRequest`s.

 Files: enums.c3 (`Role`, `Action`, `Toggled`, ... generated), geometry.c3 (`Affine`, `Point`, `Rect`, `Size`,
 `Vec2`), lib.c3 (ids, small value types and the `Node` storage), node_properties.c3 (the generated property and
 flag accessors of `Node`), tree.c3 (`TreeInfo`, `TreeUpdate`, `ActionData`, `ActionRequest` and the handler
 interfaces). consumer.c3 is a separate module, `accesskit_consumer` (Rust crate `accesskit_consumer`).

 Memory: a `Node` owns its strings and vectors, allocated with the allocator it was made with (`node::new(role,
 allocator)`); free it with `Node.free`. A `TreeUpdate` owns its nodes the same way (`TreeUpdate.free`). egui builds
 its nodes with the frame allocator, so the tree update of a frame lives as long as that frame's `FullOutput`.
*>
module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<* An optional property or value is not set (Rust: `None`). *>
excuse NOT_SET;

<* The inner type of `NodeId`. Rust: `accesskit::NodeIdContent`. *>
alias NodeIdContent = ulong;

<*
 The stable identity of a `Node`, unique within the node's tree.

 Each tree (root or subtree) has its own independent ID space. The same
 `NodeId` value can exist in different trees without conflict. When working
 with multiple trees, the combination of `NodeId` and `TreeId` uniquely
 identifies a node. (Rust: `accesskit::NodeId(u64)`; convert with a cast, `(NodeId)1`.)
*>
typedef NodeId = ulong;

<* Rust: `Debug for NodeId`: `#1`. *>
fn sz? NodeId.to_format(&self, Formatter* f) @dynamic => f.printf("#%d", (ulong)*self);

<*
 The stable identity of a tree.

 Use `tree_id::ROOT` for the main/root tree. For subtrees, use a random
 UUID (version 4) to avoid collisions between independently created trees.
 (Rust: `accesskit::TreeId(Uuid)`; the UUID as a 128-bit big-endian number, as `Uuid::as_u128`.)
*>
typedef TreeId = uint128;

<* Rust: `Debug for TreeId`: `TreeId(00000000-0000-0000-0000-000000000000)`. *>
fn sz? TreeId.to_format(&self, Formatter* f) @dynamic
{
	char[16] b = self.to_bytes();
	sz n = f.print("TreeId(")!;
	foreach (i, c : b)
	{
		if (i == 4 || i == 6 || i == 8 || i == 10) n += f.print("-")!;
		n += f.printf("%02x", c)!;
	}
	return n + f.print(")")!;
}

<* The 16 bytes of the UUID, big-endian (Rust: `Uuid::as_bytes`). *>
fn char[16] TreeId.to_bytes(self)
{
	char[16] b;
	uint128 v = (uint128)self;
	for (int i = 15; i >= 0; i--)
	{
		b[i] = (char)(v & 0xFF);
		v >>= 8;
	}
	return b;
}

<* Constructors of `TreeId`. *>
module accesskit::tree_id;
import accesskit;

<* A reserved tree ID for the root tree. This uses a nil UUID. Rust: `TreeId::ROOT`. *>
const TreeId ROOT = (TreeId)0;

<* The tree id with these 16 big-endian UUID bytes (Rust: `TreeId(Uuid::from_bytes(..))`). *>
fn TreeId from_bytes(char[16] b)
{
	uint128 v;
	foreach (c : b) v = (v << 8) | c;
	return (TreeId)v;
}

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<*
 Defines a custom action for a UI element.

 For example, a list UI can allow a user to reorder items in the list by dragging the
 items. (Rust: `accesskit::CustomAction`; `description` is owned by whoever holds the action.)
*>
struct CustomAction
{
	int id;
	String description;
}

<* Rust: `PartialEq for CustomAction`. *>
fn bool CustomAction.eq(self, CustomAction other) @operator(==) => self.id == other.id && self.description == other.description;

<* Rust: `Debug for CustomAction`. *>
fn sz? CustomAction.to_format(&self, Formatter* f) @dynamic
	=> f.printf("CustomAction { id: %d, description: %s }", self.id, fmt_str(self.description));

<* A position in the text of a `TEXT_RUN` node. Rust: `accesskit::TextPosition`. *>
struct TextPosition
{
	<* The node's role must be `Role::TextRun`. *>
	NodeId node;
	<*
	 The index of an item in `Node::character_lengths`, or the length
	 of that slice if the position is at the end of the line.
	*>
	usz character_index;
}

<* Rust: `Debug for TextPosition`. *>
fn sz? TextPosition.to_format(&self, Formatter* f) @dynamic
	=> f.printf("TextPosition { node: %s, character_index: %d }", self.node, self.character_index);

<* A text selection, or a caret. Rust: `accesskit::TextSelection`. *>
struct TextSelection
{
	<*
	 The position where the selection started, and which does not change
	 as the selection is expanded or contracted. If there is no selection
	 but only a caret, this must be equal to the value of `TextSelection::focus`.
	 This is also known as a degenerate selection.
	*>
	TextPosition anchor;
	<*
	 The active end of the selection, which changes as the selection
	 is expanded or contracted, or the position of the caret if there is
	 no selection.
	*>
	TextPosition focus;
}

<* Rust: `PartialEq for TextSelection`. *>
fn bool TextSelection.eq(self, TextSelection other) @operator(==)
	=> self.anchor.node == other.anchor.node && self.anchor.character_index == other.anchor.character_index
	&& self.focus.node == other.focus.node && self.focus.character_index == other.focus.character_index;

<* Rust: `Debug for TextSelection`. *>
fn sz? TextSelection.to_format(&self, Formatter* f) @dynamic
	=> f.printf("TextSelection { anchor: %s, focus: %s }", self.anchor, self.focus);

<*
 A color represented in 8-bit sRGB plus alpha. Rust: `accesskit::Color { red, green, blue, alpha }`, here a native
 `char[<4>]` (`.r .g .b .a`).
*>
typedef Color = char[<4>];

<* Rust: `Debug for Color`. *>
fn sz? Color.to_format(&self, Formatter* f) @dynamic
	=> f.printf("Color { red: %d, green: %d, blue: %d, alpha: %d }", self.r, self.g, self.b, self.a);

<* The style and color for a type of text decoration. Rust: `accesskit::TextDecoration`. *>
struct TextDecoration
{
	TextDecorationStyle style;
	Color color;
}

<* Rust: `PartialEq for TextDecoration`. *>
fn bool TextDecoration.eq(self, TextDecoration other) @operator(==)
	=> self.style == other.style && self.color == other.color;

<* Rust: `Debug for TextDecoration`. *>
fn sz? TextDecoration.to_format(&self, Formatter* f) @dynamic
	=> f.printf("TextDecoration { style: %s, color: %s }", self.style.rust_name(), self.color);

<* The bit of the action in an action mask. Rust: the private `Action::mask`. *>
fn uint Action.mask(self) => 1u << self.ordinal;

<*
 The action with this ordinal, or NOT_SET past the last one. Rust: the private `Action::n`.
 @return? NOT_SET
*>
fn Action? action_n(char value)
{
	if (value >= Action::values.len) return NOT_SET~;
	return Action::from_ordinal(value);
}

<* The actions of an action mask, in order (allocated with `allocator`). Rust: the private `action_mask_to_action_vec`. *>
fn Action[] action_mask_to_action_vec(uint mask, Allocator allocator = tmem)
{
	List{Action} actions;
	actions.init(allocator);
	for (char i = 0; ; i++)
	{
		Action? variant = action_n(i);
		if (catch variant) break;
		if (mask & variant.mask()) actions.push(variant);
	}
	return actions.array_view();
}

<* A boolean as a `Toggled` value. Rust: `impl From<bool> for Toggled`. *>
fn Toggled toggled_from_bool(bool b) => b ? Toggled.TRUE : Toggled.FALSE;

// ---------------------------------------------------------------------------------------------------------------------
// Property storage (Rust: the private `PropertyValue`, `PropertyIndices`, `Properties`)

<* The number of properties a node can have. *>
const usz PROPERTY_COUNT @private = PropertyId::values.len;

<* What a `PropertyValue` holds. Rust: the variants of the private `PropertyValue`. *>
enum PropertyKind : char @private
{
	NONE,
	NODE_ID_VEC,
	NODE_ID,
	STRING,
	F64,
	F32,
	USIZE,
	COLOR,
	TEXT_DECORATION,
	LENGTH_VEC,
	COORD_VEC,
	BOOL,
	UNIQUE_ENUM, // Rust has one variant per enum type; the property id says which enum it is
	AFFINE,
	RECT,
	TEXT_SELECTION,
	CUSTOM_ACTION_VEC,
	TREE_ID,
}

<* One property value. The owned kinds (strings, vectors, the boxed affine and text selection) use the node's allocator. *>
struct PropertyValue @private
{
	PropertyKind kind;
	sz cap; // capacity of `str` / the vectors, in elements (for `clone_from` and the pushers)
	union
	{
		NodeId[] node_ids;
		NodeId node_id;
		String str;
		double num_f64;
		float num_f32;
		usz usize;
		Color color;
		TextDecoration text_decoration;
		char[] lengths;
		float[] coords;
		bool boolean;
		char enum_value;
		Affine* affine; // boxed, as in Rust
		Rect rect;
		TextSelection* text_selection; // boxed, as in Rust
		CustomAction[] custom_actions;
		TreeId tree_id;
	}
}

<* Release what the value owns. *>
fn void PropertyValue.free(&self, Allocator allocator) @private
{
	switch (self.kind)
	{
		case NODE_ID_VEC: if (self.node_ids.ptr) alloc::free(allocator, self.node_ids.ptr);
		case STRING: if (self.str.ptr) alloc::free(allocator, self.str.ptr);
		case LENGTH_VEC: if (self.lengths.ptr) alloc::free(allocator, self.lengths.ptr);
		case COORD_VEC: if (self.coords.ptr) alloc::free(allocator, self.coords.ptr);
		case AFFINE: if (self.affine) alloc::free(allocator, self.affine);
		case TEXT_SELECTION: if (self.text_selection) alloc::free(allocator, self.text_selection);
		case CUSTOM_ACTION_VEC:
			foreach (a : self.custom_actions) if (a.description.ptr) alloc::free(allocator, a.description.ptr);
			if (self.custom_actions.ptr) alloc::free(allocator, self.custom_actions.ptr);
		default: break;
	}
	*self = {};
}

<* A deep copy, allocated with `allocator`. Rust: `Clone for PropertyValue`. *>
fn PropertyValue PropertyValue.clone(&self, Allocator allocator) @private
{
	PropertyValue v = *self;
	switch (self.kind)
	{
		case NODE_ID_VEC:
			v.node_ids = self.node_ids.len ? alloc::clone_slice(allocator, self.node_ids) : (NodeId[]){};
			v.cap = self.node_ids.len;
		case STRING:
			v.str = self.str.len ? self.str.copy(allocator) : self.str.ptr ? "".copy(allocator) : (String){};
			v.cap = self.str.len;
		case LENGTH_VEC:
			v.lengths = self.lengths.len ? alloc::clone_slice(allocator, self.lengths) : (char[]){};
			v.cap = self.lengths.len;
		case COORD_VEC:
			// An empty coordinate vector is still set (Rust: `Some(&[])`), so it keeps a non-null pointer.
			v.coords = alloc::alloc_array(allocator, float, math::max(self.coords.len, (sz)1))[:self.coords.len];
			v.coords[..] = self.coords[..];
			v.cap = math::max(self.coords.len, (sz)1);
		case AFFINE:
			v.affine = alloc::new(allocator, Affine);
			*v.affine = *self.affine;
		case TEXT_SELECTION:
			v.text_selection = alloc::new(allocator, TextSelection);
			*v.text_selection = *self.text_selection;
		case CUSTOM_ACTION_VEC:
			v.custom_actions = self.custom_actions.len ? alloc::clone_slice(allocator, self.custom_actions) : (CustomAction[]){};
			foreach (&a : v.custom_actions) a.description = a.description.copy(allocator);
			v.cap = self.custom_actions.len;
		default: break;
	}
	return v;
}

<*
 Make `self` a copy of `source`, reusing the buffers of `self` when they are big enough and of the same kind.
 Rust: `PropertyValue::clone_from`.
*>
fn void PropertyValue.clone_from(&self, Allocator allocator, PropertyValue* source) @private
{
	if (self.kind == source.kind)
	{
		switch (self.kind)
		{
			case STRING:
				if (self.cap >= source.str.len && self.str.ptr)
				{
					((char*)self.str.ptr)[:source.str.len] = source.str[..];
					self.str = (String)self.str.ptr[:source.str.len];
					return;
				}
			case LENGTH_VEC:
				if (self.cap >= source.lengths.len && self.lengths.ptr)
				{
					self.lengths.ptr[:source.lengths.len] = source.lengths[..];
					self.lengths = self.lengths.ptr[:source.lengths.len];
					return;
				}
			case NODE_ID_VEC:
				if (self.cap >= source.node_ids.len && self.node_ids.ptr)
				{
					self.node_ids.ptr[:source.node_ids.len] = source.node_ids[..];
					self.node_ids = self.node_ids.ptr[:source.node_ids.len];
					return;
				}
			case COORD_VEC:
				if (self.cap >= source.coords.len && self.coords.ptr)
				{
					self.coords.ptr[:source.coords.len] = source.coords[..];
					self.coords = self.coords.ptr[:source.coords.len];
					return;
				}
			case AFFINE:
				*self.affine = *source.affine;
				return;
			case TEXT_SELECTION:
				*self.text_selection = *source.text_selection;
				return;
			default:
				break;
		}
	}
	self.free(allocator);
	*self = source.clone(allocator);
}

<* Rust: `PartialEq for PropertyValue`. *>
fn bool PropertyValue.eq(&self, PropertyValue* other) @private
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case NONE: return true;
		case NODE_ID_VEC: return self.node_ids == other.node_ids;
		case NODE_ID: return self.node_id == other.node_id;
		case STRING: return self.str == other.str;
		case F64: return self.num_f64 == other.num_f64;
		case F32: return self.num_f32 == other.num_f32;
		case USIZE: return self.usize == other.usize;
		case COLOR: return self.color == other.color;
		case TEXT_DECORATION: return self.text_decoration == other.text_decoration;
		case LENGTH_VEC: return self.lengths == other.lengths;
		case COORD_VEC: return self.coords == other.coords;
		case BOOL: return self.boolean == other.boolean;
		case UNIQUE_ENUM: return self.enum_value == other.enum_value;
		case AFFINE: return *self.affine == *other.affine;
		case RECT: return self.rect == other.rect;
		case TEXT_SELECTION: return *self.text_selection == *other.text_selection;
		case CUSTOM_ACTION_VEC:
			if (self.custom_actions.len != other.custom_actions.len) return false;
			foreach (i, a : self.custom_actions) if (a != other.custom_actions[i]) return false;
			return true;
		case TREE_ID: return self.tree_id == other.tree_id;
	}
}

// ---------------------------------------------------------------------------------------------------------------------
// Node

<*
 A single accessible object. A complete UI is represented as a tree of these.

 For brevity, and to make more of the documentation usable in bindings
 to other languages, documentation of getter methods is written as if
 documenting fields in a struct, and such methods are referred to
 as properties.

 (Rust: `accesskit::Node`. C3: a node owns its property values, allocated with `allocator` (`mem` when the node
 was zero-initialised); release them with `free`. Copying the struct does not copy them: use `clone`.)
*>
struct Node (Printable)
{
	Role role_; // see `role`
	uint actions_; // supported actions, a mask of `Action.mask`
	uint child_actions_; // actions supported on the direct children
	uint flags_; // a mask of the private `Flag`
	char[PROPERTY_COUNT] indices; // index + 1 into `values` of each property, 0 = never set
	PropertyValue[] values; // the values, in the order the properties were first set (`values_cap` allocated)
	sz values_cap;
	Allocator allocator; // what the values are allocated with (null: `mem`)
}

<* The allocator of the node's values. *>
fn Allocator Node.alloc(&self) @private => self.allocator ? self.allocator : mem;

<* Release the property values (Rust: `Drop for Node`). The node becomes empty, with the same role and allocator. *>
fn void Node.free(&self)
{
	Allocator a = self.alloc();
	foreach (&v : self.values) v.free(a);
	if (self.values.ptr) alloc::free(a, self.values.ptr);
	*self = { .role_ = self.role_, .allocator = self.allocator };
}

<* The role. Rust: `Node::role`. *>
fn Role Node.role(&self) => self.role_;
<* Rust: `Node::set_role`. *>
fn void Node.set_role(&self, Role value) => self.role_ = value;

<* Rust: `Node::supports_action`. *>
fn bool Node.supports_action(&self, Action action) => (self.actions_ & action.mask()) != 0;
<* Rust: `Node::add_action`. *>
fn void Node.add_action(&self, Action action) => self.actions_ |= action.mask();
<* Rust: `Node::remove_action`. *>
fn void Node.remove_action(&self, Action action) => self.actions_ &= ~action.mask();
<* Rust: `Node::clear_actions`. *>
fn void Node.clear_actions(&self) => self.actions_ = 0;

<*
 Return whether the specified action is in the set supported on this node's
 direct children in the filtered tree.
*>
fn bool Node.child_supports_action(&self, Action action) => (self.child_actions_ & action.mask()) != 0;
<*
 Add the specified action to the set supported on this node's direct
 children in the filtered tree.
*>
fn void Node.add_child_action(&self, Action action) => self.child_actions_ |= action.mask();
<*
 Remove the specified action from the set supported on this node's direct
 children in the filtered tree.
*>
fn void Node.remove_child_action(&self, Action action) => self.child_actions_ &= ~action.mask();
<*
 Clear the set of actions supported on this node's direct children in the
 filtered tree.
*>
fn void Node.clear_child_actions(&self) => self.child_actions_ = 0;

<* The raw mask of supported actions (Rust: the private `actions` field; for serialization and adapters). *>
fn uint Node.action_mask(&self) => self.actions_;
<* The raw mask of actions supported on the children (Rust: the private `child_actions` field). *>
fn uint Node.child_action_mask(&self) => self.child_actions_;

<* The value of a property, or null when it is not set. *>
fn PropertyValue* Node.get_property(&self, PropertyId id) @private
{
	char index = self.indices[id.ordinal];
	if (!index) return null;
	PropertyValue* v = &self.values[index - 1];
	return v.kind == NONE ? null : v;
}

<* The slot of a property, created (with kind NONE) when it was never set. Rust: `Properties::get_mut`. *>
fn PropertyValue* Node.property_slot(&self, PropertyId id) @private
{
	char index = self.indices[id.ordinal];
	if (index) return &self.values[index - 1];
	if (self.values.len == self.values_cap)
	{
		sz cap = self.values_cap ? self.values_cap * 2 : 4;
		PropertyValue[] grown = alloc::new_array(self.alloc(), PropertyValue, cap);
		grown[:self.values.len] = self.values[..];
		if (self.values.ptr) alloc::free(self.alloc(), self.values.ptr);
		self.values = grown[:self.values.len];
		self.values_cap = cap;
	}
	self.values = self.values.ptr[:self.values.len + 1];
	self.values[^1] = {};
	self.indices[id.ordinal] = (char)self.values.len;
	return &self.values[^1];
}

<* Set a property to a value that owns nothing, or whose buffers are already allocated with the node's allocator. Rust: `Properties::set`. *>
fn void Node.set_property(&self, PropertyId id, PropertyValue value) @private
{
	PropertyValue* slot = self.property_slot(id);
	slot.free(self.alloc());
	*slot = value;
}

<* Unset a property (Rust: `Properties::clear`: the slot stays, holding nothing). *>
fn void Node.clear_property(&self, PropertyId id) @private
{
	char index = self.indices[id.ordinal];
	if (index) self.values[index - 1].free(self.alloc());
}

fn NodeId[] Node.get_node_id_vec(&self, PropertyId id) @private
{
	PropertyValue* v = self.get_property(id);
	return v && v.kind == NODE_ID_VEC ? v.node_ids : (NodeId[]){};
}

fn void Node.set_node_id_vec(&self, PropertyId id, NodeId[] value) @private
{
	NodeId[] copy = value.len ? alloc::clone_slice(self.alloc(), value) : (NodeId[]){};
	self.set_property(id, { .kind = NODE_ID_VEC, .node_ids = copy, .cap = value.len });
}

fn void Node.push_to_node_id_vec(&self, PropertyId id, NodeId item) @private
{
	PropertyValue* v = self.property_slot(id);
	if (v.kind != NODE_ID_VEC)
	{
		v.free(self.alloc());
		*v = { .kind = NODE_ID_VEC };
	}
	if (v.node_ids.len == v.cap)
	{
		sz cap = v.cap ? v.cap * 2 : 4;
		NodeId[] grown = alloc::alloc_array(self.alloc(), NodeId, cap);
		grown[:v.node_ids.len] = v.node_ids[..];
		if (v.node_ids.ptr) alloc::free(self.alloc(), v.node_ids.ptr);
		v.node_ids = grown[:v.node_ids.len];
		v.cap = cap;
	}
	v.node_ids = v.node_ids.ptr[:v.node_ids.len + 1];
	v.node_ids[^1] = item;
}

fn CustomAction[] Node.get_custom_action_vec(&self, PropertyId id) @private
{
	PropertyValue* v = self.get_property(id);
	return v && v.kind == CUSTOM_ACTION_VEC ? v.custom_actions : (CustomAction[]){};
}

fn void Node.set_custom_action_vec(&self, PropertyId id, CustomAction[] value) @private
{
	PropertyValue tmp = { .kind = CUSTOM_ACTION_VEC, .custom_actions = value };
	self.set_property(id, tmp.clone(self.alloc()));
}

fn void Node.push_to_custom_action_vec(&self, PropertyId id, CustomAction item) @private
{
	PropertyValue* v = self.property_slot(id);
	if (v.kind != CUSTOM_ACTION_VEC)
	{
		v.free(self.alloc());
		*v = { .kind = CUSTOM_ACTION_VEC };
	}
	if (v.custom_actions.len == v.cap)
	{
		sz cap = v.cap ? v.cap * 2 : 4;
		CustomAction[] grown = alloc::new_array(self.alloc(), CustomAction, cap);
		grown[:v.custom_actions.len] = v.custom_actions[..];
		if (v.custom_actions.ptr) alloc::free(self.alloc(), v.custom_actions.ptr);
		v.custom_actions = grown[:v.custom_actions.len];
		v.cap = cap;
	}
	v.custom_actions = v.custom_actions.ptr[:v.custom_actions.len + 1];
	v.custom_actions[^1] = { item.id, item.description.copy(self.alloc()) };
}

fn String? Node.get_string_property(&self, PropertyId id) @private
{
	PropertyValue* v = self.get_property(id);
	if (!v || v.kind != STRING) return NOT_SET~;
	return v.str;
}

fn void Node.set_string_property(&self, PropertyId id, String value) @private
{
	// An empty string is still set (Rust: `Some("")`), so it keeps a non-null pointer.
	String copy = value.copy(self.alloc());
	self.set_property(id, { .kind = STRING, .str = copy, .cap = value.len });
}

fn char[] Node.get_length_vec_property(&self, PropertyId id) @private
{
	PropertyValue* v = self.get_property(id);
	return v && v.kind == LENGTH_VEC ? v.lengths : (char[]){};
}

fn void Node.set_length_vec_property(&self, PropertyId id, char[] value) @private
{
	char[] copy = value.len ? alloc::clone_slice(self.alloc(), value) : (char[]){};
	self.set_property(id, { .kind = LENGTH_VEC, .lengths = copy, .cap = value.len });
}

fn float[]? Node.get_coord_vec_property(&self, PropertyId id) @private
{
	PropertyValue* v = self.get_property(id);
	if (!v || v.kind != COORD_VEC) return NOT_SET~;
	return v.coords;
}

fn void Node.set_coord_vec_property(&self, PropertyId id, float[] value) @private
{
	PropertyValue tmp = { .kind = COORD_VEC, .coords = value };
	self.set_property(id, tmp.clone(self.alloc()));
}

fn void Node.set_affine_property(&self, PropertyId id, Affine value) @private
{
	Affine* boxed = alloc::new(self.alloc(), Affine);
	*boxed = value;
	self.set_property(id, { .kind = AFFINE, .affine = boxed });
}

fn void Node.set_text_selection_property(&self, PropertyId id, TextSelection value) @private
{
	TextSelection* boxed = alloc::new(self.alloc(), TextSelection);
	*boxed = value;
	self.set_property(id, { .kind = TEXT_SELECTION, .text_selection = boxed });
}

<* A deep copy, allocated with `allocator`. Rust: `Clone for Node`. *>
fn Node Node.clone(&self, Allocator allocator = mem)
{
	Node out = { .role_ = self.role_, .actions_ = self.actions_, .child_actions_ = self.child_actions_,
	             .flags_ = self.flags_, .indices = self.indices, .allocator = allocator };
	if (self.values.len)
	{
		out.values = alloc::new_array(allocator, PropertyValue, self.values.len);
		out.values_cap = self.values.len;
		foreach (i, &v : self.values) out.values[i] = v.clone(allocator);
	}
	return out;
}

<*
 Make `self` a copy of `source`, reusing the string and vector buffers of `self` where it can (values at the same
 position, of the same kind, with enough room). Rust: `Node::clone_from`.
*>
fn void Node.clone_from(&self, Node* source)
{
	Allocator a = self.alloc();
	self.role_ = source.role_;
	self.actions_ = source.actions_;
	self.child_actions_ = source.child_actions_;
	self.flags_ = source.flags_;
	self.indices = source.indices;
	// Rust: `source.values.clone_into(&mut self.values)`: truncate, `clone_from` the common prefix, then extend.
	for (sz i = source.values.len; i < self.values.len; i++) self.values[i].free(a);
	if (self.values.len > source.values.len) self.values = self.values[:source.values.len];
	foreach (i, &v : self.values) v.clone_from(a, &source.values[i]);
	if (self.values_cap < source.values.len)
	{
		PropertyValue[] grown = alloc::new_array(a, PropertyValue, source.values.len);
		grown[:self.values.len] = self.values[..];
		if (self.values.ptr) alloc::free(a, self.values.ptr);
		self.values = grown[:self.values.len];
		self.values_cap = source.values.len;
	}
	sz have = self.values.len;
	self.values = self.values.ptr[:source.values.len];
	for (sz i = have; i < source.values.len; i++) self.values[i] = source.values[i].clone(a);
}

<* Rust: `PartialEq for Node` (properties compare by value, whatever order they were set in). *>
fn bool Node.eq(&self, Node* other)
{
	if (self.role_ != other.role_ || self.actions_ != other.actions_ || self.child_actions_ != other.child_actions_
	    || self.flags_ != other.flags_) return false;
	PropertyValue none = {};
	for (usz i = 0; i < PROPERTY_COUNT; i++)
	{
		PropertyValue* a = self.indices[i] ? &self.values[self.indices[i] - 1] : &none;
		PropertyValue* b = other.indices[i] ? &other.values[other.indices[i] - 1] : &none;
		if (!a.eq(b)) return false;
	}
	return true;
}

<* Format a property value as Rust's `Debug` does. *>
fn sz? PropertyValue.debug(&self, PropertyId id, Formatter* f) @private
{
	switch (self.kind)
	{
		case NONE: return 0;
		case NODE_ID_VEC:
			sz n = f.print("[")!;
			foreach (i, v : self.node_ids) n += f.printf(i ? ", %s" : "%s", v)!;
			return n + f.print("]")!;
		case NODE_ID: return f.printf("%s", self.node_id);
		case STRING: return f.print(fmt_str(self.str));
		case F64: return f.print(fmt_f64(self.num_f64));
		case F32: return f.print(fmt_f64(self.num_f32, true));
		case USIZE: return f.printf("%d", self.usize);
		case COLOR: return f.printf("%s", self.color);
		case TEXT_DECORATION: return f.printf("%s", self.text_decoration);
		case LENGTH_VEC:
			sz n = f.print("[")!;
			foreach (i, v : self.lengths) n += f.printf(i ? ", %d" : "%d", v)!;
			return n + f.print("]")!;
		case COORD_VEC:
			sz n = f.print("[")!;
			foreach (i, v : self.coords) n += f.printf(i ? ", %s" : "%s", fmt_f64(v, true))!;
			return n + f.print("]")!;
		case BOOL: return f.print(self.boolean ? "true" : "false");
		case UNIQUE_ENUM: return f.print(unique_enum_rust_name(id, self.enum_value));
		case AFFINE: return f.printf("%s", *self.affine);
		case RECT: return f.printf("%s", self.rect);
		case TEXT_SELECTION: return f.printf("%s", *self.text_selection);
		case CUSTOM_ACTION_VEC:
			sz n = f.print("[")!;
			foreach (i, v : self.custom_actions) n += f.printf(i ? ", %s" : "%s", v)!;
			return n + f.print("]")!;
		case TREE_ID: return f.printf("%s", self.tree_id);
	}
}

<* The Rust name of the value `ordinal` of the enum that the UNIQUE_ENUM property `id` holds. *>
fn String unique_enum_rust_name(PropertyId id, char ordinal) @private
{
	switch (id)
	{
		case INVALID: return Invalid::from_ordinal(ordinal).rust_name();
		case TOGGLED: return Toggled::from_ordinal(ordinal).rust_name();
		case LIVE: return Live::from_ordinal(ordinal).rust_name();
		case TEXT_DIRECTION: return TextDirection::from_ordinal(ordinal).rust_name();
		case ORIENTATION: return Orientation::from_ordinal(ordinal).rust_name();
		case SORT_DIRECTION: return SortDirection::from_ordinal(ordinal).rust_name();
		case ARIA_CURRENT: return AriaCurrent::from_ordinal(ordinal).rust_name();
		case AUTO_COMPLETE: return AutoComplete::from_ordinal(ordinal).rust_name();
		case HAS_POPUP: return HasPopup::from_ordinal(ordinal).rust_name();
		case LIST_STYLE: return ListStyle::from_ordinal(ordinal).rust_name();
		case TEXT_ALIGN: return TextAlign::from_ordinal(ordinal).rust_name();
		case VERTICAL_OFFSET: return VerticalOffset::from_ordinal(ordinal).rust_name();
		default: return "?";
	}
}

<*
 Rust: `Debug for Node`: `Node { role: Button, actions: [Click], is_hidden: true, children: [#1], label: "x" }`.
 Only what is set is listed (empty vectors are left out).
*>
fn sz? Node.to_format(&self, Formatter* f) @dynamic
{
	sz n = f.printf("Node { role: %s", self.role_.rust_name())!;
	Action[] actions = action_mask_to_action_vec(self.actions_);
	if (actions.len)
	{
		n += f.print(", actions: [")!;
		foreach (i, a : actions) n += (sz)(f.print(i ? ", " : "")! + f.print(a.rust_name())!);
		n += f.print("]")!;
	}
	Action[] child_actions = action_mask_to_action_vec(self.child_actions_);
	if (child_actions.len)
	{
		n += f.print(", child_actions: [")!;
		foreach (i, a : child_actions) n += (sz)(f.print(i ? ", " : "")! + f.print(a.rust_name())!);
		n += f.print("]")!;
	}
	foreach (i, name : FLAG_GETTER_NAMES)
	{
		if (self.flags_ & (1u << i)) n += f.printf(", %s: true", name)!;
	}
	foreach (id : DEBUG_ORDER)
	{
		PropertyValue* v = self.get_property(id);
		if (!v) continue;
		if (v.kind == NODE_ID_VEC && !v.node_ids.len) continue;
		if (v.kind == LENGTH_VEC && !v.lengths.len) continue;
		n += f.printf(", %s: ", PROPERTY_GETTER_NAMES[id.ordinal])!;
		n += v.debug(id, f)!;
	}
	PropertyValue* ca = self.get_property(CUSTOM_ACTIONS);
	if (ca && ca.custom_actions.len)
	{
		n += f.print(", custom_actions: ")!;
		n += ca.debug(CUSTOM_ACTIONS, f)!;
	}
	return n + f.print(" }")!;
}

<* Constructors of `Node`. *>
module accesskit::node;
import accesskit;

<* A node with this role and nothing else, whose values will be allocated with `allocator`. Rust: `Node::new`. *>
fn Node new(Role role, Allocator allocator = mem) => { .role_ = role, .allocator = allocator };

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------------------------------------------------
// Formatting helpers (Rust's `Debug` output for floats and strings, serde names)

<*
 A float as Rust's `Debug` prints it: the shortest text that reads back as the same value, with `.0` for integral
 values (`1.0`, `0.5`, `1e21`, `NaN`, `inf`). With `as_f32` the shortest text for the `float` value. Allocated with tmem.
*>
fn String fmt_f64(double v, bool as_f32 = false)
{
	if (math::is_nan(v)) return "NaN";
	if (math::is_inf(v)) return v > 0 ? "inf" : "-inf";
	if (v == math::floor(v) && math::abs(v) < 1e16) return string::tformat("%d.0", (long)v);
	for (int p = 1; p <= 17; p++)
	{
		String s = string::tformat(string::tformat("%%.%dg", p), v);
		double? back = s.to_double();
		if (try back)
		{
			if (as_f32 ? (float)back == (float)v : back == v) return s;
		}
	}
	return string::tformat("%g", v);
}

<* A string as Rust's `Debug` prints it: quoted, with `"` and `\` escaped (allocated with tmem). *>
fn String fmt_str(String s)
{
	DString d;
	d.init(tmem);
	d.append('"');
	foreach (c : s)
	{
		switch (c)
		{
			case '"': d.append("\\\"");
			case '\\': d.append("\\\\");
			case '\n': d.append("\\n");
			case '\r': d.append("\\r");
			case '\t': d.append("\\t");
			default: d.append(c);
		}
	}
	d.append('"');
	return d.str_view();
}

<* The serde (camelCase) spelling of a Rust (PascalCase) name, allocated with `allocator`. *>
fn String serde_name_of(String rust_name, Allocator allocator = tmem)
{
	char[] s = rust_name.copy(allocator);
	if (s.len && s[0] >= 'A' && s[0] <= 'Z') s[0] += 'a' - 'A';
	return (String)s;
}

<* Is `name` the serde (camelCase) spelling of the Rust name `rust_name`? *>
fn bool serde_name_matches(String rust_name, String name)
{
	if (rust_name.len != name.len || !name.len) return false;
	char first = rust_name[0] >= 'A' && rust_name[0] <= 'Z' ? rust_name[0] + ('a' - 'A') : rust_name[0];
	return first == name[0] && rust_name[1..] == name[1..];
}
