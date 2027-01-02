<*
 The main structure of the library (egui_dock/src/dock_state/mod.rs).
*>
module egui_dock::dock_state <Tab>;
import egui_dock, emath, std::collections::list, std::math @norecurse, std::core::types;

<*
 The heart of `egui_dock`.

 This structure holds a collection of surfaces, each of which stores a tree in which tabs are arranged.

 Indexing it with a `SurfaceIndex` (`dock[surface_index]`) will yield a `Tree*` which then contains nodes and tabs.

 `DockState` is generic, so you can use any type of data to represent a tab.

 # Serialization

 `DockState` may be serialized to record the placement of all surfaces (`to_text` / `dock_state::from_text`).

 This does not include serialization of translations.

 Owns its surfaces, trees and tabs (allocated with `allocator`); free it with `free()`.
*>
struct DockState
{
	<* The surfaces; index 0 is the main surface (Rust: private `surfaces`). *>
	List{Surface} surfaces;
	<* Part of the tree which is in focus (Rust: private `focused_surface: Option<SurfaceIndex>`). *>
	bool has_focused_surface;
	SurfaceIndex focused_surface;
	<* Contains translations of text shown in `DockArea`. *>
	Translations translations;
	<* Allocates the surface list and every tree created by the dock. *>
	Allocator allocator;
}

<*
 The tree of the surface at `index` (Rust: `Index<SurfaceIndex>` / `IndexMut<SurfaceIndex>`).

 @require (sz)index < self.surfaces.len() : "surface index out of bounds"
 @require self.surfaces[(sz)index].kind != EMPTY : "There did not exist a tree at surface index"
*>
fn Tree* DockState.tree_at(&self, SurfaceIndex index) @operator(&[]) => &self.surfaces[(sz)index].tree;

<*
 The node at `path` (Rust: `Index<NodePath>` / `IndexMut<NodePath>`).

 @require (sz)path.surface < self.surfaces.len() : "surface index out of bounds"
 @require self.surfaces[(sz)path.surface].kind != EMPTY : "There did not exist a tree at surface index"
 @require (sz)path.node < self.surfaces[(sz)path.surface].tree.len() : "node index out of bounds"
*>
fn Node* DockState.node_at(&self, NodePath path) => &self.surfaces[(sz)path.surface].tree.nodes[(sz)path.node];

<* Sets translations of text later displayed in `DockArea`. *>
fn DockState DockState.with_translations(self, Translations translations)
{
	self.translations = translations;
	return self;
}

<* Get a borrow to the tree at the main surface. *>
fn Tree* DockState.main_surface(&self) => &self.surfaces[0].tree;

<* Get a mutable borrow to the tree at the main surface (the same as `main_surface`). *>
fn Tree* DockState.main_surface_mut(&self) => &self.surfaces[0].tree;

<*
 Get the `WindowState` which corresponds to a `SurfaceIndex`.

 Fails with `NOT_FOUND` if the surface is `EMPTY`, `MAIN`, or doesn't exist.

 This can be used to modify properties of a window, e.g. size and position.

 ```c3
 SurfaceIndex surface_index = dock_state.add_window({ my_tab });
 WindowState* window_state = dock_state.get_window_state_mut(surface_index)!!;
 window_state.set_position(pos2::ZERO);
 window_state.set_size(vec2::splat(100.0));
 ```
*>
fn WindowState*? DockState.get_window_state_mut(&self, SurfaceIndex surface)
{
	if ((sz)surface >= self.surfaces.len()) return egui_dock::NOT_FOUND~;
	Surface* s = &self.surfaces[(sz)surface];
	if (s.kind != WINDOW) return egui_dock::NOT_FOUND~;
	return &s.window_state;
}

<* Get the `WindowState` which corresponds to a `SurfaceIndex` (the same as `get_window_state_mut`). *>
fn WindowState*? DockState.get_window_state(&self, SurfaceIndex surface) => self.get_window_state_mut(surface);

<* Returns the viewport `Rect` and the tab inside the focused leaf node, or fails with `NOT_FOUND` if no node is in focus. *>
fn ActiveTab? DockState.find_active_focused(&self)
{
	if (!self.has_focused_surface || !self.is_surface_valid(self.focused_surface)) return egui_dock::NOT_FOUND~;
	return self.surfaces[(sz)self.focused_surface].tree.find_active_focused();
}

<* Get a borrow to the raw surface from a surface index; fails with `INVALID_SURFACE` if there is none. *>
fn Surface*? DockState.get_surface_mut(&self, SurfaceIndex surface)
{
	if (surface < 0 || (sz)surface >= self.surfaces.len()) return egui_dock::INVALID_SURFACE~;
	return &self.surfaces[(sz)surface];
}

<* Get a borrow to the raw surface from a surface index (the same as `get_surface_mut`). *>
fn Surface*? DockState.get_surface(&self, SurfaceIndex surface) => self.get_surface_mut(surface);

<* Returns true if the specified surface exists and isn't `EMPTY`. *>
fn bool DockState.is_surface_valid(&self, SurfaceIndex surface_index)
	=> surface_index >= 0 && (sz)surface_index < self.surfaces.len() && !self.surfaces[(sz)surface_index].is_empty();

<* Returns a list of all valid `SurfaceIndex`es, allocated with `allocator` (Rust: `pub(crate)`). *>
fn SurfaceIndex[] DockState.valid_surface_indices(&self, Allocator allocator = tmem)
{
	sz count = 0;
	foreach (&s : self.surfaces) if (!s.is_empty()) count++;
	SurfaceIndex[] result = alloc::new_array(allocator, SurfaceIndex, count);
	sz i = 0;
	foreach (index, &s : self.surfaces)
	{
		if (!s.is_empty()) result[i++] = (SurfaceIndex)index;
	}
	return result;
}

<*
 Remove a surface based on its `SurfaceIndex`.

 Returns the removed surface (the caller owns it: `free()` it) or fails with `INVALID_SURFACE` if it didn't exist.

 @require !surface_index.is_main() : "cannot remove the main surface"
*>
fn Surface? DockState.remove_surface(&self, SurfaceIndex surface_index)
{
	if (surface_index < 0 || (sz)surface_index >= self.surfaces.len()) return egui_dock::INVALID_SURFACE~;
	self.has_focused_surface = true;
	self.focused_surface = 0;
	if ((sz)surface_index == self.surfaces.len() - 1) return self.surfaces.pop()!!;
	Surface removed = self.surfaces[(sz)surface_index];
	self.surfaces[(sz)surface_index] = {};
	return removed;
}

<* Remove a surface and free it (internal clean-up). *>
fn void DockState.drop_surface(&self, SurfaceIndex surface_index)
{
	if (try removed = self.remove_surface(surface_index)) removed.free();
}

<*
 Sets which is the active tab at a specific `path`.

 Fails if `path.surface` is not a valid surface, if the node at `path.node` is not a leaf or doesn't exist,
 or if the tab index at `path.tab` doesn't exist within the leaf node.
*>
fn void? DockState.set_active_tab(&self, TabPath path)
{
	LeafNode* leaf = self.leaf_mut(path.node_path())!;
	leaf.set_active_tab(path.tab)!;
}

<*
 Borrows a node at the given `path`.

 This is the same as `dock.node_at(path)` but fails with `INVALID_SURFACE`, `EMPTY_SURFACE` or `INVALID_NODE`
 instead of panicking.
*>
fn Node*? DockState.node(&self, NodePath path)
{
	if (path.surface < 0 || (sz)path.surface >= self.surfaces.len()) return egui_dock::INVALID_SURFACE~;
	Tree* tree = self.surfaces[(sz)path.surface].node_tree()!;
	if (path.node < 0 || (sz)path.node >= tree.nodes.len()) return egui_dock::INVALID_NODE~;
	return &tree.nodes[(sz)path.node];
}

<* Rust: `node_mut` (the same as `node`). *>
fn Node*? DockState.node_mut(&self, NodePath path) => self.node(path);

<* Borrows a leaf node at the given `path`; fails if the `path` is invalid or the node at the path is not a leaf. *>
fn LeafNode*? DockState.leaf(&self, NodePath path) => self.node(path)!.get_leaf();

<* Rust: `leaf_mut` (the same as `leaf`). *>
fn LeafNode*? DockState.leaf_mut(&self, NodePath path) => self.leaf(path);

<* Sets the currently focused leaf to `path` if the node at `path` is a leaf. *>
fn void DockState.set_focused_node_and_surface(&self, NodePath path)
{
	if (try self.leaf(path))
	{
		self.has_focused_surface = true;
		self.focused_surface = path.surface;
		self.tree_at(path.surface).set_focused_node(path.node);
	}
	else
	{
		self.has_focused_surface = false;
	}
}

<* Remove the leaf `src` was in, and its surface, if moving the tab out emptied them (Rust: the end of `move_tab`). *>
fn void DockState.clean_up_after_move(&self, TabPath src)
{
	if (try node = self.node(src.node_path()))
	{
		if (node.is_leaf() && node.tabs_count() == 0) self.tree_at(src.surface).remove_leaf(src.node);
	}
	if (self.is_surface_valid(src.surface) && self.tree_at(src.surface).is_empty() && !src.surface.is_main())
	{
		self.drop_surface(src.surface);
	}
}

<*
 Moves a tab from a node to another node.
 You need to specify with `TabDestination` how the tab should be moved.

 C3: the central node (see `enable_central_node`) takes no tabs: an `INSERT` / `APPEND` into it does nothing, and a
 `SPLIT` gives the new leaf `CENTRAL_SPLIT_FRACTION` of it (instead of half).

 @require self.node(src.node_path())!!.is_leaf() : "src must point to a leaf"
*>
fn void DockState.move_tab(&self, TabPath src, TabDestination dst_tab)
{
	switch (dst_tab.kind)
	{
		case WINDOW:
			self.detach_tab(src, dst_tab.window_rect);
			return;
		case NODE:
			NodePath dst = dst_tab.node;
			// Moving a single tab inside its own node is a no-op
			if (src.node_path() == dst && self.node_at(src.node_path()).tabs_count() == 1) return;
			// C3: the central node only splits.
			bool to_central = self.is_central(dst);
			if (to_central && dst_tab.insert.kind != SPLIT) return;

			// Call `Node.remove_tab` to avoid auto remove of the node by `Tree.remove_tab`.
			Tab tab = self.node_at(src.node_path()).remove_tab(src.tab)!!;
			switch (dst_tab.insert.kind)
			{
				case SPLIT:
					float fraction = 0.5f;
					if (to_central)
					{
						// `split` gives the left / top child `fraction`; the new leaf is that child for LEFT / ABOVE.
						Split s = dst_tab.insert.split;
						fraction = s == LEFT || s == ABOVE ? egui_dock::CENTRAL_SPLIT_FRACTION : 1.0f - egui_dock::CENTRAL_SPLIT_FRACTION;
					}
					self.tree_at(dst.surface).split(dst.node, dst_tab.insert.split, fraction, node::leaf{Tab}(self.tree_at(dst.surface).allocator, tab));
				case INSERT:
					// Clamp index to valid range: after remove_tab the node may have fewer tabs
					// than the original index (e.g. when reordering within the same node).
					sz count = self.tree_at(dst.surface).node_at(dst.node).tabs_count();
					TabIndex clamped = (TabIndex)math::min(count, (sz)dst_tab.insert.index);
					self.tree_at(dst.surface).node_at(dst.node).insert_tab(clamped, tab);
				case APPEND:
					self.tree_at(dst.surface).node_at(dst.node).append_tab(tab);
			}
		case EMPTY_SURFACE:
			SurfaceIndex dst_surface = dst_tab.surface;
			assert(self.tree_at(dst_surface).is_empty());
			Tab tab = self.node_at(src.node_path()).remove_tab(src.tab)!!;
			Tree* tree = self.tree_at(dst_surface);
			Allocator allocator = tree.allocator ?: self.allocator;
			tree.free();
			*tree = tree::new{Tab}(allocator, { tab });
	}
	self.clean_up_after_move(src);
}

<*
 Takes a tab out of its current surface and puts it in a new window.
 Returns the surface index of the new window.

 @require self.node(src.node_path())!!.is_leaf() : "src must point to a leaf"
*>
fn SurfaceIndex DockState.detach_tab(&self, TabPath src, Rect window_rect)
{
	// Remove the tab from the tree and add it to a new window.
	Tab tab = self.node_at(src.node_path()).remove_tab(src.tab)!!;
	SurfaceIndex surface_index = self.add_window({ tab });

	// Set the window size and position to match `window_rect`.
	WindowState* state = self.get_window_state_mut(surface_index)!!;
	state.set_position(window_rect.min);
	if (src.surface.is_main())
	{
		state.set_size(window_rect.size() * 0.8f);
	}
	else
	{
		state.set_size(window_rect.size());
	}

	// Clean up any empty leaves and surfaces which may be left behind from the detachment.
	self.clean_up_after_move(src);
	return surface_index;
}

<*
 C3 extension (not in egui_dock): moves the whole leaf at `src`, every tab in order and the active one still active, to
 `dst`, as Dear ImGui docks a dragged window (see `DockArea.window_drag_docks`):
 - `NODE` with `SPLIT`: the tabs become a new leaf on that side of the destination (as `move_tab` does; beside the
   central node the new leaf gets `CENTRAL_SPLIT_FRACTION` of it);
 - `NODE` with `INSERT` / `APPEND`: the tabs join the destination leaf's tab bar at that index (clamped) / at its end,
   and the tab that was active in `src` becomes the active tab there;
 - `EMPTY_SURFACE`: the tabs become the only leaf of that surface;
 - `WINDOW`: the tabs move to a new window at `window_rect`.
 The emptied leaf is removed, and its surface too when that empties a window. Nothing happens for a leaf without tabs,
 a move onto `src` itself, an `INSERT` / `APPEND` into the central node or a non-leaf, or a split of a parent node on
 `src`'s own surface.

 @require self.node(src)!!.is_leaf() : "src must point to a leaf"
*>
fn void DockState.move_leaf(&self, NodePath src, TabDestination dst)
{
	LeafNode* leaf = &self.node_at(src).leaf_;
	sz count = leaf.tabs_.len();
	if (count == 0 || leaf.central) return;
	TabIndex active = (sz)leaf.active < count ? leaf.active : 0;
	switch (dst.kind)
	{
		case WINDOW:
			SurfaceIndex surface = self.add_window(leaf.tabs_.array_view());
			self.tree_at(surface).node_at(node_index::root()).leaf_.active = active;
			WindowState* state = self.get_window_state_mut(surface)!!;
			state.set_position(dst.window_rect.min);
			state.set_size(dst.window_rect.size());
		case NODE:
			NodePath to = dst.node;
			if (to == src) return;
			if (!self.is_surface_valid(to.surface) || (sz)to.node >= self.tree_at(to.surface).len()) return;
			Node* target = self.node_at(to);
			if (dst.insert.kind == SPLIT)
			{
				// Splitting a parent moves its subtree, which may hold `src`.
				if (!target.is_leaf() && (!target.is_parent() || to.surface == src.surface)) return;
			}
			else if (!target.is_leaf() || target.is_central())
			{
				return;
			}
			Tree* tree = self.tree_at(to.surface);
			switch (dst.insert.kind)
			{
				case SPLIT:
					float fraction = 0.5f;
					if (target.is_central())
					{
						// `split` gives the left / top child `fraction`; the new leaf is that child for LEFT / ABOVE.
						Split s = dst.insert.split;
						fraction = s == LEFT || s == ABOVE ? egui_dock::CENTRAL_SPLIT_FRACTION : 1.0f - egui_dock::CENTRAL_SPLIT_FRACTION;
					}
					Node new = node::leaf_with{Tab}(tree.allocator ?: self.allocator, leaf.tabs_.array_view());
					new.leaf_.active = active;
					tree.split(to.node, dst.insert.split, fraction, new);
				case INSERT:
				case APPEND:
					LeafNode* into = &target.leaf_;
					sz at = into.tabs_.len();
					if (dst.insert.kind == INSERT) at = math::min(at, (sz)dst.insert.index);
					foreach (i, tab : leaf.tabs_) into.tabs_.insert_at(at + i, tab);
					into.active = (TabIndex)(at + (sz)active);
			}
		case EMPTY_SURFACE:
			Tree* tree = self.tree_at(dst.surface);
			assert(tree.is_empty());
			Allocator allocator = tree.allocator ?: self.allocator;
			tree.free();
			*tree = tree::new{Tab}(allocator, leaf.tabs_.array_view());
			tree.node_at(node_index::root()).leaf_.active = active;
	}
	// The tabs moved: empty the source leaf without freeing them (the node list may have grown: look it up again).
	self.node_at(src).leaf_.tabs_.clear();
	self.clean_up_after_move({ src.surface, src.node, 0 });
}

<* Returns the currently focused leaf if there is one, else `NOT_FOUND`. *>
fn NodePath? DockState.focused_leaf(&self)
{
	if (!self.has_focused_surface || !self.is_surface_valid(self.focused_surface)) return egui_dock::NOT_FOUND~;
	NodeIndex leaf = self.tree_at(self.focused_surface).focused_leaf()!;
	return { self.focused_surface, leaf };
}

<*
 Removes a tab at the specified `path` and hands it to the caller.
 Fails if it doesn't exist (Rust: `None`).
*>
fn Tab? DockState.remove_tab(&self, TabPath path)
{
	if (!self.is_surface_valid(path.surface)) return egui_dock::INVALID_SURFACE~;
	Tab? removed_tab = self.tree_at(path.surface).remove_tab(path.node, path.tab);
	if (!path.surface.is_main() && self.tree_at(path.surface).is_empty()) self.drop_surface(path.surface);
	return removed_tab;
}

<*
 Removes a leaf at the specified `path` (its tabs are freed, see `free_tab`).

 @require self.node(path)!!.is_leaf() : "path must point to a leaf"
*>
fn void DockState.remove_leaf(&self, NodePath path)
{
	self.tree_at(path.surface).remove_leaf(path.node);
	if (!path.surface.is_main() && self.tree_at(path.surface).is_empty()) self.drop_surface(path.surface);
}

<*
 Creates two new nodes by splitting a given `parent` node and assigns them as its children. The first (old) node
 inherits content of the `parent` from before the split, and the second (new) has `new`'s tabs.

 `fraction` (in range 0..=1) specifies how much of the `parent` node's area the old node will occupy after the
 split.

 The new node is placed relatively to the old node, in the direction specified by `split`.

 Returns the indices of the old node and the new node.
*>
fn NodeIndex[2] DockState.split(&self, NodePath parent_path, Split split, float fraction, Node new)
{
	NodeIndex[2] index = self.tree_at(parent_path.surface).split(parent_path.node, split, fraction, new);
	self.has_focused_surface = true;
	self.focused_surface = parent_path.surface;
	return index;
}

<*
 Adds a window with its own list of tabs (copied; the dock owns them).

 Returns the `SurfaceIndex` of the new window, which will remain constant through the window's lifetime.
*>
fn SurfaceIndex DockState.add_window(&self, Tab[] tabs)
{
	Surface surface = surface::window{Tab}(tree::new{Tab}(self.allocator, tabs), window_state::new());
	SurfaceIndex index = self.find_empty_surface_index();
	if ((sz)index < self.surfaces.len())
	{
		self.surfaces[(sz)index].free();
		self.surfaces[(sz)index] = surface;
	}
	else
	{
		self.surfaces.push(surface);
	}
	return index;
}

<*
 Finds the first empty surface index which may be used.

 **WARNING**: in cases where one isn't found, `surfaces.len()` is used.
*>
fn SurfaceIndex DockState.find_empty_surface_index(&self)
{
	// Starts at 1 as 0 is always the main surface.
	for (sz i = 1; i < self.surfaces.len(); i++)
	{
		if (self.surfaces[i].is_empty()) return (SurfaceIndex)i;
	}
	return (SurfaceIndex)self.surfaces.len();
}

<*
 Ensures that the surface at `index` contains a `Tree`.

 If the surface is `EMPTY`, builds a `MAIN` surface for the main surface or a `WINDOW` surface for other surfaces.
*>
fn void DockState.ensure_tree(&self, SurfaceIndex index)
{
	Surface* s = &self.surfaces[(sz)index];
	if (s.kind != EMPTY) return;
	if (index.is_main())
	{
		*s = surface::main{Tab}(tree::new{Tab}(self.allocator, {}));
	}
	else
	{
		*s = surface::window{Tab}(tree::new{Tab}(self.allocator, {}), window_state::default_());
	}
}

<*
 Pushes `tab` to the currently focused leaf.

 If no leaf is focused it will be pushed to the first available leaf.

 If no leaf is available then a new leaf will be created.
*>
fn void DockState.push_to_focused_leaf(&self, Tab tab)
{
	SurfaceIndex surface_index = 0;
	if (self.has_focused_surface && self.focused_surface >= 0 && (sz)self.focused_surface < self.surfaces.len())
	{
		surface_index = self.focused_surface;
	}
	self.ensure_tree(surface_index);
	self.tree_at(surface_index).push_to_focused_leaf(tab);
}

<* Push a tab to the first available `LEAF` or create a new leaf if an `EMPTY` node is encountered. *>
fn void DockState.push_to_first_leaf(&self, Tab tab)
{
	self.ensure_tree(0);
	self.tree_at(0).push_to_first_leaf(tab);
}

<*
 C3 extension (not in egui_dock): give the main surface a central node (see `Tree.enable_central_node` and
 `Tree.central_node`) and return its index; a dock that has one already keeps it. `split` and `fraction` place it
 when the main surface already has tabs: the existing layout keeps `fraction` of the area and the central node takes
 the rest, on side `split` of it.

 Show the dock with `DockArea.central_pass_through(true)` to let the pointer through the central node (e.g. to a
 game drawn behind egui).

 @require fraction >= 0.0 && fraction <= 1.0 : "fraction must be in range 0..=1"
*>
fn NodeIndex DockState.enable_central_node(&self, Split split = RIGHT, float fraction = egui_dock::CENTRAL_SPLIT_FRACTION)
{
	self.ensure_tree(surface_index::MAIN);
	return self.main_surface().enable_central_node(split, fraction);
}

<*
 C3 extension (not in egui_dock): remove the main surface's central node (see `Tree.disable_central_node`).
*>
fn void DockState.disable_central_node(&self)
{
	if (self.is_surface_valid(surface_index::MAIN)) self.main_surface().disable_central_node();
}

<*
 C3 extension (not in egui_dock): the path of the central node (always on the main surface), or `NOT_FOUND` if
 there is none. See `Tree.central_node`.
*>
fn NodePath? DockState.central_node(&self)
{
	if (!self.is_surface_valid(surface_index::MAIN)) return egui_dock::NOT_FOUND~;
	return { surface_index::MAIN, self.main_surface().central_node()! };
}

<* C3 extension (not in egui_dock): is `path` the central node? See `Tree.central_node`. *>
fn bool DockState.is_central(&self, NodePath path)
	=> path.surface.is_main() && self.is_surface_valid(path.surface) && self.main_surface().is_central(path.node);

<* Returns the current number of surfaces. *>
fn sz DockState.surfaces_count(&self) => self.surfaces.len();

<* All surfaces (Rust: `iter_surfaces`, an `Iterator`); the slice index is the `SurfaceIndex`. *>
fn Surface[] DockState.iter_surfaces(&self) => self.surfaces.array_view();

<* Rust: `iter_surfaces_mut` (the same as `iter_surfaces`). *>
fn Surface[] DockState.iter_surfaces_mut(&self) => self.surfaces.array_view();

<* All surfaces with their corresponding `SurfaceIndex` (Rust: `iter_surfaces_indexed`). *>
macro void DockState.@iter_surfaces_indexed(&self; @body(SurfaceIndex index, Surface* surface))
{
	foreach (i, &surface : self.surfaces) @body((SurfaceIndex)i, surface);
}

<* Rust: `iter_surfaces_mut_indexed` (the same as `@iter_surfaces_indexed`). *>
macro void DockState.@iter_surfaces_mut_indexed(&self; @body(SurfaceIndex index, Surface* surface))
{
	foreach (i, &surface : self.surfaces) @body((SurfaceIndex)i, surface);
}

<* **All** underlying nodes in the dock state, and the paths of their surfaces (Rust: `iter_all_nodes`). *>
macro void DockState.@iter_all_nodes(&self; @body(NodePath path, Node* node))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes) @body({ (SurfaceIndex)i, (NodeIndex)j }, node);
	}
}

<* Rust: `iter_all_nodes_mut` (the same as `@iter_all_nodes`). *>
macro void DockState.@iter_all_nodes_mut(&self; @body(NodePath path, Node* node))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes) @body({ (SurfaceIndex)i, (NodeIndex)j }, node);
	}
}

<* **All** tabs in the dock state, with their paths (Rust: `iter_all_tabs`). *>
macro void DockState.@iter_all_tabs(&self; @body(TabPath path, Tab* tab))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes)
		{
			Tab[] tabs = node.iter_tabs();
			foreach (k, &tab : tabs) @body({ (SurfaceIndex)i, (NodeIndex)j, (TabIndex)k }, tab);
		}
	}
}

<* Rust: `iter_all_tabs_mut` (the same as `@iter_all_tabs`). *>
macro void DockState.@iter_all_tabs_mut(&self; @body(TabPath path, Tab* tab))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes)
		{
			Tab[] tabs = node.iter_tabs();
			foreach (k, &tab : tabs) @body({ (SurfaceIndex)i, (NodeIndex)j, (TabIndex)k }, tab);
		}
	}
}

<* The underlying collection of nodes on the main surface (Rust: deprecated `iter_main_surface_nodes`). *>
fn Node[] DockState.iter_main_surface_nodes(&self) => self.tree_at(0).iter();

<* Rust: deprecated `iter_main_surface_nodes_mut` (the same as `iter_main_surface_nodes`). *>
fn Node[] DockState.iter_main_surface_nodes_mut(&self) => self.tree_at(0).iter();

<* **All** underlying nodes in the dock state and all subsequent trees (Rust: deprecated `iter_nodes`). *>
macro void DockState.@iter_nodes(&self; @body(Node* node))
{
	foreach (&surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (&node : nodes) @body(node);
	}
}

<* All `LeafNode`s in the dock state with their paths (Rust: `iter_leaves`). *>
macro void DockState.@iter_leaves(&self; @body(NodePath path, LeafNode* leaf))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes)
		{
			if (node.kind == LEAF) @body({ (SurfaceIndex)i, (NodeIndex)j }, &node.leaf_);
		}
	}
}

<* Rust: `iter_leaves_mut` (the same as `@iter_leaves`). *>
macro void DockState.@iter_leaves_mut(&self; @body(NodePath path, LeafNode* leaf))
{
	foreach (i, &surface : self.surfaces)
	{
		Node[] nodes = surface.iter_nodes();
		foreach (j, &node : nodes)
		{
			if (node.kind == LEAF) @body({ (SurfaceIndex)i, (NodeIndex)j }, &node.leaf_);
		}
	}
}

<*
 Returns a new `DockState` (allocated with `allocator`) while mapping and filtering the tabs.
 Any remaining empty `Node`s and `Surface`s are removed.

 Rust: `filter_map_tabs<F, NewTab>`, which can also change the tab type. In C3 a function of the generic module
 cannot introduce a second type parameter, so the tab type stays the same: to convert to another tab type, walk
 `@iter_all_tabs` and build the new `DockState{NewTab}`.
*>
fn DockState DockState.filter_map_tabs(&self, Allocator allocator, TabFilterMapFn function, void* user = null)
{
	DockState out = {
		.has_focused_surface = self.has_focused_surface,
		.focused_surface = self.focused_surface,
		.translations = self.translations,
		.allocator = allocator,
	};
	out.surfaces.init(allocator, math::max(self.surfaces.len(), (sz)1));
	foreach (&surface : self.surfaces)
	{
		Surface s = surface.filter_map_tabs(allocator, function, user);
		if (s.is_empty()) continue;
		out.surfaces.push(s);
	}
	return out;
}

<* Returns a new `DockState` (allocated with `allocator`) while mapping the tabs. *>
fn DockState DockState.map_tabs(&self, Allocator allocator, TabMapFn function, void* user = null)
{
	MapContext ctx = { function, user };
	return self.filter_map_tabs(allocator, &map_adapter, &ctx);
}

<*
 Returns a new `DockState` (allocated with `allocator`) while filtering the tabs (kept tabs are copied, see
 `copy_tab`). Any remaining empty `Node`s and `Surface`s are removed.
*>
fn DockState DockState.filter_tabs(&self, Allocator allocator, TabPredicate predicate, void* user = null)
{
	FilterContext ctx = { predicate, user, allocator };
	return self.filter_map_tabs(allocator, &filter_adapter, &ctx);
}

<*
 Removes all tabs for which `predicate` returns `false` (they are freed, see `free_tab`).
 Any remaining empty `Node`s and `Surface`s are also removed (the main surface is always kept).
*>
fn void DockState.retain_tabs(&self, TabPredicate predicate, void* user = null)
{
	sz w = 0;
	for (sz r = 0; r < self.surfaces.len(); r++)
	{
		Surface* surface = &self.surfaces[r];
		surface.retain_tabs(predicate, user);
		if (r == 0 || !surface.is_empty())
		{
			if (w != r) self.surfaces[w] = *surface;
			w++;
		}
		else
		{
			surface.free();
		}
	}
	while (self.surfaces.len() > w) (void)self.surfaces.pop();
}

<*
 Find a tab based on the conditions of a function.

 Returns the full path to that tab if it was found (the node is always a `LEAF`), else `NOT_FOUND`.

 In case there are several hits, only the first is returned.
*>
fn TabPath? DockState.find_tab_from(&self, TabPredicate predicate, void* user = null)
{
	foreach (i, &surface : self.surfaces)
	{
		if (surface.is_empty()) continue;
		if (try found = surface.tree.find_tab_from(predicate, user)) return { (SurfaceIndex)i, found.node, found.tab };
	}
	return egui_dock::NOT_FOUND~;
}

<*
 Find the given tab (compared with `==` / `equals`; Rust: `where Tab: PartialEq`).

 Returns in which surface, node and where in that node the tab is (the node is always a `LEAF`), else `NOT_FOUND`.

 In case there are several hits, only the first is returned.

 See also: `find_main_surface_tab`
*>
fn TabPath? DockState.find_tab(&self, Tab needle_tab) @if(types::is_equatable_type(Tab))
{
	foreach (i, &surface : self.surfaces)
	{
		if (surface.is_empty()) continue;
		if (try found = surface.tree.find_tab(needle_tab)) return { (SurfaceIndex)i, found.node, found.tab };
	}
	return egui_dock::NOT_FOUND~;
}

<*
 Find the given tab on the main surface.

 Returns which node and where in that node the tab is (the node is always a `LEAF`), else `NOT_FOUND`.

 In case there are several hits, only the first is returned.
*>
fn NodeTabIndex? DockState.find_main_surface_tab(&self, Tab needle_tab) @if(types::is_equatable_type(Tab))
{
	if (self.surfaces[0].is_empty()) return egui_dock::NOT_FOUND~;
	return self.surfaces[0].tree.find_tab(needle_tab);
}

<* Free every surface, tree and tab (see `free_tab`) (Rust: `Drop`). *>
fn void DockState.free(&self)
{
	foreach (&s : self.surfaces) s.free();
	self.surfaces.free();
	self.surfaces = {};
	self.has_focused_surface = false;
}

module egui_dock::dock_state <Tab>;
import egui_dock, egui_dock::tree, egui_dock::surface, std::collections::list;

<*
 Create a new dock with given `tabs` (copied; the dock owns them) at the main surface's root node. The surfaces,
 trees and tab lists are allocated with `allocator`; free the dock with `free()`.
*>
fn DockState new(Allocator allocator, Tab[] tabs)
{
	DockState dock = { .translations = translations::english(), .allocator = allocator };
	dock.surfaces.init(allocator, 4);
	dock.surfaces.push(surface::main{Tab}(tree::new{Tab}(allocator, tabs)));
	return dock;
}

<*
 C3 extension (not in egui_dock): a new dock whose main surface is only a central node (see
 `DockState.enable_central_node`), allocated with `allocator`; free it with `free()`.
*>
fn DockState new_with_central(Allocator allocator)
{
	DockState dock = new(allocator, {});
	dock.enable_central_node();
	return dock;
}
