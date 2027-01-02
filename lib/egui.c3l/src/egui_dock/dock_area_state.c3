<*
 The `DockArea` state kept between frames (egui_dock/src/widgets/dock_area/state.rs) and the entries of
 `DockArea.to_remove` (egui_dock/src/widgets/dock_area/tab_removal.rs).

 Both are `pub(super)` in Rust: internal to the dock area, public here because C3 modules cannot share private
 items across files of different sub-modules.
*>
module egui_dock;
import egui, emath;

// ----------------------------------------------------------------------------
// state.rs

<* The most separator handles a dragged junction can remember (not in Rust, where it is a `Vec`). *>
const usz MAX_DRAGGED_JUNCTION_MEMBERS = 32;

<* A member of a dragged separator junction (Rust: the tuple `(NodePath, SeparatorAxis)`). *>
struct JunctionMember
{
	NodePath path;
	SeparatorAxis axis;
}

<*
 The members of the separator junction being dragged (Rust: `Vec<(NodePath, SeparatorAxis)>`).

 A fixed-capacity array, so `State` owns no memory and can be copied in and out of egui's temp data like Rust's
 `Clone` value.
*>
struct JunctionMembers
{
	JunctionMember[MAX_DRAGGED_JUNCTION_MEMBERS] items;
	usz len;
}

<* Append a member; members past `MAX_DRAGGED_JUNCTION_MEMBERS` are dropped. *>
fn void JunctionMembers.push(&self, JunctionMember member)
{
	if (self.len < MAX_DRAGGED_JUNCTION_MEMBERS) self.items[self.len++] = member;
}

<* The members as a slice. *>
fn JunctionMember[] JunctionMembers.array_view(&self) => self.items[:self.len];

<*
 The per-`DockArea` state kept in egui's temp data between frames (Rust: `pub(super) struct State`).

 Rust's `Option` fields are `has_x` + `x`. The zero value is Rust's `State::default()`.
*>
struct State
{
	bool has_drag_start;
	Pos2 drag_start;
	bool has_last_hover_pos;
	Pos2 last_hover_pos;
	bool has_dnd;
	DragDropState dnd;
	<* `window_fade: Option<(f64, SurfaceIndex)>`: the time and surface. *>
	bool has_window_fade;
	double window_fade_time;
	SurfaceIndex window_fade_surface;
	bool has_dragged_junction;
	JunctionMembers dragged_junction;
	<*
	 C3 extension (`DockArea.window_drag_docks`): a floating window is being moved and docks where it is dropped.
	 `window_drag_leaf` is the leaf of it that docks; the leaves of its surface are no drop targets meanwhile.
	*>
	bool has_window_drag;
	NodePath window_drag_leaf;
}

<* Is the leaf at `path` part of a floating window being dragged (so it is no drop target)? *>
fn bool State.is_dragged_window(&self, NodePath path) @inline
	=> self.has_window_drag && self.window_drag_leaf.surface == path.surface;

<* Store the state in the temp data of `ctx` under `id` (Rust: `State::store`). *>
fn void State.store(&self, Context* ctx, Id id) @inline => ctx.data().insert_temp(id, *self);

<* Forget the drag in progress (Rust: `State::reset_drag`). *>
fn void State.reset_drag(&self)
{
	self.has_dnd = false;
	self.has_window_fade = false;
	self.has_drag_start = false;
	self.has_dragged_junction = false;
	self.has_window_drag = false;
}

<* Start / update the drag and drop state, unless it is locked (Rust: `State::set_drag_and_drop`). *>
fn void State.set_drag_and_drop(&self, DragData drag, HoverData drop, Context* ctx, egui_dock::Style* style)
{
	if (!self.is_drag_drop_locked(ctx, style))
	{
		self.has_dnd = true;
		self.dnd = {
			.hover = drop,
			.drag = drag,
			.pointer = ctx.pointer_hover_pos() ?? pos2::ZERO,
			.has_locked = false,
		};
	}
}

fn bool State.is_drag_drop_locked(&self, Context* ctx, egui_dock::Style* style) @inline
	=> self.has_dnd && self.dnd.is_locked(style, ctx);

module egui_dock::state;
import egui_dock, egui;

<* Load the state stored in the temp data of `ctx` under `id`, or the default (Rust: `State::load`). *>
fn State load(Context* ctx, Id id) @inline => ctx.data().get_temp(id, State) ?? (State){};

// ----------------------------------------------------------------------------
// tab_removal.rs

module egui_dock;

<* Whether a tab removal skips `TabViewer.on_close` (Rust: `struct ForcedRemoval(pub bool)`). *>
typedef ForcedRemoval @constinit = bool;

<* Which variant a `TabRemoval` is. *>
enum TabRemovalKind
{
	TAB,
	NODE,
	WINDOW,
}

<* An enum expressing an entry in the `to_remove` field in `DockArea`. *>
struct TabRemoval
{
	TabRemovalKind kind;
	<* `TAB`: the tab. *>
	TabPath tab;
	<* `TAB`: whether the removal is forced. *>
	ForcedRemoval forced;
	<* `NODE`: the leaf. *>
	NodePath node;
	<* `WINDOW`: the surface. *>
	SurfaceIndex window;
}

module egui_dock::tab_removal;
import egui_dock;

<* Rust: `TabRemoval::Tab(path, ForcedRemoval(forced))`. *>
fn TabRemoval tab(TabPath path, ForcedRemoval forced) => { .kind = TAB, .tab = path, .forced = forced };

<* Rust: `TabRemoval::Node(path)`. *>
fn TabRemoval node(NodePath path) => { .kind = NODE, .node = path };

<* Rust: `TabRemoval::Window(surface)`. *>
fn TabRemoval window(SurfaceIndex surface) => { .kind = WINDOW, .window = surface };
