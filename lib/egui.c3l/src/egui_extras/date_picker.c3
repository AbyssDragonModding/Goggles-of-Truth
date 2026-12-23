<*
 A date picker (egui_extras/src/datepicker): a button showing the date which opens a
 calendar popup with month/year combo boxes, arrow buttons, a day grid and Cancel/Save.

   Date date = date::new(2023, 9, 26);
   ui.add(&&egui_extras::date_picker_button::new(&date));   // Rust: DatePickerButton::new(&mut date)

 Rust uses chrono's `NaiveDate`; here it is the small `Date` struct below.
*>
module egui_extras;
import egui, emath, ecolor, epaint, std::math @norecurse, std::time;

// ---------------------------------------------------------------------------
// Date

<* A calendar date (proleptic Gregorian), the stand-in for chrono's `NaiveDate`. *>
struct Date
{
	int year;  // calendar year
	int month;   // 1..=12
	int day;     // 1..=days_in_month
}


<* True for leap years of the Gregorian calendar. *>
fn bool is_leap_year(int year) => (year % 4 == 0 && year % 100 != 0) || year % 400 == 0;

<* Number of days in `month` (1..=12) of `year`. *>
fn int days_in_month(int year, int month)
{
	switch (month)
	{
		case 2: return is_leap_year(year) ? 29 : 28;
		case 4:
		case 6:
		case 9:
		case 11: return 30;
		default: return 31;
	}
}

<* Days since 1970-01-01 (negative before). *>
fn long Date.to_days(&self)
{
	long y = (long)self.year - (self.month <= 2 ? 1 : 0);
	long era = (y >= 0 ? y : y - 399) / 400;
	long yoe = y - era * 400;
	long mp = ((long)self.month + 9) % 12;
	long doy = (153 * mp + 2) / 5 + self.day - 1;
	long doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
	return era * 146097 + doe - 719468;
}


<* Day of the week, 0 = Monday .. 6 = Sunday (chrono's `num_days_from_monday`). *>
fn int Date.weekday(&self) => (int)(((self.to_days() % 7) + 7 + 3) % 7);

<* The date `n` days later (earlier if negative). *>
fn Date Date.add_days(&self, int n) => date::from_days(self.to_days() + n);

<* The same day `n` months later, clamped to the length of that month. *>
fn Date Date.add_months(&self, int n)
{
	int m = self.year * 12 + (self.month - 1) + n;
	int y = m >= 0 ? m / 12 : (m - 11) / 12;
	return date::new(y, m - y * 12 + 1, self.day);
}

<* The same day `n` years later (Feb 29 becomes Feb 28 when needed). *>
fn Date Date.add_years(&self, int n) => date::new(self.year + n, self.month, self.day);

<* 1-based day of the year. *>
fn int Date.ordinal(&self) => (int)(self.to_days() - (Date){ self.year, 1, 1 }.to_days()) + 1;

<* ISO 8601 week number (1..=53). *>
fn int Date.iso_week(&self)
{
	Date thursday = self.add_days(3 - self.weekday());
	return (thursday.ordinal() - 1) / 7 + 1;
}

<* Same calendar day. *>
fn bool Date.eq(&self, Date other) => self.year == other.year && self.month == other.month && self.day == other.day;

<* Format as `YYYY-MM-DD` (`%Y-%m-%d`). *>
fn String Date.format(&self, Allocator allocator) => string::format(allocator, "%04d-%02d-%02d", self.year, self.month, self.day);

const String[12] MONTH_NAMES @private = { "January", "February", "March", "April", "May", "June", "July",
	"August", "September", "October", "November", "December" };
const String[7] WEEKDAY_NAMES @private = { "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday" };

<*
 Format with a strftime pattern, like jiff's `Date::strftime` (Rust's `DatePickerButton::format`).
 Supported: `%Y %C %y %m %d %e %B %b %h %A %a %j %F %D %V %G %u %w %n %t %%`, with the `-` (no padding)
 flag, e.g. `%-d`. Other conversions are copied as they are.
*>
fn String Date.strftime(&self, Allocator allocator, String fmt)
{
	DString out;
	out.init(tmem);
	for (sz i = 0; i < fmt.len; i++)
	{
		char c = fmt[i];
		if (c != '%' || i + 1 >= fmt.len)
		{
			out.append_char(c);
			continue;
		}
		bool pad = true;
		sz j = i + 1;
		if (fmt[j] == '-' && j + 1 < fmt.len) { pad = false; j++; }
		switch (fmt[j])
		{
			case 'Y': out.appendf("%d", self.year);
			case 'C': out.appendf(pad ? "%02d" : "%d", self.year / 100);
			case 'y': out.appendf(pad ? "%02d" : "%d", ((self.year % 100) + 100) % 100);
			case 'm': out.appendf(pad ? "%02d" : "%d", self.month);
			case 'd': out.appendf(pad ? "%02d" : "%d", self.day);
			case 'e': out.appendf(pad ? "%2d" : "%d", self.day);
			case 'B': out.append(MONTH_NAMES[self.month - 1]);
			case 'b':
			case 'h': out.append(MONTH_NAMES[self.month - 1][:3]);
			case 'A': out.append(WEEKDAY_NAMES[self.weekday()]);
			case 'a': out.append(WEEKDAY_NAMES[self.weekday()][:3]);
			case 'j': out.appendf(pad ? "%03d" : "%d", self.ordinal());
			case 'F': out.appendf("%04d-%02d-%02d", self.year, self.month, self.day);
			case 'D': out.appendf("%02d/%02d/%02d", self.month, self.day, ((self.year % 100) + 100) % 100);
			case 'V': out.appendf(pad ? "%02d" : "%d", self.iso_week());
			case 'G': out.appendf("%d", self.add_days(3 - self.weekday()).year);
			case 'u': out.appendf("%d", self.weekday() + 1);
			case 'w': out.appendf("%d", (self.weekday() + 1) % 7);
			case 'n': out.append_char('\n');
			case 't': out.append_char('\t');
			case '%': out.append_char('%');
			default: out.append(fmt[i..j]);
		}
		i = j;
	}
	return out.copy_str(allocator);
}


// ---------------------------------------------------------------------------
// DatePickerButton

<* Persisted per-button state. Rust: `datepicker::button::DatePickerButtonState` (crate-private). *>
struct DatePickerButtonState
{
	bool picker_visible;  // is the popup open
}

<* The date being edited in the popup; only written back on Save. Rust: `DatePickerPopupState` (private). *>
struct DatePickerPopupState
{
	int year;
	int month;
	int day;
	bool setup;               // copied from the selection
	bool year_scroll_needed;  // scroll the year combo box to the year once
}

<* Days in the month being shown. *>
fn int DatePickerPopupState.last_day_of_month(&self) => days_in_month(self.year, self.month);
<* The date being edited. *>
fn Date DatePickerPopupState.date(&self) => date::new(self.year, self.month, self.day);
<* Replace the date being edited. *>
fn void DatePickerPopupState.set(&self, Date d) { self.year = d.year; self.month = d.month; self.day = d.day; }
<* Clamp the day to the month after changing year or month. *>
fn void DatePickerPopupState.clamp_day(&self) => self.day = math::min(self.day, self.last_day_of_month());

<* Shows a date, and will open a date picker popup when clicked. Rust: `egui_extras::DatePickerButton`. *>
struct DatePickerButton (Widget)
{
	Date* selection;  // the chosen date
	String id_salt_;  // source of the persistent id
	bool combo_boxes_;
	bool arrows_;
	bool calendar_;
	bool calendar_week_;
	bool show_icon_;
	bool highlight_weekends_;
	bool has_years;  // is the year range set
	int start_year;
	int end_year;
	String format_;  // strftime pattern of the button text
	bool reverse_years_;
	bool has_year_scroll_to;
	int year_scroll_to_;
}

<* Needed if multiple date pickers share a Ui. Rust: `DatePickerButton::id_salt`. *>
fn DatePickerButton DatePickerButton.id_salt(self, String salt) { self.id_salt_ = salt; return self; }
<* Show the year/month/day combo boxes (default true). Rust: `combo_boxes`. *>
fn DatePickerButton DatePickerButton.combo_boxes(self, bool v) { self.combo_boxes_ = v; return self; }
<* Show the arrow buttons for moving by day/month/year (default true). Rust: `arrows`. *>
fn DatePickerButton DatePickerButton.arrows(self, bool v) { self.arrows_ = v; return self; }
<* Show the day grid (default true). Rust: `calendar`. *>
fn DatePickerButton DatePickerButton.calendar(self, bool v) { self.calendar_ = v; return self; }
<* Show ISO week numbers in the calendar (default true). Rust: `calendar_week`. *>
fn DatePickerButton DatePickerButton.calendar_week(self, bool v) { self.calendar_week_ = v; return self; }
<* Show the calendar icon on the button (default true). Rust: `show_icon`. *>
fn DatePickerButton DatePickerButton.show_icon(self, bool v) { self.show_icon_ = v; return self; }
<* The strftime format of the button text (default `%Y-%m-%d`, see `Date.strftime`). Rust: `format`. *>
fn DatePickerButton DatePickerButton.format(self, String format) { self.format_ = format; return self; }
<* Paint Saturdays and Sundays red (default true). Rust: `highlight_weekends`. *>
fn DatePickerButton DatePickerButton.highlight_weekends(self, bool v) { self.highlight_weekends_ = v; return self; }
<*
 Set the start and end years (inclusive) for the date picker (default: today's year - 100 to
 today's year + 10). This limits the years you can choose from in the dropdown to the specified
 range, e.g. `start_end_years(2000, 2035)`. Rust: `start_end_years(start..=end)`.
*>
fn DatePickerButton DatePickerButton.start_end_years(self, int start, int end)
{
	self.has_years = true;
	self.start_year = start;
	self.end_year = end;
	return self;
}
<* List the years in descending order in the year combo box (default false). Rust: `reverse_years`. *>
fn DatePickerButton DatePickerButton.reverse_years(self, bool v) { self.reverse_years_ = v; return self; }
<* Scroll the year combo box to this year when the picker opens (default: the selected year). Rust: `year_scroll_to`. *>
fn DatePickerButton DatePickerButton.year_scroll_to(self, int year) { self.has_year_scroll_to = true; self.year_scroll_to_ = year; return self; }

const float PICKER_WIDTH @private = 333.0f;

struct PickerCall @private
{
	DatePickerButton* btn;
	Id button_id;
	bool saved;
}

<* Show the button and, while open, the popup. `changed()` is set when Save is clicked. *>
fn Response DatePickerButton.ui(&self, Ui* ui) @dynamic
{
	Context* ctx = ui.ctx;
	Id id = ui.make_persistent_id(self.id_salt_);
	DatePickerButtonState* button_state = ctx.memory().data.get_or_default(id, DatePickerButtonState);

	String text = self.selection.strftime(ctx.frame_allocator(), self.format_);
	if (self.show_icon_) text = string::format(ctx.frame_allocator(), "%s 📆", text);
	WidgetVisuals visuals = ui.style.visuals.widgets.open;
	Button button = button::new(text).style_kind(DATE_PICKER); // styling framework: `date_picker` (also matched by `button`)
	if (button_state.picker_visible)
	{
		button = button.text_color(visuals.text_color()).fill(visuals.weak_bg_fill).stroke(visuals.bg_stroke);
	}
	Response button_response = button.ui(ui);
	if (button_response.clicked()) button_state.picker_visible = true;
	if (!button_state.picker_visible) return button_response;

	Margin wm = ui.style.spacing.window_margin;
	float width_with_padding = PICKER_WIDTH + ui.style.spacing.item_spacing.x + wm.leftf() + wm.rightf();
	Pos2 pos = button_response.rect.left_bottom();
	if (pos.x + width_with_padding > ui.clip_rect().max.x) pos.x = button_response.rect.max.x - width_with_padding;
	pos.x = math::max(pos.x, wm.leftf());

	PickerCall call = { .btn = self, .button_id = id };
	Response area_response = egui::area::new(id.with("__picker"))
		.order(FOREGROUND)
		.fixed_pos(pos)
		.movable(false)
		.show(ctx, fn (Ui* ui, void* data) {
			egui::frame::popup(&ui.style).show(ui, fn (Ui* ui, void* data) {
				PickerCall* c = data;
				ui.set_min_width(PICKER_WIDTH);
				ui.set_max_width(PICKER_WIDTH);
				c.saved = draw_popup(ui, c.btn, c.button_id);
			}, data);
		}, &call).response;

	if (call.saved) button_response.mark_changed();

	// Don't close if another popup is open: it is most likely a combo box of the picker.
	bool any_popup_open = ctx.memory().any_popup_open();
	if (!button_response.clicked() && !any_popup_open
		&& (ctx.input().key_pressed(ESCAPE) || area_response.clicked_elsewhere()))
	{
		button_state.picker_visible = false;
		ctx.memory().data.get_or_default(id.with("__popup_state"), DatePickerPopupState).setup = false;
	}
	ctx.request_repaint();
	return button_response;
}

// ---------------------------------------------------------------------------
// The popup (Rust: `datepicker::popup::DatePickerPopup`, crate-private)

<* A week of the calendar. Rust: `datepicker::Week` (private). *>
struct Week @private
{
	int number;     // ISO week number
	Date[7] days;   // Monday to Sunday
}

<* The weeks shown for a month: Monday before the 1st to Sunday after the last day. Rust: `month_data`. *>
fn Week[] month_data(Allocator allocator, int year, int month) @private
{
	Date first = date::new(year, month, 1);
	Date start = first.add_days(-first.weekday());
	Date last = date::new(year, month, days_in_month(year, month));
	Date end = last.add_days(6 - last.weekday());
	sz n = (sz)((end.to_days() - start.to_days() + 1) / 7);
	Week[] weeks = alloc::new_array(allocator, Week, n);
	foreach (i, &w : weeks)
	{
		for (int d = 0; d < 7; d++) w.days[d] = start.add_days((int)i * 7 + d);
		w.number = w.days[6].iso_week();
	}
	return weeks;
}

<* Full English name of a month, 1..=12. Rust: `month_name`. *>
fn String month_name(int i) @private => MONTH_NAMES[i - 1];

struct PopupCall @private
{
	DatePickerButton* btn;
	DatePickerPopupState* st;
	Date today;
	Week[] weeks;
	float height;
	bool close;
	bool saved;
	int index;  // the cell being added (arrows, calendar day)
	Week* week;
}

<* Draw the popup; returns true if Save was pressed. Rust: `DatePickerPopup::draw`. *>
fn bool draw_popup(Ui* ui, DatePickerButton* btn, Id button_id) @private
{
	Context* ctx = ui.ctx;
	DatePickerPopupState* st = ctx.memory().data.get_or_default(button_id.with("__popup_state"), DatePickerPopupState);
	if (!st.setup)
	{
		st.set(*btn.selection);
		st.setup = true;
		st.year_scroll_needed = true;
	}
	PopupCall c = { .btn = btn, .st = st, .today = date::today(), .height = 20.0f };
	c.weeks = month_data(ctx.frame_allocator(), st.year, st.month);
	float spacing = 2.0f;
	ui.style.spacing.item_spacing = { spacing, spacing };

	sz top_rows = (sz)((btn.combo_boxes_ ? 1 : 0) + (btn.arrows_ ? 1 : 0));
	strip_builder::new(ui)
		.clip(false)
		.sizes(size::exact(c.height), top_rows)
		.sizes(size::exact((spacing + c.height) * (float)(c.weeks.len + 1)), btn.calendar_ ? 1 : 0)
		.size(size::exact(c.height))
		.vertical(fn (Strip* strip, void* data) {
			PopupCall* c = data;
			if (c.btn.combo_boxes_) strip.strip(fn (StripBuilder b, void* data) {
				b.sizes(size::remainder(), 3).horizontal(fn (Strip* strip, void* data) {
					strip.cell(fn (Ui* ui, void* data) {
						PopupCall* c = data;
						egui::combo_box::from_id_salt("date_picker_year")
							.selected_text(string::format(ui.ctx.frame_allocator(), "%d", c.st.year))
							.show_ui(ui, fn (Ui* ui, void* data) {
								PopupCall* c = data;
								int start = c.btn.has_years ? c.btn.start_year : c.today.year - 100;
								int end = c.btn.has_years ? c.btn.end_year : c.today.year + 10;
								int scroll_to_year = c.btn.has_year_scroll_to ? c.btn.year_scroll_to_ : c.st.year;
								for (int i = 0; i <= end - start; i++)
								{
									int year = c.btn.reverse_years_ ? end - i : start + i;
									Response resp = ui.selectable_value(&c.st.year, year, string::format(ui.ctx.frame_allocator(), "%d", year));
									if (c.st.year_scroll_needed && year == scroll_to_year)
									{
										resp.scroll_to_me(&&Align.CENTER);
										c.st.year_scroll_needed = false;
									}
									if (resp.changed()) c.st.clamp_day();
								}
							}, c);
					}, data);
					strip.cell(fn (Ui* ui, void* data) {
						PopupCall* c = data;
						egui::combo_box::from_id_salt("date_picker_month")
							.selected_text(month_name(c.st.month))
							.show_ui(ui, fn (Ui* ui, void* data) {
								PopupCall* c = data;
								for (int month = 1; month <= 12; month++)
								{
									if (ui.selectable_value(&c.st.month, month, month_name(month)).changed()) c.st.clamp_day();
								}
							}, c);
					}, data);
					strip.cell(fn (Ui* ui, void* data) {
						PopupCall* c = data;
						egui::combo_box::from_id_salt("date_picker_day")
							.selected_text(string::format(ui.ctx.frame_allocator(), "%d", c.st.day))
							.show_ui(ui, fn (Ui* ui, void* data) {
								PopupCall* c = data;
								for (int day = 1; day <= c.st.last_day_of_month(); day++)
								{
									ui.selectable_value(&c.st.day, day, string::format(ui.ctx.frame_allocator(), "%d", day));
								}
							}, c);
					}, data);
				}, data);
			}, c);

			if (c.btn.arrows_) strip.strip(fn (StripBuilder b, void* data) {
				b.sizes(size::remainder(), 6).horizontal(fn (Strip* strip, void* data) {
					PopupCall* c = data;
					for (c.index = 0; c.index < 6; c.index++)
					{
						strip.cell(fn (Ui* ui, void* data) {
							ui.with_layout(layout::top_down_justified(CENTER), fn (Ui* ui, void* data) {
								PopupCall* c = data;
								DatePickerPopupState* st = c.st;
								String[6] labels = { "<<<", "<<", "<", ">", ">>", ">>>" };
								String[6] tips = { "subtract one year", "subtract one month", "subtract one day",
								                   "add one day", "add one month", "add one year" };
								if (!ui.button(labels[c.index]).on_hover_text(tips[c.index]).clicked()) return;
								switch (c.index)
								{
									case 0:
										st.year -= 1;
										st.clamp_day();
									case 1:
										st.month -= 1;
										if (st.month == 0) { st.month = 12; st.year -= 1; }
										st.clamp_day();
									case 2:
										st.day -= 1;
										if (st.day == 0)
										{
											st.month -= 1;
											if (st.month == 0) { st.year -= 1; st.month = 12; }
											st.day = st.last_day_of_month();
										}
									case 3:
										st.day += 1;
										if (st.day > st.last_day_of_month())
										{
											st.day = 1;
											st.month += 1;
											if (st.month > 12) { st.month = 1; st.year += 1; }
										}
									case 4:
										st.month += 1;
										if (st.month > 12) { st.month = 1; st.year += 1; }
										st.clamp_day();
									default:
										st.year += 1;
										st.clamp_day();
								}
							}, data);
						}, c);
					}
				}, data);
			}, c);

			if (c.btn.calendar_) strip.cell(fn (Ui* ui, void* data) {
				PopupCall* c = data;
				ui.style.spacing.item_spacing = { 1.0f, 2.0f };
				table_builder::new(ui)
					.vscroll(false)
					.columns(column::remainder(), c.btn.calendar_week_ ? 8 : 7)
					.header(c.height, fn (TableRow* header, void* data) {
						PopupCall* c = data;
						if (c.btn.calendar_week_)
						{
							header.col(fn (Ui* ui, void*) {
								ui.with_layout(layout::centered_and_justified(TOP_DOWN), fn (Ui* ui, void*) { ui.label("Week"); });
							});
						}
						for (c.index = 0; c.index < 7; c.index++)
						{
							header.col(fn (Ui* ui, void* data) {
								ui.with_layout(layout::centered_and_justified(TOP_DOWN), fn (Ui* ui, void* data) {
									String[7] names = { "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" };
									ui.label(names[((PopupCall*)data).index]);
								}, data);
							}, c);
						}
					}, c)
					.body(fn (TableBody* body, void* data) {
						PopupCall* c = data;
						foreach (&week : c.weeks)
						{
							c.week = week;
							body.row(c.height, fn (TableRow* row, void* data) {
								PopupCall* c = data;
								if (c.btn.calendar_week_)
								{
									row.col(fn (Ui* ui, void* data) {
										ui.label(string::format(ui.ctx.frame_allocator(), "%d", ((PopupCall*)data).week.number));
									}, c);
								}
								for (c.index = 0; c.index < 7; c.index++)
								{
									row.col(fn (Ui* ui, void* data) {
										ui.with_layout(layout::top_down_justified(CENTER), fn (Ui* ui, void* data) {
											PopupCall* c = data;
											DatePickerPopupState* st = c.st;
											Date day = c.week.days[c.index];
											Visuals* v = &ui.style.visuals;
											Color32 fill_color = v.extreme_bg_color;
											if (st.year == day.year && st.month == day.month && st.day == day.day)
											{
												fill_color = v.selection.bg_fill;
											}
											else if (day.weekday() >= 5 && c.btn.highlight_weekends_)
											{
												fill_color = v.dark_mode ? color32::DARK_RED : color32::LIGHT_RED;
											}
											Color32 text_color = v.widgets.inactive.text_color();
											if (day.month != st.month) text_color = text_color.linear_multiply(0.5f);
											Response r = button::new(string::format(ui.ctx.frame_allocator(), "%d", day.day))
												.text_color(text_color).fill(fill_color).ui(ui);
											if (day.eq(c.today))
											{
												ui.painter.circle_stroke(r.rect.center(), 8.0f, v.widgets.inactive.fg_stroke);
											}
											if (r.clicked()) st.set(day);
										}, data);
									}, c);
								}
							}, c);
						}
					}, c);
			}, c);

			strip.strip(fn (StripBuilder b, void* data) {
				b.sizes(size::remainder(), 3).horizontal(fn (Strip* strip, void* data) {
					strip.empty();
					strip.cell(fn (Ui* ui, void* data) {
						ui.with_layout(layout::top_down_justified(CENTER), fn (Ui* ui, void* data) {
							if (ui.button("Cancel").clicked()) ((PopupCall*)data).close = true;
						}, data);
					}, data);
					strip.cell(fn (Ui* ui, void* data) {
						ui.with_layout(layout::top_down_justified(CENTER), fn (Ui* ui, void* data) {
							PopupCall* c = data;
							if (ui.button("Save").clicked())
							{
								*c.btn.selection = c.st.date();
								c.saved = true;
								c.close = true;
							}
						}, data);
					}, data);
				}, data);
			}, c);
		}, &c);

	if (c.close)
	{
		st.setup = false;
		ctx.memory().data.get_or_default(button_id, DatePickerButtonState).picker_visible = false;
	}
	return c.saved && c.close;
}


module egui_extras::date_picker_button;
import egui_extras;

<* Rust: `DatePickerButton::new(&mut date)`. *>
fn DatePickerButton new(Date* selection)
	=> { .selection = selection, .id_salt_ = "date_picker_button", .combo_boxes_ = true, .arrows_ = true,
	     .calendar_ = true, .calendar_week_ = true, .show_icon_ = true, .highlight_weekends_ = true,
	     .format_ = "%Y-%m-%d" };

<* Constructors of `Date` (Rust: `Date::...`). *>
module egui_extras::date;
import egui_extras, egui, emath, ecolor, epaint, std::math @norecurse, std::time;

<* Rust: `NaiveDate::from_ymd_opt(year, month, day)`; out-of-range months/days are clamped. *>
fn Date new(int year, int month, int day)
{
	month = math::clamp(month, 1, 12);
	return { year, month, math::clamp(day, 1, egui_extras::days_in_month(year, month)) };
}
<* The date `days` days after 1970-01-01. *>
fn Date from_days(long days)
{
	long z = days + 719468;
	long era = (z >= 0 ? z : z - 146096) / 146097;
	long doe = z - era * 146097;
	long yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
	long doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
	long mp = (5 * doy + 2) / 153;
	int day = (int)(doy - (153 * mp + 2) / 5 + 1);
	int month = (int)(mp < 10 ? mp + 3 : mp - 9);
	return { (int)(yoe + era * 400 + (month <= 2 ? 1 : 0)), month, day };
}
<* Today's local date (1970-01-01 on targets without libc). Rust: `chrono::Local::now().date_naive()`. *>
fn Date today()
{
	$if env::LIBC:
		std::time::TzDateTime now = std::time::datetime::now().to_local();
		return { now.year, now.month.ordinal + 1, now.day };
	$else
		return { 1970, 1, 1 };
	$endif
}
