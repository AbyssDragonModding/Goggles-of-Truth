<*
 The `Node` handle of the harness and the kittest queries (Rust: egui_kittest/src/node.rs and the `kittest` crate's
 `Queryable`, `By`, `NodeT`, `debug_fmt_node`).

 The tree is egui's AccessKit tree: after every step the harness applies the frame's
 `PlatformOutput.accesskit_update` to an `accesskit_consumer::Tree` (Rust: `kittest::State`), and a `Node` is a
 `accesskit_consumer::NodeRef` of it (Rust: `kittest::AccessKitNode`) plus the harness, which queues the input that
 the node simulates. A Node stays valid until the next step.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, emath, ecolor, epaint, accesskit_consumer, std::collections::list, std::collections::map, std::io;

// ---------------------------------------------------------------------------------------------------------------------
// By

<* A custom node filter: `fn bool(Node* node, void* user)`. Rust: `Fn(&AccessKitNode) -> bool`. *>
alias NodePredicate = fn bool(Node* node, void* user);

<*
 A filter for nodes. All set criteria must match. Rust: `kittest::By`.

 ```
 harness.get(by::new().role(BUTTON).label("Ok")).click();
 ```
*>
struct By (Printable)
{
	bool has_label; // is `label_` set
	String label_; // the label to match
	bool label_contains_; // match `label_` as a substring
	bool include_labels_; // also return label nodes that label another node
	bool include_text_runs_; // also return TEXT_RUN nodes when filtering by value
	NodePredicate predicate_; // custom filter (null: none)
	void* predicate_user; // its captures
	bool has_role; // is `role_` set
	Role role_; // the role to match
	bool has_value; // is `value_` set
	String value_; // the value to match exactly
	bool recursive_; // search all descendants (default) or only the children
}

<*
 Filter by the label of the node with an exact match.

 Note that in AccessKit a widget with `Role.LABEL` stores its label in `Node.value`. We check for this and use the
 value if the role is LABEL. Rust: `By::label`.
*>
fn By By.label(self, String label)
{
	self.has_label = true;
	self.label_ = label;
	self.label_contains_ = false;
	return self;
}

<* Filter by the label of the node with a substring match (see `By.label`). Rust: `By::label_contains`. *>
fn By By.label_contains(self, String label)
{
	self.has_label = true;
	self.label_ = label;
	self.label_contains_ = true;
	return self;
}

<*
 If a node is labelled by another node, should the label node be included in the results? Default is false.
 Rust: `By::include_labels`.
*>
fn By By.include_labels(self) { self.include_labels_ = true; return self; }

<*
 Also return TEXT_RUN nodes when filtering by value (a text widget's text runs repeat its text, so by default only
 the widget matches).
*>
fn By By.include_text_runs(self) { self.include_text_runs_ = true; return self; }

<* Filter by a custom predicate. Rust: `By::predicate`. *>
fn By By.predicate(self, NodePredicate predicate, void* user = null)
{
	self.predicate_ = predicate;
	self.predicate_user = user;
	return self;
}

<* Filter by the role of the node. Rust: `By::role`. *>
fn By By.role(self, Role role) { self.has_role = true; self.role_ = role; return self; }

<* Filter by the value of the node with an exact match. Rust: `By::value`. *>
fn By By.value(self, String value) { self.has_value = true; self.value_ = value; return self; }

<* Should we search recursively? Default is true. Rust: `By::recursive`. *>
fn By By.recursive(self, bool recursive) { self.recursive_ = recursive; return self; }

<* Should the labels of labelled nodes be filtered? Rust: `By::should_filter_labels`. *>
fn bool By.should_filter_labels(&self) => !self.include_labels_ && self.has_label;

<* Returns true if the given node matches this filter. Rust: `By::matches`. *>
fn bool By.matches(&self, Node* node)
{
	accesskit_consumer::NodeRef* n = &node.node;
	if (self.has_label)
	{
		// In AccessKit, a widget with `Role::Label`, stores it's label in `Node::value`.
		String? node_label = n.role() == LABEL ? n.value(tmem) : n.label(tmem);
		if (catch node_label) return false;
		if (self.label_contains_ ? !node_label.contains(self.label_) : node_label != self.label_) return false;
	}
	if (self.predicate_ && !self.predicate_(node, self.predicate_user)) return false;
	if (self.has_role && n.role() != self.role_) return false;
	if (self.has_value)
	{
		if (n.role() == TEXT_RUN && !self.include_text_runs_ && !(self.has_role && self.role_ == TEXT_RUN)) return false;
		String? node_value = n.value(tmem);
		if (catch node_value) return false;
		if (node_value != self.value_) return false;
	}
	return true;
}

<* The filter as text (for panic messages). Rust: `Debug for By`. *>
fn sz? By.to_format(&self, Formatter* f) @dynamic
{
	sz n = f.print("By {")!;
	if (self.has_label) n += f.printf(self.label_contains_ ? " label_contains: \"%s\"" : " label: \"%s\"", self.label_)!;
	if (self.include_labels_) n += f.print(" include_labels: true")!;
	if (self.predicate_) n += f.print(" predicate: \"<function>\"")!;
	if (self.has_role) n += f.printf(" role: %s", self.role_.rust_name())!;
	if (self.has_value) n += f.printf(" value: \"%s\"", self.value_)!;
	if (!self.recursive_) n += f.print(" recursive: false")!;
	n += f.print(" }")!;
	return n;
}

<* Constructors of `By`. *>
module egui_kittest::by @feat(EGUI_KITTEST & !WASM);
import egui_kittest;

<* An empty filter (matches every node). Rust: `kittest::by()` / `By::new`. *>
fn By new() => { .recursive_ = true };

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, emath, ecolor, epaint, accesskit_consumer, std::collections::list, std::collections::map, std::io;

// ---------------------------------------------------------------------------------------------------------------------
// Node

<*
 The events queued for the next steps of a harness; the `Node` input methods push to it. Rust: `EventQueue`
 (a `Mutex<Vec<Event>>`; a harness is used from one thread here, so it is a plain list).
*>
alias EventQueue = List{Event};

<*
 A node in the AccessKit tree of the last frame, with methods to query its children and to simulate input on it.
 It stays valid until the next step. Rust: `egui_kittest::Node`.
*>
struct Node (Printable)
{
	Harness* harness; // the harness whose tree this is (events go to its queue)
	accesskit_consumer::NodeRef node; // the AccessKit node (Rust: `accesskit_node`)
}

<* The AccessKit node. Rust: `NodeT::accesskit_node`. *>
fn accesskit_consumer::NodeRef Node.accesskit_node(&self) => self.node;

<* A related (child / parent / sibling) node. Rust: `NodeT::new_related`. *>
fn Node Node.new_related(&self, accesskit_consumer::NodeRef node) => { self.harness, node };

<* The egui `Id` of the widget (or Ui) the node is for (Rust: `Id::accesskit_id` turned back). *>
fn Id Node.id(&self) => (Id)(ulong)self.node.id_;
<* The role. Rust: `accesskit::Node::role`. *>
fn Role Node.role(&self) => self.node.role();

<*
 The accessible name (the label, or the names of the nodes that label this one). Rust: `AccessKitNode::label`.
 @return? NO_LABEL
*>
fn String? Node.label(&self, Allocator allocator = tmem) => self.node.label(allocator) ?? NO_LABEL~;

<*
 The text value (text edits, labels, drag values). Rust: `Node::value`.
 @return? NO_VALUE
*>
fn String? Node.value(&self, Allocator allocator = tmem) => self.node.value(allocator) ?? NO_VALUE~;

<*
 The numeric value (sliders, drag values, progress bars). Rust: `AccessKitNode::numeric_value`.
 @return? NO_VALUE
*>
fn double? Node.numeric_value(&self) => self.node.numeric_value() ?? NO_VALUE~;

<*
 Is the checkbox / radio button / toggle checked? Rust: `AccessKitNode::toggled`.
 @return? NO_VALUE
*>
fn AccessKitToggled? Node.toggled(&self) => self.node.toggled() ?? NO_VALUE~;

<* Is the node selected (a selectable label, a tab)? Rust: `AccessKitNode::is_selected`. *>
fn bool Node.is_selected(&self) => self.node.is_selected() ?? false;

<*
 Is the collapsing widget open? Rust: `accesskit::Node::is_expanded`.
 @return? NO_VALUE
*>
fn bool? Node.is_expanded(&self) => self.node.data().is_expanded() ?? NO_VALUE~;

<* Is the widget disabled? Rust: `AccessKitNode::is_disabled`. *>
fn bool Node.is_disabled(&self) => self.node.is_disabled();
<* Is the node (or an ancestor) hidden? Rust: `AccessKitNode::is_hidden`. *>
fn bool Node.is_hidden(&self) => self.node.is_hidden();
<* Is the node busy (a spinner)? Rust: `AccessKitNode::is_busy`. *>
fn bool Node.is_busy(&self) => self.node.is_busy();
<* Does the widget have keyboard focus? Rust: `Node::is_focused`. *>
fn bool Node.is_focused(&self) => self.node.is_focused();

<*
 The hint text of an empty text edit. Rust: `AccessKitNode::placeholder`.
 @return? NO_VALUE
*>
fn String? Node.placeholder(&self) => self.node.placeholder() ?? NO_VALUE~;

<*
 The rect of the node in logical ui coordinates (the AccessKit node has it in physical screen coordinates).
 Rust: `Node::rect`.
*>
fn Rect Node.rect(&self)
{
	AccessKitRect? r = self.node.bounding_box();
	if (catch r) abort("Every egui node should have a rect: %s", *self);
	float ppp = self.harness.ctx.pixels_per_point();
	return { { (float)r.x0 / ppp, (float)r.y0 / ppp }, { (float)r.x1 / ppp, (float)r.y1 / ppp } };
}

<*
 The parent node. Rust: `NodeT::parent`.
 @return? NO_PARENT
*>
fn Node? Node.parent(&self)
{
	accesskit_consumer::NodeRef? p = self.node.parent();
	if (catch p) return NO_PARENT~;
	return self.new_related(p);
}

<* The direct children (allocated with `allocator`). Rust: `NodeT::children`. *>
fn Node[] Node.children(&self, Allocator allocator = tmem)
{
	usz n = self.node.child_count();
	Node[] out = alloc::alloc_array(allocator, Node, (sz)n);
	for (usz i = 0; i < n; i++) out[i] = self.new_related(self.node.child(i));
	return out;
}

<* All descendants, depth first (allocated with `allocator`). Rust: `NodeT::children_recursive`. *>
fn Node[] Node.children_recursive(&self, Allocator allocator = tmem)
{
	List{Node} out;
	out.init(allocator);
	self.collect_children(&out, true);
	return out.array_view();
}

<* The children, or all descendants depth first. Rust: `NodeT::children_maybe_recursive`. *>
fn void Node.collect_children(&self, List{Node}* out, bool recursive)
{
	usz n = self.node.child_count();
	for (usz i = 0; i < n; i++)
	{
		Node child = self.new_related(self.node.child(i));
		out.push(child);
		if (recursive) child.collect_children(out, true);
	}
}

<* The node as text: id, role, label, value, flags and children. Rust: `kittest::debug_fmt_node`. *>
fn sz? Node.to_format(&self, Formatter* f) @dynamic => self.fmt_depth(f, 0);

fn sz? Node.fmt_depth(&self, Formatter* f, int depth) @private
{
	accesskit_consumer::NodeRef* n = &self.node;
	sz len = f.printf("Node { id: #%d, role: %s", (ulong)n.id_, n.role().rust_name())!;
	if (try label = n.label(tmem)) len += f.printf(", label: \"%s\"", label)!;
	if (try value = n.value(tmem)) len += f.printf(", value: \"%s\"", value)!;
	if (try numeric = n.numeric_value()) len += f.printf(", numeric_value: %s", numeric)!;
	len += f.printf(", focused: %s, hidden: %s, disabled: %s", n.is_focused(), n.is_hidden(), n.is_disabled())!;
	if (try toggled = n.toggled()) len += f.printf(", toggled: %s", toggled.rust_name())!;
	usz count = n.child_count();
	if (!count) return len + f.print(", children: [] }")!;
	len += f.print(", children: [")!;
	for (usz i = 0; i < count; i++)
	{
		len += f.print("\n")!;
		for (int d = 0; d <= depth; d++) len += f.print("    ")!;
		len += self.new_related(n.child(i)).fmt_depth(f, depth + 1)!;
		len += f.print(",")!;
	}
	len += f.print("\n")!;
	for (int d = 0; d < depth; d++) len += f.print("    ")!;
	return len + f.print("] }")!;
}

// ---- simulated input (queued for the next step, one frame per event as Rust)

fn void Node.event(&self, Event event) => self.harness.event(event);

<* Move the pointer over the node's center. Rust: `Node::hover`. *>
fn void Node.hover(&self) => self.event(event::pointer_moved(self.rect().center()));

<* Click at the node center with the primary button. Rust: `Node::click`. *>
fn void Node.click(&self) => self.click_button(PRIMARY);

<* Click at the node center with the secondary button. Rust: `Node::click_secondary`. *>
fn void Node.click_secondary(&self) => self.click_button(SECONDARY);

<* Click at the node center with `button`. Rust: `Node::click_button`. *>
fn void Node.click_button(&self, PointerButton button)
{
	self.hover();
	self.event(event::pointer_button(self.rect().center(), button, true, egui::MODIFIERS_NONE));
	self.event(event::pointer_button(self.rect().center(), button, false, egui::MODIFIERS_NONE));
}

<* Click with the primary button while holding `modifiers`. Rust: `Node::click_modifiers`. *>
fn void Node.click_modifiers(&self, Modifiers modifiers) => self.click_button_modifiers(PRIMARY, modifiers);

<* Click with `button` while holding `modifiers`. Rust: `Node::click_button_modifiers`. *>
fn void Node.click_button_modifiers(&self, PointerButton button, Modifiers modifiers)
{
	self.hover();
	self.event(event::modifiers_changed(modifiers));
	self.event(event::pointer_button(self.rect().center(), button, true, modifiers));
	self.event(event::pointer_button(self.rect().center(), button, false, modifiers));
	self.event(event::modifiers_changed(egui::MODIFIERS_NONE));
}

<* Queue an AccessKit action request for this node (`data` is copied). Rust: `Node::do_accesskit_action`. *>
fn void Node.do_accesskit_action(&self, AccessKitAction action, AccessKitActionData* data = null)
{
	AccessKitActionRequest request = { .action = action, .target_node = self.node.id_ };
	if (data)
	{
		request.has_data = true;
		request.data = *data;
	}
	self.event(event::accesskit_action_request(request, tmem));
}

<*
 Click the node via AccessKit. This will trigger an `AccessKitAction.CLICK` action. In contrast to `click`, this
 can also click widgets that are not currently visible. Rust: `Node::click_accesskit`.
*>
fn void Node.click_accesskit(&self) => self.do_accesskit_action(CLICK);

<* Send an `AccessKitAction.INCREMENT` action to the node. Rust: `Node::increment_accesskit`. *>
fn void Node.increment_accesskit(&self) => self.do_accesskit_action(INCREMENT);

<* Send an `AccessKitAction.DECREMENT` action to the node. Rust: `Node::decrement_accesskit`. *>
fn void Node.decrement_accesskit(&self) => self.do_accesskit_action(DECREMENT);

<* Send a SET_VALUE action with a numeric value to the node. Rust: `Node::set_value_accesskit`. *>
fn void Node.set_value_accesskit(&self, double value)
	=> self.do_accesskit_action(SET_VALUE, &&(AccessKitActionData){ .kind = NUMERIC_VALUE, .numeric_value = value });

<* Send a SET_VALUE action with a text value to the node. Rust: `Node::set_text_value_accesskit`. *>
fn void Node.set_text_value_accesskit(&self, String value)
	=> self.do_accesskit_action(SET_VALUE, &&(AccessKitActionData){ .kind = VALUE, .value = value });

<* Send a REPLACE_SELECTED_TEXT action to the node. Rust: `Node::replace_selected_text_accesskit`. *>
fn void Node.replace_selected_text_accesskit(&self, String text)
	=> self.do_accesskit_action(REPLACE_SELECTED_TEXT, &&(AccessKitActionData){ .kind = VALUE, .value = text });

<* Give the node keyboard focus (an AccessKit FOCUS action). Rust: `Node::focus`. *>
fn void Node.focus(&self) => self.do_accesskit_action(FOCUS);

<* Type text (a TEXT event; the focused widget receives it). Rust: `Node::type_text`. *>
fn void Node.type_text(&self, String text) => self.event(event::text(text));

<* Scroll the node into view (an AccessKit SCROLL_INTO_VIEW action). Rust: `Node::scroll_to_me`. *>
fn void Node.scroll_to_me(&self) => self.do_accesskit_action(SCROLL_INTO_VIEW);

<* Scroll the ScrollArea containing this node down (an AccessKit SCROLL_DOWN action). Rust: `Node::scroll_down`. *>
fn void Node.scroll_down(&self) => self.do_accesskit_action(SCROLL_DOWN);
<* Scroll the ScrollArea containing this node up (an AccessKit SCROLL_UP action). Rust: `Node::scroll_up`. *>
fn void Node.scroll_up(&self) => self.do_accesskit_action(SCROLL_UP);
<* Scroll the ScrollArea containing this node left (an AccessKit SCROLL_LEFT action). Rust: `Node::scroll_left`. *>
fn void Node.scroll_left(&self) => self.do_accesskit_action(SCROLL_LEFT);
<* Scroll the ScrollArea containing this node right (an AccessKit SCROLL_RIGHT action). Rust: `Node::scroll_right`. *>
fn void Node.scroll_right(&self) => self.do_accesskit_action(SCROLL_RIGHT);

// ---------------------------------------------------------------------------------------------------------------------
// Queries (Rust: `kittest::Queryable`, implemented by `Harness` via `root()` and by `Node`)

<* All matching nodes, depth first (allocated with `allocator`); may be empty. Rust: `Queryable::query_all`. *>
fn Node[] Node.query_all(&self, By by, Allocator allocator = tmem)
{
	List{Node} candidates;
	candidates.init(tmem);
	self.collect_children(&candidates, by.recursive_);
	List{Node} out;
	out.init(allocator);
	foreach (&n : candidates) if (by.matches(n)) out.push(*n);
	if (by.should_filter_labels())
	{
		// If the widget label is provided by a different node, both will have the same label. We only want to return
		// the node that is labelled by the other node, not the label node (as the testing-library getByLabelText).
		List{AccessKitNodeId} labels;
		labels.init(tmem);
		foreach (&n : out)
		{
			foreach (l : n.node.data().labelled_by()) labels.push(l);
		}
		Node[] nodes = out.array_view();
		usz kept = 0;
		foreach (&n : nodes)
		{
			bool is_label = false;
			foreach (l : labels) if (l == n.node.id_) is_label = true;
			if (!is_label) nodes[kept++] = *n;
		}
		return nodes[:kept];
	}
	return out.array_view();
}

<* All matching nodes; panics if there are none. Rust: `Queryable::get_all`. *>
fn Node[] Node.get_all(&self, By by)
{
	Node[] nodes = self.query_all(by);
	if (!nodes.len) abort("No nodes found matching the query: %s\n\nOn tree:\n%s", by, self.tree_string());
	return nodes;
}

<*
 The single matching node, or NO_NODE if there is none; panics if there are several. Rust: `Queryable::query`.
 @return? NO_NODE
*>
fn Node? Node.query(&self, By by)
{
	Node[] nodes = self.query_all(by);
	if (nodes.len > 1) abort("Found %d nodes matching the query: %s, expected at most one.\n\nOn tree:\n%s", nodes.len, by, self.tree_string());
	if (!nodes.len) return NO_NODE~;
	return nodes[0];
}

<* The single matching node; panics if there are none or several. Rust: `Queryable::get`. *>
fn Node Node.get(&self, By by)
{
	Node[] nodes = self.query_all(by);
	if (nodes.len != 1)
	{
		abort("Found %d nodes matching the query: %s, expected exactly one.\n\nOn tree:\n%s", nodes.len, by, self.tree_string());
	}
	return nodes[0];
}

<* The subtree as text (allocated with `allocator`), for panic messages (Rust: `{node:#?}`). *>
fn String Node.tree_string(&self, Allocator allocator = tmem) => string::format(allocator, "%s", *self);

<* Rust: `Queryable::query_all_by_label`. *>
fn Node[] Node.query_all_by_label(&self, String label) => self.query_all(by::new().label(label));
<* Rust: `Queryable::get_all_by_label`. *>
fn Node[] Node.get_all_by_label(&self, String label) => self.get_all(by::new().label(label));
<* Rust: `Queryable::query_by_label`. @return? NO_NODE *>
fn Node? Node.query_by_label(&self, String label) => self.query(by::new().label(label));
<* Rust: `Queryable::get_by_label`. *>
fn Node Node.get_by_label(&self, String label) => self.get(by::new().label(label));

<* Rust: `Queryable::query_all_by_label_contains`. *>
fn Node[] Node.query_all_by_label_contains(&self, String label) => self.query_all(by::new().label_contains(label));
<* Rust: `Queryable::get_all_by_label_contains`. *>
fn Node[] Node.get_all_by_label_contains(&self, String label) => self.get_all(by::new().label_contains(label));
<* Rust: `Queryable::query_by_label_contains`. @return? NO_NODE *>
fn Node? Node.query_by_label_contains(&self, String label) => self.query(by::new().label_contains(label));
<* Rust: `Queryable::get_by_label_contains`. *>
fn Node Node.get_by_label_contains(&self, String label) => self.get(by::new().label_contains(label));

<* Rust: `Queryable::query_all_by_role_and_label`. *>
fn Node[] Node.query_all_by_role_and_label(&self, Role role, String label) => self.query_all(by::new().role(role).label(label));
<* Rust: `Queryable::get_all_by_role_and_label`. *>
fn Node[] Node.get_all_by_role_and_label(&self, Role role, String label) => self.get_all(by::new().role(role).label(label));
<* Rust: `Queryable::query_by_role_and_label`. @return? NO_NODE *>
fn Node? Node.query_by_role_and_label(&self, Role role, String label) => self.query(by::new().role(role).label(label));
<* Rust: `Queryable::get_by_role_and_label`. *>
fn Node Node.get_by_role_and_label(&self, Role role, String label) => self.get(by::new().role(role).label(label));

<* Rust: `Queryable::query_all_by_role`. *>
fn Node[] Node.query_all_by_role(&self, Role role) => self.query_all(by::new().role(role));
<* Rust: `Queryable::get_all_by_role`. *>
fn Node[] Node.get_all_by_role(&self, Role role) => self.get_all(by::new().role(role));
<* Rust: `Queryable::query_by_role`. @return? NO_NODE *>
fn Node? Node.query_by_role(&self, Role role) => self.query(by::new().role(role));
<* Rust: `Queryable::get_by_role`. *>
fn Node Node.get_by_role(&self, Role role) => self.get(by::new().role(role));

<* Rust: `Queryable::query_all_by_value`. *>
fn Node[] Node.query_all_by_value(&self, String value) => self.query_all(by::new().value(value));
<* Rust: `Queryable::get_all_by_value`. *>
fn Node[] Node.get_all_by_value(&self, String value) => self.get_all(by::new().value(value));
<* Rust: `Queryable::query_by_value`. @return? NO_NODE *>
fn Node? Node.query_by_value(&self, String value) => self.query(by::new().value(value));
<* Rust: `Queryable::get_by_value`. *>
fn Node Node.get_by_value(&self, String value) => self.get(by::new().value(value));

<* Rust: `Queryable::query_all_by`. *>
fn Node[] Node.query_all_by(&self, NodePredicate f, void* user = null) => self.query_all(by::new().predicate(f, user));
<* Rust: `Queryable::get_all_by`. *>
fn Node[] Node.get_all_by(&self, NodePredicate f, void* user = null) => self.get_all(by::new().predicate(f, user));
<* Rust: `Queryable::query_by`. @return? NO_NODE *>
fn Node? Node.query_by(&self, NodePredicate f, void* user = null) => self.query(by::new().predicate(f, user));
<* Rust: `Queryable::get_by`. *>
fn Node Node.get_by(&self, NodePredicate f, void* user = null) => self.get(by::new().predicate(f, user));

// ---- the same on the harness (Rust: `impl Queryable for Harness`, through `root()`)

<* Rust: `Queryable::query_all`. *>
fn Node[] Harness.query_all(&self, By by, Allocator allocator = tmem) => self.root().query_all(by, allocator);
<* Rust: `Queryable::get_all`. *>
fn Node[] Harness.get_all(&self, By by) => self.root().get_all(by);
<* Rust: `Queryable::query`. @return? NO_NODE *>
fn Node? Harness.query(&self, By by) => self.root().query(by);
<* Rust: `Queryable::get`. *>
fn Node Harness.get(&self, By by) => self.root().get(by);
<* Rust: `Queryable::query_all_by_label`. *>
fn Node[] Harness.query_all_by_label(&self, String label) => self.root().query_all_by_label(label);
<* Rust: `Queryable::get_all_by_label`. *>
fn Node[] Harness.get_all_by_label(&self, String label) => self.root().get_all_by_label(label);
<* Rust: `Queryable::query_by_label`. @return? NO_NODE *>
fn Node? Harness.query_by_label(&self, String label) => self.root().query_by_label(label);
<* Rust: `Queryable::get_by_label`. *>
fn Node Harness.get_by_label(&self, String label) => self.root().get_by_label(label);
<* Rust: `Queryable::query_all_by_label_contains`. *>
fn Node[] Harness.query_all_by_label_contains(&self, String label) => self.root().query_all_by_label_contains(label);
<* Rust: `Queryable::get_all_by_label_contains`. *>
fn Node[] Harness.get_all_by_label_contains(&self, String label) => self.root().get_all_by_label_contains(label);
<* Rust: `Queryable::query_by_label_contains`. @return? NO_NODE *>
fn Node? Harness.query_by_label_contains(&self, String label) => self.root().query_by_label_contains(label);
<* Rust: `Queryable::get_by_label_contains`. *>
fn Node Harness.get_by_label_contains(&self, String label) => self.root().get_by_label_contains(label);
<* Rust: `Queryable::query_all_by_role_and_label`. *>
fn Node[] Harness.query_all_by_role_and_label(&self, Role role, String label) => self.root().query_all_by_role_and_label(role, label);
<* Rust: `Queryable::get_all_by_role_and_label`. *>
fn Node[] Harness.get_all_by_role_and_label(&self, Role role, String label) => self.root().get_all_by_role_and_label(role, label);
<* Rust: `Queryable::query_by_role_and_label`. @return? NO_NODE *>
fn Node? Harness.query_by_role_and_label(&self, Role role, String label) => self.root().query_by_role_and_label(role, label);
<* Rust: `Queryable::get_by_role_and_label`. *>
fn Node Harness.get_by_role_and_label(&self, Role role, String label) => self.root().get_by_role_and_label(role, label);
<* Rust: `Queryable::query_all_by_role`. *>
fn Node[] Harness.query_all_by_role(&self, Role role) => self.root().query_all_by_role(role);
<* Rust: `Queryable::get_all_by_role`. *>
fn Node[] Harness.get_all_by_role(&self, Role role) => self.root().get_all_by_role(role);
<* Rust: `Queryable::query_by_role`. @return? NO_NODE *>
fn Node? Harness.query_by_role(&self, Role role) => self.root().query_by_role(role);
<* Rust: `Queryable::get_by_role`. *>
fn Node Harness.get_by_role(&self, Role role) => self.root().get_by_role(role);
<* Rust: `Queryable::query_all_by_value`. *>
fn Node[] Harness.query_all_by_value(&self, String value) => self.root().query_all_by_value(value);
<* Rust: `Queryable::get_all_by_value`. *>
fn Node[] Harness.get_all_by_value(&self, String value) => self.root().get_all_by_value(value);
<* Rust: `Queryable::query_by_value`. @return? NO_NODE *>
fn Node? Harness.query_by_value(&self, String value) => self.root().query_by_value(value);
<* Rust: `Queryable::get_by_value`. *>
fn Node Harness.get_by_value(&self, String value) => self.root().get_by_value(value);
<* Rust: `Queryable::query_all_by`. *>
fn Node[] Harness.query_all_by(&self, NodePredicate f, void* user = null) => self.root().query_all_by(f, user);
<* Rust: `Queryable::get_all_by`. *>
fn Node[] Harness.get_all_by(&self, NodePredicate f, void* user = null) => self.root().get_all_by(f, user);
<* Rust: `Queryable::query_by`. @return? NO_NODE *>
fn Node? Harness.query_by(&self, NodePredicate f, void* user = null) => self.root().query_by(f, user);
<* Rust: `Queryable::get_by`. *>
fn Node Harness.get_by(&self, NodePredicate f, void* user = null) => self.root().get_by(f, user);

<* Constructors of `Node`. *>
module egui_kittest::node @feat(EGUI_KITTEST & !WASM);
import egui_kittest, accesskit_consumer;

<*
 Construct a new accesskit node (Rust: `Node::new(accesskit_node, queue, pixels_per_point)`): its events go to the
 queue of `harness`, which also gives the pixels per point.
*>
fn Node new(accesskit_consumer::NodeRef accesskit_node, Harness* harness) => { harness, accesskit_node };
