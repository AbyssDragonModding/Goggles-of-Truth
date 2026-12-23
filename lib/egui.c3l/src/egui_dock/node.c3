<*
 Represents an abstract node of a `Tree` (egui_dock/src/dock_state/tree/node/mod.rs and node/leaf.rs).

 `Node{Tab}` is Rust's `enum Node<Tab>`: a `kind` plus the data of the `LEAF` (`leaf_`) or `HORIZONTAL` /
 `VERTICAL` (`split_`) variant. `LeafNode{Tab}` owns its tabs in a `List{Tab}` (allocated with the allocator given
 to `leaf_node::new` / `node::leaf`); free a node with `free()` unless it was moved into a `Tree`.
*>
module egui_dock;

<*
 C3 extension (not in egui_dock): the share of the central node's area that a leaf split off it takes (by a drop on
 an edge of the central node, or `push_to_first_leaf` when there is no other leaf); the central node keeps the rest.
*>
const float CENTRAL_SPLIT_FRACTION = 0.25f;

<* Which variant a `Node` is (Rust: the variants of `enum Node`). *>
enum NodeKind
{
	<* Empty node. *>
	EMPTY,
	<* Contains the actual tabs. *>
	LEAF,
	<* Parent node in the vertical orientation. *>
	VERTICAL,
	<* Parent node in the horizontal orientation. *>
	HORIZONTAL,
}

module egui_dock::dock_state <Tab>;
import egui_dock, emath, std::collections::list, std::math @norecurse, std::core::types;

<*
 Free a tab the dock drops (Rust: `Drop`): tabs with a `free()` method are freed, other tabs are plain values.
*>
macro void free_tab(Tab* tab)
{
	$if $defined(tab.free()):
		tab.free();
	$endif
}

<*
 A copy of `tab` for a second container (Rust: `Clone`): tabs with `copy(Allocator)` and `free()` are deep-copied,
 other tabs are copied by value.
*>
macro Tab copy_tab(Allocator allocator, Tab* tab)
{
	$if types::implements_copy(Tab) &&& $defined(tab.free()):
		return tab.copy(allocator);
	$else
		return *tab;
	$endif
}

<* The viewport `Rect` of a leaf and its active tab (Rust: the `(Rect, &mut Tab)` tuple of `find_active` etc.). *>
struct ActiveTab
{
	Rect viewport;
	Tab* tab;
}

<* The inner data of a `Node` of kind `LEAF`, which contains tabs and can be collapsed. *>
struct LeafNode
{
	<* The full rectangle - tab bar plus tab body (Rust: the private field `rect`; read it with `rect()`). *>
	Rect rect_;
	<* The tab body rectangle. *>
	Rect viewport;
	<* All the tabs in this node (Rust: the private field `tabs`; read them with `tabs()`). *>
	List{Tab} tabs_;
	<* The opened tab. *>
	TabIndex active;
	<* Scroll amount of the tab bar. *>
	float scroll;
	<* Whether the leaf is collapsed. *>
	bool collapsed;
	<* Whether the leaf tab bar is hidden. *>
	bool tab_bar_hidden;
	<*
	 C3 extension (not in egui_dock): this leaf is the main surface's central node, the empty space a game or
	 viewport shows through (Dear ImGui's central node). It never holds tabs and is never removed; see
	 `Tree.enable_central_node`.
	*>
	bool central;
}

<*
 Set the active tab of this `LeafNode`.

 If `active_tab` is out of bounds, `INVALID_TAB` is returned and the active tab is not changed.
*>
fn void? LeafNode.set_active_tab(&self, TabIndex active_tab)
{
	if ((sz)active_tab >= self.len()) return egui_dock::INVALID_TAB~;
	self.active = active_tab;
}

<* Set the area this `LeafNode` occupies on screen. *>
fn void LeafNode.set_rect(&self, Rect new_rect) => self.rect_ = new_rect;

<* Get the length of tab list in this `LeafNode`. *>
fn sz LeafNode.len(&self) @operator(len) => self.tabs_.len();

<* Returns `true` when the `LeafNode` contains no tabs. *>
fn bool LeafNode.is_empty(&self) => self.tabs_.len() == 0;

<* Get a `Rect` representing the area this `LeafNode` occupies on screen. *>
fn Rect LeafNode.rect(&self) => self.rect_;

<* Get access to the tabs of this `LeafNode`. *>
fn Tab[] LeafNode.tabs(&self) => self.tabs_.array_view();

<* Get mutable access to the tabs of this `LeafNode` (the same as `tabs`: C3 has no `const`). *>
fn Tab[] LeafNode.tabs_mut(&self) => self.tabs_.array_view();

<* The tab at `index` (Rust: `Index<TabIndex>` / `IndexMut<TabIndex>`). *>
fn Tab* LeafNode.tab_at(&self, TabIndex index) @operator(&[])
{
	return &self.tabs_[(sz)index];
}

<*
 Append a tab to the end of this `LeafNode`s tab list.

 This will also focus the added tab.
*>
fn void LeafNode.append_tab(&self, Tab tab)
{
	self.active = (TabIndex)self.tabs_.len();
	self.tabs_.push(tab);
}

<*
 Insert a tab to this `LeafNode`s tab list at the specified `TabIndex`.

 This will also focus the added tab.

 @require (sz)tab_index <= self.tabs_.len() : "tab_index exceeds the leaf's tab list length"
*>
fn void LeafNode.insert_tab(&self, TabIndex tab_index, Tab tab)
{
	self.tabs_.insert_at((sz)tab_index, tab);
	self.active = tab_index;
}

<*
 Remove a tab from this `LeafNode`s tab list at the specified `TabIndex` and hand it to the caller.

 The active tab moves back by one if it was at or after the removed tab.
 Fails with `INVALID_TAB` if `tab_index` is out of bounds (Rust panics).
*>
fn Tab? LeafNode.remove_tab(&self, TabIndex tab_index)
{
	if ((sz)tab_index >= self.tabs_.len()) return egui_dock::INVALID_TAB~;
	if (tab_index <= self.active && self.active > 0) self.active = self.active - 1;
	Tab tab = self.tabs_[(sz)tab_index];
	self.tabs_.remove_at((sz)tab_index);
	return tab;
}

<* Removes all tabs for which `predicate` returns `false` (the removed tabs are freed, see `free_tab`). *>
fn void LeafNode.retain_tabs(&self, TabPredicate predicate, void* user = null)
{
	sz w = 0;
	for (sz r = 0; r < self.tabs_.len(); r++)
	{
		Tab* tab = &self.tabs_[r];
		if (predicate(tab, user))
		{
			if (w != r) self.tabs_[w] = *tab;
			w++;
		}
		else
		{
			free_tab(tab);
		}
	}
	while (self.tabs_.len() > w) (void)self.tabs_.pop();
}

<*
 Return the area and tab which is currently representing this `LeafNode`.

 Fails with `NOT_FOUND` if the leaf contains 0 tabs.
*>
fn ActiveTab? LeafNode.active_focused(&self)
{
	if ((sz)self.active >= self.tabs_.len()) return egui_dock::NOT_FOUND~;
	return { self.viewport, &self.tabs_[(sz)self.active] };
}

<* Free the tabs (see `free_tab`) and the tab list. *>
fn void LeafNode.free(&self)
{
	foreach (&tab : self.tabs_) free_tab(tab);
	self.tabs_.free();
	self.tabs_ = {};
}

// ----------------------------------------------------------------------------

<*
 Represents an abstract node of a `Tree` (Rust: `enum Node<Tab> { Empty, Leaf(LeafNode), Vertical(SplitNode),
 Horizontal(SplitNode) }`).
*>
struct Node
{
	NodeKind kind;
	<* `LEAF`: the leaf data. *>
	LeafNode leaf_;
	<* `VERTICAL` / `HORIZONTAL`: the split data. *>
	SplitNode split_;
}

<* Get access to the leaf data of this node, if it contains any (i.e is a leaf); else `NON_LEAF_NODE`. *>
fn LeafNode*? Node.get_leaf(&self)
{
	if (self.kind != LEAF) return egui_dock::NON_LEAF_NODE~;
	return &self.leaf_;
}

<* Get mutable access to the leaf data of this node (the same as `get_leaf`: C3 has no `const`). *>
fn LeafNode*? Node.get_leaf_mut(&self) => self.get_leaf();

<*
 Sets the area occupied by the node.

 If the node is an `EMPTY` node, this will do nothing.
*>
fn void Node.set_rect(&self, Rect new_rect)
{
	switch (self.kind)
	{
		case EMPTY: break;
		case LEAF: self.leaf_.set_rect(new_rect);
		case VERTICAL:
		case HORIZONTAL: self.split_.set_rect(new_rect);
	}
}

<*
 Get a `Rect` occupied by the node, could be used e.g. to draw a highlight rect around a node.

 Fails with `NOT_FOUND` if node is of the `EMPTY` variant.
*>
fn Rect? Node.rect(&self)
{
	switch (self.kind)
	{
		case EMPTY: return egui_dock::NOT_FOUND~;
		case LEAF: return self.leaf_.rect();
		case VERTICAL:
		case HORIZONTAL: return self.split_.rect();
	}
}

<* Returns `true` if the node is `EMPTY`, otherwise `false`. *>
fn bool Node.is_empty(&self) => self.kind == EMPTY;

<* Returns `true` if the node is a `LEAF`, otherwise `false`. *>
fn bool Node.is_leaf(&self) => self.kind == LEAF;

<* Returns `true` if the node is `HORIZONTAL`, otherwise `false`. *>
fn bool Node.is_horizontal(&self) => self.kind == HORIZONTAL;

<* Returns `true` if the node is `VERTICAL`, otherwise `false`. *>
fn bool Node.is_vertical(&self) => self.kind == VERTICAL;

<* Returns `true` if the node is either `HORIZONTAL` or `VERTICAL`, otherwise `false`. *>
fn bool Node.is_parent(&self) => self.is_horizontal() || self.is_vertical();

<* C3 extension (not in egui_dock): is this the central node (a `LEAF` marked `central`)? See `Tree.enable_central_node`. *>
fn bool Node.is_central(&self) => self.kind == LEAF && self.leaf_.central;

<* Returns `true` if the node is collapsed, otherwise `false`. *>
fn bool Node.is_collapsed(&self)
{
	switch (self.kind)
	{
		case LEAF: return self.leaf_.collapsed;
		case HORIZONTAL:
		case VERTICAL: return self.split_.fully_collapsed;
		case EMPTY: return false;
	}
}

<* Returns the number of layers of collapsed leaf subnodes. *>
fn int Node.collapsed_leaf_count(&self)
{
	switch (self.kind)
	{
		case HORIZONTAL:
		case VERTICAL: return self.split_.collapsed_leaf_count;
		case LEAF: return self.leaf_.collapsed ? 1 : 0;
		case EMPTY: return 0;
	}
}

<*
 Replaces the node with `HORIZONTAL` or `VERTICAL` (depending on `split`) and assigns an empty rect to it.
 Returns the node as it was before (the caller owns it).

 @require fraction >= 0.0 && fraction <= 1.0 : "fraction must be in range 0..=1"
*>
fn Node Node.split(&self, Split split, float fraction)
{
	SplitNode data = split_node::new(rect::NOTHING, fraction, self.is_collapsed(), self.collapsed_leaf_count());
	Node old = *self;
	*self = { .kind = split.is_left_right() ? HORIZONTAL : VERTICAL, .split_ = data };
	return old;
}

<*
 Provides the tabs inside this node.

 Fails with `NON_LEAF_NODE` if the node is not a `LEAF` (Rust: `None`).
*>
fn Tab[]? Node.tabs(&self)
{
	if (self.kind != LEAF) return egui_dock::NON_LEAF_NODE~;
	return self.leaf_.tabs_.array_view();
}

<* Provides the tabs inside this node (the same as `tabs`: C3 has no `const`). *>
fn Tab[]? Node.tabs_mut(&self) => self.tabs();

<*
 The tabs in this node (Rust: `iter_tabs` / `iter_tabs_mut`, an `Iterator`).

 If this node is not a `LEAF`, then the returned slice will be empty. The slice index is the `TabIndex`
 (Rust: `iter_tabs_indexed`).
*>
fn Tab[] Node.iter_tabs(&self) => self.kind == LEAF ? self.leaf_.tabs_.array_view() : {};

<* Rust: `iter_tabs_mut` (the same as `iter_tabs`). *>
fn Tab[] Node.iter_tabs_mut(&self) => self.iter_tabs();

<* Every tab of this node with its `TabIndex` (Rust: `iter_tabs_indexed`). *>
macro void Node.@iter_tabs_indexed(&self; @body(TabIndex index, Tab* tab))
{
	Tab[] tabs = self.iter_tabs();
	foreach (i, &tab : tabs) @body((TabIndex)i, tab);
}

<* Rust: `iter_tabs_mut_indexed` (the same as `@iter_tabs_indexed`). *>
macro void Node.@iter_tabs_mut_indexed(&self; @body(TabIndex index, Tab* tab))
{
	Tab[] tabs = self.iter_tabs();
	foreach (i, &tab : tabs) @body((TabIndex)i, tab);
}

<*
 Adds `tab` to the node and sets it as the active tab.

 @require self.kind == LEAF : "node was not a leaf"
*>
fn void Node.append_tab(&self, Tab tab) => self.leaf_.append_tab(tab);

<*
 Sets the collapsing state of the node.

 @require self.kind != EMPTY : "node was empty"
*>
fn void Node.set_collapsed(&self, bool collapsed)
{
	if (self.kind == LEAF)
	{
		self.leaf_.collapsed = collapsed;
	}
	else
	{
		self.split_.fully_collapsed = collapsed;
	}
}

<* Returns `true` if the node is a leaf with a hidden tab bar, otherwise `false`. *>
fn bool Node.is_tab_bar_hidden(&self) => self.kind == LEAF && self.leaf_.tab_bar_hidden;

<*
 Sets the tab bar hidden state of the node.

 @require self.kind == LEAF : "node was not a leaf"
*>
fn void Node.set_tab_bar_hidden(&self, bool tab_bar_hidden) => self.leaf_.tab_bar_hidden = tab_bar_hidden;

<*
 Sets the number of layers of collapsed leaf subnodes.

 @require self.is_parent() : "node was neither vertical nor horizontal"
*>
fn void Node.set_collapsed_leaf_count(&self, int count) => self.split_.collapsed_leaf_count = count;

<*
 Adds a `tab` to the node.

 @require self.kind == LEAF : "node was not a leaf!"
 @require (sz)index <= self.leaf_.tabs_.len() : "index > tabs_count()"
*>
fn void Node.insert_tab(&self, TabIndex index, Tab tab) => self.leaf_.insert_tab(index, tab);

<*
 Removes a tab at given `index` from the node and hands it to the caller.
 Fails with `NON_LEAF_NODE` if the node is not a `LEAF` (Rust: `None`), `INVALID_TAB` if `index` is out of bounds
 (Rust panics).
*>
fn Tab? Node.remove_tab(&self, TabIndex tab_index)
{
	if (self.kind != LEAF) return egui_dock::NON_LEAF_NODE~;
	return self.leaf_.remove_tab(tab_index);
}

<* Gets the number of tabs in the node. *>
fn sz Node.tabs_count(&self) => self.kind == LEAF ? self.leaf_.tabs_.len() : 0;

<*
 Returns a new `Node` while mapping and filtering the tabs (`function` fails for the tabs to drop).
 If this `Node` remains empty, it will change to `EMPTY` (except the central node, which is kept). The new leaf's
 tabs are allocated with `allocator`.
 Rust: `filter_map_tabs<NewTab>` (C3: the tab type stays the same, see `DockState.filter_map_tabs`).
*>
fn Node Node.filter_map_tabs(&self, Allocator allocator, TabFilterMapFn function, void* user = null)
{
	switch (self.kind)
	{
		case LEAF:
			Node out = { .kind = LEAF, .leaf_ = self.leaf_ };
			out.leaf_.tabs_ = {};
			out.leaf_.tabs_.init(allocator, math::max(self.leaf_.tabs_.len(), (sz)1));
			foreach (&tab : self.leaf_.tabs_)
			{
				if (try mapped = function(tab, user)) out.leaf_.tabs_.push(mapped);
			}
			if (out.leaf_.tabs_.len() == 0 && !out.leaf_.central)
			{
				out.leaf_.tabs_.free();
				return {};
			}
			return out;
		case EMPTY:
			return {};
		case VERTICAL:
		case HORIZONTAL:
			return *self;
	}
}

<* Returns a new `Node` while mapping the tabs. *>
fn Node Node.map_tabs(&self, Allocator allocator, TabMapFn function, void* user = null)
{
	MapContext ctx = { function, user };
	return self.filter_map_tabs(allocator, &map_adapter, &ctx);
}

<*
 Returns a new `Node` while filtering the tabs (kept tabs are copied, see `copy_tab`).
 If this `Node` remains empty, it will change to `EMPTY`.
*>
fn Node Node.filter_tabs(&self, Allocator allocator, TabPredicate predicate, void* user = null)
{
	FilterContext ctx = { predicate, user, allocator };
	return self.filter_map_tabs(allocator, &filter_adapter, &ctx);
}

<*
 Removes all tabs for which `predicate` returns `false` (they are freed, see `free_tab`).
 If this `Node` remains empty, it will change to `EMPTY` (except the central node, which is kept).
*>
fn void Node.retain_tabs(&self, TabPredicate predicate, void* user = null)
{
	if (self.kind != LEAF) return;
	self.leaf_.retain_tabs(predicate, user);
	if (self.leaf_.tabs_.len() == 0 && !self.leaf_.central)
	{
		self.leaf_.free();
		*self = {};
	}
}

<* Move the node out, leaving `EMPTY` in its place (Rust: `std::mem::take` / `replace(.., Node::Empty)`). *>
fn Node Node.take(&self)
{
	Node n = *self;
	*self = {};
	return n;
}

<* Free the tabs of a leaf (see `free_tab`) and make the node `EMPTY` (Rust: `Drop`). *>
fn void Node.free(&self)
{
	if (self.kind == LEAF) self.leaf_.free();
	*self = {};
}

// Adapters that turn `map_tabs` / `filter_tabs` callbacks into `filter_map_tabs` callbacks.

struct MapContext @private
{
	TabMapFn function;
	void* user;
}

struct FilterContext @private
{
	TabPredicate predicate;
	void* user;
	Allocator allocator;
}

fn Tab? map_adapter(Tab* tab, void* user) @private
{
	MapContext* ctx = user;
	return ctx.function(tab, ctx.user);
}

fn Tab? filter_adapter(Tab* tab, void* user) @private
{
	FilterContext* ctx = user;
	if (!ctx.predicate(tab, ctx.user)) return egui_dock::NOT_FOUND~;
	return copy_tab(ctx.allocator, tab);
}

// ----------------------------------------------------------------------------

module egui_dock::leaf_node <Tab>;
import egui_dock, egui_dock::dock_state, emath, std::collections::list, std::math @norecurse;

<*
 Create a new `LeafNode` with the specified `tabs` (copied into a list allocated with `allocator`; the leaf owns
 them), all other internal values will be filled by "nothing" defaults.
*>
fn LeafNode{Tab} new(Allocator allocator, Tab[] tabs)
{
	LeafNode{Tab} leaf = { .rect_ = rect::NOTHING, .viewport = rect::NOTHING };
	leaf.tabs_.init(allocator, math::max(tabs.len, (sz)4));
	leaf.tabs_.push_all(tabs);
	return leaf;
}

<* Rust: `Default for LeafNode`: no tabs. *>
fn LeafNode{Tab} default_(Allocator allocator) => new(allocator, {});

module egui_dock::node <Tab>;
import egui_dock, egui_dock::dock_state, egui_dock::leaf_node, std::collections::list;

<* Constructs a leaf node with a given `tab` (its tab list is allocated with `allocator`). *>
fn Node{Tab} leaf(Allocator allocator, Tab tab) => leaf_with(allocator, { tab });

<* Constructs a leaf node with a given list of `tabs` (copied into a list allocated with `allocator`). *>
fn Node{Tab} leaf_with(Allocator allocator, Tab[] tabs) => { .kind = LEAF, .leaf_ = leaf_node::new{Tab}(allocator, tabs) };

<* An empty node (Rust: `Node::Empty`). *>
fn Node{Tab} empty() => {};

<*
 C3 extension (not in egui_dock): a central node, a leaf without tabs marked `central` (its empty tab list is
 allocated with `allocator`). See `Tree.enable_central_node`.
*>
fn Node{Tab} central(Allocator allocator)
{
	Node{Tab} node = leaf_with{Tab}(allocator, {});
	node.leaf_.central = true;
	return node;
}
