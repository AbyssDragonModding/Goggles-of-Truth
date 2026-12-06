//! Scripted UI tests (debug builds only): the window runs a script of steps on its own timer, clicking and dragging
//! its widgets the way a player would, and writes what each step found to a results file.
//!
//! Why inside the window: Raven can inject mouse input into its own window (Window.injectMouse*), at a widget's real
//! position (Widget.getRect), so a step never depends on the screen's scaling or on which program is in front, and a
//! click can never land in another program.
//!
//!   GOGGLES_UI_SCRIPT=<script file>   start the window with it (debug builds; release builds ignore it)
//!   GOGGLES_UI_RESULTS=<file>         where the results go (default: the script's path + ".results.txt")
//!
//! A script has one step per line ("#" starts a comment). A widget is named as in the page XML; "row N" (0: the top)
//! looks for it inside the Nth row of the Mod Manager's list, "dialog" inside the dialog open now (Rename box,
//! conflict resolver, install chooser), "chooser_row N" inside the Nth row shown in the install chooser.
//!   tab <page widget name>                      opens the tab of that page ("mm_page": the Mod Manager)
//!   click <widget> [row N | dialog | chooser_row N]  a left click in the widget's middle
//!   right_click <widget> [row N]                a right click (a mod row's menu)
//!   hover <widget>                              moves the mouse onto the widget's middle and leaves it there (a
//!                                               tooltip, a tunic preview: `wait` for it after)
//!   click_popup <N> <x> <y>                     a left click in the window's Nth open popup (0: the bottom one), at
//!                                               x and y as fractions of its width and height (0.5 0.5: its middle;
//!                                               a color picker's popup has no named widgets)
//!   menu <item text>                            clicks that item of the menu open now
//!   drag row N to row M                         drags mod row N by its grip onto row M's place
//!   type <text>                                 types into the widget that has the keyboard (select_all first)
//!   select_all                                  Ctrl+A in the widget that has the keyboard
//!   key delete|backspace|enter|escape           presses that key
//!   install <archive>                           installs a mod's archive as Install Mod does after its file dialog
//!   write_file <path> <text>                    writes a file (its folders made), relative to the program's folder
//!   adopt_seed <seed folder>                    a seed made into that folder joins the list, as after Generate Mod
//!   auto_confirm on|off                         the Mod Manager's yes/no questions answer yes by themselves
//!   choose <combo box> <item text>              picks that item of a drop-down (ComboBox) as a player would: it is
//!                                               selected and the drop-down's OnChanged action fires
//!   fire <action>                               fires a button's action (OnClicked) as its click would, for buttons
//!                                               without a Name (Install to game: cl.install_overlay)
//!   expect_text <label> <text>                  the label's text holds this text
//!   wait <ticks>                                does nothing for that many timer ticks (0.1 s each)
//!   wait_idle                                   waits until the Mod Manager and the window's worker are done
//!   expect_rows <name> | <name> | ...           the Mod Manager list shows exactly these mods, in this order
//!   expect_checked <N> on|off                   mod row N's checkbox
//!   expect_log <text>                           a line of the window's log holds this text
//!   expect_unresolved <N>                       the Mod Manager shows N conflicts nobody chose a winner for
//!   expect_button <name> <text>                 the conflict resolver's button <name> says <text>
//!   expect_winners <name>                       every conflict this mod is in was settled with it winning
//!   expect_info <N> <text>                      mod row N's info (files, seed, conflict) holds this text
//!   expect_chooser_rows <name> | <name> | ...   the install chooser shows exactly these rows (folders and files)
//!   expect_chooser_summary <text>               the install chooser's summary line holds this text
//!   add_mod_file <N> <romfs path> <text>        writes a file into the kept folder of mod row N (as a player editing
//!                                               it by hand would; for Reload)
//!   capture <png file>                          the window's picture
//!   show <widget>                               scrolls the widget into view (for a capture of it)
//!   quit                                        writes the results and closes the window
//! The results file gets one line per step ("ok", or "FAIL" and why) and a last line "passed N, failed M".

const std = @import("std");
const r = @import("raven");
const engine = @import("engine");
const string = @import("string");
const App = @import("App.zig");
const Allocator = std.mem.Allocator;
const String = string.String;

/// One mouse event of a click or drag, sent one per timer tick so the window lays out and acts between them.
const MouseStep = union(enum) {
    move: struct { x: f32, y: f32 },
    press: r.MouseButton,
    release: r.MouseButton,
};

const Runner = struct {
    gpa: Allocator,
    /// the script's lines (owned)
    script_text: []u8,
    lines: std.ArrayList([]const u8) = .empty,
    next_line: usize = 0,
    results_path: String,
    results: String,
    passed_count: usize = 0,
    failed_count: usize = 0,
    /// ticks left of a `wait`
    wait_ticks: u32 = 0,
    /// `wait_idle`: ticks waited so far (it gives up after `max_idle_wait_ticks`)
    idle_wait_ticks: ?u32 = null,
    /// mouse events of the step in progress, one per tick
    mouse_steps: std.ArrayList(MouseStep) = .empty,
    finished: bool = false,
};

const max_idle_wait_ticks = 1200;

/// The script being run (debug builds; null when none was asked for). One per program: the window is one too.
var active_runner: ?Runner = null;

/// Starts the script GOGGLES_UI_SCRIPT names, when there is one. Called once the window is filled in.
pub fn start(app: *App) void {
    const script_path = app.env.get("GOGGLES_UI_SCRIPT") orelse return;
    const gpa = app.gpa;
    const script_text = app.env.fs.readAll(gpa, script_path) catch {
        app.writeFmt("UI script: {s} couldn't be read.", .{script_path});
        return;
    };
    var runner = Runner{
        .gpa = gpa,
        .script_text = script_text,
        .results_path = if (app.env.get("GOGGLES_UI_RESULTS")) |path| String.from(gpa, path) catch return else String.fmt(gpa, "{s}.results.txt", .{script_path}) catch return,
        .results = String.init(gpa),
    };
    var line_iterator = std.mem.splitScalar(u8, script_text, '\n');
    while (line_iterator.next()) |raw_line| {
        const line = std.mem.trim(u8, raw_line, " \t\r");
        if (line.len == 0 or line[0] == '#') continue;
        runner.lines.append(gpa, line) catch return;
    }
    runner.results.appendFmt("UI script {s}: {d} steps\n", .{ script_path, runner.lines.items.len }) catch {};
    app.writeFmt("UI script: running {s} ({d} steps).", .{ script_path, runner.lines.items.len });
    active_runner = runner;
}

/// One timer tick of the script: the next mouse event, a wait, or the next step.
pub fn tick(app: *App) void {
    const runner = if (active_runner) |*running| running else return;
    if (runner.finished) return;
    if (runner.mouse_steps.items.len > 0) {
        const step = runner.mouse_steps.orderedRemove(0);
        switch (step) {
            .move => |position| app.window.injectMouseMove(position.x, position.y),
            .press => |button| app.window.injectMouseButton(button, true),
            .release => |button| app.window.injectMouseButton(button, false),
        }
        return;
    }
    if (runner.wait_ticks > 0) {
        runner.wait_ticks -= 1;
        return;
    }
    if (runner.idle_wait_ticks) |*waited| {
        const is_idle = !app.busy and !app.mod_manager_tab.job_running and app.mod_manager_tab.pending_seed_folders.items.len == 0;
        if (!is_idle and waited.* < max_idle_wait_ticks) {
            waited.* += 1;
            return;
        }
        if (!is_idle) record(runner, false, "wait_idle: still working after {d} ticks", .{waited.*});
        runner.idle_wait_ticks = null;
        return;
    }
    if (runner.next_line >= runner.lines.items.len) return finish(app, runner);
    const line = runner.lines.items[runner.next_line];
    runner.next_line += 1;
    runStep(app, runner, line) catch |err| record(runner, false, "{s}: {s}", .{ line, @errorName(err) });
}

fn record(runner: *Runner, passed: bool, comptime format: []const u8, args: anytype) void {
    if (passed) runner.passed_count += 1 else runner.failed_count += 1;
    runner.results.append(if (passed) "ok    " else "FAIL  ") catch {};
    runner.results.appendFmt(format, args) catch {};
    runner.results.appendChar('\n') catch {};
}

fn finish(app: *App, runner: *Runner) void {
    runner.finished = true;
    runner.results.appendFmt("passed {d}, failed {d}\n", .{ runner.passed_count, runner.failed_count }) catch {};
    // the window's log too: what the window said while the steps ran (why a step's effect didn't come)
    runner.results.append("\nthe window's log:\n") catch {};
    var log_index: i32 = 0;
    while (log_index < app.log.getItemCount()) : (log_index += 1) {
        runner.results.appendFmt("  {s}\n", .{app.log.getItemText(log_index)}) catch {};
    }
    app.env.fs.writeAll(runner.results_path.slice(), runner.results.slice()) catch {};
    app.writeFmt("UI script: passed {d}, failed {d} ({s}).", .{ runner.passed_count, runner.failed_count, runner.results_path.slice() });
}

const StepError = error{ UnknownStep, BadStep, WidgetNotFound, OutOfMemory };

fn runStep(app: *App, runner: *Runner, line: []const u8) StepError!void {
    var words = std.mem.tokenizeScalar(u8, line, ' ');
    const command = words.next() orelse return error.BadStep;
    const rest = std.mem.trim(u8, line[command.len..], " ");
    if (std.mem.eql(u8, command, "tab")) {
        const page = try findWidget(app, rest, .window);
        const tabs = App.find(app.root, r.TabView, "tabs") catch return error.WidgetNotFound;
        const tab_index = tabs.findTab(page);
        if (tab_index < 0) return error.WidgetNotFound;
        tabs.setActive(tab_index);
        runner.wait_ticks = 2;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "click") or std.mem.eql(u8, command, "right_click")) {
        const target = try parseTarget(rest);
        const widget = try findWidget(app, target.name, target.place);
        try queueClick(runner, widget, if (std.mem.eql(u8, command, "click")) .left else .right);
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "hover")) {
        const target = try parseTarget(rest);
        const widget = try findWidget(app, target.name, target.place);
        const middle = middleOf(widget);
        const rect = widget.getRect();
        // from just beside the widget, as with a real mouse, so it sees the pointer arrive
        try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = rect.x - 4, .y = middle.y } });
        try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = middle.x, .y = middle.y } });
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "click_popup")) {
        const popup_index = std.fmt.parseInt(i32, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        const fraction_x = std.fmt.parseFloat(f32, words.next() orelse return error.BadStep) catch return error.BadStep;
        const fraction_y = std.fmt.parseFloat(f32, words.next() orelse return error.BadStep) catch return error.BadStep;
        const popup = app.window.getPopup(popup_index) orelse return error.WidgetNotFound;
        const rect = popup.getRect();
        const point_x = rect.x + rect.width * fraction_x;
        const point_y = rect.y + rect.height * fraction_y;
        try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = point_x, .y = point_y } });
        try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = point_x, .y = point_y } });
        try runner.mouse_steps.append(runner.gpa, .{ .press = .left });
        try runner.mouse_steps.append(runner.gpa, .{ .release = .left });
        runner.wait_ticks = 3;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "menu")) {
        const item = findMenuItem(app, rest) orelse return error.WidgetNotFound;
        const rect = item.getRect();
        if (rect.width > 0 and rect.height > 0) {
            try queueClick(runner, item, .left);
            return record(runner, true, "{s}  (clicked at {d:.0},{d:.0})", .{ line, rect.x + rect.width / 2, rect.y + rect.height / 2 });
        }
        // the item has no place on screen to click: its action is fired as a click would, and the menu closed
        app.window.injectKey(.escape, true, .{});
        app.window.injectKey(.escape, false, .{});
        r.actionFire(item.getAction(), item);
        runner.wait_ticks = 3;
        return record(runner, true, "{s}  (no position: its action {s} fired)", .{ line, item.getAction() });
    }
    if (std.mem.eql(u8, command, "choose")) {
        const combo_name = words.next() orelse return error.BadStep;
        const item_text = std.mem.trim(u8, words.rest(), " ");
        const widget = try findWidget(app, combo_name, .window);
        const combo = widget.as(r.ComboBox) orelse return error.WidgetNotFound;
        var item_index: i32 = 0;
        while (item_index < combo.getItemCount()) : (item_index += 1) {
            if (std.mem.eql(u8, combo.getItemText(item_index), item_text)) break;
        } else return error.BadStep;
        combo.setSelected(item_index);
        r.actionFire(widget.getAction(), widget);
        runner.wait_ticks = 2;
        return record(runner, true, "{s}  (item {d}, action {s})", .{ line, item_index, widget.getAction() });
    }
    if (std.mem.eql(u8, command, "fire")) {
        const action_z = try runner.gpa.dupeSentinel(u8, rest, 0);
        defer runner.gpa.free(action_z);
        r.actionFire(action_z, null);
        runner.wait_ticks = 2;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "expect_text")) {
        const label_name = words.next() orelse return error.BadStep;
        const wanted_text = std.mem.trim(u8, words.rest(), " ");
        const label = (try findWidget(app, label_name, .window)).as(r.Label) orelse return error.WidgetNotFound;
        const shown = label.getText();
        return record(runner, std.mem.indexOf(u8, shown, wanted_text) != null, "{s}  (shows: {s})", .{ line, shown });
    }
    if (std.mem.eql(u8, command, "drag")) {
        // drag row N to row M
        _ = words.next(); // "row"
        const source_row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        _ = words.next(); // "to"
        _ = words.next(); // "row"
        const target_row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        const grip = try findWidget(app, "mm_row_grip", .{ .mod_row = source_row });
        const target = try findWidget(app, "mm_row", .{ .mod_row = target_row });
        try queueDrag(runner, grip, target, target_row < source_row);
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "type")) {
        const text_z = try runner.gpa.dupeSentinel(u8, rest, 0);
        defer runner.gpa.free(text_z);
        app.window.injectText(text_z);
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "key")) {
        const key: r.Key = if (std.mem.eql(u8, rest, "delete")) .delete else if (std.mem.eql(u8, rest, "backspace")) .backspace else if (std.mem.eql(u8, rest, "enter")) .enter else if (std.mem.eql(u8, rest, "escape")) .escape else return error.BadStep;
        app.window.injectKey(key, true, .{});
        app.window.injectKey(key, false, .{});
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "write_file")) {
        const path = words.next() orelse return error.BadStep;
        const text = std.mem.trim(u8, words.rest(), " ");
        app.env.fs.makePath(engine.fs.dirname(path)) catch return error.BadStep;
        app.env.fs.writeAll(path, text) catch return error.BadStep;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "adopt_seed")) {
        App.ModManagerTab.adoptNewSeed(app, rest);
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "install")) {
        App.ModManagerTab.installArchive(app, rest);
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "select_all")) {
        app.window.injectKey(.a, true, .{ .ctrl = true });
        app.window.injectKey(.a, false, .{ .ctrl = true });
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "auto_confirm")) {
        app.mod_manager_tab.auto_confirm = std.mem.eql(u8, rest, "on");
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "wait")) {
        runner.wait_ticks = std.fmt.parseInt(u32, rest, 10) catch return error.BadStep;
        return;
    }
    if (std.mem.eql(u8, command, "wait_idle")) {
        runner.idle_wait_ticks = 0;
        return;
    }
    if (std.mem.eql(u8, command, "expect_rows")) {
        var expected = std.mem.splitScalar(u8, rest, '|');
        var shown_text = String.init(runner.gpa);
        defer shown_text.deinit();
        for (app.mod_manager_tab.mod_rows.items, 0..) |*row, index| {
            if (index > 0) try shown_text.append(" | ");
            try shown_text.append(row.display_name.slice());
        }
        var matches = true;
        var row_index: usize = 0;
        while (expected.next()) |expected_name| : (row_index += 1) {
            const name = std.mem.trim(u8, expected_name, " ");
            if (row_index >= app.mod_manager_tab.mod_rows.items.len or !std.mem.eql(u8, name, app.mod_manager_tab.mod_rows.items[row_index].display_name.slice())) matches = false;
        }
        if (row_index != app.mod_manager_tab.mod_rows.items.len) matches = false;
        return record(runner, matches, "{s}  (shown: {s})", .{ line, shown_text.slice() });
    }
    if (std.mem.eql(u8, command, "expect_checked")) {
        const row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        const want_on = std.mem.eql(u8, words.next() orelse return error.BadStep, "on");
        const checkbox = (try findWidget(app, "mm_row_check", .{ .mod_row = row })).as(r.Checkbox) orelse return error.WidgetNotFound;
        return record(runner, checkbox.isChecked() == want_on, "{s}  (shown: {s})", .{ line, if (checkbox.isChecked()) "on" else "off" });
    }
    if (std.mem.eql(u8, command, "expect_button")) {
        const button_name = words.next() orelse return error.BadStep;
        const wanted = std.mem.trim(u8, words.rest(), " ");
        const shown = app.mod_manager_tab.resolverButtonText(button_name);
        return record(runner, std.mem.eql(u8, shown, wanted), "{s}  (shown: {s})", .{ line, shown });
    }
    if (std.mem.eql(u8, command, "expect_winners")) {
        // the conflicts this mod is in (others, settled before, don't count)
        var all_won = false;
        var shown = String.init(runner.gpa);
        defer shown.deinit();
        for (app.mod_manager_tab.conflict_rows.items) |*row| {
            if (!std.mem.eql(u8, row.existing_name.slice(), rest) and !std.mem.eql(u8, row.incoming_name.slice(), rest)) continue;
            if (shown.length() == 0) all_won = true;
            const winner = if (row.winner_name) |*name| name.slice() else "nobody";
            if (!std.mem.eql(u8, winner, rest)) all_won = false;
            try shown.appendFmt("{s}; ", .{winner});
        }
        return record(runner, all_won, "{s}  (shown: {s})", .{ line, shown.slice() });
    }
    if (std.mem.eql(u8, command, "expect_chooser_rows")) {
        var shown: std.ArrayList(u8) = .empty;
        defer shown.deinit(runner.gpa);
        if (app.mod_manager_tab.install_chooser) |chooser| {
            for (chooser.row_widgets.items, 0..) |widgets, index| {
                if (index > 0) try shown.appendSlice(runner.gpa, " | ");
                try shown.appendSlice(runner.gpa, chooser.tree.nodes.items[widgets.node_index].name.slice());
            }
        }
        return record(runner, std.mem.eql(u8, shown.items, std.mem.trim(u8, rest, " ")), "{s}  (shown: {s})", .{ line, shown.items });
    }
    if (std.mem.eql(u8, command, "expect_chooser_summary")) {
        const summary_text: []const u8 = if (app.mod_manager_tab.install_chooser) |chooser| (if (chooser.summary) |label| label.getText() else "") else "(no chooser open)";
        return record(runner, std.mem.indexOf(u8, summary_text, std.mem.trim(u8, rest, " ")) != null, "{s}  (shown: {s})", .{ line, summary_text });
    }
    if (std.mem.eql(u8, command, "expect_info")) {
        const row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        const wanted = std.mem.trim(u8, rest[std.mem.indexOfScalar(u8, rest, ' ') orelse return error.BadStep ..], " ");
        if (row >= app.mod_manager_tab.mod_rows.items.len) return error.WidgetNotFound;
        const info = app.mod_manager_tab.mod_rows.items[row].info.slice();
        return record(runner, std.mem.indexOf(u8, info, wanted) != null, "{s}  (shown: {s})", .{ line, info });
    }
    if (std.mem.eql(u8, command, "add_mod_file")) {
        const row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        const relative_path = words.next() orelse return error.BadStep;
        const text = std.mem.trim(u8, words.rest(), " ");
        if (row >= app.mod_manager_tab.mod_rows.items.len) return error.WidgetNotFound;
        const manager = if (app.mod_manager_tab.manager) |*manager| manager else return error.WidgetNotFound;
        const path = try engine.fs.join(runner.gpa, &.{ manager.root_folder.slice(), "backups", app.mod_manager_tab.mod_rows.items[row].mod_id.slice(), "data", "romfs", relative_path });
        defer runner.gpa.free(path);
        app.env.fs.makePath(engine.fs.dirname(path)) catch return error.BadStep;
        app.env.fs.writeAll(path, text) catch return error.BadStep;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "expect_unresolved")) {
        const wanted = std.fmt.parseInt(usize, rest, 10) catch return error.BadStep;
        var unresolved: usize = 0;
        for (app.mod_manager_tab.conflict_rows.items) |*row| {
            if (row.winner_name == null) unresolved += 1;
        }
        return record(runner, unresolved == wanted, "{s}  (shown: {d})", .{ line, unresolved });
    }
    if (std.mem.eql(u8, command, "expect_log")) {
        var found = false;
        var index: i32 = 0;
        while (index < app.log.getItemCount()) : (index += 1) {
            if (std.mem.indexOf(u8, app.log.getItemText(index), rest) != null) found = true;
        }
        return record(runner, found, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "show")) {
        const widget = try findWidget(app, rest, .window);
        widget.scrollIntoView();
        runner.wait_ticks = 2;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "capture")) {
        const picture = app.window.capture(runner.gpa) catch return error.BadStep;
        defer picture.deinit(runner.gpa);
        const png = engine.png.encodeRgba(runner.gpa, picture.pixels, @intCast(picture.width), @intCast(picture.height)) catch return error.OutOfMemory;
        defer runner.gpa.free(png);
        app.env.fs.writeAll(rest, png) catch return error.BadStep;
        return record(runner, true, "{s}", .{line});
    }
    if (std.mem.eql(u8, command, "quit")) {
        finish(app, runner);
        app.window.close();
        return;
    }
    return error.UnknownStep;
}

const Place = union(enum) {
    /// anywhere in the window
    window,
    /// inside the Nth row of the Mod Manager's list
    mod_row: usize,
    /// inside the dialog open now
    dialog,
    /// inside the Nth row shown in the install chooser
    chooser_row: usize,
};

fn parseTarget(text: []const u8) StepError!struct { name: []const u8, place: Place } {
    var words = std.mem.tokenizeScalar(u8, text, ' ');
    const name = words.next() orelse return error.BadStep;
    const where = words.next() orelse return .{ .name = name, .place = .window };
    if (std.mem.eql(u8, where, "dialog")) return .{ .name = name, .place = .dialog };
    if (std.mem.eql(u8, where, "chooser_row")) {
        const chooser_row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
        return .{ .name = name, .place = .{ .chooser_row = chooser_row } };
    }
    if (!std.mem.eql(u8, where, "row")) return error.BadStep;
    const row = std.fmt.parseInt(usize, words.next() orelse return error.BadStep, 10) catch return error.BadStep;
    return .{ .name = name, .place = .{ .mod_row = row } };
}

fn findWidget(app: *App, name: []const u8, place: Place) StepError!r.Widget {
    var name_buffer: [128]u8 = undefined;
    const name_z = std.fmt.bufPrintSentinel(&name_buffer, "{s}", .{name}, 0) catch return error.BadStep;
    const scope: r.Widget = switch (place) {
        .window => app.root,
        .mod_row => |row| app.mod_manager_tab.mod_rows_box.getChild(@intCast(row)) orelse return error.WidgetNotFound,
        .dialog => openDialogRoot(app) orelse return error.WidgetNotFound,
        .chooser_row => |row| blk: {
            const chooser = app.mod_manager_tab.install_chooser orelse return error.WidgetNotFound;
            const rows_box = chooser.rows_box orelse return error.WidgetNotFound;
            break :blk rows_box.getChild(@intCast(row)) orelse return error.WidgetNotFound;
        },
    };
    if (place == .mod_row and std.mem.eql(u8, name, "mm_row")) return scope;
    return scope.find(name_z) orelse error.WidgetNotFound;
}

/// The top of the dialog open now (Rename box or conflict resolver), or null.
fn openDialogRoot(app: *App) ?r.Widget {
    const tab = &app.mod_manager_tab;
    const chooser_input: ?r.TextInput = if (tab.install_chooser) |chooser| chooser.name_input else null;
    var current: ?r.Widget = if (tab.rename_input) |input| input.widget() else if (tab.resolver_list) |list| list.widget() else if (chooser_input) |input| input.widget() else return null;
    var top: ?r.Widget = null;
    while (current) |widget| : (current = widget.getParent()) top = widget;
    return top;
}

/// The item whose text is `text` of the menu open now: looked for in the window's popups first (where an open menu
/// is laid out), then in the Mod Manager's row menu itself.
fn findMenuItem(app: *App, text: []const u8) ?r.Widget {
    var popup_index: i32 = 0;
    while (popup_index < app.window.getPopupCount()) : (popup_index += 1) {
        const popup = app.window.getPopup(popup_index) orelse continue;
        if (findMenuItemBelow(popup, text, 0)) |item| return item;
    }
    const menu = app.mod_manager_tab.row_menu orelse return null;
    return findMenuItemBelow(menu.widget(), text, 0);
}

fn findMenuItemBelow(widget: r.Widget, text: []const u8, depth: u32) ?r.Widget {
    if (widget.as(r.MenuItem)) |item| {
        if (std.mem.eql(u8, item.getText(), text)) return widget;
    }
    if (depth > 8) return null;
    var index: i32 = 0;
    while (index < widget.getChildCount()) : (index += 1) {
        const child = widget.getChild(index) orelse continue;
        if (findMenuItemBelow(child, text, depth + 1)) |item| return item;
    }
    return null;
}

fn middleOf(widget: r.Widget) struct { x: f32, y: f32 } {
    const rect = widget.getRect();
    return .{ .x = rect.x + rect.width / 2, .y = rect.y + rect.height / 2 };
}

fn queueClick(runner: *Runner, widget: r.Widget, button: r.MouseButton) StepError!void {
    const middle = middleOf(widget);
    // why the mouse comes from just beside the widget and rests a tick: the widget sees the pointer arrive (hover), as
    // with a real mouse, before it is pressed
    const rect = widget.getRect();
    try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = rect.x - 4, .y = middle.y } });
    try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = middle.x, .y = middle.y } });
    try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = middle.x, .y = middle.y } });
    try runner.mouse_steps.append(runner.gpa, .{ .press = button });
    try runner.mouse_steps.append(runner.gpa, .{ .release = button });
    runner.wait_ticks = 3;
}

/// Presses on `grip`, moves in small steps to just past `target`'s middle (above it when moving up, below when down)
/// and lets go there.
fn queueDrag(runner: *Runner, grip: r.Widget, target: r.Widget, moving_up: bool) StepError!void {
    const start_point = middleOf(grip);
    const target_rect = target.getRect();
    const end_y = if (moving_up) target_rect.y + target_rect.height * 0.25 else target_rect.y + target_rect.height * 0.75;
    try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = start_point.x, .y = start_point.y } });
    try runner.mouse_steps.append(runner.gpa, .{ .press = .left });
    const step_count = 8;
    for (1..step_count + 1) |step| {
        const fraction = @as(f32, @floatFromInt(step)) / step_count;
        try runner.mouse_steps.append(runner.gpa, .{ .move = .{ .x = start_point.x, .y = start_point.y + (end_y - start_point.y) * fraction } });
    }
    try runner.mouse_steps.append(runner.gpa, .{ .release = .left });
    runner.wait_ticks = 3;
}
