<*
 Binary tree representing the relationships between `Node`s (egui_dock/src/dock_state/tree/mod.rs and tab_iter.rs).

 # Implementation details

 The binary tree is stored in a `List{Node}` indexed by `NodeIndex`.
 The root is always at index *0*.
 For a given node *n*:
  - left child of *n* will be at index *n * 2 + 1*.
  - right child of *n* will be at index *n * 2 + 2*.

 For `HORIZONTAL` nodes:
  - left child contains Left node.
  - right child contains Right node.

 For `VERTICAL` nodes:
  - left child contains Top node.
  - right child contains Bottom node.
*>
module egui_dock::dock_state <Tab>;
import egui_dock, emath, std::collections::list, std::math @norecurse;

<* A predicate on a tab (Rust: the `FnMut(&mut Tab) -> bool` / `Fn(&Tab) -> bool` closures). *>
alias TabPredicate = fn bool(Tab* tab, void* user);
<* Map a tab to a new one, or fail (any fault) to drop it (Rust: `FnMut(&Tab) -> Option<NewTab>`). *>
alias TabFilterMapFn = fn Tab?(Tab* tab, void* user);
<* Map a tab to a new one (Rust: `FnMut(&Tab) -> NewTab`). *>
alias TabMapFn = fn Tab(Tab* tab, void* user);

<*
 Binary tree representing the relationships between `Node`s.

 Owns its nodes (and through them the tabs), allocated with `allocator`; free it with `free()` unless it is owned by
 a `Surface` / `DockState`.
*>
struct Tree
{
	<* Binary tree vector (Rust: `pub(super) nodes`). *>
	List{Node} nodes;
	<* The focused leaf (Rust: `focused_node: Option<NodeIndex>`). *>
	bool has_focused_node;
	NodeIndex focused_node;
	<* Whether all subnodes of the tree are collapsed. *>
	bool collapsed;
	int collapsed_leaf_count;
	<* Allocates the node list and the tab lists of new leaves. *>
	Allocator allocator;
}

<*
 The node at `index` (Rust: `Index<NodeIndex>` / `IndexMut<NodeIndex>`).

 @require (sz)index < self.nodes.len() : "node index out of bounds"
*>
fn Node* Tree.node_at(&self, NodeIndex index) @operator(&[]) => &self.nodes[(sz)index];

<*
 Returns the viewport `Rect` and the tab inside the first leaf node,
 or fails with `NOT_FOUND` if no leaf exists in the `Tree`.
*>
fn ActiveTab? Tree.find_active(&self)
{
	foreach (&node : self.nodes)
	{
		if (node.kind != LEAF) continue;
		if ((sz)node.leaf_.active < node.leaf_.tabs_.len()) return { node.leaf_.viewport, &node.leaf_.tabs_[(sz)node.leaf_.active] };
	}
	return egui_dock::NOT_FOUND~;
}

<*
 Returns the number of nodes in the `Tree`.

 This includes `EMPTY` nodes.
*>
fn sz Tree.len(&self) @operator(len) => self.nodes.len();

<* Returns `true` if the number of nodes in the tree is 0, otherwise `false`. *>
fn bool Tree.is_empty(&self) => self.nodes.len() == 0;

<*
 The underlying collection of nodes (Rust: `iter`, an `Iterator`); the slice index is the `NodeIndex`.

 This includes `EMPTY` nodes.
*>
fn Node[] Tree.iter(&self) => self.nodes.array_view();

<* Rust: `iter_mut` (the same as `iter`: C3 has no `const`). *>
fn Node[] Tree.iter_mut(&self) => self.nodes.array_view();

<* Returns an iterator over all tabs in arbitrary order. *>
fn TabIter Tree.tabs(&self) => { self, 0, 0 };

<* Counts and returns the number of tabs in the whole tree. *>
fn sz Tree.num_tabs(&self)
{
	sz count = 0;
	foreach (&node : self.nodes)
	{
		if (node.kind == LEAF) count += node.leaf_.tabs_.len();
	}
	return count;
}

<*
 Acquire a borrow to the `Node` at the root of the tree.
 Fails with `EMPTY_SURFACE` if the tree is empty (Rust: `None`).
*>
fn Node*? Tree.root_node(&self)
{
	if (self.nodes.len() == 0) return egui_dock::EMPTY_SURFACE~;
	return &self.nodes[0];
}

<* Rust: `root_node_mut` (the same as `root_node`). *>
fn Node*? Tree.root_node_mut(&self) => self.root_node();

<*
 Creates two new nodes by splitting a given `parent` node and assigns them as its children. The first (old) node
 inherits content of the `parent` from before the split, and the second (new) gets the `tabs`.

 `fraction` (in range 0..=1) specifies how much of the `parent` node's area the old node will attempt to occupy
 after the split.

 The new node is placed relatively to the old node, in the direction specified by `split`.

 Returns the indices of the old node and the new node.
*>
fn NodeIndex[2] Tree.split_tabs(&self, NodeIndex parent, Split split, float fraction, Tab[] tabs)
	=> self.split(parent, split, fraction, node::leaf_with{Tab}(self.allocator, tabs));

<*
 Creates two new nodes by splitting a given `parent` node; the new node gets `tabs` and is placed *above* the old
 node. This is a shorthand for using `split_tabs` with `Split.ABOVE`. Returns the indices of the old node and the
 new node.
*>
fn NodeIndex[2] Tree.split_above(&self, NodeIndex parent, float fraction, Tab[] tabs)
	=> self.split_tabs(parent, ABOVE, fraction, tabs);

<*
 Creates two new nodes by splitting a given `parent` node; the new node gets `tabs` and is placed *below* the old
 node. This is a shorthand for using `split_tabs` with `Split.BELOW`. Returns the indices of the old node and the
 new node.
*>
fn NodeIndex[2] Tree.split_below(&self, NodeIndex parent, float fraction, Tab[] tabs)
	=> self.split_tabs(parent, BELOW, fraction, tabs);

<*
 Creates two new nodes by splitting a given `parent` node; the new node gets `tabs` and is placed to the *left* of
 the old node. This is a shorthand for using `split_tabs` with `Split.LEFT`. Returns the indices of the old node and
 the new node.
*>
fn NodeIndex[2] Tree.split_left(&self, NodeIndex parent, float fraction, Tab[] tabs)
	=> self.split_tabs(parent, LEFT, fraction, tabs);

<*
 Creates two new nodes by splitting a given `parent` node; the new node gets `tabs` and is placed to the *right* of
 the old node. This is a shorthand for using `split_tabs` with `Split.RIGHT`. Returns the indices of the old node and
 the new node.
*>
fn NodeIndex[2] Tree.split_right(&self, NodeIndex parent, float fraction, Tab[] tabs)
	=> self.split_tabs(parent, RIGHT, fraction, tabs);

<*
 Creates two new nodes by splitting a given `parent` node and assigns them as its children. The first (old) node
 inherits content of the `parent` from before the split, and the second (new) uses `new` (the tree takes
 ownership of it).

 `fraction` (in range 0..=1) specifies how much of the `parent` node's area the old node will attempt to occupy
 after the split.

 The new node is placed relatively to the old node, in the direction specified by `split`.

 Returns the indices of the old node and the new node.

 @require fraction >= 0.0 && fraction <= 1.0 : "fraction must be in range 0..=1"
 @require (sz)parent < self.nodes.len() : "parent out of bounds"
 @require self.nodes[(sz)parent].is_leaf() || self.nodes[(sz)parent].is_parent() : "parent points to an Empty node"
 @require new.kind == LEAF && (new.tabs_count() != 0 || new.leaf_.central) : "new must be a leaf with tabs (or the central node)"
*>
fn NodeIndex[2] Tree.split(&self, NodeIndex parent, Split split, float fraction, Node new)
{
	Node old = self.nodes[(sz)parent].split(split, fraction);
	// Resize vector to fit the new size of the binary tree.
	{
		sz index = 0;
		for (sz i = self.nodes.len(); i > 0; i--)
		{
			if (!self.nodes[i - 1].is_empty())
			{
				index = i - 1;
				break;
			}
		}
		sz level = ((NodeIndex)index).level();
		self.resize(((sz)1 << (level + 1)) - 1);
	}

	NodeIndex[2] index;
	switch (split)
	{
		case LEFT:
		case ABOVE: index = { parent.right(), parent.left() };
		case RIGHT:
		case BELOW: index = { parent.left(), parent.right() };
	}

	// If the node we're splitting is a parent, all its children need to be moved.
	if (old.is_parent())
	{
		sz levels_to_move = ((NodeIndex)self.nodes.len()).level() - index[0].level();

		// Level 0 is ourself, which is done when we assign self[index[0]] = old, so start at 1.
		for (sz level = levels_to_move - 1; level >= 1; level--)
		{
			// Old child indices for this level
			sz old_start = parent.children_at(level).start;
			// New child indices for this level
			sz new_start = index[0].children_at(level).start;
			// Children to be moved this level change
			sz len = (sz)1 << level;
			// Swap the old range with the new range (the new part will only contain empty entries).
			for (sz k = 0; k < len; k++) self.nodes.swap(old_start + k, new_start + k);
		}
	}

	self.nodes[(sz)index[0]].free();
	self.nodes[(sz)index[0]] = old;
	self.nodes[(sz)index[1]].free();
	self.nodes[(sz)index[1]] = new;

	self.has_focused_node = true;
	self.focused_node = index[1];
	self.node_update_collapsed(index[1]);

	return index;
}

<* Grow with `EMPTY` nodes or shrink (freeing the dropped nodes) to `len` nodes (Rust: `Vec::resize_with`). *>
fn void Tree.resize(&self, sz len)
{
	while (self.nodes.len() > len)
	{
		Node n = self.nodes.pop()!!;
		n.free();
	}
	while (self.nodes.len() < len) self.nodes.push({});
}

<*
 Borrows a leaf node at the given index.

 Fails with `INVALID_NODE` if the index is invalid, `NON_LEAF_NODE` if the node is not a leaf.
*>
fn LeafNode*? Tree.leaf(&self, NodeIndex node)
{
	if ((sz)node >= self.nodes.len()) return egui_dock::INVALID_NODE~;
	return self.nodes[(sz)node].get_leaf();
}

<* Rust: `leaf_mut` (the same as `leaf`). *>
fn LeafNode*? Tree.leaf_mut(&self, NodeIndex node) => self.leaf(node);

fn NodeIndex? Tree.first_leaf(&self, NodeIndex top)
{
	NodeIndex left = top.left();
	NodeIndex right = top.right();
	Node* l = (sz)left < self.nodes.len() ? &self.nodes[(sz)left] : null;
	Node* r = (sz)right < self.nodes.len() ? &self.nodes[(sz)right] : null;
	if (l && l.is_leaf()) return left;
	if (r && r.is_leaf()) return right;
	bool lp = l && l.is_parent();
	bool rp = r && r.is_parent();
	if (lp && rp)
	{
		if (try found = self.first_leaf(left)) return found;
		return self.first_leaf(right);
	}
	if (lp) return self.first_leaf(left);
	if (rp) return self.first_leaf(right);
	return egui_dock::NOT_FOUND~;
}

<* Returns the viewport `Rect` and the tab inside the focused leaf node, or fails with `NOT_FOUND`. *>
fn ActiveTab? Tree.find_active_focused(&self)
{
	if (!self.has_focused_node || (sz)self.focused_node >= self.nodes.len()) return egui_dock::NOT_FOUND~;
	Node* node = &self.nodes[(sz)self.focused_node];
	if (node.kind != LEAF) return egui_dock::NOT_FOUND~;
	return node.leaf_.active_focused();
}

<* Gets the node index of currently focused leaf node; fails with `NOT_FOUND` when no leaf is focused. *>
fn NodeIndex? Tree.focused_leaf(&self)
{
	if (!self.has_focused_node) return egui_dock::NOT_FOUND~;
	return self.focused_node;
}

<*
 Sets the currently focused leaf to `node_index` if the node at `node_index` is a leaf.

 This method will never panic and instead removes focus from all nodes when given an invalid index.
*>
fn void Tree.set_focused_node(&self, NodeIndex node_index)
{
	self.has_focused_node = node_index >= 0 && (sz)node_index < self.nodes.len() && self.nodes[(sz)node_index].is_leaf();
	self.focused_node = self.has_focused_node ? node_index : 0;
}

<*
 Removes the given node from the `Tree` (its tabs are freed, see `free_tab`).

 C3: the central node (see `enable_central_node`) is never removed: this does nothing for it.

 @require !self.is_empty() : "the tree is empty"
 @require (sz)node < self.nodes.len() && self.nodes[(sz)node].is_leaf() : "the node is not a leaf"
*>
fn void Tree.remove_leaf(&self, NodeIndex node)
{
	if (self.nodes[(sz)node].is_central()) return;
	NodeIndex? parent_opt = node.parent();
	if (catch parent_opt)
	{
		self.clear_nodes();
		return;
	}
	NodeIndex parent = parent_opt;

	if (self.has_focused_node && self.focused_node == node)
	{
		self.has_focused_node = false;
		NodeIndex n = node;
		while (true)
		{
			NodeIndex? p = n.parent();
			if (catch p) break;
			NodeIndex next = n.is_left() ? p.right() : p.left();
			if ((sz)next < self.nodes.len() && self.nodes[(sz)next].is_leaf())
			{
				self.has_focused_node = true;
				self.focused_node = next;
				break;
			}
			if (try leaf = self.first_leaf(next))
			{
				self.has_focused_node = true;
				self.focused_node = leaf;
				break;
			}
			n = p;
		}
	}

	self.nodes[(sz)parent].free();
	self.nodes[(sz)node].free();

	sz level = 0;
	bool done = false;
	while (!done)
	{
		IndexRange dst = parent.children_at(level);
		IndexRange src = node.is_left() ? parent.children_right(level + 1) : parent.children_left(level + 1);
		sz s = src.start;
		for (sz d = dst.start; d < dst.end && s < src.end; d++, s++)
		{
			if (s >= self.nodes.len())
			{
				done = true;
				break;
			}
			if (self.has_focused_node && (sz)self.focused_node == s) self.focused_node = (NodeIndex)d;
			self.nodes[d].free();
			self.nodes[d] = self.nodes[s].take();
		}
		level++;
	}
	// Ensure that there are no trailing `EMPTY` items
	while (self.nodes.len() > 0)
	{
		NodeIndex last_index = (NodeIndex)(self.nodes.len() - 1);
		if (!self.nodes[(sz)last_index].is_empty()) break;
		NodeIndex? p = last_index.parent();
		if (catch p) break;
		if (self.nodes[(sz)p].is_parent()) break;
		(void)self.nodes.pop();
	}
}

<* Free all nodes and leave the tree without nodes (Rust: `nodes.clear()`). *>
fn void Tree.clear_nodes(&self)
{
	foreach (&n : self.nodes) n.free();
	self.nodes.clear();
}

<*
 Pushes a tab to the first `LEAF` it finds or create a new leaf if an `EMPTY` node is encountered.

 C3: the central node (see `enable_central_node`) is skipped; when it is the only leaf, a new leaf with the tab is
 split off its left side (taking `CENTRAL_SPLIT_FRACTION` of it).
*>
fn void Tree.push_to_first_leaf(&self, Tab tab)
{
	if (try central = self.central_node())
	{
		foreach (index, &node : self.nodes)
		{
			if (node.kind != LEAF || node.leaf_.central) continue;
			node.leaf_.append_tab(tab);
			self.has_focused_node = true;
			self.focused_node = (NodeIndex)index;
			return;
		}
		self.split(central, LEFT, egui_dock::CENTRAL_SPLIT_FRACTION, node::leaf{Tab}(self.allocator, tab));
		return;
	}
	foreach (index, &node : self.nodes)
	{
		switch (node.kind)
		{
			case LEAF:
				node.leaf_.active = (TabIndex)node.leaf_.tabs_.len();
				node.leaf_.tabs_.push(tab);
				self.has_focused_node = true;
				self.focused_node = (NodeIndex)index;
				return;
			case EMPTY:
				*node = node::leaf{Tab}(self.allocator, tab);
				self.has_focused_node = true;
				self.focused_node = (NodeIndex)index;
				return;
			default:
				break;
		}
	}
	assert(self.nodes.len() == 0);
	self.nodes.push(node::leaf{Tab}(self.allocator, tab));
	self.has_focused_node = true;
	self.focused_node = 0;
}

<*
 Sets which is the active tab within a specific node.

 Fails with `INVALID_NODE` / `NON_LEAF_NODE` if the node is invalid or not a leaf, `INVALID_TAB` if the tab index
 is out of bounds.
*>
fn void? Tree.set_active_tab(&self, NodeIndex node_index, TabIndex tab_index)
{
	self.leaf_mut(node_index)!.set_active_tab(tab_index)!;
}

<*
 Pushes `tab` to the currently focused leaf.

 If no leaf is focused it will be pushed to the first available leaf.

 If no leaf is available then a new leaf will be created.

 C3: when the central node is focused, the tab goes where `push_to_first_leaf` puts it.
*>
fn void Tree.push_to_focused_leaf(&self, Tab tab)
{
	if (self.nodes.len() == 0)
	{
		self.nodes.push(node::leaf{Tab}(self.allocator, tab));
		self.has_focused_node = true;
		self.focused_node = 0;
		return;
	}
	if (!self.has_focused_node || (sz)self.focused_node >= self.nodes.len())
	{
		self.push_to_first_leaf(tab);
		return;
	}
	NodeIndex node = self.focused_node;
	Node* n = &self.nodes[(sz)node];
	switch (n.kind)
	{
		case EMPTY:
			*n = node::leaf{Tab}(self.allocator, tab);
			self.focused_node = node;
		case LEAF:
			if (n.leaf_.central)
			{
				self.push_to_first_leaf(tab);
				return;
			}
			n.leaf_.append_tab(tab);
			self.focused_node = node;
		default:
			self.push_to_first_leaf(tab);
	}
}

<*
 Removes the tab at the given `node_index` / `tab_index` and hands it to the caller
 (Rust: `remove_tab((NodeIndex, TabIndex))`).

 If the node is emptied after the tab is removed, the node will also be removed.

 Fails with `INVALID_NODE`, `NON_LEAF_NODE` or `INVALID_TAB` if there is no such tab (Rust: `None`, or a panic).
*>
fn Tab? Tree.remove_tab(&self, NodeIndex node_index, TabIndex tab_index)
{
	if ((sz)node_index >= self.nodes.len()) return egui_dock::INVALID_NODE~;
	Node* node = &self.nodes[(sz)node_index];
	Tab tab = node.remove_tab(tab_index)!;
	if (node.tabs_count() == 0) self.remove_leaf(node_index);
	return tab;
}

<*
 Returns a new `Tree` (allocated with `allocator`) while mapping and filtering the tabs.
 Any remaining empty `Node`s are removed. Rust: `filter_map_tabs<NewTab>` (C3: the tab type stays the same).
*>
fn Tree Tree.filter_map_tabs(&self, Allocator allocator, TabFilterMapFn function, void* user = null)
{
	Tree new_tree = {
		.has_focused_node = self.has_focused_node,
		.focused_node = self.focused_node,
		.collapsed = self.collapsed,
		.collapsed_leaf_count = self.collapsed_leaf_count,
		.allocator = allocator,
	};
	new_tree.nodes.init(allocator, math::max(self.nodes.len(), (sz)1));
	// Heap scratch, not a tmem pool: `allocator` may be the caller's tmem, which must not grow inside our pool.
	List{NodeIndex} emptied_nodes;
	emptied_nodes.init(mem);
	defer emptied_nodes.free();
	foreach (index, &node : self.nodes)
	{
		Node filtered_node = node.filter_map_tabs(allocator, function, user);
		if (filtered_node.is_empty() && !node.is_empty()) emptied_nodes.push((NodeIndex)index);
		new_tree.nodes.push(filtered_node);
	}
	new_tree.balance(emptied_nodes.array_view());
	return new_tree;
}

<* Returns a new `Tree` (allocated with `allocator`) while mapping the tabs. *>
fn Tree Tree.map_tabs(&self, Allocator allocator, TabMapFn function, void* user = null)
{
	MapContext ctx = { function, user };
	return self.filter_map_tabs(allocator, &map_adapter, &ctx);
}

<*
 Returns a new `Tree` (allocated with `allocator`) while filtering the tabs (kept tabs are copied, see `copy_tab`).
 Any remaining empty `Node`s are removed.
*>
fn Tree Tree.filter_tabs(&self, Allocator allocator, TabPredicate predicate, void* user = null)
{
	FilterContext ctx = { predicate, user, allocator };
	return self.filter_map_tabs(allocator, &filter_adapter, &ctx);
}

<*
 Removes all tabs for which `predicate` returns `false` (they are freed, see `free_tab`).
 Any remaining empty `Node`s are also removed.
*>
fn void Tree.retain_tabs(&self, TabPredicate predicate, void* user = null)
{
	// Heap scratch, not a tmem pool: `allocator` may be the caller's tmem, which must not grow inside our pool.
	List{NodeIndex} emptied_nodes;
	emptied_nodes.init(mem);
	defer emptied_nodes.free();
	foreach (index, &node : self.nodes)
	{
		node.retain_tabs(predicate, user);
		if (node.is_empty()) emptied_nodes.push((NodeIndex)index);
	}
	self.balance(emptied_nodes.array_view());
}

<* Sets the collapsing state of the `Tree` (Rust: `pub(crate)`). *>
fn void Tree.set_collapsed(&self, bool collapsed) => self.collapsed = collapsed;

<* Returns whether the `Tree` is collapsed (Rust: `pub(crate)`). *>
fn bool Tree.is_collapsed(&self) => self.collapsed;

<* Sets the number of collapsed layers of leaf subnodes in the `Tree` (Rust: `pub(crate)`). *>
fn void Tree.set_collapsed_leaf_count(&self, int collapsed_leaf_count) => self.collapsed_leaf_count = collapsed_leaf_count;

<* Returns the number of collapsed layers of leaf subnodes in the `Tree` (Rust: `pub(crate)`). *>
fn int Tree.get_collapsed_leaf_count(&self) => self.collapsed_leaf_count;

fn void Tree.balance(&self, NodeIndex[] emptied_nodes)
{
	// Heap scratch, not a tmem pool: `allocator` may be the caller's tmem, which must not grow inside our pool.
	List{NodeIndex} emptied_parents;
	emptied_parents.init(mem);
	defer emptied_parents.free();
	foreach (ni : emptied_nodes)
	{
		NodeIndex? parent = ni.parent();
		if (catch parent) continue;
		if ((sz)parent.right() >= self.nodes.len() || !self.nodes[(sz)parent].is_parent()) continue;
		bool left_empty = self.nodes[(sz)parent.left()].is_empty();
		bool right_empty = self.nodes[(sz)parent.right()].is_empty();
		if (left_empty && right_empty)
		{
			self.nodes[(sz)parent].free();
			bool seen;
			foreach (p : emptied_parents) if (p == parent) seen = true;
			if (!seen) emptied_parents.push(parent);
		}
		else if (left_empty)
		{
			self.nodes.swap((sz)parent, (sz)parent.right());
			self.nodes[(sz)parent.right()].free();
		}
		else if (right_empty)
		{
			self.nodes.swap((sz)parent, (sz)parent.left());
			self.nodes[(sz)parent.left()].free();
		}
	}
	if (emptied_parents.len() > 0) self.balance(emptied_parents.array_view());
}

<* Updates the collapsed state of the node and its parents (Rust: `pub(crate)`). *>
fn void Tree.node_update_collapsed(&self, NodeIndex node_index)
{
	bool collapsed = self.nodes[(sz)node_index].is_collapsed();
	NodeIndex? parent_index_option = node_index.parent();
	while (try parent_index = parent_index_option)
	{
		parent_index_option = parent_index.parent();

		// Update collapsed leaf count and collapse status
		int left_count = self.nodes[(sz)parent_index.left()].collapsed_leaf_count();
		int right_count = self.nodes[(sz)parent_index.right()].collapsed_leaf_count();
		Node* parent = &self.nodes[(sz)parent_index];
		if (!collapsed) parent.set_collapsed(false);
		parent.set_collapsed_leaf_count(parent.is_horizontal() ? math::max(left_count, right_count) : left_count + right_count);
		if (collapsed && self.nodes[(sz)parent_index.left()].is_collapsed() && self.nodes[(sz)parent_index.right()].is_collapsed())
		{
			parent.set_collapsed(true);
		}
	}
	if (!collapsed)
	{
		self.set_collapsed(false);
		self.set_collapsed_leaf_count(self.nodes[0].collapsed_leaf_count());
	}
	else if (self.nodes.len() > 0 && self.nodes[0].is_collapsed())
	{
		self.set_collapsed(true);
		self.set_collapsed_leaf_count(self.nodes[0].collapsed_leaf_count());
	}
}

<*
 Find a given tab based on `predicate`.

 Returns the indices in where that node and tab is in this surface (the node is always a `LEAF`).
 In case there are several hits, only the first is returned; fails with `NOT_FOUND` if there is none.
*>
fn NodeTabIndex? Tree.find_tab_from(&self, TabPredicate predicate, void* user = null)
{
	foreach (node_index, &node : self.nodes)
	{
		if (node.kind != LEAF) continue;
		foreach (tab_index, &tab : node.leaf_.tabs_)
		{
			if (predicate(tab, user)) return { (NodeIndex)node_index, (TabIndex)tab_index };
		}
	}
	return egui_dock::NOT_FOUND~;
}

<*
 Find the given tab (compared with `==` / `equals`; Rust: `where Tab: PartialEq`).

 Returns in which node and where in that node the tab is (the node is always a `LEAF`).
 In case there are several hits, only the first is returned; fails with `NOT_FOUND` if there is none.
*>
fn NodeTabIndex? Tree.find_tab(&self, Tab needle_tab) @if(types::is_equatable_type(Tab))
{
	foreach (node_index, &node : self.nodes)
	{
		if (node.kind != LEAF) continue;
		foreach (tab_index, &tab : node.leaf_.tabs_)
		{
			if (equals(*tab, needle_tab)) return { (NodeIndex)node_index, (TabIndex)tab_index };
		}
	}
	return egui_dock::NOT_FOUND~;
}

// ----------------------------------------------------------------------------
// C3 extension: the central node

<*
 C3 extension (not in egui_dock): the index of the central node, or `NOT_FOUND` if the tree has none.

 The central node (Dear ImGui's central node of `DockSpaceOverViewport`) is an empty leaf of the main surface
 that stays when every tab around it is closed or moved: the space where a game or viewport shows. It never
 holds tabs (dropping a tab on its middle is refused, a drop on an edge splits it), is never removed (by
 `remove_leaf`, `remove_tab`, `retain_tabs`, `filter_map_tabs` or a move that empties its siblings), and is saved
 by `DockState.to_text`. Its `rect` and `viewport` are the area it covers on screen (set by `DockArea`), and with
 `DockArea.central_pass_through(true)` it paints and senses nothing, so the pointer goes to what is behind egui.
*>
fn NodeIndex? Tree.central_node(&self)
{
	foreach (index, &node : self.nodes)
	{
		if (node.is_central()) return (NodeIndex)index;
	}
	return egui_dock::NOT_FOUND~;
}

<* C3 extension (not in egui_dock): does the tree have a central node? See `central_node`. *>
fn bool Tree.has_central_node(&self) => @ok(self.central_node());

<* C3 extension (not in egui_dock): is the node at `node` the central node? See `central_node`. *>
fn bool Tree.is_central(&self, NodeIndex node) => node >= 0 && (sz)node < self.nodes.len() && self.nodes[(sz)node].is_central();

<*
 C3 extension (not in egui_dock): give the tree a central node (see `central_node`) and return its index; a tree
 that has one already keeps it.

 A tree without nodes, or whose root is a leaf without tabs (as from `tree::new(allocator, {})`), gets the central
 node as its root. Otherwise the root is split: the existing layout keeps `fraction` of the area and the central
 node takes the rest, on side `split` of it. Only the main surface's tree should have a central node.

 @require fraction >= 0.0 && fraction <= 1.0 : "fraction must be in range 0..=1"
*>
fn NodeIndex Tree.enable_central_node(&self, Split split = RIGHT, float fraction = egui_dock::CENTRAL_SPLIT_FRACTION)
{
	if (try central = self.central_node()) return central;
	if (self.nodes.len() == 0)
	{
		self.nodes.push(node::central{Tab}(self.allocator));
		return 0;
	}
	Node* root = &self.nodes[0];
	if (root.is_empty())
	{
		*root = node::central{Tab}(self.allocator);
		return 0;
	}
	if (root.is_leaf() && root.tabs_count() == 0)
	{
		root.leaf_.central = true;
		return 0;
	}
	// `split` gives the left / top child `fraction`: the old layout is that child for RIGHT / BELOW.
	bool old_first = split == RIGHT || split == BELOW;
	bool had_focus = self.has_focused_node;
	NodeIndex[2] index = self.split(node_index::root(), split, old_first ? fraction : 1.0f - fraction, node::central{Tab}(self.allocator));
	// `split` focuses the new node: give the focus back to a leaf with tabs.
	self.has_focused_node = false;
	if (had_focus) self.focus_first_tab_leaf();
	return index[1];
}

<*
 C3 extension (not in egui_dock): make the central node an ordinary node again. It is removed (its siblings take
 its space), unless it is the root, which stays as an empty leaf. Does nothing without a central node.
*>
fn void Tree.disable_central_node(&self)
{
	NodeIndex? central = self.central_node();
	if (catch central) return;
	self.nodes[(sz)central].leaf_.central = false;
	if (central != node_index::root()) self.remove_leaf(central);
}

<* Focus the first leaf that has tabs, if there is one. *>
fn void Tree.focus_first_tab_leaf(&self)
{
	foreach (index, &node : self.nodes)
	{
		if (node.tabs_count() == 0) continue;
		self.has_focused_node = true;
		self.focused_node = (NodeIndex)index;
		return;
	}
}

<* Free all nodes and their tabs (see `free_tab`) (Rust: `Drop`). *>
fn void Tree.free(&self)
{
	foreach (&n : self.nodes) n.free();
	self.nodes.free();
	self.nodes = {};
	self.has_focused_node = false;
}

// ----------------------------------------------------------------------------

<* Iterates over all tabs in a `Tree` (Rust: `TabIter<'a, Tab>`; valid while the tree is not changed). *>
struct TabIter
{
	Tree* tree;
	sz node_idx;
	sz tab_idx;
}

<* The next tab, or `NOT_FOUND` at the end (Rust: `Iterator::next`). *>
fn Tab*? TabIter.next(&self)
{
	while (self.node_idx < self.tree.nodes.len())
	{
		Node* node = &self.tree.nodes[self.node_idx];
		if (node.kind == LEAF && self.tab_idx < node.leaf_.tabs_.len())
		{
			return &node.leaf_.tabs_[self.tab_idx++];
		}
		self.node_idx++;
		self.tab_idx = 0;
	}
	return egui_dock::NOT_FOUND~;
}

// ----------------------------------------------------------------------------

module egui_dock::tree <Tab>;
import egui_dock, egui_dock::dock_state, egui_dock::node, std::collections::list;

<* Creates a new `Tree` with the given `tabs` in its root node; its nodes are allocated with `allocator`. *>
fn Tree{Tab} new(Allocator allocator, Tab[] tabs)
{
	Tree{Tab} tree = default_(allocator);
	tree.nodes.push(node::leaf_with{Tab}(allocator, tabs));
	return tree;
}

<* Rust: `Default for Tree`: no nodes at all. *>
fn Tree{Tab} default_(Allocator allocator)
{
	Tree{Tab} tree = { .allocator = allocator };
	tree.nodes.init(allocator, 4);
	return tree;
}
