<*
 State that is reset at the start of each pass (egui/src/pass_state.rs). The Context keeps its widget rects,
 hit-test results and tooltip bookkeeping in its own fields; `PassState` holds the rest (`Context.pass_state_`).
 `ScrollTarget` is in containers/scroll_area.c3 (per axis, as `Ui.scroll_to_rect` needs it). `AccessKitPassState` is in
 accesskit.c3.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* Tooltip bookkeeping of a pass. Rust: `egui::pass_state::TooltipPassState`. *>
struct TooltipPassState
{
	HashMap{Id, PerWidgetTooltipState} widget_tooltips; // tooltips shown this pass, by the widget they belong to
}

<* Forget all tooltips. Rust: `TooltipPassState::clear`. *>
fn void TooltipPassState.clear(&self)
{
	if (self.widget_tooltips.is_initialized()) self.widget_tooltips.clear();
}

<* The tooltips of one widget. Rust: `egui::pass_state::PerWidgetTooltipState`. *>
struct PerWidgetTooltipState
{
	<* Bounding rectangle for all widget and all previous tooltips. *>
	Rect bounding_rect;
	<* How many tooltips have been shown for this widget this frame? *>
	usz tooltip_count;
}

<* Per-layer state of a pass. Rust: `egui::pass_state::PerLayerState`. *>
struct PerLayerState
{
	<*
	 Is there any open popup (menus, combo-boxes, etc) on this layer (allocated with the pass allocator)?

	 Does NOT include tooltips.
	*>
	IdSet open_popups;
	bool has_widget_with_tooltip; // is `widget_with_tooltip` set
	<*
	 Which widget is showing a tooltip (if any)?

	 Only one widget per layer may show a tooltip.
	 But if a tooltip contains a tooltip, you can show a tooltip on top of a tooltip.
	*>
	Id widget_with_tooltip;
}

<* Information about the widget under the pointer, painted by `style.debug.debug_on_hover`. Rust: `egui::pass_state::DebugRect`. *>
struct DebugRect
{
	Rect rect;         // the widget's rect
	String callstack;  // where the widget was created (empty: unknown; this port has no call stacks)
	bool is_clicking;  // the pointer button is down (the callstack is copied)
}

<* Paint the rect with its size and the call stack. Rust: `DebugRect::paint`. *>
fn void DebugRect.paint(self, Painter* painter)
{
	Context* ctx = painter.ctx;
	Rect rect = self.rect;
	Color32 text_color = ctx.style.visuals.dark_mode ? color32::WHITE : color32::BLACK;
	FontId font = font_id::monospace(12.0f);
	painter.text(rect.left_center() - (Vec2){ 2.0f, 0.0f }, emath::RIGHT_CENTER, string::tformat("H: %.1f", rect.height()), font, text_color);
	painter.text(rect.center_top(), emath::CENTER_BOTTOM, string::tformat("W: %.1f", rect.width()), font, text_color);
	Color32 fg = self.is_clicking ? color32::WHITE : color32::LIGHT_BLUE;
	painter.rect(rect, corner_radius::ZERO, color32::BLUE.gamma_multiply(0.5f), { 1.0f, fg }, OUTSIDE);
	if (self.callstack.len == 0) return;
	Galley* galley = painter.layout_no_wrap(string::tformat("%s\n\n(click to copy)", self.callstack), font, color32::WHITE);
	Rect content_rect = ctx.content_rect();
	Vec2 size = galley.size();
	float y = size.y <= rect.min.y ? rect.min.y - size.y - 16.0f : rect.max.y;
	y = math::max(math::min(y, content_rect.max.y - size.y), 0.0f);
	float x = math::max(math::min(rect.min.x, content_rect.max.x - size.x), 0.0f);
	Color32 bg = color32::from_black_alpha(180);
	painter.rect(rect::from_min_size({ x, y }, size), corner_radius::ZERO, bg, { 1.0f, self.is_clicking ? color32::WHITE : bg }, MIDDLE);
	painter.galley({ x, y }, galley, color32::WHITE);
	if (self.is_clicking) ctx.copy_text(self.callstack);
}

<*
 State that is collected during a pass, then saved for the next pass,
 and then cleared (the rest of the per-pass state). Rust: `egui::pass_state::PassState`.

 (NOTE: we usually run only one pass per frame).

 One per viewport.
*>
struct PassState
{
	HashMap{Id, Rect} used_ids; // ids used this pass, with their rects (see `Context.check_for_id_clash`)
	HashMap{LayerId, PerLayerState} layers; // per-layer state
	TooltipPassState tooltips; // tooltips shown this pass
	bool has_root_ui_available_rect; // is `root_ui_available_rect` set
	<*
	 What the root Ui had available at the end of the previous pass.

	 Only set if `Context.run_ui` or `Context.root_ui` has been called.
	*>
	Rect root_ui_available_rect;
	bool has_root_ui_min_rect; // is `root_ui_min_rect` set
	<*
	 What the root Ui had used at the end of the previous pass.

	 Only set if `Context.run_ui` or `Context.root_ui` has been called.
	*>
	Rect root_ui_min_rect;
	bool has_debug_rect; // is `debug_rect` set
	DebugRect debug_rect; // painted at the end of the pass (see `style.debug.debug_on_hover`)
	List{Rect} widget_id_change_warning_exclusions; // see `Context.allow_widget_id_changes_in`
	<* The embedded views on screen this pass, in the order they were added (see `EmbeddedView.show_in`). *>
	List{EmbeddedViewShown} embedded_views;
	bool has_accesskit_state; // is `accesskit_state` set: AccessKit is enabled (Rust: `Option<AccessKitPassState>`)
	AccessKitPassState accesskit_state; // the accessibility tree under construction (see `Context.accesskit_node_builder`)
}

<* Reset for a new pass; the maps are allocated with `allocator` (the pass allocator). Rust: `PassState::begin_pass`. *>
fn void PassState.begin_pass(&self, Allocator allocator)
{
	*self = {};
	self.used_ids.init(allocator);
	self.layers.init(allocator);
	self.tooltips.widget_tooltips.init(allocator);
	self.widget_id_change_warning_exclusions.init(allocator);
	self.embedded_views.init(allocator);
}

<* The state of a layer, created on first use. *>
fn PerLayerState* PassState.layer(&self, LayerId layer_id)
{
	if (try s = self.layers.get_ref(layer_id)) return s;
	PerLayerState s;
	s.open_popups.init(self.layers.allocator);
	self.layers.set(layer_id, s);
	return self.layers.get_ref(layer_id)!!;
}
