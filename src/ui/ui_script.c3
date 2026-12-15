// Scripted UI tests (Debug builds only): the window runs a script of steps on its own timer, clicking and dragging its
// widgets the way a player would, and writes what each step found to a results file. Translated from Zig
// src/ui/UiScript.zig (release 0.8.9).
//
// Why inside the window: Raven can inject mouse input into its own window (Window.inject_mouse_*), at a widget's real
// position (Widget.get_rect), so a step never depends on the screen's scaling or on which program is in front, and a
// click can never land in another program.
//
//   GOGGLES_UI_SCRIPT=<script file>   start the window with it (Debug builds; release builds ignore it)
//   GOGGLES_UI_RESULTS=<file>         where the results go (default: the script's path + ".results.txt")
//
// A script has one step per line ("#" starts a comment). A widget is named as in the page XML; "row N" (0: the top)
// looks for it inside the Nth row of the Mod Manager's list, "dialog" inside the dialog open now (Rename box,
// conflict resolver, install chooser), "chooser_row N" inside the Nth row shown in the install chooser, "seed_row N"
// inside the Nth row of the General Settings tab's seed list.
//   tab <page widget name>                      opens the tab of that page ("mm_page": the Mod Manager), and the
//                                               grouped tab around it (Randomizer, Debug)
//   click <widget> [row N | dialog | chooser_row N | seed_row N]  a left click in the widget's middle
//   right_click <widget> [row N]                a right click (a mod row's menu)
//   hover <widget>                              moves the mouse onto the widget's middle and leaves it there (a
//                                               tooltip, a tunic preview: `wait` for it after)
//   click_popup <N> <x> <y>                     a left click in the window's Nth open popup (0: the bottom one), at
//                                               x and y as fractions of its width and height (0.5 0.5: its middle;
//                                               a color picker's popup has no named widgets)
//   menu <item text>                            clicks that item of the menu open now
//   drag row N to row M                         drags mod row N by its grip onto row M's place
//   type <text>                                 types into the widget that has the keyboard (select_all first)
//   select_all                                  Ctrl+A in the widget that has the keyboard
//   key delete|backspace|enter|escape           presses that key
//   install <archive>                           installs a mod's archive as Install Mod does after its file dialog
//   write_file <path> <text>                    writes a file (its folders made), relative to the program's folder
//   adopt_seed <seed folder>                    a seed made into that folder joins the list, as after Generate Mod
//   auto_confirm on|off                         the Mod Manager's and the seed list's yes/no questions answer yes by
//                                               themselves
//   choose <combo box> <item text>              picks that item of a drop-down (ComboBox) as a player would: it is
//                                               selected and the drop-down's OnChanged action fires
//   fire <action>                               fires a button's action (OnClicked) as its click would, for buttons
//                                               without a Name (Install to game: cl.install_overlay)
//   expect_text <label> <text>                  the label's text holds this text
//   wait <ticks>                                does nothing for that many timer ticks (0.1 s each)
//   wait_idle                                   waits until the Mod Manager and the window's worker are done
//   expect_rows <name> | <name> | ...           the Mod Manager list shows exactly these mods, in this order
//   expect_seed_rows <name> | <name> | ...      the seed list shows exactly these seeds, in this order ("-": none)
//   expect_checked <N> on|off                   mod row N's checkbox
//   expect_log <text>                           a line of the window's log holds this text
//   expect_unresolved <N>                       the Mod Manager shows N conflicts nobody chose a winner for
//   expect_button <name> <text>                 the conflict resolver's button <name> says <text>
//   expect_winners <name>                       every conflict this mod is in was settled with it winning
//   expect_info <N> <text>                      mod row N's info (files, seed, conflict) holds this text
//   expect_chooser_rows <name> | <name> | ...   the install chooser shows exactly these rows (folders and files)
//   expect_chooser_summary <text>               the install chooser's summary line holds this text
//   add_mod_file <N> <romfs path> <text>        writes a file into the kept folder of mod row N (as a player editing
//                                               it by hand would; for Reload)
//   capture <png file>                          the window's picture
//   show <widget>                               scrolls the widget into view (for a capture of it)
//   quit                                        writes the results and closes the window
// The results file gets one line per step ("ok", or "FAIL" and why) and a last line "passed N, failed M".
//
// The Mod Manager's and install chooser's state is read through their accessor methods (mod_row_count,
// conflict_winner_name...), where Zig read their fields.
module goggles::ui::ui_script;
import raven;
import goggles::ui::app, goggles::ui::mod_manager_tab, goggles::ui::mod_install_chooser;
import goggles::core::fs, goggles::formats::png;
import std::collections::list, std::core::string;

<* A step the runner doesn't know. Zig: error.UnknownStep. *>
excuse UNKNOWN_STEP;
<* A step whose words can't be read. Zig: error.BadStep. *>
excuse BAD_STEP;
<* The step's widget isn't there. Zig: error.WidgetNotFound. *>
excuse WIDGET_NOT_FOUND;

<* The name Zig's results file gives a step's failure (@errorName). *>
fn String step_error_name(fault failure)
{
	if (failure == UNKNOWN_STEP) return "UnknownStep";
	if (failure == BAD_STEP) return "BadStep";
	if (failure == WIDGET_NOT_FOUND) return "WidgetNotFound";
	return "OutOfMemory";
}

enum MouseStepKind : char
{
	MOVE,
	PRESS,
	RELEASE,
}

<* One mouse event of a click or drag, sent one per timer tick so the window lays out and acts between them. *>
struct MouseStep
{
	MouseStepKind kind;
	float x;
	float y;
	MouseButton button;
}

struct Runner
{
	alloc::Allocator allocator;
	<* the script's text (owned); `lines` point into it *>
	char[] script_text;
	String[] lines;
	usz next_line;
	String results_path;
	DString results;
	usz passed_count;
	usz failed_count;
	<* ticks left of a `wait` *>
	uint wait_ticks;
	<* `wait_idle`: running, and the ticks waited so far (it gives up after MAX_IDLE_WAIT_TICKS) *>
	bool waiting_for_idle;
	uint idle_wait_ticks;
	<* mouse events of the step in progress, one per tick *>
	List{MouseStep} mouse_steps;
	bool finished;
}

const uint MAX_IDLE_WAIT_TICKS = 1200;

<* The script being run (Debug builds; `has_active_runner` false when none was asked for). One per program: the window is one too. *>
Runner active_runner @local;
bool has_active_runner @local;

<* The script's steps: its lines without the blanks and "#" comments, trimmed (they point into `script_text`). *>
fn String[] script_steps(alloc::Allocator allocator, String script_text)
{
	List{String} steps;
	steps.init(allocator);
	foreach (raw_line : script_text.tsplit("\n"))
	{
		String line = raw_line.trim(" \t\r");
		if (line.len == 0 || line[0] == '#') continue;
		steps.push(line);
	}
	return steps.array_view();
}

<* Starts the script GOGGLES_UI_SCRIPT names, when there is one. Called once the window is filled in. *>
fn void start(App* app)
{
	String? script_path = app.environment.get("GOGGLES_UI_SCRIPT");
	if (catch script_path) return;
	alloc::Allocator allocator = app.allocator;
	char[]? script_text = fs::read_all(allocator, script_path);
	if (catch script_text)
	{
		app.write_fmt("UI script: %s couldn't be read.", script_path);
		return;
	}
	Runner runner = { .allocator = allocator, .script_text = script_text };
	if (try results_path = app.environment.get("GOGGLES_UI_RESULTS"))
	{
		runner.results_path = results_path.copy(allocator);
	}
	else
	{
		runner.results_path = string::format(allocator, "%s.results.txt", script_path);
	}
	runner.results.init(allocator);
	@pool()
	{
		runner.lines = copy_steps(allocator, script_steps(tmem, (String)script_text));
	};
	runner.mouse_steps.init(allocator);
	runner.results.appendf("UI script %s: %d steps\n", script_path, runner.lines.len);
	app.write_fmt("UI script: running %s (%d steps).", script_path, runner.lines.len);
	active_runner = runner;
	has_active_runner = true;
}

<* The steps list kept for the whole run (the steps still point into the script's text). *>
fn String[] copy_steps(alloc::Allocator allocator, String[] steps) @local
{
	String[] kept = alloc::new_array(allocator, String, steps.len);
	kept[..] = steps[..];
	return kept;
}

<* One timer tick of the script: the next mouse event, a wait, or the next step. *>
fn void tick(App* app)
{
	if (!has_active_runner) return;
	Runner* runner = &active_runner;
	if (runner.finished) return;
	if (runner.mouse_steps.len() > 0)
	{
		MouseStep step = runner.mouse_steps.pop_first()!!;
		switch (step.kind)
		{
			case MOVE: app.window.inject_mouse_move(step.x, step.y);
			case PRESS: app.window.inject_mouse_button(step.button, true);
			case RELEASE: app.window.inject_mouse_button(step.button, false);
		}
		return;
	}
	if (runner.wait_ticks > 0)
	{
		runner.wait_ticks--;
		return;
	}
	if (runner.waiting_for_idle)
	{
		bool is_idle = !app.busy && !app.mod_manager_tab.job_running && app.mod_manager_tab.pending_seed_folder_count() == 0;
		if (!is_idle && runner.idle_wait_ticks < MAX_IDLE_WAIT_TICKS)
		{
			runner.idle_wait_ticks++;
			return;
		}
		if (!is_idle)
		{
			runner.record(false, "wait_idle: still working after %d ticks (window job: %s, Mod Manager job: %s, seed folders waiting: %d)",
				runner.idle_wait_ticks, app.busy ? "yes" : "no", app.mod_manager_tab.job_running ? "yes" : "no",
				app.mod_manager_tab.pending_seed_folder_count());
		}
		runner.waiting_for_idle = false;
		return;
	}
	if (runner.next_line >= runner.lines.len)
	{
		finish(app, runner);
		return;
	}
	String line = runner.lines[runner.next_line];
	runner.next_line++;
	@pool()
	{
		if (catch failure = run_step(app, runner, line)) runner.record(false, "%s: %s", line, step_error_name(failure));
	};
}

fn void Runner.record(&self, bool passed, String format, args...) @format(2)
{
	if (passed)
	{
		self.passed_count++;
	}
	else
	{
		self.failed_count++;
	}
	self.results.append(passed ? "ok    " : "FAIL  ");
	self.results.appendf(format, ...args);
	self.results.append_char('\n');
}

fn void finish(App* app, Runner* runner) @local
{
	runner.finished = true;
	runner.results.appendf("passed %d, failed %d\n", runner.passed_count, runner.failed_count);
	// the window's log too: what the window said while the steps ran (why a step's effect didn't come)
	runner.results.append("\nthe window's log:\n");
	for (CInt log_index = 0; log_index < app.log.get_item_count(); log_index++)
	{
		runner.results.appendf("  %s\n", app.log.get_item_text(log_index));
	}
	(void)fs::write_all(runner.results_path, runner.results.str_view());
	app.write_fmt("UI script: passed %d, failed %d (%s).", runner.passed_count, runner.failed_count, runner.results_path);
}

<* Zig's std.mem.tokenizeScalar(u8, text, ' '): the words between spaces, empty ones skipped. *>
struct Words
{
	String text;
	usz index;
}

fn String? Words.next(&self)
{
	while (self.index < self.text.len && self.text[self.index] == ' ') self.index++;
	if (self.index >= self.text.len) return BAD_STEP~;
	usz start = self.index;
	while (self.index < self.text.len && self.text[self.index] != ' ') self.index++;
	return self.text[start:self.index - start];
}

<* What is left after the words read so far (its leading spaces skipped). *>
fn String Words.rest(&self)
{
	usz index = self.index;
	while (index < self.text.len && self.text[index] == ' ') index++;
	return self.text[index..];
}

fn usz? parse_row(String text) @local
{
	return (usz)text.to_ulong() ?? BAD_STEP~;
}

<* Where a step's widget is looked for. *>
enum PlaceKind : char
{
	<* anywhere in the window *>
	WINDOW,
	<* inside the Nth row of the Mod Manager's list *>
	MOD_ROW,
	<* inside the dialog open now *>
	DIALOG,
	<* inside the Nth row shown in the install chooser *>
	CHOOSER_ROW,
	<* inside the Nth row of the General Settings tab's seed list (src/ui/seed_list.c3) *>
	SEED_ROW,
}

struct Place
{
	PlaceKind kind;
	usz row;
}

struct Target
{
	String name;
	Place place;
}

<* "name", "name row N", "name dialog", "name chooser_row N", "name seed_row N". BAD_STEP for anything else. *>
fn Target? parse_target(String text)
{
	Words words = { .text = text };
	String name = words.next()!;
	String? where = words.next();
	if (catch where) return { .name = name, .place = { .kind = WINDOW } };
	if (where == "dialog") return { .name = name, .place = { .kind = DIALOG } };
	if (where == "chooser_row") return { .name = name, .place = { .kind = CHOOSER_ROW, .row = parse_row(words.next()!)! } };
	if (where == "seed_row") return { .name = name, .place = { .kind = SEED_ROW, .row = parse_row(words.next()!)! } };
	if (where != "row") return BAD_STEP~;
	return { .name = name, .place = { .kind = MOD_ROW, .row = parse_row(words.next()!)! } };
}

<* The key a `key` step names; BAD_STEP for another. *>
fn Key? key_of_name(String name)
{
	switch (name)
	{
		case "delete": return Key.DELETE;
		case "backspace": return Key.BACKSPACE;
		case "enter": return Key.ENTER;
		case "escape": return Key.ESCAPE;
		default: return BAD_STEP~;
	}
}

fn void press_key(App* app, Key key, Modifier modifiers = (Modifier)0) @local
{
	app.window.inject_key(key, true, modifiers);
	app.window.inject_key(key, false, modifiers);
}

fn void? run_step(App* app, Runner* runner, String line) @local
{
	Words words = { .text = line };
	String command = words.next()!;
	String rest = line[command.len..].trim(" ");
	ModManagerTab* tab = &app.mod_manager_tab;
	switch (command)
	{
		case "tab":
			Widget page = find_widget(app, rest, { .kind = WINDOW })!;
			// a page of a grouped tab (Randomizer, Debug) opens that tab too
			if (!app.show_page(page)) return WIDGET_NOT_FOUND~;
			runner.wait_ticks = 2;
			runner.record(true, "%s", line);
		case "click":
		case "right_click":
			Target target = parse_target(rest)!;
			Widget widget = find_widget(app, target.name, target.place)!;
			queue_click(runner, widget, command == "click" ? MouseButton.LEFT : MouseButton.RIGHT);
			runner.record(true, "%s", line);
		case "hover":
			Target target = parse_target(rest)!;
			Widget widget = find_widget(app, target.name, target.place)!;
			Rect rect = rect_of(widget);
			// from just beside the widget, as with a real mouse, so it sees the pointer arrive
			runner.mouse_steps.push({ .kind = MOVE, .x = rect.x - 4, .y = rect.middle_y() });
			runner.mouse_steps.push({ .kind = MOVE, .x = rect.middle_x(), .y = rect.middle_y() });
			runner.record(true, "%s", line);
		case "click_popup":
			CInt popup_index = words.next()!.to_int() ?? BAD_STEP~!;
			float fraction_x = words.next()!.to_float() ?? BAD_STEP~!;
			float fraction_y = words.next()!.to_float() ?? BAD_STEP~!;
			Widget popup = (Widget)app.window.get_popup(popup_index);
			if (!popup.is_valid()) return WIDGET_NOT_FOUND~;
			Rect rect = rect_of(popup);
			float point_x = rect.x + rect.width * fraction_x;
			float point_y = rect.y + rect.height * fraction_y;
			runner.mouse_steps.push({ .kind = MOVE, .x = point_x, .y = point_y });
			runner.mouse_steps.push({ .kind = MOVE, .x = point_x, .y = point_y });
			runner.mouse_steps.push({ .kind = PRESS, .button = MouseButton.LEFT });
			runner.mouse_steps.push({ .kind = RELEASE, .button = MouseButton.LEFT });
			runner.wait_ticks = 3;
			runner.record(true, "%s", line);
		case "menu":
			Widget item = find_menu_item(app, rest) ?? WIDGET_NOT_FOUND~!;
			Rect rect = rect_of(item);
			if (rect.width > 0 && rect.height > 0)
			{
				queue_click(runner, item, MouseButton.LEFT);
				runner.record(true, "%s  (clicked at %.0f,%.0f)", line, rect.middle_x(), rect.middle_y());
				return;
			}
			// the item has no place on screen to click: its action is fired as a click would, and the menu closed
			press_key(app, Key.ESCAPE);
			raven::action_fire(item.get_action(), item);
			runner.wait_ticks = 3;
			runner.record(true, "%s  (no position: its action %s fired)", line, item.get_action());
		case "choose":
			String combo_name = words.next()!;
			String item_text = words.rest().trim(" ");
			Widget widget = find_widget(app, combo_name, { .kind = WINDOW })!;
			if (widget.get_type() != COMBO_BOX) return WIDGET_NOT_FOUND~;
			ComboBox combo = (ComboBox)widget;
			CInt item_index = 0;
			while (true)
			{
				if (item_index >= combo.get_item_count()) return BAD_STEP~;
				if (combo.get_item_text(item_index).str_view() == item_text) break;
				item_index++;
			}
			combo.set_selected(item_index);
			raven::action_fire(widget.get_action(), widget);
			runner.wait_ticks = 2;
			runner.record(true, "%s  (item %d, action %s)", line, item_index, widget.get_action());
		case "fire":
			raven::action_fire(rest.zstr_tcopy(), raven::INVALID_ID);
			runner.wait_ticks = 2;
			runner.record(true, "%s", line);
		case "expect_text":
			String label_name = words.next()!;
			String wanted_text = words.rest().trim(" ");
			Widget widget = find_widget(app, label_name, { .kind = WINDOW })!;
			if (widget.get_type() != LABEL) return WIDGET_NOT_FOUND~;
			String shown = ((Label)widget).get_text().str_view();
			runner.record(shown.contains(wanted_text), "%s  (shows: %s)", line, shown);
		case "drag":
			// drag row N to row M
			(void)words.next(); // "row"
			usz source_row = parse_row(words.next()!)!;
			(void)words.next(); // "to"
			(void)words.next(); // "row"
			usz target_row = parse_row(words.next()!)!;
			Widget grip = find_widget(app, "mm_row_grip", { .kind = MOD_ROW, .row = source_row })!;
			Widget target = find_widget(app, "mm_row", { .kind = MOD_ROW, .row = target_row })!;
			queue_drag(runner, grip, target, target_row < source_row);
			runner.record(true, "%s", line);
		case "type":
			app.window.inject_text(rest.zstr_tcopy());
			runner.record(true, "%s", line);
		case "key":
			press_key(app, key_of_name(rest)!);
			runner.record(true, "%s", line);
		case "write_file":
			String path = words.next()!;
			String text = words.rest().trim(" ");
			write_file_with_folders(path, text)!;
			runner.record(true, "%s", line);
		case "adopt_seed":
			mod_manager_tab::adopt_new_seed(app, rest);
			runner.record(true, "%s", line);
		case "install":
			mod_manager_tab::install_archive(app, rest);
			runner.record(true, "%s", line);
		case "select_all":
			press_key(app, Key.A, Modifier.CTRL);
			runner.record(true, "%s", line);
		case "auto_confirm":
			tab.auto_confirm = rest == "on";
			app.seed_list.auto_confirm = rest == "on";
			runner.record(true, "%s", line);
		case "wait":
			runner.wait_ticks = rest.to_uint() ?? BAD_STEP~!;
		case "wait_idle":
			runner.waiting_for_idle = true;
			runner.idle_wait_ticks = 0;
		case "expect_rows":
			DString shown_text;
			shown_text.init(tmem);
			for (usz index = 0; index < tab.mod_row_count(); index++)
			{
				if (index > 0) shown_text.append(" | ");
				shown_text.append(tab.mod_row_display_name(index));
			}
			bool matches = true;
			usz row_index = 0;
			foreach (expected_name : rest.tsplit("|"))
			{
				String name = expected_name.trim(" ");
				if (row_index >= tab.mod_row_count() || name != tab.mod_row_display_name(row_index)) matches = false;
				row_index++;
			}
			if (row_index != tab.mod_row_count()) matches = false;
			runner.record(matches, "%s  (shown: %s)", line, shown_text.str_view());
		case "expect_seed_rows":
			// the seed list's rows ("-" alone: no seeds), as seed names
			DString shown_seeds;
			shown_seeds.init(tmem);
			foreach (index, seed_row : app.seed_list.rows)
			{
				if (index > 0) shown_seeds.append(" | ");
				shown_seeds.append(seed_row.seed_name);
			}
			bool seeds_match = true;
			usz seed_index = 0;
			if (rest.trim(" ") != "-")
			{
				foreach (expected_name : rest.tsplit("|"))
				{
					String name = expected_name.trim(" ");
					if (seed_index >= (usz)app.seed_list.rows.len() || name != app.seed_list.rows[(sz)seed_index].seed_name) seeds_match = false;
					seed_index++;
				}
			}
			if (seed_index != (usz)app.seed_list.rows.len()) seeds_match = false;
			runner.record(seeds_match, "%s  (shown: %s)", line, shown_seeds.str_view());
		case "expect_checked":
			usz row = parse_row(words.next()!)!;
			bool want_on = words.next()! == "on";
			Widget widget = find_widget(app, "mm_row_check", { .kind = MOD_ROW, .row = row })!;
			if (widget.get_type() != CHECKBOX) return WIDGET_NOT_FOUND~;
			bool is_on = ((Checkbox)widget).is_checked();
			runner.record(is_on == want_on, "%s  (shown: %s)", line, is_on ? "on" : "off");
		case "expect_button":
			String button_name = words.next()!;
			String wanted = words.rest().trim(" ");
			String shown = tab.resolver_button_text(button_name);
			runner.record(shown == wanted, "%s  (shown: %s)", line, shown);
		case "expect_winners":
			// the conflicts this mod is in (others, settled before, don't count)
			bool all_won = false;
			DString shown;
			shown.init(tmem);
			for (usz index = 0; index < tab.conflict_row_count(); index++)
			{
				if (tab.conflict_existing_name(index) != rest && tab.conflict_incoming_name(index) != rest) continue;
				if (shown.len() == 0) all_won = true;
				String winner = tab.conflict_winner_name(index) ?? "nobody";
				if (winner != rest) all_won = false;
				shown.appendf("%s; ", winner);
			}
			runner.record(all_won, "%s  (shown: %s)", line, shown.str_view());
		case "expect_chooser_rows":
			DString shown;
			shown.init(tmem);
			if (tab.install_chooser)
			{
				ModInstallChooser* chooser = tab.install_chooser;
				for (usz index = 0; index < chooser.shown_row_count(); index++)
				{
					if (index > 0) shown.append(" | ");
					shown.append(chooser.shown_row_name(index));
				}
			}
			runner.record(shown.str_view() == rest.trim(" "), "%s  (shown: %s)", line, shown.str_view());
		case "expect_chooser_summary":
			String summary_text = tab.install_chooser ? tab.install_chooser.summary_text() : "(no chooser open)";
			runner.record(summary_text.contains(rest.trim(" ")), "%s  (shown: %s)", line, summary_text);
		case "expect_info":
			usz row = parse_row(words.next()!)!;
			sz space = rest.index_of_char(' ') ?? BAD_STEP~!;
			String wanted = rest[space..].trim(" ");
			if (row >= tab.mod_row_count()) return WIDGET_NOT_FOUND~;
			String info = tab.mod_row_info(row);
			runner.record(info.contains(wanted), "%s  (shown: %s)", line, info);
		case "add_mod_file":
			usz row = parse_row(words.next()!)!;
			String relative_path = words.next()!;
			String text = words.rest().trim(" ");
			if (row >= tab.mod_row_count()) return WIDGET_NOT_FOUND~;
			String root_folder = tab.manager_root_folder() ?? WIDGET_NOT_FOUND~!;
			String path = fs::join(tmem, root_folder, "backups", tab.mod_row_mod_id(row), "data", "romfs", relative_path);
			write_file_with_folders(path, text)!;
			runner.record(true, "%s", line);
		case "expect_unresolved":
			usz wanted = (usz)rest.to_ulong() ?? BAD_STEP~!;
			usz unresolved = 0;
			for (usz index = 0; index < tab.conflict_row_count(); index++)
			{
				if (!@ok(tab.conflict_winner_name(index))) unresolved++;
			}
			runner.record(unresolved == wanted, "%s  (shown: %d)", line, unresolved);
		case "expect_log":
			bool found = false;
			for (CInt index = 0; index < app.log.get_item_count(); index++)
			{
				if (app.log.get_item_text(index).str_view().contains(rest)) found = true;
			}
			runner.record(found, "%s", line);
		case "show":
			Widget widget = find_widget(app, rest, { .kind = WINDOW })!;
			widget.scroll_into_view();
			runner.wait_ticks = 2;
			runner.record(true, "%s", line);
		case "capture":
			CInt width;
			CInt height;
			char* pixels = app.window.capture(&width, &height);
			if (!pixels) return BAD_STEP~;
			defer raven::pixels_free(pixels);
			usz size = (usz)width * (usz)height * 4;
			char[] picture = png::encode_rgba(tmem, pixels[:size], (uint)width, (uint)height);
			if (catch fs::write_all(rest, picture)) return BAD_STEP~;
			runner.record(true, "%s", line);
		case "quit":
			finish(app, runner);
			app.window.close();
		default:
			return UNKNOWN_STEP~;
	}
}

<* Writes `text` to `path`, making its folders first. BAD_STEP when either can't be done. *>
fn void? write_file_with_folders(String path, String text) @local
{
	String folder = fs::dirname(path);
	if (folder.len > 0)
	{
		if (catch fs::make_path(folder)) return BAD_STEP~;
	}
	if (catch fs::write_all(path, text)) return BAD_STEP~;
}

fn Widget? find_widget(App* app, String name, Place place) @local
{
	if (name.len >= 128) return BAD_STEP~;
	ModManagerTab* tab = &app.mod_manager_tab;
	Widget scope;
	switch (place.kind)
	{
		case WINDOW:
			scope = app.root;
		case MOD_ROW:
			if (!tab.mod_rows_box.is_valid()) return WIDGET_NOT_FOUND~;
			scope = tab.mod_rows_box.get_child((CInt)place.row);
		case DIALOG:
			scope = open_dialog_root(app);
		case CHOOSER_ROW:
			if (!tab.install_chooser) return WIDGET_NOT_FOUND~;
			Widget rows_box = tab.install_chooser.rows_box_widget();
			if (!rows_box.is_valid()) return WIDGET_NOT_FOUND~;
			scope = rows_box.get_child((CInt)place.row);
		case SEED_ROW:
			if (!app.seed_list.rows_box.is_valid()) return WIDGET_NOT_FOUND~;
			scope = app.seed_list.rows_box.get_child((CInt)place.row);
	}
	if (!scope.is_valid()) return WIDGET_NOT_FOUND~;
	if (place.kind == MOD_ROW && name == "mm_row") return scope;
	if (place.kind == SEED_ROW && name == "seed_row") return scope;
	Widget found = scope.find(name.zstr_tcopy());
	if (!found.is_valid()) return WIDGET_NOT_FOUND~;
	return found;
}

<* The top of the dialog open now (Rename box, conflict resolver or install chooser); INVALID_ID when none is open. *>
fn Widget open_dialog_root(App* app) @local
{
	ModManagerTab* tab = &app.mod_manager_tab;
	Widget current = tab.rename_input_widget();
	if (!current.is_valid()) current = tab.resolver_list_widget();
	if (!current.is_valid() && tab.install_chooser) current = tab.install_chooser.name_input_widget();
	Widget top = (Widget)raven::INVALID_ID;
	while (current.is_valid())
	{
		top = current;
		current = current.get_parent();
	}
	return top;
}

<*
 The item whose text is `text` of the menu open now: looked for in the window's popups first (where an open menu is
 laid out), then in the Mod Manager's row menu itself.
*>
fn Widget? find_menu_item(App* app, String text) @local
{
	for (CInt popup_index = 0; popup_index < app.window.get_popup_count(); popup_index++)
	{
		Widget popup = (Widget)app.window.get_popup(popup_index);
		if (!popup.is_valid()) continue;
		if (try item = find_menu_item_below(popup, text, 0)) return item;
	}
	Widget menu = app.mod_manager_tab.row_menu_widget();
	if (!menu.is_valid()) return WIDGET_NOT_FOUND~;
	return find_menu_item_below(menu, text, 0);
}

fn Widget? find_menu_item_below(Widget widget, String text, uint depth) @local
{
	if (widget.get_type() == MENU_ITEM && ((MenuItem)widget).get_text().str_view() == text) return widget;
	if (depth > 8) return WIDGET_NOT_FOUND~;
	for (CInt index = 0; index < widget.get_child_count(); index++)
	{
		Widget child = widget.get_child(index);
		if (!child.is_valid()) continue;
		if (try item = find_menu_item_below(child, text, depth + 1)) return item;
	}
	return WIDGET_NOT_FOUND~;
}

struct Rect
{
	float x;
	float y;
	float width;
	float height;
}

fn float Rect.middle_x(self) => self.x + self.width / 2;
fn float Rect.middle_y(self) => self.y + self.height / 2;

fn Rect rect_of(Widget widget) @local
{
	Rect rect;
	widget.get_rect(&rect.x, &rect.y, &rect.width, &rect.height);
	return rect;
}

fn void queue_click(Runner* runner, Widget widget, MouseButton button) @local
{
	Rect rect = rect_of(widget);
	// why the mouse comes from just beside the widget and rests a tick: the widget sees the pointer arrive (hover), as
	// with a real mouse, before it is pressed
	runner.mouse_steps.push({ .kind = MOVE, .x = rect.x - 4, .y = rect.middle_y() });
	runner.mouse_steps.push({ .kind = MOVE, .x = rect.middle_x(), .y = rect.middle_y() });
	runner.mouse_steps.push({ .kind = MOVE, .x = rect.middle_x(), .y = rect.middle_y() });
	runner.mouse_steps.push({ .kind = PRESS, .button = button });
	runner.mouse_steps.push({ .kind = RELEASE, .button = button });
	runner.wait_ticks = 3;
}

<* Presses on `grip`, moves in small steps to just past `target`'s middle (above it when moving up, below when down) and lets go there. *>
fn void queue_drag(Runner* runner, Widget grip, Widget target, bool moving_up) @local
{
	Rect grip_rect = rect_of(grip);
	float start_x = grip_rect.middle_x();
	float start_y = grip_rect.middle_y();
	Rect target_rect = rect_of(target);
	float end_y = moving_up ? target_rect.y + target_rect.height * 0.25f : target_rect.y + target_rect.height * 0.75f;
	runner.mouse_steps.push({ .kind = MOVE, .x = start_x, .y = start_y });
	runner.mouse_steps.push({ .kind = PRESS, .button = MouseButton.LEFT });
	const int STEP_COUNT = 8;
	for (int step = 1; step <= STEP_COUNT; step++)
	{
		float fraction = (float)step / STEP_COUNT;
		runner.mouse_steps.push({ .kind = MOVE, .x = start_x, .y = start_y + (end_y - start_y) * fraction });
	}
	runner.mouse_steps.push({ .kind = RELEASE, .button = MouseButton.LEFT });
	runner.wait_ticks = 3;
}
