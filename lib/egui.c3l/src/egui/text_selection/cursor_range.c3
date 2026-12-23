<*
 CCursorRange methods of egui (egui/src/text_selection/cursor_range.rs). The struct itself lives in epaint
 (`epaint::CCursorRange`, with `is_empty`, `min`, `max`, and the constructors `ccursor_range::one/two`).
 Rust's `h_pos: Option<f32>` field (the x kept by up/down moves) is not part of the epaint struct: here the
 methods that need it take a `float* h_pos` (NaN = None), which `TextCursorState.h_pos` stores for a TextEdit.
*>
module egui;
import emath, epaint, std::math @norecurse;

<* A selection that is not empty has no single cursor (Rust: `None` from `CCursorRange::single`). *>
excuse SELECTION_NOT_EMPTY;

<* The selected characters as a sorted range. Rust: `CCursorRange::as_sorted_char_range`. *>
fn CharRange CCursorRange.as_sorted_char_range(self)
{
	CCursor[2] c = self.sorted_cursors();
	return { c[0].index, c[1].index };
}

<* Is `self` a super-set of the `other` range (is `other` inside this range)? Rust: `CCursorRange::contains`. *>
fn bool CCursorRange.contains(self, CCursorRange other)
{
	CCursor[2] s = self.sorted_cursors();
	CCursor[2] o = other.sorted_cursors();
	return s[0].index <= o[0].index && o[1].index <= s[1].index;
}

<*
 The cursor, if the range is empty (a plain caret; the two ends are the same). If there is a selection, the
 SELECTION_NOT_EMPTY fault is returned. Rust: `CCursorRange::single`.

 @return? SELECTION_NOT_EMPTY
*>
fn CCursor? CCursorRange.single(self)
{
	if (self.is_empty()) return self.primary;
	return SELECTION_NOT_EMPTY~;
}

<* Is `primary` before `secondary` (comparing `index`, then `prefer_next_row`)? Rust: `CCursorRange::is_sorted`. *>
fn bool CCursorRange.is_sorted(self)
{
	CCursor p = self.primary;
	CCursor s = self.secondary;
	if (p.index != s.index) return p.index < s.index;
	return !p.prefer_next_row || s.prefer_next_row;
}

<* The two cursors, the first one first in the text. Rust: `CCursorRange::sorted_cursors`. *>
fn CCursor[2] CCursorRange.sorted_cursors(self)
{
	if (self.is_sorted()) return { self.primary, self.secondary };
	return { self.secondary, self.primary };
}

<* The selected text (a view into `text`). Rust: `CCursorRange::slice_str`. *>
fn String CCursorRange.slice_str(self, String text)
{
	CCursor[2] c = self.sorted_cursors();
	return text_selection::slice_char_range(text, { c[0].index, c[1].index });
}

<*
 Check for key presses that are moving the cursor. Returns true if we did mutate `self`.
 `h_pos` keeps the horizontal position across up/down moves (NaN = none; null: not kept).
 Rust: `CCursorRange::on_key_press`.
*>
fn bool CCursorRange.on_key_press(&self, OperatingSystem os, Galley* galley, Modifiers modifiers, Key key, float* h_pos = null)
{
	bool mac_emacs = os == MAC && modifiers.ctrl && !modifiers.shift;
	switch (key)
	{
		case A:
			if (modifiers.command)
			{
				*self = ccursor_range::select_all(galley);
				if (h_pos) *h_pos = float::nan;
				return true;
			}
			if (!mac_emacs) return false;
			move_single_cursor(os, &self.primary, h_pos, galley, key, modifiers);
			self.secondary = self.primary;
			return true;
		case ARROW_LEFT:
		case ARROW_RIGHT:
			if (modifiers.is_none() && !self.is_empty())
			{
				CCursor[2] c = self.sorted_cursors();
				*self = ccursor_range::one(key == ARROW_LEFT ? c[0] : c[1]);
				if (h_pos) *h_pos = float::nan;
				return true;
			}
			nextcase ARROW_UP;
		case ARROW_UP:
		case ARROW_DOWN:
		case HOME:
		case END:
			move_single_cursor(os, &self.primary, h_pos, galley, key, modifiers);
			if (!modifiers.shift) self.secondary = self.primary;
			return true;
		case P:
		case N:
		case B:
		case F:
		case E:
			if (!mac_emacs) return false;
			move_single_cursor(os, &self.primary, h_pos, galley, key, modifiers);
			self.secondary = self.primary;
			return true;
		default:
			return false;
	}
}

<*
 Check for events that modify the cursor range (key presses that move it, and AccessKit SET_TEXT_SELECTION
 requests for `widget_id`). Returns true if such an event was found and handled. Rust: `CCursorRange::on_event`.
*>
fn bool CCursorRange.on_event(&self, OperatingSystem os, Event* event, Galley* galley, Id widget_id, float* h_pos = null)
{
	if (event.kind == KEY && event.key.pressed) return self.on_key_press(os, galley, event.key.modifiers, event.key.key, h_pos);
	if (event.kind == ACCESSKIT_ACTION_REQUEST)
	{
		AccessKitActionRequest* request = &event.accesskit;
		if (request.action != SET_TEXT_SELECTION || !request.has_data || request.data.kind != SET_TEXT_SELECTION) return false;
		if (widget_id.accesskit_id() != request.target_node || !request.targets_root_tree()) return false;
		AccessKitTextSelection* selection = &request.data.set_text_selection;
		CCursor? primary = ccursor_from_accesskit_text_position(widget_id, galley, &selection.focus);
		CCursor? secondary = ccursor_from_accesskit_text_position(widget_id, galley, &selection.anchor);
		if (try p = primary)
		{
			if (try s = secondary)
			{
				self.primary = p;
				self.secondary = s;
				if (h_pos) *h_pos = float::nan;
				return true;
			}
		}
	}
	return false;
}

<* Move `cursor` for a navigation key (arrows, home/end, emacs keys on Mac). Rust: `move_single_cursor`. *>
fn void move_single_cursor(OperatingSystem os, CCursor* cursor, float* h_pos, Galley* galley, Key key, Modifiers modifiers) @private
{
	float h = h_pos ? *h_pos : float::nan;
	CCursor new_cursor;
	float new_h = float::nan;
	if (os == MAC && modifiers.ctrl && !modifiers.shift)
	{
		switch (key)
		{
			case A: new_cursor = galley.cursor_begin_of_row(cursor);
			case E: new_cursor = galley.cursor_end_of_row(cursor);
			case P: new_h = h; new_cursor = galley.cursor_up_one_row(cursor, &new_h);
			case N: new_h = h; new_cursor = galley.cursor_down_one_row(cursor, &new_h);
			case B: new_cursor = galley.cursor_left_one_character(cursor);
			case F: new_cursor = galley.cursor_right_one_character(cursor);
			default: return;
		}
	}
	else
	{
		switch (key)
		{
			case ARROW_LEFT:
				if (modifiers.alt || modifiers.ctrl)
				{
					// alt on mac, ctrl on windows
					new_cursor = text_selection::ccursor_previous_word(galley.text(), *cursor);
				}
				else if (modifiers.mac_cmd)
				{
					new_cursor = galley.cursor_begin_of_row(cursor);
				}
				else
				{
					new_cursor = galley.cursor_left_one_character(cursor);
				}
			case ARROW_RIGHT:
				if (modifiers.alt || modifiers.ctrl)
				{
					new_cursor = text_selection::ccursor_next_word(galley.text(), *cursor);
				}
				else if (modifiers.mac_cmd)
				{
					new_cursor = galley.cursor_end_of_row(cursor);
				}
				else
				{
					new_cursor = galley.cursor_right_one_character(cursor);
				}
			case ARROW_UP:
				if (modifiers.command)
				{
					new_cursor = galley.begin(); // mac and windows behavior
				}
				else
				{
					new_h = h;
					new_cursor = galley.cursor_up_one_row(cursor, &new_h);
				}
			case ARROW_DOWN:
				if (modifiers.command)
				{
					new_cursor = galley.end(); // mac and windows behavior
				}
				else
				{
					new_h = h;
					new_cursor = galley.cursor_down_one_row(cursor, &new_h);
				}
			case HOME:
				new_cursor = modifiers.ctrl ? galley.begin() : galley.cursor_begin_of_row(cursor); // ctrl: windows behavior
			case END:
				new_cursor = modifiers.ctrl ? galley.end() : galley.cursor_end_of_row(cursor);
			default:
				return;
		}
	}
	*cursor = new_cursor;
	if (h_pos) *h_pos = new_h;
}

module egui::ccursor_range;
import egui, epaint;

<* Select all the text in a galley. Rust: `CCursorRange::select_all`. *>
fn CCursorRange select_all(Galley* galley) => epaint::ccursor_range::two(galley.begin(), galley.end());

<* Select all of `text`, i.e. from the start to after its last character. Rust: `CCursorRange::select_all_str`. *>
fn CCursorRange select_all_str(String text) => epaint::ccursor_range::two({}, ccursor::end_of_str(text));
