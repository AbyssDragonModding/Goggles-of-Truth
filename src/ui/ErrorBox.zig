//! The error box (src/ui/pages/error_box.xml): what the window shows when something fails. It says in plain
//! language what went wrong and what the player can try (core/error_messages.zig), then the details for a bug report:
//! the error's name, the part of the randomizer, the source file and line (core/error_context.zig) and where the
//! error log is (core/error_log.zig).
//!
//! ELM: `ErrorBoxView.fromContext` is the view's model (pure: the texts for one error), `show` draws it. The box is
//! made from its XML each time and shown as a dialog of the window, which deletes it when it closes. Its buttons'
//! actions (`ok_action`, `copy_action`) are bound once by App.bind to `onOk` and `onCopyDetails`.

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const string = @import("string");
const Allocator = std.mem.Allocator;
const ErrorContext = engine.ErrorContext;

pub const error_box_xml = @embedFile("pages/error_box.xml");
pub const ok_action = "error_box.ok";
pub const copy_action = "error_box.copy";

/// Where the error was written down, for the box's "Error log" line.
pub const LogOutcome = union(enum) {
    written: []const u8,
    not_written,
};

/// Everything the box shows for one error (zero-terminated for Raven), allocated with one allocator.
pub const ErrorBoxView = struct {
    title: [:0]const u8,
    what_happened: [:0]const u8,
    what_to_try: [:0]const u8,
    detail: [:0]const u8,
    error_name: [:0]const u8,
    component: [:0]const u8,
    location: [:0]const u8,
    log_path: [:0]const u8,

    pub fn fromContext(allocator: Allocator, title: []const u8, context: ErrorContext, log_outcome: LogOutcome) Allocator.Error!ErrorBoxView {
        const plain_message = engine.error_messages.plainMessageFor(context.err);
        return .{
            .title = try allocator.dupeSentinel(u8, title, 0),
            .what_happened = try allocator.dupeSentinel(u8, plain_message.what_happened, 0),
            .what_to_try = try allocator.dupeSentinel(u8, plain_message.what_to_try, 0),
            // a very long message (a generator's whole report) is cut: the log has all of it
            .detail = try allocator.dupeSentinel(u8, std.mem.trim(u8, context.detail[0..@min(context.detail.len, max_detail_length)], " \t\r\n"), 0),
            .error_name = try allocator.dupeSentinel(u8, @errorName(context.err), 0),
            .component = try allocator.dupeSentinel(u8, context.component, 0),
            .location = try std.fmt.allocPrintSentinel(allocator, "{s}:{d}", .{ context.file, context.line }, 0),
            .log_path = switch (log_outcome) {
                .written => |path| try allocator.dupeSentinel(u8, path, 0),
                .not_written => try allocator.dupeSentinel(u8, "This error couldn't be written to the error log.", 0),
            },
        };
    }

    /// The same as one text: the box when it can't be made from its XML, and Copy Details.
    pub fn plainText(view: ErrorBoxView, allocator: Allocator) Allocator.Error!string.String {
        var text = try string.String.fmt(allocator, "{s}\n\n{s}\n\nWhat you can try:\n{s}\n", .{ view.title, view.what_happened, view.what_to_try });
        errdefer text.deinit();
        if (view.detail.len > 0) try text.appendFmt("\nWhat the randomizer said:\n{s}\n", .{view.detail});
        try text.appendFmt("\nError: {s}\nPart of the randomizer: {s}\nWhere in the code: {s}\nVersion: {s}\nError log: {s}\n", .{
            view.error_name, view.component, view.location, engine.version.version, view.log_path,
        });
        return text;
    }
};

const max_detail_length = 2000;

/// Shows `view` as a dialog of `window`. If the box can't be made, the same text goes to a plain message box.
/// `allocator` holds the texts until the call returns (Raven copies them).
pub fn show(allocator: Allocator, window: r.Window, view: ErrorBoxView) void {
    const content = buildBox(view) catch {
        var text = view.plainText(allocator) catch return;
        defer text.deinit();
        const text_z = allocator.dupeSentinel(u8, text.slice(), 0) catch return;
        _ = r.messageBox(window, view.title, text_z, .ok);
        return;
    };
    r.dialogOpen(window, content, {}, null);
}

const BoxNotMade = error{BoxNotMade};

fn buildBox(view: ErrorBoxView) BoxNotMade!r.Widget {
    const content = r.Widget.createFromXml(error_box_xml) catch return error.BoxNotMade;
    errdefer content.destroy();
    (try label(content, "error_box_title")).setText(view.title);
    (try label(content, "error_box_what_happened")).setText(view.what_happened);
    (try label(content, "error_box_what_to_try")).setText(view.what_to_try);
    (try label(content, "error_box_detail")).setText(view.detail);
    const detail_row = content.find("error_box_detail_row") orelse return error.BoxNotMade;
    detail_row.setVisibility(if (view.detail.len > 0) .visible else .collapsed);
    (try label(content, "error_box_error_name")).setText(view.error_name);
    (try label(content, "error_box_component")).setText(view.component);
    (try label(content, "error_box_location")).setText(view.location);
    (try label(content, "error_box_log_path")).setText(view.log_path);
    return content;
}

fn label(content: r.Widget, name: [:0]const u8) BoxNotMade!r.Label {
    const widget = content.find(name) orelse return error.BoxNotMade;
    return widget.as(r.Label) orelse error.BoxNotMade;
}

/// OK: closes the box the button is in.
pub fn onOk(sender: ?r.Widget) void {
    if (sender) |button| r.dialogClose(button, 1);
}

/// Copy Details: the box's texts (the one the button is in) to the clipboard. True when they were copied.
pub fn onCopyDetails(allocator: Allocator, sender: ?r.Widget) bool {
    const box = boxAround(sender orelse return false) orelse return false;
    const texts = [_][:0]const u8{ "error_box_title", "error_box_what_happened", "error_box_what_to_try", "error_box_detail", "error_box_error_name", "error_box_component", "error_box_location", "error_box_log_path" };
    var shown: [texts.len][:0]const u8 = undefined;
    for (texts, 0..) |name, i| shown[i] = (label(box, name) catch return false).getText();
    const view = ErrorBoxView{
        .title = shown[0],
        .what_happened = shown[1],
        .what_to_try = shown[2],
        .detail = shown[3],
        .error_name = shown[4],
        .component = shown[5],
        .location = shown[6],
        .log_path = shown[7],
    };
    var text = view.plainText(allocator) catch return false;
    defer text.deinit();
    const text_z = allocator.dupeSentinel(u8, text.slice(), 0) catch return false;
    r.clipboardSetText(text_z);
    return true;
}

/// The error box a widget is in: its nearest parent holding the box's title (with two boxes open, each button
/// finds its own).
fn boxAround(widget: r.Widget) ?r.Widget {
    var current: ?r.Widget = widget;
    while (current) |candidate| : (current = candidate.getParent()) {
        if (candidate.find("error_box_title") != null) return candidate;
    }
    return null;
}
