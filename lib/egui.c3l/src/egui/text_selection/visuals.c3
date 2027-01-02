<*
 Painting of text selections and text cursors (egui/src/text_selection/visuals.rs).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* The six vertex indices of a selection rectangle added to a row of a galley. Rust: `RowVertexIndices`. *>
struct RowVertexIndices
{
	sz row;  // index of the row in the galley
	uint[6] vertex_indices;  // the two triangles of the selection rectangle
}

<*
 Adds text selection rectangles to the galley, behind the glyphs, and recolors the selected glyphs with
 `visuals.selection.stroke.color`. The galley is changed in place: pass one you own (galleys from
 `Context.layout*` are frame allocated and not shared). The indices of the new rectangles are pushed to
 `new_vertex_indices` if given. Rust: `text_selection::visuals::paint_text_selection`.
*>
fn void paint_text_selection(Galley* galley, Visuals* visuals, CCursorRange* cursor_range, List{RowVertexIndices}* new_vertex_indices = null)
{
	if (cursor_range.is_empty()) return;
	Color32 background_color = visuals.selection.bg_fill;
	Color32 text_color = visuals.selection.stroke.color;
	CCursor[2] sorted = cursor_range.sorted_cursors();
	LayoutCursor min = galley.layout_from_cursor(sorted[0]);
	LayoutCursor max = galley.layout_from_cursor(sorted[1]);

	for (sz ri = min.row; ri <= max.row && ri < galley.rows.len(); ri++)
	{
		PlacedRow* row = &galley.rows[ri];
		float left = ri == min.row ? row.x_offset(min.column) : 0.0f;
		float right;
		if (ri == max.row)
		{
			right = row.x_offset(max.column);
		}
		else
		{
			float newline_size = row.ends_with_newline ? row.height() * 0.5f : 0.0f; // visualize that we select the newline
			right = row.size.x + newline_size;
		}
		Rect rect = rect::from_min_max({ left, 0.0f }, { right, row.size.y });
		Mesh* mesh = &row.visuals.mesh;

		if (row.glyphs.len() > 0)
		{
			// Change color of the selected text:
			sz first_glyph_index = ri == min.row ? (sz)min.column : 0;
			sz last_glyph_index = ri == max.row ? (sz)max.column : row.glyphs.len();
			sz first_vertex_index = first_glyph_index < row.glyphs.len() ? (sz)row.glyphs[first_glyph_index].first_vertex : (sz)row.visuals.glyph_vertex_range[1];
			sz last_vertex_index = last_glyph_index < row.glyphs.len() ? (sz)row.glyphs[last_glyph_index].first_vertex : (sz)row.visuals.glyph_vertex_range[1];
			for (sz vi = first_vertex_index; vi < last_vertex_index && vi < mesh.vertices.len(); vi++) mesh.vertices[vi].color = text_color;
		}

		// Insert the selection rectangle on top of any background, but behind the glyphs:
		sz glyph_index_start = row.visuals.glyph_index_start;
		sz num_indices_before = mesh.indices.len();
		mesh.add_colored_rect(rect, background_color);
		assert(num_indices_before + 6 == mesh.indices.len(), "We expect exactly 6 new indices");
		uint[6] selection_triangles;
		for (sz k = 0; k < 6; k++) selection_triangles[k] = mesh.indices[num_indices_before + k];
		// Move every old triangle forwards by 6 indices to make room for the new triangles:
		for (sz i = num_indices_before; i > glyph_index_start; i--) mesh.indices[i - 1 + 6] = mesh.indices[i - 1];
		for (sz k = 0; k < 6; k++) mesh.indices[glyph_index_start + k] = selection_triangles[k];
		row.visuals.mesh_bounds = mesh.calc_bounds();

		if (new_vertex_indices) new_vertex_indices.push({ ri, selection_triangles });
	}
}

<*
 Paint the IME pre-edit (composition) text `preedit_range` of a galley painted at `pos`: underline it with
 `Visuals.ime_composition.inactive_underline_stroke`, the active segment `relative_active_range` (relative to the
 start of the pre-edit text, if `has_active_range`) with the active stroke, and, if the active range is empty,
 paint a (blinking) cursor there. Rust: `text_selection::visuals::paint_ime_preedit_text_visuals`.
*>
fn void paint_ime_preedit_text_visuals(Pos2 pos, Ui* ui, Painter* painter, Galley* galley, float row_height,
	CCursor[2] preedit_range, bool has_active_range, CCursor[2] relative_active_range, double time_since_last_interaction)
{
	if (preedit_range[0].index == preedit_range[1].index) return;
	CharIndex preedit_len = preedit_range[1].index - preedit_range[0].index;
	if (has_active_range && relative_active_range[1].index > preedit_len) relative_active_range[1].index = preedit_len;

	Visuals* visuals = &ui.style.visuals;
	Stroke active_underline_stroke = visuals.ime_composition.active_underline_stroke;
	Stroke inactive_underline_stroke = visuals.ime_composition.inactive_underline_stroke;
	CCursor active_start = preedit_range[0] + relative_active_range[0].index;
	CCursor active_end = preedit_range[0] + relative_active_range[1].index;

	if (has_active_range && relative_active_range[0].index != relative_active_range[1].index)
	{
		if (relative_active_range[0].index > 0)
		{
			paint_underlines(pos, painter, galley, galley.layout_from_cursor(preedit_range[0]),
				galley.layout_from_cursor(active_start), inactive_underline_stroke);
		}
		paint_underlines(pos, painter, galley, galley.layout_from_cursor(active_start),
			galley.layout_from_cursor(active_end), active_underline_stroke);
		if (relative_active_range[1].index != preedit_len)
		{
			paint_underlines(pos, painter, galley, galley.layout_from_cursor(active_end),
				galley.layout_from_cursor(preedit_range[1]), inactive_underline_stroke);
		}
	}
	else
	{
		paint_underlines(pos, painter, galley, galley.layout_from_cursor(preedit_range[0]),
			galley.layout_from_cursor(preedit_range[1]), inactive_underline_stroke);
	}

	if (has_active_range && relative_active_range[0].index == relative_active_range[1].index)
	{
		Rect cr = text_selection::cursor_rect(galley, &active_start, row_height);
		paint_text_cursor(ui, painter, cr.translate(pos), time_since_last_interaction);
	}
}

<* Underline the galley text (painted at `pos`) between two layout cursors. Rust: `paint_underlines`. *>
fn void paint_underlines(Pos2 pos, Painter* painter, Galley* galley, LayoutCursor min, LayoutCursor max, Stroke stroke) @private
{
	for (sz ri = min.row; ri <= max.row && ri < galley.rows.len(); ri++)
	{
		PlacedRow* placed_row = &galley.rows[ri];
		float left = ri == min.row ? placed_row.x_offset(min.column) : 0.0f;
		float right = ri == max.row ? placed_row.x_offset(max.column) : placed_row.size.x;
		float offset_y = placed_row.pos.y + placed_row.size.y;
		painter.line_segment(pos + (Vec2){ left, offset_y }, pos + (Vec2){ right, offset_y }, stroke);
	}
}

<*
 Paint one end of the selection, e.g. the primary cursor: a vertical line through `cursor_rect`.
 This will never blink. Rust: `text_selection::visuals::paint_cursor_end`.
*>
fn void paint_cursor_end(Painter* painter, Visuals* visuals, Rect cursor_rect)
{
	Stroke stroke = visuals.text_cursor.stroke;
	painter.line_segment(cursor_rect.center_top(), cursor_rect.center_bottom(), stroke);
}

<*
 Paint one end of the selection, e.g. the primary cursor, with blinking (if enabled in the style; requests the
 repaint for the next blink). Rust: `text_selection::visuals::paint_text_cursor`.
*>
fn void paint_text_cursor(Ui* ui, Painter* painter, Rect primary_cursor_rect, double time_since_last_interaction)
{
	TextCursorStyle* cs = &ui.style.visuals.text_cursor;
	if (!cs.blink)
	{
		paint_cursor_end(painter, &ui.style.visuals, primary_cursor_rect);
		return;
	}
	float total_duration = cs.on_duration + cs.off_duration;
	float time_in_cycle = (float)(time_since_last_interaction % (double)total_duration);
	float wake_in;
	if (time_in_cycle < cs.on_duration)
	{
		// Cursor is visible
		paint_cursor_end(painter, &ui.style.visuals, primary_cursor_rect);
		wake_in = cs.on_duration - time_in_cycle;
	}
	else
	{
		// Cursor is not visible
		wake_in = total_duration - time_in_cycle;
	}
	ui.ctx.request_repaint_after((double)wake_in);
}
