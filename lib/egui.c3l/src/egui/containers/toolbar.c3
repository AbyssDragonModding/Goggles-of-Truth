<*
 Toolbar: a horizontal row of items that moves the items that don't fit into a trailing overflow (`»`) drop-down
 menu, like the toolbars of VS Code or Office. A C3 extension (not in egui).

   toolbar::new().id_salt("main").show(ui, fn (ToolbarUi* t, void* app) {
       if (t.button("Open").clicked()) ...;
       if (t.priority(1).button("Save").clicked()) ...;   // stays inline longer than the others
       t.separator();
       t.add(&&checkbox::new(&((App*)app).wrap, "Wrap"));
       t.add_ui(fn (Ui* ui, bool in_menu, void* app) {    // a custom item, drawn inline or in the menu
           if (in_menu) ui.label("Zoom: 100%"); else ui.small("100%");
       }, app);
       t.menu_button("View", &view_menu, app);            // a drop-down inline, a sub-menu in the overflow menu
   }, app);

 Every item knows how to draw itself in both places: a button is a toolbar button inline and a menu entry in the
 overflow menu, a separator a vertical line inline and a horizontal one in the menu, a widget is the same widget in
 both, and an `add_ui` item gets an `in_menu` flag. The caller's code is the same either way: clicking an item in the
 overflow menu returns its `Response` as clicked from the same call (`t.button(..).clicked()`), and closes the menu.

 egui is immediate mode, so the widths of the items are not known before they are drawn. Like `Flex`, the toolbar
 remembers the kind, priority and measured size of every item of the previous pass in egui memory (keyed by its id)
 and decides from them which items fit, before drawing anything; the items that don't fit are measured invisibly, so
 their widths stay current. A new pass (`Context.request_discard`) is only asked for when the set of inline items
 would change: new items, other kinds or priorities, or new widths that change what fits. Resizing the toolbar needs
 no new pass, as the decision only depends on the remembered widths and this pass's available width.
*>
module egui;
import emath, std::math @norecurse, std::collections::list;

<* What kind of item a toolbar item is. A C3 extension (not in egui). *>
enum ToolbarItemKind : char
{
	BUTTON,      // `ToolbarUi.button`: a button inline, a menu entry in the overflow menu
	WIDGET,      // `ToolbarUi.add`: the same widget in both places
	CUSTOM,      // `ToolbarUi.add_ui`: drawn by a callback told where it is
	MENU,        // `ToolbarUi.menu_button`: a drop-down inline, a sub-menu in the overflow menu
	SEPARATOR,   // `ToolbarUi.separator`: never leading, trailing or doubled in either place
}

<* What a `Toolbar` remembers about one item between passes. A C3 extension (not in egui). *>
struct ToolbarRecord
{
	ToolbarItemKind kind;  // what the item is
	int priority;          // higher stays inline longer (`ToolbarUi.priority`)
	Vec2 size;             // its inline size, measured in the last pass
}

<* Where a toolbar item goes this pass, from `Toolbar.compute_overflow`. A C3 extension (not in egui). *>
struct ToolbarPlace
{
	bool in_row;   // shown inline (a separator: visible inline)
	bool in_menu;  // shown in the overflow menu (a separator: visible in the menu)
}

<* What a `Toolbar` remembers between passes (in egui memory, under its id). Owns its list. *>
struct ToolbarState
{
	List{ToolbarRecord} records;  // one per item, in order
	float overflow_width;         // the measured width of the overflow button (0: not shown yet)
}

<* Free the records. *>
fn void ToolbarState.free(&self) => self.records.free();

<* Fills a toolbar: called once per pass with the `ToolbarUi` to add the items to. A C3 extension (not in egui). *>
alias ToolbarFn = fn void(ToolbarUi* toolbar, void* user);
<*
 Draws a custom toolbar item (`ToolbarUi.add_ui`): inline in a left-to-right `Ui` (`in_menu` false), or as an entry
 of the overflow menu in a top-down justified menu `Ui` (`in_menu` true). A C3 extension (not in egui).
*>
alias ToolbarItemFn = fn void(Ui* ui, bool in_menu, void* user);

<*
 A horizontal toolbar whose items move into a trailing overflow (`»`) menu when the toolbar is too narrow.
 A C3 extension (not in egui); see the module documentation.

 The toolbar is as wide as the available width (and as high as its tallest item, at least `interact_size.y`); in a
 sizing pass or with an infinite available width it is as wide as its items and nothing overflows. The overflow
 button sits at the right end and takes room only while something overflows. When items must go, the ones with the
 lowest `priority` go first, the last ones first among equal priorities; in the menu they keep their order.

 Styling: the row is a `Ui` of kind `toolbar` (also the class `.toolbar`; the AccessKit role `TOOLBAR`): a
 `toolbar` rule's `background`, `border`, corner radii and `box-shadow` paint a box behind it, and `toolbar button`
 styles its buttons. The overflow button is a `toolbar_overflow` (a sub-kind of `button`, also the class
 `.toolbar_overflow`); the menu is a regular menu (`menu`, `menu_item`).

 Build with `toolbar::new()`, then `show`.
*>
struct Toolbar
{
	bool has_id_salt;        // is `id_salt_` set (else the parent's next auto id)
	IdSalt id_salt_;         // source of the persistent id
	String overflow_icon_;   // the text of the overflow button (default `»`)
	String overflow_label_;  // the accessible name and tooltip of the overflow button (default "More")
}

<* A locally unique id for the remembered sizes (a String, IdSalt or integer). Default: the parent's next auto id. *>
macro Toolbar Toolbar.id_salt(self, salt) { self.has_id_salt = true; self.id_salt_ = egui::to_id_salt(salt); return self; }
<* The text of the overflow button (default `»`; e.g. `⋯` or an icon font glyph). Borrowed until `show`. *>
fn Toolbar Toolbar.overflow_icon(self, String icon) { self.overflow_icon_ = icon; return self; }
<* The accessible name and tooltip of the overflow button (default "More"). Borrowed until `show`. *>
fn Toolbar Toolbar.overflow_label(self, String label) { self.overflow_label_ = label; return self; }

<* Are the toolbar items `a` and `b` the same kind with the same priority? *>
fn bool ToolbarRecord.same_item(&self, ToolbarRecord* o) => self.kind == o.kind && self.priority == o.priority;

<*
 Mark the visible separators of one group (inline or menu): a separator shows only between two shown items of the
 group, and only one of several in a row. `shown[i]` says which non-separator items are in the group; the result
 goes to `out[i]` for the separators.
*>
fn void toolbar_mark_separators(ToolbarRecord[] items, bool[] shown, bool[] out) @private
{
	bool seen_item = false;
	sz pending = -1;
	foreach (i, &it : items)
	{
		if (it.kind == SEPARATOR)
		{
			out[i] = false;
			if (seen_item && pending < 0) pending = i;
			continue;
		}
		out[i] = shown[i];
		if (!shown[i]) continue;
		if (pending >= 0) out[pending] = true;
		pending = -1;
		seen_item = true;
	}
}

<* The width of the inline items `row` (with their visible separators) and the gaps between them. *>
fn float toolbar_row_width(ToolbarRecord[] items, bool[] row, float gap) @private
{
	float w = 0;
	sz count = 0;
	foreach (i, &it : items)
	{
		if (!row[i]) continue;
		w += math::max(it.size.x, 0.0f);
		count++;
	}
	return count ? w + gap * (float)(count - 1) : 0.0f;
}

<*
 Decide which items go inline and which into the overflow menu, from their measured sizes, for a toolbar `avail`
 wide (infinite: everything inline) with `gap` between items and an overflow button `overflow_width` wide. Writes
 each item's place to `out` and returns how many items (not counting separators) overflow. Pure: the core of
 `Toolbar.show`, exposed for tests.

 If everything fits, everything is inline. Otherwise items leave the row, the lowest `priority` first and the last
 first among equal priorities, until the rest fits next to the overflow button (`row + gap + overflow_width <= avail`).
 Separators are shown in a place only between two items shown there, never doubled.

 @require out.len >= items.len
*>
fn sz Toolbar.compute_overflow(&self, ToolbarRecord[] items, float avail, float gap, float overflow_width, ToolbarPlace[] out, Allocator scratch = tmem)
{
	sz n = items.len;
	bool[] shown = alloc::new_array(scratch, bool, n);
	bool[] row = alloc::new_array(scratch, bool, n);
	bool[] menu = alloc::new_array(scratch, bool, n);
	foreach (i, &it : items) shown[i] = it.kind != SEPARATOR;
	toolbar_mark_separators(items, shown, row);
	sz overflowed = 0;
	const float SLACK = 0.5f; // measured widths are rounded; don't overflow for a fraction of a point
	if (math::is_finite(avail) && toolbar_row_width(items, row, gap) > avail + SLACK)
	{
		// The removal order: lowest priority first, the last first among equal priorities.
		sz[] order = alloc::new_array(scratch, sz, n);
		sz count = 0;
		foreach (i, &it : items) if (it.kind != SEPARATOR) order[count++] = i;
		for (sz a = 1; a < count; a++) // insertion sort, stable on the reversed index order
		{
			sz v = order[a];
			sz b = a;
			while (b > 0 && (items[order[b - 1]].priority > items[v].priority
				|| (items[order[b - 1]].priority == items[v].priority && order[b - 1] < v)))
			{
				order[b] = order[b - 1];
				b--;
			}
			order[b] = v;
		}
		float budget = avail - gap - math::max(overflow_width, 0.0f) + SLACK;
		for (sz k = 0; k < count; k++)
		{
			shown[order[k]] = false;
			overflowed++;
			toolbar_mark_separators(items, shown, row);
			if (toolbar_row_width(items, row, gap) <= budget) break;
		}
	}
	foreach (i, &it : items) menu[i] = it.kind != SEPARATOR && !shown[i];
	toolbar_mark_separators(items, menu, menu);
	foreach (i, &it : items) out[i] = { row[i], menu[i] };
	return overflowed;
}

<*
 The `Ui` given to a `ToolbarFn`: add the items to it, in order. Valid for one pass. A C3 extension (not in egui).

 Each method decides from the remembered layout whether its item goes inline or into the overflow menu, draws it
 there, measures its inline size and returns what the widget returned. An overflowed item returns the response of
 its menu entry while the menu is open (so `clicked()` works the same), else the response of its invisible
 measuring copy (never clicked).
*>
struct ToolbarUi
{
	Ui* row;                        // the toolbar's Ui (inline items are its children)
	Ui* menu_;                      // the overflow menu's Ui while it is open and being filled, else null
	Id id;                          // the toolbar id (its state in egui memory)
	Rect row_rect;                  // the toolbar
	float cursor_x;                 // where the next inline item goes
	float gap;                      // between inline items
	ToolbarRecord[] remembered;     // the items of the previous pass (frame memory)
	ToolbarPlace[] places;          // where the remembered items go this pass (frame memory)
	List{ToolbarRecord} records;    // the items added this pass (frame memory)
	sz overflowed;                 // how many items overflow this pass
	int next_priority;              // the priority of the next item (`priority`)
	bool needs_new_pass;            // was an item added that the remembered layout doesn't know?
}

<* The toolbar's `Ui` (for painting behind the items, etc.). *>
fn Ui* ToolbarUi.ui(&self) => self.row;
<* The overflow menu's `Ui` while it is open and being filled (during the items of an open menu), else null. *>
fn Ui* ToolbarUi.menu_ui(&self) => self.menu_;
<* How many items (not counting separators) are in the overflow menu this pass. *>
fn sz ToolbarUi.overflow_count(&self) => self.overflowed;
<* How many items have been added so far this pass. *>
fn sz ToolbarUi.len(&self) => self.records.len();

<*
 Set the priority of the next item (default 0): when the toolbar is too narrow, items with a higher priority stay
 inline longer. Chains: `t.priority(2).button("Save")`.
*>
fn ToolbarUi* ToolbarUi.priority(&self, int priority)
{
	self.next_priority = priority;
	return self;
}

<* Draws one item into `ui` (a left-to-right row, or the menu when `in_menu`) and returns its response. *>
alias ToolbarDrawFn @private = fn Response(Ui* ui, bool in_menu, void* data);

<*
 Add an item (the common part of `button`, `add`, `add_ui`, `menu_button` and `separator`): draw it inline, or
 measure it invisibly and draw it in the overflow menu while that is open; remember its kind, priority and inline
 size. Returns the response of the inline item, the menu entry, or the invisible measuring copy, in that order.
*>
fn Response ToolbarUi.item(&self, ToolbarItemKind kind, ToolbarDrawFn draw, void* data)
{
	sz index = self.records.len();
	ToolbarRecord rec = { kind, self.next_priority, {} };
	self.next_priority = 0;
	bool known = index < self.remembered.len && self.remembered[index].kind == kind;
	if (!known) self.needs_new_pass = true;
	ToolbarPlace place = known ? self.places[index] : (ToolbarPlace){};
	Rect rr = self.row_rect;
	// The same constraint inline and when measuring: the whole row width, so the measured width doesn't depend on
	// where the item is.
	Rect item_rect = rect::from_min_size({ place.in_row ? self.cursor_x : rr.min.x, rr.min.y }, rr.size());
	UiBuilder builder = ui_builder::new().id_salt(index).max_rect(item_rect).layout(layout::left_to_right(CENTER));
	if (!place.in_row) builder = builder.sizing_pass().invisible();
	Ui child = self.row.new_child(builder);
	Response r = draw(&child, false, data);
	self.row.close_menu_requested |= child.close_menu_requested;
	Rect used = child.min_rect();
	rec.size = used.size();
	if (place.in_row)
	{
		self.row.expand_to_include_rect(used);
		self.cursor_x += used.width() + self.gap;
	}
	else if (place.in_menu && self.menu_)
	{
		r = draw(self.menu_, true, data);
	}
	self.records.push(rec);
	return r;
}

<* Add a button: a toolbar button inline, a menu entry in the overflow menu. *>
fn Response ToolbarUi.button(&self, String text)
{
	return self.item(BUTTON, fn Response(Ui* ui, bool in_menu, void* data) => ui.button(*(String*)data), &text);
}

<*
 Add a widget, drawn the same inline (in a left-to-right Ui) and in the overflow menu. It is drawn twice in a pass
 while it overflows and the menu is open (invisibly to measure it, then in the menu), so it must not keep state of
 its own outside the values it points to.
*>
fn Response ToolbarUi.add(&self, Widget widget)
{
	return self.item(WIDGET, fn Response(Ui* ui, bool in_menu, void* data) => ui.add(*(Widget*)data), &widget);
}

<* The callback of `ToolbarUi.add_ui` and its user pointer. *>
struct ToolbarCustomCall @private
{
	ToolbarItemFn add_contents;
	void* user;
}

<*
 Add a custom item drawn by `add_contents(ui, in_menu, user)`: inline in a left-to-right Ui, or in the overflow
 menu's top-down Ui with `in_menu` true. Returns the response of the Ui it was drawn in (inline: its content rect).
 It is also called (with `in_menu` false, invisibly) to measure it while it overflows.
*>
fn Response ToolbarUi.add_ui(&self, ToolbarItemFn add_contents, void* user = null)
{
	ToolbarCustomCall call = { add_contents, user };
	return self.item(CUSTOM, fn Response(Ui* ui, bool in_menu, void* data) {
		ToolbarCustomCall* c = data;
		Ui child = ui.new_child(ui_builder::new());
		c.add_contents(&child, in_menu, c.user);
		ui.close_menu_requested |= child.close_menu_requested;
		Response r = child.remember_min_rect();
		ui.advance_cursor_after_rect(r.rect);
		return r;
	}, &call);
}

<* The arguments of `ToolbarUi.menu_button`. *>
struct ToolbarMenuCall @private
{
	String text;
	UiFn add_contents;
	void* user;
}

<*
 Add a menu button: a drop-down button inline, a sub-menu entry (with `⏵`) in the overflow menu. Returns the button's
 response; `add_contents(ui, user)` fills the menu.
*>
fn Response ToolbarUi.menu_button(&self, String text, UiFn add_contents, void* user = null)
{
	ToolbarMenuCall call = { text, add_contents, user };
	return self.item(MENU, fn Response(Ui* ui, bool in_menu, void* data) {
		ToolbarMenuCall* c = data;
		return ui.menu_button(c.text, c.add_contents, c.user).response;
	}, &call);
}

<*
 Add a separator: a vertical line inline, a horizontal line in the overflow menu. It is only shown between two items
 shown in the same place, and only once in a row of separators, so neither place starts or ends with one.
*>
fn void ToolbarUi.separator(&self)
{
	self.item(SEPARATOR, fn Response(Ui* ui, bool in_menu, void* data) => ui.separator(), null);
}

<* The arguments of the overflow menu's contents. *>
struct ToolbarShowCall @private
{
	ToolbarUi* toolbar;
	ToolbarFn add_contents;
	void* user;
	bool called;
}

<*
 Show the toolbar with the items that `add_contents(toolbar_ui, user)` adds, and advance the parent's cursor past it.
 Returns the closure's `user` and the response of the whole toolbar.

 While the overflow menu is open, `add_contents` runs inside the menu popup, so the overflowed items can be drawn in
 the menu in the same call that the caller reads their response from; the inline items still go to the toolbar.
*>
fn InnerResponse Toolbar.show(&self, Ui* ui, ToolbarFn add_contents, void* user = null)
{
	Context* ctx = ui.ctx;
	Allocator frame = ctx.frame_allocator();
	Id id = self.has_id_salt ? ui.id.with_salt(self.id_salt_) : ui.next_auto_id().with("toolbar");
	ToolbarState* state = ctx.memory().data.get_or_default(id, ToolbarState);
	if (!state.records.allocator) state.records.init(ctx.memory().data.allocator);

	Rect available = ui.available_rect_before_wrap();
	float gap = ui.style.spacing.item_spacing.x;
	float interact_h = ui.style.spacing.interact_size.y;
	bool content_sized = ui.is_sizing_pass() || !math::is_finite(available.width());
	float avail = content_sized ? float::inf : math::max(available.width(), 0.0f);

	// Decide from the remembered items what fits.
	sz known = state.records.len();
	ToolbarRecord[] remembered = alloc::new_array(frame, ToolbarRecord, known);
	float row_h = interact_h;
	foreach (i, &rec : state.records)
	{
		remembered[i] = *rec;
		row_h = math::max(row_h, rec.size.y);
	}
	float overflow_w = state.overflow_width > 0 ? state.overflow_width : row_h;
	ToolbarPlace[] places = alloc::new_array(frame, ToolbarPlace, known);
	sz overflowed = self.compute_overflow(remembered, avail, gap, overflow_w, places, frame);
	float width = avail;
	if (content_sized)
	{
		bool[] row = alloc::new_array(frame, bool, known);
		foreach (i, p : places) row[i] = p.in_row;
		width = toolbar_row_width(remembered, row, gap);
	}
	Rect row_rect = rect::from_min_size(available.min, { width, row_h });

	UiStackInfo info;
	info.tags.insert(STYLE_SCOPE_TAG);
	info = info.with_style_kind(TOOLBAR);
	sz look_idx = ui.reserve_ui_look();
	ulong next_auto_id_salt = ui.next_auto_id_salt;
	Ui row = ui.new_child(ui_builder::new()
		.max_rect(row_rect)
		.layout(layout::left_to_right(CENTER))
		.id_salt(id)
		.ui_stack_info(info)
		.with_class(toolbar::CLASS)
		.accessibility_role(TOOLBAR));
	ui.next_auto_id_salt = next_auto_id_salt;

	ToolbarUi t = {
		.row = &row,
		.id = id,
		.row_rect = row_rect,
		.cursor_x = row_rect.min.x,
		.gap = gap,
		.remembered = remembered,
		.places = places,
		.overflowed = overflowed,
	};
	t.records.init(frame, math::max(known, (sz)8));

	Id menu_id = id.with("overflow_menu");
	float measured_overflow_w = state.overflow_width;
	if (overflowed > 0)
	{
		// The overflow button, at the right end; it grows leftwards if it is wider than remembered.
		Rect button_rect = rect::from_min_size({ row_rect.max.x - overflow_w, row_rect.min.y }, { overflow_w, row_h });
		Ui button_ui = row.new_child(ui_builder::new()
			.id_salt("overflow")
			.max_rect(button_rect)
			.layout(layout::right_to_left(CENTER)));
		String icon = self.overflow_icon_.len ? self.overflow_icon_ : toolbar::DEFAULT_OVERFLOW_ICON;
		String label = self.overflow_label_.len ? self.overflow_label_ : toolbar::DEFAULT_OVERFLOW_LABEL;
		Response button = button::new(icon).class(toolbar::CLASS_OVERFLOW).style_kind(TOOLBAR_OVERFLOW).min_size({ row_h, row_h }).ui(&button_ui);
		measured_overflow_w = button.rect.width();
		button = button.accessible_name(label);
		if (!popup::is_id_open(ctx, menu_id)) button = button.on_hover_text(label);
		row.expand_to_include_rect(button.rect);

		ToolbarShowCall call = { &t, add_contents, user, false };
		popup::menu(&button).id(menu_id).show(fn (Ui* menu, void* data) {
			ToolbarShowCall* c = data;
			c.toolbar.menu_ = menu;
			c.add_contents(c.toolbar, c.user);
			c.toolbar.menu_ = null;
			c.called = true;
		}, &call);
		if (!call.called) add_contents(&t, user);
		if (AccessKitNode* node = ctx.accesskit_node_builder(button.id))
		{
			node.set_has_popup(MENU);
			node.set_expanded(popup::is_id_open(ctx, menu_id));
		}
	}
	else
	{
		// Nothing to show in the menu: don't leave it open behind a button that is gone.
		if (popup::is_id_open(ctx, menu_id)) popup::close_id(ctx, menu_id);
		add_contents(&t, user);
	}
	ui.close_menu_requested |= row.close_menu_requested;
	row.expand_to_include_rect(row_rect);
	Response response = row.remember_min_rect();
	ui.paint_ui_look(TOOLBAR, &row, look_idx, response.rect);
	ui.advance_cursor_after_rect(response.rect);

	// Remember what was measured; ask for a new pass only if that changes what fits.
	ToolbarRecord[] now = t.records.array_view();
	bool items_changed = t.needs_new_pass || now.len != known;
	bool sizes_changed = math::abs(measured_overflow_w - state.overflow_width) > 0.5f;
	for (sz i = 0; !items_changed && i < now.len; i++)
	{
		if (!now[i].same_item(&remembered[i])) items_changed = true;
		if (!now[i].size.approx_eq(remembered[i].size, 0.5f)) sizes_changed = true;
	}
	if (items_changed || sizes_changed)
	{
		bool layout_changed = items_changed;
		if (!layout_changed)
		{
			float new_h = interact_h;
			foreach (&rec : now) new_h = math::max(new_h, rec.size.y);
			float new_ow = measured_overflow_w > 0 ? measured_overflow_w : new_h;
			ToolbarPlace[] new_places = alloc::new_array(frame, ToolbarPlace, now.len);
			self.compute_overflow(now, avail, gap, new_ow, new_places, frame);
			layout_changed = math::abs(new_h - row_h) > 0.5f || (overflowed > 0 && math::abs(new_ow - overflow_w) > 0.5f);
			foreach (i, p : new_places)
			{
				if (p.in_row != places[i].in_row || p.in_menu != places[i].in_menu) layout_changed = true;
			}
		}
		state.records.clear();
		foreach (&rec : now) state.records.push(*rec);
		state.overflow_width = measured_overflow_w;
		if (layout_changed)
		{
			if (ui.is_visible()) ctx.request_discard("Toolbar items changed");
			ctx.request_repaint();
		}
	}
	return { user, response };
}

<* Constructors and constants of `Toolbar` (a C3 extension, not in egui). *>
module egui::toolbar;
import egui;

<* The default text of the overflow button. *>
const String DEFAULT_OVERFLOW_ICON = "»";
<* The default accessible name and tooltip of the overflow button. *>
const String DEFAULT_OVERFLOW_LABEL = "More";
<* The style class of the toolbar's `Ui` (`.toolbar`, `.toolbar button`; its kind is `toolbar`). *>
const ClassName CLASS = "toolbar";
<* The style class of the overflow button (`button.toolbar_overflow`; its kind is `toolbar_overflow`). *>
const ClassName CLASS_OVERFLOW = "toolbar_overflow";

<* A toolbar with the default overflow button. *>
fn Toolbar new() => {};
