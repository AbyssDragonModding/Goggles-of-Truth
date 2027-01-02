<*
 TextEdit: single- and multi-line text editing (egui/src/widgets/text_edit/{builder,state,output,text_buffer}.rs).

   DString name;                       // owned by your app
   ui.text_edit_singleline(&name);
   text_edit::multiline(&notes).desired_rows(6).code_editor().ui(ui);
   TextEditOutput out = text_edit::singleline(&name).show(ui);   // galley, cursor range, state

 The text is any `TextBuffer` (Rust's trait); `DString` implements it, and a null DString is initialized
 with `mem` on the first edit. Pass `&my_dstring`, or a `TextBuffer` of your own type.
 Supports caret movement, selection with mouse (drag, double-click word, triple-click line, shift-click) and
 shift+keys, word jumps (ctrl/alt), undo/redo (ctrl+z, ctrl+y / ctrl+shift+z), copy/cut/paste, tab indent,
 prefix/suffix, hint text, alignment, a horizontally scrolling single-line mode and IME composition (pre-edit
 text underlined per `Visuals.ime_composition`, commit, delete-surrounding; clicks interrupt the composition).

 Not ported: applying classes (`CLASS_READ_ONLY` is defined but not attached),
 middle-click paste of the X11 primary selection, and atoms (prefix, suffix and hint text are strings).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// TextBuffer (text_edit/text_buffer.rs)

<* Spaces per tab when removing indentation. Rust: `TAB_SIZE`. *>
const sz TAB_SIZE @private = 4;

<*
 Trait constraining what types TextEdit may use as an underlying buffer (Rust: `egui::TextBuffer`).
 Most likely you will use a `DString`, which implements `TextBuffer`.
 Indices count unicode characters. Implement the four methods on your own type with `@dynamic`; the provided
 methods (`clear`, `replace_with`, `delete_selected`, ...) are methods on `TextBuffer` itself.
 `DString` implements it.
*>
interface TextBuffer
{
	<* Can this text be edited? A read-only buffer is shown but not changed. *>
	fn bool is_mutable();
	<* Returns this buffer as a `str`. *>
	fn String as_str();
	<*
	 Inserts text `text` into this buffer at character index `char_index`.
	 `char_index` is a *character index*, not a byte index.
	 Returns how many *characters* were successfully inserted.
	*>
	fn sz insert_text(String text, sz char_index);
	<* Deletes a range of text `char_start..char_end` (end exclusive) from this buffer. This is a *character range*, not a byte range. *>
	fn void delete_char_range(sz char_start, sz char_end);
}

<* DString is always editable (Rust: `impl TextBuffer for String`). *>
fn bool DString.is_mutable(&self) @dynamic => true;
<* The text of the DString. *>
fn String DString.as_str(&self) @dynamic => self.str_view();
<* Insert `text` before the character `char_index`, initializing a null DString with `mem`. *>
fn sz DString.insert_text(&self, String text, sz char_index) @dynamic
{
	if (!*self) self.init(mem);
	self.insert_chars_at(epaint::byte_index_from_char_index(self.str_view(), char_index), text);
	return epaint::char_count(text);
}
<*
 Delete the characters `char_start..char_end`.
 @require char_start <= char_end : "start must be <= end"
*>
fn void DString.delete_char_range(&self, sz char_start, sz char_end) @dynamic
{
	if (char_end <= char_start) return;
	String t = self.str_view();
	sz b0 = epaint::byte_index_from_char_index(t, char_start);
	sz b1 = epaint::byte_index_from_char_index(t, char_end);
	if (b1 > b0) self.delete(b0, b1 - b0);
}

<* Read-only text for a TextEdit (Rust: `impl TextBuffer for &str`): shown and selectable, never changed. *>
struct StrBuffer (TextBuffer)
{
	String text;  // the text, not owned
}
<* A `&str` buffer is not editable. *>
fn bool StrBuffer.is_mutable(&self) @dynamic => false;
<* The text. *>
fn String StrBuffer.as_str(&self) @dynamic => self.text;
<* Does nothing: read-only. *>
fn sz StrBuffer.insert_text(&self, String text, sz char_index) @dynamic => 0;
<* Does nothing: read-only. *>
fn void StrBuffer.delete_char_range(&self, sz char_start, sz char_end) @dynamic {}

<* A `TextBuffer` from a `TextBuffer`, a `DString*`, or a `StrBuffer*` (which implement it). *>
macro TextBuffer @text_buffer(text)
{
	$if $Typeof(text)::typeid == DString*::typeid:
		return (TextBuffer)text;
	$else
		return text;
	$endif
}

<* Reads the given character range: the characters `char_range.start..char_range.end`. Rust: `TextBuffer::char_range`. *>
fn String TextBuffer.char_range(self, CharRange char_range) => text_selection::slice_char_range(self.as_str(), char_range);
<* Byte index of a character index. Rust: `TextBuffer::byte_index_from_char_index`. *>
fn ByteIndex TextBuffer.byte_index_from_char_index(self, CharIndex char_index) => text_selection::byte_index_from_char_index(self.as_str(), char_index);
<* Character index of a byte index. Rust: `TextBuffer::char_index_from_byte_index`. *>
fn CharIndex TextBuffer.char_index_from_byte_index(self, ByteIndex byte_index) => text_selection::char_index_from_byte_index(self.as_str(), byte_index);
<* Clears all characters in this buffer. Rust: `TextBuffer::clear`. *>
fn void TextBuffer.clear(self) => self.delete_char_range(0, epaint::char_count(self.as_str()));
<* Replaces all contents of this buffer with `text`. Rust: `TextBuffer::replace_with`. *>
fn void TextBuffer.replace_with(self, String text)
{
	self.clear();
	self.insert_text(text, 0);
}
<* Clears all characters, returning them (allocated with `allocator`). Rust: `TextBuffer::take`. *>
fn String TextBuffer.take(self, Allocator allocator = mem)
{
	String s = self.as_str().copy(allocator);
	self.clear();
	return s;
}
<* The type implementing the buffer. Rust: `TextBuffer::type_id`. *>
fn typeid TextBuffer.type_id(self) => ((any)self).type;

<* Insert `text_to_insert` at `ccursor` (moved past it), keeping the text within `char_limit` characters. Rust: `TextBuffer::insert_text_at`. *>
fn void TextBuffer.insert_text_at(self, CCursor* ccursor, String text_to_insert, sz char_limit)
{
	if (char_limit < sz::max)
	{
		sz count = epaint::char_count(self.as_str());
		sz cutoff = char_limit > count ? char_limit - count : 0;
		if (epaint::char_count(text_to_insert) > cutoff) text_to_insert = text_to_insert[:epaint::byte_index_from_char_index(text_to_insert, cutoff)];
	}
	ccursor.index += self.insert_text(text_to_insert, ccursor.index);
}

<* Remove one level of indentation (a tab or TAB_SIZE spaces) at the start of the line. Rust: `TextBuffer::decrease_indentation`. *>
fn void TextBuffer.decrease_indentation(self, CCursor* ccursor)
{
	String text = self.as_str();
	CCursor line_start = text_selection::find_line_start(text, *ccursor);
	uint[] cs = text_selection::chars_of(text);
	sz start = line_start.index;
	sz remove_len = 0;
	if (start < cs.len && cs[start] == '\t')
	{
		remove_len = 1;
	}
	else
	{
		bool all_spaces = true;
		for (sz i = start; i < start + TAB_SIZE && i < cs.len; i++) if (cs[i] != ' ') all_spaces = false;
		// Rust's `take(TAB_SIZE).all(..)` is also true for fewer than TAB_SIZE characters.
		if (all_spaces) remove_len = math::min(TAB_SIZE, cs.len - math::min(start, cs.len));
		if (remove_len == 0) all_spaces = false;
		if (!all_spaces) remove_len = 0;
	}
	if (remove_len == 0) return;
	self.delete_char_range(start, start + remove_len);
	if (ccursor.index != line_start.index) *ccursor = *ccursor - remove_len;
}

<* Delete the selected text, returning the cursor where it was. Rust: `TextBuffer::delete_selected`. *>
fn CCursor TextBuffer.delete_selected(self, CCursorRange* cursor_range) => self.delete_selected_ccursor_range(cursor_range.sorted_cursors());

<* Delete the text between two sorted cursors. Rust: `TextBuffer::delete_selected_ccursor_range`. *>
fn CCursor TextBuffer.delete_selected_ccursor_range(self, CCursor[2] range)
{
	self.delete_char_range(range[0].index, math::max(range[0].index, range[1].index));
	return { range[0].index, true };
}

<* Delete the character before the cursor. Rust: `TextBuffer::delete_previous_char`. *>
fn CCursor TextBuffer.delete_previous_char(self, CCursor ccursor)
{
	if (ccursor.index == 0) return ccursor;
	return self.delete_selected_ccursor_range({ ccursor - (sz)1, ccursor });
}

<* Delete the character after the cursor. Rust: `TextBuffer::delete_next_char`. *>
fn CCursor TextBuffer.delete_next_char(self, CCursor ccursor)
{
	sz n = epaint::char_count(self.as_str());
	return self.delete_selected_ccursor_range({ ccursor, ccursor::new(math::min((sz)ccursor.index + 1, n)) });
}

<* Delete the word before the cursor. Rust: `TextBuffer::delete_previous_word`. *>
fn CCursor TextBuffer.delete_previous_word(self, CCursor max_ccursor)
	=> self.delete_selected_ccursor_range({ text_selection::ccursor_previous_word(self.as_str(), max_ccursor), max_ccursor });

<* Delete the word after the cursor. Rust: `TextBuffer::delete_next_word`. *>
fn CCursor TextBuffer.delete_next_word(self, CCursor min_ccursor)
	=> self.delete_selected_ccursor_range({ min_ccursor, text_selection::ccursor_next_word(self.as_str(), min_ccursor) });

<*
 Deletes characters surrounding the current cursor range (IME). Rust: `TextBuffer::delete_surrounding_chars`.

 Removes `before_chars` characters before the selection start and `after_chars` characters after the selection end.
 The returned `CCursorRange` is adjusted to account for the removed characters before the selection.
*>
fn CCursorRange TextBuffer.delete_surrounding_chars(self, CCursorRange cursor_range, sz before_chars, sz after_chars)
{
	CCursor[2] c = cursor_range.sorted_cursors();
	if (after_chars > 0) self.delete_selected_ccursor_range({ c[1], c[1] + after_chars });
	if (before_chars > 0)
	{
		self.delete_selected_ccursor_range({ c[0] - before_chars, c[0] });
		cursor_range.primary = cursor_range.primary - before_chars;
		cursor_range.secondary = cursor_range.secondary - before_chars;
	}
	return cursor_range;
}

<* Delete from the start of the paragraph to the cursor (or the previous char). Rust: `TextBuffer::delete_paragraph_before_cursor`. *>
fn CCursor TextBuffer.delete_paragraph_before_cursor(self, Galley* galley, CCursorRange* cursor_range)
{
	CCursor[2] c = cursor_range.sorted_cursors();
	CCursor min = galley.cursor_begin_of_paragraph(&c[0]);
	if (min.index == c[1].index) return self.delete_previous_char(min);
	CCursorRange r = ccursor_range::two(min, c[1]);
	return self.delete_selected(&r);
}

<* Delete from the cursor to the end of the paragraph (or the next char). Rust: `TextBuffer::delete_paragraph_after_cursor`. *>
fn CCursor TextBuffer.delete_paragraph_after_cursor(self, Galley* galley, CCursorRange* cursor_range)
{
	CCursor[2] c = cursor_range.sorted_cursors();
	CCursor max = galley.cursor_end_of_paragraph(&c[1]);
	if (c[0].index == max.index) return self.delete_next_char(c[0]);
	CCursorRange r = ccursor_range::two(c[0], max);
	return self.delete_selected(&r);
}

// ---------------------------------------------------------------------------
// TextEditState (text_edit/state.rs)

<* An undo state of a TextEdit: the selection and the text. Rust: the tuple `(CCursorRange, String)`. *>
struct TextEditUndoState
{
	CCursorRange cursor;  // the selection
	String text;  // the text (owned when stored in an undoer)
}
<* Same selection and text. *>
fn bool TextEditUndoState.equals(self, TextEditUndoState other)
	=> self.cursor.primary.index == other.cursor.primary.index && self.cursor.secondary.index == other.cursor.secondary.index
	   && self.cursor.primary.prefer_next_row == other.cursor.primary.prefer_next_row
	   && self.cursor.secondary.prefer_next_row == other.cursor.secondary.prefer_next_row && self.text == other.text;
<* A copy owning its text. *>
fn TextEditUndoState TextEditUndoState.clone(&self, Allocator allocator) => { self.cursor, self.text.copy(allocator) };
<* Free the text of a copy made with `clone(allocator)`. *>
fn void TextEditUndoState.free(&self, Allocator allocator) => self.text.free(allocator);

<* The undoer of a TextEdit. Rust: `TextEditUndoer = Undoer<(CCursorRange, String)>`. *>
alias TextEditUndoer = undoer::Undoer{TextEditUndoState};

<*
 The text edit state stored between frames, in `Memory.data` under the TextEdit's id. Rust: `egui::text_edit::TextEditState`.
 Attention: you also need to `store` the updated state.
 Load it with `text_edit_state::load(ctx, id)` and save changes with `store`. Like Rust's `Arc<Mutex<..>>`,
 loaded copies share the undoer, which belongs to the stored state.
*>
struct TextEditState
{
	TextCursorState cursor;  // controls the text selection
	TextEditUndoer* undoer_;  // wrapped in a pointer so copies share it (Rust: `Arc<Mutex<TextEditUndoer>>`)
	Allocator undoer_box_allocator_;  // `undoer_` itself was allocated with this
	Vec2 text_offset;  // text offset within the widget area, for sensing and singleline text clipping
	<* When did the user last press a key or click on the TextEdit. Used to pause the cursor animation when typing. *>
	double last_interaction_time;  // restarts the caret blink
	<* What the cursor is currently used for (selection or IME composition). Rust: `TextEditState::cursor_purpose`. *>
	TextEditCursorPurpose cursor_purpose;
}

<*
 What the cursor of a TextEdit is used for. Rust: the crate-private enum `TextEditCursorPurpose`
 (`Selection` or `ImeComposition { active_range }`).
*>
struct TextEditCursorPurpose
{
	<* `false`: the cursor is used for text selection (the default). `true`: for IME composition (its direction is irrelevant). *>
	bool ime_composition;
	<* IME composition: is `active_range` set (Rust: `Option`); when not, no active range is displayed. *>
	bool has_active_range;
	<*
	 IME composition: an optional cursor/segment within the composing text itself, relative to the start of the
	 composing region (start, end). Its direction is irrelevant.
	*>
	CCursor[2] active_range;
}
<* The cursor is used for text selection. *>
fn bool TextEditCursorPurpose.is_selection(&self) => !self.ime_composition;
<* The cursor is used for IME composition. *>
fn bool TextEditCursorPurpose.is_ime_composition(&self) => self.ime_composition;

<* Store this state under `id` (the stored state then owns the undoer). Rust: `TextEditState::store`. *>
fn void TextEditState.store(&self, Context* ctx, Id id)
{
	TextEditState* slot = ctx.memory().data.get_or_default(id, TextEditState);
	if (slot == self) return;
	if (slot.undoer_ && slot.undoer_ != self.undoer_) slot.free();
	*slot = *self;
}

<* A copy of the undoer (allocated with `allocator`; free it). Rust: `TextEditState::undoer`. *>
fn TextEditUndoer TextEditState.undoer(&self, Allocator allocator = mem)
	=> self.undoer_ ? self.undoer_.clone(allocator) : undoer::default_{TextEditUndoState}(allocator);

<*
 Replace the undoer's contents (shared by all copies of the state); takes ownership of `undoer`, which is kept in
 the allocator it was made with. Rust: `TextEditState::set_undoer`.
*>
fn void TextEditState.set_undoer(&self, TextEditUndoer undoer)
{
	undoer.init(undoer.settings, undoer.allocator ?: mem); // no-op unless zero-initialized
	if (!self.undoer_)
	{
		self.undoer_box_allocator_ = undoer.allocator;
		self.undoer_ = alloc::new(undoer.allocator, TextEditUndoer, undoer);
		return;
	}
	// Keep the box: loaded copies of the state share it.
	self.undoer_.free();
	*self.undoer_ = undoer;
}

<* Forget the undo history (the new, empty undoer uses `allocator`). Rust: `TextEditState::clear_undoer`. *>
fn void TextEditState.clear_undoer(&self, Allocator allocator = mem) => self.set_undoer(undoer::default_{TextEditUndoState}(allocator));

<* The shared undoer, created with `allocator` on first use. *>
fn TextEditUndoer* TextEditState.undoer_mut(&self, Allocator allocator) @private
{
	if (!self.undoer_)
	{
		self.undoer_box_allocator_ = allocator;
		self.undoer_ = alloc::new(allocator, TextEditUndoer, undoer::default_{TextEditUndoState}(allocator));
	}
	return self.undoer_;
}

<* Free the undoer (called by Memory when the state is dropped). *>
fn void TextEditState.free(&self)
{
	if (!self.undoer_) return;
	self.undoer_.free();
	alloc::free(self.undoer_box_allocator_ ?: mem, self.undoer_);
	self.undoer_ = null;
}

// ---------------------------------------------------------------------------
// TextEditOutput (text_edit/output.rs)

<* The output from a TextEdit. Rust: `egui::text_edit::TextEditOutput`. *>
struct TextEditOutput
{
	Response response;  // the interaction response
	Galley* galley;  // how the text was displayed (frame allocated)
	Pos2 galley_pos;  // where the text in `galley` ended up on the screen
	Rect text_clip_rect;  // the text was clipped to this rectangle when painted
	TextEditState state;  // the state we stored after the run
	bool has_cursor_range;  // is `cursor_range` set (Rust: `Option`)
	CCursorRange cursor_range;  // where the text cursor is
}

// ---------------------------------------------------------------------------
// TextEdit (text_edit/builder.rs)

<*
 Lays out the text of a TextEdit (e.g. for syntax highlighting): return a galley of `text.as_str()` wrapped at
 `wrap_width`, e.g. from `ui.ctx.layout_job`. Rust: the `layouter` closure `FnMut(&Ui, &dyn TextBuffer, f32) -> Arc<Galley>`.
*>
alias TextEditLayouter = fn Galley*(Ui* ui, TextBuffer text, float wrap_width, void* user);

<*
 A text region that the user can edit the contents of. Rust: `egui::TextEdit`.
 Build with text_edit::singleline / text_edit::multiline; show with `ui.add(&&edit)` or `edit.show(ui)`.

 See also `Ui.text_edit_singleline` and `Ui.text_edit_multiline`.

 To fill a `Ui` with a `TextEdit` use `Ui.add_sized`:

   ui.add_sized(ui.available_size(), &&text_edit::multiline(&my_string));

 You can also use `TextEdit` to show text that can be selected, but not edited. To do so, pass a `StrBuffer*`.

 For advanced usage see `TextEdit.show`.

 The background color of a TextEdit is `Visuals.text_edit_bg_color` or can be set with `TextEdit.background_color`.
*>
struct TextEdit (Widget)
{
	TextBuffer text;  // the edited text, owned by the caller
	String prefix_;  // shown before the text
	String suffix_;  // shown after the text
	String hint_text_;  // shown while empty
	bool has_id;  // is `id_` set
	Id id_;
	bool has_id_salt;  // is `id_salt_` set
	String id_salt_;
	FontSelection font_selection;  // font of the text
	bool has_text_color;  // is `text_color_` set
	Color32 text_color_;
	TextEditLayouter layouter_;  // null: the default layouter
	void* layouter_user;  // passed to `layouter_`
	bool password_;  // hide the characters
	bool has_frame;  // is `frame_` set; else the style's text edit frame
	Frame frame_;
	bool has_margin;  // is `margin_` set
	Margin margin_;  // padding inside the frame
	bool multiline_;  // several lines (Enter inserts a newline)
	bool interactive_;  // can be edited
	bool has_desired_width;  // is `desired_width_` set
	float desired_width_;
	sz desired_height_rows;  // minimum height in rows
	EventFilter event_filter_;  // which keys the edit captures
	bool cursor_at_end_;  // put the cursor at the end when focused without a selection
	Vec2 min_size_;  // minimum size
	bool has_align;  // is `align_` set
	Align2 align_;
	bool clip_text_;  // clip (and scroll) the text instead of growing
	sz char_limit_;  // maximum number of characters
	bool has_return_key;  // is `return_key_` set (Rust: `Option`)
	KeyboardShortcut return_key_;  // ends a single-line edit / inserts a newline
	bool has_background_color;  // is `background_color_` set
	Color32 background_color_;
}

fn Align2 default_align(bool multiline) @private => multiline ? emath::LEFT_TOP : emath::LEFT_CENTER;

<* Build a TextEdit around any `TextBuffer`, with the single- or multi-line defaults (used by `text_edit::singleline` / `multiline`). *>
fn TextEdit new_text_edit(TextBuffer text, bool multiline)
{
	TextEdit t = {
		.text = text,
		.multiline_ = true,
		.interactive_ = true,
		.desired_height_rows = 4,
		// moving the cursor is really important; tab is used to change focus, not to insert a tab character
		.event_filter_ = { .horizontal_arrows = true, .vertical_arrows = true, .tab = false },
		.cursor_at_end_ = true,
		.char_limit_ = sz::max,
		.has_return_key = true,
		.return_key_ = { .modifiers = modifiers::NONE, .logical_key = ENTER },
	};
	if (!multiline)
	{
		t.desired_height_rows = 1;
		t.multiline_ = false;
		t.clip_text_ = true;
	}
	return t;
}

<*
 Build a TextEdit focused on code editing. Rust: `TextEdit::code_editor`.
 By default it comes with:
 - monospaced font
 - focus lock (tab will insert a tab character instead of moving focus)
*>
fn TextEdit TextEdit.code_editor(self) => self.font(TextStyle.MONOSPACE).lock_focus(true);
<* Use if you want to set an explicit Id for this widget. Rust: `TextEdit::id`. *>
fn TextEdit TextEdit.id(self, Id id) { self.has_id = true; self.id_ = id; return self; }
<* A source for the unique Id, e.g. `.id_source("second_text_edit_field")`. Rust: the deprecated `TextEdit::id_source`. *>
fn TextEdit TextEdit.id_source(self, String id_salt) => self.id_salt(id_salt);
<* A source for the unique Id, e.g. `.id_salt("second_text_edit_field")`. Rust: `TextEdit::id_salt`. *>
fn TextEdit TextEdit.id_salt(self, String id_salt) { self.has_id_salt = true; self.id_salt_ = id_salt; return self; }
<* Show a faint hint text when the text field is empty. Rust: `TextEdit::hint_text`. *>
fn TextEdit TextEdit.hint_text(self, String hint_text) { self.hint_text_ = hint_text; return self; }

<*
 Add a prefix to the text edit. This will always be shown before the editable text. Rust: `TextEdit::prefix`.

 Goes in front of any prefix already set, so `.prefix("b").prefix("a")` shows `ab`.
*>
fn TextEdit TextEdit.prefix(self, String prefix)
{
	self.prefix_ = self.prefix_.len == 0 ? prefix : string::tformat("%s%s", prefix, self.prefix_);
	return self;
}

<*
 Add a suffix to the text edit. This will always be shown after the editable text. Rust: `TextEdit::suffix`.

 Goes after any suffix already set, so `.suffix("a").suffix("b")` shows `ab`.
*>
fn TextEdit TextEdit.suffix(self, String suffix)
{
	self.suffix_ = self.suffix_.len == 0 ? suffix : string::tformat("%s%s", self.suffix_, suffix);
	return self;
}

<*
 Set the background color of the TextEdit (ignored when a whole `frame` is given).
 The default is `Visuals.text_edit_bg_color`. Rust: `TextEdit::background_color`.
*>
fn TextEdit TextEdit.background_color(self, Color32 color) { self.has_background_color = true; self.background_color_ = color; return self; }
<* If true, hide the letters from view and prevent copying from the field. Rust: `TextEdit::password`. *>
fn TextEdit TextEdit.password(self, bool password) { self.password_ = password; return self; }

<* Pick a font: a `TextStyle`, a `FontId` or a `FontSelection`. Rust: `TextEdit::font`. *>
macro TextEdit TextEdit.font(self, font)
{
	$switch $Typeof(font):
		$case TextStyle: self.font_selection = font_selection::from_style(font);
		$case FontId: self.font_selection = font_selection::from_font_id(font);
		$default: self.font_selection = font;
	$endswitch
	return self;
}

<* Default text color. Rust: `TextEdit::text_color`. *>
fn TextEdit TextEdit.text_color(self, Color32 text_color) { self.has_text_color = true; self.text_color_ = text_color; return self; }
<* Default text color, or null for the style's. Rust: `TextEdit::text_color_opt`. *>
fn TextEdit TextEdit.text_color_opt(self, Color32* text_color)
{
	self.has_text_color = text_color != null;
	if (text_color) self.text_color_ = *text_color;
	return self;
}

<*
 Override how text is being shown inside the TextEdit. Rust: `TextEdit::layouter`.

 This can be used to implement things like syntax highlighting.

 This function will be called at least once per frame, so it is strongly suggested that you cache the results
 of any syntax highlighter so as not to waste CPU highlighting the same string every frame.

 The arguments are the enclosing `Ui` (so you can access e.g. its fonts), the text and the wrap width
 (see `TextEditLayouter`).
*>
fn TextEdit TextEdit.layouter(self, TextEditLayouter layouter, void* user = null)
{
	self.layouter_ = layouter;
	self.layouter_user = user;
	return self;
}

<*
 Default is true. If set to false then you cannot interact with the text (neither edit nor select it).
 Rust: `TextEdit::interactive`.

 Consider using `Ui.add_enabled` instead to also give the TextEdit a greyed out look.
*>
fn TextEdit TextEdit.interactive(self, bool interactive) { self.interactive_ = interactive; return self; }
<* Customize the `Frame` around the text edit (e.g. `frame::none()` for no frame). Rust: `TextEdit::frame`. *>
fn TextEdit TextEdit.frame(self, Frame frame) { self.has_frame = true; self.frame_ = frame; return self; }
<* Override the padding around the text (the frame's inner margin), which otherwise comes from the theme. Rust: `TextEdit::margin`. *>
fn TextEdit TextEdit.margin(self, Margin margin) { self.has_margin = true; self.margin_ = margin; return self; }
<*
 Set to 0.0 to keep as small as possible. Set to `float::inf` to take up all available space (i.e. disable
 automatic word wrap). Rust: `TextEdit::desired_width`.
*>
fn TextEdit TextEdit.desired_width(self, float desired_width) { self.has_desired_width = true; self.desired_width_ = desired_width; return self; }
<* Set the number of rows to show by default (4 for multiline, 1 for singleline). Rust: `TextEdit::desired_rows`. *>
fn TextEdit TextEdit.desired_rows(self, sz desired_height_rows) { self.desired_height_rows = desired_height_rows; return self; }
<*
 When `false` (default), pressing TAB will move focus to the next widget.
 When `true`, the widget will keep the focus and pressing TAB will insert the tab character.
 Rust: `TextEdit::lock_focus`.
*>
fn TextEdit TextEdit.lock_focus(self, bool tab_will_indent) { self.event_filter_.tab = tab_will_indent; return self; }
<*
 Set which key presses this TextEdit captures while it has focus. Rust: `TextEdit::event_filter`.

 Keys not captured by the filter are instead used by egui for keyboard navigation (tab and arrows move focus,
 escape surrenders focus). The default captures the arrow keys, but not tab or escape. This is useful e.g. to
 implement a code completion popup, where tab and escape should act on the popup instead of moving focus away.

 See also `TextEdit.lock_focus` and `CompletionPopup`.
*>
fn TextEdit TextEdit.event_filter(self, EventFilter event_filter) { self.event_filter_ = event_filter; return self; }
<* When focused without a selection, put the cursor at the end (default) or at the start. Rust: `TextEdit::cursor_at_end`. *>
fn TextEdit TextEdit.cursor_at_end(self, bool b) { self.cursor_at_end_ = b; return self; }

<*
 When `true` (the singleline default), overflowing text will be clipped.
 When `false`, widget width will expand to make all text visible.
 This only works for singleline TextEdit: multiline always shows everything. Rust: `TextEdit::clip_text`.
*>
fn TextEdit TextEdit.clip_text(self, bool b)
{
	// always show everything in multiline
	if (!self.multiline_) self.clip_text_ = b;
	return self;
}

<* Sets the limit for the amount of characters can be entered. Rust: `TextEdit::char_limit`. *>
fn TextEdit TextEdit.char_limit(self, sz limit) { self.char_limit_ = limit; return self; }
<*
 Set the align of the inner text. Rust: `TextEdit::align`.

 The default is `emath::LEFT_CENTER` for singleline text, and `emath::LEFT_TOP` for multiline text.
*>
fn TextEdit TextEdit.align(self, Align2 align) { self.has_align = true; self.align_ = align; return self; }

<* Set the horizontal align of the inner text. Rust: the deprecated `TextEdit::horizontal_align`. *>
fn TextEdit TextEdit.horizontal_align(self, Align align)
{
	if (!self.has_align) self.align_ = default_align(self.multiline_);
	self.has_align = true;
	self.align_.x = align;
	return self;
}

<* Set the vertical align of the inner text. Rust: the deprecated `TextEdit::vertical_align`. *>
fn TextEdit TextEdit.vertical_align(self, Align align)
{
	if (!self.has_align) self.align_ = default_align(self.multiline_);
	self.has_align = true;
	self.align_.y = align;
	return self;
}

<* Set the minimum size of the TextEdit. Rust: `TextEdit::min_size`. *>
fn TextEdit TextEdit.min_size(self, Vec2 min_size) { self.min_size_ = min_size; return self; }

<*
 Set the return key combination. Rust: `TextEdit::return_key`.

 This combination will cause a newline on multiline, whereas on singleline it will cause the widget to lose
 focus (default: Enter). It is optional: pass null to disable it.
*>
fn TextEdit TextEdit.return_key(self, KeyboardShortcut* return_key)
{
	self.has_return_key = return_key != null;
	if (return_key) self.return_key_ = *return_key;
	return self;
}

<* The event filter set with `TextEdit.event_filter` or `TextEdit.lock_focus` (the one the edit will use). Rust: `TextEdit::get_event_filter`. *>
fn EventFilter TextEdit.get_event_filter(&self) => self.event_filter_;

<* Show the text edit and return its response. Rust: `impl Widget for TextEdit`. *>
fn Response TextEdit.ui(&self, Ui* ui) @dynamic => self.show(ui).response;

<* Show the TextEdit, returning a rich TextEditOutput. Rust: `TextEdit::show`. *>
fn TextEditOutput TextEdit.show(&self, Ui* ui) => self.show_returning_text(ui);

<* What the default layouter needs. *>
struct TextEditLayoutParams @private
{
	FontId font_id;
	Color32 color;
	Align halign;
	float line_height;
}

<* Lay out the text: the custom layouter, or the masked text with the edit's font. *>
fn Galley* TextEdit.layout(&self, Ui* ui, TextEditLayoutParams* p, float wrap_width) @private
{
	if (self.layouter_) return self.layouter_(ui, self.text, wrap_width, self.layouter_user);
	Context* ctx = ui.ctx;
	String text = mask_if_password(ctx.frame_alloc, self.password_, self.text.as_str());
	LayoutJob job = self.multiline_
		? layout_job::simple(ctx.frame_alloc, text, p.font_id, p.color, wrap_width)
		: layout_job::simple_singleline(ctx.frame_alloc, text, p.font_id, p.color);
	job.halign = p.halign;
	// We want to keep the trailing whitespace, since hiding it feels really weird when typing
	job.keep_trailing_whitespace = true;
	foreach (&section : job.sections) section.format.line_height = p.line_height;
	return ctx.layout_job(job);
}

<*
 Like `TextEdit.show`, but also gives back the text buffer (in `text_out`, if given), so the caller can keep
 editing it after the text edit has been shown. Rust: `TextEdit::show_returning_text`.

 This is what `CompletionPopup` uses to wrap a TextEdit. Use it to build your own widgets that edit the text
 after showing it.
*>
fn TextEditOutput TextEdit.show_returning_text(&self, Ui* ui, TextBuffer* text_out = null)
{
	Context* ctx = ui.ctx;
	Memory* memory = ctx.memory();
	InputState* input = ctx.input();
	Visuals* visuals = &ui.style.visuals;
	TextBuffer text = self.text;
	if (text_out) *text_out = text;
	String prev_text = ctx.wants_widget_info() ? mask_if_password(ctx.frame_alloc, self.password_, text.as_str()) : "";

	Id id;
	if (self.has_id)
	{
		id = self.id_;
	}
	else if (self.has_id_salt)
	{
		id = ui.make_persistent_id(self.id_salt_);
	}
	else
	{
		// Since we are only storing the cursor a persistent Id is not super important
		id = ui.next_auto_id();
		ui.skip_ahead_auto_ids(1);
	}

	Vec2 min_size = self.min_size_;
	Align2 align = self.has_align ? self.align_ : default_align(self.multiline_);
	Color32 text_color = self.has_text_color ? self.text_color_
		: (visuals.has_override_text_color ? visuals.override_text_color : visuals.widgets.inactive.text_color());
	FontId font_id = self.font_selection.resolve(&ui.style);
	// Styling framework (null without a stylesheet): font, text color, padding and min / max width.
	StyleProps* style_props = self.has_frame ? null : ui.style_props(TEXT_EDIT);
	if (style_props)
	{
		font_id = style_props.font_or(font_id);
		if (style_props.has(COLOR) && !self.has_text_color) text_color = style_props.color;
		min_size = style_props.constrain_size(min_size);
	}
	float row_height = ctx.fonts().row_height(font_id);
	float line_height = row_height + ui.style.spacing.extra_text_line_spacing;
	TextEditLayoutParams params = { font_id, text_color, align.x, line_height };

	const float MIN_WIDTH = 24.0f; // Never make a TextEdit more narrow than this.
	float available_width = math::max(ui.available_width(), MIN_WIDTH);
	float desired_width = math::max(self.has_desired_width ? self.desired_width_ : ui.style.spacing.text_edit_width, min_size.x);
	// `min_size` overrides available width
	float allocate_width = math::max(math::min(desired_width, available_width), min_size.x);
	float min_inner_height = (float)math::max(self.desired_height_rows, (sz)1) * line_height;
	bool interactive = self.interactive_;
	Sense sense = interactive ? SENSE_CLICK_AND_DRAG : SENSE_HOVER;

	TextEditState state = text_edit_state::load(ctx, id) ?? text_edit_state::default_();
	bool has_cursor_range = false;
	CCursorRange cursor_range;
	bool has_prev_cursor_range = false;
	CCursorRange prev_cursor_range;
	bool text_changed = false;

	bool owns_ime_events = memory.owns_ime_events(id);
	if (!owns_ime_events)
	{
		state.cursor_purpose = {};
		if (try r = state.cursor.char_range())
		{
			CCursorRange one = ccursor_range::one(r.primary);
			state.cursor.set_char_range(&one);
		}
	}

	// The frame: the given one, or the style's text edit frame (stroke chosen below, after the interaction).
	Frame frame;
	if (self.has_frame)
	{
		frame = self.frame_;
	}
	else
	{
		frame = frame::new()
			.inner_margin(self.has_margin ? self.margin_ : margin::symmetric(4, 2))
			.corner_radius(visuals.widgets.inactive.corner_radius)
			.fill(self.has_background_color ? self.background_color_ : visuals.extreme_bg_color);
		if (style_props && !self.has_margin) frame.inner_margin_ = style_props.padding_or(frame.inner_margin_);
	}
	Vec2 margin_sum = frame.inner_margin_.sum();

	// Prefix and suffix, in the weak text color.
	float gap = ui.style.spacing.item_spacing.x;
	Color32 weak_color = visuals.weak_text_color();
	Galley* prefix_galley = self.prefix_.len ? ctx.layout_no_wrap(self.prefix_, font_id, weak_color) : null;
	Galley* suffix_galley = self.suffix_.len ? ctx.layout_no_wrap(self.suffix_, font_id, weak_color) : null;
	float prefix_w = prefix_galley ? prefix_galley.size().x + gap : 0.0f;
	float suffix_w = suffix_galley ? suffix_galley.size().x + gap : 0.0f;

	// We need to shrink when clip_text, so that we don't exceed the available size, and in multiline edits, so text can wrap.
	bool should_shrink = self.clip_text_ || self.multiline_;
	float inner_available = math::max(allocate_width - margin_sum.x - prefix_w - suffix_w, 0.0f);
	Galley* galley = self.layout(ui, &params, inner_available);

	// Assistive technologies set the whole value without focusing the field first (e.g. UI Automation's
	// `ValuePattern.SetValue`), so this can't wait for focus like the keyboard events below.
	if (interactive && text.is_mutable())
	{
		if (try value = accesskit_set_text_request(ui, id))
		{
			CCursorRange everything = ccursor_range::select_all_str(text.as_str());
			CCursor ccursor = insert_replacing_selection(ctx, text, &everything, value, self.multiline_, self.char_limit_);
			galley = self.layout(ui, &params, inner_available);
			CCursorRange one = ccursor_range::one(ccursor);
			state.cursor.set_char_range(&one);
			text_changed = true;
		}
	}

	// Keyboard events (before the allocation, so that the galley is up to date this frame).
	if (interactive && memory.has_focus(id))
	{
		memory.set_focus_lock_filter(id, self.event_filter_);
		CCursorRange default_cursor_range = self.cursor_at_end_ ? ccursor_range::one(galley.end()) : (CCursorRange){};
		if (try prev = state.cursor.range(galley))
		{
			prev_cursor_range = prev;
			has_prev_cursor_range = true;
		}
		if (self.events(ui, id, &state, &galley, &params, inner_available, default_cursor_range, owns_ime_events, &cursor_range)) text_changed = true;
		has_cursor_range = true;
	}

	bool show_hint = text.as_str().len == 0 && self.hint_text_.len > 0;
	Galley* hint_galley = null;
	if (show_hint)
	{
		Color32 hint_color = visuals.weak_text_color();
		hint_galley = self.multiline_ ? ctx.layout(self.hint_text_, font_id, hint_color, inner_available)
		                              : ctx.layout_no_wrap(self.hint_text_, font_id, hint_color);
	}

	Vec2 content_size = galley.size();
	if (hint_galley) content_size = math::max(content_size, hint_galley.size());
	content_size.y = math::max(content_size.y, min_inner_height);
	if (self.clip_text_) content_size.x = math::min(content_size.x, inner_available);
	float inner_width = should_shrink ? inner_available : math::max(inner_available, content_size.x);
	Vec2 total_size = { prefix_w + inner_width + suffix_w + margin_sum.x, math::max(content_size.y + margin_sum.y, min_size.y) };
	total_size.x = math::max(total_size.x, allocate_width);

	Rect rect = ui.allocate_space(total_size);
	Response response = ui.interact(rect, id, sense);
	Rect content_rect = frame.inner_margin_.shrink_rect(rect);
	Rect inner_rect = content_rect;
	inner_rect.min.x += prefix_w;
	inner_rect.max.x -= suffix_w;
	Rect text_clip_rect = inner_rect;
	Painter painter = ui.painter.with_clip_rect(text_clip_rect.expand(1.0f).intersect(ui.painter.clip_rect)); // expand to avoid clipping cursor

	if (interactive)
	{
		if (try pointer_pos = response.interact_pointer_pos())
		{
			if (response.hovered() && text.is_mutable()) ctx.output().mutable_text_under_cursor = true;
			CCursor cursor_at_pointer = galley.cursor_from_pos(pointer_pos - inner_rect.min + state.text_offset + (Vec2){ galley.rect.min.x, 0.0f });
			if (visuals.text_cursor.preview && response.hovered() && input.pointer.is_moving())
			{
				// text cursor preview:
				Rect cr = text_selection::cursor_rect(galley, &cursor_at_pointer, row_height).translate(inner_rect.min - (Vec2){ galley.rect.min.x, 0.0f });
				paint_cursor_end(&painter, visuals, cr);
			}
			bool is_being_dragged = memory.interaction.dragged_id == response.id;
			bool did_interact = state.cursor.pointer_interaction(ui, &response, cursor_at_pointer, galley, is_being_dragged);
			if (did_interact || response.clicked())
			{
				memory.request_focus(response.id);
				// A new press moves the caret, so it ends any composition.
				if (input.pointer.any_pressed()) memory.interrupt_ime();
				state.last_interaction_time = input.time;
			}
		}
		if (response.hovered()) ctx.set_cursor_icon(TEXT);
	}

	if (text_changed) response.mark_changed();

	Pos2 galley_pos = align.align_size_within_rect(galley.size(), inner_rect).intersect(inner_rect).min;
	Vec2 align_offset = inner_rect.min - galley_pos;

	// Visual clipping for singleline text editor with text larger than width
	if (self.clip_text_ && align_offset.x == 0.0f)
	{
		float cursor_pos = (has_cursor_range && memory.has_focus(id)) ? galley.pos_from_cursor(cursor_range.primary).min.x : 0.0f;
		float offset_x = state.text_offset.x;
		if (cursor_pos < offset_x || cursor_pos > offset_x + inner_rect.width())
		{
			offset_x = cursor_pos < offset_x ? cursor_pos : cursor_pos - inner_rect.width();
		}
		offset_x = math::max(math::min(offset_x, galley.size().x - inner_rect.width()), 0.0f);
		state.text_offset = { offset_x, align_offset.y };
		galley_pos -= (Vec2){ offset_x, 0.0f };
	}
	else
	{
		state.text_offset = align_offset;
	}
	// Centered text can land between pixels, which blurs it:
	galley_pos = ui.painter.round_pos_to_pixels(galley_pos);

	bool selection_changed = has_cursor_range && has_prev_cursor_range
		&& (prev_cursor_range.primary.index != cursor_range.primary.index || prev_cursor_range.secondary.index != cursor_range.secondary.index);

	bool should_paint_ime_visuals_the_legacy_way = visuals.ime_composition.legacy_visuals;

	if (ui.is_visible())
	{
		bool has_focus = memory.has_focus(id);
		// The frame:
		Stroke stroke = frame.stroke_;
		WidgetLook* look = null;
		if (!self.has_frame)
		{
			WidgetVisuals wv = ui.style.interact(&response);
			stroke = has_focus ? visuals.selection.stroke : wv.bg_stroke;
			// Styling framework (null without a stylesheet): the box, its focus ring and the cursor.
			if (style_props)
			{
				WidgetVisuals tv = { .bg_fill = frame.fill_, .weak_bg_fill = frame.fill_, .bg_stroke = stroke, .corner_radius = frame.corner_radius_, .fg_stroke = { 1.0f, text_color } };
				look = ui.style_widget(TEXT_EDIT, &response, &tv, {}, { .focused = has_focus });
				frame.fill_ = tv.bg_fill;
				frame.corner_radius_ = tv.corner_radius;
				stroke = tv.bg_stroke;
			}
		}
		if (!ui.paint_styled(look, rect)) ui.painter.rect(rect, frame.corner_radius_, frame.fill_, stroke, INSIDE);
		if (prefix_galley) ui.painter.galley({ content_rect.min.x, content_rect.center().y - prefix_galley.size().y * 0.5f }, prefix_galley, weak_color);
		if (suffix_galley) ui.painter.galley({ content_rect.max.x - suffix_galley.size().x, content_rect.center().y - suffix_galley.size().y * 0.5f }, suffix_galley, weak_color);

		if (has_focus && (state.cursor_purpose.is_selection() || should_paint_ime_visuals_the_legacy_way))
		{
			// Add text selection rectangles to the galley:
			if (try cr = state.cursor.range(galley)) paint_text_selection(galley, visuals, &cr);
		}
		if (hint_galley)
		{
			Pos2 hint_pos = align.align_size_within_rect(hint_galley.size(), inner_rect).min;
			painter.galley(hint_pos - (Vec2){ hint_galley.rect.min.x, 0.0f }, hint_galley, visuals.weak_text_color());
		}
		else
		{
			painter.galley(galley_pos - (Vec2){ galley.rect.min.x, 0.0f }, galley, text_color);
		}

		if (has_focus)
		{
			if (try cr = state.cursor.range(galley))
			{
				Rect primary_cursor_rect = text_selection::cursor_rect(galley, &cr.primary, row_height)
					.translate(galley_pos - (Vec2){ galley.rect.min.x, 0.0f });
				if (response.changed() || selection_changed)
				{
					// Scroll to keep primary cursor in view:
					ui.scroll_to_rect(primary_cursor_rect);
				}
				if (text.is_mutable() && interactive)
				{
					double now = input.time;
					if (response.changed() || selection_changed) state.last_interaction_time = now;
					double time_since_last_interaction = now - state.last_interaction_time;
					if (should_paint_ime_visuals_the_legacy_way || state.cursor_purpose.is_selection())
					{
						paint_text_cursor(ui, &painter, primary_cursor_rect, time_since_last_interaction);
					}
					else
					{
						paint_ime_preedit_text_visuals(galley_pos, ui, &painter, galley, row_height, cr.sorted_cursors(),
							state.cursor_purpose.has_active_range, state.cursor_purpose.active_range, time_since_last_interaction);
					}
					PlatformOutput* out = ctx.output();
					out.has_ime = true;
					out.ime = { .purpose = self.password_ ? IMEPurpose.PASSWORD : IMEPurpose.NORMAL, .rect = inner_rect, .cursor_rect = primary_cursor_rect };
					out.has_ime_rect = true;
					out.ime_rect = primary_cursor_rect;
				}
			}
		}
	}

	if (ctx.wants_widget_info())
	{
		String text_value = mask_if_password(ctx.frame_alloc, self.password_, text.as_str());
		response.widget_info_of(widget_info::text_edit(ui.is_enabled(), prev_text, text_value, self.hint_text_));
	}
	if (AccessKitNode* builder = ctx.accesskit_node_builder(id))
	{
		// `WidgetInfo` only reports the generic TEXT_INPUT, so refine the role here:
		builder.set_role(self.password_ ? PASSWORD_INPUT : self.multiline_ ? MULTILINE_TEXT_INPUT : TEXT_INPUT);
		if (interactive && text.is_mutable())
		{
			builder.add_action(SET_VALUE);
			builder.add_action(REPLACE_SELECTED_TEXT);
		}
		else
		{
			// A `&str` buffer is how callers show selectable text; it cannot be typed into either.
			builder.set_read_only();
		}
	}
	update_accesskit_for_text_widget(ctx, id, has_cursor_range ? &cursor_range : null,
		ts_transform::from_translation(galley_pos.to_vec2()), galley);
	state.store(ctx, id);
	return { .response = response, .galley = galley, .galley_pos = galley_pos, .text_clip_rect = text_clip_rect, .state = state,
	         .has_cursor_range = has_cursor_range, .cursor_range = cursor_range };
}

<*
 `text`, or as many `•` as it has characters when `is_password`. A single allocation from `allocator` that the
 caller frees with `text.free(allocator)`.
*>
fn String mask_if_password(Allocator allocator, bool is_password, String text) @private
{
	if (!is_password) return text.copy(allocator);
	sz n = epaint::char_count(text);
	DString s = dstring::new_with_capacity(tmem, n * 3 + 1);
	for (sz i = 0; i < n; i++) s.append_char32(epaint::PASSWORD_REPLACEMENT_CHAR);
	return s.str_view().copy(allocator);
}

<*
 Handle this frame's events for the focused edit: cursor movement, typing, clipboard, undo/redo.
 Returns true if the text changed; `cursor_range_out` gets the new selection. Rust: the private `events` fn.
*>
fn bool TextEdit.events(&self, Ui* ui, Id id, TextEditState* state, Galley** galley, TextEditLayoutParams* params, float wrap_width,
                        CCursorRange default_cursor_range, bool owns_ime_events, CCursorRange* cursor_range_out) @private
{
	Context* ctx = ui.ctx;
	InputState* input = ctx.input();
	TextBuffer text = self.text;
	OperatingSystem os = ctx.os_;
	CCursorRange cursor_range = state.cursor.range(*galley) ?? default_cursor_range;

	// We feed state to the undoer both before and after handling input
	// so that the undoer creates automatic saves even when there are no events for a while.
	TextEditUndoer* undoer = state.undoer_mut(ctx.memory().allocator ?: mem);
	TextEditUndoState current = { cursor_range, text.as_str() };
	undoer.feed_state(input.time, &current);

	bool any_change = false;
	sz n_events = input.events.len();
	for (sz ei = 0; ei < n_events && ei < input.events.len(); ei++)
	{
		Event* event = &input.events[ei];
		if (!self.event_filter_.matches(event)) continue;
		bool mutated = false;
		CCursorRange new_range;
		// What the cursor is used for after the mutation (Rust: `CursorMutation::Selection` / `ImeComposition`);
		// `keep_purpose` is Rust's `CursorMutation::ImeCompositionCursorRange`.
		TextEditCursorPurpose new_purpose = {};
		bool keep_purpose = false;

		// First handle events that only change the selection cursor, not the text:
		if (cursor_range.on_event(os, event, *galley, id, &state.cursor.h_pos)) continue;
		switch (event.kind)
		{
			case COPY:
				if (!cursor_range.is_empty() && !self.password_) ctx.copy_text(cursor_range.slice_str(text.as_str()));
			case CUT:
				if (cursor_range.is_empty()) break;
				if (!self.password_) ctx.copy_text(cursor_range.slice_str(text.as_str()));
				new_range = ccursor_range::one(text.delete_selected(&cursor_range));
				mutated = true;
			case PASTE:
				if (event.text.len == 0) break;
				new_range = ccursor_range::one(insert_replacing_selection(ctx, text, &cursor_range, event.text, self.multiline_, self.char_limit_));
				mutated = true;
			case ACCESSKIT_ACTION_REQUEST:
				AccessKitActionRequest* request = &event.accesskit;
				if (request.action != REPLACE_SELECTED_TEXT || !request.has_data || request.data.kind != VALUE) break;
				if (request.target_node != id.accesskit_id() || !request.targets_root_tree()) break;
				new_range = ccursor_range::one(insert_replacing_selection(ctx, text, &cursor_range, request.data.value, self.multiline_, self.char_limit_));
				mutated = true;
			case TEXT:
				// Newlines are handled by `Key::Enter`.
				String t = event.text;
				if (t.len == 0 || t == "\n" || t == "\r") break;
				CCursor ccursor = text.delete_selected(&cursor_range);
				text.insert_text_at(&ccursor, t, self.char_limit_);
				new_range = ccursor_range::one(ccursor);
				mutated = true;
			case KEY:
				if (!event.key.pressed) break;
				Key key = event.key.key;
				Modifiers m = event.key.modifiers;
				if (key == TAB && self.multiline_)
				{
					CCursor ccursor = text.delete_selected(&cursor_range);
					if (m.shift)
					{
						text.decrease_indentation(&ccursor);
					}
					else
					{
						text.insert_text_at(&ccursor, "\t", self.char_limit_);
					}
					new_range = ccursor_range::one(ccursor);
					mutated = true;
				}
				else if (self.has_return_key && key == self.return_key_.logical_key && m.matches_logically(self.return_key_.modifiers))
				{
					if (!self.multiline_)
					{
						ctx.memory().surrender_focus(id); // End input with enter
						ei = n_events; // break
						break;
					}
					CCursor ccursor = text.delete_selected(&cursor_range);
					text.insert_text_at(&ccursor, "\n", self.char_limit_);
					new_range = ccursor_range::one(ccursor);
					mutated = true;
				}
				else if ((m.matches_logically(modifiers::COMMAND) && key == Y)
					|| (m.matches_logically({ .shift = true, .command = true }) && key == Z))
				{
					current = { cursor_range, text.as_str() };
					if (try redo = undoer.redo(&current))
					{
						text.replace_with(redo.text);
						new_range = redo.cursor;
						mutated = true;
					}
				}
				else if (key == Z && m.matches_logically(modifiers::COMMAND))
				{
					current = { cursor_range, text.as_str() };
					if (try undo = undoer.undo(&current))
					{
						text.replace_with(undo.text);
						new_range = undo.cursor;
						mutated = true;
					}
				}
				else if (try r = check_for_mutating_key_press(os, &cursor_range, text, *galley, m, key))
				{
					new_range = r;
					mutated = true;
				}
			case IME:
				if (!owns_ime_events) break;
				// Both `ImeEvent::Preedit("")` and `ImeEvent::Commit("")` might be emitted from different
				// integrations to signify that the current IME composition should be cleared.
				// (The term "pre-edit text" is used by X11 and Wayland, and we use it in the same manner.)
				ImeEvent* ime = &event.ime;
				switch (ime.kind)
				{
					case ENABLED:
					case DISABLED:
						break;
					case PREEDIT:
					case COMMIT:
						// Ignore `Preedit`/`Commit` events with empty text when there is no active IME composition:
						// some integrations emit them when there is none (e.g. winit on Wayland), and they would
						// clear any selected text.
						if (ime.text.len == 0 && !state.cursor_purpose.is_ime_composition()) break;
						if (ime.text == "\n" || ime.text == "\r") break;
						// Clear the pre-edit text:
						CCursor ccursor = text.delete_selected(&cursor_range);
						if (ime.kind == COMMIT)
						{
							state.cursor_purpose = {};
							if (ime.text.len > 0) text.insert_text_at(&ccursor, ime.text, self.char_limit_);
							new_range = ccursor_range::one(ccursor);
						}
						else if (ime.text.len == 0)
						{
							new_range = ccursor_range::one(ccursor);
						}
						else
						{
							CCursor start_cursor = ccursor;
							text.insert_text_at(&ccursor, ime.text, self.char_limit_);
							new_range = ccursor_range::two(start_cursor, ccursor);
							new_purpose = {
								.ime_composition = true,
								.has_active_range = ime.has_active_range,
								.active_range = { ccursor::new((sz)ime.active_range_chars_start), ccursor::new((sz)ime.active_range_chars_end) },
							};
						}
						mutated = true;
					case DELETE_SURROUNDING:
						new_range = text.delete_surrounding_chars(cursor_range, (sz)ime.before_chars, (sz)ime.after_chars);
						keep_purpose = true;
						mutated = true;
				}
			default:
				break;
		}
		if (mutated)
		{
			any_change = true;
			// Layout again to avoid frame delay, and to keep `text` and `galley` in sync.
			*galley = self.layout(ui, params, wrap_width);
			cursor_range = new_range;
			if (!keep_purpose) state.cursor_purpose = new_purpose;
		}
	}

	state.cursor.set_char_range(&cursor_range);
	current = { cursor_range, text.as_str() };
	undoer.feed_state(input.time, &current);
	*cursor_range_out = cursor_range;
	return any_change;
}

<*
 Replace the selection with `text_to_insert`, the way a paste does: single-line fields turn newlines into
 spaces, and `char_limit` is respected. Returns the cursor after the insertion.
*>
fn CCursor insert_replacing_selection(Context* ctx, TextBuffer text, CCursorRange* cursor_range, String text_to_insert, bool multiline, sz char_limit) @private
{
	CCursor ccursor = text.delete_selected(cursor_range);
	if (multiline)
	{
		text.insert_text_at(&ccursor, text_to_insert, char_limit);
		return ccursor;
	}
	char[] single_line = text_to_insert.copy(ctx.frame_alloc);
	foreach (&c : single_line) if (*c == '\r' || *c == '\n') *c = ' ';
	text.insert_text_at(&ccursor, (String)single_line, char_limit);
	return ccursor;
}

<* The text of the last SET_VALUE request for the widget `id` this frame, if any. Rust: `accesskit_set_text_request`. *>
fn String? accesskit_set_text_request(Ui* ui, Id id) @private
{
	String? result = NOT_FOUND~;
	foreach (request : ui.ctx.input().accesskit_action_requests(id, SET_VALUE))
	{
		if (request.has_data && request.data.kind == VALUE) result = request.data.value;
	}
	return result;
}

<* No key press that mutates the text (Rust: `None`). *>
excuse NOT_A_MUTATING_KEY;

<* Handle keys that delete text (backspace, delete, emacs-style ctrl keys). Rust: `check_for_mutating_key_press`. *>
fn CCursorRange? check_for_mutating_key_press(OperatingSystem os, CCursorRange* cursor_range, TextBuffer text, Galley* galley, Modifiers modifiers, Key key) @private
{
	switch (key)
	{
		case BACKSPACE:
			CCursor ccursor;
			if (modifiers.mac_cmd)
			{
				ccursor = text.delete_paragraph_before_cursor(galley, cursor_range);
			}
			else if (try cursor = cursor_range.single())
			{
				// alt on mac, ctrl on windows
				ccursor = (modifiers.alt || modifiers.ctrl) ? text.delete_previous_word(cursor) : text.delete_previous_char(cursor);
			}
			else
			{
				ccursor = text.delete_selected(cursor_range);
			}
			return ccursor_range::one(ccursor);
		case DELETE:
			if (modifiers.shift && os == WINDOWS) return NOT_A_MUTATING_KEY~;
			CCursor ccursor;
			if (modifiers.mac_cmd)
			{
				ccursor = text.delete_paragraph_after_cursor(galley, cursor_range);
			}
			else if (try cursor = cursor_range.single())
			{
				ccursor = (modifiers.alt || modifiers.ctrl) ? text.delete_next_word(cursor) : text.delete_next_char(cursor);
			}
			else
			{
				ccursor = text.delete_selected(cursor_range);
			}
			ccursor.prefer_next_row = true;
			return ccursor_range::one(ccursor);
		case H:
			if (!modifiers.ctrl) return NOT_A_MUTATING_KEY~;
			return ccursor_range::one(text.delete_previous_char(cursor_range.primary));
		case K:
			if (!modifiers.ctrl) return NOT_A_MUTATING_KEY~;
			return ccursor_range::one(text.delete_paragraph_after_cursor(galley, cursor_range));
		case U:
			if (!modifiers.ctrl) return NOT_A_MUTATING_KEY~;
			return ccursor_range::one(text.delete_paragraph_before_cursor(galley, cursor_range));
		case W:
			if (!modifiers.ctrl) return NOT_A_MUTATING_KEY~;
			if (try cursor = cursor_range.single()) return ccursor_range::one(text.delete_previous_word(cursor));
			return ccursor_range::one(text.delete_selected(cursor_range));
		default:
			return NOT_A_MUTATING_KEY~;
	}
}

module egui::text_edit;
import egui, emath, epaint;

<* Present on TextEdits whose buffer is not mutable, so they can be styled. Rust: `TextEdit::CLASS_READ_ONLY`. *>
const ClassName CLASS_READ_ONLY = "egui::text_edit::read_only";

<* No text edit state is stored for the id (Rust: `None`). *>
excuse NO_STATE;

<*
 A single-line text field over a `TextBuffer` or `DString*` (clips and scrolls its text). Rust: `TextEdit::singleline`.

 No newlines (`\n`) allowed. Pressing enter key will result in the TextEdit losing focus (`response.lost_focus`).
*>
macro TextEdit singleline(text) => egui::new_text_edit(egui::@text_buffer(text), false);

<*
 A TextEdit for multiple lines, over a `TextBuffer` or `DString*`. Rust: `TextEdit::multiline`.

 Pressing enter key will create a new line by default (can be changed with `TextEdit.return_key`).
*>
macro TextEdit multiline(text) => egui::new_text_edit(egui::@text_buffer(text), true);

<* The stored state of the TextEdit `id`, if any. Rust: `TextEdit::load_state`. *>
fn TextEditState? load_state(Context* ctx, Id id) => text_edit_state::load(ctx, id);

<* Store the state of the TextEdit `id`. Rust: `TextEdit::store_state`. *>
fn void store_state(Context* ctx, Id id, TextEditState state) => state.store(ctx, id);

module egui::text_edit_state;
import egui;

<* The stored state of the TextEdit `id` (a copy sharing the undoer), if any. Rust: `TextEditState::load`. *>
fn TextEditState? load(Context* ctx, Id id)
{
	TextEditState* s = ctx.memory().data.get(id, TextEditState);
	if (!s) return text_edit::NO_STATE~;
	return *s;
}

<* No selection, no undo history. Rust: `TextEditState::default()`. *>
fn TextEditState default_() => { .cursor = text_cursor_state::default_() };
