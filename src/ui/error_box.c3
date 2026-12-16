// goggles::ui::error_box: the error box (src/ui/pages/error_box.xml; Zig src/ui/ErrorBox.zig), what the window shows
// when something fails. It says in plain language what went wrong and what the player can try (core/error_messages),
// then the details for a bug report: the error's name, the part of the randomizer, the source file and line
// (core/error_context) and where the error log is (core/error_log).
//
// Elm split (AGENTS.md section 4):
//   Model   `ErrorBoxView`, made by `error_box_view` (pure: the texts for one error, tested without a window).
//   Update  none here: the buttons' actions (`OK_ACTION`, `COPY_ACTION`) are bound once by App's bind to `on_ok` and
//           `on_copy_details`.
//   View    `show` draws the view: the box is made from its XML each time and shown as a dialog of the window, which
//           deletes it when it closes. `ErrorBoxView.plain_text` is the same view as one text (Copy Details, and the
//           plain message box when the XML can't be made).
//
// Differences from Zig: the error's name is the fault's short name written the Zig way (error_log's
// `append_zig_error_name`: io::FILE_NOT_FOUND -> "FileNotFound"), so faults named after their Zig errors read the
// same. The location's file is the bare file name ("app.c3"), as ErrorContext records it. Zig's `LogOutcome` union
// is a struct with a `was_written` flag (`log_written(path)`, `LOG_NOT_WRITTEN`).
module goggles::ui::error_box;
import raven;
import goggles::core::error_context, goggles::core::error_messages, goggles::core::error_log, goggles::version;

<* The box's page, built into the program. *>
const String ERROR_BOX_XML = (String)$embed("pages/error_box.xml");
const ZString OK_ACTION = "error_box.ok";
const ZString COPY_ACTION = "error_box.copy";
<* What the "Error log" line says when the error couldn't be written down. *>
const String LOG_NOT_WRITTEN_TEXT = "This error couldn't be written to the error log.";
<* A longer detail (a generator's whole report) is cut to this many bytes: the log has all of it. *>
const usz MAX_DETAIL_LENGTH = 2000;

<* The box couldn't be made from its XML, or a widget it fills in is missing (Zig: error.BoxNotMade). *>
excuse BOX_NOT_MADE;

<* Where the error was written down, for the box's "Error log" line (Zig: the union LogOutcome). *>
struct LogOutcome
{
	bool was_written;
	<* the error log's path when `was_written` (not owned) *>
	String path;
}

<* The error was written to the log at `path` (Zig: `.{ .written = path }`). *>
macro LogOutcome log_written(String path) => { .was_written = true, .path = path };
<* The error couldn't be written down (Zig: `.not_written`). *>
const LogOutcome LOG_NOT_WRITTEN = { .was_written = false, .path = "" };

<* Everything the box shows for one error, zero-terminated for Raven. *>
struct ErrorBoxView
{
	ZString title;
	ZString what_happened;
	ZString what_to_try;
	ZString detail;
	ZString error_name;
	ZString component;
	ZString location;
	ZString log_path;
}

<*
 The box's texts for `context`, shown under `title` (what was being done), all in `allocator` (release them with
 `ErrorBoxView.free` and the same allocator, or use a temporary one). Zig: ErrorBoxView.fromContext.
*>
fn ErrorBoxView error_box_view(alloc::Allocator allocator, String title, ErrorContext context, LogOutcome log_outcome)
{
	PlainErrorMessage plain_message = error_messages::plain_message_for(context.failure);
	// a very long message (a generator's whole report) is cut: the log has all of it
	usz detail_length = context.detail.len < MAX_DETAIL_LENGTH ? context.detail.len : MAX_DETAIL_LENGTH;
	String detail = context.detail[:detail_length].trim(" \t\r\n");
	DString error_name;
	error_name.init(allocator);
	defer error_name.free();
	error_log::append_zig_error_name(&error_name, context.failure);
	return {
		.title = title.zstr_copy(allocator),
		.what_happened = plain_message.what_happened.zstr_copy(allocator),
		.what_to_try = plain_message.what_to_try.zstr_copy(allocator),
		.detail = detail.zstr_copy(allocator),
		.error_name = error_name.copy_zstr(allocator),
		.component = context.component.zstr_copy(allocator),
		// string::format's result is zero-terminated
		.location = (ZString)string::format(allocator, "%s:%d", context.file, context.line).ptr,
		.log_path = (log_outcome.was_written ? log_outcome.path : LOG_NOT_WRITTEN_TEXT).zstr_copy(allocator),
	};
}

<* Releases the texts of a view made by `error_box_view` with the same `allocator`. *>
fn void ErrorBoxView.free(&self, alloc::Allocator allocator)
{
	foreach (ZString text : { self.title, self.what_happened, self.what_to_try, self.detail, self.error_name,
		self.component, self.location, self.log_path })
	{
		alloc::free(allocator, text);
	}
	*self = {};
}

<* The same view as one text: the box when it can't be made from its XML, and Copy Details. In `allocator`. *>
fn DString ErrorBoxView.plain_text(self, alloc::Allocator allocator)
{
	DString text;
	text.init(allocator);
	text.appendf("%s\n\n%s\n\nWhat you can try:\n%s\n", self.title, self.what_happened, self.what_to_try);
	if (self.detail.len() > 0) text.appendf("\nWhat the randomizer said:\n%s\n", self.detail);
	text.appendf("\nError: %s\nPart of the randomizer: %s\nWhere in the code: %s\nVersion: %s\nError log: %s\n",
		self.error_name, self.component, self.location, version::RELEASE_VERSION, self.log_path);
	return text;
}

<*
 Shows `view` as a dialog of `window`. If the box can't be made, the same text goes to a plain message box.
 `allocator` holds that text until the call returns (Raven copies it); pass a temporary allocator.
*>
fn void show(alloc::Allocator allocator, Window window, ErrorBoxView view)
{
	if (try content = build_box(view))
	{
		raven::dialog_open(window, content, null, null);
		return;
	}
	DString text = view.plain_text(allocator);
	defer text.free();
	ZString text_z = text.copy_zstr(allocator);
	defer alloc::free(allocator, text_z);
	raven::message_box(window, view.title, text_z, MessageButtons.OK);
}

<* The box from its XML with `view`'s texts in it, the detail row collapsed when there is no detail. *>
fn Widget? build_box(ErrorBoxView view) @local
{
	Widget content = raven::widget_create_from_xml((ZString)ERROR_BOX_XML.ptr, ERROR_BOX_XML.len) ?? BOX_NOT_MADE~!;
	if (catch fill_box(content, view))
	{
		content.destroy();
		return BOX_NOT_MADE~;
	}
	return content;
}

fn void? fill_box(Widget content, ErrorBoxView view) @local
{
	label(content, "error_box_title")!.set_text(view.title);
	label(content, "error_box_what_happened")!.set_text(view.what_happened);
	label(content, "error_box_what_to_try")!.set_text(view.what_to_try);
	label(content, "error_box_detail")!.set_text(view.detail);
	Widget detail_row = content.find("error_box_detail_row");
	if (!detail_row.is_valid()) return BOX_NOT_MADE~;
	detail_row.set_visibility(view.detail.len() > 0 ? Visibility.VISIBLE : Visibility.COLLAPSED);
	label(content, "error_box_error_name")!.set_text(view.error_name);
	label(content, "error_box_component")!.set_text(view.component);
	label(content, "error_box_location")!.set_text(view.location);
	label(content, "error_box_log_path")!.set_text(view.log_path);
}

<* The label named `name` in `content`. *>
fn Label? label(Widget content, ZString name) @local
{
	Widget widget = content.find(name);
	if (!widget.is_valid() || widget.get_type() != WidgetType.LABEL) return BOX_NOT_MADE~;
	return (Label)widget;
}

<* OK: closes the box the button is in. *>
fn void on_ok(Widget sender)
{
	if (sender.is_valid()) raven::dialog_close(sender, 1);
}

<* Copy Details: the box's texts (the one the button is in) to the clipboard. True when they were copied. *>
fn bool on_copy_details(alloc::Allocator allocator, Widget sender)
{
	Widget? box = box_around(sender);
	if (catch box) return false;
	ErrorBoxView? shown = shown_view(box);
	if (catch shown) return false;
	DString text = shown.plain_text(allocator);
	defer text.free();
	ZString text_z = text.copy_zstr(allocator);
	defer alloc::free(allocator, text_z);
	raven::clipboard_set_text(text_z);
	return true;
}

<* The texts the box `box` shows (Raven's, valid while the box is). *>
fn ErrorBoxView? shown_view(Widget box) @local
{
	return {
		.title = label(box, "error_box_title")!.get_text(),
		.what_happened = label(box, "error_box_what_happened")!.get_text(),
		.what_to_try = label(box, "error_box_what_to_try")!.get_text(),
		.detail = label(box, "error_box_detail")!.get_text(),
		.error_name = label(box, "error_box_error_name")!.get_text(),
		.component = label(box, "error_box_component")!.get_text(),
		.location = label(box, "error_box_location")!.get_text(),
		.log_path = label(box, "error_box_log_path")!.get_text(),
	};
}

<* The error box a widget is in: its nearest parent holding the box's title (with two boxes open, each button finds
   its own). *>
fn Widget? box_around(Widget widget) @local
{
	for (Widget candidate = widget; candidate.is_valid(); candidate = candidate.get_parent())
	{
		if (candidate.find("error_box_title").is_valid()) return candidate;
	}
	return BOX_NOT_MADE~;
}
