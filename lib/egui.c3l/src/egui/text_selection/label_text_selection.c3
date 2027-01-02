<*
 Text selection in labels (egui/src/text_selection/label_text_selection.rs).

 A selection can span several labels: drag across them, double-click (word), triple-click (line) or shift-click
 to extend, and Copy / Cut copies the selected text of all labels, joined in layout order. The state is the
 `LabelSelectionState` plugin of the Context (registered by `Context.init`, as in Rust's `Context::default`).
 Each label also gets its AccessKit text runs (`update_accesskit_for_text_widget`).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse;

<* Turn on to help debug this *>
const bool LABEL_SELECTION_DEBUG @private = false; // Don't merge `true`!

<* One end of a text selection, inside any widget. Rust: the crate-private `WidgetTextCursor`. *>
struct WidgetTextCursor
{
	Id widget_id;
	CCursor ccursor;
	<* Last known screen position *>
	Pos2 pos;
}

<* The center of the cursor rectangle of `ccursor`, in galley coordinates. *>
fn Pos2 pos_in_galley(Galley* galley, CCursor ccursor) => galley.pos_from_cursor(ccursor).center();

<*
 A label selection that started with a double- or triple-click,
 remembered so that dragging and shift-clicking extend it by whole words or lines,
 while keeping the originally clicked word or line selected.

 Both ends of the anchor word/line are always in the same widget,
 but the drag may extend the selection into other widgets.
 Rust: the crate-private `GranularDrag`.
*>
struct GranularDrag
{
	<* The unit of the current gesture (e.g. a shift-click extends by characters). *>
	SelectGranularity granularity;
	<* Start of the word/line that was initially clicked. *>
	WidgetTextCursor anchor_min;
	<* End of the word/line that was initially clicked. *>
	WidgetTextCursor anchor_max;
}

<* The current label selection. Rust: the crate-private `CurrentSelection`. *>
struct CurrentSelection
{
	<*
	 The selection is in this layer.

	 This is to constrain a selection to a single Window.
	*>
	LayerId layer_id;
	<*
	 When selecting with a mouse, this is where the mouse was released.
	 When moving with e.g. shift+arrows, this is what moves.
	 Note that the two ends can come in any order, and also be equal (no selection).
	*>
	WidgetTextCursor primary;
	<*
	 When selecting with a mouse, this is where the mouse was first pressed.
	 This part of the cursor does not move when shift is down.
	*>
	WidgetTextCursor secondary;
}

<* A painted selection of this pass: the text shape and the selection rectangles added to its galley rows. *>
struct PaintedSelection
{
	ShapeIdx shape_idx;
	List{RowVertexIndices} row_selections; // frame allocated
}

<*
 Handles text selection in labels (NOT in `TextEdit`s). Rust: `egui::text_selection::LabelSelectionState`.

 Each viewport has its own state, because viewports are rendered in separate passes.
 It is a `Plugin` of the Context; get it with `ctx.plugin(LabelSelectionState)` or `label_selection_state::load`.
*>
struct LabelSelectionState (Plugin)
{
	HashMap{ViewportId, ViewportLabelSelectionState} states;
	Allocator allocator; // owns the map (set to the Context's allocator by `load`; null: `mem`)
}

<* Text selection state for all labels in one viewport. Rust: the crate-private `ViewportLabelSelectionState`. *>
struct ViewportLabelSelectionState
{
	<* Is `selection` set (Rust: `Option`)? *>
	bool has_selection_;
	<* The current selection, if any. *>
	CurrentSelection selection;

	Rect selection_bbox_last_frame;
	Rect selection_bbox_this_frame;

	<* Any label hovered this frame? *>
	bool any_hovered;

	<* Are we in drag-to-select state? *>
	bool is_dragging;

	<* Is `granular_drag` set? *>
	bool has_granular_drag;
	<*
	 Set if the current selection started with a double- or triple-click,
	 so that dragging extends the selection by whole words or lines.
	*>
	GranularDrag granular_drag;

	<* Have we reached the widget containing the primary selection? *>
	bool has_reached_primary;

	<* Have we reached the widget containing the secondary selection? *>
	bool has_reached_secondary;

	<* Accumulated text to copy (frame allocated; reset at the start of each pass). *>
	DString text_to_copy;
	<* Is `last_copied_galley_rect` set? *>
	bool has_last_copied_galley_rect;
	Rect last_copied_galley_rect;

	<* Has the selection changed since it was last reported with `OutputCommand` `TEXT_SELECTION_SETTLED`? *>
	bool selection_is_dirty;

	<* Should we report the selection with `OutputCommand` `TEXT_SELECTION_SETTLED` at the end of this pass? *>
	bool report_selection;

	<*
	 Painted selections this frame (frame allocated).

	 Kept so we can undo a bad selection visualization if we don't see both ends of the selection this frame.
	*>
	List{PaintedSelection} painted_selections;
}

// ---------------------------------------------------------------------------
// Plugin

<* Rust: `Plugin::debug_name`. *>
fn String LabelSelectionState.debug_name(&self) @dynamic => "LabelSelectionState";

<* Rust: `Plugin::on_begin_pass`. *>
fn void LabelSelectionState.on_begin_pass(&self, Ui* ui) @dynamic
{
	self.entry(ui.ctx.viewport_id()).on_begin_pass(ui);
}

<* Rust: `Plugin::on_end_pass`. *>
fn void LabelSelectionState.on_end_pass(&self, Ui* ui) @dynamic
{
	ViewportId viewport_id = ui.ctx.viewport_id();
	ViewportLabelSelectionState* state = self.entry(viewport_id);
	state.on_end_pass(ui);
	if (!state.is_active()) self.states.remove(viewport_id);
}

<* Free the per-viewport states. *>
fn void LabelSelectionState.free(&self)
{
	if (self.states.is_initialized()) self.states.free();
}

<* The state of `viewport_id`, created if missing. Rust: `states.entry(viewport_id).or_default()`. *>
fn ViewportLabelSelectionState* LabelSelectionState.entry(&self, ViewportId viewport_id)
{
	if (!self.states.is_initialized()) self.states.init(self.allocator ?: mem);
	if (try state = self.states.get_ref(viewport_id)) return state;
	self.states.set(viewport_id, viewport_label_selection_state::default_());
	return self.states.get_ref(viewport_id)!!;
}

// ---------------------------------------------------------------------------
// Public API

<* Is there a label text selection in any viewport? Rust: `LabelSelectionState::has_selection`. *>
fn bool LabelSelectionState.has_selection(&self)
{
	if (!self.states.is_initialized()) return false;
	bool found;
	self.states.@each(; ViewportId id, ViewportLabelSelectionState state) { if (state.has_selection()) found = true; };
	return found;
}

<* Clear all label text selections in all viewports. Rust: `LabelSelectionState::clear_selection`. *>
fn void LabelSelectionState.clear_selection(&self)
{
	if (self.states.is_initialized()) self.states.clear();
}

<* Is any selectable label hovered this pass (in viewport `viewport_id`)? Port extension: Rust keeps this private. *>
fn bool LabelSelectionState.any_hovered(&self, ViewportId viewport_id = viewport_id::ROOT)
{
	if (!self.states.is_initialized()) return false;
	if (try state = self.states.get_ref(viewport_id)) return state.any_hovered;
	return false;
}

<* Is a drag-to-select in progress (in viewport `viewport_id`)? Port extension: Rust keeps this private. *>
fn bool LabelSelectionState.is_dragging(&self, ViewportId viewport_id = viewport_id::ROOT)
{
	if (!self.states.is_initialized()) return false;
	if (try state = self.states.get_ref(viewport_id)) return state.is_dragging;
	return false;
}

// ---------------------------------------------------------------------------
// ViewportLabelSelectionState

fn void ViewportLabelSelectionState.on_begin_pass(&self, Ui* ui)
{
	InputState* input = ui.input();
	if (input.pointer.any_pressed() && !input.modifiers.shift)
	{
		// Maybe a new selection is about to begin, but the old one is over:
		// state.selection = None; // TODO(emilk): this makes sense, but doesn't work as expected.
	}

	if (input.pointer.any_pressed())
	{
		if (input.modifiers.shift && self.has_selection_)
		{
			// A shift-click extends the current selection, keeping any double- or
			// triple-clicked word/line selected, but now by the granularity of this press:
			if (self.has_granular_drag) self.granular_drag.granularity = select_granularity_of_press(ui);
		}
		else
		{
			// Any other new press ends the previous word/line selection.
			// If this press is a double- or triple-click on a label,
			// `on_label` will set this again later this pass:
			self.has_granular_drag = false;
		}
	}

	self.selection_bbox_last_frame = self.selection_bbox_this_frame;
	self.selection_bbox_this_frame = rect::NOTHING;

	self.any_hovered = false;
	self.has_reached_primary = false;
	self.has_reached_secondary = false;
	self.text_to_copy = {}; // the previous one was frame allocated
	self.has_last_copied_galley_rect = false;
	self.painted_selections = {}; // the previous one was frame allocated
	self.report_selection = self.selection_is_dirty && !input.pointer.any_down();
}

fn void ViewportLabelSelectionState.on_end_pass(&self, Ui* ui)
{
	if (self.is_dragging) ui.ctx.set_cursor_icon(TEXT);

	if (!self.has_reached_primary || !self.has_reached_secondary)
	{
		// We didn't see both cursors this frame,
		// maybe because they are outside the visible area (scrolling),
		// or one disappeared. In either case we will have horrible glitches, so let's just deselect.

		bool had_selection = self.has_selection_;
		self.has_selection_ = false;
		if (had_selection)
		{
			// This was the first frame of glitch, so hide the
			// glitching by removing all painted selections:
			ClippedShapeList* list = ui.ctx.layer_shapes(self.selection.layer_id);
			foreach (&painted : self.painted_selections)
			{
				if ((sz)painted.shape_idx >= list.len()) continue;
				Shape* shape = &(*list)[(sz)painted.shape_idx].shape;
				if (shape.kind != TEXT || !shape.text.galley) continue;
				Galley* galley = shape.text.galley;
				foreach (row_selection : painted.row_selections)
				{
					if (row_selection.row >= galley.rows.len()) continue;
					Mesh* mesh = &galley.rows[row_selection.row].visuals.mesh;
					foreach (vertex_index : row_selection.vertex_indices)
					{
						if ((sz)vertex_index < mesh.vertices.len()) mesh.vertices[(sz)vertex_index].color = color32::TRANSPARENT;
					}
				}
			}
			self.painted_selections = {};
		}
	}

	InputState* input = ui.input();
	bool pressed_escape = input.key_pressed(ESCAPE);
	bool clicked_something_else = input.pointer.any_pressed() && !self.any_hovered;
	bool delected_everything = pressed_escape || clicked_something_else;

	if (delected_everything) self.has_selection_ = false;

	if (input.pointer.any_released()) self.is_dragging = false;

	String text_to_copy = self.text_to_copy.str_view();
	self.text_to_copy = {};
	if (self.report_selection)
	{
		self.selection_is_dirty = false;
		if (text_to_copy.len > 0) ui.ctx.send_cmd(output_command::text_selection_settled(text_to_copy));
	}
	if (text_to_copy.len > 0 && got_copy_event(ui.ctx)) ui.ctx.copy_text(text_to_copy);
}

fn bool ViewportLabelSelectionState.is_active(&self) => self.has_selection_ || self.is_dragging;

fn bool ViewportLabelSelectionState.has_selection(&self) => self.has_selection_;

<* Append (or prepend) the selected text of a galley to `text_to_copy`, joining with newlines or spaces. *>
fn void ViewportLabelSelectionState.copy_text(&self, Allocator allocator, Rect new_galley_rect, Galley* galley, CCursorRange* cursor_range)
{
	String new_text = selected_text(galley, cursor_range);
	if (new_text.len == 0) return;

	if (self.text_to_copy.len() == 0 || !self.has_last_copied_galley_rect)
	{
		self.text_to_copy = {};
		self.text_to_copy.init(allocator);
		self.text_to_copy.append_string(new_text);
		self.last_copied_galley_rect = new_galley_rect;
		self.has_last_copied_galley_rect = true;
		return;
	}

	Rect last_copied_galley_rect = self.last_copied_galley_rect;

	// We need to append or prepend the new text to the already copied text.
	// We need to do so intelligently.

	if (last_copied_galley_rect.bottom() <= new_galley_rect.top())
	{
		self.text_to_copy.append_char('\n');
		float vertical_distance = new_galley_rect.top() - last_copied_galley_rect.bottom();
		if (estimate_row_height(galley) * 0.5f < vertical_distance) self.text_to_copy.append_char('\n');
	}
	else
	{
		bool existing_ends_with_space = egui::is_whitespace_char(last_char(self.text_to_copy.str_view()));
		uint first = first_char(new_text);
		bool new_text_starts_with_space_or_punctuation = egui::is_whitespace_char(first) || is_ascii_punctuation(first);
		if (!existing_ends_with_space && !new_text_starts_with_space_or_punctuation) self.text_to_copy.append_char(' ');
	}

	self.text_to_copy.append_string(new_text);
	self.last_copied_galley_rect = new_galley_rect;
}

<* The selection within the label `response` with the given galley, from the selection across labels. *>
fn TextCursorState ViewportLabelSelectionState.cursor_for(&self, Ui* ui, Response* response, TSTransform global_from_galley, Galley* galley)
{
	if (!self.has_selection_)
	{
		// Nothing selected.
		return text_cursor_state::default_();
	}
	CurrentSelection* selection = &self.selection;

	if (!selection.layer_id.eq(response.layer_id))
	{
		// Selection is in another layer
		return text_cursor_state::default_();
	}

	TSTransform galley_from_global = global_from_galley.inverse();

	bool multi_widget_text_select = ui.style.interaction.multi_widget_text_select;

	bool may_select_widget = multi_widget_text_select || selection.primary.widget_id == response.id;

	if (self.is_dragging && may_select_widget)
	{
		if (try pointer_pos = ui.ctx.pointer_interact_pos())
		{
			Rect galley_rect = global_from_galley * rect::from_min_size({ 0, 0 }, galley.size());
			galley_rect = galley_rect.intersect(ui.clip_rect());

			bool is_in_same_column = galley_rect.x_range().intersects(self.selection_bbox_last_frame.x_range());

			bool has_reached_primary = self.has_reached_primary || response.id == selection.primary.widget_id;
			bool has_reached_secondary = self.has_reached_secondary || response.id == selection.secondary.widget_id;

			bool has_new_primary = true;
			CCursor new_primary;
			if (response.contains_pointer())
			{
				// Dragging into this widget - easy case:
				CCursor cursor_at_pointer = galley.cursor_from_pos((galley_from_global * pointer_pos).to_vec2());

				if (self.has_granular_drag)
				{
					GranularDrag* granular = &self.granular_drag;
					// The selection started with a double- or triple-click,
					// so extend it by whole words or lines:
					if (response.id == granular.anchor_min.widget_id)
					{
						// We are in the same widget as the anchor word/line:
						CCursorRange anchor = ccursor_range::two(granular.anchor_min.ccursor, granular.anchor_max.ccursor);
						CCursorRange range = text_selection::extend_granular_select(granular.granularity, anchor, galley.text(), cursor_at_pointer);
						selection.secondary = widget_text_cursor::new(response.id, range.secondary, global_from_galley, galley);
						new_primary = range.primary;
					}
					else
					{
						// The drag has left the anchor's widget.
						// Are we before or after the anchor? Decide by screen position:
						bool after_anchor = granular.anchor_max.pos.y < pointer_pos.y
							|| (granular.anchor_min.pos.y <= pointer_pos.y && granular.anchor_max.pos.x <= pointer_pos.x);

						CCursorRange unit = text_selection::select_unit_at(granular.granularity, galley.text(), cursor_at_pointer);
						CCursor[2] sorted = unit.sorted_cursors();

						if (after_anchor)
						{
							selection.secondary = granular.anchor_min;
							new_primary = sorted[1];
						}
						else
						{
							selection.secondary = granular.anchor_max;
							new_primary = sorted[0];
						}
					}
				}
				else
				{
					new_primary = cursor_at_pointer;
				}
			}
			else if (is_in_same_column
				&& !self.has_reached_primary
				&& selection.primary.pos.y <= selection.secondary.pos.y
				&& pointer_pos.y <= galley_rect.top()
				&& galley_rect.top() <= selection.secondary.pos.y)
			{
				// The user is dragging the text selection upwards, above the first selected widget (this one):
				if (LABEL_SELECTION_DEBUG) ui.ctx.debug_text(string::tformat("Upwards drag; include %s", response.id));
				new_primary = galley.begin();
			}
			else if (is_in_same_column
				&& has_reached_secondary
				&& has_reached_primary
				&& selection.secondary.pos.y <= selection.primary.pos.y
				&& selection.secondary.pos.y <= galley_rect.bottom()
				&& galley_rect.bottom() <= pointer_pos.y)
			{
				// The user is dragging the text selection downwards, below this widget.
				// We move the cursor to the end of this widget,
				// (and we may do the same for the next widget too).
				if (LABEL_SELECTION_DEBUG) ui.ctx.debug_text(string::tformat("Downwards drag; include %s", response.id));
				new_primary = galley.end();
			}
			else
			{
				has_new_primary = false;
			}

			if (has_new_primary)
			{
				selection.primary = widget_text_cursor::new(response.id, new_primary, global_from_galley, galley);

				// We don't want the latency of `drag_started`.
				bool drag_started = ui.input().pointer.any_pressed();
				if (drag_started)
				{
					if (selection.layer_id.eq(response.layer_id))
					{
						if (ui.input().modifiers.shift)
						{
							// A continuation of a previous selection.
						}
						else
						{
							// A new selection in the same layer.
							selection.secondary = selection.primary;
						}
					}
					else
					{
						// A new selection in a new layer.
						selection.layer_id = response.layer_id;
						selection.secondary = selection.primary;
					}
				}
			}
		}
	}

	bool has_primary = response.id == selection.primary.widget_id;
	bool has_secondary = response.id == selection.secondary.widget_id;

	if (has_primary) selection.primary.pos = global_from_galley * pos_in_galley(galley, selection.primary.ccursor);
	if (has_secondary) selection.secondary.pos = global_from_galley * pos_in_galley(galley, selection.secondary.ccursor);

	self.has_reached_primary |= has_primary;
	self.has_reached_secondary |= has_secondary;

	// The following code assumes we will encounter both ends of the cursor
	// at some point (but in any order).
	// If we don't (e.g. because one endpoint is outside the visible scroll areas),
	// we will have annoying failure cases.

	if (has_primary && has_secondary)
	{
		// This is the only selected label.
		return text_cursor_state::from_range({ selection.primary.ccursor, selection.secondary.ccursor });
	}
	if (has_primary)
	{
		// This labels contains only the primary cursor.
		// If secondary was before primary, select everything up to the cursor
		// (we assume normal left-to-right and top-down layout order here);
		// else select everything from the cursor onward:
		CCursor secondary = self.has_reached_secondary ? galley.begin() : galley.end();
		return text_cursor_state::from_range({ selection.primary.ccursor, secondary });
	}
	if (has_secondary)
	{
		// This labels contains only the secondary cursor.
		// If primary was before secondary, select everything up to the cursor
		// (we assume normal left-to-right and top-down layout order here);
		// else select everything from the cursor onward:
		CCursor primary = self.has_reached_primary ? galley.begin() : galley.end();
		return text_cursor_state::from_range({ primary, selection.secondary.ccursor });
	}

	// This widget has neither the primary or secondary cursor.
	bool is_in_middle = self.has_reached_primary != self.has_reached_secondary;
	if (is_in_middle)
	{
		if (LABEL_SELECTION_DEBUG)
		{
			ui.ctx.debug_text(string::tformat("widget in middle: %s, between %s and %s", response.id,
				selection.primary.widget_id, selection.secondary.widget_id));
		}
		// …but it is between the two selection endpoints, and so is fully selected.
		return text_cursor_state::from_range(ccursor_range::two(galley.begin(), galley.end()));
	}
	// Outside the selected range
	return text_cursor_state::default_();
}

<*
 Handle a selectable label: update the selection, collect the text to copy and paint the selection into the
 galley. `galley` is replaced by a frame-allocated copy when a selection is painted into it (Rust: `Arc::make_mut`).
 The painted selection rectangles are pushed to `new_vertex_indices`.
*>
fn void ViewportLabelSelectionState.on_label(&self, Ui* ui, Response* response, Pos2 galley_pos_in_layer, Galley** galley_ref, List{RowVertexIndices}* new_vertex_indices)
{
	Galley* galley = *galley_ref;
	Id widget_id = response.id;

	TSTransform global_from_layer = ui.ctx.layer_transform_to_global(ui.layer_id()) ?? emath::TS_IDENTITY;
	TSTransform layer_from_galley = ts_transform::from_translation(galley_pos_in_layer.to_vec2());
	TSTransform galley_from_layer = layer_from_galley.inverse();
	TSTransform layer_from_global = global_from_layer.inverse();
	TSTransform galley_from_global = galley_from_layer * layer_from_global;
	TSTransform global_from_galley = global_from_layer * layer_from_galley;

	if (response.hovered()) ui.ctx.set_cursor_icon(TEXT);

	self.any_hovered |= response.hovered();
	self.is_dragging |= response.is_pointer_button_down_on(); // we don't want the initial latency of drag vs click decision

	bool had_old_selection = self.has_selection_;
	CurrentSelection old_selection = self.selection;

	TextCursorState cursor_state = self.cursor_for(ui, response, global_from_galley, galley);

	CCursorRange? old_range = cursor_state.range(galley);

	if (try pointer_pos = ui.ctx.pointer_interact_pos())
	{
		if (response.contains_pointer())
		{
			CCursor cursor_at_pointer = galley.cursor_from_pos((galley_from_global * pointer_pos).to_vec2());

			// This is where we handle start-of-drag and double-click-to-select.
			// Actual drag-to-select happens elsewhere.
			bool dragged = false;
			bool shift = ui.input().modifiers.shift;

			if (shift && self.has_granular_drag && self.granular_drag.anchor_min.widget_id == response.id)
			{
				// A shift-click in the widget with the double- or triple-clicked word/line,
				// which should stay selected:
				GranularDrag* granular = &self.granular_drag;
				cursor_state.has_granular_drag = true;
				cursor_state.granular_drag = {
					.granularity = granular.granularity,
					.anchor = ccursor_range::two(granular.anchor_min.ccursor, granular.anchor_max.ccursor),
				};
			}

			cursor_state.pointer_interaction(ui, response, cursor_at_pointer, galley, dragged);

			if (shift && self.has_granular_drag)
			{
				// A shift-click extending a double- or triple-click selection:
				// keep the original word/line as the anchor (see `on_begin_pass`).
				// If the anchor is in another widget, `cursor_for` has already
				// extended the selection relative to it.
			}
			else if (cursor_state.has_granular_drag)
			{
				// If this was a double- or triple-click, remember the clicked word/line
				// so that dragging extends the selection by that granularity:
				GranularDragSelect granular = cursor_state.granular_drag;
				WidgetTextCursor anchor_min;
				WidgetTextCursor anchor_max;
				if (self.has_selection_ && shift && self.selection.secondary.widget_id != response.id)
				{
					// A shift-double-click extending a selection that is anchored in another widget.
					// `cursor_state` only sees the edge of this widget, so use the real anchor:
					anchor_min = self.selection.secondary;
					anchor_max = self.selection.secondary;
				}
				else
				{
					CCursor[2] sorted = granular.anchor.sorted_cursors();
					anchor_min = widget_text_cursor::new(response.id, sorted[0], global_from_galley, galley);
					anchor_max = widget_text_cursor::new(response.id, sorted[1], global_from_galley, galley);
				}
				self.granular_drag = { granular.granularity, anchor_min, anchor_max };
				self.has_granular_drag = true;
			}
		}
	}

	if (try range = cursor_state.range(galley))
	{
		CCursorRange cursor_range = range;
		Rect galley_rect = global_from_galley * rect::from_min_size({ 0, 0 }, galley.size());
		self.selection_bbox_this_frame = self.selection_bbox_this_frame.union_(galley_rect);

		if (self.has_selection_ && self.selection.primary.widget_id == response.id
			&& process_selection_key_events(ui.ctx, galley, response.id, &cursor_range))
		{
			// The keyboard changed the selection, so forget any double- or triple-clicked word/line:
			self.has_granular_drag = false;
		}

		if (got_copy_event(ui.ctx) || self.report_selection)
		{
			self.copy_text(ui.ctx.frame_alloc, galley_rect, galley, &cursor_range);
		}

		cursor_state.set_char_range(&cursor_range);
	}

	// Look for changes due to keyboard and/or mouse interaction:
	CCursorRange? new_range = cursor_state.range(galley);
	bool selection_changed = !optional_range_eq(@ok(old_range), old_range ?? {}, @ok(new_range), new_range ?? {});
	self.selection_is_dirty |= selection_changed;

	if (selection_changed)
	{
		if (try range = new_range)
		{
			// --------------
			// Store results:

			if (self.has_selection_)
			{
				bool primary_changed = true;
				bool secondary_changed = true;
				if (try old = old_range)
				{
					primary_changed = range.primary != old.primary;
					secondary_changed = range.secondary != old.secondary;
				}

				self.selection.layer_id = response.layer_id;

				bool multi_widget_text_select = ui.style.interaction.multi_widget_text_select;
				if (primary_changed || !multi_widget_text_select)
				{
					self.selection.primary = widget_text_cursor::new(widget_id, range.primary, global_from_galley, galley);
					self.has_reached_primary = true;
				}
				if (secondary_changed || !multi_widget_text_select)
				{
					self.selection.secondary = widget_text_cursor::new(widget_id, range.secondary, global_from_galley, galley);
					self.has_reached_secondary = true;
				}
			}
			else
			{
				// Start of a new selection
				self.selection = {
					.layer_id = response.layer_id,
					.primary = widget_text_cursor::new(widget_id, range.primary, global_from_galley, galley),
					.secondary = widget_text_cursor::new(widget_id, range.secondary, global_from_galley, galley),
				};
				self.has_selection_ = true;
				self.has_reached_primary = true;
				self.has_reached_secondary = true;
			}
		}
	}

	// Scroll containing ScrollArea on cursor change:
	if (try range = new_range)
	{
		if (self.has_selection_)
		{
			WidgetTextCursor new_primary = self.selection.primary;
			bool primary_changed = !had_old_selection
				|| old_selection.primary.widget_id != new_primary.widget_id
				|| old_selection.primary.ccursor != new_primary.ccursor;
			if (primary_changed && new_primary.widget_id == widget_id)
			{
				bool is_fully_visible = ui.clip_rect().contains_rect(response.rect); // TODO(emilk): remove this HACK workaround for https://github.com/emilk/egui/issues/1531
				if (selection_changed && !is_fully_visible)
				{
					// Scroll to keep primary cursor in view:
					float row_height = estimate_row_height(galley);
					Rect primary_cursor_rect = global_from_galley * text_selection::cursor_rect(galley, &range.primary, row_height);
					ui.scroll_to_rect(primary_cursor_rect, null);
				}
			}
		}
	}

	CCursorRange? cursor_range = cursor_state.range(galley);
	if (try range = cursor_range)
	{
		if (!range.is_empty())
		{
			// Paint into a copy: the galley may be shared (e.g. a `WidgetText` galley of the user).
			galley = copy_galley_for_painting(ui.ctx.frame_alloc, galley);
			*galley_ref = galley;
			paint_text_selection(galley, ui.visuals(), &range, new_vertex_indices);
		}
		update_accesskit_for_text_widget(ui.ctx, response.id, &range, global_from_galley, galley);
	}
	else
	{
		update_accesskit_for_text_widget(ui.ctx, response.id, null, global_from_galley, galley);
	}
}

// ---------------------------------------------------------------------------
// Helpers

<* Was there a Copy or Cut event this pass? *>
fn bool got_copy_event(Context* ctx) @private
{
	foreach (&e : ctx.input().events)
	{
		if (e.kind == COPY || e.kind == CUT) return true;
	}
	return false;
}

<* Returns true if the cursor changed *>
fn bool process_selection_key_events(Context* ctx, Galley* galley, Id widget_id, CCursorRange* cursor_range) @private
{
	OperatingSystem os = ctx.os();
	bool changed = false;
	foreach (&event : ctx.input().events)
	{
		changed |= cursor_range.on_event(os, event, galley, widget_id);
	}
	return changed;
}

<* The selected text of a galley (all of it when everything or nothing is selected). *>
fn String selected_text(Galley* galley, CCursorRange* cursor_range) @private
{
	// This logic means we can select everything in an elided label (including the `…`)
	// and still copy the entire un-elided text!
	bool everything_is_selected = cursor_range.contains(ccursor_range::select_all(galley));

	bool copy_everything = cursor_range.is_empty() || everything_is_selected;

	if (copy_everything) return galley.text();
	return cursor_range.slice_str(galley.text());
}

fn float estimate_row_height(Galley* galley) @private
{
	if (galley.rows.len() > 0) return galley.rows[0].height();
	return galley.size().y;
}

<* Are both ranges unset, or both set and equal (Rust: `Option<CCursorRange> ==`)? *>
fn bool optional_range_eq(bool has_a, CCursorRange a, bool has_b, CCursorRange b) @private
{
	if (has_a != has_b) return false;
	return !has_a || (a.primary == b.primary && a.secondary == b.secondary);
}

<* The first unicode character of `s` (0 if empty). *>
fn uint first_char(String s) @private
{
	if (s.len == 0) return 0;
	sz len;
	return epaint::decode_utf8(s, 0, &len);
}

<* The last unicode character of `s` (0 if empty). *>
fn uint last_char(String s) @private
{
	if (s.len == 0) return 0;
	sz i = s.len - 1;
	while (i > 0 && (s[i] & 0xC0) == 0x80) i--;
	sz len;
	return epaint::decode_utf8(s, i, &len);
}

<* Rust: `char::is_ascii_punctuation`. *>
fn bool is_ascii_punctuation(uint c) @private
	=> (c >= '!' && c <= '/') || (c >= ':' && c <= '@') || (c >= '[' && c <= '`') || (c >= '{' && c <= '~');

<* A copy of `galley` whose row meshes can be changed without touching the original (Rust: `Arc::make_mut`). *>
fn Galley* copy_galley_for_painting(Allocator allocator, Galley* galley) @private
{
	Galley* copy = alloc::new(allocator, Galley);
	*copy = *galley;
	copy.rows = {};
	copy.rows.init(allocator, galley.rows.len());
	foreach (row : galley.rows)
	{
		PlacedRow r = row;
		r.visuals.mesh.vertices = {};
		r.visuals.mesh.vertices.init_with_array(allocator, row.visuals.mesh.vertices.array_view());
		r.visuals.mesh.indices = {};
		r.visuals.mesh.indices.init(allocator, row.visuals.mesh.indices.len() + 6);
		r.visuals.mesh.indices.push_all(row.visuals.mesh.indices.array_view());
		copy.rows.push(r);
	}
	return copy;
}

// ---------------------------------------------------------------------------
// Constructors

module egui::widget_text_cursor;
import egui, emath, epaint;

<* One end of a selection in widget `widget_id`, at `ccursor` of `galley`. Rust: `WidgetTextCursor::new`. *>
fn WidgetTextCursor new(Id widget_id, CCursor ccursor, TSTransform global_from_galley, Galley* galley)
{
	Pos2 pos = global_from_galley * egui::pos_in_galley(galley, ccursor);
	return { widget_id, ccursor, pos };
}

module egui::viewport_label_selection_state;
import egui, emath;

<* Rust: `ViewportLabelSelectionState::default`. *>
fn ViewportLabelSelectionState default_()
	=> { .selection_bbox_last_frame = rect::NOTHING, .selection_bbox_this_frame = rect::NOTHING };

module egui::label_selection_state;
import egui, emath, ecolor, epaint, std::collections::list;

<* The label selection state of `ctx` (registering it if needed). Rust: `ctx.plugin::<LabelSelectionState>()`. *>
fn LabelSelectionState* load(Context* ctx)
{
	LabelSelectionState* state = ctx.plugin_or_default(LabelSelectionState);
	if (!state.allocator) state.allocator = ctx.allocator ?: mem;
	return state;
}

<* Register the plugin on `ctx`, if it is not already (`Context.init` does this). Rust: `ctx.add_plugin(LabelSelectionState::default())`. *>
fn void register(Context* ctx) => (void)load(ctx);

<*
 Handle text selection state for a label or similar widget.
 This also takes care of painting the galley. Rust: `LabelSelectionState::label_text_selection`.
*>
fn void label_text_selection(Ui* ui, Response* response, Pos2 galley_pos, Galley* galley, Color32 fallback_color, Stroke underline)
{
	LabelSelectionState* plugin = load(ui.ctx);
	ViewportLabelSelectionState* state = plugin.entry(ui.ctx.viewport_id());
	List{RowVertexIndices} new_vertex_indices;
	new_vertex_indices.init(ui.ctx.frame_alloc);
	state.on_label(ui, response, galley_pos, &galley, &new_vertex_indices);

	ClippedShapeList* list = ui.ctx.layer_shapes(ui.layer_id());
	sz len_before = list.len();
	ui.painter.add(shape::from(text_shape::new(galley_pos, galley, fallback_color).with_underline(underline)));
	bool added = list.len() > len_before;

	if (added && new_vertex_indices.len() > 0)
	{
		if (!state.painted_selections.allocator) state.painted_selections.init(ui.ctx.frame_alloc);
		state.painted_selections.push({ (ShapeIdx)len_before, new_vertex_indices });
	}
}
