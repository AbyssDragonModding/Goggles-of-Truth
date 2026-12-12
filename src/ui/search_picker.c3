// goggles::ui::search_picker: a drop-down whose list you can search (the SearchPicker widget of widgets.xml; Zig
// src/ui/SearchPicker.zig). Why not Raven's ComboBox: the Raven library has no searchable drop-down.
//
// The picker shows like a drop-down: a field with the chosen row and a ▾. Clicking it opens the shared `Popup` right
// under it: a search field (with the keyboard focus) over the list. When the window has no room for it under the field,
// it opens above instead, flipped: the search field next to the field, the list over the search field. Typing narrows
// the list as you type, Up and Down move in it, Enter or a click picks a row and closes the popup, Escape or a click
// outside closes it. An editable picker also takes a typed text that is no row (Enter), for names the list doesn't
// know.
//
// The popup's list is virtual (Raven asks for the rows it shows), so lists of thousands of rows stay fast. The popup
// is made once from widgets.xml's SearchPopup (a widget made while the window runs, as AGENTS.md allows).
//
// Elm split (AGENTS.md section 4):
//   Model   SearchPicker's `chosen` and `typed`, and the Popup's `visible` rows.
//   Update  the pure functions below (`collect_visible_rows`, `row_to_select`, `row_after_arrow_key`,
//           `enter_choice`, `popup_placement`) and `SearchPicker.set_choice`; none of them calls Raven, so the
//           tests run them without a window.
//   View    `SearchPicker.field_view` (what the field shows) and the methods that hand it to Raven (`show_choice`,
//           `Popup.open`, `Popup.refilter`).
//
// Differences from Zig: Zig's optional indexes (`?usize`) are `usz` with `NOTHING_CHOSEN` for null, and the optional
// "none" label a ZString that is null for none. The typed text is a DString (zero-terminated when shown), so showing
// it needs no copy. `Popup.init` fails with `POPUP_NOT_MADE` as Zig's `error.PopupNotMade`.
module goggles::ui::search_picker;
import std::collections::list, raven, goggles::ui::themes;

<* widgets.xml's SearchPopup couldn't be made (Zig error.PopupNotMade). *>
excuse POPUP_NOT_MADE;

<* the space between the field and its popup *>
const float POPUP_GAP = 2.0f;
<* widgets.xml's SearchPopup: its padding, the search field, the spacing and the list's MinHeight (260) *>
const float POPUP_USUAL_HEIGHT = 330.0f;

<* the row standing for "none" in the popup's rows (Zig none_row) *>
const usz NONE_ROW = usz::max;
<* `SearchPicker.chosen` when no row is picked (Zig null) *>
const usz NOTHING_CHOSEN = usz::max;

<* What a picker calls after the user picks a row or enters a text, with the context given to `bind`. *>
alias PickerChangedCallback = fn void(void* context);

struct SearchPicker
{
	Widget face;
	Label label;
	ZString placeholder;
	<* shown first and meaning "none" (null: no such row) *>
	ZString none_label;
	<* a typed text that is no row is kept (Enter in the popup) *>
	bool editable;
	ZString[] labels;
	<* what each row stands for (the plan's name for it), index for index with `labels` *>
	String[] values;
	<* the picked row's source index (NOTHING_CHOSEN: none, nothing, or a typed text) *>
	usz chosen;
	<* an editable picker's typed text (owned; empty when a row is picked) *>
	DString typed;
	alloc::Allocator allocator;
	Popup* popup;
	<* called after the user picks a row or enters a text (with `context`) *>
	PickerChangedCallback on_change;
	void* context;
}

<* Zig SearchPicker.init. `none_label` is null when the picker has no "none" row. *>
fn void SearchPicker.init(&self, alloc::Allocator allocator, Widget face, Label label, ZString placeholder, ZString none_label,
	bool editable)
{
	*self = {
		.face = face,
		.label = label,
		.placeholder = placeholder,
		.none_label = none_label,
		.editable = editable,
		.chosen = NOTHING_CHOSEN,
		.allocator = allocator,
	};
	self.typed.init(allocator);
}

<* Connects the field to the shared popup. `self` must stay where it is from now on. *>
fn void SearchPicker.bind(&self, Popup* popup, void* context, PickerChangedCallback on_change)
{
	self.popup = popup;
	self.context = context;
	self.on_change = on_change;
	self.face.set_event_callback(&on_face_event, self);
	self.show_choice();
}

fn void SearchPicker.free(&self)
{
	self.typed.free();
}

<* New rows (the strings stay the caller's): nothing is picked. *>
fn void SearchPicker.set_items(&self, ZString[] labels, String[] values)
{
	assert(labels.len == values.len);
	self.labels = labels;
	self.values = values;
	self.clear();
}

<* Nothing picked, nothing typed. *>
fn void SearchPicker.clear(&self)
{
	self.set_choice(NOTHING_CHOSEN, "");
	self.show_choice();
}

<* The picked row's value, or NOTHING_PICKED (Zig null). *>
fn String? SearchPicker.selected(&self)
{
	if (self.chosen == NOTHING_CHOSEN) return NOTHING_PICKED~;
	return self.values[self.chosen];
}

<* No row is picked (SearchPicker.selected; Zig null). *>
excuse NOTHING_PICKED;

<* The picked row's source index, or NOTHING_CHOSEN. *>
fn usz SearchPicker.chosen_index(&self) => self.chosen;

<* An editable picker's typed text, trimmed ("" when a row is picked or nothing was typed). *>
fn String SearchPicker.typed_text(&self) => self.typed.str_view().trim(" \t");

<* The source index of the row whose value is `value` (the first one; exact bytes), or NOTHING_CHOSEN. *>
fn usz SearchPicker.index_of_value(&self, String value)
{
	foreach (index, row_value : self.values)
	{
		if (row_value == value) return (usz)index;
	}
	return NOTHING_CHOSEN;
}

<* Picks the row whose value is `value` (from code: the change callback isn't called). False when there is none. *>
fn bool SearchPicker.select(&self, String value)
{
	usz index = self.index_of_value(value);
	if (index == NOTHING_CHOSEN) return false;
	self.pick(index);
	return true;
}

<* Picks source row `index`, or none (NOTHING_CHOSEN), from code. *>
fn void SearchPicker.pick(&self, usz index)
{
	self.set_choice(index, "");
	self.show_choice();
}

<* Update: the picked row (NOTHING_CHOSEN: none) and the typed text, kept as a copy. *>
fn void SearchPicker.set_choice(&self, usz index, String typed)
{
	self.chosen = index;
	self.typed.clear();
	self.typed.append_string(typed);
}

<* Sets the field's text colour again after the window's theme changed. *>
fn void SearchPicker.refresh_colors(&self)
{
	self.show_choice();
}

<* What the field shows: its text, and whether that is the placeholder (drawn in the placeholder colour). *>
struct FieldView
{
	ZString text;
	bool is_placeholder;
}

<* View: the chosen row, the typed text, the "none" row, or the placeholder. *>
fn FieldView SearchPicker.field_view(&self)
{
	if (self.chosen != NOTHING_CHOSEN) return { self.labels[self.chosen], false };
	if (self.typed.len() > 0) return { self.typed.zstr_view(), false };
	if (self.none_label) return { self.none_label, false };
	return { self.placeholder, true };
}

<* Shows `field_view` in the field. A choice is drawn in the theme's text colour (the placeholder's colour is removed). *>
fn void SearchPicker.show_choice(&self)
{
	FieldView view = self.field_view();
	self.label.set_text(view.text);
	if (view.is_placeholder)
	{
		themes::Color placeholder_color = themes::code_colors().placeholder;
		self.label.set_color(placeholder_color.r, placeholder_color.g, placeholder_color.b, placeholder_color.a);
	}
	else
	{
		self.label.clear_color(ColorRole.TEXT);
	}
}

<* A click on the field opens the popup under it. *>
fn CInt on_face_event(Id widget, Event* event, void* user_data) @private
{
	SearchPicker* self = user_data;
	if (event.type != EventType.MOUSE_DOWN || event.button != MouseButton.LEFT) return raven::FALSE;
	if (self.popup) self.popup.open(self);
	return raven::TRUE;
}

<* Called by the popup when the user picked a row (`index`; NOTHING_CHOSEN: the none row) or entered `typed`. *>
fn void SearchPicker.finish(&self, usz index, String typed)
{
	self.set_choice(index, index == NOTHING_CHOSEN ? typed : "");
	self.show_choice();
	if (self.on_change) self.on_change(self.context);
}

// ---------------------------------------------------------------------------------------------------------------
// The pure parts of the popup (no Raven): which rows it lists, which is selected, keys, and where it opens.
// ---------------------------------------------------------------------------------------------------------------

<* Zig std.ascii.findIgnoreCase(haystack, needle) != null: `needle` occurs in `haystack`, ignoring ASCII case. *>
fn bool contains_ignore_case(String haystack, String needle)
{
	if (needle.len > haystack.len) return false;
	for (usz start = 0; start + needle.len <= haystack.len; start++)
	{
		bool same = true;
		for (usz k = 0; k < needle.len; k++)
		{
			if (ascii::to_lower(haystack[start + k]) != ascii::to_lower(needle[k]))
			{
				same = false;
				break;
			}
		}
		if (same) return true;
	}
	return false;
}

<*
 The rows `filter` leaves (its spaces and tabs at either end trimmed): every label containing it in any case, or
 every label when it is empty, with the none row (NONE_ROW) first when the picker has one and the filter is empty.
 `visible` is emptied first.
*>
fn void collect_visible_rows(List{usz}* visible, ZString[] labels, bool has_none_row, String filter)
{
	visible.clear();
	String text = filter.trim(" \t");
	if (has_none_row && text.len == 0) visible.push(NONE_ROW);
	foreach (index, label : labels)
	{
		if (text.len > 0 && !contains_ignore_case(label.str_view(), text)) continue;
		visible.push((usz)index);
	}
}

<*
 The row to select after filtering: the picked row (`chosen`), or the none row when nothing is picked or typed;
 otherwise the first row when the filter isn't empty, else none (-1).
*>
fn CInt row_to_select(usz[] visible, usz chosen, bool typed_is_empty, String filter)
{
	CInt row = visible.len > 0 && filter.trim(" \t").len > 0 ? 0 : -1;
	foreach (index, source : visible)
	{
		bool is_picked = chosen != NOTHING_CHOSEN ? source == chosen : (source == NONE_ROW && typed_is_empty);
		if (is_picked) row = (CInt)index;
	}
	return row;
}

<* Up or Down from `row` in a list of `count` rows (count > 0): kept inside the list. *>
fn CInt row_after_arrow_key(CInt row, CInt count, bool down)
{
	return down ? min(row + 1, count - 1) : max(row - 1, 0);
}

enum EnterChoice
{
	NOTHING,
	SELECTED_ROW,
	TYPED_TEXT,
}

<* Enter: the selected row; with nothing selected, an editable picker takes the typed text (when not blank). *>
fn EnterChoice enter_choice(CInt selected_row, usz row_count, bool editable, String text)
{
	if (selected_row >= 0 && (usz)selected_row < row_count) return SELECTED_ROW;
	if (editable && text.trim(" \t").len > 0) return TYPED_TEXT;
	return NOTHING;
}

struct PopupPlacement
{
	<* flipped: the list first, the search field last *>
	bool opens_above;
	float y;
}

<*
 Where the popup opens for a field at `field_y` (`field_height` high): under the field when it fits there; otherwise
 above when it fits there, or else on the roomier side. Above, it never starts above the window. A window height of
 0 (its content unknown) always opens it under the field.
*>
fn PopupPlacement popup_placement(float field_y, float field_height, float popup_height, float window_height)
{
	float below_y = field_y + field_height + POPUP_GAP;
	float above_y = field_y - POPUP_GAP - popup_height;
	float room_below = window_height - below_y;
	float room_above = field_y - POPUP_GAP;
	bool opens_above = window_height > 0 && room_below < popup_height
		&& (room_above >= popup_height || room_above > room_below);
	return { opens_above, opens_above ? max(above_y, 0.0f) : below_y };
}

// ---------------------------------------------------------------------------------------------------------------
// The popup
// ---------------------------------------------------------------------------------------------------------------

<* The one popup every picker opens: a search field over the list, under the clicked field (or flipped above it). *>
struct Popup
{
	alloc::Allocator allocator;
	Window window;
	Widget content;
	TextInput input;
	ListView list;
	<* the box holding the search field and the list (their order flips with the popup) *>
	Widget stack;
	<* open above the field: the list first, the search field last *>
	bool flipped;
	<* the picker the popup is open for *>
	SearchPicker* owner;
	<* the source index of each row shown (NONE_ROW for the none row) *>
	List{usz} visible;
	<* set while the field or list is changed from code, so their callbacks don't run *>
	bool syncing;
}

<* Makes the popup's widgets from widgets.xml's SearchPopup (registered before the window's layout). *>
fn void? Popup.init(&self, alloc::Allocator allocator, Window window)
{
	const ZString SEARCH_POPUP_XML = "<SearchPopup InputName=\"search_popup_input\" ListName=\"search_popup_list\"/>";
	Widget? created = raven::widget_create_from_xml(SEARCH_POPUP_XML, (usz)SEARCH_POPUP_XML.len());
	if (catch created) return POPUP_NOT_MADE~;
	Widget content = created;
	Widget input = content.find("search_popup_input");
	if (input == raven::INVALID_ID || input.get_type() != WidgetType.TEXT_INPUT) return POPUP_NOT_MADE~;
	Widget list = content.find("search_popup_list");
	if (list == raven::INVALID_ID || list.get_type() != WidgetType.LIST_VIEW) return POPUP_NOT_MADE~;
	Widget stack = input.get_parent();
	if (stack == raven::INVALID_ID) return POPUP_NOT_MADE~;
	*self = {
		.allocator = allocator,
		.window = window,
		.content = content,
		.input = (TextInput)input,
		.list = (ListView)list,
		.stack = stack,
	};
	self.visible.init(allocator);
}

<* Connects the popup's field and list. `self` must stay where it is from now on. *>
fn void Popup.bind(&self)
{
	self.input.set_changed_callback(&on_typed, self);
	self.input.set_committed_callback(&on_enter, self);
	self.input.set_event_callback(&on_key, self);
	self.list.set_selection_changed_callback(&on_row_clicked, self);
}

fn void Popup.free(&self)
{
	self.visible.free();
}

<*
 Opens under `picker`'s field (above it, flipped, when the window has no room under it), as wide as it, with every
 row listed and the picked one selected.
*>
fn void Popup.open(&self, SearchPicker* picker)
{
	self.owner = picker;
	float field_x, field_y, field_width, field_height;
	picker.face.get_rect(&field_x, &field_y, &field_width, &field_height);
	self.content.set_min_size(field_width, 0);
	self.syncing = true;
	self.input.set_text(picker.typed.zstr_view());
	self.syncing = false;
	self.refilter(picker.typed.str_view());
	float popup_height = self.height();
	float window_height = 0;
	Widget root = self.window.get_content();
	if (root != raven::INVALID_ID)
	{
		float root_x, root_y, root_width;
		root.get_rect(&root_x, &root_y, &root_width, &window_height);
	}
	PopupPlacement placement = popup_placement(field_y, field_height, popup_height, window_height);
	self.set_flipped(placement.opens_above);
	raven::popup_open(self.window, self.content, field_x, placement.y, &on_closed, self);
	self.input.focus();
}

<* The popup's height: as laid out, or its usual height before it was ever shown. *>
fn float Popup.height(&self)
{
	float desired_width, desired_height;
	self.content.get_desired_size(&desired_width, &desired_height);
	return desired_height > 0 ? desired_height : POPUP_USUAL_HEIGHT;
}

<* Puts the search field under the list (flipped) or over it. *>
fn void Popup.set_flipped(&self, bool flipped)
{
	if (self.flipped == flipped) return;
	self.flipped = flipped;
	self.stack.remove_child(self.input);
	self.stack.insert_child(self.input, flipped ? 1 : 0);
}

fn void Popup.close(&self)
{
	raven::popup_close(self.content, 0);
}

fn void on_closed(Id content, CInt result, void* user_data) @private
{
	Popup* self = user_data;
	self.owner = null;
}

<* The owner's rows containing `filter` (any case), the none row first; the picked row (or the first match) selected. *>
fn void Popup.refilter(&self, String filter)
{
	SearchPicker* picker = self.owner;
	if (!picker) return;
	collect_visible_rows(&self.visible, picker.labels, picker.none_label != null, filter);
	self.syncing = true;
	defer self.syncing = false;
	self.list.set_virtual_items((CInt)self.visible.len(), &row_text, self);
	CInt row = row_to_select(self.visible.array_view(), picker.chosen, picker.typed.len() == 0, filter);
	self.list.set_selected(row);
	if (row >= 0) self.list.scroll_to_item(row);
}

fn ZString row_text(Id list_view, CInt row, void* user_data) @private
{
	Popup* self = user_data;
	SearchPicker* picker = self.owner;
	if (!picker) return null;
	if (row < 0 || row >= self.visible.len()) return null;
	usz source = self.visible[row];
	if (source == NONE_ROW) return picker.none_label;
	return picker.labels[source];
}

fn void on_typed(Id text_input, ZString text, void* user_data) @private
{
	Popup* self = user_data;
	if (self.syncing) return;
	self.refilter(text.str_view());
}

<* Up and Down move in the list, Escape closes (Enter is on_enter). *>
fn CInt on_key(Id widget, Event* event, void* user_data) @private
{
	Popup* self = user_data;
	if (event.type != EventType.KEY_DOWN) return raven::FALSE;
	switch (event.key)
	{
		case Key.DOWN:
		case Key.UP:
			CInt count = (CInt)self.visible.len();
			if (count == 0) return raven::TRUE;
			CInt row = row_after_arrow_key(self.list.get_selected(), count, event.key == Key.DOWN);
			self.syncing = true;
			defer self.syncing = false;
			self.list.set_selected(row);
			self.list.scroll_to_item(row);
			return raven::TRUE;
		case Key.ESCAPE:
			self.close();
			return raven::TRUE;
		default:
			return raven::FALSE;
	}
}

<* Enter: the selected row; with nothing selected, an editable picker takes the typed text. *>
fn void on_enter(Id text_input, ZString text, void* user_data) @private
{
	Popup* self = user_data;
	SearchPicker* picker = self.owner;
	if (!picker) return;
	CInt row = self.list.get_selected();
	switch (enter_choice(row, (usz)self.visible.len(), picker.editable, text.str_view()))
	{
		case SELECTED_ROW: self.choose(picker, self.visible[row], "");
		case TYPED_TEXT: self.choose(picker, NONE_ROW, text.str_view());
		case NOTHING: break;
	}
}

fn void on_row_clicked(Id list_view, CInt row, void* user_data) @private
{
	Popup* self = user_data;
	if (self.syncing || row < 0 || row >= self.visible.len()) return;
	SearchPicker* picker = self.owner;
	if (!picker) return;
	self.choose(picker, self.visible[row], "");
}

fn void Popup.choose(&self, SearchPicker* picker, usz source, String typed)
{
	self.close();
	picker.finish(source == NONE_ROW ? NOTHING_CHOSEN : source, typed);
}
