<*
 AccessKit trees and actions (accesskit/src/lib.rs): `TreeInfo`, `TreeUpdate`, `ActionData`, `ActionRequest` and the
 `ActivationHandler` / `ActionHandler` / `DeactivationHandler` interfaces that platform adapters call.
*>
module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<* Information about the tree as a whole. Rust: `accesskit::TreeInfo` (the strings are owned by the holder). *>
struct TreeInfo
{
	<*
	 The identifier of the tree's root node.

	 For subtrees, this must be set to the ID of the root node within the subtree.
	*>
	NodeId root;
	bool has_toolkit_name; // is `toolkit_name` set (Rust: `Option<String>`)
	<* The name of the UI toolkit in use. *>
	String toolkit_name;
	bool has_toolkit_version; // is `toolkit_version` set (Rust: `Option<String>`)
	<* The version of the UI toolkit. *>
	String toolkit_version;
}

// Rust's deprecated alias `accesskit::Tree = TreeInfo` is not ported: it would clash with `accesskit_consumer::Tree`.

<* A deep copy (strings allocated with `allocator`). *>
fn TreeInfo TreeInfo.clone(&self, Allocator allocator = mem)
{
	TreeInfo t = *self;
	if (t.has_toolkit_name) t.toolkit_name = t.toolkit_name.copy(allocator);
	if (t.has_toolkit_version) t.toolkit_version = t.toolkit_version.copy(allocator);
	return t;
}

<* Release the strings (allocated with `allocator`). *>
fn void TreeInfo.free(&self, Allocator allocator = mem)
{
	if (self.has_toolkit_name && self.toolkit_name.ptr) alloc::free(allocator, self.toolkit_name.ptr);
	if (self.has_toolkit_version && self.toolkit_version.ptr) alloc::free(allocator, self.toolkit_version.ptr);
	*self = { .root = self.root };
}

<* Rust: `PartialEq for TreeInfo`. *>
fn bool TreeInfo.eq(&self, TreeInfo* other)
	=> self.root == other.root && self.has_toolkit_name == other.has_toolkit_name
	&& (!self.has_toolkit_name || self.toolkit_name == other.toolkit_name)
	&& self.has_toolkit_version == other.has_toolkit_version
	&& (!self.has_toolkit_version || self.toolkit_version == other.toolkit_version);

<* Constructors of `TreeInfo`. *>
module accesskit::tree_info;
import accesskit;

<* A tree with this root, without toolkit information. Rust: `TreeInfo::new`. *>
fn TreeInfo new(NodeId root) => { .root = root };

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<* One `(NodeId, Node)` pair of a `TreeUpdate` (Rust: the tuple in `TreeUpdate::nodes`). *>
struct NodeEntry
{
	NodeId id;
	Node node;
}

<*
 A serializable representation of an atomic change to a tree.

 The sender and receiver must be in sync; the update is only meant
 to bring the tree from a specific previous state into its next state.
 Trying to apply it to the wrong tree should immediately panic.

 Note that for performance, an update should only include nodes that are
 new or changed. AccessKit platform adapters will avoid raising extraneous
 events for nodes that have not changed since the previous update,
 but there is still a cost in processing these nodes and replacing
 the previous instances.

 (Rust: `accesskit::TreeUpdate`. C3: owns its nodes and the toolkit strings of `tree`; `free` releases them with
 the allocator of `nodes`.)
*>
struct TreeUpdate
{
	<*
	 Zero or more new or updated nodes. Order doesn't matter.

	 Each node in this list will overwrite any existing node with the same ID.
	 This means that when updating a node, fields that are unchanged
	 from the previous version must still be set to the same values
	 as before.

	 It is an error for any node in this list to not be either the root
	 or a child of another node. For nodes other than the root, the parent
	 must be either an unchanged node already in the tree, or another node
	 in this list.

	 To add a child to the tree, the list must include both the child
	 and an updated version of the parent with the child's ID added to
	 `Node::children`.

	 To remove a child and all of its descendants, this list must include
	 an updated version of the parent node with the child's ID removed
	 from `Node::children`. Neither the child nor any of its descendants
	 may be included in this list.
	*>
	List{NodeEntry} nodes;
	bool has_tree; // is `tree` set (Rust: `Option<TreeInfo>`)
	<*
	 Rarely updated information about the tree as a whole. This may be omitted
	 if it has not changed since the previous update, but providing the same
	 information again is also allowed. This is required when initializing
	 a tree.
	*>
	TreeInfo tree;
	<*
	 The identifier of the tree that this update applies to.

	 Use `tree_id::ROOT` for the main/root tree. For subtrees, use a unique
	 `TreeId` that identifies the subtree.

	 When updating a subtree (non-ROOT tree_id):
	 - A graft node with `Node::tree_id` set to this tree's ID must already
	   exist in the parent tree before the first subtree update.
	 - The first update for a subtree must include `tree` data.
	*>
	TreeId tree_id;
	<*
	 The node within this tree that has keyboard focus when the native
	 host (e.g. window) has focus. If no specific node within the tree
	 has keyboard focus, this must be set to the root. The latest focus state
	 must be provided with every tree update, even if the focus state
	 didn't change in a given update.

	 For subtrees, this specifies which node has focus when the subtree
	 itself is focused (i.e., when focus is on the graft node in the parent
	 tree).
	*>
	NodeId focus;
}

<* An empty update whose node list is allocated with `allocator`. *>
fn void TreeUpdate.init(&self, Allocator allocator = mem)
{
	*self = {};
	self.nodes.init(allocator);
}

<* Add a node, taking it over (it must be allocated with the update's allocator, or be freed by its own). *>
fn void TreeUpdate.push(&self, NodeId id, Node node) => self.nodes.push({ id, node });

<* Release the nodes and the tree information. *>
fn void TreeUpdate.free(&self)
{
	Allocator a = self.nodes.allocator ? self.nodes.allocator : mem;
	foreach (&e : self.nodes) e.node.free();
	self.nodes.free();
	if (self.has_tree) self.tree.free(a);
	*self = {};
}

<* A deep copy, allocated with `allocator`. Rust: `Clone for TreeUpdate`. *>
fn TreeUpdate TreeUpdate.clone(&self, Allocator allocator = mem)
{
	TreeUpdate out;
	out.init(allocator);
	foreach (&e : self.nodes) out.nodes.push({ e.id, e.node.clone(allocator) });
	out.has_tree = self.has_tree;
	if (self.has_tree) out.tree = self.tree.clone(allocator);
	out.tree_id = self.tree_id;
	out.focus = self.focus;
	return out;
}

<* The node with this id in the update, or null. *>
fn Node* TreeUpdate.node(&self, NodeId id)
{
	foreach (&e : self.nodes) if (e.id == id) return &e.node;
	return null;
}

<* Rust: `PartialEq for TreeUpdate`. *>
fn bool TreeUpdate.eq(&self, TreeUpdate* other)
{
	if (self.nodes.len() != other.nodes.len() || self.has_tree != other.has_tree || self.tree_id != other.tree_id
	    || self.focus != other.focus) return false;
	if (self.has_tree && !self.tree.eq(&other.tree)) return false;
	foreach (i, &e : self.nodes)
	{
		NodeEntry* o = &other.nodes[i];
		if (e.id != o.id || !e.node.eq(&o.node)) return false;
	}
	return true;
}

<* The kind of an `ActionData` (Rust: its variants). *>
enum ActionDataKind : char
{
	CUSTOM_ACTION,
	VALUE,
	NUMERIC_VALUE,
	SCROLL_UNIT,
	SCROLL_HINT,
	SCROLL_TO_POINT,
	SET_SCROLL_OFFSET,
	SET_TEXT_SELECTION,
}

<* Extra data of an `ActionRequest`. Rust: `accesskit::ActionData` (`value` is owned by whoever holds the request). *>
struct ActionData
{
	ActionDataKind kind; // selects the union field
	union
	{
		int custom_action; // CUSTOM_ACTION
		String value; // VALUE
		double numeric_value; // NUMERIC_VALUE
		ScrollUnit scroll_unit; // SCROLL_UNIT
		<*
		 SCROLL_HINT: optional suggestion for `Action::ScrollIntoView`, specifying
		 the preferred position of the target node relative to the scrollable
		 container's viewport.
		*>
		ScrollHint scroll_hint;
		<*
		 SCROLL_TO_POINT: target for `Action::ScrollToPoint`, in platform-native coordinates
		 relative to the origin of the tree's container (e.g. window).
		*>
		Point scroll_to_point;
		<*
		 SET_SCROLL_OFFSET: target for `Action::SetScrollOffset`, in the coordinate space
		 of the action's target node.
		*>
		Point set_scroll_offset;
		TextSelection set_text_selection; // SET_TEXT_SELECTION
	}
}

<* Rust: `PartialEq for ActionData`. *>
fn bool ActionData.eq(&self, ActionData* other)
{
	if (self.kind != other.kind) return false;
	switch (self.kind)
	{
		case CUSTOM_ACTION: return self.custom_action == other.custom_action;
		case VALUE: return self.value == other.value;
		case NUMERIC_VALUE: return self.numeric_value == other.numeric_value;
		case SCROLL_UNIT: return self.scroll_unit == other.scroll_unit;
		case SCROLL_HINT: return self.scroll_hint == other.scroll_hint;
		case SCROLL_TO_POINT: return self.scroll_to_point == other.scroll_to_point;
		case SET_SCROLL_OFFSET: return self.set_scroll_offset == other.set_scroll_offset;
		case SET_TEXT_SELECTION: return self.set_text_selection == other.set_text_selection;
	}
}

<* Constructors of `ActionData` (Rust: its variants). *>
module accesskit::action_data;
import accesskit;

<* Rust: `ActionData::CustomAction`. *>
fn ActionData custom_action(int id) => { .kind = CUSTOM_ACTION, .custom_action = id };
<* Rust: `ActionData::Value` (borrows `value`). *>
fn ActionData value(String value) => { .kind = VALUE, .value = value };
<* Rust: `ActionData::NumericValue`. *>
fn ActionData numeric_value(double value) => { .kind = NUMERIC_VALUE, .numeric_value = value };
<* Rust: `ActionData::ScrollUnit`. *>
fn ActionData scroll_unit(ScrollUnit unit) => { .kind = SCROLL_UNIT, .scroll_unit = unit };
<* Rust: `ActionData::ScrollHint`. *>
fn ActionData scroll_hint(ScrollHint hint) => { .kind = SCROLL_HINT, .scroll_hint = hint };
<* Rust: `ActionData::ScrollToPoint`. *>
fn ActionData scroll_to_point(Point p) => { .kind = SCROLL_TO_POINT, .scroll_to_point = p };
<* Rust: `ActionData::SetScrollOffset`. *>
fn ActionData set_scroll_offset(Point p) => { .kind = SET_SCROLL_OFFSET, .set_scroll_offset = p };
<* Rust: `ActionData::SetTextSelection`. *>
fn ActionData set_text_selection(TextSelection s) => { .kind = SET_TEXT_SELECTION, .set_text_selection = s };

module accesskit;
import std::io, std::math @norecurse, std::collections::list;

<*
 A request from an assistive technology (or a test) to perform an action on a node. Rust: `accesskit::ActionRequest`.
 The `VALUE` string of `data` is owned by whoever holds the request (see `ActionRequest.copy` / `free`).
*>
struct ActionRequest
{
	Action action;
	TreeId target_tree;
	NodeId target_node;
	bool has_data; // is `data` set (Rust: `Option<ActionData>`)
	ActionData data;
}

<* A copy whose `VALUE` string is allocated with `allocator`. *>
fn ActionRequest ActionRequest.copy(&self, Allocator allocator = mem)
{
	ActionRequest r = *self;
	if (r.has_data && r.data.kind == VALUE) r.data.value = r.data.value.copy(allocator);
	return r;
}

<* Release the `VALUE` string (allocated with `allocator`). *>
fn void ActionRequest.free(&self, Allocator allocator = mem)
{
	if (self.has_data && self.data.kind == VALUE && self.data.value.ptr) alloc::free(allocator, self.data.value.ptr);
	self.data.value = {};
}

<* Rust: `PartialEq for ActionRequest`. *>
fn bool ActionRequest.eq(&self, ActionRequest* other)
	=> self.action == other.action && self.target_tree == other.target_tree && self.target_node == other.target_node
	&& self.has_data == other.has_data && (!self.has_data || self.data.eq(&other.data));

<* Rust: `Debug for ActionRequest`. *>
fn sz? ActionRequest.to_format(&self, Formatter* f) @dynamic
	=> f.printf("ActionRequest { action: %s, target_tree: %s, target_node: %s%s }", self.action.rust_name(),
		self.target_tree, self.target_node, self.has_data ? ", data: Some(..)" : ", data: None");

<* Handles activation of the application's accessibility implementation. Rust: `accesskit::ActivationHandler`. *>
interface ActivationHandler
{
	<*
	 Requests a `TreeUpdate` with a full tree. If the application
	 can generate the tree synchronously within this method call,
	 it should do so and return the `TreeUpdate`. Otherwise,
	 it must send the update to the platform adapter asynchronously,
	 no later than the next display refresh, even if a frame would not
	 normally be rendered due to user input or other activity.
	 The application should not return or send a placeholder `TreeUpdate`;
	 the platform adapter will provide one if necessary until the real
	 tree is sent.

	 The primary purpose of this method is to allow the application
	 to lazily initialize its accessibility implementation. However,
	 this method may be called consecutively without any call to
	 `DeactivationHandler::deactivate_accessibility`; this typically happens
	 if the platform adapter merely forwards tree updates to assistive
	 technologies without maintaining any state. A call to this method
	 must always generate a `TreeUpdate` with a full tree, even if
	 the application normally sends incremental updates.

	 The thread on which this method is called is platform-dependent.
	 Refer to the platform adapter documentation for more details.
	 (C3: fails with NOT_SET for Rust's `None`; the caller owns the returned update.)
	*>
	fn TreeUpdate? request_initial_tree();
}

<* Handles requests from assistive technologies or other clients. Rust: `accesskit::ActionHandler`. *>
interface ActionHandler
{
	<*
	 Perform the requested action. If the requested action is not supported,
	 this method must do nothing.

	 The thread on which this method is called is platform-dependent.
	 Refer to the platform adapter documentation for more details.

	 This method may queue the request and handle it asynchronously.
	 This behavior is preferred over blocking, e.g. when dispatching
	 the request to another thread. (C3: `request` is borrowed; copy it with `ActionRequest.copy` to keep it.)
	*>
	fn void do_action(ActionRequest* request);
}

<* Handles deactivation of the application's accessibility implementation. Rust: `accesskit::DeactivationHandler`. *>
interface DeactivationHandler
{
	<*
	 Deactivate the application's accessibility implementation and drop any
	 associated data that can be reconstructed later. After this method
	 is called, if an accessibility tree is needed again, the platform
	 adapter will call `ActivationHandler::request_initial_tree` again.

	 The thread on which this method is called is platform-dependent.
	 Refer to the platform adapter documentation for more details.
	*>
	fn void deactivate_accessibility();
}
