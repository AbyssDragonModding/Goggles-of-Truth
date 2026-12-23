<*
 The AccessKit text runs of a text widget (egui/src/text_selection/accesskit_text.rs): one `TEXT_RUN` child node
 per galley row (or per chunk of `MAX_CHARS_PER_TEXT_RUN` characters of a long row), and the widget's text selection.
*>
module egui;
import emath, epaint, std::collections::list, std::math @norecurse;

<* AccessKit's `word_starts` uses `u8` indices, so text runs cannot exceed this length. *>
const sz MAX_CHARS_PER_TEXT_RUN @private = 255;

<* The id of the text run node for `chunk` of `row` of the text widget `parent_id`. *>
fn Id text_run_id(Id parent_id, sz row, sz chunk) @private => parent_id.with(row).with(chunk);

<*
 Convert a (row, column) layout cursor position to a text run node ID and character index, accounting for rows that
 are split into multiple text runs. Rust: `text_run_position`.
*>
fn AccessKitTextPosition text_run_position(Id parent_id, sz row, CharIndex column) @private
{
	sz col = (sz)column;
	// When column lands exactly on a chunk boundary (e.g., 255), it refers to
	// the end of the previous chunk, not the start of a new one.
	sz chunk_index = col > 0 && col % MAX_CHARS_PER_TEXT_RUN == 0 ? col / MAX_CHARS_PER_TEXT_RUN - 1 : col / MAX_CHARS_PER_TEXT_RUN;
	sz character_index = col - chunk_index * MAX_CHARS_PER_TEXT_RUN;
	return { .node = text_run_id(parent_id, row, chunk_index).accesskit_id(), .character_index = (usz)character_index };
}

<* An AccessKit rectangle from an egui one. *>
fn AccessKitRect accesskit_rect(emath::Rect rect) @private
	=> { .x0 = (double)rect.min.x, .y0 = (double)rect.min.y, .x1 = (double)rect.max.x, .y1 = (double)rect.max.y };

<*
 Update accesskit with the current text state.

 This adds the `Role.TEXT_RUN` children of the widget, and the current text selection (when `cursor_range` is not
 null). It never touches the role of the widget itself: that is set from the `WidgetInfo` the widget reports, so a
 link stays a link and a button stays a button. The scratch data lives on the temp allocator, the nodes copy it.
 Rust: `update_accesskit_for_text_widget`.
*>
fn void update_accesskit_for_text_widget(Context* ctx, Id widget_id, CCursorRange* cursor_range, TSTransform global_from_galley, Galley* galley)
{
	AccessKitNode* builder = ctx.accesskit_node_builder(widget_id);
	if (!builder) return;
	Id parent_id = widget_id;
	if (cursor_range)
	{
		LayoutCursor anchor = galley.layout_from_cursor(cursor_range.secondary);
		LayoutCursor focus = galley.layout_from_cursor(cursor_range.primary);
		builder.set_text_selection({ .anchor = text_run_position(parent_id, anchor.row, anchor.column),
		                             .focus = text_run_position(parent_id, focus.row, focus.column) });
	}

	bool prev_row_ended_with_newline = true;
	foreach (row_i, &row : galley.rows)
	{
		@pool()
		{
			sz row_index = row_i;
			DString value;
			value.init(tmem);
			List{char} character_lengths;
			character_lengths.init(tmem);
			List{float} character_positions;
			character_positions.init(tmem);
			List{float} character_widths;
			character_widths.init(tmem);
			List{sz} word_starts;
			word_starts.init(tmem);
			// For soft-wrapped continuation rows, treat the start as a word boundary so the first word character gets
			// a `word_starts` entry. Paragraph-starting runs (first row or after a newline) get an implicit word start
			// from AccessKit, so they don't need this.
			bool was_at_word_end = !prev_row_ended_with_newline;
			foreach (&glyph : row.glyphs)
			{
				bool word_char = text_selection::is_word_char(glyph.chr);
				if (word_char && was_at_word_end) word_starts.push(character_lengths.len());
				was_at_word_end = !word_char;
				sz old_len = value.len();
				value.append_char32(glyph.chr);
				character_lengths.push((char)(value.len() - old_len));
				character_positions.push(glyph.pos.x - row.pos.x);
				character_widths.push(glyph.advance_width);
			}
			if (row.ends_with_newline)
			{
				value.append_char('\n');
				character_lengths.push(1);
				character_positions.push(row.size.x);
				character_widths.push(0.0f);
			}

			sz total_chars = character_lengths.len();
			String text = value.str_view();
			sz num_chunks = total_chars <= MAX_CHARS_PER_TEXT_RUN ? 1 : (total_chars + MAX_CHARS_PER_TEXT_RUN - 1) / MAX_CHARS_PER_TEXT_RUN;
			sz byte_offset = 0;
			for (sz chunk_idx = 0; chunk_idx < num_chunks; chunk_idx++)
			{
				sz char_start = chunk_idx * MAX_CHARS_PER_TEXT_RUN;
				sz char_end = num_chunks == 1 ? total_chars : math::min(char_start + MAX_CHARS_PER_TEXT_RUN, total_chars);
				sz byte_start = byte_offset;
				sz byte_end = byte_start;
				for (sz i = char_start; i < char_end; i++) byte_end += character_lengths[i];
				byte_offset = byte_end;

				Id run_id = text_run_id(parent_id, row_index, chunk_idx);
				ctx.register_accesskit_parent(run_id, parent_id);
				AccessKitNode* run = ctx.accesskit_node_builder(run_id);
				if (!run) continue;
				run.set_role(TEXT_RUN);
				run.set_text_direction(LEFT_TO_RIGHT);
				// TODO(mwcampbell): Set more node fields for the row once AccessKit adapters expose text formatting info.
				emath::Rect chunk_rect;
				if (num_chunks == 1)
				{
					chunk_rect = row.rect_without_leading_space();
				}
				else
				{
					if (chunk_idx > 0) run.set_previous_on_line(text_run_id(parent_id, row_index, chunk_idx - 1).accesskit_id());
					if (chunk_idx + 1 < num_chunks) run.set_next_on_line(text_run_id(parent_id, row_index, chunk_idx + 1).accesskit_id());
					emath::Rect row_rect = row.rect_without_leading_space();
					float chunk_x0 = row.pos.x + character_positions[char_start];
					float chunk_x1 = row.pos.x + character_positions[char_end - 1] + character_widths[char_end - 1];
					chunk_rect = rect::from_min_max({ chunk_x0, row_rect.min.y }, { chunk_x1, row_rect.max.y });
				}
				run.set_bounds(accesskit_rect(global_from_galley.mul_rect(chunk_rect)));
				run.set_value(text[byte_start:byte_end - byte_start]);
				run.set_character_lengths(character_lengths.array_view()[char_start:char_end - char_start]);

				float pos_offset = char_end > char_start ? character_positions[char_start] : 0.0f;
				float[] chunk_positions = mem::temp_array(float, char_end - char_start);
				for (sz i = char_start; i < char_end; i++) chunk_positions[i - char_start] = character_positions[i] - pos_offset;
				run.set_character_positions(chunk_positions);
				run.set_character_widths(character_widths.array_view()[char_start:char_end - char_start]);

				List{char} chunk_word_starts;
				chunk_word_starts.init(tmem);
				foreach (ws : word_starts)
				{
					if (ws >= char_start && ws < char_end) chunk_word_starts.push((char)(ws - char_start));
				}
				run.set_word_starts(chunk_word_starts.array_view());
			}
		};
		prev_row_ended_with_newline = row.ends_with_newline;
	}
}

<*
 The cursor an AccessKit text position (in one of the text runs of the widget `id`) points at, if the position is in
 one of them. Rust: `ccursor_from_accesskit_text_position`.
*>
fn CCursor? ccursor_from_accesskit_text_position(Id id, Galley* galley, AccessKitTextPosition* position) @private
{
	sz total_length = 0;
	sz row_count = galley.rows.len();
	foreach (row_i, &row : galley.rows)
	{
		sz i = row_i;
		sz row_chars = row.glyphs.len() + (row.ends_with_newline ? (sz)1 : (sz)0);
		sz num_chunks = row_chars == 0 ? 1 : (row_chars + MAX_CHARS_PER_TEXT_RUN - 1) / MAX_CHARS_PER_TEXT_RUN;
		for (sz chunk_idx = 0; chunk_idx < num_chunks; chunk_idx++)
		{
			if (text_run_id(id, i, chunk_idx).accesskit_id() == position.node)
			{
				sz column = chunk_idx * MAX_CHARS_PER_TEXT_RUN + (sz)position.character_index;
				return { .index = (CharIndex)(total_length + column),
				         .prefer_next_row = !(column == row.glyphs.len() && !row.ends_with_newline && i + 1 < row_count) };
			}
		}
		total_length += row_chars;
	}
	return NOT_FOUND~;
}
