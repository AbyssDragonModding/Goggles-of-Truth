<*
 Text cursor changes/interaction, without modifying the text (egui/src/text_selection/text_cursor_state.rs).

 Character indices count unicode scalar values (Rust `char`s). Word boundaries follow a compact version of
 the Unicode word segmentation (UAX #29) that Rust's `unicode_segmentation` implements: letters/digits joined
 across `'`, `.` and `:` inside words, runs of whitespace, emoji sequences (ZWJ, variation selectors, skin
 tones) and combining marks kept together.
*>
module egui;
import emath, epaint, std::math @norecurse;

<*
 The unit by which a click or mouse-drag extends a text selection: characters after a single click, whole words
 after a double-click, whole lines after a triple-click. Rust: `pub(crate) SelectGranularity`.
*>
enum SelectGranularity : char
{
	CHAR,
	WORD,
	LINE,
}

<*
 A selection that started with a double- or triple-click, remembered so that dragging and shift-clicking extend
 it by whole words or lines while always keeping the originally clicked word or line selected.
 Rust: `pub(crate) GranularDragSelect`.
*>
struct GranularDragSelect
{
	<* The unit of the current gesture (e.g. a shift-click extends by characters). *>
	SelectGranularity granularity;
	<*
	 The word or line that was initially double- or triple-clicked.

	 Extending the selection before this range keeps its end fixed, and extending it after this range keeps its
	 start fixed, so the anchor word or line always stays selected (like on macOS).

	 For a shift-double-click (or triple-click) of a selection that did not start with a double- or triple-click,
	 this is instead the (empty) far end of the selection that is being extended.
	*>
	CCursorRange anchor;
}

<* The granularity of the current press, from the click count. Rust: `SelectGranularity::of_press`. *>
fn SelectGranularity select_granularity_of_press(Ui* ui) @private
{
	switch (press_click_count(ui.ctx.input()))
	{
		case 0: case 1: return CHAR;
		case 2: return WORD;
		default: return LINE;
	}
}

<* Which click in a row the current press is: 1, 2 for a double click, 3 or more. Rust: `PointerState::press_click_count`. *>
fn sz press_click_count(InputState* input) @private
{
	PointerState* p = &input.pointer;
	double t = p.press_start_time_;
	if (t - p.last_click_time >= MAX_DOUBLE_CLICK_DELAY) return 1;
	if (t - p.last_last_click_time >= MAX_DOUBLE_CLICK_DELAY * 2) return 2;
	return 3;
}

<* The state of a text cursor selection. Used for `TextEdit` and `Label`. Rust: `egui::text_selection::TextCursorState`. *>
struct TextCursorState
{
	<* Is `ccursor_range` set (Rust: `Option`)? *>
	bool has_ccursor_range;
	CCursorRange ccursor_range;
	<* Is `granular_drag` set? *>
	bool has_granular_drag;
	<* Transient state of the current mouse gesture: set while extending by words/lines after a double/triple click. *>
	GranularDragSelect granular_drag;
	<* Saved horizontal position of the cursor, kept by up/down moves (NaN: none); Rust keeps it in `CCursorRange::h_pos`. *>
	float h_pos;
}

<* Is there no selection? Rust: `TextCursorState::is_empty`. *>
fn bool TextCursorState.is_empty(&self) => !self.has_ccursor_range;

<*
 The currently selected range of characters, if any. Rust: `TextCursorState::char_range`.

 @return? NO_SELECTION
*>
fn CCursorRange? TextCursorState.char_range(&self)
{
	if (!self.has_ccursor_range) return NO_SELECTION~;
	return self.ccursor_range;
}

<*
 The currently selected range of characters, clamped within the character range of the given galley, if any.
 Rust: `TextCursorState::range`.

 @return? NO_SELECTION
*>
fn CCursorRange? TextCursorState.range(&self, Galley* galley)
{
	if (!self.has_ccursor_range) return NO_SELECTION~;
	CCursorRange range = self.ccursor_range;
	range.primary = galley.clamp_cursor(&range.primary);
	range.secondary = galley.clamp_cursor(&range.secondary);
	return range;
}

<* Sets the currently selected range of characters (null: no selection). Rust: `TextCursorState::set_char_range`. *>
fn void TextCursorState.set_char_range(&self, CCursorRange* ccursor_range)
{
	bool changed;
	if ((ccursor_range != null) != self.has_ccursor_range)
	{
		changed = true;
	}
	else if (ccursor_range)
	{
		CCursor[2] a = ccursor_range.sorted_cursors();
		CCursor[2] b = self.ccursor_range.sorted_cursors();
		changed = a[0].index != b[0].index || a[1].index != b[1].index;
	}
	if (changed)
	{
		// The selection was changed by something else than the mouse (e.g. typing),
		// so forget the double- or triple-clicked word or line that anchored it:
		self.has_granular_drag = false;
	}
	self.has_ccursor_range = ccursor_range != null;
	if (ccursor_range) self.ccursor_range = *ccursor_range;
}

<* Set the selection to `range`. Same as `set_char_range(&range)`. *>
fn void TextCursorState.set_range(&self, CCursorRange range) => self.set_char_range(&range);

<* Remove the selection. Same as `set_char_range(null)`. *>
fn void TextCursorState.clear(&self) => self.set_char_range(null);

<* The remembered double- or triple-clicked word or line, if it is still non-empty and part of the given `selection`. *>
fn CCursorRange? TextCursorState.anchor_range_within(&self, CCursorRange selection, String text) @private
{
	if (!self.has_granular_drag) return NO_SELECTION~;
	CCursorRange anchor = self.granular_drag.anchor;
	CCursor[2] a = anchor.sorted_cursors();
	CCursor[2] s = selection.sorted_cursors();
	sz num_chars = epaint::char_count(text);
	if (!anchor.is_empty() && a[1].index <= num_chars && s[0].index <= a[0].index && a[1].index <= s[1].index) return anchor;
	return NO_SELECTION~;
}

<*
 Handle clicking and/or dragging text. Returns true if there was interaction. Rust: `TextCursorState::pointer_interaction`.
*>
fn bool TextCursorState.pointer_interaction(&self, Ui* ui, Response* response, CCursor cursor_at_pointer, Galley* galley, bool is_being_dragged)
{
	String text = galley.text();
	InputState* input = ui.ctx.input();
	// Shift-click extends the existing selection (handled on press, below),
	// so don't replace it with the clicked word/line when the click is released:
	bool shift = input.modifiers.shift;

	if (response.double_clicked() && !shift)
	{
		self.set_range(text_selection::select_word_at(text, cursor_at_pointer));
		return true;
	}
	if (response.triple_clicked() && !shift)
	{
		self.set_range(text_selection::select_line_at(text, cursor_at_pointer));
		return true;
	}
	if (!response.sense.drag) return false;

	if (response.hovered() && input.pointer.any_pressed())
	{
		// The start of a drag (or a click). Clicks are counted on release, but for double-click-and-drag
		// we need to select the word (or line) already on the second (or third) press:
		SelectGranularity granularity = select_granularity_of_press(ui);
		CCursorRange? existing = shift ? self.range(galley) : NO_SELECTION~;
		if (try cursor_range = existing)
		{
			// Shift-click: extend the selection, by characters, words, or lines.
			CCursorRange anchor = self.anchor_range_within(cursor_range, text) ?? ccursor_range::one(cursor_range.secondary);
			if (granularity == CHAR && anchor.is_empty())
			{
				// Plain shift-click of a plain selection:
				self.has_granular_drag = false;
				cursor_range.primary = cursor_at_pointer;
				self.ccursor_range = cursor_range;
				self.has_ccursor_range = true;
			}
			else
			{
				// A subsequent drag continues extending by the same granularity:
				self.granular_drag = { granularity, anchor };
				self.has_granular_drag = true;
				self.ccursor_range = text_selection::extend_granular_select(granularity, anchor, text, cursor_at_pointer);
				self.has_ccursor_range = true;
			}
		}
		else if (granularity == CHAR)
		{
			self.has_granular_drag = false;
			self.ccursor_range = ccursor_range::one(cursor_at_pointer);
			self.has_ccursor_range = true;
		}
		else
		{
			self.begin_granular_drag(granularity, text, cursor_at_pointer);
		}
		return true;
	}
	if (is_being_dragged)
	{
		// Drag to select text:
		if (self.has_granular_drag)
		{
			// Extend the selection by whole words or lines:
			self.ccursor_range = text_selection::extend_granular_select(self.granular_drag.granularity, self.granular_drag.anchor, text, cursor_at_pointer);
		}
		else if (try cursor_range = self.range(galley))
		{
			cursor_range.primary = cursor_at_pointer;
			self.set_range(cursor_range);
		}
		return true;
	}
	return false;
}

<*
 Start a double- or triple-click selection: select the whole word (or line) at the pointer, and remember it so
 that a subsequent drag extends the selection by that granularity.
*>
fn void TextCursorState.begin_granular_drag(&self, SelectGranularity granularity, String text, CCursor cursor_at_pointer) @private
{
	CCursorRange anchor = text_selection::select_unit_at(granularity, text, cursor_at_pointer);
	self.granular_drag = { granularity, anchor };
	self.has_granular_drag = true;
	self.ccursor_range = anchor;
	self.has_ccursor_range = true;
}

<* There is no selection (Rust: `None`). *>
excuse NO_SELECTION;

module egui::text_cursor_state;
import egui, epaint;

<* A cursor state with the given selection. Rust: `TextCursorState::from(CCursorRange)`. *>
fn TextCursorState from_range(CCursorRange range) => { .has_ccursor_range = true, .ccursor_range = range, .h_pos = float::nan };

<* No selection. Rust: `TextCursorState::default()`. *>
fn TextCursorState default_() => { .h_pos = float::nan };

// ---------------------------------------------------------------------------
// Free functions of `egui::text_selection::text_cursor_state`.

<* Helpers regarding text selection for labels and text edit. Rust: `egui::text_selection`. *>
module egui::text_selection;
import egui, emath, epaint, std::math @norecurse;

<* The range of one unit (char, word or line) at `ccursor`. Rust: `pub(crate) select_unit_at`. *>
fn CCursorRange select_unit_at(SelectGranularity granularity, String text, CCursor ccursor)
{
	switch (granularity)
	{
		case CHAR: return ccursor_range::one(ccursor);
		case WORD: return select_word_at(text, ccursor);
		case LINE: return select_line_at(text, ccursor);
	}
}

<*
 Extend a selection to also cover the character, word, or line at the pointer.

 Returns the union of the anchor and the character/word/line at the pointer, with `primary` at the pointer end.

 The anchor is usually the word/line that was double/triple-clicked, but for a shift-double-click it may be the
 (empty) far end of the previous selection. Rust: `pub(crate) extend_granular_select`.
*>
fn CCursorRange extend_granular_select(SelectGranularity granularity, CCursorRange anchor, String text, CCursor cursor_at_pointer)
{
	CCursorRange unit = select_unit_at(granularity, text, cursor_at_pointer);
	CCursor[2] a = anchor.sorted_cursors();
	CCursor[2] u = unit.sorted_cursors();
	if (cursor_at_pointer.index < a[0].index)
	{
		// Dragging backwards, before the anchor:
		return { u[0], a[1] };
	}
	if (a[1].index < cursor_at_pointer.index || anchor.is_empty())
	{
		// Dragging forwards, after the anchor:
		return { u[1], a[0] };
	}
	// The pointer is inside the anchor word/line:
	return anchor;
}

<* The word at `ccursor` (double click). Rust: `select_word_at`. *>
fn CCursorRange select_word_at(String text, CCursor ccursor)
{
	if (text.len == 0) return ccursor_range::one(ccursor);
	CCursor line_start = find_line_start(text, ccursor);
	CCursor line_end = ccursor_next_line(text, line_start);
	String line = slice_char_range(text, { line_start.index, line_end.index });
	CCursor relative = ccursor::new(ccursor.index - line_start.index);
	CCursor min = ccursor_previous_word(line, relative);
	CCursor max = ccursor_next_word(line, relative);
	return ccursor_range::two(ccursor::new(line_start.index + min.index), ccursor::new(line_start.index + max.index));
}

<* The line at `ccursor` (triple click). Rust: `select_line_at`. *>
fn CCursorRange select_line_at(String text, CCursor ccursor)
{
	if (ccursor.index == 0) return ccursor_range::two(ccursor, ccursor_next_line(text, ccursor));
	uint[] cs = chars_of(text);
	sz i = ccursor.index - 1;
	if (i >= cs.len) return ccursor_range::two(ccursor, ccursor_next_line(text, ccursor));
	uint before = cs[i];
	if (i + 1 >= cs.len)
	{
		CCursor min = ccursor_previous_line(text, ccursor);
		return ccursor_range::two(min, ccursor);
	}
	uint after = cs[i + 1];
	if (!is_linebreak(before) && !is_linebreak(after))
	{
		CCursor min = ccursor_previous_line(text, ccursor + (sz)1);
		CCursor max = ccursor_next_line(text, min);
		return ccursor_range::two(min, max);
	}
	if (!is_linebreak(before))
	{
		CCursor min = ccursor_previous_line(text, ccursor);
		CCursor max = ccursor_next_line(text, min);
		return ccursor_range::two(min, max);
	}
	if (is_linebreak(after))
	{
		CCursor min = ccursor_previous_line(text, ccursor);
		CCursor max = ccursor_next_line(text, ccursor);
		return ccursor_range::two(min, max);
	}
	return ccursor_range::two(ccursor, ccursor_next_line(text, ccursor));
}

<* The end of the word at or after `ccursor` (ctrl+right). Rust: `ccursor_next_word`. *>
fn CCursor ccursor_next_word(String text, CCursor ccursor)
	=> { (CharIndex)next_word_boundary_in_chars(chars_of(text), ccursor.index), false };

<* The start of the word at or before `ccursor` (ctrl+left). Rust: `ccursor_previous_word`. *>
fn CCursor ccursor_previous_word(String text, CCursor ccursor)
{
	uint[] cs = chars_of(text);
	sz num_chars = cs.len;
	uint[] reversed = reverse_graphemes(cs);
	sz from = ccursor.index > num_chars ? 0 : num_chars - ccursor.index;
	sz boundary = next_word_boundary_in_chars(reversed, from);
	return { (CharIndex)(num_chars - math::min(boundary, num_chars)), true };
}

fn CCursor ccursor_next_line(String text, CCursor ccursor) @private
	=> { (CharIndex)next_line_boundary_char_index(chars_of(text), ccursor.index), false };

fn CCursor ccursor_previous_line(String text, CCursor ccursor) @private
{
	uint[] cs = chars_of(text);
	sz n = cs.len;
	uint[] rev = alloc::new_array(tmem, uint, n);
	foreach (i, c : cs) rev[n - 1 - i] = c;
	sz boundary = next_line_boundary_char_index(rev, n - math::min((sz)ccursor.index, n));
	return { (CharIndex)(n - boundary), true };
}

<* The character index of the next word boundary after `cursor_ci` in `text`. Rust: `next_word_boundary_char_index`. *>
fn CharIndex next_word_boundary_char_index(String text, CharIndex cursor_ci)
	=> (CharIndex)next_word_boundary_in_chars(chars_of(text), cursor_ci);

<* The character index of the next word boundary after `cursor_ci` in the characters `cs`. *>
fn sz next_word_boundary_in_chars(uint[] cs, sz cursor_ci) @private
{
	sz word_ci = 0;
	while (word_ci < cs.len)
	{
		sz word_end = word_segment_end(cs, word_ci);
		// We consider `.` a word boundary.
		// At least that's how Mac works when navigating something like `www.example.com`.
		for (sz i = word_ci; i < word_end; i++)
		{
			if (cs[i] == '.' && cursor_ci < i) return i;
		}
		// Contiguous whitespace is one word and must be skipped: from before ' abc' we jump to the end of 'abc'.
		if (cursor_ci < word_ci && !all_word_chars(cs[word_ci:word_end - word_ci])) return word_ci;
		word_ci = word_end;
	}
	return word_ci;
}

fn bool all_word_chars(uint[] word) @private
{
	foreach (c : word) if (!is_word_char(c)) return false;
	return true;
}

fn sz next_line_boundary_char_index(uint[] cs, sz index) @private
{
	if (index >= cs.len) return index;
	index++;
	if (index >= cs.len) return index;
	uint second = cs[index];
	index++;
	while (index < cs.len)
	{
		if (is_linebreak(cs[index]) != is_linebreak(second)) break;
		index++;
	}
	return index;
}

<* Is `c` part of a word: alphanumeric or `_`. Rust: `text_cursor_state::is_word_char`. *>
fn bool is_word_char(uint c) => is_alphanumeric(c) || c == '_';

fn bool is_linebreak(uint c) @private => c == '\r' || c == '\n';

<* An approximation of Rust's `char::is_alphanumeric` (letters and digits of all scripts). *>
fn bool is_alphanumeric(uint c)
{
	if (c < 0x80) return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
	if (c == 0xAA || c == 0xB5 || c == 0xBA) return true;
	if (c < 0xC0 || c == 0xD7 || c == 0xF7) return false;
	if (is_extend(c) || c == 0x200D || is_pictographic(c) || egui::is_whitespace_char(c)) return false;
	if (c >= 0x2000 && c <= 0x2BFF) return c >= 0x2070 && c <= 0x209F; // punctuation, symbols, arrows (but super/subscripts)
	if (c >= 0x3000 && c <= 0x303F) return c == 0x3005 || c == 0x3006 || c == 0x3007; // CJK punctuation
	if (c >= 0xFE10 && c <= 0xFE6F) return false; // vertical forms, compatibility punctuation
	if (c >= 0xFF00 && c <= 0xFF0F) return false;
	if (c >= 0xFF1A && c <= 0xFF20) return false;
	if (c >= 0xFF3B && c <= 0xFF40) return false;
	if (c >= 0xFF5B && c <= 0xFF65) return false;
	if (c >= 0xE000 && c <= 0xF8FF) return false; // private use
	return true;
}

<* Combining marks, variation selectors, skin tones, tags: they attach to the previous character. *>
fn bool is_extend(uint c) @private
{
	return (c >= 0x0300 && c <= 0x036F) || (c >= 0x0483 && c <= 0x0489) || (c >= 0x0591 && c <= 0x05BD)
		|| (c >= 0x0610 && c <= 0x061A) || (c >= 0x064B && c <= 0x065F) || (c >= 0x0900 && c <= 0x0903)
		|| (c >= 0x093A && c <= 0x094F) || (c >= 0x1AB0 && c <= 0x1AFF) || (c >= 0x1DC0 && c <= 0x1DFF)
		|| (c >= 0x20D0 && c <= 0x20FF) || (c >= 0x3099 && c <= 0x309A) || (c >= 0xFE00 && c <= 0xFE0F)
		|| (c >= 0xFE20 && c <= 0xFE2F) || (c >= 0x1F3FB && c <= 0x1F3FF) || (c >= 0xE0020 && c <= 0xE007F)
		|| (c >= 0xE0100 && c <= 0xE01EF);
}

<* Emoji and other pictographs (Unicode `Extended_Pictographic`, approximately). *>
fn bool is_pictographic(uint c) @private
{
	return (c >= 0x1F000 && c <= 0x1FAFF) || (c >= 0x2600 && c <= 0x27BF) || (c >= 0x2300 && c <= 0x23FF)
		|| (c >= 0x2B00 && c <= 0x2BFF) || (c >= 0x2190 && c <= 0x21FF) || c == 0xA9 || c == 0xAE || c == 0x203C
		|| c == 0x2049 || c == 0x2122 || c == 0x2139 || c == 0x3030 || c == 0x303D || c == 0x3297 || c == 0x3299;
}

<* Scripts whose characters are words of their own (no spaces between words): ideographs, kana. *>
fn bool is_single_char_word(uint c) @private
{
	return (c >= 0x3040 && c <= 0x30FF) || (c >= 0x3400 && c <= 0x4DBF) || (c >= 0x4E00 && c <= 0x9FFF)
		|| (c >= 0xF900 && c <= 0xFAFF) || (c >= 0x20000 && c <= 0x3FFFF);
}

fn bool is_word_join_letter(uint c) @private => c == '\'' || c == '.' || c == ':' || c == 0x2019 || c == 0xB7;
fn bool is_word_join_number(uint c) @private => c == '\'' || c == '.' || c == ',' || c == ';' || c == 0x2019;
fn bool is_digit(uint c) @private => c >= '0' && c <= '9';

<* The end of the extend characters (and ZWJ + pictograph sequences) attached to the character before `i`. *>
fn sz skip_extend(uint[] cs, sz i) @private
{
	while (i < cs.len)
	{
		if (is_extend(cs[i]))
		{
			i++;
		}
		else if (cs[i] == 0x200D)
		{
			i++;
			if (i < cs.len && is_pictographic(cs[i])) i++;
		}
		else
		{
			break;
		}
	}
	return i;
}

<* The end of the word segment (UAX #29, approximately) starting at `start`. *>
fn sz word_segment_end(uint[] cs, sz start) @private
{
	uint c = cs[start];
	sz i = start + 1;
	if (c == '\r' && i < cs.len && cs[i] == '\n') return i + 1;
	if (c == '\n' || c == '\r') return i;
	if (egui::is_whitespace_char(c))
	{
		i = skip_extend(cs, i);
		while (i < cs.len && egui::is_whitespace_char(cs[i]) && !is_linebreak(cs[i])) i = skip_extend(cs, i + 1);
		return i;
	}
	if (is_word_char(c) && !is_single_char_word(c))
	{
		i = skip_extend(cs, i);
		while (i < cs.len)
		{
			uint d = cs[i];
			if (is_word_char(d) && !is_single_char_word(d))
			{
				i = skip_extend(cs, i + 1);
				continue;
			}
			// Letters (or digits) on both sides of an apostrophe, a period, ...:
			if (i + 1 < cs.len && i > start)
			{
				uint prev = cs[i - 1];
				uint next = cs[i + 1];
				bool letters = !is_digit(prev) && !is_digit(next) && is_word_join_letter(d);
				bool numbers = is_digit(prev) && is_digit(next) && is_word_join_number(d);
				if ((letters || numbers) && is_word_char(prev) && is_word_char(next) && !is_single_char_word(next))
				{
					i = skip_extend(cs, i + 2);
					continue;
				}
			}
			break;
		}
		return i;
	}
	return skip_extend(cs, i);
}

<* `cs` with its graphemes in reverse order (the characters of each grapheme keep their order). *>
fn uint[] reverse_graphemes(uint[] cs) @private
{
	uint[] out = alloc::new_array(tmem, uint, cs.len);
	sz end = cs.len;
	sz i = 0;
	while (i < cs.len)
	{
		sz g_end = (cs[i] == '\r' && i + 1 < cs.len && cs[i + 1] == '\n') ? i + 2 : skip_extend(cs, i + 1);
		sz len = g_end - i;
		end -= len;
		out[end:len] = cs[i:len];
		i = g_end;
	}
	return out;
}

<* The unicode characters of `s` (temp allocated). *>
fn uint[] chars_of(String s)
{
	uint[] out = alloc::new_array(tmem, uint, epaint::char_count(s));
	sz i = 0;
	sz n = 0;
	while (i < s.len && n < out.len)
	{
		sz len;
		out[n++] = epaint::decode_utf8(s, i, &len);
		i += len;
	}
	return out;
}

<* The start of the line holding `current_index`. Rust: `find_line_start`. *>
fn CCursor find_line_start(String text, CCursor current_index)
{
	sz byte_idx = byte_index_from_char_index(text, current_index.index);
	for (sz i = byte_idx; i > 0; i--)
	{
		if (text[i - 1] == '\n') return ccursor::new(char_index_from_byte_index(text, (ByteIndex)i));
	}
	return ccursor::new(0);
}

<* The byte index of character `char_index` (the byte length if past the end). Rust: `byte_index_from_char_index`. *>
fn ByteIndex byte_index_from_char_index(String s, CharIndex char_index)
	=> (ByteIndex)epaint::byte_index_from_char_index(s, char_index);

<*
 The character index of byte `byte_index`; the character count if at or past the end (or not on a character
 boundary). Rust: `char_index_from_byte_index`.
*>
fn CharIndex char_index_from_byte_index(String input, ByteIndex byte_index)
{
	sz i = 0;
	sz ci = 0;
	while (i < input.len)
	{
		if (i == byte_index) return (CharIndex)ci;
		sz len;
		epaint::decode_utf8(input, i, &len);
		i += len;
		ci++;
	}
	return (CharIndex)ci;
}

<*
 The characters `char_range.start..char_range.end` of `s` (a view into `s`). Rust: `slice_char_range`.
 @require char_range.start <= char_range.end : "Invalid range, start must be less than end"
*>
fn String slice_char_range(String s, CharRange char_range)
{
	sz start_byte = byte_index_from_char_index(s, char_range.start);
	sz end_byte = byte_index_from_char_index(s, char_range.end);
	return s[start_byte:end_byte - start_byte];
}

<*
 The thin rectangle of one end of the selection, e.g. the primary cursor, in local galley coordinates,
 slightly expanded. Rust: `cursor_rect`.
*>
fn Rect cursor_rect(Galley* galley, CCursor* cursor, float row_height)
{
	Rect cursor_pos = galley.pos_from_cursor(*cursor);
	// Handle completely empty galleys
	cursor_pos.max.y = math::max(cursor_pos.max.y, cursor_pos.min.y + row_height);
	return cursor_pos.expand(1.5f); // slightly above/below row
}
