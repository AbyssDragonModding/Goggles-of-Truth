<*
 A code completion popup over a TextEdit (egui/src/widgets/text_edit/completion.rs).

   fn Suggestion[] suggest_commands(CompletionQuery* query, void* user)
   {
       if (!query.is_at_start()) return {};
       List{Suggestion} out;
       out.tinit();
       foreach (c : (String[]){ "/help", "/clear", "/quit" }) if (c.starts_with(query.word)) out.push(suggestion::new(c));
       return out.array_view();
   }
   CompletionOutput o = completion_popup::new(ui.make_persistent_id("prompt"))
       .show(ui, text_edit::singleline(&text).hint_text("Type / for commands"), &suggest_commands);

 Deviations: suggestion content is text, not Atoms (`description` is shown after it). While the pointer is over the popup, a press that took
 focus from the TextEdit gives it back (Rust instead suspends `SurrenderFocusOn` for that frame).
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* One item in a CompletionPopup. Rust: `egui::Suggestion`. *>
struct Suggestion
{
	String insert;  // the text that replaces the current word when this suggestion is accepted
	String content_;  // what to show in the popup (default: `insert`)
	String description_;  // weak text shown after the content; empty: none
}

<* What to show in the popup instead of `insert`. Rust: `Suggestion::content`. *>
fn Suggestion Suggestion.content(self, String content) { self.content_ = content; return self; }
<* Add text after the suggestion (Rust: weak text at the far right). Rust: `Suggestion::description`. *>
fn Suggestion Suggestion.description(self, String description) { self.description_ = description; return self; }

<* What the CompletionPopup asks for suggestions for. Rust: `egui::CompletionQuery`. *>
struct CompletionQuery
{
	String text;  // the full text of the TextEdit
	String word;  // the word that ends at the cursor (see `CompletionPopup.word_boundary`)
	CharRange word_range;  // where in `text` the word is, as char indices
}

<* Is the word at the very start of the text? Rust: `CompletionQuery::is_at_start`. *>
fn bool CompletionQuery.is_at_start(&self) => self.word_range.start == 0;

<* The result of `CompletionPopup.show`. Rust: `egui::CompletionOutput`. *>
struct CompletionOutput
{
	TextEditOutput text_edit;  // the output of the wrapped TextEdit
	bool has_accepted;  // is `accepted` set (Rust: `Option`)
	Suggestion accepted;  // the suggestion accepted this frame (with Enter, Tab, or a click)
	bool is_open;  // is the popup visible?
}

<* Is `c` a word boundary? `user` is the pointer given with the function. Rust: the `word_boundary` closure. *>
alias WordBoundaryFn = fn bool(uint c, void* user);

<*
 The suggestions for `query` (allocate the slice and its strings with `tmem`); `user` is the pointer given to
 `show`. Rust: the `suggest` closure.
*>
alias SuggestFn = fn Suggestion[](CompletionQuery* query, void* user);

<* State stored between frames. *>
struct CompletionState
{
	sz selected;  // index of the selected suggestion
	<*
	 The word under the cursor when the selection was last used.
	 When the user types, the word and thus the suggestions change, and the old selection index would point at an
	 unrelated suggestion. So when the word differs from this, the selection resets to the first suggestion.
	*>
	DString selected_word;  // the word under the cursor when the selection was last used
	bool open;  // is the popup open? Updated at the end of each frame
	sz num_suggestions;  // how many suggestions the popup showed last frame
	bool has_dismissed_word;  // is `dismissed_word` set
	<*
	 The word for which the user dismissed the popup with Escape.
	 The popup stays hidden until the word changes or the TextEdit is focused again.
	*>
	DString dismissed_word;  // the word for which the user dismissed the popup with Escape
	float popup_height;  // height of the popup last frame, to place it above the TextEdit
}

<* Free the strings (called by Memory). *>
fn void CompletionState.free(&self)
{
	self.selected_word.free();
	self.dismissed_word.free();
}

<* Keys pressed while the popup was open, consumed before the TextEdit sees them. *>
struct PopupKeys @private
{
	sz down;
	sz up;
	bool accept;
	bool dismiss;
}

fn bool PopupKeys.moved_selection(&self) @private => self.down != self.up;

<*
 A code completion popup over a TextEdit: a list of suggestions for the word under the cursor. Arrow keys
 select, Enter or Tab accept, Escape closes the popup until the word changes or the TextEdit is focused again.
 Clicking a suggestion also accepts it. Keyboard focus stays in the TextEdit the whole time.
 Rust: `egui::CompletionPopup`.

 The popup starts intercepting keys the frame after it opens, so an accept key pressed in the same frame as the
 popup appears goes to the TextEdit.

   completion_popup::new(ui.make_persistent_id("prompt"))
       .show(ui, text_edit::singleline(&text), &suggest_commands);
*>
struct CompletionPopup
{
	Id id;  // given to the TextEdit, and used to store the popup state
	WordBoundaryFn is_word_boundary;  // null: whitespace
	void* word_boundary_user;  // passed to `is_word_boundary`
	RectAlign align_;  // where to place the popup relative to the TextEdit
	float max_height_;  // maximum height of the popup before it starts to scroll
	Key[] accept_keys_;  // which keys accept the selected suggestion
}

<*
 Which characters separate words? The current word is the text between the last such character and the cursor.
 Default: whitespace. Rust: `CompletionPopup::word_boundary`.
*>
fn CompletionPopup CompletionPopup.word_boundary(self, WordBoundaryFn is_word_boundary, void* user = null)
{
	self.is_word_boundary = is_word_boundary;
	self.word_boundary_user = user;
	return self;
}

<*
 Where to place the popup relative to the TextEdit. If there is no room, the vertically flipped alignment is used
 instead. Default: `TOP_START`. Rust: `CompletionPopup::align`.
*>
fn CompletionPopup CompletionPopup.align(self, RectAlign align) { self.align_ = align; return self; }
<* Maximum height of the popup before it starts to scroll (default: 200). Rust: `CompletionPopup::max_height`. *>
fn CompletionPopup CompletionPopup.max_height(self, float max_height) { self.max_height_ = max_height; return self; }
<* Which keys accept the selected suggestion (default: Enter and Tab; the slice must outlive `show`). Rust: `CompletionPopup::accept_keys`. *>
fn CompletionPopup CompletionPopup.accept_keys(self, Key[] accept_keys) { self.accept_keys_ = accept_keys; return self; }

fn bool CompletionPopup.boundary(&self, uint c) @private
	=> self.is_word_boundary ? self.is_word_boundary(c, self.word_boundary_user) : is_whitespace_char(c);

<* Data for the popup contents. *>
struct CompletionPopupCall @private
{
	Suggestion[] suggestions;
	CompletionState* state;
	PopupKeys* keys;
	float max_height;
	bool has_clicked;
	sz clicked;
}

<*
 Show the TextEdit and, when `suggest` returns anything for the word under the cursor, the popup. The TextEdit
 gets the popup's id; its event filter is kept, except that Tab and Escape are also captured while the popup is
 open. `suggest` is called once per frame, after the TextEdit has handled input. Rust: `CompletionPopup::show`.
*>
fn CompletionOutput CompletionPopup.show(&self, Ui* ui, TextEdit text_edit, SuggestFn suggest, void* user = null)
{
	Context* ctx = ui.ctx;
	Id id = self.id;
	CompletionState* state = ctx.memory().data.get_or_default(id, CompletionState);
	if (!state.selected_word) state.selected_word.init(ctx.memory().allocator ?: mem);
	if (!state.dismissed_word) state.dismissed_word.init(ctx.memory().allocator ?: mem);

	// Consume the popup keys before the TextEdit sees them.
	PopupKeys keys;
	if (state.open)
	{
		InputState* input = ctx.input();
		keys.down = consume_unmodified_key(input, ARROW_DOWN);
		keys.up = consume_unmodified_key(input, ARROW_UP);
		Key[] accept_keys = self.accept_keys_.len ? self.accept_keys_ : (Key[]){ Key.ENTER, Key.TAB };
		foreach (key : accept_keys) if (consume_unmodified_key(input, key) > 0) keys.accept = true;
		keys.dismiss = consume_unmodified_key(input, ESCAPE) > 0;
	}

	EventFilter event_filter = text_edit.get_event_filter();
	// Keep focus on Tab and Escape while the popup is open, so they can act on the popup:
	event_filter.tab = event_filter.tab || state.open;
	event_filter.escape = event_filter.escape || state.open;
	text_edit = text_edit.id(id).event_filter(event_filter);

	// Clicking on the popup shouldn't remove the focus from the text edit.
	Id popup_id = id.with("completion_popup");
	bool pointer_on_popup = false;
	if (state.open)
	{
		if (try pos = ctx.pointer_interact_pos())
		{
			if (try layer = ctx.layer_id_at(pos)) pointer_on_popup = layer.id == popup_id;
		}
	}
	bool had_focus = ctx.memory().has_focus(id);
	TextBuffer text;
	TextEditOutput output = text_edit.show_returning_text(ui, &text);
	if (pointer_on_popup && had_focus && !ctx.memory().has_focus(id)) ctx.memory().request_focus(id);
	Response response = output.response;

	String text_str = text.as_str();
	sz cursor = output.has_cursor_range ? (sz)output.cursor_range.primary.index : epaint::char_count(text_str);
	CharRange word_range = word_range_before_cursor(text_str, cursor, self.is_word_boundary, self.word_boundary_user);
	String word = text.char_range(word_range).copy(tmem);

	// Escape only hides the popup for the word it was pressed on, and only until the TextEdit is focused again:
	if (response.gained_focus() || !state.has_dismissed_word || state.dismissed_word.str_view() != word)
	{
		state.has_dismissed_word = false;
	}
	if (keys.dismiss)
	{
		state.has_dismissed_word = true;
		state.dismissed_word.clear();
		state.dismissed_word.append(word);
	}

	Suggestion[] suggestions;
	if (!state.has_dismissed_word || state.dismissed_word.str_view() != word)
	{
		CompletionQuery query = { text_str, word, word_range };
		suggestions = suggest(&query, user);
	}

	if (state.selected_word.str_view() != word)
	{
		state.selected = 0;
		state.selected_word.clear();
		state.selected_word.append(word);
	}
	if (suggestions.len > 0)
	{
		sz len = suggestions.len;
		state.selected = (state.selected + keys.down + (len - keys.up % len)) % len;
	}

	bool has_accepted = keys.accept && suggestions.len > 0;
	sz accepted_index = state.selected;

	// Don't show the popup in the frame we accept, to avoid a one-frame flash of stale suggestions:
	bool is_open = response.has_focus() && suggestions.len > 0 && !has_accepted;
	// An open popup keeps its size, so lay it out again when the number of suggestions changes:
	bool resize = is_open && state.open && suggestions.len != state.num_suggestions;
	if (resize) ctx.request_discard("CompletionPopup: number of suggestions changed");
	state.num_suggestions = suggestions.len;

	Memory* memory = ctx.memory();
	CompletionPopupCall call = { suggestions, state, &keys, self.max_height_, false, 0 };
	if (is_open)
	{
		if (!memory.is_popup_open(popup_id)) memory.open_popup(popup_id);
		float width = response.rect.width();
		Rect parent = response.rect;
		RectAlign align = self.align_;
		Rect popup_rect = align.align_rect(&parent, { width, state.popup_height }, 0.0f);
		// If there is no room, use the vertically flipped alignment instead.
		if (!ctx.screen_rect().contains_rect(popup_rect)) popup_rect = align.flipped_y().align_rect(&parent, { width, state.popup_height }, 0.0f);
		Popup popup = popup::from_response(&response).id(popup_id).width(width).at_position(popup_rect.min).close_behavior(IGNORE_CLICKS);
		if (try inner = popup.show(fn (Ui* ui, void* data) {
			CompletionPopupCall* c = data;
			scroll_area::vertical().max_height(c.max_height).show(ui, fn (Ui* ui, void* data) {
				CompletionPopupCall* c = data;
				bool pointer_moved = ui.ctx.input().pointer.is_moving();
				foreach (i, &suggestion : c.suggestions)
				{
					bool is_selected = i == c.state.selected;
					String label = suggestion.content_.len ? suggestion.content_ : suggestion.insert;
					if (suggestion.description_.len) label = ui.ctx.format("%s    %s", label, suggestion.description_);
					Response r = button::selectable(is_selected, label).with_class(completion_popup::CLASS_SUGGESTION).min_size({ ui.available_width(), 0.0f }).ui(ui);
					if (is_selected && c.keys.moved_selection()) r.scroll_to_me();
					if (r.hovered() && pointer_moved) c.state.selected = i;
					if (r.clicked())
					{
						c.has_clicked = true;
						c.clicked = i;
					}
				}
			}, c);
		}, &call))
		{
			state.popup_height = inner.response.rect.height();
		}
	}
	else if (state.open && memory.is_popup_open(popup_id))
	{
		memory.close_popup();
	}

	if (call.has_clicked)
	{
		has_accepted = true;
		accepted_index = call.clicked;
	}

	CompletionOutput out = { .text_edit = output, .is_open = is_open };
	if (has_accepted && accepted_index < suggestions.len)
	{
		Suggestion accepted = suggestions[accepted_index];
		text.delete_char_range(word_range.start, word_range.end);
		CCursor ccursor = ccursor::new(word_range.start);
		text.insert_text_at(&ccursor, accepted.insert, sz::max);

		TextEditState text_edit_state = text_edit_state::load(ctx, id) ?? text_edit_state::default_();
		CCursorRange r = ccursor_range::one(ccursor);
		text_edit_state.cursor.set_char_range(&r);
		text_edit_state.store(ctx, id);

		state.has_dismissed_word = false;
		state.selected = 0;
		out.has_accepted = true;
		out.accepted = accepted;
	}
	state.open = is_open;
	return out;
}

<*
 Consume presses of `key` with no modifiers held, returning how many there were. Unlike
 `InputState.consume_key`, this leaves e.g. Shift+Enter and Shift+ArrowDown alone, so they still reach
 the TextEdit. Rust: the private `consume_unmodified_key`.
*>
fn sz consume_unmodified_key(InputState* input, Key key)
{
	sz count;
	for (sz i = 0; i < input.events.len();)
	{
		Event* e = &input.events[i];
		if (e.kind == KEY && e.key.pressed && e.key.key == key && e.key.modifiers.is_none())
		{
			input.events.remove_at(i);
			count++;
			continue;
		}
		i++;
	}
	return count;
}

<*
 The char range of the word that ends at the char index `cursor`: from just after the last word boundary
 (`is_word_boundary`; null: whitespace) to the cursor. Rust: the private `word_range_before_cursor`.
*>
fn CharRange word_range_before_cursor(String text, sz cursor, WordBoundaryFn is_word_boundary = null, void* user = null)
{
	sz start = 0;
	sz ci = 0;
	sz i = 0;
	while (i < text.len && ci < cursor)
	{
		sz n;
		uint c = epaint::decode_utf8(text, i, &n);
		i += n;
		bool boundary = is_word_boundary ? is_word_boundary(c, user) : is_whitespace_char(c);
		ci++;
		if (boundary) start = ci;
	}
	return { (CharIndex)start, (CharIndex)cursor };
}

module egui::suggestion;
import egui;

<* A suggestion that inserts `insert`, showing it in the popup as-is. Rust: `Suggestion::new`. *>
fn Suggestion new(String insert) => { .insert = insert, .content_ = insert };

module egui::completion_popup;
import egui, emath;

<* Present on every suggestion button in the popup, so they can be styled. Rust: `CompletionPopup::CLASS_SUGGESTION`. *>
const ClassName CLASS_SUGGESTION = "egui::button::completion";

<*
 The `id` is given to the TextEdit, and is also used to store the popup state.
 It must be unique, so if you show several completion popups (e.g. one per tab), use e.g.
 `ui.make_persistent_id` rather than a constant `Id`. Rust: `CompletionPopup::new`.
*>
fn CompletionPopup new(Id id) => { .id = id, .align_ = rect_align::TOP_START, .max_height_ = 200.0f };
