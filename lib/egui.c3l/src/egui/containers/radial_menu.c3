<*
 RadialMenu: a radial (pie) menu, its items arranged in a ring around a centre and picked by direction, as in games
 and creative tools. C3 extension (not in egui).

 ``` text
          Copy
     Cut  ____  Paste
         /    \
        | Copy |        the centre shows the hovered item
         \____/
    Undo        Redo
          Delete
 ```

 Item 0 is at the top; the others follow clockwise. The pointer's angle from the centre picks the item; inside the
 inner radius (the dead zone) nothing is picked. The menu covers the screen on a foreground layer while it is open,
 so the rest of the UI gets no input, and the centre is moved inwards so that the whole ring stays on screen.

 ## Example:
 ```
 RadialMenuItem[] items = {
     radial_menu_item::new("Cut").icon("✂"),
     radial_menu_item::new("Copy"),
     radial_menu_item::new("Paste").enabled(app.can_paste),
     radial_menu_item::new("Shapes").sub_items(app.shape_items),
 };
 // Hold the right mouse button: the menu opens at the pointer, releasing over an item picks it.
 RadialMenuResponse r = radial_menu::new(id::new("tools")).open_on_secondary_press().show(ctx, items);
 if (try i = r.picked()) app.run_tool(r.picked_path());
 ```
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<* How deep sub-menus can nest (the length of a `RadialMenuResponse.picked_path`). C3 extension (not in egui). *>
const usz RADIAL_MENU_MAX_DEPTH = 8;

<* The width (points) of the thin circle round a `RadialMenu`'s ring; its colour is the style's border colour. C3 extension (not in egui). *>
const float RADIAL_MENU_RIM_WIDTH = 1.0f;

<*
 One entry of a `RadialMenu`: a label, an optional icon (a glyph or an image) shown above it, whether it can be picked, and
 optional sub-items, which open as a nested pie in place of this level. C3 extension (not in egui).

 Build with `radial_menu_item::new(label)`; a zeroed item (`{ .label = "Cut" }`) is enabled, without icon or
 sub-items. The strings and the sub-item slice are borrowed: they must stay valid while the menu is shown.
*>
struct RadialMenuItem
{
	<* The text in the wedge (and in the centre while hovered). *>
	String label;
	<* A glyph painted above the label ("" for none). *>
	String icon_;
	<* Paint `image_texture` above the label, in place of the glyph. *>
	bool has_image;
	<* The image painted above the label (when `has_image`). *>
	TextureId image_texture;
	<* The size of the image (points, at full scale: it shrinks with the open animation). *>
	Vec2 image_size;
	<* Not pickable: painted greyed out, skipped by the arrow keys. *>
	bool disabled;
	<* Picking this item opens these as a nested pie instead (empty: a plain item). *>
	RadialMenuItem[] sub_items_;
}

<* A glyph painted above the label. C3 extension (not in egui). *>
fn RadialMenuItem RadialMenuItem.icon(self, String icon) { self.icon_ = icon; return self; }
<*
 An image painted above the label, `size` points at full scale, in place of the `icon` glyph. It is scaled and
 faded with the open animation, and dimmed while the item is disabled. C3 extension (not in egui).
*>
fn RadialMenuItem RadialMenuItem.image(self, TextureId texture, Vec2 size)
{
	self.has_image = true;
	self.image_texture = texture;
	self.image_size = size;
	return self;
}
<* Can the item be picked? Default: `true`. C3 extension (not in egui). *>
fn RadialMenuItem RadialMenuItem.enabled(self, bool enabled) { self.disabled = !enabled; return self; }
<* Picking this item opens `items` as a nested pie (borrowed). C3 extension (not in egui). *>
fn RadialMenuItem RadialMenuItem.sub_items(self, RadialMenuItem[] items) { self.sub_items_ = items; return self; }
<* Does picking this item open a nested pie? C3 extension (not in egui). *>
fn bool RadialMenuItem.has_sub_items(&self) => self.sub_items_.len > 0;

<* How an open `RadialMenu` is confirmed. C3 extension (not in egui). *>
enum RadialMenuMode : char
{
	<* Opened with `open_at` (or a nested pie): a primary click picks, a click in the dead zone goes back / cancels. *>
	CLICK_TO_PICK,
	<* Opened by holding a pointer button: releasing it picks the hovered item, or cancels in the dead zone. *>
	HOLD_BUTTON,
	<* Opened by holding a key: releasing it picks the hovered item, or cancels in the dead zone. *>
	HOLD_KEY,
}

<* The state of a `RadialMenu`, kept in egui memory under the menu's id. C3 extension (not in egui). *>
struct RadialMenuState
{
	<* Is the menu open? *>
	bool open;
	<* How it is confirmed. *>
	RadialMenuMode mode;
	<* The held button (`HOLD_BUTTON`). *>
	PointerButton button;
	<* The held key (`HOLD_KEY`). *>
	Key key;
	<* Where it was opened (before moving it inwards to fit on screen). *>
	Pos2 open_pos;
	<* The pass it was opened in: the click that opened a click menu is not a pick. *>
	ulong opened_pass;
	<* `CLICK_TO_PICK`: a primary press happened while open (so its release is a click on the menu). *>
	bool press_seen;
	<* The nested pie shown: the indices of the opened parents, `path[:depth]`. *>
	usz depth;
	usz[RADIAL_MENU_MAX_DEPTH] path;
	<* The selection comes from the arrow keys (until the pointer moves). *>
	bool keyboard;
	<* The item selected by the arrow keys. *>
	usz key_selection;
}

<*
 A radial (pie) menu. C3 extension (not in egui).

 Opened explicitly with `open_at`, or by holding a pointer button (`open_on_press`, `open_on_secondary_press`) or a
 key (`hold_key`), at the pointer. `show` runs it every frame (also while closed, so that it can open and animate)
 and reports what was picked. The state is kept in egui memory under `id`.

 Styling framework (C3 extension): the ring is a `radial_menu` (a sub-kind of `popup`), each wedge a
 `radial_menu_item` (a sub-kind of `menu_item`, so `menu_item` and `button` rules apply too; the hovered wedge is
 `:hover:selected`) and the disc in the middle a `radial_menu_center` (a sub-kind of `popup`; `:active` while an
 item is hovered).
*>
struct RadialMenu
{
	<* Identifies the menu: its state, its layer and its widgets. *>
	Id id;
	<* The radius of the dead zone (and the centre circle). *>
	float inner_radius_;
	<* The outer radius of the ring. *>
	float radius_;
	<* Distance kept from the screen edges. *>
	float margin_;
	<* Is `open_button_` set? *>
	bool has_open_button;
	<* Pressing this button opens the menu in hold mode. *>
	PointerButton open_button_;
	<* Is `hold_key_` set? *>
	bool has_hold_key;
	<* Pressing this key opens the menu in hold mode. *>
	Key hold_key_;
	<* Is `trigger_rect_` set? *>
	bool has_trigger_rect;
	<* The button / key only opens the menu while the pointer is in here. *>
	Rect trigger_rect_;
	<* The arrow keys select the nearest wedge; Enter / Space pick it. *>
	bool arrow_keys_;
	<* The name of the menu for screen readers. *>
	String accessible_name_;
}

<* The radius of the dead zone in the middle, where nothing is selected (also the centre circle). Default: 28. C3 extension (not in egui). *>
fn RadialMenu RadialMenu.inner_radius(self, float r) { self.inner_radius_ = r; return self; }
<* The outer radius of the ring of items. Default: 110. C3 extension (not in egui). *>
fn RadialMenu RadialMenu.radius(self, float r) { self.radius_ = r; return self; }
<* The distance kept between the ring and the screen edges when the centre is moved inwards. Default: 4. C3 extension (not in egui). *>
fn RadialMenu RadialMenu.margin(self, float m) { self.margin_ = m; return self; }
<*
 Open the menu at the pointer when `button` is pressed (in `trigger_rect`, if set), in hold mode: releasing the
 button picks the hovered item, or cancels in the dead zone. C3 extension (not in egui).
*>
fn RadialMenu RadialMenu.open_on_press(self, PointerButton button) { self.has_open_button = true; self.open_button_ = button; return self; }
<* `open_on_press(SECONDARY)`: hold the right mouse button. C3 extension (not in egui). *>
fn RadialMenu RadialMenu.open_on_secondary_press(self) => self.open_on_press(SECONDARY);
<*
 Open the menu at the pointer (or the screen centre without one) when `key` is pressed, in hold mode: releasing
 the key picks the hovered item, or cancels in the dead zone. C3 extension (not in egui).
*>
fn RadialMenu RadialMenu.hold_key(self, Key key) { self.has_hold_key = true; self.hold_key_ = key; return self; }
<* Only open on the button / key while the pointer is in `rect` (e.g. a widget's rect). C3 extension (not in egui). *>
fn RadialMenu RadialMenu.trigger_rect(self, Rect rect) { self.has_trigger_rect = true; self.trigger_rect_ = rect; return self; }
<* Let the arrow keys select the nearest wedge (Enter / Space pick it). Default: `true`. C3 extension (not in egui). *>
fn RadialMenu RadialMenu.arrow_keys(self, bool on) { self.arrow_keys_ = on; return self; }
<* The name of the menu for screen readers. Default: "Radial menu". C3 extension (not in egui). *>
fn RadialMenu RadialMenu.accessible_name(self, String name) { self.accessible_name_ = name; return self; }

<* The menu's state in egui memory (created closed). C3 extension (not in egui). *>
fn RadialMenuState* RadialMenu.state(&self, Context* ctx) => ctx.memory().data.get_or_default(self.id, RadialMenuState);

<* Open (or re-open) the menu centred on `pos`, in click mode: a primary click picks. C3 extension (not in egui). *>
fn void RadialMenu.open_at(&self, Context* ctx, Pos2 pos)
{
	RadialMenuState* st = self.state(ctx);
	*st = { .open = true, .mode = CLICK_TO_PICK, .open_pos = pos, .opened_pass = ctx.frame_nr };
}

<* Close the menu without picking anything. C3 extension (not in egui). *>
fn void RadialMenu.close(&self, Context* ctx) => self.state(ctx).open = false;

<* Is the menu open? C3 extension (not in egui). *>
fn bool RadialMenu.is_open(&self, Context* ctx)
{
	RadialMenuState* st = ctx.memory().data.get(self.id, RadialMenuState);
	return st && st.open;
}

<* The centre the menu is drawn at when opened at `pos`: moved inwards to keep the ring on screen. C3 extension (not in egui). *>
fn Pos2 RadialMenu.fitted_center(&self, Context* ctx, Pos2 pos) => radial_menu::fit_center(pos, self.radius_ + self.margin_, ctx.content_rect());

<* What a `RadialMenu` did this frame. C3 extension (not in egui). *>
struct RadialMenuResponse
{
	<* The response of the menu's area (covering the screen while open). *>
	Response response;
	<* Is the menu open after this frame? *>
	bool is_open;
	<* Was the menu closed this frame without a pick (Escape, release / click in the dead zone, release on a disabled item)? *>
	bool cancelled;
	<* Was an item picked this frame? *>
	bool has_picked;
	<* The picked item: the indices from the top-level items down to it (`path_[:path_len]`). *>
	usz[RADIAL_MENU_MAX_DEPTH + 1] path_;
	usz path_len;
	<* Is an item hovered (or selected by the arrow keys)? *>
	bool has_hovered;
	<* The hovered item, an index into the items of the level shown. *>
	usz hovered_;
	<* How deep the level shown is (0: the top-level items). *>
	usz depth;
	<* The centre the menu is drawn at (after moving it to fit on screen). *>
	Pos2 center;
}

<*
 The index of the picked item in its own level (the last of `picked_path`). C3 extension (not in egui).
 @return? NOT_FOUND
*>
fn usz? RadialMenuResponse.picked(&self)
{
	if (!self.has_picked) return NOT_FOUND~;
	return self.path_[self.path_len - 1];
}
<* The path to the picked item: indices from the top-level items down (empty: nothing picked). Valid while `self` is. C3 extension (not in egui). *>
fn usz[] RadialMenuResponse.picked_path(&self) => self.has_picked ? self.path_[:self.path_len] : {};
<*
 The hovered item (or the one selected by the arrow keys), an index into the level shown. C3 extension (not in egui).
 @return? NOT_FOUND
*>
fn usz? RadialMenuResponse.hovered(&self)
{
	if (!self.has_hovered) return NOT_FOUND~;
	return self.hovered_;
}

<* The items of the level the state shows; drops levels that no longer exist (the items changed). *>
fn RadialMenuItem[] radial_level(RadialMenuItem[] items, RadialMenuState* st) @private
{
	RadialMenuItem[] level = items;
	for (usz d = 0; d < st.depth; d++)
	{
		usz i = st.path[d];
		if (i >= level.len || !level[i].has_sub_items())
		{
			st.depth = d;
			break;
		}
		level = level[i].sub_items_;
	}
	return level;
}

<* Was `key` pressed this frame (not a key repeat)? *>
fn bool radial_key_pressed_once(InputState* input, Key key) @private
{
	foreach (&e : input.events)
	{
		if (e.kind == KEY && e.key.key == key && e.key.pressed && !e.key.repeat) return true;
	}
	return false;
}

<* The direction of the arrow keys pressed this frame (with the other arrows held), or zero. *>
fn Vec2 radial_arrow_direction(InputState* input) @private
{
	Key[4] keys = { ARROW_LEFT, ARROW_RIGHT, ARROW_UP, ARROW_DOWN };
	Vec2[4] dirs = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } };
	bool any_pressed;
	foreach (k : keys) any_pressed |= input.key_pressed(k);
	if (!any_pressed) return {};
	Vec2 dir;
	foreach (i, k : keys)
	{
		if (input.key_pressed(k) || input.key_down(k))
		{
			dir += dirs[i];
			input.consume_key({}, k);
		}
	}
	return dir;
}

<* The enabled item whose mid-angle is nearest to the direction `dir`. *>
fn usz? radial_nearest_enabled(RadialMenuItem[] level, Vec2 dir) @private
{
	if (dir == (Vec2){}) return NOT_FOUND~;
	float want = math::atan2(dir.y, dir.x);
	float best = float::inf;
	usz? found = NOT_FOUND~;
	foreach (usz i, &item : level)
	{
		if (item.disabled) continue;
		float d = math::abs(radial_menu::angle_difference(radial_menu::mid_angle(i, level.len), want));
		if (d < best - 1e-4f)
		{
			best = d;
			found = i;
		}
	}
	return found;
}

<* Everything the area's contents need to draw a frame of the menu. *>
struct RadialMenuDraw @private
{
	RadialMenu* menu;
	RadialMenuItem[] level;
	RadialMenuItem* parent;  // the item whose sub-items are shown (null at the top level)
	usz depth;
	Pos2 center;
	float scale;  // 0..1, the open/close animation
	bool has_hovered;
	usz hovered;
	bool interactive;  // open (not fading out)
}

<*
 Run the menu for this frame: open it on its trigger, follow the pointer (and arrow keys), pick or cancel, and
 draw it on a foreground layer with an open / close scale-and-fade animation. Call it every frame, also while
 the menu is closed. `items` (and their sub-items) are borrowed for the call. C3 extension (not in egui).
*>
fn RadialMenuResponse RadialMenu.show(&self, Context* ctx, RadialMenuItem[] items)
{
	RadialMenuResponse resp = {};
	RadialMenuState* st = self.state(ctx);
	InputState* input = ctx.input();
	PointerState* p = &input.pointer;

	// 1. Open on the trigger.
	if (!st.open)
	{
		Pos2? pointer = p.latest_pos();
		bool in_trigger = !self.has_trigger_rect || (@ok(pointer) && self.trigger_rect_.contains(pointer!!));
		if (self.has_open_button && p.button_pressed(self.open_button_) && @ok(pointer) && in_trigger)
		{
			*st = { .open = true, .mode = HOLD_BUTTON, .button = self.open_button_, .open_pos = pointer!!,
			        .opened_pass = ctx.frame_nr };
		}
		else if (self.has_hold_key && radial_key_pressed_once(input, self.hold_key_) && in_trigger)
		{
			*st = { .open = true, .mode = HOLD_KEY, .key = self.hold_key_, .open_pos = pointer ?? ctx.content_rect().center(),
			        .opened_pass = ctx.frame_nr };
		}
	}

	RadialMenuItem[] level = radial_level(items, st);
	Pos2 center = self.fitted_center(ctx, st.open_pos);
	resp.center = center;

	// 2. While open: hover, then pick or cancel.
	bool has_hovered;
	usz hovered;
	if (st.open)
	{
		if (self.arrow_keys_)
		{
			if (try i = radial_nearest_enabled(level, radial_arrow_direction(input)))
			{
				st.keyboard = true;
				st.key_selection = i;
			}
			if (p.delta != (Vec2){}) st.keyboard = false;
		}
		if (st.keyboard && st.key_selection < level.len)
		{
			has_hovered = true;
			hovered = st.key_selection;
		}
		else if (try pos = p.latest_pos())
		{
			if (try i = radial_menu::item_at(pos - center, level.len, self.inner_radius_))
			{
				has_hovered = true;
				hovered = i;
			}
		}

		// What happened: `activate` picks the hovered item (or opens its sub-pie); `back` goes up a level or cancels.
		bool activate;
		bool back;
		bool cancel;
		bool click_mode = st.mode == CLICK_TO_PICK;
		usz accesskit_click;
		bool has_accesskit_click;
		foreach (usz i, &item : level)
		{
			if (input.has_accesskit_action_request(radial_menu::item_id(self.id, st.depth, i), CLICK))
			{
				has_accesskit_click = true;
				accesskit_click = i;
			}
		}
		if (input.consume_key({}, ESCAPE))
		{
			cancel = true;
		}
		else if (has_accesskit_click)
		{
			has_hovered = true;
			hovered = accesskit_click;
			activate = true;
			click_mode = true;
		}
		else if (self.arrow_keys_ && has_hovered && (input.consume_key({}, ENTER) || input.consume_key({}, SPACE)))
		{
			activate = true;
			click_mode = true;
		}
		else
		{
			switch (st.mode)
			{
				case HOLD_BUTTON:
					if (!p.button_down(st.button))
					{
						activate = has_hovered;
						cancel = !has_hovered;
					}
				case HOLD_KEY:
					if (!input.key_down(st.key))
					{
						activate = has_hovered;
						cancel = !has_hovered;
					}
				case CLICK_TO_PICK:
					if (ctx.frame_nr == st.opened_pass) break;
					if (p.secondary_pressed())
					{
						cancel = true;
						break;
					}
					if (p.primary_pressed()) st.press_seen = true;
					if (st.press_seen && p.primary_released())
					{
						st.press_seen = false;
						activate = has_hovered;
						back = !has_hovered;
					}
			}
		}

		if (activate)
		{
			RadialMenuItem* item = &level[hovered];
			if (item.disabled)
			{
				// A click on a disabled item does nothing; releasing a hold over one closes the menu.
				cancel = !click_mode;
			}
			else if (item.has_sub_items() && st.depth < RADIAL_MENU_MAX_DEPTH)
			{
				st.path[st.depth] = hovered;
				st.depth++;
				st.mode = CLICK_TO_PICK;  // the button / key may be up now: the nested pie is clicked
				st.press_seen = false;
				st.keyboard = false;
				st.opened_pass = ctx.frame_nr;
				level = item.sub_items_;
				has_hovered = false;
			}
			else if (!item.has_sub_items())
			{
				resp.has_picked = true;
				resp.path_[:st.depth] = st.path[:st.depth];
				resp.path_[st.depth] = hovered;
				resp.path_len = st.depth + 1;
				st.open = false;
			}
		}
		if (back)
		{
			if (st.depth > 0)
			{
				st.depth--;
				st.keyboard = false;
				level = radial_level(items, st);
				has_hovered = false;
			}
			else
			{
				cancel = true;
			}
		}
		if (cancel)
		{
			st.open = false;
			resp.cancelled = true;
		}
	}
	resp.is_open = st.open;
	resp.has_hovered = st.open && has_hovered;
	resp.hovered_ = hovered;
	resp.depth = st.depth;

	// 3. Draw (also while fading out).
	float t = ctx.animate_bool_with_time(self.id.with("__radial_open"), st.open, ctx.style.animation_time);
	if (!st.open && t <= 0.0f) return resp;

	RadialMenuItem* parent = null;
	if (st.depth > 0)
	{
		RadialMenuItem[] up = items;
		for (usz d = 0; d < st.depth - 1; d++) up = up[st.path[d]].sub_items_;
		parent = &up[st.path[st.depth - 1]];
	}
	RadialMenuDraw draw = { self, level, parent, st.depth, center, easing::cubic_out(t), resp.has_hovered, hovered, st.open };
	Rect screen = ctx.content_rect();
	InnerResponse ir = area::new(self.id)
		.kind(MENU)
		.role(MENU)
		.accessible_name(self.accessible_name_)
		.order(FOREGROUND)
		.fixed_pos(screen.min)
		.default_size(screen.size())
		.constrain(false)
		.fade_in(false)
		.sense(SENSE_HOVER)
		.interactable(st.open)
		.show(ctx, &radial_menu_contents, &draw);
	resp.response = ir.response;
	if (st.open) ctx.request_repaint();
	return resp;
}

<* The contents of the menu's area: the backdrop that takes the input, the ring, the items and their AccessKit nodes. *>
fn void radial_menu_contents(Ui* ui, void* user) @private
{
	RadialMenuDraw* d = user;
	RadialMenu* m = d.menu;
	Rect screen = ui.ctx.content_rect();
	if (d.interactive) ui.allocate_rect(screen, SENSE_CLICK_AND_DRAG);  // block the UI below while open

	float s = emath::lerp(0.6f, 1.0f, d.scale);
	ui.multiply_opacity(d.scale);
	float r_in = m.inner_radius_ * s;
	float r_out = m.radius_ * s;
	float mid = 0.5f * (r_in + r_out);
	float width = r_out - r_in;
	Pos2 c = d.center;
	Visuals* v = &ui.style.visuals;

	// The ring (styled as a `radial_menu`, a sub-kind of `popup`).
	WidgetVisuals ring = { .bg_fill = v.window_fill, .weak_bg_fill = v.window_fill, .bg_stroke = v.window_stroke,
	                       .fg_stroke = { 1.0f, v.text_color() } };
	ui.style_look(RADIAL_MENU, m.id.with("__radial_ring"), &ring);
	// Circle strokes are painted outside their radius (as in egui), so the band from `r_in` to `r_out` is a
	// `width`-wide stroke of the inner circle.
	ui.painter.circle_stroke(c, r_in, stroke::new(width, ring.bg_fill));
	// The rim: a thin circle of the border colour, always `RADIAL_MENU_RIM_WIDTH` wide (the theme's border width
	// does not thicken it).
	ui.painter.circle_stroke(c, r_out, stroke::new(RADIAL_MENU_RIM_WIDTH, ring.bg_stroke.color));

	usz n = d.level.len;
	float step = n ? (float)math::PI * 2.0f / (float)n : 0.0f;
	FontId font = ui.style.body_font();
	foreach (usz i, &item : d.level)
	{
		bool hovered = d.has_hovered && d.hovered == i;
		float a = radial_menu::mid_angle(i, n);
		Vec2 dir = { math::cos(a), math::sin(a) };
		Pos2 label_pos = c + dir * mid;

		// The item (styled as a `radial_menu_item`, a sub-kind of `menu_item`; its states: hover, selected (the hovered wedge), disabled).
		WidgetVisuals iv = { .bg_fill = hovered && !item.disabled ? v.selection.bg_fill : color32::TRANSPARENT,
		                     .fg_stroke = { 1.0f, item.disabled ? v.weak_text_color() : hovered ? v.selection.stroke.color : v.text_color() } };
		iv.weak_bg_fill = iv.bg_fill;
		ui.style_look(RADIAL_MENU_ITEM, radial_menu::item_id(m.id, d.depth, i), &iv, {},
		              { .hovered = hovered, .selected = hovered, .disabled = item.disabled });
		if (iv.bg_fill.a > 0) radial_arc(ui, c, mid, width, a - 0.5f * step, a + 0.5f * step, iv.bg_fill);
		if (n > 1)
		{
			float b = a - 0.5f * step;
			Vec2 bd = { math::cos(b), math::sin(b) };
			ui.painter.line_segment(c + bd * r_in, c + bd * r_out, ring.bg_stroke);
		}

		// Icon (an image or a glyph) above the label, both centred on the wedge's mid-angle.
		Color32 text_color = iv.fg_stroke.color;
		Galley* g = ui.painter.layout_no_wrap(item.label, font, text_color);
		Rect label_rect;
		if (item.has_image)
		{
			Vec2 isize = item.image_size * s;
			float h = 0.5f * (g.size().y + isize.y);
			Rect ir = emath::CENTER_CENTER.anchor_size(label_pos - (Vec2){ 0, 0.5f * h }, isize);
			Color32 tint = item.disabled ? color32::WHITE.gamma_multiply(0.4f) : color32::WHITE;
			ui.painter.image(item.image_texture, ir, rect::from_min_max({ 0, 0 }, { 1, 1 }), tint);
			label_rect = emath::CENTER_CENTER.anchor_size(label_pos + (Vec2){ 0, 0.5f * h }, g.size());
			ui.painter.galley(label_rect.min - g.rect.min, g, text_color);
			label_rect = label_rect.union_(ir);
		}
		else if (item.icon_.len)
		{
			Galley* gi = ui.painter.layout_no_wrap(item.icon_, font, text_color);
			float h = 0.5f * (g.size().y + gi.size().y);
			Rect ir = emath::CENTER_CENTER.anchor_size(label_pos - (Vec2){ 0, 0.5f * h }, gi.size());
			ui.painter.galley(ir.min - gi.rect.min, gi, text_color);
			label_rect = emath::CENTER_CENTER.anchor_size(label_pos + (Vec2){ 0, 0.5f * h }, g.size());
			ui.painter.galley(label_rect.min - g.rect.min, g, text_color);
			label_rect = label_rect.union_(ir);
		}
		else
		{
			label_rect = emath::CENTER_CENTER.anchor_size(label_pos, g.size());
			ui.painter.galley(label_rect.min - g.rect.min, g, text_color);
		}

		// A small outward triangle marks items that open a nested pie.
		if (item.has_sub_items())
		{
			Vec2 side = { -dir.y, dir.x };
			Pos2 tip = c + dir * (r_out - 3.0f * s);
			Pos2[3] tri = { tip, tip - dir * 5.0f * s + side * 4.0f * s, tip - dir * 5.0f * s - side * 4.0f * s };
			ui.painter.convex_polygon(&tri, text_color, stroke::NONE);
		}

		// The item's AccessKit node: a menu item named by its label.
		if (d.interactive)
		{
			Response r = ui.interact(label_rect, radial_menu::item_id(m.id, d.depth, i), SENSE_CLICK);
			r.widget_info_of(widget_info::labeled(MENU_ITEM, !item.disabled, item.label));
		}
	}

	// The centre: the hovered item's label, else the parent's (dimmed) in a nested pie.
	WidgetVisuals cv = { .bg_fill = v.extreme_bg_color, .weak_bg_fill = v.extreme_bg_color, .bg_stroke = v.window_stroke,
	                     .fg_stroke = { 1.0f, v.strong_text_color() } };
	ui.style_look(RADIAL_MENU_CENTER, m.id.with("__radial_center"), &cv, {}, { .active = d.has_hovered });
	ui.painter.circle(c, math::max(r_in - 2.0f * s, 1.0f), cv.bg_fill, cv.bg_stroke);
	if (d.has_hovered && d.hovered < n)
	{
		ui.painter.text(c, emath::CENTER_CENTER, d.level[d.hovered].label, font, cv.fg_stroke.color);
	}
	else if (d.parent)
	{
		ui.painter.text(c, emath::CENTER_CENTER, d.parent.label, font, v.weak_text_color());
	}
}

<* Fill the ring sector from angle `a0` to `a1` (radians) as a thick arc: a polyline at radius `mid`, `width` wide. *>
fn void radial_arc(Ui* ui, Pos2 c, float mid, float width, float a0, float a1, Color32 fill) @private
{
	const int MAX_SEGMENTS = 64;
	int segments = (int)math::ceil((a1 - a0) / ((float)math::PI / 32.0f));
	segments = math::clamp(segments, 2, MAX_SEGMENTS);
	Pos2[MAX_SEGMENTS + 1] points;
	for (int k = 0; k <= segments; k++)
	{
		float a = a0 + (a1 - a0) * (float)k / (float)segments;
		points[k] = c + (Vec2){ math::cos(a), math::sin(a) } * mid;
	}
	ui.painter.line(points[:segments + 1], stroke::new(width, fill));
}

<* Constructors and geometry of `RadialMenu`. C3 extension (not in egui). *>
module egui::radial_menu;
import egui, emath, std::math @norecurse;

<* The angle (radians, screen coordinates: y down, so increasing angles go clockwise) of item 0: straight up. *>
const float START_ANGLE = -(float)math::PI / 2.0f;

<*
 A closed radial menu with the id `id` (its state, layer and widgets). Open it with `open_at`, `open_on_press` /
 `open_on_secondary_press` or `hold_key`. C3 extension (not in egui).
*>
fn RadialMenu new(Id id)
	=> { .id = id, .inner_radius_ = 28.0f, .radius_ = 110.0f, .margin_ = 4.0f, .arrow_keys_ = true, .accessible_name_ = "Radial menu" };

<* The id of item `i` of the level `depth` deep (its AccessKit node). C3 extension (not in egui). *>
fn Id item_id(Id menu, usz depth, usz i) => menu.with("__radial_item").with_int(depth).with_int(i);

<* The mid-angle (radians) of item `i` of `n`: item 0 at the top, then clockwise. C3 extension (not in egui). *>
fn float mid_angle(usz i, usz n) => START_ANGLE + (float)math::PI * 2.0f * (float)i / (float)n;

<* `a - b` wrapped into [-π, π). C3 extension (not in egui). *>
fn float angle_difference(float a, float b)
{
	float tau = (float)math::PI * 2.0f;
	float d = a - b + (float)math::PI;
	d -= tau * math::floor(d / tau);
	return d - (float)math::PI;
}

<*
 The item of `n` in the direction `offset` from the centre: each item owns the wedge of `2π / n` around its
 mid-angle. Nothing within `inner_radius` (the dead zone). C3 extension (not in egui).
 @return? NOT_FOUND
*>
fn usz? item_at(Vec2 offset, usz n, float inner_radius)
{
	if (n == 0 || offset.length() < inner_radius) return NOT_FOUND~;
	float tau = (float)math::PI * 2.0f;
	float step = tau / (float)n;
	float a = math::atan2(offset.y, offset.x) - START_ANGLE + 0.5f * step;
	a -= tau * math::floor(a / tau);
	usz i = (usz)(a / step);
	return i >= n ? 0 : i;  // a rounding of `a` up to `tau` wraps to item 0
}

<*
 Move `pos` inwards so that a circle of `radius` around it fits in `screen` (centred on an axis where it cannot
 fit). C3 extension (not in egui).
*>
fn Pos2 fit_center(Pos2 pos, float radius, Rect screen)
{
	Pos2 out = pos;
	for (int axis = 0; axis < 2; axis++)
	{
		float lo = screen.min[axis] + radius;
		float hi = screen.max[axis] - radius;
		out[axis] = lo > hi ? 0.5f * (screen.min[axis] + screen.max[axis]) : math::clamp(pos[axis], lo, hi);
	}
	return out;
}

<* Is the menu `id` open? C3 extension (not in egui). *>
fn bool is_open(Context* ctx, Id id) => new(id).is_open(ctx);

<* Constructors of `RadialMenuItem`. C3 extension (not in egui). *>
module egui::radial_menu_item;
import egui;

<* An enabled item labelled `label` (borrowed), without icon or sub-items. C3 extension (not in egui). *>
fn RadialMenuItem new(String label) => { .label = label };
