<*
 Table view with (optional) fixed header and scrolling body (egui_extras/src/table.rs).
 Cell widths are precalculated with given size hints, so we can have tables like
 | fixed size | all available space/minimum | 30% of available width | fixed size |.
 Takes all available height, so if you want something below the table, put it in a strip.

   egui_extras::table_builder::new(ui)
       .column(column::auto().resizable(true))
       .column(column::remainder())
       .header(20, fn (TableRow* header, void* app) {
           header.col(fn (Ui* ui, void*) { ui.heading("First column"); });
           header.col(fn (Ui* ui, void*) { ui.heading("Second column"); });
       }, app)
       .body(fn (TableBody* body, void* app) {
           body.rows(18, 10_000, fn (TableRow* row, void* app) {
               row.col(fn (Ui* ui, void* row) { ui.labelf("Row %d", ((TableRow*)row).index()); }, row);
           }, app);
       }, app);

 All widths and heights are inner sizes: they exclude `TableStyle.cell_margin` and the lines.
*>
module egui_extras;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list, std::io;

<* The most columns a table can have (the column widths are kept in fixed arrays in Memory). *>
const sz TABLE_MAX_COLUMNS = 128;

<* Builds the body of a table (Rust: the `FnOnce(TableBody)` closure). *>
alias TableBodyFn = fn void(TableBody* body, void* user);
<* Builds one row of a table (Rust: the `FnMut(TableRow)` closure). *>
alias TableRowFn = fn void(TableRow* row, void* user);
<*
 Yields the next row height of `TableBody.heterogeneous_rows_iter` (Rust: `impl Iterator<Item = f32>`):
 write it to `height` and return true, or return false at the end.
*>
alias RowHeightFn = fn bool(float* height, void* user);

// ---------------------------------------------------------------------------
// Column

<* How a column gets its initial width. Rust: the private `InitialColumnSize`. *>
enum InitialColumnSize : char
{
	<* Absolute size in points. *>
	ABSOLUTE,
	<* Based on the contents (`initial_points` is a suggestion). *>
	AUTOMATIC,
	<* Take all available space. *>
	REMAINDER,
}

<*
 Specifies the properties of a column, like its width range. Rust: `egui_extras::Column`.

 All widths are inner widths: they exclude `TableStyle.cell_margin` and the lines between the
 columns (see `TableBuilder`).
*>
struct Column
{
	InitialColumnSize initial_width;
	float initial_points;       // ABSOLUTE: width; AUTOMATIC: suggested width
	Rangef width_range;         // allowed widths
	<* Clip contents if too narrow? (see `clip()`) *>
	bool clip_;
	bool has_resizable;         // is `resizable_` set (else: `TableBuilder.resizable`)
	bool resizable_;
	<* The gap before the column; resolved together with the table-wide resize default before sizing. *>
	ColumnSeparator separator_left;
	<*
	 If set, we should accurately measure the size of this column this frame
	 so that we can correctly auto-size it. This is done as a `sizing_pass`.
	 See `auto_size_this_frame()`.
	*>
	bool auto_size_this_frame_;
}

<*
 Can this column be resized by dragging the column separator? Rust: `Column::resizable`.

 The resize line (`TableStyle.resize_stroke`) replaces the column line to the right of the column.
 After the last column, it is on the right edge of the table, and takes up no space.

 If you don't call this, the fallback value of `TableBuilder.resizable` is used
 (which by default is `false`).
*>
fn Column Column.resizable(self, bool resizable) { self.has_resizable = true; self.resizable_ = resizable; return self; }
<*
 If `true`: allow the column to shrink enough to clip the contents.
 If `false`: the column will always be wide enough to contain all its content.

 Clipping can make sense if you expect a column to contain a lot of things,
 and you don't want it to take up too much space.
 If you turn on clipping you should also consider calling `at_least`.

 Default: `false`. Rust: `Column::clip`.
*>
fn Column Column.clip(self, bool clip) { self.clip_ = clip; return self; }
<* Won't shrink below this width (in points). Default: 0. Rust: `Column::at_least`. *>
fn Column Column.at_least(self, float minimum) { self.width_range.min = minimum; return self; }
<* Won't grow above this width (in points). Default: `float::inf`. Rust: `Column::at_most`. *>
fn Column Column.at_most(self, float maximum) { self.width_range.max = maximum; return self; }
<* Allowed range of movement (in points), if in a resizable `Table`. Rust: `Column::range`. *>
fn Column Column.range(self, Rangef range) { self.width_range = range; return self; }
<*
 If set, the column will be automatically sized based on the content this frame.

 Do not set this every frame, just on a specific action. Rust: `Column::auto_size_this_frame`.
*>
fn Column Column.auto_size_this_frame(self, bool v) { self.auto_size_this_frame_ = v; return self; }
<* Is the width based on the contents? Rust: `Column::is_auto` (private). *>
fn bool Column.is_auto(&self) => self.initial_width == AUTOMATIC;
<* Is the column resizable (after the table default was resolved)? *>
fn bool Column.is_resizable(&self) => self.has_resizable && self.resizable_;

fn Sizing to_sizing(Allocator allocator, Column[] columns) @private
{
	Sizing sizing;
	sizing.sizes.init(allocator, math::max(columns.len, (sz)1));
	foreach (c : columns)
	{
		Size s;
		switch (c.initial_width)
		{
			case ABSOLUTE: s = size::exact(c.initial_points);
			case AUTOMATIC: s = size::initial(c.initial_points);
			case REMAINDER: s = size::remainder();
		}
		sizing.add(s.with_range(c.width_range));
	}
	return sizing;
}

<* The id of the resize handle to the right of the given column. *>
fn Id column_resize_id(Id state_id, sz column_index) @private => state_id.with("resize_column").with_int((ulong)column_index);

<* Auto-size the columns whose resize handle is double-clicked (in this pass, on last pass's handle). *>
fn void auto_size_double_clicked_columns(Ui* ui, Id state_id, Column[] columns) @private
{
	foreach (i, &column : columns)
	{
		if (try response = ui.ctx.read_response(column_resize_id(state_id, i)) && response.double_clicked())
		{
			column.auto_size_this_frame_ = true;
		}
	}
}

// ---------------------------------------------------------------------------
// TableBuilder

<* Scrolling options of a table. Rust: the private `TableScrollOptions`. *>
struct TableScrollOptions
{
	bool vscroll;
	DragScroll drag_to_scroll;
	bool stick_to_bottom;
	bool has_scroll_to_row;    // is `scroll_to_row` set
	sz scroll_to_row;
	bool has_scroll_to_row_align;  // else: scroll just enough
	Align scroll_to_row_align;
	bool has_scroll_offset_y;
	float scroll_offset_y;
	float min_scrolled_height;
	float max_scroll_height;
	Vec2b auto_shrink;
	ScrollBarVisibility scroll_bar_visibility;
	bool animated;
}

<*
 Builder for a `Table` with (optional) fixed header and scrolling body.
 Rust: `egui_extras::TableBuilder`.

 You must pre-allocate all columns with `column`/`columns`.

 Sizes and coordinates: each cell has two rects. The `inner_rect` is where the cell contents go;
 it is the `Ui` given to your cell closures. The `outer_rect` is the `inner_rect` plus
 `TableStyle.cell_margin`. The API uses inner sizes: the column widths, the header height, and the
 row heights all exclude the margins and the lines. The rects returned by `TableRow.col` are
 inner rects too.

 Lines: the lines are between the outer rects. They are not part of any cell, row, or column.
 The width of each line takes up space: it pushes the outer rects on its two sides apart.
 Between two columns it is `TableStyle.column_stroke` (after a resizable column, the resize line
 `TableStyle.resize_stroke` takes its place), between two rows of the body
 `TableStyle.row_stroke`, and between the header and the body `TableStyle.header_stroke`.

 There are no lines on the outer edges of the table; the outline (`TableStyle.outer_stroke`) is
 there instead. The one exception is the resize line of a resizable last column: it is painted
 on the right edge of the table, and takes up no space.

 The fill of a row (stripe, hover, selection, header) covers the outer rects of its cells and the
 gaps between them, below the column lines. It does not cover the row lines.

 If you have multiple `Table`s in the same `Ui` you will need to give them unique ids with
 `id_salt`.
*>
struct TableBuilder
{
	Ui* ui;
	String id_salt_;
	List{Column} columns_;
	bool has_striped;
	bool striped_;
	bool resizable_;
	Layout cell_layout_;
	TableScrollOptions scroll_options;
	Sense sense_;
	bool has_cell_margin;
	Margin cell_margin_;
	Vec2b edge_margin_;
}

<*
 Give this table a unique salt within the parent Ui. This is required if you have multiple
 tables in the same Ui. Rust: `TableBuilder::id_salt`.
*>
fn TableBuilder TableBuilder.id_salt(self, String id_salt) { self.id_salt_ = id_salt; return self; }
<*
 Give odd rows a striped background, for improved readability.
 The header counts as row 0 here, so with a header the first body row is striped.
 Default is whatever is in `TableStyle.striped` (or `Visuals.striped`). Rust: `TableBuilder::striped`.
*>
fn TableBuilder TableBuilder.striped(self, bool striped) { self.has_striped = true; self.striped_ = striped; return self; }
<* What table cells sense for (default: hover). Rust: `TableBuilder::sense`. *>
fn TableBuilder TableBuilder.sense(self, Sense sense) { self.sense_ = sense; return self; }
<*
 The space between the inner and the outer rect of each cell (see `TableBuilder`).
 Default: `TableStyle.cell_margin`. Rust: `TableBuilder::cell_margin`.
*>
fn TableBuilder TableBuilder.cell_margin(self, Margin m) { self.has_cell_margin = true; self.cell_margin_ = m; return self; }
<*
 Should the table make room for the cell margins on its outside edges, per axis? If not, the outer
 margins of the edge cells stick out so that the contents line up with the content around the
 table. Nothing is painted in the margins that stick out. Default: true, true.
 Rust: `TableBuilder::edge_margin`.
*>
fn TableBuilder TableBuilder.edge_margin(self, bool x, bool y) { self.edge_margin_ = { x, y }; return self; }
<*
 Make the columns resizable by dragging. Rust: `TableBuilder::resizable`.

 You can set this for individual columns with `Column.resizable`; this is used as a fallback
 for any column for which you don't call `Column.resizable`.

 If the _last_ column is `column::remainder`, then it won't be resizable (and instead use up
 the remainder).

 Default is `false`.
*>
fn TableBuilder TableBuilder.resizable(self, bool resizable) { self.resizable_ = resizable; return self; }
<* Enable vertical scrolling in the body (default true). Rust: `TableBuilder::vscroll`. *>
fn TableBuilder TableBuilder.vscroll(self, bool vscroll) { self.scroll_options.vscroll = vscroll; return self; }
<*
 Controls scrolling the table's contents by dragging with the pointer.
 Defaults to `DragScroll.ON_TOUCH`, only active when a touch screen is detected.
 See `ScrollArea.scroll_source` and `DragScroll` for more. Rust: `TableBuilder::drag_to_scroll`.
*>
fn TableBuilder TableBuilder.drag_to_scroll(self, DragScroll d) { self.scroll_options.drag_to_scroll = d; return self; }
<*
 Should the scroll handle stick to the bottom position even as the content size changes
 dynamically? The scroll handle remains stuck until manually changed, and will become stuck
 once again when repositioned to the bottom. Default: `false`. Rust: `TableBuilder::stick_to_bottom`.
*>
fn TableBuilder TableBuilder.stick_to_bottom(self, bool stick) { self.scroll_options.stick_to_bottom = stick; return self; }
<*
 Set a row to scroll to.

 `align` specifies if the row should be positioned in the top, center, or bottom of the view
 (`Align.MIN`, `Align.CENTER` or `Align.MAX`). If `align` is null, the table will scroll just
 enough to bring the row into view.

 See also: `vertical_scroll_offset`. Rust: `TableBuilder::scroll_to_row(row, Option<Align>)`.
*>
fn TableBuilder TableBuilder.scroll_to_row(self, sz row, Align* align = null)
{
	self.scroll_options.has_scroll_to_row = true;
	self.scroll_options.scroll_to_row = row;
	self.scroll_options.has_scroll_to_row_align = align != null;
	if (align) self.scroll_options.scroll_to_row_align = *align;
	return self;
}
<*
 Set the vertical scroll offset position, in points. See also: `scroll_to_row`.
 Rust: `TableBuilder::vertical_scroll_offset`.
*>
fn TableBuilder TableBuilder.vertical_scroll_offset(self, float offset)
{
	self.scroll_options.has_scroll_offset_y = true;
	self.scroll_options.scroll_offset_y = offset;
	return self;
}
<*
 The minimum height of a vertical scroll area which requires scroll bars.

 The scroll area will only become smaller than this if the content is smaller than this
 (and so we don't require scroll bars).

 Default: `200.0`. Rust: `TableBuilder::min_scrolled_height`.
*>
fn TableBuilder TableBuilder.min_scrolled_height(self, float h) { self.scroll_options.min_scrolled_height = h; return self; }
<*
 Don't make the scroll area higher than this (add scroll-bars instead!).
 In other words: add scroll-bars when this height is reached.
 Default: `float::inf`. Rust: `TableBuilder::max_scroll_height`.
*>
fn TableBuilder TableBuilder.max_scroll_height(self, float h) { self.scroll_options.max_scroll_height = h; return self; }
<*
 For each axis (x, y): if true, add blank space outside the table, keeping the table small;
 if false, add blank space inside the table, expanding the table to fit the containing Ui.
 Default: `true`. See `ScrollArea.auto_shrink` for more. Rust: `TableBuilder::auto_shrink`.
*>
fn TableBuilder TableBuilder.auto_shrink(self, bool x, bool y) { self.scroll_options.auto_shrink = { x, y }; return self; }
<*
 Set the visibility of both horizontal and vertical scroll bars.
 With `ScrollBarVisibility.VISIBLE_WHEN_NEEDED` (default), the scroll bar is visible only when
 needed. Rust: `TableBuilder::scroll_bar_visibility`.
*>
fn TableBuilder TableBuilder.scroll_bar_visibility(self, ScrollBarVisibility v) { self.scroll_options.scroll_bar_visibility = v; return self; }
<* Should the scroll area animate `scroll_to_*` functions? Default: `true`. Rust: `TableBuilder::animate_scrolling`. *>
fn TableBuilder TableBuilder.animate_scrolling(self, bool animated) { self.scroll_options.animated = animated; return self; }
<* The layout of the individual cells. Rust: `TableBuilder::cell_layout`. *>
fn TableBuilder TableBuilder.cell_layout(self, Layout cell_layout) { self.cell_layout_ = cell_layout; return self; }
<* Allocate space for one column. Rust: `TableBuilder::column`. *>
fn TableBuilder TableBuilder.column(self, Column column) { self.columns_.push(column); return self; }
<* Allocate space for several columns at once. Rust: `TableBuilder::columns`. *>
fn TableBuilder TableBuilder.columns(self, Column column, sz count)
{
	for (sz i = 0; i < count; i++) self.columns_.push(column);
	return self;
}
<* Reset all column widths. Rust: `TableBuilder::reset`. *>
fn void TableBuilder.reset(&self)
{
	Id state_id = self.ui.id.with(self.id_salt_);
	self.ui.ctx.memory().data.remove(state_id, TableState);
}

<* Run `f` in a child Ui with the id `id`, then advance the parent past what it used (Rust: `scope_builder`). *>
fn Ui scope_with_id(Ui* ui, Id id, UiFn f, void* user) @private
{
	ulong saved = ui.next_auto_id_salt;
	Ui child = ui.new_child_at(ui.available_rect_before_wrap(), *ui.layout(), "scope");
	ui.next_auto_id_salt = saved + 1;
	child.id = id;
	child.next_auto_id_salt = (ulong)id.with("auto");
	f(&child, user);
	ui.close_menu_requested |= child.close_menu_requested;
	Rect r = child.min_rect();
	ui.placer.advance_after_rects(r, r, ui.style.spacing.item_spacing);
	return child;
}

struct HeaderCall @private
{
	Table* table;
	float height;
	TableRowFn f;
	void* user;
	Vec2 item_spacing;
}

<*
 Create a header row which always stays visible and at the top. Rust: `TableBuilder::header`.

 `height` is an inner height, like the row heights of the body (see `TableBuilder`):
 it excludes `TableStyle.cell_margin`.

 The header line (`TableStyle.header_stroke`) is between the header and the body.
*>
fn Table TableBuilder.header(self, float height, TableRowFn add_header_row, void* user = null)
{
	Table table = self.into_table();
	table.has_header = true;
	Ui* ui = &table.ui;
	// Tables ignore `item_spacing`: the only gap between header and body is the header line.
	HeaderCall call = { &table, height, add_header_row, user, ui.style.spacing.item_spacing };
	ui.style.spacing.item_spacing = { 0, 0 };
	scope_with_id(ui, table.state_id.with("__header"), fn (Ui* ui, void* data) {
		HeaderCall* c = data;
		Table* t = c.table;
		ui.style.spacing.item_spacing = c.item_spacing;  // for the cell contents
		StripLayout layout = strip_layout::new_table_row(ui, t.cell_layout, t.sense, t.outside, &t.style);
		layout.sizing_pass = t.is_sizing_pass;
		bool has_response;
		Response response;
		TableRow row = {
			.layout = &layout, .columns = t.columns, .widths = t.state.column_widths[:t.columns.len],
			.max_used_widths = t.max_used_widths, .position = { .header = true, .top = true },
			.height = c.height, .has_response = &has_response, .response_ = &response,
		};
		c.f(&row, c.user);
		layout.end_line();  // Rust: `Drop for TableRow`
		layout.add_row_line(t.style.header_stroke);
		layout.allocate_rect();
	}, &call);
	ui.style.spacing.item_spacing = call.item_spacing;
	return table;
}

<* Create the table body without a header row. Rust: `TableBuilder::body`. *>
fn ScrollAreaOutput TableBuilder.body(self, TableBodyFn add_body_contents, void* user = null)
	=> self.into_table().body(add_body_contents, user);

<*
 Internal: lay out the table and load its state. Rust: `TableBuilder::into_table` (private).
 @require self.columns_.len() <= TABLE_MAX_COLUMNS : "a table has at most `TABLE_MAX_COLUMNS` columns"
*>
fn Table TableBuilder.into_table(&self)
{
	Ui* parent = self.ui;
	Allocator a = parent.ctx.frame_allocator();
	Column[] columns = self.columns_.to_array(a);

	Table t = { .parent = parent, .columns = columns, .cell_layout = self.cell_layout_,
	            .scroll_options = self.scroll_options, .sense = self.sense_ };
	// The table is styled by `Visuals.table` of the parent Ui (set `ui.visuals_mut().table` to change it).
	t.style = parent.style.visuals.table;
	if (self.has_cell_margin) t.style.cell_margin = self.cell_margin_;

	// The Ui to lay out the table in: inset to make room for the outline outside the cells,
	// with the same id as `parent` (so that `reset` can compute the state id from `parent`).
	t.inset = { t.style.outer_stroke.width, t.style.outer_stroke.width };
	Margin cm = t.style.cell_margin;
	if (!self.edge_margin_.x) { t.outside.left = cm.left; t.outside.right = cm.right; }
	if (!self.edge_margin_.y) { t.outside.top = cm.top; t.outside.bottom = cm.bottom; }
	Rect max_rect = margin_expand(t.outside, parent.available_rect_before_wrap().shrink2(t.inset));
	t.ui = parent.new_child_at(max_rect, *parent.layout(), "table");
	t.ui.id = parent.id;
	// Everything in the table reads the margin from the style of its `Ui`:
	t.ui.style.visuals.table.cell_margin = t.style.cell_margin;
	Ui* ui = &t.ui;

	t.available_width = available_width(ui, &t.scroll_options);
	t.striped = self.has_striped ? self.striped_ : ui.visuals().table_striped();
	resolve_column_separators(ui, &t.style, columns, self.resizable_);
	t.state_id = ui.id.with(self.id_salt_);
	auto_size_double_clicked_columns(ui, t.state_id, columns);
	t.is_sizing_pass = t.state.load(ui, t.state_id, columns, t.available_width - column_spacing(&t.style, columns));
	if (t.is_sizing_pass) ui.ctx.request_repaint();  // Rust: `request_discard`
	t.max_used_widths = alloc::new_array(a, float, math::max(columns.len, (sz)1))[:columns.len];
	t.table_top = ui.cursor().top();
	return t;
}

<* Total width of the cell margins and separators in a row. *>
fn float column_spacing(TableStyle* style, Column[] columns) @private
{
	float w = margin_sum(style.cell_margin).x * (float)columns.len;
	foreach (c : columns) w += c.separator_left.width();
	return w;
}

<* The width available to the columns. *>
fn float available_width(Ui* ui, TableScrollOptions* opts) @private
{
	ScrollStyle* ss = &ui.style.spacing.scroll;
	float allocated = ss.floating ? 0.0f : ss.bar_inner_margin + ss.bar_width + ss.bar_outer_margin;  // Rust: `allocated_width`
	return ui.available_rect_before_wrap().width() - (opts.vscroll ? allocated : 0.0f);
}

<* Resolve the table's resize default and the gap before each column. *>
fn void resolve_column_separators(Ui* ui, TableStyle* style, Column[] columns, bool resizable) @private
{
	ColumnSeparator fixed = column_separator::fixed(style.column_stroke.width);
	ColumnSeparator resize = column_separator::resize(ui.visuals().table_resize_stroke().width);
	ColumnSeparator separator_left;
	foreach (&column : columns)
	{
		column.separator_left = separator_left;
		if (!column.has_resizable)
		{
			column.has_resizable = true;
			column.resizable_ = resizable;
		}
		separator_left = column.resizable_ ? resize : fixed;
	}
}

// ---------------------------------------------------------------------------
// TableState

<* Column widths remembered between frames. Rust: the private `TableState`. *>
struct TableState
{
	sz num_columns;
	float[TABLE_MAX_COLUMNS] column_widths;
	sz num_max_used;  // 0 until known from a previous frame
	<* If known from previous frame (the first `num_max_used` entries). *>
	float[TABLE_MAX_COLUMNS] max_used_widths;
}

<* Load (or create) the state; returns true if we should do a sizing pass. Rust: `TableState::load`. *>
fn bool TableState.load(&self, Ui* ui, Id state_id, Column[] columns, float available_width)
{
	sz n = columns.len;
	TableState* stored = ui.ctx.memory().data.get(state_id, TableState);
	// Make sure that the stored widths aren't out-dated:
	if (stored && stored.num_columns != n) stored = null;

	bool any_auto = false;
	foreach (&c : columns) any_auto |= c.is_auto();
	bool is_sizing_pass = ui.is_sizing_pass() || (!stored && any_auto);

	Allocator a = ui.ctx.frame_allocator();
	if (stored)
	{
		*self = *stored;
	}
	else
	{
		*self = { .num_columns = n };
		Sizing s = to_sizing(a, columns);
		float[] initial = s.to_lengths(available_width, 0.0f, a);
		self.column_widths[:n] = initial[:n];
	}

	if (self.num_max_used == n)
	{
		// Make sure any non-resizable `remainder` columns take up the remainder of the current
		// available width; also handles changing cell margins and line widths.
		Sizing sizing;
		sizing.sizes.init(a, math::max(n, (sz)1));
		foreach (i, &column : columns)
		{
			float prev_width = self.column_widths[i];
			float max_used = self.max_used_widths[i];
			Size s;
			if (column.is_resizable())
			{
				s = size::exact(prev_width);  // resizable columns keep their width
			}
			else
			{
				switch (column.initial_width)
				{
					case ABSOLUTE: s = size::exact(column.initial_points);
					case AUTOMATIC: s = size::exact(prev_width);
					case REMAINDER: s = size::remainder();
				}
				float min = column.clip_ || is_sizing_pass ? column.width_range.min : math::max(column.width_range.min, max_used);
				s = s.at_least(min).at_most(column.width_range.max);
			}
			sizing.add(s);
		}
		float[] widths = sizing.to_lengths(available_width, 0.0f, a);
		self.column_widths[:n] = widths[:n];
	}
	return is_sizing_pass;
}

<* Rust: `TableState::store`. *>
fn void TableState.store(&self, Ui* ui, Id state_id)
{
	*ui.ctx.memory().data.get_or_default(state_id, TableState) = *self;
}

// ---------------------------------------------------------------------------
// Table

<*
 Table struct which can construct a `TableBody`. Rust: `egui_extras::Table`.

 Is created by `TableBuilder` by either calling `TableBuilder.body` (internally) or after
 creating a header row with `TableBuilder.header`.
*>
struct Table
{
	Ui* parent;
	<* Inside `parent`, inset by `inset`. *>
	Ui ui;
	<* Room for `TableStyle.outer_stroke` on each side. *>
	Vec2 inset;
	<* The outer margins of the edge cells that stick out of the table, from `TableBuilder.edge_margin`. *>
	Margin outside;
	bool has_header;
	float table_top;
	Id state_id;
	Column[] columns;
	float available_width;
	TableState state;
	<* Accumulated maximum used widths for each column. *>
	float[] max_used_widths;
	<* During the sizing pass we calculate the width of columns with `column::auto`. *>
	bool is_sizing_pass;
	bool striped;
	Layout cell_layout;
	TableScrollOptions scroll_options;
	Sense sense;
	TableStyle style;        // the resolved style of this table
}

<*
 Access the contained `egui::Ui`. You can use this to e.g. modify the `Style` of the Ui.
 Rust: `Table::ui_mut`.
*>
fn Ui* Table.ui_mut(&self) => &self.ui;

struct BodyCall @private
{
	Table* t;
	TableBodyFn f;
	void* user;
	Rangef clip_y;
	bool has_scroll_to_y_range;
	Rangef scroll_to_y_range;
}

<* Create the table body (after the header). Returns the output of its ScrollArea. Rust: `Table::body`. *>
fn ScrollAreaOutput Table.body(self, TableBodyFn add_body_contents, void* user = null)
{
	Table* t = &self;
	Ui* ui = &t.ui;
	TableScrollOptions* o = &t.scroll_options;
	Pos2 cursor_position = ui.cursor().min;

	ScrollArea scroll_area = scroll_area::new(false, o.vscroll)
		.id_salt(string::format(ui.ctx.frame_allocator(), "__table_scroll_area_%x", (ulong)t.state_id))
		.scroll_source({ true, o.drag_to_scroll, true })
		.stick_to_bottom(o.stick_to_bottom)
		.min_scrolled_height(o.min_scrolled_height)
		.max_height(o.max_scroll_height)
		.auto_shrink(o.auto_shrink.x, o.auto_shrink.y)
		.scroll_bar_visibility(o.scroll_bar_visibility)
		.animated(o.animated);
	if (o.has_scroll_offset_y) scroll_area = scroll_area.vertical_scroll_offset(o.scroll_offset_y);

	BodyCall call = { .t = t, .f = add_body_contents, .user = user };
	ScrollAreaOutput out = scroll_area.show(ui, fn (Ui* ui, void* data) {
		BodyCall* c = data;
		c.clip_y = ui.clip_rect().y_range();
		scope_with_id(ui, c.t.state_id.with("__body"), fn (Ui* ui, void* data) {
			BodyCall* c = data;
			Table* t = c.t;
			Id hovered_row_index_id = t.state_id.with("__table_hovered_row");
			HoveredRow hovered;
			HoveredRow* h = ui.ctx.memory().data.get(hovered_row_index_id, HoveredRow);
			if (h)
			{
				hovered = *h;
				ui.ctx.memory().data.remove(hovered_row_index_id, HoveredRow);
			}
			StripLayout layout = strip_layout::new_table_row(ui, t.cell_layout, t.sense, t.outside, &t.style);
			layout.sizing_pass = t.is_sizing_pass;
			TableBody body = {
				.layout = layout, .has_header = t.has_header, .columns = t.columns,
				.widths_ = t.state.column_widths[:t.columns.len], .max_used_widths = t.max_used_widths,
				.striped = t.striped, .y_range = c.clip_y,
				.has_scroll_to_row = t.scroll_options.has_scroll_to_row, .scroll_to_row = t.scroll_options.scroll_to_row,
				.has_scroll_to_y_range = &c.has_scroll_to_y_range, .scroll_to_y_range = &c.scroll_to_y_range,
				.has_hovered_row_index = hovered.has, .hovered_row_index = hovered.index,
				.hovered_row_index_id = hovered_row_index_id,
			};
			c.f(&body, c.user);
			body.layout.allocate_rect();  // Rust: `Drop for TableBody`
			if (t.scroll_options.has_scroll_to_row && !c.has_scroll_to_y_range)
			{
				// The row wasn't found: scroll to the bottom.
				c.has_scroll_to_y_range = true;
				c.scroll_to_y_range = { float::inf, float::inf };
			}
		}, c);
		if (c.has_scroll_to_y_range)
		{
			Rect rect = rect::from_x_y_ranges({ 0, 0 }, c.scroll_to_y_range);  // x is ignored: we only scroll vertically
			TableScrollOptions* o = &c.t.scroll_options;
			ui.scroll_to_rect(rect, o.has_scroll_to_row_align ? &o.scroll_to_row_align : null);
		}
	}, &call);

	// The column widths are inner widths: add the cell margins and the lines.
	float margin_x = margin_sum(t.style.cell_margin).x;
	float spacing = column_spacing(&t.style, t.columns);
	float table_width = spacing;
	foreach (w : t.state.column_widths[:t.columns.len]) table_width += w;
	float available = t.available_width - spacing;
	Rect visible_body = out.inner_rect;
	float body_bottom = visible_body.top() - out.offset.y + out.content_size.y;
	Rect table_rect = margin_shrink(t.outside, rect::from_x_y_ranges(
		{ cursor_position.x, cursor_position.x + table_width },
		{ t.table_top, math::min(body_bottom, visible_body.bottom()) }));
	paint_table_outline(ui, &t.style, table_rect);

	float x = cursor_position.x;
	sz n = t.columns.len;
	for (sz i = 0; i < n; i++)
	{
		float* column_width = &t.state.column_widths[i];
		Column* column = &t.columns[i];
		bool column_is_resizable = column.is_resizable();
		Rangef width_range = column.width_range;
		float max_used = t.max_used_widths[i];

		if (i + 1 == n && column.initial_width == REMAINDER && !ui.is_sizing_pass())
		{
			// If the last column is 'remainder', then let it fill the remainder!
			float eps = 0.1f;  // just to avoid some rounding errors
			*column_width = available - eps;
			if (!column.clip_) *column_width = math::max(*column_width, max_used);
			*column_width = width_range.clamp(*column_width);
			break;
		}

		if (ui.is_sizing_pass())
		{
			// If we clip, we don't need to be as wide as the max used width.
			*column_width = column.clip_ ? math::min(*column_width, max_used) : max_used;
		}
		else if (!column.clip_)
		{
			// Unless we clip we don't want to shrink below the size that was actually used:
			*column_width = math::max(*column_width, max_used);
		}
		*column_width = width_range.clamp(*column_width);

		x += column.separator_left.width() + *column_width + margin_x;

		if (column.is_auto() && (t.is_sizing_pass || !column_is_resizable))
		{
			*column_width = width_range.clamp(max_used);
		}
		else if (column_is_resizable)
		{
			Id resize_id = column_resize_id(t.state_id, i);
			float line_x = i + 1 < n ? x + 0.5f * t.columns[i + 1].separator_left.width() : table_rect.right();
			Pos2 p0 = { line_x, table_rect.top() };
			Pos2 p1 = { line_x, table_rect.bottom() };
			Rect line_rect = rect::from_min_max(p0, p1).expand(ui.style.interaction.resize_grab_radius_side);
			Response resize_response = ui.interact(line_rect, resize_id, egui::SENSE_CLICK_AND_DRAG);

			PointerState* pointer = &ui.ctx.input().pointer;
			if (column.auto_size_this_frame_)
			{
				// Auto-size: resize to what is needed.
				*column_width = width_range.clamp(max_used);
			}
			else if (try pointer_pos = pointer.latest_pos() && resize_response.dragged())
			{
				float new_width = *column_width + pointer_pos.x - line_x;
				if (!column.clip_)
				{
					// Unless we clip we don't want to shrink below the size that was actually used,
					// but allow some shrinkage each frame so that shrinking contents can follow.
					float max_shrinkage_per_frame = 8.0f;
					new_width = math::max(new_width, max_used - max_shrinkage_per_frame);
				}
				new_width = width_range.clamp(new_width);
				float new_line_x = line_x - *column_width + new_width;
				p0.x = new_line_x;
				p1.x = new_line_x;
				*column_width = new_width;
			}

			bool dragging_something_else = pointer.any_down() || pointer.any_pressed();
			bool resize_hover = resize_response.hovered() && !dragging_something_else;
			if (resize_hover || resize_response.is_pointer_button_down_on())
			{
				ui.ctx.set_cursor_icon(RESIZE_HORIZONTAL);  // Rust: `CursorIcon::ResizeColumn`
			}
			Stroke stroke = resize_line_stroke(ui, resize_response.id, resize_hover,
				resize_response.is_pointer_button_down_on(), ui.visuals().table_resize_stroke());
			if (!stroke.is_empty()) ui.painter.line_segment(p0, p1, stroke);
		}
		available -= *column_width;
	}

	t.state.num_max_used = n;
	t.state.max_used_widths[:n] = t.max_used_widths[:n];
	t.state.store(ui, t.state_id);

	// Make room for the outline in the parent:
	t.parent.advance_cursor_after_rect(margin_shrink(t.outside, t.ui.min_rect()).expand2(t.inset));
	return out;
}

<*
 Rust: `Ui::resize_line_stroke`: the idle stroke, fading to the hovered stroke while hovered,
 the active stroke while dragged.
*>
fn Stroke resize_line_stroke(Ui* ui, Id id, bool hovered, bool active, Stroke idle_stroke) @private
{
	Widgets* widgets = &ui.style.visuals.widgets;
	float strength = ui.ctx.animate_bool(id.with("__highlight"), hovered || active);
	if (active) return widgets.active.fg_stroke;
	if (!hovered) return idle_stroke;  // Rust: `FadeOut::Instant`
	Stroke h = widgets.hovered.fg_stroke;
	return { idle_stroke.width + (h.width - idle_stroke.width) * strength, idle_stroke.color.lerp_to_gamma(h.color, strength) };
}

<* Paint the outline around the table, after the body so that the fills do not cover it. *>
fn void paint_table_outline(Ui* ui, TableStyle* style, Rect table_rect) @private
{
	if (style.outer_stroke.is_empty()) return;
	ui.painter.rect_stroke(table_rect.round_ui(), style.corner_radius, style.outer_stroke, OUTSIDE);
}

// ---------------------------------------------------------------------------
// TableBody

<* The hovered row, remembered for the next frame. *>
struct HoveredRow @private
{
	bool has;
	sz index;
}

<*
 The body of a table. Rust: `egui_extras::TableBody`.

 Is created by calling `body` on a `Table` (after adding a header row) or `TableBuilder`
 (without a header row), and given to its closure.
*>
struct TableBody
{
	StripLayout layout;
	bool has_header;
	Column[] columns;
	<* Current column widths (see `widths()`). *>
	float[] widths_;
	<* Accumulated maximum used widths for each column. *>
	float[] max_used_widths;
	bool striped;
	sz row_index;
	Rangef y_range;                // the visible y range (clip rect)
	bool has_scroll_to_row;        // is there a row to scroll to
	<* Look for this row to scroll to (if `has_scroll_to_row`). *>
	sz scroll_to_row;
	bool* has_scroll_to_y_range;   // set when the row to scroll to was found
	<* If we find the correct row to scroll to, this is set to the y-range of the row. *>
	Rangef* scroll_to_y_range;
	bool has_hovered_row_index;
	sz hovered_row_index;
	<* Used to store the hovered row index between frames. *>
	Id hovered_row_index_id;
}

<*
 Access the contained `egui::Ui`. You can use this to e.g. modify the `Style` of the Ui.
 Rust: `TableBody::ui_mut`.
*>
fn Ui* TableBody.ui_mut(&self) => self.layout.ui;
<* Where in screen-space the table body is. Rust: `TableBody::max_rect`. *>
fn Rect TableBody.max_rect(&self) => self.layout.rect.translate({ 0, self.scroll_offset_y() });
<* Internal: how far the body is scrolled. *>
fn float TableBody.scroll_offset_y(&self) => self.y_range.min - self.layout.rect.top();
<*
 All column widths for this table body. Rust: `TableBody::widths`.

 These are inner widths, without the cell margins and the column lines (see `TableBuilder`).

 This is primarily meant for use with `TableBody.heterogeneous_rows` in cases where row
 heights are expected to vary according to the width of one or more cells -- for example, if
 text is wrapped rather than clipped within the cell.
*>
fn float[] TableBody.widths(&self) => self.widths_;

<* Does the body row with this index get a stripe? The header counts as a row, so the first body row is striped if there is a header. *>
fn bool is_striped(bool striped, bool has_header, sz body_row_index) @private
	=> striped && ((has_header ? 1 : 0) + body_row_index) % 2 == 1;

<*
 Add a single row with the given height. Rust: `TableBody::row`.

 `height` is an inner height: it excludes `TableStyle.cell_margin` (see `TableBuilder`).

 There is a row line (`TableStyle.row_stroke`) between every two adjacent rows of the body,
 however they were added.

 It is much more performant to use `rows` or `heterogeneous_rows`, as those functions will
 only render the visible rows.
*>
fn void TableBody.row(&self, float height, TableRowFn add_row_content, void* user = null)
{
	if (0 < self.row_index) self.add_row_line();
	float outer_top = self.layout.cursor.y;
	self.show_row(self.row_index, self.row_index, height, false, add_row_content, user);
	float bottom_y = self.layout.cursor.y;
	if (self.has_scroll_to_row && self.scroll_to_row == self.row_index)
	{
		*self.has_scroll_to_y_range = true;
		*self.scroll_to_y_range = { outer_top, bottom_y };
	}
	self.row_index++;
}

<*
 Add many rows with same height. Rust: `TableBody::rows`.

 Is a lot more performant than adding each individual row, as non visible rows are not
 rendered (the callback is only called for the visible ones).

 `row_inner_height` is an inner height, like in `row`.

 If you need many rows with different heights, use `heterogeneous_rows` instead.

 @param total_rows : "The total number of rows."
*>
fn void TableBody.rows(&self, float row_inner_height, sz total_rows, TableRowFn add_row_content, void* user = null)
{
	if (total_rows == 0) return;
	if (0 < self.row_index) self.add_row_line();

	TableStyle* style = self.layout.table_style;
	float line_width = style.row_stroke.width;
	float row_outer_height = row_inner_height + margin_sum(style.cell_margin).y;
	// The distance between the outer tops of two adjacent rows:
	float row_stride = row_outer_height + line_width;
	float total_height = (float)total_rows * row_stride - line_width;

	if (self.has_scroll_to_row)
	{
		float outer_top = (float)math::min(self.scroll_to_row, total_rows - 1) * row_stride;
		*self.has_scroll_to_y_range = true;
		*self.scroll_to_y_range = { self.layout.cursor.y + outer_top, self.layout.cursor.y + outer_top + row_outer_height };
	}

	float scroll_offset_y = math::min(self.scroll_offset_y(), total_height);
	float max_height = self.y_range.span();
	sz min_row = 0;
	if (scroll_offset_y > 0.0f)
	{
		min_row = (sz)math::floor(scroll_offset_y / row_stride);
		self.add_buffer((float)min_row * row_stride);
	}
	sz max_row = (sz)math::ceil((scroll_offset_y + max_height) / row_stride) + 1;
	max_row = math::min(max_row, total_rows);

	for (sz row_index = min_row; row_index < max_row; row_index++)
	{
		bool is_last_row = row_index + 1 == total_rows;
		self.show_row(row_index, self.row_index + row_index, row_inner_height, is_last_row, add_row_content, user);
		if (!is_last_row) self.add_row_line();
	}
	if (max_row < total_rows) self.add_buffer((float)(total_rows - max_row) * row_stride - line_width);
}

<*
 Add rows with varying heights. Rust: `TableBody::heterogeneous_rows` (which takes an
 iterator; see also `heterogeneous_rows_iter`).

 This takes a very slight performance hit compared to `rows` due to the need to iterate over
 all row heights in order to calculate the virtual table height above and below the visible
 region, but it is many orders of magnitude more performant than adding individual
 heterogeneously-sized rows using `row`, at the cost of the additional complexity that comes
 with pre-calculating row heights.

 `heights` are inner heights, like in `row`.
*>
fn void TableBody.heterogeneous_rows(&self, float[] heights, TableRowFn add_row_content, void* user = null)
{
	SliceIter it = { heights, 0 };
	self.heterogeneous_rows_iter(fn bool(float* h, void* data) {
		SliceIter* it = data;
		if (it.i >= it.heights.len) return false;
		*h = it.heights[it.i++];
		return true;
	}, &it, add_row_content, user);
}

struct SliceIter @private
{
	float[] heights;
	sz i;
}

<*
 Like `heterogeneous_rows`, with the heights produced by `next_height` (an iterator, as in Rust's
 `impl Iterator<Item = f32>`). C3 addition.
*>
fn void TableBody.heterogeneous_rows_iter(&self, RowHeightFn next_height, void* heights_user, TableRowFn add_row_content, void* user = null)
{
	float next;
	bool has_next = next_height(&next, heights_user);
	if (0 < self.row_index && has_next) self.add_row_line();

	TableStyle* style = self.layout.table_style;
	float margin_y = margin_sum(style.cell_margin).y;
	float line_width = style.row_stroke.width;

	// Accumulate in double to retain precision for long tables.
	double next_top = self.layout.cursor.y;
	double rendered_end = next_top;
	sz row_index = 0;
	while (has_next)
	{
		float height = next;
		has_next = next_height(&next, heights_user);  // peek
		double top = next_top;
		double bottom = top + (double)(height + margin_y);
		bool is_last_row = !has_next;
		next_top = is_last_row ? bottom : bottom + (double)line_width;

		if (self.has_scroll_to_row && self.scroll_to_row == row_index)
		{
			*self.has_scroll_to_y_range = true;
			*self.scroll_to_y_range = { (float)top, (float)bottom };
		}

		// The separator below the row may still be in the viewport.
		if ((double)self.y_range.min <= next_top && top <= (double)self.y_range.max)
		{
			if (rendered_end < top) self.add_buffer((float)(top - rendered_end));
			self.show_row(row_index, self.row_index + row_index, height, is_last_row, add_row_content, user);
			if (!is_last_row) self.add_row_line();
			rendered_end = next_top;
		}
		row_index++;
	}
	if (rendered_end < next_top) self.add_buffer((float)(next_top - rendered_end));
	if (self.has_scroll_to_row && !*self.has_scroll_to_y_range)
	{
		*self.has_scroll_to_y_range = true;
		*self.scroll_to_y_range = { (float)next_top, (float)next_top };
	}
}

<* Internal: lay out one row. `row_index` is given to the callback; `body_row_index` includes preceding rows. *>
fn void TableBody.show_row(&self, sz row_index, sz body_row_index, float height, bool is_last_row, TableRowFn add_row_content, void* user)
{
	bool has_response;
	Response response;
	TableRow row = {
		.layout = &self.layout, .columns = self.columns, .widths = self.widths_,
		.max_used_widths = self.max_used_widths, .row_index = row_index,
		.position = table_row_position::body(self.has_header, body_row_index, is_last_row),
		.height = height,
		.striped = is_striped(self.striped, self.has_header, body_row_index),
		.hovered = self.has_hovered_row_index && self.hovered_row_index == row_index,
		.has_response = &has_response, .response_ = &response,
	};
	add_row_content(&row, user);
	self.layout.end_line();  // Rust: `Drop for TableRow`
	// Remember the hover for the next frame, so that the entire row is highlighted.
	if (has_response && response.hovered())
	{
		*self.layout.ui.ctx.memory().data.get_or_default(self.hovered_row_index_id, HoveredRow) = { true, row_index };
	}
}

<* Internal: the line between two rows of the body, in a gap of its own. *>
fn void TableBody.add_row_line(&self) => self.layout.add_row_line(self.layout.table_style.row_stroke);
<* Internal: a buffer of the given height for the non-visible rows. *>
fn void TableBody.add_buffer(&self, float height) => self.layout.skip_space({ 0, height });

// ---------------------------------------------------------------------------
// TableRow

<* The used inner rect and the Response of a cell. Rust: the `(Rect, Response)` of `TableRow::col`. *>
struct CellOutput
{
	Rect rect;          // the used inner rect (`min_rect`)
	Response response;  // of the whole cell
}

<*
 The row of a table. Rust: `egui_extras::TableRow`.

 Is given to the row closures: for the header row, for each `TableBody.row`, and for each
 visible row in rows created by calling `TableBody.rows`.
*>
struct TableRow
{
	StripLayout* layout;
	Column[] columns;
	float[] widths;
	<* Grows during building with the maximum widths. *>
	float[] max_used_widths;
	<*
	 The index of the row in the body, starting at 0.
	 Header rows have index 0 too. Use `TableRowPosition.top` to find the top row of the table.
	*>
	sz row_index;
	sz col_index_;            // the next column (see `col_index()`)
	float height;
	TableRowPosition position;
	bool striped;
	bool hovered;
	bool selected;
	bool overline;
	bool* has_response;       // is `response_` set
	Response* response_;      // union of the cell responses
}

<*
 Add the contents of a column on this row (i.e. a cell). Rust: `TableRow::col`.

 @return "The used inner rect (`min_rect`) plus the `Response` of the whole cell."
*>
fn CellOutput TableRow.col(&self, UiFn add_cell_contents, void* user = null)
{
	sz col_index = self.col_index_;
	Column* column = col_index < self.columns.len ? &self.columns[col_index] : null;
	bool clip = column && column.clip_;
	bool auto_size_this_frame = column && column.auto_size_this_frame_;
	float width = 8.0f;  // anything will look wrong, so pick something that is obviously wrong
	if (col_index < self.widths.len)
	{
		self.col_index_++;
		width = self.widths[col_index];
	}
	else
	{
		io::eprintfn("egui_extras: Added more `Table` columns than were pre-allocated (%d pre-allocated)", self.widths.len);
	}

	StripLayoutFlags flags = {
		.clip = clip, .striped = self.striped, .hovered = self.hovered, .selected = self.selected,
		.overline = self.overline, .is_table_cell = true,
		.table_cell = {
			.row = self.position, .first_col = col_index == 0, .last_col = col_index + 1 == self.columns.len,
			.separator_left = column ? column.separator_left : (ColumnSeparator){},
		},
		.sizing_pass = auto_size_this_frame || self.layout.sizing_pass,
	};
	Response response;
	ulong salt = egui::mix64((ulong)self.row_index) ^ (ulong)col_index;
	Rect used_rect = self.layout.add(flags, cell_size::absolute(width), cell_size::absolute(self.height), salt,
		add_cell_contents, user, &response);
	if (col_index < self.max_used_widths.len)
	{
		self.max_used_widths[col_index] = math::max(self.max_used_widths[col_index], used_rect.width());
	}
	*self.response_ = *self.has_response ? self.response_.union_(response) : response;
	*self.has_response = true;
	return { used_rect, response };
}

<* Set the selection highlight state for cells added after a call to this function. Rust: `TableRow::set_selected`. *>
fn void TableRow.set_selected(&self, bool selected) => self.selected = selected;
<* Set the hovered highlight state for cells added after a call to this function. Rust: `TableRow::set_hovered`. *>
fn void TableRow.set_hovered(&self, bool hovered) => self.hovered = hovered;
<*
 Set the overline state for this row. The overline is a line above the row,
 usable for e.g. visually grouping rows. Rust: `TableRow::set_overline`.
*>
fn void TableRow.set_overline(&self, bool overline) => self.overline = overline;
<*
 Returns a union of the `Response`s of the cells added to the row up to this point.
 Rust: `TableRow::response`.

 You need to add at least one cell to the row before calling this function.

 @require *self.has_response : "Should only be called after `col`"
*>
fn Response TableRow.response(&self) => *self.response_;
<* Returns the index of the row (header: 0). Rust: `TableRow::index`. *>
fn sz TableRow.index(&self) => self.row_index;
<* Returns the index of the column. Incremented after a column is added (by `col`). Rust: `TableRow::col_index`. *>
fn sz TableRow.col_index(&self) => self.col_index_;

// ---------------------------------------------------------------------------

<* Constructors of `Column` (Rust: `Column::...`). *>
module egui_extras::column;
import egui_extras, emath;

fn Column new(InitialColumnSize kind, float points) @private
	=> { .initial_width = kind, .initial_points = points, .width_range = { 0.0f, float::inf } };

<*
 Automatically sized based on content. Rust: `Column::auto`.

 If you have many thousands of rows and are therefore using `TableBody.rows` or
 `TableBody.heterogeneous_rows`, then the automatic size will only be based on the currently
 visible rows.
*>
fn Column auto() => auto_with_initial_suggestion(100.0f);
<*
 Automatically sized. Rust: `Column::auto_with_initial_suggestion`.

 The given fallback is a loose suggestion, that may be used to wrap cell contents, if they
 contain a wrapping layout. In most cases though, the given value is ignored.
*>
fn Column auto_with_initial_suggestion(float suggested_width) => new(AUTOMATIC, suggested_width);
<* With this initial width. Rust: `Column::initial`. *>
fn Column initial(float width) => new(ABSOLUTE, width);
<* Always this exact width, never shrink or grow (clips). Rust: `Column::exact`. *>
fn Column exact(float width) => new(ABSOLUTE, width).range({ width, width }).clip(true);
<*
 Take all the space remaining after the other columns have been sized. Rust: `Column::remainder`.

 If you have multiple remainder columns they all share the remaining space equally.
*>
fn Column remainder() => new(REMAINDER, 0.0f);

<* Constructors of `TableBuilder` (Rust: `TableBuilder::...`). *>
module egui_extras::table_builder;
import egui_extras, egui;

<* A builder for a table in the free space of `ui`. Rust: `TableBuilder::new`. *>
fn TableBuilder new(Ui* ui)
{
	TableBuilder b = {
		.ui = ui, .id_salt_ = "__table_state", .cell_layout_ = *ui.layout(), .sense_ = egui::SENSE_HOVER,
		.edge_margin_ = { true, true },
		.scroll_options = {
			.vscroll = true, .drag_to_scroll = ON_TOUCH, .min_scrolled_height = 200.0f,
			.max_scroll_height = float::inf, .auto_shrink = { true, true },
			.scroll_bar_visibility = VISIBLE_WHEN_NEEDED, .animated = true,
		},
	};
	b.columns_.init(ui.ctx.frame_allocator());
	return b;
}
