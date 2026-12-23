<*
 # `egui_dock`: docking support for `egui`

 C3 port of the Rust crate egui_dock 0.23.0 (for egui 0.38), https://github.com/anhosh/egui_dock.

 Originally created by @lain-dono, this library provides docking support for `egui`.
 It lets you open and close tabs, freely move them around, resize them, and undock them into new egui windows which
 can also have other tabs docked in them.

 ## Basic usage

 The library is centered around the `DockState`.
 It contains a series of `Surface`s which all have their own `Tree`.
 Each `Tree` stores a hierarchy of `Node`s which contain the splits and tabs.

 `DockState` is generic (`DockState{Tab}`, Rust: `DockState<Tab>`) so you can use any data to represent a tab.
 You show the tabs using `DockArea` and specify how they are shown by implementing `TabViewer{Tab}`.

 ```c3
 enum MyTab { CHECKS, ITEMS, NOTES }

 DockState{MyTab} dock = dock_state::new{MyTab}(mem, { CHECKS });
 defer dock.free();
 Tree{MyTab}* surface = dock.main_surface();
 // Insert ITEMS to the left of CHECKS, taking 20% of the root node's width.
 NodeIndex[2] nodes = surface.split_left(node_index::root(), 0.20, { ITEMS });
 // Insert NOTES below ITEMS, both having equal size.
 surface.split_below(nodes[1], 0.5, { NOTES });
 ```

 ## Surfaces

 A `Surface` is an abstraction for any tab hierarchy. There are two kinds of non-empty surfaces: `MAIN` and `WINDOW`.
 There can only be one `MAIN` surface; there can be multiple `WINDOW` surfaces, created by undocking tabs from
 the main surface, and each of them is rendered inside an `egui::Window`.

 ## Trees

 In each `Surface` there is a `Tree` which actually stores the tabs. As the name suggests, tabs and splits are
 represented with a binary tree. The `Tree` API allows you to programmatically manipulate the dock layout.

 ## Translations

 Some parts of the `DockArea` contain text that has nothing to do with tab content (the tab context menus, the
 tab bar button tooltips and the accessibility labels). `Translations` holds an alternative for each text element.

 ## Persistence (Rust: the `serde` feature)

 `DockState.to_text` / `dock_state::from_text` save and restore the whole layout as plain text (see
 `egui_dock/text.c3` for the format). Store it like any other value, e.g. in eframe's `Storage`.

 ## C3 shape of the port

 - Everything that holds tabs is in the generic module `egui_dock::dock_state <Tab>`: `DockState`, `Surface`,
   `Tree`, `Node`, `LeafNode`, `TabIter`, `TabViewer`. Name them `DockState{MyTab}`, `Tree{MyTab}`, ... and
   construct them with `dock_state::new{MyTab}`, `tree::new{MyTab}`, `node::leaf{MyTab}`, `leaf_node::new{MyTab}`,
   `surface::main{MyTab}`.
 - Everything else (indices, paths, `Split`, `TabInsert`, `TabDestination`, `SplitNode`, `WindowState`, `Style`,
   `Translations`, the faults) is in the plain module `egui_dock`.
 - Tabs are stored by value. The dock owns them: when it drops a tab (`Tree.remove_leaf`, `retain_tabs`, `free`) it
   calls the tab's `free()` method if it has one taking no arguments; `remove_tab` hands the tab back to the caller.
 - `egui_dock::Style` and `egui_dock::WindowState` have the same names as `egui::Style` / `egui::WindowState`:
   qualify them where both modules are imported (Rust has the same clash).

 ## License

 egui_dock is distributed under the MIT license (see `src/egui_dock/LICENSE-MIT`):

 MIT License

 Copyright (c) 2022 Adam Gąsior

 Permission is hereby granted, free of charge, to any person obtaining a copy
 of this software and associated documentation files (the "Software"), to deal
 in the Software without restriction, including without limitation the rights
 to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 copies of the Software, and to permit persons to whom the Software is
 furnished to do so, subject to the following conditions:

 The above copyright notice and this permission notice shall be included in all
 copies or substantial portions of the Software.

 THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
 SOFTWARE.
*>
module egui_dock;
import emath;

// ----------------------------------------------------------------------------
// Errors (Rust: `egui_dock::Error`, dock_state/error.rs)

<* Invalid surface that does not exist in the dock (Rust: `Error::InvalidSurface`). *>
excuse INVALID_SURFACE;
<* Surface has no nodes (Rust: `Error::EmptySurface`). *>
excuse EMPTY_SURFACE;
<* Invalid node that does not exist in the surface (Rust: `Error::InvalidNode`). *>
excuse INVALID_NODE;
<* The node exists but is not a leaf (Rust: `Error::NonLeafNode`). *>
excuse NON_LEAF_NODE;
<* Invalid tab that does not exist in the node (Rust: `Error::InvalidTab`). *>
excuse INVALID_TAB;
<* No tab / leaf / window matched (Rust: `None` from the `find_*` / `focused_leaf` / `get_window_state` methods). *>
excuse NOT_FOUND;
<* `dock_state::from_text`: the text is not a dock layout written by `DockState.to_text` (not in Rust: serde's errors). *>
excuse INVALID_DOCK_TEXT;
<* `dock_state::from_text`: the text was written by a newer, unknown version of the format. *>
excuse UNSUPPORTED_DOCK_TEXT_VERSION;

<*
 Dock access errors (Rust: `egui_dock::Error`).

 Rust's variants carry no data, so the C3 error is the fault itself: `INVALID_SURFACE` (`Error::InvalidSurface`),
 `EMPTY_SURFACE` (`EmptySurface`), `INVALID_NODE` (`InvalidNode`), `NON_LEAF_NODE` (`NonLeafNode`) and
 `INVALID_TAB` (`InvalidTab`). The other faults of this module are C3 additions. Rust's `Result<T>` alias is a `T?`.
*>
alias Error = fault;

<*
 The message of a dock access error (Rust: `Display for Error`, from `thiserror`), or `NOT_FOUND` for a fault that is
 not one of the five `Error` variants.
*>
fn String? error_to_string(Error err)
{
	switch (err)
	{
		case INVALID_SURFACE: return "Invalid surface that does not exist in the dock";
		case EMPTY_SURFACE: return "Surface has no nodes";
		case INVALID_NODE: return "Invalid node that does not exist in the surface";
		case NON_LEAF_NODE: return "The node exists but is not a leaf";
		case INVALID_TAB: return "Invalid tab that does not exist in the node";
		default: return NOT_FOUND~;
	}
}

// ----------------------------------------------------------------------------
// SurfaceIndex (dock_state/surface_index.rs)

<* Wrapper around indices to the collection of surfaces inside a `DockState` (Rust: `SurfaceIndex(pub usize)`). *>
typedef SurfaceIndex @constinit = sz;

<* Returns if this index is `surface_index::main_()`. *>
fn bool SurfaceIndex.is_main(self) => self == 0;

// ----------------------------------------------------------------------------
// NodeIndex / NodePath (dock_state/tree/node_index.rs)

<* Wrapper around indices to the collection of nodes inside a `Tree` (Rust: `NodeIndex(pub usize)`). *>
typedef NodeIndex @constinit = sz;

<* A half-open range of node indices `[start, end)` (Rust: `Range<usize>`). *>
struct IndexRange
{
	sz start;
	sz end;
}

<* Returns the index of the node to the left of the current one. *>
fn NodeIndex NodeIndex.left(self) => self * 2 + 1;

<* Returns the index of the node to the right of the current one. *>
fn NodeIndex NodeIndex.right(self) => self * 2 + 2;

<*
 Returns the index of the parent node, or fails with `NOT_FOUND` if the current node is the root
 (Rust: `Option<NodeIndex>`).
*>
fn NodeIndex? NodeIndex.parent(self)
{
	if (self > 0) return (self - 1) / 2;
	return NOT_FOUND~;
}

<* Returns the number of nodes leading from the root to the current node, including `self`. *>
fn sz NodeIndex.level(self) => (sz)(64 - ((ulong)self + 1).clz());

<* Returns `true` if current node is the left child of its parent, otherwise `false`. *>
fn bool NodeIndex.is_left(self) => (sz)self % 2 != 0;

<* Returns `true` if current node is the right child of its parent, otherwise `false`. *>
fn bool NodeIndex.is_right(self) => (sz)self % 2 == 0;

<* The indices of all descendants `level` levels below this node (Rust: `pub(super) children_at`). *>
fn IndexRange NodeIndex.children_at(self, sz level)
{
	sz base = (sz)1 << level;
	return { ((sz)self + 1) * base - 1, ((sz)self + 2) * base - 1 };
}

<* The left half of `children_at(level)` (Rust: `pub(super) children_left`). *>
fn IndexRange NodeIndex.children_left(self, sz level)
{
	sz base = (sz)1 << level;
	return { ((sz)self + 1) * base - 1, ((sz)self + 1) * base + base / 2 - 1 };
}

<* The right half of `children_at(level)` (Rust: `pub(super) children_right`). *>
fn IndexRange NodeIndex.children_right(self, sz level)
{
	sz base = (sz)1 << level;
	return { ((sz)self + 1) * base + base / 2 - 1, ((sz)self + 2) * base - 1 };
}

<* A full path to locate a node in an entire dock state. *>
struct NodePath
{
	<* Index of the surface owning the node. *>
	SurfaceIndex surface;
	<* Index of the node in the surface tree. *>
	NodeIndex node;
}

<* Returns the path to the node to the left of the current one. *>
fn NodePath NodePath.left_node(self) => { self.surface, self.node.left() };

<* Returns the path to the node to the right of the current one. *>
fn NodePath NodePath.right_node(self) => { self.surface, self.node.right() };

<* Equality (Rust: `PartialEq`). *>
fn bool NodePath.eq(self, NodePath other) @operator(==) => self.surface == other.surface && self.node == other.node;

// ----------------------------------------------------------------------------
// TabIndex / TabPath (dock_state/tree/tab_index.rs)

<* Identifies a tab within a `Node` (Rust: `TabIndex(pub usize)`). *>
typedef TabIndex @constinit = sz;

<* A full path to locate a tab within an entire dock state. *>
struct TabPath
{
	<* Index of the surface owning the node for the tab. *>
	SurfaceIndex surface;
	<* Index of the node for the tab in the surface tree. *>
	NodeIndex node;
	<* Index of the tab in the node. *>
	TabIndex tab;
}

<* Get the node path components. *>
fn NodePath TabPath.node_path(self) => { self.surface, self.node };

<* Equality (Rust: `PartialEq`). *>
fn bool TabPath.eq(self, TabPath other) @operator(==)
	=> self.surface == other.surface && self.node == other.node && self.tab == other.tab;

<*
 A node and a tab inside one `Tree` (Rust: the `(NodeIndex, TabIndex)` tuple that `Tree::find_tab` returns and
 `Tree::remove_tab` takes).
*>
struct NodeTabIndex
{
	NodeIndex node;
	TabIndex tab;
}

// ----------------------------------------------------------------------------
// Split, TabInsert, TabDestination (dock_state/tree/mod.rs)

<* Direction in which a new node is created relatively to the parent node at which the split occurs. *>
enum Split
{
	LEFT,
	RIGHT,
	ABOVE,
	BELOW,
}

<* Returns whether the split is vertical. *>
fn bool Split.is_top_bottom(self) => self == ABOVE || self == BELOW;

<* Returns whether the split is horizontal. *>
fn bool Split.is_left_right(self) => self == LEFT || self == RIGHT;

<* Which variant a `TabInsert` is (Rust: the `TabInsert` enum's variants). *>
enum TabInsertKind
{
	<* Split the node in the given direction. *>
	SPLIT,
	<* Insert the tab at the given index. *>
	INSERT,
	<* Append the tab to the node. *>
	APPEND,
}

<* Specify how a tab should be added to a Node (Rust: `enum TabInsert`; build it with `tab_insert::split` etc.). *>
struct TabInsert
{
	TabInsertKind kind;
	<* `SPLIT`: the direction. *>
	Split split;
	<* `INSERT`: the index. *>
	TabIndex index;
}

<* Which variant a `TabDestination` is (Rust: the `TabDestination` enum's variants). *>
enum TabDestinationKind
{
	<* Move to a new window with this rect. *>
	WINDOW,
	<* Move to an existing node with this insertion. *>
	NODE,
	<* Move to an empty surface. *>
	EMPTY_SURFACE,
}

<* The destination for a tab which is being moved (Rust: `enum TabDestination`; build it with `tab_destination::node` etc.). *>
struct TabDestination
{
	TabDestinationKind kind;
	<* `WINDOW`: the rect of the new window. *>
	Rect window_rect;
	<* `NODE`: the node to move to. *>
	NodePath node;
	<* `NODE`: how to insert the tab. *>
	TabInsert insert;
	<* `EMPTY_SURFACE`: the surface. *>
	SurfaceIndex surface;
}

<* Returns if this tab destination is a `WINDOW`. *>
fn bool TabDestination.is_window(&self) => self.kind == WINDOW;

// ----------------------------------------------------------------------------
// SplitNode (dock_state/tree/node/split.rs)

<* The inner data of a `Node` of kind `HORIZONTAL` / `VERTICAL`, which splits into two further nodes. *>
struct SplitNode
{
	<* The rectangle in which all children of this node are drawn (Rust: the private field `rect`; read it with `rect()`). *>
	Rect rect_;
	<* The fraction taken by the top child of this node. *>
	float fraction;
	<* Whether all subnodes are collapsed. *>
	bool fully_collapsed;
	<* The number of collapsed leaf subnodes. *>
	int collapsed_leaf_count;
}

<* Set the Area which this `SplitNode` occupies. *>
fn void SplitNode.set_rect(&self, Rect new_rect) => self.rect_ = new_rect;

<* Get the Area which this `SplitNode` occupies. *>
fn Rect SplitNode.rect(&self) => self.rect_;

// ----------------------------------------------------------------------------
// OnCloseResponse (widgets/tab_viewer.rs)

<* Determines what happens to a tab when a user attempts to close it. *>
enum OnCloseResponse
{
	<* Closes the tab. *>
	CLOSE,
	<* Focuses on the tab. *>
	FOCUS,
	<* Ignores the close request. *>
	IGNORE,
}

// ----------------------------------------------------------------------------
// Constructor sub-modules

module egui_dock::surface_index;
import egui_dock;

<* Returns the index of the main surface (Rust: `SurfaceIndex::main()`; `main` is reserved for the entry point in C3). *>
fn SurfaceIndex main_() => 0;

<* The index of the main surface (Rust: `SurfaceIndex::main()`). *>
const SurfaceIndex MAIN = 0;

module egui_dock::node_index;
import egui_dock;

<*
 Returns the index of the root node.

 In the context of a `Tree`, this will be the node that contains all other nodes.
*>
fn NodeIndex root() => 0;

module egui_dock::node_path;
import egui_dock;

<* Points to the root node of the main surface. *>
const NodePath MAIN_ROOT = { 0, 0 };

<* Creates a fully qualified new path to a node. *>
fn NodePath new(SurfaceIndex surface, NodeIndex node) => { surface, node };

module egui_dock::tab_path;
import egui_dock;

<* Creates a new fully qualified path to a tab. *>
fn TabPath new(SurfaceIndex surface, NodeIndex node, TabIndex tab) => { surface, node, tab };

<* Rust: `From<(NodePath, TabIndex)> for TabPath`. *>
fn TabPath from_node_path(NodePath node, TabIndex tab) => { node.surface, node.node, tab };

module egui_dock::tab_insert;
import egui_dock;

<* Split the node in the given direction (Rust: `TabInsert::Split`). *>
fn TabInsert split(Split split) => { .kind = SPLIT, .split = split };

<* Insert the tab at the given index (Rust: `TabInsert::Insert`). *>
fn TabInsert insert(TabIndex index) => { .kind = INSERT, .index = index };

<* Append the tab to the node (Rust: `TabInsert::Append`). *>
fn TabInsert append() => { .kind = APPEND };

module egui_dock::tab_destination;
import egui_dock, emath;

<* Move to a new window with this rect (Rust: `TabDestination::Window`). *>
fn TabDestination window(Rect rect) => { .kind = WINDOW, .window_rect = rect };

<* Move to an existing node with this insertion (Rust: `TabDestination::Node`, also `From<(NodePath, TabInsert)>`). *>
fn TabDestination node(NodePath path, TabInsert insert) => { .kind = NODE, .node = path, .insert = insert };

<* Move to an empty surface (Rust: `TabDestination::EmptySurface`, also `From<SurfaceIndex>`). *>
fn TabDestination empty_surface(SurfaceIndex surface) => { .kind = EMPTY_SURFACE, .surface = surface };

module egui_dock::split_node;
import egui_dock, emath;

<* Create a new `SplitNode`. *>
fn SplitNode new(Rect rect, float fraction, bool fully_collapsed, int collapsed_leaf_count)
	=> { rect, fraction, fully_collapsed, collapsed_leaf_count };

<* Rust: `Default for SplitNode`: `Rect::NOTHING`, fraction 0. *>
fn SplitNode default_() => { rect::NOTHING, 0, false, 0 };
