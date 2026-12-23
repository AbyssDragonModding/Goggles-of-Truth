<*
 CollapsingHeader: a clickable header that shows or hides a body (egui/src/containers/collapsing_header.rs).

   ui.collapsing("Advanced", fn (Ui* ui, void* app) { ui.label("Hidden by default"); }, app);
   collapsing_header::new("Open").default_open(true).show(ui, &body, app);

 A custom header with `CollapsingState`:

   Id id = ui.make_persistent_id("my_collapsing_header");
   collapsing_state::load_with_default_open(ui.ctx, id, false)
       .show_header(ui, fn (Ui* ui, void* d) { ui.label("Header"); })
       .body(fn (Ui* ui, void* d) { ui.label("Body"); });
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Paints the icon of a collapsing header: `fn (ui, openness, response, user)`, where `response.rect` is the
 icon's rectangle and `openness` goes from 0 (closed) to 1 (open). Rust: `collapsing_header::IconPainter`.
*>
alias IconPainter = fn void(Ui* ui, float openness, Response* response, void* user);

<*
 The open/closed state of a collapsible region, kept in Memory (it is also what `Memory.save` persists).
 This is a building block for building collapsing regions: it is used by `CollapsingHeader` and `Window`,
 but can also be used on its own. See `CollapsingState.show_header` for how to show a collapsing header
 with a custom header.
 Load it with `collapsing_state::load` / `load_with_default_open`, change it, and `store` it.
 Rust: `egui::collapsing_header::CollapsingState`.
*>
struct CollapsingState
{
	bool initialized;  // stored in Memory (Rust: the `Option` of `load`)
	bool open;  // is the body open
	Id id_;  // where it is stored
	bool has_open_height;  // is `open_height` known
	float open_height;  // height of the open body, for the open/close animation
	float last_openness;  // openness of the last `openness` call, for `CollapsingResponse.fully_open`
}

<* Write the state to Memory. Rust: `CollapsingState::store`. *>
fn void CollapsingState.store(&self, Context* ctx)
{
	CollapsingState* st = ctx.memory().data.get_or_default(self.id_, CollapsingState);
	*st = *self;
	st.initialized = true;
}

<* Remove the state from Memory. Rust: `CollapsingState::remove`. *>
fn void CollapsingState.remove(&self, Context* ctx) => ctx.memory().data.remove(self.id_, CollapsingState);

<* The id the state is stored at. Rust: `CollapsingState::id`. *>
fn Id CollapsingState.id(&self) => self.id_;

<* Is the body open (or opening)? Rust: `CollapsingState::is_open`. *>
fn bool CollapsingState.is_open(&self) => self.open;

<* Open or close the body. Rust: `CollapsingState::set_open`. *>
fn void CollapsingState.set_open(&self, bool open) => self.open = open;

<* Toggle open/closed and request a repaint for the animation. Rust: `CollapsingState::toggle`. *>
fn void CollapsingState.toggle(&self, Ui* ui)
{
	self.open = !self.open;
	ui.ctx.request_repaint();
}

<* 0 when closed, 1 when open, in between while animating. Rust: `CollapsingState::openness`. *>
fn float CollapsingState.openness(&self, Context* ctx)
{
	float openness = ctx.memory().everything_is_visible() ? 1.0f : ctx.animate_bool_responsive(self.id_, self.open);
	self.last_openness = openness;
	return openness;
}

<* The toggle button: an `indent`-wide square with the icon at the left of the current row. Will toggle when clicked. *>
fn Response CollapsingState.show_button_indented(&self, Ui* ui, IconPainter icon_fn, void* user) @private
{
	Vec2 size = { ui.style.spacing.indent, ui.style.spacing.icon_width };
	Rect rect = ui.allocate_space(size);
	Response response = ui.interact(rect, self.id_, SENSE_CLICK);
	if (response.clicked()) self.toggle(ui);
	Rect icon_rect = ui.style.spacing.icon_rectangles(response.rect)[0];
	icon_rect = rect::from_center_size({ response.rect.min.x + ui.style.spacing.indent / 2.0f, response.rect.center().y }, icon_rect.size());
	float openness = self.openness(ui.ctx);
	Response small_icon_response = response;
	small_icon_response.rect = icon_rect;
	icon_fn(ui, openness, &small_icon_response, user);
	return response;
}

<*
 Paint this `CollapsingState`'s toggle button. Takes an `IconPainter` as the icon (e.g.
 `paint_default_icon`). Rust: `CollapsingState::show_toggle_button`.
*>
fn Response CollapsingState.show_toggle_button(&self, Ui* ui, IconPainter icon_fn, void* user = null)
	=> self.show_button_indented(ui, icon_fn, user);

struct HeaderCall @private
{
	CollapsingState* state;
	UiFn add_header;
	void* user;
	Response toggle;
}

<*
 Shows the header, and the body if expanded. Rust: `CollapsingState::show_header`.

 The header will start with the default toggle button in a horizontal layout, followed by whatever you
 add. Show the body with `HeaderResponse.body` / `body_unindented`, which also stores the state and
 returns the response of the collapsing button, the custom header, and the custom body.
*>
fn HeaderResponse CollapsingState.show_header(self, Ui* ui, UiFn add_header, void* user = null)
{
	HeaderResponse out = { .state = self, .ui = ui };
	HeaderCall call = { &out.state, add_header, user, {} };
	InnerResponse r = ui.horizontal(fn (Ui* ui, void* data) {
		HeaderCall* c = data;
		Vec2 prev_item_spacing = ui.style.spacing.item_spacing;
		ui.style.spacing.item_spacing.x = 0.0f;  // the toggler button uses the full indent width
		c.toggle = c.state.show_button_indented(ui, &paint_default_icon, null);
		ui.style.spacing.item_spacing = prev_item_spacing;
		c.add_header(ui, c.user);
	}, &call);
	out.toggle_button_response = call.toggle;
	out.header_response = { user, r.response };
	return out;
}

struct BodyIndentCall @private
{
	Id id;
	float right;
	UiFn add_body;
	void* user;
}

<*
 Show body if we are open, with a nice animation between closed and open.
 Indent the body to show it belongs to the header (it is at least as wide as the header).
 Will also store the state. Rust: `CollapsingState::show_body_indented`.
 @return? COLLAPSED : "the body is fully closed, so it was not shown (Rust returns `None`)"
*>
fn InnerResponse? CollapsingState.show_body_indented(&self, Response* header_response, Ui* ui, UiFn add_body, void* user = null) @maydiscard
{
	BodyIndentCall call = { self.id_, header_response.rect.max.x, add_body, user };
	InnerResponse r = self.show_body_unindented(ui, fn (Ui* ui, void* data) {
		BodyIndentCall* c = data;
		ui.indent((String)"collapsing_body", fn (Ui* ui, void* data) {
			BodyIndentCall* c = data;
			ui.placer.region.expand_to_include_x(c.right);
			c.add_body(ui, c.user);
		}, c);
	}, &call)!;
	r.inner = user;
	return r;
}

<* `CollapsingState.show_body_*`: the body is fully closed, so nothing was shown. *>
excuse COLLAPSED;

<*
 Show body if we are open, with a nice animation between closed and open (without indentation).
 Will also store the state. Rust: `CollapsingState::show_body_unindented`.
 @return? COLLAPSED : "the body is fully closed, so it was not shown (Rust returns `None`)"
*>
fn InnerResponse? CollapsingState.show_body_unindented(&self, Ui* ui, UiFn add_body, void* user = null) @maydiscard
{
	float openness = self.openness(ui.ctx);
	if (openness <= 0.0f)
	{
		self.store(ui.ctx);  // store any earlier toggling
		return COLLAPSED~;
	}
	Ui child = child_ui_with_info(ui, ui.available_rect_before_wrap(), ui.placer.layout, "collapsing_body", ui_stack_info::new(COLLAPSIBLE));
	child.id = ui.id.with("collapsing_body").with_int((ulong)self.id_);
	child.next_auto_id_salt = (ulong)child.id.with("auto");
	float clipped_child_height = float::inf;
	if (openness < 1.0f)
	{
		float item_spacing = ui.style.spacing.item_spacing.y;
		float full_height = self.has_open_height ? self.open_height : 10.0f;  // a placeholder guess on the first frame
		clipped_child_height = math::round(emath::remap_clamp(openness, { 0.0f, 1.0f }, { 0.0f, full_height + item_spacing }) - item_spacing);
		if (clipped_child_height < 0.0f)
		{
			ui.add_space(clipped_child_height);  // animate the spacing
			child = child_ui_with_info(ui, ui.available_rect_before_wrap(), ui.placer.layout, "collapsing_body", ui_stack_info::new(COLLAPSIBLE));
			child.id = ui.id.with("collapsing_body").with_int((ulong)self.id_);
			child.next_auto_id_salt = (ulong)child.id.with("auto");
		}
		clipped_child_height = math::max(clipped_child_height, 0.0f);
		Rect clip = child.clip_rect();
		clip.max.y = math::min(clip.max.y, child.max_rect().min.y + clipped_child_height);
		child.set_clip_rect(clip);
	}
	add_body(&child, user);
	ui.close_menu_requested |= child.close_menu_requested;
	Rect min_rect = child.min_rect();
	self.has_open_height = true;
	self.open_height = min_rect.height();
	self.store(ui.ctx);  // remember the height
	min_rect.max.y = math::min(min_rect.max.y, min_rect.min.y + clipped_child_height);
	return { user, ui.allocate_rect(min_rect, SENSE_HOVER) };
}

<*
 The result of `CollapsingState.show_header`: show the body with `body` or `body_unindented`.
 Rust: `egui::collapsing_header::HeaderResponse`.
*>
struct HeaderResponse
{
	CollapsingState state;  // the state, stored again when the body is shown
	Ui* ui;  // the Ui the header was added to
	Response toggle_button_response;  // the toggle button
	InnerResponse header_response;  // the custom header (`inner` is its user pointer)
}

<* What `HeaderResponse.body` returns (Rust: the tuple `(Response, InnerResponse<H>, Option<InnerResponse<B>>)`). *>
struct HeaderBodyResponse
{
	Response toggle_button_response;  // the toggle button
	InnerResponse header_response;  // the custom header
	bool has_body;  // was the body shown (is `body_response` set)
	InnerResponse body_response;  // the body
}

<* Is the body open? Rust: `HeaderResponse::is_open`. *>
fn bool HeaderResponse.is_open(&self) => self.state.is_open();
<* Open or close the body. Rust: `HeaderResponse::set_open`. *>
fn void HeaderResponse.set_open(&self, bool open) => self.state.set_open(open);
<* Toggle the body. Rust: `HeaderResponse::toggle`. *>
fn void HeaderResponse.toggle(&self) => self.state.toggle(self.ui);

<* Show the indented body (if open). Returns the response of the collapsing button, the custom header, and the custom body. Rust: `HeaderResponse::body`. *>
fn HeaderBodyResponse HeaderResponse.body(&self, UiFn add_body, void* user = null)
{
	HeaderBodyResponse out = { .toggle_button_response = self.toggle_button_response, .header_response = self.header_response };
	if (try r = self.state.show_body_indented(&self.header_response.response, self.ui, add_body, user))
	{
		out.has_body = true;
		out.body_response = r;
	}
	return out;
}

<* Show the body (if open) without indentation. Returns the response of the collapsing button, the custom header, and the custom body. Rust: `HeaderResponse::body_unindented`. *>
fn HeaderBodyResponse HeaderResponse.body_unindented(&self, UiFn add_body, void* user = null)
{
	HeaderBodyResponse out = { .toggle_button_response = self.toggle_button_response, .header_response = self.header_response };
	if (try r = self.state.show_body_unindented(self.ui, add_body, user))
	{
		out.has_body = true;
		out.body_response = r;
	}
	return out;
}

<* Paint the arrow icon that indicates if the region is open or not: a triangle pointing right when closed and down when open. Rust: `collapsing_header::paint_default_icon`. *>
fn void paint_default_icon(Ui* ui, float openness, Response* response, void* user = null)
{
	WidgetVisuals visuals = ui.style.interact(response);
	Rect rect = response.rect;
	rect = rect::from_center_size(rect.center(), rect.size() * 0.75f).expand(visuals.expansion);
	float rotation = emath::remap(openness, { 0.0f, 1.0f }, { -(float)math::PI * 0.5f, 0.0f });
	ui.painter.add(shape::rotated_triangle(rect, rotation, visuals.fg_stroke.color, ui.ctx.frame_alloc));
}

// ---------------------------------------------------------------------------

<*
 A header which can be collapsed/expanded, revealing a contained `Ui` region. Rust: `egui::CollapsingHeader`.

 If you want to customize the header contents, see `CollapsingState.show_header`.
*>
struct CollapsingHeader
{
	WidgetText text;  // the header label
	String id_salt_;  // source of the persistent id
	bool default_open_;  // initially open?
	bool has_open;  // is `open_` forced this frame
	bool open_;
	bool enabled_;  // are the header and body interactive
	bool show_background_;  // paint a frame behind the header
	IconPainter icon_;  // custom icon (null: `paint_default_icon`)
	void* icon_user;
	bool has_wrap_mode;  // is `wrap_mode_` set
	TextWrapMode wrap_mode_;
}

<* By default, the `CollapsingHeader` is collapsed. Call `.default_open(true)` to change this. Rust: `CollapsingHeader::default_open`. *>
fn CollapsingHeader CollapsingHeader.default_open(self, bool o) { self.default_open_ = o; return self; }
<*
 `.open(true)` will make the collapsing header open this frame (or stay open).
 `.open(false)` will make it close this frame (or stay closed).
 Not calling it has no effect (default). Rust: `CollapsingHeader::open(Some(o))`.
*>
fn CollapsingHeader CollapsingHeader.open(self, bool o) { self.has_open = true; self.open_ = o; return self; }
<*
 Explicitly set the source of the `Id` of this widget, instead of using the title label.
 This is useful if the title label is dynamic or not unique. Rust: `CollapsingHeader::id_salt`.
*>
fn CollapsingHeader CollapsingHeader.id_salt(self, String salt) { self.id_salt_ = salt; return self; }
<* Should the `CollapsingHeader` show a background behind it? Default: `false`. Rust: `CollapsingHeader::show_background`. *>
fn CollapsingHeader CollapsingHeader.show_background(self, bool b) { self.show_background_ = b; return self; }
<*
 If you set this to `false`, the `CollapsingHeader` (and its body) will be grayed out and un-clickable.
 This is a convenience for `Ui.disable`. Rust: `CollapsingHeader::enabled`.
*>
fn CollapsingHeader CollapsingHeader.enabled(self, bool e) { self.enabled_ = e; return self; }
<*
 What to do with a header wider than the available space. Default: `EXTEND`.
 With `TRUNCATE` a long title is cut short with an ellipsis, so the header never grows wider than its
 parent. Rust: `CollapsingHeader::wrap_mode`.
*>
fn CollapsingHeader CollapsingHeader.wrap_mode(self, TextWrapMode m) { self.has_wrap_mode = true; self.wrap_mode_ = m; return self; }
<*
 Use the provided function to render a different `CollapsingHeader` icon instead of the default,
 a triangle that animates as the `CollapsingHeader` opens and closes. Rust: `CollapsingHeader::icon`.
*>
fn CollapsingHeader CollapsingHeader.icon(self, IconPainter icon_fn, void* user = null) { self.icon_ = icon_fn; self.icon_user = user; return self; }

<* The header was shown: its response, state and openness. Rust: `collapsing_header::Prepared` (private). *>
struct CollapsingPrepared @private
{
	Response header_response;
	CollapsingState state;
	float openness;
}

<* Show the header row. *>
fn CollapsingPrepared CollapsingHeader.begin(&self, Ui* ui) @private
{
	Context* ctx = ui.ctx;
	Id id = ui.make_persistent_id(self.id_salt_);
	Spacing* spacing = &ui.style.spacing;
	Vec2 padding = { 0, spacing.button_padding.y };
	float indent = spacing.indent;
	float text_wrap = ui.available_width() - indent - spacing.button_padding.x;
	TextWrapMode header_wrap = self.has_wrap_mode ? self.wrap_mode_ : EXTEND;
	Galley* galley = self.text.into_galley(ui, &header_wrap, text_wrap, font_selection::from_style(BUTTON));
	Vec2 min_size = spacing.interact_size;
	if (ui.style.visuals.collapsing_header_frame) min_size.x = math::max(min_size.x, ui.available_rect_before_wrap().width());
	Vec2 desired = { math::max(min_size.x, indent + galley.size().x + spacing.button_padding.x),
	                 math::max(galley.size().y + 2.0f * padding.y, min_size.y) };
	Rect rect;
	Response header = ui.allocate_exact_size(desired, SENSE_CLICK, &rect);
	Id widget_id = header.id; // the registered widget (its AccessKit node)
	header.id = id;

	CollapsingState state = collapsing_state::load_with_default_open(ctx, id, self.default_open_);
	if (self.has_open)
	{
		if (self.open_ != state.is_open())
		{
			state.toggle(ui);
			header.mark_changed();
		}
	}
	else if (header.clicked())
	{
		state.toggle(ui);
		header.mark_changed();
	}
	if (ctx.wants_widget_info())
	{
		Response node_response = header;
		node_response.id = widget_id;
		String text = self.text.text();
		node_response.widget_info_of(text.len ? widget_info::labeled(DISCLOSURE_TRIANGLE, ui.is_enabled(), text) : widget_info::new(DISCLOSURE_TRIANGLE));
		if (AccessKitNode* node = ctx.accesskit_node_builder(widget_id)) node.set_expanded(state.is_open());
	}
	float openness = state.openness(ctx);

	if (ui.is_rect_visible(rect))
	{
		WidgetVisuals visuals = ui.style.interact_selectable(&header, false);
		// Styling framework (null without a stylesheet); a styled background is always shown.
		WidgetLook* look = ui.style_widget(COLLAPSING, &header, &visuals, {}, { .open = state.is_open() });
		bool styled_background = look && look.props.has(BACKGROUND);
		if (ui.style.visuals.collapsing_header_frame || self.show_background_ || styled_background || header.hovered() || header.has_focus())
		{
			if (!ui.paint_styled(look, rect.expand(visuals.expansion)))
			{
				ui.painter.rect(rect.expand(visuals.expansion), visuals.corner_radius, visuals.weak_bg_fill, visuals.bg_stroke, INSIDE);
			}
		}
		Rect icon_rect = rect::from_center_size({ rect.min.x + indent / 2.0f, rect.center().y }, spacing.icon_rectangles(rect)[0].size());
		Response icon_response = header;
		icon_response.rect = icon_rect;
		if (self.icon_)
		{
			self.icon_(ui, openness, &icon_response, self.icon_user);
		}
		else
		{
			paint_collapse_icon(&ui.painter, icon_rect, openness, visuals.fg_stroke.color);
		}
		Pos2 text_pos = { rect.min.x + indent, rect.center().y - galley.size().y * 0.5f };
		ui.painter.galley(text_pos, galley, visuals.text_color());
	}
	return { header, state, openness };
}

struct CollapsingShowCall @private
{
	CollapsingHeader* header;
	UiFn add_body;
	void* user;
	bool indented;
	CollapsingResponse out;
}

<* Show the header and, while open, the indented body. Rust: `CollapsingHeader::show`. *>
fn CollapsingResponse CollapsingHeader.show(&self, Ui* ui, UiFn add_body, void* user = null) => self.show_dyn(ui, add_body, user, true);

<* Show the header and, while open, the body without indentation. Rust: `CollapsingHeader::show_unindented`. *>
fn CollapsingResponse CollapsingHeader.show_unindented(&self, Ui* ui, UiFn add_body, void* user = null) => self.show_dyn(ui, add_body, user, false);

fn CollapsingResponse CollapsingHeader.show_dyn(&self, Ui* ui, UiFn add_body, void* user, bool indented) @private
{
	CollapsingShowCall call = { self, add_body, user, indented, {} };
	ui.vertical(fn (Ui* ui, void* data) {
		CollapsingShowCall* c = data;
		if (!c.header.enabled_) ui.disable();
		CollapsingPrepared p = c.header.begin(ui);
		c.out = { .header_response = p.header_response, .openness_nonzero = p.openness > 0.0f };
		InnerResponse? body = c.indented ? p.state.show_body_indented(&p.header_response, ui, c.add_body, c.user)
		                                 : p.state.show_body_unindented(ui, c.add_body, c.user);
		c.out.body_shown = @ok(body);
	}, &call);
	return call.out;
}

<* Was the `CollapsingHeader` fully closed (and not being animated)? Rust: `CollapsingResponse::fully_closed`. *>
fn bool CollapsingResponse.fully_closed(&self) => !self.openness_nonzero;

<* Was the `CollapsingHeader` fully open (and not being animated)? Rust: `CollapsingResponse::fully_open`. *>
fn bool CollapsingResponse.fully_open(&self)
{
	if (!self.openness_nonzero || !self.header_response.ctx) return false;
	CollapsingState* st = self.header_response.ctx.memory().data.get(self.header_response.id, CollapsingState);
	return st && st.last_openness >= 1.0f;
}

module egui::collapsing_header;
import egui;

<*
 A header with this title; it starts out collapsed unless you call `default_open`. Rust: `CollapsingHeader::new(text)`.

 The title is used as the `Id` source. If it is unique and static this is fine, but if it changes or
 there are several `CollapsingHeader` with the same title you need to provide a unique id source with
 `CollapsingHeader.id_salt`.
*>
fn CollapsingHeader new(String text) => { .text = rich_text::new(text), .id_salt_ = text, .enabled_ = true };
<* A header with styled text. Rust: `CollapsingHeader::new(rich_text)`. *>
fn CollapsingHeader from_rich(WidgetText text) => { .text = text, .id_salt_ = text.text(), .enabled_ = true };
<*
 Show a collapsing header where you draw the header contents yourself. Rust: `CollapsingHeader::custom`.

 Unlike `collapsing_header::new`, which only takes a text title, the header here is an arbitrary
 function, so you can put e.g. checkboxes, buttons or several widgets next to the expand/collapse arrow.
 Only the arrow toggles the open state.

 `id_salt` must be unique within the parent `Ui`. The header starts out collapsed.

 This is a convenience wrapper around `CollapsingState.show_header`. Use `CollapsingState` directly if
 you need more control, e.g. to make it open by default or to get the responses back.
*>
fn void custom(Ui* ui, String id_salt, UiFn ui_header, void* header_user, UiFn ui_body, void* body_user)
{
	Id id = ui.make_persistent_id(id_salt);
	collapsing_state::load_with_default_open(ui.ctx, id, false).show_header(ui, ui_header, header_user).body(ui_body, body_user);
}

<* Constructors of `CollapsingState`. *>
module egui::collapsing_state;
import egui;

<*
 The state stored at `id`.
 Rust: `CollapsingState::load`.
 @return? NOT_FOUND : "nothing is stored at `id` (Rust returns `None`)"
*>
fn CollapsingState? load(Context* ctx, Id id)
{
	CollapsingState* st = ctx.memory().data.get(id, CollapsingState);
	if (!st || !st.initialized) return NOT_FOUND~;
	CollapsingState out = *st;
	out.id_ = id;
	return out;
}

<* The stored state, or a new one open if `default_open`. Rust: `CollapsingState::load_with_default_open`. *>
fn CollapsingState load_with_default_open(Context* ctx, Id id, bool default_open)
	=> load(ctx, id) ?? (CollapsingState){ .id_ = id, .open = default_open };
