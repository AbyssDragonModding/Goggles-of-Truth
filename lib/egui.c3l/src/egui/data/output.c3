<*
 egui::data::output - what egui hands back to the integration after each frame (egui/src/data/output.rs),
 plus the viewport types the integration acts on (egui/src/viewport.rs, egui/src/data/screenshot_callback.rs).

 Together with input.c3, needs emath / ecolor / epaint and accesskit (`Role`, the AccessKit tree update; aliases in egui/accesskit.c3).
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::core::dstring;

// ---------------------------------------------------------------------------------------------------------------------
// CursorIcon

<*
 A mouse cursor icon. egui emits a `CursorIcon` in `PlatformOutput` each frame as a request to the integration.
 Loosely based on <https://developer.mozilla.org/en-US/docs/Web/CSS/cursor>. Rust: `egui::CursorIcon`.
*>
enum CursorIcon : char
{
	<* Normal cursor icon, whatever that is. *>
	DEFAULT,
	<* Show no cursor. *>
	NONE,
	<* A context menu is available. *>
	CONTEXT_MENU,
	<* Question mark. *>
	HELP,
	<* Pointing hand, used for e.g. web links. *>
	POINTING_HAND,
	<* Shows that processing is being done, but that the program is still interactive. *>
	PROGRESS,
	<* Not yet ready, try later. *>
	WAIT,
	<* Hover a cell in a table. *>
	CELL,
	<* For precision work. *>
	CROSSHAIR,
	<* Text caret, e.g. "Click here to edit text". *>
	TEXT,
	<* Vertical text caret, e.g. "Click here to edit vertical text". *>
	VERTICAL_TEXT,
	<* Indicated an alias, e.g. a shortcut. *>
	ALIAS,
	<* Indicate that a copy will be made. *>
	COPY,
	<* Omnidirectional move icon (e.g. arrows in all cardinal directions). *>
	MOVE,
	<* Can't drop here. *>
	NO_DROP,
	<* Forbidden. *>
	NOT_ALLOWED,
	<* The thing you are hovering can be grabbed. *>
	GRAB,
	<* You are grabbing the thing you are hovering. *>
	GRABBING,
	<* Something can be scrolled in any direction (panned). *>
	ALL_SCROLL,
	<* Horizontal resize `-` to make something wider or more narrow (left to/from right). *>
	RESIZE_HORIZONTAL,
	<* Diagonal resize `/` (right-up to/from left-down). *>
	RESIZE_NE_SW,
	<* Diagonal resize `\` (left-up to/from right-down). *>
	RESIZE_NW_SE,
	<* Vertical resize `|` (up-down or down-up). *>
	RESIZE_VERTICAL,
	<* Resize something rightwards (e.g. when dragging the right-most edge of something). *>
	RESIZE_EAST,
	<* Resize something down and right (e.g. when dragging the bottom-right corner of something). *>
	RESIZE_SOUTH_EAST,
	<* Resize something downwards (e.g. when dragging the bottom edge of something). *>
	RESIZE_SOUTH,
	<* Resize something down and left (e.g. when dragging the bottom-left corner of something). *>
	RESIZE_SOUTH_WEST,
	<* Resize something leftwards (e.g. when dragging the left edge of something). *>
	RESIZE_WEST,
	<* Resize something up and left (e.g. when dragging the top-left corner of something). *>
	RESIZE_NORTH_WEST,
	<* Resize something up (e.g. when dragging the top edge of something). *>
	RESIZE_NORTH,
	<* Resize something up and right (e.g. when dragging the top-right corner of something). *>
	RESIZE_NORTH_EAST,
	<* Resize a column. *>
	RESIZE_COLUMN,
	<* Resize a row. *>
	RESIZE_ROW,
	<* Enhance! *>
	ZOOM_IN,
	<* Let's get a better overview. *>
	ZOOM_OUT,
}

<* Associated items of `CursorIcon` (Rust: `CursorIcon::ALL`). *>
module egui::cursor_icon;
import egui;

<* Every cursor icon. Rust: `CursorIcon::ALL`. *>
const CursorIcon[35] ALL = {
	DEFAULT, NONE, CONTEXT_MENU, HELP, POINTING_HAND, PROGRESS, WAIT, CELL, CROSSHAIR, TEXT, VERTICAL_TEXT, ALIAS, COPY,
	MOVE, NO_DROP, NOT_ALLOWED, GRAB, GRABBING, ALL_SCROLL, RESIZE_HORIZONTAL, RESIZE_NE_SW, RESIZE_NW_SE,
	RESIZE_VERTICAL, RESIZE_EAST, RESIZE_SOUTH_EAST, RESIZE_SOUTH, RESIZE_SOUTH_WEST, RESIZE_WEST, RESIZE_NORTH_WEST,
	RESIZE_NORTH, RESIZE_NORTH_EAST, RESIZE_COLUMN, RESIZE_ROW, ZOOM_IN, ZOOM_OUT,
};

// ---------------------------------------------------------------------------------------------------------------------
// Output commands, urls, cursor images, IME

module egui;
import emath, ecolor, epaint, std::collections::list, std::core::dstring;

<* What URL to open, and how. Use with `Context.open_url`. Rust: `egui::OpenUrl`. *>
struct OpenUrl
{
	String url; // the url to open
	<*
	 If `true`, open the url in a new tab.
	 If `false` open it in the same tab.
	 Only matters when in a web browser.
	*>
	bool new_tab;
}

<* Which `OutputCommand` this is. *>
enum OutputCommandKind : char
{
	<*
	 Put this text to the system clipboard (`text`).

	 This is often a response to `EventKind.COPY` or `EventKind.CUT`.
	*>
	COPY_TEXT,
	<*
	 The user has finished changing the text selection, and this is what is now selected (`text`).

	 Sent once the selection settles (e.g. when the mouse button is released after a drag),
	 and only if it changed, so not on every frame of a drag.

	 On X11 and Wayland, `egui-winit` puts this in the PRIMARY selection,
	 so that it can be pasted with the middle mouse button.
	*>
	TEXT_SELECTION_SETTLED,
	<* Put this image to the system clipboard (`image`). *>
	COPY_IMAGE,
	<* Open this url in a browser (`open_url`). *>
	OPEN_URL,
}

<*
 Commands that the egui integration should execute at the end of a frame.
 Strings and pixels are allocated with the frame allocator. Rust: `egui::OutputCommand`.
*>
struct OutputCommand
{
	OutputCommandKind kind; // which command
	String text; // COPY_TEXT / TEXT_SELECTION_SETTLED
	ColorImage image; // COPY_IMAGE
	<* OPEN_URL: open this url in a browser. *>
	OpenUrl open_url;
}

<* A copy of the command whose text, url or image is allocated with `allocator`; free it with `free(allocator)`. *>
fn OutputCommand OutputCommand.copy(&self, Allocator allocator)
{
	OutputCommand cmd = *self;
	switch (cmd.kind)
	{
		case COPY_TEXT:
		case TEXT_SELECTION_SETTLED: cmd.text = cmd.text.copy(allocator);
		case OPEN_URL: cmd.open_url.url = cmd.open_url.url.copy(allocator);
		case COPY_IMAGE: cmd.image = cmd.image.clone(allocator);
	}
	return cmd;
}

<* Free what a `copy(allocator)` of the command owns. *>
fn void OutputCommand.free(&self, Allocator allocator)
{
	switch (self.kind)
	{
		case COPY_TEXT:
		case TEXT_SELECTION_SETTLED: self.text.free(allocator);
		case OPEN_URL: self.open_url.url.free(allocator);
		case COPY_IMAGE: self.image.free(allocator);
	}
}

<*
 Types of attention to request from a user when a native window is not in focus. Rust: `egui::UserAttentionType`.

 See winit's documentation of `UserAttentionType` for platform-specific meaning of the attention types.
*>
enum UserAttentionType : char
{
	<* Request an elevated amount of animations and flair for the window and the task bar or dock icon. *>
	CRITICAL,
	<* Request a standard amount of attention-grabbing actions. *>
	INFORMATIONAL,
	<* Reset the attention request and interrupt related animations and flashes. *>
	RESET,
}

<*
 A custom cursor image (RGBA, unmultiplied). The pixels are borrowed. Rust: `egui::CustomCursorImage`.

 A bitmap cursor pushed to the integration via `PlatformOutput.cursor_image`.

 The integration is expected to upload this to the OS as a real cursor
 (so the image is not clipped by the egui window, as painter-drawn cursors are).
 Backends that don't support it should fall back to `PlatformOutput.cursor_icon`.

 `rgba` is straight (non-premultiplied) RGBA. The buffer length must be exactly `size[0] * size[1] * 4` bytes.
*>
struct CustomCursorImage
{
	char[] rgba; // RGBA pixel data, `size[0] * size[1] * 4` bytes
	ushort[2] size; // width and height of the image, in pixels
	ushort[2] hotspot; // the point in the image (in pixels) that is the cursor's active point
}

<* The purpose of an IME text field. Rust: `egui::IMEPurpose`. *>
enum IMEPurpose : char
{
	NORMAL, // a normal text field
	PASSWORD, // a password field
	TERMINAL, // a terminal
}

<* Information about text being edited, useful for IME. Rust: `egui::IMEOutput`. *>
struct IMEOutput
{
	<* IME's purpose (password, terminal, ...). *>
	IMEPurpose purpose;
	<* Where the `TextEdit` is located on screen. *>
	Rect rect;
	<*
	 Where the primary cursor is.

	 This is a very thin rectangle.
	*>
	Rect cursor_rect;
	<* Whether any ongoing IME composition should be interrupted. *>
	bool should_interrupt_composition;
}

// ---------------------------------------------------------------------------------------------------------------------
// WidgetInfo / OutputEvent / Role

// `Role` (Rust: `egui::Role`, a re-export of `accesskit::Role`) is an alias of `accesskit::Role`, in egui/accesskit.c3.

<*
 A human-readable description of a role: "check box", "text input", ... (empty for UNKNOWN). Rust: `egui::role_description`.
*>
fn String role_description(Role role, Allocator allocator = tmem)
{
	if (role == UNKNOWN) return "".copy(allocator);
	DString d;
	d.init(tmem);
	foreach (ch : role.rust_name())
	{
		if (ch >= 'A' && ch <= 'Z')
		{
			if (d.len()) d.append(' ');
			d.append((char)(ch - 'A' + 'a'));
		}
		else
		{
			d.append(ch);
		}
	}
	return d.copy_str(allocator);
}

<*
 Describes a widget such as a `Button` or a `TextEdit`. Optional fields have a `has_` flag (Rust: `Option<T>`);
 strings are borrowed (usually frame-allocated). Rust: `egui::WidgetInfo`.
*>
struct WidgetInfo
{
	<* The accessibility role of this widget. *>
	Role role;
	<* Whether the widget is enabled. *>
	bool enabled;
	bool has_label; // is `label` set
	<* The text on labels, buttons, checkboxes etc. *>
	String label;
	bool has_current_text_value; // is `current_text_value` set
	<* The contents of some editable text (for `TextEdit` fields). *>
	String current_text_value;
	bool has_prev_text_value; // is `prev_text_value` set
	<* The previous text value. *>
	String prev_text_value;
	bool has_selected; // is `selected` set
	<* The current value of checkboxes and radio buttons. *>
	bool selected;
	bool has_value; // is `value` set
	<* The current value of sliders etc. *>
	double value;
	bool has_text_selection; // is `text_selection_*` set
	usz text_selection_start; // selected range of characters in `current_text_value` (start)
	usz text_selection_end; // selected range of characters (end, exclusive)
	bool has_hint_text; // is `hint_text` set
	<* The hint text for text edit fields. *>
	String hint_text;
}

<* Short description of the widget, for screen readers (allocated with `allocator`). Rust: `WidgetInfo::description`. *>
fn String WidgetInfo.description(&self, Allocator allocator = tmem)
{
	String description = role_description(self.role, tmem);
	if (self.has_selected)
	{
		if (self.role == CHECK_BOX)
		{
			description = string::tformat("%s %s", self.selected ? "checked" : "unchecked", description);
		}
		else if (self.selected)
		{
			description = string::tformat("%sselected", description);
		}
	}
	if (self.has_label) description = string::tformat("%s: %s", self.label, description);
	if (self.role == TEXT_INPUT)
	{
		String text = self.has_current_text_value && self.current_text_value.len ? self.current_text_value : "blank";
		description = string::tformat("%s: %s", text, description);
	}
	if (self.has_value)
	{
		// Like Rust's `{}` for f64: no trailing zeros.
		String v = string::tformat("%.6f", self.value);
		while (v.len > 1 && v[^1] == '0') v = v[:^1];
		if (v.len > 1 && v[^1] == '.') v = v[:^1];
		description = string::tformat("%s %s", description, v);
	}
	if (!self.enabled) description = string::tformat("%s: disabled", description);
	return description.trim().copy(allocator);
}

<* Constructors of `WidgetInfo` (Rust: `WidgetInfo::...`). *>
module egui::widget_info;
import egui, std::core::string;

<* Rust: `WidgetInfo::new`. *>
fn WidgetInfo new(Role role) => { .role = role, .enabled = true };

<* Rust: `WidgetInfo::labeled`. *>
fn WidgetInfo labeled(Role role, bool enabled, String label)
	=> { .role = role, .enabled = enabled, .has_label = true, .label = label };

<* A checkbox, radio button etc. Rust: `WidgetInfo::selected`. *>
fn WidgetInfo selected(Role role, bool enabled, bool selected, String label)
	=> { .role = role, .enabled = enabled, .has_label = true, .label = label, .has_selected = true, .selected = selected };

<* Rust: `WidgetInfo::drag_value`. *>
fn WidgetInfo drag_value(bool enabled, double value)
	=> { .role = SPIN_BUTTON, .enabled = enabled, .has_value = true, .value = value };

<* Rust: `WidgetInfo::slider` (an empty label means none). *>
fn WidgetInfo slider(bool enabled, double value, String label)
	=> { .role = SLIDER, .enabled = enabled, .has_value = true, .value = value, .has_label = label.len > 0, .label = label };

<* Rust: `WidgetInfo::text_edit` (`prev_text_value` is only kept when it differs). *>
fn WidgetInfo text_edit(bool enabled, String prev_text_value, String text_value, String hint_text)
	=> { .role = TEXT_INPUT, .enabled = enabled, .has_current_text_value = true, .current_text_value = text_value,
	     .has_prev_text_value = text_value != prev_text_value, .prev_text_value = text_value != prev_text_value ? prev_text_value : "",
	     .has_hint_text = true, .hint_text = hint_text };

<* Rust: `WidgetInfo::text_selection_changed` (the selection is a char range). *>
fn WidgetInfo text_selection_changed(bool enabled, usz selection_start, usz selection_end, String current_text_value)
	=> { .role = TEXT_INPUT, .enabled = enabled, .has_text_selection = true, .text_selection_start = selection_start,
	     .text_selection_end = selection_end, .has_current_text_value = true, .current_text_value = current_text_value };

module egui;
import emath, ecolor, epaint, std::collections::list, std::core::dstring;

<* Which `OutputEvent` this is. *>
enum OutputEventKind : char
{
	<* A widget was clicked. *>
	CLICKED,
	<* A widget was double-clicked. *>
	DOUBLE_CLICKED,
	<* A widget was triple-clicked. *>
	TRIPLE_CLICKED,
	<* A widget gained keyboard focus (by tab key). *>
	FOCUS_GAINED,
	<* Text selection was updated. *>
	TEXT_SELECTION_CHANGED,
	<* A widget's value changed. *>
	VALUE_CHANGED,
}

<*
 Things that happened during this frame that the integration may be interested in. Rust: `egui::OutputEvent`.

 In particular, these events may be useful for accessibility, i.e. for screen readers.
*>
struct OutputEvent
{
	OutputEventKind kind; // which event
	WidgetInfo info; // the widget it happened to
}

<* The widget the event concerns. Rust: `OutputEvent::widget_info`. *>
fn WidgetInfo* OutputEvent.widget_info(&self) => &self.info;

<* A cause for a repaint or discard request: where it was requested and why. Rust: `egui::RepaintCause`. *>
struct RepaintCause
{
	<* What file had the call that requested the repaint? *>
	String file;
	<* What line number of the call that requested the repaint? *>
	uint line;
	<* Explicit reason; human readable. *>
	String reason;
}

// ---------------------------------------------------------------------------------------------------------------------
// PlatformOutput

<*
 The non-rendering part of what egui emits each frame. Lists are frame-allocated (a zeroed list allocates from tmem).
 `copied_text` / `open_url` / `has_ime_rect` / `ime_rect` are older single-value forms that backends still read;
 the Rust API is `commands` and `ime`.
 Rust: `egui::PlatformOutput`.
*>
struct PlatformOutput
{
	<* Commands that the egui integration should execute at the end of a frame. *>
	List{OutputCommand} commands;
	<* Set the cursor to this icon. *>
	CursorIcon cursor_icon;
	bool has_cursor_image; // is `cursor_image` set (it then takes precedence over `cursor_icon`)
	<*
	 When `has_cursor_image` is set, the integration should display this RGBA image as the OS
	 cursor instead of the standard `cursor_icon`. Set per frame; integrations that don't
	 support custom cursors fall back to `cursor_icon`.
	*>
	CustomCursorImage cursor_image;
	<* Events that may be useful to e.g. a screen reader. *>
	List{OutputEvent} events;
	<*
	 Is there a mutable `TextEdit` under the cursor?
	 Used by `eframe` web to show/hide mobile keyboard and IME agent.
	*>
	bool mutable_text_under_cursor;
	bool has_ime; // is `ime` set: text is being edited
	<*
	 This is set if, and only if, the user is currently editing text.

	 Useful for IME.

	 This field should only be set by the widget that currently owns IME
	 events (see `Memory.owns_ime_events`).
	*>
	IMEOutput ime;
	<*
	 How many ui passes is this the sum of?

	 See `Context.request_discard` for details.

	 This is incremented at the END of each frame,
	 so this will be `0` for the first pass.
	*>
	usz num_completed_passes;
	<*
	 Was `Context.request_discard` called during the latest pass?

	 If so, what was the reason(s) for it?

	 If empty, there was never any calls.
	*>
	List{RepaintCause} request_discard_reasons;
	bool has_accesskit_update; // is `accesskit_update` set (Rust: `Option<accesskit::TreeUpdate>`)
	<*
	 The accessibility tree of this pass: a complete `accesskit::TreeUpdate` for the integration's AccessKit adapter
	 (allocated with the pass allocator). Only produced after `Context.enable_accesskit`.
	*>
	AccessKitTreeUpdate accesskit_update;
	String copied_text;      // older form of COPY_TEXT: non-empty = put this on the clipboard (frame-allocated)
	String open_url;         // older form of OPEN_URL: non-empty = open this url (frame-allocated)
	bool has_ime_rect; // older form of `has_ime`
	Rect ime_rect;           // older form of `ime.cursor_rect`
	<*
	 Where the embedded views that are on screen this pass go (frame allocated). See `EmbeddedView`.

	 The integration should hide every embedded view that is missing from this list.
	*>
	EmbeddedViewOutput[] embedded_views;
}

<* A short description of the last output event, for screen readers (empty if none). Rust: `PlatformOutput::events_description`. *>
fn String PlatformOutput.events_description(&self, Allocator allocator = tmem)
{
	if (self.events.is_empty()) return "".copy(allocator);
	return self.events[self.events.len() - 1].info.description(allocator);
}

<* Add on new output: lists are appended, the rest is replaced by the newer values. Rust: `PlatformOutput::append`. *>
fn void PlatformOutput.append(&self, PlatformOutput* newer)
{
	foreach (c : newer.commands) self.commands.push(c);
	self.cursor_icon = newer.cursor_icon;
	self.has_cursor_image = newer.has_cursor_image;
	self.cursor_image = newer.cursor_image;
	foreach (e : newer.events) self.events.push(e);
	self.mutable_text_under_cursor = newer.mutable_text_under_cursor;
	if (newer.has_ime)
	{
		self.has_ime = true;
		self.ime = newer.ime;
	}
	self.num_completed_passes += newer.num_completed_passes;
	foreach (r : newer.request_discard_reasons) self.request_discard_reasons.push(r);
	if (newer.copied_text.len) self.copied_text = newer.copied_text;
	if (newer.open_url.len) self.open_url = newer.open_url;
	if (newer.has_ime_rect)
	{
		self.has_ime_rect = true;
		self.ime_rect = newer.ime_rect;
	}
	self.embedded_views = newer.embedded_views;
	// egui produces a complete AccessKit tree for each pass, so overwrite rather than append.
	self.has_accesskit_update = newer.has_accesskit_update;
	self.accesskit_update = newer.accesskit_update;
}

<* Take everything out, leaving only the sticky cursor icon and image. Rust: `PlatformOutput::take`. *>
fn PlatformOutput PlatformOutput.take(&self)
{
	PlatformOutput taken = *self;
	*self = { .cursor_icon = taken.cursor_icon, .has_cursor_image = taken.has_cursor_image, .cursor_image = taken.cursor_image };
	return taken;
}

<* Was a discard of this pass requested? Rust: `PlatformOutput::requested_discard`. *>
fn bool PlatformOutput.requested_discard(&self) => !self.request_discard_reasons.is_empty();

<* Constructors of `OpenUrl` (Rust: `OpenUrl::...`). *>
module egui::open_url;
import egui;

<* Open the url in the same tab. Rust: `OpenUrl::same_tab`. *>
fn OpenUrl same_tab(String url) => { url, false };
<* Open the url in a new tab (on desktop: in a browser). Rust: `OpenUrl::new_tab`. *>
fn OpenUrl new_tab(String url) => { url, true };

<* Constructors of `OutputCommand` (Rust: `OutputCommand::...`). *>
module egui::output_command;
import egui, epaint;

<* Rust: `OutputCommand::CopyText`. *>
fn OutputCommand copy_text(String text) => { .kind = COPY_TEXT, .text = text };
<* Rust: `OutputCommand::TextSelectionSettled`. *>
fn OutputCommand text_selection_settled(String text) => { .kind = TEXT_SELECTION_SETTLED, .text = text };
<* Rust: `OutputCommand::CopyImage`. *>
fn OutputCommand copy_image(ColorImage image) => { .kind = COPY_IMAGE, .image = image };
<* Rust: `OutputCommand::OpenUrl`. *>
fn OutputCommand open_url(OpenUrl url) => { .kind = OPEN_URL, .open_url = url };

<* Constructors of `OutputEvent` (Rust: `OutputEvent::...`). *>
module egui::output_event;
import egui;

<* Rust: `OutputEvent::Clicked`. *>
fn OutputEvent clicked(WidgetInfo info) => { CLICKED, info };
<* Rust: `OutputEvent::DoubleClicked`. *>
fn OutputEvent double_clicked(WidgetInfo info) => { DOUBLE_CLICKED, info };
<* Rust: `OutputEvent::TripleClicked`. *>
fn OutputEvent triple_clicked(WidgetInfo info) => { TRIPLE_CLICKED, info };
<* Rust: `OutputEvent::FocusGained`. *>
fn OutputEvent focus_gained(WidgetInfo info) => { FOCUS_GAINED, info };
<* Rust: `OutputEvent::TextSelectionChanged`. *>
fn OutputEvent text_selection_changed(WidgetInfo info) => { TEXT_SELECTION_CHANGED, info };
<* Rust: `OutputEvent::ValueChanged`. *>
fn OutputEvent value_changed(WidgetInfo info) => { VALUE_CHANGED, info };

// ---------------------------------------------------------------------------------------------------------------------
// Viewport types (viewport.rs)

module egui;
import emath, ecolor, epaint, std::collections::list, std::core::dstring;

<* The different types of viewports supported by egui. Rust: `egui::ViewportClass`. *>
enum ViewportClass : char
{
	<* The root viewport; i.e. the original window. *>
	ROOT,
	<*
	 A viewport run independently from the parent viewport.

	 This is the preferred type of viewport from a performance perspective.

	 Create these with `Context.show_viewport_deferred`.
	*>
	DEFERRED,
	<*
	 A viewport run inside the parent viewport.

	 This is the easier type of viewport to use, but it is less performant
	 as it requires both parent and child to repaint if any one of them needs repainting,
	 which effectively produces double work for two viewports, and triple work for three viewports, etc.

	 Create these with `Context.show_viewport_immediate`.
	*>
	IMMEDIATE,
	<*
	 The fallback, when the egui integration doesn't support viewports,
	 or `Context.embed_viewports` is set to `true`.

	 If you get this, it is because you are already wrapped in a `Window`
	 inside of the parent viewport.
	*>
	EMBEDDED_WINDOW,
}

<* This is used to send a viewport id and its parent around. Rust: `egui::ViewportIdPair`. *>
struct ViewportIdPair
{
	ViewportId this; // the viewport
	ViewportId parent; // its parent
}

<* Same ids? *>
fn bool ViewportIdPair.eq(self, ViewportIdPair other) @operator(==) => self.this == other.this && self.parent == other.parent;

<*
 Image data for an application icon (of a native window): RGBA pixels (borrowed). Rust: `egui::IconData`.

 Use a square image, e.g. 256x256 pixels.
 You can use a transparent background.
*>
struct IconData
{
	<* RGBA pixels, with separate/unmultiplied alpha. *>
	char[] rgba;
	<* Image width. This should be a multiple of 4. *>
	uint width;
	<* Image height. This should be a multiple of 4. *>
	uint height;
}

<* Are there no pixels? Rust: `IconData::is_empty`. *>
fn bool IconData.is_empty(&self) => self.rgba.len == 0;

<*
 Convert to a `ColorImage` allocated with `allocator`. Rust: `impl From<IconData> for ColorImage`.
 @return? epaint::IMAGE_SIZE_MISMATCH : "if `rgba` does not hold width * height * 4 bytes"
*>
fn ColorImage? IconData.to_color_image(&self, Allocator allocator)
	=> color_image::from_rgba_premultiplied(allocator, { (sz)self.width, (sz)self.height }, self.rgba);

<*
 Where to place a window relative to others. Rust: `egui::WindowLevel`.

 For platform compatibility see the documentation of winit's `WindowLevel`.
*>
enum WindowLevel : char
{
	NORMAL, // default
	ALWAYS_ON_BOTTOM, // the window will always be below normal windows
	ALWAYS_ON_TOP, // the window will always be on top of normal windows
}

<* The X11 window type (`_NET_WM_WINDOW_TYPE`). Rust: `egui::X11WindowType`. *>
enum X11WindowType : char
{
	<* This is a normal, top-level window. *>
	NORMAL,
	<*
	 A desktop feature. This can include a single window containing desktop icons with the same dimensions as the
	 screen, allowing the desktop environment to have full control of the desktop, without the need for proxying
	 root window clicks.
	*>
	DESKTOP,
	<* A dock or panel feature. Typically a Window Manager would keep such windows on top of all other windows. *>
	DOCK,
	<* Toolbar windows. "Torn off" from the main application. *>
	TOOLBAR,
	<* Pinnable menu windows. "Torn off" from the main application. *>
	MENU,
	<* A small persistent utility window, such as a palette or toolbox. *>
	UTILITY,
	<* The window is a splash screen displayed as an application is starting up. *>
	SPLASH,
	<* This is a dialog window. *>
	DIALOG,
	<*
	 A dropdown menu that usually appears when the user clicks on an item in a menu bar.
	 This property is typically used on override-redirect windows.
	*>
	DROPDOWN_MENU,
	<*
	 A popup menu that usually appears when the user right clicks on an object.
	 This property is typically used on override-redirect windows.
	*>
	POPUP_MENU,
	<*
	 A tooltip window. Usually used to show additional information when hovering over an object with the cursor.
	 This property is typically used on override-redirect windows.
	*>
	TOOLTIP,
	<*
	 The window is a notification.
	 This property is typically used on override-redirect windows.
	*>
	NOTIFICATION,
	<*
	 This should be used on the windows that are popped up by combo boxes.
	 This property is typically used on override-redirect windows.
	*>
	COMBO,
	<*
	 This indicates the window is being dragged.
	 This property is typically used on override-redirect windows.
	*>
	DND,
}

<* How the cursor is grabbed. Rust: `egui::CursorGrab`. *>
enum CursorGrab : char
{
	NONE, // no grab
	CONFINED, // the cursor is confined to the window area
	LOCKED, // the cursor is locked inside the window area to a certain position
}

<* Which edge or corner a BEGIN_RESIZE drags. Rust: `egui::ResizeDirection`. *>
enum ResizeDirection : char
{
	NORTH, // top edge
	SOUTH, // bottom edge
	EAST, // right edge
	WEST, // left edge
	NORTH_EAST, // top right corner
	SOUTH_EAST, // bottom right corner
	NORTH_WEST, // top left corner
	SOUTH_WEST, // bottom left corner
}

<* The screenshot callback: gets the screenshot and the `user` pointer. *>
alias ScreenshotCallbackFn = fn void(ColorImage* image, void* user);

<*
 A one-shot callback for receiving a screenshot; send it with `viewport_command::screenshot`,
 or use the convenience method `Context.request_screenshot`. It is invoked at most once per copy.
 Copies share the callback but not the "completed" flag (Rust clones share it). Rust: `egui::ScreenshotCallback`.
*>
struct ScreenshotCallback
{
	ScreenshotCallbackFn callback; // null once completed
	void* user; // passed to the callback
}

<* Complete this screenshot request, invoking the callback (once). Rust: `ScreenshotCallback::complete`. *>
fn void ScreenshotCallback.complete(&self, ColorImage* image)
{
	ScreenshotCallbackFn f = self.callback;
	if (!f) return;
	self.callback = null;
	f(image, self.user);
}

<* Do the two refer to the same callback? Rust: `ScreenshotCallback == ScreenshotCallback`. *>
fn bool ScreenshotCallback.eq(&self, ScreenshotCallback other) => self.callback == other.callback && self.user == other.user;

<* Constructors of `ScreenshotCallback`. *>
module egui::screenshot_callback;
import egui;

<* Create a callback that will be invoked once the screenshot is ready. Rust: `ScreenshotCallback::new`. *>
fn ScreenshotCallback new(ScreenshotCallbackFn callback, void* user = null) => { callback, user };

<* Associated items of `ViewportIdPair` (Rust: `ViewportIdPair::ROOT`, `from_self_and_parent`). *>
module egui::viewport_id_pair;
import egui;

<* Rust: `ViewportIdPair::ROOT`. *>
const ViewportIdPair ROOT = { viewport_id::ROOT, viewport_id::ROOT };
<* Rust: `ViewportIdPair::from_self_and_parent`. *>
fn ViewportIdPair from_self_and_parent(ViewportId this, ViewportId parent) => { this, parent };

// ---------------------------------------------------------------------------------------------------------------------
// ViewportCommand

module egui;
import emath, ecolor, epaint, std::collections::list, std::core::dstring;

<* Which `ViewportCommand` this is (Rust's variant name, in Rust's order). *>
enum ViewportCommandKind : char
{
	<*
	 Request this viewport to be closed.

	 For the root viewport, this usually results in the application shutting down.
	 For other viewports, the `ViewportInfo.close_requested` flag will be set.
	*>
	CLOSE,
	<* Cancel the closing that was signaled by `ViewportInfo.close_requested`. *>
	CANCEL_CLOSE,
	<* Set the window title (`title`). *>
	TITLE,
	<* Turn the window transparent or not (`flag`). *>
	TRANSPARENT,
	<* Set the visibility of the window (`flag`). *>
	VISIBLE,
	<*
	 Moves the window with the left mouse button until the button is released.

	 There's no guarantee that this will work unless the left mouse button was pressed
	 immediately before this function is called.
	*>
	START_DRAG,
	<* Set the outer position of the viewport, i.e. moves the window (`pos`). *>
	OUTER_POSITION,
	<* Set the inner size of the viewport (`size`). Should be bigger than 0. *>
	INNER_SIZE,
	<* Set the minimum inner size (`size`). Should be bigger than 0. *>
	MIN_INNER_SIZE,
	<* Set the maximum inner size (`size`). Should be bigger than 0. *>
	MAX_INNER_SIZE,
	<* Resize increments (`size`, or none when `!flag`; Rust: `Option<Vec2>`). Should be bigger than 0. *>
	RESIZE_INCREMENTS,
	<*
	 Begin resizing the viewport with the left mouse button until the button is released (`resize_direction`).

	 There's no guarantee that this will work unless the left mouse button was pressed
	 immediately before this function is called.
	*>
	BEGIN_RESIZE,
	<* Can the window be resized? (`flag`) *>
	RESIZABLE,
	<* Set which window buttons are enabled (`close`, `minimized`, `maximize`). *>
	ENABLE_BUTTONS,
	<* Minimize (`flag` = true) or restore. *>
	MINIMIZED,
	<* Maximize (`flag` = true) or unmaximize the window. *>
	MAXIMIZED,
	<* Turn borderless fullscreen on/off (`flag`). *>
	FULLSCREEN,
	<*
	 Move the window to borderless fullscreen on the monitor at the given index (`monitor`).

	 Index refers to winit's `available_monitors()` order. If out of range, the
	 command is ignored (logged as a warning).
	*>
	SET_MONITOR,
	<*
	 Show window decorations, i.e. the chrome around the content
	 with the title bar, close buttons, resize handles, etc. (`flag`)
	*>
	DECORATIONS,
	<* Set window to be always-on-top, always-on-bottom, or neither (`window_level`). *>
	WINDOW_LEVEL,
	<* The window icon (`icon`; `flag` = false removes it). *>
	ICON,
	<* Set the IME cursor editing area (`rect`). *>
	IME_RECT,
	IME_ALLOWED, // enable or disable IME (`flag`)
	IME_PURPOSE, // specifies the IME purpose for the input field (`ime_purpose`)
	<*
	 Bring the window into focus (native only).

	 This command puts the window on top of other applications and takes input focus away from them,
	 which, if unexpected, will disturb the user.

	 Has no effect on Wayland, or if the window is minimized or invisible.
	*>
	FOCUS,
	<*
	 If the window is unfocused, attract the user's attention (`user_attention`; native only, not supported
	 by `eframe` on web).

	 Typically, this means that the window will flash on the taskbar, or bounce, until it is interacted with.

	 When the window comes into focus, or if `UserAttentionType.RESET` is passed, the attention request will be
	 reset.

	 See winit's documentation for platform-specific effect details.
	*>
	REQUEST_USER_ATTENTION,
	<* Set the theme of the window (`theme`). *>
	SET_THEME,
	CONTENT_PROTECTED, // prevent the window contents from being captured by other apps (`flag`)
	<* Set the cursor position (`pos`). Will probably not work as expected! *>
	CURSOR_POSITION,
	CURSOR_GRAB, // set the cursor grab mode (`cursor_grab`)
	CURSOR_VISIBLE, // show or hide the cursor (`flag`)
	<* Enable mouse pass-through (`flag`): mouse clicks pass through the window, used for non-interactable overlays. *>
	MOUSE_PASSTHROUGH,
	<*
	 Take a screenshot of the next frame after this and pass it to a callback (`screenshot`).

	 Use `Context.request_screenshot` for a convenient way to send this command.
	*>
	SCREENSHOT,
	<*
	 Request cut of the current selection; leads to an `EventKind.CUT` next frame.

	 This is equivalent to the system keyboard shortcut for cut (e.g. CTRL + X).
	*>
	REQUEST_CUT,
	<*
	 Request a copy of the current selection; leads to an `EventKind.COPY` next frame.

	 This is equivalent to the system keyboard shortcut for copy (e.g. CTRL + C).
	*>
	REQUEST_COPY,
	<*
	 Request a paste from the clipboard to the current focused `TextEdit` if any; leads to an `EventKind.PASTE`
	 next frame.

	 This is equivalent to the system keyboard shortcut for paste (e.g. CTRL + V).
	*>
	REQUEST_PASTE,
	<*
	 Run the app ui and paint a frame, even though this window is hidden.

	 Integrations run no pass at all while a window is minimized or occluded
	 (see `ViewportInfo.visible`), since nothing would be shown: they run only the
	 app logic, via `Context.run_logic`. This asks for the full thing (ui and
	 paint) with nothing on screen to show for it.

	 This is what lets a tool drive an app that sits in the background: a screenshot needs the painted
	 pixels, the widget tree is what the pass produces, and injected clicks and keystrokes are only
	 *applied* by a pass.

	 A pending SCREENSHOT asks for the same thing, so it needs no company.

	 Holds for one frame; send it again for another.
	*>
	REQUEST_PAINT_WHILE_HIDDEN,
}

<*
 An output viewport-command from egui to the backend, e.g. to change the window title or size.
 Which fields matter depends on `kind`; build them with `viewport_command::...`. Rust: `egui::ViewportCommand`.

 You can send a `ViewportCommand` to the viewport with `Context.send_viewport_cmd`.

 All coordinates are in logical points.

 `ViewportCommand` is essentially a way to diff `ViewportBuilder`s.

 Only commands specific to a viewport are part of `ViewportCommand`.
 Other commands should be put in `OutputCommand`.
*>
struct ViewportCommand
{
	ViewportCommandKind kind; // which command
	String title;   // TITLE (frame-allocated)
	Vec2 size;      // INNER_SIZE / MIN_INNER_SIZE / MAX_INNER_SIZE / RESIZE_INCREMENTS
	bool flag;      // the bool argument of the command (see `ViewportCommandKind`)
	ResizeDirection resize_direction; // BEGIN_RESIZE
	Pos2 pos; // OUTER_POSITION / CURSOR_POSITION
	Rect rect; // IME_RECT
	bool close; // ENABLE_BUTTONS
	bool minimized; // ENABLE_BUTTONS
	bool maximize; // ENABLE_BUTTONS
	usz monitor; // SET_MONITOR
	WindowLevel window_level; // WINDOW_LEVEL
	IconData icon; // ICON (pixels borrowed; `flag` = false removes the icon)
	IMEPurpose ime_purpose; // IME_PURPOSE
	UserAttentionType user_attention; // REQUEST_USER_ATTENTION
	SystemTheme theme; // SET_THEME
	CursorGrab cursor_grab; // CURSOR_GRAB
	ScreenshotCallback screenshot; // SCREENSHOT
}

<* Does this command need the parent viewport to repaint (true for CLOSE)? Rust: `ViewportCommand::requires_parent_repaint`. *>
fn bool ViewportCommand.requires_parent_repaint(&self) => self.kind == CLOSE;

<*
 Control the building of a new viewport (native window): the settings it is created with.
 Every field is optional: `has_<field>` says whether it is set (Rust: `Option<T>`). Strings and the icon are borrowed.
 Rust: `egui::ViewportBuilder`.

 You should use the builder methods (`with_*`) to set the fields, and that's where you'll find the documentation too.

 Since egui is immediate mode, `ViewportBuilder` is accumulative in nature.
 Leaving an option unset means "keep the current value",
 or "use the default" if it is the first call.

 The default values are implementation defined, so you may want to explicitly
 configure the size of the window, and what buttons are shown.
*>
struct ViewportBuilder
{
	bool has_title; // is `title` set
	<*
	 The title of the viewport.
	 `eframe` will use this as the title of the native window.
	*>
	String title;
	bool has_app_id; // is `app_id` set
	<* The application id (Wayland app_id / X11 WM_CLASS). This is wayland only, see `ViewportBuilder.with_app_id`. *>
	String app_id;
	bool has_position; // is `position` set
	<* The desired outer position of the window. *>
	Pos2 position;
	bool has_inner_size; // is `inner_size` set
	Vec2 inner_size; // the desired inner size of the window, in points
	bool has_min_inner_size; // is `min_inner_size` set
	Vec2 min_inner_size; // the minimum inner size
	bool has_max_inner_size; // is `max_inner_size` set
	Vec2 max_inner_size; // the maximum inner size
	bool has_clamp_size_to_monitor_size; // is `clamp_size_to_monitor_size` set
	<*
	 Whether to clamp the window's size to the monitor's size. The default is `true` on linux, otherwise it is `false`.

	 Note: On some Linux systems, a window size larger than the monitor causes crashes.
	*>
	bool clamp_size_to_monitor_size;
	bool has_fullscreen; // is `fullscreen` set
	bool fullscreen; // start fullscreen
	bool has_maximized; // is `maximized` set
	bool maximized; // start maximized
	bool has_resizable; // is `resizable` set
	bool resizable; // can the user resize the window
	bool has_transparent; // is `transparent` set
	bool transparent; // transparent framebuffer
	bool has_decorations; // is `decorations` set
	bool decorations; // show the native title bar and border
	bool has_icon; // is `icon` set
	IconData icon; // the window icon (pixels borrowed)
	bool has_active; // is `active` set
	bool active; // the window should get focus when created
	bool has_visible; // is `visible` set
	bool visible; // the window is visible
	bool has_fullsize_content_view; // is `fullsize_content_view` set
	bool fullsize_content_view; // macOS: content extends under the title bar
	bool has_movable_by_window_background; // is `movable_by_window_background` set
	bool movable_by_window_background; // macOS: drag the window by its background
	bool has_title_shown; // is `title_shown` set
	bool title_shown; // macOS: show the title
	bool has_titlebar_buttons_shown; // is `titlebar_buttons_shown` set
	bool titlebar_buttons_shown; // macOS: show the title bar buttons
	bool has_titlebar_shown; // is `titlebar_shown` set
	bool titlebar_shown; // macOS: show the title bar
	bool has_has_shadow; // is `has_shadow` set
	bool has_shadow; // macOS: the window has a shadow
	bool has_drag_and_drop; // is `drag_and_drop` set
	bool drag_and_drop; // Windows: enable file drag and drop
	bool has_taskbar; // is `taskbar` set
	bool taskbar; // show the window in the taskbar
	bool has_close_button; // is `close_button` set
	bool close_button; // enable the close button
	bool has_minimize_button; // is `minimize_button` set
	bool minimize_button; // enable the minimize button
	bool has_maximize_button; // is `maximize_button` set
	bool maximize_button; // enable the maximize button
	bool has_window_level; // is `window_level` set
	WindowLevel window_level; // always on top / bottom
	bool has_mouse_passthrough; // is `mouse_passthrough` set
	bool mouse_passthrough; // mouse events pass through the window
	bool has_window_type; // is `window_type` set
	X11WindowType window_type; // X11 window type
	bool has_override_redirect; // is `override_redirect` set
	bool override_redirect; // X11 override-redirect
	bool has_monitor; // is `monitor` set
	<*
	 Target monitor index for borderless fullscreen.

	 When set, the window is placed in borderless fullscreen on the monitor at
	 the given index in `available_monitors()` order (same order returned by
	 winit). Works on Windows, macOS, and Linux (X11 + Wayland).

	 If the index is out of range, it is ignored and a warning is logged.

	 Takes precedence over `with_position` / `with_fullscreen`
	 for monitor selection: if both are set, the window will be fullscreen on
	 the chosen monitor.
	*>
	usz monitor;
}

<* Set `title` (the initial title of the window). Rust: `ViewportBuilder::with_title`. *>
fn ViewportBuilder ViewportBuilder.with_title(self, String title)
{
	self.has_title = true;
	self.title = title;
	return self;
}

<*
 Set `app_id` (the application id (Wayland app_id / X11 WM_CLASS)). Rust: `ViewportBuilder::with_app_id`.

 On Wayland this sets the Application ID for the window.

 The application ID is used in several places of the compositor, e.g. for
 grouping windows of the same application. It is also important for
 connecting the configuration of a `.desktop` file with the window, by
 using the application ID as file name. This allows e.g. a proper icon
 handling under Wayland.

 See Wayland's XDG shell documentation (`xdg_toplevel::set_app_id`) for more information
 on this Wayland-specific option.

 The `app_id` should match the `.desktop` file distributed with your program.

 For details about application ID conventions, see the Desktop Entry Spec.

 On eframe, the `app_id` of the root window is also used to determine
 the storage location of persistence files.
*>
fn ViewportBuilder ViewportBuilder.with_app_id(self, String app_id)
{
	self.has_app_id = true;
	self.app_id = app_id;
	return self;
}

<*
 Set `position`: the initial "outer" position of the window,
 i.e. where the top-left corner of the frame/chrome should be. Rust: `ViewportBuilder::with_position`.

 `eframe` notes:
 - iOS: sets the top left coordinates of the window in the screen space coordinate system.
 - Web: sets the top-left coordinates relative to the viewport. Doesn't account for CSS `transform`.
 - Android / Wayland: unsupported.
*>
fn ViewportBuilder ViewportBuilder.with_position(self, Pos2 pos)
{
	self.has_position = true;
	self.position = pos;
	return self;
}

<*
 Set `inner_size`: requests the window to be of specific dimensions, in points. Rust: `ViewportBuilder::with_inner_size`.

 If this is not set, some platform-specific dimensions will be used.

 Should be bigger than 0. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_inner_size(self, Vec2 size)
{
	self.has_inner_size = true;
	self.inner_size = size;
	return self;
}

<*
 Set `min_inner_size`: the minimum dimensions the window can have. Rust: `ViewportBuilder::with_min_inner_size`.

 If this is not set, the window will have no minimum dimensions (aside from reserved).

 Should be bigger than 0. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_min_inner_size(self, Vec2 size)
{
	self.has_min_inner_size = true;
	self.min_inner_size = size;
	return self;
}

<*
 Set `max_inner_size`: the maximum dimensions the window can have. Rust: `ViewportBuilder::with_max_inner_size`.

 If this is not set, the window will have no maximum or will be set to
 the primary monitor's dimensions by the platform.

 Should be bigger than 0. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_max_inner_size(self, Vec2 size)
{
	self.has_max_inner_size = true;
	self.max_inner_size = size;
	return self;
}

<*
 Set `clamp_size_to_monitor_size`: whether to clamp the window's size to the monitor's size. The default is `true`
 on linux, otherwise it is `false`. Rust: `ViewportBuilder::with_clamp_size_to_monitor_size`.

 Note: On some Linux systems, a window size larger than the monitor causes crashes.
*>
fn ViewportBuilder ViewportBuilder.with_clamp_size_to_monitor_size(self, bool value)
{
	self.has_clamp_size_to_monitor_size = true;
	self.clamp_size_to_monitor_size = value;
	return self;
}

<*
 Set `fullscreen`: whether the window should be put into fullscreen upon creation. Rust: `ViewportBuilder::with_fullscreen`.

 The default is unset.

 Look at winit for more details. This will use borderless.
*>
fn ViewportBuilder ViewportBuilder.with_fullscreen(self, bool value)
{
	self.has_fullscreen = true;
	self.fullscreen = value;
	return self;
}

<*
 Set `maximized`: request that the window is maximized upon creation. Rust: `ViewportBuilder::with_maximized`.

 The default is `false`. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_maximized(self, bool value)
{
	self.has_maximized = true;
	self.maximized = value;
	return self;
}

<* Set `resizable` (can the user resize the window). Rust: `ViewportBuilder::with_resizable`. *>
fn ViewportBuilder ViewportBuilder.with_resizable(self, bool value)
{
	self.has_resizable = true;
	self.resizable = value;
	return self;
}

<*
 Set `transparent`: whether the background of the window should be transparent. Rust: `ViewportBuilder::with_transparent`.

 You should avoid having a central panel, or make sure its frame is also transparent.

 In `eframe` you control the transparency with the app's clear color.

 If this is `true`, writing colors with alpha values different than
 `1.0` will produce a transparent window. On some platforms this
 is more of a hint for the system and you'd still have the alpha buffer.

 The default is `false`.
 If this is not working, it's because the graphic context doesn't support transparency,
 you will need to set the transparency in the eframe!

 Platform-specific, macOS: when using this feature to create an overlay-like UI, you likely want to combine this
 with `with_has_shadow` set to `false` in order to avoid ghosting artifacts.
*>
fn ViewportBuilder ViewportBuilder.with_transparent(self, bool value)
{
	self.has_transparent = true;
	self.transparent = value;
	return self;
}

<*
 Set `decorations`: whether the window should have a border, a title bar, etc. Rust: `ViewportBuilder::with_decorations`.

 The default is `true`. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_decorations(self, bool value)
{
	self.has_decorations = true;
	self.decorations = value;
	return self;
}

<*
 Set `icon`: the application icon, e.g. in the Windows task bar or the alt-tab menu (pixels borrowed).
 Rust: `ViewportBuilder::with_icon`.

 The default icon is a white `e` on a black background (for "egui" or "eframe").
 If you prefer the OS default, set this to an empty `IconData`.
*>
fn ViewportBuilder ViewportBuilder.with_icon(self, IconData icon)
{
	self.has_icon = true;
	self.icon = icon;
	return self;
}

<*
 Set `active`: whether the window will be initially focused or not. Rust: `ViewportBuilder::with_active`.

 The window should be assumed as not focused by default.

 Platform-specific: unsupported on Android / iOS / X11 / Wayland / Orbital. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_active(self, bool value)
{
	self.has_active = true;
	self.active = value;
	return self;
}

<*
 Set `visible`: whether the window will be initially visible or hidden. Rust: `ViewportBuilder::with_visible`.

 The default is to show the window. Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_visible(self, bool value)
{
	self.has_visible = true;
	self.visible = value;
	return self;
}

<*
 Set `fullsize_content_view` (macOS: makes the window content appear behind the titlebar).
 Rust: `ViewportBuilder::with_fullsize_content_view`.

 You often want to combine this with `with_titlebar_shown` and `with_title_shown`.
*>
fn ViewportBuilder ViewportBuilder.with_fullsize_content_view(self, bool value)
{
	self.has_fullsize_content_view = true;
	self.fullsize_content_view = value;
	return self;
}

<*
 Set `movable_by_window_background` (macOS: set to `true` to allow the window to be moved by dragging the
 background). Rust: `ViewportBuilder::with_movable_by_background`.

 Enabling this feature can result in unexpected behavior with draggable UI widgets such as sliders.
*>
fn ViewportBuilder ViewportBuilder.with_movable_by_background(self, bool value)
{
	self.has_movable_by_window_background = true;
	self.movable_by_window_background = value;
	return self;
}

<* Set `title_shown` (macOS: show the title). Rust: `ViewportBuilder::with_title_shown`. *>
fn ViewportBuilder ViewportBuilder.with_title_shown(self, bool value)
{
	self.has_title_shown = true;
	self.title_shown = value;
	return self;
}

<* Set `titlebar_buttons_shown` (macOS: show the title bar buttons). Rust: `ViewportBuilder::with_titlebar_buttons_shown`. *>
fn ViewportBuilder ViewportBuilder.with_titlebar_buttons_shown(self, bool value)
{
	self.has_titlebar_buttons_shown = true;
	self.titlebar_buttons_shown = value;
	return self;
}

<* Set `titlebar_shown` (macOS: show the title bar). Rust: `ViewportBuilder::with_titlebar_shown`. *>
fn ViewportBuilder ViewportBuilder.with_titlebar_shown(self, bool shown)
{
	self.has_titlebar_shown = true;
	self.titlebar_shown = shown;
	return self;
}

<*
 Set `has_shadow` (macOS: set to `false` to make the window render without a drop shadow).
 Rust: `ViewportBuilder::with_has_shadow`.

 The default is `true`.

 Disabling this feature can solve ghosting issues experienced if using `with_transparent`.
 Look at winit for more details.
*>
fn ViewportBuilder ViewportBuilder.with_has_shadow(self, bool value)
{
	self.has_has_shadow = true;
	self.has_shadow = value;
	return self;
}

<*
 Set `drag_and_drop` (Windows: enable drag and drop support; drag and drop can not be disabled on other
 platforms). Rust: `ViewportBuilder::with_drag_and_drop`.

 See winit's documentation for information on why you might want to disable this on windows.
*>
fn ViewportBuilder ViewportBuilder.with_drag_and_drop(self, bool value)
{
	self.has_drag_and_drop = true;
	self.drag_and_drop = value;
	return self;
}

<* Set `taskbar` (show the window in the taskbar). Rust: `ViewportBuilder::with_taskbar`. *>
fn ViewportBuilder ViewportBuilder.with_taskbar(self, bool show)
{
	self.has_taskbar = true;
	self.taskbar = show;
	return self;
}

<* Set `close_button` (enable the close button). Rust: `ViewportBuilder::with_close_button`. *>
fn ViewportBuilder ViewportBuilder.with_close_button(self, bool value)
{
	self.has_close_button = true;
	self.close_button = value;
	return self;
}

<* Set `minimize_button` (enable the minimize button). Rust: `ViewportBuilder::with_minimize_button`. *>
fn ViewportBuilder ViewportBuilder.with_minimize_button(self, bool value)
{
	self.has_minimize_button = true;
	self.minimize_button = value;
	return self;
}

<* Set `maximize_button` (enable the maximize button). Rust: `ViewportBuilder::with_maximize_button`. *>
fn ViewportBuilder ViewportBuilder.with_maximize_button(self, bool value)
{
	self.has_maximize_button = true;
	self.maximize_button = value;
	return self;
}

<*
 Set `window_level`: control if the window is always-on-top, always-on-bottom, or neither.
 Rust: `ViewportBuilder::with_window_level`.

 For platform compatibility see the `WindowLevel` documentation.
*>
fn ViewportBuilder ViewportBuilder.with_window_level(self, WindowLevel level)
{
	self.has_window_level = true;
	self.window_level = level;
	return self;
}

<*
 Set `mouse_passthrough` (on desktop: mouse clicks pass through the window, used for non-interactable overlays).
 Rust: `ViewportBuilder::with_mouse_passthrough`.

 Generally you would use this in conjunction with `with_transparent` and `with_always_on_top`.
*>
fn ViewportBuilder ViewportBuilder.with_mouse_passthrough(self, bool value)
{
	self.has_mouse_passthrough = true;
	self.mouse_passthrough = value;
	return self;
}

<*
 Set `window_type` (on X11 this sets the window type). Rust: `ViewportBuilder::with_window_type`.

 Maps directly to `_NET_WM_WINDOW_TYPE`.
*>
fn ViewportBuilder ViewportBuilder.with_window_type(self, X11WindowType value)
{
	self.has_window_type = true;
	self.window_type = value;
	return self;
}

<*
 Set `override_redirect` (on X11 this sets the override-redirect flag). Rust: `ViewportBuilder::with_override_redirect`.

 When this is set to true the window type should be specified.
 Maps directly to override-redirect windows.
*>
fn ViewportBuilder ViewportBuilder.with_override_redirect(self, bool value)
{
	self.has_override_redirect = true;
	self.override_redirect = value;
	return self;
}

<*
 Set `monitor`: place the window in borderless fullscreen on the monitor at `index`. Rust: `ViewportBuilder::with_monitor`.

 The index refers to the order returned by winit's `available_monitors()`.
 Works cross-platform (Windows, macOS, Linux X11 + Wayland). On Wayland
 this is the only reliable way to target a specific output, since
 absolute window positions are not exposed.

 If the index is out of range, the flag is ignored at window creation time.
*>
fn ViewportBuilder ViewportBuilder.with_monitor(self, usz index)
{
	self.has_monitor = true;
	self.monitor = index;
	return self;
}

<* Shorthand for `with_window_level(ALWAYS_ON_TOP)`. Rust: `ViewportBuilder::with_always_on_top`. *>
fn ViewportBuilder ViewportBuilder.with_always_on_top(self) => self.with_window_level(ALWAYS_ON_TOP);

<*
 Update this builder with the set fields of `new_vp_builder`, pushing the viewport commands needed to apply the
 changes to an existing window onto `commands`. Returns true if the window must be recreated for the changes to
 take effect. Rust: `ViewportBuilder::patch` (returns `(Vec<ViewportCommand>, bool)`).
*>
fn bool ViewportBuilder.patch(&self, ViewportBuilder new_vp_builder, List{ViewportCommand}* commands)
{
	ViewportBuilder* n = &new_vp_builder;
	if (n.has_title && (!self.has_title || self.title != n.title))
	{
		self.has_title = true;
		self.title = n.title;
		commands.push(viewport_command::title(n.title));
	}
	if (n.has_position && (!self.has_position || self.position != n.position))
	{
		self.has_position = true;
		self.position = n.position;
		commands.push(viewport_command::outer_position(n.position));
	}
	if (n.has_inner_size && (!self.has_inner_size || self.inner_size != n.inner_size))
	{
		self.has_inner_size = true;
		self.inner_size = n.inner_size;
		commands.push(viewport_command::inner_size(n.inner_size));
	}
	if (n.has_min_inner_size && (!self.has_min_inner_size || self.min_inner_size != n.min_inner_size))
	{
		self.has_min_inner_size = true;
		self.min_inner_size = n.min_inner_size;
		commands.push(viewport_command::min_inner_size(n.min_inner_size));
	}
	if (n.has_max_inner_size && (!self.has_max_inner_size || self.max_inner_size != n.max_inner_size))
	{
		self.has_max_inner_size = true;
		self.max_inner_size = n.max_inner_size;
		commands.push(viewport_command::max_inner_size(n.max_inner_size));
	}
	if (n.has_fullscreen && (!self.has_fullscreen || self.fullscreen != n.fullscreen))
	{
		self.has_fullscreen = true;
		self.fullscreen = n.fullscreen;
		commands.push(viewport_command::fullscreen(n.fullscreen));
	}
	if (n.has_maximized && (!self.has_maximized || self.maximized != n.maximized))
	{
		self.has_maximized = true;
		self.maximized = n.maximized;
		commands.push(viewport_command::maximized(n.maximized));
	}
	if (n.has_resizable && (!self.has_resizable || self.resizable != n.resizable))
	{
		self.has_resizable = true;
		self.resizable = n.resizable;
		commands.push(viewport_command::resizable(n.resizable));
	}
	if (n.has_transparent && (!self.has_transparent || self.transparent != n.transparent))
	{
		self.has_transparent = true;
		self.transparent = n.transparent;
		commands.push(viewport_command::transparent(n.transparent));
	}
	if (n.has_decorations && (!self.has_decorations || self.decorations != n.decorations))
	{
		self.has_decorations = true;
		self.decorations = n.decorations;
		commands.push(viewport_command::decorations(n.decorations));
	}
	if (n.has_icon && (!self.has_icon || self.icon.rgba.ptr != n.icon.rgba.ptr || self.icon.rgba.len != n.icon.rgba.len || self.icon.width != n.icon.width || self.icon.height != n.icon.height))
	{
		self.has_icon = true;
		self.icon = n.icon;
		commands.push(viewport_command::icon(n.icon));
	}
	if (n.has_visible && (!self.has_visible || self.visible != n.visible))
	{
		self.has_visible = true;
		self.visible = n.visible;
		commands.push(viewport_command::visible(n.visible));
	}
	if (n.has_mouse_passthrough && (!self.has_mouse_passthrough || self.mouse_passthrough != n.mouse_passthrough))
	{
		self.has_mouse_passthrough = true;
		self.mouse_passthrough = n.mouse_passthrough;
		commands.push(viewport_command::mouse_passthrough(n.mouse_passthrough));
	}
	if (n.has_window_level && (!self.has_window_level || self.window_level != n.window_level))
	{
		self.has_window_level = true;
		self.window_level = n.window_level;
		commands.push(viewport_command::window_level(n.window_level));
	}
	bool recreate_window = false;
	if (n.has_clamp_size_to_monitor_size && (!self.has_clamp_size_to_monitor_size || self.clamp_size_to_monitor_size != n.clamp_size_to_monitor_size))
	{
		self.has_clamp_size_to_monitor_size = true;
		self.clamp_size_to_monitor_size = n.clamp_size_to_monitor_size;
		recreate_window = true;
	}
	if (n.has_active && (!self.has_active || self.active != n.active))
	{
		self.has_active = true;
		self.active = n.active;
		recreate_window = true;
	}
	if (n.has_app_id && (!self.has_app_id || self.app_id != n.app_id))
	{
		self.has_app_id = true;
		self.app_id = n.app_id;
		recreate_window = true;
	}
	if (n.has_close_button && (!self.has_close_button || self.close_button != n.close_button))
	{
		self.has_close_button = true;
		self.close_button = n.close_button;
		recreate_window = true;
	}
	if (n.has_minimize_button && (!self.has_minimize_button || self.minimize_button != n.minimize_button))
	{
		self.has_minimize_button = true;
		self.minimize_button = n.minimize_button;
		recreate_window = true;
	}
	if (n.has_maximize_button && (!self.has_maximize_button || self.maximize_button != n.maximize_button))
	{
		self.has_maximize_button = true;
		self.maximize_button = n.maximize_button;
		recreate_window = true;
	}
	if (n.has_title_shown && (!self.has_title_shown || self.title_shown != n.title_shown))
	{
		self.has_title_shown = true;
		self.title_shown = n.title_shown;
		recreate_window = true;
	}
	if (n.has_titlebar_buttons_shown && (!self.has_titlebar_buttons_shown || self.titlebar_buttons_shown != n.titlebar_buttons_shown))
	{
		self.has_titlebar_buttons_shown = true;
		self.titlebar_buttons_shown = n.titlebar_buttons_shown;
		recreate_window = true;
	}
	if (n.has_titlebar_shown && (!self.has_titlebar_shown || self.titlebar_shown != n.titlebar_shown))
	{
		self.has_titlebar_shown = true;
		self.titlebar_shown = n.titlebar_shown;
		recreate_window = true;
	}
	if (n.has_has_shadow && (!self.has_has_shadow || self.has_shadow != n.has_shadow))
	{
		self.has_has_shadow = true;
		self.has_shadow = n.has_shadow;
		recreate_window = true;
	}
	if (n.has_taskbar && (!self.has_taskbar || self.taskbar != n.taskbar))
	{
		self.has_taskbar = true;
		self.taskbar = n.taskbar;
		recreate_window = true;
	}
	if (n.has_fullsize_content_view && (!self.has_fullsize_content_view || self.fullsize_content_view != n.fullsize_content_view))
	{
		self.has_fullsize_content_view = true;
		self.fullsize_content_view = n.fullsize_content_view;
		recreate_window = true;
	}
	if (n.has_movable_by_window_background && (!self.has_movable_by_window_background || self.movable_by_window_background != n.movable_by_window_background))
	{
		self.has_movable_by_window_background = true;
		self.movable_by_window_background = n.movable_by_window_background;
		recreate_window = true;
	}
	if (n.has_drag_and_drop && (!self.has_drag_and_drop || self.drag_and_drop != n.drag_and_drop))
	{
		self.has_drag_and_drop = true;
		self.drag_and_drop = n.drag_and_drop;
		recreate_window = true;
	}
	if (n.has_window_type && (!self.has_window_type || self.window_type != n.window_type))
	{
		self.has_window_type = true;
		self.window_type = n.window_type;
		recreate_window = true;
	}
	if (n.has_override_redirect && (!self.has_override_redirect || self.override_redirect != n.override_redirect))
	{
		self.has_override_redirect = true;
		self.override_redirect = n.override_redirect;
		recreate_window = true;
	}
	if (n.has_monitor && (!self.has_monitor || self.monitor != n.monitor))
	{
		self.has_monitor = true;
		self.monitor = n.monitor;
		commands.push(viewport_command::set_monitor(n.monitor));
	}
	return recreate_window;
}

<* What egui wants from a viewport after a frame. Rust: `egui::ViewportOutput`. *>
struct ViewportOutput
{
	<* Id of our parent viewport. *>
	ViewportId parent;
	<*
	 What type of viewport are we?

	 This will never be `ViewportClass.EMBEDDED_WINDOW`,
	 since those don't result in real viewports.
	*>
	ViewportClass class;
	<*
	 The window attributes such as title, position, size, etc.

	 Use this when first constructing the native window.
	 Also check for changes in it using `ViewportBuilder.patch`,
	 and apply them as needed.
	*>
	ViewportBuilder builder;
	<*
	 The user-code that shows the GUI, used for deferred viewports: call
	 `ctx.run_ui(&raw, out.viewport_ui_cb, out.viewport_ui_user)` with `raw.viewport_id` set to this viewport
	 whenever it needs a repaint (input, `repaint_delay`).

	 `null` for immediate viewports and the root viewport.
	 The pointers stay valid while the viewport is in the latest output.
	*>
	DeferredViewportUiCallback viewport_ui_cb;
	void* viewport_ui_user; // passed to `viewport_ui_cb`
	<*
	 Commands to change the viewport, e.g. window title and size.

	 Handed out only when the outermost pass ends (empty in the output of a nested immediate viewport's pass).
	*>
	List{ViewportCommand} commands;
	<*
	 Schedule a repaint of this viewport after this delay, in seconds (Rust: `Duration`).

	 It is preferable to instead install a `Context.set_request_repaint_callback`,
	 but if you haven't, you can use this instead.

	 If the delay is zero, schedule a repaint immediately. `double::inf` = only on input.
	*>
	double repaint_delay;
}

<*
 Add on new output: the newer settings win, the builder is patched, the commands are appended and the shortest
 repaint delay is kept. Rust: `ViewportOutput::append`.
*>
fn void ViewportOutput.append(&self, ViewportOutput* newer)
{
	self.parent = newer.parent;
	self.class = newer.class;
	List{ViewportCommand} ignored;
	ignored.init(tmem);
	self.builder.patch(newer.builder, &ignored); // `self.builder` will be the basis of a new patch
	self.viewport_ui_cb = newer.viewport_ui_cb;
	self.viewport_ui_user = newer.viewport_ui_user;
	if (!self.commands.allocator) self.commands.init(newer.commands.allocator ?: tmem);
	foreach (c : newer.commands) self.commands.push(c);
	if (newer.repaint_delay < self.repaint_delay) self.repaint_delay = newer.repaint_delay;
}

<*
 What egui emits each time it is run. Allocated with the frame allocator (tmem). Rust: `egui::FullOutput`.

 `viewport_outputs` holds the output of every live viewport (Rust: `FullOutput::viewport_output`);
 `viewport_output` is a copy of the entry of the viewport whose pass produced this output.
*>
struct FullOutput
{
	<* Non-rendering related output. *>
	PlatformOutput platform_output;
	<*
	 Texture changes since last frame (including the font texture).

	 The backend needs to apply the set textures *before* painting,
	 and free any texture in `textures_delta.free` *after* painting.

	 It is assumed that all egui viewports share the same painter and texture namespace.
	*>
	TexturesDelta textures_delta;
	<*
	 What to paint.

	 You can use `Context.tessellate` to turn this into triangles.
	*>
	List{ClippedShape} shapes;
	<*
	 The number of physical pixels per logical ui point, for the viewport that was updated.

	 You can pass this to `Context.tessellate` together with `shapes`.
	*>
	float pixels_per_point;
	<*
	 Repaint request and window commands of the viewport whose pass produced this output (the one of
	 `RawInput.viewport_id`; the same as its entry in `viewport_outputs`, in a list of its own).

	 It is up to the integration to apply them to its native window.
	*>
	ViewportOutput viewport_output;
	<*
	 All the active viewports, including the root (Rust: `FullOutput::viewport_output`).

	 It is up to the integration to spawn a native window for each viewport,
	 and to close any window that no longer has a viewport in this map.
	*>
	ViewportIdMap{ViewportOutput} viewport_outputs;
}

<*
 Add on new output: platform and viewport output are appended, the shapes replaced (only the latest is
 painted) and the texture deltas appended. Rust: `FullOutput::append`.
*>
fn void FullOutput.append(&self, FullOutput* newer)
{
	self.platform_output.append(&newer.platform_output);
	foreach (s : newer.textures_delta.set) self.textures_delta.set.push(s);
	foreach (f : newer.textures_delta.free) self.textures_delta.free.push(f);
	self.shapes = newer.shapes; // only paint the latest
	self.pixels_per_point = newer.pixels_per_point; // use latest
	self.viewport_output.append(&newer.viewport_output);
	newer.viewport_outputs.@each(; ViewportId id, ViewportOutput vo)
	{
		if (try existing = self.viewport_outputs.get_ref(id))
		{
			existing.append(&vo);
		}
		else
		{
			if (!self.viewport_outputs.is_initialized()) self.viewport_outputs.init(newer.viewport_outputs.allocator);
			self.viewport_outputs.set(id, vo);
		}
	};
}

<*
 Use when the output is not going to be applied: forget the texture deltas. Rust: `FullOutput::drop_without_applying_deltas`.
*>
fn void FullOutput.drop_without_applying_deltas(&self)
{
	self.textures_delta.set.clear();
	self.textures_delta.free.clear();
}

<*
 What egui emits from `Context.run_logic`, i.e. from a tick where no ui was shown. Rust: `egui::LogicOutput`.

 There is nothing to paint, but the app may still have asked the integration to do things,
 e.g. to show a hidden window again with `ViewportCommandKind.FOCUS`.
*>
struct LogicOutput
{
	<* Non-rendering related output. *>
	PlatformOutput platform_output;
	<*
	 The commands sent with `Context.send_viewport_cmd` and friends, for the (root) viewport (Rust: by viewport id).

	 Note that this contains no information about which viewports exist:
	 the integration should leave its viewports as they are.
	*>
	List{ViewportCommand} viewport_commands;
}

<* Constructors of `ViewportCommand` (Rust: `ViewportCommand::...`). *>
module egui::viewport_command;
import egui, emath, ecolor, epaint, std::collections::list;

<* Request this viewport to be closed. Rust: `ViewportCommand::Close`. *>
fn ViewportCommand close() => { .kind = CLOSE };
<* Cancel a close request. Rust: `ViewportCommand::CancelClose`. *>
fn ViewportCommand cancel_close() => { .kind = CANCEL_CLOSE };
<* Set the window title (copied into the frame by `Context.send_viewport_cmd`). Rust: `ViewportCommand::Title`. *>
fn ViewportCommand title(String title) => { .kind = TITLE, .title = title };
<* Rust: `ViewportCommand::Transparent`. *>
fn ViewportCommand transparent(bool transparent) => { .kind = TRANSPARENT, .flag = transparent };
<* Rust: `ViewportCommand::Visible`. *>
fn ViewportCommand visible(bool visible) => { .kind = VISIBLE, .flag = visible };
<* Move the window with the pointer (send while the primary button is down). Rust: `ViewportCommand::StartDrag`. *>
fn ViewportCommand start_drag() => { .kind = START_DRAG };
<* Rust: `ViewportCommand::OuterPosition`. *>
fn ViewportCommand outer_position(Pos2 pos) => { .kind = OUTER_POSITION, .pos = pos };
<* Rust: `ViewportCommand::InnerSize`. *>
fn ViewportCommand inner_size(Vec2 size) => { .kind = INNER_SIZE, .size = size };
<* Rust: `ViewportCommand::MinInnerSize`. *>
fn ViewportCommand min_inner_size(Vec2 size) => { .kind = MIN_INNER_SIZE, .size = size };
<* Rust: `ViewportCommand::MaxInnerSize`. *>
fn ViewportCommand max_inner_size(Vec2 size) => { .kind = MAX_INNER_SIZE, .size = size };
<* Resize increments (`flag` = has a value). Rust: `ViewportCommand::ResizeIncrements(Some(size))`. *>
fn ViewportCommand resize_increments(Vec2 size) => { .kind = RESIZE_INCREMENTS, .size = size, .flag = true };
<* No resize increments. Rust: `ViewportCommand::ResizeIncrements(None)`. *>
fn ViewportCommand no_resize_increments() => { .kind = RESIZE_INCREMENTS };
<* Start an interactive resize. Rust: `ViewportCommand::BeginResize`. *>
fn ViewportCommand begin_resize(ResizeDirection direction) => { .kind = BEGIN_RESIZE, .resize_direction = direction };
<* Rust: `ViewportCommand::Resizable`. *>
fn ViewportCommand resizable(bool resizable) => { .kind = RESIZABLE, .flag = resizable };
<* Rust: `ViewportCommand::EnableButtons`. *>
fn ViewportCommand enable_buttons(bool close, bool minimized, bool maximize) => { .kind = ENABLE_BUTTONS, .close = close, .minimized = minimized, .maximize = maximize };
<* Minimize or restore. Rust: `ViewportCommand::Minimized`. *>
fn ViewportCommand minimized(bool minimized) => { .kind = MINIMIZED, .flag = minimized };
<* Maximize or restore. Rust: `ViewportCommand::Maximized`. *>
fn ViewportCommand maximized(bool maximized) => { .kind = MAXIMIZED, .flag = maximized };
<* Rust: `ViewportCommand::Fullscreen`. *>
fn ViewportCommand fullscreen(bool fullscreen) => { .kind = FULLSCREEN, .flag = fullscreen };
<* Rust: `ViewportCommand::SetMonitor`. *>
fn ViewportCommand set_monitor(usz index) => { .kind = SET_MONITOR, .monitor = index };
<* Show or hide the native decorations. Rust: `ViewportCommand::Decorations`. *>
fn ViewportCommand decorations(bool decorations) => { .kind = DECORATIONS, .flag = decorations };
<* Rust: `ViewportCommand::WindowLevel`. *>
fn ViewportCommand window_level(WindowLevel level) => { .kind = WINDOW_LEVEL, .window_level = level };
<* Set the window icon (`flag` = true). Rust: `ViewportCommand::Icon(Some(icon))`. *>
fn ViewportCommand icon(IconData icon) => { .kind = ICON, .icon = icon, .flag = true };
<* Remove the window icon. Rust: `ViewportCommand::Icon(None)`. *>
fn ViewportCommand no_icon() => { .kind = ICON };
<* Rust: `ViewportCommand::IMERect`. *>
fn ViewportCommand ime_rect(Rect rect) => { .kind = IME_RECT, .rect = rect };
<* Rust: `ViewportCommand::IMEAllowed`. *>
fn ViewportCommand ime_allowed(bool allowed) => { .kind = IME_ALLOWED, .flag = allowed };
<* Rust: `ViewportCommand::IMEPurpose`. *>
fn ViewportCommand ime_purpose(IMEPurpose purpose) => { .kind = IME_PURPOSE, .ime_purpose = purpose };
<* Bring the window to the front and give it keyboard focus. Rust: `ViewportCommand::Focus`. *>
fn ViewportCommand focus() => { .kind = FOCUS };
<* Rust: `ViewportCommand::RequestUserAttention`. *>
fn ViewportCommand request_user_attention(UserAttentionType attention) => { .kind = REQUEST_USER_ATTENTION, .user_attention = attention };
<* Rust: `ViewportCommand::SetTheme`. *>
fn ViewportCommand set_theme(SystemTheme theme) => { .kind = SET_THEME, .theme = theme };
<* Rust: `ViewportCommand::ContentProtected`. *>
fn ViewportCommand content_protected(bool protected) => { .kind = CONTENT_PROTECTED, .flag = protected };
<* Rust: `ViewportCommand::CursorPosition`. *>
fn ViewportCommand cursor_position(Pos2 pos) => { .kind = CURSOR_POSITION, .pos = pos };
<* Rust: `ViewportCommand::CursorGrab`. *>
fn ViewportCommand cursor_grab(CursorGrab grab) => { .kind = CURSOR_GRAB, .cursor_grab = grab };
<* Rust: `ViewportCommand::CursorVisible`. *>
fn ViewportCommand cursor_visible(bool visible) => { .kind = CURSOR_VISIBLE, .flag = visible };
<* Rust: `ViewportCommand::MousePassthrough`. *>
fn ViewportCommand mouse_passthrough(bool passthrough) => { .kind = MOUSE_PASSTHROUGH, .flag = passthrough };
<* Take a screenshot of the next frame; `callback` gets it. Rust: `ViewportCommand::Screenshot`. *>
fn ViewportCommand screenshot(ScreenshotCallback callback) => { .kind = SCREENSHOT, .screenshot = callback };
<* Rust: `ViewportCommand::RequestCut`. *>
fn ViewportCommand request_cut() => { .kind = REQUEST_CUT };
<* Rust: `ViewportCommand::RequestCopy`. *>
fn ViewportCommand request_copy() => { .kind = REQUEST_COPY };
<* Rust: `ViewportCommand::RequestPaste`. *>
fn ViewportCommand request_paste() => { .kind = REQUEST_PASTE };
<* Rust: `ViewportCommand::RequestPaintWhileHidden`. *>
fn ViewportCommand request_paint_while_hidden() => { .kind = REQUEST_PAINT_WHILE_HIDDEN };

<* Constructors of `ViewportBuilder`. *>
module egui::viewport_builder;
import egui;

<* A builder with nothing set. Rust: `ViewportBuilder::default`. *>
fn ViewportBuilder default_() => {};
