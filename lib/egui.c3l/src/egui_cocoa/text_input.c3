<*
 egui_cocoa: the IME (EguiC3View conforms to NSTextInputClient) and file drag and drop (EguiC3View is an
 NSDraggingDestination), as winit does them on macOS.

 IME (winit's `view.rs`): while the IME is allowed, a key press is handed to `interpretKeyEvents:`, which calls back
 `setMarkedText:` (preedit), `insertText:` (commit) or `doCommandBySelector:` (not text: forward the key). The key
 event itself reaches egui only when the IME did not use it. Ime::Enabled is sent with the first preedit, like winit;
 set_ime_allowed(false) sends Ime::Disabled.

 Drag and drop: a drag of files that enters the view sends one HoveredFile per file, leaving sends
 HoveredFileCancelled, and a drop sends one DroppedFile per file.
*>
module egui_cocoa @feat(MACOS);
import egui, egui_winit, egui_cocoa::objc, std::math @norecurse;

<* Where the IME is (winit's `ImeState`). *>
enum ImeState : char
{
	DISABLED,  // no IME event sent yet (or after set_ime_allowed(false))
	GROUND,    // enabled, nothing being composed
	PREEDIT,   // composing (marked text)
	COMMITTED, // the last key committed text
}

<* NSDragOperationCopy *>
const NSUInteger DRAG_OPERATION_COPY = 1;
<* NSPasteboardTypeFileURL *>
const String PASTEBOARD_TYPE_FILE_URL = "public.file-url";

const ZString TYPES_RANGE = "{_NSRange=QQ}@:";
const ZString TYPES_SET_MARKED = "v@:@{_NSRange=QQ}{_NSRange=QQ}";
const ZString TYPES_INSERT_TEXT = "v@:@{_NSRange=QQ}";
const ZString TYPES_ATTRIBUTED_SUBSTRING = "@@:{_NSRange=QQ}^{_NSRange=QQ}";
const ZString TYPES_FIRST_RECT = "{CGRect={CGPoint=dd}{CGSize=dd}}@:{_NSRange=QQ}^{_NSRange=QQ}";
const ZString TYPES_CHARACTER_INDEX = "Q@:{CGPoint=dd}";
const ZString TYPES_ID = "@@:";
const ZString TYPES_VOID = "v@:";
const ZString TYPES_VOID_SEL = "v@::";
const ZString TYPES_ULONG_ID = "Q@:@";

<* Add NSTextInputClient and the dragging destination methods to EguiC3View (called while the class is built). *>
fn void add_text_input_methods(ObjcClass cls)
{
	objc::add_protocol(cls, "NSTextInputClient");
	objc::add_method(cls, "hasMarkedText", (ObjcImp)&view_has_marked_text, TYPES_BOOL);
	objc::add_method(cls, "markedRange", (ObjcImp)&view_marked_range, TYPES_RANGE);
	objc::add_method(cls, "selectedRange", (ObjcImp)&view_selected_range, TYPES_RANGE);
	objc::add_method(cls, "setMarkedText:selectedRange:replacementRange:", (ObjcImp)&view_set_marked_text, TYPES_SET_MARKED);
	objc::add_method(cls, "unmarkText", (ObjcImp)&view_unmark_text, TYPES_VOID);
	objc::add_method(cls, "validAttributesForMarkedText", (ObjcImp)&view_valid_attributes, TYPES_ID);
	objc::add_method(cls, "attributedSubstringForProposedRange:actualRange:", (ObjcImp)&view_attributed_substring, TYPES_ATTRIBUTED_SUBSTRING);
	objc::add_method(cls, "insertText:replacementRange:", (ObjcImp)&view_insert_text, TYPES_INSERT_TEXT);
	objc::add_method(cls, "insertText:", (ObjcImp)&view_insert_text_plain, TYPES_VOID_ID);
	objc::add_method(cls, "characterIndexForPoint:", (ObjcImp)&view_character_index, TYPES_CHARACTER_INDEX);
	objc::add_method(cls, "firstRectForCharacterRange:actualRange:", (ObjcImp)&view_first_rect, TYPES_FIRST_RECT);
	objc::add_method(cls, "doCommandBySelector:", (ObjcImp)&view_do_command, TYPES_VOID_SEL);
	// NSDraggingDestination
	objc::add_method(cls, "draggingEntered:", (ObjcImp)&view_dragging_entered, TYPES_ULONG_ID);
	objc::add_method(cls, "draggingUpdated:", (ObjcImp)&view_dragging_updated, TYPES_ULONG_ID);
	objc::add_method(cls, "draggingExited:", (ObjcImp)&view_dragging_exited, TYPES_VOID_ID);
	objc::add_method(cls, "prepareForDragOperation:", (ObjcImp)&view_yes_id_drag, TYPES_BOOL_ID);
	objc::add_method(cls, "performDragOperation:", (ObjcImp)&view_perform_drag, TYPES_BOOL_ID);
}

<* The Window of an EguiC3View (null after destroy). *>
macro Window* view_window(ObjcId view) => (Window*)objc::get_ptr_ivar(view, g_view_ivar_offset);

<* The plain NSString of an NSString or NSAttributedString argument. *>
fn ObjcId plain_string(ObjcId string) @local
{
	if (!string) return null;
	ObjcClass attributed = objc::@class("NSAttributedString");
	if (attributed && objc::msg(MsgBoolId, string, "isKindOfClass:", attributed)) return objc::msg(MsgId, string, "string");
	return string;
}

fn bool view_has_marked_text(ObjcId self, ObjcSel cmd) @local
{
	Window* w = view_window(self);
	return w && w.marked_len > 0;
}

fn NSRange view_marked_range(ObjcId self, ObjcSel cmd) @local
{
	Window* w = view_window(self);
	if (w && w.marked_len) return { 0, w.marked_len };
	return { objc::NS_NOT_FOUND, 0 };
}

fn NSRange view_selected_range(ObjcId self, ObjcSel cmd) @local => { objc::NS_NOT_FOUND, 0 };

<* setMarkedText:selectedRange:replacementRange: the IME shows (or clears) its preedit. *>
fn void view_set_marked_text(ObjcId self, ObjcSel cmd, ObjcId string, NSRange selected, NSRange replacement) @local
{
	Window* w = view_window(self);
	if (!w) return;
	ObjcId s = plain_string(string);
	w.marked_len = s ? objc::msg(MsgULong, s, "length") : 0;
	if (!w.ime_allowed) return;
	if (w.ime_state == DISABLED) w.send(window_event::ime({ .kind = ENABLED }));
	w.ime_state = w.marked_len ? ImeState.PREEDIT : ImeState.GROUND;
	ZString utf8 = s ? objc::msg(MsgZString, s, "UTF8String") : null;
	String text = utf8 ? utf8.str_view() : "";
	Ime ime = { .kind = PREEDIT, .text = text };
	if (text.len)
	{
		NSUInteger start = selected.location == objc::NS_NOT_FOUND ? w.marked_len : selected.location;
		ime.has_cursor = true;
		ime.cursor = { objc::utf8_offset_of(s, start), objc::utf8_offset_of(s, start + selected.length) };
	}
	w.send(window_event::ime(ime));
}

<* unmarkText: the composition was abandoned. *>
fn void view_unmark_text(ObjcId self, ObjcSel cmd) @local
{
	Window* w = view_window(self);
	if (w) w.unmark_text(false);
}

fn ObjcId view_valid_attributes(ObjcId self, ObjcSel cmd) @local => objc::msg(MsgId, objc::@class("NSArray"), "array");
fn ObjcId view_attributed_substring(ObjcId self, ObjcSel cmd, NSRange range, NSRange* actual) @local => null;
fn NSUInteger view_character_index(ObjcId self, ObjcSel cmd, NSPoint point) @local => objc::NS_NOT_FOUND;

<* insertText:replacementRange: commits the marked text (text inserted without a composition is the key's own text). *>
fn void view_insert_text(ObjcId self, ObjcSel cmd, ObjcId string, NSRange replacement) @local
{
	Window* w = view_window(self);
	if (!w) return;
	ObjcId s = plain_string(string);
	ZString utf8 = s ? objc::msg(MsgZString, s, "UTF8String") : null;
	String text = utf8 ? utf8.str_view() : "";
	bool is_control = text.len && (text[0] < 0x20 || text[0] == 0x7F);
	if (w.marked_len && w.ime_allowed && !is_control)
	{
		w.send(window_event::ime({ .kind = PREEDIT, .text = "" }));
		w.send(window_event::ime({ .kind = COMMIT, .text = text }));
		w.ime_state = COMMITTED;
	}
}

fn void view_insert_text_plain(ObjcId self, ObjcSel cmd, ObjcId string) @local
{
	view_insert_text(self, cmd, string, { objc::NS_NOT_FOUND, 0 });
}

<* doCommandBySelector: the key is a command, not text: egui gets the key event (and AppKit does not beep). *>
fn void view_do_command(ObjcId self, ObjcSel cmd, ObjcSel command) @local
{
	Window* w = view_window(self);
	if (!w) return;
	w.forward_key = true;
	if (w.marked_len && w.ime_state == PREEDIT) w.ime_state = GROUND;
}

<* firstRectForCharacterRange:actualRange: where the candidate window goes: the IME cursor area, in screen points. *>
fn NSRect view_first_rect(ObjcId self, ObjcSel cmd, NSRange range, NSRange* actual) @local
{
	Window* w = view_window(self);
	if (!w || !w.ns_window) return {};
	if (actual) *actual = range;
	NSRect r = ime_rect_in_view(w.ime_area_pos, w.ime_area_size, w.scale, w.size_points.y);
	NSRect in_window = objc::msg_rect_args(MsgRectRectId, self, "convertRect:toView:", r, (ObjcId)null);
	return objc::msg_rect_args(MsgRectRect, w.ns_window, "convertRectToScreen:", in_window);
}

<*
 The IME cursor area (physical pixels from the content area's top-left) as a rectangle in the view's coordinates
 (points, origin at the bottom-left).
*>
fn NSRect ime_rect_in_view(int[<2>] position, uint[<2>] size, double scale, double view_height)
{
	double s = scale > 0 ? scale : 1;
	double w = size.x / s;
	double h = size.y / s;
	return { { position.x / s, view_height - position.y / s - h }, { w, h } };
}

<* Clear the marked text; `discard` also tells the input context (set_ime_allowed(false)). Sends an empty preedit. *>
fn void Window.unmark_text(&self, bool discard)
{
	self.marked_len = 0;
	if (discard && self.ns_view)
	{
		ObjcId context = objc::msg(MsgId, self.ns_view, "inputContext");
		if (context) objc::msg(MsgVoid, context, "discardMarkedText");
	}
	if (self.ime_allowed && self.ime_state != DISABLED)
	{
		self.send(window_event::ime({ .kind = PREEDIT, .text = "" }));
		self.ime_state = GROUND;
	}
}

<*
 EguiC3View keyDown: with the IME allowed, let the input method see the key first (interpretKeyEvents:), then send
 the key to egui unless the IME used it (winit's `key_down`).
*>
fn void view_key_down(ObjcId self, ObjcSel cmd, ObjcId event) @private
{
	Window* w = view_window(self);
	if (!w || !w.pending_key || w.pending_key != event) return;
	w.pending_key = null;
	ImeState old = w.ime_state;
	w.forward_key = false;
	ObjcId events = objc::msg(MsgIdId, objc::@class("NSArray"), "arrayWithObject:", event);
	objc::msg(MsgVoidId, self, "interpretKeyEvents:", events);
	if (w.ime_state == COMMITTED) w.marked_len = 0;
	if (ime_key_reaches_app(old, &w.ime_state, w.forward_key)) w.on_key(event, true);
}

<*
 After interpretKeyEvents: should the key event go to the app? (winit: unless the IME composed or committed with it,
 or doCommandBySelector: asked to forward it.) A COMMITTED state is consumed (back to GROUND).
*>
fn bool ime_key_reaches_app(ImeState old, ImeState* state, bool forward_key)
{
	bool had_ime_input;
	switch (*state)
	{
		case COMMITTED:
			*state = GROUND;
			had_ime_input = true;
		case PREEDIT:
			had_ime_input = true;
		default:
			had_ime_input = old != *state;
	}
	return !had_ime_input || forward_key;
}

<*
 Enable or disable the IME. Disabling discards a composition and sends Ime::Disabled (if Ime::Enabled was sent);
 enabling takes effect with the next key (Ime::Enabled comes with the first preedit, as in winit).
*>
fn void Window.set_ime_allowed(&self, bool allowed) @dynamic
{
	if (self.ime_allowed == allowed) return;
	if (!allowed)
	{
		if (self.marked_len) self.unmark_text(true);
		self.ime_allowed = false;
		if (self.ime_state != DISABLED)
		{
			self.ime_state = DISABLED;
			self.send(window_event::ime({ .kind = DISABLED }));
		}
		return;
	}
	self.ime_allowed = true;
}

<* Where the candidate window should go (physical pixels relative to the content area). *>
fn void Window.set_ime_cursor_area(&self, int[<2>] position, uint[<2>] size) @dynamic
{
	if (self.ime_area_pos == position && self.ime_area_size == size) return;
	self.ime_area_pos = position;
	self.ime_area_size = size;
	if (!self.ns_view || !self.ime_allowed) return;
	ObjcId context = objc::msg(MsgId, self.ns_view, "inputContext");
	if (context) objc::msg(MsgVoid, context, "invalidateCharacterCoordinates");
}

// ---- NSDraggingDestination

<* Call `each` with the path of every file URL on a dragging pasteboard; returns their number. *>
macro usz @dragged_paths(ObjcId info; @each(String path))
{
	if (!info) return 0;
	ObjcId pb = objc::msg(MsgId, info, "draggingPasteboard");
	if (!pb) return 0;
	ObjcId classes = objc::msg(MsgIdId, objc::@class("NSArray"), "arrayWithObject:", (ObjcId)objc::@class("NSURL"));
	ObjcId urls = objc::msg(MsgIdIdId, pb, "readObjectsForClasses:options:", classes, (ObjcId)null);
	if (!urls) return 0;
	usz n;
	NSUInteger count = objc::msg(MsgULong, urls, "count");
	for (NSUInteger i = 0; i < count; i++)
	{
		ObjcId url = objc::msg(MsgIdLong, urls, "objectAtIndex:", (NSInteger)i);
		if (!url || !objc::msg(MsgBool, url, "isFileURL")) continue;
		ObjcId path = objc::msg(MsgId, url, "path");
		ZString utf8 = path ? objc::msg(MsgZString, path, "UTF8String") : null;
		if (!utf8) continue;
		@each(utf8.str_view());
		n++;
	}
	return n;
}

<* draggingEntered: hover the files (HoveredFile each); refuse a drag without files. *>
fn NSUInteger view_dragging_entered(ObjcId self, ObjcSel cmd, ObjcId info) @local
{
	Window* w = view_window(self);
	if (!w) return 0;
	usz n = @dragged_paths(info; String path)
	{
		w.send(window_event::hovered_file(path));
	};
	w.drag_has_files = n > 0;
	return w.drag_has_files ? DRAG_OPERATION_COPY : 0;
}

fn NSUInteger view_dragging_updated(ObjcId self, ObjcSel cmd, ObjcId info) @local
{
	Window* w = view_window(self);
	return w && w.drag_has_files ? DRAG_OPERATION_COPY : 0;
}

<* draggingExited: the drag left without a drop (HoveredFileCancelled). *>
fn void view_dragging_exited(ObjcId self, ObjcSel cmd, ObjcId info) @local
{
	Window* w = view_window(self);
	if (!w) return;
	if (w.drag_has_files) w.send(window_event::hovered_file_cancelled());
	w.drag_has_files = false;
}

fn bool view_yes_id_drag(ObjcId self, ObjcSel cmd, ObjcId info) @local => true;

<* performDragOperation: one DroppedFile per file. *>
fn bool view_perform_drag(ObjcId self, ObjcSel cmd, ObjcId info) @local
{
	Window* w = view_window(self);
	if (!w) return false;
	usz n = @dragged_paths(info; String path)
	{
		w.send(window_event::dropped_file(path));
	};
	w.drag_has_files = false;
	return n > 0;
}

<* Accept file drags on the content view or not (ViewportBuilder.drag_and_drop). *>
fn void Window.set_drag_and_drop(&self, bool enabled)
{
	if (!self.ns_view) return;
	void* pool = objc::pool_push();
	defer objc::pool_pop(pool);
	if (enabled)
	{
		ObjcId types = objc::msg(MsgIdId, objc::@class("NSArray"), "arrayWithObject:", objc::ns_string(PASTEBOARD_TYPE_FILE_URL));
		objc::msg(MsgVoidId, self.ns_view, "registerForDraggedTypes:", types);
	}
	else
	{
		objc::msg(MsgVoid, self.ns_view, "unregisterDraggedTypes");
	}
}
