<*
 The overlay's equipment radial menu (experimental, off by default: the "Equipment radial menu" switch in the overlay's
 Settings). Longshot only: equipping goes through Longshot's ModAPI, so outside Longshot the menu, its switch and its
 keys don't show at all (goggles_overlay_radial_available). The items each menu offers and the has-it / age rules are
 in radial_equipment.c3; equipping goes through equip_bridge.c3: the overlay model hands the choice to the companion
 Longshot mod that Install to game puts in the profile (src/platform/longshot_radial_mod.c3), and that mod equips it.

 Opening and choosing:
   Controller: hold the hold button (Left Trigger) and press the gear's or the items' button (D-pad Up / Down). Tilt
               either stick towards an item; letting go of the hold button chooses the highlighted item (none: closes).
   Keyboard:   the gear's or the items' key (Page Up / Page Down) opens it. The mouse or the arrow keys highlight an
               item; a click, Enter, or the same key again chooses it; the other key switches menus.
   Esc closes it without choosing.
 A menu with nothing in it (no item of it in the save yet, or none for Link's age) doesn't open.
 The ring is egui's RadialMenu, drawn in the overlay's egui context, so it takes the overlay's theme. Each wedge is the
 item's icon only (its name only when the randomizer's icon cache has no icon for it); what a choice did goes to the
 overlay's log. While it shows, the companion mod holds the game's camera still (goggles_overlay_radial_report_shown).

 The controller is read on Windows through the game's own SDL3 (when the game reads its controllers itself, as the
 overlay testbed does), the PlayStation controllers' HID reports (Longshot reads controllers in another process) and
 XInput (overlay_platform's pad_state). The game still gets those buttons: none of these can hold them back. Linux
 reads no controller yet: the keys work there.
*>
module goggles::overlay::overlay_view @feat(GOGGLES_OVERLAY_LAYER);

import goggles::overlay::overlay_library;
import goggles::overlay::overlay_platform;
import goggles::overlay::radial_equipment;
import goggles::overlay::equip_bridge;
import goggles::platform::overlay_settings;
import egui, emath, epaint, ecolor;

<* The ring's size in points: the outer edge, and the dead zone in the middle. *>
const float RADIAL_MENU_RADIUS @local = 190.0f;
const float RADIAL_MENU_INNER_RADIUS @local = 52.0f;
<* The item icons in the wedges (points at full size). *>
const float RADIAL_ICON_SIZE @local = 44.0f;
<* A stick tilted past this (of 1) highlights the item it points at. *>
const float RADIAL_STICK_DEAD_ZONE @local = 0.5f;

<* What opened the menu: it decides how it is chosen from and what the hint says. *>
enum RadialOpener : char
{
	KEYBOARD,
	CONTROLLER,
}

<* The radial menu between frames (the egui RadialMenu keeps its own open state in egui's memory). *>
struct RadialMenuView
{
	<* open after the last frame, or to open in the next (`open_requested`) *>
	bool open;
	bool open_requested;
	RadialMenuKind kind;
	RadialOpener opener;
	<* Link's age and the items shown, read when it opened *>
	LinkAge age;
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] item_indices;
	usz item_count;
	<* choose the highlighted item now: the key pressed again, or the held button let go *>
	bool pick_requested;
	<* the item the stick points at (kept after the stick goes back to the middle, until it points at another) *>
	bool has_stick_selection;
	usz stick_selection;
	<* the item highlighted in the last frame *>
	bool has_hovered;
	usz hovered;
	<* the controller's buttons in the last frame (to see presses) *>
	bool gear_button_was_down;
	bool items_button_was_down;
}

RadialMenuView radial_view @local;
<* whether the game runs under Longshot (asked once: it can't change while the game runs) *>
bool radial_availability_known @local;
bool radial_available_here @local;

<* Can the radial menu be used here (Longshot)? Outside Longshot it, its switch and its keys don't show. *>
fn bool radial_menu_available() @private
{
	if (!radial_availability_known)
	{
		radial_available_here = overlay_library::goggles_overlay_radial_available();
		radial_availability_known = true;
	}
	return radial_available_here;
}

<* Is the radial menu in use: available here and switched on? *>
fn bool radial_menu_in_use(Settings* settings) @private => settings.radial_menu_enabled && radial_menu_available();
fn Id radial_menu_id() @local => id::new("goggles_equipment_radial_menu");

<* Reads Link's age and the items menu `kind` shows, and asks the next frame to open it. *>
fn void open_radial_menu(RadialMenuKind kind, RadialOpener opener) @local
{
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] item_indices;
	overlay_library::goggles_overlay_view_begin();
	CInt age = overlay_library::goggles_overlay_link_age();
	usz count = overlay_library::goggles_overlay_radial_items((CInt)kind.ordinal, age, &item_indices, item_indices.len);
	overlay_library::goggles_overlay_view_end();
	@pool()
	{
		log_view_line(string::tformat("equipment radial menu: the %s %s (%s, %s), %d items", kind == GEAR ? "gear" : "items",
			count > 0 ? "opened" : "has nothing to choose yet, so it doesn't open",
			opener == KEYBOARD ? "key" : "controller", age_text(LinkAge::from_ordinal(age)), count));
	};
	// nothing to choose: it doesn't open, and a menu already showing stays as it is (an item joins its menu once the
	// save holds it)
	if (count == 0) return;
	radial_view.item_indices = item_indices;
	radial_view.kind = kind;
	radial_view.opener = opener;
	radial_view.age = LinkAge::from_ordinal(age);
	radial_view.item_count = count;
	radial_view.open_requested = true;
	radial_view.pick_requested = false;
	radial_view.has_stick_selection = false;
	radial_view.has_hovered = false;
}

fn String age_text(LinkAge age) @local
{
	switch (age)
	{
		case CHILD: return "child Link";
		case ADULT: return "adult Link";
		case UNKNOWN: return "Link's age unknown";
	}
}

<* A key of the radial menu was pressed: opens its menu, chooses from it when it is open, or switches to it. *>
fn void radial_key_pressed(RadialMenuKind kind) @local
{
	bool showing = radial_view.open || radial_view.open_requested;
	if (showing && radial_view.kind == kind)
	{
		radial_view.pick_requested = true;
		return;
	}
	open_radial_menu(kind, KEYBOARD);
}

<*
 Once per frame, before the overlay decides whether it shows: the radial menu's keys and controller combos. True while
 the menu shows (or the line on the last choice), so the overlay draws this frame.
*>
fn bool step_radial_menu_input(Settings* settings, void* native_window) @private
{
	if (!radial_menu_in_use(settings))
	{
		// its keys go back to the game while it is off
		overlay_platform::forget_hotkey(RADIAL_GEAR);
		overlay_platform::forget_hotkey(RADIAL_ITEMS);
		radial_view.open_requested = false;
		radial_view.pick_requested = false;
		radial_view.open = false;
		return false;
	}
	if (overlay_platform::hotkey_pressed(RADIAL_GEAR, hotkey_name(settings.radial_gear_key_index), native_window)) radial_key_pressed(GEAR);
	if (overlay_platform::hotkey_pressed(RADIAL_ITEMS, hotkey_name(settings.radial_items_key_index), native_window)) radial_key_pressed(ITEMS);

	PadState pad = overlay_platform::pad_state(native_window);
	bool hold_down = pad.is_down(settings.radial_pad_hold_index);
	bool gear_down = pad.is_down(settings.radial_pad_gear_index);
	bool items_down = pad.is_down(settings.radial_pad_items_index);
	bool gear_pressed = gear_down && !radial_view.gear_button_was_down;
	bool items_pressed = items_down && !radial_view.items_button_was_down;
	radial_view.gear_button_was_down = gear_down;
	radial_view.items_button_was_down = items_down;
	bool showing = radial_view.open || radial_view.open_requested;
	if (hold_down && gear_pressed && !(showing && radial_view.kind == GEAR)) open_radial_menu(GEAR, CONTROLLER);
	if (hold_down && items_pressed && !(showing && radial_view.kind == ITEMS)) open_radial_menu(ITEMS, CONTROLLER);
	showing = radial_view.open || radial_view.open_requested;
	if (showing && radial_view.opener == CONTROLLER)
	{
		// the stick tilted furthest points at an item
		float x = pad.left_stick_x;
		float y = pad.left_stick_y;
		if (pad.right_stick_x * pad.right_stick_x + pad.right_stick_y * pad.right_stick_y > x * x + y * y)
		{
			x = pad.right_stick_x;
			y = pad.right_stick_y;
		}
		if (x * x + y * y > RADIAL_STICK_DEAD_ZONE * RADIAL_STICK_DEAD_ZONE && radial_view.item_count > 0)
		{
			if (try pointed = radial_menu::item_at({ x, y }, radial_view.item_count, 0.0f))
			{
				radial_view.has_stick_selection = true;
				radial_view.stick_selection = pointed;
			}
		}
		// letting go of the hold button chooses
		if (!hold_down) radial_view.pick_requested = true;
	}
	// the companion mod holds the camera still while it shows
	overlay_library::goggles_overlay_view_begin();
	overlay_library::goggles_overlay_radial_report_shown(showing, radial_view.opener == KEYBOARD);
	overlay_library::goggles_overlay_view_end();
	return showing;
}

<*
 Chooses item `position` of the menu shown: asks the model to equip it (the model logs what became of it). Called while
 the frame is drawn, so the view's lock is already held (build_frame's view_begin): taking it again here would lock it
 twice.
*>
fn void choose_radial_item(usz position) @local
{
	if (position >= radial_view.item_count) return;
	usz item_index = radial_view.item_indices[position];
	(void)overlay_library::goggles_overlay_radial_request_equip(item_index);
}

<* Draws the radial menu (every frame while its setting is on, also while closed: egui animates the close). *>
fn void draw_radial_menu(Context* ctx, Settings* settings) @private
{
	if (!radial_menu_in_use(settings)) return;
	RadialMenu menu = radial_menu::new(radial_menu_id())
		.radius(RADIAL_MENU_RADIUS)
		.inner_radius(RADIAL_MENU_INNER_RADIUS)
		.accessible_name("Equipment radial menu");
	Pos2 middle = { window_points_width * 0.5f, window_points_height * 0.5f };
	if (radial_view.open_requested)
	{
		radial_view.open_requested = false;
		menu.open_at(ctx, middle);
	}
	bool open_now = menu.is_open(ctx);
	if (open_now && radial_view.has_stick_selection && radial_view.stick_selection < radial_view.item_count)
	{
		// the stick drives egui's keyboard selection (moving the mouse takes over again)
		RadialMenuState* state = menu.state(ctx);
		state.keyboard = true;
		state.key_selection = radial_view.stick_selection;
	}
	if (radial_view.pick_requested)
	{
		radial_view.pick_requested = false;
		if (open_now)
		{
			if (radial_view.has_hovered) choose_radial_item(radial_view.hovered);
			menu.close(ctx);
		}
	}

	RadialMenuItem[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] wedges;
	usz wedge_count = radial_view.item_count;
	foreach (position, item_index : radial_view.item_indices[:radial_view.item_count])
	{
		RadialEquipmentItem* item = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index];
		// the item's icon alone, when the randomizer's icon cache has it (Scan Game makes it); else its name
		IconTexture* icon = radial_icon_of(item);
		if (icon)
		{
			wedges[position] = radial_menu_item::new("").image(icon.texture.id, { RADIAL_ICON_SIZE, RADIAL_ICON_SIZE });
		}
		else
		{
			wedges[position] = radial_menu_item::new(item.label);
		}
	}
	RadialMenuResponse response = menu.show(ctx, wedges[:wedge_count]);
	if (try picked = response.picked()) choose_radial_item(picked);
	radial_view.open = response.is_open;
	radial_view.has_hovered = response.has_hovered && radial_view.item_count > 0;
	radial_view.hovered = response.hovered_;
}

<* The icon texture of `item` (its actor's icon in the randomizer's icon cache), or null without one. *>
fn IconTexture* radial_icon_of(RadialEquipmentItem* item) @local => @pool()
{
	return icon_texture(item.actor_name.zstr_tcopy(), false);
}

<* "Page Up or Left Trigger + D-pad Up": how menu `kind` opens, for the bar's help line. *>
fn String radial_binding_text(Settings* settings, RadialMenuKind kind) @private
{
	usz key_index = kind == GEAR ? settings.radial_gear_key_index : settings.radial_items_key_index;
	usz button_index = kind == GEAR ? settings.radial_pad_gear_index : settings.radial_pad_items_index;
	return string::tformat("%s or %s + %s", hotkey_name(key_index), overlay_settings::pad_button_name(settings.radial_pad_hold_index),
		overlay_settings::pad_button_name(button_index));
}

// ------------------------------------------------------------------------------------------------- Settings

<* What a binding picker changes, for its list's closure. *>
struct RadialBindingChoice @local
{
	char* index;
	ZString[] names;
	<* indexes that can't be chosen (the other bindings) *>
	usz[] taken;
	bool changed;
}

<* A picker of a key (`names` = HOTKEY_NAMES) or button (PAD_BUTTON_NAMES); `taken` are left out. True when changed. *>
fn bool radial_binding_combo(Ui* ui, String id_salt, char* index, ZString[] names, usz[] taken) @local
{
	RadialBindingChoice choice = { index, names, taken, false };
	ZString shown = names[*index < names.len ? *index : 0];
	combo_box::from_id_salt(id_salt).selected_text(shown.str_view()).width(form_control_width(ui, 160.0f)).show_ui(ui, fn (Ui* list, void* user) {
		RadialBindingChoice* choice = user;
		foreach (usz candidate, name : choice.names)
		{
			bool is_taken = false;
			foreach (taken_index : choice.taken) if (taken_index == candidate && candidate != *choice.index) is_taken = true;
			if (is_taken) continue;
			if (list.selectable_label(candidate == *choice.index, name.str_view()).clicked())
			{
				*choice.index = (char)candidate;
				choice.changed = true;
			}
		}
	}, &choice);
	return choice.changed;
}

<* The radial menu's keys and controller combo, in the Settings window's form (shown while the menu is on). *>
fn void draw_radial_menu_bindings(GridUi* form, void* user) @private
{
	form_label(form, "Gear key").on_hover_text("Opens the Lens of Truth, masks, boots and tunics. Press it again to equip the highlighted one.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[3] taken = { s.hotkey_index, s.menu_hotkey_index, s.radial_items_key_index };
		if (radial_binding_combo(cell, "radial_gear_key", &s.radial_gear_key_index, &overlay_settings::HOTKEY_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Items key").on_hover_text("Opens Link's items for his age. Press it again to equip the highlighted one.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[3] taken = { s.hotkey_index, s.menu_hotkey_index, s.radial_gear_key_index };
		if (radial_binding_combo(cell, "radial_items_key", &s.radial_items_key_index, &overlay_settings::HOTKEY_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: hold").on_hover_text("Hold this button, then press the gear's or the items' button. Let go of it to equip.");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_gear_index, s.radial_pad_items_index };
		if (radial_binding_combo(cell, "radial_pad_hold", &s.radial_pad_hold_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: gear");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_hold_index, s.radial_pad_items_index };
		if (radial_binding_combo(cell, "radial_pad_gear", &s.radial_pad_gear_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
	form_label(form, "Controller: items");
	form.add_ui(grid_item::new(), fn (Ui* cell, void* user) {
		Settings* s = &frame_settings;
		usz[2] taken = { s.radial_pad_hold_index, s.radial_pad_gear_index };
		if (radial_binding_combo(cell, "radial_pad_items", &s.radial_pad_items_index, &overlay_settings::PAD_BUTTON_NAMES, &taken)) frame_settings_changed = true;
	});
}
