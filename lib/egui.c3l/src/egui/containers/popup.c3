<*
 Popups (egui/src/containers/popup.rs): a floating Area next to a widget (or the pointer), open while
 remembered in Memory (`open_memory`), a bool (`open_bool`) or always (`open`).
 Menus are in menu.c3, tooltips in tooltip.c3.

   Response r = ui.button("Open popup");
   popup::from_toggle_button_response(&r).show(fn (Ui* ui, void* d) { ui.label("Hi!"); });

   popup::context_menu(&response).show(fn (Ui* ui, void* d) {
       if (ui.button("Close").clicked()) ui.close();
   });

 Only one popup is open (remembered in Memory) at a time; sub-menus are tracked by their menu's `MenuState`.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse, std::collections::list;

<* Narrowest width of a menu or popup list shown by `show_popup_at` (wider items still grow it). *>
const float POPUP_MIN_WIDTH = 150.0f;

<* `Popup.show`: the popup is not open, so its contents did not run (Rust returns `None`). *>
excuse POPUP_CLOSED;

<* A closure plus its user data, for passing through another closure's user pointer. *>
struct UiCall
{
	UiFn add_contents;  // the closure
	void* user;  // its user data
	float min_width;  // width of the widget the popup belongs to
	bool justified;  // stretch items to the full width
}

// ---------------------------------------------------------------------------
// PopupAnchor, PopupCloseBehavior, SetOpenCommand, PopupKind

<* The variant of a `PopupAnchor`. *>
enum PopupAnchorKind : char
{
	<* Show the popup relative to some parent `Rect`, e.g. the widget (Rust: `ParentRect(Rect)`). *>
	PARENT_RECT,
	<* Show the popup relative to the mouse pointer, following it (Rust: `Pointer`). *>
	POINTER,
	<*
	 Remember the mouse position and show the popup relative to that (like a context menu)
	 (Rust: `PointerFixed`).
	*>
	POINTER_FIXED,
	<* Show the popup relative to a specific position (Rust: `Position(Pos2)`). *>
	POSITION,
}

<*
 What should we anchor the popup to? Rust: `egui::PopupAnchor` (an enum with data).

 The final position for the popup is calculated based on `RectAlign` and can be customized with
 `Popup.align` and `Popup.align_alternatives`. `PopupAnchor` is the parent rect of `RectAlign`.

 For `POINTER`, `POINTER_FIXED` and `POSITION` the rect is derived via `rect::from_pos` (so a zero-sized rect
 at the given position). The rect should be in global coordinates; `popup_anchor::from_response` does this
 conversion automatically.
*>
struct PopupAnchor
{
	PopupAnchorKind kind;  // the variant
	Rect rect_;  // PARENT_RECT
	Pos2 pos;  // POSITION
}

<*
 Get the rect the popup should be shown relative to (a zero-sized rect for `POINTER`, `POINTER_FIXED`
 and `POSITION`). Rust: `PopupAnchor::rect`.
 @return? NOT_FOUND : "the pointer is not over the window (POINTER), or the popup has no remembered position"
*>
fn Rect? PopupAnchor.rect(self, Id popup_id, Context* ctx)
{
	switch (self.kind)
	{
		case PARENT_RECT: return self.rect_;
		case POINTER: return rect::from_pos(ctx.pointer_hover_pos()) ?? NOT_FOUND~;
		case POINTER_FIXED: return rect::from_pos(popup::position_of_id(ctx, popup_id)) ?? NOT_FOUND~;
		case POSITION: return rect::from_pos(self.pos);
	}
}

<* Determines a popup's close behavior (when it closes by itself). Rust: `PopupCloseBehavior`. *>
enum PopupCloseBehavior : char
{
	<* Popup will be closed on click anywhere, inside or outside the popup. It is used in `ComboBox` and in menus. *>
	CLOSE_ON_CLICK,
	<* Popup will be closed if the click happened somewhere else but in the popup's body (e.g. a color picker). *>
	CLOSE_ON_CLICK_OUTSIDE,
	<* Clicks will be ignored. Popup might be closed manually by calling `popup::close_all` or by pressing the escape button. *>
	IGNORE_CLICKS,
}

<*
 How `Popup.open_memory` changes the open state in Memory. Rust: `egui::SetOpenCommand`
 (`Bool(false)` = CLOSE, `Bool(true)` = OPEN, `Toggle` = TOGGLE).
*>
enum SetOpenCommand : char
{
	<* Set the open state to closed (Rust: `SetOpenCommand::Bool(false)`). *>
	CLOSE,
	<* Set the open state to open (Rust: `SetOpenCommand::Bool(true)`). *>
	OPEN,
	<* Toggle the open state (Rust: `SetOpenCommand::Toggle`). *>
	TOGGLE,
}

<* How do we determine if the popup should be open or closed. Rust: the private `popup::OpenKind`. *>
enum PopupOpenKind : char
{
	<* Always open. *>
	OPEN,
	<* Always closed. *>
	CLOSED,
	<* Open if the bool is true (`*open_bool_`). *>
	BOOL,
	<* Store the open state via `Memory`. *>
	MEMORY,
}

<* Is the popup a popup, tooltip or menu? (Decides its paint order and UiKind.) Rust: `egui::PopupKind`. *>
enum PopupKind : char
{
	POPUP,    // a plain popup
	TOOLTIP,  // a tooltip
	MENU,     // a menu
}

<* Returns the order to be used with this kind. Rust: `PopupKind::order`. *>
fn Order PopupKind.order(self) => self == TOOLTIP ? TOOLTIP : FOREGROUND;
<* The UiKind of the popup's contents. Rust: `From<PopupKind> for UiKind`. *>
fn UiKind PopupKind.to_ui_kind(self)
{
	switch (self)
	{
		case POPUP: return POPUP;
		case TOOLTIP: return TOOLTIP;
		case MENU: return MENU;
	}
}

// ---------------------------------------------------------------------------
// Popup

<*
 A popup container: next to a widget, the pointer or a position. It closes on Escape and on clicks, depending
 on `close_behavior`. Rust: `egui::Popup`.

   popup::from_response(&response).close_behavior(CLOSE_ON_CLICK_OUTSIDE).show(fn (Ui* ui, void* d) { ... }, d);
*>
struct Popup
{
	Context* ctx;  // the context (Rust: `Popup::ctx`)
	Id id_;  // the popup's id in Memory (and its Area's id)
	PopupAnchor anchor_;  // what it is placed next to
	RectAlign rect_align;  // preferred placement
	bool has_alternative_aligns;  // is `alternative_aligns` set (else: symmetries and `rect_align::MENU_ALIGNS`)
	RectAlign[] alternative_aligns;  // placements to try if the preferred one does not fit (borrowed)
	LayerId layer_id;  // the layer of the widget the popup belongs to
	PopupOpenKind open_kind;  // how it decides whether it is open
	bool* open_bool_;  // BOOL: the flag
	bool has_set_open;  // MEMORY: is `set_open` set
	SetOpenCommand set_open;  // MEMORY: change the open state in `show`
	PopupCloseBehavior close_behavior_;  // when it closes by itself
	bool has_info;  // is `info_` set
	UiStackInfo info_;  // UiStackInfo of the contents (default: from `kind`, with a MenuConfig tag)
	PopupKind kind_;  // popup, tooltip or menu
	float gap_;  // between the anchor and the popup
	bool has_width;  // is `width_` set
	float width_;  // width of the contents (Area default width)
	bool sizing_pass_;  // force a sizing pass
	Sense sense_;  // what the popup area senses
	bool interactable_;  // does it receive input
	Layout layout_;  // layout of the contents
	bool has_frame;  // is `frame_` set (else `frame::popup`)
	Frame frame_;
	StyleModifier style_;  // applied to the contents' style
	bool has_anchor_widget;  // is `anchor_widget_` set
	Id anchor_widget_;  // the widget the popup belongs to
	String accessible_name_;  // name for screen readers (see `Area.accessible_name`)
}

<* Set the kind of the popup. Used for the area's UiKind and `Order`. Rust: `Popup::kind`. *>
fn Popup Popup.kind(self, PopupKind kind) { self.kind_ = kind; return self; }
<* Set the `UiStackInfo` of the popup's `Ui`. Rust: `Popup::info`. *>
fn Popup Popup.info(self, UiStackInfo info) { self.has_info = true; self.info_ = info; return self; }
<*
 Set the `RectAlign` of the popup relative to the `PopupAnchor`. This is the default position (default:
 below, left-aligned), and will be used if it fits. See `Popup.align_alternatives` for more on this.
 Rust: `Popup::align`.
*>
fn Popup Popup.align(self, RectAlign position_align) { self.rect_align = position_align; return self; }
<*
 Set alternative positions to try if the default one (`align`) doesn't fit. Set to an empty slice to always
 use the position you set with `Popup.align`. By default, this will try the alignment's symmetries and then
 `rect_align::MENU_ALIGNS`. The slice is borrowed: keep it alive until `show`.
 Rust: `Popup::align_alternatives`.
*>
fn Popup Popup.align_alternatives(self, RectAlign[] alternatives)
{
	self.has_alternative_aligns = true;
	self.alternative_aligns = alternatives;
	return self;
}
<* Force the popup to be open (true) or closed (false). Rust: `Popup::open`. *>
fn Popup Popup.open(self, bool open) { self.open_kind = open ? OPEN : CLOSED; return self; }
<*
 Store the open state via `Memory`: open while open there; if `has_set`, change the state with `set` first (Rust's `Option<SetOpenCommand>`):
 `popup.open_memory(response.clicked(), TOGGLE)`. Rust: `Popup::open_memory`.
*>
fn Popup Popup.open_memory(self, bool has_set = false, SetOpenCommand set = TOGGLE)
{
	self.open_kind = MEMORY;
	self.has_set_open = has_set;
	self.set_open = set;
	return self;
}
<* Store the open state via a mutable bool: open while `*open`; set to false when the popup closes itself. Rust: `Popup::open_bool`. *>
fn Popup Popup.open_bool(self, bool* open) { self.open_kind = BOOL; self.open_bool_ = open; return self; }
<*
 Set the close behavior of the popup. This has no effect on a popup set with `Popup.open`.
 Rust: `Popup::close_behavior`.
*>
fn Popup Popup.close_behavior(self, PopupCloseBehavior b) { self.close_behavior_ = b; return self; }
<* Show the popup relative to the pointer, following it. Rust: `Popup::at_pointer`. *>
fn Popup Popup.at_pointer(self) { self.anchor_ = { .kind = POINTER }; return self; }
<* Remember the pointer position at the time of opening the popup, and show the popup relative to that. Rust: `Popup::at_pointer_fixed`. *>
fn Popup Popup.at_pointer_fixed(self) { self.anchor_ = { .kind = POINTER_FIXED }; return self; }
<* Show the popup relative to a specific position (its left-top corner with the default align). Rust: `Popup::at_position`. *>
fn Popup Popup.at_position(self, Pos2 pos) { self.anchor_ = { .kind = POSITION, .pos = pos }; return self; }
<* Show the popup relative to the given `PopupAnchor`. Rust: `Popup::anchor`. *>
fn Popup Popup.anchor(self, PopupAnchor anchor) { self.anchor_ = anchor; return self; }
<*
 The widget this popup belongs to. The popup is nested under it in the accessibility tree.
 Set automatically by `popup::from_response` and everything built on it. Rust: `Popup::anchor_widget`.
*>
fn Popup Popup.anchor_widget(self, Id widget_id) { self.has_anchor_widget = true; self.anchor_widget_ = widget_id; return self; }
<* Name the popup in the accessibility tree; see `Area.accessible_name`. Rust: `Popup::accessible_name`. *>
fn Popup Popup.accessible_name(self, String name) { self.accessible_name_ = name; return self; }
<* Set the gap between the anchor and the popup. Rust: `Popup::gap`. *>
fn Popup Popup.gap(self, float gap) { self.gap_ = gap; return self; }
<* Set the frame of the popup (default: `frame::popup`). Rust: `Popup::frame`. *>
fn Popup Popup.frame(self, Frame frame) { self.has_frame = true; self.frame_ = frame; return self; }
<* If `false`, the pointer goes straight through the popup and its widgets to whatever is behind it. Default: `true`. Rust: `Popup::interactable`. *>
fn Popup Popup.interactable(self, bool interactable) { self.interactable_ = interactable; return self; }
<* Set the sense of the popup (default: click). Rust: `Popup::sense`. *>
fn Popup Popup.sense(self, Sense sense) { self.sense_ = sense; return self; }
<* Set the layout of the popup. Rust: `Popup::layout`. *>
fn Popup Popup.layout(self, Layout layout) { self.layout_ = layout; return self; }
<* The width that will be passed to `Area.default_width`. Rust: `Popup::width`. *>
fn Popup Popup.width(self, float width) { self.has_width = true; self.width_ = width; return self; }
<*
 Force the popup's underlying `Area` to run an invisible sizing pass. Default: `false`. Rust: `Popup::sizing_pass`.

 Popups automatically run a sizing pass when they open or reopen. Set this to `true` for one frame when the
 contents of an already open popup change and its cached size may no longer fit. Do not leave it enabled
 continuously, because the popup would remain invisible.
*>
fn Popup Popup.sizing_pass(self, bool sizing_pass) { self.sizing_pass_ = sizing_pass; return self; }
<* Set the id of the Area (default: `popup::default_response_id` of the anchor widget). Rust: `Popup::id`. *>
fn Popup Popup.id(self, Id id) { self.id_ = id; return self; }
<*
 Set the style for the popup contents. Default: `menu_style` for `popup::menu` and `popup::context_menu`,
 none otherwise. Rust: `Popup::style`.
*>
fn Popup Popup.style(self, StyleModifier style) { self.style_ = style; return self; }
<* Stretch the items to the full width (justified top-down layout) or not. An extension of this port. *>
fn Popup Popup.justified(self, bool justified)
{
	self.layout_ = justified ? layout::top_down_justified(MIN) : layout::top_down(MIN);
	return self;
}

<* Get the `Context`. Rust: `Popup::ctx`. *>
fn Context* Popup.get_ctx(&self) => self.ctx;
<* Return the `PopupAnchor` of the popup. Rust: `Popup::get_anchor`. *>
fn PopupAnchor Popup.get_anchor(&self) => self.anchor_;
<*
 Return the anchor rect of the popup. Rust: `Popup::get_anchor_rect`.
 @return? NOT_FOUND : "the anchor is at the pointer and there is no pointer (Rust returns `None`)"
*>
fn Rect? Popup.get_anchor_rect(&self) => self.anchor_.rect(self.id_, self.ctx);
<*
 Get the expected rect the popup will be shown in, from its size last frame. Rust: `Popup::get_popup_rect`.
 @return? NOT_FOUND : "the popup has not been shown yet, or has no anchor"
*>
fn Rect? Popup.get_popup_rect(&self)
{
	Vec2 size = self.get_expected_size()!;
	Rect anchor = self.get_anchor_rect()!;
	return self.get_best_align().align_rect(&anchor, size, self.gap_);
}
<* Get the id of the popup (in Memory). Rust: `Popup::get_id`. *>
fn Id Popup.get_id(&self) => self.id_;
<* Is the popup open? Rust: `Popup::is_open`. *>
fn bool Popup.is_open(&self)
{
	switch (self.open_kind)
	{
		case OPEN: return true;
		case CLOSED: return false;
		case BOOL: return *self.open_bool_;
		case MEMORY: return popup::is_id_open(self.ctx, self.id_);
	}
}
<*
 Get the expected size of the popup (its size last time it was shown). Rust: `Popup::get_expected_size`.
 @return? NOT_FOUND
*>
fn Vec2? Popup.get_expected_size(&self)
{
	AreaState st = area_state::load(self.ctx, self.id_)!;
	if (!st.has_size) return NOT_FOUND~;
	return st.size;
}
<*
 Calculate the best alignment for the popup, based on the last size and screen rect: the first placement
 that fits, `align` then the alternatives. Rust: `Popup::get_best_align`.
*>
fn RectAlign Popup.get_best_align(&self)
{
	Vec2 expected = self.get_expected_size() ?? (Vec2){ self.has_width ? self.width_ : 0.0f, 0.0f };
	Rect? anchor = self.anchor_.rect(self.id_, self.ctx);
	if (catch anchor) return self.rect_align;
	List{RectAlign} aligns;
	aligns.init(tmem);
	aligns.push(self.rect_align);
	if (self.has_alternative_aligns)
	{
		foreach (a : self.alternative_aligns) aligns.push(a);
	}
	else
	{
		foreach (a : self.rect_align.symmetries()) aligns.push(a);
		foreach (a : rect_align::MENU_ALIGNS) aligns.push(a);
	}
	return rect_align::find_best_align(aligns.array_view(), self.ctx.content_rect(), anchor, self.gap_, expected) ?? rect_align::DEFAULT;
}

<* What `Popup.show` passes through the Area's user pointer. *>
struct PopupShowCall @private
{
	Popup* popup;
	UiFn add_contents;
	void* user;
}

<*
 Show the popup if it is open and handle closing it. `inner` of the result is `user`. Rust: `Popup::show`.
 @return? POPUP_CLOSED
*>
fn InnerResponse? Popup.show(&self, UiFn add_contents, void* user = null) @maydiscard
{
	Context* ctx = self.ctx;
	Id id = self.id_;
	bool was_open_last_frame = ctx.memory().areas.visible_last_frame({ self.kind_.order(), id });
	bool just_opened = !was_open_last_frame;
	if (self.open_kind == MEMORY)
	{
		if (self.has_set_open)
		{
			switch (self.set_open)
			{
				case OPEN:
					just_opened = true;
					if (self.anchor_.kind == POINTER_FIXED)
					{
						ctx.memory().open_popup_at(id, ctx.pointer_hover_pos() ?? vec2::ZERO);
					}
					else
					{
						popup::open_id(ctx, id);
					}
				case CLOSE: popup::close_id(ctx, id);
				case TOGGLE: popup::toggle_id(ctx, id);
			}
		}
		else
		{
			ctx.memory().keep_popup_open(id);
		}
	}
	if (!self.is_open()) return POPUP_CLOSED~;

	RectAlign best_align = self.get_best_align();
	if (self.kind_ != TOOLTIP)
	{
		ctx.pass_state_.layer(self.layer_id).open_popups.add(id);
		remember_open_popup_on_layer(ctx, self.layer_id);
	}
	Rect anchor_rect = self.get_anchor_rect() ?? POPUP_CLOSED~!;
	Pos2 anchor_pos;
	Align2 pivot = best_align.pivot_pos(&anchor_rect, self.gap_, &anchor_pos);

	UiStackInfo info = self.info_;
	if (!self.has_info)
	{
		MenuConfig* config = alloc::new(ctx.frame_alloc.ptr ? ctx.frame_alloc : tmem, MenuConfig);
		*config = menu_config::new().close_behavior(self.close_behavior_).style(self.style_);
		info = ui_stack_info::new(self.kind_.to_ui_kind()).with_tag_value(menu_config::MENU_CONFIG_TAG, config);
	}
	Area area = area::new(id)
		.order(self.kind_.order())
		.pivot(pivot)
		.fixed_pos(anchor_pos)
		.sense(self.sense_)
		.interactable(self.interactable_)
		.layout(self.layout_)
		.sizing_pass(self.sizing_pass_ || !was_open_last_frame)
		.info(info);
	if (self.has_width) area = area.default_width(self.width_);
	if (self.has_anchor_widget) area = area.accessibility_parent(self.anchor_widget_);
	if (self.accessible_name_.len) area = area.accessible_name(self.accessible_name_);

	PopupShowCall call = { self, add_contents, user };
	InnerResponse response = area.show(ctx, fn (Ui* ui, void* data) {
		PopupShowCall* c = data;
		Popup* p = c.popup;
		p.style_.apply(&ui.style);
		if (p.kind_ != TOOLTIP) ui.menu_popup_id = p.id_;   // sub-menus inside open relative to this popup
		Frame f = p.has_frame ? p.frame_ : frame::popup(&ui.style);
		f.show(ui, c.add_contents, c.user);
		if (p.kind_ == MENU) menu_state::handle_keyboard(ui, p.has_anchor_widget ? p.anchor_widget_ : ID_NULL);
	}, &call);
	response.inner = user;

	// Closing: a click that started while the popup was open.
	Id press_started_while_open_id = id.with("press_started_while_open");
	PointerState* pointer = &ctx.input().pointer;
	bool press_started_while_open;
	if (just_opened)
	{
		ctx.data().remove(press_started_while_open_id, bool);
		press_started_while_open = false;
	}
	else if (pointer.any_pressed())
	{
		*ctx.data().get_or_default(press_started_while_open_id, bool) = true;
		press_started_while_open = true;
	}
	else
	{
		bool* b = ctx.data().get(press_started_while_open_id, bool);
		press_started_while_open = b && *b;
	}
	bool close_click = press_started_while_open && pointer.any_click();
	bool closed_by_click;
	switch (self.close_behavior_)
	{
		case CLOSE_ON_CLICK: closed_by_click = close_click;
		case CLOSE_ON_CLICK_OUTSIDE: closed_by_click = close_click && response.response.clicked_elsewhere();
		case IGNORE_CLICKS: closed_by_click = false;
	}
	// Mark the menu as shown, so the sub menu open state is not reset
	menu_state::mark_shown(ctx, id);
	// If a submenu is open, the CloseBehavior is handled there
	bool is_any_submenu_open = !menu_state::is_deepest_open_sub_menu(ctx, id);
	bool should_close = (!is_any_submenu_open && closed_by_click)
		|| ctx.input().key_pressed(ESCAPE) || response.response.should_close();
	if (should_close)
	{
		response.response.set_close();
		ctx.data().remove(press_started_while_open_id, bool);
	}
	switch (self.open_kind)
	{
		case OPEN:
		case CLOSED: break;
		case BOOL: if (should_close) *self.open_bool_ = false;
		case MEMORY: if (should_close) popup::close_id(ctx, id);
	}
	return response;
}

<* Is the pointer over the popup `popup_id` (at `rect`) or one of its open sub-menus (the chain of `MenuState.open_item`)? *>
fn bool pointer_in_popup_tree(Context* ctx, Id popup_id, Rect rect) @private
{
	Pos2? pos = ctx.input().pointer.latest_pos();
	if (catch pos) return false;
	if (rect.contains(pos)) return true;
	Memory* m = ctx.memory();
	Id menu = popup_id;
	for (usz depth = 0; depth < 16; depth++)
	{
		MenuState* state = m.data.get(menu.with(menu_state::ID), MenuState);
		if (!state || !state.has_open_item) break;
		menu = state.open_item;
		AreaState* st = m.areas.get(menu);
		if (st && st.rect().contains(pos)) return true;
	}
	return false;
}

// ---------------------------------------------------------------------------
// Memory: popup positions

<* Where `open_popup_at` remembers the position of a popup. *>
fn Id popup_position_id(Id popup_id) @private => popup_id.with("__popup_position");

<* Open the popup `popup_id` and remember a position for it (see `PopupAnchor` POINTER_FIXED). Rust: `Memory::open_popup_at`. *>
fn void Memory.open_popup_at(&self, Id popup_id, Pos2 pos)
{
	self.open_popup(popup_id);
	*self.data.get_or_default(popup_position_id(popup_id), Pos2) = pos;
}

<*
 The position remembered by `open_popup_at`, if the popup is open. Rust: `Memory::popup_position`.
 @return? NOT_FOUND
*>
fn Pos2? Memory.popup_position(&self, Id popup_id)
{
	if (!self.is_popup_open(popup_id)) return NOT_FOUND~;
	Pos2* p = self.data.get(popup_position_id(popup_id), Pos2);
	if (!p) return NOT_FOUND~;
	return *p;
}

<*
 Keep the popup open this frame. In Rust, popups not kept open are closed at the end of the pass; in this port
 open popups stay open until closed, so this only checks the stack. Rust: `Memory::keep_popup_open`.
*>
fn void Memory.keep_popup_open(&self, Id popup_id) {}

<* Close all popups. Rust: `Memory::close_all_popups`. *>
fn void Memory.close_all_popups(&self) => self.popup_depth = 0;

// ---------------------------------------------------------------------------
// show_popup_at: the popup of combo boxes and color pickers

<*
 Show the open popup `popup_id` with its left-top corner at `pos` and handle closing it; `widget_response` is the
 widget that opened it. Used by ComboBox and the color pickers.
 Callers that only show the popup may ignore the result: a closed popup is not an error.
 @return? POPUP_CLOSED
*>
fn Response? show_popup_at(Context* ctx, Id popup_id, Pos2 pos, Response* widget_response, UiCall* call,
                           PopupCloseBehavior close_behavior) @maydiscard
{
	if (!ctx.memory().is_popup_open(popup_id)) return POPUP_CLOSED~;
	PopupCall pc = { call, popup_id };
	MenuConfig* config = alloc::new(ctx.frame_alloc.ptr ? ctx.frame_alloc : tmem, MenuConfig);
	*config = menu_config::new().close_behavior(close_behavior);
	Response r = area::new(popup_id)
		.kind(POPUP)
		.info(ui_stack_info::new(POPUP).with_tag_value(menu_config::MENU_CONFIG_TAG, config))
		.order(FOREGROUND)
		.fixed_pos(pos)
		.movable(false)
		.constrain(true)
		.show(ctx, fn (Ui* ui, void* data) {
			PopupCall* pc = data;
			UiCall* c = pc.call;
			FramePrepared fp = frame::popup(&ui.style).begin(ui);
			Ui* cu = &fp.content_ui;
			cu.menu_popup_id = pc.popup_id;
			float inner_min = c.min_width - fp.frame.total_margin_sum().x;
			float width = math::max(inner_min, POPUP_MIN_WIDTH);
			cu.set_min_width(width);
			cu.set_max_width(width);   // wider (non-wrapping) items still grow the popup
			if (c.justified)
			{
				cu.placer.layout = layout::top_down_justified(MIN);
			}
			menu_style(&cu.style);
			c.add_contents(cu, c.user);
			fp.end(ui);
		}, &pc).response;

	// The root popup handles closing for the whole chain of sub-menus.
	if (ctx.memory().root_popup() != popup_id) return r;
	PointerState* p = &ctx.input().pointer;
	Pos2? pointer = p.latest_pos();
	bool in_any = pointer_in_popup_tree(ctx, popup_id, r.rect);
	bool on_widget = false;
	if (try pointer_pos = pointer) on_widget = widget_response.interact_rect.contains(pointer_pos);
	if (ctx.input().key_pressed(ESCAPE) || r.should_close())
	{
		ctx.memory().close_popup();
	}
	else if (close_behavior != IGNORE_CLICKS && p.any_pressed() && @ok(pointer) && !in_any && !on_widget
	         && ctx.memory().open_popup_this_frame != popup_id)
	{
		ctx.memory().close_popup();
	}
	else if (close_behavior == CLOSE_ON_CLICK && p.primary_released() && in_any && p.clicked && !p.has_moved_too_much_for_a_click)
	{
		Id clicked = ctx.memory().interaction.potential_click_id;
		if (!clicked.is_null() && !is_submenu_button(ctx, clicked)) ctx.memory().close_popup();
	}
	return r;
}

struct PopupCall @private
{
	UiCall* call;
	Id popup_id;
}

// ---------------------------------------------------------------------------
// Context menu

<*
 Show a menu at the pointer when the widget is right-clicked; a primary click on the widget closes it.
 Rust: `Response::context_menu` (which returns the `Popup.show` result).
*>
fn void Response.context_menu(&self, UiFn add_contents, void* user = null)
{
	(void)popup::context_menu(self).id(self.id.with("__context_menu")).show(add_contents, user);
}

// ---------------------------------------------------------------------------

<* Constructors and associated functions of `Popup` (Rust: `Popup::...`). *>
module egui::popup;
import egui, emath;

<*
 Create a new popup with this id, placed next to `anchor`, belonging to a widget on `layer_id`; always open until changed
 with `open`/`open_memory`/`open_bool`. Rust: `Popup::new`.
*>
fn Popup new(Id id, Context* ctx, PopupAnchor anchor, LayerId layer_id)
	=> { .ctx = ctx, .id_ = id, .anchor_ = anchor, .open_kind = OPEN, .close_behavior_ = CLOSE_ON_CLICK, .kind_ = POPUP,
	     .layer_id = layer_id, .rect_align = rect_align::BOTTOM_START, .sense_ = { .click = true }, .interactable_ = true,
	     .layout_ = layout::default_() };

<* The default ID when constructing a popup from the `Response` of e.g. a button. Rust: `Popup::default_response_id`. *>
fn Id default_response_id(Response* response) => response.id.with("popup");

<*
 Show a popup relative to some widget (below it). The popup will be always open (use `open_memory` /
 `open_bool` to change). See `popup::menu` and `popup::context_menu` for common use cases.
 Rust: `Popup::from_response`.
*>
fn Popup from_response(Response* response)
	=> new(default_response_id(response), response.ctx, popup_anchor::from_response(response), response.layer_id)
		.anchor_widget(response.id);

<*
 Show a popup relative to some widget, toggling the open state (in Memory) based on the widget's click state.
 See `popup::menu` and `popup::context_menu` for common use cases. Rust: `Popup::from_toggle_button_response`.
*>
fn Popup from_toggle_button_response(Response* response)
	=> from_response(response).open_memory(response.clicked(), TOGGLE);

<* Show a popup (menu) below the widget when it was clicked. Sets the layout to `top_down_justified(MIN)`. Rust: `Popup::menu`. *>
fn Popup menu(Response* button_response)
	=> from_toggle_button_response(button_response)
		.kind(MENU)
		.layout(layout::top_down_justified(MIN))
		.style(style_modifier::new(&egui::menu_style_modifier))
		.gap(0.0f);

<*
 Show a context menu when the widget was secondary clicked (closed by a primary click on `response`).
 Sets the layout to `top_down_justified(MIN)`. In contrast to `popup::menu`, this will open at the pointer
 position. Rust: `Popup::context_menu`.
*>
fn Popup context_menu(Response* response)
{
	Popup p = menu(response);
	if (response.secondary_clicked())
	{
		p = p.open_memory(true, OPEN);
	}
	else if (response.clicked())
	{
		p = p.open_memory(true, CLOSE);
	}
	else
	{
		p = p.open_memory();
	}
	return p.at_pointer_fixed();
}

<*
 Is the given popup open? Rust: `Popup::is_id_open`.

 This assumes the use of either `Popup.open_memory`, `popup::from_toggle_button_response`, `popup::menu` or
 `popup::context_menu`. The popup id should be the same as either you set with `Popup.id` or the default one
 from `popup::default_response_id`.
*>
fn bool is_id_open(Context* ctx, Id popup_id) => ctx.memory().is_popup_open(popup_id);
<* Is any popup open? This assumes the egui memory is being used to track the open state of popups. Rust: `Popup::is_any_open`. *>
fn bool is_any_open(Context* ctx) => ctx.memory().any_popup_open();
<* Open the given popup and close all others. Rust: `Popup::open_id`. *>
fn void open_id(Context* ctx, Id popup_id) => ctx.memory().open_popup(popup_id);
<* Toggle the given popup between closed and open. Note: at most, only one popup can be open at a time. Rust: `Popup::toggle_id`. *>
fn void toggle_id(Context* ctx, Id popup_id) => ctx.memory().toggle_popup(popup_id);
<* Close all currently open popups. Rust: `Popup::close_all`. *>
fn void close_all(Context* ctx) => ctx.memory().close_all_popups();
<* Close the given popup, if it is open. See also `popup::close_all` if you want to close any / all currently open popups. Rust: `Popup::close_id`. *>
fn void close_id(Context* ctx, Id popup_id) => ctx.memory().close_popup(popup_id);
<*
 Get the position for this popup, if it is open (see `at_pointer_fixed`). Rust: `Popup::position_of_id`.
 @return? NOT_FOUND
*>
fn Pos2? position_of_id(Context* ctx, Id popup_id) => ctx.memory().popup_position(popup_id);

<* Constructors of `PopupAnchor` (Rust: its variants and `From` impls). *>
module egui::popup_anchor;
import egui, emath;

<* Next to a rect. Rust: `PopupAnchor::ParentRect` / `From<Rect>`. *>
fn PopupAnchor parent_rect(Rect rect) => { .kind = PARENT_RECT, .rect_ = rect };
<* At the pointer, following it. Rust: `PopupAnchor::Pointer`. *>
fn PopupAnchor pointer() => { .kind = POINTER };
<* Where the pointer was when the popup opened. Rust: `PopupAnchor::PointerFixed`. *>
fn PopupAnchor pointer_fixed() => { .kind = POINTER_FIXED };
<* At a position. Rust: `PopupAnchor::Position` / `From<Pos2>`. *>
fn PopupAnchor position(Pos2 pos) => { .kind = POSITION, .pos = pos };
<* Next to the widget's interact rect, in global coordinates. Rust: `From<&Response> for PopupAnchor`. *>
fn PopupAnchor from_response(Response* response)
{
	Rect widget_rect = response.interact_rect;
	if (try to_global = response.ctx.layer_transform_to_global(response.layer_id)) widget_rect = to_global.mul_rect(widget_rect);
	return parent_rect(widget_rect);
}

<* Constructors of `SetOpenCommand`. *>
module egui::set_open_command;
import egui;

<* OPEN or CLOSE. Rust: `From<bool> for SetOpenCommand`. *>
fn SetOpenCommand from_bool(bool b) => b ? OPEN : CLOSE;
