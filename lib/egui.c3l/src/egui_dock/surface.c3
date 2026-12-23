<*
 Represents an area in which a dock tree is rendered (egui_dock/src/dock_state/surface.rs).
*>
module egui_dock;

<* Which variant a `Surface` is (Rust: the variants of `enum Surface`). *>
enum SurfaceKind
{
	<* An empty surface, with nothing inside (practically, a null surface). *>
	EMPTY,
	<* The main surface of a `DockState`, only one should exist at surface index 0 at any one time. *>
	MAIN,
	<* A windowed surface with a state. *>
	WINDOW,
}

module egui_dock::dock_state <Tab>;
import egui_dock, std::collections::list;

<*
 A `Surface` is the highest level component in a `DockState`. `Surface`s represent an area in which nodes are placed.

 Typically, you're only using one surface, which is the main surface. However, if you drag
 a tab out in a way which creates a window, you also create a new surface in which nodes can appear.

 Rust: `enum Surface<Tab> { Empty, Main(Tree<Tab>), Window(Tree<Tab>, WindowState) }`; `tree` is used by `MAIN`
 and `WINDOW`, `window_state` by `WINDOW` only. The surface owns its tree.
*>
struct Surface
{
	SurfaceKind kind;
	Tree tree;
	WindowState window_state;
}

<*
 The node at `index` (Rust: `Index<NodeIndex>` / `IndexMut<NodeIndex>`).

 @require self.kind != EMPTY : "indexed on empty surface"
*>
fn Node* Surface.node_at(&self, NodeIndex index) @operator(&[]) => &self.tree[index];

<* Is this surface `EMPTY` (in practice null)? *>
fn bool Surface.is_empty(&self) => self.kind == EMPTY;

<* Get access to the node tree of this surface; fails with `EMPTY_SURFACE` for an `EMPTY` surface (Rust: `None`). *>
fn Tree*? Surface.node_tree(&self)
{
	if (self.kind == EMPTY) return egui_dock::EMPTY_SURFACE~;
	return &self.tree;
}

<* Rust: `node_tree_mut` (the same as `node_tree`). *>
fn Tree*? Surface.node_tree_mut(&self) => self.node_tree();

<*
 The nodes in this surface's tree (Rust: `iter_nodes`, an `Iterator`); the slice index is the `NodeIndex`
 (Rust: `iter_nodes_indexed`).

 If the surface is `EMPTY`, then the returned slice will be empty.
*>
fn Node[] Surface.iter_nodes(&self) => self.kind == EMPTY ? {} : self.tree.nodes.array_view();

<* Rust: `iter_nodes_mut` (the same as `iter_nodes`). *>
fn Node[] Surface.iter_nodes_mut(&self) => self.iter_nodes();

<* Every node of this surface's tree with its `NodeIndex` (Rust: `iter_nodes_indexed`). *>
macro void Surface.@iter_nodes_indexed(&self; @body(NodeIndex index, Node* node))
{
	Node[] nodes = self.iter_nodes();
	foreach (i, &node : nodes) @body((NodeIndex)i, node);
}

<* Rust: `iter_nodes_mut_indexed` (the same as `@iter_nodes_indexed`). *>
macro void Surface.@iter_nodes_mut_indexed(&self; @body(NodeIndex index, Node* node))
{
	Node[] nodes = self.iter_nodes();
	foreach (i, &node : nodes) @body((NodeIndex)i, node);
}

<* **All** tabs in this surface's tree and their corresponding paths within the surface (Rust: `iter_all_tabs`). *>
macro void Surface.@iter_all_tabs(&self; @body(NodeIndex node_index, TabIndex tab_index, Tab* tab))
{
	Node[] nodes = self.iter_nodes();
	foreach (i, &node : nodes)
	{
		Tab[] tabs = node.iter_tabs();
		foreach (j, &tab : tabs) @body((NodeIndex)i, (TabIndex)j, tab);
	}
}

<* Rust: `iter_all_tabs_mut` (the same as `@iter_all_tabs`). *>
macro void Surface.@iter_all_tabs_mut(&self; @body(NodeIndex node_index, TabIndex tab_index, Tab* tab))
{
	Node[] nodes = self.iter_nodes();
	foreach (i, &node : nodes)
	{
		Tab[] tabs = node.iter_tabs();
		foreach (j, &tab : tabs) @body((NodeIndex)i, (TabIndex)j, tab);
	}
}

<*
 Returns a new `Surface` (allocated with `allocator`) while mapping and filtering the tabs.
 Any remaining empty `Node`s are removed, and if a window surface remains empty, it'll change to `EMPTY`.
*>
fn Surface Surface.filter_map_tabs(&self, Allocator allocator, TabFilterMapFn function, void* user = null)
{
	switch (self.kind)
	{
		case EMPTY:
			return {};
		case MAIN:
			return { .kind = MAIN, .tree = self.tree.filter_map_tabs(allocator, function, user) };
		case WINDOW:
			Tree tree = self.tree.filter_map_tabs(allocator, function, user);
			if (tree.is_empty())
			{
				tree.free();
				return {};
			}
			return { .kind = WINDOW, .tree = tree, .window_state = self.window_state };
	}
}

<* Returns a new `Surface` (allocated with `allocator`) while mapping the tabs. *>
fn Surface Surface.map_tabs(&self, Allocator allocator, TabMapFn function, void* user = null)
{
	MapContext ctx = { function, user };
	return self.filter_map_tabs(allocator, &map_adapter, &ctx);
}

<*
 Returns a new `Surface` (allocated with `allocator`) while filtering the tabs (kept tabs are copied, see
 `copy_tab`). Any remaining empty `Node`s are removed, and if a window surface remains empty, it'll change to `EMPTY`.
*>
fn Surface Surface.filter_tabs(&self, Allocator allocator, TabPredicate predicate, void* user = null)
{
	FilterContext ctx = { predicate, user, allocator };
	return self.filter_map_tabs(allocator, &filter_adapter, &ctx);
}

<*
 Removes all tabs for which `predicate` returns `false` (they are freed, see `free_tab`).
 Any remaining empty `Node`s are also removed, and if this `Surface` remains empty, it'll change to `EMPTY`.
*>
fn void Surface.retain_tabs(&self, TabPredicate predicate, void* user = null)
{
	if (self.kind == EMPTY) return;
	self.tree.retain_tabs(predicate, user);
	if (self.tree.is_empty())
	{
		self.tree.free();
		*self = {};
	}
}

<* Free the tree and its tabs, leaving an `EMPTY` surface (Rust: `Drop`). *>
fn void Surface.free(&self)
{
	if (self.kind != EMPTY) self.tree.free();
	*self = {};
}

module egui_dock::surface <Tab>;
import egui_dock, egui_dock::dock_state;

<* An empty surface (Rust: `Surface::Empty`). *>
fn Surface{Tab} empty() => {};

<* The main surface holding `tree` (Rust: `Surface::Main`); the surface takes ownership of the tree. *>
fn Surface{Tab} main(Tree{Tab} tree) => { .kind = MAIN, .tree = tree };

<* A window surface holding `tree` (Rust: `Surface::Window`); the surface takes ownership of the tree. *>
fn Surface{Tab} window(Tree{Tab} tree, WindowState state) => { .kind = WINDOW, .tree = tree, .window_state = state };
