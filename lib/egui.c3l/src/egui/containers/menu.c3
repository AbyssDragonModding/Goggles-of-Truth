<*
 Menus (egui/src/containers/menu.rs): popup menus, context menus and menu bars, with menu buttons and
 sub-menus. Show menus via `popup::menu`, `Ui.menu_button`, `MenuButton`, `SubMenuButton`, `MenuBar` and
 context menus.

   menu_bar::new().ui(ui, fn (Ui* ui, void* app) {
       ui.menu_button("File", fn (Ui* ui, void* app) {
           if (ui.button("Quit").clicked()) ...;   // clicking a button closes the menu
           ui.menu_button("Recent", &recent_files, app);  // inside a menu: a sub-menu
       }, app);
   }, app);

 As in Rust, the open root menu is a popup remembered in Memory, and each menu's `MenuState` remembers its open
 sub-menu (`open_item`). Menus can be navigated with the keyboard: Up / Down move between the entries, Right or
 Enter / Space on a sub-menu button opens it and focuses its first entry, Left returns to the sub-menu button
 (closing the sub-menu), Escape closes the menu.
*>
module egui;
import emath, ecolor, epaint, std::math @norecurse;

<*
 Apply a menu style to the `Style`. Rust: `menu::menu_style`.

 Mainly removes the background stroke and the inactive background fill (egui's menu look: frameless
 buttons that only show a background when hovered).
*>
fn void menu_style(Style* style)
{
	style.spacing.button_padding = { 2, 0 };
	style.visuals.widgets.active.bg_stroke = epaint::STROKE_NONE;
	style.visuals.widgets.open.bg_stroke = epaint::STROKE_NONE;
	style.visuals.widgets.hovered.bg_stroke = epaint::STROKE_NONE;
	style.visuals.widgets.inactive.weak_bg_fill = { 0, 0, 0, 0 };
	style.visuals.widgets.inactive.bg_stroke = epaint::STROKE_NONE;
}

<* Same as `menu_style` (the older name, Rust's deprecated `menu::set_menu_style`). *>
fn void set_menu_style(Style* style) => menu_style(style);

<* `menu_style` as a `StyleModifierFn` (for `style_modifier::new`). *>
fn void menu_style_modifier(Style* style, void* user) => menu_style(style);

<*
 Find the root `UiStack` of the menu: the node of the menu (or popup, or root Ui) `ui` is in; null for a Ui without stack.
 Rust: `menu::find_menu_root`.
*>
fn UiStack* find_menu_root(Ui* ui)
{
	for (UiStack* s = ui.stack(); s; s = s.parent)
	{
		if (s.is_root_ui() || s.tags().contains(menu_config::MENU_CONFIG_TAG)) return s;
		if (try kind = s.kind() && (kind == POPUP || kind == MENU)) return s;
	}
	return null;
}

<*
 Find the `UiStack` of the `MenuBar` this `Ui` is directly part of, if any. Null if the closest menu root is
 not a menu bar (e.g. if we are in a popup menu). Rust: `menu::find_menu_bar_root` (private).
*>
fn UiStack* find_menu_bar_root(Ui* ui) @private
{
	UiStack* root = find_menu_root(ui);
	if (!root) return null;
	if (try config = root.tags().get_downcast(menu_config::MENU_CONFIG_TAG, MenuConfig) && config.bar) return root;
	return null;
}

<*
 Is this Ui part of a menu (or popup)? Returns `false` if this is a menu bar.
 Should be used to determine if we should show a menu button or submenu button. Rust: `menu::is_in_menu`.
*>
fn bool is_in_menu(Ui* ui)
{
	for (UiStack* s = ui.stack(); s; s = s.parent)
	{
		if (try config = s.tags().get_downcast(menu_config::MENU_CONFIG_TAG, MenuConfig)) return !config.bar;
		if (try kind = s.kind() && (kind == POPUP || kind == MENU)) return true;
	}
	return false;
}

// ---------------------------------------------------------------------------
// MenuConfig

<* Configuration and style for menus, stored as a UiStack tag. Rust: `menu::MenuConfig`. *>
struct MenuConfig
{
	<* Is this a menu bar? *>
	bool bar;
	<* If the user clicks, should we close the menu? (Rust field `close_behavior`) *>
	PopupCloseBehavior close_behavior_;
	<* Override the menu style. Default is `menu_style`. (Rust field `style`) *>
	StyleModifier style_;
	<*
	 The visual gap between the frame of a menu and the frames of the submenus it opens (Rust field
	 `submenu_gap`). `0.0` places submenus flush against their parent menu. Default is `2.0`.
	*>
	float submenu_gap_;
}

<* If the user clicks, should we close the menu? Rust: `MenuConfig::close_behavior`. *>
fn MenuConfig MenuConfig.close_behavior(self, PopupCloseBehavior close_behavior) { self.close_behavior_ = close_behavior; return self; }
<* Override the menu style. Default is `menu_style`. Rust: `MenuConfig::style`. *>
fn MenuConfig MenuConfig.style(self, StyleModifier style) { self.style_ = style; return self; }
<*
 The visual gap between the frame of a menu and the frames of the submenus it opens.
 `0.0` places submenus flush against their parent menu. Default is `2.0`. Rust: `MenuConfig::submenu_gap`.
*>
fn MenuConfig MenuConfig.submenu_gap(self, float submenu_gap) { self.submenu_gap_ = submenu_gap; return self; }

<* The MenuConfig tag of a stack node, or the default. Rust: `MenuConfig::from_stack` (private). *>
fn MenuConfig menu_config_from_stack(UiStack* stack) @private
{
	if (!stack) return menu_config::new();
	if (try config = stack.tags().get_downcast(menu_config::MENU_CONFIG_TAG, MenuConfig)) return *config;
	return menu_config::new();
}

<* A MenuConfig copied into the pass allocator, to be used as a UiStack tag value. *>
fn MenuConfig* MenuConfig.to_tag(self, Context* ctx) @private
{
	MenuConfig* c = alloc::new(ctx.frame_alloc.ptr ? ctx.frame_alloc : tmem, MenuConfig);
	*c = self;
	return c;
}

// ---------------------------------------------------------------------------
// MenuState

<* A closure over a menu's state and its UiStack node (Rust: `FnOnce(&mut MenuState, &UiStack) -> R`). *>
alias MenuStateUiFn = fn void(MenuState* state, UiStack* stack, void* user);
<* A closure over a menu's state (Rust: `FnOnce(&mut MenuState) -> R`). *>
alias MenuStateFn = fn void(MenuState* state, void* user);

<* Holds the state of the menu, in Memory under `id.with(menu_state::ID)`. Rust: `menu::MenuState`. *>
struct MenuState
{
	bool has_open_item;  // is `open_item` set
	<* The currently open sub menu in this menu. *>
	Id open_item;
	ulong last_visible_pass;  // the last pass the menu was shown
	bool focus_first;  // focus the first entry when the menu is shown next (opened with Enter / Right)
	<* A stationary pointer should not close a submenu opened with the keyboard. *>
	bool ignore_hover;
	bool has_arrow_focus;  // is `arrow_focus` set
	<* The widget that arrow keys moved focus to in the last pass. *>
	Id arrow_focus;
}

<*
 The state of the menu `id` (created if missing), reset if the menu was not shown for at least a pass.
 Rust: the body of `MenuState::from_id`. The pointer stays valid until the state is removed from Memory.
*>
fn MenuState* menu_state_ptr(Context* ctx, Id id)
{
	ulong pass_nr = ctx.cumulative_pass_nr();
	IdTypeMap* data = ctx.data();
	Id state_id = id.with(menu_state::ID);
	MenuState* state = data.get(state_id, MenuState);
	if (!state)
	{
		state = data.get_or_default(state_id, MenuState);
		state.last_visible_pass = pass_nr;
	}
	// If the menu was closed for at least a frame, reset the open item
	if (state.last_visible_pass + 1 < pass_nr)
	{
		state.has_open_item = false;
		state.focus_first = false;
		state.ignore_hover = false;
		state.has_arrow_focus = false;
	}
	if (state.has_open_item)
	{
		// If the open item wasn't shown for at least a frame, reset the open item
		MenuState* item = data.get(state.open_item.with(menu_state::ID), MenuState);
		if (!item || item.last_visible_pass + 1 < pass_nr) state.has_open_item = false;
	}
	return state;
}

<* The id of the menu `ui` is in: the unique id of its `find_menu_root` (Rust: `stack.unique_id` in `MenuState::from_ui`). *>
fn Id menu_root_id(Ui* ui) @private
{
	UiStack* stack = find_menu_root(ui);
	return stack ? stack.unique_id : ui.id;
}

// ---------------------------------------------------------------------------
// MenuBar

<*
 Horizontal menu bar where you can add `MenuButton`s. Rust: `egui::MenuBar`.

 The menu bar goes well in a top `Panel`, but can also be placed in a `Window`.
 In the latter case you may want to wrap it in `Frame`.
*>
struct MenuBar
{
	MenuConfig config_;  // the config of the menus in the bar
	StyleModifier style_;  // the style of the bar (default: `menu_style`)
}

<*
 Set the style for buttons in the menu bar. Doesn't affect the style of submenus, use `MenuConfig.style`
 for that. Default is `menu_style`. Rust: `MenuBar::style`.
*>
fn MenuBar MenuBar.style(self, StyleModifier style) { self.style_ = style; return self; }
<*
 Set the config for submenus. Note: the config will only be passed when using `MenuButton`, not via
 `popup::menu`. Rust: `MenuBar::config`.
*>
fn MenuBar MenuBar.config(self, MenuConfig config) { self.config_ = config; return self; }

struct BarCall @private
{
	MenuBar* bar;
	MenuConfig* config;
	UiFn add_contents;
	void* user;
}

<* Show the menu bar with its menus; `inner` of the result is `user`. Rust: `MenuBar::ui`. *>
fn InnerResponse MenuBar.ui(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	MenuConfig config = self.config_;
	config.bar = true;
	BarCall bc = { self, config.to_tag(ui.ctx), add_contents, user };
	InnerResponse r = ui.horizontal(fn (Ui* ui, void* data) {
		BarCall* b = data;
		ui.scope_builder(ui_builder::new()
			.layout(layout::left_to_right(CENTER))
			.ui_stack_info(ui_stack_info::new(MENU).with_tag_value(menu_config::MENU_CONFIG_TAG, b.config)),
			fn (Ui* ui, void* data) {
				BarCall* b = data;
				b.bar.style_.apply(&ui.style);
				float height = ui.style.spacing.interact_size.y;
				// Styling framework (null without a stylesheet): `menu_bar`'s height and box, painted behind the bar.
				StyleProps* sp = ui.style_props(MENU_BAR);
				sz bg_idx = sp ? ui.painter.add_placeholder() : 0;
				if (sp) height = sp.constrain_size({ 0, height }).y;
				ui.set_min_size({ ui.available_width(), height });
				b.add_contents(ui, b.user);
				if (sp)
				{
					WidgetVisuals wv;
					if (WidgetLook* look = ui.style_look(MENU_BAR, ui.id, &wv, ui.stack_.classes.as_slice(), {}, ui.stack_.parent))
					{
						if (look.has_box()) ui.painter.set(bg_idx, look.to_shape(ui.min_rect(), ui.ctx, ui.frame_mem()));
					}
				}
			}, b);
	}, &bc);
	return { user, r.response };
}

// ---------------------------------------------------------------------------
// MenuButton

<*
 A thin wrapper around a `Button` that shows a menu popup when clicked. Rust: `egui::containers::menu::MenuButton`.

 The only thing this does is search for the current menu config (if set via `MenuBar`).
 If your menu button is not in a `MenuBar` it's fine to use `Ui.button` and `popup::menu` directly.
*>
struct MenuButton
{
	Button button;  // the button (Rust: pub field `button`)
	bool has_config;  // is `config_` set (else: `menu_config::find`)
	MenuConfig config_;  // the menu's config (Rust: pub field `config`)
}

<* Set the config for the menu (default: the config of the menu the button is in). Rust: `MenuButton::config`. *>
fn MenuButton MenuButton.config(self, MenuConfig config) { self.has_config = true; self.config_ = config; return self; }

struct MenuCall @private
{
	UiFn add_contents;
	void* user;
}

<*
 Show the button and, while open, its menu. `inner` of the result is `user`; the response is the button's.
 Rust: `MenuButton::ui` (which returns `(Response, Option<InnerResponse>)`).
 Port note: inside a menu (`is_in_menu`) this shows a `SubMenuButton` instead, as Rust's `Ui::menu_button` does.
*>
fn InnerResponse MenuButton.ui(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	if (is_in_menu(ui))
	{
		SubMenuButton smb = { .button = self.button.right_text(sub_menu_button::arrow_atom()) };
		if (self.has_config) smb = smb.config(self.config_);
		return smb.ui(ui, add_contents, user);
	}
	Context* ctx = ui.ctx;
	Response response = self.button.ui(ui);
	MenuConfig config = self.has_config ? self.config_ : menu_config::find(ui);
	config.bar = false;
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
	InnerResponse? inner = menu
		.close_behavior(config.close_behavior_)
		.style(config.style_)
		.info(ui_stack_info::new(MENU).with_tag_value(menu_config::MENU_CONFIG_TAG, config.to_tag(ctx)))
		.show(add_contents, user);
	if (bar && @ok(inner)) *ctx.data().get_or_default(bar_open_menu_id, Id) = popup_id;
	return { user, response };
}

// ---------------------------------------------------------------------------
// SubMenuButton, SubMenu

<* A submenu button (with an arrow ⏵) that shows a `SubMenu` to its right if it is hovered. Rust: `menu::SubMenuButton`. *>
struct SubMenuButton
{
	Button button;  // the button (Rust: pub field `button`)
	SubMenu sub_menu;  // the sub-menu (Rust: pub field `sub_menu`)
}

<*
 Set the config for the submenu (default: the parent menu's).
 The close behavior will not affect the current button, but the buttons in the submenu. Rust: `SubMenuButton::config`.
*>
fn SubMenuButton SubMenuButton.config(self, MenuConfig config) { self.sub_menu.has_config = true; self.sub_menu.config_ = config; return self; }

<*
 Show the submenu button and, while open, the sub-menu. `inner` of the result is `user`; the response is the button's.
 Rust: `SubMenuButton::ui` (which returns `(Response, Option<InnerResponse>)`).
*>
fn InnerResponse SubMenuButton.ui(&self, Ui* ui, UiFn add_contents, void* user = null)
{
	Id my_id = ui.next_auto_id();
	MenuState* state = menu_state_ptr(ui.ctx, menu_root_id(ui));
	bool open = state.has_open_item && state.open_item == sub_menu::id_from_widget_id(my_id);
	WidgetVisuals inactive = ui.style.visuals.widgets.inactive;
	if (open) ui.style.visuals.widgets.inactive = ui.style.visuals.widgets.open;
	Response response = self.button.ui(ui);
	ui.style.visuals.widgets.inactive = inactive;
	register_submenu_button(ui.ctx, response.id);
	(void)self.sub_menu.show(ui, &response, add_contents, user);
	return { user, response };
}

<*
 Show a submenu in a menu (next to a button). Rust: `menu::SubMenu`.

 Useful if you want to make custom menu buttons.
 Usually, just use `MenuButton` or `SubMenuButton` instead.
*>
struct SubMenu
{
	bool has_config;  // is `config_` set (else: the parent menu's)
	MenuConfig config_;
}

<*
 Set the config for the submenu (default: the parent menu's).
 The close behavior will not affect the current button, but the buttons in the submenu. Rust: `SubMenu::config`.
*>
fn SubMenu SubMenu.config(self, MenuConfig config) { self.has_config = true; self.config_ = config; return self; }

<*
 Show the submenu of `button_response` (a button in the menu `ui` is in): it opens when the button is hovered
 or clicked, and closes when another item of the menu is hovered or the user clicks outside it. With the keyboard,
 it opens when arrow keys move the focus onto the button, and Right or Enter / Space on the button opens it and
 focuses its first entry. Rust: `SubMenu::show`.

 This does some heuristics to check if the `button_response` was the last thing in the menu that was
 hovered/clicked, and if so, shows the submenu.
 @return? POPUP_CLOSED
*>
fn InnerResponse? SubMenu.show(&self, Ui* ui, Response* button_response, UiFn add_contents, void* user = null) @maydiscard
{
	Context* ctx = ui.ctx;
	// This frame is only used to measure the offset we should set for the popup, so that contents align
	Frame measurement_frame = frame::menu(&ui.style);

	Id id = sub_menu::id_from_widget_id(button_response.id);

	// Get the state from the parent menu
	ulong pass_nr = ctx.cumulative_pass_nr();
	UiStack* stack = find_menu_root(ui);
	Id menu_id = stack ? stack.unique_id : ui.id;
	MenuState* parent_state = menu_state_ptr(ctx, menu_id);
	parent_state.last_visible_pass = pass_nr;
	bool is_any_open = parent_state.has_open_item;
	Id open_item = parent_state.open_item;
	Id parent_arrow_focus = parent_state.has_arrow_focus ? parent_state.arrow_focus : ID_NULL;

	MenuConfig menu_config = self.has_config ? self.config_ : menu_config_from_stack(stack);
	menu_config.bar = false;

	// Since we are a child of that ui, this should always exist
	Response menu_root_response = read_menu_root_response(ui, menu_id);

	Pos2? hover_pos = ctx.pointer_hover_pos();

	// We don't care if the user is hovering over the border
	Rect menu_rect = menu_root_response.rect - measurement_frame.total_margin();
	bool is_hovering_menu = false;
	if (try pos = hover_pos)
	{
		if (try layer = ctx.layer_id_at(pos)) is_hovering_menu = layer.eq(menu_root_response.layer_id) && menu_rect.contains(pos);
	}

	bool is_open = is_any_open && open_item == id;
	bool was_open = is_open;
	bool has_set_open = false;
	bool set_open = false;

	// We expand the button rect so there is no empty space where no menu is shown
	Rect button_rect = button_response.rect.expand2(ui.style.spacing.item_spacing / 2.0f);

	// In theory some other widget could cover the button and this check would still pass
	// But since we check if no other menu is open, nothing should be able to cover the button
	bool is_hovered = false;
	if (try pos = hover_pos) is_hovered = button_rect.contains(pos);

	// `clicked` includes keyboard and accessibility click actions.
	// Enter/Space on the focused button enters the submenu, an accessibility click toggles it,
	// and pointer clicks keep it open (for touch and pointer interactions).
	bool clicked = button_response.clicked();
	bool clicked_by_pointer = button_response.clicked_by(PRIMARY);
	bool clicked_by_keyboard_or_access = clicked && !clicked_by_pointer;
	bool focused = button_response.enabled && button_response.has_focus();
	Memory* memory = ctx.memory();
	bool arrow_right = focused && memory.focus_direction == RIGHT;
	if (arrow_right) memory.move_focus(NONE);
	bool enter = arrow_right || (focused && clicked_by_keyboard_or_access);
	// Only arrow keys open on focus, so Tab can still move past the submenu.
	bool focus_open = focused && parent_arrow_focus == button_response.id;
	bool keyboard_open = enter || focus_open || (!was_open && clicked_by_keyboard_or_access);
	PointerState* pointer = &ctx.input().pointer;
	bool pointer_changed = pointer.delta != vec2::ZERO || pointer.any_click();
	MenuState* state = menu_state_ptr(ctx, id);
	state.focus_first |= enter;
	if (keyboard_open)
	{
		// Keep the entry request through the popup's initial sizing pass.
		state.last_visible_pass = pass_nr;
		state.ignore_hover = true;
	}
	else if (!was_open || pointer_changed)
	{
		state.ignore_hover = false;
	}
	// Left inside the submenu moves focus back to our button.
	bool left_submenu = state.has_arrow_focus && state.arrow_focus == button_response.id;
	if (left_submenu) state.has_arrow_focus = false;
	bool ignore_hover = state.ignore_hover;

	bool focus_moved_away = left_submenu || (!parent_arrow_focus.is_null() && parent_arrow_focus != button_response.id);
	if (is_open && (focus_moved_away || (clicked_by_keyboard_or_access && !enter)))
	{
		has_set_open = true;
		set_open = false;
		is_open = false;
	}

	// The clicked handler is there for accessibility (keyboard navigation)
	bool should_open = button_response.enabled
		&& (enter || focus_open || (!was_open && clicked) || (is_hovered && !is_any_open));
	if (should_open)
	{
		has_set_open = true;
		set_open = true;
		is_open = true;
		// Ensure that all other sub menus are closed when we open the menu
		menu_state_ptr(ctx, menu_id).has_open_item = false;
	}

	// Half the margin brings the two menu frames edge-to-edge, then add the visual gap:
	float gap = measurement_frame.total_margin().sum().x * 0.5f + menu_config.submenu_gap_;

	Response response = *button_response;
	// Expand the button rect so that the button and the first item in the submenu are aligned
	response.interact_rect = response.interact_rect.expand2({ 0.0f, measurement_frame.total_margin().sum().y * 0.5f });

	SubMenuShowCall call = { button_response, add_contents, user };
	InnerResponse? popup_response = popup::from_response(&response)
		.id(id)
		.kind(MENU)
		.open(is_open)
		.align(rect_align::RIGHT_START)
		.layout(layout::top_down_justified(MIN))
		.gap(gap)
		.style(menu_config.style_)
		// The close behavior is handled by the menu (see below)
		.close_behavior(IGNORE_CLICKS)
		.info(ui_stack_info::new(MENU).with_tag_value(menu_config::MENU_CONFIG_TAG, menu_config.to_tag(ctx)))
		.show(fn (Ui* ui, void* data) {
			SubMenuShowCall* c = data;
			// Ensure our layer stays on top when the button is clicked
			if (c.button_response.clicked() || c.button_response.is_pointer_button_down_on()) ui.ctx.move_to_top(ui.layer_id());
			c.add_contents(ui, c.user);
		}, &call);

	if (try popup = popup_response)
	{
		// If no child sub menu is open means we must be the deepest child sub menu.
		bool is_deepest_submenu = menu_state::is_deepest_open_sub_menu(ctx, id);

		// If the user clicks and the cursor is not hovering over our menu rect, it's
		// safe to assume they clicked outside the menu, so we close everything.
		// If they were to hover some other parent submenu we wouldn't be open.
		// Only edge case is the user hovering this submenu's button, so we also check
		// if we clicked outside the parent menu (which we luckily have access to here).
		bool clicked_outside = is_deepest_submenu && popup.response.clicked_elsewhere() && menu_root_response.clicked_elsewhere();

		// We never automatically close when a submenu button is clicked, (so menus work
		// on touch devices)
		// Luckily we will always be the deepest submenu when a submenu button is clicked,
		// so the following check is enough.
		bool submenu_button_clicked = button_response.clicked();

		bool clicked_inside = false;
		if (try pos = hover_pos)
		{
			clicked_inside = is_deepest_submenu && !submenu_button_clicked && pointer.any_click()
				&& popup.response.interact_rect.contains(pos);
		}

		bool click_close;
		switch (menu_config.close_behavior_)
		{
			case CLOSE_ON_CLICK: click_close = clicked_outside || clicked_inside;
			case CLOSE_ON_CLICK_OUTSIDE: click_close = clicked_outside;
			case IGNORE_CLICKS: click_close = false;
		}

		if (click_close)
		{
			has_set_open = true;
			set_open = false;
			ui.close();
		}

		bool is_moving_towards_rect = pointer.is_moving_towards_rect(popup.response.rect);
		if (is_moving_towards_rect)
		{
			// We need to repaint while this is true, so we can detect when
			// the pointer is no longer moving towards the rect
			ctx.request_repaint();
		}
		bool hovering_other_menu_entry = is_open
			&& !ignore_hover
			&& !is_hovered
			&& !popup.response.contains_pointer()
			&& !is_moving_towards_rect
			&& is_hovering_menu;

		// Close the parent ui to e.g. close the popup from where the submenu was opened
		if (popup.response.should_close()) ui.close();

		if (hovering_other_menu_entry)
		{
			has_set_open = true;
			set_open = false;
		}

		if (ui.will_parent_close()) ctx.data().remove_by_type(MenuState);
	}

	if (has_set_open)
	{
		MenuState* s = menu_state_ptr(ctx, menu_id);
		s.has_open_item = set_open;
		if (set_open) s.open_item = id;
	}

	return popup_response;
}

<*
 The response of the menu root `menu_id` (a Ui that `ui` is in) as of the last pass. Rust: `ctx.read_response(menu_id)`.

 Port note: the root Ui of an `Area` (a popup menu) registers no final rect in this port (Rust does in `Drop for Ui`),
 so for one the rect of the area from the last pass is used.
*>
fn Response read_menu_root_response(Ui* ui, Id menu_id) @private
{
	Context* ctx = ui.ctx;
	if (try r = ctx.read_response(menu_id))
	{
		if (r.rect.is_positive() && r.interact_rect.is_positive()) return r;
	}
	if (try prev = ctx.widgets_prev.get(menu_id))
	{
		if (prev.rect.is_positive() && prev.interact_rect.is_positive()) return ctx.get_response(*prev);
	}
	Rect rect = ui.min_rect();
	AreaState* st = ctx.memory().areas.get(menu_id);
	if (st && st.has_size) rect = st.rect();
	return ctx.get_response({ .id = menu_id, .layer_id = ui.layer_id(), .rect = rect, .interact_rect = rect,
		.sense = SENSE_HOVER, .enabled = true });
}

<* What `SubMenu.show` passes through the popup's user pointer. *>
struct SubMenuShowCall @private
{
	Response* button_response;
	UiFn add_contents;
	void* user;
}

// ---------------------------------------------------------------------------
// Sub-menu buttons of this frame

<* Ids of this frame's sub-menu buttons: clicking them must not close the menu. *>
struct SubmenuButtons
{
	ulong frame;  // frame the list belongs to
	Id[32] ids;
	usz count;  // used entries of `ids`
}

fn void register_submenu_button(Context* ctx, Id id) @private
{
	SubmenuButtons* s = ctx.memory().data.get_or_default(id::new("__submenu_buttons"), SubmenuButtons);
	if (s.frame != ctx.frame_nr)
	{
		s.frame = ctx.frame_nr;
		s.count = 0;
	}
	if (s.count < 32) s.ids[s.count++] = id;
}

fn bool is_submenu_button(Context* ctx, Id id) @private
{
	if (id.is_null()) return false;
	SubmenuButtons* s = ctx.memory().data.get_or_default(id::new("__submenu_buttons"), SubmenuButtons);
	if (s.frame != ctx.frame_nr) return false;
	foreach (button : s.ids[:s.count]) if (button == id) return true;
	return false;
}

// ---------------------------------------------------------------------------

<* Associated items of `MenuConfig`. *>
module egui::menu_config;
import egui;

<* The UiStack tag under which a menu stores its MenuConfig. Rust: `MenuConfig::MENU_CONFIG_TAG`. *>
const String MENU_CONFIG_TAG = "egui_menu_config";

<* The default config: close on click, `menu_style`, a 2 pt sub-menu gap. Rust: `MenuConfig::new` / `default`. *>
fn MenuConfig new()
	=> { .close_behavior_ = CLOSE_ON_CLICK, .style_ = style_modifier::new(&egui::menu_style_modifier), .submenu_gap_ = 2.0f };
<* Same as `new`. Rust: `MenuConfig::default`. *>
fn MenuConfig default_() => new();

<* Find the config for the current menu. Returns the default config if no config is found. Rust: `MenuConfig::find`. *>
fn MenuConfig find(Ui* ui)
{
	UiStack* root = egui::find_menu_root(ui);
	if (!root) return new();
	if (try config = root.tags().get_downcast(MENU_CONFIG_TAG, MenuConfig)) return *config;
	return new();
}

<* Associated items of `MenuState`. *>
module egui::menu_state;
import egui, std::collections::list;

<* The salt of a menu's state id. Rust: `MenuState::ID`. *>
const String ID = "menu_state";

<* Find the root of the menu and get the state: run `f` with the state of the menu `ui` is in and its UiStack node. Rust: `MenuState::from_ui`. *>
fn void from_ui(Ui* ui, MenuStateUiFn f, void* user = null)
{
	UiStack* stack = egui::find_menu_root(ui);
	f(egui::menu_state_ptr(ui.ctx, stack ? stack.unique_id : ui.id), stack, user);
}

<* Get the state via the menu's root `Ui` id: run `f` with the state of the menu `id`. Rust: `MenuState::from_id`. *>
fn void from_id(Context* ctx, Id id, MenuStateFn f, void* user = null) => f(egui::menu_state_ptr(ctx, id), user);

<* Remember that the menu `id` was shown this pass. Rust: `MenuState::mark_shown`. *>
fn void mark_shown(Context* ctx, Id id) => egui::menu_state_ptr(ctx, id).last_visible_pass = ctx.cumulative_pass_nr();

<*
 Navigate within this menu after all of its entries have registered focus interest. Called by `Popup.show` for
 menus, with the widget the menu belongs to (ID_NULL: none). Rust: `MenuState::handle_keyboard` (crate-private).

 Up / Down move the focus between the enabled focusable entries of the menu's layer (wrapping around), also from
 the anchor button into the menu; Left moves the focus back to the anchor widget (the submenu button for a
 submenu, which then closes it). Right on a submenu button is handled by `SubMenu.show`. A widget that keeps the
 arrow keys for itself (a text edit, a slider) filters them out of `Memory.focus_direction`, so it keeps them.
*>
fn void handle_keyboard(Ui* ui, Id anchor_widget)
{
	Context* ctx = ui.ctx;
	LayerId layer_id = ui.layer_id();
	Id menu_id = layer_id.id;
	Memory* memory = ctx.memory();
	FocusDirection direction = memory.focus_direction;
	bool active = !ui.is_sizing_pass() && memory.allows_interaction(layer_id);
	MenuState* state = egui::menu_state_ptr(ctx, menu_id);
	state.has_arrow_focus = false;
	bool focus_first = active && state.focus_first;
	if (active) state.focus_first = false;
	if (!active || (!focus_first && !direction.is_cardinal())) return;

	bool is_submenu = !anchor_widget.is_null() && sub_menu::id_from_widget_id(anchor_widget) == menu_id;
	Id focused = memory.focus_id;
	List{Id} entries;
	entries.init(tmem);
	foreach (&w : ctx.widgets_cur.get_layer(layer_id))
	{
		if (w.enabled && w.sense.focusable) entries.push(w.id);
	}
	Id[] ids = entries.array_view();
	focus_first = focus_first && focused == anchor_widget;
	usz? index = NOT_FOUND~;
	if (!focused.is_null())
	{
		foreach (usz i, entry : ids)
		{
			if (entry == focused)
			{
				index = i;
				break;
			}
		}
	}
	bool entering = focused == anchor_widget && !is_submenu;
	bool from_empty = focused.is_null() && is_deepest_open_sub_menu(ctx, menu_id);
	if (!@ok(index) && !entering && !from_empty && !focus_first) return;

	Id next = egui::ID_NULL;
	usz len = ids.len;
	if (focus_first)
	{
		if (len) next = ids[0];
	}
	else
	{
		switch (direction)
		{
			case DOWN:
				if (try i = index && i + 1 < len)
				{
					next = ids[i + 1];
				}
				else if (len)
				{
					next = ids[0];
				}
			case UP:
				if (try i = index && i > 0)
				{
					next = ids[i - 1];
				}
				else if (len)
				{
					next = ids[len - 1];
				}
			case LEFT:
				next = anchor_widget;
			default:
				// SubMenu handles Right on its own button before we get here.
				break;
		}
	}
	state = egui::menu_state_ptr(ctx, menu_id);
	state.has_arrow_focus = !next.is_null();
	state.arrow_focus = next;
	memory.move_focus(NONE);
	if (!next.is_null()) memory.request_focus_next_frame(next);
	ctx.request_repaint();
}

<*
 Is the menu with this id the deepest sub menu? (-> no child sub menu was shown this pass).
 Note: this only returns correct results if called after the menu contents were shown.
 Rust: `MenuState::is_deepest_open_sub_menu`.
*>
fn bool is_deepest_open_sub_menu(Context* ctx, Id id)
{
	ulong pass_nr = ctx.cumulative_pass_nr();
	MenuState* state = egui::menu_state_ptr(ctx, id);
	if (!state.has_open_item) return true;
	return egui::menu_state_ptr(ctx, state.open_item).last_visible_pass != pass_nr;
}

<* Constructors of `MenuBar`. *>
module egui::menu_bar;
import egui;

<* A menu bar with egui's menu look. Rust: `MenuBar::new`. *>
fn MenuBar new() => { .config_ = menu_config::new(), .style_ = style_modifier::new(&egui::menu_style_modifier) };
<* Same as `new`. Rust: `MenuBar::default`. *>
fn MenuBar default_() => new();

<* Constructors of `MenuButton`. *>
module egui::menu_button;
import egui;

<* Data key salt of the menu open in a menu bar. Rust: `MenuButton::OPEN_MENU_ID_SALT` (private). *>
const String OPEN_MENU_ID_SALT = "egui_menu_bar_open_menu";

<* A menu button of any atoms (text, images, ...). Rust: `MenuButton::new`. *>
macro MenuButton new(...) => from_button(button::new(...$vaarg));
<* Create a new menu button from a `Button`. Rust: `MenuButton::from_button`. *>
fn MenuButton from_button(Button button) => { .button = button };

<* Constructors and associated functions of `SubMenuButton`. *>
module egui::sub_menu_button;
import egui, emath, ecolor, epaint, std::math @norecurse;

<* The arrow ⏵ of a sub-menu button: a triangle pointing right in `rect`. Rust: `SubMenuButton::arrow_shape`. *>
fn Shape arrow_shape(Rect rect, Color32 color, Allocator allocator = tmem)
{
	Rect r = rect::from_center_size(rect.center(), { rect.width() * 0.55f, rect.height() * 0.35f });
	return epaint::shape::rotated_triangle(r, -(float)math::PI * 0.5f, color, allocator);
}

<*
 An `Atom` painting the `sub_menu_button::arrow_shape`, `icon_width` wide. With `color` null the arrow
 follows the button's text color, otherwise `color` overrides it.
 Rust: `SubMenuButton::arrow_atom`.
*>
fn Atom arrow_atom(Color32* color = null)
{
	Color32* c = null;
	if (color)
	{
		c = mem::tnew(Color32);
		*c = *color;
	}
	return atom::from_kind(atom_kind::closure(fn IntoSizedResult (Ui* ui, IntoSizedArgs args, void* user) {
		Vec2 size = vec2::splat(ui.style.spacing.icon_width);
		return { size, { .tag = PAINT, .size_ = size, .paint_ = fn (Ui* ui, AtomPaintArgs args, void* user) {
			Color32 color = user ? *(Color32*)user : args.fallback_text_color;
			ui.painter.add(arrow_shape(args.rect, color, ui.ctx.frame_alloc.ptr ? ui.ctx.frame_alloc : tmem));
		}, .user = user } };
	}, c));
}

<* A sub-menu button of any atoms, with the arrow at the right. Rust: `SubMenuButton::new`. *>
macro SubMenuButton new(...) => from_button(button::new(...$vaarg).right_text(arrow_atom()));
<*
 Create a new submenu button from a `Button`. Use `Button.right_text` and `sub_menu_button::arrow_atom` to
 add the default right arrow. Rust: `SubMenuButton::from_button`.
*>
fn SubMenuButton from_button(Button button) => { .button = button };

<* Constructors and associated functions of `SubMenu`. *>
module egui::sub_menu;
import egui;

<* A sub-menu with the parent menu's config. Rust: `SubMenu::new`. *>
fn SubMenu new() => {};
<* Get the id for the submenu from the widget/response id `widget_id`. Rust: `SubMenu::id_from_widget_id`. *>
fn Id id_from_widget_id(Id widget_id) => widget_id.with("submenu");
