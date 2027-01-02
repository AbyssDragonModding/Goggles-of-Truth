<*
 Grid menu ("mega menu"): a drop-down menu whose items are laid out in columns of sections with headings, like the
 big navigation menus of websites, instead of one long list.

 C3 extension (not in egui). Built on the port's menus (`MenuButton`, `SubMenuButton`, `MenuBar`, `popup::menu`,
 `popup::context_menu`) and on `CssGrid`.

 ``` text
  [Insert]
  ╭──────────────────────────────────────────────╮
  │ ◼ Shapes        T Text          ▦ Media      │
  │   Rectangle       Heading         Image      │
  │   Ellipse         Paragraph       Video      │
  │   Arrow           Quote                      │
  ╰──────────────────────────────────────────────╯
 ```

 ## Example:
 ```
 ui.grid_menu_button("Insert", fn (GridMenuUi* m, void* app) {
     m.section("Shapes", fn (Ui* ui, void* app) {
         if (ui.button("Rectangle").clicked()) ...;   // clicking an item closes the menu
         if (ui.button("Ellipse").clicked()) ...;
     }, app);
     m.add_section(grid_menu_section::new("Text").icon("T").description("Words and headings"), &text_items, app);
 }, app);

 grid_menu::new("Insert").columns(3).min_column_width(140).show(ui, &sections, app);
 grid_menu::new("").columns(2).context_menu(&response, &sections, app);   // on right-click
 ```

 Layout: the sections flow left to right into columns, wrapping into rows (CSS grid auto-placement). With
 `columns(0)` (the default) the number of columns is picked automatically: one per section, at most `max_columns`,
 and no more than fit the screen (or `max_width`) at the column width. All columns are as wide as the widest section
 (at least `min_column_width`). Inside a section the items are stacked like the entries of a normal menu, and buttons
 fill the column width.

 Behaviour: like a normal menu, clicking an item closes the menu; `grid_menu::keep_open(&response)` opts an item
 out (e.g. a checkbox), and `MenuConfig.close_behavior` changes it for the whole menu. Clicks on headings and empty
 space keep the menu open (inside another menu, as a sub-menu, the grid closes like a normal sub-menu and
 `keep_open` has no effect). Keyboard: Up / Down move through the items (section by section), Left / Right move to the
 nearest item of the neighbouring column (Left in the first column goes back to the menu button, as in normal
 menus), Escape closes the menu. Inside a `MenuBar` it works like the bar's other menus (hovering it while another
 menu of the bar is open switches to it); inside another menu it becomes a sub-menu.

 Styling framework (C3 extension): each section is a Ui of kind `grid_menu_section` (also the class
 `.grid_menu_section`): a `grid_menu_section` rule's `background`, `border`, corner radii and `box-shadow` paint a box
 behind it. Its heading is a Ui with the class `grid_menu_heading` holding `menu_heading` labels (a sub-kind of
 `label`: the title and the description), e.g. `menu_heading { color: ... }`; the items are
 styled as usual (`menu_item`), the popup as `menu`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* Fills a grid menu: add the sections to `menu` (C3 extension (not in egui)). *>
alias GridMenuFn = fn void(GridMenuUi* menu, void* user);

<* A drop-down menu that lays out its sections in a grid. C3 extension (not in egui); see the module docs. *>
struct GridMenu
{
	<* The button that opens the menu. *>
	Button button;
	<* The number of columns; 0 picks it automatically. *>
	usz columns_;
	<* With automatic columns: at most this many. *>
	usz max_columns_;
	<* The narrowest a column may be (points). *>
	float min_column_width_;
	<* Is `max_width_` set? *>
	bool has_max_width;
	<* With automatic columns: the widest the grid may get (default: the screen width, less a margin). *>
	float max_width_;
	<* Is `gap_` set? *>
	bool has_gap;
	<* The space between columns (x) and rows (y). *>
	Vec2 gap_;
	<* Is `config_` set (else: the config of the menu or menu bar the button is in)? *>
	bool has_config;
	<* The menu's config. *>
	MenuConfig config_;
}

<* The number of columns; 0 (the default) picks it automatically from the section count and the width. C3 extension (not in egui). *>
fn GridMenu GridMenu.columns(self, usz columns) { self.columns_ = columns; return self; }
<* With automatic columns: use at most this many. Default 4. C3 extension (not in egui). *>
fn GridMenu GridMenu.max_columns(self, usz max_columns) { self.max_columns_ = math::max(max_columns, (usz)1); return self; }
<* The narrowest a column may be, in points. Default 140. C3 extension (not in egui). *>
fn GridMenu GridMenu.min_column_width(self, float width) { self.min_column_width_ = width; return self; }
<* With automatic columns: the widest the grid may get. Default: the screen width less 32 points. C3 extension (not in egui). *>
fn GridMenu GridMenu.max_width(self, float width) { self.has_max_width = true; self.max_width_ = width; return self; }
<* The space between columns (`x`) and rows (`y`) of sections. Default `{ 16, 8 }`. C3 extension (not in egui). *>
fn GridMenu GridMenu.gap(self, Vec2 gap) { self.has_gap = true; self.gap_ = gap; return self; }
<* The config of the menu (default: the config of the menu or menu bar the button is in). C3 extension (not in egui). *>
fn GridMenu GridMenu.config(self, MenuConfig config) { self.has_config = true; self.config_ = config; return self; }

<* The heading and look of one section of a `GridMenu`. C3 extension (not in egui). *>
struct GridMenuSection
{
	<* The heading (borrowed); empty for none. *>
	String title;
	<* A text glyph (an emoji or icon font character) before the heading (borrowed); empty for none. *>
	String icon_;
	<* A weak line of text under the heading (borrowed); empty for none. *>
	String description_;
	<* How many columns the section spans (at least 1). *>
	usz span_;
}

<* Show a text glyph (an emoji or icon font character) before the heading. C3 extension (not in egui). *>
fn GridMenuSection GridMenuSection.icon(self, String icon) { self.icon_ = icon; return self; }
<* Show a weak line of text under the heading. C3 extension (not in egui). *>
fn GridMenuSection GridMenuSection.description(self, String description) { self.description_ = description; return self; }
<* Let the section span `columns` columns (clamped to the column count). C3 extension (not in egui). *>
fn GridMenuSection GridMenuSection.span(self, usz columns) { self.span_ = math::max(columns, (usz)1); return self; }

<* What a grid menu remembers between passes (in egui memory). *>
struct GridMenuMemo @private
{
	usz sections;         // sections added in the last pass
	float content_width;  // the widest content of a one-column section in the last pass
}

<* Passed to a `GridMenuFn`: add the menu's sections to it with `section` / `add_section`. Valid for one pass. C3 extension (not in egui). *>
struct GridMenuUi
{
	<* The grid the sections are laid out in. *>
	GridUi* grid;
	<* The Ui the grid is in (the menu's Ui). *>
	Ui* ui;
	<* The number of columns of this pass. *>
	usz columns;
	<* Sections added so far this pass. *>
	usz sections;
	<* The widest content of a one-column section so far this pass. *>
	float content_width;
}

<* What `GridMenuUi.add_section` passes to the section's Ui. *>
struct GridMenuSectionCall @private
{
	GridMenuSection* section;
	UiFn add_items;
	void* user;
}

<*
 Add a section with the heading `title` and the items `add_items(ui, user)` adds, stacked like menu entries.
 Returns `user` and the response of the section. C3 extension (not in egui).
*>
fn InnerResponse GridMenuUi.section(&self, String title, UiFn add_items, void* user = null)
	=> self.add_section(grid_menu_section::new(title), add_items, user);

<*
 Add a section with a heading (optionally an icon and a description) and the items `add_items(ui, user)` adds,
 stacked like menu entries (buttons fill the column width). Returns `user` and the response of the section.
 C3 extension (not in egui).
*>
fn InnerResponse GridMenuUi.add_section(&self, GridMenuSection section, UiFn add_items, void* user = null)
{
	usz span = math::min(math::max(section.span_, (usz)1), self.columns);
	GridItem item = grid_item::new();
	if (span > 1) item = item.span_columns((sz)span);
	GridMenuSectionCall call = { &section, add_items, user };
	InnerResponse r = self.grid.add_ui(item, fn (Ui* ui, void* data) {
		GridMenuSectionCall* c = data;
		UiBuilder b = ui_builder::new()
			.layout(layout::top_down_justified(MIN))
			.ui_stack_info((UiStackInfo){}.with_style_kind(GRID_MENU_SECTION))
			.with_class("grid_menu_section")
			.accessibility_role(GROUP);
		if (c.section.title.len) b = b.accessibility_label(c.section.title);
		ui.scope_builder(b, fn (Ui* ui, void* data) {
			GridMenuSectionCall* c = data;
			GridMenuSection* s = c.section;
			sz look_idx = ui.reserve_ui_look();
			if (s.title.len || s.icon_.len || s.description_.len)
			{
				ui.scope_builder(ui_builder::new().with_class("grid_menu_heading"), fn (Ui* ui, void* data) {
					GridMenuSection* s = data;
					if (s.title.len || s.icon_.len)
					{
						String text = s.title;
						if (s.icon_.len) text = s.title.len ? string::format(ui.ctx.frame_allocator(), "%s  %s", s.icon_, s.title) : s.icon_;
						ui.add(&&label::new(rich_text::new(text).strong()).extend().selectable(false).style_kind(MENU_HEADING));
					}
					if (s.description_.len)
					{
						ui.add(&&label::new(rich_text::new(s.description_).small().weak()).extend().selectable(false).style_kind(MENU_HEADING));
					}
				}, s);
				ui.add_space(2.0f);
			}
			c.add_items(ui, c.user);
			ui.paint_ui_look(GRID_MENU_SECTION, ui, look_idx, ui.min_rect());
		}, c);
	}, &call);
	self.sections++;
	if (span == 1 && self.grid.records.len())
	{
		GridRecord* rec = &self.grid.records[self.grid.records.len() - 1];
		self.content_width = math::max(self.content_width, rec.measure.content.x);
	}
	return { user, r.response };
}

<* The number of columns for `sections` sections of `column_width`. *>
fn usz GridMenu.column_count(&self, Context* ctx, usz sections, float column_width, float gap) @private
{
	if (self.columns_ > 0) return self.columns_;
	usz n = math::min(math::max(sections, (usz)1), self.max_columns_ ?: 4);
	float max_width = self.has_max_width ? self.max_width_ : ctx.content_rect().width() - 32.0f;
	float fit = math::floor((max_width + gap) / math::max(column_width + gap, 1.0f));
	return math::min(n, (usz)math::max(fit, 1.0f));
}

<* What `GridMenu.grid_ui` passes to the CssGrid. *>
struct GridMenuGridCall @private
{
	GridMenuUi* menu;
	GridMenuFn add_sections;
	void* user;
}

<*
 Show only the grid of sections in `ui` (no button, no popup), e.g. inside a menu, popup or panel of your own.
 Returns `user` and the response of the grid. C3 extension (not in egui).
*>
fn InnerResponse GridMenu.grid_ui(&self, Ui* ui, GridMenuFn add_sections, void* user = null)
{
	Context* ctx = ui.ctx;
	Id id = ui.next_auto_id().with("grid_menu");
	GridMenuMemo memo = *ctx.data().get_or_default(id, GridMenuMemo);
	Vec2 gap = self.has_gap ? self.gap_ : (Vec2){ 16, 8 };
	float min_w = self.min_column_width_;
	float column_width = math::max(min_w, memo.content_width);
	usz columns = self.column_count(ctx, memo.sections, column_width, gap.x);
	Track[] tracks = alloc::new_array(ctx.frame_allocator(), Track, (sz)columns);
	foreach (&t : tracks) *t = track::px(column_width);

	LayerId layer = ui.layer_id();
	usz widgets_before = ctx.widgets_cur.get_layer(layer).len;
	GridMenuUi menu = { .ui = ui, .columns = columns };
	GridMenuGridCall call = { &menu, add_sections, user };
	InnerResponse r = css_grid::new().columns(tracks).gap2(gap).align_items(START).show(ui, fn (GridUi* g, void* data) {
		GridMenuGridCall* c = data;
		c.menu.grid = g;
		c.add_sections(c.menu, c.user);
	}, &call);

	// Remember the section count and content width; lay out again if they changed.
	if (menu.sections != memo.sections || math::abs(menu.content_width - memo.content_width) > 0.5f)
	{
		GridMenuMemo* m = ctx.data().get_or_default(id, GridMenuMemo);
		m.sections = menu.sections;
		m.content_width = menu.content_width;
		if (ui.is_visible()) ctx.request_discard("GridMenu layout changed");
		ctx.request_repaint();
	}
	grid_menu_arrow_keys(ui, widgets_before);
	return { user, r.response };
}

<*
 Left / Right: move the focus from a focused item of the grid to the nearest item of the neighbouring column.
 `first` is the index of the grid's first widget among the widgets of the layer.
*>
fn void grid_menu_arrow_keys(Ui* ui, usz first) @private
{
	Context* ctx = ui.ctx;
	Memory* memory = ctx.memory();
	FocusDirection dir = memory.focus_direction;
	if ((dir != LEFT && dir != RIGHT) || ui.is_sizing_pass() || !memory.allows_interaction(ui.layer_id())) return;
	Id focused = memory.focus_id;
	if (focused.is_null()) return;
	WidgetRect[] all = ctx.widgets_cur.get_layer(ui.layer_id());
	if (first >= all.len) return;
	WidgetRect[] ws = all[first..];
	WidgetRect* from = null;
	foreach (&w : ws)
	{
		if (w.id == focused) from = w;
	}
	if (!from) return;
	Pos2 fc = from.rect.center();
	Id best = ID_NULL;
	float best_dx = float::inf;
	float best_dy = float::inf;
	foreach (&w : ws)
	{
		if (w.id == focused || !w.enabled || !w.sense.focusable) continue;
		Pos2 c = w.rect.center();
		float dx = dir == RIGHT ? c.x - fc.x : fc.x - c.x;
		// Only widgets clearly in another column that way.
		if (dir == RIGHT ? w.rect.min.x < from.rect.max.x - 0.5f : w.rect.max.x > from.rect.min.x + 0.5f) continue;
		if (dx <= 0) continue;
		float dy = math::abs(c.y - fc.y);
		if (dx < best_dx - 1.0f || (math::abs(dx - best_dx) <= 1.0f && dy < best_dy))
		{
			best = w.id;
			best_dx = dx;
			best_dy = dy;
		}
	}
	if (best.is_null()) return;   // nothing that way: the menu's own handling (Left: back to the menu button)
	memory.move_focus(NONE);
	memory.request_focus_next_frame(best);
	ctx.request_repaint();
}

<* Items that keep the grid menu open when clicked this pass (see `grid_menu::keep_open`); internal. *>
struct GridMenuKeepOpen
{
	ulong pass;
	Id[32] ids;
	usz count;
}

<* Was `id` marked with `grid_menu::keep_open` this pass? *>
fn bool grid_menu_is_kept_open(Context* ctx, Id id) @private
{
	GridMenuKeepOpen* k = ctx.data().get(id::new("__grid_menu_keep_open"), GridMenuKeepOpen);
	if (!k || k.pass != ctx.cumulative_pass_nr()) return false;
	foreach (kept : k.ids[:k.count]) if (kept == id) return true;
	return false;
}

<* What the menu's popup passes to its contents. *>
struct GridMenuPopupCall @private
{
	GridMenu* menu;
	GridMenuFn add_sections;
	void* user;
	bool close_on_item_click;
}

<*
 The contents of a grid menu's popup: the grid, then closing the menu if one of its items was clicked (the popup
 itself only closes on clicks outside it, so `keep_open` items and clicks on headings keep it open).
*>
fn void grid_menu_popup_contents(Ui* ui, void* data) @private
{
	GridMenuPopupCall* c = data;
	Context* ctx = ui.ctx;
	LayerId layer = ui.layer_id();
	usz first = ctx.widgets_cur.get_layer(layer).len;
	c.menu.grid_ui(ui, c.add_sections, c.user);
	if (!c.close_on_item_click) return;
	Id clicked = ctx.memory().interaction.clicked_id;
	if (clicked.is_null() || is_submenu_button(ctx, clicked) || grid_menu_is_kept_open(ctx, clicked)) return;
	// Only the grid's own clickable widgets (not the popup's background, not a section's Ui).
	WidgetRect[] ws = ctx.widgets_cur.get_layer(layer);
	if (first >= ws.len) return;
	foreach (&w : ws[first..])
	{
		if (w.id == clicked && w.sense.click)
		{
			ui.close();
			return;
		}
	}
}

<* The config the menu uses: its own, or the one of the menu or menu bar `ui` is in. *>
fn MenuConfig GridMenu.resolved_config(&self, Ui* ui) @private
{
	MenuConfig config = self.has_config ? self.config_ : menu_config::find(ui);
	config.bar = false;
	return config;
}

<*
 Show the button and, while open, the grid menu below it. `inner` of the result is `user`; the response is the
 button's. Inside a menu this shows a sub-menu button whose sub-menu holds the grid. C3 extension (not in egui).
*>
fn InnerResponse GridMenu.show(&self, Ui* ui, GridMenuFn add_sections, void* user = null)
{
	GridMenuPopupCall call = { self, add_sections, user, false };
	if (is_in_menu(ui))
	{
		SubMenuButton smb = { .button = self.button.right_text(sub_menu_button::arrow_atom()) };
		if (self.has_config) smb = smb.config(self.config_);
		InnerResponse r = smb.ui(ui, &grid_menu_popup_contents, &call);
		return { user, r.response };
	}
	// As `MenuButton.ui`, except for the closing (see `grid_menu_popup_contents`).
	Context* ctx = ui.ctx;
	Response response = self.button.ui(ui);
	MenuConfig config = self.resolved_config(ui);
	Popup menu = popup::menu(&response);
	Id popup_id = menu.get_id();
	UiStack* bar = find_menu_bar_root(ui);
	Id bar_open_menu_id;
	if (bar) bar_open_menu_id = bar.unique_id.with(menu_button::OPEN_MENU_ID_SALT);
	if (bar && response.hovered() && !response.clicked())
	{
		Id* open_menu_in_bar = ctx.data().get(bar_open_menu_id, Id);
		if (open_menu_in_bar && *open_menu_in_bar != popup_id && popup::is_id_open(ctx, *open_menu_in_bar))
		{
			menu = menu.open_memory(true, OPEN);
		}
	}
	call.close_on_item_click = config.close_behavior_ == CLOSE_ON_CLICK;
	InnerResponse? inner = menu
		.close_behavior(call.close_on_item_click ? CLOSE_ON_CLICK_OUTSIDE : config.close_behavior_)
		.style(config.style_)
		.info(ui_stack_info::new(MENU).with_tag_value(menu_config::MENU_CONFIG_TAG, config.to_tag(ctx)))
		.show(&grid_menu_popup_contents, &call);
	if (bar && @ok(inner)) *ctx.data().get_or_default(bar_open_menu_id, Id) = popup_id;
	return { user, response };
}

<*
 Show the grid menu at the pointer when `response`'s widget is right-clicked (a primary click on the widget closes
 it), like `Response.context_menu`. The button of the `GridMenu` is not used. C3 extension (not in egui).
*>
fn void GridMenu.context_menu(&self, Response* response, GridMenuFn add_sections, void* user = null)
{
	MenuConfig config = self.has_config ? self.config_ : menu_config::new();
	config.bar = false;
	GridMenuPopupCall call = { self, add_sections, user, config.close_behavior_ == CLOSE_ON_CLICK };
	(void)popup::context_menu(response)
		.id(response.id.with("__context_menu"))
		.close_behavior(call.close_on_item_click ? CLOSE_ON_CLICK_OUTSIDE : config.close_behavior_)
		.style(config.style_)
		.info(ui_stack_info::new(MENU).with_tag_value(menu_config::MENU_CONFIG_TAG, config.to_tag(response.ctx)))
		.show(&grid_menu_popup_contents, &call);
}

<*
 Show a menu button that opens a grid menu (sections in columns); the same as
 `grid_menu::new(title).show(self, add_sections, user)`. Inside a menu it is a sub-menu. C3 extension (not in egui).
*>
fn InnerResponse Ui.grid_menu_button(&self, String title, GridMenuFn add_sections, void* user = null)
	=> grid_menu::new(title).show(self, add_sections, user);

<* Constructors and associated functions of `GridMenu` (C3 extension (not in egui)). *>
module egui::grid_menu;
import egui;

<* A grid menu opened by a button showing `title` (borrowed): automatic columns, at least 140 points wide. C3 extension (not in egui). *>
fn GridMenu new(String title) => from_button(button::new(title));

<* A grid menu opened by `button`. C3 extension (not in egui). *>
fn GridMenu from_button(Button button) => { .button = button, .max_columns_ = 4, .min_column_width_ = 140 };

<*
 Keep the grid menu open when this item is clicked (call it every pass, e.g. on a checkbox's response). Only grid
 menus shown with `GridMenu.show` (outside another menu) or `GridMenu.context_menu` honour it. C3 extension (not in egui).
*>
fn void keep_open(Response* response)
{
	Context* ctx = response.ctx;
	GridMenuKeepOpen* k = ctx.data().get_or_default(id::new("__grid_menu_keep_open"), GridMenuKeepOpen);
	ulong pass = ctx.cumulative_pass_nr();
	if (k.pass != pass)
	{
		k.pass = pass;
		k.count = 0;
	}
	if (k.count < k.ids.len) k.ids[k.count++] = response.id;
}

<* Constructors of `GridMenuSection` (C3 extension (not in egui)). *>
module egui::grid_menu_section;
import egui;

<* A section with the heading `title` (borrowed). C3 extension (not in egui). *>
fn GridMenuSection new(String title) => { .title = title, .span_ = 1 };
