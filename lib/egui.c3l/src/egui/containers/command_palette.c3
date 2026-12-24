<*
 Command palette: a search box over a filtered, scrollable list of commands, like VS Code's Ctrl+Shift+P.
 C3 extension (not in egui).

   PaletteCommand[] commands = {
       palette_command::new("Save").category("File").shortcut({ modifiers::COMMAND, S }).id(CMD_SAVE),
       palette_command::new("Close Window").category("View").id(CMD_CLOSE),
       palette_command::new("Undo").category("Edit").enabled(app.can_undo).id(CMD_UNDO),
   };
   CommandPaletteOutput o = command_palette::new(id::new("palette"))
       .shortcut({ modifiers::COMMAND.plus(modifiers::SHIFT), P })
       .show(ctx, commands);
   if (o.has_run) app.run(commands[o.run_index].id_);

 The query is matched against "Category: Label" with a case-insensitive fuzzy subsequence match, ranked
 prefix > word start > contiguous > scattered (ties keep the order of `commands`); the matched characters are
 highlighted. Up / Down move the selection (wrapping) and skip disabled commands, Page Up / Page Down move a page,
 Ctrl+Home / Ctrl+End (Cmd on Mac) jump to the first / last command, Enter or a click runs the selected command and
 closes the palette, Escape or a click outside closes it. While the query is empty, the most recently run commands
 come first.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* How a command matched the query, best first. C3 extension (not in egui). *>
enum CommandMatchKind : char
{
	<* The text, or the label after the category, starts with the query. *>
	PREFIX,
	<* The query appears at the start of a word, or its characters are the initials of words ("fs" in "File: Save"). *>
	WORD_START,
	<* The query appears somewhere in the text. *>
	CONTIGUOUS,
	<* The characters of the query appear in order, with gaps. *>
	SCATTERED,
}

<* The result of matching a query against a command's text. C3 extension (not in egui). *>
struct CommandMatch
{
	CommandMatchKind kind;  // how it matched (the rank)
	ByteRange[] ranges;  // the matched bytes of the text, ascending and merged; owned by the matcher's allocator
}

<*
 One command in a `CommandPalette`; the caller passes them to `CommandPalette.show` every frame.
 C3 extension (not in egui).
*>
struct PaletteCommand
{
	String label;  // what to show and match
	String category_;  // shown before the label as "Category: Label" and matched with it; empty: none
	String shortcut_text_;  // shown right-aligned; empty: `shortcut_` if set, else none
	bool has_shortcut;  // is `shortcut_` set
	KeyboardShortcut shortcut_;  // shown right-aligned (formatted with `Context.format_shortcut`); not consumed
	bool disabled;  // shown greyed out, skipped by the keyboard and never run
	ulong id_;  // the caller's id for the command (see `CommandPaletteOutput.run_id`); 0: none
}

<* Show "Category: Label" (borrowed: must outlive `show`). C3 extension (not in egui). *>
fn PaletteCommand PaletteCommand.category(self, String category) { self.category_ = category; return self; }
<* Show `text` right-aligned, e.g. "Ctrl+S" (borrowed). Overrides `shortcut`. C3 extension (not in egui). *>
fn PaletteCommand PaletteCommand.shortcut_text(self, String text) { self.shortcut_text_ = text; return self; }
<*
 Show this shortcut right-aligned, formatted for the platform. The palette only shows it: the application handles
 the shortcut itself. C3 extension (not in egui).
*>
fn PaletteCommand PaletteCommand.shortcut(self, KeyboardShortcut shortcut) { self.has_shortcut = true; self.shortcut_ = shortcut; return self; }
<* A disabled command is greyed out, skipped by the keyboard and never run (default: enabled). C3 extension (not in egui). *>
fn PaletteCommand PaletteCommand.enabled(self, bool enabled) { self.disabled = !enabled; return self; }
<*
 Your id for the command, returned as `CommandPaletteOutput.run_id`; a non-zero id also identifies the command in
 the recently used list (else its text does). C3 extension (not in egui).
*>
fn PaletteCommand PaletteCommand.id(self, ulong id) { self.id_ = id; return self; }

<* Is the command enabled? C3 extension (not in egui). *>
fn bool PaletteCommand.is_enabled(&self) => !self.disabled;

<* "Category: Label", or the label (allocated with `allocator` when there is a category). C3 extension (not in egui). *>
fn String PaletteCommand.text(&self, Allocator allocator = tmem)
	=> self.category_.len ? string::format(allocator, "%s: %s", self.category_, self.label) : self.label;

<* Where the label starts in `text()`, in bytes. *>
fn sz PaletteCommand.label_start(&self) => self.category_.len ? self.category_.len + 2 : 0;

<* The key of the command in the recently used list. *>
fn Id PaletteCommand.recent_key(&self)
	=> self.id_ ? id::new("egui::command_palette::id").with_int(self.id_) : id::new(self.category_).with(self.label);

<* A command that matched the query: what `command_palette::filter` returns, in display order. C3 extension (not in egui). *>
struct PaletteRow
{
	sz index;  // index of the command in the slice given to `filter` / `show`
	CommandMatch matched;  // how it matched, and which bytes of its `text()` to highlight
}

<* The state of a command palette, kept in egui memory under the palette's id. C3 extension (not in egui). *>
struct CommandPaletteState
{
	bool open_;  // is the palette open
	bool fresh;  // opened since the last `show`: focus the query, select the first command, ignore this frame's click
	bool visible;  // was the palette shown by the last `show` (to report a close done outside `show`)
	DString query;  // the text in the search box
	sz selected;  // the selected row (index into the rows shown), -1: none
	List{Id} recent;  // keys of the commands run, most recent first
}

<* Open the palette with an empty query (from the next `show`). C3 extension (not in egui). *>
fn void CommandPaletteState.open(&self)
{
	if (self.open_) return;
	self.open_ = true;
	self.fresh = true;
}

<* Close the palette. C3 extension (not in egui). *>
fn void CommandPaletteState.close(&self)
{
	self.open_ = false;
	self.fresh = false;
}

<* Is the palette open? C3 extension (not in egui). *>
fn bool CommandPaletteState.is_open(&self) => self.open_;

<* The keys of the recently run commands, most recent first (see `PaletteCommand.id`). C3 extension (not in egui). *>
fn Id[] CommandPaletteState.recent_keys(&self) => self.recent.array_view();

<* Free the query and the recent list (called by Memory). *>
fn void CommandPaletteState.free(&self)
{
	self.query.free();
	self.recent.free();
}

<* Put `key` first in the recently used list, keeping at most `max` entries (done by `show` when a command runs). C3 extension (not in egui). *>
fn void CommandPaletteState.push_recent(&self, Id key, sz max)
{
	foreach (i, k : self.recent)
	{
		if (k != key) continue;
		self.recent.remove_at(i);
		break;
	}
	if (max == 0) return;
	self.recent.insert_at(0, key);
	while (self.recent.len() > max) self.recent.remove_last();
}

<* What `CommandPalette.show` returns. C3 extension (not in egui). *>
struct CommandPaletteOutput
{
	bool has_run;  // was a command run this frame (with Enter or a click)
	sz run_index;  // the index in `commands` of the command run
	ulong run_id;  // its `PaletteCommand.id_`
	bool is_open;  // is the palette open after this frame
	bool closed;  // did it close this frame (a command was run, Escape, a click outside, or the shortcut)
	sz num_matches;  // how many commands match the query (0: the "No matching commands" row is shown)
	bool has_selection;  // is a command selected
	sz selected_index;  // the index in `commands` of the selected command
	bool has_response;  // is `response` set (the palette was shown)
	Response response;  // the response of the palette's area
}

<*
 A command palette: a popup near the top of the screen with a search box and a filtered, scrollable list of
 commands, like VS Code's Ctrl+Shift+P. Open it with its `shortcut` or `open`, and call `show` every frame.
 C3 extension (not in egui).

 Styling: the popup's frame is a `command_palette` (a sub-kind of `popup`, so `popup` rules apply to it too, and
 `command_palette text_edit` styles the search box); the list rows are `command_palette_item`s (a sub-kind of
 `selectable`, with the class `CLASS_ITEM`, `.command_palette_item`): `:selected` is the selected row, `accent-color` the highlighted matches.
*>
struct CommandPalette
{
	Id id;  // the id of the palette's state and area
	bool has_shortcut;  // is `shortcut_` set
	KeyboardShortcut shortcut_;  // toggles the palette
	String hint_text_;  // shown in the empty search box
	String no_matches_text_;  // shown when nothing matches
	float width_;  // the widest the palette gets
	sz max_rows_;  // the most rows shown before the list scrolls
	sz max_recent_;  // how many recently run commands to remember
}

<* Toggle the palette when this shortcut is pressed (e.g. Ctrl+Shift+P). C3 extension (not in egui). *>
fn CommandPalette CommandPalette.shortcut(self, KeyboardShortcut shortcut) { self.has_shortcut = true; self.shortcut_ = shortcut; return self; }
<* The hint shown in the empty search box (default: "Type a command"). C3 extension (not in egui). *>
fn CommandPalette CommandPalette.hint_text(self, String hint_text) { self.hint_text_ = hint_text; return self; }
<* The text of the row shown when nothing matches (default: "No matching commands"). C3 extension (not in egui). *>
fn CommandPalette CommandPalette.no_matches_text(self, String text) { self.no_matches_text_ = text; return self; }
<* The widest the palette gets; it is narrower on small screens (default: 600). C3 extension (not in egui). *>
fn CommandPalette CommandPalette.width(self, float width) { self.width_ = width; return self; }
<* The most rows shown before the list scrolls (default: 10). C3 extension (not in egui). *>
fn CommandPalette CommandPalette.max_rows(self, sz max_rows) { self.max_rows_ = max_rows; return self; }
<*
 How many recently run commands to remember and list first while the query is empty (default: 5; 0: none).
 C3 extension (not in egui).
*>
fn CommandPalette CommandPalette.max_recent(self, sz max_recent) { self.max_recent_ = max_recent; return self; }

<* The palette's state in egui memory (created closed). C3 extension (not in egui). *>
fn CommandPaletteState* CommandPalette.state(&self, Context* ctx) => command_palette::state(ctx, self.id);
<* Open the palette with an empty query. C3 extension (not in egui). *>
fn void CommandPalette.open(&self, Context* ctx) => self.state(ctx).open();
<* Close the palette. C3 extension (not in egui). *>
fn void CommandPalette.close(&self, Context* ctx) => self.state(ctx).close();
<* Is the palette open? C3 extension (not in egui). *>
fn bool CommandPalette.is_open(&self, Context* ctx) => self.state(ctx).is_open();

<* The id of the search box. *>
fn Id CommandPalette.query_id(&self) => self.id.with("query");

<* Keys pressed while the palette was open, consumed before the search box sees them. *>
struct PaletteKeys @private
{
	sz down;
	sz up;
	sz page_down;
	sz page_up;
	bool home;
	bool end;
	bool run;
	bool escape;
}

<* Data for the palette contents. *>
struct PaletteCall @private
{
	CommandPalette* palette;
	CommandPaletteState* state;
	PaletteCommand[] commands;
	PaletteKeys keys;
	float width;
	float row_height;
	PaletteRow[] rows;
	bool scroll_to_selected;
	bool has_run;
	sz run_index;
}

<*
 Show the palette if it is open; call every frame. `commands` is the full list (borrowed for this call): the
 palette filters it with the query. Also toggles the palette when its shortcut is pressed.
 C3 extension (not in egui).
*>
fn CommandPaletteOutput CommandPalette.show(&self, Context* ctx, PaletteCommand[] commands)
{
	CommandPaletteState* state = self.state(ctx);
	Allocator memory_allocator = ctx.memory().allocator ?: mem;
	if (!state.query) state.query.init(memory_allocator);
	if (!state.recent.is_initialized()) state.recent.init(memory_allocator);
	CommandPaletteOutput out;
	bool was_open = state.visible;
	if (self.has_shortcut && ctx.input().consume_shortcut(self.shortcut_))
	{
		if (state.open_)
		{
			state.close();
		}
		else
		{
			state.open();
		}
	}
	Id query_id = self.query_id();
	if (!state.open_)
	{
		if (was_open)
		{
			out.closed = true;
			ctx.memory().surrender_focus(query_id);
		}
		state.visible = false;
		return out;
	}

	bool fresh = state.fresh;
	if (fresh)
	{
		state.query.clear();
		state.selected = -1;
	}

	// Consume the palette keys before the search box sees them.
	PaletteCall call = { .palette = self, .state = state, .commands = commands };
	InputState* input = ctx.input();
	call.keys.down = consume_unmodified_key(input, ARROW_DOWN);
	call.keys.up = consume_unmodified_key(input, ARROW_UP);
	call.keys.page_down = consume_unmodified_key(input, PAGE_DOWN);
	call.keys.page_up = consume_unmodified_key(input, PAGE_UP);
	call.keys.home = input.consume_key(modifiers::COMMAND, HOME);
	call.keys.end = input.consume_key(modifiers::COMMAND, END);
	call.keys.run = consume_unmodified_key(input, ENTER) > 0;
	call.keys.escape = consume_unmodified_key(input, ESCAPE) > 0;
	if (call.keys.escape)
	{
		state.close();
		state.visible = false;
		ctx.memory().surrender_focus(query_id);
		out.closed = true;
		return out;
	}

	Rect screen = ctx.content_rect();
	call.width = math::max(math::min(self.width_, screen.width() - 32.0f), 120.0f);
	call.row_height = ctx.style.spacing.interact_size.y;
	Pos2 top = { screen.center().x, screen.min.y + math::min(64.0f, screen.height() * 0.1f) };

	// Keep keyboard focus in the search box while open.
	if (!ctx.memory().has_focus(query_id)) ctx.memory().request_focus(query_id);

	Area area = area::new(self.id)
		.info(ui_stack_info::new(POPUP).with_style_kind(COMMAND_PALETTE))
		.order(FOREGROUND)
		.pivot(emath::CENTER_TOP)
		.fixed_pos(top)
		.fade_in(false)
		.role(DIALOG)
		.accessible_name("Command palette");
	InnerResponse inner = area.show(ctx, fn (Ui* ui, void* data) {
		PaletteCall* c = data;
		Frame f = frame::popup(&ui.style);
		c.width = math::max(c.width - f.total_margin_sum().x, 60.0f);  // the width is the outer width
		f.show(ui, &palette_contents, c);
	}, &call);
	out.has_response = true;
	out.response = inner.response;

	bool close = false;
	if (call.has_run)
	{
		PaletteCommand* cmd = &commands[call.run_index];
		out.has_run = true;
		out.run_index = call.run_index;
		out.run_id = cmd.id_;
		state.push_recent(cmd.recent_key(), self.max_recent_);
		close = true;
	}
	// A click that opened the palette (e.g. on a button) must not close it again.
	if (!fresh && inner.response.clicked_elsewhere()) close = true;

	out.num_matches = call.rows.len;
	if (state.selected >= 0 && state.selected < call.rows.len)
	{
		out.has_selection = true;
		out.selected_index = call.rows[state.selected].index;
	}
	state.fresh = false;
	if (close)
	{
		state.close();
		ctx.memory().surrender_focus(query_id);
		out.closed = true;
	}
	out.is_open = state.open_;
	state.visible = state.open_;
	return out;
}

<* The first enabled row at or after `from` going in direction `step` (no wrapping), or -1. *>
fn sz palette_find_enabled(PaletteCall* c, sz from, sz step) @private
{
	for (sz i = from; i >= 0 && i < c.rows.len; i += step)
	{
		if (c.commands[c.rows[i].index].is_enabled()) return i;
	}
	return -1;
}

<* The next enabled row after `from` in direction `step`, wrapping around; `from` itself if it is the only one; -1: none. *>
fn sz palette_step_wrapping(PaletteCall* c, sz from, sz step) @private
{
	sz len = c.rows.len;
	if (len == 0) return -1;
	if (from < 0) return step > 0 ? palette_find_enabled(c, 0, 1) : palette_find_enabled(c, len - 1, -1);
	sz i = from;
	for (sz n = 0; n < len; n++)
	{
		i = (i + step + len) % len;
		if (c.commands[c.rows[i].index].is_enabled()) return i;
	}
	return -1;
}

<* Apply the navigation keys to the selection. *>
fn void palette_navigate(PaletteCall* c) @private
{
	CommandPaletteState* state = c.state;
	PaletteKeys* k = &c.keys;
	sz len = c.rows.len;
	bool moved = false;
	for (sz n = 0; n < k.down; n++) { state.selected = palette_step_wrapping(c, state.selected, 1); moved = true; }
	for (sz n = 0; n < k.up; n++) { state.selected = palette_step_wrapping(c, state.selected, -1); moved = true; }
	sz page = math::max((sz)c.palette.max_rows_ - 1, (sz)1);
	if (len > 0)
	{
		for (sz n = 0; n < k.page_down; n++)
		{
			sz target = math::min(math::max(state.selected, (sz)0) + page, len - 1);
			sz found = palette_find_enabled(c, target, 1);
			state.selected = found >= 0 ? found : palette_find_enabled(c, target, -1);
			moved = true;
		}
		for (sz n = 0; n < k.page_up; n++)
		{
			sz target = math::max(math::max(state.selected, (sz)0) - page, (sz)0);
			sz found = palette_find_enabled(c, target, -1);
			state.selected = found >= 0 ? found : palette_find_enabled(c, target, 1);
			moved = true;
		}
		if (k.home) { state.selected = palette_find_enabled(c, 0, 1); moved = true; }
		if (k.end) { state.selected = palette_find_enabled(c, len - 1, -1); moved = true; }
	}
	if (moved) c.scroll_to_selected = true;
}

<* The search box and the list. *>
fn void palette_contents(Ui* ui, void* data) @private
{
	PaletteCall* c = data;
	CommandPaletteState* state = c.state;
	CommandPalette* p = c.palette;
	ui.set_width(c.width);

	String hint = p.hint_text_.len ? p.hint_text_ : "Type a command";
	TextEditOutput te = text_edit::singleline(&state.query)
		.id(p.query_id())
		.hint_text(hint)
		.desired_width(c.width)
		.show(ui);

	// Filter with the query as edited this frame.
	Allocator fa = ui.ctx.frame_allocator();
	Id[] recent = p.max_recent_ ? state.recent.array_view() : (Id[]){};
	c.rows = command_palette::filter(c.commands, state.query.str_view(), recent, fa);

	// A new query selects the first enabled command; otherwise keep the selection on an enabled row.
	if (te.response.changed() || state.selected < 0 || state.selected >= c.rows.len)
	{
		state.selected = palette_find_enabled(c, 0, 1);
		c.scroll_to_selected = true;
	}
	else if (!c.commands[c.rows[state.selected].index].is_enabled())
	{
		sz found = palette_find_enabled(c, state.selected, 1);
		state.selected = found >= 0 ? found : palette_find_enabled(c, state.selected, -1);
	}
	palette_navigate(c);
	if (c.keys.run && state.selected >= 0)
	{
		c.has_run = true;
		c.run_index = c.rows[state.selected].index;
	}

	ui.add_space(ui.style.spacing.item_spacing.y);
	if (c.rows.len == 0)
	{
		String text = p.no_matches_text_.len ? p.no_matches_text_ : "No matching commands";
		Rect rect;
		Response r = ui.allocate_exact_size({ c.width, c.row_height }, SENSE_HOVER, &rect);
		if (ui.is_rect_visible(rect))
		{
			FontId font = ui.style.text_style_font(BODY);
			Galley* g = ui.painter.layout_job(palette_plain_job(fa, text, font, ui.style.visuals.weak_text_color(), true));
			float pad = ui.style.spacing.button_padding.x;
			ui.painter.galley({ rect.min.x + pad, rect.center().y - 0.5f * g.size().y }, g, ui.style.visuals.weak_text_color());
		}
		r.widget_info_of(widget_info::labeled(LABEL, true, text));
		return;
	}

	ui.scope_builder(ui_builder::new().accessibility_role(LIST_BOX).accessibility_label("Commands"), fn (Ui* ui, void* data) {
		PaletteCall* c = data;
		float height = (float)math::min(c.rows.len, math::max(c.palette.max_rows_, (sz)1)) * c.row_height;
		scroll_area::vertical()
			.id_salt("egui::command_palette::list")
			.max_height(height)
			.min_scrolled_height(height)
			.auto_shrink(false, false)
			.show(ui, &palette_rows, c);
	}, c);
}

<* A job with `text` in one format (frame allocated). *>
fn LayoutJob palette_plain_job(Allocator allocator, String text, FontId font, Color32 color, bool italics) @private
{
	LayoutJob job;
	job.init(allocator);
	TextFormat f = text_format::simple(font, color);
	f.italics = italics;
	job.append(text, 0.0f, f);
	return job;
}

<* The rows of the list. *>
fn void palette_rows(Ui* ui, void* data) @private
{
	PaletteCall* c = data;
	CommandPaletteState* state = c.state;
	ui.style.spacing.item_spacing.y = 0.0f;
	Allocator fa = ui.ctx.frame_allocator();
	bool pointer_moved = ui.ctx.input().pointer.is_moving();
	FontId font = ui.style.text_style_font(BODY);
	float pad = ui.style.spacing.button_padding.x;
	foreach (i, &row : c.rows)
	{
		PaletteCommand* cmd = &c.commands[row.index];
		bool enabled = cmd.is_enabled();
		bool is_selected = (sz)i == state.selected;
		Rect rect;
		Response r = ui.allocate_exact_size({ ui.available_width(), c.row_height }, enabled ? SENSE_CLICK : SENSE_HOVER, &rect);
		if (enabled && r.hovered() && pointer_moved) state.selected = i;
		if (enabled && r.clicked())
		{
			c.has_run = true;
			c.run_index = row.index;
		}
		if (is_selected && c.scroll_to_selected) r.scroll_to_me();
		String text = cmd.text(fa);
		r.widget_info_of(widget_info::selected(LIST_BOX_OPTION, enabled, is_selected, text));
		if (AccessKitNode* node = ui.ctx.accesskit_node_builder(r.id))
		{
			node.set_position_in_set((usz)i + 1);
			node.set_size_of_set((usz)c.rows.len);
		}
		if (!ui.is_rect_visible(rect)) continue;

		// Background: the selected row, or the hovered one.
		WidgetVisuals visuals = enabled ? ui.style.interact_selectable(&r, is_selected) : ui.style.visuals.widgets.noninteractive;
		WidgetLook* look = ui.style_widget(COMMAND_PALETTE_ITEM, &r, &visuals, (ClassName[]){ command_palette::CLASS_ITEM },
			{ .selected = is_selected, .disabled = !enabled });
		if (!ui.paint_styled(look, rect))
		{
			if (is_selected)
			{
				ui.painter.rect(rect, visuals.corner_radius, visuals.bg_fill, visuals.bg_stroke, INSIDE);
			}
			else if (enabled && r.hovered())
			{
				ui.painter.rect(rect, visuals.corner_radius, visuals.weak_bg_fill, visuals.bg_stroke, INSIDE);
			}
		}

		// Colors.
		Color32 text_color = look || is_selected ? visuals.text_color() : ui.style.visuals.text_color();
		if (!enabled) text_color = ui.style.visuals.weak_text_color();
		Color32 weak_color = text_color.gamma_multiply(0.6f);
		Color32 highlight = is_selected ? ui.style.visuals.strong_text_color() : ui.style.visuals.hyperlink_color;
		if (look && look.props.has(ACCENT_COLOR)) highlight = look.accent_color();

		// The shortcut, right-aligned.
		float right = rect.max.x - pad;
		String shortcut = cmd.shortcut_text_;
		if (!shortcut.len && cmd.has_shortcut) shortcut = ui.ctx.format_shortcut(cmd.shortcut_);
		if (shortcut.len)
		{
			Galley* sg = ui.painter.layout_no_wrap(shortcut, font, weak_color);
			Vec2 size = sg.size();
			ui.painter.galley({ right - size.x, rect.center().y - 0.5f * size.y }, sg, weak_color);
			right -= size.x + pad * 2.0f;
		}

		// The text, with the matched characters highlighted.
		LayoutJob job = command_palette::highlighted_job(fa, text, cmd.label_start(), row.matched.ranges, font,
			text_color, weak_color, enabled ? highlight : text_color);
		job.wrap = text_wrapping::truncate_at_width(math::max(right - rect.min.x - pad, 0.0f));
		Galley* g = ui.painter.layout_job(job);
		ui.painter.galley({ rect.min.x + pad, rect.center().y - 0.5f * g.size().y }, g, text_color);
	}
}

<* Constructors and helpers of `CommandPalette`. C3 extension (not in egui). *>
module egui::command_palette;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* The query does not match the text (see `fuzzy_match`). *>
excuse NO_MATCH;

<*
 Present on every row of the list (whose kind is `command_palette_item`), so `selectable.command_palette_item` also
 picks them out. (It was `egui::command_palette::item`, which no selector could name.)
*>
const ClassName CLASS_ITEM = "command_palette_item";

<*
 A closed command palette; `id` keys its state and area, so it must be unique. Defaults: no shortcut, at most
 600 points wide, 10 rows, 5 recent commands. C3 extension (not in egui).
*>
fn CommandPalette new(Id id) => { .id = id, .width_ = 600.0f, .max_rows_ = 10, .max_recent_ = 5 };

<* The state of the palette `id` in egui memory (created closed). C3 extension (not in egui). *>
fn CommandPaletteState* state(Context* ctx, Id id) => ctx.memory().data.get_or_default(id, CommandPaletteState);

<* Open the palette `id` with an empty query. C3 extension (not in egui). *>
fn void open(Context* ctx, Id id) => state(ctx, id).open();
<* Close the palette `id`. C3 extension (not in egui). *>
fn void close(Context* ctx, Id id) => state(ctx, id).close();
<* Is the palette `id` open? C3 extension (not in egui). *>
fn bool is_open(Context* ctx, Id id) => state(ctx, id).is_open();

<* ASCII lowercase; other characters unchanged. *>
fn uint fold_case(uint c) @private => c >= 'A' && c <= 'Z' ? c + 32 : c;
<* A letter or digit (any non-ASCII character counts as a letter). *>
fn bool is_word_char(uint c) @private => (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c >= 128;
fn bool is_space(uint c) @private => c == ' ' || c == '\t';

<*
 Match `query` against `text`, case-insensitively (ASCII case folding). `label_start` is the byte offset where the
 label starts after a category ("File: Save" has 6), which also counts as a prefix. The match kind ranks it:

 - `PREFIX`: the text or the label starts with the query;
 - `WORD_START`: the query appears at the start of a word (after a non-alphanumeric character or at a lower-to-upper
   case change), or its characters (spaces ignored) are the first characters of words, in order ("fs" in "File: Save");
 - `CONTIGUOUS`: the query appears anywhere;
 - `SCATTERED`: its characters (spaces ignored) appear in order.

 An empty query matches everything as a `PREFIX` with no ranges. The ranges are allocated with `allocator`.
 C3 extension (not in egui).

 @return? NO_MATCH
*>
fn CommandMatch? fuzzy_match(String text, String query, sz label_start = 0, Allocator allocator = tmem)
{
	// Decode both strings into characters (with byte offsets for the text).
	List{uint} t;
	t.init(tmem, text.len);
	List{sz} offs;
	offs.init(tmem, text.len + 1);
	for (sz i = 0; i < text.len;)
	{
		sz n;
		uint ch = epaint::decode_utf8(text, i, &n);
		offs.push(i);
		t.push(ch);
		i += n;
	}
	offs.push(text.len);
	List{uint} q;
	q.init(tmem, query.len);
	for (sz i = 0; i < query.len;)
	{
		sz n;
		q.push(fold_case(epaint::decode_utf8(query, i, &n)));
		i += n;
	}
	sz n = t.len();
	sz m = q.len();
	if (m == 0) return { .kind = PREFIX };

	// Word starts, and the char index of the label.
	bool[] ws = alloc::new_array(tmem, bool, n);
	sz label_char = 0;
	for (sz i = 0; i < n; i++)
	{
		if (offs[i] == label_start) label_char = i;
		uint ch = t[i];
		if (!is_word_char(ch)) continue;
		if (i == 0)
		{
			ws[i] = true;
			continue;
		}
		uint prev = t[i - 1];
		ws[i] = !is_word_char(prev) || (prev >= 'a' && prev <= 'z' && ch >= 'A' && ch <= 'Z');
	}

	// Contiguous occurrences.
	if (m <= n)
	{
		sz first_any = -1;
		sz first_word = -1;
		for (sz i = 0; i + m <= n; i++)
		{
			bool equal = true;
			for (sz j = 0; j < m; j++)
			{
				if (fold_case(t[i + j]) != q[j])
				{
					equal = false;
					break;
				}
			}
			if (!equal) continue;
			if (i == 0 || (label_start > 0 && i == label_char))
			{
				return { .kind = PREFIX, .ranges = ranges_of_run(offs.array_view(), i, m, allocator) };
			}
			if (first_word < 0 && ws[i]) first_word = i;
			if (first_any < 0) first_any = i;
		}
		if (first_word >= 0) return { .kind = WORD_START, .ranges = ranges_of_run(offs.array_view(), first_word, m, allocator) };
		if (first_any >= 0) return { .kind = CONTIGUOUS, .ranges = ranges_of_run(offs.array_view(), first_any, m, allocator) };
	}

	// Initials: every query character (spaces ignored) at a word start, in order.
	List{sz} pos;
	pos.init(tmem, m);
	sz j = 0;
	while (j < m && is_space(q[j])) j++;
	for (sz i = 0; i < n && j < m; i++)
	{
		if (!ws[i] || fold_case(t[i]) != q[j]) continue;
		pos.push(i);
		j++;
		while (j < m && is_space(q[j])) j++;
	}
	if (j == m && pos.len()) return { .kind = WORD_START, .ranges = ranges_of_positions(offs.array_view(), pos.array_view(), allocator) };

	// Scattered: every query character (spaces ignored) in order.
	pos.clear();
	j = 0;
	while (j < m && is_space(q[j])) j++;
	for (sz i = 0; i < n && j < m; i++)
	{
		if (fold_case(t[i]) != q[j]) continue;
		pos.push(i);
		j++;
		while (j < m && is_space(q[j])) j++;
	}
	if (j == m && pos.len()) return { .kind = SCATTERED, .ranges = ranges_of_positions(offs.array_view(), pos.array_view(), allocator) };
	if (j == m) return { .kind = PREFIX };  // a query of only spaces
	return NO_MATCH~;
}

<* The byte range of `count` characters from char `start`. *>
fn ByteRange[] ranges_of_run(sz[] offs, sz start, sz count, Allocator allocator) @private
{
	ByteRange[] r = alloc::new_array(allocator, ByteRange, 1);
	r[0] = { (ByteIndex)offs[start], (ByteIndex)offs[start + count] };
	return r;
}

<* The byte ranges of the chars at `positions` (ascending), with neighbours merged. *>
fn ByteRange[] ranges_of_positions(sz[] offs, sz[] positions, Allocator allocator) @private
{
	List{ByteRange} out;
	out.init(tmem, positions.len);
	foreach (p : positions)
	{
		ByteIndex start = (ByteIndex)offs[p];
		ByteIndex end = (ByteIndex)offs[p + 1];
		if (out.len() && out[out.len() - 1].end == start)
		{
			out.get_ref(out.len() - 1).end = end;
			continue;
		}
		out.push({ start, end });
	}
	return out.to_array(allocator);
}

<*
 Filter and rank `commands` by `query` (see `fuzzy_match`): the matching commands, best match kind first, ties in
 the order of `commands`. While the query is empty (or only spaces), all commands are returned, with those whose
 key is in `recent` (most recent first, see `CommandPaletteState.recent_keys`) before the rest.
 Allocated with `allocator`. C3 extension (not in egui).
*>
fn PaletteRow[] filter(PaletteCommand[] commands, String query, Id[] recent = {}, Allocator allocator = tmem)
{
	List{PaletteRow} out;
	out.init(allocator, commands.len);
	if (query.trim().len == 0)
	{
		bool[] used = alloc::new_array(tmem, bool, commands.len);
		foreach (key : recent)
		{
			foreach (i, &cmd : commands)
			{
				if (used[i] || cmd.recent_key() != key) continue;
				used[i] = true;
				out.push({ .index = i, .matched = { .kind = PREFIX } });
				break;
			}
		}
		foreach (i, &cmd : commands)
		{
			if (!used[i]) out.push({ .index = i, .matched = { .kind = PREFIX } });
		}
		return out.array_view();
	}
	List{PaletteRow} matched;
	matched.init(tmem, commands.len);
	foreach (i, &cmd : commands)
	{
		CommandMatch? mt = fuzzy_match(cmd.text(tmem), query, cmd.label_start(), allocator);
		if (try mt) matched.push({ .index = i, .matched = mt });
	}
	// A stable sort by kind: one pass per kind.
	foreach (kind : (CommandMatchKind[]){ PREFIX, WORD_START, CONTIGUOUS, SCATTERED })
	{
		foreach (&row : matched)
		{
			if (row.matched.kind == kind) out.push(*row);
		}
	}
	return out.array_view();
}

<*
 A layout job for a command's `text` (frame allocated with `allocator`): the category (before `label_start`) in
 `weak_color`, the label in `color`, and the bytes in `ranges` in `highlight`. C3 extension (not in egui).
*>
fn LayoutJob highlighted_job(Allocator allocator, String text, sz label_start, ByteRange[] ranges, FontId font,
	Color32 color, Color32 weak_color, Color32 highlight)
{
	LayoutJob job;
	job.init(allocator);
	sz r = 0;
	sz start = 0;
	while (start < text.len)
	{
		// Find the next boundary: a range start or end, or the label start.
		sz end = text.len;
		bool lit = r < ranges.len && ranges[r].start <= start && start < ranges[r].end;
		if (lit)
		{
			end = math::min(end, (sz)ranges[r].end);
		}
		else if (r < ranges.len)
		{
			end = math::min(end, (sz)ranges[r].start);
		}
		if (start < label_start) end = math::min(end, label_start);
		Color32 c = lit ? highlight : start < label_start ? weak_color : color;
		job.append(text[start:end - start], 0.0f, text_format::simple(font, c));
		start = end;
		if (lit && start >= ranges[r].end) r++;
	}
	return job;
}

<* Constructors of `PaletteCommand`. C3 extension (not in egui). *>
module egui::palette_command;
import egui;

<* An enabled command showing `label` (borrowed: must outlive `CommandPalette.show`). C3 extension (not in egui). *>
fn PaletteCommand new(String label) => { .label = label };
