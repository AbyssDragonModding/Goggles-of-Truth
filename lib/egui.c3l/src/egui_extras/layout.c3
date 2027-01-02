<*
 The layout engine shared by `Strip` and `Table` (egui_extras/src/layout.rs).
 Tables are styled by `Visuals.table` (`egui::TableStyle`) of their `Ui`, like in Rust.
*>
module egui_extras;
import egui, emath, ecolor, epaint, std::math @norecurse;

// ---------------------------------------------------------------------------
// TableStyle

// The struct is `egui::TableStyle` (style.c3): tables read `ui.visuals().table`.

// Float views of a Margin (its fields may be integers).
fn Vec2 margin_sum(Margin m) @private => { (float)m.left + (float)m.right, (float)m.top + (float)m.bottom };
fn Rect margin_shrink(Margin m, Rect r) @private
	=> { { r.min.x + (float)m.left, r.min.y + (float)m.top }, { r.max.x - (float)m.right, r.max.y - (float)m.bottom } };
fn Rect margin_expand(Margin m, Rect r) @private
	=> { { r.min.x - (float)m.left, r.min.y - (float)m.top }, { r.max.x + (float)m.right, r.max.y + (float)m.bottom } };

// ---------------------------------------------------------------------------
// Cell geometry

<* The size of a cell along one axis. Rust: `layout::CellSize`. *>
struct CellSize
{
	bool remainder;  // take all available space (Rust: `CellSize::Remainder`)
	float points;    // else: absolute size (Rust: `CellSize::Absolute(points)`)
}

<*
 In which direction cells follow each other. Rust: `layout::CellDirection`.

 Cells are positioned in two dimensions, cells go in one direction and form lines.

 In a strip there's only one line which goes in the direction of the strip: in a horizontal
 strip, a `StripLayout` with `HORIZONTAL` direction is used, and its cells go from left to right.

 In a table there's a `StripLayout` for each table row with a `HORIZONTAL` direction.
 Its cells go from left to right. And the lines go from top to bottom.
*>
enum CellDirection : char
{
	HORIZONTAL, // cells go from left to right
	VERTICAL,   // cells go from top to bottom
}

<* Where a row is in a `Table`. Rust: `layout::TableRowPosition`. *>
struct TableRowPosition
{
	bool header; // is this the header row
	bool top;    // the top row of the table (the header, or the first body row without one)
	bool bottom; // the last row of the body, if known
}

<* The kind of gap before a table column. Rust: the variants of `layout::ColumnSeparator`. *>
enum ColumnSeparatorKind : char
{
	NONE,   // no gap
	FIXED,  // painted for each cell, using the column stroke color
	RESIZE, // painted once for the full table height, with interaction feedback
}

<* The gap before a table column, in points. Rust: `layout::ColumnSeparator`. *>
struct ColumnSeparator
{
	ColumnSeparatorKind kind;
	float width_;  // see `width()`
}

<* The width of the gap. Rust: `ColumnSeparator::width`. *>
fn float ColumnSeparator.width(self) => self.kind == NONE ? 0.0f : self.width_;

<* Where a cell is in a `Table`. Rust: `layout::TableCellPosition`. *>
struct TableCellPosition
{
	TableRowPosition row;
	bool first_col;
	bool last_col;
	ColumnSeparator separator_left;  // separator between this cell and the previous one
}

<* Flags used by `StripLayout.add`. Rust: `layout::StripLayoutFlags`. *>
struct StripLayoutFlags
{
	bool clip;
	bool striped;
	bool hovered;
	bool selected;
	bool overline;
	bool is_table_cell;  // is `table_cell` set (styled with the `TableStyle`)
	TableCellPosition table_cell;
	bool sizing_pass;    // measure the size of this cell accurately (invisible)
	bool has_text_color; // C3 styling framework: the cell's text color (`table_row` / `table_header` `color`)
	Color32 text_color;
}

<*
 Positions cells in a `CellDirection` and starts a new line on `end_line`.
 Rust: `egui_extras::StripLayout`.
*>
struct StripLayout
{
	Ui* ui;                  // the Ui the cells are added to
	CellDirection direction;
	Rect rect;               // available rect when the layout was created
	Pos2 cursor;             // where the next cell goes
	Pos2 max;                // max used position
	Layout cell_layout;
	Sense sense;
	<*
	 Space between cells.

	 `Spacing.item_spacing` in a `Strip`. Zero in a `Table`, where the gaps between the cells are
	 as wide as the lines in them: see `TableCellPosition.separator_left` and `add_row_line`.
	*>
	Vec2 spacing;
	<* Space between the inner and the outer rect of each cell. Only used in tables. *>
	Margin cell_margin;
	<* The margins of the edge cells that stick out of the table. Nothing is painted there. Only used in tables. *>
	Margin outside;
	TableStyle* table_style; // the style of the table (null in strips)
	bool sizing_pass;        // C3: the Ui is in a sizing pass (Rust: `ui.is_sizing_pass()`)
}

<*
 The outer rect of the next cell: `cell_margin` around the given inner size (see `TableBuilder`).
 Rounded to the ui grid. (internal)
*>
fn Rect StripLayout.outer_rect(&self, CellSize width, CellSize height)
{
	Vec2 margin = margin_sum(self.cell_margin);
	Rect r = {
		self.cursor,
		{ width.remainder ? self.rect.right() : self.cursor.x + width.points + margin.x,
		  height.remainder ? self.rect.bottom() : self.cursor.y + height.points + margin.y }
	};
	return r.round_ui();
}

<* Internal. *>
fn void StripLayout.set_pos(&self, Rect rect)
{
	self.max.x = math::max(self.max.x, rect.right());
	self.max.y = math::max(self.max.y, rect.bottom());
	switch (self.direction)
	{
		case HORIZONTAL: self.cursor.x = rect.right() + self.spacing.x;
		case VERTICAL: self.cursor.y = rect.bottom() + self.spacing.y;
	}
}

<* Skip a cell. Rust: `StripLayout::empty`. *>
fn void StripLayout.empty(&self, CellSize width, CellSize height) => self.set_pos(self.outer_rect(width, height));

<*
 Add a cell: the innermost part of `Table` and `Strip`. `width` and `height` are inner sizes.
 Returns the used inner rect and writes the `Response` of the whole cell to `response_out`.
 Rust: `StripLayout::add`.
*>
fn Rect StripLayout.add(&self, StripLayoutFlags flags, CellSize width, CellSize height, ulong child_ui_id_salt,
	UiFn add_cell_contents, void* user, Response* response_out = null)
{
	ColumnSeparator separator = flags.is_table_cell ? flags.table_cell.separator_left : (ColumnSeparator){};
	float gap_left = separator.width();
	self.cursor.x += gap_left;
	Rect outer_rect = self.outer_rect(width, height);
	Visuals* visuals = &self.ui.style.visuals;

	// Make sure we don't have a gap in the stripe/frame/selection background:
	Rect fill_rect = outer_rect.expand2(self.spacing * 0.5f).round_ui();
	fill_rect.min.x -= gap_left;

	TableStyle* ts = self.table_style ? self.table_style : &visuals.table;

	CornerRadius corner_radius;
	Color32 column_color;
	// Styling framework (null without a stylesheet): `table_header` / `table_row` replace the cell fills.
	StyleProps* cell_props = null;
	WidgetKind cell_kind = TABLE_ROW;
	ClassName[] cell_classes = flags.striped ? (ClassName[]){ "striped" } : (ClassName[]){};
	StyleStates cell_states = { .hovered = flags.hovered && self.sense.interactive(), .selected = flags.selected };
	if (flags.is_table_cell && self.table_style && !flags.sizing_pass)
	{
		if (flags.table_cell.row.header) cell_kind = TABLE_HEADER;
		cell_props = self.ui.style_props(cell_kind, cell_classes, cell_states);
	}
	bool styled_bg = cell_props && cell_props.has(BACKGROUND);
	if (cell_props && cell_props.has(COLOR))
	{
		flags.has_text_color = true;
		flags.text_color = cell_props.color;
	}
	if (flags.is_table_cell && self.table_style)
	{
		TableCellPosition cell = flags.table_cell;
		// With `edge_margin` off, the outer margins of the edge cells stick out: don't paint those.
		if (cell.first_col) fill_rect.min.x += (float)self.outside.left;
		if (cell.last_col) fill_rect.max.x -= (float)self.outside.right;
		if (cell.row.top) fill_rect.min.y += (float)self.outside.top;
		if (cell.row.bottom) fill_rect.max.y -= (float)self.outside.bottom;

		// Round the corners of the table, inside the outline:
		CornerRadius r = ts.corner_radius;
		if (cell.row.top && cell.first_col) corner_radius.nw = r.nw;
		if (cell.row.top && cell.last_col) corner_radius.ne = r.ne;
		if (cell.row.bottom && cell.first_col) corner_radius.sw = r.sw;
		if (cell.row.bottom && cell.last_col) corner_radius.se = r.se;
		if (cell.row.header && !styled_bg) self.ui.painter.rect_filled(fill_rect, corner_radius, ts.header_fill);
		column_color = ts.column_stroke.color;
	}

	if (styled_bg)
	{
		WidgetVisuals wv = { .corner_radius = corner_radius, .fg_stroke = { 1.0f, visuals.text_color() } };
		WidgetLook* look = self.ui.style_look(cell_kind, self.ui.id.with_int(child_ui_id_salt).with("cell"), &wv, cell_classes, cell_states);
		self.ui.paint_look(look, fill_rect);
	}
	else
	{
		if (flags.striped) self.ui.painter.rect_filled(fill_rect, corner_radius, visuals.table_stripe_fill());
		if (flags.selected)
		{
			self.ui.painter.rect_filled(fill_rect, corner_radius, visuals.table_selected_row_fill());
		}
		else if (flags.hovered && self.sense.interactive())
		{
			self.ui.painter.rect_filled(fill_rect, corner_radius, visuals.table_hovered_row_fill());
		}
	}

	Stroke stroke = { gap_left, column_color };
	if (separator.kind == FIXED && !stroke.is_empty())
	{
		float x = fill_rect.left() + 0.5f * gap_left;
		self.ui.painter.vline(x, fill_rect.y_range(), stroke);
	}
	if (flags.overline)
	{
		self.ui.painter.hline(fill_rect.x_range(), outer_rect.top(), visuals.widgets.noninteractive.bg_stroke);
	}

	Rect inner_rect = margin_shrink(self.cell_margin, outer_rect);
	Response response;
	Ui child = self.cell(flags, outer_rect, inner_rect, child_ui_id_salt, add_cell_contents, user, &response);

	Rect used_inner_rect = child.min_rect();
	Rect used_outer_rect = margin_expand(self.cell_margin, used_inner_rect);

	// Make sure we catch clicks etc on the _whole_ cell, including its margin:
	child.expand_to_include_rect(outer_rect);

	Rect allocation_rect;
	if (self.sizing_pass)
	{
		// Clipped content must not increase the parent's measured minimum size.
		allocation_rect = flags.clip ? used_outer_rect.intersect(outer_rect) : used_outer_rect;
	}
	else
	{
		allocation_rect = flags.clip ? outer_rect : outer_rect.union_(used_outer_rect);
	}
	self.set_pos(allocation_rect);
	self.ui.advance_cursor_after_rect(allocation_rect);

	response.rect = child.min_rect();
	if (response_out) *response_out = response;
	return used_inner_rect;
}

<*
 Add a gap as high as the given line below the last row of a `Table`, and paint the line in it,
 as wide as the rows above it. Call this between two rows.
 Rust: `StripLayout::add_row_line`.
*>
fn void StripLayout.add_row_line(&self, Stroke stroke)
{
	if (!stroke.is_empty())
	{
		Rangef x_range = { self.rect.left() + (float)self.outside.left, self.max.x - (float)self.outside.right };
		float y = self.cursor.y + 0.5f * stroke.width;
		self.ui.painter.hline(x_range, y, stroke);
	}
	self.cursor.y += stroke.width;
	self.max.y = math::max(self.max.y, self.cursor.y);
}

<* Start a new line; only needed for layouts with multiple lines, like `Table`. Rust: `StripLayout::end_line`. *>
fn void StripLayout.end_line(&self)
{
	switch (self.direction)
	{
		case HORIZONTAL:
			self.cursor.y = self.max.y + self.spacing.y;
			self.cursor.x = self.rect.left();
		case VERTICAL:
			self.cursor.x = self.max.x + self.spacing.x;
			self.cursor.y = self.rect.top();
	}
}

<* Skip a lot of space (without using a widget id). Rust: `StripLayout::skip_space`. *>
fn void StripLayout.skip_space(&self, Vec2 delta)
{
	Pos2 before = self.cursor;
	self.cursor += delta;
	self.ui.expand_to_include_rect(rect::from_two_pos(before, self.cursor));
}

<*
 The child Ui of a cell: at `inner_rect`, clipped to `outer_rect` if `flags.clip` (see
 `TableBuilder`). Returns the Ui to which the contents were added. (internal)
*>
fn Ui StripLayout.cell(&self, StripLayoutFlags flags, Rect outer_rect, Rect inner_rect, ulong child_ui_id_salt,
	UiFn add_cell_contents, void* user, Response* response)
{
	Ui* ui = self.ui;
	ulong saved_auto_id = ui.next_auto_id_salt;
	Ui child = ui.new_child_at(inner_rect, self.cell_layout, "cell");
	ui.next_auto_id_salt = saved_auto_id;  // like Rust: a cell does not use up an id of the parent
	child.id = ui.id.with_int(child_ui_id_salt);
	child.next_auto_id_salt = (ulong)child.id.with("auto");

	// Rust: `UiBuilder::sense`: the whole cell senses, below the contents.
	*response = ui.interact(outer_rect, child.id, self.sense);

	if (flags.sizing_pass)
	{
		// Rust: `UiBuilder::sizing_pass` (invisible and disabled).
		child.disable();
		child.set_opacity(0.0f);
	}
	if (flags.clip) child.painter.clip_rect = child.painter.clip_rect.intersect(outer_rect);
	if (flags.selected)
	{
		child.style.visuals.has_override_text_color = true;
		child.style.visuals.override_text_color = child.style.visuals.selection.stroke.color;
	}
	if (flags.has_text_color)
	{
		child.style.visuals.has_override_text_color = true;
		child.style.visuals.override_text_color = flags.text_color;
	}
	add_cell_contents(&child, user);
	ui.close_menu_requested |= child.close_menu_requested;
	return child;
}

<* Allocate the used rect in the Ui so that the scroll area knows about our size. Rust: `StripLayout::allocate_rect`. *>
fn Response StripLayout.allocate_rect(&self)
{
	Rect r = self.rect;
	r.set_right(self.max.x);
	r.set_bottom(self.max.y);
	return self.ui.allocate_rect(r, egui::SENSE_HOVER);
}

<* Constructors of `StripLayout` (Rust: `StripLayout::...`). *>
module egui_extras::strip_layout;
import egui_extras, egui, emath, epaint;

<* A layout in the free space of `ui`. Rust: `StripLayout::new`. *>
fn StripLayout new(Ui* ui, CellDirection direction, Layout cell_layout, Sense sense)
{
	Rect r = ui.available_rect_before_wrap();
	return {
		.ui = ui, .direction = direction, .rect = r, .cursor = r.min, .max = r.min,
		.cell_layout = cell_layout, .sense = sense, .spacing = ui.style.spacing.item_spacing,
	};
}

<*
 The rows of a `Table`: the cell margin of `style` is added around each cell, there is no spacing.
 `outside` is the part of the margins of the edge cells that sticks out of the table.
 Rust: `StripLayout::new_table_row`.
*>
fn StripLayout new_table_row(Ui* ui, Layout cell_layout, Sense sense, Margin outside, TableStyle* style)
{
	StripLayout l = new(ui, HORIZONTAL, cell_layout, sense);
	l.spacing = { 0, 0 };
	l.cell_margin = style.cell_margin;
	l.outside = outside;
	l.table_style = style;
	return l;
}

<* Constructors of `TableRowPosition` (Rust: `TableRowPosition::...`). *>
module egui_extras::table_row_position;
import egui_extras;

<*
 A row of the body; `body_row_index` counts all rows of the body, also those added by earlier calls.
 Rust: `TableRowPosition::body`.
*>
fn TableRowPosition body(bool has_header, sz body_row_index, bool bottom)
	=> { .header = false, .top = !has_header && body_row_index == 0, .bottom = bottom };

<* Constructors of `CellSize` (Rust: `CellSize::...`). *>
module egui_extras::cell_size;
import egui_extras;

<* Rust: `CellSize::Absolute(points)`. *>
fn CellSize absolute(float points) => { false, points };
<* Rust: `CellSize::Remainder`. *>
fn CellSize remainder() => { true, 0 };

<* Constructors of `ColumnSeparator` (Rust: `ColumnSeparator::...`). *>
module egui_extras::column_separator;
import egui_extras;

<* Rust: `ColumnSeparator::None`. *>
const ColumnSeparator NONE = { NONE, 0 };
<* Rust: `ColumnSeparator::Fixed(width)`. *>
fn ColumnSeparator fixed(float width) => { FIXED, width };
<* Rust: `ColumnSeparator::Resize(width)`. *>
fn ColumnSeparator resize(float width) => { RESIZE, width };

