<*
 Plot memory (egui_plot/src/memory.rs), the legend (overlays/legend.rs) and the coordinates overlay
 (overlays/coordinates.rs).

 Overlays are widgets that can be added to a plot at some fixed screen coordinates.
*>
module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// PlotMemory

<* Maximum number of axes per direction whose thickness is remembered. *>
const usz MAX_AXES = 8;

<* No plot memory stored under the id. *>
excuse NO_PLOT_MEMORY;

<*
 Information about the plot that has to persist between frames. Rust: `PlotMemory`. Stored in the egui memory
 (`ctx.memory().data`) under the plot id; `Option` fields use `item_id::NONE` or a `has_` flag.
*>
struct PlotMemory
{
	<*
	 Indicates if the plot uses automatic bounds (per axis). This is set to false whenever the user modifies the
	 bounds, for example by moving or zooming.
	*>
	Vec2b auto_bounds;
	<* Hovered legend item if any (`item_id::NONE`: none). *>
	ItemId hovered_legend_item;
	<* Which items _not_ to show? *>
	ItemIdSet hidden_items;
	<* The transform from last frame (read with `transform()`). *>
	PlotTransform transform_;
	bool has_last_click_pos_for_zoom;  // is a box zoom in progress
	<* Remembers the first click position when performing a boxed zoom. *>
	Pos2 last_click_pos_for_zoom;
	<*
	 The thickness of each of the x-axes the previous frame. Used in the next frame to make the axes thicker in
	 order to fit the labels, if necessary.
	*>
	float[MAX_AXES] x_axis_thickness;
	<* The thickness of each of the y-axes the previous frame, like `x_axis_thickness`. *>
	float[MAX_AXES] y_axis_thickness;
	bool[egui::NUM_POINTER_BUTTONS] button_drag;  // emulated drags of non-primary buttons that started on the plot
}

<* The last frame's transform. Rust: `PlotMemory::transform`. *>
fn PlotTransform PlotMemory.transform(&self) => self.transform_;
<* Replace the transform. Rust: `PlotMemory::set_transform`. *>
fn void PlotMemory.set_transform(&self, PlotTransform t) => self.transform_ = t;
<* The last frame's bounds. Rust: `PlotMemory::bounds`. *>
fn PlotBounds PlotMemory.bounds(&self) => self.transform_.bounds_;
<* Replace the bounds. Rust: `PlotMemory::set_bounds`. *>
fn void PlotMemory.set_bounds(&self, PlotBounds bounds) => self.transform_.bounds_ = bounds;
<* Store the memory of plot `id`. Rust: `PlotMemory::store`. *>
fn void PlotMemory.store(self, Context* ctx, Id id) => *ctx.memory().data.get_or_default(id, PlotMemory) = self;

<* Constructors of `PlotMemory` (Rust: `PlotMemory::...`). *>
module egui_plot::plot_memory;
import egui_plot, egui;

<*
 The memory of plot `id`. Rust: `PlotMemory::load`.
 @return? egui_plot::NO_PLOT_MEMORY
*>
fn PlotMemory? load(Context* ctx, Id id)
{
	PlotMemory* m = ctx.memory().data.get(id, PlotMemory);
	if (!m) return egui_plot::NO_PLOT_MEMORY~;
	return *m;
}

module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// Legend

<* How to handle entries of the same name (group) but different colors. Rust: `ColorConflictHandling`. *>
enum ColorConflictHandling : char
{
	PICK_FIRST,    // the color of the first item
	PICK_LAST,     // the color of the last item
	REMOVE_COLOR,  // no color
}

<* How legend entries are grouped. Rust: `LegendGrouping`. *>
enum LegendGrouping : char
{
	BY_NAME,  // items with the same name share an entry (the default)
	BY_ID,    // each item gets its own entry, keyed by its `ItemId`
}

<* The configuration of a plot legend. Rust: `Legend`. *>
struct Legend
{
	TextStyle text_style_;  // text style of the entries (default BODY)
	float background_alpha_;  // opacity of the background (default 0.75)
	Corner position_;  // where the legend goes (default RIGHT_TOP)
	String title_;  // optional title ("" = none)
	bool follow_insertion_order_;  // keep insertion order instead of sorting by name
	LegendGrouping grouping_;  // how entries are grouped
	ColorConflictHandling color_conflict_handling_;  // default REMOVE_COLOR
	bool has_hidden_items;  // are `hidden_items_` set (override the plot memory)
	ItemIdSet hidden_items_;
}

<* Which text style to use for the legend. Default: `BODY`. Rust: `Legend::text_style`. *>
fn Legend Legend.text_style(self, TextStyle style) { self.text_style_ = style; return self; }
<* The alpha of the legend background. Default: 0.75. Rust: `Legend::background_alpha`. *>
fn Legend Legend.background_alpha(self, float alpha) { self.background_alpha_ = alpha; return self; }
<* In which corner to place the legend. Default: `RIGHT_TOP`. Rust: `Legend::position`. *>
fn Legend Legend.position(self, Corner corner) { self.position_ = corner; return self; }
<* Set the title of the legend, above (or below, for bottom corners) the entries. Default: none. Rust: `Legend::title`. *>
fn Legend Legend.title(self, String title) { self.title_ = title; return self; }
<*
 Specifies hidden items in the legend configuration to override the existing ones (the plot memory, each
 frame). This allows the legend traces' visibility to be controlled from the application code.
 Rust: `Legend::hidden_items`.
*>
fn Legend Legend.hidden_items(self, ItemId[] hidden_items)
{
	self.has_hidden_items = true;
	self.hidden_items_.clear();
	foreach (id : hidden_items) self.hidden_items_.insert(id);
	return self;
}
<*
 Specifies if the legend item order should be the inserted order. Default: false. If true, the order of the
 legend items will be the same as the order as they were added; by default it is sorted alphabetically.
 Rust: `Legend::follow_insertion_order`.
*>
fn Legend Legend.follow_insertion_order(self, bool follow) { self.follow_insertion_order_ = follow; return self; }
<* Specifies how to handle conflicting colors for an item. Rust: `Legend::color_conflict_handling`. *>
fn Legend Legend.color_conflict_handling(self, ColorConflictHandling handling) { self.color_conflict_handling_ = handling; return self; }
<*
 Specifies how legend entries are grouped. Default: `BY_NAME`.

 With `BY_NAME`, items sharing the same name are merged into a single legend entry. With `BY_ID`, each item
 gets its own entry keyed by its `ItemId`. Rust: `Legend::grouping`.
*>
fn Legend Legend.grouping(self, LegendGrouping grouping) { self.grouping_ = grouping; return self; }

<* One entry of the legend. Rust: `LegendEntry` (private). *>
struct LegendEntry @private
{
	ItemId id;
	ItemId key;  // dedup key
	String name;
	Color32 color;
	bool checked;
	bool hovered;
}

<* Draw the entry: a check circle and the name. Rust: `LegendEntry::ui`. *>
fn Response LegendEntry.ui(&self, Ui* ui, TextStyle text_style)
{
	FontId font_id = ui.style.text_style_font(text_style);
	Galley* galley = ui.painter.layout_no_wrap(self.name, font_id, ui.style.visuals.text_color());
	float icon_size = galley.size().y;
	float icon_spacing = icon_size / 5.0f;
	Vec2 desired_size = (Vec2){ icon_size + icon_spacing, 0.0f } + galley.size();
	Rect rect;
	Response response = ui.allocate_exact_size(desired_size, egui::SENSE_CLICK, &rect);
	WidgetVisuals visuals = ui.style.interact(&response);
	bool label_on_the_left = ui.layout().horizontal_align() == MAX;
	float icon_x = label_on_the_left ? rect.right() - icon_size / 2.0f : rect.left() + icon_size / 2.0f;
	Pos2 icon_center = { icon_x, rect.center().y };
	ui.painter.add(shape::circle_filled(icon_center, icon_size * 0.35f, visuals.bg_fill));
	ui.painter.add(shape::circle_stroke(icon_center, icon_size * 0.35f, visuals.bg_stroke));
	if (self.checked)
	{
		Color32 fill = self.color.same_as(color32::TRANSPARENT) ? ui.style.visuals.widgets.noninteractive.fg_stroke.color : self.color;
		ui.painter.add(shape::circle_filled(icon_center, icon_size * 0.25f, fill));
	}
	float text_x = label_on_the_left ? rect.right() - icon_size - icon_spacing - galley.size().x : rect.left() + icon_size + icon_spacing;
	ui.painter.galley_with_override_text_color({ text_x, rect.center().y - 0.5f * galley.size().y }, galley, visuals.text_color());
	return response;
}

<* Byte-wise string order. *>
fn int string_cmp(String a, String b) @private
{
	sz n = math::min(a.len, b.len);
	for (sz i = 0; i < n; i++)
	{
		if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
	}
	return a.len < b.len ? -1 : (a.len > b.len ? 1 : 0);
}

<* No legend: no item has a name. *>
excuse NO_LEGEND_ENTRIES;

<* The legend of a plot, built each frame. Rust: `LegendWidget`. *>
struct LegendWidget
{
	Rect rect;  // the plot area
	LegendEntry[] entries;  // in the frame allocator
	Legend config;  // the configuration
}

<* The ids of the unchecked entries. Rust: `LegendWidget::hidden_items`. *>
fn ItemIdSet LegendWidget.hidden_items(&self)
{
	ItemIdSet set;
	foreach (&e : self.entries) if (!e.checked) set.insert(e.id);
	return set;
}
<* The id of the hovered entry, or `item_id::NONE`. Rust: `LegendWidget::hovered_item`. *>
fn ItemId LegendWidget.hovered_item(&self)
{
	foreach (&e : self.entries) if (e.hovered) return e.id;
	return item_id::NONE;
}

<* State of the legend frame contents. *>
struct LegendUiState @private
{
	LegendWidget* widget;
	egui::Direction main_dir;
	Response response;
	bool has_response;
}

<* Show the legend in the plot area. Rust: `impl Widget for &mut LegendWidget`. *>
fn Response LegendWidget.ui(&self, Ui* ui)
{
	Corner pos = self.config.position_;
	egui::Direction main_dir = pos == LEFT_TOP || pos == RIGHT_TOP ? egui::Direction.TOP_DOWN : egui::Direction.BOTTOM_UP;
	Align cross_align = pos == LEFT_TOP || pos == LEFT_BOTTOM ? Align.MIN : Align.MAX;
	Layout layout = layout::from_main_dir_and_cross_align(main_dir, cross_align);
	Rect legend_rect = self.rect.shrink(4.0f);
	Ui legend_ui = ui.new_child_at(legend_rect, layout, "legend");
	LegendUiState state = { .widget = self, .main_dir = main_dir };
	Frame background_frame = frame::new()
		.inner_margin(margin::symmetric(8, 4))
		.corner_radius(ui.style.visuals.window_corner_radius)
		.fill(ui.style.visuals.extreme_bg_color)
		.stroke(ui.style.visuals.window_stroke)
		.multiply_with_opacity(self.config.background_alpha_);
	background_frame.show(&legend_ui, fn (Ui* ui, void* user) {
		LegendUiState* st = user;
		LegendWidget* w = st.widget;
		if (st.main_dir == TOP_DOWN && w.config.title_.len > 0) ui.heading(w.config.title_);
		ItemId focus_on_item = item_id::NONE;
		foreach (&entry : w.entries)
		{
			Response response = entry.ui(ui, w.config.text_style_);
			// Rust: handle_interaction_on_legend_item
			if (response.clicked_by(PRIMARY)) entry.checked = !entry.checked;
			entry.hovered = response.hovered();
			if (response.clicked() && ui.ctx.input().modifiers.alt) focus_on_item = entry.id;
			st.response = st.has_response ? st.response.union_(response) : response;
			st.has_response = true;
		}
		if (st.main_dir == BOTTOM_UP && w.config.title_.len > 0) ui.heading(w.config.title_);
		if (focus_on_item != item_id::NONE)
		{
			// Rust: handle_focus_on_legend_item
			bool only_visible = true;
			foreach (&e : w.entries) if (e.checked && e.id != focus_on_item) only_visible = false;
			foreach (&e : w.entries) e.checked = only_visible || e.id == focus_on_item;
		}
	}, &state);
	return state.response;
}

<*
 A legend for the named `items`, or a fault if none has a name. Entries live in `tmem`.
 Rust: `LegendWidget::try_new` (crate-private).
 @return? NO_LEGEND_ENTRIES
*>
fn LegendWidget? legend_widget_try_new(Rect rect, Legend config, PlotItem[] items, ItemIdSet* hidden_items) @private
{
	ItemIdSet* hidden = config.has_hidden_items ? &config.hidden_items_ : hidden_items;
	List{LegendEntry} entries;
	entries.init(tmem);
	foreach (item : items)
	{
		String name = item.name();
		if (name.len == 0) continue;
		ItemId key = config.grouping_ == BY_NAME ? item_id::new(name) : item.id();
		LegendEntry* existing = null;
		foreach (&e : entries.array_view())
		{
			if (e.key == key)
			{
				existing = e;
				break;
			}
		}
		Color32 color = item.color();
		if (existing)
		{
			if (!existing.color.same_as(color))
			{
				switch (config.color_conflict_handling_)
				{
					case PICK_FIRST: break;
					case PICK_LAST: existing.color = color;
					case REMOVE_COLOR: existing.color = color32::TRANSPARENT;
				}
			}
			continue;
		}
		entries.push({ .id = item.id(), .key = key, .name = name, .color = color, .checked = !hidden.contains(item.id()) });
	}
	if (entries.len() == 0) return NO_LEGEND_ENTRIES~;
	LegendEntry[] s = entries.array_view();
	if (!config.follow_insertion_order_)
	{
		// Stable insertion sort by name.
		for (usz i = 1; i < s.len; i++)
		{
			LegendEntry e = s[i];
			usz j = i;
			while (j > 0 && string_cmp(s[j - 1].name, e.name) > 0)
			{
				s[j] = s[j - 1];
				j--;
			}
			s[j] = e;
		}
	}
	return { rect, s, config };
}

<* Constructors of `Legend` (Rust: `Legend::...`). *>
module egui_plot::legend;
import egui_plot, egui;

<* BODY text, alpha 0.75, top right, sorted by name, grouped by name, conflicting colors removed. Rust: `Legend::default`. *>
fn Legend default_() => {
	.text_style_ = BODY, .background_alpha_ = 0.75f, .position_ = RIGHT_TOP, .grouping_ = BY_NAME,
	.color_conflict_handling_ = REMOVE_COLOR,
};

module egui_plot;
import egui, emath, ecolor, epaint, std::math @norecurse, std::collections::list;

// ---------------------------------------------------------------------------
// Coordinates

<* Formats the pointer coordinate (return a `tmem` string). Rust: `CoordinatesFormatterFn`. *>
alias CoordinatesFormatterFn = fn String(PlotPoint* value, PlotBounds* bounds, void* user);

<*
 Specifies the coordinates formatting when passed to `Plot.coordinates_formatter`, which shows the plot
 coordinates under the pointer in a corner of the plot. Rust: `CoordinatesFormatter`.
*>
struct CoordinatesFormatter
{
	CoordinatesFormatterFn function;  // custom formatter (null: `x: ..\ny: ..` with `decimals`)
	void* user;  // passed to `function`
	usz decimals;  // decimals of the default format
}

<*
 Format a coordinate, allocated with `allocator` (a custom function's `tmem` result is copied).
 Rust: `CoordinatesFormatter::format` (crate-private).
*>
fn String CoordinatesFormatter.format(&self, PlotPoint value, PlotBounds bounds, Allocator allocator = tmem)
{
	if (self.function) return self.function(&value, &bounds, self.user).copy(allocator);
	return string::format(allocator, "x: %.*f\ny: %.*f", (int)self.decimals, value.x, (int)self.decimals, value.y);
}

<* Constructors of `CoordinatesFormatter` (Rust: `CoordinatesFormatter::...`). *>
module egui_plot::coordinates_formatter;
import egui_plot;

<* Create a new formatter based on the pointer coordinate and the plot bounds. Rust: `CoordinatesFormatter::new`. *>
fn CoordinatesFormatter new(CoordinatesFormatterFn function, void* user = null) => { function, user, 0 };
<* Show a fixed number of decimal places: `x: ..\ny: ..`. Rust: `CoordinatesFormatter::with_decimals`. *>
fn CoordinatesFormatter with_decimals(usz num_decimals) => { null, null, num_decimals };
<* Three decimals. Rust: `CoordinatesFormatter::default`. *>
fn CoordinatesFormatter default_() => with_decimals(3);
