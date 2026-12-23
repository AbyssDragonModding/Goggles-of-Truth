<*
 `DockArea`: displays a `DockState` in `egui` (egui_dock/src/widgets/dock_area/mod.rs).

 Create one per frame from the dock, configure it with the builder methods and consume it with `show` or
 `show_inside` (see `dock_area_show.c3`):

 ```c3
 dock_area::new{MyTab}(&app.dock)
 	.show_close_buttons(false)
 	.show_inside(ui, &app.viewer);
 ```

 C3 shape: the builder fields that share their name with the builder method have a trailing underscore
 (`show_close_buttons_`, set by `show_close_buttons(bool)`); `Option<T>` fields are `has_x` + `x`.
*>
module egui_dock::dock_state <Tab>;
import egui_dock, egui, emath, std::collections::list, std::io;

<*
 Displays a `DockState` in `egui`.

 Borrows the dock (`dock_state`) for as long as it lives; its per-frame lists (`to_remove`, `to_detach`) are
 allocated by `show_inside` from the frame allocator.
*>
struct DockArea
{
	<* Rust: `id`. Set with `id()`. *>
	Id id_;
	<* Rust: `dock_state: &'tree mut DockState<Tab>`. *>
	DockState* dock_state;
	<* Rust: `style: Option<Style>`. Set with `style()`. *>
	bool has_style;
	egui_dock::Style style_;
	bool show_add_popup_;
	bool show_add_buttons_;
	bool show_close_buttons_;
	bool tab_context_menus_;
	bool draggable_tabs_;
	bool draggable_separator_junctions_;
	bool hidable_tab_bars_;
	bool show_tab_name_on_hover_;
	bool show_window_close_buttons_;
	bool show_window_collapse_buttons_;
	bool show_leaf_close_all_buttons_;
	bool show_leaf_collapse_buttons_;
	bool show_secondary_button_hint_;
	Modifiers secondary_button_modifiers_;
	bool secondary_button_on_modifier_;
	bool secondary_button_context_menu_;
	AllowedSplits allowed_splits_;
	<* Rust: `window_bounds: Option<Rect>`. Set with `window_bounds()`. *>
	bool has_window_bounds;
	Rect window_bounds_;

	<*
	 C3 extension (not in Rust): don't let the empty parts of the dock claim the pointer. See
	 `DockArea.pointer_pass_through`.
	*>
	bool pointer_pass_through_;
	<*
	 C3 extension (not in Rust): the main surface's central node lets the pointer through. See
	 `DockArea.central_pass_through`.
	*>
	bool central_pass_through_;
	<*
	 C3 extension (not in Rust): dragging a floating window shows the drop targets and docks it. See
	 `DockArea.window_drag_docks`.
	*>
	bool window_drag_docks_;
	<* C3 extension (not in Rust): can floating windows be moved? See `DockArea.windows_movable`. *>
	bool windows_movable_;
	<*
	 C3 extension (not in Rust): floating windows dragged out of the root viewport become native viewports. See
	 `DockArea.windows_leave_bounds`.
	*>
	bool windows_leave_bounds_;
	<* Set by `show_inside`: `windows_leave_bounds_` and the Context can show native immediate viewports. *>
	bool native_on;
	<* Set by `show_inside`: the viewport the dock is shown in (the root viewport of `windows_leave_bounds`). *>
	ViewportId home_viewport;
	<* Set by `show_inside`: where that viewport's content starts on the desktop, in points (zero if unknown). *>
	Pos2 root_origin;

	<* Tabs, nodes and windows to remove at the end of `show` (frame allocated). *>
	List{TabRemoval} to_remove;
	<* Tabs to undock into new windows at the end of `show` (frame allocated). *>
	List{TabPath} to_detach;
	<* Rust: `new_focused: Option<NodePath>`. *>
	bool has_new_focused;
	NodePath new_focused;
	<* Rust: `tab_hover_rect: Option<(Rect, TabIndex)>`. *>
	bool has_tab_hover_rect;
	Rect tab_hover_rect;
	TabIndex tab_hover_index;
}

<* Sets the `DockArea` ID. Useful if you have more than one `DockArea`. *>
fn DockArea DockArea.id(self, Id id)
{
	self.id_ = id;
	return self;
}

<* Sets the look and feel of the `DockArea`. *>
fn DockArea DockArea.style(self, egui_dock::Style style)
{
	self.has_style = true;
	self.style_ = style;
	return self;
}

<*
 Shows or hides the add button popup.
 By default it's `false`.
*>
fn DockArea DockArea.show_add_popup(self, bool show_add_popup)
{
	self.show_add_popup_ = show_add_popup;
	return self;
}

<*
 Shows or hides the tab add buttons.
 By default it's `false`.
*>
fn DockArea DockArea.show_add_buttons(self, bool show_add_buttons)
{
	self.show_add_buttons_ = show_add_buttons;
	return self;
}

<*
 Shows or hides the tab close buttons.
 By default it's `true`.
*>
fn DockArea DockArea.show_close_buttons(self, bool show_close_buttons)
{
	self.show_close_buttons_ = show_close_buttons;
	return self;
}

<*
 Whether tabs show a context menu when right-clicked.
 By default it's `true`.
*>
fn DockArea DockArea.tab_context_menus(self, bool tab_context_menus)
{
	self.tab_context_menus_ = tab_context_menus;
	return self;
}

<*
 Whether tabs can be dragged between nodes and reordered on the tab bar.
 By default it's `true`.
*>
fn DockArea DockArea.draggable_tabs(self, bool draggable_tabs)
{
	self.draggable_tabs_ = draggable_tabs;
	return self;
}

<*
 Whether the junction of two perpendicular separators can be dragged as one point.
 By default it's `true`.
*>
fn DockArea DockArea.draggable_separator_junctions(self, bool draggable_separator_junctions)
{
	self.draggable_separator_junctions_ = draggable_separator_junctions;
	return self;
}

<*
 Whether tab bars can be hidden with the context menu.
 By default it's `false`.
*>
fn DockArea DockArea.hidable_tab_bars(self, bool hidable_tab_bars)
{
	self.hidable_tab_bars_ = hidable_tab_bars;
	return self;
}

<*
 Whether tabs show their name when hovered over them.
 By default it's `false`.
*>
fn DockArea DockArea.show_tab_name_on_hover(self, bool show_tab_name_on_hover)
{
	self.show_tab_name_on_hover_ = show_tab_name_on_hover;
	return self;
}

<*
 What directions can a node be split in: left-right, top-bottom, all, or none.
 By default it's all.
*>
fn DockArea DockArea.allowed_splits(self, AllowedSplits allowed_splits)
{
	self.allowed_splits_ = allowed_splits;
	return self;
}

<*
 Whether tooltip hints are shown for secondary buttons on tab bars.
 By default it's `true`.
*>
fn DockArea DockArea.show_secondary_button_hint(self, bool show_secondary_button_hint)
{
	self.show_secondary_button_hint_ = show_secondary_button_hint;
	return self;
}

<*
 The key combination used to activate secondary buttons on tab bars.
 By default it's `Modifiers::SHIFT`.
*>
fn DockArea DockArea.secondary_button_modifiers(self, Modifiers secondary_button_modifiers)
{
	self.secondary_button_modifiers_ = secondary_button_modifiers;
	return self;
}

<*
 Whether the secondary buttons on tab bars are activated by the modifier key.
 By default it's `true`.
*>
fn DockArea DockArea.secondary_button_on_modifier(self, bool secondary_button_on_modifier)
{
	self.secondary_button_on_modifier_ = secondary_button_on_modifier;
	return self;
}

<*
 Whether the secondary buttons on tab bars are activated from a context value by right-clicking primary buttons.
 By default it's `true`.
*>
fn DockArea DockArea.secondary_button_context_menu(self, bool secondary_button_context_menu)
{
	self.secondary_button_context_menu_ = secondary_button_context_menu;
	return self;
}

<*
 The bounds for any windows inside the `DockArea`. Defaults to the screen rect.
 By default it's set to `egui::Context::content_rect`.
*>
fn DockArea DockArea.window_bounds(self, Rect bounds)
{
	self.has_window_bounds = true;
	self.window_bounds_ = bounds;
	return self;
}

<*
 Enables or disables the close button on windows.
 By default it's `true`. Deprecated in Rust: consider using `show_leaf_close_buttons` instead.
*>
fn DockArea DockArea.show_window_close_buttons(self, bool show_window_close_buttons)
{
	self.show_window_close_buttons_ = show_window_close_buttons;
	return self;
}

<*
 Enables or disables the collapsing header on windows.
 By default it's `true`. Deprecated in Rust: consider using `show_leaf_collapse_buttons` instead.
*>
fn DockArea DockArea.show_window_collapse_buttons(self, bool show_window_collapse_buttons)
{
	self.show_window_collapse_buttons_ = show_window_collapse_buttons;
	return self;
}

<*
 Enables or disables the close all tabs button on tab bars.
 By default it's `true`.
*>
fn DockArea DockArea.show_leaf_close_all_buttons(self, bool show_leaf_close_all_buttons)
{
	self.show_leaf_close_all_buttons_ = show_leaf_close_all_buttons;
	return self;
}

<*
 Enables or disables the collapse tabs button on tab bars.
 By default it's `true`.
*>
fn DockArea DockArea.show_leaf_collapse_buttons(self, bool show_leaf_collapse_buttons)
{
	self.show_leaf_collapse_buttons_ = show_leaf_collapse_buttons;
	return self;
}

<*
 C3 extension (not in egui_dock): pointer pass-through for overlays.

 When `true`:
 - a main surface without tabs (an empty tree, or a root leaf with no tabs, e.g. after every tab was undocked) paints
   nothing, allocates nothing and senses nothing; dropping a dragged tab on it still docks the tab there;
 - a main surface with tabs is shown in its own `egui::Area` (`Order.PANEL_RESIZE_LINE`: above the background,
   below every window) covering exactly the dock, so egui claims the pointer over the docked tab bars, tab bodies and
   separators (in this port the background layer never claims it);
 - `show(ctx, viewer)` uses a plain background `Ui` over `Context.available_rect` instead of a `CentralPanel`: no
   frame is painted and the space is not counted as used by panels.
 So `Context.wants_pointer_input()`, `is_pointer_over_area()`, `egui_wants_pointer_input()` and
 `is_pointer_over_egui()` are `false` over empty dock space and the clicks reach whatever is drawn below egui (e.g. a
 game), and `true` over tabs, tab bodies and floating windows. Use it with `show(ctx, ..)`, not inside a
 `CentralPanel` (which counts its whole rect as used). For see-through tab bodies set `TabBodyStyle.bg_fill` to
 `TRANSPARENT` (`style.tab.tab_body.bg_fill`) or return `false` from `TabViewer.clear_background`.
 By default it's `false`.
*>
fn DockArea DockArea.pointer_pass_through(self, bool pointer_pass_through)
{
	self.pointer_pass_through_ = pointer_pass_through;
	return self;
}

<*
 C3 extension (not in egui_dock): a pass-through central node for overlays, like Dear ImGui's
 `DockSpaceOverViewport` with `ImGuiDockNodeFlags_PassthruCentralNode`.

 When `true` it implies `pointer_pass_through(true)`, and if the main surface has a central node (see
 `DockState.enable_central_node`):
 - the central node paints nothing and senses nothing, so `Context.wants_pointer_input()`, `is_pointer_over_area()`,
   `egui_wants_pointer_input()` and `is_pointer_over_egui()` stay `false` over it and the game behind egui gets the
   clicks, however many tabs are docked around it. Its `LeafNode.rect` / `viewport` is the area it covers;
 - every other leaf, every separator and every separator junction of the main surface is shown in its own
   `egui::Area` (`Order.PANEL_RESIZE_LINE`, as with `pointer_pass_through`) covering just that part, so egui claims
   the pointer over the docked tab bars, tab bodies and separators and nowhere else;
 - dropping a dragged tab on an edge of the central node splits it (the new leaf takes `CENTRAL_SPLIT_FRACTION` of
   it); its middle shows no drop target and takes no tabs (dropping there makes a floating window when the tab is
   allowed in windows, else nothing).
 A main surface without a central node is shown as with `pointer_pass_through(true)`. Without this flag the central
 node is shown as an empty leaf (it still takes no tabs). Use it with `show(ctx, ..)`.
 By default it's `false`.
*>
fn DockArea DockArea.central_pass_through(self, bool central_pass_through)
{
	self.central_pass_through_ = central_pass_through;
	return self;
}

<*
 C3 extension (not in egui_dock): dock floating windows by dragging them, as in Dear ImGui.

 When `true`, moving a floating window (by the empty part of its tab bar, its frame, or any other part of it that
 moves the window rather than a widget) shows the same drop targets as dragging a tab: the leaves and tab bars of the
 main surface and of the other windows, and the edge buttons of the central node. The window keeps following the
 pointer. Releasing over a drop target docks the window's leaf there, with all its tabs, in order, keeping its active
 tab (see `DockState.move_leaf`): as a new split on an edge or split button, or merged into the tab bar of the target
 on a tab bar, a tab title or a centre button; the emptied window is removed. Releasing anywhere else just leaves the
 window where it was moved to. A window is never a drop target for itself, no drop makes a new window, and the
 central node keeps refusing centre drops.

 A window split into several leaves docks only the leaf that was grabbed (the one under the point where the drag
 started, else its focused leaf); the rest stays in the window. Dragging a tab title still moves just that tab.
 On by default (as in Dear ImGui); `false` restores egui_dock's behaviour, where moving a window only moves it.
*>
fn DockArea DockArea.window_drag_docks(self, bool window_drag_docks)
{
	self.window_drag_docks_ = window_drag_docks;
	return self;
}

<*
 C3 extension (not in egui_dock): can the floating windows be moved by dragging them? When `false`, every floating
 window surface is an `egui::Window` with `movable(false)`: it stays where it is (it can still be resized if
 resizable). Together with `draggable_tabs(false)` and `window_drag_docks(false)` this locks the whole layout.
 By default it's `true`.
*>
fn DockArea DockArea.windows_movable(self, bool windows_movable)
{
	self.windows_movable_ = windows_movable;
	return self;
}

<*
 C3 extension (not in egui_dock): Dear ImGui-style multi-viewport floating windows.

 It takes effect when the Context can show native immediate viewports: an immediate viewport renderer is set
 (`Context.set_immediate_viewport_renderer`) and `Context.embed_viewports()` is `false`. Otherwise (and when
 `false`) the floating windows stay `egui::Window`s constrained to `window_bounds`, as in egui_dock.

 When on:
 - the floating windows are not constrained to `window_bounds`. A window that is moved so that it extends past the
   bounds (or a new window that starts outside them, e.g. a tab dropped outside the root viewport) leaves the root
   viewport: from the next frame on it is shown with `Context.show_viewport_immediate` in a viewport of its own
   (`WindowState.viewport_id()`, stable for the life of the window), created undecorated
   (`with_decorations(false)`, `with_transparent(true)`) at the window's desktop position and outer size
   (`WindowState.desktop_rect()`), and drawn filling that viewport: the window frame (without its shadow) and the
   window's leaves, as in the `egui::Window`. A move that leaves the root carries on: the root viewport's pointer keeps
   moving the native window until the button is released;
 - a native window is moved by dragging it (where an embedded window would move) and resized from its edges and
   corners; both send `ViewportCommand.OuterPosition` / `InnerSize` to its viewport (minimizing it sends the new
   height). Closing its OS window (`ViewportInfo.close_requested`) closes the window like its close button;
 - a native window released fully inside the root viewport (`window_bounds`) is embedded again as an
   `egui::Window` at the matching position and size;
 - dragging a native window (with `window_drag_docks`) or one of its tabs over the root viewport shows the drop
   targets of the root viewport's surfaces and docks there: pointer positions are moved between viewports with
   their `ViewportInfo.inner_rect` (`outer_rect` if there is none; a native window without either is taken to be
   where it was asked to be). A tab dropped outside the root viewport becomes a new window there, which goes native.
 - the native windows are no drop targets themselves (nothing docks into them, and their tabs are not reordered by
   dragging), and the dock's other windows are only shown in the root viewport.
 `DockState.to_text` saves whether a window is native and its desktop rect.
 By default it's `false`.
*>
fn DockArea DockArea.windows_leave_bounds(self, bool windows_leave_bounds)
{
	self.windows_leave_bounds_ = windows_leave_bounds;
	return self;
}

<* Is the overlay mode on (`pointer_pass_through`, or `central_pass_through` which implies it)? *>
fn bool DockArea.passes_pointer_through(&self) => self.pointer_pass_through_ || self.central_pass_through_;

<* Rust: `Debug for DockArea`. *>
fn sz? DockArea.to_format(&self, Formatter* f) @dynamic => f.print("DockArea { .. }");

module egui_dock::dock_area <Tab>;
import egui_dock, egui, egui_dock::dock_state;

<* Creates a new `DockArea` from the provided `DockState`. *>
fn DockArea{Tab} new(DockState{Tab}* tree)
{
	return {
		.id_ = egui::id::unique("egui_dock::DockArea"),
		.dock_state = tree,
		.has_style = false,
		.show_add_popup_ = false,
		.show_add_buttons_ = false,
		.show_close_buttons_ = true,
		.tab_context_menus_ = true,
		.draggable_tabs_ = true,
		.draggable_separator_junctions_ = true,
		.hidable_tab_bars_ = false,
		.show_tab_name_on_hover_ = false,
		.allowed_splits_ = egui_dock::AllowedSplits.ALL,
		.has_window_bounds = false,
		.show_window_close_buttons_ = true,
		.show_window_collapse_buttons_ = true,
		.show_leaf_close_all_buttons_ = true,
		.show_leaf_collapse_buttons_ = true,
		.show_secondary_button_hint_ = true,
		.secondary_button_modifiers_ = egui::modifiers::SHIFT,
		.secondary_button_on_modifier_ = true,
		.secondary_button_context_menu_ = true,
		.window_drag_docks_ = true,   // C3 extension, on by default like Dear ImGui
		.windows_movable_ = true,     // C3 extension
	};
}
